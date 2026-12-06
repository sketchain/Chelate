import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// 「上传」 of a storage (`window/UploadToStorage.js`, pve-storage `upload`) and removing content
// (`proxmoxStdRemoveButton` in `storage/ContentView.js`, pve-storage `Content.pm` delete).

public enum StorageUpload {
    /// Content types the app uploads (the WebUI also uploads `import` images).
    public static let uploadable: [StorageContentType] = [.iso, .vztmpl]

    /// Accepted file name endings (`acceptedExtensions`).
    public static func extensions(_ content: StorageContentType) -> [String] {
        switch content {
        case .iso: return [".iso", ".img"]
        case .vztmpl: return [".tar.gz", ".tar.xz", ".tar.zst"]
        default: return []
        }
    }

    /// The name has one of the endings (case-insensitive) and something before it, without `/`.
    public static func isValidFileName(_ name: String, content: StorageContentType) -> Bool {
        let lower = name.lowercased()
        guard !name.contains("/"), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return extensions(content).contains { lower.hasSuffix($0) && lower.count > $0.count }
    }

    /// The content type a picked file belongs to, from its name.
    public static func content(forFileName name: String, among types: [StorageContentType]) -> StorageContentType? {
        types.first { isValidFileName(name, content: $0) }
    }

    /// Checksums are hex digests of the algorithm's length.
    public static func isValidChecksum(_ value: String, algorithm: ChecksumAlgorithm) -> Bool {
        let length: Int
        switch algorithm {
        case .md5: length = 32
        case .sha1: length = 40
        case .sha224: length = 56
        case .sha256: length = 64
        case .sha384: length = 96
        case .sha512: length = 128
        }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return trimmed.count == length && trimmed.allSatisfy(\.isHexDigit)
    }
}

/// Parameters of `POST /nodes/{node}/storage/{storage}/upload`.
public struct StorageUploadRequest: Sendable, Hashable {
    public var node: String
    public var storage: String
    public var content: StorageContentType
    public var fileName: String
    public var checksumAlgorithm: ChecksumAlgorithm?
    public var checksum: String

    public init(node: String, storage: String, content: StorageContentType, fileName: String, checksumAlgorithm: ChecksumAlgorithm? = nil, checksum: String = "") {
        self.node = node
        self.storage = storage
        self.content = content
        self.fileName = fileName
        self.checksumAlgorithm = checksumAlgorithm
        self.checksum = checksum
    }

    public var path: String { PathBuilder.path("nodes", node, "storage", storage, "upload") }

    /// Text fields in the WebUI's order (`content`, then the checksum pair); the file goes last.
    public var fields: [(String, String)] {
        var result = [("content", content.rawValue)]
        if let checksumAlgorithm {
            result.append(("checksum-algorithm", checksumAlgorithm.rawValue))
            result.append(("checksum", checksum.trimmingCharacters(in: .whitespaces)))
        }
        return result
    }

    /// Problems in display order; empty when valid.
    public var problems: [String] {
        var result: [String] = []
        if !StorageUpload.isValidFileName(fileName, content: content) {
            result.append("文件扩展名不对，应为 \(StorageUpload.extensions(content).joined(separator: "、"))。")
        }
        if let checksumAlgorithm, !StorageUpload.isValidChecksum(checksum, algorithm: checksumAlgorithm) {
            result.append("校验和应为 \(checksumAlgorithm.rawValue) 的十六进制摘要。")
        }
        return result
    }
}

/// A `multipart/form-data` body written to a file, so a multi-gigabyte ISO is never held in memory.
public struct MultipartBody: Sendable {
    public let boundary: String

    public init(boundary: String = "chelate-" + UUID().uuidString) {
        self.boundary = boundary
    }

    public var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    /// Writes the fields, then `source` as the part `fileField` named `fileName`. Returns the
    /// body length.
    @discardableResult
    public func write(to destination: URL, fields: [(String, String)], fileField: String, fileName: String, source: URL, chunkSize: Int = 1 << 20) throws -> Int64 {
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }

        var length: Int64 = 0
        func emit(_ string: String) throws {
            let data = Data(string.utf8)
            try output.write(contentsOf: data)
            length += Int64(data.count)
        }
        for (name, value) in fields {
            try emit("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(Self.escape(name))\"\r\n\r\n\(value)\r\n")
        }
        try emit("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(Self.escape(fileField))\"; filename=\"\(Self.escape(fileName))\"\r\nContent-Type: application/octet-stream\r\n\r\n")
        while let chunk = try input.read(upToCount: chunkSize), !chunk.isEmpty {
            try output.write(contentsOf: chunk)
            length += Int64(chunk.count)
        }
        try emit("\r\n--\(boundary)--\r\n")
        return length
    }

    /// Quotes and line breaks can't appear inside a quoted header parameter.
    static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "\"", with: "%22").replacingOccurrences(of: "\r", with: "%0D").replacingOccurrences(of: "\n", with: "%0A")
    }
}

// MARK: Requests

extension PVEClient {
    /// Uploads `file` (`POST …/upload`) and returns the UPID of the task that moves it into the
    /// storage. The body is staged in a temporary file and removed afterwards. Cancelling the calling task aborts the upload.
    public func upload(_ upload: StorageUploadRequest, file: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> String {
        let body = MultipartBody()
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(UUID().uuidString).multipart")
        defer { try? FileManager.default.removeItem(at: staged) }
        try body.write(to: staged, fields: upload.fields, fileField: "filename", fileName: upload.fileName, source: file)
        try Task.checkCancellation()

        func attempt() async throws -> String {
            var request = RequestFactory.make(endpoint: endpoint, method: .post, path: upload.path, query: [], form: nil,
                                              headers: try await auth.headers(isWrite: true))
            request.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
            let (data, response) = try await transport.upload(request, fromFile: staged, progress: progress)
            return try ResponseDecoding.decode(String.self, data: data, response: response)
        }
        do {
            return try await attempt()
        } catch PVEError.unauthorized(let message) {
            guard !auth.usesAPIToken else { throw PVEError.unauthorized(message: message) }
            await auth.invalidateTicket()
            return try await attempt()
        }
    }

    /// Removes a storage entry (`DELETE …/content/{volume}?delay=5`, like the WebUI's button):
    /// the server waits up to 5 s for the removal task. Returns its UPID when it is still running.
    public func deleteContent(node: String, storage: String, volid: String) async throws -> String? {
        let path = PathBuilder.path("nodes", node, "storage", storage, "content", volid)
        return try await request(.delete, path, query: [URLQueryItem(name: "delay", value: "5")], as: String?.self)
    }
}

extension StorageContentItem {
    /// What 「删除」 needs on the server: Datastore.Allocate, or for a backup that belongs to a
    /// guest Datastore.AllocateSpace plus VM.Backup on that guest.
    public var deleteRequirements: [[PermissionNeed]] {
        let storagePath = "/storage/\(volid.split(separator: ":").first.map(String.init) ?? "")"
        var options = [[PermissionNeed(.datastoreAllocate, on: storagePath)]]
        if contentType == .backup, let vmid {
            options.append([PermissionNeed(.datastoreAllocateSpace, on: storagePath), PermissionNeed(.vmBackup, on: "/vms/\(vmid)")])
        }
        return options
    }

    /// Images and container volumes are removed from the guest's hardware page (the WebUI's
    /// image view only offers removal when the owning guest no longer exists).
    public var isDeletableHere: Bool {
        guard !isProtected else { return false }
        switch contentType {
        case .iso, .vztmpl, .backup, .snippets, .import: return true
        default: return false
        }
    }
}
