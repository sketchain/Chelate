import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import PVEKit

@Suite("Cloud-Init, storage upload and content removal")
struct CloudInitUploadTests {
    let endpoint = ServerEndpoint(host: "pve.example")

    func client(_ transport: MockTransport) -> PVEClient {
        let auth = AuthSession(mode: .apiToken(APIToken(userID: "root@pam", tokenID: "t", secret: "s")), endpoint: endpoint, transport: transport)
        return PVEClient(endpoint: endpoint, auth: auth, transport: transport)
    }

    func config(_ values: [String: String], pending: [String: String] = [:]) -> GuestConfigState {
        var keys = Set(values.keys).union(pending.keys)
        keys.insert("digest")
        let entries = keys.map { key in
            PendingEntry(key: key, value: key == "digest" ? "abc" : values[key], pending: pending[key], delete: false)
        }
        return GuestConfigState(type: .qemu, pending: entries)
    }

    // MARK: ipconfig

    @Test func ipConfigParsesModes() {
        let dhcp = CloudInitIPConfig("ip=dhcp,ip6=auto")
        #expect(dhcp.mode4 == .dhcp && dhcp.ip.isEmpty)
        #expect(dhcp.mode6 == .auto && dhcp.ip6.isEmpty)

        let fixed = CloudInitIPConfig("ip=192.168.1.10/24,gw=192.168.1.1,ip6=dhcp")
        #expect(fixed.mode4 == .static && fixed.ip == "192.168.1.10/24" && fixed.gateway == "192.168.1.1")
        #expect(fixed.mode6 == .dhcp)

        let empty = CloudInitIPConfig(nil)
        #expect(empty.mode4 == .static && empty.mode6 == .static && empty.string.isEmpty)
    }

    @Test func ipConfigPrintsLikeTheWebUI() {
        var config = CloudInitIPConfig()
        config.ip = " 10.0.0.5/8 "
        config.gateway = "10.0.0.1"
        config.mode6 = .auto
        config.gateway6 = "fe80::1" // ignored outside static mode
        #expect(config.string == "ip=10.0.0.5/8,gw=10.0.0.1,ip6=auto")

        config.mode4 = .dhcp
        #expect(config.string == "ip=dhcp,ip6=auto")

        var patch = ConfigPatch(digest: "abc")
        CloudInitIPConfig().apply(key: "ipconfig0", to: &patch)
        #expect(patch.parameters.contains { $0 == ("delete", "ipconfig0") })

        var set = ConfigPatch(digest: "abc")
        config.apply(key: "ipconfig1", to: &set)
        #expect(set.parameters.contains { $0 == ("ipconfig1", "ip=dhcp,ip6=auto") })
    }

    @Test func ipConfigValidation() {
        var config = CloudInitIPConfig()
        config.ip = "192.168.1.10"
        config.gateway = "nope"
        config.ip6 = "2001:db8::5/64"
        config.gateway6 = "2001:db8::1"
        #expect(config.problems == ["IPv4 地址需要 CIDR 格式，例如 192.168.1.10/24。", "IPv4 网关格式不正确。"])
        config.mode4 = .dhcp
        #expect(config.problems.isEmpty)
    }

    // MARK: SSH keys

    @Test func sshKeysRoundTripThroughURLEncoding() {
        let text = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGx alice@laptop\nssh-rsa AAAAB3Nza+/= bob"
        let encoded = CloudInitSSHKeys.encode(text)
        #expect(encoded == "ssh-ed25519%20AAAAC3NzaC1lZDI1NTE5AAAAIGx%20alice%40laptop%0Assh-rsa%20AAAAB3Nza%2B%2F%3D%20bob")
        #expect(CloudInitSSHKeys.decode(encoded) == text)
        #expect(CloudInitSSHKeys.normalized("  \r\n\(text)\r\n\n ") == text)
        #expect(CloudInitSSHKeys.normalized(" \n ") == nil)
    }

    @Test func sshKeyDisplayAndValidation() {
        let keys = "ssh-ed25519 AAAAC3Nza alice@laptop\nno-pty,command=\"echo hi\" ssh-rsa AAAAB3 deploy key\nssh-ed25519 AAAAC3Nzb\n"
        #expect(CloudInitSSHKeys.display(CloudInitSSHKeys.encode(keys)) == ["alice@laptop", "deploy key（带选项）", "ssh-ed25519"])
        #expect(CloudInitSSHKeys.invalidLines("ssh-ed25519 AAAA a\n\nhello world\n") == [3])
        #expect(CloudInitSSHKeys.display(nil).isEmpty)
    }

    // MARK: Panel rows

    @Test func cloudInitDriveAndInterfaces() {
        let state = config([
            "scsi0": "local-lvm:vm-100-disk-0,size=32G",
            "ide2": "local-lvm:vm-100-cloudinit,media=cdrom",
            "net0": "virtio=BC:24:11:00:00:01,bridge=vmbr0",
            "net2": "virtio=BC:24:11:00:00:02,bridge=vmbr1",
            "ipconfig5": "ip=dhcp",
            "ciupgrade": "0",
            "cipassword": "**********",
        ])
        #expect(CloudInit.drive(state, vmid: 100)?.key == "ide2")
        #expect(CloudInit.drive(state, vmid: 101) == nil)
        #expect(CloudInit.interfaces(state) == [0, 2, 5])
        #expect(!CloudInit.upgrade(state))
        #expect(CloudInit.canRemove("cipassword", config: state))
        #expect(!CloudInit.canRemove("ciuser", config: state))
        #expect(CloudInit.canRemove("ipconfig5", config: state))
        #expect(!CloudInit.canRemove("ipconfig0", config: state))
        #expect(CloudInit.privilege(for: "sshkeys") == .vmConfigCloudinit)
        #expect(CloudInit.privilege(for: "ipconfig0") == .vmConfigNetwork)
        #expect(CloudInit.privilege(for: "nameserver") == .vmConfigNetwork)
        #expect(CloudInit.upgrade(config([:])))
    }

    @Test func regenerateUsesPut() async throws {
        let transport = MockTransport()
        transport.enqueue(status: 200, body: #"{"data":null}"#)
        try await client(transport).regenerateCloudInit(GuestRef(node: "pve", type: .qemu, vmid: 100))
        let request = try #require(transport.recorded.first)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path == "/api2/json/nodes/pve/qemu/100/cloudinit")
    }

    // MARK: Upload

    @Test func uploadFileNameRules() {
        #expect(StorageUpload.isValidFileName("debian.ISO", content: .iso))
        #expect(StorageUpload.isValidFileName("disk.img", content: .iso))
        #expect(!StorageUpload.isValidFileName(".iso", content: .iso))
        #expect(!StorageUpload.isValidFileName("a/b.iso", content: .iso))
        #expect(StorageUpload.isValidFileName("alpine-3.22.tar.xz", content: .vztmpl))
        #expect(!StorageUpload.isValidFileName("alpine.tar", content: .vztmpl))
        #expect(StorageUpload.content(forFileName: "x.tar.zst", among: [.iso, .vztmpl]) == .vztmpl)
        #expect(StorageUpload.content(forFileName: "x.zip", among: [.iso, .vztmpl]) == nil)
        #expect(StorageUpload.isValidChecksum(String(repeating: "a", count: 64), algorithm: .sha256))
        #expect(!StorageUpload.isValidChecksum(String(repeating: "g", count: 64), algorithm: .sha256))
    }

    @Test func uploadRequestFieldsAndProblems() {
        var request = StorageUploadRequest(node: "pve", storage: "local", content: .iso, fileName: "debian.iso")
        #expect(request.fields.map(\.0) == ["content"])
        #expect(request.problems.isEmpty)
        request.checksumAlgorithm = .md5
        request.checksum = " abc "
        #expect(request.fields.map(\.0) == ["content", "checksum-algorithm", "checksum"])
        #expect(request.fields.last?.1 == "abc")
        #expect(request.problems == ["校验和应为 md5 的十六进制摘要。"])
        request.fileName = "debian.tar"
        #expect(request.problems.first == "文件扩展名不对，应为 .iso、.img。")
        #expect(request.path == "/nodes/pve/storage/local/upload")
    }

    @Test func multipartBodyStreamsTheFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("in.iso")
        try Data("0123456789".utf8).write(to: source)
        let destination = dir.appendingPathComponent("body")
        let body = MultipartBody(boundary: "B")
        let length = try body.write(to: destination, fields: [("content", "iso")], fileField: "filename", fileName: "my \"file\".iso", source: source, chunkSize: 3)
        let text = try String(contentsOf: destination, encoding: .utf8)
        let expected = "--B\r\nContent-Disposition: form-data; name=\"content\"\r\n\r\niso\r\n"
            + "--B\r\nContent-Disposition: form-data; name=\"filename\"; filename=\"my %22file%22.iso\"\r\nContent-Type: application/octet-stream\r\n\r\n"
            + "0123456789\r\n--B--\r\n"
        #expect(text == expected)
        #expect(length == Int64(expected.utf8.count))
        #expect(body.contentType == "multipart/form-data; boundary=B")
    }

    @Test func uploadPostsMultipartAndReturnsUPID() async throws {
        let transport = MockTransport()
        transport.enqueue(status: 200, body: #"{"data":"UPID:pve:1:2:3:imgcopy::root@pam:"}"#)
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).iso")
        try Data("ISO".utf8).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let progress = ProgressBox()
        let upid = try await client(transport).upload(StorageUploadRequest(node: "pve", storage: "local", content: .iso, fileName: "a.iso"), file: source) { sent, total in
            progress.record(sent, total)
        }
        #expect(upid == "UPID:pve:1:2:3:imgcopy::root@pam:")
        let request = try #require(transport.recorded.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api2/json/nodes/pve/storage/local/upload")
        #expect(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=chelate-") == true)
        let body = String(data: try #require(request.httpBody), encoding: .utf8) ?? ""
        #expect(body.contains("name=\"content\"\r\n\r\niso\r\n"))
        #expect(body.contains("filename=\"a.iso\""))
        #expect(body.contains("\r\n\r\nISO\r\n"))
        #expect(progress.last?.0 == progress.last?.1)
    }

    @Test func deleteContentWaitsLikeTheWebUI() async throws {
        let transport = MockTransport()
        transport.enqueue(status: 200, body: #"{"data":null}"#)
        let upid = try await client(transport).deleteContent(node: "pve", storage: "local", volid: "local:iso/debian.iso")
        #expect(upid == nil)
        let request = try #require(transport.recorded.first)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.query == "delay=5")
        #expect(request.url?.absoluteString.contains("/nodes/pve/storage/local/content/local%3Aiso%2Fdebian.iso") == true)
    }

    @Test func deleteRequirements() throws {
        let data = Data(#"[{"volid":"local:backup/vzdump-qemu-100-2026_11_30-01_00_00.vma.zst","content":"backup","vmid":100,"size":1},{"volid":"local:iso/a.iso","content":"iso","size":1},{"volid":"local-lvm:vm-100-disk-0","content":"images","vmid":100,"size":1},{"volid":"local:iso/b.iso","content":"iso","size":1,"protected":1}]"#.utf8)
        let items = try JSONDecoder().decode([StorageContentItem].self, from: data)
        #expect(items[0].deleteRequirements == [
            [PermissionNeed(.datastoreAllocate, on: "/storage/local")],
            [PermissionNeed(.datastoreAllocateSpace, on: "/storage/local"), PermissionNeed(.vmBackup, on: "/vms/100")],
        ])
        #expect(items[1].deleteRequirements == [[PermissionNeed(.datastoreAllocate, on: "/storage/local")]])
        #expect(items[0].isDeletableHere && items[1].isDeletableHere)
        #expect(!items[2].isDeletableHere)
        #expect(!items[3].isDeletableHere)
    }
}

final class ProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(Int64, Int64)] = []
    func record(_ sent: Int64, _ total: Int64) { lock.withLock { values.append((sent, total)) } }
    var last: (Int64, Int64)? { lock.withLock { values.last } }
}
