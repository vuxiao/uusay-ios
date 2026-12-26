import SwiftUI

public struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var showDisconnectConfirm = false

    public init() {}

    public var body: some View {
        // Own the surface for the whole navigation stack and the sheet itself.
        // Without this, the default sheet/navigation background flashes system
        // gray during push/pop before the white content re-appears.
        ZStack {
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            NavigationStack {
                UUSAYUnifiedPage(title: "设置", leadingMode: .close) {
                // Node & Connection Identity Card (unified monochrome card language — zero clashing navy banner!)
                UUSAYCardGroup("主机与节点") {
                    NavigationLink(value: AppDestination.agentProfile) {
                        HStack(spacing: UUSAYSpacing.sm) {
                            UUSAYPrismMark(size: UUSAYSize.avatar40, accent: store.prefs.accentTheme.color)
                            VStack(alignment: .leading, spacing: UUSAYSpacing.xxs) {
                                Text(store.activeNode?.name ?? "未连接节点")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(store.isOffline ? "离线模式" : "已连接 · \(store.activeModelDisplayName)")
                                    .font(.footnote)
                                    .foregroundStyle(UUSAYTheme.secondaryText(scheme))
                                    .lineLimit(1)
                            }
                            Spacer(minLength: UUSAYSpacing.xs)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(UUSAYTheme.tertiaryText(scheme))
                                .frame(width: UUSAYSize.icon16, height: UUSAYSize.icon24)
                        }
                        .padding(.horizontal, UUSAYSpacing.md)
                        .padding(.vertical, UUSAYSpacing.sm)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if store.nodes.count > 1 {
                        ForEach(store.nodes.filter { $0.id != store.activeNode?.id }) { node in
                            UUSAYCardDivider(leadingInset: 68)
                            Button {
                                dismiss()
                                Task { await store.switchNode(node) }
                            } label: {
                                UUSAYRowContent(icon: "server.rack", title: node.name, subtitle: node.displayHost, value: "切换")
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    UUSAYCardDivider(leadingInset: 52)
                    Button {
                        store.showConnectSheet = true
                    } label: {
                        UUSAYRowContent(icon: "plus", title: "添加或切换主机")
                    }
                    .buttonStyle(.plain)
                }

                // Group 1: Experience
                UUSAYCardGroup("体验") {
                    NavigationLink {
                        AppearanceSettingsView()
                    } label: {
                        UUSAYRowContent(icon: "circle.lefthalf.filled", title: "外观", value: store.prefs.appearanceMode.title, showsChevron: true)
                    }
                    .buttonStyle(.plain)

                    UUSAYCardDivider(leadingInset: 52)

                    NavigationLink {
                        ChatBehaviorSettingsView()
                    } label: {
                        UUSAYRowContent(icon: "bubble.left.and.bubble.right", title: "对话", value: store.prefs.chatStyle.title, showsChevron: true)
                    }
                    .buttonStyle(.plain)

                    UUSAYCardDivider(leadingInset: 52)

                    NavigationLink {
                        HapticsSettingsView()
                    } label: {
                        UUSAYRowContent(icon: "iphone.radiowaves.left.and.right", title: "触觉反馈", value: store.prefs.hapticsEnabled ? "已开启" : "已关闭", showsChevron: true)
                    }
                    .buttonStyle(.plain)

                    UUSAYCardDivider(leadingInset: 52)

                    NavigationLink {
                        VoiceSettingsView()
                    } label: {
                        UUSAYRowContent(icon: "waveform", title: "语音", showsChevron: true)
                    }
                    .buttonStyle(.plain)
                }

                // Group 2: Assistant & Host
                UUSAYCardGroup("助手与主机") {
                    NavigationLink(value: AppDestination.providers) {
                        UUSAYRowContent(icon: "cpu", title: "模型与接口", showsChevron: true)
                    }
                    .buttonStyle(.plain)

                    UUSAYCardDivider(leadingInset: 52)

                    NavigationLink(value: AppDestination.agentProfile) {
                        UUSAYRowContent(icon: "slider.horizontal.3", title: "助手档案与权限", showsChevron: true)
                    }
                    .buttonStyle(.plain)
                }

                // Group 3: Security & Data
                UUSAYCardGroup("安全与数据") {
                    NavigationLink {
                        SecuritySettingsView()
                    } label: {
                        UUSAYRowContent(icon: "faceid", title: "面容 ID 锁定", value: store.prefs.faceIDLockEnabled ? "已开启" : "已关闭", showsChevron: true)
                    }
                    .buttonStyle(.plain)

                    UUSAYCardDivider(leadingInset: 52)

                    NavigationLink {
                        StorageSettingsView()
                    } label: {
                        UUSAYRowContent(icon: "internaldrive", title: "存储与缓存", showsChevron: true)
                    }
                    .buttonStyle(.plain)

                    UUSAYCardDivider(leadingInset: 52)

                    Button {
                        showDisconnectConfirm = true
                    } label: {
                        UUSAYRowContent(icon: "rectangle.portrait.and.arrow.right", title: "断开当前主机", tint: .red)
                    }
                    .buttonStyle(.plain)
                }
            }
                .uusayNavigationDestinations()
                .background(UUSAYTheme.surfaceBackground(scheme).ignoresSafeArea())
            }
            .background(UUSAYTheme.surfaceBackground(scheme).ignoresSafeArea())
        }
        .presentationBackground(UUSAYTheme.surfaceBackground(scheme))
        .confirmationDialog("断开当前主机？", isPresented: $showDisconnectConfirm, titleVisibility: .visible) {
            Button("断开连接", role: .destructive) {
                dismiss()
                Task { await store.disconnectActiveNode() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("本机会退出当前主机连接并清除本地缓存的登录凭据；重新连接时需再次输入访问令牌。")
        }
    }
}
