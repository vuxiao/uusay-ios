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
        let isSidebarOpen = store.isSidebarOpen
        let currentDragOffset = dragOffset

        ZStack {
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            GeometryReader { geo in
                let sidebarWidth = Self.sidebarWidth(for: geo.size.width)
                let progress = Self.sidebarProgress(width: sidebarWidth, isOpen: isSidebarOpen, dragOffset: currentDragOffset)
                let cardHeight = max(0, geo.size.height - UUSAYSpacing.md)

                // Workspace stays completely untransformed. Scaling a UIKit-hosted
                // NavigationStack inside a custom drawer creates frozen snapshots,
                // broken sheet transitions and scale glitches; depth now comes from
                // the scrim + elevated card, not from transforming the workspace.
                NavigationStack(path: $appStore.path) {
                    activeWorkspaceRoot
                        .uusayNavigationDestinations()
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .background(UUSAYTheme.surfaceBackground(scheme))
                .gesture(drawerDrag(sidebarWidth: sidebarWidth))
                .zIndex(0)

                // Scrim catches tap-to-close and closing drags while open.
                Color.black
                    .opacity((scheme == .dark ? 0.42 : 0.22) * progress)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .allowsHitTesting(isSidebarOpen)
                    .onTapGesture {
                        closeSidebar()
                    }
                    .gesture(drawerDrag(sidebarWidth: sidebarWidth))
                    .zIndex(10)

                // One mounted card, opacity is driven strictly by progress so the
                // closed state is truly invisible (never a leftover translucent layer).
                // It rises from slightly below and fades in; no scale transform on
                // the glass content so Liquid Glass keeps its sampling intact.
                CommandSidebarView(floatingCard: true)
                    .frame(width: sidebarWidth, height: cardHeight)
                    .background {
                        RoundedRectangle(cornerRadius: 36, style: .continuous)
                            .fill(UUSAYTheme.surfaceBackground(scheme))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 36, style: .continuous)
                            .strokeBorder(UUSAYTheme.hairline(scheme), lineWidth: 0.75)
                    }
                    .shadow(
                        color: .black.opacity((scheme == .dark ? 0.50 : 0.22) * progress),
                        radius: 28,
                        x: 10,
                        y: 10
                    )
                    .offset(
                        x: -(1 - progress) * (sidebarWidth + UUSAYSpacing.xl),
                        y: (1 - progress) * 22
                    )
                    .opacity(progress)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.leading, UUSAYSpacing.xs)
                    .padding(.vertical, UUSAYSpacing.xs)
                    .allowsHitTesting(progress > 0.2 && !store.isSidebarSearchActive)
                    .accessibilityHidden(progress < 0.99)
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
        // Settings is a full-screen cover, not a sheet: on iOS 26 a NavigationStack
        // inside a .sheet shrinks/flashes the sheet card and dims the backdrop on
        // pop (Apple Feedback FB20228369). Full-screen presentation keeps push/pop
        // clean and avoids the gray inset flash entirely.
        .fullScreenCover(isPresented: $appStore.showSettingsSheet) {
            SettingsView()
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

    /// Floating card width: about 84% of the viewport, capped at 336pt so a
    /// meaningful strip of the workspace stays visible behind the scrim.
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

    private static func sidebarWidth(for width: CGFloat) -> CGFloat {
        min(width * 0.84, 336)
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
