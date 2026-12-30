import RunLabCore
import SwiftUI

struct RootTabView: View {
    @Bindable var appStore: RunLabAppStore
    @Bindable var captureVM: TreadmillCaptureViewModel

    let healthService: HealthKitService
    let localStore: LocalSessionStore

    private enum LaunchStage {
        case loading, needsHealthAccess, ready
    }

    private enum RootTab: Hashable {
        case overview, workouts, capture, lab
    }

    @State private var launchStage: LaunchStage = .loading
    @State private var selectedTab: RootTab = .overview
    @State private var labSection: LabSection = .records
    @State private var selectedWorkoutID: UUID?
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
        .task {
            guard launchStage == .loading else { return }
            await appStore.bootstrap()
            if appStore.isDemoMode {
                await appStore.toggleDemoMode(false)
            }
            switch await healthService.authorizationPromptStatus() {
            case .shouldRequest, .unknown:
                launchStage = .needsHealthAccess
            case .alreadyRequested:
                openAndSync()
            case .unavailable:
                launchStage = .ready
            }
        }
    }

    private func openAndSync() {
        launchStage = .ready
        Task { await appStore.syncHealthKit(forceFullRefresh: false) }
    }

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            OverviewTabView(
                appStore: appStore,
                onOpenCapture: { selectedTab = .capture },
                onOpenManualEntry: { showingManualEntry = true },
                onOpenWorkouts: { selectedTab = .workouts },
                onOpenLabSection: { section in
                    labSection = section
                    selectedTab = .lab
                },
                onOpenSettings: { showingSettings = true }
            )
            .tabItem { Label("Overview", systemImage: "gauge.with.dots.needle.33percent") }
            .tag(RootTab.overview)

            WorkoutsTabView(
                appStore: appStore,
                selectedSessionID: $selectedWorkoutID,
                onOpenCapture: { selectedTab = .capture },
                onOpenSettings: { showingSettings = true }
            )
            .tabItem { Label("Workouts", systemImage: "figure.run") }
            .tag(RootTab.workouts)

            CaptureTabView(
                appStore: appStore,
                captureVM: captureVM,
                onSavedSession: selectSession,
                onOpenManualEntry: { showingManualEntry = true },
                onOpenSettings: { showingSettings = true }
            )
            .tabItem { Label("Capture", systemImage: "dot.radiowaves.left.and.right") }
            .tag(RootTab.capture)

            LabTabView(
                appStore: appStore,
                selectedSection: $labSection,
                onSelectSession: selectSession,
                onOpenSettings: { showingSettings = true }
            )
            .tabItem { Label("Lab", systemImage: "waveform.path.ecg") }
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
