import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PVEKit

/// Demo / screenshot mode, enabled with the launch argument `-ChelateDemo`. A fake server answers
/// every API call from fixture data in memory; no network request is made and nothing is written
/// to the Keychain or the server list.
enum DemoMode {
    static let launchArgument = "-ChelateDemo"
    /// Additionally pins a selection on the first chart (screenshot of the long-press popover).
    static let chartSelectionArgument = "-ChelateDemoChartSelection"

    static let isEnabled = ProcessInfo.processInfo.arguments.contains(launchArgument)
    /// Additionally answers every permission query with read-only privileges (`*.Audit`).
    static let readOnlyArgument = "-ChelateDemoReadOnly"
    static let isReadOnly = isEnabled && ProcessInfo.processInfo.arguments.contains(readOnlyArgument)
    static let pinsChartSelection = isEnabled && ProcessInfo.processInfo.arguments.contains(chartSelectionArgument)
}

/// Serves `/api2/json` from `DemoData`.
final class DemoTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var startedTasks: [String: DemoData.StartedTask] = [:]
    private let configs = DemoConfigStore()
    private let backupJobs = DemoBackupStore()
    /// Storage content removed or uploaded during this run, so the list shows the change.
    private var removedVolumes: Set<String> = []
    private var uploadedVolumes: [String: [[String: Any]]] = [:]

    /// Simulated `POST …/upload`: reports progress of a pretend 640 MiB file over about 30 s
    /// (cancellable; long enough for UI tests on a slow runner to stop it), then records the file and starts an `imgcopy` task like the server.
    func upload(_ request: URLRequest, fromFile file: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw PVEError.invalidEndpoint }
        let text = (try? String(contentsOf: file, encoding: .isoLatin1)) ?? ""
        let content = text.range(of: #"name="content"\r\n\r\n[a-z]+"#, options: .regularExpression)
            .map { String(text[$0]).components(separatedBy: "\r\n").last ?? "iso" } ?? "iso"
        let name = text.range(of: #"filename="[^"]+""#, options: .regularExpression)
            .map { String(text[$0]).components(separatedBy: "\"")[1] } ?? "upload.iso"
        let total: Int64 = 671_088_640
        let steps = 75
        for step in 0...steps {
            if Task.isCancelled { throw PVEError.cancelled }
            progress(total * Int64(step) / Int64(steps), total)
            if step < steps { try? await Task.sleep(for: .milliseconds(400)) }
        }
        if Task.isCancelled { throw PVEError.cancelled }
        var parts = url.path.split(separator: "/").map(String.init)
        if let index = parts.firstIndex(of: "json") { parts.removeFirst(index + 1) }
        let node = parts.count > 1 ? parts[1] : "pve"
        let storage = parts.count > 3 ? parts[3] : "local"
        let volid = "\(storage):\(content)/\(name)"
        lock.withLock {
            removedVolumes.remove(volid)
            uploadedVolumes[storage, default: []].removeAll { ($0["volid"] as? String) == volid }
            uploadedVolumes[storage, default: []].append([
                "volid": volid, "content": content, "format": content == "iso" ? "iso" : "tzst",
                "size": Double(total), "ctime": Int(Date().timeIntervalSince1970),
            ])
        }
        let upid = start(node: node, type: "imgcopy", id: "")
        let data = try JSONSerialization.data(withJSONObject: ["data": upid])
        return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!)
    }

    private func storageContent(_ storage: String, content: String?, vmid: Int?) -> [[String: Any]] {
        let (removed, uploaded) = lock.withLock { (removedVolumes, uploadedVolumes[storage] ?? []) }
        var items = DemoData.storageContent(storage, content: nil, vmid: nil) + uploaded
        items.removeAll { removed.contains($0["volid"] as? String ?? "") }
        if let content, !content.isEmpty { items = items.filter { ($0["content"] as? String) == content } }
        if let vmid { items = items.filter { ($0["vmid"] as? Int) == vmid } }
        return items
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw PVEError.invalidEndpoint }
        // A little latency so loading states look natural.
        try await Task.sleep(for: .milliseconds(80))
        let prefix = "/api2/json"
        var path = url.path
        if path.hasPrefix(prefix) { path.removeFirst(prefix.count) }
        var items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        // Form bodies of POST / PUT / DELETE are read like query parameters.
        if let body = request.httpBody, let text = String(data: body, encoding: .utf8), !text.isEmpty {
            var components = URLComponents()
            components.percentEncodedQuery = text.replacingOccurrences(of: "+", with: "%20")
            items += components.queryItems ?? []
        }
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, last in last })
        let method = request.httpMethod ?? "GET"
        let (status, body) = route(method: method, path: path, query: query)
        let data = try JSONSerialization.data(withJSONObject: body, options: [.fragmentsAllowed])
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        return (data, response)
    }

    /// Matches `parts` against a pattern like `nodes/*/tasks/*/status`; returns the wildcards.
    private func match(_ pattern: String, _ parts: [String]) -> [String]? {
        let segments = pattern.split(separator: "/").map(String.init)
        guard segments.count == parts.count else { return nil }
        var captures: [String] = []
        for (segment, part) in zip(segments, parts) {
            if segment == "*" {
                captures.append(part)
            } else if segment != part {
                return nil
            }
        }
        return captures
    }

    private func route(method: String, path: String, query: [String: String]) -> (Int, Any) {
        let parts = path.split(separator: "/").map(String.init)
        func ok(_ data: Any) -> (Int, Any) { (200, ["data": data]) }
        let notFound: (Int, Any) = (404, ["data": NSNull(), "message": "Not implemented in demo mode"])
        let timeframe = RRDTimeframe(rawValue: query["timeframe"] ?? "") ?? .hour
        let started = lock.withLock { startedTasks }

        if let response = backupJobs.route(method: method, parts: parts, query: query) { return response }
        if method == "GET", let response = routeManagement(parts: parts, query: query, ok: ok) {
            return response
        }

        if method == "GET" {
            if match("version", parts) != nil {
                return ok(["version": "9.2.21", "release": "9.2", "repoid": "0123abcd"])
            }
            if match("cluster/resources", parts) != nil { return ok(DemoData.clusterResources()) }
            if match("access/permissions", parts) != nil { return ok(DemoData.permissions(path: query["path"])) }
            if match("cluster/tasks", parts) != nil || match("nodes/*/tasks", parts) != nil {
                return ok(DemoData.tasks(started: Array(started.values), vmid: query["vmid"].flatMap { Int($0) }, typefilter: query["typefilter"]))
            }
            if let c = match("nodes/*/tasks/*/status", parts) {
                return ok(DemoData.taskStatus(upid: c[1], started: started[c[1]]))
            }
            if let c = match("nodes/*/tasks/*/log", parts) {
                return ok(DemoData.taskLog(upid: c[1], started: started[c[1]]))
            }
            if let c = match("nodes/*/status", parts) { return ok(DemoData.nodeStatus(node: c[0])) }
            if match("nodes/*/rrddata", parts) != nil { return ok(DemoData.nodeRRD(timeframe: timeframe)) }
            if let c = match("nodes/*/*/*/rrddata", parts) {
                return ok(DemoData.guestRRD(type: c[1], vmid: Int(c[2]) ?? 0, timeframe: timeframe))
            }
            if let c = match("nodes/*/*/*/status/current", parts) {
                guard let status = DemoData.guestStatus(type: c[1], vmid: Int(c[2]) ?? 0) else { return notFound }
                return ok(status)
            }
            if let c = match("nodes/*/*/*/config", parts) {
                return ok(configs.config(type: c[1], vmid: Int(c[2]) ?? 0))
            }
            if match("nodes/*/*/*/snapshot", parts) != nil { return ok(DemoData.snapshots()) }
            if let c = match("nodes/*/storage/*/status", parts) {
                guard let status = DemoData.storageStatus(c[1]) else { return notFound }
                return ok(status)
            }
            if let c = match("nodes/*/storage/*/content", parts) {
                return ok(storageContent(c[1], content: query["content"], vmid: query["vmid"].flatMap { Int($0) }))
            }
            if match("nodes/*/query-url-metadata", parts) != nil { return ok(DemoData.urlMetadata(query["url"] ?? "")) }
            if match("nodes/*/aplinfo", parts) != nil { return ok(DemoData.applianceTemplates()) }
            return notFound
        }

        if method == "POST" {
            if let c = match("nodes/*/qemu/*/cloudinit", parts) {
                configs.regenerateCloudInit(type: "qemu", vmid: Int(c[1]) ?? 0)
                return ok(NSNull())
            }
            if let c = match("nodes/*/*/*/config", parts) {
                configs.update(type: c[1], vmid: Int(c[2]) ?? 0, form: query)
                return ok(start(node: c[0], type: "qmconfig", id: c[2]))
            }
            if let c = match("nodes/*/qemu/*/move_disk", parts) {
                configs.move(type: "qemu", vmid: Int(c[1]) ?? 0, key: query["disk"] ?? "", storage: query["storage"] ?? "", deleteSource: query["delete"] == "1")
                return ok(start(node: c[0], type: "qmmove", id: c[1]))
            }
            if let c = match("nodes/*/lxc/*/move_volume", parts) {
                configs.move(type: "lxc", vmid: Int(c[1]) ?? 0, key: query["volume"] ?? "", storage: query["storage"] ?? "", deleteSource: query["delete"] == "1")
                return ok(start(node: c[0], type: "move_volume", id: c[1]))
            }
            if let c = match("nodes/*/vzdump", parts) {
                guard DemoBackupStore.startsTask(node: c[0], query: query) else { return ok("OK") }
                return ok(start(node: c[0], type: "vzdump", id: DemoBackupStore.taskID(query: query)))
            }
            if let c = match("nodes/*/qemu", parts) {
                return ok(start(node: c[0], type: query["archive"] != nil ? "qmrestore" : "qmcreate", id: query["vmid"] ?? DemoData.nextID()))
            }
            if let c = match("nodes/*/lxc", parts) {
                return ok(start(node: c[0], type: query["restore"] != nil ? "vzrestore" : "vzcreate", id: query["vmid"] ?? DemoData.nextID()))
            }
            if let c = match("nodes/*/*/*/clone", parts) {
                return ok(start(node: c[0], type: c[1] == "lxc" ? "vzclone" : "qmclone", id: c[2]))
            }
            if let c = match("nodes/*/*/*/migrate", parts) {
                return ok(start(node: c[0], type: c[1] == "lxc" ? "vzmigrate" : "qmigrate", id: c[2]))
            }
            if let c = match("nodes/*/*/*/template", parts) {
                if c[1] == "lxc" { return ok(NSNull()) }
                return ok(start(node: c[0], type: "qmtemplate", id: c[2]))
            }
            if let c = match("nodes/*/apt/update", parts) {
                return ok(start(node: c[0], type: "aptupdate", id: ""))
            }
            if let c = match("nodes/*/storage/*/download-url", parts) {
                return ok(start(node: c[0], type: "download", id: c[1]))
            }
            if let c = match("nodes/*/aplinfo", parts) {
                return ok(start(node: c[0], type: "download", id: "local"))
            }
            if let c = match("nodes/*/*/*/status/*", parts) {
                let prefix = c[1] == "lxc" ? "vz" : "qm"
                return ok(start(node: c[0], type: prefix + c[3], id: c[2]))
            }
            if let c = match("nodes/*/*/*/snapshot", parts) ?? match("nodes/*/*/*/snapshot/*/rollback", parts) {
                return ok(start(node: c[0], type: c[1] == "lxc" ? "vzsnapshot" : "qmsnapshot", id: c[2]))
            }
            return (501, ["data": NSNull(), "message": "Consoles are not available in demo mode"])
        }

        if method == "DELETE", let c = match("nodes/*/*/*/snapshot/*", parts) {
            return ok(start(node: c[0], type: c[1] == "lxc" ? "vzdelsnapshot" : "qmdelsnapshot", id: c[2]))
        }
        // The volume ID's own `/` was decoded, so everything after `content/` is the volume.
        if method == "DELETE", parts.count >= 6, parts[0] == "nodes", parts[2] == "storage", parts[4] == "content" {
            let volid = parts[5...].joined(separator: "/")
            lock.withLock {
                removedVolumes.insert(volid)
                uploadedVolumes[parts[3], default: []].removeAll { ($0["volid"] as? String) == volid }
            }
            return ok(start(node: parts[1], type: "imgdel", id: ""))
        }
        if method == "DELETE", let c = match("nodes/*/*/*", parts), c[1] == "qemu" || c[1] == "lxc" {
            return ok(start(node: c[0], type: c[1] == "lxc" ? "vzdestroy" : "qmdestroy", id: c[2]))
        }
        if method == "PUT" {
            if let c = match("nodes/*/*/*/resize", parts) {
                configs.resize(type: c[1], vmid: Int(c[2]) ?? 0, disk: query["disk"] ?? "", size: query["size"] ?? "")
                return ok(start(node: c[0], type: "resize", id: c[2]))
            }
            if let c = match("nodes/*/qemu/*/cloudinit", parts) {
                configs.regenerateCloudInit(type: "qemu", vmid: Int(c[1]) ?? 0)
                return ok(NSNull())
            }
            if let c = match("nodes/*/*/*/config", parts) {
                configs.update(type: c[1], vmid: Int(c[2]) ?? 0, form: query)
                return ok(NSNull())
            }
            // Notes and firewall changes are accepted and forgotten.
            return ok(NSNull())
        }
        return notFound
    }

    /// Read-only endpoints of backups, hardware, notes, system log, updates, HA, replication,
    /// firewall and the create wizards.
    private func routeManagement(parts: [String], query: [String: String], ok: (Any) -> (Int, Any)) -> (Int, Any)? {
        if match("nodes", parts) != nil { return ok(DemoData.nodes()) }
        if match("cluster/status", parts) != nil { return ok(DemoData.clusterStatus()) }
        if match("cluster/nextid", parts) != nil {
            if let vmid = query["vmid"].flatMap({ Int($0) }) {
                if DemoData.usedVMIDs.contains(vmid) {
                    return (400, ["data": NSNull(), "errors": ["vmid": "VM \(vmid) already exists"], "message": "Parameter verification failed."])
                }
                return ok(String(vmid))
            }
            return ok(DemoData.nextID())
        }
        if match("cluster/options", parts) != nil { return ok(DemoData.clusterOptions()) }
        if match("pools", parts) != nil { return ok(DemoData.pools()) }
        if match("cluster/ha/status/current", parts) != nil { return ok(DemoData.haStatus()) }
        if match("cluster/ha/resources", parts) != nil { return ok(DemoData.haResources()) }
        if match("cluster/replication", parts) != nil { return ok(DemoData.replicationJobs()) }
        if match("cluster/firewall/options", parts) != nil { return ok(DemoData.firewallOptions(scope: "cluster")) }
        if match("cluster/firewall/rules", parts) != nil { return ok(DemoData.firewallRules(scope: "cluster")) }
        if match("nodes/*/storage", parts) != nil { return ok(DemoData.nodeStorages(content: query["content"])) }
        if match("nodes/*/network", parts) != nil { return ok(DemoData.bridges()) }
        if match("nodes/*/capabilities/qemu/cpu", parts) != nil { return ok(DemoData.cpuModels()) }
        if match("nodes/*/capabilities/qemu/cpu-flags", parts) != nil { return ok(DemoData.cpuFlags()) }
        if match("nodes/*/vzdump/defaults", parts) != nil { return ok(DemoData.vzdumpDefaults(storage: query["storage"])) }
        if match("nodes/*/vzdump/extractconfig", parts) != nil { return ok(DemoData.extractConfig(volume: query["volume"] ?? "")) }
        if match("nodes/*/journal", parts) != nil { return ok(DemoData.journal(query: query)) }
        if match("nodes/*/apt/update", parts) != nil { return ok(DemoData.aptUpdates()) }
        if match("nodes/*/apt/changelog", parts) != nil { return ok(DemoData.changelog(name: query["name"] ?? "")) }
        if match("nodes/*/config", parts) != nil { return ok(["description": DemoData.nodeNotes, "digest": "0123"]) }
        if match("nodes/*/replication", parts) != nil { return ok(DemoData.replicationStatus()) }
        if match("nodes/*/firewall/options", parts) != nil { return ok(DemoData.firewallOptions(scope: "node")) }
        if match("nodes/*/firewall/rules", parts) != nil { return ok(DemoData.firewallRules(scope: "node")) }
        if let c = match("nodes/*/*/*/pending", parts) { return ok(configs.pending(type: c[1], vmid: Int(c[2]) ?? 0)) }
        if match("nodes/*/capabilities/qemu/machines", parts) != nil { return ok(DemoData.machineVersions()) }
        if match("nodes/*/*/*/firewall/options", parts) != nil { return ok(DemoData.firewallOptions(scope: "guest")) }
        if match("nodes/*/*/*/firewall/rules", parts) != nil { return ok(DemoData.firewallRules(scope: "guest")) }
        if let c = match("nodes/*/*/*/migrate", parts) { return ok(DemoData.migrationCheck(vmid: Int(c[2]) ?? 0)) }
        if match("nodes/*/*/*/feature", parts) != nil { return ok(["hasFeature": 1, "nodes": [DemoData.node, DemoData.secondNode]]) }
        return nil
    }

    /// Records a fake task that runs for a few seconds and then succeeds.
    private func start(node: String, type: String, id: String) -> String {
        lock.withLock {
            let task = DemoData.StartedTask(node: node, type: type, objectID: id, start: Date(), pid: 0x1000 + startedTasks.count)
            startedTasks[task.upid] = task
            return task.upid
        }
    }
}

extension ServerConfig {
    /// The fixture server of demo mode (`-ChelateDemo`).
    static var demo: ServerConfig {
        var config = ServerConfig()
        config.id = DemoData.serverID
        config.name = "Homelab"
        config.host = "pve.demo.invalid"
        config.authMethod = .apiToken
        config.tokenUserID = "root@pam"
        config.tokenID = "demo"
        // A trusted self-signed certificate, so Settings shows a pinned fingerprint.
        config.pinnedFingerprint = CertificateFingerprint(bytes: (0..<32).map { UInt8(($0 * 37 + 11) % 256) })
        return config
    }
}
