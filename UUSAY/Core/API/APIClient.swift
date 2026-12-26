import Foundation

public enum APIError: LocalizedError, Sendable {
    case invalidURL
    case unauthorized
    case conflict(message: String)
    case http(status: Int, message: String)
    case decoding(String)
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "服务器地址格式无效"
        case .unauthorized:
            return "口令无效或已过期，请重新连接"
        case .conflict(let msg):
            return msg.isEmpty ? "文件已被其他操作修改，请先核对后再覆盖保存" : msg
        case .http(_, let message):
            return message.isEmpty ? "请求失败" : message
        case .decoding(let msg):
            return "返回数据解析异常：\(msg)"
        case .network(let msg):
            return "网络异常：\(msg)"
        }
    }
}

private struct ErrorEnvelope: Decodable {
    let error: String?
    let message: String?
}

public actor APIClient {
    public private(set) var baseURL: String
    public private(set) var token: String
    private let session: URLSession
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    public init(baseURL: String, token: String) {
        self.baseURL = ServerNodeProfile.normalize(baseURL)
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 300
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
    }

    public func updateCredentials(baseURL: String, token: String) {
        self.baseURL = ServerNodeProfile.normalize(baseURL)
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 把任意字符串安全编码为单个 URL 路径段（`/`、`?`、`#`、中文、空格都会被转义），
    /// 防止会话 id / 技能名等拼进 path 后破坏路由。
    static func pathSegment(_ raw: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#;%")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }

    // MARK: - Core Request Builder

    private func makeURL(path: String, query: [URLQueryItem] = []) throws -> URL {
        guard !baseURL.isEmpty,
              var components = URLComponents(string: baseURL + path) else {
            throw APIError.invalidURL
        }
        if !query.isEmpty {
            components.queryItems = query
        }
        guard let url = components.url else {
            throw APIError.invalidURL
        }
        return url
    }

    private func makeRequest(
        method: String,
        path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        contentType: String = "application/json"
    ) throws -> URLRequest {
        let url = try makeURL(path: path, query: query)
        var req = URLRequest(url: url)
        req.httpMethod = method
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = body
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        return req
    }

    private func performRaw(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.network("无效的服务器响应")
        }
        if http.statusCode == 401 {
            throw APIError.unauthorized
        }
        if http.statusCode == 409 {
            let env = try? decoder.decode(ErrorEnvelope.self, from: data)
            let msg = env?.error ?? env?.message ?? ""
            throw APIError.conflict(message: msg)
        }
        if !(200...299).contains(http.statusCode) {
            let env = try? decoder.decode(ErrorEnvelope.self, from: data)
            let msg = env?.error ?? env?.message ?? String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw APIError.http(status: http.statusCode, message: msg)
        }
        return (data, http)
    }

    private func requestJSON<T: Decodable>(
        method: String = "GET",
        path: String,
        query: [URLQueryItem] = [],
        bodyData: Data? = nil
    ) async throws -> T {
        let req = try makeRequest(method: method, path: path, query: query, body: bodyData)
        let (data, _) = try await performRaw(req)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    private func encode<T: Encodable>(_ value: T) throws -> Data {
        try encoder.encode(value)
    }

    // MARK: - Auth

    public func verifyLogin() async throws -> Bool {
        struct LoginBody: Encodable { let token: String }
        let req = try makeRequest(method: "POST", path: "/api/auth/login", body: encode(LoginBody(token: token)))
        _ = try await performRaw(req)
        let me: JSONValue = try await requestJSON(path: "/api/auth/me")
        return me.objectValue?["authenticated"]?.boolValue ?? true
    }

    public func logout() async {
        if let req = try? makeRequest(method: "POST", path: "/api/auth/logout") {
            _ = try? await performRaw(req)
        }
    }

    // MARK: - Status & Autonomy

    public func getStatus() async throws -> StatusResponse {
        try await requestJSON(path: "/api/status")
    }

    public func runVpsVerify() async throws -> VerifyResultResponse {
        try await requestJSON(method: "POST", path: "/api/vps/verify")
    }

    public func getAutonomyMode() async throws -> AutonomyMode {
        let resp: AutonomyModeResponse = try await requestJSON(path: "/api/autonomy")
        return AutonomyMode(rawValue: resp.mode) ?? .strictOutbox
    }

    public func setAutonomyMode(_ mode: AutonomyMode, syncDomains: Bool = true) async throws {
        struct Body: Encodable {
            let mode: String
            let sync_domains: Bool
        }
        let _: JSONValue = try await requestJSON(
            method: "PUT",
            path: "/api/autonomy",
            bodyData: encode(Body(mode: mode.rawValue, sync_domains: syncDomains))
        )
    }

    public func getDomainAutonomy() async throws -> DomainAutonomyResponse {
        try await requestJSON(path: "/api/autonomy/domains")
    }

    public func setDomainAutonomy(_ config: DomainAutonomyConfig) async throws {
        let _: JSONValue = try await requestJSON(
            method: "PUT",
            path: "/api/autonomy/domains",
            bodyData: encode(config)
        )
    }

    public func setRootTakeover(enable: Bool, ttlSecs: UInt64 = 1800) async throws -> JSONValue {
        struct Body: Encodable {
            let enable: Bool
            let token: String
            let ttl_secs: UInt64
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/debug/root-takeover",
            bodyData: encode(Body(enable: enable, token: token, ttl_secs: ttlSecs))
        )
    }

    // MARK: - Sessions

    public func listSessions() async throws -> [SessionSummary] {
        try await requestJSON(path: "/api/sessions")
    }

    public func createSession(title: String? = nil) async throws -> SessionDetail {
        struct Body: Encodable { let title: String? }
        return try await requestJSON(
            method: "POST",
            path: "/api/sessions",
            bodyData: encode(Body(title: title))
        )
    }

    public func getSession(id: String) async throws -> SessionDetail {
        try await requestJSON(path: "/api/sessions/\(Self.pathSegment(id))")
    }

    public func deleteSession(id: String) async throws {
        let _: JSONValue = try await requestJSON(method: "DELETE", path: "/api/sessions/\(Self.pathSegment(id))")
    }

    public func compactSession(id: String) async throws -> JSONValue {
        try await requestJSON(method: "POST", path: "/api/sessions/\(Self.pathSegment(id))/compact")
    }

    public func forkSession(id: String, messageCount: Int, title: String? = nil) async throws -> SessionDetail {
        struct Body: Encodable {
            let message_count: Int
            let title: String?
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/sessions/\(Self.pathSegment(id))/fork",
            bodyData: encode(Body(message_count: messageCount, title: title))
        )
    }

    public func rewindSession(id: String, messageCount: Int) async throws -> JSONValue {
        struct Body: Encodable { let message_count: Int }
        return try await requestJSON(
            method: "POST",
            path: "/api/sessions/\(Self.pathSegment(id))/rewind",
            bodyData: encode(Body(message_count: messageCount))
        )
    }

    public func steerSession(id: String, mode: String, instruction: String = "") async throws {
        struct Body: Encodable {
            let abort: Bool
            let mode: String
            let instruction: String
        }
        let _: JSONValue = try await requestJSON(
            method: "POST",
            path: "/api/sessions/\(Self.pathSegment(id))/steer",
            bodyData: encode(Body(abort: mode == "abort_executing", mode: mode, instruction: instruction))
        )
    }

    public func getSessionGrants(id: String) async throws -> [String] {
        let resp: SessionGrantsResponse = try await requestJSON(path: "/api/sessions/\(Self.pathSegment(id))/grants")
        return resp.grants
    }

    public func clearSessionGrants(id: String) async throws {
        let _: JSONValue = try await requestJSON(method: "DELETE", path: "/api/sessions/\(Self.pathSegment(id))/grants")
    }

    public func makeChatRequest(
        sessionId: String,
        message: String,
        providerId: String?,
        model: String?,
        profile: String?,
        attachedFiles: [String]
    ) throws -> URLRequest {
        struct ChatBody: Encodable {
            let message: String
            let provider_id: String?
            let model: String?
            let profile: String?
            let attached_files: [String]
        }
        let body = try encode(ChatBody(
            message: message,
            provider_id: providerId,
            model: model,
            profile: profile,
            attached_files: attachedFiles
        ))
        var req = try makeRequest(method: "POST", path: "/api/sessions/\(Self.pathSegment(sessionId))/chat", body: body)
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 360
        return req
    }

    // MARK: - Providers

    public func listProviders() async throws -> ProvidersListResponse {
        try await requestJSON(path: "/api/providers")
    }

    public func upsertProvider(
        id: String,
        name: String,
        proto: String,
        baseURL: String,
        model: String,
        maxTokens: Int,
        temperature: Double,
        enabled: Bool,
        priority: Int,
        clearance: String,
        apiKey: String?,
        availableModels: [String]?,
        selectedModels: [String]?
    ) async throws {
        struct Body: Encodable {
            let id: String
            let name: String
            let `protocol`: String
            let base_url: String
            let model: String
            let max_tokens: Int
            let temperature: Double
            let enabled: Bool
            let priority: Int
            let clearance: String
            let api_key: String?
            let available_models: [String]?
            let selected_models: [String]?
        }
        let _: JSONValue = try await requestJSON(
            method: "POST",
            path: "/api/providers",
            bodyData: encode(Body(
                id: id,
                name: name,
                protocol: proto,
                base_url: baseURL,
                model: model,
                max_tokens: maxTokens,
                temperature: temperature,
                enabled: enabled,
                priority: priority,
                clearance: clearance,
                api_key: apiKey,
                available_models: availableModels,
                selected_models: selectedModels
            ))
        )
    }

    public func setActiveProvider(id: String, model: String?) async throws {
        struct Body: Encodable {
            let id: String
            let model: String?
        }
        let _: JSONValue = try await requestJSON(
            method: "POST",
            path: "/api/providers/active",
            bodyData: encode(Body(id: id, model: model))
        )
    }

    public func deleteProvider(id: String) async throws {
        let _: JSONValue = try await requestJSON(method: "DELETE", path: "/api/providers/\(Self.pathSegment(id))")
    }

    public func testProvider(id: String) async throws -> String {
        let r: SimpleOKResponse = try await requestJSON(method: "POST", path: "/api/providers/\(Self.pathSegment(id))/test")
        return r.message ?? "连接正常"
    }

    public func fetchProviderModels(id: String) async throws -> FetchModelsResponse {
        try await requestJSON(method: "POST", path: "/api/providers/\(Self.pathSegment(id))/models")
    }

    // MARK: - Outbox Approvals

    public func listOutbox() async throws -> [OutboxItemDTO] {
        let resp: OutboxListResponse = try await requestJSON(path: "/api/outbox")
        return resp.items
    }

    public func approveOutbox(id: String, allowSession: Bool) async throws -> JSONValue {
        struct Body: Encodable {
            let allow_session: Bool
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/outbox/\(Self.pathSegment(id))/approve",
            bodyData: encode(Body(allow_session: allowSession))
        )
    }

    public func rejectOutbox(id: String) async throws {
        let _: JSONValue = try await requestJSON(method: "POST", path: "/api/outbox/\(Self.pathSegment(id))/reject")
    }

    public func rollbackOutbox(id: String) async throws {
        let _: JSONValue = try await requestJSON(method: "POST", path: "/api/outbox/\(Self.pathSegment(id))/rollback")
    }

    // MARK: - Terminal

    public func execTerminal(command: String, cwd: String?, timeoutSecs: UInt64 = 60) async throws -> TerminalExecResponse {
        struct Body: Encodable {
            let command: String
            let cwd: String?
            let timeout_secs: UInt64
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/terminal/exec",
            bodyData: encode(Body(command: command, cwd: cwd, timeout_secs: timeoutSecs))
        )
    }

    // MARK: - File Explorer & Editor

    public func listFiles(path: String) async throws -> FsListResponse {
        try await requestJSON(path: "/api/fs/list", query: [URLQueryItem(name: "path", value: path)])
    }

    public func readFile(path: String) async throws -> FsReadResponse {
        try await requestJSON(path: "/api/fs/read", query: [URLQueryItem(name: "path", value: path)])
    }

    public func writeFile(path: String, content: String, expectedSHA256: String?, force: Bool) async throws -> FsWriteResponse {
        struct Body: Encodable {
            let path: String
            let content: String
            let expected_sha256: String?
            let force: Bool
        }
        return try await requestJSON(
            method: "PUT",
            path: "/api/fs/write",
            bodyData: encode(Body(
                path: path,
                content: content,
                expected_sha256: expectedSHA256,
                force: force
            ))
        )
    }

    public func uploadFile(dir: String, name: String, data: Data, overwrite: Bool = false, autoPrefix: Bool = true) async throws -> FsUploadResponse {
        let req = try makeRequest(
            method: "POST",
            path: "/api/fs/upload",
            query: [
                URLQueryItem(name: "dir", value: dir),
                URLQueryItem(name: "name", value: name),
                URLQueryItem(name: "overwrite", value: overwrite ? "true" : "false"),
                URLQueryItem(name: "auto_prefix", value: autoPrefix ? "true" : "false"),
            ],
            body: data,
            contentType: "application/octet-stream"
        )
        let (respData, _) = try await performRaw(req)
        return try decoder.decode(FsUploadResponse.self, from: respData)
    }

    public func downloadFile(path: String) async throws -> Data {
        let req = try makeRequest(
            method: "GET",
            path: "/api/fs/download",
            query: [URLQueryItem(name: "path", value: path)]
        )
        let (data, _) = try await performRaw(req)
        return data
    }

    public func makeDirectory(path: String) async throws {
        struct Body: Encodable { let path: String }
        let _: JSONValue = try await requestJSON(method: "POST", path: "/api/fs/mkdir", bodyData: encode(Body(path: path)))
    }

    public func renamePath(from: String, to: String) async throws {
        struct Body: Encodable { let from: String; let to: String }
        let _: JSONValue = try await requestJSON(method: "POST", path: "/api/fs/rename", bodyData: encode(Body(from: from, to: to)))
    }

    public func deleteFile(path: String) async throws {
        let _: JSONValue = try await requestJSON(
            method: "DELETE",
            path: "/api/fs/delete",
            query: [URLQueryItem(name: "path", value: path)]
        )
    }

    public func listBackups() async throws -> [BackupEntryDTO] {
        try await requestJSON(path: "/api/fs/backups")
    }

    public func restoreBackup(id: String) async throws {
        struct Body: Encodable { let id: String }
        let _: JSONValue = try await requestJSON(method: "POST", path: "/api/fs/restore", bodyData: encode(Body(id: id)))
    }

    // MARK: - Memory / Skills / Crons / Ledger

    public func getMemory(slot: String) async throws -> MemoryResponse {
        try await requestJSON(path: "/api/memory/\(Self.pathSegment(slot))")
    }

    public func putMemory(slot: String, content: String) async throws {
        struct Body: Encodable { let content: String }
        let _: JSONValue = try await requestJSON(method: "PUT", path: "/api/memory/\(Self.pathSegment(slot))", bodyData: encode(Body(content: content)))
    }

    public func listSkills() async throws -> [String] {
        let r: SkillsListResponse = try await requestJSON(path: "/api/skills")
        return r.skills
    }

    public func getSkill(name: String) async throws -> SkillDetailResponse {
        try await requestJSON(path: "/api/skills/\(Self.pathSegment(name))")
    }

    public func putSkill(name: String, content: String) async throws {
        struct Body: Encodable { let content: String }
        let _: JSONValue = try await requestJSON(method: "PUT", path: "/api/skills/\(Self.pathSegment(name))", bodyData: encode(Body(content: content)))
    }

    public func deleteSkill(name: String) async throws {
        let _: JSONValue = try await requestJSON(method: "DELETE", path: "/api/skills/\(Self.pathSegment(name))")
    }

    public func listCrons() async throws -> [CronJobDTO] {
        let r: CronsListResponse = try await requestJSON(path: "/api/crons")
        return r.crons
    }

    public func addCron(name: String, intervalSecs: UInt64, kind: String, payload: String, wakeOnFail: Bool) async throws {
        struct Body: Encodable {
            let name: String
            let interval_secs: UInt64
            let kind: String
            let payload: String
            let wake_agent_on_fail: Bool
        }
        let _: JSONValue = try await requestJSON(
            method: "POST",
            path: "/api/crons",
            bodyData: encode(Body(
                name: name,
                interval_secs: intervalSecs,
                kind: kind,
                payload: payload,
                wake_agent_on_fail: wakeOnFail
            ))
        )
    }

    public func deleteCron(id: String) async throws {
        let _: JSONValue = try await requestJSON(method: "DELETE", path: "/api/crons/\(Self.pathSegment(id))")
    }

    public func getLedger(limit: Int = 120) async throws -> LedgerListResponse {
        try await requestJSON(path: "/api/ledger", query: [URLQueryItem(name: "limit", value: String(limit))])
    }
}
