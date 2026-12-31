import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import PVEKit

@Suite("Backup jobs")
struct BackupJobTests {
    let endpoint = ServerEndpoint(host: "pve.example")

    func client(_ transport: MockTransport) -> PVEClient {
        let auth = AuthSession(mode: .apiToken(APIToken(userID: "root@pam", tokenID: "t", secret: "s")), endpoint: endpoint, transport: transport)
        return PVEClient(endpoint: endpoint, auth: auth, transport: transport)
    }

    func jobs() throws -> [String: BackupJob] {
        let list = try Fixture.decode([BackupJob].self, "cluster_backup")
        return Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }

    func job(_ id: String) throws -> BackupJob { try #require(try jobs()[id]) }

    func fields(_ parameters: [(String, String)]) -> [String: String] {
        Dictionary(parameters, uniquingKeysWith: { $0 + "|" + $1 })
    }

    /// Parameters sent after `edit`.
    func change(_ id: String, _ edit: (inout BackupJobDraft) -> Void) throws -> [String: String] {
        let job = try job(id)
        var draft = BackupJobDraft(job)
        edit(&draft)
        return fields(draft.patch(from: job).parameters)
    }

    // MARK: Reading

    @Test func readsJobs() throws {
        let jobs = try jobs()
        #expect(jobs.count == 4)
        let nightly = try job("backup-nightly")
        #expect(nightly.isEnabled && nightly.nextRun == Date(timeIntervalSince1970: 1_767_186_000))
        #expect(nightly.selection == .include([100, 102, 200]))
        #expect(nightly.retention?.keeps.map(\.value) == [3, 7, 4])
        #expect(nightly.otherOptions.map(\.key) == ["exclude-path", "script"])

        let all = try job("backup-all")
        #expect(!all.isEnabled && all.selection == .all && all.retention?.keepAll == true && all.nextRun == nil)
        #expect(try job("backup-exclude").selection == .exclude([101, 9000]))
        #expect(try job("backup-exclude").isEnabled, "missing `enabled` means enabled")
        #expect(try job("backup-exclude").otherOptions.isEmpty)
        #expect(try job("backup-pool").selection == .pool("lab"))
    }

    @Test func draftReadsEveryField() throws {
        let draft = BackupJobDraft(try job("backup-nightly"))
        #expect(draft.node == "pve" && draft.storage == "nas" && draft.schedule == "21:00")
        #expect(draft.selectionMode == .include && draft.vmids == [100, 102, 200])
        #expect(draft.notes == "{{guestname}}\n{{node}}")
        #expect(draft.keeps == ["keep-last": 3, "keep-daily": 7, "keep-weekly": 4] && !draft.keepAll)
        #expect(draft.bandwidth == "10" && draft.zstdThreads == 0 && draft.maxWorkers == 8)
        #expect(draft.fleecing && draft.fleecingStorage == "local-zfs")
        #expect(draft.repeatMissed && draft.changeDetection == "metadata")
        #expect(draft.notificationMode == .notificationSystem)
        // `auto` with recipients is sendmail, without it is the notification system.
        #expect(BackupJobDraft(try job("backup-all")).notificationMode == .legacySendmail)
        #expect(BackupJobDraft(try job("backup-pool")).notificationMode == .notificationSystem)
    }

    // MARK: Unchanged jobs

    @Test(arguments: ["backup-nightly", "backup-all", "backup-exclude", "backup-pool"])
    func savingUnchangedSendsNothing(id: String) throws {
        let job = try job(id)
        var draft = BackupJobDraft(job)
        #expect(draft.patch(from: job).isEmpty)
        #expect(draft.problems(original: job).isEmpty)
        draft.storageIsPBS = true
        #expect(draft.patch(from: job).isEmpty)
    }

    @Test(arguments: [
        #"{"keep-all":"1"}"#, #"{"keep-last":3}"#, #"{"keep-all":0,"keep-daily":"7"}"#, #""keep-last=2,keep-yearly=1""#, "null",
        #"{"keep-last":1,"keep-hourly":2,"keep-daily":3,"keep-weekly":4,"keep-monthly":5,"keep-yearly":6}"#,
    ])
    func retentionRoundTrips(value: String) throws {
        let selections = [#""vmid":"100""#, #""all":1"#, #""all":1,"exclude":"100""#, #""pool":"lab""#]
        for selection in selections {
            let json = #"{"id":"a","schedule":"daily","storage":"local",\#(selection),"prune-backups":\#(value)}"#
            let job = try JSONDecoder().decode(BackupJob.self, from: Data(json.utf8))
            #expect(BackupJobDraft(job).patch(from: job).isEmpty, "\(json)")
        }
    }

    /// Values the form can't offer are kept, not normalized.
    @Test func unknownValuesStay() throws {
        let json = """
        {"id":"a","schedule":"daily","storage":"local","vmid":"200 100;100","compress":"1","notification-mode":"none","mailto":"root",
         "pbs-change-detection-mode":"legacy","bwlimit":1000,"zstd":2,"performance":"pbs-entries-max=5","fleecing":"1,storage=x","notes-template":"a\\\\\\\\b"}
        """
        let job = try JSONDecoder().decode(BackupJob.self, from: Data(json.utf8))
        var draft = BackupJobDraft(job)
        #expect(draft.patch(from: job).isEmpty)
        #expect(draft.compress == "1" && draft.notificationMode == .none && draft.fleecing && draft.notes == #"a\b"#)
        draft.comment = "x"
        #expect(fields(draft.patch(from: job).parameters) == ["comment": "x"])
        draft.maxWorkers = 4
        #expect(fields(draft.patch(from: job).parameters)["performance"] == "pbs-entries-max=5,max-workers=4")
    }

    // MARK: Changes

    @Test func selectionModes() throws {
        #expect(try change("backup-nightly") { $0.vmids = [9, 100, 20] } == ["vmid": "9,20,100"])
        #expect(try change("backup-nightly") { $0.selectionMode = .all } == ["all": "1"])
        #expect(try change("backup-nightly") { $0.selectionMode = .exclude } == ["all": "1", "exclude": "100,102,200"])
        #expect(try change("backup-nightly") { $0.selectionMode = .pool; $0.pool = "prod" } == ["pool": "prod"])
        #expect(try change("backup-exclude") { $0.selectionMode = .all } == ["all": "1", "delete": "exclude"])
        #expect(try change("backup-exclude") { $0.selectionMode = .include } == ["vmid": "101,9000"])
        #expect(try change("backup-exclude") { $0.vmids.remove(101) } == ["all": "1", "exclude": "9000"])
        #expect(try change("backup-all") { $0.selectionMode = .exclude; $0.vmids = [5] } == ["all": "1", "exclude": "5"])
        #expect(try change("backup-pool") { $0.pool = "prod" } == ["pool": "prod"])
        #expect(try change("backup-pool") { $0.selectionMode = .all } == ["all": "1"])
    }

    @Test func generalFields() throws {
        #expect(try change("backup-nightly") { $0.node = "" } == ["delete": "node"])
        #expect(try change("backup-nightly") { $0.comment = " " } == ["delete": "comment"])
        #expect(try change("backup-nightly") { $0.enabled = false } == ["enabled": "0"])
        #expect(try change("backup-all") { $0.enabled = true } == ["enabled": "1"])
        #expect(try change("backup-nightly") { $0.schedule = " */2:00 "; $0.storage = "local" } == ["schedule": "*/2:00", "storage": "local"])
        #expect(try change("backup-nightly") { $0.compress = "0"; $0.mode = "stop" } == ["compress": "0", "mode": "stop"])
        // Compression is fixed on PBS storages.
        #expect(try change("backup-nightly") { $0.storage = "pbs"; $0.storageIsPBS = true; $0.compress = "gzip"; $0.zstdThreads = 4 } == ["storage": "pbs"])
    }

    @Test func notifications() throws {
        #expect(try change("backup-nightly") { $0.notificationMode = .legacySendmail; $0.mailto = "a@b.c"; $0.mailNotification = "failure" }
            == ["notification-mode": "legacy-sendmail", "mailto": "a@b.c", "mailnotification": "failure"])
        // Clearing the recipients of an `auto` job keeps sendmail.
        #expect(try change("backup-all") { $0.mailto = "" } == ["notification-mode": "legacy-sendmail", "delete": "mailto"])
        #expect(try change("backup-all") { $0.notificationMode = .notificationSystem; $0.mailto = "ignored" } == ["notification-mode": "notification-system"])
    }

    @Test func retention() throws {
        #expect(try change("backup-nightly") { $0.keepAll = true } == ["prune-backups": "keep-all=1"])
        #expect(try change("backup-nightly") { $0.keeps = [:] } == ["delete": "prune-backups"])
        #expect(try change("backup-nightly") { $0.keeps["keep-daily"] = 14; $0.keeps["keep-last"] = nil } == ["prune-backups": "keep-daily=14,keep-weekly=4"])
        #expect(try change("backup-all") { $0.keepAll = false } == ["delete": "prune-backups"])
        #expect(try change("backup-all") { $0.keeps = ["keep-last": 2] }.isEmpty, "disabled fields are not sent")
        #expect(try change("backup-pool") { $0.keeps = ["keep-yearly": 1, "keep-last": 2] } == ["prune-backups": "keep-last=2,keep-yearly=1"])
    }

    @Test func notesAndAdvanced() throws {
        #expect(try change("backup-nightly") { $0.notes = "a\\b\nc" } == ["notes-template": #"a\\b\nc"#])
        #expect(try change("backup-nightly") { $0.notes = "" } == ["delete": "notes-template"])
        #expect(try change("backup-nightly") { $0.bandwidth = "1,5" } == ["bwlimit": "1536"])
        #expect(try change("backup-nightly") { $0.bandwidth = "0" } == ["bwlimit": "0"])
        #expect(try change("backup-nightly") { $0.bandwidth = "" } == ["delete": "bwlimit"])
        #expect(try change("backup-nightly") { $0.zstdThreads = nil } == ["delete": "zstd"])
        #expect(try change("backup-nightly") { $0.zstdThreads = 4; $0.compress = "lzo" } == ["compress": "lzo"])
        // The hidden pbs-entries-max stays.
        #expect(try change("backup-nightly") { $0.maxWorkers = nil } == ["performance": "pbs-entries-max=2097152"])
        #expect(try change("backup-pool") { $0.maxWorkers = 16 } == ["performance": "max-workers=16"])
        #expect(try change("backup-nightly") { $0.fleecing = false } == ["fleecing": "enabled=0"])
        #expect(try change("backup-nightly") { $0.fleecingStorage = "fast" } == ["fleecing": "enabled=1,storage=fast"])
        #expect(try change("backup-nightly") { $0.repeatMissed = false; $0.changeDetection = "" } == ["delete": "repeat-missed,pbs-change-detection-mode"])
    }

    // MARK: Create

    @Test func createDefaults() {
        var draft = BackupJobDraft()
        draft.storage = "local"
        draft.schedule = "21:00"
        draft.vmids = [102, 100]
        #expect(draft.problems().isEmpty)
        #expect(fields(draft.createRequest(generatedID: "backup-x").parameters) == [
            "id": "backup-x", "storage": "local", "schedule": "21:00", "vmid": "100,102", "enabled": "1", "compress": "zstd",
            "mode": "snapshot", "notification-mode": "notification-system", "notes-template": "{{guestname}}", "fleecing": "enabled=0",
        ])
    }

    @Test func createWithEverything() {
        var draft = BackupJobDraft()
        draft.id = "my-job"
        draft.node = "pve"
        draft.storage = "pbs"
        draft.storageIsPBS = true
        draft.schedule = "daily"
        draft.enabled = false
        draft.comment = "c"
        draft.selectionMode = .exclude
        draft.vmids = [7]
        draft.notificationMode = .legacySendmail
        draft.mailto = "root"
        draft.keeps = ["keep-daily": 7]
        draft.notes = ""
        draft.bandwidth = "100"
        draft.zstdThreads = 3
        draft.maxWorkers = 2
        draft.fleecing = true
        draft.fleecingStorage = "zfs"
        draft.repeatMissed = true
        draft.changeDetection = "data"
        #expect(fields(draft.createRequest().parameters) == [
            "id": "my-job", "node": "pve", "storage": "pbs", "schedule": "daily", "enabled": "0", "comment": "c", "all": "1", "exclude": "7",
            "mode": "snapshot", "notification-mode": "legacy-sendmail", "mailto": "root", "mailnotification": "always",
            "prune-backups": "keep-daily=7", "bwlimit": "102400", "performance": "max-workers=2", "fleecing": "enabled=1,storage=zfs",
            "repeat-missed": "1", "pbs-change-detection-mode": "data",
        ])
        draft.selectionMode = .all
        #expect(fields(draft.createRequest().parameters)["exclude"] == nil)
        draft.selectionMode = .pool
        draft.pool = "lab"
        let pool = fields(draft.createRequest().parameters)
        #expect(pool["pool"] == "lab" && pool["all"] == nil && pool["vmid"] == nil)
    }

    @Test func generatedIDMatchesWebUI() {
        let uuid = UUID(uuidString: "C0FFEE00-DEAD-4BEE-8000-000000000001")!
        #expect(BackupJobDraft.generatedID(uuid) == "backup-c0ffee00-dead")
    }

    @Test func validation() throws {
        #expect(BackupJobDraft().problems() == [.noStorage, .noSchedule, .noGuests])
        var draft = BackupJobDraft()
        draft.storage = "local"
        draft.schedule = String(repeating: "1", count: 129)
        draft.id = "1a"
        draft.selectionMode = .pool
        draft.comment = String(repeating: "a", count: 513)
        draft.notes = String(repeating: "a", count: 513)
        draft.bandwidth = "abc"
        draft.maxWorkers = 257
        draft.zstdThreads = -1
        draft.keeps = ["keep-last": 0]
        draft.fleecing = true
        #expect(Set(draft.problems()) == [.invalidID, .scheduleTooLong, .noPool, .commentTooLong, .notesTooLong, .invalidBandwidth,
                                          .invalidWorkers, .invalidZstdThreads, .invalidRetention, .noFleecingStorage])
        draft.id = "a"
        #expect(draft.problems().contains(.invalidID))
        draft.id = String(repeating: "a", count: 50)
        #expect(!draft.problems().contains(.invalidID))
        draft.maxWorkers = 256
        #expect(!draft.problems().contains(.invalidWorkers))
    }

    @Test func permissions() throws {
        let nightly = try job("backup-nightly")
        var draft = BackupJobDraft(nightly)
        draft.storage = "local"
        let needs = draft.needs(original: nightly).missing { _, _ in false }
        #expect(needs == [
            PermissionNeed(.sysModify, on: "/"), PermissionNeed(.datastoreAllocate, on: "/storage/nas"),
            PermissionNeed(.datastoreAllocate, on: "/storage/local"), PermissionNeed(.datastoreAllocateSpace, on: "/storage/local-zfs"),
        ])
        #expect(nightly.runNeeds.contains(PermissionNeed(.vmBackup, on: "/vms/102")))
        #expect(nightly.runNeeds.contains(PermissionNeed(.sysModify, on: "/")))
        #expect(try job("backup-pool").runNeeds == [PermissionNeed(.datastoreAllocateSpace, on: "/storage/local")])
    }

    // MARK: Run now

    @Test func runParametersDropTheSchedule() throws {
        let parameters = fields(try job("backup-nightly").runParameters)
        #expect(parameters == [
            "all": "0", "storage": "nas", "vmid": "100,102,200", "mode": "snapshot", "compress": "zstd",
            "notes-template": #"{{guestname}}\n{{node}}"#, "notification-mode": "notification-system",
            "prune-backups": "keep-daily=7,keep-last=3,keep-weekly=4", "performance": "max-workers=8,pbs-entries-max=2097152",
            "fleecing": "enabled=1,storage=local-zfs", "bwlimit": "10240", "zstd": "0", "pbs-change-detection-mode": "metadata",
            "exclude-path": "/tmp/*|/var/cache", "script": "/usr/local/bin/hook.pl",
        ])
        let all = fields(try job("backup-all").runParameters)
        #expect(all["all"] == "1" && all["enabled"] == nil && all["exclude"] == nil)
    }

    @Test func runTargets() throws {
        let bound = try job("backup-nightly")
        #expect(bound.runTargets(online: ["pve", "pve2"], offline: []) == .nodes(["pve"], offline: []))
        #expect(bound.runTargets(online: ["pve2"], offline: ["pve"]) == .nodeOffline("pve"))
        let free = try job("backup-pool")
        #expect(free.runTargets(online: ["pve"], offline: ["pve2"]) == .nodes(["pve"], offline: ["pve2"]))
    }

    // MARK: Requests

    @Test func updateSendsOnlyTheChange() async throws {
        let transport = MockTransport()
        transport.enqueue(status: 200, body: #"{"data":null}"#)
        let client = client(transport)
        let job = try job("backup-nightly")
        try await client.updateBackupJob(job.id, BackupJobDraft(job).patch(from: job))
        #expect(transport.recorded.isEmpty, "no request without a change")

        var draft = BackupJobDraft(job)
        draft.enabled = false
        try await client.updateBackupJob(job.id, draft.patch(from: job))
        let request = try #require(transport.recorded.first)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path == "/api2/json/cluster/backup/backup-nightly")
        #expect(request.formFields == ["enabled": "0"])
    }

    @Test func runAnswers() async throws {
        let transport = MockTransport()
        let upid = "UPID:pve:0000522A:0012D687:6921A3F0:vzdump::root@pam:"
        transport.enqueue(status: 200, body: #"{"data":"\#(upid)"}"#)
        transport.enqueue(status: 200, body: #"{"data":"OK"}"#)
        let client = client(transport)
        let job = try job("backup-pool")
        #expect(try await client.runBackupJob(job, node: "pve") == upid)
        #expect(try await client.runBackupJob(job, node: "pve2") == nil)
        #expect(transport.recorded.map { $0.url?.path } == ["/api2/json/nodes/pve/vzdump", "/api2/json/nodes/pve2/vzdump"])
        #expect(transport.recorded[0].formFields == ["all": "0", "pool": "lab", "storage": "local"])
    }

    @Test func includedVolumesAndUncovered() async throws {
        let transport = MockTransport()
        transport.enqueue(status: 200, body: """
        {"data":{"children":[{"id":200,"type":"lxc","name":"dns","leaf":0,"children":[
          {"id":"200:rootfs","name":"zfs:subvol-200-disk-0","included":1,"reason":"rootfs","leaf":1},
          {"id":"200:mp0","name":"/srv","included":0,"reason":"not a volume","leaf":1}]},
          {"id":"100","type":"qemu","name":"","children":[],"leaf":1},{"id":999,"type":"unknown","leaf":1}]}}
        """)
        transport.enqueue(status: 200, body: #"{"data":[{"vmid":201,"type":"lxc","name":"ci"},{"vmid":101,"type":"qemu"}]}"#)
        transport.enqueue(status: 200, body: #"{"data":[{"timestamp":1767186000,"utc":"x"},{"timestamp":1767272400,"utc":"y"}]}"#)
        transport.enqueue(status: 200, body: #"{"data":[{"storage":"pbs","type":"pbs","content":"backup"},{"storage":"b","type":"dir","content":"backup,images","nodes":"pve2"},{"storage":"a","type":"dir","content":"iso","disable":1}]}"#)
        let client = client(transport)
        let guests = try await client.backupJobGuests("x")
        #expect(guests.map(\.vmid) == [100, 200, 999])
        #expect(guests[0].name == nil && guests[2].type == nil)
        #expect(guests[1].volumes.map(\.key) == ["mp0", "rootfs"] && guests[1].volumes.map(\.included) == [false, true])
        #expect(try await client.uncoveredGuests().map(\.vmid) == [101, 201])
        #expect(try await client.scheduleRuns("21:00", iterations: 2).count == 2)
        #expect(transport.recorded[2].url?.query?.contains("iterations=2") == true)
        let storages = try await client.backupTargetStorages()
        #expect(storages.map(\.storage) == ["a", "b", "pbs"])
        #expect(!storages[0].holdsBackups(on: "") && !storages[1].holdsBackups(on: "pve") && storages[1].holdsBackups(on: "") && storages[1].holdsImages)
        #expect(storages[2].isPBS && storages[2].holdsBackups(on: "pve"))
    }
}
