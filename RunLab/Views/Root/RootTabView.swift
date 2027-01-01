import RunLabCore
import SwiftUI

struct RootTabView: View {
    @Bindable var appStore: RunLabAppStore

    let healthService: HealthKitService
    let localStore: LocalSessionStore
    let delivery: WorkoutDelivery

    private enum LaunchStage {
        case loading, needsHealthAccess, ready
    }

    private enum RootTab: Hashable {
        case overview, workouts, lab
    }

    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("runlab.completedOnboarding") private var completedOnboarding = false
    @State private var launchStage: LaunchStage = .loading
    @State private var selectedTab: RootTab = .overview
    @State private var labSection: LabSection = .trends
    @State private var labDeepLink: LabDeepLink?
    @State private var workoutsResetToken = UUID()
    @State private var showingSettings: Bool = false
    @State private var returningFromHealth = false
    @State private var showingManualEntry: Bool = false
    @State private var handledMaxHRBPM: Int?

    var body: some View {
        Group {
            switch launchStage {
            case .loading where !completedOnboarding:
                RunLabTheme.canvasBackground.ignoresSafeArea()
            case .needsHealthAccess:
                OnboardingSheetView(
                    healthService: healthService,
                    onRequestFinished: openAndSync
                )
            case .loading, .ready:
                tabs
                    .disabled(launchStage == .loading)
            }
        }
        .tint(RunLabTheme.tint)
        .preferredColorScheme(appStore.preferences.appearance.preferredColorScheme)
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active, launchStage == .ready else { return }
            Task { await openAndSync() }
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
            guard !Task.isCancelled else { return }
            switch await healthService.authorizationPromptStatus() {
            case .shouldRequest, .unknown:
                guard completedOnboarding,
                      case .requested = try? await healthService.requestReadAuthorization() else {
                    launchStage = .needsHealthAccess
                    return
                }
            case .alreadyRequested, .unavailable:
                break
            }
            await openAndSync()
        }
    }

    private func openAndSync() async {
        let firstSync = launchStage != .ready
        let refreshHistory = returningFromHealth
        returningFromHealth = false
        if firstSync {
            appStore.markHealthAuthorizationAlreadyRequested()
            completedOnboarding = true
            delivery.observeWorkouts()
            launchStage = .ready
        }
        if firstSync || refreshHistory {
            await appStore.syncHealthKit(forceFullRefresh: refreshHistory)
        } else {
            await appStore.syncIfStale()
        }
    }

    private func openHealth() {
        returningFromHealth = true
        RunLabTheme.openAppleHealth()
    }

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            OverviewTabView(
                appStore: appStore,
                isLaunching: launchStage == .loading,
                onOpenHealth: openHealth,
                onOpenManualEntry: { showingManualEntry = true },
                onOpenWorkouts: {
                    workoutsResetToken = UUID()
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
                resetToken: workoutsResetToken,
                onOpenSettings: { showingSettings = true }
            )
            .tabItem { Label("Workouts", systemImage: "list.bullet") }
            .tag(RootTab.workouts)

            LabTabView(
                appStore: appStore,
                selectedSection: $labSection,
                deepLink: $labDeepLink,
                onOpenSettings: { showingSettings = true }
            )
            .tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }
            .tag(RootTab.lab)
        }
        .sheet(isPresented: $showingSettings) {
            SettingsSheetView(
                appStore: appStore,
                healthService: healthService,
                onOpenHealth: openHealth
            )
        }
        .sheet(isPresented: $showingManualEntry) {
            ManualConsoleEntrySheet(appStore: appStore, existingSessionID: nil)
        }
        .alert(
            maxHRAlertTitle,
            isPresented: Binding(
                get: {
                    guard launchStage == .ready, !showingSettings, !showingManualEntry,
                          let suggestion = appStore.observedMaxHeartRateSuggestion else { return false }
                    return suggestion.bpm != handledMaxHRBPM
                },
                set: { _ in }
            ),
            presenting: appStore.observedMaxHeartRateSuggestion
        ) { suggestion in
            Button("Use \(suggestion.bpm) bpm") {
                handledMaxHRBPM = suggestion.bpm
                Task { _ = await appStore.acceptObservedMaxHeartRate(suggestion.bpm) }
            }
            Button("Cancel", role: .cancel) {
                handledMaxHRBPM = suggestion.bpm
                Task { await appStore.dismissObservedMaxHeartRate(suggestion.bpm) }
            }
        } message: { suggestion in
            Text("\(suggestion.sustainedSeconds)s+ on \(suggestion.date.formatted(.dateTime.month(.abbreviated).day())).")
        }
    }

    private var maxHRAlertTitle: String {
        guard let bpm = appStore.observedMaxHeartRateSuggestion?.bpm else { return "New Max HR" }
        return "New Max HR: \(bpm) bpm"
    }
}
