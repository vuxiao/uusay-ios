import SwiftUI

public struct ProvidersView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @State private var editingProvider: ProviderDTO?
    @State private var showNewSheet = false
    @State private var modelPickerProvider: ProviderDTO?
    @State private var fetchedModels: [String] = []
    @State private var selectedSet = Set<String>()
    @State private var isFetchingModels = false
    @State private var pendingDelete: ProviderDTO?

    public init() {}

    public var body: some View {
        UUSAYUnifiedPage(title: "模型与接口", leadingMode: .back) {
            GlassOrbButton(symbolName: "plus", accessibilityLabel: "添加模型接口") {
                showNewSheet = true
            }
        } content: {
            if store.providers.isEmpty {
                ContentUnavailableView("暂未添加接口", systemImage: "cpu", description: Text("添加一个兼容 OpenAI 或 Anthropic 的接口后即可开始对话。"))
                    .padding(.top, 24)
            } else {
                ForEach(store.providers) { p in
                    UUSAYCardGroup {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 8) {
                                        Text(p.name)
                                            .font(.body.weight(.semibold))
                                        if p.id == store.activeProviderId {
                                            Text("当前")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(UUSAYTheme.subtleFill(scheme)))
                                        }
                                    }
                                    Text(p.hasKey ? "已填密钥 · 已选 \(p.pickerModels.count) 个模型" : "未填写 API 密钥")
                                        .font(.caption)
                                        .foregroundStyle(p.hasKey ? Color.secondary : Color.orange)
                                }
                                Spacer()
                                Button("编辑") { editingProvider = p }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(UUSAYTheme.subtleFill(scheme)))
                                    .buttonStyle(.plain)
                            }

                            HStack(spacing: 8) {
                                if p.hasKey {
                                    Button("获取模型列表") {
                                        Task { await fetchModels(for: p) }
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(store.prefs.accentTheme.color))
                                    .buttonStyle(.plain)

                                    Button("测试连通") {
                                        Task { await testProvider(p) }
                                    }
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(UUSAYTheme.subtleFill(scheme)))
                                    .buttonStyle(.plain)
                                }

                                Spacer()

                                Button(role: .destructive) {
                                    pendingDelete = p
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 36, height: 36)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("删除接口 \(p.name)")
                            }
                        }
                        .padding(16)
                    }
                }
            }
        }
        .sheet(isPresented: $showNewSheet) {
            ProviderEditSheet(provider: nil) {
                Task { await store.refreshAll() }
            }
        }
        .confirmationDialog(
            "删除接口「\(pendingDelete?.name ?? "")」？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let p = pendingDelete {
                    pendingDelete = nil
                    Task { await deleteProvider(p) }
                }
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("删除后该接口的密钥与配置会从主机移除，使用它的对话需要重新选择模型。")
        }
        .sheet(item: $editingProvider) { p in
            ProviderEditSheet(provider: p) {
                Task { await store.refreshAll() }
            }
        }
        .sheet(item: $modelPickerProvider) { p in
            NavigationStack {
                UUSAYUnifiedPage(title: "选择模型（\(selectedSet.count)）", leadingMode: .close) {
                    Button {
                        Task { await saveSelectedModels(for: p) }
                    } label: {
                        Text("保存")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .frame(height: 40)
                    }
                    .buttonStyle(.plain)
                    .uusayGlassCapsule(interactive: true)
                } content: {
                    if isFetchingModels {
                        ProgressView("正在拉取上游模型...")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 24)
                    } else if fetchedModels.isEmpty {
                        ContentUnavailableView("未获取到模型", systemImage: "tray")
                            .padding(.top, 24)
                    } else {
                        UUSAYCardGroup {
                            ForEach(Array(fetchedModels.enumerated()), id: \.element) { idx, m in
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
                                        Image(systemName: selectedSet.contains(m) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selectedSet.contains(m) ? Color.primary : Color.secondary)
                                    }
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: 48)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if idx < fetchedModels.count - 1 {
                                    UUSAYCardDivider()
                                }
                            }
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

    private func deleteProvider(_ p: ProviderDTO) async {
        guard let api = store.api else { return }
        do {
            try await api.deleteProvider(id: p.id)
            await store.refreshAll()
            store.showToast("已删除接口 \(p.name)")
        } catch {
            store.showToast("删除失败：\(error.localizedDescription)", isError: true)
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
            UUSAYUnifiedPage(title: provider == nil ? "添加模型接口" : "编辑接口", leadingMode: .close) {
                Button {
                    Task { await save() }
                } label: {
                    Text("保存")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(name.trimmingCharacters(in: .whitespaces).isEmpty ? .tertiary : .primary)
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                }
                .buttonStyle(.plain)
                .uusayGlassCapsule(interactive: true)
                .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty)
            } content: {
                UUSAYCardGroup("基本信息") {
                    TextField("显示名称（如 DeepSeek）", text: $name)
                        .padding(.horizontal, 16).frame(minHeight: 50)
                    if provider == nil {
                        UUSAYCardDivider()
                        TextField("唯一标识（如 deepseek）", text: $id)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 16).frame(minHeight: 50)
                    }
                    UUSAYCardDivider()
                    HStack {
                        Text("协议类型").font(.body)
                        Spacer()
                        Picker("协议类型", selection: $proto) {
                            Text("OpenAI 兼容").tag("openai")
                            Text("Anthropic").tag("anthropic")
                        }
                        .labelsHidden()
                        .tint(.secondary)
                    }
                    .padding(.horizontal, 16).frame(minHeight: 50)
                }

                UUSAYCardGroup("连接配置") {
                    TextField("接口地址（Base URL）", text: $baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .padding(.horizontal, 16).frame(minHeight: 50)
                    UUSAYCardDivider()
                    SecureField(provider?.hasKey == true ? "留空则保留现有密钥" : "填写 API 密钥", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 16).frame(minHeight: 50)
                    UUSAYCardDivider()
                    TextField("默认模型名（可选）", text: $model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 16).frame(minHeight: 50)
                    UUSAYCardDivider()
                    Toggle("启用此接口", isOn: $enabled)
                        .tint(store.prefs.accentTheme.color)
                        .padding(.horizontal, 16).padding(.vertical, 11)
                }
            }
            .onChange(of: proto) { _, newProto in
                // 新增接口时切换协议，自动把仍为默认值的地址换成对应官方地址；手动改过就不动。
                guard provider == nil else { return }
                let openAIDefault = "https://api.openai.com/v1"
                let anthropicDefault = "https://api.anthropic.com"
                if baseURL.isEmpty || baseURL == openAIDefault || baseURL == anthropicDefault {
                    baseURL = newProto == "anthropic" ? anthropicDefault : openAIDefault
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
            store.showToast("已保存接口 \(name.trimmingCharacters(in: .whitespaces))")
            dismiss()
        } catch {
            store.showToast("保存失败：\(error.localizedDescription)", isError: true)
        }
    }
}
