import SwiftUI

public extension View {
    /// Shared destination router mounted on BOTH the main workspace NavigationStack
    /// and the Settings sheet NavigationStack so every nested link works everywhere.
    func uusayNavigationDestinations() -> some View {
        self.navigationDestination(for: AppDestination.self) { dest in
            switch dest {
            case .terminal:
                TerminalView(isWorkspaceRoot: false)
            case .files(let initial):
                FileExplorerView(initialPath: initial, isWorkspaceRoot: false)
            case .editor(let p):
                CodeEditorView(filePath: p)
            case .hostHealth:
                HostHealthView(isWorkspaceRoot: false)
            case .outbox:
                OutboxView()
            case .agentProfile:
                AgentProfileView(isWorkspaceRoot: false)
            case .providers:
                ProvidersView()
            case .memory:
                MemoryEditorView()
            case .skills:
                SkillsListView()
            case .crons:
                CronsListView()
            case .ledger:
                LedgerView()
            }
        }
    }
}

public struct RootContainerView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false

    public init() {}

    public var body: some View {
        @Bindable var appStore = store

        ZStack {
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            GeometryReader { geo in
                let sidebarWidth = min(geo.size.width * 0.82, 332)
                let rawProgress = ((store.isSidebarOpen ? sidebarWidth : 0) + dragOffset) / sidebarWidth
                let progress = max(0, min(1, rawProgress))
                let cardTranslateX = progress * sidebarWidth
                let cardCornerRadius = progress * UUSAYTheme.drawerCardRadius

                ZStack(alignment: .leading) {
                    // Full-height unified sidebar canvas behind the pushed workspace card
                    CommandSidebarView()
                        .frame(width: sidebarWidth, height: geo.size.height)
                        .opacity(0.72 + 0.28 * progress)
                        .offset(x: -18 * (1 - progress))
                        .allowsHitTesting(progress > 0.15)

                    // Active Workspace Card (edge-to-edge full height, zero white seam!)
                    NavigationStack(path: $appStore.path) {
                        activeWorkspaceRoot
                            .uusayNavigationDestinations()
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .background(UUSAYTheme.surfaceBackground(scheme).ignoresSafeArea())
                    .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
                    .overlay {
                        if progress > 0.01 {
                            Color.black
                                .opacity(scheme == .dark ? 0.26 * progress : 0.06 * progress)
                                .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                                        store.isSidebarOpen = false
                                    }
                                }
                        }
                    }
                    .overlay {
                        if progress > 0.02 {
                            RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                                .strokeBorder(UUSAYTheme.hairline(scheme).opacity(progress), lineWidth: 0.75)
                                .allowsHitTesting(false)
                        }
                    }
                    .shadow(
                        color: .black.opacity(scheme == .dark ? 0.36 * progress : 0.12 * progress),
                        radius: 26,
                        x: -6,
                        y: 0
                    )
                    .offset(x: cardTranslateX)
                    .ignoresSafeArea(store.isSidebarOpen ? .keyboard : [], edges: .bottom)
                    .gesture(
                        DragGesture(minimumDistance: 12, coordinateSpace: .global)
                            .onChanged { val in
                                guard store.path.isEmpty, !store.isSidebarSearchActive else { return }
                                if !store.isSidebarOpen && val.startLocation.x > 34 { return }
                                guard abs(val.translation.width) > abs(val.translation.height) else { return }
                                isDragging = true
                                let raw = val.translation.width
                                if store.isSidebarOpen {
                                    dragOffset = max(-sidebarWidth, min(24, raw))
                                } else {
                                    dragOffset = max(-14, min(sidebarWidth + 20, raw))
                                }
                            }
                            .onEnded { val in
                                guard isDragging else { return }
                                isDragging = false
                                let velocity = val.predictedEndTranslation.width
                                let shouldOpen: Bool
                                if store.isSidebarOpen {
                                    shouldOpen = !(val.translation.width < -sidebarWidth * 0.30 || velocity < -260)
                                } else {
                                    shouldOpen = (val.translation.width > sidebarWidth * 0.28 || velocity > 260)
                                }
                                if shouldOpen != store.isSidebarOpen {
                                    HapticsEngine.sidebar(store.prefs)
                                }
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                                    store.isSidebarOpen = shouldOpen
                                    dragOffset = 0
                                }
                            }
                    )
                }
            }
            // NOTE: deliberately NO `.ignoresSafeArea()` here. The geometry reader now reports
            // the real safe-area bounds, and every screen below inherits proper top / bottom /
            // keyboard safe areas (native Liquid Glass keyboard avoidance, home-indicator
            // clearance, status-bar clearance) instead of the old hand-computed paddings.

            // Full-width Liquid Glass Search Overlay (keeps peeking right workspace completely still!)
            if store.isSidebarSearchActive {
                SidebarSearchOverlay()
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
                    .zIndex(35)
            }

            // Dynamic-Island-safe Top Toast Banner
            if let toast = store.toast {
                VStack {
                    ToastBannerView(toast: toast)
                        .padding(.top, 8)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(50)
                .allowsHitTesting(false)
            }

            // Face ID / Passcode Lock Cover
            if store.isLocked && store.isConnected {
                VStack(spacing: 20) {
                    UUSAYPrismMark(size: 72, accent: store.prefs.accentTheme.color)
                    Text("UUSAY 已锁定")
                        .font(.title3.weight(.semibold))
                    Button {
                        Task { await store.unlockWithBiometrics() }
                    } label: {
                        Label("验证身份解锁", systemImage: "faceid")
                            .font(.body.weight(.semibold))
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            .background(Capsule().fill(store.prefs.accentTheme.color))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(UUSAYTheme.surfaceBackground(scheme).ignoresSafeArea())
                .zIndex(100)
                .task { await store.unlockWithBiometrics() }
            }
        }
        .sheet(isPresented: $appStore.showSettingsSheet) {
            SettingsView()
        }
        .sheet(isPresented: $appStore.showConnectSheet) {
            ConnectServerView()
        }
        .task {
            if store.isConnected {
                await store.refreshAll()
            }
        }
    }

    @ViewBuilder
    private var activeWorkspaceRoot: some View {
        switch store.activeTab {
        case .chat:
            ChatScreen()
        case .terminal:
            TerminalView(isWorkspaceRoot: true)
        case .files:
            FileExplorerView(initialPath: "/root", isWorkspaceRoot: true)
        case .hostHealth:
            HostHealthView(isWorkspaceRoot: true)
        case .agentProfile:
            AgentProfileView(isWorkspaceRoot: true)
        }
    }
}
