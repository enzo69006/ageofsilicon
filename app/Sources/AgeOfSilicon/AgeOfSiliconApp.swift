import SwiftUI

@main
struct AgeOfSiliconApp: App {
    @State private var model = AppModel()
    @State private var soloQ = SoloQModel()

    var body: some Scene {
        WindowGroup("Age of Silicon") {
            ContentView()
                .environment(model)
                .environment(soloQ)
                .frame(minWidth: 980, minHeight: 680)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 820)
    }
}
