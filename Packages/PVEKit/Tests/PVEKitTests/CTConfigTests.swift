import Foundation
import Testing
@testable import PVEKit

@Suite("Container options and resources")
struct CTConfigTests {
    func config(_ values: [String: String], pending: [String: String] = [:], deletes: Set<String> = []) -> GuestConfigState {
        var keys = Set(values.keys).union(pending.keys).union(deletes)
        keys.insert("digest")
        let entries = keys.map { key in
            PendingEntry(key: key, value: key == "digest" ? "abc" : values[key], pending: pending[key], delete: deletes.contains(key))
        }
        return GuestConfigState(type: .lxc, pending: entries)
    }

    @Test func featuresKeepUnknownKeys() {
        var features = CTFeatures("nesting=1,force_rw_sys=1,mount=nfs;ext4")
        #expect(features.nesting)
        #expect(features.nfs)
        #expect(!features.cifs)
        features.cifs = true
        features.nfs = false
        features.keyctl = true
        #expect(features.string == "nesting=1,force_rw_sys=1,mount=ext4;cifs,keyctl=1")
        var empty = CTFeatures(nil)
        #expect(empty.string == nil)
        empty.nesting = true
        empty.nesting = false
        #expect(empty.string == nil)

        let old = CTFeatures("nesting=1,keyctl=1")
        var onlyNesting = old
        onlyNesting.nesting = false
        #expect(CTFeatures.allowedForNonRoot(old, onlyNesting, unprivileged: true))
        #expect(!CTFeatures.allowedForNonRoot(old, onlyNesting, unprivileged: false))
        var fuse = old
        fuse.fuse = true
        #expect(!CTFeatures.allowedForNonRoot(old, fuse, unprivileged: true))
    }

    @Test func envSplitsAtFirstEquals() {
        let vars = CTEnvVariable.parse("A=1\0OPTS=a=b\0EMPTY=")
        #expect(vars.map(\.name) == ["A", "OPTS", "EMPTY"])
        #expect(vars[1].value == "a=b")
        #expect(CTEnvVariable.string(vars) == "A=1\0OPTS=a=b\0EMPTY=")
        #expect(CTEnvVariable.string([CTEnvVariable(name: " ", value: "")]) == nil)
        #expect(CTEnvVariable.display("A=1\0B=2") == "A=1 B=2")
        #expect(!CTEnvVariable(name: "MY-VAR", value: "1").isValidName)
        #expect(CTEnvVariable(name: "MY_VAR", value: "1").isValidName)
        #expect(!CTEnvVariable(name: "", value: "x").isValidName)
    }

    @Test func optionRules() {
        #expect(CTOptionRules.isValidEntrypoint("/sbin/init --x\targ"))
        #expect(!CTOptionRules.isValidEntrypoint("a\nb"))
        #expect(CTOptionRules.normalizeNameservers("1.1.1.1, 8.8.8.8;fe80::1%eth0") == "1.1.1.1 8.8.8.8 fe80::1%eth0")
        #expect(CTOptionRules.isValidNameservers("1.1.1.1, fe80::1%eth0"))
        #expect(!CTOptionRules.isValidNameservers("1.1.1"))
        #expect(CTOptionRules.isValidSearchDomains("example.com lan"))
    }

    @Test func volumesAndDisplays() {
        let state = config([
            "rootfs": "local-lvm:vm-101-disk-0,size=8G",
            "mp1": "local-lvm:vm-101-disk-1,mp=/data,backup=1,size=32G",
            "mp0": "/srv/share,mp=/share",
            "unused0": "local-lvm:vm-101-disk-2",
            "dev0": "/dev/dri/renderD128,gid=104",
            "cores": "2", "cpulimit": "1.5", "memory": "2048",
        ], pending: ["mp2": "local-lvm:vm-101-disk-3,mp=/new"], deletes: ["mp1"])
        let volumes = CTResources.volumes(state)
        #expect(volumes.map(\.key) == ["rootfs", "mp0", "mp1", "mp2", "unused0", "dev0"])
        #expect(volumes[1].isVolumeType == false)
        #expect(volumes[2].state == .deleted)
        #expect(volumes[3].state == .added)
        #expect(volumes[4].title == "未使用的磁盘 0")
        #expect(CTResources.coresDisplay(state) == "2 [cpulimit=1.5]")
        #expect(CTResources.coresDisplay(config([:])) == "无限制")
        #expect(CTResources.mibDisplay("2048", default: 512) == ByteFormat.string(2048 * 1024 * 1024))
    }

    @Test func mountPointEditKeepsSize() {
        var mp = CTMountPoint(key: "mp0", value: "local-lvm:vm-101-disk-1,mp=/data,backup=1,size=32G,shared=1")
        #expect(mp.path == "/data")
        #expect(mp.backup)
        mp.backup = false
        mp.skipReplication = true
        mp.acl = false
        mp.mountOptions = ["noatime", "nodev"]
        #expect(mp.string == "local-lvm:vm-101-disk-1,mp=/data,size=32G,shared=1,replicate=0,acl=0,mountoptions=noatime;nodev")
        #expect(mp.size == "32G")
        var attach = CTMountPoint(attaching: "local-lvm:vm-101-disk-2")
        #expect(!attach.isValid)
        attach.path = " /mnt/x "
        #expect(attach.string == "local-lvm:vm-101-disk-2,backup=1,mp=/mnt/x")
        #expect(CTMountPoint(key: "rootfs", value: "volume=local:1/x.raw,size=4G").volume == "local:1/x.raw")
    }

    @Test func networkKeepsTrunks() {
        var net = CTNetDevice("name=eth0,bridge=vmbr0,hwaddr=BC:24:11:00:00:01,ip=dhcp,trunks=10;20,type=veth")
        #expect(net.mode4 == .dhcp)
        #expect(net.ip == "")
        net.mode4 = .static
        net.ip = "10.0.0.5/24"
        net.gateway = "10.0.0.1"
        net.mode6 = .auto
        net.tag = 5
        #expect(net.string == "name=eth0,bridge=vmbr0,hwaddr=BC:24:11:00:00:01,trunks=10;20,type=veth,ip=10.0.0.5/24,gw=10.0.0.1,ip6=auto,tag=5")
        #expect(net.problems(otherNames: ["eth1"]).isEmpty)
        #expect(net.problems(otherNames: ["eth0"]) == ["接口名称已被使用。"])
        net.hostManaged = true
        #expect(net.problems(otherNames: []).contains("主机管理的网络不支持 SLAAC。"))
        let fresh = CTNetDevice(name: "eth1", bridge: "vmbr0")
        #expect(fresh.string == "name=eth1,bridge=vmbr0,firewall=1")
        #expect(CTNetDevice("name=eth0,ip=manual,ip6=10::1/64").addressDisplay == "ip: manual\n10::1/64")
        var bad = CTNetDevice(name: "e th", bridge: "")
        bad.ip = "10.0.0.5"
        #expect(bad.problems(otherNames: []).count == 3)
    }

    @Test func moveVolumeRequest() async throws {
        let transport = MockTransport()
        let endpoint = ServerEndpoint(host: "pve.example")
        let auth = AuthSession(mode: .apiToken(APIToken(userID: "root@pam", tokenID: "t", secret: "s")), endpoint: endpoint, transport: transport)
        let api = PVEClient(endpoint: endpoint, auth: auth, transport: transport)
        transport.enqueue(status: 200, body: #"{"data":"UPID:pve:3"}"#)
        let upid = try await api.moveVolume(GuestRef(node: "pve", type: .lxc, vmid: 101), volume: "mp0", storage: "nas", deleteSource: false)
        #expect(upid == "UPID:pve:3")
        let request = transport.recorded.last!
        #expect(request.url!.path.hasSuffix("/nodes/pve/lxc/101/move_volume"))
        #expect(request.formFields == ["volume": "mp0", "storage": "nas"])
    }
}
