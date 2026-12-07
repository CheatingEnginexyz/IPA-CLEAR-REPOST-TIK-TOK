import SwiftUI

@main
struct TikTokRepostCleanerApp: App {
    @StateObject private var manager = TikTokWebManager()

    var body: some Scene {
        WindowGroup {
            ContentView(manager: manager)
                .preferredColorScheme(.dark)
        }
    }
}
