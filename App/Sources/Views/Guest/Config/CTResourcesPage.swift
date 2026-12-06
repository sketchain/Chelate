import PVEKit
import SwiftUI

/// 「资源」 of a container: memory, swap, CPU (`lxc/Resources.js`), root disk, mount points,
/// unused volumes and devices, and network interfaces (`lxc/Network.js`). Device passthrough is
/// shown but only root can change it in the WebUI.
struct CTResourcesPage: View {
    @State private var model: GuestConfigModel

    enum Sheet: Identifiable {
        case memory, cpu, addMount, editMount(CTVolume), attach(CTVolume), move(CTVolume), resize(GuestDisk)
        case addNet, editNet(String)

        var id: String {
            switch self {
            case .memory: return "memory"
            case .cpu: return "cpu"
            case .addMount: return "add-mount"
            case .editMount(let volume): return "edit-\(volume.key)"
            case .attach(let volume): return "attach-\(volume.key)"
            case .move(let volume): return "move-\(volume.key)"
            case .resize(let disk): return "resize-\(disk.key)"
            case .addNet: return "add-net"
            case .editNet(let key): return "net-\(key)"
            }
        }
    }

    /// A row waiting for the removal confirmation.
    struct Removal: Identifiable {
        var id: String { key }
        let key: String
        let title: String
        let detach: Bool
        let message: String
        let privilege: Privilege
    }

    @State private var sheet: Sheet?
    @State private var removing: Removal?

    init(connection: ServerConnection, guest: GuestRef) {
        _model = State(initialValue: GuestConfigModel(connection: connection, guest: guest))
    }

    var body: some View {
        List {
            if let error = model.error {
                Section {
                    if case .forbidden = error {
                        NoPermissionLabel(text: "无权限查看资源（需要 VM.Audit）")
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
        .navigationTitle("资源")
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
        .sheet(item: $model.tracked) { task in
            TaskMonitorSheet(connection: model.connection, task: task) { Task { await model.load() } }
        }
        .alert(removing.map { $0.detach ? String(localized: "确定要分离「\($0.title)」吗？") : String(localized: "确定要移除「\($0.title)」吗？") } ?? "",
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { removal in
            Button("取消", role: .cancel) {}
            Button(removal.detach ? LocalizedStringKey("分离") : LocalizedStringKey("移除"), role: .destructive) {
                Task { await remove(removal) }
            }
            .accessibilityIdentifier("resource-remove-confirm")
        } message: { removal in
            Text(removal.message)
        }
        .alert("操作未完成", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("好") {}
        } message: {
            Text(model.message ?? "")
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ state: GuestConfigState) -> some View {
        Section("内存与 CPU") {
            simpleRow(.memory, "内存", value: CTResources.mibDisplay(state["memory"], default: 512), keys: ["memory"], privilege: .vmConfigMemory, state: state, id: "memory")
            simpleRow(.memory, "Swap", value: CTResources.mibDisplay(state["swap"], default: 512), keys: ["swap"], privilege: .vmConfigMemory, state: state, id: "swap")
            simpleRow(.cpu, "核心", value: CTResources.coresDisplay(state), keys: ["cores", "cpulimit", "cpuunits"], privilege: .vmConfigCPU, state: state, id: "cpu")
        }
        let volumes = CTResources.volumes(state)
        Section {
            ForEach(volumes) { volume in
                volumeRow(volume, state: state)
            }
        } header: {
            Text("磁盘与挂载点")
        } footer: {
            if state.bool("protection", default: false) {
                Text("保护已开启：挂载点不能修改、删除或移动。")
            } else if model.isRunning {
                Text("容器运行中：移动存储需要先关机；分离挂载点要在下次停止后生效。")
            } else {
                Text("点按查看可用操作。")
            }
        }
        let nets = state.keys(matching: #"^net\d+$"#).sorted { (Int($0.dropFirst(3)) ?? 0) < (Int($1.dropFirst(3)) ?? 0) }
        Section {
            if nets.isEmpty {
                Text("没有网络设备").foregroundStyle(.secondary)
            }
            ForEach(nets, id: \.self) { key in
                netRow(key, state: state)
            }
        } header: {
            Text("网络")
        } footer: {
            if !model.can(.vmConfigNetwork) { MissingPermissionLabel(action: "修改网络", missing: model.missing(.vmConfigNetwork)) }
        }
    }

    private func simpleRow(_ sheet: Sheet, _ title: LocalizedStringKey, value: String, keys: [String], privilege: Privilege, state: GuestConfigState, id: String) -> some View {
        let enabled = model.can(privilege)
        return Button { self.sheet = sheet } label: {
            ConfigRow(title: title, value: value, pending: state.anyPending(keys), editable: enabled)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityIdentifier("resource-\(id)")
        .modifier(RevertSwipe(pending: state.anyPending(keys)) { await model.revert(keys.filter { state.isPending($0) }, privilege: privilege) })
    }

    private func icon(_ kind: CTDeviceKind) -> String {
        switch kind {
        case .rootfs: return "internaldrive"
        case .mountPoint: return "externaldrive"
        case .unused: return "externaldrive.badge.minus"
        case .device: return "memorychip"
        }
    }

    private func volumeRow(_ volume: CTVolume, state: GuestConfigState) -> some View {
        let isDevice = volume.kind == .device
        let allowed = isDevice ? model.isRoot : model.can(.vmConfigDisk)
        let pending = volume.state != .applied
        let protected = state.bool("protection", default: false)
        let editable = volume.isVolumeType || model.isRoot
        return Menu {
            if volume.state == .deleted {
                Button("还原", systemImage: "arrow.uturn.backward") { Task { await model.revert([volume.key], privilege: .vmConfigDisk) } }
            } else {
                switch volume.kind {
                case .rootfs, .mountPoint:
                    Button("编辑", systemImage: "slider.horizontal.3") { sheet = .editMount(volume) }
                        .disabled(!editable || protected)
                        .accessibilityIdentifier("resource-edit")
                    if volume.isVolumeType && volume.state == .applied {
                        Button("扩容", systemImage: "arrow.up.left.and.arrow.down.right") { sheet = .resize(GuestDisk(key: volume.key, config: volume.value)) }
                            .accessibilityIdentifier("resource-resize")
                        Button("移动存储", systemImage: "arrow.right.doc.on.clipboard") { sheet = .move(volume) }
                            .disabled(model.isRunning || protected)
                            .accessibilityIdentifier("resource-move")
                    }
                case .unused:
                    Button("附加", systemImage: "link") { sheet = .attach(volume) }
                        .accessibilityIdentifier("resource-attach")
                case .device:
                    EmptyView()
                }
                if volume.state != .applied {
                    Button("还原", systemImage: "arrow.uturn.backward") { Task { await model.revert([volume.key], privilege: .vmConfigDisk) } }
                }
                if volume.kind != .rootfs {
                    Divider()
                    Button(volume.kind == .mountPoint ? LocalizedStringKey("分离") : LocalizedStringKey("移除"),
                           systemImage: volume.kind == .mountPoint ? "eject" : "trash", role: .destructive) {
                        removing = removal(volume)
                    }
                    .disabled(pending || (protected && volume.kind != .device))
                    .accessibilityIdentifier("resource-remove")
                }
            }
        } label: {
            ConfigRow(verbatim: volume.title, value: volume.value, pending: pending, deleted: volume.state == .deleted, editable: allowed, icon: icon(volume.kind))
                .foregroundStyle(Color.primary)
        }
        .buttonStyle(.plain)
        .disabled(!allowed)
        .accessibilityIdentifier("volume-\(volume.key)")
        .modifier(RevertSwipe(pending: pending) { await model.revert([volume.key], privilege: .vmConfigDisk) })
    }

    private func netRow(_ key: String, state: GuestConfigState) -> some View {
        let net = CTNetDevice(state[key])
        let allowed = model.can(.vmConfigNetwork)
        let pending = state.isPending(key)
        var details = [net.bridge]
        if let tag = net.tag { details.append("VLAN \(tag)") }
        if let address = net.addressDisplay { details.append(address.replacingOccurrences(of: "\n", with: ", ")) }
        if net.linkDown { details.append(String(localized: "已断开")) }
        return Menu {
            Button("编辑", systemImage: "slider.horizontal.3") { sheet = .editNet(key) }
                .accessibilityIdentifier("resource-edit")
            if pending {
                Button("还原", systemImage: "arrow.uturn.backward") { Task { await model.revert([key], privilege: .vmConfigNetwork) } }
            }
            Divider()
            Button("移除", systemImage: "trash", role: .destructive) {
                removing = Removal(key: key, title: "\(key) (\(net.name))", detach: false,
                                   message: model.isRunning ? String(localized: "容器运行中，网卡会立即拔出。") : "",
                                   privilege: .vmConfigNetwork)
            }
            .accessibilityIdentifier("resource-remove")
        } label: {
            ConfigRow(verbatim: "\(net.name.isEmpty ? key : net.name) (\(key))", value: details.filter { !$0.isEmpty }.joined(separator: " · "),
                      pending: pending, deleted: state.isPendingDelete(key), editable: allowed, icon: "network")
                .foregroundStyle(Color.primary)
        }
        .buttonStyle(.plain)
        .disabled(!allowed)
        .accessibilityIdentifier("net-\(key)")
    }

    private func addMenu(_ state: GuestConfigState) -> some View {
        Menu {
            Button("挂载点", systemImage: "externaldrive.badge.plus") { sheet = .addMount }
                .disabled(!model.can(.vmConfigDisk) || state.firstFree("mp", in: 0...255) == nil)
                .accessibilityIdentifier("resource-add-mount")
            Button("网络设备", systemImage: "network") { sheet = .addNet }
                .disabled(!model.can(.vmConfigNetwork) || state.firstFree("net", in: 0...31) == nil)
                .accessibilityIdentifier("resource-add-net")
        } label: {
            Label("添加", systemImage: "plus")
        }
        .accessibilityIdentifier("resource-add")
    }

    private func removal(_ volume: CTVolume) -> Removal {
        let message: String
        switch volume.kind {
        case .unused: message = String(localized: "这将永久删除卷 \(volume.volume) 上的所有数据。")
        case .mountPoint:
            if !volume.isVolumeType { message = String(localized: "绑定挂载会直接移除，主机上的数据不受影响。") }
            else if model.isRunning { message = String(localized: "容器运行中，挂载点会在下次停止后分离并变成「未使用的磁盘」。") }
            else { message = String(localized: "挂载点会变成「未使用的磁盘」，数据保留，之后可以重新附加。") }
        default: message = model.isRunning ? String(localized: "容器运行中，设备会在下次停止后移除。") : ""
        }
        return Removal(key: volume.key, title: volume.title, detach: volume.kind == .mountPoint, message: message, privilege: .vmConfigDisk)
    }

    private func remove(_ removal: Removal) async {
        let guest = model.guest
        let result = await model.connection.run(removal.privilege, on: guest.aclPath) { client in
            try await client.removeDevice(guest, key: removal.key, asTask: false)
        }
        if case .failure(let failure) = result { model.message = failure.message }
        await model.load()
    }

    // MARK: Editors

    @ViewBuilder
    private func editor(_ sheet: Sheet, state: GuestConfigState) -> some View {
        switch sheet {
        case .memory: CTMemoryEditor(model: model, state: state)
        case .cpu: CTCPUEditor(model: model, state: state)
        case .addMount: MountPointEditor(model: model, state: state, mode: .add)
        case .editMount(let volume): MountPointEditor(model: model, state: state, mode: .edit(volume))
        case .attach(let volume): MountPointEditor(model: model, state: state, mode: .attach(volume))
        case .move(let volume): MoveVolumeEditor(model: model, volume: volume)
        case .resize(let disk): DiskResizeView(disk: disk) { resize in await resizeDisk(resize) }
        case .addNet: CTNetEditor(model: model, state: state, key: nil)
        case .editNet(let key): CTNetEditor(model: model, state: state, key: key)
        }
    }

    private func resizeDisk(_ resize: DiskResize) async -> String? {
        let guest = model.guest
        let result = await model.connection.run(.vmConfigDisk, on: guest.aclPath) { client in
            try await client.resizeDisk(guest, resize)
        }
        switch result {
        case .success(let upid):
            if let upid {
                model.queued = TrackedTask(upid: upid, title: String(localized: "扩容 \(resize.disk.key)"))
            }
            sheet = nil
            await model.load()
            return nil
        case .failure(let failure):
            return failure.message
        }
    }
}

// MARK: Editors

struct CTMemoryEditor: View {
    let model: GuestConfigModel
    @State private var memory: Int
    @State private var swap: Int

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _memory = State(initialValue: state.int("memory") ?? 512)
        _swap = State(initialValue: state.int("swap") ?? 512)
    }

    var body: some View {
        ConfigEditSheet(title: "内存", canSave: memory >= 16 && swap >= 0) {
            var patch = model.patch()
            patch.set("memory", memory)
            patch.setAllowingEmpty("swap", String(swap))
            return await model.apply(patch, privilege: .vmConfigMemory)
        } content: {
            Section {
                Stepper(value: $memory, in: 16...4_194_304, step: 32) {
                    LabeledContent("内存 (MiB)", value: "\(memory)")
                }
                .accessibilityIdentifier("ct-memory")
                Stepper(value: $swap, in: 0...4_194_304, step: 32) {
                    LabeledContent("Swap (MiB)", value: "\(swap)")
                }
                .accessibilityIdentifier("ct-swap")
            } footer: {
                Text("立即生效。如果新的限制低于容器当前用量，修改会失败。")
            }
        }
        .presentationDetents([.medium])
    }
}

struct CTCPUEditor: View {
    let model: GuestConfigModel
    @State private var cores: Int?
    @State private var cpulimit: Double?
    @State private var cpuunits: Int?

    static let defaultUnits = 100

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _cores = State(initialValue: state.int("cores"))
        _cpulimit = State(initialValue: state["cpulimit"].flatMap { Double($0) })
        _cpuunits = State(initialValue: state.int("cpuunits"))
    }

    private var valid: Bool {
        (cores.map { (1...8192).contains($0) } ?? true)
            && (cpulimit.map { (0...8192).contains($0) } ?? true)
            && (cpuunits.map { (1...10_000).contains($0) } ?? true)
    }

    var body: some View {
        ConfigEditSheet(title: "CPU", canSave: valid) {
            var patch = model.patch()
            patch.set("cores", cores)
            patch.set("cpulimit", cpulimit.flatMap { $0 == 0 ? nil : WizardValidation.number($0) })
            patch.set("cpuunits", cpuunits.flatMap { $0 == Self.defaultUnits ? nil : $0 })
            return await model.apply(patch, privilege: .vmConfigCPU)
        } content: {
            Section {
                OptionalIntField(title: "核心", value: $cores, prompt: String(localized: "无限制"))
            } footer: {
                Text("留空表示可以使用节点的全部核心。")
            }
            Section("高级") {
                OptionalDoubleField(title: "CPU 限制", value: $cpulimit, prompt: String(localized: "无限制"))
                OptionalIntField(title: "CPU 权重", value: $cpuunits, prompt: "\(Self.defaultUnits)")
            }
            if !valid {
                Section { Text("核心 1–8192，CPU 限制 0–8192，CPU 权重 1–10000。").foregroundStyle(.red) }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// New mount point, an existing `rootfs`/`mpN`, or attaching an unused volume
/// (`lxc/MPEdit.js`).
struct MountPointEditor: View {
    enum Mode {
        case add, edit(CTVolume), attach(CTVolume)
    }

    let model: GuestConfigModel
    let state: GuestConfigState
    let mode: Mode
    let unprivileged: Bool
    @State private var data: WizardData
    /// Add: a draft allocating a new volume.
    @State private var draft: CTMountDraft
    /// Edit / attach: the existing property string.
    @State private var mount: CTMountPoint
    @State private var mpid: Int

    init(model: GuestConfigModel, state: GuestConfigState, mode: Mode) {
        self.model = model
        self.state = state
        self.mode = mode
        unprivileged = state.bool("unprivileged", default: false)
        _data = State(initialValue: WizardData(connection: model.connection))
        let free = (0...255).first { !state.isUsed("mp\($0)") } ?? 0
        _mpid = State(initialValue: free)
        _draft = State(initialValue: CTMountDraft(isRoot: false, mpid: free))
        switch mode {
        case .add: _mount = State(initialValue: CTMountPoint(attaching: ""))
        case .edit(let volume): _mount = State(initialValue: CTMountPoint(key: volume.key, value: volume.value))
        case .attach(let volume): _mount = State(initialValue: CTMountPoint(attaching: volume.value))
        }
    }

    private var isAdd: Bool { if case .add = mode { return true } else { return false } }
    private var isRoot: Bool { if case .edit(let volume) = mode { return volume.kind == .rootfs } else { return false } }
    private var key: String {
        if case .edit(let volume) = mode { return volume.key }
        return "mp\(mpid)"
    }
    private var title: LocalizedStringKey {
        switch mode {
        case .add: return "添加挂载点"
        case .edit(let volume): return volume.kind == .rootfs ? "根磁盘" : "挂载点 (\(volume.key))"
        case .attach: return "附加磁盘"
        }
    }

    private var slotTaken: Bool {
        if case .edit = mode { return false }
        return state.isUsed("mp\(mpid)")
    }

    private var valid: Bool {
        if slotTaken { return false }
        if isAdd { return !draft.storage.isEmpty && draft.size > 0 && draft.path.hasPrefix("/") }
        return mount.isValid
    }

    var body: some View {
        ConfigEditSheet(title: title, canSave: valid, saveTitle: isAdd ? "添加" : (isAttach ? "附加" : "保存")) {
            var patch = model.patch()
            if isAdd {
                var draft = self.draft
                draft.mpid = mpid
                patch.set(key, draft.configString(unprivileged: unprivileged))
            } else {
                patch.set(key, mount.string)
            }
            return await model.apply(patch, privilege: .vmConfigDisk)
        } content: {
            Section {
                if !isAdd {
                    LabeledContent("磁盘映像") {
                        Text(verbatim: mount.volume).lineLimit(1).truncationMode(.middle)
                    }
                }
                if !isEdit {
                    Stepper(value: $mpid, in: 0...255) {
                        LabeledContent("挂载点 ID", value: "mp\(mpid)")
                    }
                }
                if isAdd {
                    StoragePickerRow(title: "存储", storages: data.storages("rootdir"), selection: Binding(
                        get: { draft.storage },
                        set: { name in
                            draft.storage = name
                            draft.storageType = data.storage(name, content: "rootdir")?.type ?? ""
                        }
                    ))
                    OptionalDoubleField(title: "磁盘大小 (GiB)", value: Binding(get: { draft.size }, set: { draft.size = $0 ?? 0 }))
                    pathField(Binding(get: { draft.path }, set: { draft.path = $0 }))
                    Toggle("备份", isOn: $draft.backup)
                } else if !isRoot {
                    pathField(Binding(get: { mount.path }, set: { mount.path = $0 }))
                    Toggle("备份", isOn: $mount.backup).disabled(!mount.isVolumeType)
                }
            } footer: {
                if slotTaken {
                    Text("挂载点已被使用。").foregroundStyle(.red)
                } else if isAdd || isAttach {
                    Text("路径是容器内的挂载位置，例如 /data。")
                } else if model.isRunning {
                    Text("容器运行中：只改备份或跳过复制会立即生效，其他修改重启后生效。")
                }
            }
            if isAdd { addAdvanced } else { editAdvanced }
        }
        .task {
            guard isAdd else { return }
            await data.loadNode(model.guest.node, contents: ["rootdir"])
            if draft.storage.isEmpty, let first = data.storages("rootdir").first {
                draft.storage = first.storage
                draft.storageType = first.type
            }
        }
    }

    private var isAttach: Bool { if case .attach = mode { return true } else { return false } }
    private var isEdit: Bool { if case .edit = mode { return true } else { return false } }

    private func pathField(_ binding: Binding<String>) -> some View {
        LabeledContent("路径") {
            TextField("/some/path", text: binding)
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("mount-path")
        }
    }

    private func aclPicker(_ binding: Binding<Bool?>) -> some View {
        Picker("ACLs", selection: binding) {
            Text("默认").tag(Bool?.none)
            Text("已启用").tag(Bool?.some(true))
            Text("已禁用").tag(Bool?.some(false))
        }
    }

    private func optionToggles(_ options: [String], selection: Binding<[String]>) -> some View {
        ForEach(options, id: \.self) { option in
            Toggle(isOn: Binding(
                get: { selection.wrappedValue.contains(option) },
                set: { on in
                    var current = selection.wrappedValue.filter { $0 != option }
                    if on { current.append(option) }
                    selection.wrappedValue = current
                }
            )) {
                Text(verbatim: option).font(.body.monospaced())
            }
        }
    }

    private var addAdvanced: some View {
        Section {
            Toggle("启用配额", isOn: $draft.quota).disabled(!draft.quotaAvailable(unprivileged: unprivileged))
            Toggle("只读", isOn: $draft.readOnly)
            aclPicker($draft.acl)
            Toggle("跳过复制", isOn: $draft.skipReplication)
            Toggle("保留属性", isOn: $draft.keepAttributes)
            optionToggles(draft.availableMountOptions, selection: $draft.mountOptions)
        } header: {
            Text("高级")
        } footer: {
            Text("挂载选项按需打开，默认都不需要。")
        }
    }

    private var editAdvanced: some View {
        Section("高级") {
            Toggle("启用配额", isOn: $mount.quota).disabled(unprivileged || !mount.isVolumeType)
            if !isRoot {
                Toggle("只读", isOn: $mount.readOnly)
            }
            aclPicker($mount.acl).disabled(!mount.isVolumeType)
            Toggle("跳过复制", isOn: $mount.skipReplication)
            if !isRoot {
                Toggle("保留属性", isOn: $mount.keepAttributes)
            }
            optionToggles(mount.availableMountOptions, selection: $mount.mountOptions)
        }
    }
}

struct MoveVolumeEditor: View {
    let model: GuestConfigModel
    let volume: CTVolume
    @State private var data: WizardData
    @State private var storage = ""
    @State private var deleteSource = false

    init(model: GuestConfigModel, volume: CTVolume) {
        self.model = model
        self.volume = volume
        _data = State(initialValue: WizardData(connection: model.connection))
    }

    var body: some View {
        ConfigEditSheet(title: "移动卷", canSave: !storage.isEmpty, saveTitle: "移动") {
            let guest = model.guest
            let key = volume.key
            let storage = self.storage
            let deleteSource = self.deleteSource
            let result = await model.connection.run(.vmConfigDisk, on: guest.aclPath) { client in
                try await client.moveVolume(guest, volume: key, storage: storage, deleteSource: deleteSource)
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
                LabeledContent("挂载点", value: volume.key)
                LabeledContent("当前存储", value: volume.volume.split(separator: ":").first.map(String.init) ?? "")
                StoragePickerRow(title: "目标存储", storages: data.storages("rootdir"), selection: $storage)
                Toggle("删除源", isOn: $deleteSource)
                    .accessibilityIdentifier("move-delete-source")
            } footer: {
                Text(deleteSource ? "移动完成后删除原来的卷。有快照引用的卷不能删除源。" : "不删除源时，原来的卷会留作「未使用的磁盘」。")
            }
        }
        .presentationDetents([.medium, .large])
        .task { await data.loadNode(model.guest.node, contents: ["rootdir"]) }
    }
}

struct CTNetEditor: View {
    let model: GuestConfigModel
    let key: String?
    let otherNames: [String]
    @State private var data: WizardData
    @State private var net: CTNetDevice

    init(model: GuestConfigModel, state: GuestConfigState, key: String?) {
        self.model = model
        let resolved = key ?? state.firstFree("net", in: 0...31)
        self.key = resolved
        otherNames = state.keys(matching: #"^net\d+$"#).filter { $0 != key }.map { CTNetDevice(state[$0]).name }
        _data = State(initialValue: WizardData(connection: model.connection))
        if let key {
            _net = State(initialValue: CTNetDevice(state[key]))
        } else {
            let used = Set(state.keys(matching: #"^net\d+$"#).map { CTNetDevice(state[$0]).name })
            let name = (0...31).map { "eth\($0)" }.first { !used.contains($0) } ?? "eth0"
            _net = State(initialValue: CTNetDevice(name: name, bridge: ""))
        }
    }

    private var isAdd: Bool { model.state.map { !$0.isUsed(key ?? "") } ?? true }
    private var problems: [String] { net.problems(otherNames: otherNames) }

    var body: some View {
        ConfigEditSheet(title: isAdd ? "添加网络设备" : "网络设备 (\(key ?? ""))", canSave: problems.isEmpty && key != nil, saveTitle: isAdd ? "添加" : "保存") {
            guard let key else { return String(localized: "已经有 32 个网络设备。") }
            var patch = model.patch()
            patch.set(key, net.string)
            return await model.apply(patch, privilege: .vmConfigNetwork)
        } content: {
            Section {
                LabeledContent("名称") {
                    TextField("eth0", text: $net.name)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("net-name")
                }
                Picker("网桥", selection: $net.bridge) {
                    if net.bridge.isEmpty { Text("请选择").tag("") }
                    if !net.bridge.isEmpty && !data.bridges.contains(net.bridge) { Text(verbatim: net.bridge).tag(net.bridge) }
                    ForEach(data.bridges, id: \.self) { Text(verbatim: $0).tag($0) }
                }
                OptionalIntField(title: "VLAN 标签", value: $net.tag, prompt: String(localized: "无 VLAN"))
                Toggle("防火墙", isOn: $net.firewall)
                LabeledContent("MAC 地址") {
                    TextField("自动", text: $net.mac)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
            }
            Section("IPv4") {
                Picker("IPv4", selection: $net.mode4) {
                    Text("静态").tag(CTNetDevice.Mode4.static)
                    Text(verbatim: "DHCP").tag(CTNetDevice.Mode4.dhcp)
                    Text("手动").tag(CTNetDevice.Mode4.manual)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("net-mode4")
                if net.mode4 == .static {
                    addressField("IPv4/CIDR", prompt: String(localized: "无"), text: $net.ip)
                    addressField("网关", prompt: String(localized: "无"), text: $net.gateway)
                }
            }
            Section("IPv6") {
                Picker("IPv6", selection: $net.mode6) {
                    Text("静态").tag(CTNetDevice.Mode6.static)
                    Text(verbatim: "DHCP").tag(CTNetDevice.Mode6.dhcp)
                    Text(verbatim: "SLAAC").tag(CTNetDevice.Mode6.auto)
                    Text("手动").tag(CTNetDevice.Mode6.manual)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("net-mode6")
                if net.mode6 == .static {
                    addressField("IPv6/CIDR", prompt: String(localized: "无"), text: $net.ip6)
                    addressField("网关", prompt: String(localized: "无"), text: $net.gateway6)
                }
            }
            Section {
                Toggle("断开连接", isOn: $net.linkDown)
                    .accessibilityIdentifier("net-link-down")
                OptionalIntField(title: "MTU", value: $net.mtu, prompt: String(localized: "与网桥相同"))
                OptionalDoubleField(title: "速率限制 (MB/s)", value: $net.rate, prompt: String(localized: "不限"))
                Toggle("主机管理", isOn: $net.hostManaged)
            } header: {
                Text("高级")
            } footer: {
                if let first = problems.first {
                    Text(first).foregroundStyle(.red)
                } else {
                    Text("改动通常立即生效；改名称或 MAC 会重建网卡。")
                }
            }
        }
        .task {
            await data.loadNode(model.guest.node, contents: [])
            if net.bridge.isEmpty, let first = data.bridges.first { net.bridge = first }
        }
    }

    private func addressField(_ title: LocalizedStringKey, prompt: String, text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(prompt, text: text)
                .multilineTextAlignment(.trailing)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }
}
