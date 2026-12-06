import PVEKit
import SwiftUI
import UniformTypeIdentifiers

/// Bytes sent so far, written from the upload's delegate thread.
@MainActor @Observable
final class UploadProgressState {
    var sent: Int64 = 0
    var total: Int64 = 0

    var fraction: Double { total > 0 ? min(Double(sent) / Double(total), 1) : 0 }
}

/// 「上传」 (`window/UploadToStorage.js`): a file from the phone into an ISO or CT template storage,
/// with progress and a cancel that asks first.
struct StorageUploadView: View {
    let connection: ServerConnection
    let node: String
    let storage: String
    /// Among ISO and CT template, the types this storage accepts.
    let contentTypes: [StorageContentType]
    let onStarted: (TrackedTask) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var file: URL?
    @State private var fileSize: Int64?
    @State private var content: StorageContentType = .iso
    @State private var fileName = ""
    @State private var checksumAlgorithm: ChecksumAlgorithm?
    @State private var checksum = ""
    @State private var picking = false
    @State private var uploadTask: Task<Void, Never>?
    @State private var progress = UploadProgressState()
    @State private var confirmStop = false
    @State private var confirmDiscard = false
    @State private var errorMessage: String?

    private var uploading: Bool { uploadTask != nil }

    private var request: StorageUploadRequest {
        StorageUploadRequest(node: node, storage: storage, content: content,
                             fileName: fileName.trimmingCharacters(in: .whitespaces),
                             checksumAlgorithm: checksumAlgorithm, checksum: checksum)
    }

    private var problems: [String] {
        guard file != nil, !fileName.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        var list = request.problems
        if checksumAlgorithm != nil && checksum.trimmingCharacters(in: .whitespaces).isEmpty {
            list.removeAll { $0.hasPrefix("校验和") }
        }
        return list
    }

    private var canStart: Bool {
        file != nil && !fileName.trimmingCharacters(in: .whitespaces).isEmpty && request.problems.isEmpty && !uploading
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        pick()
                    } label: {
                        Label(file == nil ? "选择文件…" : "换一个文件…", systemImage: "doc.badge.plus")
                    }
                    .disabled(uploading)
                    .accessibilityIdentifier("upload-pick")
                    if file != nil {
                        LabeledContent("大小") {
                            Text(verbatim: Format.bytes(fileSize.map(Double.init)))
                                .monospacedDigit()
                        }
                    }
                } header: {
                    Text("文件")
                } footer: {
                    Text("文件先完整传到服务器的 /var/tmp，再移到存储里，服务器上要留出同样大的空间。")
                }
                if file != nil {
                    Section {
                        if contentTypes.count > 1 {
                            Picker("内容类型", selection: $content) {
                                ForEach(contentTypes, id: \.self) { type in
                                    Text(verbatim: Names.storageContent(type.rawValue)).tag(type)
                                }
                            }
                            .disabled(uploading)
                            .accessibilityIdentifier("upload-content")
                        }
                        TextField("文件名", text: $fileName)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .disabled(uploading)
                            .accessibilityIdentifier("upload-filename")
                    } footer: {
                        if let problem = problems.first(where: { !$0.hasPrefix("校验和") }) {
                            Text(verbatim: problem).foregroundStyle(.red)
                        } else {
                            Text(verbatim: String(localized: "可用的扩展名：\(StorageUpload.extensions(content).joined(separator: "、"))"))
                        }
                    }
                    Section {
                        Picker("校验算法", selection: $checksumAlgorithm) {
                            Text("不校验").tag(ChecksumAlgorithm?.none)
                            ForEach(ChecksumAlgorithm.allCases) { algorithm in
                                Text(verbatim: algorithm.rawValue.uppercased()).tag(Optional(algorithm))
                            }
                        }
                        .disabled(uploading)
                        .accessibilityIdentifier("upload-checksum-algorithm")
                        if checksumAlgorithm != nil {
                            TextField("校验和", text: $checksum, axis: .vertical)
                                .font(.system(.body, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .lineLimit(1...4)
                                .disabled(uploading)
                                .accessibilityIdentifier("upload-checksum")
                        }
                    } header: {
                        Text("校验和")
                    } footer: {
                        if let problem = problems.first(where: { $0.hasPrefix("校验和") }) {
                            Text(verbatim: problem).foregroundStyle(.red)
                        } else {
                            Text("填写后服务器会在收到文件后核对，不一致就不保存。")
                        }
                    }
                }
                if uploading {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            ProgressView(value: progress.fraction)
                            HStack {
                                Text(verbatim: "\(Format.bytes(Double(progress.sent))) / \(Format.bytes(Double(progress.total)))")
                                Spacer()
                                Text(verbatim: Format.percent(progress.fraction))
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("upload-progress")
                        Button("停止上传", role: .destructive) { confirmStop = true }
                            .accessibilityIdentifier("upload-stop")
                    } header: {
                        Text("正在上传")
                    } footer: {
                        Text("上传期间请停留在此页面。")
                    }
                }
            }
            .navigationTitle("上传到 \(storage)")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(uploading || file != nil)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if uploading { confirmStop = true } else if file != nil { confirmDiscard = true } else { dismiss() }
                    }
                    .accessibilityIdentifier("upload-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if uploading {
                        ProgressView()
                    } else {
                        Button("上传") { start() }
                            .disabled(!canStart)
                            .accessibilityIdentifier("upload-start")
                    }
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { result in
                if case .success(let url) = result { choose(url) }
            }
            .alert("停止上传？", isPresented: $confirmStop) {
                Button("继续上传", role: .cancel) {}
                Button("停止上传", role: .destructive) {
                    uploadTask?.cancel()
                }
            } message: {
                Text("已经传过去的部分会被丢弃，下次要从头开始。")
            }
            .alert("放弃上传？", isPresented: $confirmDiscard) {
                Button("继续编辑", role: .cancel) {}
                Button("放弃", role: .destructive) { dismiss() }
            } message: {
                Text("选好的文件不会上传。")
            }
            .alert("操作未完成", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("好") {}
            } message: {
                Text(errorMessage ?? "")
            }
            .onAppear {
                if !contentTypes.contains(content), let first = contentTypes.first { content = first }
            }
            .onDisappear { uploadTask?.cancel() }
        }
    }

    private func pick() {
        // The system document picker can't be driven by UI tests: demo mode picks a sample file.
        if DemoMode.isEnabled {
            if let url = DemoData.sampleUploadFile() { choose(url) }
        } else {
            picking = true
        }
    }

    private func choose(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        file = url
        fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        fileName = url.lastPathComponent
        if let type = StorageUpload.content(forFileName: fileName, among: contentTypes) { content = type }
    }

    private func start() {
        guard let file else { return }
        let request = request
        let state = progress
        state.sent = 0
        state.total = fileSize ?? 0
        uploadTask = Task {
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            let result = await connection.run(.datastoreAllocateTemplate, on: "/storage/\(storage)") { client in
                try await client.upload(request, file: file) { sent, total in
                    Task { @MainActor in
                        state.sent = sent
                        if total > 0 { state.total = total }
                    }
                }
            }
            uploadTask = nil
            switch result {
            case .success(let upid):
                onStarted(TrackedTask(upid: upid, title: String(localized: "上传 \(request.fileName)")))
            case .failure(let failure):
                if case .failed(let message) = failure, message == ErrorText.message(for: PVEError.cancelled) { return }
                errorMessage = failure.message
            }
        }
    }
}
