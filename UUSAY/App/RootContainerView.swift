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
        // Read drawer state at body level so every sibling layer is invalidated by
        // the same observation; reading inside GeometryReader closures alone can
        // leave the full-screen mask/shadow layers stale after rapid toggles.
        let isSidebarOpen = store.isSidebarOpen
        let currentDragOffset = dragOffset

        ZStack {
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            GeometryReader { geo in
                let sidebarWidth = Self.sidebarWidth(for: geo.size.width)
                let progress = Self.sidebarProgress(width: sidebarWidth, isOpen: isSidebarOpen, dragOffset: currentDragOffset)
                let cardHeight = max(0, geo.size.height - UUSAYSpacing.lg)

                // Active workspace: recedes slightly without any rounded clip or
                // painted silhouette, so Liquid Glass keeps sampling and no white
                // corner slivers can leak around the drawer.
                NavigationStack(path: $appStore.path) {
                    activeWorkspaceRoot
                        .uusayNavigationDestinations()
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .scaleEffect(1 - 0.045 * progress, anchor: .center)
                .offset(x: 12 * progress)
                .gesture(drawerDrag(sidebarWidth: sidebarWidth))
                .zIndex(0)

                // Scrim catches tap-to-close and closing drags while open.
                Color.black
                    .opacity((scheme == .dark ? 0.42 : 0.24) * progress)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .allowsHitTesting(progress > 0.02)
                    .onTapGesture {
                        closeSidebar()
                    }
                    .gesture(drawerDrag(sidebarWidth: sidebarWidth))
                    .zIndex(10)

                // Floating card drawer: rises from below while scaling up from its
                // bottom-leading anchor, then settles as a layered rounded card.
                CommandSidebarView(floatingCard: true)
                    .frame(width: sidebarWidth, height: cardHeight)
                    .background {
                        RoundedRectangle(cornerRadius: UUSAYTheme.drawerCardRadius, style: .continuous)
                            .fill(UUSAYTheme.surfaceBackground(scheme))
                    }
                    .shadow(
                        color: .black.opacity((scheme == .dark ? 0.46 : 0.18) * progress),
                        radius: 30,
                        x: 12,
                        y: 8
                    )
                    .scaleEffect(
                        x: 0.92 + 0.08 * progress,
                        y: 0.88 + 0.12 * progress,
                        anchor: .bottomLeading
                    )
                    .offset(x: -(1 - progress) * sidebarWidth * 0.42, y: (1 - progress) * 22)
                    .opacity(0.35 + 0.65 * progress)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.leading, UUSAYSpacing.xs)
                    .padding(.vertical, UUSAYSpacing.sm)
                    .allowsHitTesting(progress > 0.2 && !store.isSidebarSearchActive)
                    .zIndex(20)
            }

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
                .presentationBackground(UUSAYTheme.surfaceBackground(scheme))
        }
        .sheet(isPresented: $appStore.showConnectSheet) {
            ConnectServerView()
                .presentationBackground(UUSAYTheme.surfaceBackground(scheme))
        }
        .task {
            if store.isConnected {
                await store.refreshAll()
            }
        }
    }

    /// Sidebar width matches the native iOS push-back proportion: ~73% of an
    /// iPhone screen, capped at 320pt so a useful 120pt of the workspace card peeks.
    private func closeSidebar() {
        HapticsEngine.sidebar(store.prefs)
        withAnimation(UUSAYMotion.reveal) {
            store.isSidebarOpen = false
            dragOffset = 0
        }
    }

    private func drawerDrag(sidebarWidth: CGFloat) -> some Gesture {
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
                withAnimation(UUSAYMotion.reveal) {
                    store.isSidebarOpen = shouldOpen
                    dragOffset = 0
                }
            }
    }

    private static func sidebarWidth(for width: CGFloat) -> CGFloat {
        min(width * 0.82, 320)
    }

    private static func sidebarProgress(width: CGFloat, isOpen: Bool, dragOffset: CGFloat) -> CGFloat {
        let raw = ((isOpen ? width : 0) + dragOffset) / width
        return max(0, min(1, raw))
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
