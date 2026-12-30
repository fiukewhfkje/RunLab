import RunLabCore
import SwiftUI

struct WorkoutsTabView: View {
    @Bindable var appStore: RunLabAppStore
    @Binding var selectedSessionID: UUID?
    let onOpenCapture: () -> Void
    let onOpenSettings: () -> Void

    private enum Filter: String, CaseIterable {
        case all = "All", matched = "Matched", watch = "Watch Only", review = "Needs Review"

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

    var body: some View {
        let runs = appStore.activeSessions
        NavigationStack {
            List {
                if appStore.isDemoMode {
                    DemoModeBanner(isDemoModeEnabled: true) {
                        Task { await appStore.toggleDemoMode(false) }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                Section {
                    Picker("Workout view", selection: $calendar) {
                        Text("List").tag(false)
                        Text("Calendar").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(minHeight: 44)
                    if !calendar { filters(runs.filter(Filter.review.includes).count) }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .listRowSeparator(.hidden)

                if runs.isEmpty {
                    RunLabEmptyStateView(
                        onConnectTreadmill: onOpenCapture,
                        onLogManualRun: { adding = true },
                        onExploreDemoMode: appStore.isDemoMode ? nil : {
                            Task { await appStore.toggleDemoMode(true) }
                        }
                    )
                    .listRowBackground(Color.clear)
                } else if calendar {
                    RunCalendarView(sessions: runs, units: appStore.preferences.units) { run in
                        row(run)
                    }
                } else {
                    let visible = runs.filter(filter.includes)
                    if visible.isEmpty {
                        ContentUnavailableView("No Runs in This Filter", systemImage: "line.3.horizontal.decrease.circle")
                            .listRowBackground(Color.clear)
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
                    Button("Log Manual Console", systemImage: "plus") { adding = true }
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
            .alert("Delete run from RunLab?", isPresented: .init(
                get: { deletion != nil }, set: { if !$0 { deletion = nil } }
            ), presenting: deletion) { run in
                Button("Delete", role: .destructive) {
                    update(run.id) { try await appStore.deleteSession(id: run.id) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { run in
                Text("This removes \(run.title) and its local data. Apple Health stays unchanged.")
            }
            .alert("Couldn’t update run", isPresented: .init(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {} message: { Text(failure ?? "") }
        }
    }

    private func filters(_ count: Int) -> some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(Filter.allCases, id: \.self) { option in
                    Button { filter = option } label: {
                        HStack {
                            Text(option.rawValue)
                            if option == .review && count > 0 {
                                Text("\(count)").padding(.horizontal, 6)
                                    .background(.primary.opacity(0.12), in: Capsule())
                            }
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .foregroundStyle(filter == option ? RunLabTheme.onTint : Color.primary)
                        .background(filter == option ? RunLabTheme.tint : RunLabTheme.surfaceElevated, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(filter == option ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func row(_ run: MatchedRunSession) -> some View {
        let analysis = appStore.analysis(for: run.id)
        return VStack(alignment: .leading, spacing: 8) {
            Button { selectedSessionID = run.id } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(run.title).font(.headline)
                        Text(run.startDate, format: .dateTime.month().day().year().hour().minute())
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let distance = run.primaryDistanceMeters {
                            ViewThatFits {
                                HStack {
                                    distanceLabel(distance.value)
                                    ProvenanceBadge(provenance: distance.provenance, compact: true)
                                }
                                VStack(alignment: .leading) {
                                    distanceLabel(distance.value)
                                    ProvenanceBadge(provenance: distance.provenance, compact: true)
                                }
                            }
                        }
                        Text("Active \(RunLabFormatting.formatDuration(seconds: run.activeDurationSeconds))")
                            .font(.subheadline)
                            .accessibilityLabel("Active time, \(Duration.seconds(run.activeDurationSeconds).formatted(.units()))")
                        if let hr = analysis?.averageHeartRateBPM {
                            Label("Avg \(Int(hr.rounded())) bpm", systemImage: "heart.fill")
                                .foregroundStyle(RunLabTheme.heartRate)
                                .font(.subheadline)
                                .accessibilityLabel("Watch average heart rate, \(Int(hr.rounded())) beats per minute")
                        }
                        if let flat = analysis?.flatEquivalent.value, abs(flat.timeDeltaSeconds) >= 0.5 {
                            Text("Flat \(RunLabFormatting.formatSignedDurationDelta(seconds: flat.timeDeltaSeconds))")
                                .font(.caption.bold()).padding(6)
                                .background(RunLabTheme.surfaceElevated, in: Capsule())
                                .accessibilityHint("Experimental flat-equivalent time difference")
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens workout details.")
            if run.healthKitWorkout?.indoorClassification == .ambiguousNeedsReview {
                Divider()
                Text("Apple Health didn’t specify whether this run was indoors.").font(.footnote)
                Button("Confirm Indoor Run") { classify(run.id, indoor: true) }
                    .buttonStyle(RunLabPrimaryButtonStyle())
                Button("Remove (Outdoor)") { classify(run.id, indoor: false) }
                    .buttonStyle(RunLabSecondaryButtonStyle())
            }
        }
        .disabled(pending.contains(run.id))
        .padding(.vertical, 6)
        .listRowBackground(RunLabTheme.surfacePrimary)
        .swipeActions(allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash") { deletion = run }
                .tint(RunLabTheme.critical)
        }
    }

    private func distanceLabel(_ meters: Double) -> some View {
        Text(RunLabFormatting.formatDistance(meters: meters, units: appStore.preferences.units))
            .font(.title3.bold())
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
