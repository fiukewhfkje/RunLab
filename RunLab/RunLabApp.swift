import RunLabCore
import SwiftUI

@main
@MainActor
struct RunLabApp: App {
    @State private var appStore: RunLabAppStore
    @State private var captureVM: TreadmillCaptureViewModel
    private let healthService: HealthKitService
    private let localStore: LocalSessionStore

    init() {
        healthService = HealthKitService()
        localStore = LocalSessionStore()
        _appStore = State(initialValue: RunLabAppStore(
            store: localStore,
            healthService: healthService
        ))
        _captureVM = State(initialValue: TreadmillCaptureViewModel(liveClient: FTMSTreadmillManager()))
    }

    var body: some Scene {
        WindowGroup {
            RootTabView(
                appStore: appStore,
                captureVM: captureVM,
                healthService: healthService,
                localStore: localStore
            )
        }
    }
}
