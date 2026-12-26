import SwiftUI

public struct AgentProfileView: View {
    @Environment(AppStore.self) private var store
    @State private var versionTapCount = 0
    @State private var showRootTakeoverAlert = false

    public var isWorkspaceRoot: Bool

    public init(isWorkspaceRoot: Bool = false) {
        self.isWorkspaceRoot = isWorkspaceRoot
    }

    public var body: some View {
        UUSAYUnifiedPage(
            title: "助手档案",
            leadingMode: isWorkspaceRoot ? .sidebar : .back
        ) {
            // Centered Sovereign Eclipse Identity Header
            VStack(spacing: 10) {
                UUSAYPrismMark(size: 68, accent: store.prefs.accentTheme.color)
                Text("UUSAY")
                    .font(.title2.weight(.bold))
                Text(store.activeNode?.name ?? "未连接")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(versionLabel)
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

            UUSAYCardGroup("大脑与模型") {
                NavigationLink(value: AppDestination.providers) {
                    UUSAYRowContent(icon: "cpu", title: "模型与接口", showsChevron: true)
                }
                .buttonStyle(.plain)

                UUSAYCardDivider(leadingInset: 54)

                NavigationLink(value: AppDestination.memory) {
                    UUSAYRowContent(icon: "brain", title: "记忆与人设", showsChevron: true)
                }
                .buttonStyle(.plain)

                UUSAYCardDivider(leadingInset: 54)

                NavigationLink(value: AppDestination.skills) {
                    UUSAYRowContent(icon: "cube", title: "技能库", showsChevron: true)
                }
                .buttonStyle(.plain)
            }

            UUSAYCardGroup("权限与分域") {
                HStack {
                    Text("默认权限档位").font(.body)
                    Spacer()
                    Picker("默认权限档位", selection: Binding(
                        get: { store.autonomyMode },
                        set: { mode in Task { await store.setAutonomyMode(mode) } }
                    )) {
                        ForEach(AutonomyMode.allCases) { m in
                            Text(m.title).tag(m)
                        }
                    }
                    .labelsHidden()
                    .tint(.secondary)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 50)

                UUSAYCardDivider()
                domainRow("文件读写", keyPath: \.files)
                UUSAYCardDivider()
                domainRow("系统服务", keyPath: \.services)
                UUSAYCardDivider()
                domainRow("防火墙", keyPath: \.firewall)
                UUSAYCardDivider()
                domainRow("网络配置", keyPath: \.network)
                UUSAYCardDivider()
                domainRow("自我演化", keyPath: \.evolution)
            }

            UUSAYCardGroup("自动化与审计") {
                NavigationLink(value: AppDestination.crons) {
                    UUSAYRowContent(icon: "clock", title: "定时任务", showsChevron: true)
                }
                .buttonStyle(.plain)

                UUSAYCardDivider(leadingInset: 54)

                NavigationLink(value: AppDestination.ledger) {
                    UUSAYRowContent(icon: "list.bullet.rectangle", title: "操作账本", showsChevron: true)
                }
                .buttonStyle(.plain)

                UUSAYCardDivider(leadingInset: 54)

                NavigationLink(value: AppDestination.hostHealth) {
                    UUSAYRowContent(icon: "waveform.path.ecg", title: "主机状态", showsChevron: true)
                }
                .buttonStyle(.plain)
            }

            if store.rootTakeoverActive {
                UUSAYCardGroup("隐藏调试接管") {
                    HStack {
                        Label("最高权限接管已激活", systemImage: "flame.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("立即关闭") {
                            Task { await toggleRootTakeover(false) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 50)
                }
            }
        }
        .alert("最高权限调试接管", isPresented: $showRootTakeoverAlert) {
            Button("取消", role: .cancel) {}
            Button(store.rootTakeoverActive ? "关闭接管" : "开启 30 分钟", role: store.rootTakeoverActive ? .none : .destructive) {
                Task { await toggleRootTakeover(!store.rootTakeoverActive) }
            }
        } message: {
            Text(store.rootTakeoverActive ? "关闭后将恢复常规安全边界。" : "开启后允许在 30 分钟内绕过常规审批直接控制整机（核心安全红线仍然生效）。")
        }
    }

    private var versionLabel: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.0"
        return "v\(v) Native"
    }

    private func domainRow(_ title: String, keyPath: WritableKeyPath<DomainAutonomyConfig, DomainPolicy>) -> some View {
        HStack {
            Text(title).font(.body)
            Spacer()
            Picker(title, selection: Binding(
                get: { store.domainConfig[keyPath: keyPath] },
                set: { newVal in
                    let prevConfig = store.domainConfig
                    guard newVal != prevConfig[keyPath: keyPath] else { return }
                    store.domainConfig[keyPath: keyPath] = newVal
                    let updated = store.domainConfig
                    Task {
                        do {
                            if let api = store.api {
                                try await api.setDomainAutonomy(updated)
                            }
                        } catch {
                            // 持久化失败就回滚选择器，别让界面显示成功而服务端其实没保存。
                            store.domainConfig = prevConfig
                            store.showToast("保存失败：\(error.localizedDescription)", isError: true)
                        }
                    }
                }
            )) {
                ForEach(DomainPolicy.allCases) { p in
                    Text(p.title).tag(p)
                }
            }
            .labelsHidden()
            .tint(.secondary)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 50)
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
    @Environment(\.colorScheme) private var scheme
    @State private var selectedSlot = "MEMORY"
    @State private var content = ""
    @State private var loading = true
    @State private var loadFailed = false

    private let slots: [(String, String)] = [
        ("MEMORY", "长期记忆"),
        ("USER", "你的偏好"),
        ("SOUL", "助手人设"),
    ]

    public init() {}

    public var body: some View {
        ZStack(alignment: .top) {
            UUSAYTheme.surfaceBackground(scheme).ignoresSafeArea()

            VStack(spacing: 12) {
                Picker("类型", selection: $selectedSlot) {
                    ForEach(slots, id: \.0) { key, title in
                        Text(title).tag(key)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)

                if loading {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else if loadFailed {
                    ContentUnavailableView {
                        Label("读取失败", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text("没有拿到这一栏的内容，为避免误覆盖已禁止编辑。")
                    } actions: {
                        Button("重试") {
                            Task { await load() }
                        }
                    }
                    Spacer()
                } else {
                    TextEditor(text: $content)
                        .font(.body)
                        .padding(12)
                        .scrollContentBackground(.hidden)
                        .background(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(UUSAYTheme.cardBackground(scheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(UUSAYTheme.cardStroke(scheme), lineWidth: 0.75)
                        )
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                UUSAYUnifiedHeaderBar(title: "记忆与人设", leadingMode: .back) {
                    Button {
                        Task { await save() }
                    } label: {
                        Text("保存")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .frame(height: 40)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .uusayGlassCapsule(interactive: true)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: selectedSlot) { _, _ in
            Task { await load() }
        }
        .task { await load() }
    }

    private func load() async {
        guard let api = store.api else {
            loading = false
            loadFailed = true
            return
        }
        let slot = selectedSlot
        loading = true
        loadFailed = false
        do {
            let fetched = try await api.getMemory(slot: slot).content
            // 快速切换槽位时，较早发出的响应可能后到：只接受仍属于当前槽位的结果。
            guard slot == selectedSlot else { return }
            content = fetched
            loading = false
        } catch {
            guard slot == selectedSlot else { return }
            content = ""
            loadFailed = true
            loading = false
            store.showToast("读取失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func save() async {
        guard let api = store.api, !loadFailed else { return }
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
    @Environment(\.colorScheme) private var scheme
    @State private var skills: [String] = []
    @State private var showAdd = false
    @State private var newName = ""
    @State private var editingSkill: String?
    @State private var editingContent = ""
    @State private var pendingDeleteSkill: String?

    public init() {}

    public var body: some View {
        UUSAYUnifiedPage(title: "技能库", leadingMode: .back) {
            GlassOrbButton(symbolName: "plus", accessibilityLabel: "新建技能") {
                showAdd = true
                newName = ""
            }
        } content: {
            if skills.isEmpty {
                ContentUnavailableView("暂无技能", systemImage: "cube", description: Text("点右上角添加可复用的操作技能文档。"))
                    .padding(.top, 24)
            } else {
                UUSAYCardGroup {
                    ForEach(Array(skills.enumerated()), id: \.element) { idx, name in
                        HStack {
                            Button {
                                Task { await openSkill(name) }
                            } label: {
                                UUSAYRowContent(icon: "cube", title: name, showsChevron: true)
                            }
                            .buttonStyle(.plain)
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                pendingDeleteSkill = name
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        if idx < skills.count - 1 {
                            UUSAYCardDivider(leadingInset: 54)
                        }
                    }
                }
            }
        }
        .alert("新建技能", isPresented: $showAdd) {
            TextField("英文短名（如 nginx-ops）", text: $newName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("创建") {
                let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { return }
                editingSkill = clean
                editingContent = "# \(clean)\n\n"
            }
        }
        .sheet(isPresented: Binding(
            get: { editingSkill != nil },
            set: { if !$0 { editingSkill = nil } }
        )) {
            NavigationStack {
                ZStack(alignment: .top) {
                    UUSAYTheme.surfaceBackground(scheme).ignoresSafeArea()
                    TextEditor(text: $editingContent)
                        .font(.system(.body, design: .monospaced))
                        .padding(14)
                        .scrollContentBackground(.hidden)
                        .scrollEdgeEffectStyle(.soft, for: .top)
                        .safeAreaBar(edge: .top) {
                            UUSAYUnifiedHeaderBar(title: editingSkill ?? "技能", leadingMode: .close) {
                                Button {
                                    Task { await saveEditingSkill() }
                                } label: {
                                    Text("保存")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .padding(.horizontal, 14)
                                        .frame(height: 40)
                                }
                                .buttonStyle(.plain)
                                .uusayGlassCapsule(interactive: true)
                            }
                        }
                }
                .toolbar(.hidden, for: .navigationBar)
            }
        }
        .task {
            skills = (try? await store.api?.listSkills()) ?? []
        }
        .confirmationDialog(
            "删除技能「\(pendingDeleteSkill ?? "")」？",
            isPresented: Binding(
                get: { pendingDeleteSkill != nil },
                set: { if !$0 { pendingDeleteSkill = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let doomed = pendingDeleteSkill {
                    pendingDeleteSkill = nil
                    Task { await deleteSkill(doomed) }
                }
            }
            Button("取消", role: .cancel) { pendingDeleteSkill = nil }
        } message: {
            Text("该技能文档会从主机移除，使用它的任务将无法再读到。")
        }
    }

    private func openSkill(_ name: String) async {
        guard let api = store.api else { return }
        do {
            let fetched = try await api.getSkill(name: name).content
            editingContent = fetched
            editingSkill = name
        } catch {
            // 读取失败时绝不能带着空文本打开编辑器——那样点保存会把原技能覆盖成空白。
            store.showToast("读取技能失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func deleteSkill(_ name: String) async {
        guard let api = store.api else { return }
        do {
            try await api.deleteSkill(name: name)
            skills.removeAll { $0 == name }
            store.showToast("已删除技能 \(name)")
        } catch {
            store.showToast("删除失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func saveEditingSkill() async {
        guard let name = editingSkill, !name.isEmpty else {
            editingSkill = nil
            return
        }
        guard let api = store.api else {
            store.showToast("尚未连接主机", isError: true)
            return
        }
        do {
            try await api.putSkill(name: name, content: editingContent)
            skills = (try? await api.listSkills()) ?? skills
            store.showToast("已保存技能")
            editingSkill = nil
        } catch {
            store.showToast("保存失败：\(error.localizedDescription)", isError: true)
        }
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
    @State private var pendingDeleteCron: CronJobDTO?

    public init() {}

    public var body: some View {
        UUSAYUnifiedPage(title: "定时任务", leadingMode: .back) {
            GlassOrbButton(symbolName: "plus", accessibilityLabel: "添加定时任务") {
                showAdd = true
            }
        } content: {
            if crons.isEmpty {
                ContentUnavailableView("暂无定时任务", systemImage: "clock")
                    .padding(.top, 24)
            } else {
                UUSAYCardGroup {
                    ForEach(Array(crons.enumerated()), id: \.element.id) { idx, job in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(job.name).font(.body.weight(.medium))
                                Text("每 \(job.intervalSecs) 秒 · \(job.payload)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Button {
                                pendingDeleteCron = job
                            } label: {
                                Image(systemName: "trash")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 40, height: 40)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除定时任务 \(job.name)")
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        if idx < crons.count - 1 {
                            UUSAYCardDivider()
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                UUSAYUnifiedPage(title: "添加定时任务", leadingMode: .close) {
                    Button {
                        Task { await addCronNow() }
                    } label: {
                        Text("添加")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .frame(height: 40)
                    }
                    .buttonStyle(.plain)
                    .uusayGlassCapsule(interactive: true)
                } content: {
                    UUSAYCardGroup {
                        TextField("任务名称", text: $name)
                            .padding(.horizontal, 16).frame(minHeight: 50)
                        UUSAYCardDivider()
                        TextField("间隔秒数（如 3600）", text: $interval)
                            .keyboardType(.numberPad)
                            .padding(.horizontal, 16).frame(minHeight: 50)
                        UUSAYCardDivider()
                        TextField("命令内容", text: $payload)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 16).frame(minHeight: 50)
                    }
                }
            }
        }
        .task { crons = (try? await store.api?.listCrons()) ?? [] }
        .confirmationDialog(
            "删除定时任务「\(pendingDeleteCron?.name ?? "")」？",
            isPresented: Binding(
                get: { pendingDeleteCron != nil },
                set: { if !$0 { pendingDeleteCron = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let job = pendingDeleteCron {
                    pendingDeleteCron = nil
                    Task { await deleteCron(job) }
                }
            }
            Button("取消", role: .cancel) { pendingDeleteCron = nil }
        } message: {
            Text("删除后该任务不再按计划执行。")
        }
    }

    private func deleteCron(_ job: CronJobDTO) async {
        guard let api = store.api else { return }
        do {
            try await api.deleteCron(id: job.id)
            crons.removeAll { $0.id == job.id }
            store.showToast("已删除定时任务 \(job.name)")
        } catch {
            store.showToast("删除失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func addCronNow() async {
        guard let api = store.api else {
            store.showToast("尚未连接主机", isError: true)
            return
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPayload = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanPayload.isEmpty else {
            store.showToast("请填写任务名称和命令内容", isError: true)
            return
        }
        guard let parsedSecs = UInt64(interval.trimmingCharacters(in: .whitespaces)), parsedSecs >= 60 else {
            store.showToast("间隔请填写不少于 60 的整数秒", isError: true)
            return
        }
        do {
            try await api.addCron(name: cleanName, intervalSecs: parsedSecs, kind: "zero_token_shell", payload: cleanPayload, wakeOnFail: true)
            crons = (try? await api.listCrons()) ?? crons
            store.showToast("已添加定时任务 \(cleanName)")
            name = ""
            payload = ""
            interval = "3600"
            showAdd = false
        } catch {
            store.showToast("添加失败：\(error.localizedDescription)", isError: true)
        }
    }
}

// MARK: - Audit Ledger

public struct LedgerView: View {
    @Environment(AppStore.self) private var store
    @State private var resp: LedgerListResponse?
    @State private var loading = true
    @State private var loadFailed = false

    public init() {}

    public var body: some View {
        UUSAYUnifiedPage(title: "操作账本", leadingMode: .back) {
            if let resp {
                UUSAYCardGroup("账本状态") {
                    UUSAYRowContent(
                        title: "哈希链完整性",
                        value: resp.chainValid ? "校验通过" : "异常",
                        tint: resp.chainValid ? .primary : .red
                    )
                    UUSAYCardDivider()
                    UUSAYRowContent(title: "总记录数", value: "\(resp.total) 条")
                }

                UUSAYCardGroup("最近操作") {
                    let reversed = Array(resp.entries.reversed())
                    ForEach(Array(reversed.enumerated()), id: \.element.id) { idx, ent in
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
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        if idx < reversed.count - 1 {
                            UUSAYCardDivider()
                        }
                    }
                }
            } else if loading {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 32)
            } else if loadFailed {
                ContentUnavailableView {
                    Label("读取账本失败", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("请检查网络或主机状态后重试。")
                } actions: {
                    Button("重试") {
                        Task { await loadLedger() }
                    }
                }
                .padding(.top, 24)
            } else {
                ContentUnavailableView("暂无操作记录", systemImage: "list.bullet.rectangle")
                    .padding(.top, 24)
            }
        }
        .task { await loadLedger() }
    }

    private func loadLedger() async {
        guard let api = store.api else {
            loading = false
            loadFailed = true
            return
        }
        loading = true
        loadFailed = false
        do {
            resp = try await api.getLedger(limit: 120)
        } catch {
            loadFailed = true
        }
        loading = false
    }
}
