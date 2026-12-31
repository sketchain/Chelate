import PVEKit
import SwiftUI
import UIKit

/// 「Cloud-Init」 of a VM (`qemu/CloudInit.js`): user, password, DNS, SSH keys, package upgrade
/// and one IP config per network device, plus 「重新生成镜像」. Without a CloudInit drive the
/// page only says how to add one, like the WebUI's mask.
struct CloudInitView: View {
    @State private var model: GuestConfigModel

    enum Sheet: Identifiable, Hashable {
        case user, password, dns, sshkeys
        case ipconfig(Int)

        var id: String {
            switch self {
            case .user: return "user"
            case .password: return "password"
            case .dns: return "dns"
            case .sshkeys: return "sshkeys"
            case .ipconfig(let index): return "ipconfig\(index)"
            }
        }
    }

    @State private var sheet: Sheet?
    @State private var removeKey: String?
    @State private var regenerating = false
    @State private var regenerated = false

    init(connection: ServerConnection, guest: GuestRef) {
        _model = State(initialValue: GuestConfigModel(connection: connection, guest: guest))
    }

    var body: some View {
        List {
            if let error = model.error {
                Section {
                    if case .forbidden = error {
                        NoPermissionLabel(text: "无权限查看 Cloud-Init（需要 VM.Audit）")
                    } else {
                        ErrorBanner(message: error.message) { Task { await model.load() } }
                    }
                }
            }
            if let state = model.state {
                if CloudInit.drive(state, vmid: model.guest.vmid) == nil {
                    ContentUnavailableView {
                        Label("没有 Cloud-Init 驱动器", systemImage: "cloud")
                    } description: {
                        Text("先在「硬件」页添加 CloudInit 驱动器，才能在这里设置用户、密码和网络。")
                    }
                    .accessibilityIdentifier("cloudinit-no-drive")
                } else {
                    content(state)
                }
            } else if model.error == nil {
                HStack { Spacer(); ProgressView(); Spacer() }
            }
        }
        .navigationTitle("Cloud-Init")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load() }
        .task {
            await model.connection.loadPermissions(path: model.guest.aclPath)
            await model.load()
        }
        .sheet(item: $sheet, onDismiss: { model.showQueued() }) { sheet in
            if let state = model.state { editor(sheet, state: state) }
        }
        .alert(
            "移除设置",
            isPresented: Binding(get: { removeKey != nil }, set: { if !$0 { removeKey = nil } }),
            presenting: removeKey
        ) { key in
            Button("取消", role: .cancel) {}
            Button("移除“\(Self.title(of: key))”", role: .destructive) {
                var patch = model.patch()
                patch.delete(key)
                Task { await model.applyInline(patch, privilege: CloudInit.privilege(for: key)) }
            }
        } message: { key in
            Text(key == "cipassword" ? "密码会从配置中删除，重新生成镜像后生效。" : "“\(Self.title(of: key))”会从配置中删除，重新生成镜像后生效。")
        }
        .alert("已重新生成镜像", isPresented: $regenerated) {
            Button("好") {}
        } message: {
            Text("虚拟机下次启动时会读到新的 Cloud-Init 设置。")
        }
        .alert("操作未完成", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("好") {}
        } message: {
            Text(model.message ?? "")
        }
    }

    static func title(of key: String) -> String {
        switch key {
        case "cipassword": return String(localized: "密码")
        case "ciupgrade": return String(localized: "升级软件包")
        default: return key
        }
    }

    @ViewBuilder
    private func content(_ state: GuestConfigState) -> some View {
        let cloudinit = model.can(.vmConfigCloudinit)
        let network = model.can(.vmConfigNetwork)
        let password = state["cipassword"] ?? ""
        Section {
            row(.user, "用户", value: state["ciuser"] ?? String(localized: "默认（镜像自带）"), keys: ["ciuser"], enabled: cloudinit, state: state)
            row(.password, "密码", value: password.isEmpty ? String(localized: "无") : "**********", keys: ["cipassword"], enabled: cloudinit, state: state,
                removable: CloudInit.canRemove("cipassword", config: state) ? "cipassword" : nil)
        } header: {
            Text("用户")
        } footer: {
            if !cloudinit { MissingPermissionLabel(action: "修改用户、密码和 SSH 公钥", missing: model.missing(.vmConfigCloudinit)) }
        }
        Section {
            row(.dns, "DNS 域", value: state["searchdomain"] ?? String(localized: "使用主机设置"), keys: ["searchdomain", "nameserver"], enabled: network, state: state, id: "dns-domain")
            row(.dns, "DNS 服务器", value: state["nameserver"] ?? String(localized: "使用主机设置"), keys: ["searchdomain", "nameserver"], enabled: network, state: state, id: "dns-server")
        } header: {
            Text("DNS")
        } footer: {
            if !network { MissingPermissionLabel(action: "修改 DNS 和 IP 配置", missing: model.missing(.vmConfigNetwork)) }
        }
        Section {
            let keys = CloudInitSSHKeys.display(state["sshkeys"])
            row(.sshkeys, "SSH 公钥", value: keys.isEmpty ? String(localized: "无") : keys.joined(separator: "\n"), keys: ["sshkeys"], enabled: cloudinit, state: state)
            Toggle(isOn: Binding(
                get: { CloudInit.upgrade(state) },
                set: { value in
                    var patch = model.patch()
                    patch.set("ciupgrade", value ? "1" : "0")
                    Task { await model.applyInline(patch, privilege: .vmConfigCloudinit) }
                }
            )) {
                HStack(spacing: 6) {
                    Text("首次启动时升级软件包")
                    if state.isPending("ciupgrade") { PendingBadge() }
                }
            }
            .disabled(!cloudinit)
            .accessibilityIdentifier("cloudinit-toggle-ciupgrade")
            .modifier(RevertSwipe(pending: state.isPending("ciupgrade")) { await model.revert(["ciupgrade"], privilege: .vmConfigCloudinit) })
        } header: {
            Text("登录与软件包")
        }
        Section {
            let interfaces = CloudInit.interfaces(state)
            if interfaces.isEmpty {
                Text("没有网络设备").foregroundStyle(.secondary)
            }
            ForEach(interfaces, id: \.self) { index in
                let key = "ipconfig\(index)"
                let title = state["net\(index)"] == nil ? key : "\(key)（net\(index)）"
                Button { sheet = .ipconfig(index) } label: {
                    ConfigRow(verbatim: title, value: Self.describe(CloudInitIPConfig(state[key]), raw: state[key]),
                              pending: state.isPending(key), deleted: state.isPendingDelete(key), editable: network)
                }
                .buttonStyle(.plain)
                .disabled(!network)
                .accessibilityIdentifier("cloudinit-\(key)")
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if network && CloudInit.canRemove(key, config: state) {
                        Button("移除", role: .destructive) { removeKey = key }
                    }
                    if state.isPending(key) {
                        Button("还原") { Task { await model.revert([key], privilege: .vmConfigNetwork) } }
                            .tint(.orange)
                    }
                }
            }
        } header: {
            Text("IP 配置")
        } footer: {
            Text("每块网卡一项。不设置时 Cloud-Init 不配置这块网卡。")
        }
        Section {
            Button {
                Task { await regenerate() }
            } label: {
                HStack {
                    Label("重新生成镜像", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    if regenerating { ProgressView() }
                }
            }
            .disabled(!cloudinit || regenerating)
            .accessibilityIdentifier("cloudinit-regenerate")
        } footer: {
            Text("改动先写进配置，重新生成镜像（或虚拟机重启时自动生成）后，虚拟机下次启动才会读到。")
        }
    }

    /// 「IPv4 DHCP · IPv6 SLAAC」, 「192.168.1.10/24，网关 192.168.1.1」, 「未设置」.
    static func describe(_ config: CloudInitIPConfig, raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return String(localized: "未设置") }
        var parts: [String] = []
        switch config.mode4 {
        case .dhcp: parts.append("IPv4 DHCP")
        case .static:
            if !config.ip.isEmpty {
                parts.append(config.gateway.isEmpty ? config.ip : String(localized: "\(config.ip)，网关 \(config.gateway)"))
            }
        }
        switch config.mode6 {
        case .dhcp: parts.append("IPv6 DHCP")
        case .auto: parts.append("IPv6 SLAAC")
        case .static:
            if !config.ip6.isEmpty {
                parts.append(config.gateway6.isEmpty ? config.ip6 : String(localized: "\(config.ip6)，网关 \(config.gateway6)"))
            }
        }
        return parts.isEmpty ? raw : parts.joined(separator: " · ")
    }

    private func row(_ sheet: Sheet, _ title: LocalizedStringKey, value: String, keys: [String], enabled: Bool, state: GuestConfigState, id: String? = nil, removable: String? = nil) -> some View {
        Button { self.sheet = sheet } label: {
            ConfigRow(title: title, value: value, pending: state.anyPending(keys), editable: enabled)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityIdentifier("cloudinit-\(id ?? sheet.id)")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if enabled, let removable {
                Button("移除", role: .destructive) { removeKey = removable }
            }
            if state.anyPending(keys) {
                Button("还原") { Task { await model.revert(keys, privilege: CloudInit.privilege(for: keys[0])) } }
                    .tint(.orange)
            }
        }
    }

    @ViewBuilder
    private func editor(_ sheet: Sheet, state: GuestConfigState) -> some View {
        switch sheet {
        case .user: CloudInitUserEditor(model: model, state: state)
        case .password: CloudInitPasswordEditor(model: model)
        case .dns: DNSEditor(model: model, state: state, cloudInit: true)
        case .sshkeys: CloudInitSSHKeysEditor(model: model, state: state)
        case .ipconfig(let index): CloudInitIPConfigEditor(model: model, state: state, index: index)
        }
    }

    private func regenerate() async {
        regenerating = true
        defer { regenerating = false }
        let guest = model.guest
        let result = await model.connection.run(.vmConfigCloudinit, on: guest.aclPath) { client in
            try await client.regenerateCloudInit(guest)
        }
        switch result {
        case .success:
            regenerated = true
            await model.load()
        case .failure(let failure):
            model.message = failure.message
        }
    }
}

// MARK: Editors

struct CloudInitUserEditor: View {
    let model: GuestConfigModel
    @State private var user: String

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _user = State(initialValue: state["ciuser"] ?? "")
    }

    private var valid: Bool { !user.contains(where: \.isWhitespace) }

    var body: some View {
        ConfigEditSheet(title: "用户", canSave: valid) {
            var patch = model.patch()
            patch.set("ciuser", user.trimmingCharacters(in: .whitespaces))
            return await model.apply(patch, privilege: .vmConfigCloudinit)
        } content: {
            Section {
                TextField("默认（镜像自带）", text: $user)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("cloudinit-user-field")
            } footer: {
                Text(valid ? "留空用镜像的默认用户（例如 debian、ubuntu）。" : "用户名不能包含空格。")
                    .foregroundStyle(valid ? Color.secondary : Color.red)
            }
        }
        .presentationDetents([.medium])
    }
}

struct CloudInitPasswordEditor: View {
    let model: GuestConfigModel
    @State private var password = ""
    @State private var confirm = ""

    private var matches: Bool { password == confirm }

    var body: some View {
        ConfigEditSheet(title: "密码", canSave: !password.isEmpty && matches) {
            var patch = model.patch()
            patch.set("cipassword", password)
            return await model.apply(patch, privilege: .vmConfigCloudinit)
        } content: {
            Section {
                SecureField("新密码", text: $password)
                    .textContentType(.newPassword)
                    .accessibilityIdentifier("cloudinit-password-field")
                SecureField("再次输入", text: $confirm)
                    .textContentType(.newPassword)
                    .accessibilityIdentifier("cloudinit-password-confirm")
            } footer: {
                Text(matches ? "服务器只保存加密后的密码。要删除密码，在列表里左滑「密码」。" : "两次输入的密码不一致。")
                    .foregroundStyle(matches ? Color.secondary : Color.red)
            }
        }
        .presentationDetents([.medium])
    }
}

struct CloudInitSSHKeysEditor: View {
    let model: GuestConfigModel
    @State private var text: String

    init(model: GuestConfigModel, state: GuestConfigState) {
        self.model = model
        _text = State(initialValue: CloudInitSSHKeys.decode(state["sshkeys"]))
    }

    private var invalid: [Int] { CloudInitSSHKeys.invalidLines(text) }

    var body: some View {
        ConfigEditSheet(title: "SSH 公钥", canSave: invalid.isEmpty) {
            var patch = model.patch()
            patch.set("sshkeys", CloudInitSSHKeys.normalized(text).map(CloudInitSSHKeys.encode))
            return await model.apply(patch, privilege: .vmConfigCloudinit)
        } content: {
            Section {
                TextEditor(text: $text)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 160)
                    .accessibilityIdentifier("cloudinit-sshkeys-field")
                if UIPasteboard.general.hasStrings {
                    Button("粘贴到末尾", systemImage: "doc.on.clipboard") {
                        guard let pasted = UIPasteboard.general.string else { return }
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        text = trimmed.isEmpty ? pasted : trimmed + "\n" + pasted
                    }
                    .accessibilityIdentifier("cloudinit-sshkeys-paste")
                }
            } footer: {
                if invalid.isEmpty {
                    Text("每行一个 OpenSSH 公钥（ssh-ed25519、ssh-rsa、ecdsa…）。留空则不注入公钥。")
                } else {
                    Text(verbatim: String(localized: "第 \(invalid.map(String.init).joined(separator: "、")) 行不是有效的公钥。"))
                        .foregroundStyle(.red)
                }
            }
        }
    }
}

struct CloudInitIPConfigEditor: View {
    let model: GuestConfigModel
    let index: Int
    @State private var config: CloudInitIPConfig

    init(model: GuestConfigModel, state: GuestConfigState, index: Int) {
        self.model = model
        self.index = index
        _config = State(initialValue: CloudInitIPConfig(state["ipconfig\(index)"]))
    }

    var body: some View {
        ConfigEditSheet(title: "IP 配置（net\(index)）", canSave: config.problems.isEmpty) {
            var patch = model.patch()
            config.apply(key: "ipconfig\(index)", to: &patch)
            return await model.apply(patch, privilege: .vmConfigNetwork)
        } content: {
            Section {
                Picker("方式", selection: $config.mode4) {
                    Text("静态").tag(CloudInitIPConfig.Mode4.static)
                    Text("DHCP").tag(CloudInitIPConfig.Mode4.dhcp)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("cloudinit-ipv4-mode")
                if config.mode4 == .static {
                    field("地址", text: $config.ip, prompt: "192.168.1.10/24", id: "cloudinit-ipv4")
                    field("网关", text: $config.gateway, prompt: "192.168.1.1", id: "cloudinit-gw4")
                }
            } header: {
                Text("IPv4")
            }
            Section {
                Picker("方式", selection: $config.mode6) {
                    Text("静态").tag(CloudInitIPConfig.Mode6.static)
                    Text("DHCP").tag(CloudInitIPConfig.Mode6.dhcp)
                    Text("SLAAC").tag(CloudInitIPConfig.Mode6.auto)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("cloudinit-ipv6-mode")
                if config.mode6 == .static {
                    field("地址", text: $config.ip6, prompt: "2001:db8::10/64", id: "cloudinit-ipv6")
                    field("网关", text: $config.gateway6, prompt: "2001:db8::1", id: "cloudinit-gw6")
                }
            } header: {
                Text("IPv6")
            } footer: {
                if let problem = config.problems.first {
                    Text(verbatim: problem).foregroundStyle(.red)
                } else {
                    Text("静态地址留空表示不配置。全部留空时删除这一项。")
                }
            }
        }
    }

    private func field(_ title: LocalizedStringKey, text: Binding<String>, prompt: String, id: String) -> some View {
        LabeledContent(title) {
            TextField(text: text, prompt: Text(verbatim: prompt)) { Text(title) }
                .multilineTextAlignment(.trailing)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier(id)
        }
    }
}
