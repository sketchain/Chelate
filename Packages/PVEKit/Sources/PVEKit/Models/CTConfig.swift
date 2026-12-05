import Foundation

// MARK: Options

/// `features` of a container (`FeaturesEdit.js`). Keys the form doesn't know (`force_rw_sys`,
/// other `mount=` types) are kept, unlike the WebUI.
public struct CTFeatures: Sendable, Hashable {
    public var list: PropertyList

    public init(_ value: String?) {
        list = PropertyList(value ?? "")
        // A bare first value is not valid for features; keep it as a pair-less head anyway.
    }

    private func flag(_ key: String) -> Bool { list.bool(key) ?? false }
    private mutating func setFlag(_ key: String, _ value: Bool) { list[key] = value ? "1" : nil }

    public var nesting: Bool { get { flag("nesting") } set { setFlag("nesting", newValue) } }
    public var keyctl: Bool { get { flag("keyctl") } set { setFlag("keyctl", newValue) } }
    public var fuse: Bool { get { flag("fuse") } set { setFlag("fuse", newValue) } }
    public var mknod: Bool { get { flag("mknod") } set { setFlag("mknod", newValue) } }

    public var mounts: [String] {
        get { (list["mount"] ?? "").split(whereSeparator: { $0 == ";" || $0 == " " }).map(String.init) }
        set { list["mount"] = newValue.isEmpty ? nil : newValue.joined(separator: ";") }
    }

    private func mount(_ type: String) -> Bool { mounts.contains(type) }
    private mutating func setMount(_ type: String, _ value: Bool) {
        var current = mounts.filter { $0 != type }
        if value { current.append(type) }
        mounts = current
    }

    public var nfs: Bool { get { mount("nfs") } set { setMount("nfs", newValue) } }
    public var cifs: Bool { get { mount("cifs") } set { setMount("cifs", newValue) } }

    /// nil when nothing is set (the key is then deleted).
    public var string: String? { list.isEmpty ? nil : list.string }

    /// Keys whose change needs root@pam on this container (everything but `nesting`, and on
    /// privileged containers even that).
    public static func changedKeys(_ old: CTFeatures, _ new: CTFeatures) -> Set<String> {
        var keys = Set(old.list.pairs.map(\.key)).union(new.list.pairs.map(\.key))
        keys = keys.filter { old.list[$0] != new.list[$0] }
        return keys
    }

    /// Whether a non-root user may save this change: only `nesting`, on an unprivileged CT.
    public static func allowedForNonRoot(_ old: CTFeatures, _ new: CTFeatures, unprivileged: Bool) -> Bool {
        let changed = changedKeys(old, new)
        return changed.isEmpty || (unprivileged && changed == ["nesting"])
    }
}

/// One `name=value` of `env` (`\0`-separated). Split at the first `=` (the WebUI drops the
/// rest of a value that contains `=`).
public struct CTEnvVariable: Sendable, Hashable, Identifiable {
    public var id = UUID()
    public var name: String
    public var value: String

    public init(name: String = "", value: String = "") {
        self.name = name
        self.value = value
    }

    public static func parse(_ env: String?) -> [CTEnvVariable] {
        (env ?? "").split(separator: "\0").compactMap { item in
            guard let eq = item.firstIndex(of: "=") else { return CTEnvVariable(name: String(item)) }
            return CTEnvVariable(name: String(item[..<eq]), value: String(item[item.index(after: eq)...]))
        }
    }

    /// nil when no variable has a name (the key is then deleted).
    public static func string(_ variables: [CTEnvVariable]) -> String? {
        let items = variables.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { "\($0.name.trimmingCharacters(in: .whitespaces))=\($0.value)" }
        return items.isEmpty ? nil : items.joined(separator: "\0")
    }

    /// Backend: names are `\w+`.
    public var isValidName: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return value.isEmpty }
        return WizardValidation.matches(trimmed, #"^\w+$"#)
    }

    /// Display of the row: `A=1 B=2`.
    public static func display(_ env: String?) -> String? {
        guard let env, !env.isEmpty else { return nil }
        return env.replacingOccurrences(of: "\0", with: " ")
    }
}

public enum CTOptionRules {
    public static let consoleModes: [(String, String)] = [
        ("__default__", "默认 (tty)"), ("tty", "/dev/tty[X]"), ("console", "/dev/console"), ("shell", "shell"),
    ]

    /// Entry points may not contain control characters other than tab.
    public static func isValidEntrypoint(_ value: String) -> Bool {
        !value.unicodeScalars.contains { scalar in
            (scalar.value < 0x20 && scalar.value != 0x09) || scalar.value == 0x7F
        }
    }

    /// `nameserver` is submitted space-separated.
    public static func normalizeNameservers(_ value: String) -> String {
        value.split(whereSeparator: { $0 == " " || $0 == "," || $0 == ";" }).joined(separator: " ")
    }

    /// Each entry an IPv4/IPv6 address, optionally with `%iface`.
    public static func isValidNameservers(_ value: String) -> Bool {
        let items = normalizeNameservers(value).split(separator: " ")
        return items.allSatisfy { item in
            let address = item.split(separator: "%", maxSplits: 1).first.map(String.init) ?? ""
            return WizardValidation.isIPv4(address) || WizardValidation.isIPv6(address)
        }
    }

    public static func isValidSearchDomains(_ value: String) -> Bool {
        value.split(whereSeparator: { $0 == " " || $0 == "," || $0 == ";" }).allSatisfy { WizardValidation.isDNSName(String($0)) }
    }
}

// MARK: Resources

public enum CTDeviceKind: String, Sendable, Hashable {
    case rootfs, mountPoint, unused, device
}

/// A row of the CT 「资源」 volumes: rootfs, `mpN`, `unusedN`, `devN`.
public struct CTVolume: Sendable, Hashable, Identifiable {
    public var id: String { key }
    public var key: String
    public var kind: CTDeviceKind
    public var value: String
    public var state: VMDevice.State

    public var volume: String { value.split(separator: ",").first.map(String.init) ?? value }

    /// `volume` mounts are `storage:volname`; bind mounts are an absolute host path; devices
    /// are `/dev/…`.
    public var isVolumeType: Bool {
        kind == .unused || (!volume.hasPrefix("/") && volume.contains(":"))
    }

    public var title: String {
        switch kind {
        case .rootfs: return "根磁盘"
        case .mountPoint: return "挂载点 (\(key))"
        case .unused: return "未使用的磁盘 \(key.dropFirst("unused".count))"
        case .device: return "设备 (\(key))"
        }
    }

    public var number: Int? { Int(key.drop { !$0.isNumber }) }
}

public enum CTResources {
    public static func kind(key: String) -> CTDeviceKind? {
        if key == "rootfs" { return .rootfs }
        if WizardValidation.matches(key, #"^mp\d+$"#) { return .mountPoint }
        if WizardValidation.matches(key, #"^unused\d+$"#) { return .unused }
        if WizardValidation.matches(key, #"^dev\d+$"#) { return .device }
        return nil
    }

    private static let order: [CTDeviceKind] = [.rootfs, .mountPoint, .unused, .device]

    public static func volumes(_ config: GuestConfigState) -> [CTVolume] {
        config.entries.values.compactMap { entry -> CTVolume? in
            guard let kind = kind(key: entry.key) else { return nil }
            let state: VMDevice.State
            if config.isPendingDelete(entry.key) { state = .deleted }
            else if config.isPendingAdd(entry.key) { state = .added }
            else if config.isPending(entry.key) { state = .changed }
            else { state = .applied }
            guard let value = entry.pending ?? entry.value else { return nil }
            return CTVolume(key: entry.key, kind: kind, value: value, state: state)
        }
        .sorted { a, b in
            let ka = order.firstIndex(of: a.kind)!, kb = order.firstIndex(of: b.kind)!
            if ka != kb { return ka < kb }
            return (a.number ?? 0) < (b.number ?? 0)
        }
    }

    /// `cores` row: number or 无限制, plus `[cpulimit=N]` `[cpuunits=N]`.
    public static func coresDisplay(_ config: GuestConfigState) -> String {
        var text = config["cores"] ?? "无限制"
        if let limit = config["cpulimit"], limit != "0" { text += " [cpulimit=\(limit)]" }
        if let units = config["cpuunits"] { text += " [cpuunits=\(units)]" }
        return text
    }

    public static func mibDisplay(_ value: String?, default defaultValue: Int) -> String {
        let mib = value.flatMap { Int($0) } ?? defaultValue
        return ByteFormat.string(Double(mib) * 1024 * 1024)
    }
}

/// An existing `rootfs`/`mpN` or an attached unused volume, editable without dropping `size`,
/// `shared` or unknown keys.
public struct CTMountPoint: Sendable, Hashable {
    public var list: PropertyList
    public let isRoot: Bool

    public init(key: String, value: String) {
        isRoot = key == "rootfs"
        list = PropertyList(value)
        if list.head == nil, let volume = list["volume"] { list.head = volume; list["volume"] = nil }
    }

    /// Attaching `unusedN`: the volume alone.
    public init(attaching volume: String) {
        isRoot = false
        list = PropertyList(head: volume)
        list["backup"] = "1"
    }

    public var volume: String { list.head ?? "" }
    public var isVolumeType: Bool { !volume.hasPrefix("/") && volume.contains(":") }
    public var availableMountOptions: [String] { isRoot ? CTMountDraft.rootMountOptions : CTMountDraft.mountPointOptions }

    private func flag(_ key: String) -> Bool { list.bool(key) ?? false }
    private mutating func setFlag(_ key: String, _ value: Bool) { list[key] = value ? "1" : nil }

    public var path: String { get { list["mp"] ?? "" } set { list["mp"] = newValue.trimmingCharacters(in: .whitespaces) } }
    public var backup: Bool { get { flag("backup") } set { setFlag("backup", newValue) } }
    public var quota: Bool { get { flag("quota") } set { setFlag("quota", newValue) } }
    public var readOnly: Bool { get { flag("ro") } set { setFlag("ro", newValue) } }
    public var keepAttributes: Bool { get { flag("keepattrs") } set { setFlag("keepattrs", newValue) } }
    /// Inverted: on = `replicate=0`.
    public var skipReplication: Bool {
        get { list.bool("replicate") == false }
        set { list["replicate"] = newValue ? "0" : nil }
    }
    /// nil = default.
    public var acl: Bool? {
        get { list.bool("acl") }
        set { list["acl"] = newValue.map { $0 ? "1" : "0" } }
    }
    public var mountOptions: [String] {
        get { (list["mountoptions"] ?? "").split(separator: ";").map(String.init) }
        set { list["mountoptions"] = newValue.isEmpty ? nil : newValue.joined(separator: ";") }
    }
    public var size: String? { list["size"] }

    public var string: String { list.string }

    public var isValid: Bool { isRoot || path.hasPrefix("/") }
}

/// `netN` of a container (`printLxcNetwork`), keeping `trunks`, `type` and unknown keys.
public struct CTNetDevice: Sendable, Hashable {
    public var list: PropertyList

    public init(_ value: String?) {
        list = PropertyList(value ?? "")
        if let head = list.head, list["name"] == nil { list["name"] = head }
        list.head = nil
    }

    /// New interface: firewall on, like the WebUI.
    public init(name: String, bridge: String) {
        list = PropertyList()
        list["name"] = name
        list["bridge"] = bridge
        list["firewall"] = "1"
    }

    private func flag(_ key: String) -> Bool { list.bool(key) ?? false }
    private mutating func setFlag(_ key: String, _ value: Bool) { list[key] = value ? "1" : nil }

    public var name: String { get { list["name"] ?? "" } set { list["name"] = newValue.trimmingCharacters(in: .whitespaces) } }
    public var bridge: String { get { list["bridge"] ?? "" } set { list["bridge"] = newValue } }
    public var mac: String { get { list["hwaddr"] ?? "" } set { list["hwaddr"] = newValue.trimmingCharacters(in: .whitespaces) } }
    public var tag: Int? { get { list.int("tag") } set { list["tag"] = newValue.map(String.init) } }
    public var firewall: Bool { get { flag("firewall") } set { setFlag("firewall", newValue) } }
    public var linkDown: Bool { get { flag("link_down") } set { setFlag("link_down", newValue) } }
    public var hostManaged: Bool { get { flag("host-managed") } set { setFlag("host-managed", newValue) } }
    public var mtu: Int? { get { list.int("mtu") } set { list["mtu"] = newValue.map(String.init) } }
    public var rate: Double? {
        get { list["rate"].flatMap { Double($0) } }
        set { list["rate"] = newValue.map(WizardValidation.number) }
    }

    public enum Mode4: String, Sendable, Hashable, CaseIterable { case `static`, dhcp, manual }
    public enum Mode6: String, Sendable, Hashable, CaseIterable { case `static`, dhcp, auto, manual }

    public var mode4: Mode4 {
        get { list["ip"] == "dhcp" ? .dhcp : list["ip"] == "manual" ? .manual : .static }
        set {
            switch newValue {
            case .dhcp: list["ip"] = "dhcp"; list["gw"] = nil
            case .manual: list["ip"] = "manual"; list["gw"] = nil
            case .static: if mode4 != .static { list["ip"] = nil }
            }
        }
    }
    public var mode6: Mode6 {
        get {
            switch list["ip6"] {
            case "dhcp": return .dhcp
            case "auto": return .auto
            case "manual": return .manual
            default: return .static
            }
        }
        set {
            switch newValue {
            case .dhcp, .auto, .manual: list["ip6"] = newValue.rawValue; list["gw6"] = nil
            case .static: if mode6 != .static { list["ip6"] = nil }
            }
        }
    }
    /// Static address (empty in other modes).
    public var ip: String {
        get { mode4 == .static ? (list["ip"] ?? "") : "" }
        set { list["ip"] = newValue.trimmingCharacters(in: .whitespaces) }
    }
    public var gateway: String { get { list["gw"] ?? "" } set { list["gw"] = newValue.trimmingCharacters(in: .whitespaces) } }
    public var ip6: String {
        get { mode6 == .static ? (list["ip6"] ?? "") : "" }
        set { list["ip6"] = newValue.trimmingCharacters(in: .whitespaces) }
    }
    public var gateway6: String { get { list["gw6"] ?? "" } set { list["gw6"] = newValue.trimmingCharacters(in: .whitespaces) } }

    public var string: String { list.string }

    /// Display of the address column: `ip: dhcp`, static CIDRs …
    public var addressDisplay: String? {
        var parts: [String] = []
        if let ip = list["ip"] { parts.append(ip == "dhcp" || ip == "manual" ? "ip: \(ip)" : ip) }
        if let ip6 = list["ip6"] { parts.append(["dhcp", "auto", "manual"].contains(ip6) ? "ip6: \(ip6)" : ip6) }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    public var isValidName: Bool { WizardValidation.matches(name, #"^[-_.\w\d]+$"#) }

    /// Problems in display order; empty when valid. `otherNames` are the other interfaces'.
    public func problems(otherNames: [String]) -> [String] {
        var result: [String] = []
        if name.isEmpty { result.append("请输入接口名称。") }
        else if !isValidName { result.append("接口名称只能包含字母、数字、-、_ 和 .。") }
        else if otherNames.contains(name) { result.append("接口名称已被使用。") }
        if bridge.isEmpty { result.append("请选择网桥。") }
        if !mac.isEmpty && !WizardValidation.isMAC(mac) { result.append("MAC 地址格式应为 XX:XX:XX:XX:XX:XX。") }
        if let tag, !(1...4094).contains(tag) { result.append("VLAN 标签范围 1–4094。") }
        if mode4 == .static {
            if !ip.isEmpty && !WizardValidation.isIPv4CIDR(ip) { result.append("IPv4 地址需要 CIDR 格式，例如 192.168.1.10/24。") }
            if !gateway.isEmpty && !WizardValidation.isIPv4(gateway) { result.append("IPv4 网关格式不正确。") }
        }
        if mode6 == .static {
            if !ip6.isEmpty && !WizardValidation.isIPv6CIDR(ip6) { result.append("IPv6 地址需要 CIDR 格式。") }
            if !gateway6.isEmpty && !WizardValidation.isIPv6(gateway6) { result.append("IPv6 网关格式不正确。") }
        }
        if let mtu, !(576...65535).contains(mtu) { result.append("MTU 范围 576–65535。") }
        if let rate, !(0...10240).contains(rate) { result.append("速率限制范围 0–10240 MB/s。") }
        if hostManaged && mode6 == .auto && !linkDown { result.append("主机管理的网络不支持 SLAAC。") }
        return result
    }
}

// MARK: Requests

extension PVEClient {
    /// `POST /nodes/{node}/lxc/{vmid}/move_volume` to another storage. Returns the UPID.
    public func moveVolume(_ guest: GuestRef, volume: String, storage: String, deleteSource: Bool) async throws -> String {
        var form: [(String, String)] = [("volume", volume), ("storage", storage)]
        if deleteSource { form.append(("delete", "1")) }
        let path = PathBuilder.path("nodes", guest.node, "lxc", String(guest.vmid), "move_volume")
        return try await request(.post, path, form: form, as: String.self)
    }
}
