import SwiftUI

public struct ChatScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @FocusState private var isInputFocused: Bool
    @State private var composerHeight: CGFloat = 68
    @State private var topBarHeight: CGFloat = 56
    @State private var isPlusExpanded = false
    @State private var showScrollOrb = false
    @State private var scrollToBottomToken = 0
    @State private var showSessionFilesSheet = false
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false
    @State private var currentSessionIdForDeletion: String?

    public init() {}

    public var body: some View {
        let chat = store.chat

        ZStack(alignment: .top) {
            // No opaque square background here: RootContainerView's rounded card is the
            // single surface owner, so the sidebar corner can never leak a white square.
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
                    ChatMessageListRepresentable(
                        store: store,
                        messages: chat.messages,
                        sessionId: chat.sessionId,
                        topInset: topBarHeight + 10,
                        bottomInset: composerHeight + 10,
                        scrollToBottomToken: scrollToBottomToken,
                        callbacks: messageCallbacks,
                        onScrolledUpChange: { scrolledUp in
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                showScrollOrb = scrolledUp
                            }
                        }
                    )
                    .onTapGesture {
                        if isPlusExpanded {
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) {
                                isPlusExpanded = false
                            }
                        }
                        isInputFocused = false
                    }
                }
            }
            .safeAreaBar(edge: .top) {
                floatingTopBar
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        if height > 20, abs(height - topBarHeight) > 0.5 {
                            topBarHeight = height
                        }
                    }
            }
            .safeAreaBar(edge: .bottom) {
                bottomChrome
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: chat.sessionId) { _, _ in
            showScrollOrb = false
            if isPlusExpanded {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) {
                    isPlusExpanded = false
                }
            }
        }
        .onChange(of: chat.messages.isEmpty) { _, isEmpty in
            if isEmpty { showScrollOrb = false }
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
                                    UUSAYCardDivider(leadingInset: 54)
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

    private var messageCallbacks: ChatMessageListCallbacks {
        ChatMessageListCallbacks(
            onToggleWork: { messageId in
                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                    store.chat.toggleWorkExpanded(messageId: messageId)
                }
            },
            onEditUserMessage: { messageId in
                HapticsEngine.button(store.prefs, style: .light)
                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                    store.chat.beginEditing(messageId: messageId)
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
            onFork: { messageId in
                Task { await store.chat.forkAt(messageId: messageId, store: store) }
            },
            onRetry: { messageId in
                Task { await store.chat.retryTurn(messageId: messageId, store: store) }
            }
        )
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

    // MARK: - Bottom Safe-Area Inset Chrome (scroll orb overlay + composer)

    private var bottomChrome: some View {
        ComposerIslandView(isInputFocused: $isInputFocused, isPlusExpanded: $isPlusExpanded)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { newHeight in
                if newHeight > 32, abs(newHeight - composerHeight) > 1 {
                    composerHeight = newHeight
                }
            }
            .overlay(alignment: .top) {
                if showScrollOrb && !store.chat.messages.isEmpty {
                    Button {
                        showScrollOrb = false
                        scrollToBottomToken &+= 1
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 38, height: 38)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 44)
                    .uusayGlassCircle(interactive: true)
                    .offset(y: -54)
                    .transition(.scale(scale: 0.82).combined(with: .opacity))
                    .accessibilityLabel("回到底部")
                }
            }
    }

    // MARK: - Floating Liquid Glass Top Bar (Unified Native Menu!)

    private var floatingTopBar: some View {
        @Bindable var chat = store.chat

        return GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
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
                            .frame(width: 44, height: 44)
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
                .frame(minWidth: 44, minHeight: 44)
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
                    HStack(spacing: 8) {
                        UUSAYPrismMark(size: 24, accent: store.prefs.accentTheme.color)
                        Text(store.activeModelDisplayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                    .padding(.trailing, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .tint(.primary)
                .accessibilityLabel("切换模型与本对话设置")

                Spacer(minLength: 4)

                // Top-right grouped Liquid Glass capsule: [ New Chat | More Menu ]
                HStack(spacing: 2) {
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
                            .frame(width: 44, height: 44)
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
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("更多操作")
                }
                .tint(.primary)
                .padding(.horizontal, 3)
                .uusayGlassCapsule(interactive: true)
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 8)
        }
    }

    // MARK: - Calm Empty Draft State

    private var emptyWelcomeView: some View {
        VStack(spacing: 18) {
            Spacer()
            UUSAYPrismMark(size: 56, accent: store.prefs.accentTheme.color)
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
