import Foundation

public enum AgentSSEEvent: Sendable {
    case phase(String)
    case status(String)
    case delta(String)
    case toolStart(id: String, name: String, args: String)
    case toolResult(id: String, name: String, ok: Bool, outboxHold: Bool, durationMs: Int, output: String)
    case subagentStart(id: String, role: String, roleZh: String, title: String)
    case subagentStep(id: String, stepType: String, tool: String, ok: Bool?, summary: String, durationMs: Int?)
    case subagentDelta(id: String, text: String)
    case subagentDone(id: String, ok: Bool, summary: String)
    case outboxHold(OutboxItemDTO)
    case verify(ok: Bool, output: String)
    case amsPhase(role: String, label: String)
    case error(String)
    case done(ok: Bool)
}

public enum SSEStreamClient {
    public static func stream(request: URLRequest) -> AsyncThrowingStream<AgentSSEEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let config = URLSessionConfiguration.default
                    config.timeoutIntervalForRequest = 120
                    config.timeoutIntervalForResource = 600
                    let session = URLSession(configuration: config)
                    defer { session.invalidateAndCancel() }

                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw APIError.network("无效的流式响应")
                    }
                    if http.statusCode == 401 {
                        throw APIError.unauthorized
                    }
                    if !(200...299).contains(http.statusCode) {
                        var errBuf = Data()
                        for try await b in bytes {
                            errBuf.append(b)
                            if errBuf.count > 4096 { break }
                        }
                        let msg = String(data: errBuf, encoding: .utf8) ?? "HTTP \(http.statusCode)"
                        throw APIError.http(status: http.statusCode, message: msg)
                    }

                    var currentEvent = ""
                    var dataLines: [String] = []
                    let decoder = JSONDecoder()

                    func flushFrame() {
                        guard !dataLines.isEmpty else {
                            currentEvent = ""
                            return
                        }
                        let payload = dataLines.joined(separator: "\n")
                        let ev = currentEvent
                        currentEvent = ""
                        dataLines.removeAll(keepingCapacity: true)
                        if let parsed = parseEvent(name: ev, data: payload, decoder: decoder) {
                            continuation.yield(parsed)
                        }
                    }

                    for try await rawLine in bytes.lines {
                        try Task.checkCancellation()
                        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
                        if line.isEmpty {
                            flushFrame()
                            continue
                        }
                        if line.hasPrefix(":") {
                            continue
                        }
                        if line.hasPrefix("event:") {
                            currentEvent = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("data:") {
                            let piece = line.dropFirst(5)
                            dataLines.append(piece.hasPrefix(" ") ? String(piece.dropFirst()) : String(piece))
                        } else if line.hasPrefix("{") {
                            // Some gateways stream newline-delimited JSON instead of
                            // named SSE frames. Parse the object directly so replies
                            // still stream instead of silently waiting for reconnect.
                            if let parsed = parseEvent(name: "", data: line, decoder: decoder) {
                                continuation.yield(parsed)
                            }
                        }
                    }
                    flushFrame()
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private static func parseEvent(name: String, data: String, decoder: JSONDecoder) -> AgentSSEEvent? {
        let trimmed = data.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "[DONE]" { return .done(ok: true) }

        guard let jsonData = trimmed.data(using: .utf8),
              let value = try? decoder.decode(JSONValue.self, from: jsonData),
              let obj = value.objectValue else {
            if name == "delta" && !data.isEmpty {
                return .delta(data)
            }
            return nil
        }

        func str(_ keys: String...) -> String? {
            for key in keys {
                if let v = obj[key]?.stringValue, !v.isEmpty { return v }
            }
            return nil
        }

        // Named SSE events use the `event:` field. Many gateways instead send a
        // single `message` event (or no event name) whose JSON payload carries
        // `type`. Resolve both so server-side format changes do not blank replies.
        var kind = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind.isEmpty || kind == "message" {
            kind = str("type", "event", "kind") ?? ""
        }

        switch kind {
        case "phase":
            return .phase(str("phase", "text", "label", "status") ?? "")
        case "status":
            return .status(str("text", "message", "label", "status") ?? "")
        case "delta", "text_delta", "message_delta", "output_text_delta", "token":
            return .delta(str("text", "delta", "content", "token") ?? "")
        case "tool_start", "toolStart", "tool_call", "toolCall":
            return .toolStart(
                id: str("id", "tool_call_id") ?? UUID().uuidString,
                name: str("name", "tool") ?? "tool",
                args: str("args", "arguments", "input") ?? ""
            )
        case "tool_result", "toolResult":
            return .toolResult(
                id: str("id", "tool_call_id") ?? "",
                name: str("name", "tool") ?? "tool",
                ok: obj["ok"]?.boolValue ?? false,
                outboxHold: obj["outbox_hold"]?.boolValue ?? obj["outboxHold"]?.boolValue ?? false,
                durationMs: obj["duration_ms"]?.intValue ?? obj["durationMs"]?.intValue ?? 0,
                output: str("output", "result", "content") ?? ""
            )
        case "subagent_start", "subagentStart":
            return .subagentStart(
                id: str("id") ?? UUID().uuidString,
                role: str("role") ?? "agent",
                roleZh: str("role_zh", "roleZh") ?? "子代理",
                title: str("title") ?? "协作任务"
            )
        case "subagent_step", "subagentStep":
            return .subagentStep(
                id: str("id") ?? "",
                stepType: str("step_type", "stepType") ?? "",
                tool: str("tool") ?? "",
                ok: obj["ok"]?.boolValue,
                summary: str("summary", "args", "text") ?? "",
                durationMs: obj["duration_ms"]?.intValue ?? obj["durationMs"]?.intValue
            )
        case "subagent_delta", "subagentDelta":
            return .subagentDelta(
                id: str("id") ?? "",
                text: str("text", "delta", "content") ?? ""
            )
        case "subagent_done", "subagentDone":
            return .subagentDone(
                id: str("id") ?? "",
                ok: obj["ok"]?.boolValue ?? true,
                summary: str("summary", "reply", "text") ?? ""
            )
        case "outbox_hold", "outboxHold":
            if let item = try? decoder.decode(OutboxItemDTO.self, from: jsonData) {
                return .outboxHold(item)
            }
            return nil
        case "verify":
            return .verify(
                ok: obj["ok"]?.boolValue ?? false,
                output: str("output", "text") ?? ""
            )
        case "ams_phase", "amsPhase":
            return .amsPhase(
                role: str("role") ?? "",
                label: str("label", "text") ?? ""
            )
        case "error":
            return .error(str("message", "error", "text") ?? "发生未知错误")
        case "done", "finish", "finished":
            return .done(ok: obj["ok"]?.boolValue ?? true)
        default:
            break
        }

        // Unnamed message payloads: infer the obvious shapes instead of dropping.
        if str("delta") != nil {
            return .delta(str("text", "delta", "content", "token") ?? "")
        }
        if obj["done"]?.boolValue == true {
            return .done(ok: obj["ok"]?.boolValue ?? true)
        }
        if let phase = str("phase") { return .phase(phase) }
        if let err = str("error") { return .error(err) }
        return nil
    }
}
