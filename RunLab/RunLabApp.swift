import HealthKit
import RunLabCore
import SwiftUI

private struct DeliveryAcknowledgement: @unchecked Sendable {
    let finish: HKObserverQueryCompletionHandler
}

@MainActor
final class WorkoutDelivery: NSObject, UIApplicationDelegate {
    private let healthStore = HKHealthStore()
    let localStore = LocalSessionStore()
    lazy var healthService = HealthKitService(healthStore: healthStore)
    lazy var appStore = RunLabAppStore(store: localStore, healthService: healthService)
    private var observer: HKObserverQuery?
    private var startup: Task<Void, Never>?
    private var deferredSync = false

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if UserDefaults.standard.bool(forKey: "runlab.completedOnboarding") {
            observeWorkouts()
        }
        return true
    }

    func prepare() async {
        if startup == nil {
            startup = Task { await appStore.bootstrap() }
        }
        await startup?.value
    }

    func observeWorkouts() {
        guard observer == nil, HKHealthStore.isHealthDataAvailable() else { return }
        let type = HKObjectType.workoutType()
        let query = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] _, completion, error in
            guard error == nil else {
                completion()
                return
            }
            let acknowledgement = DeliveryAcknowledgement(finish: completion)
            Task { @MainActor in
                defer { acknowledgement.finish() }
                await self?.receiveWorkoutUpdate()
            }
        }
        observer = query
        healthStore.execute(query)
        healthStore.enableBackgroundDelivery(for: type, frequency: .immediate) { _, _ in }
    }

    private func receiveWorkoutUpdate() async {
        guard UIApplication.shared.isProtectedDataAvailable else {
            deferredSync = true
            return
        }
        deferredSync = false
        await prepare()
        await appStore.processWorkoutDelivery()
    }

    func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) {
        if deferredSync { Task { await receiveWorkoutUpdate() } }
    }
}

@main
@MainActor
struct RunLabApp: App {
    @UIApplicationDelegateAdaptor(WorkoutDelivery.self) private var delivery
    @State private var captureVM = TreadmillCaptureViewModel(liveClient: FTMSTreadmillManager())

    var body: some Scene {
        WindowGroup {
            RootTabView(
                appStore: delivery.appStore,
                captureVM: captureVM,
                healthService: delivery.healthService,
                localStore: delivery.localStore,
                delivery: delivery
            )
        }
    }
}
