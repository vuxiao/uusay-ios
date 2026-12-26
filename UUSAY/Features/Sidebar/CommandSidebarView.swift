import SwiftUI

public struct CommandSidebarView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @State private var searchText = ""
    @State private var renameTarget: SessionSummary?
    @State private var renameText = ""

    public init() {}

    private var filteredSessions: [SessionSummary] {
        let base = store.nonEmptySessions
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter {
            store.prefs.displayTitle(for: $0).lowercased().contains(q)
        }
    }

    private var runningSessions: [SessionSummary] {
        filteredSessions.filter { store.runningSessionIDs.contains($0.id) }
    }

    private var pinnedSessions: [SessionSummary] {
        filteredSessions.filter { !store.runningSessionIDs.contains($0.id) && store.prefs.isPinned($0.id) }
    }

    private var groupedHistory: [(String, [SessionSummary])] {
        let rest = filteredSessions.filter {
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
        ZStack(alignment: .bottomLeading) {
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                // Header
                HStack(alignment: .center) {
                    Text("UUSAY")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 10)

                // Scrollable Bare-Row Tools + Clean Single-Line History (ZERO white card boxes, ZERO permanent X!)
                List {
                    Section {
                        sidebarToolRow("操控台", symbol: "apple.terminal") {
                            store.push(.terminal)
                        }
                        sidebarToolRow("系统文件", symbol: "folder") {
                            store.push(.files(initialPath: "/root"))
                        }
                        sidebarHostRow
                        if store.pendingOutboxCount > 0 {
                            Button {
                                store.push(.outbox)
                            } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: "exclamationmark.shield")
                                        .font(.system(size: 18, weight: .medium))
                                        .foregroundStyle(.orange)
                                        .frame(width: 24)
                                    Text("待办确认")
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.orange)
                                    Spacer()
                                    Text("\(store.pendingOutboxCount)")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(Color.orange))
                                }
                                .frame(minHeight: 36)
                            }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        }
                    }

                    if !runningSessions.isEmpty {
                        Section("运行中") {
                            ForEach(runningSessions) { s in
                                sessionRow(s, isRunning: true)
                            }
                        }
                    }

                    if !pinnedSessions.isEmpty {
                        Section("已置顶") {
                            ForEach(pinnedSessions) { s in
                                sessionRow(s, isRunning: false)
                            }
                        }
                    }

                    ForEach(groupedHistory, id: \.0) { title, items in
                        Section(title) {
                            ForEach(items) { s in
                                sessionRow(s, isRunning: false)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .contentMargins(.bottom, 84, for: .scrollContent)
                .refreshable {
                    await store.refreshAll()
                }
            }

            // Dim scrim for upward node menu
            if store.showNodePopover {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            store.showNodePopover = false
                        }
                    }
            }

            // Bottom Thumb-Zone Liquid Glass Dock: [ Node Avatar (grows UPWARD) | Search Capsule | New Chat ]
            VStack(alignment: .leading, spacing: 10) {
                if store.showNodePopover {
                    nodePopoverCard
                        .padding(.leading, 14)
                        .transition(.scale(scale: 0.84, anchor: .bottomLeading).combined(with: .opacity))
                }

                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        // Node avatar / settings button (bottom-left -> opens popover UPWARD!)
                        Button {
                            HapticsEngine.button(store.prefs, style: .light)
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                store.showNodePopover.toggle()
                            }
                        } label: {
                            ZStack(alignment: .bottomTrailing) {
                                UUSAYPrismMark(size: 36, accent: store.prefs.accentTheme.color)
                                Circle()
                                    .fill(store.isOffline ? Color.orange : Color.green)
                                    .frame(width: 10, height: 10)
                                    .overlay(Circle().strokeBorder(UUSAYTheme.surfaceBackground(scheme), lineWidth: 1.5))
                            }
                            .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .uusayGlassCircle(interactive: true)
                        .accessibilityLabel("节点与设置菜单")

                        // Thumb-reachable Liquid Glass Search Capsule
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.secondary)
                            TextField("搜索", text: $searchText)
                                .font(.subheadline)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            if !searchText.isEmpty {
                                Button {
                                    searchText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .uusayGlassCapsule(interactive: false)

                        // New Chat Orb
                        GlassOrbButton(symbolName: "square.and.pencil", accessibilityLabel: "发起新对话") {
                            store.startNewChat()
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }
            }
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

    private func sidebarToolRow(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 24)
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                Spacer()
            }
            .frame(minHeight: 36)
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private var sidebarHostRow: some View {
        Button {
            store.push(.hostHealth)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 24)
                Text("主机状态")
                    .font(.body)
                    .foregroundStyle(.primary)
                Spacer()
                let healthy = (store.status?.processes.aliveCount ?? 0) == 5 && !store.isOffline
                Circle()
                    .fill(store.isOffline ? Color.orange : (healthy ? Color.green : Color.orange))
                    .frame(width: 7, height: 7)
            }
            .frame(minHeight: 36)
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func sessionRow(_ s: SessionSummary, isRunning: Bool) -> some View {
        let isActive = store.chat.sessionId == s.id
        return Button {
            Task { await store.openSession(s) }
        } label: {
            HStack(spacing: 8) {
                Text(store.prefs.displayTitle(for: s))
                    .font(.body.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? store.prefs.accentTheme.color : .primary)
                    .lineLimit(1)
                Spacer()
                if isRunning {
                    BreathingDotsView(color: store.prefs.accentTheme.color)
                }
            }
            .padding(.vertical, 3)
            .padding(.horizontal, isActive ? 10 : 0)
            .frame(minHeight: 36)
            .background(
                isActive ? RoundedRectangle(cornerRadius: 12, style: .continuous).fill(store.prefs.accentTheme.color.opacity(0.10)) : nil
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                Task { await store.deleteSession(s) }
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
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
                Task { await store.deleteSession(s) }
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    // Bottom-left upward translucent Liquid Glass node popover (matches Grok pattern + spatial causality!)
    private var nodePopoverCard: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(store.nodes) { node in
                Button {
                    withAnimation { store.showNodePopover = false }
                    Task { await store.switchNode(node) }
                } label: {
                    HStack(spacing: 10) {
                        UUSAYPrismMark(size: 28, accent: store.prefs.accentTheme.color)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(node.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(node.displayHost)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if node.id == store.activeNode?.id {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(store.prefs.accentTheme.color)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Divider().padding(.vertical, 4).opacity(0.5)

            nodeMenuRow("设置", symbol: "gearshape") {
                store.showNodePopover = false
                store.showSettingsSheet = true
            }
            nodeMenuRow("助手档案", symbol: "sparkles.rectangle.stack") {
                store.showNodePopover = false
                store.push(.agentProfile)
            }
            nodeMenuRow("连接新主机", symbol: "plus.circle") {
                store.showNodePopover = false
                store.showConnectSheet = true
            }
            Divider().padding(.vertical, 4).opacity(0.5)
            Button(role: .destructive) {
                store.showNodePopover = false
                Task { await store.disconnectActiveNode() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .frame(width: 20)
                    Text("断开当前主机")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                }
                .foregroundStyle(.red)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .buttonStyle(.plain)
        }
        .padding(8)
        .frame(width: 248)
        .uusayGlassRect(cornerRadius: 24, interactive: false)
        .shadow(color: .black.opacity(0.14), radius: 22, y: 10)
    }

    private func nodeMenuRow(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 16))
                    .frame(width: 20)
                Text(title)
                    .font(.subheadline.weight(.medium))
                Spacer()
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
