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

    @State private var dragOffset: CGFloat = RootContainerView.debugInitialDragOffset
    @State private var isDragging = false

    private static var debugInitialDragOffset: CGFloat {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-uitest-sidebar-mid") ? -150 : 0
        #else
        return 0
        #endif
    }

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

            // Layer A: Full-bleed receding stacked sidebar canvas (always mounted; zero shadow overhead).
            GeometryReader { geo in
                let sidebarWidth = Self.sidebarWidth(for: geo.size.width)
                let progress = Self.sidebarProgress(width: sidebarWidth, isOpen: isSidebarOpen, dragOffset: currentDragOffset)
                let recede = 1 - progress

                CommandSidebarView()
                    .frame(width: sidebarWidth, height: geo.size.height)
                    .overlay {
                        Color.black
                            .opacity((scheme == .dark ? 0.36 : 0.10) * recede)
                            .allowsHitTesting(false)
                    }
                    .clipShape(
                        RoundedRectangle(cornerRadius: 44 * recede, style: .continuous)
                    )
                    .scaleEffect(0.88 + 0.12 * progress, anchor: .center)
                    .offset(x: -sidebarWidth * 0.14 * recede)
                    .allowsHitTesting(progress > 0.15 && !store.isSidebarSearchActive)
                    .accessibilityHidden(progress < 0.99)
            }
            .ignoresSafeArea(.container, edges: .all)

            // Layer B: Full-screen ambient shadow silhouette behind the pushed workspace card.
            GeometryReader { fullGeo in
                let sidebarWidth = Self.sidebarWidth(for: fullGeo.size.width)
                let progress = Self.sidebarProgress(width: sidebarWidth, isOpen: isSidebarOpen, dragOffset: currentDragOffset)
                let radius = max(0.001, progress * UUSAYTheme.drawerCardRadius)

                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(UUSAYTheme.surfaceBackground(scheme))
                    .frame(width: fullGeo.size.width, height: fullGeo.size.height)
                    .shadow(
                        color: .black.opacity((scheme == .dark ? 0.50 : 0.18) * progress),
                        radius: progress > 0.001 ? 24 : 0,
                        x: -8,
                        y: 0
                    )
                    .offset(x: progress * sidebarWidth)
                    .opacity(progress)
            }
            .ignoresSafeArea(.container, edges: .all)
            .allowsHitTesting(false)

            // Layer C: Active workspace (unclipped so Liquid Glass keeps live backdrop sampling).
            GeometryReader { geo in
                let sidebarWidth = Self.sidebarWidth(for: geo.size.width)
                let progress = Self.sidebarProgress(width: sidebarWidth, isOpen: isSidebarOpen, dragOffset: currentDragOffset)

                NavigationStack(path: $appStore.path) {
                    activeWorkspaceRoot
                        .uusayNavigationDestinations()
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .background(UUSAYTheme.surfaceBackground(scheme).ignoresSafeArea())
                .ignoresSafeArea(.keyboard, edges: store.activeTab == .chat ? .bottom : [])
                .overlay {
                    if progress > 0.01 {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture {
                                closeSidebar()
                            }
                    }
                }
                .offset(x: progress * sidebarWidth)
                .simultaneousGesture(drawerDrag(sidebarWidth: sidebarWidth))
            }

            // Layer D: Curved corner mask + replayed curved shadow clipped strictly to corner wedges + hairline rim.
            // Always mounted so close animations smoothly interpolate corners 55 → 0 instead of snapping on Frame 0.
            GeometryReader { fullGeo in
                let sidebarWidth = Self.sidebarWidth(for: fullGeo.size.width)
                let progress = Self.sidebarProgress(width: sidebarWidth, isOpen: isSidebarOpen, dragOffset: currentDragOffset)
                let radius = max(0.001, progress * UUSAYTheme.drawerCardRadius)
                let bite = DrawerCornerBiteShape(radius: radius)

                ZStack {
                    bite
                        .fill(UUSAYTheme.surfaceBackground(scheme), style: FillStyle(eoFill: true))
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(UUSAYTheme.surfaceBackground(scheme))
                        .shadow(
                            color: .black.opacity((scheme == .dark ? 0.50 : 0.18) * progress),
                            radius: progress > 0.001 ? 24 : 0,
                            x: -8,
                            y: 0
                        )
                }
                .frame(width: fullGeo.size.width, height: fullGeo.size.height)
                .compositingGroup()
                .clipShape(bite, style: FillStyle(eoFill: true))
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(
                            scheme == .dark ? Color.white.opacity(0.14 * progress) : Color.black.opacity(0.08 * progress),
                            lineWidth: 0.5
                        )
                )
                .offset(x: progress * sidebarWidth)
                .opacity(min(1, progress * 12))
            }
            .ignoresSafeArea(.container, edges: .all)
            .allowsHitTesting(false)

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
                        .padding(.top, UUSAYSize.control + UUSAYSpacing.xs * 2)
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
        // Keep the entire drawer/workspace canvas geometrically fixed while the
        // keyboard is up in Chat. Without this the root ZStack shrinks to the
        // keyboard-adjusted safe area and vertically centers its GeometryReaders,
        // pushing the floating top bar down by half the keyboard height. The
        // composer alone tracks the keyboard via KeyboardObserver.
        .ignoresSafeArea(.keyboard, edges: store.activeTab == .chat ? .all : [])
        // Settings stays a native .sheet (never a full-screen cover). Whatever
        // surface opened it stays put underneath, so dismissing Settings returns
        // to the exact drawer/chat context the user came from.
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

    private func closeSidebar() {
        HapticsEngine.sidebar(store.prefs)
        withAnimation(Self.drawerMotion) {
            store.isSidebarOpen = false
            dragOffset = 0
        }
    }

    private static let drawerMotion: Animation = UUSAYMotion.reveal

    private func drawerDrag(sidebarWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .onChanged { val in
                guard store.path.isEmpty, !store.isSidebarSearchActive else { return }
                if !store.isSidebarOpen && val.startLocation.x > 28 { return }
                guard abs(val.translation.width) > abs(val.translation.height) * 1.25 else { return }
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
                withAnimation(Self.drawerMotion) {
                    store.isSidebarOpen = shouldOpen
                    dragOffset = 0
                }
            }
    }

    /// Balanced drawer width: a 3:1 sidebar-to-peek rhythm keeps the sidebar
    /// comfortable without squeezing session titles or the dock controls.
    private static func sidebarWidth(for width: CGFloat) -> CGFloat {
        width * 0.75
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

/// Even-odd filled rectangle minus a rounded rectangle: paints only the four little
/// corner regions outside the rounded card, revealing the sidebar canvas underneath.
private struct DrawerCornerBiteShape: Shape {
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        path.addRoundedRect(
            in: rect,
            cornerSize: CGSize(width: radius, height: radius),
            style: .continuous
        )
        return path
    }
}