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
    /// 标识当前进行中的回合，用于丢弃上一轮迟到收尾对全局状态的覆盖。
    private var activeTurnId: UUID?
    /// 会话加载代数：快速连点不同会话时，只接受最后一次加载的结果。
    private var loadGeneration = 0

    public init() {}

    public var isDraft: Bool {
        sessionId == nil && messages.isEmpty
    }

    public var totalMessageCount: Int { messages.count }

    public var isEditing: Bool { editingMessageId != nil }

    public func resetDraft(prefs: PreferencesStore) {
        stopStreaming(api: nil)
        loadGeneration &+= 1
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
        loadGeneration &+= 1
        let gen = loadGeneration
        sessionId = id
        sessionTitle = title
        // 切换会话时清掉上一条会话遗留的草稿与待发附件，避免误发到别的对话里。
        inputText = ""
        attachments = []
        editingMessageId = nil
        editingDisplayIndex = nil
        editingRawIndex = nil
        showToolCalls = prefs.defaultShowToolCalls
        showThinking = prefs.defaultShowThinking
        foldFinishedTurns = prefs.defaultFoldFinishedTurns
        showMemoryUpdates = prefs.defaultShowMemoryUpdates
        isUserScrolledUp = false
        sessionGrants = []
        sessionFiles = []

        do {
            async let detailTask = api.getSession(id: id)
            async let grantsTask = api.getSessionGrants(id: id)
            let detail = try await detailTask
            let grants = (try? await grantsTask) ?? []
            guard gen == loadGeneration, sessionId == id else { return }
            self.sessionGrants = grants
            self.sessionTitle = detail.title.isEmpty ? title : detail.title
            self.messages = Self.convertMessages(detail.messages)
            var fileSet = Set<String>()
            for m in self.messages {
                for p in m.mentionedFiles { fileSet.insert(p) }
            }
            self.sessionFiles = Array(fileSet).sorted()
        } catch {
            guard gen == loadGeneration, sessionId == id else { return }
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
        guard let rewindCount = await resolveRawUserIndex(displayUserIdx: displayIdx, api: api, sid: sid) else {
            store.showToast("无法定位该条消息记录", isError: true)
            cancelEditing()
            return
        }

        await stopStreamingAndAbort(api: api)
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

    /// 把本地展示用的用户消息下标换算成服务端 `messages` 原始数组下标。
    /// 优先用 `rawMessageIndex`；草稿态本地追加的消息还没同步过下标时，回退到按「第几条用户消息」顺序对齐。
    private func resolveRawUserIndex(displayUserIdx: Int, api: APIClient, sid: String) async -> Int? {
        if let raw = messages[displayUserIdx].rawMessageIndex { return raw }
        let userOrdinal = messages[...displayUserIdx].filter { $0.role == "user" }.count - 1
        guard userOrdinal >= 0, let detail = try? await api.getSession(id: sid) else { return nil }
        var seenUsers = 0
        for (rIdx, m) in detail.messages.enumerated() where m.role == "user" {
            if seenUsers == userOrdinal { return rIdx }
            seenUsers += 1
        }
        return nil
    }

    /// 重试某一轮：把会话回退到该助手回复之前的用户消息处，再用原文重新生成。
    /// 旧实现无论点哪条都只重发最后一条用户消息，且不会回退服务端记录，会重复叠加消息。
    public func retryTurn(messageId: String, store: AppStore) async {
        guard let api = store.api, let sid = sessionId else { return }
        guard let anchorIdx = messages.firstIndex(where: { $0.id == messageId }),
              let userIdx = messages[...anchorIdx].lastIndex(where: { $0.role == "user" }) else { return }
        let original = messages[userIdx].content
        guard !original.isEmpty else { return }

        await stopStreamingAndAbort(api: api)
        guard let rewindCount = await resolveRawUserIndex(displayUserIdx: userIdx, api: api, sid: sid) else {
            store.showToast("无法定位该条消息记录", isError: true)
            return
        }
        do {
            _ = try await api.rewindSession(id: sid, messageCount: max(0, rewindCount))
            messages.removeSubrange(userIdx...)
            inputText = original
            await send(store: store)
        } catch {
            store.showToast("重试失败：\(error.localizedDescription)", isError: true)
        }
    }

    /// 发送前失败（创建会话/上传附件失败）时把草稿还回输入框。
    /// 若失败等待期间用户已经开始输入新内容，则保留新内容、不直接覆盖。
    private func restoreFailedDraft(rawInput: String, sentAttachments: [PendingAttachment]) {
        if inputText.isEmpty || inputText == rawInput {
            inputText = rawInput
        } else if !rawInput.isEmpty && inputText != rawInput {
            inputText = rawInput + "\n" + inputText
        }
        if attachments.isEmpty {
            attachments = sentAttachments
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
            // 生成中不支持补传附件（附件只能在开新回合时上传）；避免发出空指令。
            guard !text.isEmpty else {
                store.showToast("回复生成中暂不能发送附件，请先停止生成", isError: true)
                return
            }
            let originalInput = inputText
            let steerGeneration = loadGeneration
            inputText = ""
            do {
                try await api.steerSession(id: sid, mode: "steer", instruction: text)
                store.showToast("已补充指令，助手正在调整方向")
            } catch {
                // 失败时把用户刚输入的内容还回输入框，不让补充指令凭空丢失；
                // 但若等待期间已切换会话，就不能把旧会话的补充指令塞进新会话输入框。
                if loadGeneration == steerGeneration, inputText.isEmpty { inputText = originalInput }
                store.showToast(error.localizedDescription, isError: true)
            }
            return
        }

        let rawInput = inputText
        let outgoingAttachments = attachments
        let outgoingText = text.isEmpty ? "请帮我分析这些附件。" : text
        // 发送上下文快照：创建会话/上传附件期间若用户切了会话或新建对话，
        // 这次发送必须作废，不能把消息追加进新会话或把界面劫持回旧会话。
        let sendGen = loadGeneration
        let originSessionId = sessionId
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
                guard loadGeneration == sendGen, sessionId == nil else { return }
                activeSessionId = created.id
                sessionId = created.id
                sessionTitle = created.title.isEmpty ? firstTitle : created.title
                await store.refreshSessionsOnly()
            } catch {
                guard loadGeneration == sendGen, sessionId == originSessionId else { return }
                restoreFailedDraft(rawInput: rawInput, sentAttachments: outgoingAttachments)
                store.showToast("创建对话失败：\(error.localizedDescription)", isError: true)
                return
            }
        }

        // Upload pending attachments. 任一附件失败就中止发送并把草稿原样还回，避免发出
        // 「请帮我分析这些附件」却没有附件、或只带了部分附件的错位消息。
        var uploadedPaths: [String] = []
        var uploadedNames: [String] = []
        for att in outgoingAttachments {
            guard loadGeneration == sendGen, sessionId == activeSessionId else { return }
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
            } catch {
                guard loadGeneration == sendGen, sessionId == activeSessionId else { return }
                restoreFailedDraft(rawInput: rawInput, sentAttachments: outgoingAttachments)
                store.showToast("上传 \(att.filename) 失败：\(error.localizedDescription)", isError: true)
                return
            }
        }
        guard loadGeneration == sendGen, sessionId == activeSessionId else { return }
        for path in uploadedPaths where !sessionFiles.contains(path) {
            sessionFiles.append(path)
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

        let turnId = UUID()
        activeTurnId = turnId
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
            finishStream(assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: error.localizedDescription, turnId: turnId)
            return
        }

        // 用户在请求构造期间点了「停止」（或已经开始下一轮）：不要再把流接上，
        // 否则界面显示已停止，后台却继续吐字、还会和下一轮抢全局流状态。
        guard isStreaming, activeTurnId == turnId else {
            finishStream(assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: nil, turnId: turnId, userStopped: true)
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
                            // 非流式模式下 delta 暂存在 bufferedDelta 里，先把已收到的正文落盘再追加错误，
                            // 避免错误提示跑到整段正文前面、顺序颠倒。
                            if !shouldStream && !bufferedDelta.isEmpty {
                                self.messages[idx].content += bufferedDelta
                                bufferedDelta = ""
                            }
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
                if Task.isCancelled {
                    // 用户主动停止：收尾时不算「回复完成」，不触发完成震动，也不写错误提示。
                    self.finishStream(assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: nil, turnId: turnId, userStopped: true)
                    return
                }
                if !shouldStream && !bufferedDelta.isEmpty,
                   let idx = self.messages.firstIndex(where: { $0.id == assistantId }) {
                    self.messages[idx].content += bufferedDelta
                }
                self.finishStream(assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: nil, turnId: turnId)
            } catch {
                if Task.isCancelled {
                    self?.finishStream(assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: nil, turnId: turnId, userStopped: true)
                } else {
                    self?.finishStream(assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: error.localizedDescription, turnId: turnId)
                }
            }
        }
    }

    /// 先本地停流；若当前正在生成，再等待服务端中止确认后再返回。
    /// 供「修改并重生成 / 重试」使用：避免异步 abort 请求晚到、误伤紧接着发起的新一轮生成。
    public func stopStreamingAndAbort(api: APIClient?) async {
        let shouldAbort = isStreaming
        let sid = sessionId
        stopStreaming(api: nil)
        if shouldAbort, let sid, let api {
            try? await api.steerSession(id: sid, mode: "abort_executing", instruction: "")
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

    private func finishStream(assistantId: String, sessionId: String, store: AppStore, errorText: String?, turnId: UUID, userStopped: Bool = false) {
        // 只有本轮仍是「当前回合」时才允许清空全局流状态：
        // 防止用户「停止后立刻发下一条」时，上一轮迟到的收尾把新回合的 streamTask / isStreaming 一起清掉。
        let isCurrentTurn = (activeTurnId == turnId)
        if isCurrentTurn {
            activeTurnId = nil
            timerTask?.cancel()
            timerTask = nil
            streamTask = nil
            isStreaming = false
            isThinkingPhase = false
            currentPhaseLabel = ""
            store.runningSessionIDs.remove(sessionId)
        } else if self.sessionId != sessionId {
            // 上一轮迟到的收尾：只要当前已不在同一会话，仍要摘掉旧会话的「运行中」标记，
            // 但绝不碰新回合的 streamTask / timerTask / isStreaming。
            store.runningSessionIDs.remove(sessionId)
        }

        if let idx = messages.firstIndex(where: { $0.id == assistantId }) {
            messages[idx].isStreaming = false
            if let errorText, !errorText.isEmpty, !userStopped {
                messages[idx].content += (messages[idx].content.isEmpty ? "" : "\n\n") + "连接中断：\(errorText)"
            }
            messages[idx].reparse()
            if foldFinishedTurns && !userStopped {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                    messages[idx].isWorkExpanded = false
                }
            }
            for p in messages[idx].mentionedFiles where !sessionFiles.contains(p) {
                sessionFiles.append(p)
            }
        }
        if isCurrentTurn && !userStopped {
            HapticsEngine.replyDone(store.prefs)
        }
        Task {
            await store.refreshSessionsOnly()
            await store.refreshOutboxOnly()
            // Sync exact rawMessageIndex after turn completes so future edits hit exact server offset
            if let api = store.api, self.activeTurnId == nil, self.sessionId == sessionId,
               let detail = try? await api.getSession(id: sessionId) {
                await MainActor.run {
                    guard self.sessionId == sessionId, self.activeTurnId == nil else { return }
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
                messages[mIdx].outboxItems[oIdx].status = newStatus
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
        guard !isStreaming else {
            store.showToast("回复生成中，请先停止再压缩上下文", isError: true)
            return
        }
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
