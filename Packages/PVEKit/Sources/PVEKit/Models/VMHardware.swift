import Foundation

/// What a row of a VM's 「硬件」 page is.
public enum VMDeviceKind: String, Sendable, Hashable, CaseIterable {
    case hardDisk, cdrom, cloudinit, network, efiDisk, tpmState, usb, pci, serial, audio, rng, virtiofs, unused, vmstate

    /// Sort group (`HardwareView.js`).
    var group: Int {
        switch self {
        case .hardDisk, .cdrom, .cloudinit: return 10
        case .network: return 15
        case .efiDisk: return 20
        case .tpmState: return 22
        case .usb: return 25
        case .pci: return 30
        case .serial: return 35
        case .audio: return 40
        case .rng: return 45
        case .virtiofs: return 50
        case .unused: return 99
        case .vmstate: return 100
        }
    }
}

/// A device row: disks, CD drives, NICs, EFI/TPM, USB, PCI, serial, audio, RNG, virtiofs,
/// unused disks.
public struct VMDevice: Sendable, Hashable, Identifiable {
    public enum State: Sendable, Hashable { case applied, added, changed, deleted }

    public var id: String { key }
    public var key: String
    public var kind: VMDeviceKind
    /// Value after pending changes (the current value for a pending delete).
    public var value: String
    /// Value as running now (nil for a pending addition).
    public var current: String?
    public var state: State

    public var isDisk: Bool { kind == .hardDisk }
    public var volume: String { value.split(separator: ",").first.map(String.init) ?? value }

    public var title: String {
        switch kind {
        case .hardDisk: return "硬盘 (\(key))"
        case .cdrom: return "CD/DVD 驱动器 (\(key))"
        case .cloudinit: return "CloudInit 设备 (\(key))"
        case .network: return "网络设备 (\(key))"
        case .efiDisk: return "EFI 磁盘"
        case .tpmState: return "TPM 状态"
        case .usb: return "USB 设备 (\(key))"
        case .pci: return "PCI 设备 (\(key))"
        case .serial: return "串行端口 (\(key))"
        case .audio: return "音频设备"
        case .rng: return "VirtIO RNG"
        case .virtiofs: return "Virtiofs (\(key))"
        case .unused: return "未使用的磁盘 \(key.dropFirst("unused".count))"
        case .vmstate: return "休眠虚拟机状态"
        }
    }

    /// Removing an attached disk detaches it (it becomes `unusedN`) instead of deleting data.
    public var removeIsDetach: Bool { kind == .hardDisk }
    /// Removing it destroys data.
    public var removeDestroysData: Bool { kind == .unused || kind == .vmstate }
    /// Option editor available (EFI, TPM, serial, PCI, cloud-init, vmstate have none here).
    public var isEditable: Bool { [.hardDisk, .cdrom, .network, .usb, .audio, .rng, .unused].contains(kind) }
}

public enum VMHardware {
    public static let diskKeyPattern = #"^(ide|sata|scsi|virtio)\d+$"#

    public static func kind(key: String, value: String) -> VMDeviceKind? {
        if key.range(of: diskKeyPattern, options: .regularExpression) != nil {
            if PropertyString.parse(value)["media"] == "cdrom" { return .cdrom }
            if value.range(of: #"vm-.*-cloudinit"#, options: .regularExpression) != nil { return .cloudinit }
            return .hardDisk
        }
        let prefixes: [(String, VMDeviceKind)] = [
            ("net", .network), ("usb", .usb), ("hostpci", .pci), ("serial", .serial),
            ("virtiofs", .virtiofs), ("unused", .unused),
        ]
        for (prefix, kind) in prefixes where key.range(of: "^\(prefix)\\d+$", options: .regularExpression) != nil { return kind }
        switch key {
        case "efidisk0": return .efiDisk
        case "tpmstate0": return .tpmState
        case "audio0": return .audio
        case "rng0": return .rng
        case "vmstate": return .vmstate
        default: return nil
        }
    }

    public static func devices(_ config: GuestConfigState) -> [VMDevice] {
        config.entries.values.compactMap { entry -> VMDevice? in
            guard let value = entry.pending ?? entry.value, let kind = kind(key: entry.key, value: value) else { return nil }
            let state: VMDevice.State
            if entry.delete { state = .deleted }
            else if entry.value == nil { state = .added }
            else if entry.pending != nil { state = .changed }
            else { state = .applied }
            return VMDevice(key: entry.key, kind: kind, value: entry.delete ? (entry.value ?? value) : value, current: entry.value, state: state)
        }
        .sorted { lhs, rhs in
            if lhs.kind.group != rhs.kind.group { return lhs.kind.group < rhs.kind.group }
            return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
        }
    }

    /// First free disk slot on `bus`.
    public static func freeDevice(_ config: GuestConfigState, bus: DiskBus) -> Int? {
        (0..<bus.maxDevices).first { !config.isUsed("\(bus.rawValue)\($0)") }
    }

    /// `get_max_usb_count`: 14 on new machine types with Linux or Windows > 7, otherwise 5.
    public static func maxUSB(_ config: GuestConfigState) -> Int {
        guard let ostype = config["ostype"] else { return 5 }
        let machine = MachineSetting(config["machine"])
        if let version = machine.versionNumber, version < 7.1 { return 5 }
        if ostype == "l26" { return 14 }
        if ostype.hasPrefix("win"), let number = Int(ostype.dropFirst(3)), number > 7 { return 14 }
        return 5
    }

    // MARK: Display

    public static func arch(_ config: GuestConfigState) -> GuestArch { config["arch"] == "aarch64" ? .aarch64 : .x86_64 }

    public static func memoryDisplay(_ config: GuestConfigState) -> String {
        let memory = Int(PropertyString.parse(config["memory"] ?? "512", defaultKey: "current")["current"] ?? "512") ?? 512
        var text = ByteFormat.string(Double(memory) * 1024 * 1024)
        if let balloon = config.int("balloon") {
            if balloon > 0 {
                text = ByteFormat.string(Double(balloon) * 1024 * 1024) + "/" + text
                if let shares = config["shares"] { text += " [shares=\(shares)]" }
            } else {
                text += " [balloon=0]"
            }
        }
        if let ksm = config["allow-ksm"] { text += " [allow-ksm=\(ksm)]" }
        return text
    }

    public static func processorDisplay(_ config: GuestConfigState) -> String {
        let sockets = config.int("sockets") ?? 1
        let cores = config.int("cores") ?? 1
        var text = "\(sockets * cores) (\(sockets) 插槽, \(cores) 核心)"
        if let cpu = config["cpu"] { text += " [\(cpu)]" }
        for key in ["numa", "vcpus", "cpulimit", "cpuunits"] { if let value = config[key] { text += " [\(key)=\(value)]" } }
        if let affinity = config["affinity"] { text += " [cpuaffinity=\(affinity)]" }
        return text
    }

    public static func biosDisplay(_ config: GuestConfigState) -> String {
        switch config["bios"] {
        case nil, "": return arch(config) == .aarch64 ? "默认 (OVMF (UEFI))" : "默认 (SeaBIOS)"
        case "seabios": return "SeaBIOS"
        case "ovmf": return "OVMF (UEFI)"
        case let other?: return other
        }
    }

    public static func vgaDisplay(_ config: GuestConfigState) -> String {
        guard let vga = config["vga"], !vga.isEmpty else { return "默认" }
        let type = PropertyString.parse(vga, defaultKey: "type")["type"] ?? ""
        guard let title = DisplaySetting.types.first(where: { $0.0 == type })?.1 else { return vga }
        return "\(title) (\(vga))"
    }

    public static func scsihwDisplay(_ value: String?) -> String {
        guard let value, !value.isEmpty, value != "__default__" else { return "默认 (LSI 53C895A)" }
        return QemuWizardOptions.scsiControllerTitle(value)
    }

    public static func machineDisplay(_ config: GuestConfigState) -> String {
        let machine = MachineSetting(config["machine"])
        let isWindows = (config["ostype"] ?? "").hasPrefix("w")
        if isWindows, machine.version.isEmpty {
            var text = machine.implicitVersion(meta: config["meta"], arch: arch(config)) + " " + "（隐式）"
            if !machine.viommu.isEmpty { text += ", viommu=\(machine.viommu)" }
            return text
        }
        guard let value = config["machine"], !value.isEmpty else {
            return arch(config) == .aarch64 ? "默认 (virt)" : "默认 (i440fx)"
        }
        return value
    }
}

// MARK: Device settings

/// Options of an existing disk (`HDEdit` edit mode): keys the editor does not show (`size`,
/// `serial`, `format` …) are kept.
public struct DriveOptions: Sendable, Hashable {
    public var list: PropertyList
    public var bus: DiskBus?

    public init(key: String, value: String) {
        list = PropertyList(value)
        bus = DiskBus.allCases.first { key.hasPrefix($0.rawValue) }
    }

    public var volume: String { list.head ?? "" }
    public var string: String { list.string }

    private func flag(_ key: String) -> Bool { list.bool(key) ?? false }
    private mutating func setFlag(_ key: String, _ value: Bool) { list[key] = value ? "on" : nil }

    public var cache: String {
        get { list["cache"] ?? "__default__" }
        set { list["cache"] = newValue == "__default__" ? nil : newValue }
    }
    public var aio: String {
        get { list["aio"] ?? "__default__" }
        set { list["aio"] = newValue == "__default__" ? nil : newValue }
    }
    public var discard: Bool {
        get { list["discard"] == "on" }
        set { list["discard"] = newValue ? "on" : nil }
    }
    public var iothread: Bool { get { flag("iothread") } set { setFlag("iothread", newValue) } }
    public var ssd: Bool { get { flag("ssd") } set { setFlag("ssd", newValue) } }
    public var readOnly: Bool { get { flag("ro") } set { setFlag("ro", newValue) } }
    public var backup: Bool {
        get { list.bool("backup") ?? true }
        set { list["backup"] = newValue ? nil : "0" }
    }
    public var skipReplication: Bool {
        get { list.bool("replicate") == false || list["replicate"] == "no" }
        set { list["replicate"] = newValue ? "no" : nil }
    }

    public var supportsIOThread: Bool { bus == .virtio || bus == .scsi }
    public var supportsSSD: Bool { bus != .virtio }
    public var supportsReadOnly: Bool { bus == .virtio || bus == .scsi }

    public func number(_ key: String) -> Double? { list[key].flatMap { Double($0) } }
    public mutating func setNumber(_ key: String, _ value: Double?) { list[key] = value.map(WizardValidation.number) }
}

/// A CD/DVD drive: ISO, physical drive or no medium (`<volid|cdrom|none>,media=cdrom`).
public struct CDDrive: Sendable, Hashable {
    public var media: CDMedia
    public var isoVolume: String
    var list: PropertyList

    public init(_ value: String?) {
        list = PropertyList(value ?? "none,media=cdrom")
        switch list.head {
        case "cdrom": media = .cdrom; isoVolume = ""
        case "none", nil, "": media = .none; isoVolume = ""
        case let volume?: media = .iso; isoVolume = volume
        }
    }

    /// The ISO's storage (`local` of `local:iso/x.iso`).
    public var isoStorage: String? { isoVolume.split(separator: ":").first.map(String.init) }
    public var isoName: String { isoVolume.split(separator: "/").last.map(String.init) ?? isoVolume }

    public var string: String {
        var list = list
        switch media {
        case .iso: list.head = isoVolume
        case .cdrom: list.head = "cdrom"
        case .none: list.head = "none"
        }
        list["media"] = "cdrom"
        return list.string
    }

    public var isComplete: Bool { media != .iso || !isoVolume.isEmpty }
}

/// A NIC (`virtio=BC:24:11:…,bridge=vmbr0,firewall=1`); unknown keys (`trunks` …) are kept.
public struct NetDevice: Sendable, Hashable {
    public static let models = ["e1000", "e1000e", "virtio", "rtl8139", "vmxnet3", "i82551", "i82557b", "i82559er", "ne2k_isa", "ne2k_pci", "pcnet"]
    static let known: Set<String> = ["model", "macaddr", "bridge", "tag", "firewall", "link_down", "rate", "queues", "mtu"]

    public var model: String
    public var mac: String
    public var bridge: String
    public var tag: Int?
    public var firewall: Bool
    public var linkDown: Bool
    public var rate: Double?
    public var queues: Int?
    public var mtu: Int?
    public var extra: [PropertyList.Pair]

    public init(model: String = "virtio", bridge: String = "", firewall: Bool = true) {
        self.model = model
        mac = ""
        self.bridge = bridge
        self.firewall = firewall
        linkDown = false
        extra = []
    }

    public init(_ value: String) {
        let list = PropertyList(value)
        model = "virtio"
        mac = ""
        bridge = ""
        firewall = false
        linkDown = false
        extra = []
        for pair in list.pairs {
            if Self.models.contains(pair.key) {
                model = pair.key
                mac = pair.value
                continue
            }
            switch pair.key {
            case "model": model = pair.value
            case "macaddr": mac = pair.value
            case "bridge": bridge = pair.value
            case "tag": tag = Int(pair.value)
            case "firewall": firewall = pair.value == "1"
            case "link_down": linkDown = pair.value == "1"
            case "rate": rate = Double(pair.value)
            case "queues": queues = Int(pair.value)
            case "mtu": mtu = Int(pair.value)
            default: extra.append(pair)
            }
        }
    }

    /// `printQemuNetwork`.
    public var string: String {
        let address = mac.trimmingCharacters(in: .whitespaces)
        var parts = [address.isEmpty ? model : "\(model)=\(address)"]
        if !bridge.isEmpty {
            parts.append("bridge=\(bridge)")
            if let tag { parts.append("tag=\(tag)") }
        }
        if firewall { parts.append("firewall=1") }
        if let rate { parts.append("rate=\(WizardValidation.number(rate))") }
        if let queues { parts.append("queues=\(queues)") }
        if linkDown { parts.append("link_down=1") }
        if let mtu, model == "virtio" { parts.append("mtu=\(mtu)") }
        parts += extra.map { "\($0.key)=\($0.value)" }
        return parts.joined(separator: ",")
    }

    public var isValidMAC: Bool {
        mac.isEmpty || mac.range(of: #"^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$"#, options: .regularExpression) != nil
    }
    public var isValid: Bool {
        isValidMAC && !bridge.isEmpty && (tag.map { (1...4094).contains($0) } ?? true)
            && (queues.map { (0...64).contains($0) } ?? true) && (mtu.map { $0 == 1 || (576...65520).contains($0) } ?? true)
    }
}

/// `vga`: `type,memory=N,clipboard=vnc`.
public struct DisplaySetting: Sendable, Hashable {
    public static let types: [(String, String)] = [
        ("std", "标准 VGA"), ("vmware", "VMware 兼容"),
        ("qxl", "SPICE"), ("qxl2", "SPICE dual monitor"), ("qxl3", "SPICE three monitors"), ("qxl4", "SPICE four monitors"),
        ("serial0", "串行终端 0"), ("serial1", "串行终端 1"),
        ("serial2", "串行终端 2"), ("serial3", "串行终端 3"),
        ("virtio", "VirtIO-GPU"), ("virtio-gl", "VirGL GPU"), ("none", "无"),
    ]

    var list: PropertyList

    public init(_ value: String?) {
        var list = PropertyList(value ?? "")
        if list.head == nil, let type = list["type"] { list.head = type; list["type"] = nil }
        self.list = list
    }

    /// `""` = default.
    public var type: String {
        get { list.head ?? "" }
        set { list.head = newValue.isEmpty ? nil : newValue }
    }
    public var memory: Int? {
        get { list.int("memory") }
        set { list["memory"] = newValue.map(String.init) }
    }
    /// `""` = default (SPICE), `vnc`.
    public var clipboard: String {
        get { list["clipboard"] ?? "" }
        set { list["clipboard"] = newValue.isEmpty ? nil : newValue }
    }

    /// Serial terminals and `none` have no video memory or clipboard.
    public var isGraphic: Bool { !(type.hasPrefix("serial") || type == "none") }

    public static func defaultMemory(_ type: String) -> Int? {
        switch type {
        case "cirrus": return 4
        case "virtio", "virtio-gl": return 256
        case let t where t.hasPrefix("serial") || t == "none": return nil
        default: return 16
        }
    }

    /// nil deletes `vga`.
    public var string: String? {
        var list = list
        if !isGraphic { list["memory"] = nil; list["clipboard"] = nil }
        return list.isEmpty ? nil : list.string
    }

    public var isValidMemory: Bool { memory.map { (4...512).contains($0) } ?? true }

    /// A serial terminal needs `serialN=socket`.
    public func missingSerial(_ config: GuestConfigState) -> Bool {
        guard type.hasPrefix("serial") else { return false }
        return config[type] != "socket"
    }
}

/// `machine`: `q35`, `pc-q35-9.2`, `pc-i440fx-8.1,viommu=virtio`, `virt` …
public struct MachineSetting: Sendable, Hashable {
    /// `""` (default: i440fx / virt) or `q35`.
    public var type: String
    /// Version id (`pc-q35-9.2`), `""` = latest.
    public var version: String
    public var viommu: String

    public init(type: String = "", version: String = "", viommu: String = "") {
        self.type = type
        self.version = version
        self.viommu = viommu
    }

    public init(_ value: String?) {
        let props = PropertyString.parse(value ?? "", defaultKey: "type")
        let id = props["type"] ?? ""
        viommu = props["viommu"] ?? ""
        if id.contains("q35") { type = "q35" } else { type = "" }
        version = id.range(of: #"\d+\.\d+"#, options: .regularExpression) != nil ? id : ""
    }

    /// Major.minor of a versioned id (`8.1` of `pc-q35-8.1+pve0`).
    public var versionNumber: Double? {
        guard let range = version.range(of: #"\d+\.\d+"#, options: .regularExpression) else { return nil }
        return Double(version[range])
    }

    /// `machine` value; nil deletes the key.
    public func string(arch: GuestArch) -> String? {
        var head: String
        if !version.isEmpty { head = version }
        else if type == "q35" { head = "q35" }
        else if !viommu.isEmpty { head = arch == .aarch64 ? "virt" : "pc" }
        else { return nil }
        if !viommu.isEmpty { head += ",viommu=\(viommu)" }
        return head
    }

    /// Windows VMs without a fixed version use one derived from the creation QEMU version.
    public func implicitVersion(meta: String?, arch: GuestArch) -> String {
        var version = "5.1"
        if let created = PropertyString.parse(meta ?? "")["creation-qemu"] {
            let parts = created.split(separator: ".").compactMap { Int($0) }
            if parts.count >= 2, parts[0] > 9 || (parts[0] == 9 && parts[1] >= 1) { version = "\(parts[0]).\(parts[1])" }
        }
        let prefix = type == "q35" ? "pc-q35" : (arch == .aarch64 ? "virt" : "pc-i440fx")
        return "\(prefix)-\(version)"
    }

    public static func viommuOptions(type: String) -> [(String, String)] {
        type == "q35"
            ? [("", "无"), ("intel", "Intel（AMD兼容）"), ("virtio", "VirtIO")]
            : [("", "无"), ("virtio", "VirtIO")]
    }
}

/// Strings of devices that are only added or removed.
public enum VMDeviceValue {
    /// `efidisk0`: `:1` is a placeholder size, the server allocates by `efitype`.
    public static func efiDisk(storage: String, format: DiskFormat?, preEnrolledKeys: Bool) -> String {
        var text = "\(storage):1"
        if let format { text += ",format=\(format.rawValue)" }
        text += ",efitype=4m"
        if preEnrolledKeys { text += ",pre-enrolled-keys=1" }
        return text
    }

    public static func tpmState(storage: String, format: DiskFormat?, version: String) -> String {
        var text = "\(storage):1"
        if let format { text += ",format=\(format.rawValue)" }
        return text + ",version=\(version)"
    }

    public static let audioDevices = ["ich9-intel-hda", "intel-hda", "AC97"]

    public static func audio(device: String, driver: String) -> String { "device=\(device),driver=\(driver)" }

    public static let rngSources = ["/dev/urandom", "/dev/random", "/dev/hwrng"]
}

/// `rng0`: `source=/dev/urandom,max_bytes=1024,period=1000`.
public struct RNGSetting: Sendable, Hashable {
    public var source: String
    /// nil = no limit (written as 0).
    public var maxBytes: Int?
    public var period: Int?

    public init(_ value: String?) {
        let props = PropertyString.parse(value ?? "", defaultKey: "source")
        source = props["source"] ?? "/dev/urandom"
        if let raw = props["max_bytes"] { maxBytes = Int(raw).flatMap { $0 == 0 ? nil : $0 } } else { maxBytes = 1024 }
        period = props["period"].flatMap { Int($0) }
    }

    public var string: String {
        var parts = ["source=\(source)"]
        if !(maxBytes == 1024 && period == nil) { parts.append("max_bytes=\(maxBytes ?? 0)") }
        if let period { parts.append("period=\(period)") }
        return parts.joined(separator: ",")
    }

    public var isValid: Bool { (maxBytes ?? 0) >= 0 && (period ?? 1) >= 1 }
}

/// `audio0`: `device=ich9-intel-hda,driver=spice`.
public struct AudioSetting: Sendable, Hashable {
    public var device: String
    public var driver: String

    public init(_ value: String?) {
        let props = PropertyString.parse(value ?? "", defaultKey: "device")
        device = props["device"] ?? "ich9-intel-hda"
        driver = props["driver"] ?? "spice"
    }

    public var string: String { VMDeviceValue.audio(device: device, driver: driver) }
}

// MARK: Requests

extension PVEClient {
    /// Detaches or deletes a device. Unused disks and disks of a running VM are removed as a task
    /// (`POST` with `background_delay=5`), like the WebUI.
    @discardableResult
    public func removeDevice(_ guest: GuestRef, key: String, asTask: Bool) async throws -> String? {
        var patch = ConfigPatch()
        patch.delete(key)
        if asTask, guest.type == .qemu {
            patch.extra["background_delay"] = "5"
            return try await updateConfig(guest, patch, mode: .async)
        }
        return try await updateConfig(guest, patch)
    }

    /// Applies a disk or CD change as a task (`POST` with `background_delay=5`).
    @discardableResult
    public func updateDiskConfig(_ guest: GuestRef, _ patch: ConfigPatch) async throws -> String? {
        var patch = patch
        if guest.type == .qemu { patch.extra["background_delay"] = "5" }
        return try await updateConfig(guest, patch, mode: .async)
    }

    /// 「移动存储」: `POST …/move_disk`, returns the UPID.
    public func moveDisk(_ guest: GuestRef, disk: String, storage: String, format: DiskFormat?, deleteSource: Bool) async throws -> String {
        guard let diskParam = PVEAPI.PostNodesQemuMoveDisk.Disk(rawValue: disk) else { throw PVEError.decoding("disk") }
        var request = PVEAPI.PostNodesQemuMoveDisk(node: guest.node, vmid: guest.vmid, disk: diskParam)
        request.storage = storage
        request.format = format.flatMap { PVEAPI.PostNodesQemuMoveDisk.Format(rawValue: $0.rawValue) }
        if deleteSource { request.delete = true }
        return try await send(request, as: String.self)
    }

    /// Machine versions (`GET /nodes/localhost/capabilities/qemu/machines`).
    public func machineVersions(node: String, arch: GuestArch) async throws -> [(id: String, type: String)] {
        var request = PVEAPI.GetNodesCapabilitiesQemuMachines(node: node)
        request.arch = arch == .aarch64 ? .aarch64 : .x8664
        let items = try await send(request, as: [PVEAPI.GetNodesCapabilitiesQemuMachines.Item].self)
        return items.compactMap { item in item.id.map { ($0, item.type ?? "") } }
    }
}
