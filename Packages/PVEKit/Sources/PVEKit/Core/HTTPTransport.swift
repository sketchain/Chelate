import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Abstraction over the HTTP stack so the API client can be unit tested with fixtures.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// Sends `request` with the body streamed from `file`, reporting (sent, total) bytes.
    /// Cancelling the calling task cancels the upload.
    func upload(_ request: URLRequest, fromFile file: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> (Data, HTTPURLResponse)
}

extension HTTPTransport {
    /// Fallback: reads the whole body into memory and sends it in one go.
    public func upload(_ request: URLRequest, fromFile file: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> (Data, HTTPURLResponse) {
        var request = request
        let body = try Data(contentsOf: file)
        request.httpBody = body
        progress(0, Int64(body.count))
        let result = try await send(request)
        progress(Int64(body.count), Int64(body.count))
        return result
    }
}

/// URLSession based transport. TLS trust decisions live in the session delegate (App layer);
/// when the delegate rejects a certificate it records the reason in `trust`, which is turned
/// into a `PVEError.certificate` here.
public final class URLSessionTransport: HTTPTransport {
    private let session: URLSession
    private let trust: TrustEvaluator?

    public init(session: URLSession, trust: TrustEvaluator?) {
        self.session = session
        self.trust = trust
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await mapErrors { try await session.data(for: request) }
    }

    #if canImport(Darwin)
    public func upload(_ request: URLRequest, fromFile file: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> (Data, HTTPURLResponse) {
        // The timeout is an idle timeout: after the last byte the server still finishes writing
        // the file to /var/tmp before it answers, which can take longer than 30 s.
        var request = request
        request.timeoutInterval = 300
        let delegate = UploadProgressDelegate(progress: progress)
        return try await mapErrors { try await session.upload(for: request, fromFile: file, delegate: delegate) }
    }
    #endif

    private func mapErrors(_ operation: () async throws -> (Data, URLResponse)) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await operation()
            guard let http = response as? HTTPURLResponse else {
                throw PVEError.network(.other("Non-HTTP response"))
            }
            return (data, http)
        } catch let error as PVEError {
            throw error
        } catch let error as URLError {
            if let failure = trust?.takeLastFailure() {
                throw PVEError.certificate(failure)
            }
            throw PVEError.from(urlError: error)
        } catch is CancellationError {
            throw PVEError.cancelled
        } catch {
            if let failure = trust?.takeLastFailure() {
                throw PVEError.certificate(failure)
            }
            throw PVEError.network(.other(String(describing: error)))
        }
    }
}

#if canImport(Darwin)
/// Task delegate of one upload: forwards `didSendBodyData`. Server trust challenges still go to
/// the session delegate (this one doesn't implement them).
private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    let progress: @Sendable (Int64, Int64) -> Void

    init(progress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.progress = progress
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        progress(totalBytesSent, totalBytesExpectedToSend)
    }
}
#endif
