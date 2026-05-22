import SwiftUI

@main
struct HiveappApp: App {
    @StateObject private var store = HiveStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
        }
    }
}
