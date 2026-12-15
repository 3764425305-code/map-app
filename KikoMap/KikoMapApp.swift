import SwiftUI

@main
struct KikoMapApp: App {
    @StateObject private var store = AppStore()
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .accentColor(store.theme.primary)
        }
    }
}
