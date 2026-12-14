import SwiftUI

@main
struct ROAppAuditorApp: App {
    @State private var store = AuditStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
        }
    }
}
