import SwiftUI

public struct TerminalView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    public var isWorkspaceRoot: Bool

    @State private var commandText = ""
    @State private var isRunning = false
    @FocusState private var isCommandFocused: Bool

    private let quickCommands = ["ls -la", "df -h", "free -h", "systemctl status uusay-* --no-pager", "uptime"]

    public init(isWorkspaceRoot: Bool = false) {
        self.isWorkspaceRoot = isWorkspaceRoot
    }

    public var body: some View {
        ZStack(alignment: .top) {

            // Native safe-area insets: header on top, command bar pinned above keyboard/home indicator.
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
                            .padding(.top, 40)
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
                                        if entry.isRunning {
                                            TimelineView(.periodic(from: entry.startedAt, by: 0.1)) { context in
                                                HStack(spacing: 5) {
                                                    BreathingDotsView(color: store.prefs.accentTheme.color)
                                                    Text("运行中 \(Self.elapsedLabel(context.date.timeIntervalSince(entry.startedAt)))")
                                                        .font(.caption2.monospaced())
                                                        .foregroundStyle(store.prefs.accentTheme.color)
                                                        .monospacedDigit()
                                                }
                                            }
                                        } else {
                                            Text("\(entry.durationMs)ms")
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(entry.exitOk == false ? Color.red : Color.secondary)
                                        }
                                    }
                                    if !entry.output.isEmpty {
                                        Text(entry.output)
                                            .font(.system(size: 12.5 * store.prefs.textScale, design: .monospaced))
                                            .foregroundStyle(entry.exitOk == false ? Color.red : Color.primary.opacity(0.88))
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .transition(.opacity)
                                    } else if entry.isRunning {
                                        HStack(spacing: 6) {
                                            ProgressView().controlSize(.mini)
                                            Text("正在执行…")
                                                .font(.caption.monospaced())
                                                .foregroundStyle(.secondary)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .transition(.opacity)
                                    }
                                    Rectangle()
                                        .fill(UUSAYTheme.hairline(scheme))
                                        .frame(height: 0.6)
                                }
                                .id(entry.id)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                            }
                        }
                        Color.clear.frame(height: 12).id("term-bottom")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollEdgeEffectStyle(.soft, for: .all)
                .safeAreaBar(edge: .top) {
                    terminalHeader
                }
                .safeAreaBar(edge: .bottom) {
                    terminalBottomBar
                }
                .onChange(of: store.terminalEntries.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo("term-bottom", anchor: .bottom)
                    }
                }
                .onChange(of: store.terminalEntries.last?.output.count ?? 0) { _, _ in
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo("term-bottom", anchor: .bottom)
                    }
                }
                .onChange(of: isCommandFocused) { _, focused in
                    if focused {
                        withAnimation(.easeOut(duration: 0.22)) {
                            proxy.scrollTo("term-bottom", anchor: .bottom)
                        }
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var terminalHeader: some View {
        UUSAYUnifiedHeaderBar(title: "操控台", leadingMode: isWorkspaceRoot ? .sidebar : .back) {
            HStack(spacing: 2) {
                Button {
                    store.terminalScriptMode.toggle()
                } label: {
                    Image(systemName: store.terminalScriptMode ? "text.alignleft" : "chevron.right.square")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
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
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("操控台菜单")
            }
            .padding(.horizontal, 3)
            .uusayGlassCapsule(interactive: true)
        }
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
                                .padding(.vertical, 9)
                                .contentShape(Capsule())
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
                .accessibilityIdentifier("terminal.input")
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
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityLabel("运行命令")
                .accessibilityIdentifier("terminal.send")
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
        let cmd = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty, !isRunning else { return }
        #if DEBUG
        let demoStream = ProcessInfo.processInfo.arguments.contains("-uitest-terminal-stream")
        #else
        let demoStream = false
        #endif
        guard let api = store.api else {
            #if DEBUG
            if demoStream { await runDemoStream(cmd) }
            #endif
            return
        }

        commandText = ""
        isRunning = true
        if store.terminalHistory.first != cmd {
            store.terminalHistory.insert(cmd, at: 0)
            if store.terminalHistory.count > 40 { store.terminalHistory.removeLast() }
        }
        HapticsEngine.button(store.prefs, style: .light)
        defer { isRunning = false }

        let entry = TerminalEntry(
            command: cmd,
            cwd: store.terminalCwd,
            output: "",
            exitOk: nil,
            durationMs: 0,
            startedAt: Date(),
            isRunning: true
        )
        let entryId = entry.id
        store.terminalEntries.append(entry)

        func mutate(_ transform: (inout TerminalEntry) -> Void) {
            guard let idx = store.terminalEntries.firstIndex(where: { $0.id == entryId }) else { return }
            transform(&store.terminalEntries[idx])
        }
        func elapsedMs() -> UInt64 {
            UInt64(max(0, Date().timeIntervalSince(entry.startedAt)) * 1000)
        }

        var accumulated = ""
        var finalCwd = store.terminalCwd
        var finalExitOk: Bool?
        var finalDuration: UInt64?

        do {
            let events = await api.streamTerminal(command: cmd, cwd: store.terminalCwd)
            for try await event in events {
                switch event {
                case .delta(let text):
                    guard !text.isEmpty else { continue }
                    accumulated += text
                    mutate { $0.output = accumulated }
                case .finished(let output, let cwd, let exitOk, let durationMs):
                    if let output { accumulated = output }
                    if let cwd, !cwd.isEmpty { finalCwd = cwd }
                    if let exitOk { finalExitOk = exitOk }
                    if let durationMs { finalDuration = durationMs }
                    mutate { $0.output = accumulated }
                }
            }
            mutate {
                $0.output = accumulated
                $0.cwd = finalCwd
                $0.exitOk = finalExitOk ?? true
                $0.durationMs = finalDuration ?? elapsedMs()
                $0.isRunning = false
            }
            store.terminalCwd = finalCwd
        } catch {
            let message = error.localizedDescription
            let combined = accumulated.isEmpty
                ? message
                : accumulated + (accumulated.hasSuffix("\n") ? "" : "\n") + message
            mutate {
                $0.output = combined
                $0.exitOk = false
                $0.durationMs = elapsedMs()
                $0.isRunning = false
            }
        }
    }

    #if DEBUG
    /// Offline UI-test driver for the streaming console path.
    private func runDemoStream(_ cmd: String) async {
        commandText = ""
        isRunning = true
        defer { isRunning = false }
        let entry = TerminalEntry(command: cmd, cwd: store.terminalCwd, output: "", exitOk: nil, startedAt: Date(), isRunning: true)
        let entryId = entry.id
        store.terminalEntries.append(entry)
        let lines = ["demo-line-1\n", "demo-line-2\n", "demo-line-3\n", "demo-line-4\n"]
        var text = ""
        for line in lines {
            try? await Task.sleep(for: .milliseconds(260))
            text += line
            if let idx = store.terminalEntries.firstIndex(where: { $0.id == entryId }) {
                store.terminalEntries[idx].output = text
            }
        }
        try? await Task.sleep(for: .milliseconds(220))
        if let idx = store.terminalEntries.firstIndex(where: { $0.id == entryId }) {
            store.terminalEntries[idx].exitOk = true
            store.terminalEntries[idx].durationMs = UInt64(max(0, Date().timeIntervalSince(entry.startedAt)) * 1000)
            store.terminalEntries[idx].isRunning = false
        }
    }
    #endif

    private static func elapsedLabel(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds)
        if clamped < 60 { return String(format: "%.1fs", clamped) }
        return String(format: "%d:%02d", Int(clamped) / 60, Int(clamped) % 60)
    }
}
