import AppKit
import Vision

struct ScreenLine: Sendable { let text: String; let box: CGRect }
/// Lines read as one paragraph, so a sentence that wraps is translated whole. The box is the lines' union,
/// in the same normalized coordinates as theirs.
struct ScreenParagraph: Sendable { let text: String; let box: CGRect; let lines: [ScreenLine] }
/// Where a paragraph's translation goes on the screenshot, in the screenshot's points measured down from its top.
struct PlacedTranslation: Sendable { let rect: CGRect; let fontSize: CGFloat; let lineHeight: CGFloat }

enum ScreenText {
    static func recognize(_ image: CGImage) throws -> [ScreenLine] {
        let recognition = VNRecognizeTextRequest()
        recognition.recognitionLevel = .accurate
        recognition.usesLanguageCorrection = true
        recognition.automaticallyDetectsLanguage = true
        let supported = try recognition.supportedRecognitionLanguages()
        let pair = LanguagePair.load()
        // Both languages when Vision reads both; otherwise it is left to find the languages itself.
        let languages = [pair.mine, pair.other].compactMap { vision($0, among: supported) }
        if languages.count == 2 { recognition.recognitionLanguages = languages }
        try VNImageRequestHandler(cgImage: image).perform([recognition])
        return (recognition.results ?? []).compactMap { observation in
            guard let value = observation.topCandidates(1).first?.string,
                  !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
            return ScreenLine(text:value,box:observation.boundingBox)
        }
    }

    /// Vision's name for a DeepL language among those it reads: Chinese by its script, Cantonese and Norwegian by
    /// whichever it has, the rest by language, so English is en-US and Portuguese pt-BR whatever the variant.
    static func vision(_ code: String, among supported: [String]) -> String? {
        let wanted = switch code {
        case "ZH-HANS": ["zh-Hans"]
        case "ZH-HANT": ["zh-Hant"]
        case "YUE": ["yue-Hant", "yue-Hans"]
        case "NB": ["nb", "no"]
        default: [Language.family(code).lowercased()]
        }
        for name in wanted {
            if let found = supported.first(where: { $0 == name || $0.lowercased().hasPrefix(name.lowercased() + "-") }) { return found }
        }
        return nil
    }

    /// Groups lines into paragraphs. A line continues the paragraph above it when it starts close under its
    /// last line, at about the same size, over the same column and from the same left edge (or centred under
    /// it); a list item, or a line under a short line that ended a sentence, starts a new one. Paragraphs keep
    /// the order of their first lines, top to bottom. A line's box grows and shrinks with its capitals and
    /// descenders, so box heights are compared loosely; the text size, judged from how wide a line is for its
    /// letters, tells a heading from the text under it. The distance between lines is measured centre to centre
    /// against the paragraph's tallest line.
    static func paragraphs(_ lines: [ScreenLine], size: CGSize) -> [ScreenParagraph] {
        // Pixel boxes measured down from the top, so distances across and down compare.
        func pixels(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX * size.width, y: (1 - r.maxY) * size.height, width: r.width * size.width, height: r.height * size.height)
        }
        let ordered = lines.sorted {
            let a = pixels($0.box), b = pixels($1.box)
            return abs(a.minY - b.minY) > min(a.height, b.height) / 2 ? a.minY < b.minY : a.minX < b.minX
        }
        var groups = [[ScreenLine]]()
        func continues(_ group: [ScreenLine], _ line: ScreenLine) -> Bool {
            guard let previous = group.last else { return false }
            let last = pixels(previous.box), next = pixels(line.box)
            let column = group.map { pixels($0.box) }.reduce(last) { $0.union($1) }
            let small = min(last.height, next.height), large = max(last.height, next.height)
            guard large <= small * 1.6 else { return false }
            // A heading over its text: their sizes differ by more than a stretched or narrow line's would.
            if let a = originalSize(of: group, width: size.width), let b = originalSize(of: [line], width: size.width),
               max(a, b) > min(a, b) * 1.3 { return false }
            let tallest = group.map { pixels($0.box).height }.reduce(next.height, max)
            let pitch = next.midY - last.midY
            guard pitch >= 0.4 * tallest, pitch <= 1.6 * tallest else { return false }
            let overlap = min(next.maxX, column.maxX) - max(next.minX, column.minX)
            guard overlap >= 0.5 * min(next.width, column.width) else { return false }
            guard abs(next.minX - column.minX) <= 1.6 * small || abs(next.midX - last.midX) <= 1.6 * small else { return false }
            if startsItem(line.text) { return false }
            if endsSentence(previous.text) && last.maxX < column.maxX - 2.5 * small { return false }
            return true
        }
        for line in ordered {
            if let index = groups.lastIndex(where: { continues($0, line) }) { groups[index].append(line) }
            else { groups.append([line]) }
        }
        return groups.map { group in
            let text = group.dropFirst().reduce(group[0].text) { join($0, $1.text) }
            let box = group.dropFirst().reduce(group[0].box) { $0.union($1.box) }
            return ScreenParagraph(text: text, box: box, lines: group)
        }
    }

    /// Two wrapped lines as one: no space between Chinese or Japanese characters, a word broken with a hyphen
    /// put back together, otherwise a space.
    static func join(_ a: String, _ b: String) -> String {
        let a = a.trimmingCharacters(in: .whitespaces), b = b.trimmingCharacters(in: .whitespaces)
        guard let x = a.last, let y = b.first else { return a + b }
        if x == "-", a.dropLast().last?.isLetter == true, y.isLowercase { return String(a.dropLast()) + b }
        if wide(x) || wide(y) { return a + b }
        return a + " " + b
    }

    /// Each paragraph's translation at the size of its original text, wrapped to the paragraph's width (a
    /// one-line paragraph runs on to the right while nothing is in the way), from where the paragraph starts. One
    /// that needs more room grows downward, and every paragraph under it in the same column moves down by as much,
    /// so nothing is cut short or made smaller. size is the screenshot's, in points.
    static func place(_ paragraphs: [ScreenParagraph], translations: [String], size: CGSize) -> [PlacedTranslation] {
        func down(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX * size.width, y: (1 - r.maxY) * size.height, width: r.width * size.width, height: r.height * size.height)
        }
        let boxes = paragraphs.map { down($0.box) }
        var placed = [PlacedTranslation?](repeating: nil, count: paragraphs.count)
        for i in boxes.indices.sorted(by: { boxes[$0].minY < boxes[$1].minY }) {
            let box = boxes[i], lines = paragraphs[i].lines.map { down($0.box) }
            let tallest = lines.map(\.height).max() ?? box.height
            let fontSize = min(40, max(8, originalSize(of: paragraphs[i].lines, width: size.width).map { min($0, tallest * 1.05) } ?? tallest * 0.75))
            let pitch = lines.count > 1
                ? max(fontSize * 1.15, (lines[lines.count - 1].midY - lines[0].midY) / CGFloat(lines.count - 1)) : fontSize * 1.3
            let text = styled(i < translations.count ? translations[i] : "", fontSize: fontSize, lineHeight: pitch, color: .labelColor)
            var width = box.width + 3, x = box.minX - 1.5
            if lines.count == 1 {
                // Room to the right up to the next paragraph on the same row, or the screenshot's edge.
                let limit = boxes.indices.filter { $0 != i && boxes[$0].minX >= box.maxX - 1 && boxes[$0].maxY > box.minY && boxes[$0].minY < box.maxY }
                    .map { boxes[$0].minX }.min() ?? size.width
                let natural = ceil(text.size().width)
                width = max(width, min(natural + 8, limit - box.minX - 3))
                // A line that starts where no other paragraph does (a button, a tab) is centred, so a shorter
                // translation stays centred on it; text that lines up with the rest keeps its left edge.
                let lined = boxes.indices.contains { $0 != i && abs(boxes[$0].minX - box.minX) <= max(4, fontSize * 0.6) }
                if boxes.count > 1, !lined, natural + 4 <= box.width {
                    width = natural + 8
                    x = box.midX - natural / 2 - 2
                }
            }
            let needed = ceil(text.boundingRect(with: NSSize(width: width - 4, height: .greatestFiniteMagnitude),
                                                options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
            // How far the paragraphs above, in the same column, have moved their bottoms down.
            let shift = boxes.indices.compactMap { j -> CGFloat? in
                guard let above = placed[j], boxes[j].maxY <= box.minY + 2,
                      min(above.rect.maxX, box.maxX) > max(above.rect.minX, box.minX) else { return nil }
                return above.rect.maxY - (boxes[j].maxY + 1.5)
            }.max() ?? 0
            // The translation's first line is centred where the original's first line was; the original's lines
            // are covered on their own, so the translation takes only the room it needs, growing downward.
            let first = lines.first ?? box
            placed[i] = PlacedTranslation(rect: CGRect(x: x, y: first.midY - pitch / 2 - 1 + max(0, shift),
                                                       width: width, height: needed + 2),
                                          fontSize: fontSize, lineHeight: pitch)
        }
        return placed.map { $0! }
    }

    /// The size the paragraph's text was set at, from how wide its lines are for the letters they hold (their
    /// heights vary too much with capitals and descenders); the middle line of them decides.
    static func originalSize(of lines: [ScreenLine], width: CGFloat) -> CGFloat? {
        let reference = [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 10)]
        let sizes = lines.compactMap { line -> CGFloat? in
            let measured = (line.text as NSString).size(withAttributes: reference).width
            guard line.text.count >= 3, measured > 0 else { return nil }
            return line.box.width * width / measured * 10 * 0.97
        }.sorted()
        return sizes.isEmpty ? nil : sizes[sizes.count / 2]
    }

    /// A translation as it is drawn on the screenshot: every line the same height, its letters in the middle of
    /// it (a taller line would otherwise leave all the extra room above them).
    static func styled(_ text: String, fontSize: CGFloat, lineHeight: CGFloat, color: NSColor) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: fontSize)
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        let natural = NSAttributedString(string: text.isEmpty ? " " : text, attributes: [.font: font]).size().height
        return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style,
                                                             .baselineOffset: (lineHeight - natural) / 2])
    }
    private static func wide(_ c: Character) -> Bool {
        c.unicodeScalars.contains { s in
            [0x3000...0x303F, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF].contains { $0.contains(s.value) }
        }
    }
    private static func startsItem(_ text: String) -> Bool {
        text.range(of: #"^\s*([•·●○▪■◦‣*\-–—]\s|\d{1,3}[.)、]\s?|[（(]\d{1,3}[)）])"#, options: .regularExpression) != nil
    }
    private static func endsSentence(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"'”’」』)）"))).last else { return false }
        return ".!?。！？…:：".contains(last)
    }
}
