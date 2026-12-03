import CryptoKit
import Foundation

/// DeepL keys: "keys" (one per line, readable only by this user) and "resting", in Twixt's own folder. Keys are
/// used in the order they were added. One that answers 403 or 456 rests for a day, since free quotas renew on
/// each account's own date; "resting" holds only a short hash of it.
enum KeyPool {
    static let rest: TimeInterval = 24 * 60 * 60
    private static var keysFile: URL { supportFolder.appendingPathComponent("keys") }
    private static var restingFile: URL { supportFolder.appendingPathComponent("resting") }

    static func id(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Free keys end in ":fx" and go to DeepL's free API.
    static func isFree(_ key: String) -> Bool { key.hasSuffix(":fx") }

    /// A request to DeepL's API (path: "translate", "usage", or with version 3 "languages?…") with the key.
    static func request(_ path: String, key: String, version: Int = 2) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://" + (isFree(key) ? "api-free.deepl.com" : "api.deepl.com") + "/v\(version)/" + path)!)
        request.setValue("DeepL-Auth-Key " + key, forHTTPHeaderField: "Authorization")
        return request
    }

    static func keys() -> [String] {
        let text = (try? String(contentsOf: keysFile, encoding: .utf8)) ?? ""
        return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Written to a private temporary file first, so the list is never readable by others or half written.
    static func save(_ keys: [String]) throws {
        try FileManager.default.createDirectory(at: supportFolder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let staged = supportFolder.appendingPathComponent(".keys-" + UUID().uuidString)
        guard FileManager.default.createFile(atPath: staged.path, contents: Data((keys.joined(separator: "\n") + "\n").utf8),
                                             attributes: [.posixPermissions: 0o600]) else {
            throw ReaderError(message: L("Couldn't save the keys"))
        }
        guard rename(staged.path, keysFile.path) == 0 else {
            try? FileManager.default.removeItem(at: staged)
            throw ReaderError(message: L("Couldn't save the keys"))
        }
    }

    static func restingSince() -> [String: Date] {
        var since = [String: Date]()
        let text = (try? String(contentsOf: restingFile, encoding: .utf8)) ?? ""
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\t")
            if parts.count == 2, let seconds = Double(parts[1]) { since[String(parts[0])] = Date(timeIntervalSince1970: seconds) }
        }
        return since
    }

    static func isResting(_ key: String, since: [String: Date]) -> Bool {
        guard let date = since[id(key)] else { return false }
        return Date().timeIntervalSince(date) < rest
    }

    static func setResting(_ key: String) {
        var since = restingSince().filter { Date().timeIntervalSince($0.value) < rest }
        since[id(key)] = Date()
        let text = since.map { "\($0.key)\t\(Int($0.value.timeIntervalSince1970))\n" }.joined()
        try? Data(text.utf8).write(to: restingFile, options: .atomic)
    }

    static func usable() -> [String] {
        let since = restingSince()
        return keys().filter { !isResting($0, since: since) }
    }

    enum Usage: Equatable {
        case counted(used: Int, limit: Int)
        case rejected
        case unreachable
    }

    static func usage(of key: String) async -> Usage {
        #if FIXTURE
        if key.hasPrefix("good") { return .counted(used: 1_200, limit: 500_000) }
        if key.hasPrefix("spent") { return .counted(used: 500_000, limit: 500_000) }
        return .rejected
        #else
        guard let (data, response) = try? await session.data(for: request("usage", key: key)),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .unreachable }
        if status == 403 { return .rejected }
        struct Counts: Decodable { let character_count: Int; let character_limit: Int }
        guard status == 200, let counts = try? JSONDecoder().decode(Counts.self, from: data) else { return .unreachable }
        return .counted(used: counts.character_count, limit: counts.character_limit)
        #endif
    }

    /// "••••3f9a:fx": enough to tell keys apart.
    static func masked(_ key: String) -> String {
        let free = isFree(key)
        let body = free ? String(key.dropLast(3)) : key
        return "••••" + body.suffix(4) + (free ? ":fx" : "")
    }
}

/// A key that cannot take this request; the pool moves on to the next key.
struct KeyRejected: Error { let reason: ReaderError }
