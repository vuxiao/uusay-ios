import SwiftUI

public struct AgentProfileView: View {
    @Environment(AppStore.self) private var store
    @State private var versionTapCount = 0
    @State private var showRootTakeoverAlert = false

    public init() {}

    public var body: some View {
        List {
            // Centered Prism Identity Banner
            Section {
                VStack(spacing: 12) {
                    UUSAYPrismMark(size: 72, accent: store.prefs.accentTheme.color)
                    Text("UUSAY")
                        .font(.title2.weight(.bold))
                    Text(store.activeNode?.name ?? "未连接")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("v1.0.0 Native")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .onTapGesture {
                            versionTapCount += 1
                            if versionTapCount >= 5 {
                                versionTapCount = 0
                                showRootTakeoverAlert = true
                            }
                        }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .listRowBackground(Color.clear)
            }

            Section("大脑与模型") {
                NavigationLink(value: AppDestination.providers) {
                    Label("模型与接口", systemImage: "cpu")
                }
                NavigationLink(value: AppDestination.memory) {
                    Label("记忆与人设", systemImage: "brain")
                }
                NavigationLink(value: AppDestination.skills) {
                    Label("技能库", systemImage: "cube")
                }
            }

            Section("权限与分域") {
                Picker("默认权限档位", selection: Binding(
                    get: { store.autonomyMode },
                    set: { mode in Task { await store.setAutonomyMode(mode) } }
                )) {
                    ForEach(AutonomyMode.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }
                domainPicker("文件读写", keyPath: \.files)
                domainPicker("系统服务", keyPath: \.services)
                domainPicker("防火墙", keyPath: \.firewall)
                domainPicker("网络配置", keyPath: \.network)
                domainPicker("自我演化", keyPath: \.evolution)
            }

            Section("自动化与审计") {
                NavigationLink(value: AppDestination.crons) {
                    Label("定时任务", systemImage: "clock")
                }
                NavigationLink(value: AppDestination.ledger) {
                    Label("操作账本", systemImage: "list.bullet.rectangle")
                }
                NavigationLink(value: AppDestination.hostHealth) {
                    Label("主机状态", systemImage: "waveform.path.ecg")
                }
            }

            if store.rootTakeoverActive {
                Section("隐藏调试接管") {
                    HStack {
                        Label("最高权限接管已激活", systemImage: "flame.fill")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("立即关闭", role: .destructive) {
                            Task { await toggleRootTakeover(false) }
                        }
                    }
                }
            }
        }
        .navigationTitle("助手档案")
        .navigationBarTitleDisplayMode(.inline)
        .alert("最高权限调试接管", isPresented: $showRootTakeoverAlert) {
            Button("取消", role: .cancel) {}
            Button(store.rootTakeoverActive ? "关闭接管" : "开启 30 分钟", role: store.rootTakeoverActive ? .none : .destructive) {
                Task { await toggleRootTakeover(!store.rootTakeoverActive) }
            }
        } message: {
            Text(store.rootTakeoverActive ? "关闭后将恢复常规安全边界。" : "开启后允许在 30 分钟内绕过常规审批直接控制整机（核心安全红线仍然生效）。")
        }
    }

    private func domainPicker(_ title: String, keyPath: WritableKeyPath<DomainAutonomyConfig, DomainPolicy>) -> some View {
        Picker(title, selection: Binding(
            get: { store.domainConfig[keyPath: keyPath] },
            set: { newVal in
                store.domainConfig[keyPath: keyPath] = newVal
                Task {
                    try? await store.api?.setDomainAutonomy(store.domainConfig)
                }
            }
        )) {
            ForEach(DomainPolicy.allCases) { p in
                Text(p.title).tag(p)
            }
        }
    }

    private func toggleRootTakeover(_ enable: Bool) async {
        guard let api = store.api else { return }
        do {
            _ = try await api.setRootTakeover(enable: enable, ttlSecs: 1800)
            await store.refreshAll()
            store.showToast(enable ? "已开启最高权限接管（30 分钟）" : "已关闭调试接管")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - Memory Editor (SOUL / MEMORY / USER)

public struct MemoryEditorView: View {
    @Environment(AppStore.self) private var store
    @State private var selectedSlot = "MEMORY"
    @State private var content = ""
    @State private var loading = false

    private let slots: [(String, String)] = [
        ("MEMORY", "长期记忆"),
        ("USER", "你的偏好"),
        ("SOUL", "助手人设"),
    ]

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            Picker("类型", selection: $selectedSlot) {
                ForEach(slots, id: \.0) { key, title in
                    Text(title).tag(key)
                }
            }
            .pickerStyle(.segmented)
            .padding()

            if loading {
                Spacer()
                ProgressView()
                Spacer()
            } else {
                TextEditor(text: $content)
                    .font(.body)
                    .padding(.horizontal, 12)
            }
        }
        .navigationTitle("记忆与人设")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    Task { await save() }
                }
            }
        }
        .onChange(of: selectedSlot) { _, _ in
            Task { await load() }
        }
        .task { await load() }
    }

    private func load() async {
        guard let api = store.api else { return }
        loading = true
        defer { loading = false }
        content = (try? await api.getMemory(slot: selectedSlot).content) ?? ""
    }

    private func save() async {
        guard let api = store.api else { return }
        do {
            try await api.putMemory(slot: selectedSlot, content: content)
            store.showToast("已保存")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - Skills

public struct SkillsListView: View {
    @Environment(AppStore.self) private var store
    @State private var skills: [String] = []
    @State private var showAdd = false
    @State private var newName = ""
    @State private var editingSkill: String?
    @State private var editingContent = ""

    public init() {}

    public var body: some View {
        List {
            if skills.isEmpty {
                ContentUnavailableView("暂无技能", systemImage: "cube", description: Text("点右上角添加可复用的操作技能文档。"))
            }
            ForEach(skills, id: \.self) { name in
                Button {
                    Task { await openSkill(name) }
                } label: {
                    Label(name, systemImage: "cube")
                        .foregroundStyle(.primary)
                }
                .swipeActions {
                    Button(role: .destructive) {
                        Task {
                            try? await store.api?.deleteSkill(name: name)
                            skills.removeAll { $0 == name }
                        }
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle("技能库")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showAdd = true; newName = "" } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .alert("新建技能", isPresented: $showAdd) {
            TextField("英文短名（如 nginx-ops）", text: $newName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("创建") {
                editingSkill = newName.trimmingCharacters(in: .whitespaces)
                editingContent = "# \(newName)\n\n"
            }
        }
        .sheet(isPresented: Binding(
            get: { editingSkill != nil },
            set: { if !$0 { editingSkill = nil } }
        )) {
            NavigationStack {
                TextEditor(text: $editingContent)
                    .font(.system(.body, design: .monospaced))
                    .padding()
                    .navigationTitle(editingSkill ?? "技能")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { editingSkill = nil }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("保存") {
                                Task {
                                    if let name = editingSkill, !name.isEmpty {
                                        try? await store.api?.putSkill(name: name, content: editingContent)
                                        skills = (try? await store.api?.listSkills()) ?? skills
                                        store.showToast("已保存技能")
                                    }
                                    editingSkill = nil
                                }
                            }
                        }
                    }
            }
        }
        .task {
            skills = (try? await store.api?.listSkills()) ?? []
        }
    }

    private func openSkill(_ name: String) async {
        editingContent = (try? await store.api?.getSkill(name: name).content) ?? ""
        editingSkill = name
    }
}

// MARK: - Crons

public struct CronsListView: View {
    @Environment(AppStore.self) private var store
    @State private var crons: [CronJobDTO] = []
    @State private var showAdd = false
    @State private var name = ""
    @State private var payload = ""
    @State private var interval = "3600"

    public init() {}

    public var body: some View {
        List {
            if crons.isEmpty {
                ContentUnavailableView("暂无定时任务", systemImage: "clock")
            }
            ForEach(crons) { job in
                VStack(alignment: .leading, spacing: 4) {
                    Text(job.name).font(.body.weight(.medium))
                    Text("每 \(job.intervalSecs) 秒 · \(job.payload)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .swipeActions {
                    Button(role: .destructive) {
                        Task {
                            try? await store.api?.deleteCron(id: job.id)
                            crons.removeAll { $0.id == job.id }
                        }
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle("定时任务")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showAdd = true } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                Form {
                    TextField("任务名称", text: $name)
                    TextField("间隔秒数（如 3600）", text: $interval)
                        .keyboardType(.numberPad)
                    TextField("命令内容", text: $payload)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .navigationTitle("添加定时任务")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { showAdd = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("添加") {
                            Task {
                                let secs = UInt64(interval) ?? 3600
                                try? await store.api?.addCron(name: name, intervalSecs: max(60, secs), kind: "zero_token_shell", payload: payload, wakeOnFail: true)
                                crons = (try? await store.api?.listCrons()) ?? crons
                                showAdd = false
                            }
                        }
                    }
                }
            }
        }
        .task { crons = (try? await store.api?.listCrons()) ?? [] }
    }
}

// MARK: - Audit Ledger

public struct LedgerView: View {
    @Environment(AppStore.self) private var store
    @State private var resp: LedgerListResponse?

    public init() {}

    public var body: some View {
        List {
            if let resp {
                Section {
                    HStack {
                        Text("哈希链完整性")
                        Spacer()
                        Label(resp.chainValid ? "校验通过" : "异常", systemImage: resp.chainValid ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(resp.chainValid ? .green : .red)
                    }
                    HStack {
                        Text("总记录数")
                        Spacer()
                        Text("\(resp.total) 条").foregroundStyle(.secondary)
                    }
                }
                Section("最近操作") {
                    ForEach(resp.entries.reversed()) { ent in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("#\(ent.seq) \(ent.tool)")
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Text(ent.state)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if !ent.summary.isEmpty {
                                Text(ent.summary)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("操作账本")
        .navigationBarTitleDisplayMode(.inline)
        .task { resp = try? await store.api?.getLedger(limit: 120) }
    }
}
