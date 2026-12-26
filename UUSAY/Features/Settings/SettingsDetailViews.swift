import SwiftUI

// MARK: - Appearance (3 visual theme cards + accent + wrap toggle + live chat preview text size slider)

public struct AppearanceSettingsView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        @Bindable var prefs = store.prefs

        List {
            Section {
                HStack(spacing: 10) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Button {
                            HapticsEngine.button(prefs, style: .soft)
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                prefs.appearanceMode = mode
                            }
                        } label: {
                            VStack(spacing: 10) {
                                Image(systemName: mode.symbolName)
                                    .font(.system(size: 20, weight: .medium))
                                Text(mode.title)
                                    .font(.caption.weight(.medium))
                            }
                            .foregroundStyle(prefs.appearanceMode == mode ? prefs.accentTheme.color : .primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 82)
                            .background(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(prefs.appearanceMode == mode ? prefs.accentTheme.color.opacity(0.10) : Color.primary.opacity(0.05))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(prefs.appearanceMode == mode ? prefs.accentTheme.color : Color.clear, lineWidth: 1.8)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                .listRowBackground(Color.clear)
            }

            Section {
                Picker("强调色", selection: $prefs.accentTheme) {
                    ForEach(AccentTheme.allCases) { theme in
                        Label(theme.title, systemImage: "circle.fill")
                            .tint(theme.color)
                            .tag(theme)
                    }
                }
                Toggle("默认换行显示代码块中的长行", isOn: $prefs.codeWrapLines)
                    .tint(prefs.accentTheme.color)
            }

            Section("文本大小") {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        Text("小").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $prefs.textScale, in: 0.85...1.30, step: 0.05)
                            .tint(prefs.accentTheme.color)
                        Text("大").font(.title3).foregroundStyle(.secondary)
                    }

                    // Live chat preview bubble matching reference
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Spacer()
                            Text("帮我检查服务器内存。")
                                .font(.system(size: 16 * prefs.textScale))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .fill(Color.primary.opacity(0.08))
                                )
                        }
                        Text("核心 5 个服务均运行正常，合计占用 26 MiB，远低于上限。")
                            .font(.system(size: 16 * prefs.textScale))
                            .lineSpacing(3)
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.primary.opacity(0.03))
                    )
                }
                .padding(.vertical, 6)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("外观")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Chat Behavior (Standard vs Bubbles visual cards + keyboard + fold toggles)

public struct ChatBehaviorSettingsView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        @Bindable var prefs = store.prefs

        List {
            Section {
                HStack(spacing: 12) {
                    ForEach(ChatDisplayStyle.allCases) { style in
                        let selected = prefs.chatStyle == style
                        Button {
                            HapticsEngine.button(prefs, style: .soft)
                            prefs.chatStyle = style
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                VStack(alignment: .leading, spacing: 6) {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(style == .bubbles ? Color.primary.opacity(0.10) : Color.clear)
                                        .frame(width: 96, height: 18)
                                        .overlay(
                                            Capsule().fill(Color.primary.opacity(0.45)).frame(width: 78, height: 4)
                                        )
                                    HStack {
                                        Spacer()
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(prefs.accentTheme.color.opacity(0.22))
                                            .frame(width: 68, height: 18)
                                    }
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(style == .bubbles ? Color.primary.opacity(0.10) : Color.clear)
                                        .frame(width: 82, height: 18)
                                        .overlay(
                                            Capsule().fill(Color.primary.opacity(0.45)).frame(width: 64, height: 4)
                                        )
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.primary.opacity(0.03))
                                )

                                HStack {
                                    Text(style.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected ? prefs.accentTheme.color : Color.secondary)
                                }
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(Color.primary.opacity(0.03))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(selected ? prefs.accentTheme.color : Color.primary.opacity(0.12), lineWidth: selected ? 2 : 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                .listRowBackground(Color.clear)
            } header: {
                Text("对话风格")
            } footer: {
                Text("选择消息在所有对话中的呈现方式。")
            }

            Section("键盘") {
                Toggle(isOn: $prefs.dismissKeyboardOnSend) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("发送后收起键盘")
                        Text("关闭时方便连续发指令不断节奏")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("回复") {
                Toggle(isOn: $prefs.streamReplies) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("流式逐字显示")
                        Text("边生成边显示，关闭则整段完成后一次性呈现")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("新对话默认显示") {
                Toggle("工具调用", isOn: $prefs.defaultShowToolCalls)
                Toggle("思考过程", isOn: $prefs.defaultShowThinking)
                Toggle("回复完成后自动折叠过程", isOn: $prefs.defaultFoldFinishedTurns)
                Toggle("记忆更新提示", isOn: $prefs.defaultShowMemoryUpdates)
            }
        }
        .tint(prefs.accentTheme.color)
        .listStyle(.insetGrouped)
        .navigationTitle("对话")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Haptics

public struct HapticsSettingsView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        @Bindable var prefs = store.prefs

        List {
            Section {
                Toggle(isOn: $prefs.hapticsEnabled) {
                    Label("触觉反馈", systemImage: "iphone.radiowaves.left.and.right")
                }
            }

            if prefs.hapticsEnabled {
                Section("何时触发震动") {
                    Toggle("打开侧边栏", isOn: $prefs.hapticSidebar)
                    Toggle("按下按钮", isOn: $prefs.hapticButtons)
                    Toggle("助手完成回复", isOn: $prefs.hapticReplies)
                    Toggle("语音模式", isOn: $prefs.hapticVoice)
                }
            }
        }
        .tint(prefs.accentTheme.color)
        .listStyle(.insetGrouped)
        .navigationTitle("触觉反馈")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Voice

public struct VoiceSettingsView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        @Bindable var prefs = store.prefs

        List {
            Section("听写识别") {
                Picker("识别语言", selection: $prefs.voiceLocale) {
                    Text("简体中文").tag("zh-CN")
                    Text("English").tag("en-US")
                    Text("粵語").tag("zh-HK")
                }
                Toggle(isOn: $prefs.voiceAutoSend) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("说完自动发送")
                        Text("关闭时将识别文字填入输入框方便检查修改")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .tint(prefs.accentTheme.color)
        .listStyle(.insetGrouped)
        .navigationTitle("语音")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Security

public struct SecuritySettingsView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        @Bindable var prefs = store.prefs

        List {
            Section {
                Toggle("打开应用时需要面容 ID 或密码", isOn: $prefs.faceIDLockEnabled)
            } footer: {
                Text("你的服务器口令始终加密存放在本机 iPhone 钥匙串中。")
            }
        }
        .tint(prefs.accentTheme.color)
        .listStyle(.insetGrouped)
        .navigationTitle("安全锁定")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Storage

public struct StorageSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var cacheSize: UInt64 = 0

    public init() {}

    public var body: some View {
        List {
            Section {
                HStack {
                    Text("本地会话与接口缓存")
                    Spacer()
                    Text(ByteFormatter.format(cacheSize))
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("缓存使用情况")
            } footer: {
                Text("已缓存的数据会从服务器重新拉取，清除不会删除你的历史对话。")
            }

            Section {
                Button(role: .destructive) {
                    store.clearLocalCache()
                    cacheSize = store.localCacheSizeBytes()
                } label: {
                    HStack {
                        Spacer()
                        Text("清除缓存")
                        Spacer()
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("存储与缓存")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            cacheSize = store.localCacheSizeBytes()
        }
    }
}
