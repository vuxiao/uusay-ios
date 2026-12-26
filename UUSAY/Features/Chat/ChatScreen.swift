import SwiftUI

public struct ChatScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @FocusState private var isInputFocused: Bool
    @State private var keyboard = KeyboardObserver()
    @State private var composerHeight: CGFloat = 68
    @State private var isPlusExpanded = false
    @State private var isUserDrivenScroll = false
    @State private var showSessionFilesSheet = false
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false
    @State private var currentSessionIdForDeletion: String?

    public init() {}

    public var body: some View {
        let chat = store.chat

        ZStack(alignment: .top) {
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            // Living Aurora Wash behind top Liquid Glass chrome when thinking/executing
            AuroraThinkingWash(
                active: chat.isThinkingPhase || chat.isStreaming,
                mode: store.autonomyMode,
                rootTakeover: store.rootTakeoverActive
            )
            .ignoresSafeArea(edges: .top)

            // Native iOS 26 scroll-edge treatment: one full-bleed ScrollView, top bar & composer
            // are real safe-area insets so keyboard, home indicator and scroll insets are all
            // driven by the system (no hand-rolled keyboard height math, no dual blur sheets).
            ScrollViewReader { proxy in
                ScrollView {
                    if chat.messages.isEmpty {
                        emptyWelcomeView
                            .frame(maxWidth: .infinity)
                            .containerRelativeFrame(.vertical)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 18) {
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
                                .id(msg.id)
                            }
                            Color.clear
                                .frame(height: 12)
                                .id("chat-bottom-anchor")
                        }
                        .padding(.horizontal, UUSAYTheme.screenSideMargin)
                        .padding(.top, 10)
                        .padding(.bottom, 8)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                // Own Gaussian frosted bands live behind the top bar and the bottom composer;
                // hide the native scroll edge effect (broken/transparent on iOS 27 .soft).
                .scrollEdgeEffectHidden(true, for: .all)
                // 只让「用户自己拖动/惯性滚动」改变贴底状态；键盘弹起、输入岛展开或
                // 流式追加导致的内容位移不会被误判成「用户滑走了」，避免键盘弹起时不再自动回底。
                .onScrollPhaseChange { _, newPhase in
                    switch newPhase {
                    case .tracking, .interacting, .decelerating:
                        isUserDrivenScroll = true
                    default:
                        isUserDrivenScroll = false
                    }
                }
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    // 距内容底部的真实距离：把滚动偏移、容器高度与底部 contentInset
                    // （输入岛 + 底部安全区）都算进去，而不是依赖坐标空间容易混淆的 visibleRect。
                    let visibleBottom = geo.contentOffset.y + geo.containerSize.height - geo.contentInsets.bottom
                    return max(0, geo.contentSize.height - visibleBottom)
                } action: { _, distanceFromBottom in
                    if isUserDrivenScroll {
                        let scrolledUp = distanceFromBottom > 72
                        if scrolledUp != store.chat.isUserScrolledUp {
                            store.chat.isUserScrolledUp = scrolledUp
                        }
                    } else if distanceFromBottom < 12 && store.chat.isUserScrolledUp {
                        store.chat.isUserScrolledUp = false
                    }
                }
                // 点击回调只挂在滚动内容区域上（在 safeAreaInset 之前），
                // 这样点输入岛空白、顶栏空白或快滚球不会意外收起键盘 / 关闭附件面板。
                .onTapGesture {
                    if isPlusExpanded {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                            isPlusExpanded = false
                        }
                    }
                    isInputFocused = false
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    floatingTopBar
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    bottomChrome(proxy: proxy)
                }
                .onChange(of: chat.messages.count) { _, _ in
                    if !store.chat.isUserScrolledUp {
                        withAnimation(.easeOut(duration: 0.22)) {
                            proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                        }
                    }
                }
                .onChange(of: chat.messages.last?.content ?? "") { _, _ in
                    if store.chat.isStreaming && !store.chat.isUserScrolledUp {
                        proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                    }
                }
                .onChange(of: keyboard.isVisible) { _, visible in
                    if visible && !store.chat.isUserScrolledUp && !store.chat.messages.isEmpty {
                        withAnimation(.easeOut(duration: 0.25)) {
                            proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                        }
                    }
                }
                .onChange(of: chat.sessionId) { _, _ in
                    if isPlusExpanded {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                            isPlusExpanded = false
                        }
                    }
                }
                .onChange(of: chat.messages.first?.id) { _, _ in
                    // 载入历史会话 / 新建对话后消息列表整体替换（首条 id 变化），回到最新底部。
                    guard !store.chat.messages.isEmpty, !store.chat.isUserScrolledUp else { return }
                    proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                }
            }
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

    // MARK: - Bottom Safe-Area Inset Chrome (scroll orb + single-shell composer)

    private func bottomChrome(proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 8) {
            // Centered Scroll-to-Bottom Orb ABOVE composer (zero overlap!)
            if store.chat.isUserScrolledUp && !store.chat.messages.isEmpty {
                Button {
                    store.chat.isUserScrolledUp = false
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                        proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                    }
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
                .transition(.scale(scale: 0.82).combined(with: .opacity))
            }

            ComposerIslandView(isInputFocused: $isInputFocused, isPlusExpanded: $isPlusExpanded)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { newHeight in
                    if newHeight > 32 && abs(newHeight - composerHeight) > 1 {
                        composerHeight = newHeight
                    }
                }
        }
        // Space above the orb / island is the progressive fade-out tail of the Gaussian
        // backdrop; the band itself continues behind the home indicator.
        .padding(.top, 26)
        .uusayBottomChromeBackdrop()
        .onChange(of: composerHeight) { _, _ in
            // Keep the conversation glued to the rising input island while the tray / input
            // grows or shrinks, using the same spring as the reveal.
            guard !store.chat.isUserScrolledUp, !store.chat.messages.isEmpty else { return }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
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
        .padding(.bottom, 20)
        .uusayTopChromeBackdrop()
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
