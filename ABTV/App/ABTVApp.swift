import SwiftUI

@main
struct ABTVApp: App {
    var body: some Scene {
        WindowGroup {
            ABTVRootView(auth: .shared)
        }
    }
}
