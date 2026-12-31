import Foundation
import PVEKit

/// Backup jobs of demo mode, kept in memory: created, edited, switched off and deleted jobs show
/// up in the lists, the covered guests and the next runs like on a real server.
final class DemoBackupStore: @unchecked Sendable {
    private let lock = NSLock()
    private var jobs: [[String: Any]] = [
        [
            "id": "backup-nightly", "type": "vzdump", "enabled": 1, "schedule": "21:00", "storage": "nas", "vmid": "100,102,200",
            "mode": "snapshot", "compress": "zstd", "comment": "每晚备份在跑的服务", "notes-template": "{{guestname}}",
            "notification-mode": "notification-system", "prune-backups": ["keep-daily": "7", "keep-last": "3", "keep-weekly": "4"],
            "performance": ["max-workers": "8"], "fleecing": ["enabled": "1", "storage": "local-zfs"], "bwlimit": 102_400, "repeat-missed": 1,
        ],
        [
            "id": "backup-weekly", "type": "vzdump", "enabled": 0, "schedule": "sun 01:00", "storage": "local", "all": 1, "exclude": "101,201,9000,9001",
            "mode": "stop", "compress": "zstd", "comment": "每周冷备份", "mailto": "admin@example.com", "mailnotification": "failure",
            "notification-mode": "legacy-sendmail", "prune-backups": ["keep-all": "1"], "node": DemoData.node, "script": "/usr/local/bin/vzdump-hook.pl",
        ],
    ]

    /// Answers the backup endpoints; nil for everything else.
    func route(method: String, parts: [String], query: [String: String]) -> (Int, Any)? {
        func ok(_ data: Any) -> (Int, Any) { (200, ["data": data]) }
        func invalid(_ key: String, _ reason: String) -> (Int, Any) {
            (400, ["data": NSNull(), "message": "Parameter verification failed.", "errors": [key: reason]])
        }
        if method == "GET", parts == ["storage"] { return ok(DemoData.storageConfig()) }
        guard parts.first == "cluster", parts.count >= 2 else { return nil }
        if method == "GET", parts == ["cluster", "jobs", "schedule-analyze"] {
            guard let event = DemoCalendarEvent(query["schedule"] ?? "") else {
                return invalid("schedule", "invalid format - unable to parse calendar event '\(query["schedule"] ?? "")'")
            }
            return ok(event.next(Int(query["iterations"] ?? "") ?? 10).map { ["timestamp": Int($0.timeIntervalSince1970), "utc": "\($0)"] })
        }
        if method == "GET", parts == ["cluster", "backup-info", "not-backed-up"] {
            let covered = lock.withLock { jobs.reduce(into: Set<Int>()) { $0.formUnion(Self.guests(of: $1).map(\.vmid)) } }
            return ok(DemoData.guests.filter { !covered.contains($0.vmid) }.map { ["vmid": $0.vmid, "type": $0.type, "name": $0.name] })
        }
        guard parts[1] == "backup" else { return nil }
        let id = parts.count > 2 ? parts[2] : nil
        if let schedule = query["schedule"], method != "GET", DemoCalendarEvent(schedule) == nil {
            return invalid("schedule", "invalid format - unable to parse calendar event '\(schedule)'")
        }
        return lock.withLock { () -> (Int, Any)? in
            let index = jobs.firstIndex { $0["id"] as? String == id }
            switch (method, id) {
            case ("GET", nil):
                return ok(jobs.map { original -> [String: Any] in
                    var job = original
                    if let next = DemoCalendarEvent(job["schedule"] as? String ?? "")?.next(1).first {
                        job["next-run"] = Int(next.timeIntervalSince1970)
                    }
                    return job
                })
            case ("POST", nil):
                var job: [String: Any] = ["type": "vzdump"]
                apply(query, to: &job)
                job["id"] = query["id"] ?? BackupJobDraft.generatedID()
                jobs.append(job)
                return ok(NSNull())
            default:
                guard let index else { return invalid("id", "No such job '\(id ?? "")'") }
                switch method {
                case "GET":
                    guard parts.count > 3 else { return ok(jobs[index]) }
                    return ok(["children": Self.guests(of: jobs[index]).map(Self.tree)])
                case "PUT":
                    apply(query, to: &jobs[index])
                    return ok(NSNull())
                case "DELETE":
                    jobs.remove(at: index)
                    return ok(NSNull())
                default:
                    return nil
                }
            }
        }
    }

    /// Like `update_job`: deletes, then sets, then drops the keys another selection excludes.
    private func apply(_ form: [String: String], to job: inout [String: Any]) {
        for key in (form["delete"] ?? "").split(separator: ",") { job[String(key)] = nil }
        for (key, value) in form where key != "delete" && key != "id" {
            if ["prune-backups", "performance", "fleecing"].contains(key) {
                job[key] = PropertyString.parse(value, defaultKey: "enabled")
            } else if let number = Int(value) {
                job[key] = number
            } else {
                job[key] = value
            }
        }
        if form["vmid"] != nil {
            job["all"] = nil; job["exclude"] = nil; job["pool"] = nil
        } else if form["all"] == "1" {
            job["vmid"] = nil; job["pool"] = nil
        } else if job["pool"] != nil {
            job["vmid"] = nil; job["all"] = nil; job["exclude"] = nil
        }
    }

    private static func guests(of job: [String: Any]) -> [DemoData.Guest] {
        func vmids(_ key: String) -> Set<Int> { Set("\(job[key] ?? "")".split(separator: ",").compactMap { Int($0) }) }
        // Every demo guest is on the first node; the pools have no members.
        if let node = job["node"] as? String, node != DemoData.node { return [] }
        if job["pool"] != nil { return [] }
        if job["vmid"] != nil { return DemoData.guests.filter { vmids("vmid").contains($0.vmid) } }
        return DemoData.guests.filter { !vmids("exclude").contains($0.vmid) }
    }

    private static func tree(_ guest: DemoData.Guest) -> [String: Any] {
        func volume(_ key: String, _ name: String, _ included: Bool, _ reason: String) -> [String: Any] {
            ["id": "\(guest.vmid):\(key)", "name": name, "included": included ? 1 : 0, "reason": reason, "leaf": 1]
        }
        let volumes: [[String: Any]]
        if guest.type == "lxc" {
            volumes = [
                volume("rootfs", "local-zfs:subvol-\(guest.vmid)-disk-0", true, "rootfs"),
                volume("mp0", "local-zfs:subvol-\(guest.vmid)-disk-1", guest.vmid == 200, guest.vmid == 200 ? "enabled" : "disabled"),
            ]
        } else {
            volumes = [
                volume("scsi0", "local-zfs:vm-\(guest.vmid)-disk-0", true, "backup=yes"),
                volume("efidisk0", "local-zfs:vm-\(guest.vmid)-disk-1", true, "backup=yes"),
                volume("scsi1", "nas:\(guest.vmid)/vm-\(guest.vmid)-disk-2.qcow2", false, "backup=no"),
            ]
        }
        return ["id": guest.vmid, "type": guest.type, "name": guest.name, "children": volumes, "leaf": 0]
    }

    /// `POST /nodes/{node}/vzdump`: whether the node has guests to back up (otherwise the server
    /// answers `OK`), and the ID the task gets (the VMID only for a single guest).
    static func startsTask(node: String, query: [String: String]) -> Bool {
        node == DemoData.node || query["all"] == "1"
    }

    static func taskID(query: [String: String]) -> String {
        let vmid = query["vmid"] ?? ""
        return vmid.contains(",") ? "" : vmid
    }
}

extension DemoData {
    /// `GET /storage`.
    static func storageConfig() -> [[String: Any]] {
        nodeStorages(content: nil).map { store in
            var config: [String: Any] = [:]
            for key in ["storage", "type", "content", "shared"] { config[key] = store[key] }
            return config
        } + [["storage": "pbs", "type": "pbs", "content": "backup", "datastore": "homelab", "server": "10.0.0.13", "shared": 1]]
    }
}

/// Enough of PVE's calendar events for the demo: weekdays, `*-*-1..7` dates, times with lists,
/// ranges and steps, and the named schedules.
struct DemoCalendarEvent {
    /// 0 = Sunday.
    private var weekdays = Set(0...6)
    private var months = Set(1...12)
    private var days = Set(1...31)
    private var hours: Set<Int> = [0]
    private var minutes: Set<Int> = [0]

    init?(_ text: String) {
        let named = [
            "minutely": "*:*", "hourly": "*:00", "daily": "00:00", "weekly": "mon 00:00", "monthly": "*-*-1 00:00",
            "yearly": "*-1-1 00:00", "annually": "*-1-1 00:00", "quarterly": "*-1,4,7,10-1 00:00", "semiannually": "*-1,7-1 00:00",
        ]
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        let parts = (named[trimmed] ?? trimmed).split(separator: " ").map(String.init)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var sawTime = false
        for part in parts {
            if part.contains(":") {
                let time = part.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
                guard !sawTime, time.count == 2 || time.count == 3, let h = Self.parse(time[0], 0...23), let m = Self.parse(time[1], 0...59) else { return nil }
                hours = h
                minutes = m
                sawTime = true
            } else if part.contains("-") {
                let date = part.split(separator: "-").map(String.init)
                guard date.count == 2 || date.count == 3, let d = Self.parse(date[date.count - 1], 1...31) else { return nil }
                days = d
                guard let m = Self.parse(date[date.count - 2], 1...12) else { return nil }
                months = m
            } else if let set = Self.weekdays(part) {
                weekdays = set
            } else if parts.count == 1, let m = Self.parse(part, 0...59) {
                // `*/30` alone counts minutes of every hour.
                hours = Set(0...23)
                minutes = m
            } else {
                return nil
            }
        }
    }

    private static func weekdays(_ text: String) -> Set<Int>? {
        let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
        var result: Set<Int> = []
        for item in text.split(separator: ",") {
            let ends = item.components(separatedBy: "..").map { names.firstIndex(of: String($0.prefix(3))) }
            guard let first = ends.first ?? nil, let last = ends.last ?? nil, ends.count <= 2 else { return nil }
            var day = first
            result.insert(day)
            while day != last {
                day = (day + 1) % 7
                result.insert(day)
            }
        }
        return result.isEmpty ? nil : result
    }

    /// `*`, `5`, `1,2`, `7..18`, `*/15`, `00/15`.
    private static func parse(_ text: String, _ range: ClosedRange<Int>) -> Set<Int>? {
        var result: Set<Int> = []
        for item in text.split(separator: ",", omittingEmptySubsequences: false) {
            let pieces = item.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard pieces.count <= 2 else { return nil }
            let step = pieces.count == 2 ? Int(pieces[1]) : nil
            if pieces.count == 2 && (step ?? 0) < 1 { return nil }
            let bounds = pieces[0].components(separatedBy: "..")
            if pieces[0] == "*" {
                result.formUnion(stride(from: range.lowerBound, through: range.upperBound, by: step ?? 1))
            } else if bounds.count == 2, let low = Int(bounds[0]), let high = Int(bounds[1]), range.contains(low), range.contains(high), low <= high {
                result.formUnion(stride(from: low, through: high, by: step ?? 1))
            } else if let value = Int(pieces[0]), range.contains(value) {
                if let step { result.formUnion(stride(from: value, through: range.upperBound, by: step)) } else { result.insert(value) }
            } else {
                return nil
            }
        }
        return result.isEmpty ? nil : result
    }

    /// The next `count` runs after now (looks up to ten years ahead).
    func next(_ count: Int) -> [Date] {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date()
        var result: [Date] = []
        var day = calendar.startOfDay(for: now)
        for _ in 0..<3_660 {
            let parts = calendar.dateComponents([.month, .day, .weekday], from: day)
            if months.contains(parts.month ?? 0), days.contains(parts.day ?? 0), weekdays.contains((parts.weekday ?? 1) - 1) {
                for hour in hours.sorted() {
                    for minute in minutes.sorted() {
                        guard let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day), date > now else { continue }
                        result.append(date)
                        if result.count >= count { return result }
                    }
                }
            }
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = tomorrow
        }
        return result
    }
}
