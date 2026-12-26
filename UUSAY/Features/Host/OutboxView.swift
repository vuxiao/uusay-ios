import SwiftUI

public struct OutboxView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    private var pending: [OutboxItemDTO] { store.outboxItems.filter(\.isPending) }
    private var history: [OutboxItemDTO] { store.outboxItems.filter { !$0.isPending } }

    public var body: some View {
        List {
            if pending.isEmpty && history.isEmpty {
                ContentUnavailableView("暂无待办确认", systemImage: "checkmark.shield", description: Text("助手发起高危修改前，会在这里等待你亲自确认。"))
            }

            if !pending.isEmpty {
                Section("等待确认（\(pending.count)）") {
                    ForEach(pending) { item in
                        InlineApprovalCardView(item: item)
                            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }
            }

            if !history.isEmpty {
                Section("处理记录") {
                    ForEach(history) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(item.reason.isEmpty ? ChatViewModel.friendlyToolName(item.tool) : item.reason)
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text(item.statusLabel)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if item.status == "committed" && item.isReversible {
                                Button("撤销这次操作") {
                                    Task { await rollback(item) }
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("待办确认")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.refreshOutboxOnly() }
        .task { await store.refreshOutboxOnly() }
    }

    private func rollback(_ item: OutboxItemDTO) async {
        guard let api = store.api else { return }
        do {
            try await api.rollbackOutbox(id: item.id)
            store.showToast("已撤销该操作")
            await store.refreshOutboxOnly()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}
