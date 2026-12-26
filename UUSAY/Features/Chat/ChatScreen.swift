import SwiftUI

public struct ChatScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @FocusState private var isInputFocused: Bool
    @State private var isPlusExpanded = false
    @State private var showScrollOrb = false
    @State private var isAtBottom = true
    @State private var isUserScrolling = false
    @State private var lastScrollDistance: CGFloat = 0
    @State private var scrollPosition = ScrollPosition(edge: .bottom)
    @State private var bottomPinTask: Task<Void, Never>?
    @State private var keyboard = KeyboardObserver()
    @State private var showSessionFilesSheet = false
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false
    @State private var currentSessionIdForDeletion: String?

    public init() {}

    public var body: some View {
        let chat = store.chat

        ZStack(alignment: .top) {
            AuroraThinkingWash(
                active: chat.isThinkingPhase || chat.isStreaming,
                mode: store.autonomyMode,
                rootTakeover: store.rootTakeoverActive
            )
            .ignoresSafeArea(edges: .top)

            // The composer is a normal bottom row instead of a safeAreaBar.
            // Expanding the tray therefore shortens the message viewport from the
            // bottom while the input row itself stays anchored above the keyboard.
            VStack(spacing: 0) {
                Group {
                    if chat.messages.isEmpty {
                        if chat.isLoadingSession {
                            loadingSessionView
                        } else {
                            emptyWelcomeView
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    } else {
                        messageScrollView(chat: chat)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                bottomChrome
            }
        }
        .safeAreaBar(edge: .top) {
            floatingTopBar
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: chat.sessionId) { _, _ in
            resetScrollForNewConversation()
            if isPlusExpanded {
                withAnimation(.snappy(duration: 0.26, extraBounce: 0.02)) {
                    isPlusExpanded = false
                }
            }
        }
        .onChange(of: chat.messages.isEmpty) { _, isEmpty in
            if isEmpty { resetScrollForNewConversation() }
        }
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

    // MARK: - Message Scroll (exact-height stack + deterministic bottom pin)

    private func normalizedBottomDistance(_ geo: ScrollGeometry) -> CGFloat {
        let visibleHeight = max(1, geo.containerSize.height - geo.contentInsets.top - geo.contentInsets.bottom)
        let maxOffset = max(0, geo.contentSize.height - visibleHeight)
        let currentOffset = geo.contentOffset.y - (-geo.contentInsets.top)
        return max(0, maxOffset - currentOffset)
    }

    private func messageScrollView(chat: ChatViewModel) -> some View {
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
                    .id("chat-bottom-anchor")
            }
            .padding(.horizontal, UUSAYTheme.screenSideMargin)
            .padding(.top, UUSAYSpacing.sm)
            .padding(.bottom, UUSAYSpacing.xs)
        }
        .defaultScrollAnchor(.bottom)
        .scrollPosition($scrollPosition)
        // The message viewport owns the only vertical indicator in this stack.
        // Hiding it also prevents a stale indicator snapshot surviving session swaps.
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .onScrollPhaseChange { _, newPhase in
            switch newPhase {
            case .tracking, .interacting, .decelerating:
                isUserScrolling = true
            case .idle:
                isUserScrolling = false
                guard !chat.messages.isEmpty else { return }
                if lastScrollDistance <= 32 {
                    isAtBottom = true
                    if showScrollOrb {
                        withAnimation(UUSAYMotion.quick) { showScrollOrb = false }
                    }
                    if scrollPosition.edge != .bottom { pinToBottom(animated: false) }
                } else {
                    isAtBottom = false
                    if !showScrollOrb {
                        withAnimation(UUSAYMotion.quick) { showScrollOrb = true }
                    }
                }
            default:
                break
            }
        }
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            normalizedBottomDistance(geo)
        } action: { _, distance in
            lastScrollDistance = distance
            // Only an actual finger scroll may pull the viewport away from the tail.
            // Programmatic growth (streaming text, tool rows, keyboard changes) must
            // never flip the state and strand new content below the fold.
            guard isUserScrolling, !chat.messages.isEmpty else { return }
            if distance <= 28 {
                isAtBottom = true
                if showScrollOrb {
                    withAnimation(UUSAYMotion.quick) { showScrollOrb = false }
                }
            } else if distance > 56 {
                isAtBottom = false
                if !showScrollOrb {
                    withAnimation(UUSAYMotion.quick) { showScrollOrb = true }
                }
            }
        }
        .onChange(of: chat.messages.count) { oldCount, newCount in
            if newCount > oldCount {
                // User turn, assistant placeholder, or a freshly loaded session.
                followBottom(animated: false)
            } else if newCount == 0 {
                resetScrollForNewConversation()
            }
        }
        .onChange(of: chat.messages.last) { _, _ in
            // Streaming text, work-step updates and elapsed markers all change the
            // last row's height. Re-pin after each update instead of trusting the
            // scroll edge to infer growth from measurements.
            if isAtBottom && !isUserScrolling { pinToBottom(animated: false) }
        }
        .onChange(of: keyboard.height) { _, _ in
            if isAtBottom && !isUserScrolling { pinToBottom(animated: false) }
        }
    }

    private func pinToBottom(animated: Bool) {
        bottomPinTask?.cancel()
        isAtBottom = true
        if animated {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                scrollPosition.scrollTo(edge: .bottom)
            }
        } else {
            scrollPosition.scrollTo(edge: .bottom)
        }
        // Run one more pin after the layout pass in which a growing row received
        // its new height. This is what makes token streaming stick to the tail.
        bottomPinTask = Task { @MainActor in
            if animated {
                try? await Task.sleep(for: .milliseconds(380))
            } else {
                await Task.yield()
            }
            guard !Task.isCancelled, isAtBottom, !isUserScrolling else { return }
            scrollPosition.scrollTo(edge: .bottom)
        }
    }

    private func followBottom(animated: Bool) {
        isAtBottom = true
        isUserScrolling = false
        lastScrollDistance = 0
        if showScrollOrb {
            withAnimation(UUSAYMotion.quick) { showScrollOrb = false }
        }
        pinToBottom(animated: animated)
    }

    private func resetScrollForNewConversation() {
        bottomPinTask?.cancel()
        isAtBottom = true
        isUserScrolling = false
        showScrollOrb = false
        lastScrollDistance = 0
        scrollPosition = ScrollPosition(edge: .bottom)
        Task { @MainActor in
            await Task.yield()
            guard isAtBottom, !isUserScrolling else { return }
            scrollPosition = ScrollPosition(edge: .bottom)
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

    // MARK: - Bottom Safe-Area Inset Chrome (scroll orb overlay + compact composer)

    private var bottomChrome: some View {
        ComposerIslandView(isInputFocused: $isInputFocused, isPlusExpanded: $isPlusExpanded)
            .padding(.top, UUSAYSpacing.xs)
            .overlay(alignment: .top) {
                if showScrollOrb && !store.chat.messages.isEmpty {
                    Button {
                        followBottom(animated: true)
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
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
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
