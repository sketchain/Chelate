import PVEKit
import SwiftUI

/// 「备份详情」 (`dc/BackupJobDetail.js`): settings of a job, the guests and disks it covers, and
/// its actions.
struct BackupJobDetailView: View {
    let connection: ServerConnection
    let id: String
    @Environment(\.dismiss) private var dismiss
    @State private var model: BackupJobsModel
    @State private var guests: [BackupJobGuest]?
    @State private var guestsError: ActionError?
    @State private var expanded: Set<Int> = []
    @State private var editor: BackupJobEditorTarget?

    init(connection: ServerConnection, id: String) {
        self.connection = connection
        self.id = id
        _model = State(initialValue: BackupJobsModel(connection: connection))
    }

    var body: some View {
        List {
            if let error = model.error {
                Section {
                    if error.isForbidden {
                        NoPermissionLabel(text: "无权限查看备份作业（需要 / 上的 Sys.Audit）")
                    } else {
                        ErrorBanner(message: error.message) { Task { await load() } }
                    }
                }
            }
            if let job = model.job(id) {
                content(job)
            } else if !model.loaded {
                HStack { Spacer(); ProgressView(); Spacer() }
            } else if model.error == nil {
                Text("这个备份作业已经不存在。").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(model.job(id).map(BackupJobText.name) ?? id)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("编辑") { editor = .edit(id) }
                    .disabled(model.job(id).map { !model.updateMissing($0).isEmpty } ?? true)
                    .accessibilityIdentifier("backup-job-edit")
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(item: $editor) { target in
            BackupJobEditor(connection: connection, target: target) { Task { await load() } }
        }
        .modifier(BackupJobPrompts(model: model) { dismiss() })
    }

    @ViewBuilder
    private func content(_ job: BackupJob) -> some View {
        let updateMissing = model.updateMissing(job)
        let runMissing = model.runMissing(job)
        let busy = model.busy.contains(job.id)
        Section {
            Toggle("启用", isOn: Binding(
                get: { job.isEnabled },
                set: { value in Task { await model.setEnabled(job, value) } }
            ))
            .disabled(!updateMissing.isEmpty || busy)
            .accessibilityIdentifier("backup-job-enabled")
            InfoRow(title: "计划", value: job.schedule ?? "–")
            InfoRow(title: "下次运行", value: job.isEnabled ? BackupJobText.nextRun(job) : String(localized: "已停用"))
        } footer: {
            MissingPermissionLabel(action: "修改", missing: updateMissing)
        }
        Section {
            Button { model.runTarget = job } label: {
                HStack {
                    Label("现在运行", systemImage: "play")
                        .foregroundStyle(runMissing.isEmpty && !busy ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    Spacer()
                    if busy { ProgressView() }
                }
            }
            .disabled(!runMissing.isEmpty || busy)
            .accessibilityIdentifier("backup-job-run")
        } footer: {
            if !runMissing.isEmpty { NoPermissionLabel(text: "无法运行：\(BackupJobText.missing(runMissing))") }
        }
        Section("常规") {
            InfoRow(title: "节点", value: job.node ?? String(localized: "所有"))
            InfoRow(title: "存储", value: job.storage ?? "–")
            InfoRow(title: "选择模式", value: BackupJobText.mode(BackupJobDraft(job).selectionMode))
            if let pool = job.pool { InfoRow(title: "资源池", value: pool) }
            InfoRow(title: "备份模式", value: job.mode.title)
            InfoRow(title: "压缩", value: BackupJobText.compression(job.string("compress") ?? ""))
            InfoRow(title: "作业 ID", value: job.id, raw: job.id)
            if let comment = job.comment { InfoRow(title: "备注", value: comment, raw: comment) }
        }
        coverage
        notification(job)
        retention(job)
        advanced(job)
        Section {
            Button("删除备份作业", role: .destructive) { model.deleteTarget = job }
                .disabled(!model.addMissing.isEmpty || busy)
                .accessibilityIdentifier("backup-job-delete")
        }
    }

    // MARK: Sections

    private var coverage: some View {
        Section {
            if let guestsError {
                ErrorBanner(message: guestsError.message) { Task { await loadGuests() } }
            } else if let guests {
                if guests.isEmpty {
                    Text("现在没有客户机会被备份").foregroundStyle(.secondary)
                }
                ForEach(guests) { guest in
                    if guest.volumes.isEmpty {
                        GuestLine(vmid: guest.vmid, name: guest.name, type: guest.type, detail: guest.type == nil ? nil : String(localized: "没有磁盘"))
                    } else {
                        DisclosureGroup(isExpanded: Binding(
                            get: { expanded.contains(guest.vmid) },
                            set: { if $0 { expanded.insert(guest.vmid) } else { expanded.remove(guest.vmid) } }
                        )) {
                            ForEach(guest.volumes) { VolumeRow(volume: $0) }
                        } label: {
                            GuestLine(vmid: guest.vmid, name: guest.name, type: guest.type, detail: Self.summary(guest))
                        }
                        .accessibilityIdentifier("backup-guest-\(guest.vmid)")
                    }
                }
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }
            }
        } header: {
            Text(guests.map { String(localized: "会备份的客户机（\($0.count)）") } ?? String(localized: "会备份的客户机"))
        } footer: {
            Text("点开看每块磁盘是否会备份。只列出你有 VM.Audit 权限的客户机。")
        }
    }

    static func summary(_ guest: BackupJobGuest) -> String {
        let included = guest.volumes.filter(\.included).count
        return included == guest.volumes.count
            ? String(localized: "\(included) 块磁盘")
            : String(localized: "\(included)/\(guest.volumes.count) 块磁盘会备份")
    }

    private func notification(_ job: BackupJob) -> some View {
        let draft = BackupJobDraft(job)
        return Section("通知") {
            switch draft.notificationMode {
            case .notificationSystem:
                InfoRow(title: "方式", value: String(localized: "全局通知设置"))
            case .none:
                InfoRow(title: "方式", value: String(localized: "不通知"))
            case .legacySendmail:
                InfoRow(title: "方式", value: String(localized: "sendmail（旧版）"))
                InfoRow(title: "时间", value: draft.mailNotification == "failure" ? String(localized: "仅在失败时") : String(localized: "总是"))
                InfoRow(title: "收件人", value: draft.mailto.isEmpty ? String(localized: "未配置") : draft.mailto, raw: draft.mailto.isEmpty ? nil : draft.mailto)
            }
        }
    }

    private func retention(_ job: BackupJob) -> some View {
        Section("保留") {
            if let retention = job.retention, retention.keepAll || !retention.keeps.isEmpty {
                if retention.keepAll {
                    Text("保留所有备份")
                } else {
                    ForEach(retention.keeps, id: \.name) { keep in
                        InfoRow(title: LocalizedStringKey(BackupNowView.keepTitle(keep.name)), value: String(keep.value))
                    }
                }
            } else {
                Text("按存储的配置").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func advanced(_ job: BackupJob) -> some View {
        let draft = BackupJobDraft(job)
        let rows = Self.advancedRows(draft)
        if !rows.isEmpty || !draft.notes.isEmpty {
            Section("备注模板与高级") {
                if !draft.notes.isEmpty { InfoRow(title: "备注模板", value: draft.notes, raw: draft.notes) }
                ForEach(rows, id: \.0) { row in
                    InfoRow(title: LocalizedStringKey(row.0), value: row.1)
                }
            }
        }
        let others = job.otherOptions
        if !others.isEmpty {
            Section {
                ForEach(others, id: \.key) { option in
                    InfoRow(title: LocalizedStringKey(option.key), value: option.value, raw: option.value)
                }
            } header: {
                Text("其他参数")
            } footer: {
                Text("在命令行或接口里设置的参数，这里只能看，编辑作业时会原样保留。")
            }
        }
    }

    private static func advancedRows(_ draft: BackupJobDraft) -> [(String, String)] {
        var rows: [(String, String)] = []
        if !draft.bandwidth.isEmpty {
            rows.append((String(localized: "带宽限制"), draft.bandwidthKiB == 0 ? String(localized: "不限") : "\(draft.bandwidth) MiB/s"))
        }
        if let threads = draft.zstdThreads { rows.append((String(localized: "Zstd 线程"), threads == 0 ? String(localized: "一半核心") : String(threads))) }
        if let workers = draft.maxWorkers { rows.append((String(localized: "IO 工作线程"), String(workers))) }
        if draft.fleecing { rows.append(("Fleecing", draft.fleecingStorage)) }
        if draft.repeatMissed { rows.append((String(localized: "补跑错过的作业"), String(localized: "是"))) }
        if !draft.changeDetection.isEmpty { rows.append((String(localized: "PBS 变更检测模式"), draft.changeDetection.capitalized)) }
        return rows
    }

    // MARK: Loading

    private func load() async {
        await model.load()
        guard let job = model.job(id) else { return }
        await model.loadGuestPermissions(job)
        await loadGuests()
    }

    private func loadGuests() async {
        let result = await connection.run(.sysAudit, on: "/") { client in try await client.backupJobGuests(id) }
        switch result {
        case .success(let list):
            guests = list
            guestsError = nil
        case .failure(let failure):
            if case .failed(let text) = failure, text == ErrorText.message(for: PVEError.cancelled) { return }
            guestsError = failure
        }
    }
}

/// One disk of a guest: config key, volume, and whether (and why) it is backed up.
private struct VolumeRow: View {
    let volume: BackupJobGuest.Volume

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: volume.included ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(volume.included ? .green : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: volume.key)
                Text(verbatim: volume.name)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                if !volume.included {
                    Text(verbatim: String(localized: "不备份：\(volume.reason.map(BackupJobText.reason) ?? "–")"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(volume.included ? "会备份" : "不备份"))
    }
}
