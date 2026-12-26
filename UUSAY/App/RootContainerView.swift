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
    @State private var metrics = UUSAYWindowMetrics()
    @State private var keyboard = KeyboardObserver()

    public init() {}

    public var body: some View {
        @Bindable var appStore = store
        let bottomInset = keyboard.isVisible ? 0 : metrics.bottom

        ZStack {
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            GeometryReader { geo in
                let sidebarWidth = min(geo.size.width * 0.82, 332)
                let rawProgress = ((store.isSidebarOpen ? sidebarWidth : 0) + dragOffset) / sidebarWidth
                let progress = max(0, min(1, rawProgress))
                let cardTranslateX = progress * sidebarWidth
                let cardCornerRadius = max(0.001, progress * UUSAYTheme.drawerCardRadius)

                ZStack(alignment: .leading) {
                    // Full-height unified sidebar canvas behind the pushed workspace card
                    CommandSidebarView()
                        .frame(width: sidebarWidth, height: geo.size.height)
                        .safeAreaPadding(.top, metrics.top)
                        .safeAreaPadding(.bottom, bottomInset)
                        .safeAreaPadding(.leading, metrics.leading)
                        .opacity(0.72 + 0.28 * progress)
                        .offset(x: -18 * (1 - progress))
                        .allowsHitTesting(progress > 0.15)

                    // Active Workspace Card (true edge-to-edge full height, zero white seam!)
                    //
                    // NOTE: deliberately no `.clipShape` on the NavigationStack. A clipping
                    // ancestor disables Liquid Glass backdrop sampling for every descendant,
                    // which previously made every header button / composer turn into flat
                    // transparent plastic with legible text bleeding through. The rounded
                    // drawer corners are instead painted by a four-corner "bite" overlay
                    // that never touches the glass render tree.
                    NavigationStack(path: $appStore.path) {
                        activeWorkspaceRoot
                            .uusayNavigationDestinations()
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .safeAreaPadding(.top, metrics.top)
                    .safeAreaPadding(.bottom, bottomInset)
                    .safeAreaPadding(.leading, metrics.leading)
                    .safeAreaPadding(.trailing, metrics.trailing)
                    .background(UUSAYTheme.surfaceBackground(scheme).ignoresSafeArea())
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
                    .overlay {
                        if progress > 0.005 {
                            DrawerCornerBiteShape(radius: cardCornerRadius)
                                .fill(UUSAYTheme.surfaceBackground(scheme), style: FillStyle(eoFill: true))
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
            // True edge-to-edge workspace: the geometry reader fills the physical screen
            // (container safe area only — the keyboard region is still handled by SwiftUI),
            // and the real status-bar / home-indicator insets are re-injected above and
            // below so every screen lays out against the real device chrome.
            .ignoresSafeArea(.container, edges: .all)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
                // Rotation / split resizing: pick up the new physical insets once layout settles.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(120))
                    metrics.refresh()
                }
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
        }
        .sheet(isPresented: $appStore.showConnectSheet) {
            ConnectServerView()
        }
        .onAppear {
            metrics.refresh()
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
