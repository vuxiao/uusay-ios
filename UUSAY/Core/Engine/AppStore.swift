import Foundation
import Network
import SwiftUI

public enum WorkspaceTab: Hashable, Sendable {
    case chat
    case terminal
    case files
    case hostHealth
    case agentProfile
}

public enum AppDestination: Hashable, Sendable {
    case terminal
    case files(initialPath: String)
    case editor(path: String)
    case hostHealth
    case outbox
    case agentProfile
    case providers
    case memory
    case skills
    case crons
    case ledger
}

public struct TerminalEntry: Identifiable, Sendable {
    public let id = UUID()
    public let command: String
    public var cwd: String
    public var output: String
    /// `nil` means the command is still running / streaming.
    public var exitOk: Bool?
    public var durationMs: UInt64
    public let startedAt: Date
    public var isRunning: Bool

    public init(
        command: String,
        cwd: String,
        output: String = "",
        exitOk: Bool? = nil,
        durationMs: UInt64 = 0,
        startedAt: Date = Date(),
        isRunning: Bool = false
    ) {
        self.command = command
        self.cwd = cwd
        self.output = output
        self.exitOk = exitOk
        self.durationMs = durationMs
        self.startedAt = startedAt
        self.isRunning = isRunning
    }
}

public struct ModelOption: Identifiable, Equatable, Sendable {
    public let providerId: String
    public let providerName: String
    public let model: String
    public var id: String { "\(providerId)::\(model)" }
}

private struct SWRCacheSnapshot: Codable {
    var sessions: [SessionSummary] = []
    var providers: [ProviderDTO] = []
    var activeProviderId: String?
    var autonomyMode: AutonomyMode = .strictOutbox
}

@MainActor
@Observable
public final class AppStore {
    public let prefs = PreferencesStore()
    public let voice = VoiceDictationEngine()

    public var nodes: [ServerNodeProfile] = []
    public var activeNode: ServerNodeProfile?
    public var api: APIClient?
    public var isLocked = false
    public var isOffline = false

    // Navigation & Spatial Causality Shell State
    public var activeTab: WorkspaceTab = .chat
    public var path = NavigationPath()
    public var isSidebarOpen = false
    public var isSidebarSearchActive = false
    public var showSettingsSheet = false
    public var showConnectSheet = false
    public var toast: ToastMessage?

    // Optional speech stopper hooked by MessageSpeechPlayer
    @ObservationIgnored
    public var stopSpeechHandler: (() -> Void)?

    // Cached Server State (SWR)
    public var sessions: [SessionSummary] = []
    public var runningSessionIDs: Set<String> = []
    public var providers: [ProviderDTO] = []
    public var activeProviderId: String?
    public var selectedModelName: String = ""
    public var status: StatusResponse?
    public var autonomyMode: AutonomyMode = .strictOutbox
    public var domainConfig = DomainAutonomyConfig()
    public var outboxItems: [OutboxItemDTO] = []
    public var isRefreshing = false

    // Persisted Terminal State
    public var terminalEntries: [TerminalEntry] = []
    public var terminalCwd: String = "/root"
    public var terminalHistory: [String] = []
    public var terminalScriptMode = false

    // Active Chat
    public let chat = ChatViewModel()

    private let pathMonitor = NWPathMonitor()
    private var toastTask: Task<Void, Never>?

    public init() {
        let savedNodes = KeychainStore.loadProfiles()
        self.nodes = savedNodes
        let activeId = KeychainStore.loadActiveNodeId()
        let picked = savedNodes.first(where: { $0.id == activeId }) ?? savedNodes.first
        self.activeNode = picked
        if let picked, let token = KeychainStore.loadToken(forNodeId: picked.id) {
            self.api = APIClient(baseURL: picked.baseURL, token: token)
            // 只有设备确实具备密码/生物识别能力时才上锁，避免无密码设备被永久锁死在封面。
            self.isLocked = prefs.faceIDLockEnabled && BiometricAuth.canUseBiometrics()
            loadSWRCache(nodeId: picked.id)
        } else if !ProcessInfo.processInfo.arguments.contains("-uitest-skip-connect") {
            // UI-verification launches with no saved node go straight to the
            // empty chat canvas instead of the blocking connect sheet.
            self.showConnectSheet = true
        }
        startNetworkMonitor()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest-demo-sessions") {
            seedDemoSessions()
        }
        if ProcessInfo.processInfo.arguments.contains("-uitest-sidebar-mid") {
            isSidebarOpen = true
        }
        #endif
    }

    #if DEBUG
    private func seedDemoSessions() {
        let now = UInt64(Date().timeIntervalSince1970)
        sessions = [
            SessionSummary(id: "demo-1", title: "第一条历史对话", createdAt: now - 300, updatedAt: now - 10, messageCount: 60),
            SessionSummary(id: "demo-2", title: "第二条历史对话", createdAt: now - 600, updatedAt: now - 20, messageCount: 60),
            SessionSummary(id: "demo-3", title: "第三条历史对话", createdAt: now - 900, updatedAt: now - 30, messageCount: 60),
        ]
    }

    private static func demoMessages(for id: String) -> [String] {
        var texts: [String] = []
        let tail = id == "demo-1" ? "第一条" : (id == "demo-2" ? "第二条" : "第三条")
        for i in 0..<28 {
            if i % 2 == 0 {
                texts.append("这是第 \(i / 2 + 1) 轮提问，用来验证切换对话时的滚动和渲染。")
            } else {
                texts.append("这是第 \(i / 2 + 1) 轮回复：正文需要保持可读、可选中，并且在最顶部时不被顶栏遮挡。")
            }
        }
        texts.append("这是\(tail)历史对话的末尾回复。")
        return texts
    }
    #endif

    public var isConnected: Bool { api != nil && activeNode != nil }

    public var rootTakeoverActive: Bool {
        status?.rootTakeover.active ?? false
    }

    public var pendingOutboxCount: Int {
        let fromList = outboxItems.filter(\.isPending).count
        return max(fromList, status?.pendingOutbox ?? 0)
    }

    public var availableModelOptions: [ModelOption] {
        var opts: [ModelOption] = []
        for p in providers {
            for m in p.pickerModels {
                opts.append(ModelOption(providerId: p.id, providerName: p.name, model: m))
            }
        }
        return opts
    }

    public var activeModelDisplayName: String {
        if !selectedModelName.isEmpty { return selectedModelName }
        if let p = providers.first(where: { $0.id == activeProviderId }) ?? providers.first(where: \.active) {
            return p.model.isEmpty ? p.name : p.model
        }
        return "UUSAY"
    }

    public var activeProviderForChat: ProviderDTO? {
        if let pid = activeProviderId, let p = providers.first(where: { $0.id == pid }) {
            return p
        }
        return providers.first(where: \.active) ?? providers.first(where: { $0.enabled && $0.hasKey })
    }

    public var nonEmptySessions: [SessionSummary] {
        sessions.filter { $0.messageCount > 0 || runningSessionIDs.contains($0.id) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public var hasSidebarDot: Bool {
        pendingOutboxCount > 0 || !runningSessionIDs.isEmpty || rootTakeoverActive
    }

    public var sidebarDotColor: Color {
        if rootTakeoverActive { return .orange }
        if pendingOutboxCount > 0 { return .orange }
        return prefs.accentTheme.color
    }

    // MARK: - Network Monitor

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] nwPath in
            let offline = nwPath.status != .satisfied
            Task { @MainActor [weak self] in
                self?.isOffline = offline
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "com.uusay.netmonitor"))
    }

    // MARK: - Toast

    public func showToast(_ text: String, isError: Bool = false) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            toast = ToastMessage(text: text, isError: isError)
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(isError ? 3.2 : 2.1))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                self?.toast = nil
            }
        }
    }

    // MARK: - Server Nodes & Auth

    public func connect(name: String, baseURL: String, token: String) async throws {
        let normalized = ServerNodeProfile.normalize(baseURL)
        guard !normalized.isEmpty, normalized.hasPrefix("http") else {
            throw APIError.invalidURL
        }
        let client = APIClient(baseURL: normalized, token: token)
        let ok = try await client.verifyLogin()
        guard ok else { throw APIError.unauthorized }

        let existing = nodes.first(where: { $0.baseURL == normalized })
        let node = ServerNodeProfile(
            id: existing?.id ?? UUID().uuidString,
            name: name.trimmingCharacters(in: .whitespaces).isEmpty ? (URL(string: normalized)?.host ?? "uusay-001") : name,
            baseURL: normalized
        )
        KeychainStore.saveToken(token, forNodeId: node.id)
        if let idx = nodes.firstIndex(where: { $0.id == node.id }) {
            nodes[idx] = node
        } else {
            nodes.insert(node, at: 0)
        }
        KeychainStore.saveProfiles(nodes)
        KeychainStore.saveActiveNodeId(node.id)
        await chat.stopAllStreamsAndAbort(api: api)
        chat.resetAll(prefs: prefs)
        stopSpeechHandler?()
        voice.cancel()
        activeNode = node
        api = client
        isLocked = false
        showConnectSheet = false
        activeTab = .chat
        path = NavigationPath()
        resetServerScopedState()
        loadSWRCache(nodeId: node.id)
        showToast("已连接到 \(node.name)")
        await refreshAll()
    }

    /// 切换/重连节点时先清空上一个节点的瞬时状态，避免把旧主机的状态、待办、
    /// 运行中会话或模型名短暂显示到新主机上。
    private func resetServerScopedState() {
        sessions = []
        providers = []
        activeProviderId = nil
        selectedModelName = ""
        status = nil
        autonomyMode = .strictOutbox
        domainConfig = DomainAutonomyConfig()
        outboxItems = []
        runningSessionIDs = []
    }

    public func switchNode(_ node: ServerNodeProfile) async {
        guard let token = KeychainStore.loadToken(forNodeId: node.id) else {
            showConnectSheet = true
            return
        }
        stopSpeechHandler?()
        voice.cancel()
        await chat.stopAllStreamsAndAbort(api: api)
        chat.resetAll(prefs: prefs)
        activeNode = node
        KeychainStore.saveActiveNodeId(node.id)
        api = APIClient(baseURL: node.baseURL, token: token)
        resetServerScopedState()
        loadSWRCache(nodeId: node.id)
        activeTab = .chat
        path = NavigationPath()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
            isSidebarOpen = false
            isSidebarSearchActive = false
        }
        await refreshAll()
    }

    public func disconnectActiveNode() async {
        stopSpeechHandler?()
        voice.cancel()
        await chat.stopAllStreamsAndAbort(api: api)
        if let api { await api.logout() }
        if let node = activeNode {
            KeychainStore.deleteToken(forNodeId: node.id)
            nodes.removeAll { $0.id == node.id }
            KeychainStore.saveProfiles(nodes)
        }
        activeNode = nil
        api = nil
        resetServerScopedState()
        KeychainStore.saveActiveNodeId(nil)
        activeTab = .chat
        path = NavigationPath()
        chat.resetAll(prefs: prefs)
        showConnectSheet = true
    }

    public func unlockWithBiometrics() async {
        let ok = await BiometricAuth.authenticate()
        if ok {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                isLocked = false
            }
        } else {
            showToast("身份验证未通过，请重试", isError: true)
        }
    }

    // MARK: - Refresh

    public func refreshAll() async {
        guard let api else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            async let sessTask = api.listSessions()
            async let provTask = api.listProviders()
            async let statTask = api.getStatus()
            async let outTask = api.listOutbox()
            async let domTask = api.getDomainAutonomy()

            let (sess, prov, stat, out, dom) = try await (sessTask, provTask, statTask, outTask, domTask)
            self.sessions = sess
            self.providers = prov.providers
            self.activeProviderId = prov.activeProviderId
            if let ap = prov.providers.first(where: { $0.id == prov.activeProviderId }) ?? prov.providers.first(where: \.active) {
                self.selectedModelName = ap.model
            }
            self.status = stat
            self.autonomyMode = stat.parsedAutonomyMode
            self.outboxItems = out
            self.domainConfig = dom.domains
            saveSWRCache()
        } catch APIError.unauthorized {
            showToast("登录已失效，请重新验证口令", isError: true)
            showConnectSheet = true
        } catch {
            if !isOffline {
                showToast(error.localizedDescription, isError: true)
            }
        }
    }

    public func refreshSessionsOnly() async {
        guard let api else { return }
        if let list = try? await api.listSessions() {
            self.sessions = list
            saveSWRCache()
        }
    }

    public func refreshOutboxOnly() async {
        guard let api else { return }
        if let items = try? await api.listOutbox() {
            self.outboxItems = items
        }
    }

    // MARK: - Autonomy & Models

    public func setAutonomyMode(_ mode: AutonomyMode) async {
        guard let api else { return }
        let prev = autonomyMode
        autonomyMode = mode
        HapticsEngine.button(prefs, style: .light)
        do {
            try await api.setAutonomyMode(mode, syncDomains: true)
            showToast("已切换到「\(mode.title)」")
            await refreshAll()
        } catch {
            autonomyMode = prev
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func selectModel(_ option: ModelOption) async {
        guard let api else { return }
        let prevProviderId = activeProviderId
        let prevModelName = selectedModelName
        activeProviderId = option.providerId
        selectedModelName = option.model
        HapticsEngine.button(prefs, style: .light)
        do {
            try await api.setActiveProvider(id: option.providerId, model: option.model)
            showToast("已切换到 \(option.model)")
        } catch {
            // 失败回滚，避免顶栏显示已切换但服务端仍是旧模型。
            activeProviderId = prevProviderId
            selectedModelName = prevModelName
            showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Spatial Causality Navigation

    public func selectTab(_ tab: WorkspaceTab) {
        HapticsEngine.button(prefs, style: .light)
        activeTab = tab
        path = NavigationPath()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
            isSidebarOpen = false
            isSidebarSearchActive = false
        }
    }

    public func startNewChat() {
        HapticsEngine.button(prefs, style: .light)
        stopSpeechHandler?()
        voice.cancel()
        chat.resetDraft(prefs: prefs)
        activeTab = .chat
        path = NavigationPath()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
            isSidebarOpen = false
            isSidebarSearchActive = false
        }
    }

    public func openSession(_ summary: SessionSummary) async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest-demo-sessions") {
            HapticsEngine.button(prefs, style: .light)
            stopSpeechHandler?()
            voice.cancel()
            activeTab = .chat
            path = NavigationPath()
            withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                isSidebarOpen = false
                isSidebarSearchActive = false
            }
            chat.loadDemoSession(id: summary.id, title: summary.title, messages: Self.demoMessages(for: summary.id))
            return
        }
        #endif
        guard let api else { return }
        HapticsEngine.button(prefs, style: .light)
        stopSpeechHandler?()
        voice.cancel()
        activeTab = .chat
        path = NavigationPath()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
            isSidebarOpen = false
            isSidebarSearchActive = false
        }
        await chat.loadSession(id: summary.id, title: prefs.displayTitle(for: summary), api: api, prefs: prefs)
    }

    public func deleteSession(_ summary: SessionSummary) async {
        guard let api else { return }
        do {
            try await api.deleteSession(id: summary.id)
            sessions.removeAll { $0.id == summary.id }
            prefs.pinnedSessionIDs.removeAll { $0 == summary.id }
            prefs.customSessionTitles.removeValue(forKey: summary.id)
            chat.forgetSession(id: summary.id)
            saveSWRCache()
            showToast("已删除对话")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func push(_ destination: AppDestination) {
        HapticsEngine.button(prefs, style: .light)
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
            isSidebarOpen = false
            isSidebarSearchActive = false
        }
        path.append(destination)
    }

    // MARK: - SWR Disk Cache

    private func cacheURL(nodeId: String) -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("uusay_swr_\(nodeId).json")
    }

    private func loadSWRCache(nodeId: String) {
        guard let url = cacheURL(nodeId: nodeId),
              let data = try? Data(contentsOf: url),
              let snap = try? JSONDecoder().decode(SWRCacheSnapshot.self, from: data) else { return }
        self.sessions = snap.sessions
        self.providers = snap.providers
        self.activeProviderId = snap.activeProviderId
        self.autonomyMode = snap.autonomyMode
    }

    private func saveSWRCache() {
        guard let nodeId = activeNode?.id, let url = cacheURL(nodeId: nodeId) else { return }
        let snap = SWRCacheSnapshot(
            sessions: sessions,
            providers: providers,
            activeProviderId: activeProviderId,
            autonomyMode: autonomyMode
        )
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: url, options: .atomic)
        }
    }

    public func localCacheSizeBytes() -> UInt64 {
        guard let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: UInt64 = 0
        for url in files {
            if let sz = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += UInt64(max(0, sz))
            }
        }
        return total
    }

    public func clearLocalCache() {
        if let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
           let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for url in files {
                try? FileManager.default.removeItem(at: url)
            }
        }
        URLCache.shared.removeAllCachedResponses()
        showToast("已清除本地缓存")
    }
}
