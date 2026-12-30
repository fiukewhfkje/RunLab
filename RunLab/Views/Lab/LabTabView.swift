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

struct LabTabView: View {
    @Bindable var appStore: RunLabAppStore
    @Binding var selectedSection: LabSection
    let onOpenSettings: () -> Void

    @State private var showCompareSheet = false

    var body: some View {
        NavigationStack {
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

                    sectionContent
                }
                .padding(.horizontal, RunLabSpacing.lg)
                .padding(.vertical, RunLabSpacing.md)
            }
            .refreshable {
                await appStore.syncHealthKit(forceFullRefresh: false)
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
                    .disabled(appStore.activeSessions.count < 2)
                    .accessibilityLabel("Compare runs")
                    .accessibilityHint(
                        appStore.activeSessions.count < 2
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

    @ViewBuilder
    private var sectionContent: some View {
        switch selectedSection {
        case .trends:
            if appStore.activeSessions.isEmpty && appStore.activeOutdoorVO2Samples.isEmpty {
                ContentUnavailableView(
                    "No Trends Yet",
                    systemImage: "chart.xyaxis.line",
                    description: Text("Add an indoor run to see trends.")
                )
            } else {
                TrendsAndComparisonSectionView(appStore: appStore)
            }
        case .records:
            if appStore.activeSessions.isEmpty {
                ContentUnavailableView(
                    "No Indoor PRs Yet",
                    systemImage: "trophy",
                    description: Text("Add an indoor run to see personal records.")
                )
            } else {
                PersonalRecordsSectionView(appStore: appStore)
            }
        }
    }
}
