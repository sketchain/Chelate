import Foundation
import PVEKit

/// Guest configs of demo mode that remember changes, so the 「选项」 and 「硬件」 pages show the
/// result of an edit: values set or deleted (pending on a running guest unless the key applies
/// at once), reverted, disks detached to `unusedN`, new volumes named, disks moved or grown.
final class DemoConfigStore: @unchecked Sendable {
    struct Entry {
        var value: String?
        var pending: String?
        var delete = false
    }

    private let lock = NSLock()
    private var configs: [String: [String: Entry]] = [:]
    private var digests: [String: Int] = [:]
    private var diskCounter: [String: Int] = [:]

    private func id(_ type: String, _ vmid: Int) -> String { "\(type)/\(vmid)" }

    private func isRunning(_ type: String, _ vmid: Int) -> Bool {
        (DemoData.guestStatus(type: type, vmid: vmid)?["status"] as? String) == "running"
    }

    /// Extra devices so every kind of row has something to show.
    private func extras(_ type: String, _ vmid: Int) -> [String: String] {
        switch (type, vmid) {
        case ("qemu", 100):
            return ["unused0": "local-zfs:vm-100-disk-2", "usb0": "spice", "serial0": "socket",
                    "rng0": "source=/dev/urandom", "hotplug": "network,disk,usb", "tablet": "1",
                    // Cloud-Init page: drive, user, hashed password, two keys, one static address.
                    "ide0": "local-zfs:vm-100-cloudinit,media=cdrom,size=4M", "ciuser": "debian",
                    "cipassword": "$5$demo$Yp4c2pXh0yQ6Z8wJbN1rLqT3uV7sK9mA0dF2gH5jE6i",
                    "sshkeys": "ssh-ed25519%20AAAAC3NzaC1lZDI1NTE5AAAAIK0wmN%2FCr3JXqmLW7u%2Bg9pTh7nxF1kzFxvG4bTUV2oMo%20admin%40macbook%0Assh-ed25519%20AAAAC3NzaC1lZDI1NTE5AAAAIHo1d3Ls7pV2QjUy9K4zr8m0bWxq6Yc1D2aE5fR7tN9b%20iphone",
                    "ipconfig0": "ip=10.0.0.20/24,gw=10.0.0.1,ip6=auto"]
        case ("qemu", 101):
            return ["tpmstate0": "local-zfs:vm-101-disk-2,size=4M,version=v2.0", "audio0": "device=ich9-intel-hda,driver=spice",
                    "vga": "qxl,memory=32", "machine": "pc-q35-9.2"]
        case ("lxc", 200):
            return ["mp0": "local-zfs:subvol-200-disk-1,mp=/etc/pihole,backup=1,size=2G", "nameserver": "1.1.1.1 9.9.9.9",
                    "searchdomain": "lan", "startup": "order=1,up=10", "console": "1", "tty": "2"]
        case ("lxc", 201):
            return ["mp0": "local-zfs:subvol-201-disk-1,mp=/srv/cache,backup=1,size=16G", "unused0": "local-zfs:subvol-201-disk-2",
                    "net1": "name=eth1,bridge=vmbr1,tag=20,ip=10.20.0.5/24,gw=10.20.0.1,type=veth",
                    "env": "CI=true\0RUNNER_OPTS=--jobs=4", "features": "nesting=1,keyctl=1"]
        default:
            return [:]
        }
    }

    /// Callers hold the lock.
    private func loaded(_ type: String, _ vmid: Int) -> [String: Entry] {
        let key = id(type, vmid)
        if let config = configs[key] { return config }
        var config: [String: Entry] = [:]
        for row in DemoData.pending(type: type, vmid: vmid) {
            guard let name = row["key"] as? String else { continue }
            config[name] = Entry(value: row["value"].map { "\($0)" }, pending: row["pending"].map { "\($0)" })
        }
        for (name, value) in extras(type, vmid) { config[name] = Entry(value: value) }
        configs[key] = config
        return config
    }

    func pending(type: String, vmid: Int) -> [[String: Any]] {
        lock.withLock {
            var rows: [[String: Any]] = loaded(type, vmid).sorted { $0.key < $1.key }.map { name, entry in
                var row: [String: Any] = ["key": name]
                if let value = entry.value { row["value"] = value }
                if let pending = entry.pending { row["pending"] = pending }
                if entry.delete { row["delete"] = 1 }
                return row
            }
            rows.append(["key": "digest", "value": digest(type, vmid)])
            return rows
        }
    }

    /// `GET …/config`: pending values applied.
    func config(type: String, vmid: Int) -> [String: Any] {
        lock.withLock {
            var result: [String: Any] = [:]
            for (name, entry) in loaded(type, vmid) where !entry.delete {
                if let value = entry.pending ?? entry.value { result[name] = value }
            }
            result["digest"] = digest(type, vmid)
            return result
        }
    }

    private func digest(_ type: String, _ vmid: Int) -> String {
        String(format: "%016llx", 0x0123_4567_89ab_cdef &+ (digests[id(type, vmid)] ?? 0))
    }

    /// Keys a running guest applies at once (the rest becomes pending).
    private func appliesAtOnce(_ type: String, _ key: String) -> Bool {
        let common: Set<String> = ["name", "onboot", "startup", "protection", "description", "tags", "lock"]
        if common.contains(key) { return true }
        if type == "lxc" {
            if ["cores", "cpulimit", "cpuunits", "memory", "swap", "hostname"].contains(key) { return true }
            if key.hasPrefix("net") || key.hasPrefix("unused") { return true }
            return false
        }
        if key.hasPrefix("unused") || key.hasPrefix("net") { return true }
        return DemoData.isHotpluggableDisk(key)
    }

    static func isCloudInitKey(_ key: String) -> Bool {
        key.hasPrefix("ci") || key.hasPrefix("ipconfig") || ["sshkeys", "searchdomain", "nameserver"].contains(key)
    }

    /// `PUT …/cloudinit`: the new image carries the pending Cloud-Init values.
    func regenerateCloudInit(type: String, vmid: Int) {
        lock.withLock {
            var config = loaded(type, vmid)
            for (name, entry) in config where Self.isCloudInitKey(name) {
                if entry.delete {
                    config[name] = nil
                } else if let pending = entry.pending {
                    config[name] = Entry(value: pending)
                }
            }
            configs[id(type, vmid)] = config
            digests[id(type, vmid), default: 0] += 1
        }
    }

    /// `PUT`/`POST …/config`.
    func update(type: String, vmid: Int, form: [String: String]) {
        lock.withLock {
            var config = loaded(type, vmid)
            let running = isRunning(type, vmid)
            let skip: Set<String> = ["delete", "revert", "digest", "background_delay", "skiplock", "force"]
            for name in (form["revert"] ?? "").split(separator: ",").map(String.init) {
                config[name]?.pending = nil
                config[name]?.delete = false
                if config[name]?.value == nil { config[name] = nil }
            }
            for name in (form["delete"] ?? "").split(separator: ",").map(String.init) {
                guard var entry = config[name] else { continue }
                if running && !appliesAtOnce(type, name) {
                    entry.delete = true
                    config[name] = entry
                } else {
                    config[name] = nil
                    // A detached disk becomes unused; unused disks are destroyed.
                    if let volume = entry.value?.split(separator: ",").first.map(String.init), isDetachable(type, name, volume: volume) {
                        let free = (0...255).first { config["unused\($0)"] == nil } ?? 0
                        config["unused\(free)"] = Entry(value: volume)
                    }
                }
            }
            for (name, raw) in form where !skip.contains(name) {
                let value = allocate(type: type, vmid: vmid, key: name, value: raw, config: &config)
                var entry = config[name] ?? Entry()
                // CD/DVD media changes apply at once.
                if running && !appliesAtOnce(type, name) && !raw.contains("media=cdrom") && entry.value != nil {
                    entry.pending = value
                    entry.delete = false
                } else {
                    entry.value = value
                    entry.pending = nil
                    entry.delete = false
                    // Attaching an unused volume removes its unused entry.
                    let volume = value.split(separator: ",").first.map(String.init) ?? value
                    for (other, otherEntry) in config where other.hasPrefix("unused") && otherEntry.value == volume {
                        config[other] = nil
                    }
                }
                config[name] = entry
            }
            configs[id(type, vmid)] = config
            digests[id(type, vmid), default: 0] += 1
        }
    }

    private func isDetachable(_ type: String, _ key: String, volume: String) -> Bool {
        guard volume.contains(":"), !volume.hasPrefix("/") else { return false }
        if type == "lxc" { return WizardKeys.matches(key, #"^mp\d+$"#) }
        return WizardKeys.matches(key, #"^(ide|sata|scsi|virtio)\d+$"#) && !volume.contains("iso/") && volume != "none" && volume != "cdrom"
            && !key.isEmpty
    }

    /// `storage:size` allocates a new volume (`local-zfs:vm-100-disk-3,…,size=32G`).
    private func allocate(type: String, vmid: Int, key: String, value: String, config: inout [String: Entry]) -> String {
        var list = PropertyList(value)
        guard let head = list.head, let colon = head.firstIndex(of: ":") else { return value }
        let storage = String(head[..<colon])
        let size = String(head[head.index(after: colon)...])
        guard let gib = Double(size), !size.contains("/") else { return value }
        let counter = (diskCounter[id(type, vmid)] ?? 4) + 1
        diskCounter[id(type, vmid)] = counter
        let prefix = type == "lxc" ? "subvol" : "vm"
        list.head = "\(storage):\(prefix)-\(vmid)-disk-\(counter)"
        if key.hasPrefix("efidisk") { list["size"] = "1M" }
        else if key.hasPrefix("tpmstate") { list["size"] = "4M" }
        else { list["size"] = WizardValidation.number(gib) + "G" }
        list["format"] = nil
        return list.string
    }

    /// `move_disk` / `move_volume`.
    func move(type: String, vmid: Int, key: String, storage: String, deleteSource: Bool) {
        lock.withLock {
            var config = loaded(type, vmid)
            guard var entry = config[key], let value = entry.value else { return }
            var list = PropertyList(value)
            guard let head = list.head, let colon = head.firstIndex(of: ":") else { return }
            let volname = String(head[head.index(after: colon)...])
            list.head = "\(storage):\(volname)"
            entry.value = list.string
            config[key] = entry
            if !deleteSource {
                let free = (0...255).first { config["unused\($0)"] == nil } ?? 0
                config["unused\(free)"] = Entry(value: head)
            }
            configs[id(type, vmid)] = config
            digests[id(type, vmid), default: 0] += 1
        }
    }

    /// `resize`: `+NG` or an absolute size.
    func resize(type: String, vmid: Int, disk: String, size: String) {
        lock.withLock {
            var config = loaded(type, vmid)
            guard var entry = config[disk], let value = entry.value else { return }
            var list = PropertyList(value)
            let current = DiskSize.bytes(ofDisk: value).map { $0 / 1_073_741_824 } ?? 0
            let number = Double(size.trimmingCharacters(in: CharacterSet(charactersIn: "+G"))) ?? 0
            let target = size.hasPrefix("+") ? current + number : number
            list["size"] = WizardValidation.number(target) + "G"
            entry.value = list.string
            config[disk] = entry
            configs[id(type, vmid)] = config
        }
    }
}

private enum WizardKeys {
    static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }
}

extension DemoData {
    /// Disks a running VM can attach or change without a restart (SCSI / VirtIO hotplug).
    static func isHotpluggableDisk(_ key: String) -> Bool {
        key.range(of: #"^(scsi|virtio)\d+$"#, options: .regularExpression) != nil
    }

    static func machineVersions() -> [[String: Any]] {
        ["9.2", "9.1", "9.0", "8.2", "8.1"].flatMap { version in
            [
                ["id": "pc-q35-\(version)", "type": "q35", "version": version],
                ["id": "pc-i440fx-\(version)", "type": "i440fx", "version": version],
            ]
        }
    }
}
