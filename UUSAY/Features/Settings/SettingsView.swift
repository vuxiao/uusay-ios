import SwiftUI

public struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var searchQuery = ""

    public init() {}

    private func matches(_ keywords: String) -> Bool {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return q.isEmpty || keywords.lowercased().contains(q)
    }

    public var body: some View {
        NavigationStack {
            List {
                // Signature Dark Sapphire Prism Node Banner
                if searchQuery.isEmpty {
                    Section {
                        NavigationLink {
                            AgentProfileView()
                        } label: {
                            HStack(spacing: 14) {
                                UUSAYPrismMark(size: 46, accent: store.prefs.accentTheme.color)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(store.activeNode?.name ?? "uusay-001")
                                        .font(.headline)
                                        .foregroundStyle(.white)
                                    Text(store.isOffline ? "离线模式" : "已连接 · \(store.activeModelDisplayName)")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.78))
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 4)
                        }
                        .listRowBackground(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.04, green: 0.09, blue: 0.22),
                                    Color(red: 0.12, green: 0.30, blue: 0.72),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                }

                // Group 1: App Experience
                if matches("外观 主题 夜间 深色 浅色 字体 换行 对话 风格 气泡 键盘 折叠 触觉 震动 语音 听写") {
                    Section("体验") {
                        if matches("外观 主题 夜间 深色 浅色 字体 换行 强调色") {
                            NavigationLink {
                                AppearanceSettingsView()
                            } label: {
                                Label {
                                    HStack {
                                        Text("外观")
                                        Spacer()
                                        Text(store.prefs.appearanceMode.title)
                                            .foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: "circle.lefthalf.filled")
                                }
                            }
                        }

                        if matches("对话 风格 气泡 标准 键盘 折叠 工具 思考") {
                            NavigationLink {
                                ChatBehaviorSettingsView()
                            } label: {
                                Label {
                                    HStack {
                                        Text("对话")
                                        Spacer()
                                        Text(store.prefs.chatStyle.title)
                                            .foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: "bubble.left.and.bubble.right")
                                }
                            }
                        }

                        if matches("触觉 震动 反馈 手感") {
                            NavigationLink {
                                HapticsSettingsView()
                            } label: {
                                Label("触觉反馈", systemImage: "iphone.radiowaves.left.and.right")
                            }
                        }

                        if matches("语音 听写 麦克风 语言 自动发送") {
                            NavigationLink {
                                VoiceSettingsView()
                            } label: {
                                Label("语音", systemImage: "waveform")
                            }
                        }
                    }
                }

                // Group 2: Assistant Brain & VPS
                if matches("助手 模型 接口 api 权限 审批 记忆 人设 技能 定时 任务 账本 主机") {
                    Section("助手与主机") {
                        if matches("模型 接口 api") {
                            NavigationLink {
                                ProvidersView()
                            } label: {
                                Label("模型与接口", systemImage: "cpu")
                            }
                        }
                        if matches("助手 档案 权限 记忆 人设 技能 定时 任务 账本") {
                            NavigationLink {
                                AgentProfileView()
                            } label: {
                                Label("助手档案与权限", systemImage: "slider.horizontal.3")
                            }
                        }
                    }
                }

                // Group 3: Storage & Security
                if matches("存储 缓存 清理 面容 锁定 安全 连接 服务器 退出 断开") {
                    Section("安全与数据") {
                        if matches("面容 face id 锁定 安全") {
                            NavigationLink {
                                SecuritySettingsView()
                            } label: {
                                Label {
                                    HStack {
                                        Text("面容 ID 锁定")
                                        Spacer()
                                        Text(store.prefs.faceIDLockEnabled ? "已开启" : "已关闭")
                                            .foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: "faceid")
                                }
                            }
                        }
                        if matches("存储 缓存 清理") {
                            NavigationLink {
                                StorageSettingsView()
                            } label: {
                                Label("存储与缓存", systemImage: "internaldrive")
                            }
                        }
                        if matches("连接 服务器 节点 切换") {
                            Button {
                                store.showConnectSheet = true
                            } label: {
                                Label("添加或切换主机", systemImage: "server.rack")
                                    .foregroundStyle(.primary)
                            }
                        }
                        if matches("退出 断开") {
                            Button(role: .destructive) {
                                dismiss()
                                Task { await store.disconnectActiveNode() }
                            } label: {
                                Label("断开当前主机", systemImage: "rectangle.portrait.and.arrow.right")
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchQuery, prompt: "搜索设置")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("关闭设置")
                }
            }
        }
    }
}
