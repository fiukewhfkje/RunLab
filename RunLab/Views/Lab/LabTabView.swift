import RunLabCore
import SwiftUI

struct LabTabView: View {
    private enum LabSection: String, CaseIterable, Identifiable {
        case records = "PRs"
        case trends = "Trends"
        case agreement = "Watch vs Belt"

        var id: String { rawValue }

        var accessibilityName: String {
            switch self {
            case .records: "Personal Records"
            case .trends: "Trends"
            case .agreement: "Watch vs Belt"
            }
        }
    }

    @Bindable var appStore: RunLabAppStore
    let onSelectSession: (UUID) -> Void
    let onOpenSettings: () -> Void

    @State private var selectedSection: LabSection = .records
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
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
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
                            ? "Requires at least two recorded runs."
                            : "Opens side-by-side heart rate and metric comparison."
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
        case .records:
            if appStore.activeSessions.isEmpty {
                ContentUnavailableView(
                    "No PRs Yet",
                    systemImage: "stopwatch",
                    description: Text("Log or sync an indoor run to see your records.")
                )
            } else {
                PersonalRecordsSectionView(
                    appStore: appStore,
                    onSelectSession: onSelectSession
                )
            }
        case .trends:
            if appStore.activeSessions.isEmpty {
                ContentUnavailableView(
                    "No Trends Yet",
                    systemImage: "chart.xyaxis.line",
                    description: Text("Add indoor runs to see trends.")
                )
            } else {
                TrendsAndComparisonSectionView(
                    appStore: appStore,
                    onSelectSession: onSelectSession
                )
            }
        case .agreement:
            DeviceAgreementSectionView(appStore: appStore, onSelectSession: onSelectSession)
        }
    }
}
