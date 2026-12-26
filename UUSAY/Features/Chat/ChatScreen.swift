import SwiftUI

public struct ChatScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @FocusState private var isInputFocused: Bool
    @State private var showSessionPopover = false
    @State private var showSessionFilesSheet = false
    @State private var showRenameAlert = false
    @State private var renameText = ""

    public init() {}

    public var body: some View {
        @Bindable var chat = store.chat

        ZStack(alignment: .top) {
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            // Living Aurora Wash behind top Liquid Glass buttons when thinking/executing
            AuroraThinkingWash(
                active: chat.isThinkingPhase || chat.isStreaming,
                mode: store.autonomyMode,
                rootTakeover: store.rootTakeoverActive
            )
            .ignoresSafeArea(edges: .top)

            // Scrollable Message Stream
            ScrollViewReader { proxy in
                ScrollView {
                    if chat.messages.isEmpty {
                        emptyWelcomeView
                            .containerRelativeFrame(.vertical)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(Array(chat.messages.enumerated()), id: \.element.id) { idx, _ in
                                MessageRowView(message: $chat.messages[idx], messageIndex: idx)
                                    .id(chat.messages[idx].id)
                            }
                            Color.clear
                                .frame(height: 18)
                                .id("chat-bottom-anchor")
                                .onAppear { chat.isUserScrolledUp = false }
                                .onDisappear {
                                    if !chat.messages.isEmpty { chat.isUserScrolledUp = true }
                                }
                        }
                        .padding(.horizontal, UUSAYTheme.screenSideMargin)
                        .padding(.top, 12)
                        .padding(.bottom, 8)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollEdgeEffectStyle(.soft, for: .top)
                .scrollEdgeEffectStyle(.soft, for: .bottom)
                .onTapGesture {
                    isInputFocused = false
                }
                .onChange(of: chat.messages.count) { _, _ in
                    if !chat.isUserScrolledUp {
                        withAnimation(.easeOut(duration: 0.22)) {
                            proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                        }
                    }
                }
                .onChange(of: chat.messages.last?.content ?? "") { _, _ in
                    if chat.isStreaming && !chat.isUserScrolledUp {
                        proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                    }
                }
                .safeAreaBar(edge: .top, spacing: 0) {
                    floatingTopBar
                }
                .safeAreaBar(edge: .bottom, spacing: 0) {
                    ZStack(alignment: .bottom) {
                        BottomPermissionAura(mode: store.autonomyMode, rootTakeover: store.rootTakeoverActive)
                            .ignoresSafeArea(edges: .bottom)
                        ComposerIslandView(isInputFocused: $isInputFocused)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if chat.isUserScrolledUp && !chat.messages.isEmpty {
                        Button {
                            chat.isUserScrolledUp = false
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                                proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                            }
                        } label: {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 38, height: 38)
                        }
                        .buttonStyle(.plain)
                        .frame(minWidth: 44, minHeight: 44)
                        .uusayGlassCircle(interactive: true)
                        .padding(.trailing, 16)
                        .padding(.bottom, 10)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
            }

            // Dim scrim + Top-Anchored Downward Session Settings Popover (strict spatial causality!)
            if showSessionPopover {
                Color.black.opacity(0.08)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            showSessionPopover = false
                        }
                    }
                    .transition(.opacity)

                SessionSettingsPopover(isPresented: $showSessionPopover)
                    .padding(.top, 58)
                    .padding(.leading, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(.scale(scale: 0.86, anchor: .topLeading).combined(with: .opacity))
                    .zIndex(20)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showSessionFilesSheet) {
            NavigationStack {
                List {
                    if chat.sessionFiles.isEmpty {
                        ContentUnavailableView("暂无关联文件", systemImage: "doc", description: Text("上传的文件或助手读写过的主机路径会自动汇集在这里。"))
                    } else {
                        ForEach(chat.sessionFiles, id: \.self) { p in
                            Button {
                                showSessionFilesSheet = false
                                store.push(.editor(path: p))
                            } label: {
                                Label(p, systemImage: "doc.text")
                                    .font(.subheadline)
                            }
                        }
                    }
                }
                .navigationTitle("本对话文件")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("完成") { showSessionFilesSheet = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .alert("重命名对话", isPresented: $showRenameAlert) {
            TextField("新标题", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if let sid = chat.sessionId, !renameText.trimmingCharacters(in: .whitespaces).isEmpty {
                    store.prefs.customSessionTitles[sid] = renameText.trimmingCharacters(in: .whitespaces)
                    chat.sessionTitle = renameText.trimmingCharacters(in: .whitespaces)
                }
            }
        }
    }

    // MARK: - Floating Liquid Glass Top Bar (NO back button! Left = Sidebar orb)

    private var floatingTopBar: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                // Left: Sidebar Orb (=) with subtle dot when running/pending
                Button {
                    isInputFocused = false
                    HapticsEngine.sidebar(store.prefs)
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                        store.isSidebarOpen.toggle()
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        SidebarLinesIcon()
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                        if store.hasSidebarDot {
                            Circle()
                                .fill(store.sidebarDotColor)
                                .frame(width: 8, height: 8)
                                .overlay(Circle().strokeBorder(UUSAYTheme.surfaceBackground(scheme), lineWidth: 1.5))
                                .offset(x: -7, y: 8)
                        }
                    }
                }
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
                .uusayGlassCircle(interactive: true)
                .accessibilityLabel("打开侧边栏")

                // Top-left Avatar + Model Title -> expands straight DOWNWARD
                Button {
                    isInputFocused = false
                    HapticsEngine.button(store.prefs, style: .light)
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                        showSessionPopover.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        UUSAYPrismMark(size: 26, accent: store.prefs.accentTheme.color)
                        Text(store.activeModelDisplayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                    .padding(.trailing, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("当前对话设置与模型切换")

                Spacer(minLength: 4)

                // Top-right grouped glass capsule: [ New Chat | More Menu ]
                HStack(spacing: 2) {
                    Button {
                        store.startNewChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 42, height: 42)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("发起新对话")

                    Menu {
                        Button {
                            showSessionFilesSheet = true
                        } label: {
                            Label("本对话文件 (\(store.chat.sessionFiles.count))", systemImage: "doc.text")
                        }
                        if store.chat.sessionId != nil {
                            Button {
                                Task { await store.chat.compactSession(store: store) }
                            } label: {
                                Label("压缩整理上下文", systemImage: "arrow.down.right.and.arrow.up.left")
                            }
                            Button {
                                renameText = store.chat.sessionTitle
                                showRenameAlert = true
                            } label: {
                                Label("重命名", systemImage: "pencil")
                            }
                        }
                        Divider()
                        Button {
                            store.push(.terminal)
                        } label: {
                            Label("操控台", systemImage: "apple.terminal")
                        }
                        Button {
                            store.push(.files(initialPath: "/root"))
                        } label: {
                            Label("系统文件", systemImage: "folder")
                        }
                        if let sid = store.chat.sessionId {
                            Divider()
                            Button(role: .destructive) {
                                Task {
                                    await store.deleteSession(SessionSummary(id: sid, title: store.chat.sessionTitle))
                                }
                            } label: {
                                Label("删除当前对话", systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 42, height: 42)
                    }
                    .accessibilityLabel("更多操作")
                }
                .padding(.horizontal, 3)
                .uusayGlassCapsule(interactive: true)
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 6)
        }
    }

    // MARK: - Calm Empty Draft State

    private var emptyWelcomeView: some View {
        VStack(spacing: 16) {
            Spacer()
            UUSAYPrismMark(size: 56, accent: store.prefs.accentTheme.color)
            Text("今天想做点什么？")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
            if store.isOffline {
                Label("当前处于离线状态", systemImage: "wifi.slash")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if let pending = Optional(store.pendingOutboxCount), pending > 0 {
                Button {
                    store.push(.outbox)
                } label: {
                    Label("有 \(pending) 项操作等待确认", systemImage: "exclamationmark.shield")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.orange.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.bottom, 48)
    }
}
