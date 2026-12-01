import AppKit
import AVFoundation
import CoreServices
import NaturalLanguage
import Translation

/// Apple's translation on this Mac, for when DeepL can't answer: no key, every key used up or rejected, or no
/// network. It needs macOS 26 and both languages downloaded (System Settings, or Download in Twixt's Settings).
enum SystemTranslation {
    struct Unavailable: Error {}

    /// A DeepL language code as a system language: ZH-HANS as zh-Hans, EN-GB as en-GB, JA as ja.
    static func language(_ code: String) -> Locale.Language {
        let parts = code.split(separator: "-").map(String.init)
        guard let base = parts.first?.lowercased() else { return Locale.Language(identifier: code) }
        guard parts.count == 2 else { return Locale.Language(identifier: base) }
        let rest = parts[1].count == 4 ? parts[1].capitalized : parts[1].uppercased()
        return Locale.Language(identifier: base + "-" + rest)
    }

    static var supported: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    /// Whether both languages are on this Mac, so a translation can run without asking.
    static func ready(_ a: String, _ b: String) async -> Bool {
        guard #available(macOS 26, *) else { return false }
        return await LanguageAvailability().status(from: language(a), to: language(b)) == .installed
    }

    static func translations(_ texts: [String], to target: String) async throws -> [Reply.Translation] {
        #if FIXTURE
        guard texts == ["Fallback sample."] else { throw Unavailable() }
        return texts.map { Reply.Translation(text: "SYSTEM " + target + " " + $0, detected_source_language: "EN", system: true) }
        #else
        guard #available(macOS 26, *) else { throw Unavailable() }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(texts.joined(separator: "\n").prefix(1500)))
        guard let detected = recognizer.dominantLanguage?.rawValue else { throw Unavailable() }
        let source = Locale.Language(identifier: detected)
        let found = source.languageCode?.identifier.uppercased()
        // Text already in the target language comes back as it is, with its language, as DeepL's does.
        if Language.family(found ?? "") == Language.family(target) {
            return texts.map { Reply.Translation(text: $0, detected_source_language: found, system: true) }
        }
        let goal = language(target)
        guard await LanguageAvailability().status(from: source, to: goal) == .installed else { throw Unavailable() }
        let session = TranslationSession(installedSource: source, target: goal)
        let replies = try await session.translations(from: texts.map { TranslationSession.Request(sourceText: $0) })
        guard replies.count == texts.count else { throw Unavailable() }
        return replies.map { Reply.Translation(text: $0.targetText, detected_source_language: found, system: true) }
        #endif
    }
}

/// A foreign word's entry in the dictionaries of macOS's Dictionary app: how it sounds, what kind of word it
/// is and its first senses. The bilingual dictionary of the word's language and mine comes first (English and
/// Simplified Chinese: the Oxford English-Chinese), then the word's own, then the system's choice.
struct WordEntry {
    let headword: String
    let pronunciation: String
    let kind: String
    let senses: [String]

    /// The selection as one word, without the punctuation or quotes around it: letters, with hyphens or
    /// apostrophes inside; at most eight characters of Chinese or Japanese, which have no spaces between words.
    static func word(in text: String) -> String? {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols)
            .subtracting(CharacterSet(charactersIn: "-'’")))
        guard (1...40).contains(word.count), word.contains(where: \.isLetter),
              word.allSatisfy({ $0.isLetter || "-'’".contains($0) }) else { return nil }
        let wide = word.unicodeScalars.contains { (0x3040...0x9FFF).contains($0.value) }
        return wide && word.count > 8 ? nil : word
    }

    /// The dictionaries to try, by identifier, for a word in language (a DeepL code) read by someone whose
    /// language is mine and who writes to people in other. A word in my own language is looked up only in the
    /// bilingual dictionary of the pair, for how it is said in the other language.
    static func candidates(language: String, mine: String, other: String) -> [String] {
        let me = mine.uppercased().hasPrefix("ZH") ? mine.uppercased() : Language.family(mine)
        let own = Language.family(language) == Language.family(mine)
        let word = own ? Language.family(other) : Language.family(language)
        let bilingual = ["ZH-HANS|EN": "zh_CN-en.OCD", "ZH-HANT|EN": "zh_TW-en.DrEye", "JA|EN": "ja-en.WISDOM", "KO|EN": "ko-en.NewAce",
                         "EN|ZH": "zh_CN-en.OCD", "EN|JA": "ja-en.WISDOM", "EN|KO": "ko-en.NewAce", "EN|FR": "OxfordFrench",
                         "EN|DE": "OxfordGerman", "EN|ES": "OxfordSpanish", "EN|PT": "pt-en.oup", "ZH-HANS|JA": "zhs-ja.Crown",
                         "JA|ZH": "zhs-ja.Crown", "FR|DE": "fr-de.oup", "DE|FR": "fr-de.oup"]
        let monolingual = ["EN": "ODE", "FR": "fr.Multi", "DE": "de.DDDSI", "ES": "es.DGLEV", "JA": "ja.Daijirin", "KO": "ko.NewAce",
                           "ZH": "zh_CN.SDCC", "PT": "pt.oup"]
        return [bilingual[me + "|" + word], own ? nil : monolingual[word]].compactMap { $0.map { "com.apple.dictionary." + $0 } }
    }

    /// The entry for the selection when it is one word; nil when it isn't, or no dictionary has it. A word in
    /// my own language gets no fallback to the system's choice, which would be a dictionary of that language.
    static func lookUp(_ text: String, language: String, mine: String, other: String) -> WordEntry? {
        guard let word = word(in: text) else { return nil }
        let range = CFRange(location: 0, length: (word as NSString).length)
        for id in candidates(language: language, mine: mine, other: other) {
            guard let dictionary = Dictionaries.byID[id],
                  let found = DCSCopyTextDefinition(unsafeBitCast(dictionary, to: DCSDictionary.self), word as CFString, range),
                  let entry = parse(found.takeRetainedValue() as String, word: word) else { continue }
            return entry
        }
        guard Language.family(language) != Language.family(mine),
              let found = DCSCopyTextDefinition(nil, word as CFString, range) else { return nil }
        return parse(found.takeRetainedValue() as String, word: word)
    }

    /// Entries read "headword | pronunciation | kind ① sense ‹collocates› ▸ example ② …" (bilingual) or
    /// "… | kind 1 sense: example. 2 sense …" (English). Chinese headwords read "确认 quèrèn verb confirm ▸ …",
    /// with sections "A. verb … B. noun …" when there are several kinds. Anything else must start with the
    /// word itself, since a bilingual dictionary also matches a word's spelling in pinyin.
    static func parse(_ raw: String, word: String) -> WordEntry? {
        let entry = raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !entry.isEmpty else { return nil }
        let parts = entry.components(separatedBy: " | ")
        var headword = word, pronunciation = "", body: String
        if parts.count >= 3 {
            headword = parts[0].trimmingCharacters(in: .whitespaces)
            pronunciation = shortened(parts[1].trimmingCharacters(in: .whitespaces))
            body = parts[2...].joined(separator: " | ")
        } else {
            guard entry.lowercased().hasPrefix(word.lowercased()) else { return nil }
            body = String(entry.dropFirst(word.count)).trimmingCharacters(in: .whitespaces)
            // Pinyin straight after the headword is its pronunciation.
            if let range = body.range(of: #"^[a-zɡāáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜü’'\-]+(?=\s)"#, options: .regularExpression),
               body[range].contains(where: { !"abcdefghijklmnopqrstuvwxyz".contains($0) }) {
                pronunciation = String(body[range])
                body = String(body[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
        }
        for heading in [" DERIVATIVES", " ORIGIN", " PHRASES", " PHRASAL VERBS", " USAGE", " ABBREVIATION", " NOTE"] {
            if let range = body.range(of: heading) { body = String(body[..<range.lowerBound]) }
        }
        body = body.replacingOccurrences(of: #"\s*(\[[^\]]*\]|［[^］]*］)"#, with: "", options: .regularExpression)
        // Senses are numbered ① ② in bilingual dictionaries; in English ones a number stands alone before the
        // sense's first word or its bracketed note; kinds of a Chinese headword are sections A. B.
        let circled = body.unicodeScalars.contains { (0x2460...0x2473).contains($0.value) }
        let sections = body.range(of: #"(?:^|\s)B\.\s"#, options: .regularExpression) != nil && body.hasPrefix("A.")
        let pattern = circled ? #"[\x{2460}-\x{2473}]"# : sections ? #"(?:^|\s)[A-H]\.\s"# : #"(?:^|\s)\d{1,2}\s(?=[\p{Ll}(])"#
        let marks = (try? NSRegularExpression(pattern: pattern))?.matches(in: body, range: NSRange(body.startIndex..., in: body)) ?? []
        let kinds: Set<String> = ["noun", "verb", "adjective", "adverb", "pronoun", "preposition", "conjunction", "exclamation",
                                  "determiner", "prefix", "suffix", "abbreviation", "symbol", "contraction"]
        var kind = "", pieces = [String]()
        if marks.isEmpty {
            let words = body.split(separator: " ", maxSplits: 1).map(String.init)
            if words.count == 2, kinds.contains(words[0]) { kind = words[0]; pieces = [words[1]] } else { pieces = [body] }
        } else {
            let ns = body as NSString
            kind = ns.substring(to: marks[0].range.location)
            for (i, mark) in marks.enumerated() {
                let start = mark.range.location + mark.range.length
                let end = i + 1 < marks.count ? marks[i + 1].range.location : ns.length
                pieces.append(ns.substring(with: NSRange(location: start, length: end - start)))
            }
        }
        // The kind without its inflections, notes and section letters: "verb (runs) (past; ran)" is "verb".
        kind = kind.replacingOccurrences(of: #"\([^)]*\)|\b(British|American|informal)\b|\b[A-Z]\."#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let senses = pieces.prefix(3).compactMap { clean($0, numbered: !marks.isEmpty && !circled && !sections) }
        guard !senses.isEmpty else { return nil }
        // A headword with more after it ("record A. noun") is the word, and the rest is its kind.
        if headword.count > word.count, headword.lowercased().hasPrefix(word.lowercased() + " ") {
            let rest = String(headword.dropFirst(word.count)).replacingOccurrences(of: #"\b[A-Z]\."#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if kind.isEmpty { kind = rest }
            headword = word
        }
        return WordEntry(headword: headword, pronunciation: pronunciation, kind: kind, senses: senses)
    }

    /// The first British and the first American pronunciation, or the first one, of the several an entry lists.
    private static func shortened(_ pronunciation: String) -> String {
        let variants = pronunciation.components(separatedBy: ", ")
        let marked = variants.filter { $0.hasPrefix("BrE ") || $0.hasPrefix("AmE ") }
        return marked.isEmpty ? variants.first ?? pronunciation : marked.joined(separator: ", ")
    }

    /// A sense without its examples, collocates, grammar labels or pinyin.
    private static func clean(_ piece: String, numbered: Bool) -> String? {
        var sense = piece
        for stop in ["▸", ": ", " • ", ":"] { if let r = sense.range(of: stop) { sense = String(sense[..<r.lowerBound]) } }
        sense = sense.replacingOccurrences(of: #"‹[^›]*›"#, with: "", options: .regularExpression)
        sense = sense.replacingOccurrences(of: #"^\s*((uncountable|countable|transitive|intransitive|plural|singular|usually|and|or)\s+)+"#,
                                           with: "", options: .regularExpression)
        // Pinyin follows the Chinese it spells: lower-case syllables after a Chinese character, with a tone
        // mark somewhere among them, which English after a Chinese label never has.
        sense = sense.replacingOccurrences(of: #"(\p{Han}[）)]?)\s+(?=[a-zɡü’'…\- ]*[āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜ])[a-zɡāáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜü’'…\- ]+?(?=\s*(?:[;；,，(（]|$))"#,
                                           with: "$1", options: .regularExpression)
        sense = sense.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        sense = sense.replacingOccurrences(of: #"\s+([;；,，])"#, with: "$1", options: .regularExpression)
        while let last = sense.last, ".,;；".contains(last) { sense.removeLast() }
        // A number inside an example can look like a sense number; what follows it is then a stray word.
        guard !sense.isEmpty, !numbered || sense.split(separator: " ").count >= 2 else { return nil }
        return sense.count > 120 ? String(sense.prefix(119)) + "…" : sense
    }

    /// Under a translation: the headword when it differs from the selection, the pronunciation and kind, then
    /// the numbered senses.
    func text(for selection: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 1.5
        paragraph.paragraphSpacingBefore = 2
        let small = NSFont.systemFont(ofSize: 12)
        let out = NSMutableAttributedString()
        func add(_ s: String) {
            out.append(NSAttributedString(string: s, attributes: [.font: small, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph]))
        }
        var head = [String]()
        let plain = Self.word(in: selection) ?? selection.trimmingCharacters(in: .whitespacesAndNewlines)
        if headword.caseInsensitiveCompare(plain) != .orderedSame { head.append(headword) }
        if !pronunciation.isEmpty { head.append(pronunciation) }
        if !kind.isEmpty { head.append(kind) }
        if !head.isEmpty { add(head.joined(separator: "  ")) }
        for (i, sense) in senses.enumerated() {
            if out.length > 0 { add("\n") }
            add(senses.count > 1 ? "\(i + 1)  " + sense : sense)
        }
        return out
    }
}

/// The Dictionary app's dictionaries by identifier, through DictionaryServices' unpublished catalogue; empty
/// when macOS no longer offers it, and the system's own choice is used.
private enum Dictionaries {
    typealias CopyAvailable = @convention(c) () -> Unmanaged<CFSet>?
    typealias Identifier = @convention(c) (AnyObject) -> Unmanaged<CFString>?
    static let byID: [String: AnyObject] = {
        guard let handle = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW),
              let copy = dlsym(handle, "DCSCopyAvailableDictionaries"), let get = dlsym(handle, "DCSDictionaryGetIdentifier"),
              let set = unsafeBitCast(copy, to: CopyAvailable.self)()?.takeRetainedValue() as? Set<NSObject> else { return [:] }
        let identifier = unsafeBitCast(get, to: Identifier.self)
        var out = [String: AnyObject]()
        for dictionary in set {
            if let id = identifier(dictionary)?.takeUnretainedValue() as String? { out[id] = dictionary }
        }
        return out
    }()
}

/// Reads text aloud with the system's voices; the bubble's speaker button starts and stops it.
@MainActor final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()
    private let synthesizer = AVSpeechSynthesizer()
    private(set) var speaking = false
    var changed: ((Bool) -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// The voice's language for a DeepL language code.
    static func voice(_ code: String) -> String {
        switch code.uppercased() {
        case "ZH-HANS", "ZH": "zh-CN"
        case "ZH-HANT": "zh-TW"
        case "EN-GB": "en-GB"
        case "EN-US", "EN": "en-US"
        case "JA": "ja-JP"
        case "KO": "ko-KR"
        case "FR": "fr-FR"
        case "DE": "de-DE"
        case "ES": "es-ES"
        case "PT-PT", "PT": "pt-PT"
        default: code.lowercased()
        }
    }

    /// The best installed voice for a DeepL language code: Premium, then Enhanced (in that region, then in
    /// another region of the same language), then the system's own voice for it. Novelty voices and the
    /// Eloquence character voices are never used.
    static func bestVoice(for code: String) -> AVSpeechSynthesisVoice? {
        let language = voice(code), base = String(language.prefix(2))
        let usable = AVSpeechSynthesisVoice.speechVoices().filter {
            !$0.identifier.contains(".eloquence.") && !$0.voiceTraits.contains(.isNoveltyVoice) && $0.language.hasPrefix(base)
        }
        func finest(_ voices: [AVSpeechSynthesisVoice]) -> AVSpeechSynthesisVoice? {
            voices.filter { $0.quality != .default }.max { $0.quality.rawValue < $1.quality.rawValue }
        }
        return finest(usable.filter { $0.language == language }) ?? finest(usable)
            ?? AVSpeechSynthesisVoice(language: language) ?? usable.first { $0.language == language }
    }

    func toggle(_ text: String, language code: String) {
        if speaking { return stop() }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.bestVoice(for: code)
        set(true)
        synthesizer.speak(utterance)
    }

    func stop() {
        guard speaking else { return }
        synthesizer.stopSpeaking(at: .immediate)
        set(false)
    }

    private func set(_ value: Bool) {
        speaking = value
        changed?(value)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.set(false) }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in if self.speaking { self.set(false) } }
    }
}
