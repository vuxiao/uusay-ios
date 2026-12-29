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
    /// Quantized, low-frequency UI state so scroll ticks and keyboard frames
    /// never rebuild ChatScreen or the message rows.
    var showScrollToBottom: Bool = false
    var orbComposerMinY: CGFloat = 0
    var plusMenuFrame: CGRect = .zero
    var emptyHeroLift: CGFloat = 0

    @ObservationIgnored weak var scrollView: UIScrollView?
    @ObservationIgnored var bottomDistance: CGFloat = 0
    @ObservationIgnored var composerGlobalFrame: CGRect = .zero
    @ObservationIgnored var currentKeyboardInset: CGFloat = 0
    @ObservationIgnored var scrollToBottomHandler: (() -> Void)?

    @ObservationIgnored private var contentInsetObservation: NSKeyValueObservation?
    @ObservationIgnored private var isSettingInset = false
    @ObservationIgnored private var isJumpingToBottom = false
    @ObservationIgnored private var isAutoFollowActive = true
    @ObservationIgnored private var settleTask: Task<Void, Never>?

    func attach(scrollView sv: UIScrollView) {
        if scrollView === sv { return }
        contentInsetObservation?.invalidate()
        scrollView = sv

        // Guard against SwiftUI resetting contentInset.bottom to 0 during
        // streaming layout passes while the keyboard is raised.
        contentInsetObservation = sv.observe(\.contentInset, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.enforceKeyboardInsetIfNeeded()
            }
        }
        enforceKeyboardInsetIfNeeded()
    }

    private func enforceKeyboardInsetIfNeeded() {
        guard !isSettingInset, let sv = scrollView else { return }
        guard currentKeyboardInset > 0,
              abs(sv.contentInset.bottom - currentKeyboardInset) > 0.5 else { return }
        isSettingInset = true
        sv.contentInset.bottom = currentKeyboardInset
        sv.verticalScrollIndicatorInsets.bottom = currentKeyboardInset
        isSettingInset = false
    }

    func updateBottomDistance(_ distance: CGFloat) {
        bottomDistance = distance
        if scrollView?.isDragging == true && distance > 28 {
            isAutoFollowActive = false
        } else if distance < 20 && !isJumpingToBottom {
            isAutoFollowActive = true
        }
        if isJumpingToBottom {
            if distance < 24 || scrollView?.isDragging == true {
                isJumpingToBottom = false
            } else {
                return
            }
        }
        if !showScrollToBottom && distance > 72 {
            orbComposerMinY = composerGlobalFrame.minY
            showScrollToBottom = true
        } else if showScrollToBottom && distance < 24 {
            showScrollToBottom = false
        }
    }

    func followBottomIfPinned(animated: Bool) {
        guard isAutoFollowActive, !isJumpingToBottom, let sv = scrollView else { return }
        guard !sv.isTracking, !sv.isDragging, !sv.isDecelerating else { return }
        let targetY = bottomContentOffsetY(for: sv)
        let delta = targetY - sv.contentOffset.y
        guard delta > 0.5 else { return }
        if !animated || delta <= 42 {
            sv.contentOffset.y = targetY
        } else {
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                usingSpringWithDamping: 1.0,
                initialSpringVelocity: 0,
                options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]
            ) {
                sv.contentOffset = CGPoint(x: sv.contentOffset.x, y: targetY)
            }
        }
    }

    func updateComposerFrame(_ frame: CGRect, isPlusMenuOpen: Bool) {
        composerGlobalFrame = frame
        if showScrollToBottom && abs(frame.minY - orbComposerMinY) > 1 {
            orbComposerMinY = frame.minY
        }
        if isPlusMenuOpen && frame != plusMenuFrame {
            plusMenuFrame = frame
        }
    }

    func applyKeyboardInset(
        overlap: CGFloat,
        windowBottomInset: CGFloat,
        duration: Double,
        curve: Int,
        isChatEmpty: Bool
    ) {
        let lift = overlap > 1 ? max(0, overlap - windowBottomInset) + 10 : 0
        // +18pt preemptively reserves the composer's 38 → 56pt expand delta in
        // the same animation curve so nothing pops on Frame 1.
        let extraScrollInset = overlap > 1 ? lift + 18 : 0

        let targetHeroLift = isChatEmpty ? lift : 0
        if abs(targetHeroLift - emptyHeroLift) > 0.5 {
            if duration <= 0.001 {
                emptyHeroLift = targetHeroLift
            } else {
                withAnimation(Self.swiftUIKeyboardAnimation(duration: duration, curve: curve)) {
                    emptyHeroLift = targetHeroLift
                }
            }
        }

        let previousInset = currentKeyboardInset
        currentKeyboardInset = extraScrollInset
        guard abs(extraScrollInset - previousInset) > 0.5, let sv = scrollView else { return }

        let opening = extraScrollInset > previousInset
        let oldMaxY = bottomContentOffsetY(for: sv)
        let wasNearBottom = isAutoFollowActive || (oldMaxY - sv.contentOffset.y) <= 44

        let applyInsetAndOffset = {
            self.isSettingInset = true
            sv.contentInset.bottom = extraScrollInset
            sv.verticalScrollIndicatorInsets.bottom = extraScrollInset
            self.isSettingInset = false

            let newMaxY = self.bottomContentOffsetY(for: sv)
            if duration <= 0.001 {
                if !sv.isTracking && sv.contentOffset.y > newMaxY {
                    sv.contentOffset.y = newMaxY
                }
            } else if opening && wasNearBottom {
                sv.contentOffset.y = newMaxY
            } else if !opening && sv.contentOffset.y > newMaxY {
                sv.contentOffset.y = newMaxY
            }
        }

        if duration <= 0.001 {
            applyInsetAndOffset()
        } else {
            let d = max(0.12, min(0.5, duration))
            let options: UIView.AnimationOptions = [
                .beginFromCurrentState,
                .allowUserInteraction,
                UIView.AnimationOptions(rawValue: UInt(max(0, curve)) << 16),
            ]
            UIView.animate(withDuration: d, delay: 0, options: options) {
                applyInsetAndOffset()
            }
        }
    }

    func jumpToBottom(animated: Bool) {
        settleTask?.cancel()
        settleTask = nil
        isAutoFollowActive = true
        isJumpingToBottom = animated
        showScrollToBottom = false
        bottomDistance = 0

        guard let sv = scrollView else {
            isJumpingToBottom = false
            scrollToBottomHandler?()
            return
        }

        // Kill active upward deceleration momentum immediately before gliding down.
        sv.setContentOffset(sv.contentOffset, animated: false)
        sv.layoutIfNeeded()
        let targetY = bottomContentOffsetY(for: sv)

        if !animated {
            sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: targetY), animated: false)
            isJumpingToBottom = false
            return
        }

        let delta = abs(targetY - sv.contentOffset.y)
        let dur = min(0.52, max(0.28, 0.26 + Double(delta) / 4800.0))
        UIView.animate(
            withDuration: dur,
            delay: 0,
            usingSpringWithDamping: 1.0,
            initialSpringVelocity: 0,
            options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]
        ) {
            sv.contentOffset = CGPoint(x: sv.contentOffset.x, y: targetY)
        }

        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int((dur + 0.04) * 1000)))
            await self?.runSettlePasses(remaining: 2)
        }
    }

    private func runSettlePasses(remaining: Int) async {
        guard !Task.isCancelled else { return }
        guard let sv = scrollView, !sv.isTracking, !sv.isDragging else {
            isJumpingToBottom = false
            return
        }
        sv.layoutIfNeeded()
        let targetY = bottomContentOffsetY(for: sv)
        let gap = targetY - sv.contentOffset.y
        if gap > 2 && remaining > 0 {
            UIView.animate(
                withDuration: 0.18,
                delay: 0,
                usingSpringWithDamping: 1.0,
                initialSpringVelocity: 0,
                options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]
            ) {
                sv.contentOffset = CGPoint(x: sv.contentOffset.x, y: targetY)
            }
            try? await Task.sleep(for: .milliseconds(210))
            await runSettlePasses(remaining: remaining - 1)
        } else {
            isJumpingToBottom = false
        }
    }

    private func bottomContentOffsetY(for sv: UIScrollView) -> CGFloat {
        let top = sv.adjustedContentInset.top
        let bottom = sv.adjustedContentInset.bottom
        return max(-top, sv.contentSize.height - sv.bounds.height + bottom)
    }

    private static func swiftUIKeyboardAnimation(duration: Double, curve: Int) -> Animation {
        let d = max(0.12, min(0.5, duration))
        switch curve {
        case 0: return .timingCurve(0.4, 0.0, 0.2, 1.0, duration: d)
        case 1: return .easeIn(duration: d)
        case 2: return .easeOut(duration: d)
        case 3: return .linear(duration: d)
        default: return .interpolatingSpring(mass: 3, stiffness: 1000, damping: 500, initialVelocity: 0)
        }
    }
}

public struct ChatScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @State private var isInputFocused = false
    @State private var scrollModel = ChatScrollModel()
    @State private var showSessionFilesSheet = false
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false
    @State private var currentSessionIdForDeletion: String?
    @State private var windowTopInset: CGFloat = WindowTopInsetProbe.current()
    @State private var windowBottomInset: CGFloat = WindowTopInsetProbe.currentBottom()
    @State private var showPlusMenu = false
    @State private var plusMenuChoice: PlusMenuChoice?

    public init() {}

    public var body: some View {
        // Pin the chat canvas to the exact screen bounds. Keyboard frames are
        // isolated inside ChatBottomOverlay so ChatScreen never re-renders on
        // keyboard open/close.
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
            .onChange(of: showPlusMenu) { _, isOpen in
                if isOpen {
                    scrollModel.plusMenuFrame = scrollModel.composerGlobalFrame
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
                bottomReserve: windowBottomInset + 76,
                onFocusInput: { isInputFocused = true },
                onBackgroundTap: dismissKeyboard,
                placeholder: { emptyWelcomeView }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Isolated leaf overlay owns KeyboardObserver so keyboard frames never
            // resize SwiftUI's ScrollView safe area or invalidate message rows.
            ChatBottomOverlay(
                isInputFocused: $isInputFocused,
                showPlusMenu: $showPlusMenu,
                plusChoice: $plusMenuChoice,
                windowBottomInset: windowBottomInset,
                scrollModel: scrollModel
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .zIndex(25)

            // The orb must live in the full-screen layer, not inside the bottom
            // overlay: its bounds stay fixed and its hit area never clips.
            ChatScrollOrbLayer(model: scrollModel)
                .ignoresSafeArea()
                .zIndex(30)

            // Top bar is a plain top-aligned overlay instead of a safeAreaBar
            // inside the keyboard-ignored subtree so iOS 26/27 keeps it pinned.
            floatingTopBar
                .padding(.top, windowTopInset)
                .frame(maxWidth: .infinity, alignment: .top)
                .zIndex(31)

            plusMenuLayer
                .zIndex(45)
        }
        .background(
            WindowSafeAreaProbe { top, bottom in
                if top > windowTopInset { windowTopInset = top }
                if bottom > windowBottomInset { windowBottomInset = bottom }
            }
        )
        .onChange(of: chat.sessionId) { _, _ in
            scrollModel.updateBottomDistance(0)
        }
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
            let frame = scrollModel.plusMenuFrame != .zero ? scrollModel.plusMenuFrame : scrollModel.composerGlobalFrame
            if showPlusMenu, frame != .zero {
                let panelWidth = PlusAttachmentMenuView.width
                let panelHeight = PlusAttachmentMenuView.height
                let leading = min(max(frame.minX, 12), geo.size.width - panelWidth - 12)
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
        ChatEmptyHero(model: scrollModel, isInputFocused: isInputFocused)
    }
}

// MARK: - Calm Empty Draft Hero (isolated observer for smooth keyboard glide)

private struct ChatEmptyHero: View {
    @Environment(AppStore.self) private var store
    let model: ChatScrollModel
    let isInputFocused: Bool

    var body: some View {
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
        .padding(.bottom, 24 + model.emptyHeroLift)
        .animation(UUSAYMotion.standard, value: isInputFocused)
    }
}

// MARK: - Isolated Keyboard Overlay (keeps ChatScreen & message rows untouched)

private struct ChatBottomOverlay: View {
    @Environment(AppStore.self) private var store
    @Binding var isInputFocused: Bool
    @Binding var showPlusMenu: Bool
    @Binding var plusChoice: PlusMenuChoice?
    let windowBottomInset: CGFloat
    let scrollModel: ChatScrollModel

    @State private var keyboard = KeyboardObserver()

    private var keyboardLift: CGFloat {
        let overlap = keyboard.height
        guard overlap > 1 else { return 0 }
        return max(0, overlap - windowBottomInset) + 10
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ProgressiveEdgeMist(
                edge: .bottom,
                height: windowBottomInset + 84,
                intensity: keyboard.isVisible ? 0 : 1
            )
            .ignoresSafeArea(.container, edges: .bottom)
            .animation(.easeOut(duration: 0.18), value: keyboard.isVisible)

            ComposerIslandView(
                isInputFocused: $isInputFocused,
                showPlusMenu: $showPlusMenu,
                plusChoice: $plusChoice,
                onShellFrameChange: { frame in
                    scrollModel.updateComposerFrame(frame, isPlusMenuOpen: showPlusMenu)
                }
            )
            .padding(.top, UUSAYSpacing.xs)
            .padding(.bottom, keyboardLift)
        }
        .onAppear { bindKeyboardHandler() }
        .onChange(of: windowBottomInset) { _, _ in bindKeyboardHandler() }
    }

    private func bindKeyboardHandler() {
        keyboard.onFrameChange = { overlap, duration, curve in
            scrollModel.applyKeyboardInset(
                overlap: overlap,
                windowBottomInset: windowBottomInset,
                duration: duration,
                curve: curve,
                isChatEmpty: store.chat.messages.isEmpty
            )
        }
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
    let bottomReserve: CGFloat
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
                Group {
                    if chat.isLoadingSession {
                        loadingSessionView
                    } else if chat.inputText.isEmpty {
                        placeholder()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture(perform: onBackgroundTap)
                            .transition(.opacity.combined(with: .scale(scale: 0.90, anchor: .center)))
                    }
                }
                .animation(.smooth(duration: 0.24), value: chat.inputText.isEmpty)
            } else {
                ScrollViewReader { proxy in
                    let split = max(0, chat.messages.count - 30)
                    ScrollView {
                        VStack(alignment: .leading, spacing: UUSAYSpacing.lg) {
                            if split > 0 {
                                LazyVStack(alignment: .leading, spacing: UUSAYSpacing.lg) {
                                    ForEach(chat.messages[..<split]) { msg in
                                        messageRow(for: msg)
                                    }
                                }
                            }
                            // Keep the most recent 30 messages eager (non-lazy) so
                            // active sends and streaming replies can NEVER be culled
                            // into a blank white screen.
                            VStack(alignment: .leading, spacing: UUSAYSpacing.lg) {
                                ForEach(chat.messages[split...]) { msg in
                                    messageRow(for: msg)
                                }
                            }
                        }
                        .padding(.horizontal, UUSAYTheme.screenSideMargin)
                        .padding(.top, UUSAYSpacing.sm)
                        .padding(.bottom, UUSAYSpacing.xs)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { oldH, newH in
                            if newH > oldH + 0.5 {
                                model.followBottomIfPinned(animated: false)
                            }
                        }
                        .background(
                            ScrollViewFinder { sv in
                                model.attach(scrollView: sv)
                            }
                        )

                        // Fixed resting reserve clears the floating composer without
                        // coupling SwiftUI safe-area layout to keyboard animations.
                        Color.clear
                            .frame(height: max(0, bottomReserve))

                        // Fallback landing target before ScrollViewFinder attaches.
                        Color.clear
                            .frame(height: 1)
                            .id(chatBottomAnchorID)
                    }
                    .contentMargins(.top, topContentInset, for: .scrollContent)
                    .ignoresSafeArea(.container, edges: [.top, .bottom])
                    .scrollIndicators(.automatic)
                    .scrollDismissesKeyboard(.interactively)
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            onBackgroundTap()
                        }
                    )
                    .scrollEdgeEffectStyle(.soft, for: .all)
                    .onScrollGeometryChange(for: CGFloat.self) { geo in
                        max(0, geo.contentSize.height - geo.visibleRect.maxY)
                    } action: { _, distance in
                        model.updateBottomDistance(distance)
                    }
                    .onChange(of: chat.sessionId) { oldId, newId in
                        // When sending from a blank draft (nil -> newId), messages.count
                        // and content-height follow already pin once; skip redundant jump.
                        guard oldId != nil || !chat.isStreaming else { return }
                        model.updateBottomDistance(0)
                        sessionPinTask?.cancel()
                        sessionPinTask = Task { @MainActor in
                            await Task.yield()
                            guard !Task.isCancelled, chat.sessionId == newId else { return }
                            pinToBottom(proxy: proxy, animated: false)
                        }
                    }
                    .onChange(of: chat.messages.count) { oldCount, newCount in
                        guard newCount > oldCount else { return }
                        let sid = chat.sessionId
                        model.isAutoFollowActive = true
                        countPinTask?.cancel()
                        countPinTask = Task { @MainActor in
                            await Task.yield()
                            guard !Task.isCancelled, chat.sessionId == sid else { return }
                            model.followBottomIfPinned(animated: true)
                        }
                    }
                    .onAppear {
                        model.scrollToBottomHandler = {
                            proxy.scrollTo(chatBottomAnchorID, anchor: .bottom)
                        }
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
    }

    @ViewBuilder
    private func messageRow(for msg: DisplayMessage) -> some View {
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

    private func pinToBottom(proxy: ScrollViewProxy, animated: Bool) {
        model.scrollToBottomHandler = {
            proxy.scrollTo(chatBottomAnchorID, anchor: .bottom)
        }
        model.jumpToBottom(animated: animated)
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

// MARK: - Floating Back-to-Bottom Orb (quantized observation; tappable during scroll)

private struct ChatScrollOrbLayer: View {
    @Environment(AppStore.self) private var store
    let model: ChatScrollModel

    var body: some View {
        let show = !store.chat.messages.isEmpty && model.showScrollToBottom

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
        let composerTop = model.orbComposerMinY
        if composerTop > 40 {
            return max(70, composerTop - UUSAYSpacing.xs - UUSAYSize.control / 2)
        }
        return max(120, screenHeight - 160)
    }
}
