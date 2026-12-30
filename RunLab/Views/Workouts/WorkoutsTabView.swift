import RunLabCore
import SwiftUI

struct WorkoutsTabView: View {
    @Bindable var appStore: RunLabAppStore
    @Binding var selectedSessionID: UUID?
    let onOpenCapture: () -> Void
    let onOpenSettings: () -> Void

    private enum Filter: String, CaseIterable {
        case all = "All", matched = "Matched", watch = "Watch", review = "Review"

        func includes(_ run: MatchedRunSession) -> Bool {
            switch self {
            case .all: true
            case .matched: run.isMatched
            case .watch: run.healthKitWorkout != nil && run.treadmillSession == nil
            case .review: !run.isMatched || run.healthKitWorkout?.indoorClassification == .ambiguousNeedsReview
            }
        }
    }

    @State private var calendar = false
    @State private var filter = Filter.all
    @State private var adding = false
    @State private var deletion: MatchedRunSession?
    @State private var failure: String?
    @State private var pending = Set<UUID>()

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let runs = appStore.activeSessions
        NavigationStack {
            List {
                if appStore.isDemoMode {
                    DemoModeBanner(isDemoModeEnabled: true) {
                        Task { await appStore.toggleDemoMode(false) }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 2, trailing: 16))
                    .listRowSeparator(.hidden)
                }

                Section {
                    VStack(spacing: RunLabSpacing.sm) {
                        Picker("View", selection: $calendar) {
                            Text("List").tag(false)
                            Text("Calendar").tag(true)
                        }
                        .pickerStyle(.segmented)

                        if !calendar {
                            filters(runs.filter(Filter.review.includes).count)
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                .listRowSeparator(.hidden)

                if runs.isEmpty {
                    RunLabEmptyStateView(
                        title: "No Workouts",
                        description: "Connect a treadmill, log a console run, or try Demo Mode.",
                        onConnectTreadmill: onOpenCapture,
                        onLogManualRun: { adding = true },
                        onExploreDemoMode: appStore.isDemoMode ? nil : {
                            Task { await appStore.toggleDemoMode(true) }
                        }
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else if calendar {
                    RunCalendarView(sessions: runs, units: appStore.preferences.units) { run in
                        row(run)
                    }
                } else {
                    let visible = runs.filter(filter.includes)
                    if visible.isEmpty {
                        ContentUnavailableView("No Matching Runs", systemImage: "line.3.horizontal.decrease.circle")
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    ForEach(visible) { run in row(run) }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(RunLabTheme.canvasBackground)
            .monospacedDigit()
            .navigationTitle("Workouts")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(item: $selectedSessionID) { id in
                WorkoutDetailView(appStore: appStore, sessionID: id)
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Log Console Run", systemImage: "plus") { adding = true }
                    Button("Settings", systemImage: "gearshape", action: onOpenSettings)
                }
            }
            .sheet(isPresented: $adding) {
                ManualConsoleEntrySheet(appStore: appStore, existingSessionID: nil)
            }
            .refreshable {
                guard !appStore.isDemoMode else { return }
                await appStore.syncHealthKit(forceFullRefresh: false)
            }
            .onChange(of: appStore.isDemoMode) { filter = .all }
            .alert("Delete Run?", isPresented: .init(
                get: { deletion != nil }, set: { if !$0 { deletion = nil } }
            ), presenting: deletion) { run in
                Button("Delete", role: .destructive) {
                    update(run.id) { try await appStore.deleteSession(id: run.id) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { run in
                Text("Removes \(run.title) locally. Apple Health is unchanged.")
            }
            .alert("Update Failed", isPresented: .init(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {} message: { Text(failure ?? "") }
        }
    }

    private func filters(_ reviewCount: Int) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: RunLabSpacing.sm) {
                ForEach(Filter.allCases, id: \.self) { option in
                    let isSelected = filter == option
                    Button { filter = option } label: {
                        HStack(spacing: 5) {
                            Text(option.rawValue)
                            if option == .review && reviewCount > 0 {
                                Text("\(reviewCount)")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(
                                        isSelected ? RunLabTheme.onTint.opacity(0.18) : Color.primary.opacity(0.12),
                                        in: Capsule()
                                    )
                            }
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, RunLabSpacing.md)
                        .padding(.vertical, 7)
                        .foregroundStyle(isSelected ? RunLabTheme.onTint : Color.primary)
                        .background(
                            isSelected ? RunLabTheme.tint : RunLabTheme.surfaceElevated,
                            in: Capsule()
                        )
                        .overlay {
                            if !isSelected {
                                Capsule().strokeBorder(RunLabTheme.hairlineBorder, lineWidth: 1)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func row(_ run: MatchedRunSession) -> some View {
        let analysis = appStore.analysis(for: run.id)
        let primaryDistance = run.primaryDistanceMeters
        let paceSpeed: Double? = {
            if let s = analysis?.averageSpeedMetersPerSecond, s > 0.1, s.isFinite {
                return s
            }
            if let d = primaryDistance?.value, d > 0, run.activeDurationSeconds > 0 {
                return d / run.activeDurationSeconds
            }
            return nil
        }()

        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            Button { selectedSessionID = run.id } label: {
                HStack(alignment: .center, spacing: RunLabSpacing.md) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                            Text(run.title)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: RunLabSpacing.xs)
                            Text(run.startDate, format: .dateTime.month(.abbreviated).day())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if let distance = primaryDistance {
                            HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                                Text(RunLabFormatting.formatDistance(meters: distance.value, units: appStore.preferences.units))
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(.primary)
                                ProvenanceBadge(provenance: distance.provenance, compact: true)
                            }
                        } else {
                            Text(RunLabFormatting.formatDuration(seconds: run.activeDurationSeconds))
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.primary)
                        }

                        metricsStrip(run: run, analysis: analysis, paceSpeed: paceSpeed, hasDistance: primaryDistance != nil)
                    }

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens workout details.")

            if run.healthKitWorkout?.indoorClassification == .ambiguousNeedsReview {
                HStack(spacing: RunLabSpacing.sm) {
                    Text("Indoor run?")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: RunLabSpacing.xs)
                    Button("Indoor") { classify(run.id, indoor: true) }
                        .buttonStyle(RunLabPrimaryButtonStyle())
                    Button("Outdoor") { classify(run.id, indoor: false) }
                        .buttonStyle(RunLabSecondaryButtonStyle())
                }
                .padding(.top, 2)
            }
        }
        .disabled(pending.contains(run.id))
        .listRowBackground(RunLabTheme.surfacePrimary)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        .swipeActions(allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash") { deletion = run }
                .tint(RunLabTheme.critical)
        }
    }

    @ViewBuilder
    private func metricsStrip(
        run: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?,
        paceSpeed: Double?,
        hasDistance: Bool
    ) -> some View {
        let items: some View = Group {
            if hasDistance {
                Text(RunLabFormatting.formatDuration(seconds: run.activeDurationSeconds))
                    .accessibilityLabel("Duration \(Duration.seconds(run.activeDurationSeconds).formatted(.units()))")
            }
            if let paceSpeed {
                Text(RunLabFormatting.formatPace(metersPerSecond: paceSpeed, units: appStore.preferences.units))
            }
            if let hr = analysis?.averageHeartRateBPM {
                HStack(spacing: 3) {
                    Image(systemName: "heart.fill")
                        .imageScale(.small)
                        .foregroundStyle(RunLabTheme.heartRate)
                    Text("\(Int(hr.rounded()))")
                        .foregroundStyle(RunLabTheme.heartRate)
                }
                .accessibilityLabel("Average heart rate \(Int(hr.rounded())) beats per minute")
            }
        }

        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                items
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
        } else {
            HStack(spacing: RunLabSpacing.md) {
                items
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
        }
    }

    private func classify(_ id: UUID, indoor: Bool) {
        update(id) { try await appStore.confirmAmbiguousIndoorWorkout(sessionID: id, isIndoor: indoor) }
    }

    private func update(_ id: UUID, operation: @escaping @MainActor () async throws -> Void) {
        guard pending.insert(id).inserted else { return }
        Task {
            defer { pending.remove(id) }
            do { try await operation() } catch { failure = error.localizedDescription }
        }
    }
}
