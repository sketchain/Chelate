import PVEKit
import SwiftUI

/// 「硬件」 of a VM (`qemu/HardwareView.js`): processor, memory, BIOS, display, machine, SCSI
/// controller and every device. Devices are added from the + menu; a device's menu edits,
/// resizes, moves, detaches or removes it. Detaching and removing always ask in a centered
/// alert; removing an unused disk says that its data is destroyed.
struct VMHardwarePage: View {
    @State private var model: GuestConfigModel

    enum AddKind: String, CaseIterable, Identifiable {
        case disk, cdrom, network, efi, tpm, usb, serial, audio, rng
        var id: String { rawValue }
    }

    enum Sheet: Identifiable {
        case processor, memory, bios, display, machine, scsihw
        case add(AddKind)
        case edit(VMDevice)
        case attach(VMDevice)
        case move(VMDevice)
        case resize(GuestDisk)

        var id: String {
            switch self {
            case .processor: return "processor"
            case .memory: return "memory"
            case .bios: return "bios"
            case .display: return "display"
            case .machine: return "machine"
            case .scsihw: return "scsihw"
            case .add(let kind): return "add-\(kind.rawValue)"
            case .edit(let device): return "edit-\(device.key)"
            case .attach(let device): return "attach-\(device.key)"
            case .move(let device): return "move-\(device.key)"
            case .resize(let disk): return "resize-\(disk.key)"
            }
        }
    }

    @State private var sheet: Sheet?
    @State private var removing: VMDevice?

    init(connection: ServerConnection, guest: GuestRef) {
        _model = State(initialValue: GuestConfigModel(connection: connection, guest: guest))
    }

    var body: some View {
        List {
            if let error = model.error {
                Section {
                    if case .forbidden = error {
                        NoPermissionLabel(text: "无权限查看硬件配置（需要 VM.Audit）")
                    } else {
                        ErrorBanner(message: error.message) { Task { await model.load() } }
                    }
                }
            }
            if let state = model.state {
                content(state)
            } else if model.error == nil {
                HStack { Spacer(); ProgressView(); Spacer() }
            }
        }
        .navigationTitle("硬件")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if let state = model.state { addMenu(state) }
            }
        }
        .refreshable { await model.load() }
        .task {
            await model.connection.loadPermissions(path: model.guest.aclPath)
            await model.load()
        }
        .sheet(item: $sheet, onDismiss: { model.showQueued() }) { sheet in
            if let state = model.state { editor(sheet, state: state) }
        }
        .onChange(of: model.queued) { _, _ in if sheet == nil { model.showQueued() } }
        .sheet(item: $model.tracked) { task in
            TaskMonitorSheet(connection: model.connection, task: task) { Task { await model.load() } }
        }
        .alert(removeTitle, isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { device in
            Button("取消", role: .cancel) {}
            Button(device.removeIsDetach ? LocalizedStringKey("分离") : LocalizedStringKey("移除"), role: .destructive) {
                Task { await model.remove(device, privilege: Self.privilege(device.kind)) }
            }
            .accessibilityIdentifier("hardware-remove-confirm")
        } message: { device in
            Text(removeMessage(device))
        }
        .alert("操作未完成", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("好") {}
        } message: {
            Text(model.message ?? "")
        }
    }

    private var removeTitle: String {
        guard let removing else { return "" }
        return removing.removeIsDetach ? String(localized: "确定要分离「\(removing.title)」吗？") : String(localized: "确定要移除「\(removing.title)」吗？")
    }

    private func removeMessage(_ device: VMDevice) -> String {
        switch device.kind {
        case .unused: return String(localized: "这将永久删除磁盘 \(device.volume) 上的所有数据。")
        case .vmstate: return String(localized: "保存的虚拟机状态将永久丢失。")
        case .hardDisk: return String(localized: "磁盘会变成「未使用的磁盘」，数据保留，之后可以重新附加。")
        default: return model.isRunning ? String(localized: "虚拟机运行中，部分设备要在重启后才会移除。") : ""
        }
    }

    static func privilege(_ kind: VMDeviceKind) -> Privilege {
        switch kind {
        case .hardDisk, .efiDisk, .tpmState, .unused, .virtiofs, .vmstate: return .vmConfigDisk
        case .cdrom: return .vmConfigCDROM
        case .cloudinit: return .vmConfigCloudinit
        case .network: return .vmConfigNetwork
        case .usb, .pci, .serial, .audio, .rng: return .vmConfigHWType
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ state: GuestConfigState) -> some View {
        Section("处理器与内存") {
            simpleRow(.processor, "处理器", value: VMHardware.processorDisplay(state), keys: ["sockets", "cores", "cpu", "numa", "vcpus", "cpulimit", "cpuunits", "affinity"], privilege: .vmConfigCPU, state: state)
            simpleRow(.memory, "内存", value: VMHardware.memoryDisplay(state), keys: ["memory", "balloon", "shares", "allow-ksm"], privilege: .vmConfigMemory, state: state)
        }
        Section("固件与芯片组") {
            simpleRow(.bios, "BIOS", value: VMHardware.biosDisplay(state), keys: ["bios"], privilege: .vmConfigOptions, state: state)
            simpleRow(.display, "显示", value: VMHardware.vgaDisplay(state), keys: ["vga"], privilege: .vmConfigHWType, state: state)
            simpleRow(.machine, "机型", value: VMHardware.machineDisplay(state), keys: ["machine"], privilege: .vmConfigHWType, state: state)
            simpleRow(.scsihw, "SCSI 控制器", value: VMHardware.scsihwDisplay(state["scsihw"]), keys: ["scsihw"], privilege: .vmConfigHWType, state: state)
        }
        let devices = VMHardware.devices(state)
        Section {
            if devices.isEmpty {
                Text("没有设备").foregroundStyle(.secondary)
            }
            ForEach(devices) { device in
                deviceRow(device, state: state)
            }
        } header: {
            Text("设备")
        } footer: {
            Text("点按设备查看可用操作。标「重启后生效」的改动可以左滑还原。")
        }
    }

    private func simpleRow(_ sheet: Sheet, _ title: LocalizedStringKey, value: String, keys: [String], privilege: Privilege, state: GuestConfigState) -> some View {
        let enabled = model.can(privilege)
        return Button { self.sheet = sheet } label: {
            ConfigRow(title: title, value: value, pending: state.anyPending(keys), editable: enabled)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityIdentifier("hardware-\(sheet.id)")
        .modifier(RevertSwipe(pending: state.anyPending(keys)) { await model.revert(keys.filter { state.isPending($0) }, privilege: privilege) })
    }

    private func icon(_ kind: VMDeviceKind) -> String {
        switch kind {
        case .hardDisk: return "internaldrive"
        case .cdrom: return "opticaldisc"
        case .cloudinit: return "cloud"
        case .network: return "network"
        case .efiDisk, .tpmState: return "lock.shield"
        case .usb: return "cable.connector"
        case .pci: return "memorychip"
        case .serial: return "terminal"
        case .audio: return "speaker.wave.2"
        case .rng: return "dice"
        case .virtiofs: return "folder"
        case .unused: return "externaldrive.badge.minus"
        case .vmstate: return "moon.zzz"
        }
    }

    private func deviceRow(_ device: VMDevice, state: GuestConfigState) -> some View {
        let privilege = Self.privilege(device.kind)
        let allowed = model.can(privilege)
        let pending = device.state != .applied
        return Menu {
            if device.state == .deleted {
                Button("还原", systemImage: "arrow.uturn.backward") { Task { await model.revert([device.key], privilege: privilege) } }
            } else {
                actions(device, state: state)
                if device.state == .changed || device.state == .added {
                    Button("还原", systemImage: "arrow.uturn.backward") { Task { await model.revert([device.key], privilege: privilege) } }
                }
                Divider()
                Button(device.removeIsDetach ? LocalizedStringKey("分离") : LocalizedStringKey("移除"), systemImage: device.removeIsDetach ? "eject" : "trash", role: .destructive) {
                    removing = device
                }
                .accessibilityIdentifier("hardware-remove")
            }
        } label: {
            ConfigRow(verbatim: device.title, value: device.value, pending: pending, deleted: device.state == .deleted, editable: allowed, icon: icon(device.kind))
                .foregroundStyle(Color.primary)
        }
        .buttonStyle(.plain)
        .disabled(!allowed)
        .accessibilityIdentifier("device-\(device.key)")
        .modifier(RevertSwipe(pending: pending) { await model.revert([device.key], privilege: privilege) })
    }

    @ViewBuilder
    private func actions(_ device: VMDevice, state: GuestConfigState) -> some View {
        switch device.kind {
        case .hardDisk:
            Button("编辑选项", systemImage: "slider.horizontal.3") { sheet = .edit(device) }
                .accessibilityIdentifier("hardware-edit")
            if device.state == .applied {
                Button("扩容", systemImage: "arrow.up.left.and.arrow.down.right") { sheet = .resize(GuestDisk(key: device.key, config: device.value)) }
                    .accessibilityIdentifier("hardware-resize")
                Button("移动存储", systemImage: "arrow.right.doc.on.clipboard") { sheet = .move(device) }
                    .accessibilityIdentifier("hardware-move")
            }
        case .cdrom:
            Button("更换介质", systemImage: "opticaldisc") { sheet = .edit(device) }
                .accessibilityIdentifier("hardware-edit")
            if CDDrive(device.value).media == .iso {
                Button("弹出", systemImage: "eject") {
                    var cd = CDDrive(device.value)
                    cd.media = .none
                    var patch = model.patch()
                    patch.set(device.key, cd.string)
                    Task {
                        if let failure = await model.apply(patch, privilege: .vmConfigCDROM, asTask: true) { model.message = failure }
                    }
                }
                .accessibilityIdentifier("hardware-eject")
            }
        case .network, .audio, .rng:
            Button("编辑", systemImage: "slider.horizontal.3") { sheet = .edit(device) }
                .accessibilityIdentifier("hardware-edit")
        case .efiDisk:
            if device.state == .applied {
                Button("移动存储", systemImage: "arrow.right.doc.on.clipboard") { sheet = .move(device) }
                    .accessibilityIdentifier("hardware-move")
            }
        case .tpmState:
            if device.state == .applied && !model.isRunning {
                Button("移动存储", systemImage: "arrow.right.doc.on.clipboard") { sheet = .move(device) }
                    .accessibilityIdentifier("hardware-move")
            }
        case .unused:
            Button("附加", systemImage: "link") { sheet = .attach(device) }
                .accessibilityIdentifier("hardware-attach")
        case .cloudinit, .usb, .pci, .serial, .virtiofs, .vmstate:
            EmptyView()
        }
    }

    private func addMenu(_ state: GuestConfigState) -> some View {
        Menu {
            Button("硬盘", systemImage: "internaldrive") { sheet = .add(.disk) }
                .disabled(!model.can(.vmConfigDisk))
            Button("CD/DVD 驱动器", systemImage: "opticaldisc") { sheet = .add(.cdrom) }
                .disabled(!model.can(.vmConfigCDROM))
            Button("网络设备", systemImage: "network") { sheet = .add(.network) }
                .disabled(!model.can(.vmConfigNetwork) || state.firstFree("net", in: 0...31) == nil)
            Divider()
            Button("EFI 磁盘", systemImage: "lock.shield") { sheet = .add(.efi) }
                .disabled(!model.can(.vmConfigDisk) || state.isUsed("efidisk0"))
            Button("TPM 状态", systemImage: "lock.shield") { sheet = .add(.tpm) }
                .disabled(!model.can(.vmConfigDisk) || state.isUsed("tpmstate0"))
            Divider()
            Button("USB 设备", systemImage: "cable.connector") { sheet = .add(.usb) }
                .disabled(!model.can(.vmConfigHWType) || state.count(#"^usb\d+$"#) >= VMHardware.maxUSB(state))
            Button("串行端口", systemImage: "terminal") { sheet = .add(.serial) }
                .disabled(!model.can(.vmConfigHWType) || state.firstFree("serial", in: 0...3) == nil)
            Button("音频设备", systemImage: "speaker.wave.2") { sheet = .add(.audio) }
                .disabled(!model.can(.vmConfigHWType) || state.isUsed("audio0"))
            Button("VirtIO RNG", systemImage: "dice") { sheet = .add(.rng) }
                .disabled(!model.can(.vmConfigHWType) || state.isUsed("rng0"))
        } label: {
            Label("添加", systemImage: "plus")
        }
        .accessibilityIdentifier("hardware-add")
    }

    // MARK: Editors

    @ViewBuilder
    private func editor(_ sheet: Sheet, state: GuestConfigState) -> some View {
        let hardware = GuestHardware(type: .qemu, pending: Array(state.entries.values))
        switch sheet {
        case .processor:
            ProcessorEditView(guest: model.guest, hardware: hardware) { change in await applyHardware(change, privilege: .vmConfigCPU) }
        case .memory:
            MemoryEditView(guest: model.guest, hardware: hardware) { change in await applyHardware(change, privilege: .vmConfigMemory) }
        case .bios: BIOSEditor(model: model, state: state)
        case .display: DisplayEditor(model: model, state: state)
        case .machine: MachineEditor(model: model, state: state)
        case .scsihw: SCSIControllerEditor(model: model, state: state)
        case .add(let kind):
            switch kind {
            case .disk: DiskAddEditor(model: model, state: state, unused: nil)
            case .cdrom: CDEditor(model: model, state: state, device: nil)
            case .network: NetEditor(model: model, state: state, device: nil)
            case .efi: EFIDiskAddEditor(model: model, state: state)
            case .tpm: TPMAddEditor(model: model, state: state)
            case .usb: USBAddEditor(model: model, state: state)
            case .serial: SerialAddEditor(model: model, state: state)
            case .audio: AudioEditor(model: model, state: state, device: nil)
            case .rng: RNGEditor(model: model, state: state, device: nil)
            }
        case .edit(let device):
            switch device.kind {
            case .cdrom: CDEditor(model: model, state: state, device: device)
            case .network: NetEditor(model: model, state: state, device: device)
            case .audio: AudioEditor(model: model, state: state, device: device)
            case .rng: RNGEditor(model: model, state: state, device: device)
            default: DiskOptionsEditor(model: model, device: device)
            }
        case .attach(let device): DiskAddEditor(model: model, state: state, unused: device)
        case .move(let device): MoveDiskEditor(model: model, device: device)
        case .resize(let disk):
            DiskResizeView(disk: disk) { resize in await resizeDisk(resize) }
        }
    }

    private func applyHardware(_ change: HardwareChange, privilege: Privilege) async -> String? {
        let guest = model.guest
        let result = await model.connection.run(privilege, on: guest.aclPath) { client in
            try await client.updateHardware(guest, change)
        }
        switch result {
        case .success:
            sheet = nil
            await model.load()
            return nil
        case .failure(let failure):
            return failure.message
        }
    }

    private func resizeDisk(_ resize: DiskResize) async -> String? {
        let guest = model.guest
        let result = await model.connection.run(.vmConfigDisk, on: guest.aclPath) { client in
            try await client.resizeDisk(guest, resize)
        }
        switch result {
        case .success(let upid):
            sheet = nil
            if let upid {
                model.queued = TrackedTask(upid: upid, title: String(localized: "扩容 \(resize.disk.key)"))
            } else {
                await model.load()
            }
            return nil
        case .failure(let failure):
            return failure.message
        }
    }
}
