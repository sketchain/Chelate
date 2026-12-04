import Foundation

/// An editable property string (`head,key=value,…`) that keeps unknown keys and their order, so
/// editing one option of `net0` or `scsi0` does not drop the others.
///
/// `head` is the leading value without a key: the volume of a disk (`local-lvm:vm-100-disk-0`),
/// `1` of `agent: 1,fstrim_cloned_disks=1`, `std` of `vga: std,memory=32` …
public struct PropertyList: Sendable, Hashable {
    public struct Pair: Sendable, Hashable {
        public var key: String
        public var value: String
    }

    public var head: String?
    public private(set) var pairs: [Pair]

    public init(head: String? = nil, pairs: [(String, String)] = []) {
        self.head = head
        self.pairs = pairs.map { Pair(key: $0.0, value: $0.1) }
    }

    public init(_ string: String) {
        var head: String?
        var pairs: [Pair] = []
        for part in string.split(separator: ",", omittingEmptySubsequences: true) {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            if let eq = trimmed.firstIndex(of: "=") {
                pairs.append(Pair(key: String(trimmed[..<eq]), value: String(trimmed[trimmed.index(after: eq)...])))
            } else if head == nil, pairs.isEmpty {
                head = trimmed
            }
        }
        self.head = head
        self.pairs = pairs
    }

    /// Value of `key`. Setting nil (or an empty string) removes the key; setting a new key
    /// appends it.
    public subscript(key: String) -> String? {
        get { pairs.first { $0.key == key }?.value }
        set {
            if let newValue, !newValue.isEmpty {
                if let index = pairs.firstIndex(where: { $0.key == key }) {
                    pairs[index].value = newValue
                } else {
                    pairs.append(Pair(key: key, value: newValue))
                }
            } else {
                pairs.removeAll { $0.key == key }
            }
        }
    }

    /// `1`/`on`/`yes`/`true` → true, `0`/`off`/`no`/`false` → false, missing → nil.
    public func bool(_ key: String) -> Bool? {
        guard let value = self[key]?.lowercased() else { return nil }
        switch value {
        case "1", "on", "yes", "true": return true
        case "0", "off", "no", "false": return false
        default: return nil
        }
    }

    /// Writes `1`, or removes the key when the value equals `defaultValue` (PVE omits defaults).
    public mutating func setBool(_ key: String, _ value: Bool, default defaultValue: Bool) {
        self[key] = value == defaultValue ? nil : (value ? "1" : "0")
    }

    public func int(_ key: String) -> Int? { self[key].flatMap { Int($0) } }

    public var isEmpty: Bool { (head ?? "").isEmpty && pairs.isEmpty }

    public var string: String {
        var parts: [String] = []
        if let head, !head.isEmpty { parts.append(head) }
        parts += pairs.map { "\($0.key)=\($0.value)" }
        return parts.joined(separator: ",")
    }
}

/// A change of a guest's config: keys to set, keys to delete, pending changes to revert, and
/// the digest of the config it was made from (the server rejects it when the config changed in
/// between).
public struct ConfigPatch: Sendable, Hashable {
    public private(set) var values: [String: String] = [:]
    public private(set) var deletes: [String] = []
    public private(set) var reverts: [String] = []
    public var digest: String?
    /// Only used by a few dialogs (`force` delete of a disk on CTs …).
    public var extra: [String: String] = [:]

    public init(digest: String? = nil) {
        self.digest = digest
    }

    /// Sets `key`; nil or an empty string deletes it.
    public mutating func set(_ key: String, _ value: String?) {
        if let value, !value.isEmpty {
            values[key] = value
            deletes.removeAll { $0 == key }
        } else {
            values[key] = nil
            if !deletes.contains(key) { deletes.append(key) }
        }
    }

    public mutating func set(_ key: String, _ value: Int?) { set(key, value.map(String.init)) }

    /// Sets `key` to `value` even when it is empty (`boot=` with no boot device).
    public mutating func setAllowingEmpty(_ key: String, _ value: String) {
        values[key] = value
        deletes.removeAll { $0 == key }
    }

    /// Sets `1`/`0`, or deletes the key when the value is the schema default.
    public mutating func set(_ key: String, _ value: Bool, default defaultValue: Bool) {
        set(key, value == defaultValue ? nil : (value ? "1" : "0"))
    }

    public mutating func delete(_ key: String) { set(key, nil as String?) }

    public mutating func revert(_ key: String) {
        if !reverts.contains(key) { reverts.append(key) }
    }

    public var isEmpty: Bool { values.isEmpty && deletes.isEmpty && reverts.isEmpty }

    /// Form parameters in a stable order: values by key, then `delete`, `revert`, `digest`.
    public var parameters: [(String, String)] {
        var result = values.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { ($0, values[$0]!) }
        result += extra.keys.sorted().map { ($0, extra[$0]!) }
        if !deletes.isEmpty { result.append(("delete", deletes.joined(separator: ","))) }
        if !reverts.isEmpty { result.append(("revert", reverts.joined(separator: ","))) }
        if let digest, !digest.isEmpty { result.append(("digest", digest)) }
        return result
    }

    /// Merges another patch into this one (the other one wins on conflicts).
    public mutating func merge(_ other: ConfigPatch) {
        for (key, value) in other.values { set(key, value) }
        for key in other.deletes { delete(key) }
        for key in other.reverts { revert(key) }
        for (key, value) in other.extra { extra[key] = value }
        if other.digest != nil { digest = other.digest }
    }
}

/// `PUT`/`POST /nodes/{node}/{qemu|lxc}/{vmid}/config` with a `ConfigPatch`.
///
/// The generated `PutNodesQemuConfig`/`PutNodesLxcConfig` carry one typed property per schema
/// key; editors here work on raw keys (`net1`, `mp2`, `unused0`), so the patch is sent as-is.
/// `POST` (VM only) runs the update as a task and answers with its UPID: the WebUI uses it when
/// the update may allocate a disk.
public struct GuestConfigUpdate: PVEAPIRequest, Sendable {
    public typealias Response = String?

    public enum Mode: Sendable { case sync, async }

    public static var method: HTTPMethod { .put }
    public static let pathTemplate = "/nodes/{node}/{type}/{vmid}/config"
    public static let schemaName = "update_config"

    public var guest: GuestRef
    public var patch: ConfigPatch

    public init(guest: GuestRef, patch: ConfigPatch) {
        self.guest = guest
        self.patch = patch
    }

    public var path: String { PathBuilder.path("nodes", guest.node, guest.type.rawValue, String(guest.vmid), "config") }
    public var parameters: [(String, String)] { patch.parameters }
}

extension PVEClient {
    /// Applies a config patch. With `.async` (VMs only) the server runs it as a task and the
    /// UPID is returned; otherwise nil.
    @discardableResult
    public func updateConfig(_ guest: GuestRef, _ patch: ConfigPatch, mode: GuestConfigUpdate.Mode = .sync) async throws -> String? {
        let request = GuestConfigUpdate(guest: guest, patch: patch)
        if mode == .async, guest.type == .qemu {
            return try await self.request(.post, request.path, form: request.parameters, as: String?.self)
        }
        _ = try await self.request(.put, request.path, form: request.parameters, as: JSONValue?.self)
        return nil
    }
}
