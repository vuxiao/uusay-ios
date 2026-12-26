import SwiftUI

public struct HostHealthView: View {
    @Environment(AppStore.self) private var store
    @State private var verifyOutput: String?
    @State private var verifyOk: Bool?
    @State private var isVerifying = false

    public var isWorkspaceRoot: Bool

    public init(isWorkspaceRoot: Bool = false) {
        self.isWorkspaceRoot = isWorkspaceRoot
    }

    public var body: some View {
        UUSAYUnifiedPage(
            title: "主机状态",
            leadingMode: isWorkspaceRoot ? .sidebar : .back,
            onRefresh: { await store.refreshAll() }
        ) {
            if let status = store.status {
                UUSAYCardGroup("核心运行指标") {
                    UUSAYRowContent(title: "主机节点", value: store.activeNode?.name ?? "uusay-001")
                    UUSAYCardDivider()
                    UUSAYRowContent(title: "运行时间", value: ByteFormatter.formatUptime(status.uptimeSecs))
                    UUSAYCardDivider()
                    UUSAYRowContent(title: "核心内存合计", value: String(format: "%.1f MiB", status.totalDaemonRssMib))
                    UUSAYCardDivider()
                    UUSAYRowContent(title: "当前权限档位", value: status.parsedAutonomyMode.title)
                    UUSAYCardDivider()
                    UUSAYRowContent(title: "审计账本记录", value: "\(status.ledgerEntries) 条 · \(status.ledgerChainValid ? "完整" : "异常")")

                    if status.rootTakeover.active {
                        UUSAYCardDivider()
                        HStack {
                            Label("最高权限调试接管已开启", systemImage: "flame.fill")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("关闭") {
                                Task { await disableRootTakeover() }
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.red)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 50)
                    }
                }

                UUSAYCardGroup("五个核心服务（\(status.processes.aliveCount)/5）") {
                    let items = status.processes.items
                    ForEach(Array(items.enumerated()), id: \.element.1) { idx, item in
                        HStack {
                            Text(item.0).font(.body)
                            Spacer()
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(item.2 ? Color.green : Color.red)
                                    .frame(width: 7, height: 7)
                                Text(item.2 ? "运行中" : "已停止")
                                    .font(.subheadline)
                                    .foregroundStyle(item.2 ? Color.secondary : Color.red)
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        if idx < items.count - 1 {
                            UUSAYCardDivider()
                        }
                    }
                }

                UUSAYCardGroup("安全校验门禁") {
                    Button {
                        Task { await runVerify() }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "checkmark.seal")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(.primary)
                                .frame(width: 24)
                            Text("执行整机健康校验")
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                            Spacer()
                            if isVerifying {
                                ProgressView().controlSize(.small)
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isVerifying)

                    if let verifyOutput {
                        UUSAYCardDivider()
                        VStack(alignment: .leading, spacing: 6) {
                            Label(verifyOk == true ? "全部校验通过" : "存在异常项", systemImage: verifyOk == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(verifyOk == true ? Color.green : Color.orange)
                            Text(verifyOutput)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                ProgressView("正在读取主机状态...")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
            }
        }
        .task { await store.refreshAll() }
    }

    private func runVerify() async {
        guard let api = store.api else { return }
        isVerifying = true
        defer { isVerifying = false }
        do {
            let res = try await api.runVpsVerify()
            verifyOk = res.ok
            verifyOutput = res.output
            store.showToast(res.ok ? "校验通过" : "发现异常，请查看详情", isError: !res.ok)
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func disableRootTakeover() async {
        guard let api = store.api else { return }
        do {
            _ = try await api.setRootTakeover(enable: false)
            await store.refreshAll()
            store.showToast("已关闭调试接管")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}
