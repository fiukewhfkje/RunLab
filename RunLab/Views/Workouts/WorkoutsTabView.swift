import RunLabCore
import SwiftUI

struct WorkoutsTabView: View {
    @Bindable var appStore: RunLabAppStore
    @Binding var selectedSessionID: UUID?
    var resetToken: UUID = UUID()
    let onOpenCapture: () -> Void
    let onOpenSettings: () -> Void

    private enum Filter: String, CaseIterable {
        case all = "All", matched = "Matched", watch = "Watch", review = "Review"

        func includes(_ run: MatchedRunSession) -> Bool {
            switch self {
            case .all: true
            case .matched: run.isMatched
            case .watch: run.healthKitWorkout != nil && run.treadmillSession == nil
            case .review: run.healthKitWorkout?.indoorClassification == .ambiguousNeedsReview
            }
        }
    }

    private struct MatchTarget: Identifiable {
        let id: UUID
    }

    @State private var path: [UUID] = []
    @State private var calendar = false
    @State private var filter = Filter.all
    @State private var adding = false
    @State private var matchTarget: MatchTarget?
    @State private var deletion: MatchedRunSession?
    @State private var outdoorConfirmRun: MatchedRunSession?
    @State private var failure: String?
    @State private var pending = Set<UUID>()

    @Environment(\.calendar) private var deviceCalendar
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let runs = appStore.activeSessions
        let hasMatched = runs.contains(where: Filter.matched.includes)
        let hasWatch = runs.contains(where: Filter.watch.includes)
        let ambiguousCount = runs.filter(Filter.review.includes).count
        let nonAllFilters: [Filter] = {
            var items: [Filter] = []
            if hasMatched { items.append(.matched) }
            if hasWatch { items.append(.watch) }
            if ambiguousCount > 0 { items.append(.review) }
            return items
        }()
        let visibleFilters: [Filter] = (runs.count >= 2 && nonAllFilters.count >= 2) ? ([.all] + nonAllFilters) : []
        let activeFilter: Filter = visibleFilters.contains(filter) ? filter : .all
        let isCalendarMode = calendar && runs.count >= 2
        let visible = isCalendarMode ? [] : runs.filter(activeFilter.includes)
        let monthGroups = isCalendarMode ? [] : groupedByMonth(visible)

        NavigationStack(path: $path) {
            List {
                if runs.count >= 2 {
                    Section {
                        VStack(spacing: !isCalendarMode && !visibleFilters.isEmpty ? RunLabSpacing.xs : 0) {
                            Picker("View", selection: $calendar) {
                                Text("List").tag(false)
                                Text("Calendar").tag(true)
                            }
                            .pickerStyle(.segmented)

                            if !isCalendarMode && !visibleFilters.isEmpty {
                                filters(visibleFilters: visibleFilters, ambiguousCount: ambiguousCount, activeFilter: activeFilter)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowSeparator(.hidden)
                }

                if runs.isEmpty {
                    RunLabEmptyStateView(
                        title: "No Indoor Runs",
                        description: "Connect a treadmill or log a run manually.",
                        onConnectTreadmill: onOpenCapture,
                        onLogManualRun: { adding = true }
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else if isCalendarMode {
                    RunCalendarView(sessions: runs, units: appStore.preferences.units) { run in
                        row(run)
                    }
                } else if visible.isEmpty {
                    Section {
                        ContentUnavailableView("No Matching Runs", systemImage: "line.3.horizontal.decrease.circle")
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                } else {
                    ForEach(monthGroups, id: \.month) { group in
                        Section {
                            ForEach(group.sessions) { run in
                                row(run)
                            }
                        } header: {
                            Text(group.month, format: .dateTime.month(.wide).year())
                                .font(.subheadline.weight(.semibold))
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary)
                                .textCase(nil)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden)
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
            .monospacedDigit()
            .navigationTitle("Indoor Runs")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: UUID.self) { id in
                WorkoutDetailView(appStore: appStore, sessionID: id, onOpenSettings: onOpenSettings)
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Log Run", systemImage: "plus") { adding = true }
                    Button("Settings", systemImage: "gearshape", action: onOpenSettings)
                }
            }
            .sheet(isPresented: $adding) {
                ManualConsoleEntrySheet(appStore: appStore, existingSessionID: nil)
            }
            .sheet(item: $matchTarget) { target in
                SessionMatchSheet(appStore: appStore, sessionID: target.id)
            }
            .refreshable {
                await appStore.syncHealthKit(forceFullRefresh: false)
            }
            .onAppear {
                consumeDeepLink()
            }
            .onChange(of: selectedSessionID) { _, newValue in
                guard newValue != nil else { return }
                consumeDeepLink()
            }
            .onChange(of: resetToken) { _, _ in
                if !path.isEmpty { path = [] }
            }
            .onChange(of: runs.count) { _, newCount in
                if newCount < 2 && calendar { calendar = false }
            }
            .onChange(of: visibleFilters) { _, newFilters in
                if !newFilters.contains(filter) { filter = .all }
            }
            .alert("Mark as Outdoor?", isPresented: .init(
                get: { outdoorConfirmRun != nil }, set: { if !$0 { outdoorConfirmRun = nil } }
            ), presenting: outdoorConfirmRun) { run in
                Button("Remove", role: .destructive) {
                    classify(run.id, indoor: false)
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Removes this run from RunLab. Apple Health is unchanged.")
            }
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
            .alert("Error", isPresented: .init(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {} message: { Text(failure ?? "") }
        }
    }

    private func consumeDeepLink() {
        guard let id = selectedSessionID else { return }
        path = [id]
        selectedSessionID = nil
    }

    private func groupedByMonth(_ runs: [MatchedRunSession]) -> [(month: Date, sessions: [MatchedRunSession])] {
        let grouped = Dictionary(grouping: runs) { run -> Date in
            let components = deviceCalendar.dateComponents([.year, .month], from: run.startDate)
            return deviceCalendar.date(from: components) ?? deviceCalendar.startOfDay(for: run.startDate)
        }
        return grouped.keys.sorted(by: >).map { month in
            let sessions = (grouped[month] ?? []).sorted { $0.startDate > $1.startDate }
            return (month: month, sessions: sessions)
        }
    }

    private func filters(visibleFilters: [Filter], ambiguousCount: Int, activeFilter: Filter) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: RunLabSpacing.sm) {
                ForEach(visibleFilters, id: \.self) { option in
                    let isSelected = activeFilter == option
                    Button { filter = option } label: {
                        HStack(spacing: 5) {
                            Text(option.rawValue)
                            if option == .review {
                                Text("\(ambiguousCount)")
                                    .font(.caption2.weight(.bold))
                                    .fontDesign(.rounded)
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
                        .padding(.vertical, 5)
                        .foregroundStyle(isSelected ? RunLabTheme.onTint : Color.primary)
                        .background(
                            isSelected ? RunLabTheme.tint : RunLabTheme.surfacePrimary,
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
                    .padding(.vertical, typeSize.isAccessibilitySize ? 0 : -7)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func row(_ run: MatchedRunSession) -> some View {
        let analysis = appStore.analysis(for: run.id)
        let primaryDistance = run.primaryDistanceMeters
        let canMatch = !run.isMatched && appStore.hasMatchCandidates(for: run.id)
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
            NavigationLink(value: run.id) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                        Text(run.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: RunLabSpacing.xs)
                        HStack(spacing: 4) {
                            sourceCue(run)
                            Text(run.startDate, format: .dateTime.month(.abbreviated).day())
                                .font(.caption.weight(.medium))
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .layoutPriority(1)
                    }

                    if let distance = primaryDistance {
                        Text(RunLabFormatting.formatDistance(meters: distance.value, units: appStore.preferences.units))
                            .font(.title2.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(.primary)
                    } else {
                        Text(RunLabFormatting.formatDuration(seconds: run.activeDurationSeconds))
                            .font(.title2.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(.primary)
                    }

                    metricsStrip(run: run, analysis: analysis, paceSpeed: paceSpeed, hasDistance: primaryDistance != nil)
                }
                .padding(.vertical, 4)
            }
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens run details.")

            if run.healthKitWorkout?.indoorClassification == .ambiguousNeedsReview {
                HStack(spacing: RunLabSpacing.sm) {
                    Text("Indoor run?")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: RunLabSpacing.xs)
                    Button { classify(run.id, indoor: true) } label: {
                        Text("Indoor")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(RunLabTheme.onTint)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(RunLabTheme.tint, in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    Button { outdoorConfirmRun = run } label: {
                        Text("Outdoor")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(RunLabTheme.tint)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(RunLabTheme.tint.opacity(0.12), in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .disabled(pending.contains(run.id))
        .listRowBackground(RunLabTheme.surfacePrimary)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive) { deletion = run }
            if canMatch {
                Button("Match", systemImage: "link") {
                    matchTarget = MatchTarget(id: run.id)
                }
                .tint(RunLabTheme.speed)
            }
        }
    }

    @ViewBuilder
    private func sourceCue(_ run: MatchedRunSession) -> some View {
        if run.isMatched {
            let isManual = run.treadmillSession?.manualEntry != nil
            HStack(spacing: 2) {
                Image(systemName: "applewatch")
                Image(systemName: isManual ? "pencil.line" : "figure.run")
            }
            .font(.caption)
            .imageScale(.small)
            .foregroundStyle(.secondary)
            .accessibilityLabel(isManual ? "Watch + Manual" : "Watch + Treadmill")
        } else if run.healthKitWorkout != nil {
            Image(systemName: "applewatch")
                .font(.caption)
                .imageScale(.small)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Watch")
        } else if run.treadmillSession?.manualEntry != nil {
            Image(systemName: "pencil.line")
                .font(.caption)
                .imageScale(.small)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Manual")
        } else if run.treadmillSession != nil {
            Image(systemName: "figure.run")
                .font(.caption)
                .imageScale(.small)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Treadmill")
        }
    }

    @ViewBuilder
    private func metricsStrip(
        run: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?,
        paceSpeed: Double?,
        hasDistance: Bool
    ) -> some View {
        let durationText = hasDistance ? RunLabFormatting.formatDuration(seconds: run.activeDurationSeconds) : nil
        let paceText = paceSpeed.map { RunLabFormatting.formatPace(metersPerSecond: $0, units: appStore.preferences.units) }
        let hrBPM = analysis?.averageHeartRateBPM.map { Int($0.rounded()) }

        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                if let durationText {
                    Text(durationText)
                        .accessibilityLabel("Duration \(Duration.seconds(run.activeDurationSeconds).formatted(.units()))")
                }
                if let paceText {
                    Text(paceText)
                }
                if let hrBPM {
                    hrReadout(hrBPM)
                }
            }
            .font(.subheadline.weight(.medium))
            .fontDesign(.rounded)
            .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 6) {
                if let durationText {
                    Text(durationText)
                        .accessibilityLabel("Duration \(Duration.seconds(run.activeDurationSeconds).formatted(.units()))")
                }
                if let paceText {
                    if durationText != nil {
                        dotSeparator
                    }
                    Text(paceText)
                }
                if let hrBPM {
                    if durationText != nil || paceText != nil {
                        dotSeparator
                    }
                    hrReadout(hrBPM)
                }
            }
            .font(.subheadline.weight(.medium))
            .fontDesign(.rounded)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
    }

    private var dotSeparator: some View {
        Text("·")
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private func hrReadout(_ bpm: Int) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "heart.fill")
                .imageScale(.small)
            Text("\(bpm) bpm")
        }
        .foregroundStyle(RunLabTheme.heartRate)
        .accessibilityLabel("Average heart rate \(bpm) beats per minute")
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
