import UIKit

@MainActor
public enum HapticsEngine {
    public static func sidebar(_ prefs: PreferencesStore) {
        guard prefs.hapticsEnabled && prefs.hapticSidebar else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.75)
    }

    public static func button(_ prefs: PreferencesStore, style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard prefs.hapticsEnabled && prefs.hapticButtons else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    public static func replyDone(_ prefs: PreferencesStore) {
        guard prefs.hapticsEnabled && prefs.hapticReplies else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    public static func warning(_ prefs: PreferencesStore) {
        guard prefs.hapticsEnabled && prefs.hapticButtons else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    public static func voice(_ prefs: PreferencesStore) {
        guard prefs.hapticsEnabled && prefs.hapticVoice else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.8)
    }
}
