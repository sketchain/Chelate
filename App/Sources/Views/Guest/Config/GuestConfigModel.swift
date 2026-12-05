import PVEKit
import SwiftUI

/// Pending config of one guest, shared by the 「选项」 and 「硬件」 pages: loads it, applies
/// patches (with the digest the server checks), removes devices and reverts pending changes.
@MainActor
@Observable
final class GuestConfigModel {
    let connection: ServerConnection
    let guest: GuestRef
    var state: GuestConfigState?
    var error: ActionError?
    /// A change the server runs as a task (disk allocation, move, removal of a running disk).
    var tracked: TrackedTask?
    /// A task started from an editor sheet: shown once that sheet is gone (two sheets can't be
    /// presented at once).
    var queued: TrackedTask?
    /// Failure of an inline change (toggle, revert, removal) shown in an alert.
    var message: String?

    init(connection: ServerConnection, guest: GuestRef) {
        self.connection = connection
        self.guest = guest
    }

    var isRunning: Bool { connection.resource(for: guest)?.isRunning ?? false }
    var isRoot: Bool { connection.client.auth.authID == "root@pam" && !connection.usesAPIToken }

    func missing(_ privileges: Privilege...) -> [PermissionNeed] {
        connection.missing(privileges.map { PermissionNeed($0, on: guest.aclPath) })
    }

    func can(_ privilege: Privilege) -> Bool { missing(privilege).isEmpty }

    func load() async {
        let result = await connection.run(.vmAudit, on: guest.aclPath) { client in
            try await client.pendingConfig(self.guest)
        }
        switch result {
        case .success(let pending):
            state = GuestConfigState(type: guest.type, pending: pending)
            error = nil
        case .failure(let failure):
            error = failure
        }
    }

    /// A patch carrying the loaded digest.
    func patch() -> ConfigPatch { state?.patch() ?? ConfigPatch() }

    /// Applies a patch. With `asTask` (VM disks and CD drives) the update runs as a task like the
    /// WebUI (`background_delay=5`); a returned UPID is followed in a sheet. Returns an error
    /// message, or nil on success.
    @discardableResult
    func apply(_ patch: ConfigPatch, privilege: Privilege, asTask: Bool = false, taskTitle: String? = nil) async -> String? {
        let guest = self.guest
        let result = await connection.run(privilege, on: guest.aclPath) { client in
            if asTask { return try await client.updateDiskConfig(guest, patch) }
            return try await client.updateConfig(guest, patch)
        }
        switch result {
        case .success(let upid):
            if let upid {
                queued = TrackedTask(upid: upid, title: taskTitle ?? String(localized: "更新配置"))
            }
            await load()
            return nil
        case .failure(let failure):
            return failure.message
        }
    }

    /// Moves a queued task into the task sheet.
    func showQueued() {
        guard let queued else { return }
        tracked = queued
        self.queued = nil
    }

    /// Applies an inline change; a failure goes to the alert and the page reloads.
    func applyInline(_ patch: ConfigPatch, privilege: Privilege) async {
        if let failure = await apply(patch, privilege: privilege) {
            message = failure
            await load()
        }
    }

    /// Detaches or deletes a device. Unused disks and disks of a running VM go through a task.
    func remove(_ device: VMDevice, privilege: Privilege) async {
        let asTask = device.kind == .unused || (isRunning && [.hardDisk, .cdrom, .cloudinit].contains(device.kind))
        let guest = self.guest
        let result = await connection.run(privilege, on: guest.aclPath) { client in
            try await client.removeDevice(guest, key: device.key, asTask: asTask)
        }
        switch result {
        case .success(let upid):
            if let upid { tracked = TrackedTask(upid: upid, title: String(localized: "移除 \(device.key)")) }
            await load()
        case .failure(let failure):
            message = failure.message
        }
    }

    /// Reverts the pending change of `keys`.
    func revert(_ keys: [String], privilege: Privilege) async {
        var patch = patch()
        for key in keys { patch.revert(key) }
        await applyInline(patch, privilege: privilege)
    }
}

/// Sheet with a form, 取消 and 保存; `save` returns an error message or nil (then it closes).
struct ConfigEditSheet<Content: View>: View {
    let title: LocalizedStringKey
    var canSave = true
    var saveTitle: LocalizedStringKey = "保存"
    var footer: LocalizedStringKey?
    let save: () async -> String?
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                content()
                if let error {
                    Section { ErrorBanner(message: error) }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("edit-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button(saveTitle) {
                            Task {
                                saving = true
                                error = await save()
                                saving = false
                                if error == nil { dismiss() }
                            }
                        }
                        .disabled(!canSave)
                        .accessibilityIdentifier("edit-save")
                    }
                }
            }
        }
    }
}

/// A row of the options and hardware pages: title, pending badge, value (secondary, wrapping
/// to two lines), optional chevron when it opens an editor.
struct ConfigRow: View {
    let title: Text
    let value: String
    var pending = false
    var deleted = false
    var editable = true
    var icon: String?

    init(title: LocalizedStringKey, value: String, pending: Bool = false, deleted: Bool = false, editable: Bool = true, icon: String? = nil) {
        self.init(text: Text(title), value: value, pending: pending, deleted: deleted, editable: editable, icon: icon)
    }

    init(verbatim title: String, value: String, pending: Bool = false, deleted: Bool = false, editable: Bool = true, icon: String? = nil) {
        self.init(text: Text(verbatim: title), value: value, pending: pending, deleted: deleted, editable: editable, icon: icon)
    }

    init(text: Text, value: String, pending: Bool, deleted: Bool, editable: Bool, icon: String?) {
        self.title = text
        self.value = value
        self.pending = pending
        self.deleted = deleted
        self.editable = editable
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: 12) {
            if let icon { RowIcon(systemName: icon) }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    title
                        .strikethrough(deleted)
                    if pending { PendingBadge() }
                }
                Text(verbatim: value)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .strikethrough(deleted)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 4)
            if editable {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
