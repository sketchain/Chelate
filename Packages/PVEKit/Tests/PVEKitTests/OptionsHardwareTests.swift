import Foundation
import Testing
@testable import PVEKit

@Suite("Guest options and hardware")
struct OptionsHardwareTests {
    let endpoint = ServerEndpoint(host: "pve.example")

    func client(_ transport: MockTransport) -> PVEClient {
        let auth = AuthSession(mode: .apiToken(APIToken(userID: "root@pam", tokenID: "t", secret: "s")), endpoint: endpoint, transport: transport)
        return PVEClient(endpoint: endpoint, auth: auth, transport: transport)
    }

    func config(_ values: [String: String], pending: [String: String] = [:], deletes: Set<String> = [], type: GuestType = .qemu) -> GuestConfigState {
        var keys = Set(values.keys).union(pending.keys).union(deletes)
        keys.insert("digest")
        let entries = keys.map { key in
            PendingEntry(key: key, value: key == "digest" ? "abc" : values[key], pending: pending[key], delete: deletes.contains(key))
        }
        return GuestConfigState(type: type, pending: entries)
    }

    // MARK: Property strings and patches

    @Test func propertyListKeepsUnknownKeysAndOrder() {
        var list = PropertyList("local-lvm:vm-100-disk-0,size=32G,serial=ABC,discard=on")
        #expect(list.head == "local-lvm:vm-100-disk-0")
        list["discard"] = nil
        list["ssd"] = "1"
        list["size"] = "40G"
        #expect(list.string == "local-lvm:vm-100-disk-0,size=40G,serial=ABC,ssd=1")
        #expect(list.bool("ssd") == true)
        list.setBool("ssd", false, default: false)
        #expect(list["ssd"] == nil)
    }

    @Test func patchParameters() {
        var patch = ConfigPatch(digest: "d1")
        patch.set("onboot", true, default: false)
        patch.set("tablet", true, default: true)
        patch.set("name", "web")
        patch.set("startup", nil as String?)
        patch.setAllowingEmpty("boot", "")
        patch.revert("cores")
        let fields = Dictionary(patch.parameters, uniquingKeysWith: { _, last in last })
        #expect(fields["onboot"] == "1")
        #expect(fields["boot"] == "")
        #expect(fields["delete"] == "tablet,startup")
        #expect(fields["revert"] == "cores")
        #expect(fields["digest"] == "d1")
        #expect(fields["name"] == "web")
        patch.set("tablet", false, default: true)
        #expect(patch.deletes == ["startup"])
    }

    @Test func configStateReadsPendingValues() {
        let state = config(["memory": "2048", "net0": "virtio=AA:BB:CC:DD:EE:FF,bridge=vmbr0"], pending: ["memory": "4096", "net1": "e1000,bridge=vmbr1"], deletes: ["net0"])
        #expect(state.digest == "abc")
        #expect(state["memory"] == "4096")
        #expect(state.current("memory") == "2048")
        #expect(state.isPending("memory"))
        #expect(state["net0"] == nil)
        #expect(state.isPendingDelete("net0"))
        #expect(state.isPendingAdd("net1"))
        #expect(state.firstFree("net", in: 0...31) == "net2")
    }

    // MARK: Options

    @Test func startupOrder() {
        #expect(StartupOrder("order=2,up=30").display == "order=2,up=30")
        #expect(StartupOrder(nil).display == "order=any")
        #expect(StartupOrder(order: nil, up: 5, down: nil).string == "up=5")
        #expect(StartupOrder().string == nil)
    }

    @Test func bootOrderNewAndLegacy() {
        let state = config([
            "boot": "order=scsi0;ide2", "scsi0": "local:vm-100-disk-0,size=8G", "ide2": "none,media=cdrom",
            "net0": "virtio=AA:BB:CC:DD:EE:FF,bridge=vmbr0", "scsi1": "local:vm-100-cloudinit,media=cdrom", "usb0": "spice",
        ])
        let devices = BootOrder.devices(state)
        #expect(devices.map(\.key) == ["scsi0", "ide2", "net0"])
        #expect(devices.map(\.enabled) == [true, true, false])
        #expect(BootOrder.value(devices) == "order=scsi0;ide2")
        #expect(BootOrder.value(devices.map { var d = $0; d.enabled = false; return d }) == "")
        let legacy = config(["boot": "dcn", "scsi0": "local:vm-1-disk-0", "ide2": "none,media=cdrom", "net0": "virtio,bridge=vmbr0"])
        #expect(BootOrder.order(legacy) == ["ide2", "scsi0", "net0"])
        #expect(BootOrder.display(config(["boot": ""])) == nil)
        #expect(BootOrder.display(config([:])) == ["首个磁盘", "任意 CD-驱动器", "任意网络"])
    }

    @Test func hotplug() {
        #expect(HotplugFeatures(nil).string == "disk,network,usb")
        #expect(HotplugFeatures("1").features == HotplugFeatures.defaults)
        #expect(HotplugFeatures("0").display == "已禁用")
        var features = HotplugFeatures("disk,cloudinit")
        #expect(features.unknown == ["cloudinit"])
        features.features.insert("memory")
        #expect(features.string == "disk,memory,cloudinit")
        features = HotplugFeatures("0")
        #expect(features.string == "0")
    }

    @Test func agent() {
        var agent = AgentOptions("1,fstrim_cloned_disks=1,type=isa")
        #expect(agent.enabled && agent.fstrimClonedDisks && agent.freezeFS && agent.type == "isa")
        #expect(agent.display == "已启用, fstrim_cloned_disks: 已启用, type: ISA")
        agent.freezeFS = false
        #expect(agent.string == "1,fstrim_cloned_disks=1,freeze-fs=0,type=isa")
        #expect(AgentOptions("enabled=1,freeze-fs-on-backup=0").freezeFS == false)
        #expect(AgentOptions(nil).display == "默认 (已禁用)")
        #expect(AgentOptions("0").string == "0")
    }

    @Test func smbios() {
        var smbios = SMBIOS1("uuid=5b0f2a1e-1234-4abc-9def-0123456789ab")
        smbios.values["manufacturer"] = "QEMU"
        #expect(smbios.string == "uuid=5b0f2a1e-1234-4abc-9def-0123456789ab,manufacturer=UUVNVQ==,base64=1")
        let decoded = SMBIOS1(smbios.string)
        #expect(decoded.values["manufacturer"] == "QEMU")
        #expect(decoded.isValidUUID)
        #expect(!SMBIOS1("uuid=nope").isValidUUID)
    }

    @Test func optionRules() {
        #expect(VMOptionRules.isValidStartDate("now"))
        #expect(VMOptionRules.isValidStartDate("2006-06-17T16:01:21"))
        #expect(!VMOptionRules.isValidStartDate("17.06.2006"))
        #expect(VMOptionRules.ostypeDisplay("l26") == "Linux 7.x - 2.6 Kernel")
        #expect(VMOptionRules.ostypeDisplay("other") == "Other")
    }

    // MARK: Hardware

    @Test func deviceListing() {
        let state = config([
            "scsi0": "local-lvm:vm-100-disk-0,size=32G", "ide2": "local:iso/debian.iso,media=cdrom",
            "net0": "virtio=AA:BB:CC:DD:EE:FF,bridge=vmbr0", "efidisk0": "local-lvm:vm-100-disk-1,efitype=4m",
            "unused0": "local-lvm:vm-100-disk-9", "rng0": "source=/dev/urandom", "cores": "2",
        ], pending: ["net1": "e1000,bridge=vmbr0"], deletes: ["rng0"])
        let devices = VMHardware.devices(state)
        #expect(devices.map(\.key) == ["ide2", "scsi0", "net0", "net1", "efidisk0", "rng0", "unused0"])
        #expect(devices.first { $0.key == "ide2" }?.kind == .cdrom)
        #expect(devices.first { $0.key == "net1" }?.state == .added)
        #expect(devices.first { $0.key == "rng0" }?.state == .deleted)
        #expect(devices.first { $0.key == "unused0" }?.title == "未使用的磁盘 0")
        #expect(VMHardware.freeDevice(state, bus: .scsi) == 1)
    }

    @Test func driveOptionsKeepOtherKeys() {
        var drive = DriveOptions(key: "scsi0", value: "local-lvm:vm-100-disk-0,size=32G,serial=X1,iothread=1")
        #expect(drive.iothread)
        #expect(drive.backup)
        drive.discard = true
        drive.backup = false
        drive.skipReplication = true
        drive.cache = "writeback"
        drive.iothread = false
        drive.setNumber("mbps_rd", 100)
        #expect(drive.string == "local-lvm:vm-100-disk-0,size=32G,serial=X1,discard=on,backup=0,replicate=no,cache=writeback,mbps_rd=100")
    }

    @Test func cdDrive() {
        var cd = CDDrive("local:iso/debian.iso,media=cdrom,size=600M")
        #expect(cd.media == .iso && cd.isoStorage == "local" && cd.isoName == "debian.iso")
        cd.media = .none
        #expect(cd.string == "none,media=cdrom")
        cd.media = .iso
        cd.isoVolume = "nas:iso/win.iso"
        #expect(cd.string == "nas:iso/win.iso,media=cdrom")
        #expect(CDDrive("local:iso/a.iso,media=cdrom,size=1G").string == "local:iso/a.iso,media=cdrom,size=1G")
        #expect(CDDrive(nil).string == "none,media=cdrom")
    }

    @Test func netDevice() {
        var net = NetDevice("virtio=BC:24:11:00:00:01,bridge=vmbr0,firewall=1,tag=10,trunks=20;30")
        #expect(net.model == "virtio" && net.mac == "BC:24:11:00:00:01" && net.tag == 10 && net.firewall)
        net.model = "e1000"
        net.linkDown = true
        #expect(net.string == "e1000=BC:24:11:00:00:01,bridge=vmbr0,tag=10,firewall=1,link_down=1,trunks=20;30")
        let legacy = NetDevice("model=virtio,macaddr=AA:BB:CC:DD:EE:FF,bridge=vmbr1")
        #expect(legacy.model == "virtio" && legacy.mac == "AA:BB:CC:DD:EE:FF")
        var new = NetDevice(bridge: "vmbr0")
        #expect(new.string == "virtio,bridge=vmbr0,firewall=1")
        new.mac = "zz"
        #expect(!new.isValid)
    }

    @Test func displayAndMachine() {
        var vga = DisplaySetting("qxl,memory=32")
        #expect(vga.type == "qxl" && vga.memory == 32)
        vga.type = "serial0"
        #expect(vga.string == "serial0")
        #expect(vga.missingSerial(config([:])))
        #expect(DisplaySetting("").string == nil)
        #expect(VMHardware.vgaDisplay(config(["vga": "qxl,memory=32"])) == "SPICE (qxl,memory=32)")

        let machine = MachineSetting("pc-q35-8.1,viommu=virtio")
        #expect(machine.type == "q35" && machine.version == "pc-q35-8.1" && machine.viommu == "virtio")
        #expect(machine.string(arch: .x86_64) == "pc-q35-8.1,viommu=virtio")
        #expect(MachineSetting(type: "", viommu: "virtio").string(arch: .x86_64) == "pc,viommu=virtio")
        #expect(MachineSetting(type: "").string(arch: .x86_64) == nil)
        #expect(MachineSetting(type: "q35").string(arch: .x86_64) == "q35")
        #expect(VMHardware.machineDisplay(config(["ostype": "win11", "meta": "creation-qemu=9.2.0,ctime=1"])) == "pc-i440fx-9.2 （隐式）")
        #expect(VMHardware.machineDisplay(config(["ostype": "l26"])) == "默认 (i440fx)")
        #expect(VMHardware.maxUSB(config(["ostype": "l26"])) == 14)
        #expect(VMHardware.maxUSB(config(["ostype": "win7"])) == 5)
    }

    @Test func memoryAndProcessorDisplay() {
        #expect(VMHardware.memoryDisplay(config(["memory": "4096", "balloon": "2048"])) == "2.00 GiB/4.00 GiB")
        #expect(VMHardware.memoryDisplay(config(["memory": "2048", "balloon": "0"])) == "2.00 GiB [balloon=0]")
        #expect(VMHardware.processorDisplay(config(["cores": "4", "cpu": "host"])) == "4 (1 插槽, 4 核心) [host]")
    }

    @Test func deviceValues() {
        #expect(VMDeviceValue.efiDisk(storage: "local-lvm", format: nil, preEnrolledKeys: true) == "local-lvm:1,efitype=4m,pre-enrolled-keys=1")
        #expect(VMDeviceValue.tpmState(storage: "local", format: .qcow2, version: "v2.0") == "local:1,format=qcow2,version=v2.0")
        #expect(RNGSetting(nil).string == "source=/dev/urandom")
        var rng = RNGSetting("source=/dev/random,max_bytes=0,period=500")
        #expect(rng.maxBytes == nil && rng.period == 500)
        #expect(rng.string == "source=/dev/random,max_bytes=0,period=500")
        rng.maxBytes = 2048
        #expect(rng.string == "source=/dev/random,max_bytes=2048,period=500")
        #expect(AudioSetting(nil).string == "device=ich9-intel-hda,driver=spice")
    }

    // MARK: Requests

    @Test func requests() async throws {
        let transport = MockTransport()
        let api = client(transport)
        let guest = GuestRef(node: "pve", type: .qemu, vmid: 100)
        transport.enqueue(status: 200, body: #"{"data":"UPID:pve:1"}"#)
        let upid = try await api.removeDevice(guest, key: "unused0", asTask: true)
        #expect(upid == "UPID:pve:1")
        var request = transport.recorded.last!
        #expect(request.httpMethod == "POST")
        #expect(request.url!.path.hasSuffix("/nodes/pve/qemu/100/config"))
        #expect(request.formFields == ["delete": "unused0", "background_delay": "5"])

        transport.enqueue(status: 200, body: #"{"data":null}"#)
        try await api.removeDevice(guest, key: "net1", asTask: false)
        request = transport.recorded.last!
        #expect(request.httpMethod == "PUT")
        #expect(request.formFields == ["delete": "net1"])

        transport.enqueue(status: 200, body: #"{"data":"UPID:pve:2"}"#)
        _ = try await api.moveDisk(guest, disk: "scsi0", storage: "nas", format: .qcow2, deleteSource: true)
        request = transport.recorded.last!
        #expect(request.url!.path.hasSuffix("/move_disk"))
        #expect(request.formFields == ["disk": "scsi0", "storage": "nas", "format": "qcow2", "delete": "1"])

        var patch = ConfigPatch(digest: "abc")
        patch.set("ide2", "none,media=cdrom")
        transport.enqueue(status: 200, body: #"{"data":null}"#)
        _ = try await api.updateDiskConfig(guest, patch)
        request = transport.recorded.last!
        #expect(request.httpMethod == "POST")
        #expect(request.formFields == ["ide2": "none,media=cdrom", "background_delay": "5", "digest": "abc"])
    }
}
