import RunLabCore
import SwiftUI

struct RootTabView: View {
    @Bindable var appStore: RunLabAppStore
    @Bindable var captureVM: TreadmillCaptureViewModel

    let healthService: HealthKitService
    let localStore: LocalSessionStore
    let delivery: WorkoutDelivery

    private enum LaunchStage {
        case loading, needsHealthAccess, ready
    }

    private enum RootTab: Hashable {
        case overview, workouts, capture, lab
    }

    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("runlab.completedOnboarding") private var completedOnboarding = false
    @State private var launchStage: LaunchStage = .loading
    @State private var selectedTab: RootTab = .overview
    @State private var labSection: LabSection = .trends
    @State private var labDeepLink: LabDeepLink?
    @State private var selectedWorkoutID: UUID?
    @State private var workoutsResetToken = UUID()
    @State private var showingSettings: Bool = false
    @State private var previewAfterSettings = false
    @State private var previewingOnboarding = false
    @State private var showingManualEntry: Bool = false

    var body: some View {
        Group {
            switch launchStage {
            case .loading:
                ZStack {
                    RunLabTheme.canvasBackground.ignoresSafeArea()
                    ProgressView()
                }
            case .needsHealthAccess:
                OnboardingSheetView(healthService: healthService, onAuthorized: openAndSync)
            case .ready:
                tabs
            }
        }
        .tint(RunLabTheme.tint)
        .preferredColorScheme(appStore.preferences.appearance.preferredColorScheme)
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active, launchStage == .ready else { return }
            captureVM.resumeConnection()
            Task { await appStore.syncIfStale() }
        }
        .task(id: scenePhase == .background) {
            guard scenePhase != .background, launchStage == .loading else { return }
            if !completedOnboarding, (try? await localStore.loadHealthKitAnchor()) != nil {
                completedOnboarding = true
            }
            await delivery.prepare()
            if appStore.isDemoMode {
                await appStore.toggleDemoMode(false)
            }
            switch await healthService.authorizationPromptStatus() {
            case .shouldRequest, .unknown:
                guard completedOnboarding else {
                    launchStage = .needsHealthAccess
                    return
                }
                launchStage = .ready
                if case .requested = try? await healthService.requestReadAuthorization() {
                    openAndSync()
                } else {
                    await appStore.syncIfStale()
                }
            case .alreadyRequested:
                appStore.markHealthAuthorizationAlreadyRequested()
                openAndSync()
            case .unavailable:
                launchStage = .ready
            }
        }
    }

    private func openAndSync() {
        completedOnboarding = true
        delivery.observeWorkouts()
        launchStage = .ready
        Task { await appStore.syncHealthKit(forceFullRefresh: false) }
    }

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            OverviewTabView(
                appStore: appStore,
                onOpenCapture: { selectedTab = .capture },
                onOpenManualEntry: { showingManualEntry = true },
                onOpenWorkouts: {
                    workoutsResetToken = UUID()
                    selectedWorkoutID = nil
                    selectedTab = .workouts
                },
                onOpenLab: { section, anchor in
                    labSection = section
                    labDeepLink = LabDeepLink(section: section, anchor: anchor)
                    selectedTab = .lab
                },
                onOpenSettings: { showingSettings = true }
            )
            .tabItem { Label("Overview", systemImage: "gauge.with.dots.needle.33percent") }
            .tag(RootTab.overview)

            WorkoutsTabView(
                appStore: appStore,
                selectedSessionID: $selectedWorkoutID,
                resetToken: workoutsResetToken,
                onOpenCapture: { selectedTab = .capture },
                onOpenSettings: { showingSettings = true }
            )
            .tabItem { Label("Workouts", systemImage: "list.bullet") }
            .tag(RootTab.workouts)

            CaptureTabView(
                appStore: appStore,
                captureVM: captureVM,
                onSavedSession: selectSession,
                onOpenManualEntry: { showingManualEntry = true },
                onOpenSettings: { showingSettings = true }
            )
            .tabItem { Label("Treadmill", systemImage: "dot.radiowaves.left.and.right") }
            .tag(RootTab.capture)

            LabTabView(
                appStore: appStore,
                selectedSection: $labSection,
                deepLink: $labDeepLink,
                onOpenSettings: { showingSettings = true }
            )
            .tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }
            .tag(RootTab.lab)
        }
        .sheet(isPresented: $showingSettings, onDismiss: {
            guard previewAfterSettings else { return }
            previewAfterSettings = false
            previewingOnboarding = true
        }) {
            #if DEBUG
            SettingsSheetView(
                appStore: appStore,
                localStore: localStore,
                healthAvailable: healthService.isHealthDataAvailable,
                onPreviewOnboarding: {
                    previewAfterSettings = true
                    showingSettings = false
                }
            )
            #else
            SettingsSheetView(
                appStore: appStore,
                localStore: localStore,
                healthAvailable: healthService.isHealthDataAvailable,
                onPreviewOnboarding: nil
            )
            #endif
        }
        .fullScreenCover(isPresented: $previewingOnboarding) {
            OnboardingSheetView(healthService: healthService, isPreview: true) {
                previewingOnboarding = false
            }
        }
        .sheet(isPresented: $showingManualEntry) {
            ManualConsoleEntrySheet(appStore: appStore, existingSessionID: nil)
        }
    }

    private func selectSession(_ id: UUID) {
        selectedWorkoutID = id
        selectedTab = .workouts
    }
}
