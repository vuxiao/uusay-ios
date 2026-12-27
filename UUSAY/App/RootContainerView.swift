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

            // Static full-height sidebar canvas underneath. It never floats or
            // scales as a card; the main workspace is what gets pushed aside.
            GeometryReader { geo in
                let sidebarWidth = Self.sidebarWidth(for: geo.size.width)
                let progress = Self.sidebarProgress(width: sidebarWidth, isOpen: isSidebarOpen, dragOffset: currentDragOffset)

                // Sidebar is the deeper card: fully flat when open, and as the
                // workspace is pulled back over it, it shrinks toward its trailing
                // edge and gains rounded corners — a lightweight "stacked cards"
                // illusion with the workspace always riding on top.
                let recede = 1 - progress
                CommandSidebarView()
                    .frame(width: sidebarWidth, height: geo.size.height)
                    .clipShape(
                        RoundedRectangle(cornerRadius: 44 * recede, style: .continuous)
                    )
                    .scaleEffect(0.90 + 0.10 * progress, anchor: .trailing)
                    .offset(x: -sidebarWidth * 0.035 * recede)
                    .shadow(
                        color: .black.opacity((scheme == .dark ? 0.45 : 0.12) * recede),
                        radius: 26,
                        x: 8,
                        y: 10
                    )
                    .allowsHitTesting(progress > 0.15 && !store.isSidebarSearchActive)
                    .accessibilityHidden(progress < 0.99)
            }

            // Full-height rounded card silhouette. The workspace is translated to
            // the right as a whole; its Liquid Glass descendants cannot be clipped
            // (clipping kills backdrop sampling), so this sibling paints the card
            // body + corner masking outside the rounded silhouette instead.
            GeometryReader { fullGeo in
                let sidebarWidth = Self.sidebarWidth(for: fullGeo.size.width)
                let progress = Self.sidebarProgress(width: sidebarWidth, isOpen: isSidebarOpen, dragOffset: currentDragOffset)
                let radius = max(0.001, progress * UUSAYTheme.drawerCardRadius)

                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(UUSAYTheme.surfaceBackground(scheme))
                    .frame(width: fullGeo.size.width, height: fullGeo.size.height)
                    .shadow(
                        color: .black.opacity((scheme == .dark ? 0.55 : 0.19) * progress),
                        radius: 28,
                        x: -12,
                        y: 0
                    )
                    .shadow(
                        color: .black.opacity((scheme == .dark ? 0.32 : 0.075) * progress),
                        radius: 56,
                        x: -6,
                        y: 0
                    )
                    .offset(x: progress * sidebarWidth)
            }
            .ignoresSafeArea(.container, edges: .all)
            .allowsHitTesting(false)

            // Active workspace: pushed right with the drawer progress, no scale,
            // no clipping ancestor (so Liquid Glass keeps sampling).
            GeometryReader { geo in
                let sidebarWidth = Self.sidebarWidth(for: geo.size.width)
                let progress = Self.sidebarProgress(width: sidebarWidth, isOpen: isSidebarOpen, dragOffset: currentDragOffset)
                let cardTranslateX = progress * sidebarWidth

                NavigationStack(path: $appStore.path) {
                    activeWorkspaceRoot
                        .uusayNavigationDestinations()
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .background(UUSAYTheme.surfaceBackground(scheme).ignoresSafeArea())
                // Keep the chat workspace on a fixed full-screen canvas while the
                // keyboard is up; ChatScreen lifts only the composer itself, so the
                // top bar and message canvas never inherit a moving safe area.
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
                .offset(x: cardTranslateX)
                .gesture(drawerDrag(sidebarWidth: sidebarWidth))
            }

            // Corner finish above the workspace: paints only the four little
            // corner regions outside the rounded card with the sidebar canvas
            // color, plus one hairline edge while the drawer is engaged. This is
            // valid even while moving and leaves no residue at progress == 0.
            GeometryReader { fullGeo in
                let sidebarWidth = Self.sidebarWidth(for: fullGeo.size.width)
                let progress = Self.sidebarProgress(width: sidebarWidth, isOpen: isSidebarOpen, dragOffset: currentDragOffset)
                let radius = max(0.001, progress * UUSAYTheme.drawerCardRadius)

                // Cover the square workspace corners with the canvas colour AND
                // replay the card's soft shadow inside those corner wedges. A flat
                // white bite erased the shadow too, so the card still read as a
                // square white block; repainting the rounded-rect shadow clipped to
                // the bite makes the corner genuinely look rounded.
                let bite = DrawerCornerBiteShape(radius: radius)
                ZStack {
                    bite
                        .fill(UUSAYTheme.surfaceBackground(scheme), style: FillStyle(eoFill: true))

                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(UUSAYTheme.surfaceBackground(scheme))
                        .shadow(
                            color: .black.opacity((scheme == .dark ? 0.55 : 0.19) * progress),
                            radius: 28,
                            x: -12,
                            y: 0
                        )
                        .shadow(
                            color: .black.opacity((scheme == .dark ? 0.32 : 0.075) * progress),
                            radius: 56,
                            x: -6,
                            y: 0
                        )
                }
                .frame(width: fullGeo.size.width, height: fullGeo.size.height)
                .compositingGroup()
                // Even-odd is essential: the default non-zero fill would treat the
                // inner rounded rect as part of the clip and paint the whole card
                // with the flat canvas overlay, hiding the workspace peek.
                .clipShape(bite, style: FillStyle(eoFill: true))
                .offset(x: progress * sidebarWidth)
                .opacity(progress)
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

    private static let drawerMotion: Animation = .spring(response: 0.34, dampingFraction: 0.88)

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