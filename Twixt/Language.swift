import Foundation
import NaturalLanguage

/// Languages by their DeepL codes, in capitals: "ZH-HANS", "EN-GB", "YUE". The list is DeepL's own: the one it
/// gave last, asked for at most once a week as Settings opens and kept in Twixt's folder, else the one built in.
/// Names come from macOS, in the interface language.
enum Language {
    /// Every language DeepL translated into on 2026-12-03 (GET /v3/languages?resource=translate_text), each once.
    static let builtIn = """
        ACE AF AN AR AS AY AZ BA BE BG BHO BN BR BS CA CEB CKB CS CY DA DE DE-CH EL EN-US EN-GB EO ES ES-419 ET
        EU FA FI FR FR-CA GA GL GN GOM GU HA HE HI HR HT HU HY ID IG IS IT JA JV KA KK KMR KO KY LA LB LMO LN
        LT LV MAI MG MI MK ML MN MR MS MT MY NB NE NL OC OM PA PAG PAM PL PRS PS PT-PT PT-BR QU RO RU SA SCN SK
        SL SQ SR ST SU SV SW TA TE TG TH TK TL TN TR TS TT UK UR UZ VI WO XH YI YUE ZH-HANS ZH-HANT ZU
        """.split(whereSeparator: \.isWhitespace).map(String.init)
    /// The languages Twixt began with, in the order to fall back on when one has to be picked for the person.
    static let usual = ["ZH-HANS", "EN-GB", "ZH-HANT", "EN-US", "JA", "KO", "FR", "DE", "ES", "PT-PT"]

    /// DeepL also lists codes that repeat another: English, Portuguese and Chinese with no variant, and German,
    /// Spanish and French of their home countries.
    static func canonical(_ code: String) -> String {
        ["EN": "EN-US", "PT": "PT-PT", "ZH": "ZH-HANS", "DE-DE": "DE", "ES-ES": "ES", "FR-FR": "FR"][code] ?? code
    }

    static func family(_ code: String) -> String {
        code.split(separator: "-").first.map { $0.uppercased() } ?? ""
    }

    /// The language tag for a DeepL code: zh-Hans, en-GB, es-419, yue.
    static func tag(_ code: String) -> String {
        let parts = code.split(separator: "-").map(String.init)
        guard let base = parts.first?.lowercased() else { return code }
        guard parts.count == 2 else { return base }
        return base + "-" + (parts[1].count == 4 ? parts[1].capitalized : parts[1].uppercased())
    }

    // MARK: The list

    private struct Stored: Codable { let fetched: Date; let codes: [String] }
    private static var file: URL { supportFolder.appendingPathComponent("languages.json") }
    private static let lock = NSLock()
    private static var stored: Stored? = {
        guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Stored.self, from: data),
              !saved.codes.isEmpty else { return nil }
        return saved
    }()

    /// Every language DeepL translates into.
    static var all: [String] { current()?.codes ?? builtIn }

    private static func current() -> Stored? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    private static func keep(_ fresh: Stored) {
        if let saved = try? JSONEncoder().encode(fresh) { try? saved.write(to: file, options: .atomic) }
        lock.lock(); defer { lock.unlock() }
        stored = fresh
    }

    static func contains(_ code: String) -> Bool { builtIn.contains(code) || all.contains(code) }

    /// Asks DeepL for its list with the first key that can be used, at most once a week; true when the list changed.
    static func refresh() async -> Bool {
        #if FIXTURE
        return false
        #else
        let last = current()
        if let last, Date().timeIntervalSince(last.fetched) < 7 * 24 * 60 * 60 { return false }
        guard let key = KeyPool.usable().first,
              let (data, response) = try? await session.data(for: KeyPool.request("languages?resource=translate_text", key: key, version: 3)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
        struct Entry: Decodable { let lang: String; let usable_as_target: Bool? }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return false }
        var codes = [String]()
        for entry in entries where entry.usable_as_target != false {
            let code = canonical(entry.lang.uppercased())
            if !codes.contains(code) { codes.append(code) }
        }
        // A list far shorter than the built-in one is more likely a fault than languages withdrawn.
        guard codes.count >= builtIn.count / 2 else { return false }
        keep(Stored(fetched: Date(), codes: codes))
        return codes != (last?.codes ?? builtIn)
        #endif
    }

    // MARK: Names

    /// The interface language, for names and their order.
    private static let shown = Locale(identifier: InterfaceLanguage.shown == "zh" ? "zh-Hans" : "en")

    private static func name(_ code: String, in locale: Locale) -> String? {
        locale.localizedString(forIdentifier: tag(code).replacingOccurrences(of: "-", with: "_"))
    }

    /// The language's name in the interface language. The four Twixt always named itself keep their names.
    static func name(_ code: String) -> String {
        switch code {
        case "ZH-HANS": L("Chinese (Simplified)")
        case "ZH-HANT": L("Chinese (Traditional)")
        case "EN-GB": L("English (UK)")
        case "EN-US": L("English (US)")
        default: name(code, in: shown) ?? code
        }
    }

    /// The language in its own words (Deutsch, 日本語, Español), when the interface calls it something else.
    static func ownName(_ code: String) -> String? {
        let base = String(tag(code).split(separator: "-")[0])
        guard let own = Locale(identifier: base).localizedString(forLanguageCode: base),
              own.compare(shown.localizedString(forLanguageCode: base) ?? "", options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame
        else { return nil }
        return own.prefix(1).uppercased() + own.dropFirst()
    }

    /// The codes in the order of their names, as the interface language sorts them (Chinese by pinyin).
    static func sorted(_ codes: [String]) -> [String] {
        let names = Dictionary(codes.map { ($0, name($0)) }, uniquingKeysWith: { first, _ in first })
        return codes.sorted {
            names[$0, default: $0].compare(names[$1, default: $1], options: .caseInsensitive, range: nil, locale: shown) == .orderedAscending
        }
    }

    // MARK: Search

    /// Letters and digits only, without case, accents or width: "Español (Latinoamérica)" is "espanollatinoamerica".
    static func fold(_ text: String) -> String {
        String(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber })
    }

    private static var words = [String: [String]]()
    /// What a search matches: the language's names in the interface, in English and in Chinese, its own name,
    /// the pinyin of its Chinese name with that pinyin's initials, and its code.
    private static func searchWords(_ code: String) -> [String] {
        if let known = words[code] { return known }
        let chinese = name(code, in: Locale(identifier: "zh-Hans")) ?? ""
        var found = [name(code), name(code, in: Locale(identifier: "en")) ?? "", chinese, ownName(code) ?? "", code]
        if let latin = chinese.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) {
            let syllables = latin.split { !$0.isLetter }
            found += [syllables.joined(), String(syllables.compactMap(\.first))]
        }
        let folded = found.map(fold).filter { !$0.isEmpty }
        words[code] = folded
        return folded
    }

    /// The codes a search finds, those with a name or code that starts with it first, each group in the given order.
    static func matching(_ query: String, in codes: [String]) -> [String] {
        let wanted = fold(query)
        guard !wanted.isEmpty else { return codes }
        var starting = [String](), containing = [String]()
        for code in codes {
            let found = searchWords(code)
            if found.contains(where: { $0.hasPrefix(wanted) }) { starting.append(code) }
            else if found.contains(where: { $0.contains(wanted) }) { containing.append(code) }
        }
        return starting + containing
    }

    // MARK: Choosing

    /// The languages macOS is set to, as DeepL codes, in the user's order. The global list is read, since
    /// an interface language picked in Settings replaces this app's own list.
    static func fromSystem() -> [String] {
        let global = CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication,
                                            kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
        var codes = [String]()
        for identifier in global ?? Locale.preferredLanguages {
            if let code = code(for: Locale(identifier: identifier).language), contains(code), !codes.contains(code) { codes.append(code) }
        }
        return codes
    }

    /// Where Spanish is Latin American Spanish.
    private static let latinAmerica: Set<String> = ["419", "AR", "BO", "CL", "CO", "CR", "CU", "DO", "EC", "GT", "HN", "MX",
                                                    "NI", "PA", "PE", "PR", "PY", "SV", "US", "UY", "VE"]

    /// The DeepL code for a system language: Chinese by its script or region; English, Portuguese, Spanish, French
    /// and German by region; Norwegian as Bokmål and Filipino as Tagalog.
    private static func code(for language: Locale.Language) -> String? {
        guard let base = language.languageCode?.identifier.uppercased() else { return nil }
        let region = language.region?.identifier ?? ""
        return switch base {
        case "ZH": language.script?.identifier == "Hant" || ["TW", "HK", "MO"].contains(region) ? "ZH-HANT" : "ZH-HANS"
        case "EN": region == "US" ? "EN-US" : "EN-GB"
        case "PT": region == "BR" ? "PT-BR" : "PT-PT"
        case "ES": latinAmerica.contains(region) ? "ES-419" : "ES"
        case "FR": region == "CA" ? "FR-CA" : "FR"
        case "DE": region == "CH" ? "DE-CH" : "DE"
        case "NO", "NN": "NB"
        case "FIL": "TL"
        default: base
        }
    }

    /// The first language whose family differs from code: from candidates, else from the usual ones.
    static func other(than code: String, from candidates: [String] = []) -> String {
        (candidates + usual + all).first { family($0) != family(code) }!
    }

    /// Text already in the reader's own language goes into the other one of the pair.
    static func target(for text: String, preferred: String, writing: String) -> String {
        // Check the original string locally. DeepL independently detects the source for its request.
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(1500)))
        guard let detected = recognizer.dominantLanguage?.rawValue,
              family(detected) == family(preferred) else { return preferred }
        return family(writing) != family(preferred) ? writing : other(than: preferred)
    }
}

/// The two languages every translation moves between, kept as files beside the keys:
/// "mine", and "target", the language of the people being written to.
enum LanguagePair {
    private static func file(_ name: String) -> URL { supportFolder.appendingPathComponent(name) }
    private static func read(_ name: String) -> String? {
        let value = (try? String(contentsOf: file(name), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return value.map(Language.canonical).flatMap { Language.contains($0) ? $0 : nil }
    }

    /// The saved choices first, then the languages macOS is set to.
    static func load() -> (mine: String, other: String) {
        let system = Language.fromSystem()
        let other = read("target")
        var mine = read("mine") ?? other.map { Language.other(than: $0, from: system) } ?? system.first ?? Language.usual[0]
        if let other, Language.family(other) == Language.family(mine) { mine = Language.other(than: other, from: system) }
        return (mine, other ?? Language.other(than: mine, from: system))
    }

    static func save(mine: String, other: String) {
        try? FileManager.default.createDirectory(at: supportFolder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        for (name, value) in [("mine", mine), ("target", other)] where read(name) != value {
            try? Data((value + "\n").utf8).write(to: file(name), options: .atomic)
        }
    }
}
