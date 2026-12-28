import Foundation

// MARK: - Recursive Sendable JSON Value

public enum JSONValue: Sendable, Codable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? container.decode(Double.self) {
            self = .number(n)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let a = try? container.decode([JSONValue].self) {
            self = .array(a)
        } else if let o = try? container.decode([String: JSONValue].self) {
            self = .object(o)
        } else {
            self = .null
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .number(let n): try container.encode(n)
        case .bool(let b): try container.encode(b)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        case .null: try container.encodeNil()
        }
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    public var doubleValue: Double? {
        if case .number(let n) = self { return n }
        return nil
    }

    public var intValue: Int? {
        if case .number(let n) = self { return Int(n) }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var prettyString: String {
        guard let data = try? JSONEncoder.pretty.encode(self),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}

extension JSONEncoder {
    static let pretty: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
}

// MARK: - Server Connection Profile

public struct ServerNodeProfile: Sendable, Codable, Identifiable, Equatable {
    public let id: String
    public var name: String
    public var baseURL: String

    public init(id: String = UUID().uuidString, name: String, baseURL: String) {
        self.id = id
        self.name = name
        self.baseURL = Self.normalize(baseURL)
    }

    public static func normalize(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    public var displayHost: String {
        URL(string: baseURL)?.host ?? baseURL
    }
}

// MARK: - Autonomy & Permissions

public enum AutonomyMode: String, Sendable, Codable, CaseIterable, Identifiable {
    case observeOnly = "observe_only"
    case strictOutbox = "strict_outbox"
    case sovereignVerified = "sovereign_verified"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .observeOnly: return "只读观察"
        case .strictOutbox: return "询问确认"
        case .sovereignVerified: return "自主执行"
        }
    }

    public var shortTitle: String {
        switch self {
        case .observeOnly: return "只读"
        case .strictOutbox: return "询问"
        case .sovereignVerified: return "自主"
        }
    }

    public var subtitle: String {
        switch self {
        case .observeOnly: return "只看不改，安全查看状态与文件"
        case .strictOutbox: return "改动和命令先发卡片问你确认"
        case .sovereignVerified: return "日常操作直接完成，高危仍守底线"
        }
    }

    public var symbolName: String {
        switch self {
        case .observeOnly: return "eye"
        case .strictOutbox: return "checkmark.shield"
        case .sovereignVerified: return "bolt.shield"
        }
    }
}

public enum DomainPolicy: String, Sendable, Codable, CaseIterable, Identifiable {
    case autonomous = "autonomous"
    case approval = "approval"
    case readOnly = "read_only"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .autonomous: return "自主"
        case .approval: return "询问"
        case .readOnly: return "只读"
        }
    }
}

public struct DomainAutonomyConfig: Sendable, Codable, Equatable {
    public var files: DomainPolicy
    public var services: DomainPolicy
    public var firewall: DomainPolicy
    public var network: DomainPolicy
    public var evolution: DomainPolicy

    public init(
        files: DomainPolicy = .autonomous,
        services: DomainPolicy = .autonomous,
        firewall: DomainPolicy = .approval,
        network: DomainPolicy = .approval,
        evolution: DomainPolicy = .approval
    ) {
        self.files = files
        self.services = services
        self.firewall = firewall
        self.network = network
        self.evolution = evolution
    }
}

public struct DomainAutonomyResponse: Sendable, Codable {
    public let domains: DomainAutonomyConfig
    public let stats: JSONValue?
}

public struct AutonomyModeResponse: Sendable, Codable {
    public let mode: String
}

public struct RootTakeoverStatus: Sendable, Codable, Equatable {
    public let active: Bool
    public let expiresAt: UInt64

    enum CodingKeys: String, CodingKey {
        case active
        case expiresAt = "expires_at"
    }

    public init(active: Bool = false, expiresAt: UInt64 = 0) {
        self.active = active
        self.expiresAt = expiresAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        active = (try? c.decode(Bool.self, forKey: .active)) ?? false
        expiresAt = (try? c.decode(UInt64.self, forKey: .expiresAt)) ?? 0
    }
}

// MARK: - Host Status

public struct ProcessHealthMap: Sendable, Codable, Equatable {
    public let execd: Bool
    public let kerneld: Bool
    public let llmgw: Bool
    public let agentd: Bool
    public let console: Bool

    public init(
        execd: Bool = false,
        kerneld: Bool = false,
        llmgw: Bool = false,
        agentd: Bool = false,
        console: Bool = false
    ) {
        self.execd = execd
        self.kerneld = kerneld
        self.llmgw = llmgw
        self.agentd = agentd
        self.console = console
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        execd = (try? c.decode(Bool.self, forKey: .execd)) ?? false
        kerneld = (try? c.decode(Bool.self, forKey: .kerneld)) ?? false
        llmgw = (try? c.decode(Bool.self, forKey: .llmgw)) ?? false
        agentd = (try? c.decode(Bool.self, forKey: .agentd)) ?? false
        console = (try? c.decode(Bool.self, forKey: .console)) ?? false
    }

    public var aliveCount: Int {
        [execd, kerneld, llmgw, agentd, console].filter { $0 }.count
    }

    public var items: [(String, String, Bool)] {
        [
            ("执行引擎", "uusay-execd", execd),
            ("判定核心", "uusay-kerneld", kerneld),
            ("模型网关", "uusay-llmgw", llmgw),
            ("对话助手", "uusay-agentd", agentd),
            ("控制接口", "uusay-console", console),
        ]
    }
}

public struct StatusResponse: Sendable, Codable {
    public let service: String?
    public let version: String?
    public let uptimeSecs: UInt64
    public let kernelRssMib: Double
    public let consoleRssMib: Double
    public let autonomyMode: String
    public let rootTakeover: RootTakeoverStatus
    public let pendingOutbox: Int
    public let unknownCount: Int
    public let deadmanArmed: Int
    public let ledgerEntries: Int
    public let ledgerChainValid: Bool
    public let ledgerMerkleRoot: String?
    public let processes: ProcessHealthMap
    public let sessions: Int?
    public let vps: JSONValue?
    public let world: JSONValue?
    public let llmgw: JSONValue?
    public let agentd: JSONValue?

    enum CodingKeys: String, CodingKey {
        case service, version, processes, sessions, vps, world, llmgw, agentd
        case uptimeSecs = "uptime_secs"
        case kernelRssMib = "kernel_rss_mib"
        case consoleRssMib = "console_rss_mib"
        case autonomyMode = "autonomy_mode"
        case rootTakeover = "root_takeover"
        case pendingOutbox = "pending_outbox"
        case unknownCount = "unknown_count"
        case deadmanArmed = "deadman_armed"
        case ledgerEntries = "ledger_entries"
        case ledgerChainValid = "ledger_chain_valid"
        case ledgerMerkleRoot = "ledger_merkle_root"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        service = try? c.decode(String.self, forKey: .service)
        version = try? c.decode(String.self, forKey: .version)
        uptimeSecs = (try? c.decode(UInt64.self, forKey: .uptimeSecs)) ?? 0
        kernelRssMib = (try? c.decode(Double.self, forKey: .kernelRssMib)) ?? 0
        consoleRssMib = (try? c.decode(Double.self, forKey: .consoleRssMib)) ?? 0
        autonomyMode = (try? c.decode(String.self, forKey: .autonomyMode)) ?? AutonomyMode.strictOutbox.rawValue
        rootTakeover = (try? c.decode(RootTakeoverStatus.self, forKey: .rootTakeover)) ?? RootTakeoverStatus()
        pendingOutbox = (try? c.decode(Int.self, forKey: .pendingOutbox)) ?? 0
        unknownCount = (try? c.decode(Int.self, forKey: .unknownCount)) ?? 0
        deadmanArmed = (try? c.decode(Int.self, forKey: .deadmanArmed)) ?? 0
        ledgerEntries = (try? c.decode(Int.self, forKey: .ledgerEntries)) ?? 0
        ledgerChainValid = (try? c.decode(Bool.self, forKey: .ledgerChainValid)) ?? true
        ledgerMerkleRoot = try? c.decode(String.self, forKey: .ledgerMerkleRoot)
        processes = (try? c.decode(ProcessHealthMap.self, forKey: .processes)) ?? ProcessHealthMap()
        sessions = try? c.decode(Int.self, forKey: .sessions)
        vps = try? c.decode(JSONValue.self, forKey: .vps)
        world = try? c.decode(JSONValue.self, forKey: .world)
        llmgw = try? c.decode(JSONValue.self, forKey: .llmgw)
        agentd = try? c.decode(JSONValue.self, forKey: .agentd)
    }

    public var parsedAutonomyMode: AutonomyMode {
        AutonomyMode(rawValue: autonomyMode) ?? .strictOutbox
    }

    public var totalDaemonRssMib: Double {
        var total = kernelRssMib + consoleRssMib
        if let g = llmgw?.objectValue?["rss_mib"]?.doubleValue { total += g }
        if let a = agentd?.objectValue?["rss_mib"]?.doubleValue { total += a }
        if let execObj = vps?.objectValue?["execd_rss_mib"]?.doubleValue { total += execObj }
        return (total * 10).rounded() / 10
    }
}

public struct VerifyResultResponse: Sendable, Codable {
    public let ok: Bool
    public let output: String
}

// MARK: - Sessions & Chat Messages

public struct SessionSummary: Sendable, Codable, Identifiable, Equatable {
    public let id: String
    public let title: String
    public let createdAt: UInt64
    public let updatedAt: UInt64
    public let messageCount: Int
    public let ifcInteg: String?
    public let forkedFrom: String?

    enum CodingKeys: String, CodingKey {
        case id, title
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case messageCount = "message_count"
        case ifcInteg = "ifc_integ"
        case forkedFrom = "forked_from"
    }

    public init(
        id: String,
        title: String,
        createdAt: UInt64 = 0,
        updatedAt: UInt64 = 0,
        messageCount: Int = 0,
        ifcInteg: String? = nil,
        forkedFrom: String? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messageCount = messageCount
        self.ifcInteg = ifcInteg
        self.forkedFrom = forkedFrom
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        title = (try? c.decode(String.self, forKey: .title)) ?? "新对话"
        createdAt = (try? c.decode(UInt64.self, forKey: .createdAt)) ?? 0
        updatedAt = (try? c.decode(UInt64.self, forKey: .updatedAt)) ?? 0
        messageCount = (try? c.decode(Int.self, forKey: .messageCount)) ?? 0
        ifcInteg = try? c.decode(String.self, forKey: .ifcInteg)
        forkedFrom = try? c.decode(String.self, forKey: .forkedFrom)
    }
}

public struct ToolCallDTO: Sendable, Codable, Equatable {
    public let id: String
    public let name: String
    public let argumentsJson: String

    enum CodingKeys: String, CodingKey {
        case id, name
        case argumentsJson = "arguments_json"
    }

    public init(id: String, name: String, argumentsJson: String) {
        self.id = id
        self.name = name
        self.argumentsJson = argumentsJson
    }
}

public struct ChatMessageDTO: Sendable, Codable, Equatable {
    public let role: String
    public let content: String
    public let toolCalls: [ToolCallDTO]
    public let toolCallId: String?
    public let toolName: String?

    enum CodingKeys: String, CodingKey {
        case role, content
        case toolCalls = "tool_calls"
        case toolCallId = "tool_call_id"
        case toolName = "tool_name"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = (try? c.decode(String.self, forKey: .role)) ?? "assistant"
        content = (try? c.decode(String.self, forKey: .content)) ?? ""
        toolCalls = (try? c.decode([ToolCallDTO].self, forKey: .toolCalls)) ?? []
        toolCallId = try? c.decode(String.self, forKey: .toolCallId)
        toolName = try? c.decode(String.self, forKey: .toolName)
    }
}

public struct SessionDetail: Sendable, Codable {
    public let id: String
    public let title: String
    public let createdAt: UInt64
    public let updatedAt: UInt64
    public let messages: [ChatMessageDTO]
    public let forkedFrom: String?
    public let subagentRuns: [JSONValue]
    public let ifcInteg: String?

    enum CodingKeys: String, CodingKey {
        case id, title, messages
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case forkedFrom = "forked_from"
        case subagentRuns = "subagent_runs"
        case ifcContext = "ifc_context"
        case ifcInteg = "ifc_integ"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? "新对话"
        createdAt = (try? c.decode(UInt64.self, forKey: .createdAt)) ?? 0
        updatedAt = (try? c.decode(UInt64.self, forKey: .updatedAt)) ?? 0
        messages = (try? c.decode([ChatMessageDTO].self, forKey: .messages)) ?? []
        forkedFrom = try? c.decode(String.self, forKey: .forkedFrom)
        subagentRuns = (try? c.decode([JSONValue].self, forKey: .subagentRuns)) ?? []
        if let direct = try? c.decode(String.self, forKey: .ifcInteg), !direct.isEmpty {
            ifcInteg = direct
        } else if let ctx = try? c.decode(JSONValue.self, forKey: .ifcContext),
                  let integ = ctx.objectValue?["label"]?.objectValue?["integ"]?.stringValue {
            ifcInteg = integ
        } else {
            ifcInteg = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(messages, forKey: .messages)
        try c.encodeIfPresent(forkedFrom, forKey: .forkedFrom)
        try c.encode(subagentRuns, forKey: .subagentRuns)
        try c.encodeIfPresent(ifcInteg, forKey: .ifcInteg)
    }
}

public struct SessionGrantsResponse: Sendable, Codable {
    public let ok: Bool?
    public let grants: [String]
}

// MARK: - Providers & Models

public struct ProviderDTO: Sendable, Codable, Identifiable, Equatable {
    public let id: String
    public var name: String
    public var proto: String
    public var baseURL: String
    public var model: String
    public var maxTokens: Int
    public var temperature: Double
    public var enabled: Bool
    public var priority: Int
    public var clearance: String
    public var availableModels: [String]
    public var selectedModels: [String]
    public var hasKey: Bool
    public var active: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, model, temperature, enabled, priority, clearance, active
        case proto = "protocol"
        case baseURL = "base_url"
        case maxTokens = "max_tokens"
        case availableModels = "available_models"
        case selectedModels = "selected_models"
        case hasKey = "has_key"
    }

    public init(
        id: String,
        name: String,
        proto: String = "openai",
        baseURL: String,
        model: String,
        maxTokens: Int = 4096,
        temperature: Double = 0.2,
        enabled: Bool = true,
        priority: Int = 0,
        clearance: String = "internal",
        availableModels: [String] = [],
        selectedModels: [String] = [],
        hasKey: Bool = false,
        active: Bool = false
    ) {
        self.id = id
        self.name = name
        self.proto = proto
        self.baseURL = baseURL
        self.model = model
        self.maxTokens = maxTokens
        self.temperature = temperature
        self.enabled = enabled
        self.priority = priority
        self.clearance = clearance
        self.availableModels = availableModels
        self.selectedModels = selectedModels
        self.hasKey = hasKey
        self.active = active
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? id
        proto = (try? c.decode(String.self, forKey: .proto)) ?? "openai"
        baseURL = (try? c.decode(String.self, forKey: .baseURL)) ?? ""
        model = (try? c.decode(String.self, forKey: .model)) ?? ""
        maxTokens = (try? c.decode(Int.self, forKey: .maxTokens)) ?? 4096
        temperature = (try? c.decode(Double.self, forKey: .temperature)) ?? 0.2
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        priority = (try? c.decode(Int.self, forKey: .priority)) ?? 0
        clearance = (try? c.decode(String.self, forKey: .clearance)) ?? "internal"
        availableModels = (try? c.decode([String].self, forKey: .availableModels)) ?? []
        selectedModels = (try? c.decode([String].self, forKey: .selectedModels)) ?? []
        hasKey = (try? c.decode(Bool.self, forKey: .hasKey)) ?? false
        active = (try? c.decode(Bool.self, forKey: .active)) ?? false
    }

    public var pickerModels: [String] {
        guard enabled && hasKey else { return [] }
        let chosen = selectedModels.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !chosen.isEmpty { return chosen }
        return model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [model]
    }
}

public struct ProvidersListResponse: Sendable, Codable {
    public let activeProviderId: String?
    public let providers: [ProviderDTO]

    enum CodingKeys: String, CodingKey {
        case activeProviderId = "active_provider_id"
        case providers
    }
}

public struct FetchModelsResponse: Sendable, Codable {
    public let ok: Bool
    public let id: String
    public let count: Int
    public let models: [String]
    public let selectedModels: [String]

    enum CodingKeys: String, CodingKey {
        case ok, id, count, models
        case selectedModels = "selected_models"
    }
}

public struct SimpleOKResponse: Sendable, Codable {
    public let ok: Bool?
    public let message: String?
}

// MARK: - Outbox Approvals

public struct OutboxItemDTO: Sendable, Codable, Identifiable, Equatable {
    public let id: String
    public let createdAt: UInt64
    public let sessionId: String
    public let opId: String
    public let tool: String
    public let args: JSONValue
    public let effectClass: String
    public let domain: String
    public let reason: String
    public let diffPreview: String
    public var status: String
    public var resultSummary: String
    public let backupId: String?
    public let classificationReason: String?
    public let expiresAt: UInt64?
    public let duplicateHits: Int?
    public let settledAt: UInt64?

    enum CodingKeys: String, CodingKey {
        case id, tool, args, domain, reason, status
        case createdAt = "created_at"
        case sessionId = "session_id"
        case opId = "op_id"
        case effectClass = "effect_class"
        case diffPreview = "diff_preview"
        case resultSummary = "result_summary"
        case backupId = "backup_id"
        case classificationReason = "classification_reason"
        case expiresAt = "expires_at"
        case duplicateHits = "duplicate_hits"
        case settledAt = "settled_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        createdAt = (try? c.decode(UInt64.self, forKey: .createdAt)) ?? 0
        sessionId = (try? c.decode(String.self, forKey: .sessionId)) ?? ""
        opId = (try? c.decode(String.self, forKey: .opId)) ?? ""
        tool = (try? c.decode(String.self, forKey: .tool)) ?? ""
        args = (try? c.decode(JSONValue.self, forKey: .args)) ?? .null
        effectClass = (try? c.decode(String.self, forKey: .effectClass)) ?? "reversible"
        domain = (try? c.decode(String.self, forKey: .domain)) ?? "files"
        reason = (try? c.decode(String.self, forKey: .reason)) ?? ""
        diffPreview = (try? c.decode(String.self, forKey: .diffPreview)) ?? ""
        status = (try? c.decode(String.self, forKey: .status)) ?? "pending"
        resultSummary = (try? c.decode(String.self, forKey: .resultSummary)) ?? ""
        backupId = try? c.decode(String.self, forKey: .backupId)
        classificationReason = try? c.decode(String.self, forKey: .classificationReason)
        expiresAt = try? c.decode(UInt64.self, forKey: .expiresAt)
        duplicateHits = try? c.decode(Int.self, forKey: .duplicateHits)
        settledAt = try? c.decode(UInt64.self, forKey: .settledAt)
    }

    public var isPending: Bool { status == "pending" }
    public var isReversible: Bool { effectClass == "reversible" || backupId != nil }
    public var effectLabel: String {
        switch effectClass {
        case "read_only": return "只读"
        case "reversible": return "可撤销"
        case "irreversible": return "不可逆"
        case "constitutional": return "核心受限"
        default: return effectClass
        }
    }
    public var statusLabel: String {
        switch status {
        case "pending": return "等待确认"
        case "approved": return "已批准"
        case "committed": return "已执行"
        case "rejected": return "已拒绝"
        case "expired": return "已过期"
        case "failed": return "执行失败"
        case "unknown": return "待对账"
        case "rolled_back": return "已撤销"
        case "rollback_failed": return "撤销失败"
        default: return status
        }
    }
}

public struct OutboxListResponse: Sendable, Codable {
    public let items: [OutboxItemDTO]
}

// MARK: - Files & Editor

public struct FsEntry: Sendable, Codable, Identifiable, Equatable {
    public let name: String
    public let path: String
    public let isDir: Bool
    public let isSymlink: Bool
    public let symlinkTarget: String?
    public let size: UInt64
    public let modeOctal: String
    public let mtime: UInt64
    public let readBlocked: Bool
    public let writeBlocked: Bool
    public let precheck: String?

    public var id: String { path }

    enum CodingKeys: String, CodingKey {
        case name, path, size, mtime, precheck
        case isDir = "is_dir"
        case isSymlink = "is_symlink"
        case symlinkTarget = "symlink_target"
        case modeOctal = "mode_octal"
        case readBlocked = "read_blocked"
        case writeBlocked = "write_blocked"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        path = (try? c.decode(String.self, forKey: .path)) ?? "/"
        isDir = (try? c.decode(Bool.self, forKey: .isDir)) ?? false
        isSymlink = (try? c.decode(Bool.self, forKey: .isSymlink)) ?? false
        symlinkTarget = try? c.decode(String.self, forKey: .symlinkTarget)
        size = (try? c.decode(UInt64.self, forKey: .size)) ?? 0
        modeOctal = (try? c.decode(String.self, forKey: .modeOctal)) ?? "0644"
        mtime = (try? c.decode(UInt64.self, forKey: .mtime)) ?? 0
        readBlocked = (try? c.decode(Bool.self, forKey: .readBlocked)) ?? false
        writeBlocked = (try? c.decode(Bool.self, forKey: .writeBlocked)) ?? false
        precheck = try? c.decode(String.self, forKey: .precheck)
    }

    public var isImage: Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "webp", "heic", "bmp"].contains(ext)
    }
}

public struct FsListResponse: Sendable, Codable {
    public let path: String
    public let parent: String
    public let total: Int
    public let truncated: Bool
    public let entries: [FsEntry]
}

public struct FsReadResponse: Sendable, Codable {
    public let path: String
    public let size: UInt64
    public let mtime: UInt64
    public let modeOctal: String
    public let sha256: String
    public let isBinary: Bool
    public let writable: Bool
    public let precheck: String?
    public let content: String

    enum CodingKeys: String, CodingKey {
        case path, size, mtime, sha256, writable, precheck, content
        case modeOctal = "mode_octal"
        case isBinary = "is_binary"
    }
}

public struct FsWriteResponse: Sendable, Codable {
    public let ok: Bool?
    public let path: String?
    public let sha256: String?
    public let size: UInt64?
}

public struct FsUploadResponse: Sendable, Codable {
    public let ok: Bool
    public let path: String
    public let name: String
    public let size: UInt64
    public let sha256: String
}

public struct BackupEntryDTO: Sendable, Codable, Identifiable, Equatable {
    public let id: String
    public let ts: UInt64
    public let origPath: String
    public let size: UInt64
    public let sha256: String

    enum CodingKeys: String, CodingKey {
        case id, ts, size, sha256
        case origPath = "orig_path"
    }
}

// MARK: - Terminal

public enum TerminalStreamEvent: Sendable {
    case delta(String)
    case finished(output: String?, cwd: String?, exitOk: Bool?, durationMs: UInt64?)
}

public struct TerminalExecResponse: Sendable, Codable {
    public let ok: Bool
    public let exitOk: Bool
    public let output: String
    public let cwd: String
    public let durationMs: UInt64
    public let redactions: Int?

    enum CodingKeys: String, CodingKey {
        case ok, output, cwd, redactions
        case exitOk = "exit_ok"
        case durationMs = "duration_ms"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decode(Bool.self, forKey: .ok)) ?? false
        exitOk = (try? c.decode(Bool.self, forKey: .exitOk)) ?? false
        output = (try? c.decode(String.self, forKey: .output)) ?? ""
        cwd = (try? c.decode(String.self, forKey: .cwd)) ?? "/root"
        durationMs = (try? c.decode(UInt64.self, forKey: .durationMs)) ?? 0
        redactions = try? c.decode(Int.self, forKey: .redactions)
    }
}

// MARK: - Memory / Skills / Crons / Ledger

public struct MemoryResponse: Sendable, Codable {
    public let name: String
    public let content: String
}

public struct SkillsListResponse: Sendable, Codable {
    public let skills: [String]
}

public struct SkillDetailResponse: Sendable, Codable {
    public let name: String
    public let content: String
}

public struct CronJobDTO: Sendable, Codable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let intervalSecs: UInt64
    public let kind: String
    public let payload: String
    public let wakeAgentOnFail: Bool
    public let enabled: Bool
    public let lastRunTs: UInt64
    public let lastStatus: String

    enum CodingKeys: String, CodingKey {
        case id, name, kind, payload, enabled
        case intervalSecs = "interval_secs"
        case wakeAgentOnFail = "wake_agent_on_fail"
        case lastRunTs = "last_run_ts"
        case lastStatus = "last_status"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        intervalSecs = (try? c.decode(UInt64.self, forKey: .intervalSecs)) ?? 3600
        kind = (try? c.decode(String.self, forKey: .kind)) ?? "zero_token_shell"
        payload = (try? c.decode(String.self, forKey: .payload)) ?? ""
        wakeAgentOnFail = (try? c.decode(Bool.self, forKey: .wakeAgentOnFail)) ?? false
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        lastRunTs = (try? c.decode(UInt64.self, forKey: .lastRunTs)) ?? 0
        lastStatus = (try? c.decode(String.self, forKey: .lastStatus)) ?? ""
    }
}

public struct CronsListResponse: Sendable, Codable {
    public let crons: [CronJobDTO]
}

public struct LedgerEntryDTO: Sendable, Codable, Identifiable, Equatable {
    public let seq: UInt64
    public let ts: UInt64
    public let opId: String
    public let sessionId: String
    public let tool: String
    public let state: String
    public let summary: String
    public let redactions: Int
    public let prevHash: String
    public let entryHash: String

    public var id: UInt64 { seq }

    enum CodingKeys: String, CodingKey {
        case seq, ts, tool, state, summary, redactions
        case opId = "op_id"
        case sessionId = "session_id"
        case prevHash = "prev_hash"
        case entryHash = "entry_hash"
    }
}

public struct LedgerListResponse: Sendable, Codable {
    public let total: Int
    public let chainValid: Bool
    public let merkleRoot: String
    public let entries: [LedgerEntryDTO]

    enum CodingKeys: String, CodingKey {
        case total, entries
        case chainValid = "chain_valid"
        case merkleRoot = "merkle_root"
    }
}

// MARK: - Formatting Helpers

public enum ByteFormatter {
    public static func format(_ bytes: UInt64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        let mb = kb / 1024.0
        if mb < 1024 { return String(format: "%.1f MB", mb) }
        return String(format: "%.2f GB", mb / 1024.0)
    }

    public static func formatUptime(_ secs: UInt64) -> String {
        let d = secs / 86_400
        let h = (secs % 86_400) / 3600
        let m = (secs % 3600) / 60
        if d > 0 { return "\(d)天 \(h)小时" }
        if h > 0 { return "\(h)小时 \(m)分" }
        return "\(m)分钟"
    }

    public static func relativeTime(_ unix: UInt64) -> String {
        guard unix > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(unix))
        let diff = max(0, Date().timeIntervalSince(date))
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(Int(diff / 60)) 分钟前" }
        if diff < 86_400 { return "\(Int(diff / 3600)) 小时前" }
        let days = Int(diff / 86_400)
        if days == 1 { return "昨天" }
        if days < 7 { return "\(days) 天前" }
        let fmt = DateFormatter()
        fmt.dateFormat = "M月d日"
        return fmt.string(from: date)
    }
}
