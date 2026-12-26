import SwiftUI

public struct TerminalView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    public var isWorkspaceRoot: Bool

    @State private var keyboard = KeyboardObserver()
    @State private var bottomBarHeight: CGFloat = 104
    @State private var commandText = ""
    @State private var isRunning = false
    @FocusState private var isCommandFocused: Bool

    private let quickCommands = ["ls -la", "df -h", "free -h", "systemctl status uusay-* --no-pager", "uptime"]

    public init(isWorkspaceRoot: Bool = false) {
        self.isWorkspaceRoot = isWorkspaceRoot
    }

    public var body: some View {
        let bottomMargin = max(0, keyboard.height) + bottomBarHeight + 18

        ZStack(alignment: .top) {
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if store.terminalEntries.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "apple.terminal")
                                    .font(.system(size: 36, weight: .light))
                                    .foregroundStyle(.secondary)
                                Text("主机操控台已就绪")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Text("当前目录：\(store.terminalCwd)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 96)
                        } else {
                            ForEach(store.terminalEntries) { entry in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 6) {
                                        Text(entry.cwd)
                                            .font(.system(size: 12, design: .monospaced))
                                            .foregroundStyle(store.prefs.accentTheme.color)
                                        Text("$")
                                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                        Text(entry.command)
                                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(.primary)
                                            .textSelection(.enabled)
                                        Spacer()
                                        Text("\(entry.durationMs)ms")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(entry.exitOk ? Color.secondary : Color.red)
                                    }
                                    if !entry.output.isEmpty {
                                        Text(entry.output)
                                            .font(.system(size: 12.5 * store.prefs.textScale, design: .monospaced))
                                            .foregroundStyle(entry.exitOk ? Color.primary.opacity(0.88) : Color.red)
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    Rectangle()
                                        .fill(UUSAYTheme.hairline(scheme))
                                        .frame(height: 0.6)
                                }
                                .id(entry.id)
                            }
                        }
                        Color.clear.frame(height: 12).id("term-bottom")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollEdgeEffectStyle(.soft, for: .top)
                .contentMargins(.top, 60, for: .scrollContent)
                .contentMargins(.bottom, bottomMargin, for: .scrollContent)
                .ignoresSafeArea(.all)
                .onChange(of: store.terminalEntries.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo("term-bottom", anchor: .bottom)
                    }
                }

                VStack {
                    Spacer(minLength: 0)
                    terminalBottomBar
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                            if h > 36 && abs(h - bottomBarHeight) > 1 { bottomBarHeight = h }
                        }
                }
                .background(alignment: .bottom) {
                    ProgressiveEdgeBlur(edge: .bottom, height: 124)
                        .ignoresSafeArea(edges: .bottom)
                        .opacity(keyboard.isVisible ? 0 : 1)
                        .animation(.easeOut(duration: 0.22), value: keyboard.isVisible)
                        .allowsHitTesting(false)
                }
            }

            ProgressiveEdgeBlur(edge: .top, height: 112)
                .ignoresSafeArea(edges: .top)

            UUSAYUnifiedHeaderBar(title: "操控台", leadingMode: isWorkspaceRoot ? .sidebar : .back) {
                HStack(spacing: 2) {
                    Button {
                        store.terminalScriptMode.toggle()
                    } label: {
                        Image(systemName: store.terminalScriptMode ? "text.alignleft" : "chevron.right.square")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 38, height: 38)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(store.terminalScriptMode ? "切回单行命令" : "切换到脚本模式")

                    Menu {
                        if !store.terminalHistory.isEmpty {
                            Section("最近命令") {
                                ForEach(store.terminalHistory.prefix(12), id: \.self) { h in
                                    Button(h) { commandText = h }
                                }
                            }
                        }
                        Button(role: .destructive) {
                            store.terminalEntries.removeAll()
                        } label: {
                            Label("清屏", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 38, height: 38)
                    }
                    .accessibilityLabel("操控台菜单")
                }
                .padding(.horizontal, 3)
                .uusayGlassCapsule(interactive: true)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var terminalBottomBar: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quickCommands, id: \.self) { cmd in
                        Button {
                            commandText = cmd
                            Task { await runCommand() }
                        } label: {
                            Text(cmd)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                        }
                        .buttonStyle(.plain)
                        .uusayGlassCapsule(interactive: true)
                    }
                }
                .padding(.horizontal, 14)
            }

            HStack(spacing: 8) {
                Text(store.terminalScriptMode ? "SH" : "$")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(store.prefs.accentTheme.color)
                    .padding(.leading, 8)

                TextField(
                    store.terminalScriptMode ? "输入多行脚本..." : "输入命令（如 ls -la）",
                    text: $commandText,
                    axis: store.terminalScriptMode ? .vertical : .horizontal
                )
                .lineLimit(store.terminalScriptMode ? 1...5 : 1...1)
                .font(.system(size: 14, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isCommandFocused)
                .submitLabel(.send)
                .onSubmit {
                    if !store.terminalScriptMode {
                        Task { await runCommand() }
                    }
                }

                Button {
                    Task { await runCommand() }
                } label: {
                    Group {
                        if isRunning {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(store.prefs.accentTheme.color))
                }
                .buttonStyle(.plain)
                .disabled(isRunning || commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .frame(minWidth: 40, minHeight: 40)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .fill(scheme == .dark ? Color(white: 0.08).opacity(0.28) : Color.white.opacity(0.22))
            )
            .uusayGlassRect(cornerRadius: 25, interactive: false)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
    }

    private func runCommand() async {
        guard let api = store.api else { return }
        let cmd = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty, !isRunning else { return }

        commandText = ""
        isRunning = true
        if store.terminalHistory.first != cmd {
            store.terminalHistory.insert(cmd, at: 0)
            if store.terminalHistory.count > 40 { store.terminalHistory.removeLast() }
        }
        HapticsEngine.button(store.prefs, style: .light)
        defer { isRunning = false }

        do {
            let resp = try await api.execTerminal(command: cmd, cwd: store.terminalCwd)
            store.terminalEntries.append(TerminalEntry(
                command: cmd,
                cwd: store.terminalCwd,
                output: resp.output,
                exitOk: resp.exitOk,
                durationMs: resp.durationMs
            ))
            store.terminalCwd = resp.cwd
        } catch {
            store.terminalEntries.append(TerminalEntry(
                command: cmd,
                cwd: store.terminalCwd,
                output: error.localizedDescription,
                exitOk: false,
                durationMs: 0
            ))
        }
    }
}
