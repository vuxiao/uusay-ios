import Foundation
import SwiftUI

/// One conversation's complete runtime state. The chat screen only projects the
/// active state; background streams keep mutating their own state after the user
/// switches away, so returning to a conversation never requires a network round-trip
/// to "recover" the reply.
@MainActor
@Observable
public final class ConversationState {
    public var sessionId: String?
    public var title: String
    public var messages: [DisplayMessage] = []
    public var grants: [String] = []
    public var files: [String] = []
    public var ifcInteg: String = "trusted_owner"
    public var isStreaming = false
    public var isThinkingPhase = false
    public var currentPhaseLabel = ""
    public var isLoadingSession = false
    public var hasLoadedOnce = false

    @ObservationIgnored var streamTask: Task<Void, Never>?
    @ObservationIgnored var timerTask: Task<Void, Never>?
    @ObservationIgnored var flushTask: Task<Void, Never>?
    @ObservationIgnored var streamBuffer = ""
    @ObservationIgnored var streamMessageId: String?
    @ObservationIgnored var turnStartedAt: Date?
    @ObservationIgnored var activeTurnId: UUID?
    @ObservationIgnored var loadGeneration = 0

    public init(sessionId: String? = nil, title: String = "新对话") {
        self.sessionId = sessionId
        self.title = title
    }
}

/// Small per-session disk cache. Stores the raw server DTO so reopening a
/// conversation can render immediately and revalidate in the background.
struct SessionDiskCachePayload: Codable, Sendable {
    let detail: SessionDetail
    let grants: [String]
    let savedAt: Date
}

enum SessionDiskCache {
    private static func directoryURL() -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = caches.appendingPathComponent("uusay_sessions", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private static func fileURL(for id: String) -> URL? {
        let safe = id.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return directoryURL()?.appendingPathComponent("\(safe).json")
    }

    static func load(id: String) -> SessionDiskCachePayload? {
        guard let url = fileURL(for: id),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SessionDiskCachePayload.self, from: data)
    }

    static func save(id: String, detail: SessionDetail, grants: [String]) {
        guard let url = fileURL(for: id) else { return }
        let payload = SessionDiskCachePayload(detail: detail, grants: grants, savedAt: Date())
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func remove(id: String) {
        guard let url = fileURL(for: id) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}