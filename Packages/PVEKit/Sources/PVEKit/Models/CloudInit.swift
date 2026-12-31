import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The VM 「Cloud-Init」 panel (`qemu/CloudInit.js`, `qemu/IPConfigEdit.js`, `qemu/SSHKey.js`).

/// One `ipconfigN` value: `ip=<CIDR|dhcp>,gw=<IPv4>,ip6=<CIDR|dhcp|auto>,gw6=<IPv6>`.
public struct CloudInitIPConfig: Sendable, Hashable {
    public enum Mode4: String, Sendable, Hashable, CaseIterable { case `static`, dhcp }
    public enum Mode6: String, Sendable, Hashable, CaseIterable { case `static`, dhcp, auto }

    public var mode4: Mode4 = .static
    public var ip = ""
    public var gateway = ""
    public var mode6: Mode6 = .static
    public var ip6 = ""
    public var gateway6 = ""

    public init() {}

    /// Parses a stored value; an empty or missing value is static with no addresses.
    public init(_ value: String?) {
        let list = PropertyList(value ?? "")
        if let raw = list["ip"] {
            if raw == "dhcp" { mode4 = .dhcp } else { ip = raw }
        }
        gateway = list["gw"] ?? ""
        if let raw = list["ip6"] {
            if let mode = Mode6(rawValue: raw), mode != .static { mode6 = mode } else { ip6 = raw }
        }
        gateway6 = list["gw6"] ?? ""
    }

    /// `PVE.Parser.printIPConfig`: non-empty `ip`, `gw`, `ip6`, `gw6` in that order. A gateway
    /// is only written in static mode (the WebUI disables the field otherwise).
    public var string: String {
        var parts: [String] = []
        func add(_ key: String, _ value: String) {
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { parts.append("\(key)=\(trimmed)") }
        }
        if mode4 == .static {
            add("ip", ip)
            add("gw", gateway)
        } else {
            add("ip", mode4.rawValue)
        }
        if mode6 == .static {
            add("ip6", ip6)
            add("gw6", gateway6)
        } else {
            add("ip6", mode6.rawValue)
        }
        return parts.joined(separator: ",")
    }

    /// Problems in display order; empty when valid.
    public var problems: [String] {
        var result: [String] = []
        let ip = ip.trimmingCharacters(in: .whitespaces)
        let gateway = gateway.trimmingCharacters(in: .whitespaces)
        let ip6 = ip6.trimmingCharacters(in: .whitespaces)
        let gateway6 = gateway6.trimmingCharacters(in: .whitespaces)
        if mode4 == .static {
            if !ip.isEmpty && !WizardValidation.isIPv4CIDR(ip) { result.append("IPv4 地址需要 CIDR 格式，例如 192.168.1.10/24。") }
            if !gateway.isEmpty && !WizardValidation.isIPv4(gateway) { result.append("IPv4 网关格式不正确。") }
        }
        if mode6 == .static {
            if !ip6.isEmpty && !WizardValidation.isIPv6CIDR(ip6) { result.append("IPv6 地址需要 CIDR 格式。") }
            if !gateway6.isEmpty && !WizardValidation.isIPv6(gateway6) { result.append("IPv6 网关格式不正确。") }
        }
        return result
    }

    /// Writes `key`, or deletes it when nothing is set (like the WebUI).
    public func apply(key: String, to patch: inout ConfigPatch) {
        let value = string
        if value.isEmpty { patch.delete(key) } else { patch.set(key, value) }
    }
}

/// `sshkeys` is stored URL-encoded (`encodeURIComponent`), one OpenSSH key per line.
public enum CloudInitSSHKeys {
    /// Characters `encodeURIComponent` leaves alone.
    static let unreserved: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return set
    }()

    public static func decode(_ value: String?) -> String {
        guard let value else { return "" }
        return value.removingPercentEncoding ?? value
    }

    public static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text
    }

    /// The text to submit: trimmed (the WebUI means to but drops the result), CRLF folded to LF,
    /// or nil when empty (then `sshkeys` is deleted).
    public static func normalized(_ text: String) -> String? {
        let trimmed = text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 1-based numbers of the non-empty lines that are not public keys.
    public static func invalidLines(_ text: String) -> [Int] {
        text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
            .enumerated()
            .compactMap { index, line in
                let line = line.trimmingCharacters(in: .whitespaces)
                return line.isEmpty || WizardValidation.isSSHKey(line) ? nil : index + 1
            }
    }

    /// Display: each key's comment (the key type when it has none), 「（带选项）」 when it carries
    /// options, the raw line when it can't be parsed.
    public static func display(_ value: String?) -> [String] {
        decode(value).split(separator: "\n").compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return nil }
            guard let key = SSHPublicKey(line) else { return line }
            let name = key.comment ?? key.type
            return key.options == nil ? name : "\(name)（带选项）"
        }
    }
}

/// `PVE.Parser.parseSSHKey`: `[options] type key [comment]`.
public struct SSHPublicKey: Sendable, Hashable {
    public var options: String?
    public var type: String
    public var key: String
    public var comment: String?

    public init?(_ line: String) {
        let pattern = #"^(?:((?:[^\s"]|"(?:\\.|[^"\\])*")+)\s+)?(\S+)\s+(\S+)(?:\s+(.*))?$"#
        let typePattern = #"^(?:(?:sk-)?(?:ssh-(?:dss|rsa|ed25519)|ecdsa-sha2-nistp\d+)(?:@(?:[a-z0-9_-]+\.)+[a-z]{2,})?)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        guard let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
        func group(_ index: Int) -> String? {
            guard let range = Range(match.range(at: index), in: line) else { return nil }
            return String(line[range])
        }
        let first = group(1), second = group(2), third = group(3), fourth = group(4)
        if let first, WizardValidation.matches(first, typePattern), let second {
            // No options: the first group is the type, the comment is everything after the key.
            type = first
            key = second
            let rest = [third, fourth].compactMap { $0 }.joined(separator: " ")
            comment = rest.isEmpty ? nil : rest
        } else if let second, WizardValidation.matches(second, typePattern), let third {
            options = first
            type = second
            key = third
            comment = fourth.flatMap { $0.isEmpty ? nil : $0 }
        } else {
            return nil
        }
    }
}

/// Rows of the Cloud-Init panel, read from the pending config.
public enum CloudInit {
    /// The `ide|scsi|sata<N>` drive holding `vm-<vmid>-cloudinit`, if any.
    public static func drive(_ config: GuestConfigState, vmid: Int) -> (key: String, value: String)? {
        config.entries.keys.sorted().compactMap { key -> (String, String)? in
            guard key.range(of: #"^(ide|scsi|sata)\d+$"#, options: .regularExpression) != nil,
                  let value = config[key],
                  value.contains("vm-\(vmid)-cloudinit") else { return nil }
            return (key, value)
        }.first
    }

    /// One row per network device or `ipconfigN` (the WebUI's `multiKey`), in index order.
    public static func interfaces(_ config: GuestConfigState) -> [Int] {
        let indices = config.entries.keys.compactMap { key -> Int? in
            for prefix in ["net", "ipconfig"] where key.hasPrefix(prefix) {
                if let index = Int(key.dropFirst(prefix.count)), (0...31).contains(index) { return index }
            }
            return nil
        }
        return Set(indices).sorted()
    }

    /// `ciupgrade` (default on); unchecked writes `0`.
    public static func upgrade(_ config: GuestConfigState) -> Bool { config.bool("ciupgrade", default: true) }

    /// Keys the panel's 「移除」 accepts (`never_delete` rows excluded; the password only when set).
    public static func canRemove(_ key: String, config: GuestConfigState) -> Bool {
        switch key {
        case "ciuser", "searchdomain", "nameserver", "sshkeys": return false
        case "cipassword": return !(config["cipassword"] ?? "").isEmpty
        case "ciupgrade": return config["ciupgrade"] != nil
        default: return key.hasPrefix("ipconfig") && config[key] != nil
        }
    }

    /// The privilege the server checks: `ci*` and `sshkeys` need VM.Config.Cloudinit, the
    /// address and DNS keys VM.Config.Network.
    public static func privilege(for key: String) -> Privilege {
        key.hasPrefix("ci") || key == "sshkeys" ? .vmConfigCloudinit : .vmConfigNetwork
    }
}

// MARK: Requests

extension PVEClient {
    /// 「重新生成镜像」: `PUT /nodes/{node}/qemu/{vmid}/cloudinit`.
    public func regenerateCloudInit(_ guest: GuestRef) async throws {
        let path = PathBuilder.path("nodes", guest.node, "qemu", String(guest.vmid), "cloudinit")
        _ = try await request(.put, path, form: [], as: JSONValue?.self)
    }
}
