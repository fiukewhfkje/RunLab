import HealthKit
import OSLog
import RunLabCore
import SwiftUI

private let workoutDeliveryLogger = Logger(subsystem: "com.ashtonchang.RunLab", category: "WorkoutDelivery")

private struct DeliveryAcknowledgement: @unchecked Sendable {
    let finish: HKObserverQueryCompletionHandler
}

@MainActor
final class WorkoutDelivery: NSObject, UIApplicationDelegate {
    enum BackgroundDeliveryRegistrationState: Equatable {
        case idle
        case unavailable
        case registering
        case registered(at: Date)
        case declined(at: Date)
        case failed(domain: String, code: Int, at: Date)
    }

    struct ObserverErrorDiagnostic: Equatable {
        let domain: String
        let code: Int
        let at: Date
    }

    private let healthStore = HKHealthStore()
    let localStore = LocalSessionStore()
    lazy var healthService = HealthKitService(healthStore: healthStore)
    lazy var appStore = RunLabAppStore(store: localStore, healthService: healthService)
    private var observer: HKObserverQuery?
    private var startup: Task<Void, Never>?
    private var deferredSync = false
    private(set) var backgroundDeliveryState: BackgroundDeliveryRegistrationState = .idle
    private(set) var lastObserverError: ObserverErrorDiagnostic?
    private var isRegisteringBackgroundDelivery = false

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
        guard HKHealthStore.isHealthDataAvailable() else {
            backgroundDeliveryState = .unavailable
            workoutDeliveryLogger.notice("Workout observer skipped: Health data unavailable")
            return
        }
        let type = HKObjectType.workoutType()
        if observer == nil {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] _, completion, error in
                if let error {
                    let nsError = error as NSError
                    let domain = nsError.domain
                    let code = nsError.code
                    workoutDeliveryLogger.error("Workout observer error: domain=\(domain, privacy: .public) code=\(code, privacy: .public)")
                    Task { @MainActor in
                        self?.recordObserverError(domain: domain, code: code)
                    }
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
            workoutDeliveryLogger.info("Workout observer query executed")
        }
        registerBackgroundDeliveryIfNeeded(for: type)
    }

    private func registerBackgroundDeliveryIfNeeded(for type: HKObjectType) {
        guard !isRegisteringBackgroundDelivery else { return }
        if case .registered = backgroundDeliveryState { return }
        isRegisteringBackgroundDelivery = true
        backgroundDeliveryState = .registering
        healthStore.enableBackgroundDelivery(for: type, frequency: .immediate) { [weak self] success, error in
            let nsError = error as NSError?
            let domain = nsError?.domain
            let code = nsError?.code
            Task { @MainActor in
                self?.recordBackgroundDeliveryRegistration(success: success, errorDomain: domain, errorCode: code)
            }
        }
    }

    private func recordBackgroundDeliveryRegistration(success: Bool, errorDomain: String?, errorCode: Int?) {
        isRegisteringBackgroundDelivery = false
        let now = Date()
        if let errorDomain, let errorCode {
            backgroundDeliveryState = .failed(domain: errorDomain, code: errorCode, at: now)
            workoutDeliveryLogger.error("Background delivery registration failed: domain=\(errorDomain, privacy: .public) code=\(errorCode, privacy: .public)")
        } else if success {
            backgroundDeliveryState = .registered(at: now)
            workoutDeliveryLogger.info("Background delivery registration succeeded")
        } else {
            backgroundDeliveryState = .declined(at: now)
            workoutDeliveryLogger.error("Background delivery registration returned false without error")
        }
    }

    private func recordObserverError(domain: String, code: Int) {
        lastObserverError = ObserverErrorDiagnostic(domain: domain, code: code, at: Date())
    }

    private func receiveWorkoutUpdate() async {
        guard UIApplication.shared.isProtectedDataAvailable else {
            deferredSync = true
            workoutDeliveryLogger.info("Workout delivery deferred until protected data is available")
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
