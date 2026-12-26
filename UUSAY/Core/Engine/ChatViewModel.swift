import Foundation
import SwiftUI
import UIKit

public struct PendingAttachment: Identifiable, Sendable {
    public let id = UUID()
    public let filename: String
    public let data: Data
    public let isImage: Bool
    public let mimeType: String
}

public struct WorkStepItem: Identifiable, Equatable, Sendable {
    public let id: String
    public var tool: String
    public var argsPreview: String
    public var outputPreview: String
    public var ok: Bool?
    public var outboxHold: Bool
    public var durationMs: Int?
}

public struct SubagentCardModel: Identifiable, Equatable, Sendable {
    public let id: String
    public var role: String
    public var roleZh: String
    public var title: String
    public var steps: [String]
    public var deltaText: String
    public var done: Bool
    public var ok: Bool
    public var summary: String
}

public struct DisplayMessage: Identifiable, Equatable, Sendable {
    public let id: String
    public let role: String // "user" | "assistant" | "system"
    public var content: String
    public var blocks: [MarkdownBlock]
    public var mentionedFiles: [String]
    public var workSteps: [WorkStepItem]
    public var subagents: [SubagentCardModel]
    public var outboxItems: [OutboxItemDTO]
    public var isStreaming: Bool
    public var isWorkExpanded: Bool
    public var elapsedSeconds: Int
    public var statusHint: String
    public var attachedFilenames: [String]
    /// Exact index of this message in the server session's raw `messages` array (used for edit & regenerate rewind).
    public var rawMessageIndex: Int?

    public init(
        id: String = UUID().uuidString,
        role: String,
        content: String,
        workSteps: [WorkStepItem] = [],
        subagents: [SubagentCardModel] = [],
        outboxItems: [OutboxItemDTO] = [],
        isStreaming: Bool = false,
        isWorkExpanded: Bool = false,
        elapsedSeconds: Int = 0,
        statusHint: String = "",
        attachedFilenames: [String] = [],
        rawMessageIndex: Int? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.blocks = role == "assistant" ? MarkdownBlockParser.parse(content) : []
        self.mentionedFiles = role == "assistant" ? MarkdownBlockParser.extractMentionedPaths(from: content) : []
        self.workSteps = workSteps
        self.subagents = subagents
        self.outboxItems = outboxItems
        self.isStreaming = isStreaming
        self.isWorkExpanded = isWorkExpanded
        self.elapsedSeconds = elapsedSeconds
        self.statusHint = statusHint
        self.attachedFilenames = attachedFilenames
        self.rawMessageIndex = rawMessageIndex
    }

    public mutating func reparse() {
        if role == "assistant" {
            blocks = MarkdownBlockParser.parse(content)
            mentionedFiles = MarkdownBlockParser.extractMentionedPaths(from: content)
        }
    }
}

@MainActor
@Observable
public final class ChatViewModel {
    public var sessionId: String?
    public var sessionTitle: String = "新对话"
    public var messages: [DisplayMessage] = []
    public var attachments: [PendingAttachment] = []
    public var inputText: String = ""
    public var isStreaming: Bool = false
    public var isThinkingPhase: Bool = false
    public var currentPhaseLabel: String = ""
    public var isUserScrolledUp: Bool = false
    public var sessionGrants: [String] = []
    public var sessionFiles: [String] = []

    // Doubao-style Edit & Regenerate state
    public var editingMessageId: String?
    public var editingDisplayIndex: Int?
    public var editingRawIndex: Int?

    // Per-session live display settings (from native top-left Liquid Glass Menu)
    public var showToolCalls: Bool = true
    public var showThinking: Bool = true
    public var foldFinishedTurns: Bool = true
    public var showMemoryUpdates: Bool = false
    public var workspaceDir: String = "/root"

    private var streamTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var lastReparseTime: ContinuousClock.Instant = .now
    private var turnStartedAt: Date?

    public init() {}

    public var isDraft: Bool {
        sessionId == nil && messages.isEmpty
    }

    public var totalMessageCount: Int { messages.count }

    public var isEditing: Bool { editingMessageId != nil }

    public func resetDraft(prefs: PreferencesStore) {
        stopStreaming(api: nil)
        sessionId = nil
        sessionTitle = "新对话"
        messages = []
        attachments = []
        inputText = ""
        isStreaming = false
        isThinkingPhase = false
        currentPhaseLabel = ""
        isUserScrolledUp = false
        sessionGrants = []
        sessionFiles = []
        editingMessageId = nil
        editingDisplayIndex = nil
        editingRawIndex = nil
        showToolCalls = prefs.defaultShowToolCalls
        showThinking = prefs.defaultShowThinking
        foldFinishedTurns = prefs.defaultFoldFinishedTurns
        showMemoryUpdates = prefs.defaultShowMemoryUpdates
    }

    public func toggleWorkExpanded(messageId: String) {
        guard let idx = messages.firstIndex(where: { $0.id == messageId }) else { return }
        messages[idx].isWorkExpanded.toggle()
    }

    public func loadSession(id: String, title: String, api: APIClient, prefs: PreferencesStore) async {
        stopStreaming(api: nil)
        sessionId = id
        sessionTitle = title
        editingMessageId = nil
        editingDisplayIndex = nil
        editingRawIndex = nil
        showToolCalls = prefs.defaultShowToolCalls
        showThinking = prefs.defaultShowThinking
        foldFinishedTurns = prefs.defaultFoldFinishedTurns
        showMemoryUpdates = prefs.defaultShowMemoryUpdates
        isUserScrolledUp = false
        sessionFiles = []

        do {
            async let detailTask = api.getSession(id: id)
            async let grantsTask = api.getSessionGrants(id: id)
            let detail = try await detailTask
            let grants = (try? await grantsTask) ?? []
            self.sessionGrants = grants
            self.sessionTitle = detail.title.isEmpty ? title : detail.title
            self.messages = Self.convertMessages(detail.messages)
            var fileSet = Set<String>()
            for m in self.messages {
                for p in m.mentionedFiles { fileSet.insert(p) }
            }
            self.sessionFiles = Array(fileSet).sorted()
        } catch {
            self.messages = [DisplayMessage(role: "system", content: "加载对话失败：\(error.localizedDescription)")]
        }
    }

    private static func convertMessages(_ raw: [ChatMessageDTO]) -> [DisplayMessage] {
        var result: [DisplayMessage] = []
        var pendingTools: [WorkStepItem] = []

        for (idx, msg) in raw.enumerated() {
            switch msg.role {
            case "user":
                pendingTools.removeAll()
                result.append(DisplayMessage(
                    id: "u-\(idx)",
                    role: "user",
                    content: msg.content,
                    rawMessageIndex: idx
                ))
            case "tool":
                let name = msg.toolName ?? "tool"
                let step = WorkStepItem(
                    id: msg.toolCallId ?? "t-\(idx)",
                    tool: name,
                    argsPreview: "",
                    outputPreview: String(msg.content.prefix(500)),
                    ok: true,
                    outboxHold: false,
                    durationMs: nil
                )
                pendingTools.append(step)
            case "assistant":
                if msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !msg.toolCalls.isEmpty {
                    for tc in msg.toolCalls {
                        pendingTools.append(WorkStepItem(
                            id: tc.id,
                            tool: tc.name,
                            argsPreview: String(tc.argumentsJson.prefix(200)),
                            outputPreview: "",
                            ok: true,
                            outboxHold: false,
                            durationMs: nil
                        ))
                    }
                    continue
                }
                result.append(DisplayMessage(
                    id: "a-\(idx)",
                    role: "assistant",
                    content: msg.content,
                    workSteps: pendingTools,
                    isWorkExpanded: false,
                    rawMessageIndex: idx
                ))
                pendingTools.removeAll()
            default:
                break
            }
        }
        if !pendingTools.isEmpty {
            result.append(DisplayMessage(id: "a-tail", role: "assistant", content: "", workSteps: pendingTools))
        }
        return result
    }

    // MARK: - Edit & Regenerate (Doubao Style via /api/sessions/{id}/rewind)

    public func beginEditing(messageId: String) {
        guard !isStreaming,
              let idx = messages.firstIndex(where: { $0.id == messageId && $0.role == "user" }) else {
            return
        }
        editingMessageId = messageId
        editingDisplayIndex = idx
        editingRawIndex = messages[idx].rawMessageIndex
        inputText = messages[idx].content
    }

    public func cancelEditing() {
        editingMessageId = nil
        editingDisplayIndex = nil
        editingRawIndex = nil
        inputText = ""
    }

    public func commitEditAndRegenerate(store: AppStore) async {
        guard let api = store.api,
              let sid = sessionId,
              let msgId = editingMessageId,
              let displayIdx = messages.firstIndex(where: { $0.id == msgId }) else {
            cancelEditing()
            return
        }

        let editedText = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !editedText.isEmpty else {
            store.showToast("内容不能为空", isError: true)
            return
        }

        // Resolve exact server raw message index (fallback to counting user messages if sent locally)
        var targetRawIdx = editingRawIndex ?? messages[displayIdx].rawMessageIndex
        if targetRawIdx == nil {
            let userOrdinal = messages[...displayIdx].filter { $0.role == "user" }.count - 1
            if let detail = try? await api.getSession(id: sid) {
                var seenUsers = 0
                for (rIdx, m) in detail.messages.enumerated() where m.role == "user" {
                    if seenUsers == userOrdinal {
                        targetRawIdx = rIdx
                        break
                    }
                    seenUsers += 1
                }
            }
        }

        guard let rewindCount = targetRawIdx else {
            store.showToast("无法定位该条消息记录", isError: true)
            cancelEditing()
            return
        }

        stopStreaming(api: api)
        do {
            _ = try await api.rewindSession(id: sid, messageCount: max(0, rewindCount))
            messages.removeSubrange(displayIdx...)
            editingMessageId = nil
            editingDisplayIndex = nil
            editingRawIndex = nil
            inputText = editedText
            await send(store: store)
        } catch {
            store.showToast("修改失败：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Sending & Streaming

    public func send(store: AppStore) async {
        guard let api = store.api else {
            store.showConnectSheet = true
            return
        }
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return }

        // If already running, treat as mid-task Steer!
        if isStreaming, let sid = sessionId {
            let steerMsg = text
            inputText = ""
            do {
                try await api.steerSession(id: sid, mode: "steer", instruction: steerMsg)
                store.showToast("已补充指令，助手正在调整方向")
            } catch {
                store.showToast(error.localizedDescription, isError: true)
            }
            return
        }

        let outgoingAttachments = attachments
        let outgoingText = text.isEmpty ? "请帮我分析这些附件。" : text
        inputText = ""
        attachments = []
        isUserScrolledUp = false
        HapticsEngine.button(store.prefs, style: .light)

        // Ensure session exists (lazy creation!)
        let activeSessionId: String
        if let existing = sessionId {
            activeSessionId = existing
        } else {
            do {
                let firstTitle = String(outgoingText.prefix(28))
                let created = try await api.createSession(title: firstTitle)
                activeSessionId = created.id
                sessionId = created.id
                sessionTitle = created.title.isEmpty ? firstTitle : created.title
                await store.refreshSessionsOnly()
            } catch {
                inputText = outgoingText
                attachments = outgoingAttachments
                store.showToast("创建对话失败：\(error.localizedDescription)", isError: true)
                return
            }
        }

        // Upload pending attachments
        var uploadedPaths: [String] = []
        var uploadedNames: [String] = []
        for att in outgoingAttachments {
            do {
                let resp = try await api.uploadFile(
                    dir: "/tmp/uusay-uploads",
                    name: att.filename,
                    data: att.data,
                    overwrite: false,
                    autoPrefix: true
                )
                uploadedPaths.append(resp.path)
                uploadedNames.append(att.filename)
                if !sessionFiles.contains(resp.path) {
                    sessionFiles.append(resp.path)
                }
            } catch {
                store.showToast("上传 \(att.filename) 失败：\(error.localizedDescription)", isError: true)
            }
        }

        // Append user + assistant placeholder messages
        let userMsgId = UUID().uuidString
        messages.append(DisplayMessage(
            id: userMsgId,
            role: "user",
            content: outgoingText,
            attachedFilenames: uploadedNames
        ))
        let assistantId = UUID().uuidString
        messages.append(DisplayMessage(
            id: assistantId,
            role: "assistant",
            content: "",
            isStreaming: true,
            isWorkExpanded: showToolCalls,
            elapsedSeconds: 0,
            statusHint: "正在思考..."
        ))

        isStreaming = true
        isThinkingPhase = true
        currentPhaseLabel = "正在思考..."
        turnStartedAt = Date()
        store.runningSessionIDs.insert(activeSessionId)

        startElapsedTimer(assistantId: assistantId)

        let req: URLRequest
        do {
            let provider = store.activeProviderForChat
            let profile = store.prefs.teamCollaborationEnabled ? "ams" : "single"
            req = try await api.makeChatRequest(
                sessionId: activeSessionId,
                message: outgoingText,
                providerId: provider?.id,
                model: store.selectedModelName.isEmpty ? provider?.model : store.selectedModelName,
                profile: profile,
                attachedFiles: uploadedPaths
            )
        } catch {
            finishStream(assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: error.localizedDescription)
            return
        }

        let stream = SSEStreamClient.stream(request: req)
        let shouldStream = store.prefs.streamReplies
        var bufferedDelta = ""

        streamTask = Task { [weak self] in
            do {
                for try await event in stream {
                    guard !Task.isCancelled, let self else { break }
                    guard let idx = self.messages.firstIndex(where: { $0.id == assistantId }) else { continue }

                    switch event {
                    case .phase(let ph):
                        self.isThinkingPhase = (ph == "thinking" || ph == "executing")
                        let label = ph == "thinking" ? "正在思考..." : (ph == "executing" ? "正在执行操作..." : ph)
                        self.currentPhaseLabel = label
                        self.messages[idx].statusHint = label

                    case .status(let txt):
                        if !txt.isEmpty {
                            self.currentPhaseLabel = txt
                            self.messages[idx].statusHint = txt
                        }

                    case .amsPhase(_, let label):
                        if !label.isEmpty {
                            self.currentPhaseLabel = "协作阶段 · \(label)"
                            self.messages[idx].statusHint = "协作 · \(label)"
                        }

                    case .delta(let text):
                        self.isThinkingPhase = false
                        if shouldStream {
                            self.messages[idx].content += text
                            self.throttledReparse(index: idx)
                        } else {
                            bufferedDelta += text
                        }

                    case .toolStart(let tid, let name, let args):
                        self.isThinkingPhase = true
                        self.currentPhaseLabel = "正在调用 \(Self.friendlyToolName(name))"
                        self.messages[idx].statusHint = self.currentPhaseLabel
                        self.messages[idx].workSteps.append(WorkStepItem(
                            id: tid,
                            tool: name,
                            argsPreview: String(args.prefix(240)),
                            outputPreview: "",
                            ok: nil,
                            outboxHold: false,
                            durationMs: nil
                        ))

                    case .toolResult(let tid, let name, let ok, let hold, let dur, let output):
                        if let sIdx = self.messages[idx].workSteps.firstIndex(where: { $0.id == tid }) {
                            self.messages[idx].workSteps[sIdx].ok = ok
                            self.messages[idx].workSteps[sIdx].outboxHold = hold
                            self.messages[idx].workSteps[sIdx].durationMs = dur
                            self.messages[idx].workSteps[sIdx].outputPreview = String(output.prefix(600))
                        } else {
                            self.messages[idx].workSteps.append(WorkStepItem(
                                id: tid,
                                tool: name,
                                argsPreview: "",
                                outputPreview: String(output.prefix(600)),
                                ok: ok,
                                outboxHold: hold,
                                durationMs: dur
                            ))
                        }

                    case .subagentStart(let sid, let role, let roleZh, let title):
                        self.messages[idx].subagents.append(SubagentCardModel(
                            id: sid, role: role, roleZh: roleZh, title: title,
                            steps: [], deltaText: "", done: false, ok: true, summary: ""
                        ))

                    case .subagentStep(let sid, let stepType, let tool, let ok, let summary, _):
                        if let saIdx = self.messages[idx].subagents.firstIndex(where: { $0.id == sid }) {
                            let mark = stepType == "tool_start" ? "执行" : (ok == true ? "完成" : "失败")
                            self.messages[idx].subagents[saIdx].steps.append("[\(mark)] \(Self.friendlyToolName(tool)) \(String(summary.prefix(80)))")
                        }

                    case .subagentDelta(let sid, let text):
                        if let saIdx = self.messages[idx].subagents.firstIndex(where: { $0.id == sid }) {
                            self.messages[idx].subagents[saIdx].deltaText += text
                        }

                    case .subagentDone(let sid, let ok, let summary):
                        if let saIdx = self.messages[idx].subagents.firstIndex(where: { $0.id == sid }) {
                            self.messages[idx].subagents[saIdx].done = true
                            self.messages[idx].subagents[saIdx].ok = ok
                            self.messages[idx].subagents[saIdx].summary = summary
                        }

                    case .outboxHold(let item):
                        self.messages[idx].outboxItems.append(item)
                        if !store.outboxItems.contains(where: { $0.id == item.id }) {
                            store.outboxItems.insert(item, at: 0)
                        }
                        self.currentPhaseLabel = "等待你的确认"
                        self.messages[idx].statusHint = "等待你的确认"

                    case .verify(let ok, let output):
                        self.messages[idx].workSteps.append(WorkStepItem(
                            id: "verify-\(UUID().uuidString)",
                            tool: "系统校验",
                            argsPreview: "",
                            outputPreview: String(output.prefix(400)),
                            ok: ok,
                            outboxHold: false,
                            durationMs: nil
                        ))

                    case .error(let msg):
                        if !msg.isEmpty {
                            self.messages[idx].content += (self.messages[idx].content.isEmpty ? "" : "\n\n") + "错误：\(msg)"
                            self.messages[idx].reparse()
                        }

                    case .done:
                        if !shouldStream && !bufferedDelta.isEmpty {
                            self.messages[idx].content += bufferedDelta
                            bufferedDelta = ""
                        }
                        self.messages[idx].reparse()
                    }
                }
                guard let self else { return }
                if !shouldStream && !bufferedDelta.isEmpty,
                   let idx = self.messages.firstIndex(where: { $0.id == assistantId }) {
                    self.messages[idx].content += bufferedDelta
                }
                self.finishStream(assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: nil)
            } catch {
                self?.finishStream(assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: error.localizedDescription)
            }
        }
    }

    public func stopStreaming(api: APIClient?) {
        streamTask?.cancel()
        streamTask = nil
        timerTask?.cancel()
        timerTask = nil
        if let sid = sessionId, let api, isStreaming {
            Task {
                try? await api.steerSession(id: sid, mode: "abort_executing", instruction: "")
            }
        }
        isStreaming = false
        isThinkingPhase = false
    }

    private func startElapsedTimer(assistantId: String) {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.isStreaming, let start = self.turnStartedAt else { break }
                if let idx = self.messages.firstIndex(where: { $0.id == assistantId }) {
                    self.messages[idx].elapsedSeconds = Int(Date().timeIntervalSince(start))
                }
            }
        }
    }

    private func throttledReparse(index: Int) {
        guard messages.indices.contains(index) else { return }
        let now = ContinuousClock.now
        if now - lastReparseTime >= .milliseconds(55) {
            lastReparseTime = now
            messages[index].reparse()
        }
    }

    private func finishStream(assistantId: String, sessionId: String, store: AppStore, errorText: String?) {
        timerTask?.cancel()
        timerTask = nil
        streamTask = nil
        isStreaming = false
        isThinkingPhase = false
        currentPhaseLabel = ""
        store.runningSessionIDs.remove(sessionId)

        if let idx = messages.firstIndex(where: { $0.id == assistantId }) {
            messages[idx].isStreaming = false
            if let errorText, !errorText.isEmpty {
                messages[idx].content += (messages[idx].content.isEmpty ? "" : "\n\n") + "连接中断：\(errorText)"
            }
            messages[idx].reparse()
            if foldFinishedTurns {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                    messages[idx].isWorkExpanded = false
                }
            }
            for p in messages[idx].mentionedFiles where !sessionFiles.contains(p) {
                sessionFiles.append(p)
            }
        }
        HapticsEngine.replyDone(store.prefs)
        Task {
            await store.refreshSessionsOnly()
            await store.refreshOutboxOnly()
            // Sync exact rawMessageIndex after turn completes so future edits hit exact server offset
            if let api = store.api, let detail = try? await api.getSession(id: sessionId) {
                await MainActor.run {
                    guard self.sessionId == sessionId else { return }
                    let serverUserIndices = detail.messages.enumerated().compactMap { $0.element.role == "user" ? $0.offset : nil }
                    var userSeen = 0
                    for mIdx in self.messages.indices where self.messages[mIdx].role == "user" {
                        if userSeen < serverUserIndices.count {
                            self.messages[mIdx].rawMessageIndex = serverUserIndices[userSeen]
                        }
                        userSeen += 1
                    }
                }
            }
        }
    }

    // MARK: - Inline Approvals

    public func approveOutbox(_ item: OutboxItemDTO, allowSession: Bool, store: AppStore) async {
        guard let api = store.api else { return }
        HapticsEngine.button(store.prefs, style: .medium)
        do {
            _ = try await api.approveOutbox(id: item.id, allowSession: allowSession)
            updateOutboxStatus(id: item.id, newStatus: "committed")
            store.showToast(allowSession ? "已执行，本对话同类操作将直接放行" : "已批准并执行")
            await store.refreshOutboxOnly()
            if let sid = sessionId, let grants = try? await api.getSessionGrants(id: sid) {
                sessionGrants = grants
            }
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    public func rejectOutbox(_ item: OutboxItemDTO, store: AppStore) async {
        guard let api = store.api else { return }
        HapticsEngine.button(store.prefs, style: .light)
        do {
            try await api.rejectOutbox(id: item.id)
            updateOutboxStatus(id: item.id, newStatus: "rejected")
            store.showToast("已拒绝该操作")
            await store.refreshOutboxOnly()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func updateOutboxStatus(id: String, newStatus: String) {
        for mIdx in messages.indices {
            if let oIdx = messages[mIdx].outboxItems.firstIndex(where: { $0.id == id }) {
                let old = messages[mIdx].outboxItems[oIdx]
                if let data = try? JSONEncoder().encode(old),
                   var dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    dict["status"] = newStatus
                    if let updatedData = try? JSONSerialization.data(withJSONObject: dict),
                       let updated = try? JSONDecoder().decode(OutboxItemDTO.self, from: updatedData) {
                        messages[mIdx].outboxItems[oIdx] = updated
                    }
                }
            }
        }
    }

    // MARK: - Trajectory Controls (Fork / Compact / Retry)

    public func forkAt(messageId: String, store: AppStore) async {
        guard let api = store.api, let sid = sessionId,
              let displayIdx = messages.firstIndex(where: { $0.id == messageId }) else { return }
        let msgCount = (messages[displayIdx].rawMessageIndex.map { $0 + 1 }) ?? max(1, displayIdx + 1)
        do {
            let forked = try await api.forkSession(id: sid, messageCount: msgCount, title: "\(sessionTitle) 分支")
            await store.refreshSessionsOnly()
            await loadSession(id: forked.id, title: forked.title, api: api, prefs: store.prefs)
            store.showToast("已创建新的分支对话")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    public func compactSession(store: AppStore) async {
        guard let api = store.api, let sid = sessionId else { return }
        do {
            _ = try await api.compactSession(id: sid)
            store.showToast("已整理压缩长对话上下文")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    public func retryLast(store: AppStore) async {
        guard let lastUser = messages.last(where: { $0.role == "user" }) else { return }
        inputText = lastUser.content
        await send(store: store)
    }

    public func clearGrants(store: AppStore) async {
        guard let api = store.api, let sid = sessionId else { return }
        do {
            try await api.clearSessionGrants(id: sid)
            sessionGrants = []
            store.showToast("已清空本对话的临时授权")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    public static func friendlyToolName(_ raw: String) -> String {
        switch raw {
        case "shell_exec", "run_shell": return "执行命令"
        case "fs_read": return "读取文件"
        case "fs_write": return "写入文件"
        case "fs_list": return "查看目录"
        case "fs_delete": return "删除文件"
        case "vps_verify": return "健康校验"
        case "vps_status": return "查看状态"
        case "memory_get": return "读取记忆"
        case "memory_put": return "更新记忆"
        default: return raw
        }
    }
}
