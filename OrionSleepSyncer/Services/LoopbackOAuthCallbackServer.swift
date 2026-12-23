import Darwin
import Foundation

public enum LoopbackOAuthCallbackError: Error, LocalizedError, Sendable {
    case listenerFailed(String)
    case timedOut
    case cancelled
    case invalidRequest

    public var errorDescription: String? {
        switch self {
        case .listenerFailed(let detail):
            return "Could not start the local OAuth callback listener: \(detail)"
        case .timedOut:
            return "Timed out waiting for the Orion Sleep sign-in callback on the local loopback listener."
        case .cancelled:
            return "The local OAuth callback listener was stopped before sign-in finished."
        case .invalidRequest:
            return "The local OAuth callback listener received a malformed HTTP request."
        }
    }
}

public struct LoopbackOAuthEndpoint: Equatable, Sendable {
    public let host: String
    public let port: UInt16
    public let path: String

    public var redirectURI: String {
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        return "http://\(host):\(port)\(normalizedPath)"
    }
}

/// Short-lived RFC 8252 loopback HTTP listener used as the OAuth redirect target.
public final class LoopbackOAuthCallbackServer: @unchecked Sendable {
    public static let defaultHost = "127.0.0.1"
    public static let defaultPath = "/oauth/callback"

    private let queue = DispatchQueue(label: "com.orionsleepsyncer.oauth.loopback")
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var timeoutWorkItem: DispatchWorkItem?
    private var callbackContinuation: CheckedContinuation<URL, Error>?
    private var pendingCallback: Result<URL, Error>?
    private var endpoint: LoopbackOAuthEndpoint?
    private var stopped = false

    public init() {}

    deinit {
        stop()
    }

    public func start(
        host: String = LoopbackOAuthCallbackServer.defaultHost,
        path: String = LoopbackOAuthCallbackServer.defaultPath
    ) throws -> LoopbackOAuthEndpoint {
        try queue.sync {
            if listenFD >= 0, let endpoint {
                return endpoint
            }

            stopped = false
            pendingCallback = nil

            let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
            guard fd >= 0 else {
                throw LoopbackOAuthCallbackError.listenerFailed(Self.posixMessage("socket"))
            }

            var reuse: Int32 = 1
            guard setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
                close(fd)
                throw LoopbackOAuthCallbackError.listenerFailed(Self.posixMessage("setsockopt"))
            }

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = 0
            addr.sin_addr = in_addr(s_addr: inet_addr(host))
            if addr.sin_addr.s_addr == INADDR_NONE {
                close(fd)
                throw LoopbackOAuthCallbackError.listenerFailed("Invalid loopback host \(host).")
            }

            let bindResult = withUnsafePointer(to: &addr) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bindResult == 0 else {
                close(fd)
                throw LoopbackOAuthCallbackError.listenerFailed(Self.posixMessage("bind"))
            }

            guard listen(fd, 8) == 0 else {
                close(fd)
                throw LoopbackOAuthCallbackError.listenerFailed(Self.posixMessage("listen"))
            }

            var bound = sockaddr_in()
            var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let nameResult = withUnsafeMutablePointer(to: &bound) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    getsockname(fd, sockaddrPointer, &boundLen)
                }
            }
            guard nameResult == 0 else {
                close(fd)
                throw LoopbackOAuthCallbackError.listenerFailed(Self.posixMessage("getsockname"))
            }

            let port = UInt16(bigEndian: bound.sin_port)
            let boundEndpoint = LoopbackOAuthEndpoint(host: host, port: port, path: path)
            listenFD = fd
            endpoint = boundEndpoint

            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler { [weak self] in
                self?.acceptPendingConnections()
            }
            source.setCancelHandler {
                close(fd)
            }
            acceptSource = source
            source.resume()
            return boundEndpoint
        }
    }

    public func waitForCallback(timeout: TimeInterval = 300) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if let pending = self.pendingCallback {
                    self.pendingCallback = nil
                    continuation.resume(with: pending)
                    return
                }
                if self.stopped {
                    continuation.resume(throwing: LoopbackOAuthCallbackError.cancelled)
                    return
                }
                self.callbackContinuation = continuation
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.finish(.failure(LoopbackOAuthCallbackError.timedOut))
                }
                self.timeoutWorkItem = work
                self.queue.asyncAfter(deadline: .now() + timeout, execute: work)
            }
        }
    }

    public func stop() {
        queue.sync {
            stopLocked(resumeWaiter: true)
        }
    }

    public static func callbackURL(
        fromHTTPRequest request: String,
        endpoint: LoopbackOAuthEndpoint
    ) -> URL? {
        let firstLine = request.split(whereSeparator: \.isNewline).first.map(String.init) ?? request
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = parts[0].uppercased()
        guard method == "GET" || method == "HEAD" else { return nil }

        let target = String(parts[1])
        guard let components = URLComponents(string: target) ?? URLComponents(string: "http://placeholder\(target)") else {
            return nil
        }

        let requestPath = components.path.isEmpty ? "/" : components.path
        let expectedPath = endpoint.path.hasPrefix("/") ? endpoint.path : "/\(endpoint.path)"
        guard requestPath == expectedPath else { return nil }

        var callback = URLComponents()
        callback.scheme = "http"
        callback.host = endpoint.host
        callback.port = Int(endpoint.port)
        callback.path = expectedPath
        callback.queryItems = components.queryItems
        return callback.url
    }

    private func acceptPendingConnections() {
        guard listenFD >= 0, let endpoint else { return }

        var addr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let clientFD = withUnsafeMutablePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                accept(listenFD, sockaddrPointer, &len)
            }
        }
        guard clientFD >= 0 else { return }
        defer { close(clientFD) }

        var buffer = [UInt8](repeating: 0, count: 16_384)
        let bytesRead = recv(clientFD, &buffer, buffer.count, 0)
        guard bytesRead > 0 else { return }

        let request = String(decoding: buffer.prefix(bytesRead), as: UTF8.self)
        if let callbackURL = Self.callbackURL(fromHTTPRequest: request, endpoint: endpoint) {
            writeResponse(
                clientFD: clientFD,
                status: "200 OK",
                body: Self.successHTML
            )
            finish(.success(callbackURL))
        } else {
            writeResponse(
                clientFD: clientFD,
                status: "404 Not Found",
                body: "Not Found"
            )
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        if let continuation = callbackContinuation {
            callbackContinuation = nil
            continuation.resume(with: result)
        } else if pendingCallback == nil {
            pendingCallback = result
        }
    }

    private func stopLocked(resumeWaiter: Bool) {
        stopped = true
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        if let source = acceptSource {
            acceptSource = nil
            listenFD = -1
            source.cancel()
        } else if listenFD >= 0 {
            close(listenFD)
            listenFD = -1
        }
        endpoint = nil
        if resumeWaiter {
            finish(.failure(LoopbackOAuthCallbackError.cancelled))
        }
    }

    private func writeResponse(clientFD: Int32, status: String, body: String) {
        let payload = Data(body.utf8)
        let header = """
        HTTP/1.1 \(status)\r
        Content-Type: text/html; charset=utf-8\r
        Content-Length: \(payload.count)\r
        Connection: close\r
        Cache-Control: no-store\r
        \r

        """
        var response = Data(header.utf8)
        response.append(payload)
        response.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var sent = 0
            while sent < response.count {
                let n = send(clientFD, base.advanced(by: sent), response.count - sent, 0)
                if n <= 0 { break }
                sent += n
            }
        }
    }

    private static func posixMessage(_ operation: String) -> String {
        "\(operation) failed: \(String(cString: strerror(errno)))"
    }

    private static let successHTML = """
    <!doctype html>
    <html lang="en">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <title>Orion Sleep sign-in complete</title>
      <style>
        body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; background: #071018; color: #e8f4ff; padding: 32px; }
        h1 { font-size: 22px; }
        p { color: #b7c9d6; line-height: 1.45; }
      </style>
    </head>
    <body>
      <h1>Sign-in complete</h1>
      <p>You can return to Orion Sleep Syncer. This window will close automatically.</p>
    </body>
    </html>
    """
}
