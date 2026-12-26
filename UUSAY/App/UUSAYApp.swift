import SwiftUI

@main
struct UUSAYApp: App {
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootContainerView()
                .environment(store)
                .preferredColorScheme(store.prefs.appearanceMode.colorScheme)
                .tint(store.prefs.accentTheme.color)
        }
    }
}
