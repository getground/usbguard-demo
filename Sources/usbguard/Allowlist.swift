import Foundation

struct AllowEntry: Codable {
    let id: String
    let name: String
    let addedAt: Date
}

/// JSON allowlist stored in a root-owned location so standard users can read but not edit it.
/// The file is re-read on every decision, so changes take effect without restarting `run`.
enum Allowlist {
    static let directory = URL(fileURLWithPath: "/Library/Application Support/USBGuard", isDirectory: true)
    static let file = directory.appendingPathComponent("allowlist.json")

    static func load() -> [AllowEntry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // Fail closed: an unreadable/corrupt file means "nothing is allowed".
        return (try? decoder.decode([AllowEntry].self, from: data)) ?? []
    }

    static func save(_ entries: [AllowEntry]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o755])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(entries).write(to: file, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
    }

    /// Exact match on "vvvv:pppp:serial", or a wildcard entry "vvvv:pppp:*" matching any serial.
    static func matches(entryID: String, deviceID: String) -> Bool {
        let e = entryID.lowercased(), d = deviceID.lowercased()
        if e == d { return true }
        if e.hasSuffix(":*") { return d.hasPrefix(String(e.dropLast())) }
        return false
    }

    static func entry(for deviceID: String) -> AllowEntry? {
        load().first { matches(entryID: $0.id, deviceID: deviceID) }
    }

    static func isAllowed(_ deviceID: String) -> Bool { entry(for: deviceID) != nil }
}
