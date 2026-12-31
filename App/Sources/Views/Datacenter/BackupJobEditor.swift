import PVEKit
import SwiftUI

enum BackupJobEditorTarget: Identifiable, Hashable {
    case new
    case edit(String)

    var id: String {
        switch self {
        case .new: return ""
        case .edit(let id): return id
        }
    }
}

/// Lists the job form picks from.
@MainActor
@Observable
final class BackupJobEditorData {
    var storages: [BackupTargetStorage] = []
    var pools: [String] = []
    var nodes: [String] = []
    var guests: [ClusterResource] = []

    func load(_ connection: ServerConnection) async {
        if connection.resources.isEmpty { await connection.refreshResources() }
        guests = connection.resources.filter { $0.kind.guestType != nil && $0.vmid != nil }.sorted { ($0.vmid ?? 0) < ($1.vmid ?? 0) }
        nodes = connection.resources.filter { $0.kind == .node }.compactMap(\.node).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        storages = (try? await connection.client.backupTargetStorages()) ?? []
        pools = (try? await connection.client.pools()) ?? []
    }

    func storage(_ name: String) -> BackupTargetStorage? { storages.first { $0.storage == name } }
}

/// 「新增 / 编辑: 备份作业」 (`PVE.dc.BackupEdit`). The WebUI's tabs are the sections and
/// sub-pages of one form; saving an existing job sends only what changed.
struct BackupJobEditor: View {
    let connection: ServerConnection
    let target: BackupJobEditorTarget
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var data = BackupJobEditorData()
    @State private var original: BackupJob?
    @State private var draft = BackupJobDraft()
    /// The draft as loaded, to notice edits.
    @State private var initial = BackupJobDraft()
    @State private var ready = false
    @State private var loadError: String?
    @State private var saving = false
    @State private var saveError: String?
    @State private var confirmDiscard = false

    private var isNew: Bool { target == .new }
    private var problems: [BackupJobDraft.Problem] { draft.problems(original: original) }
    private var missing: [PermissionNeed] { connection.missing(draft.needs(original: original)) }

    private var changed: Bool {
        var draft = draft
        draft.storageIsPBS = initial.storageIsPBS
        return ready && draft != initial
    }

    var body: some View {
        NavigationStack {
            Form {
                if let loadError {
                    Section { ErrorBanner(message: loadError) { Task { await load() } } }
                } else if !ready {
                    HStack { Spacer(); ProgressView(); Spacer() }
                } else {
                    general
                    schedule
                    selection
                    pages
                    status
                }
            }
            .navigationTitle(isNew ? "新增备份作业" : "编辑备份作业")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(changed || saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { if changed { confirmDiscard = true } else { dismiss() } }
                        .accessibilityIdentifier("edit-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button(isNew ? "新增" : "保存") { Task { await save() } }
                            .disabled(!ready || !problems.isEmpty || !missing.isEmpty)
                            .accessibilityIdentifier("edit-save")
                    }
                }
            }
            .alert("放弃修改？", isPresented: $confirmDiscard) {
                Button("继续编辑", role: .cancel) {}
                Button("放弃", role: .destructive) { dismiss() }
            } message: {
                Text(isNew ? "填写的内容不会保存。" : "改动不会保存，作业保持原样。")
            }
            .alert("操作未完成", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("好") {}
            } message: {
                Text(saveError ?? "")
            }
        }
        .task { if !ready { await load() } }
        .task(id: permissionPaths) { await connection.loadPermissions(paths: permissionPaths) }
        .onChange(of: draft.node) { _, node in nodeChanged(node) }
        .onChange(of: draft.storage) { _, name in draft.storageIsPBS = data.storage(name)?.isPBS == true }
    }

    private var permissionPaths: [String] { draft.needs(original: original).map(\.path) }

    // MARK: Sections

    private var general: some View {
        Section {
            Picker("节点", selection: $draft.node) {
                Text("所有").tag("")
                ForEach(including(draft.node, in: data.nodes), id: \.self) { Text(verbatim: $0).tag($0) }
            }
            .accessibilityIdentifier("job-node")
            Picker("存储", selection: $draft.storage) {
                if draft.storage.isEmpty { Text("请选择").tag("") }
                ForEach(including(draft.storage, in: data.storages.filter { $0.holdsBackups(on: draft.node) }.map(\.storage)), id: \.self) {
                    Text(verbatim: $0).tag($0)
                }
            }
            .accessibilityIdentifier("job-storage")
            Picker("备份模式", selection: $draft.mode) {
                if draft.mode.isEmpty { Text("默认").tag("") }
                ForEach(BackupMode.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .accessibilityIdentifier("job-mode")
            if draft.storageIsPBS {
                LabeledContent("压缩", value: String(localized: "ZSTD（快且好）"))
            } else {
                Picker("压缩", selection: $draft.compress) {
                    ForEach(including(draft.compress, in: ["0", "lzo", "gzip", "zstd"], allowsEmpty: true), id: \.self) {
                        Text(verbatim: BackupJobText.compression($0)).tag($0)
                    }
                }
                .accessibilityIdentifier("job-compress")
            }
            Toggle("启用", isOn: $draft.enabled)
                .accessibilityIdentifier("job-enabled")
            LabeledContent("备注") {
                TextField("无", text: $draft.comment)
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("job-comment")
            }
        } header: {
            Text("常规")
        } footer: {
            if let storage = data.storage(draft.storage), !storage.holdsBackups(on: draft.node) {
                Text("存储 \(draft.storage) 在这个节点上不能存备份。").foregroundStyle(.orange)
            } else if draft.storageIsPBS {
                Text("Proxmox Backup Server 存储始终使用 ZSTD 压缩。")
            }
        }
    }

    private var schedule: some View {
        Section {
            ScheduleField(schedule: $draft.schedule)
            SchedulePreview(connection: connection, schedule: draft.schedule, iterations: 3)
            NavigationLink {
                ScheduleSimulatorView(connection: connection, schedule: draft.schedule)
            } label: {
                Text("调度模拟器")
            }
            .accessibilityIdentifier("job-simulator")
        } header: {
            Text("计划")
        } footer: {
            Text("可以从常用计划里选，也可以手写，例如 mon..fri 02:30、*/2:00、sat *-1..7 15:00。计划按服务器的时区计算，预览是手机上的时间。")
        }
    }

    private var selection: some View {
        Section {
            Picker("选择模式", selection: $draft.selectionMode) {
                ForEach(BackupJobDraft.SelectionMode.allCases) { Text(verbatim: BackupJobText.mode($0)).tag($0) }
            }
            .accessibilityIdentifier("job-selection-mode")
            switch draft.selectionMode {
            case .include, .exclude:
                NavigationLink {
                    BackupGuestPicker(draft: $draft, guests: data.guests)
                } label: {
                    LabeledContent(draft.selectionMode == .include ? "要包括的客户机" : "要排除的客户机") {
                        Text(draft.vmids.isEmpty ? String(localized: "未选择") : String(localized: "\(draft.vmids.count) 台"))
                    }
                }
                .accessibilityIdentifier("job-guests")
            case .pool:
                Picker("要备份的资源池", selection: $draft.pool) {
                    if draft.pool.isEmpty { Text("请选择").tag("") }
                    ForEach(including(draft.pool, in: data.pools), id: \.self) { Text(verbatim: $0).tag($0) }
                }
                .accessibilityIdentifier("job-pool")
            case .all:
                EmptyView()
            }
        } header: {
            Text("客户机")
        } footer: {
            if let count = coveredCount {
                Text("按现在的客户机算，会备份 \(count) 台。")
            }
        }
    }

    private var pages: some View {
        Section {
            page("通知", value: BackupJobNotificationPage.summary(draft), id: "job-notification") {
                BackupJobNotificationPage(draft: $draft, offersNone: initial.notificationMode == .none)
            }
            page("保留", value: BackupJobRetentionPage.summary(draft), id: "job-retention") {
                BackupJobRetentionPage(draft: $draft)
            }
            page("备注模板", value: draft.notes.isEmpty ? String(localized: "无") : draft.notes, id: "job-notes") {
                BackupJobNotesPage(draft: $draft)
            }
            page("高级", value: "", id: "job-advanced") {
                BackupJobAdvancedPage(draft: $draft, isNew: isNew, storages: data.storages)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        // An untouched new form does not start with a list of complaints.
        if !problems.isEmpty && (changed || !isNew) {
            Section {
                ForEach(problems, id: \.self) { problem in
                    Label(BackupJobText.problem(problem), systemImage: "exclamationmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            .accessibilityIdentifier("job-problems")
        }
        if !missing.isEmpty {
            Section { MissingPermissionLabel(action: "保存", missing: missing) }
        }
    }

    private func page<Destination: View>(_ title: LocalizedStringKey, value: String, id: String, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            LabeledContent(title) {
                Text(verbatim: value).lineLimit(1)
            }
        }
        .accessibilityIdentifier(id)
    }

    /// Options plus the current value when the server no longer lists it.
    private func including(_ current: String, in options: [String], allowsEmpty: Bool = false) -> [String] {
        if options.contains(current) || (current.isEmpty && !allowsEmpty) { return options }
        return [current] + options
    }

    /// How many of today's guests the form covers; nil while a pool or guests are missing.
    private var coveredCount: Int? {
        let onNode = data.guests.filter { draft.node.isEmpty || $0.node == draft.node }
        switch draft.selectionMode {
        case .include: return draft.vmids.isEmpty ? nil : onNode.filter { draft.vmids.contains($0.vmid ?? 0) }.count
        case .all: return onNode.count
        case .exclude: return onNode.filter { !draft.vmids.contains($0.vmid ?? 0) }.count
        case .pool: return draft.pool.isEmpty ? nil : onNode.filter { $0.pool == draft.pool }.count
        }
    }

    /// Like the WebUI, picking a node drops the selected guests of other nodes.
    private func nodeChanged(_ node: String) {
        guard ready, !node.isEmpty else { return }
        let elsewhere = Set(data.guests.filter { $0.node != node }.compactMap(\.vmid))
        draft.vmids.subtract(elsewhere)
    }

    // MARK: Loading and saving

    private func load() async {
        loadError = nil
        await data.load(connection)
        switch target {
        case .new:
            draft.storage = data.storages.first { $0.holdsBackups(on: "") }?.storage ?? ""
        case .edit(let id):
            let result = await connection.run(.sysAudit, on: "/") { client in try await client.backupJob(id) }
            switch result {
            case .success(let job):
                original = job
                draft = BackupJobDraft(job)
            case .failure(let failure):
                loadError = failure.message
                return
            }
        }
        draft.storageIsPBS = data.storage(draft.storage)?.isPBS == true
        initial = draft
        ready = true
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let draft = draft
        let original = original
        let result = await connection.run(.sysModify, on: "/") { client in
            if let original {
                try await client.updateBackupJob(original.id, draft.patch(from: original))
            } else {
                try await client.createBackupJob(draft)
            }
        }
        switch result {
        case .success:
            onSaved()
            dismiss()
        case .failure(let failure):
            saveError = failure.message
        }
    }
}

// MARK: - Schedule

/// Calendar event field with the WebUI's presets (`form/CalendarEvent.js`).
struct ScheduleField: View {
    @Binding var schedule: String

    static let presets: [(value: String, title: String)] = [
        ("*/30", String(localized: "每 30 分钟")),
        ("*/2:00", String(localized: "每 2 小时")),
        ("21:00", String(localized: "每天 21:00")),
        ("2,22:30", String(localized: "每天 02:30、22:30")),
        ("mon..fri 00:00", String(localized: "周一到周五 00:00")),
        ("mon..fri */1:00", String(localized: "周一到周五，每小时")),
        ("mon..fri 7..18:00/15", String(localized: "周一到周五，07:00 到 18:45，每 15 分钟")),
        ("sun 01:00", String(localized: "周日 01:00")),
        ("monthly", String(localized: "每月第一天 00:00")),
        ("sat *-1..7 15:00", String(localized: "每月第一个周六 15:00")),
        ("yearly", String(localized: "每年第一天 00:00")),
    ]

    var body: some View {
        TextField("例如 21:00", text: $schedule)
            .font(.body.monospaced())
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .accessibilityIdentifier("schedule-field")
        Menu {
            ForEach(Self.presets, id: \.value) { preset in
                Button { schedule = preset.value } label: {
                    Text(verbatim: preset.title)
                    Text(verbatim: preset.value)
                }
            }
        } label: {
            Label("常用计划", systemImage: "list.bullet")
                // The whole row opens the menu, not only the words.
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("schedule-presets")
    }
}

/// The next runs of a schedule as the server computes them (`schedule-analyze`), or its error.
struct SchedulePreview: View {
    let connection: ServerConnection
    let schedule: String
    let iterations: Int

    @State private var runs: [Date] = []
    @State private var error: String?
    @State private var loading = false

    private struct Key: Hashable {
        var schedule: String
        var iterations: Int
    }

    private var trimmed: String { schedule.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        Group {
            if trimmed.isEmpty {
                Text("填写计划后显示接下来的运行时间").foregroundStyle(.secondary)
            } else if let error {
                Label(error, systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
            } else if runs.isEmpty {
                if loading { ProgressView() } else { Text("这个计划不会运行").foregroundStyle(.secondary) }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(runs.enumerated()), id: \.offset) { _, date in
                        Text(verbatim: Self.format(date)).monospacedDigit()
                    }
                }
                .foregroundStyle(.secondary)
                .opacity(loading ? 0.5 : 1)
            }
        }
        .font(.footnote)
        .accessibilityIdentifier("schedule-preview")
        .task(id: Key(schedule: trimmed, iterations: iterations)) { await load() }
    }

    static func format(_ date: Date) -> String {
        date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).weekday(.abbreviated).hour().minute())
    }

    private func load() async {
        let schedule = trimmed
        guard !schedule.isEmpty else { return }
        loading = true
        // Waits for a pause in typing; a newer value cancels this task.
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        do {
            let result = try await connection.client.scheduleRuns(schedule, iterations: iterations)
            guard !Task.isCancelled else { return }
            runs = result
            error = nil
        } catch PVEError.cancelled {
            return
        } catch is CancellationError {
            return
        } catch PVEError.http(let status, _) where status == 400 {
            runs = []
            error = String(localized: "计划格式不对")
        } catch {
            connection.absorb(error)
            runs = []
            self.error = ErrorText.message(for: error)
        }
        loading = false
    }
}

/// 「作业调度模拟器」 (`window/ScheduleSimulator.js`).
struct ScheduleSimulatorView: View {
    let connection: ServerConnection
    @State private var schedule: String
    @State private var iterations = 10

    init(connection: ServerConnection, schedule: String) {
        self.connection = connection
        _schedule = State(initialValue: schedule)
    }

    var body: some View {
        Form {
            Section("计划") {
                ScheduleField(schedule: $schedule)
                Stepper("迭代次数：\(iterations)", value: $iterations, in: 1...100)
                    .accessibilityIdentifier("simulator-iterations")
            }
            Section {
                SchedulePreview(connection: connection, schedule: schedule, iterations: iterations)
            } header: {
                Text("接下来的运行时间")
            } footer: {
                Text("由服务器按它的时区计算，这里显示成手机上的时间。这里的改动不影响任何作业。")
            }
        }
        .navigationTitle("调度模拟器")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Guests

/// Check list of the guests to include or exclude (`form/VMSelector.js`), limited to the job's
/// node. Selected VMIDs that no longer exist stay listed so they can be removed.
struct BackupGuestPicker: View {
    @Binding var draft: BackupJobDraft
    let guests: [ClusterResource]
    @State private var query = ""
    @State private var onlySelected = false

    private struct Row: Identifiable {
        let id: Int
        let resource: ClusterResource?
    }

    private var rows: [Row] {
        let onNode = guests.filter { draft.node.isEmpty || $0.node == draft.node || draft.vmids.contains($0.vmid ?? 0) }
        let known = Set(guests.compactMap(\.vmid))
        let all = onNode.map { Row(id: $0.vmid ?? 0, resource: $0) }
            + draft.vmids.subtracting(known).map { Row(id: $0, resource: nil) }
        return all.sorted { $0.id < $1.id }
    }

    private var shown: [Row] {
        rows.filter { row in
            if onlySelected && !draft.vmids.contains(row.id) { return false }
            guard !query.isEmpty else { return true }
            let type = row.resource?.kind.guestType.map(Names.guestType) ?? ""
            return "\(row.id) \(row.resource?.name ?? "") \(type)".localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        List {
            Section {
                Toggle("只看已选的", isOn: $onlySelected)
                    .accessibilityIdentifier("picker-only-selected")
            }
            Section {
                if shown.isEmpty {
                    Text("没有客户机").foregroundStyle(.secondary)
                }
                ForEach(shown) { row in
                    let selected = draft.vmids.contains(row.id)
                    Button {
                        if selected { draft.vmids.remove(row.id) } else { draft.vmids.insert(row.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                            GuestLine(vmid: row.id, name: row.resource?.name, type: row.resource?.kind.guestType, detail: detail(row.resource))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("picker-guest-\(row.id)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityRemoveTraits(selected ? [] : .isSelected)
                }
            } header: {
                Text("已选择 \(draft.vmids.count) 台")
            }
        }
        .navigationTitle(draft.selectionMode == .exclude ? "要排除的客户机" : "要包括的客户机")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("名称、VMID 或类型"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                let ids = Set(shown.map(\.id))
                let all = !ids.isEmpty && ids.isSubset(of: draft.vmids)
                Button(all ? "全不选" : "全选") {
                    if all { draft.vmids.subtract(ids) } else { draft.vmids.formUnion(ids) }
                }
                .disabled(ids.isEmpty)
                .accessibilityIdentifier("picker-toggle-all")
            }
        }
    }

    private func detail(_ resource: ClusterResource?) -> String? {
        guard let resource else { return nil }
        let state = resource.template ? String(localized: "模板") : Names.status(resource.status)
        return [resource.node, state].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - Sub-pages

/// 「通知」 tab.
struct BackupJobNotificationPage: View {
    @Binding var draft: BackupJobDraft
    /// Only jobs that already use it (set through the API) get 「不通知」; the WebUI has no such choice.
    let offersNone: Bool

    static func summary(_ draft: BackupJobDraft) -> String {
        switch draft.notificationMode {
        case .notificationSystem: return String(localized: "全局设置")
        case .legacySendmail: return "sendmail"
        case .none: return String(localized: "不通知")
        }
    }

    var body: some View {
        Form {
            Section {
                Picker("通知方式", selection: $draft.notificationMode) {
                    Text("使用全局通知设置").tag(BackupNotificationMode.notificationSystem)
                    Text("使用 sendmail 发送电子邮件（旧版）").tag(BackupNotificationMode.legacySendmail)
                    if offersNone { Text("不通知").tag(BackupNotificationMode.none) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            if draft.notificationMode == .legacySendmail {
                Section {
                    TextField("收件人", text: $draft.mailto, prompt: Text(verbatim: "test@example.com, …"))
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("job-mailto")
                    Picker("时间", selection: $draft.mailNotification) {
                        Text("总是").tag("always")
                        Text("仅在失败时").tag("failure")
                    }
                    .accessibilityIdentifier("job-mailnotification")
                } header: {
                    Text("邮件")
                } footer: {
                    Text("多个收件人用逗号分隔。")
                }
            }
        }
        .navigationTitle("通知")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 「保留」 tab.
struct BackupJobRetentionPage: View {
    @Binding var draft: BackupJobDraft

    static func summary(_ draft: BackupJobDraft) -> String {
        if draft.keepAll { return String(localized: "保留全部") }
        let total = draft.keeps.count
        return total == 0 ? String(localized: "按存储的配置") : String(localized: "\(total) 条规则")
    }

    var body: some View {
        Form {
            Section {
                Toggle("保留所有备份", isOn: $draft.keepAll)
                    .accessibilityIdentifier("job-keep-all")
            }
            Section {
                ForEach(BackupRetention.order, id: \.self) { key in
                    OptionalIntField(title: LocalizedStringKey(BackupNowView.keepTitle(key)), value: $draft.keeps[key])
                        .accessibilityIdentifier("job-\(key)")
                }
                .disabled(draft.keepAll)
                .foregroundStyle(draft.keepAll ? .secondary : .primary)
            } footer: {
                if !draft.keepAll && draft.keeps.isEmpty {
                    Text("都不填时，使用存储的保留配置，或者节点的 vzdump.conf。")
                } else if !draft.keepAll {
                    Text("每次备份完成后，超出这些规则的旧备份会被删除。")
                }
            }
        }
        .navigationTitle("保留")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 「备注模板」 tab.
struct BackupJobNotesPage: View {
    @Binding var draft: BackupJobDraft

    var body: some View {
        Form {
            Section {
                TextField("无", text: $draft.notes, axis: .vertical)
                    .lineLimit(4...10)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("job-notes-field")
            } footer: {
                Text("会加到这个作业生成的每个备份上。可用的模板变量：\(NotesTemplate.variables.map { "{{\($0)}}" }.joined(separator: ", "))")
            }
        }
        .navigationTitle("备注模板")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 「高级」 tab.
struct BackupJobAdvancedPage: View {
    @Binding var draft: BackupJobDraft
    let isNew: Bool
    let storages: [BackupTargetStorage]

    var body: some View {
        Form {
            Section {
                if isNew {
                    LabeledContent("作业 ID") {
                        TextField("自动生成", text: $draft.id)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("job-id")
                    }
                } else {
                    InfoRow(title: "作业 ID", value: draft.id, raw: draft.id)
                }
            } footer: {
                Text("可以在通知匹配器里用它来匹配这个作业。")
            }
            Section {
                LabeledContent("带宽限制 (MiB/s)") {
                    TextField("回退", text: $draft.bandwidth)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("job-bwlimit")
                }
                OptionalIntField(title: "Zstd 线程", value: $draft.zstdThreads, prompt: String(localized: "回退"))
                    .disabled(!draft.usesZstdThreads)
                    .foregroundStyle(draft.usesZstdThreads ? .primary : .secondary)
                    .accessibilityIdentifier("job-zstd")
                OptionalIntField(title: "IO 工作线程", value: $draft.maxWorkers, prompt: String(localized: "回退"))
                    .accessibilityIdentifier("job-max-workers")
            } header: {
                Text("性能")
            } footer: {
                Text("带宽填 0 表示不限制。Zstd 线程只用于 zstd 压缩（PBS 除外），填 0 用一半核心，默认 1。IO 工作线程只用于虚拟机，1–256，默认 16。留空时用节点的 vzdump.conf，没有设置再用默认值。")
            }
            Section {
                Toggle("Fleecing", isOn: $draft.fleecing)
                    .accessibilityIdentifier("job-fleecing")
                if draft.fleecing {
                    Picker("Fleecing 存储", selection: $draft.fleecingStorage) {
                        if draft.fleecingStorage.isEmpty { Text("请选择").tag("") }
                        ForEach(fleecingOptions, id: \.self) { Text(verbatim: $0).tag($0) }
                    }
                    .accessibilityIdentifier("job-fleecing-storage")
                }
            } footer: {
                Text("备份期间先把虚拟机的写入缓存到这个存储，减轻客户机里的 IO 压力，只用于虚拟机。建议选快速的本地存储，最好支持 discard 和精简配置。")
            }
            Section {
                Toggle("补跑错过的作业", isOn: $draft.repeatMissed)
                    .accessibilityIdentifier("job-repeat-missed")
            } footer: {
                Text("到点时节点没开机等原因没跑成的，恢复后尽快补上。")
            }
            Section {
                Picker("PBS 变更检测模式", selection: $draft.changeDetection) {
                    Text("默认").tag("")
                    if draft.changeDetection == "legacy" { Text(verbatim: "Legacy").tag("legacy") }
                    Text(verbatim: "Data").tag("data")
                    Text(verbatim: "Metadata").tag("metadata")
                }
                .accessibilityIdentifier("job-change-detection")
            } footer: {
                Text("备份容器到 Proxmox Backup Server 时，怎样判断文件有没有变化。")
            }
        }
        .navigationTitle("高级")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var fleecingOptions: [String] {
        let options = storages.filter(\.holdsImages).map(\.storage)
        return draft.fleecingStorage.isEmpty || options.contains(draft.fleecingStorage) ? options : [draft.fleecingStorage] + options
    }
}
