import Foundation
import SwiftUI

/// Isolated streaming state for the active assistant turn.
/// Mutating frozenBlocks/activeTailText/elapsedSeconds here NEVER copies the
/// `[DisplayMessage]` array or invalidates completed history rows.
@MainActor
@Observable
public final class LiveTailState {
    public var messageId: String?
    public var frozenBlocks: [MarkdownBlock] = []
    public var activeTailText: String = ""
    public var elapsedSeconds: Int = 0
    public var statusHint: String = ""
    public var isAwaitingApproval: Bool = false
    public var awaitingOutboxId: String?

    @ObservationIgnored public var fullRawText: String = ""
    @ObservationIgnored private var nextBlockId: Int = 0

    public init() {}

    public func begin(messageId: String, statusHint: String) {
        self.messageId = messageId
        self.frozenBlocks = []
        self.activeTailText = ""
        self.fullRawText = ""
        self.elapsedSeconds = 0
        self.statusHint = statusHint
        self.isAwaitingApproval = false
        self.awaitingOutboxId = nil
        self.nextBlockId = 0
    }

    public func appendChunk(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        fullRawText += chunk
        activeTailText += chunk
        freezeCompletedPrefix()
    }

    public func clear() {
        messageId = nil
        frozenBlocks = []
        activeTailText = ""
        fullRawText = ""
        elapsedSeconds = 0
        statusHint = ""
        isAwaitingApproval = false
        awaitingOutboxId = nil
        nextBlockId = 0
    }

    private func freezeCompletedPrefix() {
        guard activeTailText.contains("\n") else { return }
        let normalized = activeTailText.replacingOccurrences(of: "\r\n", with: "\n")
        var inFence = false
        var cursor = normalized.startIndex
        var lastSafeSplit: String.Index?

        while cursor < normalized.endIndex {
            let lineEnd = normalized[cursor...].firstIndex(of: "\n") ?? normalized.endIndex
            let trimmed = normalized[cursor..<lineEnd].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence.toggle()
            } else if !inFence && trimmed.isEmpty && lineEnd < normalized.endIndex {
                lastSafeSplit = normalized.index(after: lineEnd)
            }
            if lineEnd == normalized.endIndex { break }
            cursor = normalized.index(after: lineEnd)
        }

        guard let split = lastSafeSplit else { return }
        let prefix = String(normalized[..<split])
        let remainder = String(normalized[split...])
        guard !prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let parsed = MarkdownBlockParser.parse(prefix)
        if !parsed.isEmpty {
            var appended: [MarkdownBlock] = []
            appended.reserveCapacity(parsed.count)
            for block in parsed {
                appended.append(reindexed(block, id: nextBlockId))
                nextBlockId += 1
            }
            frozenBlocks.append(contentsOf: appended)
        }
        activeTailText = remainder
    }

    private func reindexed(_ block: MarkdownBlock, id: Int) -> MarkdownBlock {
        switch block {
        case .heading(_, let level, let text): return .heading(id: id, level: level, text: text)
        case .paragraph(_, let text): return .paragraph(id: id, text: text)
        case .codeBlock(_, let language, let code): return .codeBlock(id: id, language: language, code: code)
        case .listItem(_, let marker, let text): return .listItem(id: id, marker: marker, text: text)
        case .blockquote(_, let text): return .blockquote(id: id, text: text)
        case .table(_, let headers, let rows): return .table(id: id, headers: headers, rows: rows)
        case .divider: return .divider(id: id)
        }
    }
}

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
    public let liveTail = LiveTailState()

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