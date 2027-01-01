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

    @AppStorage("runlab.deferredHealthRead") private var deferredHealthRead = false
    @AppStorage("runlab.completedOnboarding") private var completedOnboarding = false
    @State private var launchStage: LaunchStage = .loading
    @State private var selectedTab: RootTab = .overview
    @State private var labSection: LabSection = .trends
    @State private var labDeepLink: LabDeepLink?
    @State private var workoutsResetToken = UUID()
    @State private var showingSettings: Bool = false
    @State private var returningFromHealth = false
    @State private var showingManualEntry: Bool = false
    @State private var maxHRPrompt: ObservedMaxHeartRateSuggestion?
    @State private var maxHRPromptError: String?

    var body: some View {
        Group {
            switch launchStage {
            case .loading where !completedOnboarding:
                RunLabTheme.canvasBackground.ignoresSafeArea()
            case .needsHealthAccess:
                OnboardingSheetView(
                    healthService: healthService,
                    onSkipRead: {
                        deferredHealthRead = true
                        appStore.deferHealthRead()
                        launchStage = .ready
                    },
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
            if !deferredHealthRead, !completedOnboarding, (try? await localStore.loadHealthKitAnchor()) != nil {
                completedOnboarding = true
            }
            await delivery.prepare()
            if appStore.isDemoMode {
                await appStore.toggleDemoMode(false)
            }
            guard !Task.isCancelled else { return }
            if deferredHealthRead {
                appStore.deferHealthRead()
                launchStage = .ready
                return
            }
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
        guard !deferredHealthRead else { return }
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
                onOpenSettings: { showingSettings = true },
                onOpenHealth: openHealth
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
        .environment(\.openRunLabSettings) { showingSettings = true }
        .sheet(isPresented: $showingSettings) {
            SettingsSheetView(
                appStore: appStore,
                healthService: healthService,
                onOpenHealth: openHealth,
                onConnect: {
                    await appStore.requestHealthAccessAndSync()
                    if appStore.healthAuthState == .requested {
                        deferredHealthRead = false
                        completedOnboarding = true
                        delivery.observeWorkouts()
                    }
                }
            )
        }
        .sheet(isPresented: $showingManualEntry) {
            ManualConsoleEntrySheet(appStore: appStore, existingSessionID: nil, onOpenHealth: openHealth)
        }
        .onChange(of: launchStage) { _, _ in refreshMaxHRPrompt() }
        .onChange(of: appStore.lastHealthSyncAt) { _, _ in refreshMaxHRPrompt() }
        .onChange(of: appStore.realSessions.count) { _, _ in refreshMaxHRPrompt() }
        .onChange(of: appStore.preferences.profile) { _, _ in refreshMaxHRPrompt() }
        .onChange(of: showingSettings) { _, isOpen in if !isOpen { refreshMaxHRPrompt() } }
        .onChange(of: showingManualEntry) { _, isOpen in if !isOpen { refreshMaxHRPrompt() } }
        .alert(
            maxHRPrompt.map { "New Max HR: \($0.bpm) bpm" } ?? "New Max HR",
            isPresented: Binding(
                get: { maxHRPrompt != nil && maxHRPromptError == nil },
                set: { if !$0 { maxHRPrompt = nil } }
            ),
            presenting: maxHRPrompt
        ) { suggestion in
            Button("Use \(suggestion.bpm) bpm") {
                maxHRPrompt = nil
                Task {
                    if await appStore.acceptObservedMaxHeartRate(suggestion.bpm) {
                        maxHRPromptError = nil
                    } else {
                        maxHRPromptError = "Couldn’t save Max HR."
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                maxHRPrompt = nil
                Task { await appStore.dismissObservedMaxHeartRate(suggestion.bpm) }
            }
        } message: { suggestion in
            Text("\(suggestion.sustainedSeconds)s+ on \(suggestion.date.formatted(.dateTime.month(.abbreviated).day())).")
        }
        .alert("Save Failed", isPresented: Binding(
            get: { maxHRPromptError != nil },
            set: { if !$0 { maxHRPromptError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(maxHRPromptError ?? "Couldn’t save Max HR.")
        }
    }

    private func refreshMaxHRPrompt() {
        guard launchStage == .ready, !showingSettings, !showingManualEntry, maxHRPromptError == nil else { return }
        let suggestion = appStore.observedMaxHeartRateSuggestion
        if maxHRPrompt != suggestion {
            maxHRPrompt = suggestion
        }
    }
}
