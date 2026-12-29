import Foundation
import QuartzCore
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
    public var attachedThumbnails: [Data]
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
        attachedThumbnails: [Data] = [],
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
        self.attachedThumbnails = attachedThumbnails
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
    // Current conversation is a projection of one independent ConversationState.
    // Switching sessions only swaps this reference; background streams keep their own state.
    public var activeState: ConversationState = ConversationState()

    private var sessionStates: [String: ConversationState] = [:]

    public var sessionId: String? {
        get { activeState.sessionId }
        set { activeState.sessionId = newValue }
    }
    public var sessionTitle: String {
        get { activeState.title }
        set { activeState.title = newValue }
    }
    public var messages: [DisplayMessage] {
        get { activeState.messages }
        set { activeState.messages = newValue }
    }
    public var isStreaming: Bool {
        get { activeState.isStreaming }
        set { activeState.isStreaming = newValue }
    }
    public var isThinkingPhase: Bool {
        get { activeState.isThinkingPhase }
        set { activeState.isThinkingPhase = newValue }
    }
    public var currentPhaseLabel: String {
        get { activeState.currentPhaseLabel }
        set { activeState.currentPhaseLabel = newValue }
    }
    public var isLoadingSession: Bool { activeState.isLoadingSession }
    public var sessionGrants: [String] {
        get { activeState.grants }
        set { activeState.grants = newValue }
    }
    public var sessionFiles: [String] {
        get { activeState.files }
        set { activeState.files = newValue }
    }
    public var ifcInteg: String {
        get { activeState.ifcInteg }
        set { activeState.ifcInteg = newValue }
    }

    public var attachments: [PendingAttachment] = []
    public var inputText: String = ""
    public var isUserScrolledUp: Bool = false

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

    public init() {}

    public var isDraft: Bool {
        sessionId == nil && messages.isEmpty
    }

    public var totalMessageCount: Int { messages.count }

    public var isEditing: Bool { editingMessageId != nil }

    /// Resets the visible draft only. Running streams in other sessions are untouched.
    public func resetDraft(prefs: PreferencesStore) {
        activeState = ConversationState()
        attachments = []
        inputText = ""
        isUserScrolledUp = false
        editingMessageId = nil
        editingDisplayIndex = nil
        editingRawIndex = nil
        showToolCalls = prefs.defaultShowToolCalls
        showThinking = prefs.defaultShowThinking
        foldFinishedTurns = prefs.defaultFoldFinishedTurns
        showMemoryUpdates = prefs.defaultShowMemoryUpdates
    }

    /// Full reset used when switching/disconnecting the host node.
    public func resetAll(prefs: PreferencesStore, api: APIClient? = nil) {
        stopAllStreams(api: api, abortRemote: api != nil)
        for (_, state) in sessionStates {
            state.loadGeneration &+= 1
            state.isLoadingSession = false
        }
        sessionStates.removeAll()
        resetDraft(prefs: prefs)
    }

    public func forgetSession(id: String) {
        if let state = sessionStates[id] {
            state.loadGeneration &+= 1
            stopStreamingState(state, api: nil, abortRemote: false)
            sessionStates.removeValue(forKey: id)
            if activeState === state {
                activeState = ConversationState()
            }
        }
        SessionDiskCache.remove(id: id)
    }

    public func toggleWorkExpanded(messageId: String) {
        guard let idx = messages.firstIndex(where: { $0.id == messageId }) else { return }
        messages[idx].isWorkExpanded.toggle()
    }

    public func loadSession(id: String, title: String, api: APIClient, prefs: PreferencesStore) async {
        // Drafts and pending attachments are per visible conversation.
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

        // Swap the visible state FIRST, before touching disk or network. The old
        // implementation synchronously loaded + converted the disk cache before
        // assigning activeState; on long conversations that blocked the main
        // thread during the sidebar transition and felt like a total app freeze.
        let state: ConversationState
        let isNewState: Bool
        if let existing = sessionStates[id] {
            state = existing
            isNewState = false
        } else {
            let created = ConversationState(sessionId: id, title: title)
            created.isLoadingSession = true
            sessionStates[id] = created
            state = created
            isNewState = true
        }
        activeState = state
        state.loadGeneration &+= 1
        let gen = state.loadGeneration
        if state.title.isEmpty || state.title == "新对话" { state.title = title }

        // A live streaming state is newer than anything the server would return.
        if state.isStreaming {
            state.isLoadingSession = false
            return
        }

        if isNewState || !state.hasLoadedOnce {
            if state.messages.isEmpty { state.isLoadingSession = true }
            let cached = await Task.detached(priority: .userInitiated) { [id] in
                SessionDiskCache.load(id: id)
            }.value
            guard gen == state.loadGeneration, !state.isStreaming else { return }
            if let cached {
                let converted = await Task.detached(priority: .userInitiated) {
                    Self.convertMessages(cached.detail.messages, sessionId: id)
                }.value
                // The user may have switched again while the disk cache decoded.
                guard gen == state.loadGeneration, !state.isStreaming else { return }
                state.messages = converted
                state.grants = cached.grants
                state.files = Self.collectFiles(from: converted)
                state.title = cached.detail.title.isEmpty ? title : cached.detail.title
                if let integ = cached.detail.ifcInteg, !integ.isEmpty { state.ifcInteg = integ }
                state.hasLoadedOnce = true
                state.isLoadingSession = false
            }
        }

        do {
            async let detailTask = api.getSession(id: id)
            async let grantsTask = api.getSessionGrants(id: id)
            let detail = try await detailTask
            let grants = (try? await grantsTask) ?? []
            let converted = await Task.detached(priority: .userInitiated) {
                Self.convertMessages(detail.messages, sessionId: id)
            }.value
            guard gen == state.loadGeneration, !state.isStreaming else { return }
            state.grants = grants
            state.title = detail.title.isEmpty ? title : detail.title
            if let integ = detail.ifcInteg, !integ.isEmpty { state.ifcInteg = integ }
            state.messages = converted
            state.files = Self.collectFiles(from: converted)
            state.hasLoadedOnce = true
            state.isLoadingSession = false
            SessionDiskCache.save(id: id, detail: detail, grants: grants)
        } catch {
            guard gen == state.loadGeneration else { return }
            state.isLoadingSession = false
            if state.messages.isEmpty {
                state.messages = [DisplayMessage(role: "system", content: "加载对话失败：\(error.localizedDescription)")]
            }
        }
    }

    /// DEBUG-only fixture used by UI tests to reproduce session-to-session
    /// switching without a live server. Mirrors the real load path's observable
    /// state changes (sidebar close -> swap active state -> render rows).
    public func loadDemoSession(id: String, title: String, messages texts: [String]) {
        inputText = ""
        attachments = []
        let state = ConversationState(sessionId: id, title: title)
        var built: [DisplayMessage] = []
        for (idx, text) in texts.enumerated() {
            built.append(DisplayMessage(
                id: idx % 2 == 0 ? "\(id)-u-\(idx)" : "\(id)-a-\(idx)",
                role: idx % 2 == 0 ? "user" : "assistant",
                content: text,
                rawMessageIndex: idx
            ))
        }
        state.messages = built
        state.hasLoadedOnce = true
        state.isLoadingSession = false
        sessionStates[id] = state
        activeState = state
    }

    private static func collectFiles(from messages: [DisplayMessage]) -> [String] {
        var fileSet = Set<String>()
        for m in messages {
            for p in m.mentionedFiles { fileSet.insert(p) }
        }
        return Array(fileSet).sorted()
    }

    nonisolated private static func convertMessages(_ raw: [ChatMessageDTO], sessionId: String) -> [DisplayMessage] {
        var result: [DisplayMessage] = []
        var pendingTools: [WorkStepItem] = []

        for (idx, msg) in raw.enumerated() {
            switch msg.role {
            case "user":
                pendingTools.removeAll()
                result.append(DisplayMessage(
                    id: "\(sessionId)-u-\(idx)",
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
                    id: "\(sessionId)-a-\(idx)",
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
            result.append(DisplayMessage(id: "\(sessionId)-a-tail", role: "assistant", content: "", workSteps: pendingTools))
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
        let state = activeState

        // If already running, treat as mid-task Steer!
        if state.isStreaming, let sid = state.sessionId {
            guard !text.isEmpty else {
                store.showToast("回复生成中暂不能发送附件，请先停止生成", isError: true)
                return
            }
            let originalInput = inputText
            let steerGeneration = state.loadGeneration
            inputText = ""
            do {
                try await api.steerSession(id: sid, mode: "steer", instruction: text)
                store.showToast("已补充指令，助手正在调整方向")
            } catch {
                if activeState === state, state.loadGeneration == steerGeneration, inputText.isEmpty {
                    inputText = originalInput
                }
                store.showToast(error.localizedDescription, isError: true)
            }
            return
        }

        let rawInput = inputText
        let outgoingAttachments = attachments
        let outgoingText = text.isEmpty ? "请帮我分析这些附件。" : text
        let sendGen = state.loadGeneration
        let originSessionId = state.sessionId
        inputText = ""
        attachments = []
        isUserScrolledUp = false
        HapticsEngine.button(store.prefs, style: .light)

        // Ensure session exists (lazy creation). The captured state keeps owning this turn
        // even if the user switches to another conversation while it is being created.
        let activeSessionId: String
        if let existing = state.sessionId {
            activeSessionId = existing
        } else {
            do {
                let firstTitle = String(outgoingText.prefix(28))
                let created = try await api.createSession(title: firstTitle)
                guard state.loadGeneration == sendGen, state.sessionId == nil else { return }
                activeSessionId = created.id
                state.sessionId = created.id
                state.title = created.title.isEmpty ? firstTitle : created.title
                sessionStates[created.id] = state
                await store.refreshSessionsOnly()
            } catch {
                guard state.loadGeneration == sendGen, state.sessionId == originSessionId else { return }
                if activeState === state {
                    restoreFailedDraft(rawInput: rawInput, sentAttachments: outgoingAttachments)
                }
                store.showToast("创建对话失败：\(error.localizedDescription)", isError: true)
                return
            }
        }

        var uploadedPaths: [String] = []
        var uploadedNames: [String] = []
        var uploadedThumbs: [Data] = []
        for att in outgoingAttachments {
            guard state.loadGeneration == sendGen, state.sessionId == activeSessionId else { return }
            do {
                let resp = try await api.uploadFile(
                    dir: "",
                    name: att.filename,
                    data: att.data,
                    overwrite: false,
                    autoPrefix: true
                )
                uploadedPaths.append(resp.path)
                uploadedNames.append(att.filename)
                if att.isImage {
                    let rawData = att.data
                    let thumb = await Task.detached(priority: .userInitiated) {
                        ImageDownsampler.thumbnailJPEG(from: rawData, maxPixel: 240)
                    }.value
                    if let thumb { uploadedThumbs.append(thumb) }
                }
            } catch {
                guard state.loadGeneration == sendGen, state.sessionId == activeSessionId else { return }
                if activeState === state {
                    restoreFailedDraft(rawInput: rawInput, sentAttachments: outgoingAttachments)
                }
                store.showToast("上传 \(att.filename) 失败：\(error.localizedDescription)", isError: true)
                return
            }
        }
        guard state.loadGeneration == sendGen, state.sessionId == activeSessionId else { return }
        for path in uploadedPaths where !state.files.contains(path) {
            state.files.append(path)
        }

        // Append user + assistant placeholder messages to the captured conversation state.
        let userMsgId = UUID().uuidString
        state.messages.append(DisplayMessage(
            id: userMsgId,
            role: "user",
            content: outgoingText,
            attachedFilenames: uploadedNames,
            attachedThumbnails: uploadedThumbs
        ))
        let assistantId = UUID().uuidString
        state.messages.append(DisplayMessage(
            id: assistantId,
            role: "assistant",
            content: "",
            isStreaming: true,
            isWorkExpanded: showToolCalls,
            elapsedSeconds: 0,
            statusHint: "正在思考..."
        ))
        state.liveTail.begin(messageId: assistantId, statusHint: "正在思考...")

        let turnId = UUID()
        state.activeTurnId = turnId
        state.isStreaming = true
        state.isThinkingPhase = true
        state.currentPhaseLabel = "正在思考..."
        state.turnStartedAt = Date()
        state.streamBuffer = ""
        state.streamMessageId = assistantId
        state.hasLoadedOnce = true
        store.runningSessionIDs.insert(activeSessionId)

        startElapsedTimer(for: state, assistantId: assistantId)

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
            finishStream(state: state, assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: error.localizedDescription, turnId: turnId)
            return
        }

        guard state.isStreaming, state.activeTurnId == turnId else {
            finishStream(state: state, assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: nil, turnId: turnId, userStopped: true)
            return
        }

        let stream = SSEStreamClient.stream(request: req)
        let shouldStream = store.prefs.streamReplies
        var bufferedDelta = ""
        if shouldStream {
            startFlushLoop(for: state, assistantId: assistantId)
        }

        state.streamTask = Task { [weak self, weak state] in
            guard let state else { return }
            do {
                for try await event in stream {
                    guard !Task.isCancelled else { break }
                    guard let idx = state.messages.firstIndex(where: { $0.id == assistantId }) else { continue }

                    switch event {
                    case .phase(let ph):
                        if ph == "awaiting_approval" {
                            state.isThinkingPhase = false
                            state.liveTail.isAwaitingApproval = true
                            state.currentPhaseLabel = "等待你的确认"
                            state.liveTail.statusHint = "已暂停，等待你的确认"
                        } else {
                            state.isThinkingPhase = (ph == "thinking" || ph == "executing")
                            if ph == "executing" || ph == "thinking" {
                                state.liveTail.isAwaitingApproval = false
                                state.liveTail.awaitingOutboxId = nil
                            }
                            let label = ph == "thinking" ? "正在思考..." : (ph == "executing" ? "正在执行操作..." : ph)
                            state.currentPhaseLabel = label
                            state.liveTail.statusHint = label
                        }

                    case .status(let txt):
                        if !txt.isEmpty {
                            state.currentPhaseLabel = txt
                            state.liveTail.statusHint = txt
                        }

                    case .amsPhase(_, let label):
                        if !label.isEmpty {
                            state.currentPhaseLabel = "协作阶段 · \(label)"
                            state.liveTail.statusHint = "协作 · \(label)"
                        }

                    case .delta(let text):
                        state.isThinkingPhase = false
                        state.liveTail.isAwaitingApproval = false
                        if shouldStream {
                            // Coalesce tokens; a time-delta display loop feeds LiveTailState
                            // without touching the [DisplayMessage] array.
                            state.streamBuffer += text
                            state.streamMessageId = assistantId
                        } else {
                            bufferedDelta += text
                        }

                    case .toolStart(let tid, let name, let args):
                        state.isThinkingPhase = true
                        state.currentPhaseLabel = "正在调用 \(Self.friendlyToolName(name))"
                        state.liveTail.statusHint = state.currentPhaseLabel
                        state.messages[idx].workSteps.append(WorkStepItem(
                            id: tid,
                            tool: name,
                            argsPreview: String(args.prefix(240)),
                            outputPreview: "",
                            ok: nil,
                            outboxHold: false,
                            durationMs: nil
                        ))

                    case .toolResult(let tid, let name, let ok, let hold, let dur, let output):
                        if let sIdx = state.messages[idx].workSteps.firstIndex(where: { $0.id == tid }) {
                            state.messages[idx].workSteps[sIdx].ok = ok
                            state.messages[idx].workSteps[sIdx].outboxHold = hold
                            state.messages[idx].workSteps[sIdx].durationMs = dur
                            state.messages[idx].workSteps[sIdx].outputPreview = String(output.prefix(600))
                        } else {
                            state.messages[idx].workSteps.append(WorkStepItem(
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
                        state.messages[idx].subagents.append(SubagentCardModel(
                            id: sid, role: role, roleZh: roleZh, title: title,
                            steps: [], deltaText: "", done: false, ok: true, summary: ""
                        ))

                    case .subagentStep(let sid, let stepType, let tool, let ok, let summary, _):
                        if let saIdx = state.messages[idx].subagents.firstIndex(where: { $0.id == sid }) {
                            let mark = stepType == "tool_start" ? "执行" : (ok == true ? "完成" : "失败")
                            state.messages[idx].subagents[saIdx].steps.append("[\(mark)] \(Self.friendlyToolName(tool)) \(String(summary.prefix(80)))")
                        }

                    case .subagentDelta(let sid, let text):
                        if let saIdx = state.messages[idx].subagents.firstIndex(where: { $0.id == sid }) {
                            state.messages[idx].subagents[saIdx].deltaText += text
                        }

                    case .subagentDone(let sid, let ok, let summary):
                        if let saIdx = state.messages[idx].subagents.firstIndex(where: { $0.id == sid }) {
                            state.messages[idx].subagents[saIdx].done = true
                            state.messages[idx].subagents[saIdx].ok = ok
                            state.messages[idx].subagents[saIdx].summary = summary
                        }

                    case .outboxHold(let item):
                        if !state.messages[idx].outboxItems.contains(where: { $0.id == item.id }) {
                            state.messages[idx].outboxItems.append(item)
                        }
                        if !store.outboxItems.contains(where: { $0.id == item.id }) {
                            store.outboxItems.insert(item, at: 0)
                        }
                        state.isThinkingPhase = false
                        state.liveTail.isAwaitingApproval = true
                        state.liveTail.awaitingOutboxId = item.id
                        state.currentPhaseLabel = "等待你的确认"
                        state.liveTail.statusHint = "已暂停，等待你的确认"

                    case .approvalWait(let outboxId, _, _, _):
                        state.isThinkingPhase = false
                        state.liveTail.isAwaitingApproval = true
                        state.liveTail.awaitingOutboxId = outboxId
                        state.currentPhaseLabel = "等待你的确认"
                        state.liveTail.statusHint = "已暂停，等待你的确认"

                    case .approvalResolved(let outboxId, let status, let summary):
                        state.liveTail.isAwaitingApproval = false
                        state.liveTail.awaitingOutboxId = nil
                        state.liveTail.statusHint = status == "rejected" ? "已拒绝，正在调整..." : "已收到确认，继续执行..."
                        state.currentPhaseLabel = state.liveTail.statusHint
                        self?.updateOutboxStatus(
                            state: state,
                            id: outboxId,
                            newStatus: status,
                            resultSummary: summary.isEmpty ? nil : summary
                        )

                    case .outboxReceipt(let items):
                        for r in items {
                            self?.updateOutboxStatus(
                                state: state,
                                id: r.id,
                                newStatus: r.status,
                                resultSummary: r.resultSummary.isEmpty ? nil : r.resultSummary
                            )
                            if state.liveTail.awaitingOutboxId == r.id {
                                state.liveTail.isAwaitingApproval = false
                                state.liveTail.awaitingOutboxId = nil
                            }
                        }
                        Task { await store.refreshOutboxOnly() }

                    case .ifc(let integ):
                        if !integ.isEmpty {
                            state.ifcInteg = integ
                        }

                    case .verify(let ok, let output):
                        state.messages[idx].workSteps.append(WorkStepItem(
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
                            if !shouldStream && !bufferedDelta.isEmpty {
                                state.liveTail.appendChunk(bufferedDelta)
                                bufferedDelta = ""
                            } else if shouldStream {
                                self?.flushStreamBuffer(state: state)
                            }
                            let prefix = state.liveTail.fullRawText.isEmpty ? "" : "\n\n"
                            state.liveTail.appendChunk("\(prefix)错误：\(msg)")
                        }

                    case .done:
                        if !shouldStream && !bufferedDelta.isEmpty {
                            state.liveTail.appendChunk(bufferedDelta)
                            bufferedDelta = ""
                        } else if shouldStream {
                            self?.flushStreamBuffer(state: state)
                        }
                    }
                }
                guard let self else { return }
                if Task.isCancelled {
                    self.finishStream(state: state, assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: nil, turnId: turnId, userStopped: true)
                    return
                }
                if !shouldStream && !bufferedDelta.isEmpty {
                    state.liveTail.appendChunk(bufferedDelta)
                }
                self.finishStream(state: state, assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: nil, turnId: turnId)
            } catch {
                if Task.isCancelled {
                    self?.finishStream(state: state, assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: nil, turnId: turnId, userStopped: true)
                } else {
                    self?.finishStream(state: state, assistantId: assistantId, sessionId: activeSessionId, store: store, errorText: error.localizedDescription, turnId: turnId)
                }
            }
        }
    }

    /// 先本地停流；若当前正在生成，再等待服务端中止确认后再返回。
    public func stopStreamingAndAbort(api: APIClient?) async {
        let state = activeState
        let shouldAbort = state.isStreaming
        let sid = state.sessionId
        stopStreamingState(state, api: nil, abortRemote: false)
        if shouldAbort, let sid, let api {
            try? await api.steerSession(id: sid, mode: "abort_executing", instruction: "")
        }
    }

    /// Stops only the conversation currently on screen.
    public func stopStreaming(api: APIClient?) {
        stopStreamingState(activeState, api: api, abortRemote: api != nil)
    }

    /// Stops every live conversation and waits for remote abort confirmation.
    public func stopAllStreamsAndAbort(api: APIClient?) async {
        var seen = Set<ObjectIdentifier>()
        var targets: [ConversationState] = [activeState]
        for state in sessionStates.values { targets.append(state) }
        var abortSids: [String] = []
        for state in targets {
            let oid = ObjectIdentifier(state)
            guard !seen.contains(oid) else { continue }
            seen.insert(oid)
            if state.isStreaming, let sid = state.sessionId { abortSids.append(sid) }
            stopStreamingState(state, api: nil, abortRemote: false)
        }
        if let api {
            for sid in abortSids {
                try? await api.steerSession(id: sid, mode: "abort_executing", instruction: "")
            }
        }
    }

    /// Stops every live conversation (used when switching hosts / disconnecting).
    public func stopAllStreams(api: APIClient?, abortRemote: Bool) {
        var seen = Set<ObjectIdentifier>()
        var targets: [ConversationState] = [activeState]
        for state in sessionStates.values { targets.append(state) }
        for state in targets {
            let oid = ObjectIdentifier(state)
            guard !seen.contains(oid) else { continue }
            seen.insert(oid)
            stopStreamingState(state, api: api, abortRemote: abortRemote)
        }
    }

    private func stopStreamingState(_ state: ConversationState, api: APIClient?, abortRemote: Bool) {
        state.streamTask?.cancel()
        state.streamTask = nil
        state.flushTask?.cancel()
        state.flushTask = nil
        state.timerTask?.cancel()
        state.timerTask = nil
        if abortRemote, let api, state.isStreaming, let sid = state.sessionId {
            Task {
                try? await api.steerSession(id: sid, mode: "abort_executing", instruction: "")
            }
        }
        state.isStreaming = false
        state.isThinkingPhase = false
    }

    private func startElapsedTimer(for state: ConversationState, assistantId: String) {
        state.timerTask?.cancel()
        state.timerTask = Task { [weak state] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let state, state.isStreaming, let start = state.turnStartedAt else { break }
                if state.liveTail.messageId == assistantId {
                    state.liveTail.elapsedSeconds = Int(Date().timeIntervalSince(start))
                }
            }
        }
    }

    /// Smoothly drains streamed tokens on grapheme boundaries using elapsed wall
    /// time into `LiveTailState`, keeping `[DisplayMessage]` immutable mid-stream.
    private func startFlushLoop(for state: ConversationState, assistantId: String) {
        state.flushTask?.cancel()
        state.flushTask = Task { [weak state] in
            var lastTime = CACurrentMediaTime()
            var carry: Double = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(12))
                guard let state, state.isStreaming else { break }
                let now = CACurrentMediaTime()
                let dt = min(0.05, max(0.008, now - lastTime))
                lastTime = now
                guard state.streamMessageId == assistantId, !state.streamBuffer.isEmpty else {
                    carry = 0
                    continue
                }
                let pending = state.streamBuffer
                let ratePerSec = min(420.0, max(36.0, Double(pending.count) * 10.0))
                carry += ratePerSec * dt
                let count = Int(carry)
                guard count > 0 else { continue }
                carry -= Double(count)
                let take = min(pending.count, count)
                let cut = pending.index(pending.startIndex, offsetBy: take)
                let chunk = String(pending[..<cut])
                state.streamBuffer = String(pending[cut...])
                state.liveTail.appendChunk(chunk)
            }
        }
    }

    /// Drains any remaining buffered tokens into `LiveTailState`.
    private func flushStreamBuffer(state: ConversationState) {
        guard !state.streamBuffer.isEmpty else { return }
        let chunk = state.streamBuffer
        state.streamBuffer = ""
        state.liveTail.appendChunk(chunk)
    }

    private func finishStream(state: ConversationState, assistantId: String, sessionId: String, store: AppStore, errorText: String?, turnId: UUID, userStopped: Bool = false) {
        flushStreamBuffer(state: state)
        state.flushTask?.cancel()
        state.flushTask = nil

        let isCurrentTurn = (state.activeTurnId == turnId)
        if isCurrentTurn {
            state.activeTurnId = nil
            state.timerTask?.cancel()
            state.timerTask = nil
            state.streamTask = nil
            state.isStreaming = false
            state.isThinkingPhase = false
            state.currentPhaseLabel = ""
        }
        store.runningSessionIDs.remove(sessionId)

        let streamedRaw = state.liveTail.messageId == assistantId ? state.liveTail.fullRawText : ""
        let elapsed = state.liveTail.messageId == assistantId ? state.liveTail.elapsedSeconds : 0
        if state.liveTail.messageId == assistantId {
            state.liveTail.clear()
        }

        if let idx = state.messages.firstIndex(where: { $0.id == assistantId }) {
            state.messages[idx].isStreaming = false
            if !streamedRaw.isEmpty {
                state.messages[idx].content = streamedRaw
            }
            if elapsed > 0 {
                state.messages[idx].elapsedSeconds = elapsed
            }
            if let errorText, !errorText.isEmpty, !userStopped {
                state.messages[idx].content += (state.messages[idx].content.isEmpty ? "" : "\n\n") + "连接中断：\(errorText)"
            }
            state.messages[idx].reparse()
            if foldFinishedTurns && !userStopped {
                if activeState === state {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                        state.messages[idx].isWorkExpanded = false
                    }
                } else {
                    state.messages[idx].isWorkExpanded = false
                }
            }
            for p in state.messages[idx].mentionedFiles where !state.files.contains(p) {
                state.files.append(p)
            }
        }
        if activeState === state {
            if isCurrentTurn && !userStopped {
                HapticsEngine.replyDone(store.prefs)
            }
        }
        Task { [weak state] in
            guard let state, let api = store.api else { return }

            // How many completed assistant replies existed before this turn.
            // The server response is only accepted if it contains a NEWER assistant
            // message than this baseline; otherwise (server lag, or a failed new
            // reply) the previous turn's reply must never be copied into this bubble.
            let priorAssistantCount = state.messages.reduce(0) { partial, msg in
                partial + ((msg.role == "assistant" && msg.id != assistantId
                            && !msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ? 1 : 0)
            }

            func newServerReply(in detail: SessionDetail) -> String? {
                let assistants = detail.messages.filter {
                    $0.role == "assistant" && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                guard assistants.count > priorAssistantCount else { return nil }
                return assistants.last?.content
            }

            @MainActor func localBubbleIsEmpty() -> Bool {
                guard state.sessionId == sessionId,
                      state.messages.last?.id == assistantId,
                      let idx = state.messages.firstIndex(where: { $0.id == assistantId }) else { return false }
                return state.messages[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }

            var detail: SessionDetail?
            if state.activeTurnId == nil, state.sessionId == sessionId {
                detail = try? await api.getSession(id: sessionId)
            }
            var serverReply = detail.flatMap { newServerReply(in: $0) }

            // Give the server a beat to commit the final assistant message if the
            // live stream delivered nothing and the first fetch came back empty.
            if serverReply == nil, state.activeTurnId == nil, state.sessionId == sessionId {
                let bubbleEmpty = localBubbleIsEmpty()
                if bubbleEmpty || detail == nil {
                    try? await Task.sleep(for: .milliseconds(bubbleEmpty ? 360 : 160))
                    if state.activeTurnId == nil, state.sessionId == sessionId {
                        detail = try? await api.getSession(id: sessionId)
                        serverReply = detail.flatMap { newServerReply(in: $0) }
                    }
                }
            }

            if let detail, state.activeTurnId == nil, state.sessionId == sessionId {
                if state.messages.last?.id == assistantId,
                   let idx = state.messages.firstIndex(where: { $0.id == assistantId }) {
                    let localEmpty = state.messages[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    if let serverReply {
                        if serverReply != state.messages[idx].content {
                            state.messages[idx].content = serverReply
                            state.messages[idx].reparse()
                        }
                    } else if localEmpty {
                        state.messages[idx].content = "未收到回复内容，请重试。"
                        state.messages[idx].reparse()
                    }
                }
                let serverUserIndices = detail.messages.enumerated().compactMap { $0.element.role == "user" ? $0.offset : nil }
                var userSeen = 0
                for mIdx in state.messages.indices where state.messages[mIdx].role == "user" {
                    if userSeen < serverUserIndices.count {
                        state.messages[mIdx].rawMessageIndex = serverUserIndices[userSeen]
                    }
                    userSeen += 1
                }
                if let integ = detail.ifcInteg, !integ.isEmpty {
                    state.ifcInteg = integ
                }
                SessionDiskCache.save(id: sessionId, detail: detail, grants: state.grants)
            } else if state.activeTurnId == nil, state.sessionId == sessionId, localBubbleIsEmpty(),
                      let idx = state.messages.firstIndex(where: { $0.id == assistantId }) {
                // Network fetch failed entirely — still never leave a dead blank bubble.
                state.messages[idx].content = "未收到回复内容，请重试。"
                state.messages[idx].reparse()
            }
            await store.refreshSessionsOnly()
            await store.refreshOutboxOnly()
        }
    }

    // MARK: - Inline Approvals & Session Trust

    public func endorseCurrentSession(store: AppStore) async {
        guard let api = store.api, let sid = sessionId else { return }
        HapticsEngine.button(store.prefs, style: .medium)
        do {
            _ = try await api.endorseSession(id: sid, source: "ios_owner_tap")
            ifcInteg = "owner_endorsed"
            store.showToast("已信任当前对话，助手可正常执行文件与维护操作")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    public func approveOutbox(_ item: OutboxItemDTO, allowSession: Bool, store: AppStore) async {
        guard let api = store.api else { return }
        HapticsEngine.button(store.prefs, style: .medium)
        do {
            let res = try await api.approveOutbox(id: item.id, allowSession: allowSession)
            let summary = res.objectValue?["item"]?.objectValue?["result_summary"]?.stringValue
                ?? res.objectValue?["result_summary"]?.stringValue
            let status = res.objectValue?["item"]?.objectValue?["status"]?.stringValue ?? "committed"
            updateOutboxStatus(state: activeState, id: item.id, newStatus: status, resultSummary: summary)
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
            updateOutboxStatus(state: activeState, id: item.id, newStatus: "rejected")
            store.showToast("已拒绝该操作")
            await store.refreshOutboxOnly()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func updateOutboxStatus(state: ConversationState, id: String, newStatus: String, resultSummary: String? = nil) {
        for mIdx in state.messages.indices {
            if let oIdx = state.messages[mIdx].outboxItems.firstIndex(where: { $0.id == id }) {
                state.messages[mIdx].outboxItems[oIdx].status = newStatus
                if let resultSummary, !resultSummary.isEmpty {
                    state.messages[mIdx].outboxItems[oIdx].resultSummary = resultSummary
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
        case "outbox_status": return "查询审批状态"
        case "memory_get": return "读取记忆"
        case "memory_put": return "更新记忆"
        default: return raw
        }
    }
}
