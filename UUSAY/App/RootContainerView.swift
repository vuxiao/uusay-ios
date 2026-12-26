import SwiftUI

public struct RootContainerView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false

    public init() {}

    public var body: some View {
        @Bindable var appStore = store

        GeometryReader { geo in
            let sidebarWidth = min(geo.size.width * 0.84, 340)
            let progress = max(0, min(1, ((store.isSidebarOpen ? sidebarWidth : 0) + dragOffset) / sidebarWidth))
            let cardTranslateX = progress * sidebarWidth
            let cardCornerRadius = progress * 34

            ZStack(alignment: .top) {
                // Full-height pure background pushed-aside sidebar (LEFT origin -> RIGHT push!)
                CommandSidebarView()
                    .frame(width: sidebarWidth)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(0.6 + 0.4 * progress)

                // Main NavigationStack (Chat is the home screen, NO back button!)
                NavigationStack(path: $appStore.path) {
                    ChatScreen()
                        .navigationDestination(for: AppDestination.self) { dest in
                            switch dest {
                            case .terminal:
                                TerminalView()
                            case .files(let initial):
                                FileExplorerView(initialPath: initial)
                            case .editor(let p):
                                CodeEditorView(filePath: p)
                            case .hostHealth:
                                HostHealthView()
                            case .outbox:
                                OutboxView()
                            case .agentProfile:
                                AgentProfileView()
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
                .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
                .shadow(color: .black.opacity(0.14 * progress), radius: 24, x: -6, y: 0)
                .overlay {
                    if progress > 0.02 {
                        Color.black.opacity(0.06 * progress)
                            .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
                            .onTapGesture {
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                    store.isSidebarOpen = false
                                    store.showNodePopover = false
                                }
                            }
                    }
                }
                .offset(x: cardTranslateX)
                .gesture(
                    DragGesture(minimumDistance: 12, coordinateSpace: .global)
                        .onChanged { val in
                            // Only activate when starting near left edge or when sidebar is already open
                            guard store.path.isEmpty else { return }
                            if !store.isSidebarOpen && val.startLocation.x > 32 { return }
                            guard abs(val.translation.width) > abs(val.translation.height) else { return }
                            isDragging = true
                            let raw = val.translation.width
                            if store.isSidebarOpen {
                                dragOffset = max(-sidebarWidth, min(28, raw)) // gentle rubberband right
                            } else {
                                dragOffset = max(-18, min(sidebarWidth + 24, raw))
                            }
                        }
                        .onEnded { val in
                            guard isDragging else { return }
                            isDragging = false
                            let velocity = val.predictedEndTranslation.width
                            let shouldOpen: Bool
                            if store.isSidebarOpen {
                                shouldOpen = !(val.translation.width < -sidebarWidth * 0.32 || velocity < -260)
                            } else {
                                shouldOpen = (val.translation.width > sidebarWidth * 0.30 || velocity > 260)
                            }
                            if shouldOpen != store.isSidebarOpen {
                                HapticsEngine.sidebar(store.prefs)
                            }
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                store.isSidebarOpen = shouldOpen
                                if !shouldOpen { store.showNodePopover = false }
                                dragOffset = 0
                            }
                        }
                )

                // Dynamic-Island-safe Top Toast Banner
                if let toast = store.toast {
                    ToastBannerView(toast: toast)
                        .padding(.top, 56)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(50)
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
}
