import RunLabCore
import SwiftUI

enum LabSection: String, CaseIterable, Identifiable {
    case trends = "Trends"
    case records = "PRs"

    var id: String { rawValue }

    var accessibilityName: String {
        switch self {
        case .trends: "Trends"
        case .records: "Personal Records"
        }
    }
}

struct RunScopePicker: View {
    @Binding var selection: RunScope

    var body: some View {
        Picker("Running history", selection: $selection) {
            ForEach(RunScope.allCases, id: \.self) { scope in
                Text(scope.rawValue).tag(scope)
            }
        }
        .pickerStyle(.segmented)
    }
}

struct LabTabView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Bindable var appStore: RunLabAppStore
    @Binding var selectedSection: LabSection
    @Binding var deepLink: LabDeepLink?
    let onOpenSettings: () -> Void

    @State private var showCompareSheet = false
    @State private var navPath: [UUID] = []
    @State private var forceDistanceToken: UUID?

    var body: some View {
        NavigationStack(path: $navPath) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
                        Picker("Lab Section", selection: $selectedSection) {
                            ForEach(LabSection.allCases) { section in
                                Text(section.rawValue)
                                    .accessibilityLabel(section.accessibilityName)
                                    .tag(section)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityLabel("Lab view section")

                        RunScopePicker(selection: $appStore.runScope)
                        sectionContent
                            .id(appStore.runScope)
                    }
                    .padding(.horizontal, RunLabSpacing.lg)
                    .padding(.top, RunLabSpacing.md)
                    .padding(.bottom, RunLabSpacing.xxl)
                }
                .onAppear {
                    handleDeepLink(proxy: proxy)
                }
                .onChange(of: deepLink) { _, _ in
                    handleDeepLink(proxy: proxy)
                }
                .refreshable {
                    await appStore.syncHealthKit(forceFullRefresh: false)
                }
            }
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
            .navigationDestination(for: UUID.self) { id in
                WorkoutDetailView(appStore: appStore, sessionID: id, onOpenSettings: onOpenSettings)
            }
            .navigationTitle("Lab")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showCompareSheet = true
                    } label: {
                        Image(systemName: "arrow.left.arrow.right")
                    }
                    .disabled(appStore.runningSessions.count < 2)
                    .accessibilityLabel("Compare runs")
                    .accessibilityHint(
                        appStore.runningSessions.count < 2
                            ? "Add two runs to compare them."
                            : "Compare heart rate and run metrics."
                    )

                    Button(action: onOpenSettings) {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                    .accessibilityHint("Opens units, profile, and Apple Health settings.")
                }
            }
            .sheet(isPresented: $showCompareSheet) {
                RunCompareView(appStore: appStore)
            }
        }
    }

    private func handleDeepLink(proxy: ScrollViewProxy) {
        guard let link = deepLink else { return }
        deepLink = nil
        if !navPath.isEmpty {
            navPath = []
        }
        selectedSection = link.section
        if link.anchor == .runningDistance {
            forceDistanceToken = link.id
        }
        if let anchor = link.anchor {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                if reduceMotion {
                    proxy.scrollTo(anchor, anchor: .top)
                } else {
                    withAnimation(.snappy(duration: 0.3)) {
                        proxy.scrollTo(anchor, anchor: .top)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch selectedSection {
        case .trends:
            TrendsAndComparisonSectionView(appStore: appStore, forceDistanceToken: forceDistanceToken)
        case .records:
            if appStore.runningStats.totalRuns == 0 {
                ContentUnavailableView(
                    "No Runs in This View",
                    systemImage: "trophy",
                    description: Text("Choose another filter or record a run to see personal records.")
                )
            } else {
                PersonalRecordsSectionView(appStore: appStore)
            }
        }
    }
}
