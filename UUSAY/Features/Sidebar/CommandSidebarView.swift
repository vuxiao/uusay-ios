import SwiftUI

private struct SidebarScrollMetrics: Equatable {
    let topOffset: CGFloat
    let bottomRemaining: CGFloat
}

public struct CommandSidebarView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @State private var renameTarget: SessionSummary?
    @State private var renameText = ""
    @State private var deleteTarget: SessionSummary?
    @State private var windowTopInset: CGFloat = WindowTopInsetProbe.current()
    @State private var windowBottomInset: CGFloat = WindowTopInsetProbe.currentBottom()
    @State private var topBlurOpacity: CGFloat = 0
    @State private var bottomBlurOpacity: CGFloat = 0
    @State private var scrollPhase: ScrollPhase = .idle
    @State private var pullArmed = false
    @State private var pullProgress: CGFloat = 0
    @State private var isHeaderRefreshing = false
    @State private var refreshStartDate: Date = .now
    @State private var refreshTask: Task<Void, Never>?
    private let floatingCard: Bool

    public init(floatingCard: Bool = false) {
        self.floatingCard = floatingCard
    }

    private var topSafePadding: CGFloat {
        floatingCard ? 0 : windowTopInset
    }

    private var bottomSafePadding: CGFloat {
        floatingCard ? UUSAYSpacing.xs : max(windowBottomInset, UUSAYSpacing.xs)
    }

    private var headerBarHeight: CGFloat {
        UUSAYSize.control + UUSAYSpacing.xs * 2
    }

    private var dockBarHeight: CGFloat {
        UUSAYSize.control + UUSAYSpacing.xxs + UUSAYSpacing.xs
    }

    private var allSessions: [SessionSummary] {
        store.nonEmptySessions
    }

    private var runningSessions: [SessionSummary] {
        allSessions.filter { store.runningSessionIDs.contains($0.id) }
    }

    private var pinnedSessions: [SessionSummary] {
        allSessions.filter { !store.runningSessionIDs.contains($0.id) && store.prefs.isPinned($0.id) }
    }

    private var groupedHistory: [(String, [SessionSummary])] {
        let rest = allSessions.filter {
            !store.runningSessionIDs.contains($0.id) && !store.prefs.isPinned($0.id)
        }
        let cal = Calendar.current
        var today: [SessionSummary] = []
        var yesterday: [SessionSummary] = []
        var week: [SessionSummary] = []
        var earlier: [SessionSummary] = []

        for s in rest {
            let d = Date(timeIntervalSince1970: TimeInterval(s.updatedAt))
            if cal.isDateInToday(d) {
                today.append(s)
            } else if cal.isDateInYesterday(d) {
                yesterday.append(s)
            } else if Date().timeIntervalSince(d) < 7 * 86_400 {
                week.append(s)
            } else {
                earlier.append(s)
            }
        }
        var groups: [(String, [SessionSummary])] = []
        if !today.isEmpty { groups.append(("今天", today)) }
        if !yesterday.isEmpty { groups.append(("昨天", yesterday)) }
        if !week.isEmpty { groups.append(("7天内", week)) }
        if !earlier.isEmpty { groups.append(("更早", earlier)) }
        return groups
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            if !floatingCard {
                UUSAYTheme.surfaceBackground(scheme)
                    .ignoresSafeArea()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    // Compact Workspace Switcher (Strict spatial causality: from sidebar -> back to sidebar!)
                    workspaceRow(
                        title: "主对话",
                        symbol: "bubble.left",
                        isActive: store.activeTab == .chat && store.chat.sessionId == nil
                    ) {
                        store.startNewChat()
                    }

                    workspaceRow(
                        title: "操控台",
                        symbol: "apple.terminal",
                        isActive: store.activeTab == .terminal
                    ) {
                        store.selectTab(.terminal)
                    }

                    workspaceRow(
                        title: "系统文件",
                        symbol: "folder",
                        isActive: store.activeTab == .files
                    ) {
                        store.selectTab(.files)
                    }

                    workspaceHostRow

                    workspaceRow(
                        title: "助手档案",
                        symbol: "slider.horizontal.3",
                        isActive: store.activeTab == .agentProfile
                    ) {
                        store.selectTab(.agentProfile)
                    }

                    if store.pendingOutboxCount > 0 {
                        Button {
                            store.selectTab(.chat)
                            store.push(.outbox)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "exclamationmark.shield")
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(.orange)
                                    .frame(width: 20)
                                Text("待办确认")
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.orange)
                                Spacer(minLength: UUSAYSpacing.xs)
                                Text("\(store.pendingOutboxCount)")
                                    .font(.caption.weight(.bold))
                                    .monospacedDigit()
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, UUSAYSpacing.xs)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.orange))
                            }
                            .padding(.horizontal, UUSAYSpacing.xs)
                            .frame(height: UUSAYSize.control)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Rectangle()
                        .fill(UUSAYTheme.hairline(scheme))
                        .frame(height: 0.6)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)

                    // Conversation History (compact, clearly highlighted active session + branch icon)
                    if !runningSessions.isEmpty {
                        historySectionHeader("运行中")
                        ForEach(runningSessions) { s in
                            sessionRow(s, isRunning: true)
                        }
                    }

                    if !pinnedSessions.isEmpty {
                        historySectionHeader("已置顶")
                        ForEach(pinnedSessions) { s in
                            sessionRow(s, isRunning: false)
                        }
                    }

                    ForEach(groupedHistory, id: \.0) { title, items in
                        historySectionHeader(title)
                        ForEach(items) { s in
                            sessionRow(s, isRunning: false)
                        }
                    }

                    if allSessions.isEmpty {
                        Text("发出第一条消息后，对话会自动保存在这里。")
                            .font(.footnote)
                            .foregroundStyle(UUSAYTheme.secondaryText(scheme))
                            .padding(.horizontal, UUSAYSpacing.xs)
                            .padding(.top, UUSAYSpacing.sm)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
                .padding(.bottom, 16)
            }
            .contentMargins(.top, topSafePadding + headerBarHeight, for: .scrollContent)
            .contentMargins(.bottom, bottomSafePadding + dockBarHeight, for: .scrollContent)
            .ignoresSafeArea(.container, edges: .vertical)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.always, axes: .vertical)
            .scrollEdgeEffectStyle(.soft, for: .all)
            .onScrollGeometryChange(for: SidebarScrollMetrics.self) { geo in
                SidebarScrollMetrics(
                    topOffset: geo.contentOffset.y + geo.contentInsets.top,
                    bottomRemaining: max(0, geo.contentSize.height - geo.visibleRect.maxY)
                )
            } action: { _, metrics in
                handleScrollMetrics(metrics)
            }
            .onScrollPhaseChange { oldPhase, newPhase in
                handleScrollPhaseChange(from: oldPhase, to: newPhase)
            }
            .overlay(alignment: .top) {
                ZStack(alignment: .top) {
                    ProgressiveEdgeMist(
                        edge: .top,
                        height: topSafePadding + headerBarHeight + 26,
                        intensity: topBlurOpacity
                    )
                    sidebarHeader
                        .padding(.top, topSafePadding)
                }
                .ignoresSafeArea(.container, edges: .top)
            }
            .overlay(alignment: .bottom) {
                ZStack(alignment: .bottom) {
                    ProgressiveEdgeMist(
                        edge: .bottom,
                        height: bottomSafePadding + dockBarHeight + 26,
                        intensity: bottomBlurOpacity
                    )
                    sidebarDock
                        .padding(.bottom, bottomSafePadding)
                }
                .ignoresSafeArea(.container, edges: .bottom)
            }
        }
        .background(
            WindowSafeAreaProbe { top, bottom in
                if top > windowTopInset { windowTopInset = top }
                if bottom > windowBottomInset { windowBottomInset = bottom }
            }
        )
        .onDisappear {
            refreshTask?.cancel()
            refreshTask = nil
        }
        .confirmationDialog(
            "删除「\(deleteTarget.map { store.prefs.displayTitle(for: $0) } ?? "")」？",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let target = deleteTarget {
                    Task { await store.deleteSession(target) }
                }
                deleteTarget = nil
            }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("删除后服务端记录不可恢复。")
        }
        .alert("重命名对话", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("新标题", text: $renameText)
            Button("取消", role: .cancel) { renameTarget = nil }
            Button("保存") {
                if let target = renameTarget, !renameText.trimmingCharacters(in: .whitespaces).isEmpty {
                    let clean = renameText.trimmingCharacters(in: .whitespaces)
                    store.prefs.customSessionTitles[target.id] = clean
                    if store.chat.sessionId == target.id {
                        store.chat.sessionTitle = clean
                    }
                }
                renameTarget = nil
            }
        }
    }

    // MARK: - Progressive Blur & Custom Pull-to-Refresh

    private func handleScrollMetrics(_ metrics: SidebarScrollMetrics) {
        let nextTop = min(1, max(0, metrics.topOffset / 20))
        if abs(nextTop - topBlurOpacity) > 0.015 || ((nextTop == 0 || nextTop == 1) && nextTop != topBlurOpacity) {
            topBlurOpacity = nextTop
        }

        let nextBottom = min(1, max(0, metrics.bottomRemaining / 20))
        if abs(nextBottom - bottomBlurOpacity) > 0.015 || ((nextBottom == 0 || nextBottom == 1) && nextBottom != bottomBlurOpacity) {
            bottomBlurOpacity = nextBottom
        }

        guard !isHeaderRefreshing, scrollPhase == .interacting else { return }
        let pullDown = max(0, -metrics.topOffset)
        let nextPull = min(1, max(0, (pullDown - 8) / 56))
        if abs(nextPull - pullProgress) > 0.02 || ((nextPull == 0 || nextPull == 1) && nextPull != pullProgress) {
            pullProgress = nextPull
        }
        if pullDown >= 64, !pullArmed {
            pullArmed = true
            HapticsEngine.button(store.prefs, style: .light)
        } else if pullDown < 44, pullArmed {
            pullArmed = false
        }
    }

    private func handleScrollPhaseChange(from oldPhase: ScrollPhase, to newPhase: ScrollPhase) {
        scrollPhase = newPhase
        let released = (oldPhase == .interacting || oldPhase == .tracking)
            && (newPhase == .decelerating || newPhase == .idle)
        guard released else { return }

        if pullArmed, !isHeaderRefreshing {
            pullArmed = false
            pullProgress = 0
            triggerHeaderRefresh()
        } else if !isHeaderRefreshing, pullProgress > 0 {
            withAnimation(.easeOut(duration: 0.2)) {
                pullProgress = 0
            }
        }
    }

    private func triggerHeaderRefresh() {
        refreshTask?.cancel()
        refreshStartDate = .now
        withAnimation(.easeInOut(duration: 0.18)) {
            isHeaderRefreshing = true
        }
        refreshTask = Task { @MainActor in
            async let refresh: Void = store.refreshAll()
            async let minSweep: Void = {
                try? await Task.sleep(for: .milliseconds(1050))
            }()
            _ = await (refresh, minSweep)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                isHeaderRefreshing = false
            }
            refreshTask = nil
        }
    }

    // MARK: - Sidebar Chrome (full-bleed progressive optical mist + brand shimmer refresh)

    private var sidebarHeader: some View {
        HStack(spacing: UUSAYSpacing.sm) {
            UUSAYPrismMark(size: 28, accent: store.prefs.accentTheme.color)
            SidebarBrandTitle(
                isRefreshing: isHeaderRefreshing,
                pullProgress: pullProgress,
                startDate: refreshStartDate,
                accent: store.prefs.accentTheme.color
            )
            Spacer(minLength: UUSAYSpacing.xs)
            Button {
                HapticsEngine.button(store.prefs, style: .light)
                withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                    store.isSidebarSearchActive = true
                }
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: UUSAYSize.control, height: UUSAYSize.control)
            }
            .buttonStyle(UUSAYGlassCircleButtonStyle())
            .accessibilityLabel("搜索对话与工作区")
        }
        .frame(height: UUSAYSize.control)
        .padding(.horizontal, UUSAYSpacing.md)
        // Matches the main card top bar's 8pt top padding so the search glass
        // circle and the card's top controls share the exact same horizontal line.
        .padding(.top, UUSAYSpacing.xs)
        .padding(.bottom, UUSAYSpacing.xs)
    }

    private var sidebarDock: some View {
        // [ 新建对话 Capsule | Avatar -> Settings Direct ]
        // Native Liquid Glass circles match the reference sidebar: the search
        // and avatar controls sit inside the same glass treatment as the top bar.
        GlassEffectContainer(spacing: UUSAYSpacing.xs) {
            HStack(spacing: UUSAYSpacing.xs) {
                Button {
                    store.startNewChat()
                } label: {
                    HStack(spacing: UUSAYSpacing.xs) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 15, weight: .semibold))
                        Text("新建对话")
                            .font(.callout.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(height: UUSAYSize.control)
                }
                .buttonStyle(UUSAYGlassCapsuleButtonStyle(tint: store.prefs.accentTheme.color))
                .accessibilityLabel("新建对话")

                Spacer(minLength: UUSAYSpacing.xs)

                Button {
                    HapticsEngine.button(store.prefs, style: .light)
                    store.showSettingsSheet = true
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        UUSAYPrismMark(size: 34, accent: store.prefs.accentTheme.color)
                        Circle()
                            .fill(store.isOffline ? Color.orange : Color.green)
                            .frame(width: 9, height: 9)
                            .overlay(
                                Circle()
                                    .strokeBorder(UUSAYTheme.surfaceBackground(scheme), lineWidth: 1.5)
                            )
                            .offset(x: -2, y: -2)
                    }
                    .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                }
                .buttonStyle(UUSAYGlassCircleButtonStyle())
                .accessibilityLabel("打开设置")
            }
            .padding(.horizontal, UUSAYSpacing.md)
            .padding(.top, UUSAYSpacing.xxs)
            .padding(.bottom, UUSAYSpacing.xs)
        }
    }

    private func historySectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(UUSAYTheme.secondaryText(scheme))
            .padding(.horizontal, UUSAYSpacing.xs)
            .padding(.top, UUSAYSpacing.sm)
            .padding(.bottom, UUSAYSpacing.xxs)
    }

    private func workspaceRow(title: String, symbol: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 20)
                Text(title)
                    .font(.callout.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: UUSAYSpacing.xs)
                if isActive {
                    Circle()
                        .fill(store.prefs.accentTheme.color)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, UUSAYSpacing.xs)
            .frame(height: UUSAYSize.control)
            .background(activeCapsule(isActive))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var workspaceHostRow: some View {
        let isActive = store.activeTab == .hostHealth
        let healthy = (store.status?.processes.aliveCount ?? 0) == 5 && !store.isOffline
        return Button {
            store.selectTab(.hostHealth)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 17, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 20)
                Text("主机状态")
                    .font(.callout.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: UUSAYSpacing.xs)
                Circle()
                    .fill(store.isOffline ? Color.orange : (healthy ? Color.green : Color.orange))
                    .frame(width: 7, height: 7)
            }
            .padding(.horizontal, UUSAYSpacing.xs)
            .frame(height: UUSAYSize.control)
            .background(activeCapsule(isActive))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func sessionRow(_ s: SessionSummary, isRunning: Bool) -> some View {
        let isActive = store.activeTab == .chat && store.chat.sessionId == s.id
        return Button {
            Task { await store.openSession(s) }
        } label: {
            HStack(spacing: 8) {
                if s.forkedFrom != nil {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Text(store.prefs.displayTitle(for: s))
                    .font(.callout.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: UUSAYSpacing.xs)
                if isRunning {
                    BreathingDotsView(color: store.prefs.accentTheme.color)
                } else if isActive {
                    Circle()
                        .fill(store.prefs.accentTheme.color)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, UUSAYSpacing.xs)
            .frame(height: UUSAYSize.control)
            .background(activeCapsule(isActive))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                store.prefs.togglePin(s.id)
            } label: {
                Label(store.prefs.isPinned(s.id) ? "取消置顶" : "置顶", systemImage: "pin")
            }
            Button {
                renameText = store.prefs.displayTitle(for: s)
                renameTarget = s
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            Divider()
            Button(role: .destructive) {
                deleteTarget = s
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func activeCapsule(_ isActive: Bool) -> some View {
        if isActive {
            Capsule()
                .fill(UUSAYTheme.subtleFill(scheme))
                .overlay(
                    Capsule()
                        .strokeBorder(UUSAYTheme.cardStroke(scheme), lineWidth: 0.75)
                )
        }
    }
}

// MARK: - Bespoke Brand Shimmer Refresh (replaces stock UIRefreshControl spinner)

private struct SidebarBrandTitle: View {
    let isRefreshing: Bool
    let pullProgress: CGFloat
    let startDate: Date
    let accent: Color

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var titleText: some View {
        Text("UUSAY")
            .font(.title2.weight(.bold))
            .tracking(-0.2)
    }

    var body: some View {
        if isRefreshing {
            if reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 12.0)) { timeline in
                    let t = timeline.date.timeIntervalSince(startDate)
                    let wave = 0.5 + 0.5 * sin(t * 5.0)
                    titleText
                        .foregroundStyle(Color.primary.opacity(0.50 + 0.50 * wave))
                }
            } else {
                TimelineView(.animation) { timeline in
                    let elapsed = max(0, timeline.date.timeIntervalSince(startDate))
                    let cycle = (elapsed / 1.05).truncatingRemainder(dividingBy: 1.0)
                    let head = -0.45 + cycle * 1.90
                    titleText
                        .foregroundStyle(Color.primary.opacity(scheme == .dark ? 0.34 : 0.26))
                        .overlay {
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.0),
                                    .init(color: accent.opacity(0.65), location: 0.30),
                                    .init(color: .primary, location: 0.50),
                                    .init(color: accent.opacity(0.65), location: 0.70),
                                    .init(color: .clear, location: 1.0),
                                ],
                                startPoint: UnitPoint(x: head - 0.42, y: 0.5),
                                endPoint: UnitPoint(x: head + 0.42, y: 0.5)
                            )
                            .mask(titleText)
                        }
                }
            }
        } else if pullProgress > 0.01 {
            let clamped = min(1, max(0, pullProgress))
            titleText
                .foregroundStyle(Color.primary.opacity(scheme == .dark ? 0.34 : 0.28))
                .overlay {
                    GeometryReader { geo in
                        titleText
                            .foregroundStyle(clamped >= 0.99 ? accent : Color.primary)
                            .mask(alignment: .leading) {
                                Rectangle()
                                    .frame(width: geo.size.width * clamped)
                            }
                    }
                    .allowsHitTesting(false)
                }
        } else {
            titleText
                .foregroundStyle(.primary)
        }
    }
}

// MARK: - Full-Width Liquid Glass Search Overlay (ChatGPT Ref Photo 9)

public struct SidebarSearchOverlay: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @State private var query = ""
    @FocusState private var isSearchFocused: Bool

    public init() {}

    private var trimmed: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var matchedWorkspaces: [(String, String, WorkspaceTab)] {
        let all: [(String, String, WorkspaceTab)] = [
            ("主对话", "bubble.left", .chat),
            ("操控台", "apple.terminal", .terminal),
            ("系统文件", "folder", .files),
            ("主机状态", "waveform.path.ecg", .hostHealth),
            ("助手档案", "slider.horizontal.3", .agentProfile),
        ]
        guard !trimmed.isEmpty else { return [] }
        return all.filter { $0.0.lowercased().contains(trimmed) }
    }

    private var matchedSessions: [SessionSummary] {
        guard !trimmed.isEmpty else { return [] }
        return store.nonEmptySessions.filter {
            store.prefs.displayTitle(for: $0).lowercased().contains(trimmed)
        }
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            if trimmed.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 32, weight: .regular))
                        .foregroundStyle(.secondary)
                    Text("搜索对话与工作区")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .padding(.bottom, 88)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if !matchedWorkspaces.isEmpty {
                            UUSAYSectionLabel("工作区")
                            UUSAYCardGroup {
                                ForEach(Array(matchedWorkspaces.enumerated()), id: \.element.0) { idx, item in
                                    Button {
                                        if item.2 == .chat {
                                            store.startNewChat()
                                        } else {
                                            store.selectTab(item.2)
                                        }
                                    } label: {
                                        UUSAYRowContent(icon: item.1, title: item.0, showsChevron: true)
                                    }
                                    .buttonStyle(.plain)
                                    if idx < matchedWorkspaces.count - 1 {
                                        UUSAYCardDivider(leadingInset: 52)
                                    }
                                }
                            }
                        }

                        if !matchedSessions.isEmpty {
                            UUSAYSectionLabel("对话记录")
                                .padding(.top, matchedWorkspaces.isEmpty ? 0 : 12)
                            UUSAYCardGroup {
                                ForEach(Array(matchedSessions.enumerated()), id: \.element.id) { idx, s in
                                    Button {
                                        Task { await store.openSession(s) }
                                    } label: {
                                        UUSAYRowContent(
                                            icon: s.forkedFrom != nil ? "arrow.triangle.branch" : "bubble.left",
                                            title: store.prefs.displayTitle(for: s),
                                            showsChevron: true
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    if idx < matchedSessions.count - 1 {
                                        UUSAYCardDivider(leadingInset: 52)
                                    }
                                }
                            }
                        }

                        if matchedWorkspaces.isEmpty && matchedSessions.isEmpty {
                            ContentUnavailableView("未找到匹配结果", systemImage: "magnifyingglass", description: Text("换个关键词试试。"))
                                .padding(.top, 24)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                    .padding(.bottom, 96)
                }
                .scrollDismissesKeyboard(.interactively)
            }

            // Bottom floating Liquid Glass Search Capsule + Close Orb right above keyboard
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.secondary)
                        TextField("搜索", text: $query)
                            .font(.body)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($isSearchFocused)
                            .submitLabel(.search)
                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 16))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .uusayGlassCapsule(interactive: false)

                    Button {
                        isSearchFocused = false
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                            store.isSidebarSearchActive = false
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 46, height: 46)
                    }
                    .buttonStyle(UUSAYGlassCircleButtonStyle())
                    .accessibilityLabel("关闭搜索")
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .onAppear {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                isSearchFocused = true
            }
        }
    }
}
