import Foundation

// Read only the public App Group names from our own embedded Mach-O signatures.
// This does not validate a signature or grant any permission. Unknown formats
// are reported as unreadable, never as a missing entitlement.
enum SigningGroups {
    // A signer may prefix or suffix Prism's identifier. Never select an
    // unrelated group merely because it also appears in both signatures.
    static func prismCandidates(configured: String, hostID: String, app: [String], keyboard: [String]) -> [String] {
        let common = Set(app).intersection(keyboard)
        let identifiers = [String(configured.dropFirst("group.".count)), hostID].filter { !$0.isEmpty }
        return common.filter { group in
            guard group.hasPrefix("group."), group != configured else { return false }
            let body = "." + group.dropFirst("group.".count) + "."
            return identifiers.contains { body.range(of: "." + $0 + ".") != nil }
        }.sorted()
    }
    static func profileHints(_ data: Data) -> [String] {
        guard data.count < 2_000_000,
              let start = data.range(of: Data("<plist".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else { return [] }
        return groups.filter { $0.hasPrefix("group.") && !$0.contains("*") }
    }
    static func read(_ data: Data) throws -> [String] {
        func word(_ offset: Int, big: Bool = false) throws -> Int {
            guard offset >= 0, offset <= data.count - 4 else { throw AuditError.unreadable }
            let bytes = Array(data[offset..<offset + 4])
            let ordered = big ? bytes : bytes.reversed().map { $0 }
            return ordered.reduce(0) { ($0 << 8) | Int($1) }
        }
        guard data.count >= 32, try word(0) == 0xfeedfacf else { throw AuditError.unreadable }
        let count = try word(16), length = try word(20)
        guard count <= 4096, length <= data.count - 32 else { throw AuditError.unreadable }
        var command = 32
        for _ in 0..<count {
            let kind = try word(command), size = try word(command + 4)
            guard size >= 8, size <= 32 + length - command else { throw AuditError.unreadable }
            if kind == 0x1d {
                guard size >= 16 else { throw AuditError.unreadable }
                let start = try word(command + 8), capacity = try word(command + 12)
                guard start >= 0, capacity >= 12, start <= data.count - capacity,
                      try word(start, big: true) == 0xfade0cc0 else { throw AuditError.unreadable }
                let total = try word(start + 4, big: true), blobs = try word(start + 8, big: true)
                guard total >= 12, total <= capacity, blobs <= (total - 12) / 8 else { throw AuditError.unreadable }
                for index in 0..<blobs {
                    let slot = try word(start + 12 + index * 8, big: true)
                    if slot != 5 { continue }
                    let offset = try word(start + 16 + index * 8, big: true)
                    guard offset >= 12 + blobs * 8, offset <= total - 8 else { throw AuditError.unreadable }
                    let header = start + offset
                    guard try word(header, big: true) == 0xfade7171 else { throw AuditError.unreadable }
                    let bytes = try word(header + 4, big: true)
                    guard bytes >= 8, bytes <= total - offset else { throw AuditError.unreadable }
                    let payload = data.subdata(in: header + 8..<header + bytes)
                    guard let plist = try PropertyListSerialization.propertyList(from: payload, format: nil) as? [String: Any] else { throw AuditError.unreadable }
                    guard let value = plist["com.apple.security.application-groups"] else { return [] }
                    guard let groups = value as? [String], groups.count <= 100 else { throw AuditError.unreadable }
                    return groups
                }
                throw AuditError.unreadable
            }
            command += size
        }
        throw AuditError.unreadable
    }
    enum AuditError: Error { case unreadable }
}
