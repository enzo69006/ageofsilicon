import SwiftUI

@main
struct AgeOfSiliconApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("Age of Silicon") {
            ContentView()
                .environment(model)
                .frame(minWidth: 980, minHeight: 680)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 820)
    }
}
