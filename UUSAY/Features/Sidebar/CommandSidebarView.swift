import SwiftUI

public struct CommandSidebarView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @State private var renameTarget: SessionSummary?
    @State private var renameText = ""
    @State private var deleteTarget: SessionSummary?

    public init() {}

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
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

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
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(.orange)
                                    .frame(width: 22)
                                Text("待办确认")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.orange)
                                Spacer()
                                Text("\(store.pendingOutboxCount)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.orange))
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 42)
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
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 12)
                            .padding(.top, 12)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            .contentMargins(.top, 108, for: .scrollContent)
            .contentMargins(.bottom, 96, for: .scrollContent)
            .refreshable {
                await store.refreshAll()
            }

            // Top Progressive Blur + Header (Brand Mark + Title + Search Orb)
            VStack {
                ZStack(alignment: .top) {
                    ProgressiveEdgeBlur(edge: .top, height: 112)
                        .ignoresSafeArea(edges: .top)

                    HStack(spacing: 10) {
                        UUSAYPrismMark(size: 26, accent: store.prefs.accentTheme.color)
                        Text("UUSAY")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Button {
                            HapticsEngine.button(store.prefs, style: .light)
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                                store.isSidebarSearchActive = true
                            }
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.primary)
                                .frame(width: 40, height: 40)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .frame(minWidth: 44, minHeight: 44)
                        .uusayGlassCircle(interactive: true)
                        .accessibilityLabel("搜索对话与工作区")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 56)
                }
                Spacer()
            }
            .allowsHitTesting(true)

            // Bottom Progressive Blur + Floating Liquid Glass Dock ([ 新建对话 Capsule | Avatar -> Settings Direct ])
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    ProgressiveEdgeBlur(edge: .bottom, height: 112)
                        .ignoresSafeArea(edges: .bottom)

                    GlassEffectContainer(spacing: 10) {
                        HStack(spacing: 10) {
                            Button {
                                store.startNewChat()
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "square.and.pencil")
                                        .font(.system(size: 15, weight: .semibold))
                                    Text("新建对话")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 18)
                                .frame(height: 44)
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .uusayGlassCapsule(interactive: true, tint: store.prefs.accentTheme.color)
                            .accessibilityLabel("新建对话")

                            Spacer()

                            // Avatar Orb taps straight into Settings (zero extra popover menu!)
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
                                }
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .uusayGlassCircle(interactive: true)
                            .accessibilityLabel("打开设置")
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 34)
                    }
                }
            }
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

    private func historySectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 4)
    }

    private func workspaceRow(title: String, symbol: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 22)
                Text(title)
                    .font(.subheadline.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                if isActive {
                    Circle()
                        .fill(store.prefs.accentTheme.color)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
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
                    .font(.system(size: 16, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 22)
                Text("主机状态")
                    .font(.subheadline.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Circle()
                    .fill(store.isOffline ? Color.orange : (healthy ? Color.green : Color.orange))
                    .frame(width: 7, height: 7)
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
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
                    .font(.subheadline.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if isRunning {
                    BreathingDotsView(color: store.prefs.accentTheme.color)
                } else if isActive {
                    Circle()
                        .fill(store.prefs.accentTheme.color)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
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
                                        UUSAYCardDivider(leadingInset: 54)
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
                                        UUSAYCardDivider(leadingInset: 54)
                                    }
                                }
                            }
                        }

                        if matchedWorkspaces.isEmpty && matchedSessions.isEmpty {
                            ContentUnavailableView("未找到匹配结果", systemImage: "magnifyingglass", description: Text("换个关键词试试。"))
                                .padding(.top, 60)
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
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .uusayGlassCircle(interactive: true)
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
