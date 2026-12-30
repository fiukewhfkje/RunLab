import RunLabCore
import SwiftUI

struct RootTabView: View {
    @Bindable var appStore: RunLabAppStore
    @Bindable var captureVM: TreadmillCaptureViewModel

    private enum RootTab: Hashable {
        case overview, workouts, capture, lab
    }

    @AppStorage("runlab.hasSeenOnboarding") private var hasSeenOnboarding: Bool = false
    @State private var selectedTab: RootTab = .overview
    @State private var selectedWorkoutID: UUID?
    @State private var showingSettings: Bool = false
    @State private var showingManualEntry: Bool = false
    @State private var showingOnboarding: Bool = false

    var body: some View {
        TabView(selection: $selectedTab) {
            OverviewTabView(
                appStore: appStore,
                onSelectSession: selectSession,
                onOpenCapture: { selectedTab = .capture },
                onOpenManualEntry: { showingManualEntry = true },
                onOpenLab: { selectedTab = .lab },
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
            .tabItem { Label("Workouts", systemImage: "figure.indoor.run") }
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
                onSelectSession: selectSession,
                onOpenSettings: { showingSettings = true }
            )
            .tabItem { Label("Lab", systemImage: "waveform.path.ecg") }
            .tag(RootTab.lab)
        }
        .sheet(isPresented: $showingSettings) { SettingsSheetView(appStore: appStore) }
        .sheet(isPresented: $showingManualEntry) {
            ManualConsoleEntrySheet(appStore: appStore, existingSessionID: nil)
        }
        .sheet(isPresented: $showingOnboarding, onDismiss: {
            hasSeenOnboarding = true
        }) {
            OnboardingSheetView(appStore: appStore) {
                hasSeenOnboarding = true
                showingOnboarding = false
            }
        }
        .onChange(of: appStore.hasLoaded) {
            if appStore.hasLoaded && !hasSeenOnboarding && appStore.realSessions.isEmpty && !appStore.isDemoMode {
                showingOnboarding = true
            }
        }
        .onChange(of: appStore.isDemoMode) { selectedWorkoutID = nil }
        .tint(RunLabTheme.tint)
        .preferredColorScheme(appStore.preferences.appearance.preferredColorScheme)
    }

    private func selectSession(_ id: UUID) {
        selectedWorkoutID = id
        selectedTab = .workouts
    }
}
