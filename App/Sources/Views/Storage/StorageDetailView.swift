import PVEKit
import SwiftUI

/// Storage overview: usage, upload and download actions, and the content list grouped by type.
/// ISO images, templates, backups, snippets and import images can be deleted (centered alert).
struct StorageDetailView: View {
    let connection: ServerConnection
    let node: String
    let storage: String
    @Environment(\.chelateAccent) private var accent

    enum ActiveSheet: Identifiable {
        case upload
        case downloadURL
        case templates
        case restore(BackupVolume)
        case task(TrackedTask)

        var id: String {
            switch self {
            case .upload: return "upload"
            case .downloadURL: return "download"
            case .templates: return "templates"
            case .restore(let backup): return "restore-" + backup.volid
            case .task(let task): return task.id
            }
        }
    }

    @State private var status: StorageStatus?
    @State private var items: [StorageContentItem] = []
    @State private var error: ActionError?
    @State private var loaded = false
    @State private var sheet: ActiveSheet?
    @State private var deleteTarget: StorageContentItem?
    @State private var message: String?

    private var aclPath: String { "/storage/\(storage)" }

    private var resource: ClusterResource? {
        connection.resources.first { $0.kind == .storage && $0.node == node && $0.storage == storage }
    }

    /// Content types the storage accepts (status first, cluster resource as fallback).
    private var contentTypes: Set<StorageContentType> {
        if let status, !status.content.isEmpty { return status.content }
        return StorageContentType.parseList(resource?.content)
    }

    private var downloadTypes: [StorageContentType] {
        StorageContentType.downloadable.filter { contentTypes.contains($0) }
    }

    private var uploadTypes: [StorageContentType] {
        StorageUpload.uploadable.filter { contentTypes.contains($0) }
    }

    private var downloadRequirement: DownloadURLRequirement {
        DownloadURLRequirement(node: node, storage: storage)
    }

    var body: some View {
        List {
            headerSection
            if let error {
                Section {
                    if error.isForbidden {
                        NoPermissionLabel(text: "无权限查看存储内容（需要 Datastore.Audit）")
                    } else {
                        ErrorBanner(message: error.message) { Task { await load() } }
                    }
                }
            }
            if !loaded && error == nil {
                Section { HStack { Spacer(); ProgressView(); Spacer() } }
            } else if loaded && items.isEmpty && error == nil {
                ContentUnavailableView("没有内容", systemImage: "tray")
            }
            ForEach(items.groupedByContent()) { group in
                Section {
                    ForEach(group.items) { item in
                        if item.contentType == .backup {
                            Button {
                                sheet = .restore(BackupVolume(storage: storage, item: item))
                            } label: {
                                StorageContentRow(item: item)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("storage-backup")
                            .modifier(DeleteActions(item: item, delete: { deleteTarget = $0 }))
                        } else {
                            StorageContentRow(item: item)
                                .accessibilityIdentifier("storage-item")
                                .modifier(DeleteActions(item: item, delete: { deleteTarget = $0 }))
                        }
                    }
                } header: {
                    Text(verbatim: Names.storageContent(group.content))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                }
            }
        }
        .navigationTitle(storage)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task {
            for path in downloadRequirement.paths {
                await connection.loadPermissions(path: path)
            }
            await load()
        }
        .alert(
            "删除内容",
            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
            presenting: deleteTarget
        ) { item in
            Button("取消", role: .cancel) {}
            Button("删除“\(item.fileName)”", role: .destructive) { Task { await delete(item) } }
        } message: { item in
            Text("“\(item.fileName)”将从存储 \(storage) 中永久删除，无法恢复。")
        }
        .alert("操作未完成", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") {}
        } message: {
            Text(message ?? "")
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .upload:
                StorageUploadView(connection: connection, node: node, storage: storage, contentTypes: uploadTypes) { task in
                    self.sheet = .task(task)
                }
            case .downloadURL:
                DownloadURLView(connection: connection, node: node, storage: storage, contentTypes: downloadTypes) { task in
                    self.sheet = .task(task)
                }
            case .templates:
                ApplianceTemplatesView(
                    connection: connection,
                    node: node,
                    storage: storage,
                    downloaded: Set(items.filter { $0.contentType == .vztmpl }.map(\.fileName))
                ) { task in
                    self.sheet = .task(task)
                }
            case .restore(let backup):
                let source = backup.vmid.flatMap { vmid in connection.resources.first { $0.vmid == vmid && $0.node == node } }
                RestoreView(
                    connection: connection,
                    node: node,
                    backup: backup,
                    sourceGuest: source?.guestRef,
                    sourceName: source?.name,
                    sourceIsStopped: source.map { $0.status != "running" } ?? true
                ) { task in
                    self.sheet = .task(task)
                }
            case .task(let task):
                TaskMonitorSheet(connection: connection, task: task) {
                    Task { await load() }
                }
            }
        }
    }

    /// One card: name and type, used / total and percentage, progress bar, download buttons
    /// and, when a download is not permitted, exactly which privilege is missing.
    @ViewBuilder
    private var headerSection: some View {
        let used = status?.used ?? resource?.disk
        let total = status?.total ?? resource?.maxdisk
        let fraction = status?.fraction ?? resource?.diskFraction
        let canTemplates = connection.allows(.datastoreAllocateTemplate, on: aclPath)
        let urlMissing = connection.missing(for: downloadRequirement)
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Text(verbatim: storage)
                        .font(.headline)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    if let type = status?.type ?? resource?.plugintype {
                        Text(verbatim: (status?.shared ?? resource?.shared ?? false) ? "\(type) · \(String(localized: "共享"))" : type)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                HStack(spacing: 12) {
                    Text(verbatim: Format.usage(used, total))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(verbatim: Format.percent(fraction))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                ProgressView(value: min(max(fraction ?? 0, 0), 1))
                    .tint(tint(fraction))
                if !downloadTypes.isEmpty {
                    HStack(spacing: 12) {
                        if !uploadTypes.isEmpty {
                            Button {
                                sheet = .upload
                            } label: {
                                Label("上传", systemImage: "arrow.up.circle")
                                    .frame(maxWidth: .infinity)
                            }
                            .disabled(!canTemplates)
                            .accessibilityIdentifier("storage-upload")
                        }
                        Button {
                            sheet = .downloadURL
                        } label: {
                            Label("从 URL 下载", systemImage: "arrow.down.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(!urlMissing.isEmpty)
                        .accessibilityIdentifier("storage-download-url")
                    }
                    .buttonStyle(.bordered)
                    .labelStyle(.titleAndIcon)
                    .padding(.top, 4)
                    if contentTypes.contains(.vztmpl) {
                        Button {
                            sheet = .templates
                        } label: {
                            Label("官方模板", systemImage: "shippingbox")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .labelStyle(.titleAndIcon)
                        .disabled(!canTemplates)
                        .accessibilityIdentifier("storage-templates")
                    }
                    if !urlMissing.isEmpty {
                        NoPermissionLabel(text: "无法从 URL 下载：\(Self.describe(urlMissing))")
                            .accessibilityIdentifier("storage-download-url-permission")
                    }
                    if !canTemplates && urlMissing.isEmpty {
                        NoPermissionLabel(text: "无法上传或下载官方模板：缺少 \(aclPath) 上的 Datastore.AllocateTemplate")
                    }
                }
            }
            .padding(.vertical, 6)
            .listRowSeparator(.hidden)
        }
    }

    /// 「缺少 /storage/local 上的 Datastore.AllocateTemplate；缺少 / 上的 Sys.Modify（或 /nodes/pve 上的 Sys.AccessNetwork）」
    static func describe(_ missing: [DownloadURLRequirement.Missing]) -> String {
        missing.map { item -> String in
            switch item {
            case .privilege(let privilege, let path):
                return String(localized: "缺少 \(path) 上的 \(privilege.rawValue)")
            case .networkAccess(let rootMissing, let rootPath, let nodePath):
                let names = rootMissing.map(\.rawValue).joined(separator: " + ")
                return String(localized: "缺少 \(rootPath) 上的 \(names)（或 \(nodePath) 上的 Sys.AccessNetwork）")
            }
        }
        .joined(separator: String(localized: "；"))
    }

    private func tint(_ fraction: Double?) -> Color {
        guard let fraction else { return .gray }
        if fraction > 0.9 { return .red }
        if fraction > 0.75 { return .orange }
        return accent
    }

    private func delete(_ item: StorageContentItem) async {
        let options = item.deleteRequirements
        await connection.loadPermissions(paths: options.flatMap { $0.map(\.path) })
        let missing = options.map { connection.missing($0) }
        guard missing.contains(where: \.isEmpty) else {
            message = String(localized: "无法删除：\(ServerConnection.describe(missing[0]))")
            return
        }
        let result = await connection.run(.datastoreAllocate, on: aclPath) { client in
            try await client.deleteContent(node: node, storage: storage, volid: item.volid)
        }
        switch result {
        case .success(let upid):
            if let upid {
                sheet = .task(TrackedTask(upid: upid, title: String(localized: "删除 \(item.fileName)")))
            }
            await load()
        case .failure(let failure):
            message = failure.message
        }
    }

    private func load() async {
        let statusValue = await connection.run(.datastoreAudit, on: aclPath) { client in
            try await client.storageStatus(node: node, storage: storage)
        }
        let contentValue = await connection.run(.datastoreAudit, on: aclPath) { client in
            try await client.storageContent(node: node, storage: storage)
        }
        if case .success(let value) = statusValue { status = value }
        switch contentValue {
        case .success(let value):
            items = value
            error = nil
        case .failure(let failure):
            if case .failed(let message) = failure, message == ErrorText.message(for: PVEError.cancelled) { return }
            error = failure
        }
        loaded = true
    }
}

/// 「删除」 by swipe or long press, on the entries this page removes (never protected ones).
private struct DeleteActions: ViewModifier {
    let item: StorageContentItem
    let delete: (StorageContentItem) -> Void

    func body(content: Content) -> some View {
        if item.isDeletableHere {
            content
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button("删除", systemImage: "trash", role: .destructive) { delete(item) }
                }
                .contextMenu {
                    Button("删除", systemImage: "trash", role: .destructive) { delete(item) }
                }
        } else {
            content
        }
    }
}

/// Two-line content row: fixed icon, file name (middle truncation), "size · date".
struct StorageContentRow: View {
    let item: StorageContentItem

    var body: some View {
        HStack(spacing: 12) {
            RowIcon(systemName: Names.storageContentIcon(item.content))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.fileName)
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 0)
            if item.isProtected {
                Image(systemName: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("受保护"))
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts = [Format.bytes(item.size)]
        if let date = item.ctime {
            parts.append(Format.shortDate(date))
        } else if let vmid = item.vmid {
            parts.append("VMID \(vmid)")
        }
        return parts.joined(separator: " · ")
    }
}
