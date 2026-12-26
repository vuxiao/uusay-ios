import SwiftUI

/// Translucent Liquid Glass floating panel that expands straight DOWNWARD from the top-left UUSAY avatar/model button.
public struct SessionSettingsPopover: View {
    @Environment(AppStore.self) private var store
    @Binding var isPresented: Bool

    @State private var showModelList = false

    public init(isPresented: Binding<Bool>) {
        self._isPresented = isPresented
    }

    public var body: some View {
        @Bindable var chat = store.chat

        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 10) {
                UUSAYPrismMark(size: 32, accent: store.prefs.accentTheme.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(chat.sessionTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("\(store.activeNode?.name ?? "uusay-001") · \(chat.totalMessageCount) 条消息")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        isPresented = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }

            Divider().opacity(0.5)

            // Quick Model Switch
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        showModelList.toggle()
                    }
                } label: {
                    HStack {
                        Label("当前模型", systemImage: "cpu")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(store.activeModelDisplayName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Image(systemName: showModelList ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showModelList {
                    let opts = store.availableModelOptions
                    if opts.isEmpty {
                        Button {
                            isPresented = false
                            store.push(.providers)
                        } label: {
                            Text("暂未配置可用模型，点此添加接口")
                                .font(.caption)
                                .foregroundStyle(store.prefs.accentTheme.color)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    } else {
                        ScrollView {
                            VStack(spacing: 2) {
                                ForEach(opts) { opt in
                                    Button {
                                        Task { await store.selectModel(opt) }
                                        withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                                            showModelList = false
                                        }
                                    } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(opt.model)
                                                    .font(.subheadline)
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Text(opt.providerName)
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            if opt.providerId == store.activeProviderId && opt.model == store.activeModelDisplayName {
                                                Image(systemName: "checkmark")
                                                    .font(.caption.weight(.bold))
                                                    .foregroundStyle(store.prefs.accentTheme.color)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(opt.model == store.activeModelDisplayName ? Color.primary.opacity(0.06) : Color.clear)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .frame(maxHeight: 170)
                    }
                }

                // Workspace shortcut
                Button {
                    isPresented = false
                    store.push(.files(initialPath: chat.workspaceDir))
                } label: {
                    HStack {
                        Label("关注目录", systemImage: "folder")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(chat.workspaceDir)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Divider().opacity(0.5)

            // Per-chat live display toggles
            VStack(alignment: .leading, spacing: 6) {
                Text("本对话显示")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 2)

                Toggle(isOn: $chat.showToolCalls) {
                    Label("工具调用", systemImage: "wrench.and.screwdriver")
                        .font(.subheadline)
                }
                Toggle(isOn: $chat.showThinking) {
                    Label("思考过程", systemImage: "sparkles")
                        .font(.subheadline)
                }
                Toggle(isOn: $chat.foldFinishedTurns) {
                    Label("完成后自动折叠", systemImage: "arrow.down.right.and.arrow.up.left")
                        .font(.subheadline)
                }
                Toggle(isOn: $chat.showMemoryUpdates) {
                    Label("记忆更新提示", systemImage: "brain")
                        .font(.subheadline)
                }
            }
            .tint(store.prefs.accentTheme.color)

            if !chat.sessionGrants.isEmpty {
                Divider().opacity(0.5)
                HStack {
                    Label("临时授权 \(chat.sessionGrants.count) 项", systemImage: "checkmark.shield")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("清空") {
                        Task { await chat.clearGrants(store: store) }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                }
            }

            Divider().opacity(0.5)

            Button {
                isPresented = false
                store.push(.agentProfile)
            } label: {
                HStack {
                    Label("助手档案与接口管理", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .frame(maxWidth: 332)
        .uusayGlassRect(cornerRadius: 28, interactive: false)
        .shadow(color: .black.opacity(0.14), radius: 26, y: 12)
    }
}
