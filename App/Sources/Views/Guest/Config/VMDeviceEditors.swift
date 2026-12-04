import PVEKit
import SwiftUI

// MARK: Firmware and chipset

struct BIOSEditor: View {
    let model: GuestConfigModel
    let arch: GuestArch
    let hasEFIDisk: Bool
    @State private var bios: String

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        arch = VMHardware.arch(state)
        hasEFIDisk = state.isUsed("efidisk0")
        _bios = State(initialValue: state["bios"] ?? (VMHardware.arch(state) == .aarch64 ? "ovmf" : "__default__"))
    }

    var body: some View {
        ConfigEditSheet(title: "BIOS") {
            var patch = model.patch()
            patch.set("bios", bios == "__default__" ? nil : bios)
            return await model.apply(patch, privilege: .vmConfigOptions)
        } content: {
            Section {
                OptionPicker(title: "BIOS", options: QemuWizardOptions.bioses(for: arch), selection: $bios)
            } footer: {
                if bios == "ovmf" && !hasEFIDisk {
                    Text("您需要添加一个 EFI 磁盘来存储 EFI 设置，可以在硬件页右上角的 + 里添加。").foregroundStyle(.orange)
                } else {
                    Text("运行中修改要在重启后才生效。")
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct DisplayEditor: View {
    let model: GuestConfigModel
    let state: GuestConfigState
    @State private var display: DisplaySetting

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        self.state = state
        _display = State(initialValue: DisplaySetting(state["vga"]))
    }

    private var serialMissing: Bool { display.missingSerial(state) }

    var body: some View {
        ConfigEditSheet(title: "显示", canSave: display.isValidMemory && !serialMissing) {
            var patch = model.patch()
            patch.set("vga", display.string)
            return await model.apply(patch, privilege: .vmConfigHWType)
        } content: {
            Section {
                Picker("图形卡", selection: Binding(get: { display.type.isEmpty ? "__default__" : display.type }, set: { display.type = $0 == "__default__" ? "" : $0 })) {
                    ForEach(QemuWizardOptions.vga, id: \.0) { Text(verbatim: $0.1).tag($0.0) }
                }
                if display.isGraphic {
                    OptionalIntField(title: "内存 (MiB)", value: $display.memory, prompt: DisplaySetting.defaultMemory(display.type).map(String.init))
                    Picker("剪贴板", selection: $display.clipboard) {
                        Text("默认").tag("")
                        Text(verbatim: "VNC").tag("vnc")
                    }
                }
            } footer: {
                if serialMissing {
                    Text("串行接口「\(display.type)」未正确配置：请先添加对应的串行端口。").foregroundStyle(.red)
                } else if !display.isValidMemory {
                    Text("显存范围 4–512 MiB。").foregroundStyle(.red)
                } else if display.clipboard == "vnc" {
                    Text("使用 VNC 剪贴板后不能再用 SPICE 剪贴板，客户机需要安装 spice-vdagent。")
                } else {
                    Text("运行中修改要在重启后才生效。")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct MachineEditor: View {
    let model: GuestConfigModel
    let arch: GuestArch
    let isWindows: Bool
    @State private var machine: MachineSetting
    @State private var versions: [(id: String, type: String)] = []

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        arch = VMHardware.arch(state)
        isWindows = (state["ostype"] ?? "").hasPrefix("w")
        _machine = State(initialValue: MachineSetting(state["machine"]))
    }

    private var typeVersions: [String] {
        let wanted = machine.type == "q35" ? "q35" : (arch == .aarch64 ? "virt" : "i440fx")
        return versions.filter { $0.type == wanted }.map(\.id)
    }

    var body: some View {
        ConfigEditSheet(title: "机型") {
            var patch = model.patch()
            patch.set("machine", machine.string(arch: arch))
            return await model.apply(patch, privilege: .vmConfigHWType)
        } content: {
            Section {
                Picker("类型", selection: Binding(get: { machine.type.isEmpty ? "__default__" : machine.type }, set: { value in
                    machine.type = value == "__default__" ? "" : value
                    machine.version = ""
                    if !MachineSetting.viommuOptions(type: machine.type).contains(where: { $0.0 == machine.viommu }) { machine.viommu = "" }
                })) {
                    ForEach(QemuWizardOptions.machines(for: arch), id: \.0) { Text(verbatim: $0.1).tag($0.0) }
                }
                Picker("版本", selection: $machine.version) {
                    Text(isWindows ? "隐式版本" : "最新").tag("")
                    if !machine.version.isEmpty && !typeVersions.contains(machine.version) {
                        Text(verbatim: machine.version).tag(machine.version)
                    }
                    ForEach(typeVersions, id: \.self) { Text(verbatim: $0).tag($0) }
                }
                Picker("vIOMMU", selection: $machine.viommu) {
                    ForEach(MachineSetting.viommuOptions(type: machine.type), id: \.0) { Text(verbatim: $0.1).tag($0.0) }
                }
            } footer: {
                Text("机型版本的更改可能会影响客户机系统中的硬件布局和设置。运行中修改要在重启后才生效。")
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            let node = model.guest.node
            let arch = self.arch
            if case .success(let list) = await model.connection.run(nil, on: nil, { client in try await client.machineVersions(node: node, arch: arch) }) {
                versions = list
            }
        }
    }
}

struct SCSIControllerEditor: View {
    let model: GuestConfigModel
    let arch: GuestArch
    @State private var scsihw: String

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        arch = VMHardware.arch(state)
        _scsihw = State(initialValue: state["scsihw"] ?? "__default__")
    }

    var body: some View {
        ConfigEditSheet(title: "SCSI 控制器") {
            var patch = model.patch()
            patch.set("scsihw", scsihw == "__default__" ? nil : scsihw)
            return await model.apply(patch, privilege: .vmConfigHWType)
        } content: {
            Section {
                OptionPicker(title: "类型", options: QemuWizardOptions.scsiControllers(for: arch), selection: $scsihw)
            } footer: {
                Text("运行中修改要在重启后才生效。")
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: Disks

/// Bandwidth limits of a disk (`mbps_*`, `iops_*`).
private struct BandwidthRows: View {
    @Binding var mbpsRd: Double?
    @Binding var mbpsWr: Double?
    @Binding var iopsRd: Int?
    @Binding var iopsWr: Int?

    var body: some View {
        Section {
            OptionalDoubleField(title: "读取限制 (MB/s)", value: $mbpsRd, prompt: String(localized: "不限"))
            OptionalDoubleField(title: "写入限制 (MB/s)", value: $mbpsWr, prompt: String(localized: "不限"))
            OptionalIntField(title: "读取限制 (ops/s)", value: $iopsRd, prompt: String(localized: "不限"))
            OptionalIntField(title: "写入限制 (ops/s)", value: $iopsWr, prompt: String(localized: "不限"))
        } header: {
            Text("带宽")
        } footer: {
            Text("留空表示不限制。")
        }
    }
}

/// Options of an attached disk; other keys of its config are kept.
struct DiskOptionsEditor: View {
    let model: GuestConfigModel
    let device: VMDevice
    @State private var drive: DriveOptions

    init(model: GuestConfigModel, device: VMDevice) {
        self.model = model
        self.device = device
        _drive = State(initialValue: DriveOptions(key: device.key, value: device.value))
    }

    private func number(_ key: String) -> Binding<Double?> {
        Binding(get: { drive.number(key) }, set: { drive.setNumber(key, $0) })
    }

    private func integer(_ key: String) -> Binding<Int?> {
        Binding(get: { drive.number(key).map { Int($0) } }, set: { drive.setNumber(key, $0.map(Double.init)) })
    }

    var body: some View {
        ConfigEditSheet(title: "编辑 \(device.key)") {
            var patch = model.patch()
            patch.set(device.key, drive.string)
            return await model.apply(patch, privilege: .vmConfigDisk, asTask: true, taskTitle: String(localized: "更新 \(device.key)"))
        } content: {
            Section {
                LabeledContent("磁盘映像") {
                    Text(verbatim: drive.volume).lineLimit(1).truncationMode(.middle)
                }
                OptionPicker(title: "缓存", options: QemuWizardOptions.cache, selection: $drive.cache)
                Toggle("丢弃", isOn: $drive.discard)
                    .accessibilityIdentifier("disk-discard")
                Toggle("IO 线程", isOn: $drive.iothread).disabled(!drive.supportsIOThread)
                Toggle("SSD 仿真", isOn: $drive.ssd).disabled(!drive.supportsSSD)
                Toggle("只读", isOn: $drive.readOnly).disabled(!drive.supportsReadOnly)
                Toggle("备份", isOn: $drive.backup)
                Toggle("跳过复制", isOn: $drive.skipReplication)
                OptionPicker(title: "异步 IO", options: QemuWizardOptions.aio, selection: $drive.aio)
            } footer: {
                Text("大小在「扩容」里修改。运行中改缓存、丢弃、IO 线程、SSD、只读或异步 IO 要在重启后才生效。")
            }
            BandwidthRows(mbpsRd: number("mbps_rd"), mbpsWr: number("mbps_wr"), iopsRd: integer("iops_rd"), iopsWr: integer("iops_wr"))
        }
    }
}

/// New disk, or attaching an unused disk to a bus slot.
struct DiskAddEditor: View {
    let model: GuestConfigModel
    let state: GuestConfigState
    let unused: VMDevice?
    let arch: GuestArch
    let scsihw: String
    @State private var data: WizardData
    @State private var draft: VMDiskDraft

    init(model: GuestConfigModel, state: GuestConfigState, unused: VMDevice?) {
        self.model = model
        self.state = state
        self.unused = unused
        arch = VMHardware.arch(state)
        scsihw = state["scsihw"] ?? ""
        _data = State(initialValue: WizardData(connection: model.connection))
        let bus: DiskBus = VMHardware.arch(state) == .aarch64 ? .virtio : .scsi
        var draft = VMDiskDraft(bus: bus, device: VMHardware.freeDevice(state, bus: bus) ?? 0)
        draft.normalizeForBus(scsihw: state["scsihw"] ?? "")
        if let unused {
            draft.target.selectExisting = true
            draft.target.existingVolume = unused.volume
            draft.target.storage = unused.volume.split(separator: ":").first.map(String.init) ?? ""
        }
        _draft = State(initialValue: draft)
    }

    private var slotTaken: Bool { state.isUsed(draft.key) }
    private var valid: Bool {
        !slotTaken && (unused != nil || (!draft.target.storage.isEmpty && draft.size > 0))
    }

    var body: some View {
        ConfigEditSheet(title: unused == nil ? "添加硬盘" : "附加磁盘", canSave: valid, saveTitle: unused == nil ? "添加" : "附加") {
            var patch = model.patch()
            patch.set(draft.key, draft.configString)
            return await model.apply(patch, privilege: .vmConfigDisk, asTask: true, taskTitle: String(localized: "添加 \(draft.key)"))
        } content: {
            Section {
                if let unused {
                    LabeledContent("磁盘映像") {
                        Text(verbatim: unused.volume).lineLimit(1).truncationMode(.middle)
                    }
                }
                Picker("总线", selection: Binding(get: { draft.bus }, set: { bus in
                    draft.bus = bus
                    draft.device = VMHardware.freeDevice(state, bus: bus) ?? 0
                    draft.normalizeForBus(scsihw: scsihw)
                })) {
                    ForEach(DiskBus.available(for: arch)) { Text(verbatim: $0.title).tag($0) }
                }
                Stepper(value: $draft.device, in: 0...(draft.bus.maxDevices - 1)) {
                    LabeledContent("设备", value: "\(draft.device)")
                }
                if unused == nil {
                    DiskTargetRows(storageTitle: "存储", data: data, node: model.guest.node, target: $draft.target)
                    if !draft.target.selectExisting {
                        OptionalDoubleField(title: "磁盘大小 (GiB)", value: Binding(get: { draft.size }, set: { draft.size = $0 ?? 0 }))
                    }
                }
            } footer: {
                if slotTaken {
                    Text("\(draft.key) 已被占用，请换一个设备号。").foregroundStyle(.red)
                } else if model.isRunning && (draft.bus == .ide || draft.bus == .sata) {
                    Text("虚拟机运行中：IDE / SATA 磁盘要在重启后才会接上。")
                }
            }
            Section("选项") {
                OptionPicker(title: "缓存", options: QemuWizardOptions.cache, selection: $draft.cache)
                Toggle("丢弃", isOn: $draft.discard)
                Toggle("IO 线程", isOn: $draft.iothread).disabled(!draft.supportsIOThread)
                Toggle("SSD 仿真", isOn: $draft.ssd).disabled(!draft.supportsSSD)
                Toggle("备份", isOn: $draft.backup)
                Toggle("跳过复制", isOn: $draft.skipReplication)
            }
        }
        .task {
            await data.loadNode(model.guest.node, contents: ["images"])
            if unused == nil, draft.target.storage.isEmpty, let first = data.storages("images").first {
                draft.target.select(first)
            }
        }
    }
}

struct MoveDiskEditor: View {
    let model: GuestConfigModel
    let device: VMDevice
    @State private var data: WizardData
    @State private var target = DiskTarget()
    @State private var deleteSource = false

    init(model: GuestConfigModel, device: VMDevice) {
        self.model = model
        self.device = device
        _data = State(initialValue: WizardData(connection: model.connection))
    }

    private var currentStorage: String { device.volume.split(separator: ":").first.map(String.init) ?? "" }

    var body: some View {
        ConfigEditSheet(title: "移动磁盘", canSave: !target.storage.isEmpty, saveTitle: "移动") {
            let guest = model.guest
            let key = device.key
            let target = self.target
            let deleteSource = self.deleteSource
            let result = await model.connection.run(.vmConfigDisk, on: guest.aclPath) { client in
                try await client.moveDisk(guest, disk: key, storage: target.storage, format: target.format, deleteSource: deleteSource)
            }
            switch result {
            case .success(let upid):
                model.queued = TrackedTask(upid: upid, title: String(localized: "移动 \(key)"))
                return nil
            case .failure(let failure):
                return failure.message
            }
        } content: {
            Section {
                LabeledContent("磁盘", value: device.key)
                LabeledContent("当前存储", value: currentStorage)
                StoragePickerRow(title: "目标存储", storages: data.storages("images"), selection: Binding(
                    get: { target.storage },
                    set: { name in if let storage = data.storage(name, content: "images") { target.select(storage) } else { target.storage = name } }
                ))
                if let storage = data.storage(target.storage, content: "images"), storage.offersFormatChoice {
                    Picker("格式", selection: Binding(get: { target.format ?? storage.preferredFormat }, set: { target.format = $0 })) {
                        ForEach(storage.formatChoices) { Text(CloneView.formatTitle($0)).tag($0) }
                    }
                }
                Toggle("删除源", isOn: $deleteSource)
                    .accessibilityIdentifier("move-delete-source")
            } footer: {
                Text(deleteSource ? "移动完成后删除原来的磁盘映像。" : "不删除源时，原来的映像会留作「未使用的磁盘」。")
            }
        }
        .presentationDetents([.medium, .large])
        .task { await data.loadNode(model.guest.node, contents: ["images"]) }
    }
}

// MARK: CD/DVD

struct CDEditor: View {
    let model: GuestConfigModel
    let state: GuestConfigState
    let device: VMDevice?
    @State private var data: WizardData
    @State private var drive: CDDrive
    @State private var storage: String
    @State private var bus: DiskBus
    @State private var number: Int

    init(model: GuestConfigModel, state: GuestConfigState, device: VMDevice?) {
        self.model = model
        self.state = state
        self.device = device
        _data = State(initialValue: WizardData(connection: model.connection))
        let drive = CDDrive(device?.value)
        _drive = State(initialValue: device == nil ? CDDrive("none,media=cdrom") : drive)
        _storage = State(initialValue: drive.isoStorage ?? "")
        let bus: DiskBus = VMHardware.arch(state) == .aarch64 ? .scsi : .ide
        _bus = State(initialValue: bus)
        let preferred = bus == .ide && !state.isUsed("ide2") ? 2 : (VMHardware.freeDevice(state, bus: bus) ?? 0)
        _number = State(initialValue: preferred)
    }

    private var key: String { device?.key ?? "\(bus.rawValue)\(number)" }
    private var valid: Bool { drive.isComplete && (device != nil || !state.isUsed(key)) }

    var body: some View {
        ConfigEditSheet(title: device == nil ? "添加 CD/DVD 驱动器" : "CD/DVD 驱动器 (\(key))", canSave: valid, saveTitle: device == nil ? "添加" : "保存") {
            var patch = model.patch()
            patch.set(key, drive.string)
            return await model.apply(patch, privilege: .vmConfigCDROM, asTask: true, taskTitle: String(localized: "更新 \(key)"))
        } content: {
            if device == nil {
                Section {
                    Picker("总线", selection: Binding(get: { bus }, set: { value in
                        bus = value
                        number = VMHardware.freeDevice(state, bus: value) ?? 0
                    })) {
                        ForEach(DiskBus.available(for: VMHardware.arch(state)).filter { $0 != .virtio }) { Text(verbatim: $0.title).tag($0) }
                    }
                    Stepper(value: $number, in: 0...(bus.maxDevices - 1)) {
                        LabeledContent("设备", value: "\(number)")
                    }
                } footer: {
                    if state.isUsed(key) { Text("\(key) 已被占用。").foregroundStyle(.red) }
                }
            }
            Section {
                Picker("介质", selection: $drive.media) {
                    Text("ISO 镜像").tag(CDMedia.iso)
                    Text("物理驱动器").tag(CDMedia.cdrom)
                    Text("无介质").tag(CDMedia.none)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("cd-media")
                if drive.media == .iso {
                    StoragePickerRow(title: "存储", storages: data.storages("iso"), selection: $storage)
                    VolumePickerRow(title: "ISO 镜像", data: data, node: model.guest.node, storage: storage, content: "iso", selection: $drive.isoVolume)
                }
            } footer: {
                if drive.media == .cdrom {
                    Text("使用节点上的物理光驱，需要 Sys.Console 权限。")
                } else if device != nil {
                    Text("更换或弹出介质会立即生效。")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            await data.loadNode(model.guest.node, contents: ["iso"])
            if storage.isEmpty, let first = data.storages("iso").first { storage = first.storage }
        }
    }
}

// MARK: Network

struct NetEditor: View {
    let model: GuestConfigModel
    let state: GuestConfigState
    let device: VMDevice?
    @State private var data: WizardData
    @State private var net: NetDevice

    init(model: GuestConfigModel, state: GuestConfigState, device: VMDevice?) {
        self.model = model
        self.state = state
        self.device = device
        _data = State(initialValue: WizardData(connection: model.connection))
        if let device {
            _net = State(initialValue: NetDevice(device.value))
        } else {
            let defaults = QemuOSDefaults.get(ostype: state["ostype"] ?? "other", arch: VMHardware.arch(state))
            _net = State(initialValue: NetDevice(model: defaults.networkCard, bridge: ""))
        }
    }

    private var key: String? { device?.key ?? state.firstFree("net", in: 0...31) }

    var body: some View {
        ConfigEditSheet(title: device == nil ? "添加网络设备" : "网络设备 (\(key ?? ""))", canSave: net.isValid && key != nil, saveTitle: device == nil ? "添加" : "保存") {
            guard let key else { return String(localized: "已经有 32 个网络设备。") }
            var patch = model.patch()
            patch.set(key, net.string)
            return await model.apply(patch, privilege: .vmConfigNetwork)
        } content: {
            Section {
                Picker("网桥", selection: $net.bridge) {
                    if net.bridge.isEmpty { Text("请选择").tag("") }
                    if !net.bridge.isEmpty && !data.bridges.contains(net.bridge) { Text(verbatim: net.bridge).tag(net.bridge) }
                    ForEach(data.bridges, id: \.self) { Text(verbatim: $0).tag($0) }
                }
                OptionalIntField(title: "VLAN 标签", value: $net.tag, prompt: String(localized: "无 VLAN"))
                Toggle("防火墙", isOn: $net.firewall)
                Picker("模型", selection: $net.model) {
                    if !QemuWizardOptions.networkCards.contains(where: { $0.0 == net.model }) { Text(verbatim: net.model).tag(net.model) }
                    ForEach(QemuWizardOptions.networkCards, id: \.0) { Text(verbatim: $0.1).tag($0.0) }
                }
                LabeledContent("MAC 地址") {
                    TextField("自动", text: $net.mac)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                if !net.isValidMAC {
                    Text("MAC 地址格式应为 XX:XX:XX:XX:XX:XX。").foregroundStyle(.red)
                } else if let tag = net.tag, !(1...4094).contains(tag) {
                    Text("VLAN 标签范围 1–4094。").foregroundStyle(.red)
                }
            }
            Section("高级") {
                Toggle("断开连接", isOn: $net.linkDown)
                    .accessibilityIdentifier("net-link-down")
                OptionalDoubleField(title: "速率限制 (MB/s)", value: $net.rate, prompt: String(localized: "不限"))
                OptionalIntField(title: "多队列", value: $net.queues)
                if net.model == "virtio" {
                    OptionalIntField(title: "MTU", value: $net.mtu, prompt: "1500")
                }
            }
        }
        .task {
            await data.loadNode(model.guest.node, contents: [])
            if net.bridge.isEmpty, let first = data.bridges.first { net.bridge = first }
        }
    }
}

// MARK: Add-only devices

struct EFIDiskAddEditor: View {
    let model: GuestConfigModel
    let isOVMF: Bool
    @State private var data: WizardData
    @State private var target = DiskTarget()
    @State private var preEnrolled = true

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        isOVMF = state["bios"] == "ovmf" || VMHardware.arch(state) == .aarch64
        _data = State(initialValue: WizardData(connection: model.connection))
    }

    var body: some View {
        ConfigEditSheet(title: "添加 EFI 磁盘", canSave: !target.storage.isEmpty, saveTitle: "添加") {
            var patch = model.patch()
            patch.set("efidisk0", VMDeviceValue.efiDisk(storage: target.storage, format: target.format, preEnrolledKeys: preEnrolled))
            return await model.apply(patch, privilege: .vmConfigDisk, asTask: true, taskTitle: String(localized: "添加 EFI 磁盘"))
        } content: {
            if !isOVMF {
                Section { ErrorBanner(message: String(localized: "警告：虚拟机当前不使用 OVMF (UEFI) 作为 BIOS。")) }
            }
            Section {
                DiskTargetRows(storageTitle: "存储", data: data, node: model.guest.node, target: $target)
                Toggle("预注册密钥", isOn: $preEnrolled)
            } footer: {
                Text("预注册密钥会启用安全启动，并注册 Microsoft 与发行版的证书。")
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            await data.loadNode(model.guest.node, contents: ["images"])
            if target.storage.isEmpty, let first = data.storages("images").first { target.select(first) }
        }
    }
}

struct TPMAddEditor: View {
    let model: GuestConfigModel
    let arch: GuestArch
    @State private var data: WizardData
    @State private var target = DiskTarget()
    @State private var version = "v2.0"

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        arch = VMHardware.arch(state)
        _data = State(initialValue: WizardData(connection: model.connection))
    }

    var body: some View {
        ConfigEditSheet(title: "添加 TPM 状态", canSave: !target.storage.isEmpty, saveTitle: "添加") {
            var patch = model.patch()
            patch.set("tpmstate0", VMDeviceValue.tpmState(storage: target.storage, format: target.format, version: version))
            return await model.apply(patch, privilege: .vmConfigDisk)
        } content: {
            Section {
                DiskTargetRows(storageTitle: "存储", data: data, node: model.guest.node, target: $target)
                Picker("版本", selection: $version) {
                    ForEach(QemuWizardOptions.tpmVersions(for: arch), id: \.self) { Text(verbatim: $0).tag($0) }
                }
            } footer: {
                Text("创建后不能再更改 TPM 版本。Windows 11 需要 v2.0。")
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            await data.loadNode(model.guest.node, contents: ["images"])
            if target.storage.isEmpty, let first = data.storages("images").first { target.select(first) }
        }
    }
}

struct USBAddEditor: View {
    let model: GuestConfigModel
    let key: String?

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        key = state.firstFree("usb", in: 0...(VMHardware.maxUSB(state) - 1))
    }

    var body: some View {
        ConfigEditSheet(title: "添加 USB 设备", canSave: key != nil, saveTitle: "添加") {
            guard let key else { return String(localized: "USB 设备已达上限。") }
            var patch = model.patch()
            patch.set(key, "spice")
            return await model.apply(patch, privilege: .vmConfigHWType)
        } content: {
            Section {
                LabeledContent("设备", value: key ?? "–")
                LabeledContent("类型", value: String(localized: "Spice 端口"))
            } footer: {
                Text("Spice 端口把 SPICE 客户端所在电脑的 USB 设备转接给虚拟机。直通节点上的 USB 设备需要 root，请在电脑上操作。")
            }
        }
        .presentationDetents([.medium])
    }
}

struct SerialAddEditor: View {
    let model: GuestConfigModel
    let free: [Int]
    @State private var number: Int

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        free = (0...3).filter { !state.isUsed("serial\($0)") }
        _number = State(initialValue: (0...3).first { !state.isUsed("serial\($0)") } ?? 0)
    }

    var body: some View {
        ConfigEditSheet(title: "添加串行端口", canSave: free.contains(number), saveTitle: "添加") {
            var patch = model.patch()
            patch.set("serial\(number)", "socket")
            return await model.apply(patch, privilege: .vmConfigHWType)
        } content: {
            Section {
                Picker("串行端口", selection: $number) {
                    ForEach(free, id: \.self) { Text(verbatim: "serial\($0)").tag($0) }
                }
            } footer: {
                Text("添加为 socket 类型，可以用作串行终端（显示里选「串行终端」）。")
            }
        }
        .presentationDetents([.medium])
    }
}

struct AudioEditor: View {
    let model: GuestConfigModel
    let device: VMDevice?
    @State private var audio: AudioSetting

    init(model: GuestConfigModel, state: GuestConfigState, device: VMDevice?) {
        self.model = model
        self.device = device
        _audio = State(initialValue: AudioSetting(device?.value))
    }

    var body: some View {
        ConfigEditSheet(title: device == nil ? "添加音频设备" : "音频设备", saveTitle: device == nil ? "添加" : "保存") {
            var patch = model.patch()
            patch.set("audio0", audio.string)
            return await model.apply(patch, privilege: .vmConfigHWType)
        } content: {
            Section {
                Picker("音频设备", selection: $audio.device) {
                    ForEach(VMDeviceValue.audioDevices, id: \.self) { Text(verbatim: $0).tag($0) }
                }
                Picker("后端驱动", selection: $audio.driver) {
                    Text(verbatim: "SPICE").tag("spice")
                    Text("无 (虚拟设备)").tag("none")
                }
            } footer: {
                Text("运行中修改要在重启后才生效。")
            }
        }
        .presentationDetents([.medium])
    }
}

struct RNGEditor: View {
    let model: GuestConfigModel
    let device: VMDevice?
    @State private var rng: RNGSetting

    init(model: GuestConfigModel, state: GuestConfigState, device: VMDevice?) {
        self.model = model
        self.device = device
        _rng = State(initialValue: RNGSetting(device?.value))
    }

    var body: some View {
        ConfigEditSheet(title: device == nil ? "添加 VirtIO RNG" : "VirtIO RNG", canSave: rng.isValid, saveTitle: device == nil ? "添加" : "保存") {
            var patch = model.patch()
            patch.set("rng0", rng.string)
            return await model.apply(patch, privilege: .vmConfigHWType)
        } content: {
            Section {
                Picker("熵源", selection: $rng.source) {
                    ForEach(VMDeviceValue.rngSources, id: \.self) { Text(verbatim: $0).tag($0) }
                }
                OptionalIntField(title: "限制 (字节/周期)", value: $rng.maxBytes, prompt: String(localized: "无限制"))
                OptionalIntField(title: "周期 (毫秒)", value: $rng.period, prompt: "1000")
            } footer: {
                if rng.maxBytes == nil {
                    Text("禁用限制器可能会导致客户机使主机过载。请谨慎操作。").foregroundStyle(.orange)
                } else if rng.source == "/dev/hwrng" {
                    Text("/dev/hwrng 需要硬件随机数映射权限。")
                } else {
                    Text("运行中修改要在重启后才生效。")
                }
            }
        }
        .presentationDetents([.medium])
    }
}
