import RunLabCore
import SwiftUI

@main
@MainActor
struct RunLabApp: App {
    @State private var appStore: RunLabAppStore
    @State private var captureVM: TreadmillCaptureViewModel
    @State private var started = false

    init() {
        _appStore = State(initialValue: RunLabAppStore(
            store: LocalSessionStore(),
            healthService: HealthKitService()
        ))
        _captureVM = State(initialValue: TreadmillCaptureViewModel(liveClient: FTMSTreadmillManager()))
    }

    var body: some Scene {
        WindowGroup {
            RootTabView(appStore: appStore, captureVM: captureVM)
                .task {
                    guard !started else { return }
                    started = true
                    await appStore.bootstrap()
                }
                .onChange(of: captureVM.isReplayMode) { wasReplaying, isReplaying in
                    if wasReplaying && !isReplaying {
                        captureVM = TreadmillCaptureViewModel(liveClient: FTMSTreadmillManager())
                    }
                }
        }
    }
}
