import PVEKit
import SwiftUI

/// 「选项」 of a VM (`qemu/Options.js`): name, start at boot, startup order, OS type, boot order,
/// hotplug, RTC, guest agent, protection … Switches apply at once; other rows open an editor.
/// Pending values are marked 「重启后生效」 and can be reverted with a swipe.
struct VMOptionsView: View {
    @State private var model: GuestConfigModel

    enum Sheet: String, Identifiable {
        case name, startup, ostype, boot, hotplug, localtime, startdate, agent, vmstate
        var id: String { rawValue }

        var privilege: Privilege {
            switch self {
            case .boot, .vmstate: return .vmConfigDisk
            case .hotplug: return .vmConfigHWType
            default: return .vmConfigOptions
            }
        }
    }

    @State private var sheet: Sheet?

    init(connection: ServerConnection, guest: GuestRef) {
        _model = State(initialValue: GuestConfigModel(connection: connection, guest: guest))
    }

    var body: some View {
        List {
            if let error = model.error {
                Section {
                    if case .forbidden = error {
                        NoPermissionLabel(text: "无权限查看选项（需要 VM.Audit）")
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
        .navigationTitle("选项")
        .navigationBarTitleDisplayMode(.inline)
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
        .alert("操作未完成", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("好") {}
        } message: {
            Text(model.message ?? "")
        }
    }

    @ViewBuilder
    private func content(_ state: GuestConfigState) -> some View {
        let options = model.can(.vmConfigOptions)
        let hwtype = model.can(.vmConfigHWType)
        let disk = model.can(.vmConfigDisk)
        Section {
            row(.name, "名称", value: state["name"] ?? model.connection.resource(for: model.guest)?.name ?? "", key: "name", enabled: options, state: state)
            toggle("开机自启动", key: "onboot", default: false, privilege: .vmConfigOptions, state: state)
            row(.startup, "启动/关机顺序", value: StartupOrder(state["startup"]).display, key: "startup", enabled: options, state: state)
            row(.ostype, "OS 类型", value: VMOptionRules.ostypeDisplay(state["ostype"]), key: "ostype", enabled: options, state: state)
            row(.boot, "引导顺序", value: BootOrder.display(state)?.joined(separator: ", ") ?? String(localized: "(没有选中启动设备)"), keys: ["boot", "bootdisk"], enabled: disk, state: state)
            toggle("保护", key: "protection", default: false, privilege: .vmConfigOptions, state: state)
        } footer: {
            if !options { MissingPermissionLabel(action: "修改选项", missing: model.missing(.vmConfigOptions)) }
        }
        Section("硬件行为") {
            toggle("使用平板指针", key: "tablet", default: true, privilege: .vmConfigHWType, state: state)
            row(.hotplug, "热插拔", value: HotplugFeatures(state["hotplug"]).display, key: "hotplug", enabled: hwtype, state: state)
            toggle("ACPI 支持", key: "acpi", default: true, privilege: .vmConfigHWType, state: state)
            toggle("KVM 硬件虚拟化", key: "kvm", default: true, privilege: .vmConfigHWType, state: state)
            toggle("启动时冻结 CPU", key: "freeze", default: false, privilege: .vmPowerMgmt, state: state)
        }
        Section("时间") {
            row(.localtime, "使用本地时间进行 RTC", value: VMOptionRules.localtimeDisplay(state["localtime"]), key: "localtime", enabled: options, state: state)
            row(.startdate, "RTC 开始日期", value: state["startdate"] ?? "now", key: "startdate", enabled: options, state: state)
        }
        Section {
            row(.agent, "QEMU Guest Agent", value: AgentOptions(state["agent"]).display, key: "agent", enabled: options, state: state)
            row(.vmstate, "VM 状态存储", value: state["vmstatestorage"] ?? String(localized: "自动"), key: "vmstatestorage", enabled: disk, state: state)
        }
        let readOnly = readOnlyRows(state)
        if !readOnly.isEmpty {
            Section {
                ForEach(readOnly, id: \.key) { item in
                    ConfigRow(verbatim: item.title, value: item.value, pending: state.isPending(item.key), editable: false)
                }
            } header: {
                Text("只读")
            } footer: {
                Text("这些设置需要 root 权限或在电脑上修改，这里只显示。")
            }
        }
    }

    private func readOnlyRows(_ state: GuestConfigState) -> [(key: String, title: String, value: String)] {
        var rows: [(String, String, String)] = []
        if state["smbios1"] != nil {
            let lines = SMBIOS1(state["smbios1"]).displayLines.map { "\($0.0): \($0.1)" }
            rows.append(("smbios1", String(localized: "SMBIOS 设置 (类型 1)"), lines.joined(separator: ", ")))
        }
        if let value = state["spice_enhancements"] { rows.append(("spice_enhancements", String(localized: "Spice 增强"), value)) }
        if let value = state["amd-sev"] { rows.append(("amd-sev", "AMD SEV", value)) }
        if let value = state["intel-tdx"] { rows.append(("intel-tdx", "Intel TDX", value)) }
        if let value = state["hookscript"] { rows.append(("hookscript", String(localized: "钩子脚本"), value)) }
        return rows.map { (key: $0.0, title: $0.1, value: $0.2) }
    }

    private func row(_ sheet: Sheet, _ title: LocalizedStringKey, value: String, key: String, enabled: Bool, state: GuestConfigState) -> some View {
        row(sheet, title, value: value, keys: [key], enabled: enabled, state: state)
    }

    private func row(_ sheet: Sheet, _ title: LocalizedStringKey, value: String, keys: [String], enabled: Bool, state: GuestConfigState) -> some View {
        Button { self.sheet = sheet } label: {
            ConfigRow(title: title, value: value, pending: state.anyPending(keys), editable: enabled)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityIdentifier("option-\(sheet.rawValue)")
        .modifier(RevertSwipe(pending: state.anyPending(keys)) { await model.revert(keys, privilege: sheet.privilege) })
    }

    private func toggle(_ title: LocalizedStringKey, key: String, default defaultValue: Bool, privilege: Privilege, state: GuestConfigState) -> some View {
        Toggle(isOn: Binding(
            get: { state.bool(key, default: defaultValue) },
            set: { value in
                var patch = model.patch()
                patch.set(key, value, default: defaultValue)
                Task { await model.applyInline(patch, privilege: privilege) }
            }
        )) {
            HStack(spacing: 6) {
                Text(title)
                if state.isPending(key) { PendingBadge() }
            }
        }
        .disabled(!model.can(privilege))
        .accessibilityIdentifier("option-toggle-\(key)")
        .modifier(RevertSwipe(pending: state.isPending(key)) { await model.revert([key], privilege: privilege) })
    }

    @ViewBuilder
    private func editor(_ sheet: Sheet, state: GuestConfigState) -> some View {
        switch sheet {
        case .name: NameEditor(model: model, state: state)
        case .startup: StartupEditor(model: model, state: state)
        case .ostype: OSTypeEditor(model: model, state: state)
        case .boot: BootOrderEditor(model: model, state: state)
        case .hotplug: HotplugEditor(model: model, state: state)
        case .localtime: LocaltimeEditor(model: model, state: state)
        case .startdate: StartDateEditor(model: model, state: state)
        case .agent: AgentEditor(model: model, state: state)
        case .vmstate: VMStateStorageEditor(model: model, state: state)
        }
    }
}

/// 「还原」 swipe action on rows with a pending change.
struct RevertSwipe: ViewModifier {
    let pending: Bool
    let revert: () async -> Void

    func body(content: Content) -> some View {
        content.swipeActions(edge: .trailing) {
            if pending {
                Button("还原") { Task { await revert() } }
                    .tint(.orange)
            }
        }
    }
}

// MARK: Editors

struct NameEditor: View {
    let model: GuestConfigModel
    @State private var name: String

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _name = State(initialValue: state["name"] ?? "")
    }

    private var valid: Bool { name.isEmpty || WizardValidation.isDNSName(name) }

    var body: some View {
        ConfigEditSheet(title: "名称", canSave: valid) {
            var patch = model.patch()
            patch.set("name", name.trimmingCharacters(in: .whitespaces))
            return await model.apply(patch, privilege: .vmConfigOptions)
        } content: {
            Section {
                TextField("名称", text: $name)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("option-name-field")
            } footer: {
                if !valid { Text("名称只能包含字母、数字、连字符和点。").foregroundStyle(.red) }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Shared by VMs and CTs (`StartupEdit`).
struct StartupEditor: View {
    let model: GuestConfigModel
    @State private var startup: StartupOrder

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _startup = State(initialValue: StartupOrder(state["startup"]))
    }

    var body: some View {
        ConfigEditSheet(title: "启动/关机顺序", canSave: startup.isValid) {
            var patch = model.patch()
            patch.set("startup", startup.string)
            return await model.apply(patch, privilege: .vmConfigOptions)
        } content: {
            Section {
                OptionalIntField(title: "启动/关机顺序", value: $startup.order, prompt: "any")
                OptionalIntField(title: "启动延时 (秒)", value: $startup.up, prompt: String(localized: "默认"))
                OptionalIntField(title: "关机超时 (秒)", value: $startup.down, prompt: String(localized: "默认"))
            } footer: {
                Text("顺序小的先启动、后关机。启动延时是这台启动后等多久再启动下一台。")
            }
        }
        .presentationDetents([.medium])
    }
}

struct OSTypeEditor: View {
    let model: GuestConfigModel
    let arch: GuestArch
    @State private var base: QemuOSBase
    @State private var ostype: String

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        arch = VMHardware.arch(state)
        let value = state["ostype"] ?? "other"
        _ostype = State(initialValue: value)
        _base = State(initialValue: QemuOSType.base(of: value))
    }

    var body: some View {
        ConfigEditSheet(title: "OS 类型") {
            var patch = model.patch()
            patch.set("ostype", ostype)
            return await model.apply(patch, privilege: .vmConfigOptions)
        } content: {
            Section {
                Picker("类型", selection: $base) {
                    ForEach(QemuOSBase.available(for: arch)) { Text(verbatim: $0.rawValue).tag($0) }
                }
                .onChange(of: base) { _, newBase in
                    if QemuOSType.base(of: ostype) != newBase, let first = QemuOSType.types(for: newBase, arch: arch).first {
                        ostype = first.value
                    }
                }
                Picker("版本", selection: $ostype) {
                    ForEach(QemuOSType.types(for: base, arch: arch)) { Text(verbatim: $0.label).tag($0.value) }
                }
            } footer: {
                Text("运行中修改要在重启后才生效。")
            }
        }
        .presentationDetents([.medium])
    }
}

struct BootOrderEditor: View {
    let model: GuestConfigModel
    let state: GuestConfigState
    @State private var devices: [BootDevice]

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        self.state = state
        _devices = State(initialValue: BootOrder.devices(state))
    }

    var body: some View {
        ConfigEditSheet(title: "引导顺序") {
            var patch = model.patch()
            patch.setAllowingEmpty("boot", BootOrder.value(devices))
            return await model.apply(patch, privilege: .vmConfigDisk)
        } content: {
            if !devices.contains(where: \.enabled) {
                Section { ErrorBanner(message: String(localized: "警告：没有选择设备，虚拟机可能无法启动！")) }
            } else if BootOrder.needsRNGWarning(devices, config: state) {
                Section { ErrorBanner(message: String(localized: "OVMF 下使用 PXE 引导时，必须添加 VirtIO RNG 设备！")) }
            }
            Section {
                ForEach($devices) { $device in
                    Toggle(isOn: $device.enabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: device.key)
                            Text(verbatim: device.value)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .accessibilityIdentifier("boot-\(device.key)")
                }
                .onMove { devices.move(fromOffsets: $0, toOffset: $1) }
            } header: {
                Text("设备")
            } footer: {
                Text("按住右侧把手拖动排序，只有打开的设备参与引导。运行中修改要在重启后才生效。")
            }
        }
        .environment(\.editMode, .constant(.active))
    }
}

struct HotplugEditor: View {
    let model: GuestConfigModel
    @State private var hotplug: HotplugFeatures
    let numa: Bool

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _hotplug = State(initialValue: HotplugFeatures(state["hotplug"]))
        numa = state.bool("numa", default: false)
    }

    var body: some View {
        ConfigEditSheet(title: "热插拔") {
            var patch = model.patch()
            patch.set("hotplug", hotplug.string)
            return await model.apply(patch, privilege: .vmConfigHWType)
        } content: {
            Section {
                ForEach(HotplugFeatures.all, id: \.self) { feature in
                    Toggle(HotplugFeatures.title(feature), isOn: Binding(
                        get: { hotplug.contains(feature) },
                        set: { if $0 { hotplug.features.insert(feature) } else { hotplug.features.remove(feature) } }
                    ))
                    .accessibilityIdentifier("hotplug-\(feature)")
                }
            } footer: {
                if hotplug.contains("memory") && !numa {
                    Text("启用内存热插拔需要在处理器中启用 NUMA，否则虚拟机无法启动。").foregroundStyle(.orange)
                } else {
                    Text("全部关闭时保存为「已禁用」。")
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct LocaltimeEditor: View {
    let model: GuestConfigModel
    @State private var value: String

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _value = State(initialValue: state["localtime"] ?? "")
    }

    var body: some View {
        ConfigEditSheet(title: "使用本地时间进行 RTC") {
            var patch = model.patch()
            patch.set("localtime", value)
            return await model.apply(patch, privilege: .vmConfigOptions)
        } content: {
            Section {
                Picker("RTC", selection: $value) {
                    Text("默认 (为 Windows 启用)").tag("")
                    Text("是").tag("1")
                    Text("否").tag("0")
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
        .presentationDetents([.medium])
    }
}

struct StartDateEditor: View {
    let model: GuestConfigModel
    @State private var value: String

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _value = State(initialValue: state["startdate"] ?? "")
    }

    private var valid: Bool { VMOptionRules.isValidStartDate(value) }

    var body: some View {
        ConfigEditSheet(title: "RTC 开始日期", canSave: valid) {
            var patch = model.patch()
            patch.set("startdate", value.trimmingCharacters(in: .whitespaces))
            return await model.apply(patch, privilege: .vmConfigOptions)
        } content: {
            Section {
                TextField("now", text: $value)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text("格式：\"now\"或\"2006-06-17T16:01:21\"或\"2006-06-17\"")
                    .foregroundStyle(valid ? Color.secondary : Color.red)
            }
        }
        .presentationDetents([.medium])
    }
}

struct AgentEditor: View {
    let model: GuestConfigModel
    @State private var agent: AgentOptions

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _agent = State(initialValue: AgentOptions(state["agent"]))
    }

    var body: some View {
        ConfigEditSheet(title: "QEMU Guest Agent") {
            var patch = model.patch()
            patch.set("agent", agent.string)
            return await model.apply(patch, privilege: .vmConfigOptions)
        } content: {
            Section {
                Toggle("使用 QEMU Guest Agent", isOn: $agent.enabled)
                    .accessibilityIdentifier("agent-enabled")
                Group {
                    Toggle("在磁盘移动或虚拟机迁移后运行 guest-trim", isOn: $agent.fstrimClonedDisks)
                    Toggle("备份等操作时冻结/解冻文件系统", isOn: $agent.freezeFS)
                    Toggle("恢复、快照、回滚或迁移后同步客户机时钟", isOn: $agent.syncTimeOnResume)
                    Picker("类型", selection: $agent.type) {
                        Text("默认 (VirtIO)").tag("")
                        Text(verbatim: "VirtIO").tag("virtio")
                        Text(verbatim: "ISA").tag("isa")
                    }
                }
                .disabled(!agent.enabled)
            } footer: {
                if agent.enabled && !agent.freezeFS {
                    Text("已关闭文件系统冻结：备份时客户机文件系统可能不一致。").foregroundStyle(.orange)
                } else if agent.enabled {
                    Text("请确保虚拟机内已安装并运行 QEMU Guest Agent。")
                }
            }
        }
    }
}

struct VMStateStorageEditor: View {
    let model: GuestConfigModel
    @State private var data: WizardData
    @State private var storage: String

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _data = State(initialValue: WizardData(connection: model.connection))
        _storage = State(initialValue: state["vmstatestorage"] ?? "")
    }

    var body: some View {
        ConfigEditSheet(title: "VM 状态存储") {
            var patch = model.patch()
            patch.set("vmstatestorage", storage)
            return await model.apply(patch, privilege: .vmConfigDisk)
        } content: {
            Section {
                StoragePickerRow(title: "存储", storages: data.storages("images"), selection: $storage, allowsEmpty: true, emptyTitle: "自动")
            } footer: {
                Text("休眠和带内存的快照把虚拟机内存状态保存在这里。")
            }
        }
        .presentationDetents([.medium])
        .task { await data.loadNode(model.guest.node, contents: ["images"]) }
    }
}
