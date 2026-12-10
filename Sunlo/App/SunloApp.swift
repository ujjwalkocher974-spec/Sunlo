import SwiftData
import SwiftUI

/// The app's starting point.
@main
struct SunloApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(for: Transcript.self)
    }
}
