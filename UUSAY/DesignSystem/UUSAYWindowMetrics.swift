import SwiftUI
import UIKit

/// Physical container safe-area insets read from the key window.
///
/// The workspace root is a true edge-to-edge container (it ignores the container safe area
/// so the floating drawer card and chrome backdrops reach the physical screen edges). Those
/// real insets are then re-injected as SwiftUI safe-area padding on the workspace and the
/// sidebar, while the keyboard region keeps being handled natively by SwiftUI.
@MainActor
@Observable
public final class UUSAYWindowMetrics {
    public private(set) var top: CGFloat = 0
    public private(set) var bottom: CGFloat = 0
    public private(set) var leading: CGFloat = 0
    public private(set) var trailing: CGFloat = 0

    @ObservationIgnored
    nonisolated(unsafe) private var tokens: [NSObjectProtocol] = []

    public init() {
        let nc = NotificationCenter.default
        var collected: [NSObjectProtocol] = []
        let names: [Notification.Name] = [
            UIWindow.didBecomeKeyNotification,
            UIWindow.didBecomeVisibleNotification,
            UIDevice.orientationDidChangeNotification,
        ]
        for name in names {
            collected.append(
                nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.refresh()
                    }
                }
            )
        }
        tokens = collected
        refresh()
    }

    deinit {
        let nc = NotificationCenter.default
        for token in tokens {
            nc.removeObserver(token)
        }
    }

    public func refresh() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        guard let window else { return }
        let insets = window.safeAreaInsets
        if abs(insets.top - top) > 0.5 { top = insets.top }
        if abs(insets.bottom - bottom) > 0.5 { bottom = insets.bottom }
        if abs(insets.left - leading) > 0.5 { leading = insets.left }
        if abs(insets.right - trailing) > 0.5 { trailing = insets.right }
    }
}