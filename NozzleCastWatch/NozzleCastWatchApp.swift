import SwiftUI

@main
struct NozzleCastWatchApp: App {
    @State private var session = WatchSessionStore()

    var body: some Scene {
        WindowGroup {
            WatchFleetView()
                .environment(session)
        }
    }
}
