import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Datacenter 「备份」 jobs (`dc/Backup.js`, `/cluster/backup`), see docs/backup-jobs-fields.md.

/// One backup job as the server returned it. Every key is kept, so 「现在运行」 can send options
/// the editor does not know.
public struct BackupJob: Decodable, Sendable, Hashable, Identifiable {
    public var id: String
    public var raw: [String: JSONValue]

    public init(id: String, raw: [String: JSONValue]) {
        self.id = id
        self.raw = raw
    }

    public init(from decoder: any Decoder) throws {
        raw = try [String: JSONValue](from: decoder)
        id = raw["id"]?.displayString ?? ""
    }

    /// Scalar value of a key; nil when missing or empty.
    public func string(_ key: String) -> String? {
        guard let value = raw[key]?.displayString, !value.isEmpty else { return nil }
        return value
    }

    func bool(_ key: String) -> Bool? {
        switch string(key)?.lowercased() {
        case "1", "on", "yes", "true": return true
        case "0", "off", "no", "false": return false
        default: return nil
        }
    }

    /// `prune-backups`, `performance`, `fleecing`: objects in answers, property strings on write.
    public func properties(_ key: String) -> PropertyList {
        switch raw[key] {
        case .object(let object)?:
            return PropertyList(pairs: object.keys.sorted().map { ($0, object[$0]!.displayString) }.filter { !$0.1.isEmpty })
        case .string(let value)?:
            return PropertyList(value)
        default:
            return PropertyList()
        }
    }

    /// Enabled unless switched off.
    public var isEnabled: Bool { bool("enabled") ?? true }
    public var node: String? { string("node") }
    public var storage: String? { string("storage") }
    public var schedule: String? { string("schedule") }
    public var comment: String? { string("comment") }
    public var pool: String? { string("pool") }
    public var mode: BackupMode { string("mode").flatMap(BackupMode.init(rawValue:)) ?? .snapshot }
    public var nextRun: Date? {
        raw["next-run"]?.doubleValue.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
    }

    public enum Selection: Sendable, Hashable {
        case include([Int])
        case all
        case exclude([Int])
        case pool(String)
    }

    /// Which guests the job covers, decided in the WebUI's order.
    public var selection: Selection {
        let excluded = Self.vmids(string("exclude"))
        if !excluded.isEmpty { return .exclude(excluded) }
        if bool("all") == true { return .all }
        if let pool { return .pool(pool) }
        return .include(Self.vmids(string("vmid")))
    }

    /// PVE lists are separated by commas, semicolons, spaces or NUL.
    static func vmids(_ list: String?) -> [Int] {
        (list ?? "").split { $0 == "," || $0 == ";" || $0 == "\0" || $0.isWhitespace }.compactMap { Int($0) }
    }

    /// Retention of the job; nil falls back to the storage's.
    public var retention: BackupRetention? { BackupRetention(properties("prune-backups").string) }

    /// Keys shown by the app; anything else is listed as is on the detail page.
    static let knownKeys: Set<String> = [
        "id", "type", "enabled", "node", "storage", "schedule", "next-run", "comment", "vmid", "all", "exclude", "pool",
        "compress", "mode", "notification-mode", "mailto", "mailnotification", "prune-backups", "notes-template",
        "bwlimit", "zstd", "performance", "fleecing", "repeat-missed", "pbs-change-detection-mode",
        // Always written by the old `vzdump.cron` format.
        "quiet",
    ]

    /// Options set outside the WebUI (`script`, `exclude-path`, `ionice`, …).
    public var otherOptions: [(key: String, value: String)] {
        raw.keys.filter { !Self.knownKeys.contains($0) }.sorted()
            .map { ($0, raw[$0]!.displayString) }
            .filter { !$0.1.isEmpty }
    }

    // MARK: Run now

    /// Scheduling properties 「现在运行」 leaves out.
    static let scheduleKeys: Set<String> = [
        "enabled", "starttime", "dow", "id", "schedule", "type", "node", "comment", "next-run", "repeat-missed",
    ]

    /// Parameters of `POST /nodes/{node}/vzdump` for this job.
    public var runParameters: [(String, String)] {
        var result: [(String, String)] = [("all", bool("all") == true ? "1" : "0")]
        for key in raw.keys.sorted() where key != "all" && !Self.scheduleKeys.contains(key) {
            switch raw[key]! {
            case .array(let values):
                result += values.map { (key, $0.displayString) }
            case .object:
                let value = properties(key).string
                if !value.isEmpty { result.append((key, value)) }
            case let value:
                let text = value.displayString
                if !text.isEmpty { result.append((key, text)) }
            }
        }
        return result
    }

    public enum RunTargets: Sendable, Hashable {
        /// Nodes to start on, and nodes skipped because they are offline.
        case nodes([String], offline: [String])
        /// The job is bound to a node that is not online.
        case nodeOffline(String)
    }

    /// The nodes 「现在运行」 starts on: the job's node, or every online node.
    public func runTargets(online: [String], offline: [String]) -> RunTargets {
        if let node {
            return online.contains(node) ? .nodes([node], offline: []) : .nodeOffline(node)
        }
        return .nodes(online, offline: offline)
    }

    /// Privileges 「现在运行」 needs. VM.Backup is only required for listed guests: with `all`
    /// the server skips guests the user may not back up.
    public var runNeeds: [PermissionNeed] {
        var needs: [PermissionNeed] = []
        if case .include(let vmids) = selection {
            needs += vmids.map { PermissionNeed(.vmBackup, on: PermissionNeed.vm($0)) }
        }
        if let storage {
            needs.append(PermissionNeed(.datastoreAllocateSpace, on: PermissionNeed.storage(storage)))
            if !properties("prune-backups").isEmpty {
                needs.append(PermissionNeed(.datastoreAllocate, on: PermissionNeed.storage(storage)))
            }
        }
        if ["bwlimit", "ionice", "performance"].contains(where: { raw[$0] != nil && raw[$0] != .null }) {
            needs.append(PermissionNeed(.sysModify, on: "/"))
        }
        if let storage = properties("fleecing")["storage"] {
            needs.append(PermissionNeed(.datastoreAllocateSpace, on: PermissionNeed.storage(storage)))
        }
        return needs
    }

    /// Privileges any change of this job needs.
    public var updateNeeds: [PermissionNeed] {
        var needs = [PermissionNeed(.sysModify, on: "/")]
        if let storage { needs.append(PermissionNeed(.datastoreAllocate, on: PermissionNeed.storage(storage))) }
        return needs
    }
}

/// The form of 「新增 / 编辑: 备份作业」 (`PVE.dc.BackupEdit`).
///
/// A draft built from a job and compared with the edited one gives the change to send, so a job
/// saved without edits sends nothing and options the form does not show stay as they are.
public struct BackupJobDraft: Sendable, Hashable {
    public enum SelectionMode: String, Sendable, Hashable, CaseIterable, Identifiable {
        case include, all, exclude, pool
        public var id: String { rawValue }
        /// Guests are picked from the list.
        public var picksGuests: Bool { self == .include || self == .exclude }
    }

    /// New jobs only; empty lets the app generate one.
    public var id = ""
    /// Empty: all nodes.
    public var node = ""
    public var storage = ""
    public var schedule = ""
    public var enabled = true
    public var comment = ""
    public var selectionMode: SelectionMode = .include
    /// Guests to include or exclude.
    public var vmids: Set<Int> = []
    public var pool = ""
    /// `0`, `lzo`, `gzip`, `zstd`; empty when the job does not set it.
    public var compress = "zstd"
    /// `snapshot`, `suspend`, `stop`; empty when the job does not set it.
    public var mode = "snapshot"

    public var notificationMode: BackupNotificationMode = .notificationSystem
    public var mailto = ""
    /// `always` or `failure`.
    public var mailNotification = "always"

    public var keepAll = false
    /// `keep-last` … `keep-yearly`.
    public var keeps: [String: Int] = [:]

    /// Unescaped.
    public var notes = NotesTemplate.defaultTemplate

    /// MiB/s as typed; empty falls back, 0 is unlimited.
    public var bandwidth = ""
    public var zstdThreads: Int?
    public var maxWorkers: Int?
    public var fleecing = false
    public var fleecingStorage = ""
    public var repeatMissed = false
    /// `data`, `metadata` (`legacy` only through the API); empty is the default.
    public var changeDetection = ""

    /// Whether `storage` is a Proxmox Backup Server: compression is fixed and not sent. Not part
    /// of the job, set by the form.
    public var storageIsPBS = false

    /// Defaults of a new job.
    public init() {}

    public init(_ job: BackupJob) {
        id = job.id
        node = job.node ?? ""
        storage = job.storage ?? ""
        schedule = job.schedule ?? ""
        enabled = job.isEnabled
        comment = job.comment ?? ""
        switch job.selection {
        case .include(let list): selectionMode = .include; vmids = Set(list)
        case .all: selectionMode = .all
        case .exclude(let list): selectionMode = .exclude; vmids = Set(list)
        case .pool(let name): selectionMode = .pool; pool = name
        }
        compress = job.string("compress") ?? ""
        mode = job.string("mode") ?? ""

        mailto = job.string("mailto") ?? ""
        mailNotification = job.string("mailnotification") ?? "always"
        switch job.string("notification-mode") ?? "auto" {
        case "notification-system": notificationMode = .notificationSystem
        case "none": notificationMode = .none
        case "auto": notificationMode = mailto.isEmpty ? .notificationSystem : .legacySendmail
        default: notificationMode = .legacySendmail
        }

        let prune = job.properties("prune-backups")
        keepAll = prune.bool("keep-all") ?? false
        for key in BackupRetention.order {
            if let value = prune.int(key), value > 0 { keeps[key] = value }
        }

        notes = NotesTemplate.unescape(job.string("notes-template") ?? "")
        bandwidth = job.string("bwlimit").flatMap { Double($0) }.map(Self.mebibytes) ?? ""
        zstdThreads = job.string("zstd").flatMap { Int($0) }
        maxWorkers = job.properties("performance").int("max-workers")
        let fleecingOptions = job.properties("fleecing")
        // `enabled` is the default key of the property string.
        fleecing = fleecingOptions.bool("enabled") ?? (fleecingOptions.head == "1")
        fleecingStorage = fleecingOptions["storage"] ?? ""
        repeatMissed = job.bool("repeat-missed") ?? false
        changeDetection = job.string("pbs-change-detection-mode") ?? ""
    }

    /// KiB/s → MiB/s without trailing zeros (`10240` → `10`, `1536` → `1.5`).
    static func mebibytes(_ kib: Double) -> String {
        let value = kib / 1024
        if value.rounded() == value { return String(Int64(value)) }
        var text = String(format: "%.4f", value)
        while text.hasSuffix("0") { text.removeLast() }
        return text
    }

    /// `bandwidth` in KiB/s, rounded down like the WebUI; nil when empty or not a number.
    public var bandwidthKiB: Int? {
        let text = bandwidth.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !text.isEmpty, let value = Double(text), value.isFinite, value >= 0, value < 1e9 else { return nil }
        return Int((value * 1024 + 1e-6).rounded(.down))
    }

    /// Zstd threads can only be set for zstd on a non-PBS storage.
    public var usesZstdThreads: Bool { !storageIsPBS && compress == "zstd" }

    private var trimmedSchedule: String { schedule.trimmingCharacters(in: .whitespaces) }
    private var trimmedComment: String { comment.trimmingCharacters(in: .whitespaces) }
    private var vmidList: String { vmids.sorted().map(String.init).joined(separator: ",") }

    private var pruneString: String {
        if keepAll { return "keep-all=1" }
        return PropertyString.build(nil, BackupRetention.order.map { key in (key, keeps[key].map(String.init)) })
    }

    // MARK: Requests

    /// `PUT /cluster/backup/{id}`: only what differs from `job`. Empty when nothing changed (the
    /// server rejects an update without options, so nothing is sent then).
    public func patch(from job: BackupJob) -> ConfigPatch {
        let old = BackupJobDraft(job)
        var patch = ConfigPatch()
        if node != old.node { patch.set("node", node) }
        if storage != old.storage { patch.set("storage", storage) }
        if trimmedSchedule != old.trimmedSchedule { patch.set("schedule", trimmedSchedule) }
        if enabled != old.enabled { patch.set("enabled", enabled ? "1" : "0") }
        if trimmedComment != old.trimmedComment { patch.set("comment", trimmedComment) }

        let sameMode = selectionMode == old.selectionMode
        switch selectionMode {
        case .include:
            if !sameMode || vmids != old.vmids { patch.set("vmid", vmidList) }
        case .all:
            if !sameMode {
                patch.set("all", "1")
                if job.raw["exclude"] != nil { patch.delete("exclude") }
            }
        case .exclude:
            if !sameMode || vmids != old.vmids {
                patch.set("all", "1")
                patch.set("exclude", vmidList)
            }
        case .pool:
            if !sameMode || pool != old.pool { patch.set("pool", pool) }
        }

        if !storageIsPBS && compress != old.compress { patch.set("compress", compress) }
        if mode != old.mode { patch.set("mode", mode) }

        if notificationMode != old.notificationMode { patch.set("notification-mode", notificationMode.rawValue) }
        if notificationMode == .legacySendmail {
            let recipients = mailto.trimmingCharacters(in: .whitespaces)
            if recipients != old.mailto {
                patch.set("mailto", recipients)
                // `auto` means sendmail only while there are recipients: say it explicitly.
                patch.set("notification-mode", notificationMode.rawValue)
            }
            if mailNotification != old.mailNotification { patch.set("mailnotification", mailNotification) }
        }

        if keepAll != old.keepAll || (!keepAll && keeps != old.keeps) { patch.set("prune-backups", pruneString) }
        if notes != old.notes { patch.set("notes-template", NotesTemplate.escape(notes)) }

        if bandwidth != old.bandwidth { patch.set("bwlimit", bandwidthKiB) }
        if usesZstdThreads && zstdThreads != old.zstdThreads { patch.set("zstd", zstdThreads) }
        if maxWorkers != old.maxWorkers {
            // Keeps `pbs-entries-max`.
            var performance = job.properties("performance")
            performance["max-workers"] = maxWorkers.map(String.init)
            patch.set("performance", performance.string)
        }
        if fleecing != old.fleecing || (fleecing && fleecingStorage != old.fleecingStorage) {
            patch.set("fleecing", fleecingString)
        }
        if repeatMissed != old.repeatMissed { patch.set("repeat-missed", repeatMissed, default: false) }
        if changeDetection != old.changeDetection { patch.set("pbs-change-detection-mode", changeDetection) }
        return patch
    }

    private var fleecingString: String {
        fleecing ? PropertyString.build(nil, [("enabled", "1"), ("storage", fleecingStorage)]) : "enabled=0"
    }

    /// `backup-` and the first 13 characters of a UUID, like the WebUI.
    public static func generatedID(_ uuid: UUID = UUID()) -> String {
        "backup-" + uuid.uuidString.lowercased().prefix(13)
    }

    /// `POST /cluster/backup`.
    public func createRequest(generatedID: String = BackupJobDraft.generatedID()) -> PVEAPI.PostClusterBackup {
        typealias Request = PVEAPI.PostClusterBackup
        var request = Request()
        let jobID = id.trimmingCharacters(in: .whitespaces)
        request.id = jobID.isEmpty ? generatedID : jobID
        if !node.isEmpty { request.node = node }
        request.storage = storage
        request.schedule = trimmedSchedule
        request.enabled = enabled
        if !trimmedComment.isEmpty { request.comment = trimmedComment }
        switch selectionMode {
        case .include: request.vmid = vmidList
        case .all: request.all = true
        case .exclude:
            request.all = true
            request.exclude = vmidList
        case .pool: request.pool = pool
        }
        if !storageIsPBS { request.compress = Request.Compress(rawValue: compress) }
        request.mode = Request.Mode(rawValue: mode)
        request.notificationMode = Request.NotificationMode(rawValue: notificationMode.rawValue)
        if notificationMode == .legacySendmail {
            let recipients = mailto.trimmingCharacters(in: .whitespaces)
            if !recipients.isEmpty { request.mailto = recipients }
            request.mailnotification = Request.Mailnotification(rawValue: mailNotification)
        }
        if !pruneString.isEmpty { request.pruneBackups = pruneString }
        if !notes.isEmpty { request.notesTemplate = NotesTemplate.escape(notes) }
        request.bwlimit = bandwidthKiB
        if usesZstdThreads { request.zstd = zstdThreads }
        if let maxWorkers { request.performance = "max-workers=\(maxWorkers)" }
        // Sent even when off: it overrides the node's vzdump.conf.
        request.fleecing = fleecingString
        if repeatMissed { request.repeatMissed = true }
        if !changeDetection.isEmpty { request.pbsChangeDetectionMode = Request.PbsChangeDetectionMode(rawValue: changeDetection) }
        return request
    }

    // MARK: Validation

    public enum Problem: Sendable, Hashable {
        case invalidID, noStorage, noSchedule, scheduleTooLong, noGuests, noPool, commentTooLong, notesTooLong
        case invalidBandwidth, invalidZstdThreads, invalidWorkers, invalidRetention, noFleecingStorage
    }

    /// Problems that block saving. For an existing job, limits are only checked on what changed.
    public func problems(original job: BackupJob? = nil) -> [Problem] {
        let old = job.map { BackupJobDraft($0) }
        var problems: [Problem] = []
        if job == nil {
            let jobID = id.trimmingCharacters(in: .whitespaces)
            if !jobID.isEmpty && (jobID.count > 50 || jobID.range(of: "^[A-Za-z][A-Za-z0-9_-]+$", options: .regularExpression) == nil) {
                problems.append(.invalidID)
            }
        }
        // Jobs written by hand can have a `dumpdir` instead of a storage.
        if storage.isEmpty && job?.string("dumpdir") == nil { problems.append(.noStorage) }
        if trimmedSchedule.isEmpty { problems.append(.noSchedule) }
        if trimmedSchedule.count > 128 { problems.append(.scheduleTooLong) }
        if selectionMode.picksGuests && vmids.isEmpty { problems.append(.noGuests) }
        if selectionMode == .pool && pool.isEmpty { problems.append(.noPool) }
        if comment != old?.comment && trimmedComment.count > 512 { problems.append(.commentTooLong) }
        if notes != old?.notes && notes.count > 512 { problems.append(.notesTooLong) }
        if !bandwidth.trimmingCharacters(in: .whitespaces).isEmpty && bandwidthKiB == nil { problems.append(.invalidBandwidth) }
        if usesZstdThreads, let zstdThreads, zstdThreads < 0 { problems.append(.invalidZstdThreads) }
        if let maxWorkers, !(1...256).contains(maxWorkers) { problems.append(.invalidWorkers) }
        if !keepAll && keeps.values.contains(where: { $0 < 1 }) { problems.append(.invalidRetention) }
        if fleecing && fleecingStorage.isEmpty { problems.append(.noFleecingStorage) }
        return problems
    }

    /// Privileges for saving this draft (`root@pam` has all of them).
    public func needs(original job: BackupJob? = nil) -> [PermissionNeed] {
        var needs = job?.updateNeeds ?? [PermissionNeed(.sysModify, on: "/")]
        if !storage.isEmpty { needs.append(PermissionNeed(.datastoreAllocate, on: PermissionNeed.storage(storage))) }
        if selectionMode == .pool && !pool.isEmpty { needs.append(PermissionNeed(.vmBackup, on: "/pool/\(pool)")) }
        if fleecing && !fleecingStorage.isEmpty {
            needs.append(PermissionNeed(.datastoreAllocateSpace, on: PermissionNeed.storage(fleecingStorage)))
        }
        return needs
    }
}

/// What a job backs up: `GET /cluster/backup/{id}/included_volumes`.
public struct BackupJobGuest: Sendable, Hashable, Identifiable {
    public struct Volume: Sendable, Hashable, Identifiable {
        public var id: String { key }
        /// Config key (`scsi0`, `rootfs`, `mp0`).
        public var key: String
        public var name: String
        public var included: Bool
        public var reason: String?
    }

    public var id: Int { vmid }
    public var vmid: Int
    public var name: String?
    /// nil for a guest that was removed but is still listed in the job.
    public var type: GuestType?
    public var volumes: [Volume]

    init?(_ item: PVEAPI.GetClusterBackupIncludedVolumes.Output.ChildrenItem) {
        guard let vmid = item.id else { return nil }
        self.vmid = vmid
        name = item.name?.isEmpty == false ? item.name : nil
        type = item.type.flatMap(GuestType.init(rawValue:))
        volumes = (item.children ?? []).map { volume in
            // `100:scsi0` → `scsi0`.
            let id = volume.id ?? ""
            let key = id.split(separator: ":", maxSplits: 1).last.map(String.init) ?? id
            return Volume(key: key, name: volume.name ?? "", included: volume.included ?? false, reason: volume.reason)
        }
        .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
    }
}

/// A guest no job covers: `GET /cluster/backup-info/not-backed-up`.
public struct UncoveredGuest: Sendable, Hashable, Identifiable {
    public var id: Int { vmid }
    public var vmid: Int
    public var name: String?
    public var type: GuestType?

    init?(_ item: PVEAPI.GetClusterBackupInfoNotBackedUp.Item) {
        guard let vmid = item.vmid else { return nil }
        self.vmid = vmid
        name = item.name
        type = item.type.flatMap(GuestType.init(rawValue:))
    }
}

/// A storage of the cluster configuration (`GET /storage`) as the job form needs it.
public struct BackupTargetStorage: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { storage }
    public var storage: String
    public var type: String
    public var content: Set<String>
    /// nil: every node.
    public var nodes: Set<String>?
    public var disabled: Bool

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        func list(_ key: String) -> Set<String> {
            Set((c.flexibleString(AnyCodingKey(key)) ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        }
        storage = c.flexibleString(AnyCodingKey("storage")) ?? ""
        type = c.flexibleString(AnyCodingKey("type")) ?? ""
        content = list("content")
        let nodes = list("nodes")
        self.nodes = nodes.isEmpty ? nil : nodes
        disabled = c.flexibleBool(AnyCodingKey("disable")) ?? false
    }

    public var isPBS: Bool { type == "pbs" }

    /// Enabled, holds backups and exists on `node` (empty: any node).
    public func holdsBackups(on node: String) -> Bool {
        !disabled && content.contains("backup") && (node.isEmpty || nodes?.contains(node) != false)
    }

    /// Usable for fleecing images. `vm-vol` is the newer, VM only variant of `images`.
    public var holdsImages: Bool { !disabled && (content.contains("images") || content.contains("vm-vol")) }
}

/// `PUT /cluster/backup/{id}` with a patch of raw keys.
struct BackupJobUpdate: PVEAPIRequest {
    typealias Response = EmptyResponse
    static let method: HTTPMethod = .put
    static let pathTemplate = "/cluster/backup/{id}"
    static let schemaName = "update_job"

    var id: String
    var patch: ConfigPatch

    var path: String { PathBuilder.path("cluster", "backup", id) }
    var parameters: [(String, String)] { patch.parameters }
}

/// `POST /nodes/{node}/vzdump` with the raw options of a job.
struct BackupJobRun: PVEAPIRequest {
    typealias Response = String?
    static let method: HTTPMethod = .post
    static let pathTemplate = "/nodes/{node}/vzdump"
    static let schemaName = "vzdump"

    var node: String
    var parameters: [(String, String)]

    var path: String { PathBuilder.path("nodes", node, "vzdump") }
}

extension PVEClient {
    /// Jobs in the server's order, with their next run.
    public func backupJobs() async throws -> [BackupJob] {
        try await send(PVEAPI.GetClusterBackup(), as: [BackupJob].self)
    }

    /// One job (without `next-run`).
    public func backupJob(_ id: String) async throws -> BackupJob {
        var job = try await send(PVEAPI.GetClusterBackupById(id: id), as: BackupJob.self)
        if job.id.isEmpty { job.id = id }
        return job
    }

    public func createBackupJob(_ draft: BackupJobDraft) async throws {
        _ = try await send(draft.createRequest(), as: JSONValue?.self)
    }

    /// Sends the change; does nothing when the patch is empty.
    public func updateBackupJob(_ id: String, _ patch: ConfigPatch) async throws {
        guard !patch.isEmpty else { return }
        _ = try await send(BackupJobUpdate(id: id, patch: patch), as: JSONValue?.self)
    }

    public func deleteBackupJob(_ id: String) async throws {
        _ = try await send(PVEAPI.DeleteClusterBackupById(id: id), as: JSONValue?.self)
    }

    /// Starts a job on one node. Returns the UPID, or nil when the node has none of the job's
    /// guests (the server answers `OK` without starting a task).
    public func runBackupJob(_ job: BackupJob, node: String) async throws -> String? {
        let answer = try await send(BackupJobRun(node: node, parameters: job.runParameters), as: String?.self)
        return answer.flatMap { UPID($0) == nil ? nil : $0 }
    }

    public func backupJobGuests(_ id: String) async throws -> [BackupJobGuest] {
        (try await send(PVEAPI.GetClusterBackupIncludedVolumes(id: id)).children ?? [])
            .compactMap(BackupJobGuest.init)
            .sorted { $0.vmid < $1.vmid }
    }

    public func uncoveredGuests() async throws -> [UncoveredGuest] {
        try await send(PVEAPI.GetClusterBackupInfoNotBackedUp()).compactMap(UncoveredGuest.init).sorted { $0.vmid < $1.vmid }
    }

    /// The next runs of a calendar event; a malformed one fails with the server's message.
    public func scheduleRuns(_ schedule: String, iterations: Int = 10) async throws -> [Date] {
        var request = PVEAPI.GetClusterJobsScheduleAnalyze(schedule: schedule)
        request.iterations = iterations
        return try await send(request).compactMap { $0.timestamp.map { Date(timeIntervalSince1970: TimeInterval($0)) } }
    }

    public func backupTargetStorages() async throws -> [BackupTargetStorage] {
        try await send(PVEAPI.GetStorage(), as: [BackupTargetStorage].self)
            .sorted { $0.storage.localizedStandardCompare($1.storage) == .orderedAscending }
    }
}
