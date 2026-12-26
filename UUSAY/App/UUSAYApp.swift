import SwiftUI
import UIKit

@main
struct UUSAYApp: App {
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootContainerView()
                .environment(store)
                .tint(store.prefs.accentTheme.color)
                .onAppear {
                    AppearanceWindowBridge.apply(store.prefs.appearanceMode)
                }
                .onChange(of: store.prefs.appearanceMode) { _, mode in
                    AppearanceWindowBridge.apply(mode)
                }
        }
    }
}

/// SwiftUI's `.preferredColorScheme` is not reliably propagated back into an
/// already-presented sheet (and can animate the sheet's last rendered hierarchy).
/// Driving `UIWindow.overrideUserInterfaceStyle` updates the window trait and every
/// presented controller — including Settings and the Appearance page — immediately.
@MainActor
enum AppearanceWindowBridge {
    static func apply(_ mode: AppearanceMode) {
        let style: UIUserInterfaceStyle
        switch mode {
        case .system: style = .unspecified
        case .light: style = .light
        case .dark: style = .dark
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for window in scenes.flatMap(\.windows) {
            window.overrideUserInterfaceStyle = style
        }
    }
}
