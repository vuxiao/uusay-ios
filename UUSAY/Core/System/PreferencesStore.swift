import SwiftUI

public enum AppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "系统模式"
        case .light: return "日间模式"
        case .dark: return "夜间模式"
        }
    }

    public var symbolName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon.fill"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

public enum AccentTheme: String, CaseIterable, Identifiable, Sendable {
    case sapphire
    case ocean
    case emerald
    case graphite

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sapphire: return "蓝宝石"
        case .ocean: return "冰海蓝"
        case .emerald: return "翡翠青"
        case .graphite: return "石墨灰"
        }
    }

    public var color: Color {
        switch self {
        case .sapphire: return Color(red: 0.16, green: 0.44, blue: 0.96)
        case .ocean: return Color(red: 0.05, green: 0.58, blue: 0.85)
        case .emerald: return Color(red: 0.07, green: 0.65, blue: 0.52)
        case .graphite: return Color(red: 0.30, green: 0.33, blue: 0.38)
        }
    }
}

public enum ChatDisplayStyle: String, CaseIterable, Identifiable, Sendable {
    case standard
    case bubbles

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .standard: return "标准"
        case .bubbles: return "气泡"
        }
    }

    public var subtitle: String {
        switch self {
        case .standard: return "无框铺开，看长文与代码更舒畅"
        case .bubbles: return "圆润包裹，更贴近日常聊天手感"
        }
    }
}

@MainActor
@Observable
public final class PreferencesStore {
    private let d = UserDefaults.standard

    public var appearanceMode: AppearanceMode {
        didSet { d.set(appearanceMode.rawValue, forKey: "pref.appearance") }
    }
    public var accentTheme: AccentTheme {
        didSet { d.set(accentTheme.rawValue, forKey: "pref.accent") }
    }
    public var chatStyle: ChatDisplayStyle {
        didSet { d.set(chatStyle.rawValue, forKey: "pref.chatStyle") }
    }
    public var codeWrapLines: Bool {
        didSet { d.set(codeWrapLines, forKey: "pref.codeWrapLines") }
    }
    public var textScale: Double {
        didSet { d.set(textScale, forKey: "pref.textScale") }
    }
    public var dismissKeyboardOnSend: Bool {
        didSet { d.set(dismissKeyboardOnSend, forKey: "pref.dismissKeyboardOnSend") }
    }
    public var streamReplies: Bool {
        didSet { d.set(streamReplies, forKey: "pref.streamReplies") }
    }
    public var defaultShowToolCalls: Bool {
        didSet { d.set(defaultShowToolCalls, forKey: "pref.showToolCalls") }
    }
    public var defaultShowThinking: Bool {
        didSet { d.set(defaultShowThinking, forKey: "pref.showThinking") }
    }
    public var defaultFoldFinishedTurns: Bool {
        didSet { d.set(defaultFoldFinishedTurns, forKey: "pref.foldFinishedTurns") }
    }
    public var defaultShowMemoryUpdates: Bool {
        didSet { d.set(defaultShowMemoryUpdates, forKey: "pref.showMemoryUpdates") }
    }
    public var hapticsEnabled: Bool {
        didSet { d.set(hapticsEnabled, forKey: "pref.haptics.master") }
    }
    public var hapticSidebar: Bool {
        didSet { d.set(hapticSidebar, forKey: "pref.haptics.sidebar") }
    }
    public var hapticButtons: Bool {
        didSet { d.set(hapticButtons, forKey: "pref.haptics.buttons") }
    }
    public var hapticReplies: Bool {
        didSet { d.set(hapticReplies, forKey: "pref.haptics.replies") }
    }
    public var hapticVoice: Bool {
        didSet { d.set(hapticVoice, forKey: "pref.haptics.voice") }
    }
    public var voiceLocale: String {
        didSet { d.set(voiceLocale, forKey: "pref.voice.locale") }
    }
    public var voiceAutoSend: Bool {
        didSet { d.set(voiceAutoSend, forKey: "pref.voice.autoSend") }
    }
    public var faceIDLockEnabled: Bool {
        didSet { d.set(faceIDLockEnabled, forKey: "pref.security.faceid") }
    }
    public var teamCollaborationEnabled: Bool {
        didSet { d.set(teamCollaborationEnabled, forKey: "pref.chat.teamMode") }
    }
    public var pinnedSessionIDs: [String] {
        didSet { d.set(pinnedSessionIDs, forKey: "pref.sessions.pinned") }
    }
    public var customSessionTitles: [String: String] {
        didSet { d.set(customSessionTitles, forKey: "pref.sessions.titles") }
    }
    public var fileBookmarks: [String] {
        didSet { d.set(fileBookmarks, forKey: "pref.files.bookmarks") }
    }

    public init() {
        appearanceMode = AppearanceMode(rawValue: d.string(forKey: "pref.appearance") ?? "") ?? .system
        accentTheme = AccentTheme(rawValue: d.string(forKey: "pref.accent") ?? "") ?? .sapphire
        chatStyle = ChatDisplayStyle(rawValue: d.string(forKey: "pref.chatStyle") ?? "") ?? .standard
        codeWrapLines = d.object(forKey: "pref.codeWrapLines") as? Bool ?? false
        let storedScale = d.double(forKey: "pref.textScale")
        // 与滑杆范围 0.85...1.30 对齐，防止旧版本/异常值把字号撑爆或缩没。
        textScale = storedScale > 0 ? min(1.30, max(0.85, storedScale)) : 1.0
        dismissKeyboardOnSend = d.object(forKey: "pref.dismissKeyboardOnSend") as? Bool ?? false
        streamReplies = d.object(forKey: "pref.streamReplies") as? Bool ?? true
        defaultShowToolCalls = d.object(forKey: "pref.showToolCalls") as? Bool ?? true
        defaultShowThinking = d.object(forKey: "pref.showThinking") as? Bool ?? true
        defaultFoldFinishedTurns = d.object(forKey: "pref.foldFinishedTurns") as? Bool ?? true
        defaultShowMemoryUpdates = d.object(forKey: "pref.showMemoryUpdates") as? Bool ?? false
        hapticsEnabled = d.object(forKey: "pref.haptics.master") as? Bool ?? true
        hapticSidebar = d.object(forKey: "pref.haptics.sidebar") as? Bool ?? true
        hapticButtons = d.object(forKey: "pref.haptics.buttons") as? Bool ?? true
        hapticReplies = d.object(forKey: "pref.haptics.replies") as? Bool ?? true
        hapticVoice = d.object(forKey: "pref.haptics.voice") as? Bool ?? true
        voiceLocale = d.string(forKey: "pref.voice.locale") ?? "zh-CN"
        voiceAutoSend = d.object(forKey: "pref.voice.autoSend") as? Bool ?? false
        faceIDLockEnabled = d.object(forKey: "pref.security.faceid") as? Bool ?? false
        teamCollaborationEnabled = d.object(forKey: "pref.chat.teamMode") as? Bool ?? false
        pinnedSessionIDs = d.stringArray(forKey: "pref.sessions.pinned") ?? []
        customSessionTitles = d.dictionary(forKey: "pref.sessions.titles") as? [String: String] ?? [:]
        fileBookmarks = d.stringArray(forKey: "pref.files.bookmarks") ?? ["/root", "/etc", "/var/log", "/opt/uusay-agent"]
    }

    public func togglePin(_ sessionId: String) {
        if let idx = pinnedSessionIDs.firstIndex(of: sessionId) {
            pinnedSessionIDs.remove(at: idx)
        } else {
            pinnedSessionIDs.insert(sessionId, at: 0)
        }
    }

    public func isPinned(_ sessionId: String) -> Bool {
        pinnedSessionIDs.contains(sessionId)
    }

    public func displayTitle(for summary: SessionSummary) -> String {
        if let custom = customSessionTitles[summary.id], !custom.trimmingCharacters(in: .whitespaces).isEmpty {
            return custom
        }
        return summary.title.isEmpty ? "新对话" : summary.title
    }

    public func toggleBookmark(_ path: String) {
        if let idx = fileBookmarks.firstIndex(of: path) {
            fileBookmarks.remove(at: idx)
        } else {
            fileBookmarks.append(path)
        }
    }
}
