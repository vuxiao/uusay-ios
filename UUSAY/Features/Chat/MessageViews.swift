import AVFoundation
import SwiftUI
import UIKit

@MainActor
public final class MessageSpeechPlayer {
    public static let shared = MessageSpeechPlayer()
    private let synth = AVSpeechSynthesizer()

    public func speak(_ utterance: AVSpeechUtterance) {
        // 正在朗读时点另一条消息：先停掉旧的再读新内容（旧实现只停不读）。
        if synth.isSpeaking {
            synth.stopSpeaking(at: .immediate)
        }
        synth.speak(utterance)
    }

    public func stop() {
        if synth.isSpeaking {
            synth.stopSpeaking(at: .immediate)
        }
    }
}

public struct MessageRowView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    let message: DisplayMessage
    let onToggleWork: () -> Void
    let onEditUserMessage: () -> Void
    let onQuoteText: (String) -> Void
    let onFork: () -> Void
    let onRetry: () -> Void

    public init(
        message: DisplayMessage,
        onToggleWork: @escaping () -> Void,
        onEditUserMessage: @escaping () -> Void,
        onQuoteText: @escaping (String) -> Void,
        onFork: @escaping () -> Void,
        onRetry: @escaping () -> Void
    ) {
        self.message = message
        self.onToggleWork = onToggleWork
        self.onEditUserMessage = onEditUserMessage
        self.onQuoteText = onQuoteText
        self.onFork = onFork
        self.onRetry = onRetry
    }

    public var body: some View {
        if message.role == "user" {
            userRow
        } else if message.role == "system" {
            Text(message.content)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 6)
        } else {
            assistantRow
        }
    }

    private var userRow: some View {
        let baseSize = 16 * store.prefs.textScale
        let attr = MarkdownInlineRenderer.attributedString(
            from: message.content,
            fontSize: baseSize,
            textColor: UIColor.label,
            secondaryColor: UIColor.secondaryLabel,
            codeBackground: UIColor.label.withAlphaComponent(0.08),
            accentColor: UIColor(store.prefs.accentTheme.color),
            lineSpacing: 3
        )

        return VStack(alignment: .trailing, spacing: 6) {
            if !message.attachedThumbnails.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(message.attachedThumbnails.enumerated()), id: \.offset) { _, data in
                            if let uiImg = UIImage(data: data) {
                                Image(uiImage: uiImg)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 96, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(UUSAYTheme.cardStroke(scheme), lineWidth: 0.75)
                                    )
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            if !message.attachedFilenames.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(message.attachedFilenames, id: \.self) { name in
                            Label(name, systemImage: "paperclip")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(UUSAYTheme.subtleFill(scheme)))
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }

            SelectableTextView(
                attributedText: attr,
                tintColor: store.prefs.accentTheme.color,
                hugContent: true,
                onQuote: onQuoteText,
                onEdit: onEditUserMessage
            )
            .padding(.horizontal, 15)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(scheme == .dark ? Color(white: 0.16) : Color(red: 0.945, green: 0.952, blue: 0.968))
            )
            .contextMenu {
                Button {
                    onEditUserMessage()
                } label: {
                    Label("修改并重新生成", systemImage: "pencil")
                }
                Button {
                    UIPasteboard.general.string = message.content
                    HapticsEngine.button(store.prefs, style: .light)
                    store.showToast("已复制")
                } label: {
                    Label("拷贝", systemImage: "doc.on.doc")
                }
                Button {
                    onQuoteText(message.content)
                } label: {
                    Label("引用追问", systemImage: "text.quote")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 48)
    }

    private var assistantRow: some View {
        let liveTail = store.chat.activeState.liveTail
        let isLiveTail = message.isStreaming && liveTail.messageId == message.id

        return VStack(alignment: .leading, spacing: 10) {
            // A streaming assistant bubble must always have a visible anchor,
            // even when the user hides thinking/tool details, otherwise the
            // placeholder is zero-height and the chat looks empty.
            let hasWork = !message.workSteps.isEmpty || !message.subagents.isEmpty || message.isStreaming
            if hasWork && (store.chat.showToolCalls || store.chat.showThinking || message.isStreaming) {
                if isLiveTail {
                    LiveWorkDisclosureBar(
                        liveTail: liveTail,
                        message: message,
                        onToggleWork: onToggleWork
                    )
                } else {
                    workDisclosureBar
                }
            }

            if !message.subagents.isEmpty && (message.isWorkExpanded || message.subagents.contains(where: { !$0.done })) {
                ForEach(message.subagents) { sa in
                    SubagentCardView(subagent: sa)
                }
            }

            ForEach(message.outboxItems) { item in
                InlineApprovalCardView(item: item)
            }

            if isLiveTail {
                LiveStreamingBodyView(
                    liveTail: liveTail,
                    chatStyle: store.prefs.chatStyle,
                    textScale: store.prefs.textScale,
                    onQuote: onQuoteText
                )
            } else if !message.content.isEmpty {
                let rendered = Group {
                    if message.isStreaming {
                        Text(message.content)
                            .font(.system(size: 16 * store.prefs.textScale))
                            .foregroundStyle(.primary)
                            .lineSpacing(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(message.blocks) { block in
                                MarkdownBlockView(block: block, onQuote: onQuoteText)
                            }
                        }
                    }
                }

                if store.prefs.chatStyle == .bubbles {
                    rendered
                        .padding(.horizontal, 15)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(UUSAYTheme.cardBackground(scheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(UUSAYTheme.cardStroke(scheme), lineWidth: 0.75)
                        )
                } else {
                    rendered
                }
            }

            if !message.mentionedFiles.isEmpty && !message.isStreaming {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(message.mentionedFiles, id: \.self) { path in
                            Button {
                                store.push(.editor(path: path))
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "doc.text")
                                        .font(.caption)
                                    Text((path as NSString).lastPathComponent)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 11)
                                .frame(minHeight: 36)
                                .background(Capsule().fill(UUSAYTheme.subtleFill(scheme)))
                                .overlay(Capsule().strokeBorder(UUSAYTheme.hairline(scheme), lineWidth: 0.75))
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }

            if !message.isStreaming && !message.content.isEmpty {
                footerActions
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var workDisclosureBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggleWork) {
                HStack(spacing: 8) {
                    if message.isStreaming {
                        BreathingDotsView(color: store.prefs.accentTheme.color)
                    } else {
                        Image(systemName: "checkmark.circle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }

                    Text(workSummaryText)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(message.isStreaming ? .primary : .secondary)
                        .lineLimit(1)

                    Image(systemName: message.isWorkExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if message.isWorkExpanded && !message.workSteps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(message.workSteps) { step in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                if step.ok == nil {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: step.outboxHold ? "clock" : (step.ok == true ? "checkmark.circle.fill" : "xmark.circle.fill"))
                                        .font(.caption)
                                        .foregroundStyle(step.outboxHold ? .orange : (step.ok == true ? .green : .red))
                                }
                                Text(ChatViewModel.friendlyToolName(step.tool))
                                    .font(.caption.weight(.semibold))
                                if let dur = step.durationMs {
                                    Text("\(dur)ms")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer()
                            }
                            if !step.argsPreview.isEmpty {
                                Text(step.argsPreview)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                            }
                            if !step.outputPreview.isEmpty {
                                Text(step.outputPreview)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(5)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(UUSAYTheme.subtleFill(scheme))
                        )
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var workSummaryText: String {
        if message.isStreaming {
            let hint = message.statusHint.isEmpty ? "正在思考..." : message.statusHint
            return message.elapsedSeconds > 0 ? "\(hint) · \(message.elapsedSeconds)s" : hint
        }
        let stepCount = message.workSteps.count
        let sec = message.elapsedSeconds
        if stepCount > 0 && sec > 0 {
            return "已执行 \(stepCount) 步 · \(sec) 秒"
        } else if stepCount > 0 {
            return "已执行 \(stepCount) 步"
        } else {
            return "已思考完成"
        }
    }

    private var footerActions: some View {
        HStack(spacing: 2) {
            Button {
                UIPasteboard.general.string = message.content
                HapticsEngine.button(store.prefs, style: .light)
                store.showToast("已复制")
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 40, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("复制回复")

            ShareLink(item: message.content) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 40, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("分享回复")

            Button {
                let utt = AVSpeechUtterance(string: message.content)
                utt.voice = AVSpeechSynthesisVoice(language: "zh-CN")
                MessageSpeechPlayer.shared.speak(utt)
            } label: {
                Image(systemName: "speaker.wave.2")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 40, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("朗读")

            Menu {
                Button(action: onFork) {
                    Label("创建新的分支对话", systemImage: "arrow.triangle.branch")
                }
                if !message.workSteps.isEmpty {
                    Button(action: onToggleWork) {
                        Label(message.isWorkExpanded ? "收起执行步骤" : "查看执行步骤", systemImage: "list.bullet.rectangle")
                    }
                }
                Button(action: onRetry) {
                    Label("重试这一轮", systemImage: "arrow.clockwise")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 40, height: 36)
                    .contentShape(Rectangle())
            }
        }
        .padding(.top, 0)
        .padding(.leading, -8)
    }
}

// MARK: - Subagent Card

private struct SubagentCardView: View {
    @Environment(\.colorScheme) private var scheme
    let subagent: SubagentCardModel
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    if !subagent.done {
                        BreathingDotsView(color: .primary)
                    } else {
                        Image(systemName: subagent.ok ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.xmark")
                            .foregroundStyle(subagent.ok ? .green : .red)
                    }
                    Text("\(subagent.roleZh) · \(subagent.title)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                ForEach(Array(subagent.steps.enumerated()), id: \.offset) { _, s in
                    Text(s)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                if !subagent.summary.isEmpty || !subagent.deltaText.isEmpty {
                    Text(subagent.summary.isEmpty ? subagent.deltaText : subagent.summary)
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(UUSAYTheme.subtleFill(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(UUSAYTheme.cardStroke(scheme), lineWidth: 0.75)
        )
    }
}

// MARK: - Isolated Live Streaming Views (zero [DisplayMessage] invalidation per token)

private struct LiveWorkDisclosureBar: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    let liveTail: LiveTailState
    let message: DisplayMessage
    let onToggleWork: () -> Void

    var body: some View {
        let awaiting = liveTail.isAwaitingApproval
        let hint = liveTail.statusHint.isEmpty ? "正在思考..." : liveTail.statusHint
        let summary = liveTail.elapsedSeconds > 0 ? "\(hint) · \(liveTail.elapsedSeconds)s" : hint

        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggleWork) {
                HStack(spacing: 8) {
                    if awaiting {
                        Image(systemName: "pause.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                    } else {
                        BreathingDotsView(color: store.prefs.accentTheme.color)
                    }

                    Text(summary)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(awaiting ? Color.orange : Color.primary)
                        .lineLimit(1)

                    Image(systemName: message.isWorkExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if message.isWorkExpanded && !message.workSteps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(message.workSteps) { step in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                if step.ok == nil {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: step.outboxHold ? "pause.circle.fill" : (step.ok == true ? "checkmark.circle.fill" : "xmark.circle.fill"))
                                        .font(.caption)
                                        .foregroundStyle(step.outboxHold ? .orange : (step.ok == true ? .green : .red))
                                }
                                Text(ChatViewModel.friendlyToolName(step.tool))
                                    .font(.caption.weight(.semibold))
                                if let dur = step.durationMs {
                                    Text("\(dur)ms")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer()
                            }
                            if !step.argsPreview.isEmpty {
                                Text(step.argsPreview)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                            }
                            if !step.outputPreview.isEmpty {
                                Text(step.outputPreview)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(5)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(UUSAYTheme.subtleFill(scheme))
                        )
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

private struct LiveStreamingBodyView: View {
    @Environment(\.colorScheme) private var scheme
    let liveTail: LiveTailState
    let chatStyle: ChatDisplayStyle
    let textScale: Double
    let onQuote: (String) -> Void

    var body: some View {
        let hasFrozen = !liveTail.frozenBlocks.isEmpty
        let hasTail = !liveTail.activeTailText.isEmpty
        if hasFrozen || hasTail {
            let content = VStack(alignment: .leading, spacing: 10) {
                if hasFrozen {
                    ForEach(liveTail.frozenBlocks) { block in
                        MarkdownBlockView(block: block, onQuote: onQuote)
                    }
                }
                if hasTail {
                    let tail = liveTail.activeTailText
                    let attr = (try? AttributedString(
                        markdown: tail,
                        options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                    )) ?? AttributedString(tail)
                    Text(attr)
                        .font(.system(size: 16 * textScale))
                        .foregroundStyle(.primary)
                        .lineSpacing(4.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentTransition(.identity)
                        .textSelection(.enabled)
                }
            }
            if chatStyle == .bubbles {
                content
                    .padding(.horizontal, 15)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(UUSAYTheme.cardBackground(scheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(UUSAYTheme.cardStroke(scheme), lineWidth: 0.75)
                    )
            } else {
                content
            }
        }
    }
}

// MARK: - Inline 3-Option Approval Card

public struct InlineApprovalCardView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @State private var isSubmitting = false
    let item: OutboxItemDTO

    public init(item: OutboxItemDTO) {
        self.item = item
    }

    private var statusIcon: (String, Color) {
        if item.isPending { return ("pause.circle.fill", .orange) }
        switch item.status {
        case "committed", "rolled_back": return ("checkmark.shield.fill", .green)
        case "rejected", "failed", "rollback_failed": return ("xmark.shield.fill", .red)
        default: return ("checkmark.shield", .secondary)
        }
    }

    public var body: some View {
        let icon = statusIcon
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon.0)
                    .foregroundStyle(icon.1)
                Text(item.isPending ? "已暂停 · 等待确认" : item.statusLabel)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(item.isPending ? Color.orange : Color.primary)
                if isSubmitting {
                    ProgressView()
                        .controlSize(.mini)
                }
                Spacer()
                Text(item.effectLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(item.isReversible ? Color.primary : Color.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(UUSAYTheme.subtleFill(scheme)))
            }

            Text(item.reason.isEmpty ? ChatViewModel.friendlyToolName(item.tool) : item.reason)
                .font(.footnote)
                .foregroundStyle(.primary)

            if let detail = item.classificationReason, !detail.isEmpty {
                Text("内核判定：\(detail)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if !item.isPending, !item.resultSummary.isEmpty {
                Text(item.resultSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
            }

            if !item.diffPreview.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(item.diffPreview)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(8)
                }
                .scrollIndicators(.hidden)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(UUSAYTheme.subtleFill(scheme))
                )
            }

            if item.isPending {
                HStack(spacing: 8) {
                    Button {
                        guard !isSubmitting else { return }
                        isSubmitting = true
                        Task { @MainActor in
                            defer { isSubmitting = false }
                            await store.chat.approveOutbox(item, allowSession: false, store: store)
                        }
                    } label: {
                        Text("允许一次")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 44)
                            .background(Capsule().fill(store.prefs.accentTheme.color))
                            .foregroundStyle(.white)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSubmitting)

                    Button {
                        guard !isSubmitting else { return }
                        isSubmitting = true
                        Task { @MainActor in
                            defer { isSubmitting = false }
                            await store.chat.approveOutbox(item, allowSession: true, store: store)
                        }
                    } label: {
                        Text("本对话始终")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 44)
                            .background(Capsule().fill(UUSAYTheme.subtleFill(scheme)))
                            .foregroundStyle(.primary)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSubmitting)

                    Button {
                        guard !isSubmitting else { return }
                        isSubmitting = true
                        Task { @MainActor in
                            defer { isSubmitting = false }
                            await store.chat.rejectOutbox(item, store: store)
                        }
                    } label: {
                        Text("拒绝")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(Capsule().fill(Color.red.opacity(0.12)))
                            .foregroundStyle(.red)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSubmitting)
                }
                .opacity(isSubmitting ? 0.6 : 1.0)

                if item.reason.contains("untrusted"), store.chat.sessionId != nil {
                    Button {
                        guard !isSubmitting else { return }
                        isSubmitting = true
                        Task { @MainActor in
                            defer { isSubmitting = false }
                            await store.chat.endorseCurrentSession(store: store)
                        }
                    } label: {
                        Label("信任当前对话（解除低信任锁定）", systemImage: "checkmark.seal")
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 38)
                            .background(Capsule().fill(UUSAYTheme.subtleFill(scheme)))
                            .foregroundStyle(store.prefs.accentTheme.color)
                    }
                    .buttonStyle(.plain)
                    .disabled(isSubmitting)
                    .opacity(isSubmitting ? 0.6 : 1.0)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(UUSAYTheme.cardBackground(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(item.isPending ? Color.orange.opacity(0.45) : UUSAYTheme.cardStroke(scheme), lineWidth: 1)
        )
    }
}

// MARK: - Markdown Block Views (CJK-safe + Native Blue Selection)

private struct MarkdownBlockView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    let block: MarkdownBlock
    let onQuote: (String) -> Void

    var body: some View {
        let baseSize = 16 * store.prefs.textScale
        let codeBg = scheme == .dark ? UIColor.white.withAlphaComponent(0.12) : UIColor.black.withAlphaComponent(0.06)
        let accentUI = UIColor(store.prefs.accentTheme.color)

        switch block {
        case .heading(_, let level, let text):
            let size = level == 1 ? baseSize + 5 : (level == 2 ? baseSize + 3 : baseSize + 1)
            let attr = MarkdownInlineRenderer.attributedString(
                from: text,
                fontSize: size,
                textColor: UIColor.label,
                secondaryColor: UIColor.secondaryLabel,
                codeBackground: codeBg,
                accentColor: accentUI,
                baseWeight: .semibold,
                lineSpacing: 2.5
            )
            SelectableTextView(attributedText: attr, tintColor: store.prefs.accentTheme.color, onQuote: onQuote)
                .padding(.top, 4)

        case .paragraph(_, let text):
            let attr = MarkdownInlineRenderer.attributedString(
                from: text,
                fontSize: baseSize,
                textColor: UIColor.label,
                secondaryColor: UIColor.secondaryLabel,
                codeBackground: codeBg,
                accentColor: accentUI,
                lineSpacing: 4.5
            )
            SelectableTextView(attributedText: attr, tintColor: store.prefs.accentTheme.color, onQuote: onQuote)

        case .listItem(_, let marker, let text):
            let attr = MarkdownInlineRenderer.attributedString(
                from: text,
                fontSize: baseSize,
                textColor: UIColor.label,
                secondaryColor: UIColor.secondaryLabel,
                codeBackground: codeBg,
                accentColor: accentUI,
                lineSpacing: 3.5
            )
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker)
                    .font(.system(size: baseSize, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: marker == "•" ? 10 : 18, alignment: .leading)
                SelectableTextView(attributedText: attr, tintColor: store.prefs.accentTheme.color, onQuote: onQuote)
            }

        case .blockquote(_, let text):
            let attr = MarkdownInlineRenderer.attributedString(
                from: text,
                fontSize: baseSize - 0.5,
                textColor: UIColor.secondaryLabel,
                secondaryColor: UIColor.tertiaryLabel,
                codeBackground: codeBg,
                accentColor: accentUI,
                lineSpacing: 3.5
            )
            HStack(spacing: 10) {
                Capsule()
                    .fill(store.prefs.accentTheme.color.opacity(0.55))
                    .frame(width: 3)
                SelectableTextView(attributedText: attr, tintColor: store.prefs.accentTheme.color, onQuote: onQuote)
            }
            .padding(.vertical, 2)

        case .codeBlock(_, let lang, let code):
            AdaptiveCodeBlockView(language: lang, code: code)

        case .table(_, let headers, let rows):
            MarkdownTableView(headers: headers, rows: rows)

        case .divider:
            Divider().padding(.vertical, 4)
        }
    }
}

public struct AdaptiveCodeBlockView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    let language: String
    let code: String

    public init(language: String, code: String) {
        self.language = language
        self.code = code
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(language.isEmpty ? "代码" : language)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    HapticsEngine.button(store.prefs, style: .light)
                    store.showToast("已复制代码")
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(scheme == .dark ? Color(white: 0.14) : Color(red: 0.94, green: 0.945, blue: 0.96))

            let textView = Text(code)
                .font(.system(size: 13 * store.prefs.textScale, design: .monospaced))
                .foregroundStyle(scheme == .dark ? Color(white: 0.92) : Color(white: 0.12))
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)

            if store.prefs.codeWrapLines {
                textView
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    textView
                }
                .scrollIndicators(.hidden)
            }
        }
        .background(scheme == .dark ? Color(white: 0.08) : Color(red: 0.97, green: 0.975, blue: 0.985))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(UUSAYTheme.cardStroke(scheme), lineWidth: 0.75)
        )
    }
}

private struct MarkdownTableView: View {
    let headers: [String]
    let rows: [[String]]

    /// 以表头和所有行里最长的列数为准补齐：旧实现只按 headers.count 遍历列，
    /// 行里多出来的单元格会被静默丢弃。
    private var columnCount: Int {
        max(headers.count, rows.map(\.count).max() ?? 0)
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 16) {
                    ForEach(0..<columnCount, id: \.self) { cIdx in
                        Text(cIdx < headers.count ? headers[cIdx] : "")
                            .font(.subheadline.weight(.semibold))
                            .frame(minWidth: 88, alignment: .leading)
                    }
                }
                .padding(.vertical, 8)
                Divider()
                ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                    HStack(spacing: 16) {
                        ForEach(0..<columnCount, id: \.self) { cIdx in
                            Text(cIdx < row.count ? row[cIdx] : "")
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .frame(minWidth: 88, alignment: .leading)
                        }
                    }
                    .padding(.vertical, 8)
                    if rIdx < rows.count - 1 {
                        Divider().opacity(0.6)
                    }
                }
            }
            .padding(.horizontal, 4)
        }
        .scrollIndicators(.hidden)
        // A table is a layout block, not a second scroll container in the message
        // viewport; clip its bounds so no scroll chrome can leak outside it.
        .clipped()
    }
}


extension MessageRowView: Equatable {
    /// Rows only depend on the message value for parent-driven diffs; closures
    /// perform the same action for the same message id. Environment prefs
    /// (theme, text scale, chat style) are observed inside the row and still
    /// invalidate it independently.
    public nonisolated static func == (lhs: MessageRowView, rhs: MessageRowView) -> Bool {
        lhs.message == rhs.message
    }
}
