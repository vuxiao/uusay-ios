import Combine
import SwiftUI
import UIKit

public struct ChatScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var isInputFocused: Bool
    @State private var isPlusExpanded = false
    @State private var isFollowingTail = true
    @State private var isUserScrolling = false
    @State private var bottomDistance: CGFloat = 0
    @State private var bottomPinTask: Task<Void, Never>?
    @State private var tailFollowTask: Task<Void, Never>?
    @State private var suppressTailTask: Task<Void, Never>?
    @State private var suppressTailPin = false
    @State private var userScrollBegan = false
    @State private var keyboard = KeyboardObserver()
    @State private var showSessionFilesSheet = false
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false
    @State private var currentSessionIdForDeletion: String?

    public init() {}

    private let bottomAnchorID = "chat-bottom-anchor"

    public var body: some View {
        ScrollViewReader { proxy in
            chatContent(chat: store.chat, proxy: proxy)
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showSessionFilesSheet) {
            NavigationStack {
                UUSAYUnifiedPage(title: "本对话文件", leadingMode: .close) {
                    if store.chat.sessionFiles.isEmpty {
                        ContentUnavailableView("暂无关联文件", systemImage: "doc", description: Text("上传的文件或助手读写过的主机路径会自动汇集在这里。"))
                            .padding(.top, 24)
                    } else {
                        UUSAYCardGroup {
                            ForEach(Array(store.chat.sessionFiles.enumerated()), id: \.element) { idx, p in
                                Button {
                                    showSessionFilesSheet = false
                                    store.push(.editor(path: p))
                                } label: {
                                    UUSAYRowContent(icon: "doc.text", title: (p as NSString).lastPathComponent, subtitle: p, showsChevron: true)
                                }
                                .buttonStyle(.plain)
                                if idx < store.chat.sessionFiles.count - 1 {
                                    UUSAYCardDivider(leadingInset: 52)
                                }
                            }
                        }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog("删除当前对话？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let sid = currentSessionIdForDeletion {
                    Task { await store.deleteSession(SessionSummary(id: sid, title: store.chat.sessionTitle)) }
                }
                currentSessionIdForDeletion = nil
            }
            Button("取消", role: .cancel) {
                currentSessionIdForDeletion = nil
            }
        } message: {
            Text("删除后服务端记录不可恢复。")
        }
        .alert("重命名对话", isPresented: $showRenameAlert) {
            TextField("新标题", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if let sid = store.chat.sessionId, !renameText.trimmingCharacters(in: .whitespaces).isEmpty {
                    let clean = renameText.trimmingCharacters(in: .whitespaces)
                    store.prefs.customSessionTitles[sid] = clean
                    store.chat.sessionTitle = clean
                }
            }
        }
        .onAppear {
            store.stopSpeechHandler = {
                MessageSpeechPlayer.shared.stop()
            }
        }
    }

    private func chatContent(chat: ChatViewModel, proxy: ScrollViewProxy) -> some View {
        ZStack(alignment: .top) {
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            AuroraThinkingWash(
                active: chat.isThinkingPhase || chat.isStreaming,
                mode: store.autonomyMode,
                rootTakeover: store.rootTakeoverActive
            )
            .ignoresSafeArea(edges: .top)

            Group {
                if chat.messages.isEmpty {
                    if chat.isLoadingSession {
                        loadingSessionView
                    } else {
                        emptyWelcomeView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    messageScrollView(chat: chat, proxy: proxy)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Native iOS 26 scroll-edge effect only samples content that physically
            // scrolls underneath a safe-area bar. Keeping the composer in a true
            // bottom bar restores the progressive blur behind the glass island.
            .safeAreaBar(edge: .top) {
                floatingTopBar
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                bottomChrome(proxy: proxy)
            }
        }
        .onChange(of: chat.sessionId) { _, _ in
            resetScrollForNewConversation(proxy: proxy)
            if chat.isStreaming {
                startTailFollowLoop(chat: chat, proxy: proxy)
            }
            if isPlusExpanded {
                withAnimation(UUSAYMotion.standard) {
                    isPlusExpanded = false
                }
            }
        }
        .onChange(of: chat.messages.isEmpty) { _, isEmpty in
            if isEmpty { resetScrollForNewConversation(proxy: proxy) }
        }
        .onChange(of: chat.isStreaming) { _, streaming in
            if streaming {
                startTailFollowLoop(chat: chat, proxy: proxy)
            } else {
                tailFollowTask?.cancel()
                tailFollowTask = nil
                if isFollowingTail && !isUserScrolling && !suppressTailPin {
                    scheduleBottomPin(proxy: proxy, animated: false)
                }
            }
        }
        .onChange(of: isPlusExpanded) { _, _ in
            // The bottom safe-area bar is changing height; let the system resize the
            // scroll viewport without our tail pin calling scrollTo on every frame.
            beginComposerResize(proxy: proxy)
        }
        .onChange(of: store.voice.isRecording) { _, _ in
            beginComposerResize(proxy: proxy)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, isFollowingTail {
                scheduleBottomPin(proxy: proxy, animated: false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in
            if isFollowingTail {
                scheduleBottomPin(proxy: proxy, animated: false)
            }
        }
        .onAppear {
            if isFollowingTail {
                scheduleBottomPin(proxy: proxy, animated: false)
            }
            if chat.isStreaming {
                startTailFollowLoop(chat: chat, proxy: proxy)
            }
        }
        .onDisappear {
            bottomPinTask?.cancel()
            tailFollowTask?.cancel()
            suppressTailTask?.cancel()
        }
    }

    // MARK: - Message Scroll (explicit bottom anchor, real visible tail distance)

    private var shouldShowScrollOrb: Bool {
        !store.chat.messages.isEmpty && !isFollowingTail && bottomDistance > 56
    }

    private func messageScrollView(chat: ChatViewModel, proxy: ScrollViewProxy) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: UUSAYSpacing.lg) {
                ForEach(chat.messages) { msg in
                    MessageRowView(
                        message: msg,
                        onToggleWork: {
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                store.chat.toggleWorkExpanded(messageId: msg.id)
                            }
                        },
                        onEditUserMessage: {
                            HapticsEngine.button(store.prefs, style: .light)
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                store.chat.beginEditing(messageId: msg.id)
                            }
                            isInputFocused = true
                        },
                        onQuoteText: { selected in
                            HapticsEngine.button(store.prefs, style: .light)
                            let quoteBlock = selected
                                .components(separatedBy: "\n")
                                .prefix(6)
                                .map { "> \($0)" }
                                .joined(separator: "\n")
                            let cur = store.chat.inputText
                            store.chat.inputText = cur.isEmpty ? "\(quoteBlock)\n\n" : "\(cur)\n\(quoteBlock)\n\n"
                            isInputFocused = true
                        },
                        onFork: {
                            Task { await store.chat.forkAt(messageId: msg.id, store: store) }
                        },
                        onRetry: {
                            Task { await store.chat.retryTurn(messageId: msg.id, store: store) }
                        }
                    )
                }
                Color.clear
                    .frame(height: 1)
                    .id(bottomAnchorID)
                    .onGeometryChange(for: CGFloat.self) { geo in
                        geo.frame(in: .named("chatScrollContent")).maxY
                    } action: { _ in
                        // Content grew (streaming token, tool card, attachment).
                        // Keep the tail pinned without ever treating growth as a user scroll.
                        guard isFollowingTail, !isUserScrolling, !suppressTailPin else { return }
                        scheduleBottomPin(proxy: proxy, animated: false)
                    }
            }
            .padding(.horizontal, UUSAYTheme.screenSideMargin)
            .padding(.top, UUSAYSpacing.sm)
            .padding(.bottom, UUSAYSpacing.xs)
            .coordinateSpace(.named("chatScrollContent"))
        }
        // A session gets a fresh ScrollView + bottom anchor: no stale offset or
        // indicator snapshot can survive a session switch.
        .id(chat.sessionId ?? "__draft_chat__")
        .defaultScrollAnchor(.bottom)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .onAppear {
            if isFollowingTail { scheduleBottomPin(proxy: proxy, animated: false) }
        }
        .onScrollPhaseChange { _, newPhase in
            switch newPhase {
            case .tracking:
                // Only a real touch on the scroll view can begin a user detach.
                userScrollBegan = true
                isUserScrolling = true
            case .interacting, .decelerating:
                userScrollBegan = true
                isUserScrolling = true
            case .idle:
                isUserScrolling = false
                // Keyboard/composer/layout changes also pass through `.idle`.
                // They must never mark the conversation as scrolled away.
                guard userScrollBegan else { return }
                userScrollBegan = false
                guard !chat.messages.isEmpty else {
                    isFollowingTail = true
                    return
                }
                if bottomDistance <= 56 {
                    isFollowingTail = true
                    if bottomDistance > 2 && !suppressTailPin {
                        scheduleBottomPin(proxy: proxy, animated: false)
                    }
                } else {
                    isFollowingTail = false
                }
            case .animating:
                // Programmatic scrolls (send, keyboard relayout, orb tap) are not
                // user detaches.
                break
            @unknown default:
                break
            }
        }
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            // `visibleRect` is expressed in content coordinates. Its distance to
            // `contentSize.maxY` is exact, independent of safe-area insets/keyboard.
            max(0, geo.contentSize.height - geo.visibleRect.maxY)
        } action: { _, distance in
            bottomDistance = distance
            guard !chat.messages.isEmpty else { return }
            if isUserScrolling {
                if distance > 56 {
                    isFollowingTail = false
                } else if distance <= 24 {
                    isFollowingTail = true
                }
            } else if isFollowingTail, !suppressTailPin, distance > 4 {
                scheduleBottomPin(proxy: proxy, animated: false)
            }
        }
        .onChange(of: chat.messages.count) { oldCount, newCount in
            if newCount > oldCount {
                followBottom(proxy: proxy, animated: false)
            }
        }
        .onChange(of: chat.messages.last) { _, _ in
            guard isFollowingTail, !isUserScrolling, !suppressTailPin else { return }
            scheduleBottomPin(proxy: proxy, animated: false)
        }
        .onChange(of: keyboard.height) { _, _ in
            if isFollowingTail && !isUserScrolling && !suppressTailPin {
                scheduleBottomPin(proxy: proxy, animated: false)
            }
        }
    }

    /// While the message is streaming, keep a lightweight 30Hz tail pin alive.
    /// It does not depend on any single geometry callback firing; only a genuine
    /// user drag away from the bottom suspends it.
    private func startTailFollowLoop(chat: ChatViewModel, proxy: ScrollViewProxy) {
        tailFollowTask?.cancel()
        tailFollowTask = Task { @MainActor in
            while !Task.isCancelled {
                if !chat.isStreaming { break }
                if isFollowingTail && !isUserScrolling && !suppressTailPin {
                    proxy.scrollTo(bottomAnchorID, anchor: .bottom)
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    /// Composer height changes (plus tray, voice strip) animate the bottom
    /// safe-area bar. Suppress scroll pinning for that short window so the
    /// scroll view can follow the system resize without fighting it each frame.
    private func beginComposerResize(proxy: ScrollViewProxy) {
        suppressTailTask?.cancel()
        suppressTailPin = true
        suppressTailTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(360))
            guard !Task.isCancelled else { return }
            suppressTailPin = false
            if isFollowingTail && !isUserScrolling {
                scheduleBottomPin(proxy: proxy, animated: false)
            }
        }
    }

    private func scheduleBottomPin(proxy: ScrollViewProxy, animated: Bool) {
        guard !suppressTailPin else { return }
        bottomPinTask?.cancel()
        bottomPinTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, isFollowingTail, !isUserScrolling, !suppressTailPin else { return }
            if animated {
                withAnimation(UUSAYMotion.standard) {
                    proxy.scrollTo(bottomAnchorID, anchor: .bottom)
                }
                return
            }
            proxy.scrollTo(bottomAnchorID, anchor: .bottom)
            // Two quiet follow-up passes catch content that expanded after the
            // first layout pass (markdown blocks/reparse/table measurement).
            for delay in [50, 130] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, isFollowingTail, !isUserScrolling, !suppressTailPin else { return }
                proxy.scrollTo(bottomAnchorID, anchor: .bottom)
            }
        }
    }

    private func followBottom(proxy: ScrollViewProxy, animated: Bool) {
        isFollowingTail = true
        isUserScrolling = false
        userScrollBegan = false
        bottomDistance = 0
        scheduleBottomPin(proxy: proxy, animated: animated)
    }

    private func resetScrollForNewConversation(proxy: ScrollViewProxy) {
        bottomPinTask?.cancel()
        tailFollowTask?.cancel()
        tailFollowTask = nil
        suppressTailTask?.cancel()
        suppressTailPin = false
        isFollowingTail = true
        isUserScrolling = false
        userScrollBegan = false
        bottomDistance = 0
        bottomPinTask = Task { @MainActor in
            for delay in [0, 40, 160] {
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                guard !Task.isCancelled, isFollowingTail, !isUserScrolling else { return }
                await Task.yield()
                proxy.scrollTo(bottomAnchorID, anchor: .bottom)
            }
        }
    }

    private var loadingSessionView: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
            Text("正在加载对话…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Bottom Safe-Area Bar (scroll orb overlay + composer)

    private func bottomChrome(proxy: ScrollViewProxy) -> some View {
        ComposerIslandView(isInputFocused: $isInputFocused, isPlusExpanded: $isPlusExpanded)
            .padding(.top, UUSAYSpacing.xs)
            .overlay(alignment: .top) {
                if shouldShowScrollOrb {
                    Button {
                        followBottom(proxy: proxy, animated: true)
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: UUSAYSize.icon16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .uusayGlassCircle(interactive: true)
                    .offset(y: -UUSAYSize.control)
                    .transition(.scale(scale: 0.86).combined(with: .opacity))
                    .accessibilityLabel("回到底部")
                }
            }
    }

    // MARK: - Floating Liquid Glass Top Bar (Unified Native Menu!)

    private var floatingTopBar: some View {
        @Bindable var chat = store.chat

        return HStack(spacing: UUSAYSpacing.xs) {
                // Left: Sidebar Orb (=) with subtle status dot
                Button {
                    if isPlusExpanded {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                            isPlusExpanded = false
                        }
                    }
                    isInputFocused = false
                    HapticsEngine.sidebar(store.prefs)
                    withAnimation(UUSAYMotion.reveal) {
                        store.isSidebarOpen.toggle()
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        SidebarLinesIcon()
                            .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                            .contentShape(Circle())
                        if store.hasSidebarDot {
                            Circle()
                                .fill(store.sidebarDotColor)
                                .frame(width: 8, height: 8)
                                .overlay(Circle().strokeBorder(UUSAYTheme.surfaceBackground(scheme), lineWidth: 1.5))
                                .offset(x: -7, y: 8)
                        }
                    }
                }
                .buttonStyle(.plain)
                .frame(minWidth: UUSAYSize.control, minHeight: UUSAYSize.control)
                .uusayGlassCircle(interactive: true)
                .accessibilityLabel("打开侧边栏")

                // Unified Native iOS 26 Liquid Glass Menu for Model, Permission Tier & Chat Display!
                Menu {
                    Section("切换模型") {
                        let opts = store.availableModelOptions
                        if opts.isEmpty {
                            Button {
                                store.push(.providers)
                            } label: {
                                Label("暂未配置，点此添加接口", systemImage: "plus.circle")
                            }
                        } else {
                            ForEach(opts) { opt in
                                Button {
                                    Task { await store.selectModel(opt) }
                                } label: {
                                    let isSelected = opt.providerId == store.activeProviderId && opt.model == store.activeModelDisplayName
                                    Label(
                                        "\(opt.model)（\(opt.providerName)）",
                                        systemImage: isSelected ? "checkmark" : "cpu"
                                    )
                                }
                            }
                        }
                    }

                    Section("本对话显示") {
                        Toggle(isOn: $chat.showToolCalls) {
                            Label("工具调用", systemImage: "wrench.and.screwdriver")
                        }
                        Toggle(isOn: $chat.showThinking) {
                            Label("思考过程", systemImage: "sparkles")
                        }
                        Toggle(isOn: $chat.foldFinishedTurns) {
                            Label("完成后自动折叠", systemImage: "arrow.down.right.and.arrow.up.left")
                        }
                        Toggle(isOn: Binding(
                            get: { store.prefs.teamCollaborationEnabled },
                            set: { store.prefs.teamCollaborationEnabled = $0 }
                        )) {
                            Label("多代理协作", systemImage: "person.2")
                        }
                    }

                    if !chat.sessionGrants.isEmpty {
                        Section {
                            Button(role: .destructive) {
                                Task { await store.chat.clearGrants(store: store) }
                            } label: {
                                Label("清空本对话临时授权（\(chat.sessionGrants.count)）", systemImage: "shield.slash")
                            }
                        }
                    }

                    Divider()

                    Button {
                        store.push(.providers)
                    } label: {
                        Label("模型与接口管理", systemImage: "slider.horizontal.3")
                    }
                } label: {
                    HStack(spacing: UUSAYSpacing.xs) {
                        UUSAYPrismMark(size: UUSAYSize.avatar24, accent: store.prefs.accentTheme.color)
                        Text(store.activeModelDisplayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(UUSAYTheme.secondaryText(scheme))
                            .frame(width: UUSAYSize.icon16, height: UUSAYSize.icon16)
                    }
                    .padding(.horizontal, UUSAYSpacing.sm)
                    .frame(minHeight: UUSAYSize.control)
                    .contentShape(Capsule())
                }
                .tint(.primary)
                .uusayGlassCapsule(interactive: true)
                .accessibilityLabel("切换模型与本对话设置")

                Spacer(minLength: UUSAYSpacing.xxs)

                // Top-right grouped Liquid Glass capsule: [ New Chat | More Menu ]
                HStack(spacing: 0) {
                    Button {
                        isInputFocused = false
                        if isPlusExpanded {
                            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                                isPlusExpanded = false
                            }
                        }
                        store.startNewChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("发起新对话")

                    Menu {
                        Button {
                            showSessionFilesSheet = true
                        } label: {
                            Label("本对话文件 (\(store.chat.sessionFiles.count))", systemImage: "doc.text")
                        }
                        if store.chat.sessionId != nil {
                            Button {
                                Task { await store.chat.compactSession(store: store) }
                            } label: {
                                Label("压缩整理上下文", systemImage: "arrow.down.right.and.arrow.up.left")
                            }
                            Button {
                                renameText = store.chat.sessionTitle
                                showRenameAlert = true
                            } label: {
                                Label("重命名", systemImage: "pencil")
                            }
                        }
                        Divider()
                        Button {
                            store.push(.terminal)
                        } label: {
                            Label("操控台", systemImage: "apple.terminal")
                        }
                        Button {
                            store.push(.files(initialPath: "/root"))
                        } label: {
                            Label("系统文件", systemImage: "folder")
                        }
                        if let sid = store.chat.sessionId {
                            Divider()
                            Button(role: .destructive) {
                                currentSessionIdForDeletion = sid
                                showDeleteConfirm = true
                            } label: {
                                Label("删除当前对话", systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("更多操作")
                }
                .tint(.primary)
                .padding(.horizontal, UUSAYSpacing.xxs)
                .uusayGlassCapsule(interactive: true)
            }
            .padding(.horizontal, UUSAYSpacing.md)
            .padding(.top, UUSAYSpacing.xs)
            .padding(.bottom, UUSAYSpacing.xs)
    }

    // MARK: - Calm Empty Draft State

    private var emptyWelcomeView: some View {
        VStack(spacing: UUSAYSpacing.lg) {
            Spacer()
            UUSAYPrismMark(size: UUSAYSize.tile, accent: store.prefs.accentTheme.color)
            Text("今天想做点什么？")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
            if store.isOffline {
                Label("当前处于离线状态", systemImage: "wifi.slash")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if store.pendingOutboxCount > 0 {
                Button {
                    store.push(.outbox)
                } label: {
                    Label("有 \(store.pendingOutboxCount) 项操作等待确认", systemImage: "exclamationmark.shield")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.orange.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.bottom, 24)
    }
}
