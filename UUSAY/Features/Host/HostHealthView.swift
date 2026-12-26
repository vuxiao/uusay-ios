import SwiftUI

public struct HostHealthView: View {
    @Environment(AppStore.self) private var store
    @State private var verifyOutput: String?
    @State private var verifyOk: Bool?
    @State private var isVerifying = false

    public init() {}

    public var body: some View {
        List {
            if let status = store.status {
                Section("核心运行指标") {
                    metricRow("主机节点", value: store.activeNode?.name ?? "uusay-001")
                    metricRow("运行时间", value: ByteFormatter.formatUptime(status.uptimeSecs))
                    metricRow("核心内存合计", value: String(format: "%.1f MiB", status.totalDaemonRssMib))
                    metricRow("当前权限档位", value: status.parsedAutonomyMode.title)
                    metricRow("审计账本记录", value: "\(status.ledgerEntries) 条 · \(status.ledgerChainValid ? "完整" : "异常")")
                    if status.rootTakeover.active {
                        HStack {
                            Label("最高权限调试接管已开启", systemImage: "flame.fill")
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("关闭") {
                                Task { await disableRootTakeover() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                Section("五个核心服务（\(status.processes.aliveCount)/5）") {
                    ForEach(status.processes.items, id: \.1) { zh, _, up in
                        HStack {
                            Text(zh)
                            Spacer()
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(up ? Color.green : Color.red)
                                    .frame(width: 8, height: 8)
                                Text(up ? "运行中" : "已停止")
                                    .font(.subheadline)
                                    .foregroundStyle(up ? Color.secondary : Color.red)
                            }
                        }
                    }
                }

                Section("安全校验门禁") {
                    Button {
                        Task { await runVerify() }
                    } label: {
                        HStack {
                            Label("执行整机健康校验", systemImage: "checkmark.seal")
                            Spacer()
                            if isVerifying { ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(isVerifying)

                    if let verifyOutput {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(verifyOk == true ? "全部校验通过" : "存在异常项", systemImage: verifyOk == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(verifyOk == true ? Color.green : Color.orange)
                            Text(verifyOutput)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 4)
                    }
                }
            } else {
                ProgressView("正在读取主机状态...")
                    .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("主机状态")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.refreshAll() }
        .task { await store.refreshAll() }
    }

    private func metricRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
        }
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
