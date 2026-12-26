import SwiftUI

public struct ProvidersView: View {
    @Environment(AppStore.self) private var store
    @State private var editingProvider: ProviderDTO?
    @State private var showNewSheet = false
    @State private var modelPickerProvider: ProviderDTO?
    @State private var fetchedModels: [String] = []
    @State private var selectedSet = Set<String>()
    @State private var isFetchingModels = false

    public init() {}

    public var body: some View {
        List {
            if store.providers.isEmpty {
                ContentUnavailableView("暂未添加接口", systemImage: "cpu", description: Text("添加一个兼容 OpenAI 或 Anthropic 的接口后即可开始对话。"))
            } else {
                ForEach(store.providers) { p in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(p.name).font(.body.weight(.semibold))
                                    if p.id == store.activeProviderId {
                                        Text("当前")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(store.prefs.accentTheme.color)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(store.prefs.accentTheme.color.opacity(0.14)))
                                    }
                                }
                                Text(p.hasKey ? "已填密钥 · 已选 \(p.pickerModels.count) 个模型" : "未填写 API 密钥")
                                    .font(.caption)
                                    .foregroundStyle(p.hasKey ? Color.secondary : Color.orange)
                            }
                            Spacer()
                            Button("编辑") { editingProvider = p }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }

                        if p.hasKey {
                            HStack(spacing: 10) {
                                Button("获取模型列表") {
                                    Task { await fetchModels(for: p) }
                                }
                                .font(.caption.weight(.medium))
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button("测试连通") {
                                    Task { await testProvider(p) }
                                }
                                .font(.caption.weight(.medium))
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .swipeActions {
                        Button(role: .destructive) {
                            Task {
                                try? await store.api?.deleteProvider(id: p.id)
                                await store.refreshAll()
                            }
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .navigationTitle("模型与接口")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showNewSheet = true } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $showNewSheet) {
            ProviderEditSheet(provider: nil) {
                Task { await store.refreshAll() }
            }
        }
        .sheet(item: $editingProvider) { p in
            ProviderEditSheet(provider: p) {
                Task { await store.refreshAll() }
            }
        }
        .sheet(item: $modelPickerProvider) { p in
            NavigationStack {
                List {
                    if isFetchingModels {
                        ProgressView("正在拉取上游模型...")
                            .frame(maxWidth: .infinity)
                    } else if fetchedModels.isEmpty {
                        ContentUnavailableView("未获取到模型", systemImage: "tray")
                    } else {
                        ForEach(fetchedModels, id: \.self) { m in
                            Button {
                                if selectedSet.contains(m) {
                                    selectedSet.remove(m)
                                } else {
                                    selectedSet.insert(m)
                                }
                            } label: {
                                HStack {
                                    Text(m)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if selectedSet.contains(m) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(store.prefs.accentTheme.color)
                                    } else {
                                        Image(systemName: "circle")
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }
                    }
                }
                .navigationTitle("选择模型（\(selectedSet.count)）")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { modelPickerProvider = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            Task { await saveSelectedModels(for: p) }
                        }
                    }
                }
            }
        }
    }

    private func testProvider(_ p: ProviderDTO) async {
        guard let api = store.api else { return }
        do {
            let msg = try await api.testProvider(id: p.id)
            store.showToast(msg)
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func fetchModels(for p: ProviderDTO) async {
        guard let api = store.api else { return }
        isFetchingModels = true
        selectedSet = Set(p.selectedModels.isEmpty ? (p.model.isEmpty ? [] : [p.model]) : p.selectedModels)
        fetchedModels = p.availableModels
        modelPickerProvider = p
        defer { isFetchingModels = false }
        do {
            let resp = try await api.fetchProviderModels(id: p.id)
            fetchedModels = resp.models
            if !resp.selectedModels.isEmpty {
                selectedSet = Set(resp.selectedModels)
            }
        } catch {
            store.showToast("拉取模型失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func saveSelectedModels(for p: ProviderDTO) async {
        guard let api = store.api else { return }
        let ordered = Array(selectedSet).sorted()
        let primary = ordered.first ?? p.model
        do {
            try await api.upsertProvider(
                id: p.id, name: p.name, proto: p.proto, baseURL: p.baseURL,
                model: primary, maxTokens: p.maxTokens, temperature: p.temperature,
                enabled: p.enabled, priority: p.priority, clearance: p.clearance,
                apiKey: nil, availableModels: fetchedModels, selectedModels: ordered
            )
            modelPickerProvider = nil
            await store.refreshAll()
            store.showToast("已保存 \(ordered.count) 个可选模型")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

private struct ProviderEditSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let provider: ProviderDTO?
    let onSaved: () -> Void

    @State private var id = ""
    @State private var name = ""
    @State private var proto = "openai"
    @State private var baseURL = "https://api.openai.com/v1"
    @State private var model = ""
    @State private var apiKey = ""
    @State private var enabled = true
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("显示名称（如 DeepSeek）", text: $name)
                    if provider == nil {
                        TextField("唯一标识（如 deepseek）", text: $id)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    Picker("协议类型", selection: $proto) {
                        Text("OpenAI 兼容").tag("openai")
                        Text("Anthropic").tag("anthropic")
                    }
                }
                Section("连接配置") {
                    TextField("接口地址（Base URL）", text: $baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    SecureField(provider?.hasKey == true ? "留空则保留现有密钥" : "填写 API 密钥", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("默认模型名（可选）", text: $model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle("启用此接口", isOn: $enabled)
                }
            }
            .navigationTitle(provider == nil ? "添加模型接口" : "编辑接口")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save() } }
                        .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if let p = provider {
                    id = p.id
                    name = p.name
                    proto = p.proto
                    baseURL = p.baseURL
                    model = p.model
                    enabled = p.enabled
                }
            }
        }
    }

    private func save() async {
        guard let api = store.api else { return }
        saving = true
        defer { saving = false }
        let finalId = (provider?.id ?? id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        guard !finalId.isEmpty else { return }
        do {
            try await api.upsertProvider(
                id: finalId,
                name: name.trimmingCharacters(in: .whitespaces),
                proto: proto,
                baseURL: baseURL.trimmingCharacters(in: .whitespaces),
                model: model.trimmingCharacters(in: .whitespaces),
                maxTokens: provider?.maxTokens ?? 4096,
                temperature: provider?.temperature ?? 0.2,
                enabled: enabled,
                priority: provider?.priority ?? 0,
                clearance: provider?.clearance ?? "internal",
                apiKey: apiKey.trimmingCharacters(in: .whitespaces).isEmpty ? nil : apiKey.trimmingCharacters(in: .whitespaces),
                availableModels: provider?.availableModels,
                selectedModels: provider?.selectedModels
            )
            onSaved()
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}
