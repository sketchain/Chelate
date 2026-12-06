import Foundation

/// `startup`: `order=N,up=N,down=N` (shared by VMs and CTs).
public struct StartupOrder: Sendable, Hashable {
    public var order: Int?
    public var up: Int?
    public var down: Int?

    public init(order: Int? = nil, up: Int? = nil, down: Int? = nil) {
        self.order = order
        self.up = up
        self.down = down
    }

    public init(_ string: String?) {
        let props = PropertyString.parse(string ?? "", defaultKey: "order")
        order = props["order"].flatMap { Int($0) }
        up = props["up"].flatMap { Int($0) }
        down = props["down"].flatMap { Int($0) }
    }

    /// `printStartup`; nil when nothing is set (the key is then deleted).
    public var string: String? {
        var parts: [String] = []
        if let order { parts.append("order=\(order)") }
        if let up { parts.append("up=\(up)") }
        if let down { parts.append("down=\(down)") }
        return parts.isEmpty ? nil : parts.joined(separator: ",")
    }

    /// `render_kvm_startup`: `order=any` when no order.
    public var display: String {
        var text = "order=" + (order.map(String.init) ?? "any")
        if let up { text += ",up=\(up)" }
        if let down { text += ",down=\(down)" }
        return text
    }

    public var isValid: Bool { [order, up, down].allSatisfy { ($0 ?? 0) >= 0 } }
}

/// One candidate of the boot order editor.
public struct BootDevice: Sendable, Hashable, Identifiable {
    public var id: String { key }
    public var key: String
    public var value: String
    public var enabled: Bool

    public init(key: String, value: String, enabled: Bool) {
        self.key = key
        self.value = value
        self.enabled = enabled
    }

    public var isNetwork: Bool { key.hasPrefix("net") }
    public var isCDROM: Bool { PropertyString.parse(value)["media"] == "cdrom" }
}

/// `boot`: `order=scsi0;ide2;net0`, or the legacy letters (`cdn`) with `bootdisk`.
public enum BootOrder {
    static let diskPattern = #"^(ide|sata|virtio|scsi)\d+$"#

    /// Bootable devices of a config: disks (not cloud-init), NICs, PCI devices and non-Spice USB.
    public static func candidates(_ config: GuestConfigState) -> [(key: String, value: String)] {
        config.keys(matching: #"^((ide|sata|virtio|scsi)\d+|net\d+|hostpci\d+|usb\d+)$"#).compactMap { key in
            guard let value = config[key] else { return nil }
            if key.range(of: diskPattern, options: .regularExpression) != nil, value.range(of: #"vm-\d+-cloudinit"#, options: .regularExpression) != nil { return nil }
            if key.hasPrefix("usb"), value.lowercased().hasPrefix("spice") { return nil }
            return (key, value)
        }
    }

    /// Keys in boot order, converting the legacy format.
    public static func order(_ config: GuestConfigState) -> [String] {
        let boot = config["boot"] ?? "cdn"
        let props = PropertyString.parse(boot)
        if let order = props["order"] {
            return order.split(separator: ";").map(String.init)
        }
        if boot.isEmpty || boot.contains("=") { return [] }
        let all = candidates(config)
        var result: [String] = []
        for letter in boot {
            switch letter {
            case "c":
                if let disk = config["bootdisk"], all.contains(where: { $0.key == disk }) {
                    result.append(disk)
                } else if let first = all.first(where: { $0.key.range(of: diskPattern, options: .regularExpression) != nil && PropertyString.parse($0.value)["media"] != "cdrom" }) {
                    result.append(first.key)
                }
            case "d":
                result += all.filter { $0.key.range(of: diskPattern, options: .regularExpression) != nil && PropertyString.parse($0.value)["media"] == "cdrom" }.map(\.key)
            case "n":
                result += all.filter { $0.key.hasPrefix("net") }.map(\.key)
            default: break
            }
        }
        var seen = Set<String>()
        return result.filter { seen.insert($0).inserted }
    }

    /// Editor rows: enabled devices in order, then the others by key.
    public static func devices(_ config: GuestConfigState) -> [BootDevice] {
        let all = candidates(config)
        let order = self.order(config)
        let enabled = order.compactMap { key in all.first { $0.key == key }.map { BootDevice(key: $0.key, value: $0.value, enabled: true) } }
        let rest = all.filter { !order.contains($0.key) }.map { BootDevice(key: $0.key, value: $0.value, enabled: false) }
        return enabled + rest
    }

    /// The `boot` value (`order=` is skipped when empty: `boot=` with nothing enabled).
    public static func value(_ devices: [BootDevice]) -> String {
        let keys = devices.filter(\.enabled).map(\.key)
        return keys.isEmpty ? "" : "order=" + keys.joined(separator: ";")
    }

    /// Display text; `nil` for 「(没有选中启动设备)」 (empty `boot=`).
    public static func display(_ config: GuestConfigState) -> [String]? {
        let boot = config["boot"] ?? "cdn"
        if boot.isEmpty { return nil }
        if let order = PropertyString.parse(boot)["order"] {
            return order.split(separator: ";").map(String.init)
        }
        return boot.compactMap { letter -> String? in
            switch letter {
            case "c": return config["bootdisk"] ?? "首个磁盘"
            case "n": return "任意网络"
            case "a": return "软盘"
            case "d": return "任意 CD-驱动器"
            default: return nil
            }
        }
    }

    /// OVMF needs a VirtIO RNG for PXE boot.
    public static func needsRNGWarning(_ devices: [BootDevice], config: GuestConfigState) -> Bool {
        config["bios"] == "ovmf" && config["rng0"] == nil && devices.contains { $0.enabled && $0.isNetwork }
    }
}

/// `hotplug`: `disk,network,usb,memory,cpu`, `1` (the default set) or `0`.
public struct HotplugFeatures: Sendable, Hashable {
    public static let all = ["disk", "network", "usb", "memory", "cpu"]
    public static let defaults: Set<String> = ["disk", "network", "usb"]

    public var features: Set<String>
    /// Values the selector does not know (`cloudinit`), kept on save.
    public var unknown: [String]

    public init(_ string: String?) {
        guard let string else {
            features = Self.defaults
            unknown = []
            return
        }
        switch string {
        case "", "0":
            features = []
            unknown = []
        case "1":
            features = Self.defaults
            unknown = []
        default:
            let parts = string.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            features = Set(parts.filter { Self.all.contains($0) })
            unknown = parts.filter { !Self.all.contains($0) && !$0.isEmpty }
        }
    }

    public func contains(_ feature: String) -> Bool { features.contains(feature) }

    /// `hotplug=0` when nothing is selected.
    public var string: String {
        let list = Self.all.filter { features.contains($0) } + unknown
        return list.isEmpty ? "0" : list.joined(separator: ",")
    }

    public static func title(_ feature: String) -> String {
        switch feature {
        case "disk": return "磁盘"
        case "network": return "网络"
        case "usb": return "USB"
        case "memory": return "内存"
        case "cpu": return "CPU"
        default: return feature
        }
    }

    public var display: String {
        let list = Self.all.filter { features.contains($0) }.map(Self.title) + unknown
        return list.isEmpty ? "已禁用" : list.joined(separator: ", ")
    }
}

/// `agent`: `[enabled=]1,fstrim_cloned_disks=1,freeze-fs=0,sync-time-on-resume=1,type=isa`.
public struct AgentOptions: Sendable, Hashable {
    public var isSet: Bool
    public var enabled: Bool
    public var fstrimClonedDisks: Bool
    public var freezeFS: Bool
    public var syncTimeOnResume: Bool
    /// `""` (default, VirtIO), `virtio` or `isa`.
    public var type: String

    public init(_ string: String?) {
        isSet = string != nil
        var list = PropertyList(string ?? "")
        if let head = list.head { list["enabled"] = list["enabled"] ?? head }
        enabled = list.bool("enabled") ?? false
        fstrimClonedDisks = list.bool("fstrim_cloned_disks") ?? false
        freezeFS = list.bool("freeze-fs") ?? list.bool("freeze-fs-on-backup") ?? list.bool("guest-fsfreeze") ?? true
        syncTimeOnResume = list.bool("sync-time-on-resume") ?? false
        type = list["type"] ?? ""
    }

    public var string: String {
        var parts = [enabled ? "1" : "0"]
        if fstrimClonedDisks { parts.append("fstrim_cloned_disks=1") }
        if !freezeFS { parts.append("freeze-fs=0") }
        if syncTimeOnResume { parts.append("sync-time-on-resume=1") }
        if !type.isEmpty { parts.append("type=\(type)") }
        return parts.joined(separator: ",")
    }

    public var display: String {
        guard isSet else { return "默认 (已禁用)" }
        guard enabled else { return "已禁用" }
        var text = "已启用"
        if fstrimClonedDisks { text += ", fstrim_cloned_disks: " + "已启用" }
        if !freezeFS { text += ", freeze-fs: " + "已禁用" }
        if syncTimeOnResume { text += ", sync-time-on-resume: " + "已启用" }
        if !type.isEmpty { text += ", type: " + (type == "isa" ? "ISA" : "VirtIO") }
        return text
    }
}

/// `smbios1`: `uuid=…,manufacturer=…,base64=1` (values except uuid base64-encoded).
public struct SMBIOS1: Sendable, Hashable {
    public static let fields = ["manufacturer", "product", "version", "serial", "sku", "family"]

    public var uuid: String
    public var values: [String: String]

    public init(_ string: String?) {
        let props = PropertyString.parse(string ?? "")
        uuid = props["uuid"] ?? ""
        let encoded = props["base64"] == "1"
        values = [:]
        for field in Self.fields {
            guard let raw = props[field] else { continue }
            if encoded, let data = Data(base64Encoded: raw), let text = String(data: data, encoding: .utf8) {
                values[field] = text
            } else {
                values[field] = raw
            }
        }
    }

    public static func title(_ field: String) -> String {
        switch field {
        case "manufacturer": return "生产厂商"
        case "product": return "产品"
        case "version": return "版本"
        case "serial": return "序列号"
        case "sku": return "SKU"
        case "family": return "系列"
        default: return field
        }
    }

    /// `printQemuSmbios1`.
    public var string: String {
        var parts: [String] = []
        if !uuid.isEmpty { parts.append("uuid=\(uuid)") }
        var encoded = false
        for field in Self.fields {
            guard let value = values[field], !value.isEmpty else { continue }
            parts.append("\(field)=\(Data(value.utf8).base64EncodedString())")
            encoded = true
        }
        if encoded { parts.append("base64=1") }
        return parts.joined(separator: ",")
    }

    public var isValidUUID: Bool {
        uuid.isEmpty || uuid.range(of: #"^[a-fA-F0-9]{8}(-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$"#, options: .regularExpression) != nil
    }

    /// Decoded `key: value` lines for display.
    public var displayLines: [(String, String)] {
        var lines: [(String, String)] = []
        if !uuid.isEmpty { lines.append(("UUID", uuid)) }
        for field in Self.fields { if let value = values[field] { lines.append((Self.title(field), value)) } }
        return lines
    }
}

public enum VMOptionRules {
    /// `startdate`: `now`, `2006-06-17` or `2006-06-17T16:01:21`.
    public static func isValidStartDate(_ text: String) -> Bool {
        text.isEmpty || text.range(of: #"^(now|\d{4}-\d{1,2}-\d{1,2}(T\d{1,2}:\d{1,2}:\d{1,2})?)$"#, options: .regularExpression) != nil
    }

    /// `localtime` display: unset → 「默认 (为 Windows 启用)」.
    public static func localtimeDisplay(_ value: String?) -> String {
        switch value {
        case "1": return "是"
        case "0": return "否"
        default: return "默认 (为 Windows 启用)"
        }
    }

    /// OS type title (`l26` → 「Linux 6.x - 2.6 Kernel」).
    public static func ostypeDisplay(_ value: String?) -> String {
        let value = value ?? "other"
        guard let type = QemuOSType.all.first(where: { $0.value == value }) else { return value }
        return type.label == "-" ? type.base.rawValue : "\(type.base.rawValue) \(type.label)"
    }
}
