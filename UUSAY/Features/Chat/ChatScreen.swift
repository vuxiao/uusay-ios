import Combine
import SwiftUI
import UIKit

private let chatBottomAnchorID = "uusay.chat.bottom.anchor"

/// Scroll state shared by the message thread and the floating back-to-bottom orb.
/// Keeping it in a small observable object means token-by-token content updates
/// never invalidate the composer or the rest of ChatScreen.
@MainActor
@Observable
final class ChatScrollModel {
    var bottomDistance: CGFloat = 0
    var composerGlobalFrame: CGRect = .zero
    /// Single scroll authority: the live ScrollViewReader owns positioning via
    /// one explicit bottom anchor. Mixing it with a `ScrollPosition` binding
    /// caused competing scroll transactions to deadlock after repeated session
    /// swaps, so edge tracking is intentionally left to `.defaultScrollAnchor`.
    @ObservationIgnored var scrollToBottomHandler: (() -> Void)?

    func jumpToBottom(animated: Bool) {
        let work = {
            self.scrollToBottomHandler?()
            self.bottomDistance = 0
        }
        if animated {
            withAnimation(UUSAYMotion.standard) { work() }
        } else {
            work()
        }
    }
}

public struct ChatScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @State private var isInputFocused = false
    @State private var keyboard = KeyboardObserver()
    @State private var scrollModel = ChatScrollModel()
    @State private var showSessionFilesSheet = false
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false
    @State private var currentSessionIdForDeletion: String?
    @State private var windowTopInset: CGFloat = WindowTopInsetProbe.current()
    @State private var windowBottomInset: CGFloat = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .compactMap { $0.keyWindow }
        .first?.safeAreaInsets.bottom ?? 0
    @State private var showPlusMenu = false
    @State private var plusMenuChoice: PlusMenuChoice?

    public init() {}

    public var body: some View {
        // Pin the chat canvas to the exact screen bounds. When the + tray grows
        // the bottom safeAreaBar's content can become taller than the keyboard-
        // reduced area; without a fixed top-aligned frame SwiftUI re-centers the
        // whole ZStack and drags the floating top bar into the status bar.
        GeometryReader { geo in
            chatContent(chat: store.chat)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
            .ignoresSafeArea(.container, edges: .top)
            .ignoresSafeArea(.keyboard)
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

    private func chatContent(chat: ChatViewModel) -> some View {
        ZStack(alignment: .top) {
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            AuroraThinkingWash(
                active: chat.isThinkingPhase || chat.isStreaming,
                mode: store.autonomyMode,
                rootTakeover: store.rootTakeoverActive
            )
            .ignoresSafeArea(edges: .top)

            ChatMessageArea(
                chat: chat,
                model: scrollModel,
                topContentInset: windowTopInset + UUSAYSize.control + UUSAYSpacing.sm,
                onFocusInput: { isInputFocused = true },
                onBackgroundTap: dismissKeyboard,
                placeholder: { emptyWelcomeView }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                bottomChrome
            }

            // The orb must live in the full-screen layer, not inside the bottom
            // safe-area bar: the bar's hosting container clips touches that fall
            // outside its own bounds, leaving a visible but untappable button.
            ChatScrollOrbLayer(model: scrollModel)
                .ignoresSafeArea()
                .zIndex(30)

            // Top bar is a plain top-aligned overlay instead of a safeAreaBar
            // inside the keyboard-ignored subtree: the ZStack itself already
            // starts at the status-bar inset, and keeping the bar out of
            // safeAreaBar stops iOS 26/27 from lifting it when the keyboard shows.
            floatingTopBar
                .padding(.top, windowTopInset)
                .frame(maxWidth: .infinity, alignment: .top)
                .zIndex(31)

            plusMenuLayer
                .zIndex(45)
        }
        // The composer bar used to sit inside SwiftUI's automatic keyboard
        // avoidance. With the keyboard up, changing the bar's height (opening
        // the + tray) made keyboard avoidance and the bar resize animate the
        // scroll view every frame — the jitter/white flash that never happened
        // with the keyboard hidden. Opt this subtree out of automatic avoidance
        // and lift the bar ourselves with a single animated inset below; the
        // scroll view still receives the bar's real height via safeAreaBar.
        // Ignore the keyboard on every edge for this subtree. Ignoring only the
        // bottom edge made iOS 26/27 push the top safeAreaBar upward by the
        // status-bar inset as soon as the keyboard appeared; the composer still
        // lifts itself explicitly via keyboardLift below.
        // The outer GeometryReader owns the full-screen, keyboard-ignored canvas;
        // this subtree only anchors its top bar to the stable window inset.
        .background(WindowTopInsetProbe { top in
            windowTopInset = max(windowTopInset, top)
        })
        .onChange(of: chat.sessionId) { _, _ in
            // The message area schedules the actual bottom-anchor scroll after
            // the new session's layout commits; here we only clear stale orb state.
            scrollModel.bottomDistance = 0
        }
    }

    // MARK: - Bottom Safe-Area Bar (composer + measured frame for floating orb)

    /// Keyboard overlap that our own bottom padding has to make up for. The
    /// bar already rests inside the container bottom safe area (home
    /// indicator), so only the part of the keyboard above that safe area is
    /// needed; using the raw overlap would leave a 34pt gap above the keyboard.
    private var keyboardLift: CGFloat {
        let overlap = keyboard.height
        guard overlap > 1 else { return 0 }
        // Keep a breathing gap between the island and the keyboard instead of
        // letting the glass shell sit flush against the first key row.
        return max(0, overlap - windowBottomInset) + 10
    }

    private var selectedModelOptionID: String {
        store.availableModelOptions.first {
            $0.providerId == store.activeProviderId && $0.model == store.activeModelDisplayName
        }?.id ?? ""
    }

    private var modelSelectionBinding: Binding<String> {
        Binding(
            get: { selectedModelOptionID },
            set: { id in
                guard let opt = store.availableModelOptions.first(where: { $0.id == id }) else { return }
                Task { await store.selectModel(opt) }
            }
        )
    }

    private var autonomySelectionBinding: Binding<AutonomyMode> {
        Binding(
            get: { store.autonomyMode },
            set: { mode in
                guard mode != store.autonomyMode else { return }
                Task { await store.setAutonomyMode(mode) }
            }
        )
    }

    // MARK: - Plus Attachment Menu (grows out of the island, bottom-aligned with it)

    private var plusMenuLayer: some View {
        GeometryReader { geo in
            if showPlusMenu, scrollModel.composerGlobalFrame != .zero {
                let frame = scrollModel.composerGlobalFrame
                let panelWidth = PlusAttachmentMenuView.width
                let panelHeight = PlusAttachmentMenuView.height
                // The measured frame is now the capsule itself (inside its outer
                // margin), so the menu's bottom-left corner shares the exact arc
                // of the glass shell in both compact idle and expanded states.
                let leading = min(max(frame.minX, 12), geo.size.width - panelWidth - 12)
                // The island frame is measured on ComposerIslandView itself (before
                // keyboard padding), so maxY is the bottom edge of the glass shell.
                // Aligning the panel bottom there makes the menu appear to grow out
                // of the composer and cover its left side, exactly like the reference.
                let bottomY = frame.maxY
                let centerY = bottomY - panelHeight / 2

                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { closePlusMenu() }

                    PlusAttachmentMenuView(
                        onPhotos: { pickFromPlusMenu(.photos) },
                        onCamera: { pickFromPlusMenu(.camera) },
                        onFiles: { pickFromPlusMenu(.files) }
                    )
                    .frame(width: panelWidth, height: panelHeight)
                    .position(x: leading + panelWidth / 2, y: centerY)
                    .transition(.scale(scale: 0.18, anchor: .bottomLeading).combined(with: .opacity))
                }
                .ignoresSafeArea()
            }
        }
        .allowsHitTesting(showPlusMenu)
    }

    private static let composerInset: CGFloat = 12

    private func closePlusMenu() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
            showPlusMenu = false
        }
    }

    private func pickFromPlusMenu(_ choice: PlusMenuChoice) {
        closePlusMenu()
        DispatchQueue.main.async {
            plusMenuChoice = choice
        }
    }

    private var bottomChrome: some View {
        ComposerIslandView(
            isInputFocused: $isInputFocused,
            showPlusMenu: $showPlusMenu,
            plusChoice: $plusMenuChoice,
            onShellFrameChange: { frame in
                scrollModel.composerGlobalFrame = frame
            }
        )
            .padding(.top, UUSAYSpacing.xs)
            .padding(.bottom, keyboardLift)
            // No second spring here: KeyboardObserver already drives height with
            // the system keyboard curve. Adding another animation made the island
            // and the empty-state icon move in two different timings.
    }

    private func dismissKeyboard() {
        guard isInputFocused || showPlusMenu else { return }
        showPlusMenu = false
        isInputFocused = false
    }

    // MARK: - Floating Liquid Glass Top Bar (Unified Native Menu!)

    /// A whisper of neutral tint makes the Liquid Glass controls read against a
    /// pure white canvas, matching the weight of ChatGPT's top bar instead of
    /// washing out to nearly invisible white.
    private var topBarGlassTint: Color? {
        scheme == .dark ? Color.white.opacity(0.035) : Color.black.opacity(0.05)
    }

    private var floatingTopBar: some View {
        @Bindable var chat = store.chat

        return GlassEffectContainer(spacing: UUSAYSpacing.xs) {
            HStack(spacing: UUSAYSpacing.xs) {
                // Left: Sidebar Orb (=) with subtle status dot
                Button {
                    isInputFocused = false
                    HapticsEngine.sidebar(store.prefs)
                    withAnimation(UUSAYMotion.reveal) {
                        store.isSidebarOpen.toggle()
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        SidebarLinesIcon()
                            .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                        if store.hasSidebarDot {
                            Circle()
                                .fill(store.sidebarDotColor)
                                .frame(width: 8, height: 8)
                                .overlay(Circle().strokeBorder(UUSAYTheme.surfaceBackground(scheme), lineWidth: 1.5))
                                .offset(x: -7, y: 8)
                        }
                    }
                    .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                }
                .buttonStyle(UUSAYGlassCircleButtonStyle(tint: topBarGlassTint))
                .accessibilityLabel("打开侧边栏")

                // Main Liquid Glass menu anchored on the model/avatar capsule:
                // 切换模型 → 模型列表子菜单（原生滚动，最多同时露出四行）
                // 多代理协作 / 标准模式 互斥切换
                // 权限模式 → 三种权限子菜单
                Menu {
                    Menu {
                        if store.availableModelOptions.isEmpty {
                            Button {
                                store.push(.providers)
                            } label: {
                                Label("暂未配置，点此添加接口", systemImage: "plus.circle")
                            }
                        } else {
                            ForEach(store.availableModelOptions) { opt in
                                Button {
                                    Task { await store.selectModel(opt) }
                                } label: {
                                    Label(
                                        opt.model,
                                        systemImage: opt.id == selectedModelOptionID ? "checkmark" : "circle"
                                    )
                                }
                            }
                        }
                    } label: {
                        Label("切换模型", systemImage: "cpu")
                    }

                    Divider()

                    Button {
                        HapticsEngine.button(store.prefs, style: .light)
                        store.prefs.teamCollaborationEnabled = true
                    } label: {
                        Label(
                            "多代理协作",
                            systemImage: store.prefs.teamCollaborationEnabled ? "checkmark" : "person.2"
                        )
                    }

                    Button {
                        HapticsEngine.button(store.prefs, style: .soft)
                        store.prefs.teamCollaborationEnabled = false
                    } label: {
                        Label(
                            "标准模式",
                            systemImage: store.prefs.teamCollaborationEnabled ? "slider.horizontal.3" : "checkmark"
                        )
                    }

                    Divider()

                    Menu {
                        ForEach(AutonomyMode.allCases) { mode in
                            Button {
                                guard mode != store.autonomyMode else { return }
                                Task { await store.setAutonomyMode(mode) }
                            } label: {
                                Label(
                                    mode.title,
                                    systemImage: mode == store.autonomyMode ? "checkmark" : "circle"
                                )
                            }
                        }
                    } label: {
                        Label("权限模式", systemImage: "shield")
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
                    .frame(height: UUSAYSize.control)
                    .contentShape(Capsule())
                }
                .tint(.primary)
                .uusayGlassCapsule(interactive: true, tint: topBarGlassTint)
                .accessibilityLabel("切换模型、工作模式与权限")
                .accessibilityIdentifier("chat.menu.trigger")

                Spacer(minLength: UUSAYSpacing.xxs)

                // Top-right grouped Liquid Glass capsule: [ New Chat | More Menu ]
                HStack(spacing: 0) {
                    Button {
                        isInputFocused = false
                        store.startNewChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                            .background(Color.black.opacity(0.001))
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
                            if store.chat.ifcInteg == "untrusted_external" {
                                Button {
                                    Task { await store.chat.endorseCurrentSession(store: store) }
                                } label: {
                                    Label("信任当前对话", systemImage: "checkmark.seal")
                                }
                            }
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
                .frame(height: UUSAYSize.control)
                .uusayGlassCapsule(interactive: false, tint: topBarGlassTint)
            }
            .padding(.horizontal, UUSAYSpacing.md)
            .padding(.top, UUSAYSpacing.xs)
            .padding(.bottom, UUSAYSpacing.xs)
        }
    }

    // MARK: - Calm Empty Draft State

    private var emptyWelcomeView: some View {
        VStack(spacing: UUSAYSpacing.lg) {
            Spacer(minLength: 0)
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
            Spacer(minLength: 0)
        }
        .padding(.bottom, 24)
        // The whole hero (icon + title) travels smoothly with the keyboard-safe
        // bottom inset and with the composer's own height change instead of
        // snapping to the new centre.
        .animation(UUSAYMotion.standard, value: isInputFocused)
    }
}

// MARK: - Message Thread (isolated from the composer so streaming only invalidates the tail)

private struct ChatMessageArea<Placeholder: View>: View {
    @Environment(AppStore.self) private var store
    @State private var sessionPinTask: Task<Void, Never>?
    @State private var countPinTask: Task<Void, Never>?
    let chat: ChatViewModel
    let model: ChatScrollModel
    let topContentInset: CGFloat
    let onFocusInput: () -> Void
    let onBackgroundTap: () -> Void
    @ViewBuilder let placeholder: () -> Placeholder

    var body: some View {
        ZStack {
            // Always-present blank canvas hit area: with keyboard up (even when
            // the empty-state hero is hidden by typed text) a tap anywhere above
            // the composer dismisses the keyboard.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: onBackgroundTap)

            if chat.messages.isEmpty {
                if chat.isLoadingSession {
                    loadingSessionView
                } else if chat.inputText.isEmpty {
                    placeholder()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: onBackgroundTap)
                        .transition(.opacity.combined(with: .scale(scale: 0.90, anchor: .center)))
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: UUSAYSpacing.lg) {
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
                                        onFocusInput()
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
                                        onFocusInput()
                                    },
                                    onFork: {
                                        Task { await store.chat.forkAt(messageId: msg.id, store: store) }
                                    },
                                    onRetry: {
                                        Task { await store.chat.retryTurn(messageId: msg.id, store: store) }
                                    }
                                )
                                .equatable()
                            }
                        }
                        .padding(.horizontal, UUSAYTheme.screenSideMargin)
                        .padding(.top, UUSAYSpacing.sm)
                        .padding(.bottom, UUSAYSpacing.xs)

                        // Hard landing target for every programmatic scroll. An
                        // explicit id resolves after layout instead of depending on
                        // edge-scroll state that can momentarily lose the tail.
                        Color.clear
                            .frame(height: 1)
                            .id(chatBottomAnchorID)
                    }
                    // Keep ONE ScrollView across session switches. Rebuilding it with
                    // `.id(sessionId)` inside the sidebar-close transform deadlocked
                    // SwiftUI's layout pass on the second switch; content identity is
                    // already handled by the message ids + sessionId task below.
                    // Scroll content runs under the pinned glass bar (for the native
                    // soft edge blur) while the first row starts below its real
                    // bottom edge — 52pt only cleared the status bar, so the first
                    // message was clipped by the model capsule.
                    .contentMargins(.top, topContentInset, for: .scrollContent)
                    // A real 12pt breathing strip below the last bubble in addition
                    // to the bottom safe-area bar, so the tail never sits tucked
                    // under the glass composer at rest.
                    .contentMargins(.bottom, UUSAYSpacing.sm, for: .scrollContent)
                    .ignoresSafeArea(.container, edges: .top)
                    .defaultScrollAnchor(.bottom)
                    // Content growth while at the bottom is followed natively by
                    // `.defaultScrollAnchor(.bottom)`; all explicit jumps go through
                    // the ScrollViewReader anchor above. Never attach a competing
                    // `ScrollPosition` binding here.
                    .scrollIndicators(.automatic)
                    .scrollDismissesKeyboard(.interactively)
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            onBackgroundTap()
                        }
                    )
                    .scrollEdgeEffectStyle(.soft, for: .all)
                    .onScrollGeometryChange(for: CGFloat.self) { geo in
                        // `visibleRect` is expressed in content coordinates and already
                        // accounts for content insets; distance 0 means true bottom.
                        max(0, geo.contentSize.height - geo.visibleRect.maxY)
                    } action: { _, distance in
                        model.bottomDistance = distance
                    }
                    .onChange(of: chat.sessionId) { _, newId in
                        // Never call proxy.scrollTo synchronously inside the session
                        // swap update: the ForEach is mid-replacement and LazyVStack
                        // is still measuring, which can wedge SwiftUI's layout pass
                        // after several rapid switches. Defer every pass until after
                        // layout settles, and cancel stale passes when switching again.
                        model.bottomDistance = 0
                        sessionPinTask?.cancel()
                        sessionPinTask = Task { @MainActor in
                            await Task.yield()
                            guard !Task.isCancelled, chat.sessionId == newId else { return }
                            pinToBottom(proxy: proxy, animated: false)
                            try? await Task.sleep(for: .milliseconds(70))
                            guard !Task.isCancelled, chat.sessionId == newId else { return }
                            pinToBottom(proxy: proxy, animated: false)
                            try? await Task.sleep(for: .milliseconds(180))
                            guard !Task.isCancelled, chat.sessionId == newId else { return }
                            pinToBottom(proxy: proxy, animated: false)
                        }
                    }
                    .onChange(of: chat.messages.count) { oldCount, newCount in
                        guard newCount > oldCount else { return }
                        let sid = chat.sessionId
                        countPinTask?.cancel()
                        countPinTask = Task { @MainActor in
                            await Task.yield()
                            guard !Task.isCancelled, chat.sessionId == sid else { return }
                            pinToBottom(proxy: proxy, animated: false)
                        }
                    }
                    .onAppear {
                        let sid = chat.sessionId
                        sessionPinTask?.cancel()
                        sessionPinTask = Task { @MainActor in
                            await Task.yield()
                            guard !Task.isCancelled, chat.sessionId == sid else { return }
                            pinToBottom(proxy: proxy, animated: false)
                        }
                    }
                    .onDisappear {
                        sessionPinTask?.cancel()
                        countPinTask?.cancel()
                    }
                }
            }
        }
        .animation(.smooth(duration: 0.28), value: chat.inputText.isEmpty)
    }

    private func pinToBottom(proxy: ScrollViewProxy, animated: Bool) {
        model.scrollToBottomHandler = {
            proxy.scrollTo(chatBottomAnchorID, anchor: .bottom)
        }
        let work = {
            proxy.scrollTo(chatBottomAnchorID, anchor: .bottom)
            model.bottomDistance = 0
        }
        if animated {
            withAnimation(UUSAYMotion.standard) { work() }
        } else {
            work()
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
}

// MARK: - Floating Back-to-Bottom Orb (root overlay, outside the clipped bottom bar)

private struct ChatScrollOrbLayer: View {
    @Environment(AppStore.self) private var store
    let model: ChatScrollModel

    var body: some View {
        let show = !store.chat.messages.isEmpty && model.bottomDistance > 56

        GeometryReader { geo in
            if show {
                Button {
                    HapticsEngine.button(store.prefs, style: .light)
                    model.jumpToBottom(animated: true)
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.system(size: UUSAYSize.icon16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                }
                .buttonStyle(UUSAYGlassCircleButtonStyle())
                .position(x: geo.size.width / 2, y: orbCenterY(screenHeight: geo.size.height))
                .transition(.scale(scale: 0.86).combined(with: .opacity))
                .accessibilityLabel("回到底部")
            }
        }
        .allowsHitTesting(show)
        .animation(UUSAYMotion.quick, value: show)
    }

    private func orbCenterY(screenHeight: CGFloat) -> CGFloat {
        let composerTop = model.composerGlobalFrame.minY
        if composerTop > 40 {
            return max(70, composerTop - UUSAYSpacing.xs - UUSAYSize.control / 2)
        }
        return max(120, screenHeight - 160)
    }
}
