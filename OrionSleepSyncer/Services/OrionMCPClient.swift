import Foundation

public enum OrionMCPError: Error, LocalizedError, Sendable {
    case invalidEndpoint(String)
    case unauthorized(WWWAuthenticateChallenge?)
    case httpError(statusCode: Int, body: String)
    case rpcError(code: Int, message: String)
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let raw):
            return "Invalid MCP endpoint: \(raw)"
        case .unauthorized(let challenge):
            if let scope = challenge?.scope {
                return "MCP endpoint returned 401 Unauthorized (required scope: \(scope))."
            }
            return "MCP endpoint returned 401 Unauthorized."
        case .httpError(let code, let body):
            return "MCP HTTP \(code): \(body)"
        case .rpcError(let code, let message):
            return "MCP JSON-RPC error \(code): \(message)"
        case .invalidResponse(let detail):
            return "Unexpected MCP response: \(detail)"
        }
    }
}

public struct MCPToolDefinition: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let description: String?
}

public struct MCPInsightsFetchResult: Equatable, Sendable {
    public let sessionID: String?
    public let tools: [MCPToolDefinition]
    public let rawInsightsJSON: String
    public let sessions: [SleepSession]
    public let transcript: [MCPTranscriptEntry]
}

public struct MCPInsightsFetchFailure: Error, LocalizedError, Sendable {
    public let underlyingDescription: String
    public let sessionID: String?
    public let tools: [MCPToolDefinition]
    public let rawInsightsJSON: String
    public let transcript: [MCPTranscriptEntry]

    public var errorDescription: String? { underlyingDescription }
}

public enum SSEEventParser {
    /// Extracts `data:` payload blocks from a text/event-stream body per the WHATWG SSE spec.
    public static func extractDataPayloads(from rawStream: String) -> [String] {
        let normalized = rawStream
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var events: [String] = []
        var currentLines: [String] = []

        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let text = String(line)
            if text.isEmpty {
                if !currentLines.isEmpty {
                    events.append(currentLines.joined(separator: "\n"))
                    currentLines.removeAll()
                }
                continue
            }
            if text.hasPrefix(":") {
                continue
            }
            if text.hasPrefix("data:") {
                var value = String(text.dropFirst(5))
                if value.hasPrefix(" ") {
                    value.removeFirst()
                }
                currentLines.append(value)
            }
        }

        if !currentLines.isEmpty {
            events.append(currentLines.joined(separator: "\n"))
        }

        return events.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

public final class OrionMCPClient: @unchecked Sendable {
    /// Large lookback so live fetches are not capped at a 30-night return window.
    public static let unboundedInsightsLookbackDays = 36_500
    /// Live `get_insights` returns sessions for every requested day only when
    /// `include_all_sessions` is true, and that flag covers at most 31 days.
    public static let insightsSessionsPageSize = 31

    public static func insightsLookbackDays(
        coveringStart startDate: Date,
        through endDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        let start = calendar.startOfDay(for: startDate)
        let end = calendar.startOfDay(for: endDate)
        let days = calendar.dateComponents([.day], from: start, to: end).day ?? 0
        return min(unboundedInsightsLookbackDays, max(1, days + 2))
    }

    public static let protocolVersion = "2025-03-26"

    private let session: URLSession
    private let lock = NSLock()
    private var nextRequestID: Int = 1
    private var mcpSessionID: String?

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public var currentSessionID: String? {
        lock.lock()
        defer { lock.unlock() }
        return mcpSessionID
    }

    public func resetSession() {
        lock.lock()
        defer { lock.unlock() }
        mcpSessionID = nil
        nextRequestID = 1
    }

    private func allocateRequestID() -> Int {
        lock.lock()
        defer { lock.unlock() }
        let id = nextRequestID
        nextRequestID += 1
        return id
    }

    private func storeSessionID(_ id: String?) {
        guard let id, !id.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        mcpSessionID = id
    }

    /// Runs the full Streamable HTTP MCP sequence:
    /// `initialize` -> `notifications/initialized` -> `tools/list` -> `tools/call(get_insights)`.
    public static func insightsArguments(
        lookbackDays: Int,
        anchor: String? = nil
    ) -> [String: Any] {
        var arguments: [String: Any] = [
            "granularity": "day",
            "count": min(insightsSessionsPageSize, max(1, lookbackDays)),
            "include_all_sessions": true
        ]
        if let anchor, !anchor.isEmpty {
            arguments["anchor"] = anchor
        }
        return arguments
    }

    public func fetchInsights(
        endpointURLString: String,
        accessToken: String,
        lookbackDays: Int = OrionMCPClient.insightsSessionsPageSize,
        arguments: [String: Any]? = nil
    ) async throws -> MCPInsightsFetchResult {
        guard let endpointURL = URL(string: endpointURLString) else {
            throw OrionMCPError.invalidEndpoint(endpointURLString)
        }

        resetSession()
        var transcript: [MCPTranscriptEntry] = []

        // 1. initialize
        let initParams: [String: Any] = [
            "protocolVersion": Self.protocolVersion,
            "capabilities": [:],
            "clientInfo": [
                "name": "OrionSleepSyncer",
                "version": "1.0.0"
            ]
        ]
        _ = try await sendJSONRPC(
            to: endpointURL,
            accessToken: accessToken,
            method: "initialize",
            params: initParams,
            isNotification: false,
            transcript: &transcript
        )

        // 2. notifications/initialized
        _ = try await sendJSONRPC(
            to: endpointURL,
            accessToken: accessToken,
            method: "notifications/initialized",
            params: nil,
            isNotification: true,
            transcript: &transcript
        )

        // 3. tools/list
        let toolsResult = try await sendJSONRPC(
            to: endpointURL,
            accessToken: accessToken,
            method: "tools/list",
            params: [:],
            isNotification: false,
            transcript: &transcript
        )
        let tools = parseTools(from: toolsResult)

        // Prefer exact `get_insights` if advertised, or fall back to any insights-named tool.
        let toolName = tools.first(where: { $0.name == "get_insights" })?.name
            ?? tools.first(where: { $0.name.lowercased().contains("insight") })?.name
            ?? "get_insights"

        var remainingDays = max(1, lookbackDays)
        var anchor: String?
        var pageJSON: [String] = []
        var sessionsByID: [String: SleepSession] = [:]
        var earliestDate: String?

        while remainingDays > 0 {
            let pageCount = min(Self.insightsSessionsPageSize, remainingDays)
            let pageArguments = arguments ?? Self.insightsArguments(lookbackDays: pageCount, anchor: anchor)
            let callResult = try await sendJSONRPC(
                to: endpointURL,
                accessToken: accessToken,
                method: "tools/call",
                params: [
                    "name": toolName,
                    "arguments": pageArguments
                ],
                isNotification: false,
                transcript: &transcript
            )

            let rawJSON = extractInsightsJSONString(from: callResult)
            pageJSON.append(rawJSON)

            do {
                let decodedSessions = try InsightsDecoder.decodeSessions(from: Data(rawJSON.utf8))
                for session in decodedSessions {
                    sessionsByID[session.id] = session
                }
            } catch InsightsDecoderError.noSessionsFound {
                // A page can legitimately contain no nights; keep paging.
            } catch {
                throw MCPInsightsFetchFailure(
                    underlyingDescription: error.localizedDescription,
                    sessionID: currentSessionID,
                    tools: tools,
                    rawInsightsJSON: combinedInsightsJSON(pageJSON),
                    transcript: transcript
                )
            }

            if arguments != nil {
                break
            }

            let pageMeta = insightsPageMetadata(from: rawJSON)
            if earliestDate == nil {
                earliestDate = pageMeta.earliestDate
            }
            remainingDays -= pageCount
            guard remainingDays > 0, let startDate = pageMeta.startDate else { break }
            if let earliestDate, startDate <= earliestDate { break }
            anchor = previousDayString(before: startDate)
            if anchor == nil { break }
        }

        let rawJSON = combinedInsightsJSON(pageJSON)
        let decodedSessions = sessionsByID.values.sorted { $0.endDate > $1.endDate }
        if decodedSessions.isEmpty {
            throw MCPInsightsFetchFailure(
                underlyingDescription: InsightsDecoderError.noSessionsFound.localizedDescription,
                sessionID: currentSessionID,
                tools: tools,
                rawInsightsJSON: rawJSON,
                transcript: transcript
            )
        }

        return MCPInsightsFetchResult(
            sessionID: currentSessionID,
            tools: tools,
            rawInsightsJSON: rawJSON,
            sessions: decodedSessions,
            transcript: transcript
        )
    }

    public func sendJSONRPC(
        to endpointURL: URL,
        accessToken: String,
        method: String,
        params: [String: Any]?,
        isNotification: Bool,
        transcript: inout [MCPTranscriptEntry]
    ) async throws -> Any? {
        var payload: [String: Any] = [
            "jsonrpc": "2.0",
            "method": method
        ]
        if !isNotification {
            payload["id"] = allocateRequestID()
        }
        if let params {
            payload["params"] = params
        }

        let bodyData = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let prettyRequest = prettyPrintedJSON(bodyData)
        transcript.append(
            MCPTranscriptEntry(
                direction: "OUT",
                summary: "POST \(method)",
                payload: prettyRequest
            )
        )

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.httpBody = bodyData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        if let sessionID = currentSessionID {
            request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OrionMCPError.invalidResponse("Non-HTTP response received.")
        }

        if let headerSessionID = http.value(forHTTPHeaderField: "Mcp-Session-Id") {
            storeSessionID(headerSessionID)
        }

        if http.statusCode == 401 {
            let challenge = http.value(forHTTPHeaderField: "WWW-Authenticate")
                .flatMap { WWWAuthenticateChallenge.parse($0) }
            throw OrionMCPError.unauthorized(challenge)
        }

        guard (200...299).contains(http.statusCode) else {
            let errorText = String(data: data, encoding: .utf8) ?? ""
            throw OrionMCPError.httpError(statusCode: http.statusCode, body: errorText)
        }

        if isNotification || http.statusCode == 202 || data.isEmpty {
            transcript.append(
                MCPTranscriptEntry(
                    direction: "IN",
                    summary: "HTTP \(http.statusCode) (\(method))",
                    payload: data.isEmpty ? "(empty acknowledgement)" : (String(data: data, encoding: .utf8) ?? "")
                )
            )
            return nil
        }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let jsonObject = try parseRPCEnvelope(data: data, contentType: contentType)

        if let envelope = jsonObject as? [String: Any] {
            let serialized = (try? JSONSerialization.data(withJSONObject: envelope, options: [.prettyPrinted, .sortedKeys]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? ""
            transcript.append(
                MCPTranscriptEntry(
                    direction: "IN",
                    summary: "HTTP \(http.statusCode) \(contentType.contains("event-stream") ? "SSE" : "JSON") (\(method))",
                    payload: serialized
                )
            )

            if let errorDict = envelope["error"] as? [String: Any] {
                let code = errorDict["code"] as? Int ?? -1
                let message = errorDict["message"] as? String ?? "Unknown JSON-RPC error"
                throw OrionMCPError.rpcError(code: code, message: message)
            }
            return envelope["result"]
        }

        throw OrionMCPError.invalidResponse("JSON-RPC response did not contain a valid object envelope.")
    }

    public func parseRPCEnvelope(data: Data, contentType: String) throws -> Any {
        if contentType.contains("text/event-stream") {
            let text = String(data: data, encoding: .utf8) ?? ""
            let frames = SSEEventParser.extractDataPayloads(from: text)
            // Find the last JSON-RPC response frame containing `result` or `error`.
            for frame in frames.reversed() {
                if let frameData = frame.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: frameData) as? [String: Any],
                   (obj["result"] != nil || obj["error"] != nil) {
                    return obj
                }
            }
            if let last = frames.last, let frameData = last.data(using: .utf8) {
                return try JSONSerialization.jsonObject(with: frameData)
            }
            throw OrionMCPError.invalidResponse("SSE stream contained no JSON-RPC data frames.")
        }

        return try JSONSerialization.jsonObject(with: data)
    }

    private func parseTools(from result: Any?) -> [MCPToolDefinition] {
        guard let dict = result as? [String: Any],
              let toolsArray = dict["tools"] as? [[String: Any]] else {
            return []
        }
        return toolsArray.compactMap { item in
            guard let name = item["name"] as? String else { return nil }
            return MCPToolDefinition(name: name, description: item["description"] as? String)
        }
    }

    private func extractInsightsJSONString(from result: Any?) -> String {
        guard let dict = result as? [String: Any] else {
            return "{}"
        }

        // Standard MCP tools/call response: { "structuredContent": {...} } or { "content": [{ "type": "text", "text": "{...}" }] }
        if let structured = dict["structuredContent"],
           JSONSerialization.isValidJSONObject(structured),
           let data = try? JSONSerialization.data(withJSONObject: structured, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            return text
        }

        if let contentBlocks = dict["content"] as? [[String: Any]] {
            for block in contentBlocks {
                if let text = block["text"] as? String,
                   let textData = text.data(using: .utf8),
                   let parsed = try? JSONSerialization.jsonObject(with: textData),
                   let prettyData = try? JSONSerialization.data(withJSONObject: parsed, options: [.prettyPrinted, .sortedKeys]),
                   let pretty = String(data: prettyData, encoding: .utf8) {
                    return pretty
                }
            }
            if let firstText = contentBlocks.first?["text"] as? String {
                return firstText
            }
        }

        if JSONSerialization.isValidJSONObject(dict),
           let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            return text
        }

        return "{}"
    }

    private func combinedInsightsJSON(_ pages: [String]) -> String {
        if pages.count == 1 { return pages[0] }
        let objects = pages.compactMap { page -> Any? in
            guard let data = page.data(using: .utf8) else { return nil }
            return try? JSONSerialization.jsonObject(with: data)
        }
        let wrapper: [String: Any] = ["pages": objects]
        guard JSONSerialization.isValidJSONObject(wrapper),
              let data = try? JSONSerialization.data(withJSONObject: wrapper, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return pages.joined(separator: "\n")
        }
        return text
    }

    private struct InsightsPageMetadata {
        let startDate: String?
        let earliestDate: String?
    }

    private func insightsPageMetadata(from rawJSON: String) -> InsightsPageMetadata {
        guard let data = rawJSON.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return InsightsPageMetadata(startDate: nil, earliestDate: nil)
        }
        let availability = root["data_availability"] as? [String: Any]
        let day = (root["granularities"] as? [String: Any])?["day"] as? [String: Any]
        let range = day?["range"] as? [String: Any]
        return InsightsPageMetadata(
            startDate: range?["start_date"] as? String,
            earliestDate: availability?["earliest_date"] as? String
        )
    }

    private func previousDayString(before day: String) -> String? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: day),
              let previous = formatter.calendar.date(byAdding: .day, value: -1, to: date) else {
            return nil
        }
        return formatter.string(from: previous)
    }

    private func prettyPrintedJSON(_ data: Data) -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let string = String(data: pretty, encoding: .utf8) else {
            return String(data: data, encoding: .utf8) ?? ""
        }
        return string
    }
}
