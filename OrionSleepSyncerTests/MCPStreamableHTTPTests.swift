import Foundation
import XCTest
@testable import OrionSleepSyncer

private final class MockMCPURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class MCPStreamableHTTPTests: XCTestCase {
    func testSSEEventParserExtractsMultiFramePayloads() {
        let sse = """
        : heartbeat comment
        event: message
        data: {"jsonrpc":"2.0","method":"notifications/progress","params":{"progress":50}}

        event: message
        data: {"jsonrpc":"2.0","id":3,
        data: "result":{"ok":true}}

        """
        let payloads = SSEEventParser.extractDataPayloads(from: sse)
        XCTAssertEqual(payloads.count, 2)
        XCTAssertTrue(payloads[0].contains("notifications/progress"))
        XCTAssertTrue(payloads[1].contains("\"ok\":true"))
    }

    func testFullStreamableHTTPLifecycleWithSSEAndSessionID() async throws {
        var observedMethods: [String] = []
        var observedSessionIDs: [String?] = []

        MockMCPURLProtocol.handler = { request in
            let bodyData = request.httpBody ?? Self.readStream(request.httpBodyStream)
            let json = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
            let method = json["method"] as? String ?? ""
            observedMethods.append(method)
            observedSessionIDs.append(request.value(forHTTPHeaderField: "Mcp-Session-Id"))

            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer live-token-123")
            XCTAssertEqual(request.value(forHTTPHeaderField: "MCP-Protocol-Version"), OrionMCPClient.protocolVersion)

            let url = request.url!
            switch method {
            case "initialize":
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: [
                        "Content-Type": "application/json",
                        "Mcp-Session-Id": "orion-sess-42"
                    ]
                )!
                let data = #"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-03-26","serverInfo":{"name":"orion-mcp"}}}"#.data(using: .utf8)!
                return (resp, data)

            case "notifications/initialized":
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: 202,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Mcp-Session-Id": "orion-sess-42"]
                )!
                return (resp, Data())

            case "tools/list":
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"]
                )!
                let data = #"{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"get_insights","description":"Fetch Orion sleep insights"}]}}"#.data(using: .utf8)!
                return (resp, data)

            case "tools/call":
                // Respond using text/event-stream SSE framing to verify SSE parser integration!
                let insightsPayload = """
                {"sessions":[{"id":"live-dec22","night_key":"2026-12-22","start_time":"2026-12-22T03:00:00Z","end_time":"2026-12-22T03:02:00Z","sleep_score":88,"epochs":[{"start_time":"2026-12-22T03:00:00Z","stage":"deep"},{"start_time":"2026-12-22T03:00:30Z","stage":"deep"},{"start_time":"2026-12-22T03:01:00Z","stage":"rem"},{"start_time":"2026-12-22T03:01:30Z","stage":"awake"}],"vitals":{"average_heart_rate_bpm":54,"average_hrv_ms":66}}]}
                """
                let escaped = insightsPayload.replacingOccurrences(of: "\"", with: "\\\"")
                let sseBody = """
                event: message
                data: {"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"\(escaped)"}]}}

                """
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "text/event-stream"]
                )!
                return (resp, Data(sseBody.utf8))

            default:
                XCTFail("Unexpected MCP method: \(method)")
                throw URLError(.unsupportedURL)
            }
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockMCPURLProtocol.self]
        let mockSession = URLSession(configuration: config)
        let client = OrionMCPClient(session: mockSession)

        let result = try await client.fetchInsights(
            endpointURLString: "https://mcp.orionsleep.com",
            accessToken: "live-token-123"
        )

        XCTAssertEqual(observedMethods, ["initialize", "notifications/initialized", "tools/list", "tools/call"])
        XCTAssertEqual(observedSessionIDs, [nil, "orion-sess-42", "orion-sess-42", "orion-sess-42"])
        XCTAssertEqual(result.sessionID, "orion-sess-42")
        XCTAssertEqual(result.tools.map(\.name), ["get_insights"])
        XCTAssertEqual(result.sessions.count, 1)
        XCTAssertEqual(result.sessions.first?.id, "live-dec22")
        XCTAssertEqual(result.sessions.first?.epochs.count, 4)
        XCTAssertEqual(result.transcript.count, 8)
    }

    func testUnauthorized401ParsesWWWAuthenticateChallenge() async {
        MockMCPURLProtocol.handler = { request in
            let resp = HTTPURLResponse(
                url: request.url!,
                statusCode: 401,
                httpVersion: "HTTP/1.1",
                headerFields: [
                    "WWW-Authenticate": #"Bearer realm="OAuth", resource_metadata="https://mcp.orionsleep.com/.well-known/oauth-protected-resource", scope="orion:mcp""#
                ]
            )!
            return (resp, Data())
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockMCPURLProtocol.self]
        let client = OrionMCPClient(session: URLSession(configuration: config))

        do {
            _ = try await client.fetchInsights(endpointURLString: "https://mcp.orionsleep.com", accessToken: "expired")
            XCTFail("Expected unauthorized error")
        } catch let OrionMCPError.unauthorized(challenge) {
            XCTAssertEqual(challenge?.scope, "orion:mcp")
            XCTAssertEqual(challenge?.resourceMetadataURL, "https://mcp.orionsleep.com/.well-known/oauth-protected-resource")
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    private static func readStream(_ stream: InputStream?) -> Data {
        guard let stream else { return Data() }
        stream.open()
        defer { stream.close() }
        var result = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let count = stream.read(buffer, maxLength: bufferSize)
            if count > 0 { result.append(buffer, count: count) } else { break }
        }
        return result
    }
}
