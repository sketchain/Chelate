import PVEKit
import SwiftUI

/// 「选项」 of a container (`lxc/Options.js`) plus its DNS settings (`lxc/DNS.js`). Switches
/// apply at once; other rows open an editor. Pending values are marked 「重启后生效」 and can be
/// reverted with a swipe.
struct CTOptionsView: View {
    @State private var model: GuestConfigModel

    enum Sheet: String, Identifiable {
        case startup, tty, cmode, features, entrypoint, env, hostname, dns
        var id: String { rawValue }

        var privilege: Privilege {
            switch self {
            case .hostname, .dns: return .vmConfigNetwork
            case .features: return .vmAllocate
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
        .alert("操作未完成", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("好") {}
        } message: {
            Text(model.message ?? "")
        }
    }

    @ViewBuilder
    private func content(_ state: GuestConfigState) -> some View {
        let options = model.can(.vmConfigOptions)
        let network = model.can(.vmConfigNetwork)
        let unprivileged = state.bool("unprivileged", default: false)
        let featuresEnabled = model.isRoot || (unprivileged && model.can(.vmAllocate))
        Section {
            toggle("开机自启动", key: "onboot", default: false, explicitOff: true, state: state)
            row(.startup, "启动/关机顺序", value: StartupOrder(state["startup"]).display, key: "startup", enabled: options, state: state)
            toggle("保护", key: "protection", default: false, state: state)
        } footer: {
            if !options { MissingPermissionLabel(action: "修改选项", missing: model.missing(.vmConfigOptions)) }
            else if state.bool("protection", default: false) { Text("保护开启时不能删除容器，也不能删除、修改或移动它的挂载点。") }
        }
        Section("控制台") {
            toggle("/dev/console", key: "console", default: true, state: state)
            row(.tty, "TTY 计数", value: state["tty"] ?? "2", key: "tty", enabled: options, state: state)
            row(.cmode, "控制台模式", value: state["cmode"] ?? "tty", key: "cmode", enabled: options, state: state)
        }
        Section {
            row(.features, "功能", value: state["features"] ?? String(localized: "无"), key: "features", enabled: featuresEnabled, state: state)
            row(.entrypoint, "入口点", value: state["entrypoint"] ?? "/sbin/init", key: "entrypoint", enabled: options, state: state)
            row(.env, "环境变量", value: CTEnvVariable.display(state["env"]) ?? String(localized: "无"), key: "env", enabled: options, state: state)
        } footer: {
            if !featuresEnabled {
                Text(unprivileged ? "修改功能需要 VM.Allocate 权限。" : "特权容器的功能只有 root@pam 能修改。")
            }
        }
        Section {
            row(.hostname, "主机名", value: state["hostname"] ?? model.connection.resource(for: model.guest)?.name ?? "CT\(model.guest.vmid)", key: "hostname", enabled: network, state: state)
            row(.dns, "DNS 域", value: state["searchdomain"] ?? String(localized: "使用主机设置"), keys: ["searchdomain", "nameserver"], enabled: network, state: state, id: "dns-domain")
            row(.dns, "DNS 服务器", value: state["nameserver"] ?? String(localized: "使用主机设置"), keys: ["searchdomain", "nameserver"], enabled: network, state: state, id: "dns-server")
        } header: {
            Text("DNS")
        } footer: {
            if !network { MissingPermissionLabel(action: "修改主机名和 DNS", missing: model.missing(.vmConfigNetwork)) }
        }
        Section {
            ConfigRow(title: "OS 类型", value: state["ostype"] ?? String(localized: "未知"), pending: false, editable: false)
            ConfigRow(title: "架构", value: state["arch"] ?? String(localized: "未知"), pending: false, editable: false)
            ConfigRow(title: "无特权的容器", value: unprivileged ? String(localized: "是") : String(localized: "否"), pending: false, editable: false)
            if let hookscript = state["hookscript"] {
                ConfigRow(title: "钩子脚本", value: hookscript, pending: state.isPending("hookscript"), editable: false)
            }
        } header: {
            Text("只读")
        } footer: {
            Text("这些设置创建后不能修改，或需要 root 在电脑上修改。")
        }
    }

    private func row(_ sheet: Sheet, _ title: LocalizedStringKey, value: String, key: String, enabled: Bool, state: GuestConfigState) -> some View {
        row(sheet, title, value: value, keys: [key], enabled: enabled, state: state, id: sheet.rawValue)
    }

    private func row(_ sheet: Sheet, _ title: LocalizedStringKey, value: String, keys: [String], enabled: Bool, state: GuestConfigState, id: String) -> some View {
        Button { self.sheet = sheet } label: {
            ConfigRow(title: title, value: value, pending: state.anyPending(keys), editable: enabled)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityIdentifier("option-\(id)")
        .modifier(RevertSwipe(pending: state.anyPending(keys)) { await model.revert(keys, privilege: sheet.privilege) })
    }

    /// `explicitOff`: unchecked writes `0` instead of deleting the key (CT `onboot`, like the WebUI).
    private func toggle(_ title: LocalizedStringKey, key: String, default defaultValue: Bool, explicitOff: Bool = false, state: GuestConfigState) -> some View {
        Toggle(isOn: Binding(
            get: { state.bool(key, default: defaultValue) },
            set: { value in
                var patch = model.patch()
                if explicitOff { patch.set(key, value ? "1" : "0") } else { patch.set(key, value, default: defaultValue) }
                Task { await model.applyInline(patch, privilege: .vmConfigOptions) }
            }
        )) {
            HStack(spacing: 6) {
                Text(title)
                if state.isPending(key) { PendingBadge() }
            }
        }
        .disabled(!model.can(.vmConfigOptions))
        .accessibilityIdentifier("option-toggle-\(key)")
        .modifier(RevertSwipe(pending: state.isPending(key)) { await model.revert([key], privilege: .vmConfigOptions) })
    }

    @ViewBuilder
    private func editor(_ sheet: Sheet, state: GuestConfigState) -> some View {
        switch sheet {
        case .startup: StartupEditor(model: model, state: state)
        case .tty: TTYEditor(model: model, state: state)
        case .cmode: ConsoleModeEditor(model: model, state: state)
        case .features: FeaturesEditor(model: model, state: state)
        case .entrypoint: EntrypointEditor(model: model, state: state)
        case .env: EnvEditor(model: model, state: state)
        case .hostname: HostnameEditor(model: model, state: state)
        case .dns: DNSEditor(model: model, state: state)
        }
    }
}

// MARK: Editors

struct TTYEditor: View {
    let model: GuestConfigModel
    @State private var tty: Int?

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _tty = State(initialValue: state.int("tty"))
    }

    private var valid: Bool { tty.map { (0...6).contains($0) } ?? true }

    var body: some View {
        ConfigEditSheet(title: "TTY 计数", canSave: valid) {
            var patch = model.patch()
            patch.set("tty", tty)
            return await model.apply(patch, privilege: .vmConfigOptions)
        } content: {
            Section {
                OptionalIntField(title: "TTY 计数", value: $tty, prompt: String(localized: "默认 (2)"))
            } footer: {
                Text(valid ? "范围 0–6，留空用默认值。重启后生效。" : "范围 0–6。")
                    .foregroundStyle(valid ? Color.secondary : Color.red)
            }
        }
        .presentationDetents([.medium])
    }
}

struct ConsoleModeEditor: View {
    let model: GuestConfigModel
    @State private var mode: String

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _mode = State(initialValue: state["cmode"] ?? "__default__")
    }

    var body: some View {
        ConfigEditSheet(title: "控制台模式") {
            var patch = model.patch()
            patch.set("cmode", mode == "__default__" ? nil : mode)
            return await model.apply(patch, privilege: .vmConfigOptions)
        } content: {
            Section {
                Picker("控制台模式", selection: $mode) {
                    ForEach(CTOptionRules.consoleModes, id: \.0) { Text(verbatim: $0.1).tag($0.0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } footer: {
                Text("决定打开控制台时连接到哪里，下次打开控制台时生效。")
            }
        }
        .presentationDetents([.medium])
    }
}

struct FeaturesEditor: View {
    let model: GuestConfigModel
    let original: CTFeatures
    let unprivileged: Bool
    @State private var features: CTFeatures

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        original = CTFeatures(state["features"])
        unprivileged = state.bool("unprivileged", default: false)
        _features = State(initialValue: CTFeatures(state["features"]))
    }

    private var allowed: Bool {
        model.isRoot || CTFeatures.allowedForNonRoot(original, features, unprivileged: unprivileged)
    }

    var body: some View {
        let others = model.isRoot
        ConfigEditSheet(title: "功能", canSave: allowed) {
            var patch = model.patch()
            patch.set("features", features.string)
            return await model.apply(patch, privilege: .vmAllocate)
        } content: {
            Section {
                Toggle("嵌套", isOn: $features.nesting)
                    .accessibilityIdentifier("feature-nesting")
                Toggle(isOn: $features.keyctl) { label("keyctl", note: unprivileged ? nil : "仅无特权") }
                    .disabled(!others || !unprivileged)
                Toggle(isOn: $features.nfs) { label("NFS", note: unprivileged ? "仅特权" : nil) }
                    .disabled(!others || unprivileged)
                Toggle(isOn: $features.cifs) { label("SMB/CIFS", note: unprivileged ? "仅特权" : nil) }
                    .disabled(!others || unprivileged)
                Toggle("FUSE", isOn: $features.fuse).disabled(!others)
                Toggle("创建设备节点", isOn: $features.mknod).disabled(!others)
            } footer: {
                if !others {
                    Text(unprivileged ? "除「嵌套」外，其他功能只有 root@pam 能修改。" : "特权容器的功能只有 root@pam 能修改。")
                } else {
                    Text("重启后生效。")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func label(_ title: String, note: LocalizedStringKey?) -> some View {
        HStack {
            Text(verbatim: title)
            if let note {
                Spacer()
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct EntrypointEditor: View {
    let model: GuestConfigModel
    @State private var entrypoint: String

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _entrypoint = State(initialValue: state["entrypoint"] ?? "")
    }

    private var valid: Bool { CTOptionRules.isValidEntrypoint(entrypoint) }

    var body: some View {
        ConfigEditSheet(title: "入口点", canSave: valid) {
            var patch = model.patch()
            patch.set("entrypoint", entrypoint.trimmingCharacters(in: .whitespaces))
            return await model.apply(patch, privilege: .vmConfigOptions)
        } content: {
            Section {
                TextField("/sbin/init", text: $entrypoint)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    .accessibilityIdentifier("entrypoint-field")
            } header: {
                Text("初始化命令")
            } footer: {
                Text("更改入口点命令可能导致启动失败！留空用 /sbin/init。重启后生效。")
                    .foregroundStyle(.orange)
            }
        }
        .presentationDetents([.medium])
    }
}

struct EnvEditor: View {
    let model: GuestConfigModel
    @State private var variables: [CTEnvVariable]

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _variables = State(initialValue: CTEnvVariable.parse(state["env"]))
    }

    private var valid: Bool { variables.allSatisfy(\.isValidName) }

    var body: some View {
        ConfigEditSheet(title: "环境变量", canSave: valid) {
            var patch = model.patch()
            patch.set("env", CTEnvVariable.string(variables))
            return await model.apply(patch, privilege: .vmConfigOptions)
        } content: {
            Section {
                ForEach($variables) { $variable in
                    HStack {
                        TextField("名称", text: $variable.name)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .foregroundStyle(variable.isValidName ? Color.primary : Color.red)
                        Text(verbatim: "=").foregroundStyle(.secondary)
                        TextField("值", text: $variable.value)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    .font(.body.monospaced())
                }
                .onDelete { variables.remove(atOffsets: $0) }
                Button {
                    variables.append(CTEnvVariable())
                } label: {
                    Label("添加变量", systemImage: "plus.circle")
                }
                .accessibilityIdentifier("env-add")
            } footer: {
                if !valid {
                    Text("变量名只能包含字母、数字和下划线。").foregroundStyle(.red)
                } else {
                    Text("左滑删除变量。名称为空的行不会保存。重启后生效。")
                }
            }
        }
    }
}

struct HostnameEditor: View {
    let model: GuestConfigModel
    @State private var hostname: String

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _hostname = State(initialValue: state["hostname"] ?? "")
    }

    private var trimmed: String { hostname.trimmingCharacters(in: .whitespaces) }
    private var valid: Bool { trimmed.isEmpty || (WizardValidation.isDNSName(trimmed) && trimmed.count <= 255) }

    var body: some View {
        ConfigEditSheet(title: "主机名", canSave: valid) {
            var patch = model.patch()
            // Clearing it sets the default name instead of deleting the key (WebUI).
            patch.set("hostname", trimmed.isEmpty ? "CT\(model.guest.vmid)" : trimmed)
            return await model.apply(patch, privilege: .vmConfigNetwork)
        } content: {
            Section {
                TextField("CT\(model.guest.vmid)", text: $hostname)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("hostname-field")
            } footer: {
                if !valid { Text("主机名只能包含字母、数字、连字符和点。").foregroundStyle(.red) }
                else { Text("留空则设为 CT\(model.guest.vmid)。") }
            }
        }
        .presentationDetents([.medium])
    }
}

struct DNSEditor: View {
    let model: GuestConfigModel
    /// The VM 「Cloud-Init」 page: the values reach the guest with the next image, not a reboot.
    var cloudInit = false
    @State private var searchdomain: String
    @State private var nameserver: String

    init(model: GuestConfigModel, state: GuestConfigState, cloudInit: Bool = false) {
        self.model = model
        self.cloudInit = cloudInit
        _searchdomain = State(initialValue: state["searchdomain"] ?? "")
        _nameserver = State(initialValue: state["nameserver"] ?? "")
    }

    private var domainValid: Bool { CTOptionRules.isValidSearchDomains(searchdomain) }
    private var serverValid: Bool { CTOptionRules.isValidNameservers(nameserver) }

    var body: some View {
        ConfigEditSheet(title: "DNS", canSave: domainValid && serverValid) {
            var patch = model.patch()
            patch.set("searchdomain", searchdomain.trimmingCharacters(in: .whitespaces))
            patch.set("nameserver", CTOptionRules.normalizeNameservers(nameserver))
            return await model.apply(patch, privilege: .vmConfigNetwork)
        } content: {
            Section {
                LabeledContent("DNS 域") {
                    TextField("使用主机设置", text: $searchdomain)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("dns-domain-field")
                }
                LabeledContent("DNS 服务器") {
                    TextField("使用主机设置", text: $nameserver)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("dns-server-field")
                }
            } footer: {
                if !domainValid {
                    Text("DNS 域格式不正确。").foregroundStyle(.red)
                } else if !serverValid {
                    Text("DNS 服务器需要是 IPv4 或 IPv6 地址，多个用空格或逗号分开。").foregroundStyle(.red)
                } else {
                    Text(cloudInit ? "示例：192.168.1.1, 192.168.1.2。留空使用主机设置。重新生成镜像后生效。" : "示例：192.168.1.1, 192.168.1.2。留空使用主机设置。重启后生效。")
                }
            }
        }
        .presentationDetents([.medium])
    }
}
