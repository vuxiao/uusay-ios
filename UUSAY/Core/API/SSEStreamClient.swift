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
    case outboxReceipt([OutboxItemDTO])
    case approvalWait(outboxId: String, tool: String, reason: String, timeoutSecs: Int)
    case approvalResolved(outboxId: String, status: String, summary: String)
    case ifc(integ: String)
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
                    config.timeoutIntervalForRequest = 360
                    config.timeoutIntervalForResource = 1800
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
                            if !dataLines.isEmpty { flushFrame() }
                            currentEvent = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("data:") {
                            let piece = line.dropFirst(5)
                            let payload = piece.hasPrefix(" ") ? String(piece.dropFirst()) : String(piece)
                            if payload == "[DONE]" {
                                if !dataLines.isEmpty { flushFrame() }
                                continuation.yield(.done(ok: true))
                                continue
                            }
                            // Fast path: one complete event on a single data line.
                            // Never hold every token until a blank line/EOF if the
                            // gateway omits SSE frame separators or sends NDJSON
                            // behind `data:` prefixes. `currentEvent` persists for
                            // repeated data lines of the same named event.
                            if dataLines.isEmpty,
                               let parsed = parseEvent(name: currentEvent, data: payload, decoder: decoder) {
                                continuation.yield(parsed)
                                continue
                            }
                            dataLines.append(payload)
                            // Complete a multi-line JSON payload as soon as its
                            // final line arrives, without waiting for a blank line.
                            if dataLines.count > 1 {
                                let joined = dataLines.joined(separator: "\n")
                                if let parsed = parseEvent(name: currentEvent, data: joined, decoder: decoder) {
                                    dataLines.removeAll(keepingCapacity: true)
                                    continuation.yield(parsed)
                                }
                            }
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
        if trimmed.isEmpty { return nil }

        let eventName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let jsonData = trimmed.data(using: .utf8)
        let value = jsonData.flatMap { try? decoder.decode(JSONValue.self, from: $0) }

        guard let value, let obj = value.objectValue else {
            // Plain-text SSE payloads (e.g. `event: delta\ndata: 你好`). Do not
            // mistake a partial JSON object for plain text while buffering.
            if let plain = value?.stringValue, !plain.isEmpty {
                return isDeltaName(eventName) ? .delta(plain) : nil
            }
            let looksLikeJSON = trimmed.hasPrefix("{") || trimmed.hasPrefix("[") || trimmed.hasPrefix("\"")
            if !looksLikeJSON, isDeltaName(eventName) {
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
        var kind = eventName
        if kind.isEmpty || kind == "message" {
            kind = str("type", "event", "kind") ?? ""
        }

        switch kind {
        case "phase":
            return .phase(str("phase", "text", "label", "status") ?? "")
        case "status":
            return .status(str("text", "message", "label", "status") ?? "")
        case "delta", "text_delta", "message_delta", "output_text_delta", "token",
             "content_block_delta", "response_text_delta", "response.output_text.delta",
             "answer_delta", "stream_delta", "assistant_delta", "text":
            if let text = extractDeltaText(from: obj) {
                return .delta(text)
            }
            return isDeltaName(kind) ? .delta("") : nil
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
                text: extractDeltaText(from: obj) ?? ""
            )
        case "subagent_done", "subagentDone":
            return .subagentDone(
                id: str("id") ?? "",
                ok: obj["ok"]?.boolValue ?? true,
                summary: str("summary", "reply", "text") ?? ""
            )
        case "outbox_hold", "outboxHold":
            if let jsonData, let item = try? decoder.decode(OutboxItemDTO.self, from: jsonData) {
                return .outboxHold(item)
            }
            return nil
        case "outbox_receipt", "outboxReceipt":
            struct ReceiptEnvelope: Decodable { let receipts: [OutboxItemDTO] }
            if let jsonData, let env = try? decoder.decode(ReceiptEnvelope.self, from: jsonData) {
                return .outboxReceipt(env.receipts)
            }
            return nil
        case "approval_wait", "approvalWait":
            return .approvalWait(
                outboxId: str("outbox_id", "outboxId", "id") ?? "",
                tool: str("tool", "name") ?? "",
                reason: str("reason") ?? "",
                timeoutSecs: obj["timeout_secs"]?.intValue ?? obj["timeoutSecs"]?.intValue ?? 300
            )
        case "approval_resolved", "approvalResolved":
            return .approvalResolved(
                outboxId: str("outbox_id", "outboxId", "id") ?? "",
                status: str("status") ?? "",
                summary: str("summary", "result_summary") ?? ""
            )
        case "ifc":
            if let integ = str("integ") {
                return .ifc(integ: integ)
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
        if let text = extractDeltaText(from: obj) {
            let deltaLikeKey = obj["delta"] != nil || obj["choices"] != nil || obj["content"] != nil || obj["text"] != nil
            let deltaLikeType = kind.lowercased().contains("delta") || kind.lowercased().contains("token") || kind.lowercased().contains("chunk")
            if deltaLikeKey || deltaLikeType {
                return .delta(text)
            }
        }
        if obj["done"]?.boolValue == true {
            return .done(ok: obj["ok"]?.boolValue ?? true)
        }
        if let phase = str("phase") { return .phase(phase) }
        if let err = str("error") { return .error(err) }
        return nil
    }

    private static func isDeltaName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.isEmpty || lower == "message" { return false }
        return lower == "delta" || lower == "token" || lower == "text" || lower.contains("delta") || lower.contains("token")
    }

    /// Pulls assistant delta text out of the common payload shapes:
    /// `{text}`, `{delta: "..."}`, `{delta: {text/content}}`,
    /// `{content: [{type:"text", text:"..."}]}`, `{message: {content}}`,
    /// `{choices:[{delta:{content}}]}`.
    private static func extractDeltaText(from obj: [String: JSONValue]) -> String? {
        for key in ["text", "token", "content"] {
            if let s = textValue(obj[key]), !s.isEmpty { return s }
        }
        if let d = obj["delta"] {
            if let s = textValue(d), !s.isEmpty { return s }
        }
        if let m = obj["message"], let s = textValue(m), !s.isEmpty { return s }
        if let choices = obj["choices"]?.arrayValue {
            var out = ""
            for choice in choices {
                guard let c = choice.objectValue else { continue }
                if let s = textValue(c["delta"]) ?? textValue(c["message"]) ?? textValue(c["text"]) {
                    out += s
                }
            }
            if !out.isEmpty { return out }
        }
        if let data = obj["data"], let s = textValue(data), !s.isEmpty { return s }
        return nil
    }

    private static func textValue(_ value: JSONValue?) -> String? {
        guard let value else { return nil }
        if let s = value.stringValue { return s }
        if let arr = value.arrayValue {
            let joined = arr.compactMap { textValue($0) }.joined()
            return joined.isEmpty ? nil : joined
        }
        if let o = value.objectValue {
            for key in ["text", "content", "delta", "value", "output_text"] {
                if let s = o[key]?.stringValue, !s.isEmpty { return s }
                if let nested = o[key], let s = textValue(nested), !s.isEmpty, nested.objectValue != nil || nested.arrayValue != nil {
                    return s
                }
            }
        }
        return nil
    }
}