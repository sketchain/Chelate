import Foundation

/// A guest's config as the 「选项」/「硬件」 pages show it: every key of
/// `GET /nodes/{node}/{type}/{vmid}/pending` with its current and pending value, plus the digest
/// editors send back.
///
/// Editors work on the value with pending changes applied (the WebUI's edit windows load the
/// config without `current=1`).
public struct GuestConfigState: Sendable, Hashable {
    public var type: GuestType
    public private(set) var entries: [String: PendingEntry]

    public init(type: GuestType, pending: [PendingEntry]) {
        self.type = type
        entries = Dictionary(pending.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The config digest (`digest` is one of the pending rows).
    public var digest: String? { entries["digest"]?.value }

    /// Value after pending changes (nil when unset or pending delete).
    public subscript(key: String) -> String? { entries[key]?.effective }

    /// Value as running now.
    public func current(_ key: String) -> String? { entries[key]?.value }

    public func pending(_ key: String) -> String? { entries[key]?.pending }

    public func isPending(_ key: String) -> Bool { entries[key]?.hasPendingChange ?? false }
    public func isPendingDelete(_ key: String) -> Bool { entries[key]?.delete ?? false }
    /// Added since the last start (no current value yet).
    public func isPendingAdd(_ key: String) -> Bool {
        guard let entry = entries[key] else { return false }
        return entry.value == nil && entry.pending != nil
    }

    /// Whether any of `keys` has a pending change.
    public func anyPending(_ keys: [String]) -> Bool { keys.contains { isPending($0) } }

    public func bool(_ key: String, default defaultValue: Bool) -> Bool {
        guard let value = self[key]?.lowercased() else { return defaultValue }
        switch value {
        case "1", "on", "yes", "true": return true
        case "0", "off", "no", "false": return false
        default: return defaultValue
        }
    }

    public func int(_ key: String) -> Int? { self[key].flatMap { Int($0) } }

    /// Keys present (current or pending) matching `pattern`, in natural order.
    public func keys(matching pattern: String) -> [String] {
        entries.keys
            .filter { $0.range(of: pattern, options: .regularExpression) != nil }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Whether `key` is taken, counting pending additions (a pending delete still occupies it).
    public func isUsed(_ key: String) -> Bool { entries[key] != nil && (entries[key]?.value != nil || entries[key]?.pending != nil) }

    /// First free `<prefix>N` with N in `range`.
    public func firstFree(_ prefix: String, in range: ClosedRange<Int>) -> String? {
        range.lazy.map { "\(prefix)\($0)" }.first { !isUsed($0) }
    }

    public func count(_ pattern: String) -> Int { keys(matching: pattern).filter(isUsed).count }

    /// A patch based on this config's digest.
    public func patch() -> ConfigPatch { ConfigPatch(digest: digest) }
}
