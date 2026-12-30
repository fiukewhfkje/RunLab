import SwiftUI

@main
struct RunLabApp: App {
    var body: some Scene {
        WindowGroup {
            ContentUnavailableView(
                "RunLab",
                systemImage: "figure.indoor.run",
                description: Text("Workout import and treadmill recording aren't connected yet.")
            )
        }
    }
}
