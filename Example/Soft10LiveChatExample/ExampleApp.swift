import SwiftUI
import Soft10LiveChat

@main
struct ExampleApp: App {
    init() {
        // Placeholder widget id: replace it with the one from the panel (Apps, Live chat, Mobile SDK).
        Soft10LiveChat.configure(widgetId: "lc_00000000000000000000000000000000", debug: true)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
