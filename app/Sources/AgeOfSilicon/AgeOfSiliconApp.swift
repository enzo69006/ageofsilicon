import SwiftUI

@main
struct AgeOfSiliconApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("Age of Silicon") {
            ContentView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 520)
        }
    }
}
