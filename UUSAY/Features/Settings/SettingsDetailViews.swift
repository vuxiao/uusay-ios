import SwiftUI

// MARK: - Appearance

public struct AppearanceSettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    public init() {}

    public var body: some View {
        @Bindable var prefs = store.prefs

        UUSAYUnifiedPage(title: "外观", leadingMode: .back) {
            HStack(spacing: UUSAYSpacing.sm) {
                ForEach(AppearanceMode.allCases) { mode in
                    let selected = prefs.appearanceMode == mode
                    Button {
                        HapticsEngine.button(prefs, style: .soft)
                        prefs.appearanceMode = mode
                    } label: {
                        VStack(spacing: UUSAYSpacing.sm) {
                            Image(systemName: mode.symbolName)
                                .font(.system(size: 20, weight: .medium))
                            Text(mode.title)
                                .font(.footnote.weight(.medium))
                        }
                        .foregroundStyle(selected ? .primary : .secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 88)
                        .background(
                            RoundedRectangle(cornerRadius: UUSAYRadius.lg, style: .continuous)
                                .fill(selected ? UUSAYTheme.cardBackground(scheme) : UUSAYTheme.subtleFill(scheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: UUSAYRadius.lg, style: .continuous)
                                .strokeBorder(selected ? Color.primary : UUSAYTheme.cardStroke(scheme), lineWidth: selected ? 1.5 : 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            UUSAYCardGroup {
                HStack {
                    Text("强调色")
                        .font(.body)
                    Spacer()
                    Picker("强调色", selection: $prefs.accentTheme) {
                        ForEach(AccentTheme.allCases) { theme in
                            Text(theme.title).tag(theme)
                        }
                    }
                    .labelsHidden()
                    .tint(.secondary)
                }
                .padding(.horizontal, UUSAYSpacing.md)
                .frame(minHeight: UUSAYSpacing.hud)

                UUSAYCardDivider()

                Toggle(isOn: $prefs.codeWrapLines) {
                    Text("默认换行显示代码块中的长行")
                        .font(.body)
                }
                .tint(prefs.accentTheme.color)
                .padding(.horizontal, UUSAYSpacing.md)
                .padding(.vertical, UUSAYSpacing.sm)
            }

            UUSAYCardGroup("文本大小") {
                VStack(alignment: .leading, spacing: UUSAYSpacing.md) {
                    HStack(spacing: 12) {
                        Text("小").font(.footnote).foregroundStyle(UUSAYTheme.secondaryText(scheme))
                        Slider(value: $prefs.textScale, in: 0.85...1.30, step: 0.05)
                            .tint(prefs.accentTheme.color)
                        Text("大").font(.title3).foregroundStyle(UUSAYTheme.secondaryText(scheme))
                    }

                    VStack(alignment: .leading, spacing: UUSAYSpacing.sm) {
                        HStack {
                            Spacer()
                            Text("帮我检查服务器内存。")
                                .font(.system(size: 16 * prefs.textScale))
                                .padding(.horizontal, UUSAYSpacing.sm)
                                .padding(.vertical, UUSAYSpacing.xs)
                                .background(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .fill(UUSAYTheme.subtleFill(scheme))
                                )
                        }
                        Text("核心 5 个服务均运行正常，合计占用 26 MiB，远低于上限。")
                            .font(.system(size: 16 * prefs.textScale))
                            .lineSpacing(3)
                    }
                    .padding(UUSAYSpacing.md)
                    .background(
                        RoundedRectangle(cornerRadius: UUSAYRadius.md, style: .continuous)
                            .fill(UUSAYTheme.subtleFill(scheme).opacity(0.65))
                    )
                }
                .padding(UUSAYSpacing.md)
            }
        }
    }
}

// MARK: - Chat Behavior

public struct ChatBehaviorSettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    public init() {}

    public var body: some View {
        @Bindable var prefs = store.prefs

        UUSAYUnifiedPage(title: "对话", leadingMode: .back) {
            VStack(alignment: .leading, spacing: UUSAYSpacing.xs) {
                UUSAYSectionLabel("对话风格")
                HStack(spacing: UUSAYSpacing.sm) {
                    ForEach(ChatDisplayStyle.allCases) { style in
                        let selected = prefs.chatStyle == style
                        Button {
                            HapticsEngine.button(prefs, style: .soft)
                            prefs.chatStyle = style
                        } label: {
                            VStack(alignment: .leading, spacing: UUSAYSpacing.sm) {
                                VStack(alignment: .leading, spacing: UUSAYSpacing.xs) {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(style == .bubbles ? UUSAYTheme.subtleFill(scheme) : Color.clear)
                                        .frame(width: 96, height: 18)
                                        .overlay(Capsule().fill(Color.primary.opacity(0.45)).frame(width: 78, height: 4))
                                    HStack {
                                        Spacer()
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(UUSAYTheme.subtleFill(scheme))
                                            .frame(width: 68, height: 18)
                                    }
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(style == .bubbles ? UUSAYTheme.subtleFill(scheme) : Color.clear)
                                        .frame(width: 82, height: 18)
                                        .overlay(Capsule().fill(Color.primary.opacity(0.45)).frame(width: 64, height: 4))
                                }
                                .padding(UUSAYSpacing.sm)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: UUSAYRadius.sm, style: .continuous)
                                        .fill(UUSAYTheme.subtleFill(scheme).opacity(0.65))
                                )

                                HStack {
                                    Text(style.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                                }
                            }
                            .padding(UUSAYSpacing.md)
                            .background(
                                RoundedRectangle(cornerRadius: UUSAYRadius.lg, style: .continuous)
                                    .fill(UUSAYTheme.cardBackground(scheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: UUSAYRadius.lg, style: .continuous)
                                    .strokeBorder(selected ? Color.primary : UUSAYTheme.cardStroke(scheme), lineWidth: selected ? 1.5 : 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            UUSAYCardGroup("键盘") {
                Toggle(isOn: $prefs.dismissKeyboardOnSend) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("发送后收起键盘").font(.body)
                        Text("关闭时方便连续发指令不断节奏")
                            .font(.footnote)
                            .foregroundStyle(UUSAYTheme.secondaryText(scheme))
                    }
                }
                .tint(prefs.accentTheme.color)
                .padding(.horizontal, UUSAYSpacing.md)
                .padding(.vertical, UUSAYSpacing.sm)
            }

            UUSAYCardGroup("回复") {
                Toggle(isOn: $prefs.streamReplies) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("流式逐字显示").font(.body)
                        Text("边生成边显示，关闭则整段完成后一次性呈现")
                            .font(.footnote)
                            .foregroundStyle(UUSAYTheme.secondaryText(scheme))
                    }
                }
                .tint(prefs.accentTheme.color)
                .padding(.horizontal, UUSAYSpacing.md)
                .padding(.vertical, UUSAYSpacing.sm)
            }

            UUSAYCardGroup("新对话默认显示") {
                unifiedToggle("工具调用", isOn: $prefs.defaultShowToolCalls)
                UUSAYCardDivider()
                unifiedToggle("思考过程", isOn: $prefs.defaultShowThinking)
                UUSAYCardDivider()
                unifiedToggle("回复完成后自动折叠过程", isOn: $prefs.defaultFoldFinishedTurns)
                UUSAYCardDivider()
                unifiedToggle("记忆更新提示", isOn: $prefs.defaultShowMemoryUpdates)
            }
        }
    }

    private func unifiedToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .font(.body)
            .tint(store.prefs.accentTheme.color)
            .padding(.horizontal, UUSAYSpacing.md)
            .padding(.vertical, 11)
    }
}

// MARK: - Haptics

public struct HapticsSettingsView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        @Bindable var prefs = store.prefs

        UUSAYUnifiedPage(title: "触觉反馈", leadingMode: .back) {
            UUSAYCardGroup {
                Toggle(isOn: $prefs.hapticsEnabled) {
                    Label("触觉反馈", systemImage: "iphone.radiowaves.left.and.right")
                        .font(.body)
                }
                .tint(prefs.accentTheme.color)
                .padding(.horizontal, UUSAYSpacing.md)
                .padding(.vertical, UUSAYSpacing.sm)
            }

            if prefs.hapticsEnabled {
                UUSAYCardGroup("何时触发震动") {
                    Toggle("打开侧边栏", isOn: $prefs.hapticSidebar)
                        .tint(prefs.accentTheme.color)
                        .padding(.horizontal, UUSAYSpacing.md).padding(.vertical, UUSAYSpacing.sm)
                    UUSAYCardDivider()
                    Toggle("按下按钮", isOn: $prefs.hapticButtons)
                        .tint(prefs.accentTheme.color)
                        .padding(.horizontal, UUSAYSpacing.md).padding(.vertical, UUSAYSpacing.sm)
                    UUSAYCardDivider()
                    Toggle("助手完成回复", isOn: $prefs.hapticReplies)
                        .tint(prefs.accentTheme.color)
                        .padding(.horizontal, UUSAYSpacing.md).padding(.vertical, UUSAYSpacing.sm)
                    UUSAYCardDivider()
                    Toggle("语音模式", isOn: $prefs.hapticVoice)
                        .tint(prefs.accentTheme.color)
                        .padding(.horizontal, UUSAYSpacing.md).padding(.vertical, UUSAYSpacing.sm)
                }
            }
        }
    }
}

// MARK: - Voice

public struct VoiceSettingsView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        @Bindable var prefs = store.prefs

        UUSAYUnifiedPage(title: "语音", leadingMode: .back) {
            UUSAYCardGroup("听写识别") {
                HStack {
                    Text("识别语言").font(.body)
                    Spacer()
                    Picker("识别语言", selection: $prefs.voiceLocale) {
                        Text("简体中文").tag("zh-CN")
                        Text("English").tag("en-US")
                        Text("粵語").tag("zh-HK")
                    }
                    .labelsHidden()
                    .tint(.secondary)
                }
                .padding(.horizontal, UUSAYSpacing.md)
                .frame(minHeight: UUSAYSpacing.hud)

                UUSAYCardDivider()

                Toggle(isOn: $prefs.voiceAutoSend) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("说完自动发送").font(.body)
                        Text("关闭时将识别文字填入输入框方便检查修改")
                            .font(.footnote)
                            .foregroundStyle(UUSAYTheme.secondaryText(scheme))
                    }
                }
                .tint(prefs.accentTheme.color)
                .padding(.horizontal, UUSAYSpacing.md)
                .padding(.vertical, UUSAYSpacing.sm)
            }
        }
    }
}

// MARK: - Security

public struct SecuritySettingsView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        @Bindable var prefs = store.prefs

        UUSAYUnifiedPage(title: "安全锁定", leadingMode: .back) {
            UUSAYCardGroup(footer: "你的服务器口令始终加密存放在本机 iPhone 钥匙串中。") {
                Toggle("打开应用时需要面容 ID 或密码", isOn: $prefs.faceIDLockEnabled)
                    .font(.body)
                    .tint(prefs.accentTheme.color)
                    .padding(.horizontal, UUSAYSpacing.md)
                    .padding(.vertical, UUSAYSpacing.sm)
            }
            .onChange(of: prefs.faceIDLockEnabled) { _, enabled in
                // 设备没有设置锁屏密码时无法评估 deviceOwnerAuthentication，不允许开启假锁。
                if enabled && !BiometricAuth.canUseBiometrics() {
                    prefs.faceIDLockEnabled = false
                    store.showToast("请先在系统设置中为设备设置锁屏密码，再开启面容锁定", isError: true)
                }
            }
        }
    }
}

// MARK: - Storage

public struct StorageSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var cacheSize: UInt64 = 0

    public init() {}

    public var body: some View {
        UUSAYUnifiedPage(title: "存储与缓存", leadingMode: .back) {
            UUSAYCardGroup("缓存使用情况", footer: "已缓存的数据会从服务器重新拉取，清除不会删除你的历史对话。") {
                UUSAYRowContent(title: "本地会话与接口缓存", value: ByteFormatter.format(cacheSize))
            }

            UUSAYCardGroup {
                Button {
                    store.clearLocalCache()
                    cacheSize = store.localCacheSizeBytes()
                    store.showToast("已清除本地缓存")
                } label: {
                    Text("清除缓存")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: UUSAYSpacing.hud)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .onAppear {
            cacheSize = store.localCacheSizeBytes()
        }
    }
}
