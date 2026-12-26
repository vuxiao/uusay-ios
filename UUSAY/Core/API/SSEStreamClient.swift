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
        guard let jsonData = data.data(using: .utf8),
              let value = try? decoder.decode(JSONValue.self, from: jsonData),
              let obj = value.objectValue else {
            if name == "delta" && !data.isEmpty {
                return .delta(data)
            }
            return nil
        }

        switch name {
        case "phase":
            return .phase(obj["phase"]?.stringValue ?? "")
        case "status":
            return .status(obj["text"]?.stringValue ?? "")
        case "delta":
            return .delta(obj["text"]?.stringValue ?? "")
        case "tool_start":
            return .toolStart(
                id: obj["id"]?.stringValue ?? UUID().uuidString,
                name: obj["name"]?.stringValue ?? "tool",
                args: obj["args"]?.stringValue ?? ""
            )
        case "tool_result":
            return .toolResult(
                id: obj["id"]?.stringValue ?? "",
                name: obj["name"]?.stringValue ?? "tool",
                ok: obj["ok"]?.boolValue ?? false,
                outboxHold: obj["outbox_hold"]?.boolValue ?? false,
                durationMs: obj["duration_ms"]?.intValue ?? 0,
                output: obj["output"]?.stringValue ?? ""
            )
        case "subagent_start":
            return .subagentStart(
                id: obj["id"]?.stringValue ?? UUID().uuidString,
                role: obj["role"]?.stringValue ?? "agent",
                roleZh: obj["role_zh"]?.stringValue ?? "子代理",
                title: obj["title"]?.stringValue ?? "协作任务"
            )
        case "subagent_step":
            return .subagentStep(
                id: obj["id"]?.stringValue ?? "",
                stepType: obj["step_type"]?.stringValue ?? "",
                tool: obj["tool"]?.stringValue ?? "",
                ok: obj["ok"]?.boolValue,
                summary: obj["summary"]?.stringValue ?? obj["args"]?.stringValue ?? "",
                durationMs: obj["duration_ms"]?.intValue
            )
        case "subagent_delta":
            return .subagentDelta(
                id: obj["id"]?.stringValue ?? "",
                text: obj["text"]?.stringValue ?? ""
            )
        case "subagent_done":
            let ok = obj["ok"]?.boolValue ?? true
            let summary = obj["summary"]?.stringValue ?? obj["reply"]?.stringValue ?? ""
            return .subagentDone(
                id: obj["id"]?.stringValue ?? "",
                ok: ok,
                summary: summary
            )
        case "outbox_hold":
            if let item = try? decoder.decode(OutboxItemDTO.self, from: jsonData) {
                return .outboxHold(item)
            }
            return nil
        case "verify":
            return .verify(
                ok: obj["ok"]?.boolValue ?? false,
                output: obj["output"]?.stringValue ?? ""
            )
        case "ams_phase":
            return .amsPhase(
                role: obj["role"]?.stringValue ?? "",
                label: obj["label"]?.stringValue ?? ""
            )
        case "error":
            return .error(obj["message"]?.stringValue ?? "发生未知错误")
        case "done":
            return .done(ok: obj["ok"]?.boolValue ?? true)
        default:
            return nil
        }
    }
}
