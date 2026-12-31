import PVEKit
import SwiftUI

/// Data and actions shared by the 「备份作业」 list and the page of one job.
@MainActor
@Observable
final class BackupJobsModel {
    let connection: ServerConnection
    private(set) var jobs: [BackupJob] = []
    private(set) var uncovered: [UncoveredGuest] = []
    private(set) var loaded = false
    private(set) var error: ActionError?
    /// Jobs with a request on the way.
    private(set) var busy: Set<String> = []

    // Confirmations and results, shown by `BackupJobPrompts`.
    var deleteTarget: BackupJob?
    var runTarget: BackupJob?
    var message: String?
    var tracked: TrackedTask?
    var runReport: BackupRunReport?

    init(connection: ServerConnection) {
        self.connection = connection
    }

    func job(_ id: String) -> BackupJob? { jobs.first { $0.id == id } }

    func load() async {
        let result = await connection.run(.sysAudit, on: "/") { client in
            async let jobs = client.backupJobs()
            async let uncovered = client.uncoveredGuests()
            return (try await jobs, (try? await uncovered) ?? [])
        }
        switch result {
        case .success(let value):
            jobs = value.0
            uncovered = value.1
            error = nil
            loaded = true
            let paths = value.0.flatMap { $0.updateNeeds + $0.runNeeds }.filter { $0.privilege != .vmBackup }.map(\.path)
            await connection.loadPermissions(paths: ["/"] + paths)
        case .failure(let failure):
            if case .failed(let text) = failure, text == ErrorText.message(for: PVEError.cancelled) { return }
            error = failure
            loaded = true
        }
    }

    // MARK: Permissions

    var addMissing: [PermissionNeed] { connection.missing([PermissionNeed(.sysModify, on: "/")]) }
    func updateMissing(_ job: BackupJob) -> [PermissionNeed] { connection.missing(job.updateNeeds) }

    /// VM.Backup is only looked up per guest when it is not granted everywhere.
    func runMissing(_ job: BackupJob) -> [PermissionNeed] {
        let everywhere = connection.allows(.vmBackup, on: "/")
        return connection.missing(job.runNeeds.filter { !everywhere || $0.privilege != .vmBackup })
    }

    func loadGuestPermissions(_ job: BackupJob) async {
        guard !connection.allows(.vmBackup, on: "/") else { return }
        await connection.loadPermissions(paths: job.runNeeds.filter { $0.privilege == .vmBackup }.map(\.path))
    }

    // MARK: Actions

    func setEnabled(_ job: BackupJob, _ enabled: Bool) async {
        busy.insert(job.id)
        defer { busy.remove(job.id) }
        var draft = BackupJobDraft(job)
        draft.enabled = enabled
        let patch = draft.patch(from: job)
        let result = await connection.run(.sysModify, on: "/") { client in
            try await client.updateBackupJob(job.id, patch)
        }
        if case .failure(let failure) = result { message = failure.message }
        await load()
    }

    /// Returns whether the job is gone.
    @discardableResult
    func delete(_ job: BackupJob) async -> Bool {
        busy.insert(job.id)
        defer { busy.remove(job.id) }
        let result = await connection.run(.sysModify, on: "/") { client in
            try await client.deleteBackupJob(job.id)
        }
        if case .failure(let failure) = result {
            message = failure.message
            await load()
            return false
        }
        await load()
        return true
    }

    /// 「现在运行」: vzdump on the job's node, or on every online node. One started task opens its
    /// progress; anything else is listed per node.
    func run(_ job: BackupJob) async {
        busy.insert(job.id)
        defer { busy.remove(job.id) }
        await loadGuestPermissions(job)
        let missing = runMissing(job)
        guard missing.isEmpty else {
            message = String(localized: "无法运行备份作业：\(ServerConnection.describe(missing))")
            return
        }
        let nodes: [WizardNode]
        do {
            nodes = try await connection.client.wizardNodes()
        } catch {
            connection.absorb(error)
            message = ErrorText.message(for: error)
            return
        }
        let targets = job.runTargets(online: nodes.filter(\.online).map(\.name), offline: nodes.filter { !$0.online }.map(\.name))
        switch targets {
        case .nodeOffline(let node):
            message = String(localized: "作业指定的节点 \(node) 不在线。")
        case .nodes(let online, let offline):
            var entries: [BackupRunReport.Entry] = []
            for node in online {
                let result = await connection.run(nil, on: nil) { client in
                    try await client.runBackupJob(job, node: node)
                }
                switch result {
                case .success(let upid?): entries.append(.init(node: node, state: .started(TrackedTask(upid: upid, title: String(localized: "备份作业（\(node)）")))))
                case .success(nil): entries.append(.init(node: node, state: .nothingToDo))
                case .failure(let failure): entries.append(.init(node: node, state: .failed(failure.message)))
                }
            }
            for node in offline { entries.append(.init(node: node, state: .failed(String(localized: "节点离线")))) }
            let report = BackupRunReport(entries: entries)
            if let task = report.onlyTask {
                tracked = task
            } else if entries.count == 1, case .failed(let text) = entries[0].state {
                message = text
            } else {
                runReport = report
            }
        }
    }
}

/// What 「现在运行」 did on each node.
struct BackupRunReport: Identifiable {
    struct Entry: Identifiable {
        enum State {
            case started(TrackedTask)
            /// The node has none of the job's guests.
            case nothingToDo
            case failed(String)
        }

        var id: String { node }
        let node: String
        let state: State
    }

    let id = UUID()
    let entries: [Entry]

    /// The task, when exactly one started and nothing failed.
    var onlyTask: TrackedTask? {
        var tasks: [TrackedTask] = []
        for entry in entries {
            switch entry.state {
            case .started(let task): tasks.append(task)
            case .nothingToDo: break
            case .failed: return nil
            }
        }
        return tasks.count == 1 ? tasks[0] : nil
    }
}

/// Confirmation alerts, the failure alert and the task sheets of the backup job pages.
struct BackupJobPrompts: ViewModifier {
    @Bindable var model: BackupJobsModel
    var onDeleted: () -> Void = {}

    func body(content: Content) -> some View {
        content
            .alert(
                "删除备份作业",
                isPresented: Binding(get: { model.deleteTarget != nil }, set: { if !$0 { model.deleteTarget = nil } }),
                presenting: model.deleteTarget
            ) { job in
                Button("取消", role: .cancel) {}
                Button("删除作业", role: .destructive) {
                    Task { if await model.delete(job) { onDeleted() } }
                }
            } message: { job in
                Text("作业“\(BackupJobText.name(job))”以后不会再运行，无法恢复。已有的备份文件不受影响。")
            }
            .alert(
                "现在运行",
                isPresented: Binding(get: { model.runTarget != nil }, set: { if !$0 { model.runTarget = nil } }),
                presenting: model.runTarget
            ) { job in
                Button("取消", role: .cancel) {}
                Button("现在运行") { Task { await model.run(job) } }
            } message: { job in
                Text(verbatim: BackupJobText.runMessage(job))
            }
            .alert("操作未完成", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
                Button("好") {}
            } message: {
                Text(model.message ?? "")
            }
            .sheet(item: $model.tracked) { task in
                TaskMonitorSheet(connection: model.connection, task: task)
            }
            .sheet(item: $model.runReport) { report in
                BackupRunReportView(connection: model.connection, report: report)
            }
    }
}

/// 「备份作业」 of the datacenter (`dc/Backup.js`).
struct BackupJobsView: View {
    let connection: ServerConnection
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppSettings.self) private var settings
    @State private var model: BackupJobsModel
    @State private var editor: BackupJobEditorTarget?
    @State private var showSimulator = false

    init(connection: ServerConnection) {
        self.connection = connection
        _model = State(initialValue: BackupJobsModel(connection: connection))
    }

    var body: some View {
        List {
            if let error = model.error {
                Section {
                    if error.isForbidden {
                        NoPermissionLabel(text: "无权限查看备份作业（需要 / 上的 Sys.Audit）")
                    } else {
                        ErrorBanner(message: error.message) { Task { await model.load() } }
                    }
                }
            }
            if !model.uncovered.isEmpty {
                Section {
                    NavigationLink(value: Route.uncoveredGuests) {
                        Label {
                            Text("\(model.uncovered.count) 台客户机没有备份作业")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                    }
                    .accessibilityIdentifier("backup-uncovered")
                }
            }
            Section {
                if !model.loaded {
                    HStack { Spacer(); ProgressView(); Spacer() }
                } else if model.jobs.isEmpty && model.error == nil {
                    Text("没有备份作业").foregroundStyle(.secondary)
                }
                ForEach(model.jobs) { job in row(job) }
            } header: {
                Text("作业")
            } footer: {
                if !model.addMissing.isEmpty {
                    MissingPermissionLabel(action: "新增或修改备份作业", missing: model.addMissing)
                } else if !model.jobs.isEmpty {
                    Text("左滑删除，右滑启用或停用，长按有更多操作。")
                }
            }
            Section {
                Button { showSimulator = true } label: {
                    Label("调度模拟器", systemImage: "calendar.badge.clock")
                }
                .accessibilityIdentifier("backup-simulator")
            } footer: {
                Text("查看一个计划接下来会在哪些时间运行。")
            }
        }
        .navigationTitle("备份作业")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("新增", systemImage: "plus") { editor = .new }
                    .disabled(!model.loaded || !model.addMissing.isEmpty)
                    .accessibilityIdentifier("backup-job-add")
            }
        }
        .refreshable { await model.load() }
        .task(id: RefreshTrigger(phase: scenePhase, interval: settings.autoRefresh)) {
            guard scenePhase == .active else { return }
            await autoRefresh(settings.autoRefresh) { await model.load() }
        }
        .sheet(item: $editor) { target in
            BackupJobEditor(connection: connection, target: target) { Task { await model.load() } }
        }
        .sheet(isPresented: $showSimulator) {
            NavigationStack {
                ScheduleSimulatorView(connection: connection, schedule: "")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showSimulator = false }
                                .accessibilityIdentifier("simulator-done")
                        }
                    }
            }
        }
        .modifier(BackupJobPrompts(model: model))
    }

    private func row(_ job: BackupJob) -> some View {
        let canUpdate = model.updateMissing(job).isEmpty && !model.busy.contains(job.id)
        let canDelete = model.addMissing.isEmpty && !model.busy.contains(job.id)
        let canRun = model.runMissing(job).isEmpty && !model.busy.contains(job.id)
        let toggleTitle: LocalizedStringKey = job.isEnabled ? "停用" : "启用"
        let toggleIcon = job.isEnabled ? "pause.circle" : "play.circle"
        return NavigationLink(value: Route.backupJob(job.id)) {
            BackupJobRow(job: job)
        }
        .accessibilityIdentifier("backup-job-\(job.id)")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // Not `role: .destructive`: the list would take the row out right away, before the
            // question is answered, and leave it out after 「取消」.
            Button("删除", systemImage: "trash") { model.deleteTarget = job }
                .tint(.red)
                .disabled(!canDelete)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button(toggleTitle, systemImage: toggleIcon) { Task { await model.setEnabled(job, !job.isEnabled) } }
                .tint(job.isEnabled ? .gray : .green)
                .disabled(!canUpdate)
        }
        .contextMenu {
            Button("现在运行", systemImage: "play") { model.runTarget = job }.disabled(!canRun)
            Button("编辑", systemImage: "pencil") { editor = .edit(job.id) }.disabled(!canUpdate)
            Button(toggleTitle, systemImage: toggleIcon) { Task { await model.setEnabled(job, !job.isEnabled) } }.disabled(!canUpdate)
            Button("删除", systemImage: "trash", role: .destructive) { model.deleteTarget = job }.disabled(!canDelete)
        }
    }
}

/// Schedule and state, next run, target and selection, comment.
struct BackupJobRow: View {
    let job: BackupJob

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(verbatim: job.schedule ?? "–").font(.body.weight(.medium))
                Spacer(minLength: 4)
                Text(job.isEnabled ? "已启用" : "已停用")
                    .font(.caption)
                    .foregroundStyle(job.isEnabled ? .green : .secondary)
            }
            if job.isEnabled {
                Text("下次运行：\(BackupJobText.nextRun(job))").modifier(Detail())
            }
            Text(verbatim: [job.storage, job.node ?? String(localized: "所有节点"), BackupJobText.selection(job)].compactMap { $0 }.joined(separator: " · "))
                .modifier(Detail())
            if let comment = job.comment {
                Text(verbatim: comment).modifier(Detail())
            }
        }
        .padding(.vertical, 2)
        .opacity(job.isEnabled ? 1 : 0.7)
        .accessibilityElement(children: .combine)
    }

    private struct Detail: ViewModifier {
        func body(content: Content) -> some View {
            content
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(2)
        }
    }
}

/// Wording shared by the backup job pages.
enum BackupJobText {
    /// The comment, or the ID when there is none.
    static func name(_ job: BackupJob) -> String { job.comment ?? job.id }

    static func nextRun(_ job: BackupJob) -> String {
        guard let date = job.nextRun else { return "–" }
        return date < Date() ? String(localized: "等待中") : Format.shortDate(date)
    }

    static func selection(_ job: BackupJob) -> String {
        switch job.selection {
        case .include(let vmids): return vmids.isEmpty ? "–" : list(vmids)
        case .all: return String(localized: "所有客户机")
        case .exclude(let vmids): return String(localized: "\(list(vmids)) 以外的所有")
        case .pool(let pool): return String(localized: "资源池 \(pool)")
        }
    }

    /// Missing privileges grouped by privilege: running a job needs one per guest.
    static func missing(_ needs: [PermissionNeed]) -> String {
        var order: [Privilege] = []
        for need in needs where !order.contains(need.privilege) { order.append(need.privilege) }
        return order.map { privilege in
            let paths = needs.filter { $0.privilege == privilege }.map(\.path)
            let shown = paths.prefix(3).joined(separator: "、")
            return paths.count > 3
                ? String(localized: "缺少 \(shown) 等 \(paths.count) 处的 \(privilege.rawValue)")
                : String(localized: "缺少 \(shown) 上的 \(privilege.rawValue)")
        }.joined(separator: "；")
    }

    static func list(_ vmids: [Int]) -> String { vmids.map(String.init).joined(separator: ", ") }

    static func mode(_ mode: BackupJobDraft.SelectionMode) -> String {
        switch mode {
        case .include: return String(localized: "包括选中的客户机")
        case .all: return String(localized: "所有")
        case .exclude: return String(localized: "不包括选中的客户机")
        case .pool: return String(localized: "基于资源池")
        }
    }

    static func compression(_ raw: String) -> String {
        switch raw {
        case "": return String(localized: "默认")
        case "0": return String(localized: "无")
        case "1", "lzo": return String(localized: "LZO（快）")
        case "gzip": return String(localized: "GZIP（好）")
        case "zstd": return String(localized: "ZSTD（快且好）")
        default: return raw
        }
    }

    static func runMessage(_ job: BackupJob) -> String {
        var text = String(localized: "立即把“\(selection(job))”备份到 \(job.storage ?? "–")。")
        if job.node == nil { text += String(localized: "会在每个在线节点上各启动一个备份任务。") }
        if job.mode == .stop { text += String(localized: "备份模式是停机，运行中的客户机会先被关闭。") }
        return text
    }

    static func problem(_ problem: BackupJobDraft.Problem) -> String {
        switch problem {
        case .invalidID: return String(localized: "作业 ID 须以字母开头，至少 2 个、最多 50 个字符，只能用字母、数字、- 和 _")
        case .noStorage: return String(localized: "请选择存储")
        case .noSchedule: return String(localized: "请填写计划")
        case .scheduleTooLong: return String(localized: "计划最多 128 个字符")
        case .noGuests: return String(localized: "没有选中客户机")
        case .noPool: return String(localized: "请选择要备份的资源池")
        case .commentTooLong: return String(localized: "备注最多 512 个字符")
        case .notesTooLong: return String(localized: "备注模板最多 512 个字符")
        case .invalidBandwidth: return String(localized: "带宽限制须为不小于 0 的数字")
        case .invalidZstdThreads: return String(localized: "Zstd 线程须为不小于 0 的整数")
        case .invalidWorkers: return String(localized: "IO 工作线程须为 1–256 之间的整数")
        case .invalidRetention: return String(localized: "保留数量须为不小于 1 的整数")
        case .noFleecingStorage: return String(localized: "请选择 Fleecing 存储")
        }
    }

    static func reason(_ raw: String) -> String {
        switch raw {
        case "backup=yes", "enabled": return String(localized: "已启用备份")
        case "backup=no", "disabled": return String(localized: "已关闭备份")
        case "not a volume": return String(localized: "不是存储卷")
        case "efidisk but no OVMF BIOS": return String(localized: "EFI 磁盘，但 BIOS 不是 OVMF")
        default: return raw
        }
    }
}

/// Outcome of 「现在运行」 per node, with the progress of every started task.
struct BackupRunReportView: View {
    let connection: ServerConnection
    let report: BackupRunReport
    @Environment(\.dismiss) private var dismiss
    @State private var tracked: TrackedTask?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(report.entries) { entry in
                        switch entry.state {
                        case .started(let task):
                            Button { tracked = task } label: {
                                line(entry.node, String(localized: "已启动，点按看进度"), icon: "checkmark.circle.fill", color: .green)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("backup-run-\(entry.node)")
                        case .nothingToDo:
                            line(entry.node, String(localized: "没有要备份的客户机"), icon: "minus.circle", color: .secondary)
                        case .failed(let text):
                            line(entry.node, text, icon: "xmark.octagon.fill", color: .red)
                        }
                    }
                } footer: {
                    Text("备份在服务器上运行，关掉这里不影响。")
                }
            }
            .navigationTitle("运行备份作业")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("backup-run-done")
                }
            }
            .sheet(item: $tracked) { task in
                TaskMonitorSheet(connection: connection, task: task)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func line(_ node: String, _ text: String, icon: String, color: Color) -> some View {
        HStack(spacing: 12) {
            RowIcon(systemName: icon, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: node)
                Text(verbatim: text).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// 「没有备份作业的客户机」: guests no job covers.
struct UncoveredGuestsView: View {
    let connection: ServerConnection
    @State private var guests: [UncoveredGuest] = []
    @State private var loaded = false
    @State private var error: ActionError?
    @State private var query = ""

    private var shown: [UncoveredGuest] {
        guard !query.isEmpty else { return guests }
        return guests.filter { "\($0.vmid) \($0.name ?? "")".localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if let error {
                Section {
                    if error.isForbidden {
                        NoPermissionLabel(text: "无权限查看（需要 / 上的 Sys.Audit）")
                    } else {
                        ErrorBanner(message: error.message) { Task { await load() } }
                    }
                }
            }
            Section {
                if !loaded {
                    HStack { Spacer(); ProgressView(); Spacer() }
                } else if guests.isEmpty && error == nil {
                    Text("所有客户机都有备份作业").foregroundStyle(.secondary)
                }
                ForEach(shown) { guest in
                    if let ref = connection.resources.first(where: { $0.vmid == guest.vmid })?.guestRef {
                        NavigationLink(value: Route.guest(ref)) { line(guest) }
                            .accessibilityIdentifier("uncovered-\(guest.vmid)")
                    } else {
                        line(guest)
                    }
                }
            } footer: {
                Text("没有被任何备份作业包括的客户机。只被停用的作业包括的不会列在这里。")
            }
        }
        .navigationTitle("没有备份作业的客户机")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: Text("名称或 VMID"))
        .refreshable { await load() }
        .task { await load() }
    }

    private func line(_ guest: UncoveredGuest) -> some View {
        GuestLine(vmid: guest.vmid, name: guest.name, type: guest.type, detail: nil)
    }

    private func load() async {
        if connection.resources.isEmpty { await connection.refreshResources() }
        let result = await connection.run(.sysAudit, on: "/") { client in try await client.uncoveredGuests() }
        switch result {
        case .success(let list):
            guests = list
            error = nil
            loaded = true
        case .failure(let failure):
            if case .failed(let text) = failure, text == ErrorText.message(for: PVEError.cancelled) { return }
            error = failure
            loaded = true
        }
    }
}

/// Type icon, name and VMID of a guest.
struct GuestLine: View {
    let vmid: Int
    let name: String?
    let type: GuestType?
    let detail: String?

    var body: some View {
        HStack(spacing: 12) {
            RowIcon(systemName: type == .qemu ? "desktopcomputer" : type == .lxc ? "shippingbox" : "questionmark.square.dashed")
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name ?? String(vmid)).lineLimit(1)
                Text(verbatim: [String(vmid), type.map(Names.guestType) ?? String(localized: "不存在的客户机"), detail].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(2)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
