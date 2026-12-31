import RunLabCore
import SwiftUI

struct WorkoutsTabView: View {
    @Bindable var appStore: RunLabAppStore
    @Binding var selectedSessionID: UUID?
    var resetToken: UUID = UUID()
    let onOpenCapture: () -> Void
    let onOpenSettings: () -> Void

    private enum Filter: Hashable {
        case all
        case activity(WorkoutActivity)
        case matched
        case watch
        case review

        var title: String {
            switch self {
            case .all: "All"
            case .activity(let activity): activity.name
            case .matched: "Matched"
            case .watch: "Watch"
            case .review: "Review"
            }
        }

        var symbolName: String? {
            switch self {
            case .activity(let activity): activity.symbol
            case .all, .matched, .watch, .review: nil
            }
        }

        func includes(_ session: MatchedRunSession) -> Bool {
            switch self {
            case .all: true
            case .activity(let activity): session.activity == activity
            case .matched: session.isMatched
            case .watch: session.healthKitWorkout != nil && session.treadmillSession == nil
            case .review: session.healthKitWorkout?.indoorClassification == .ambiguousNeedsReview
            }
        }

        var isActivityFilter: Bool {
            if case .activity = self { return true }
            return false
        }
    }

    private struct MatchTarget: Identifiable {
        let id: UUID
    }

    @State private var path: [UUID] = []
    @State private var calendar = false
    @State private var filter: Filter = .all
    @State private var adding = false
    @State private var matchTarget: MatchTarget?
    @State private var deletion: MatchedRunSession?
    @State private var outdoorConfirmSession: MatchedRunSession?
    @State private var failure: String?
    @State private var pending = Set<UUID>()

    @Environment(\.calendar) private var deviceCalendar
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let sessions = appStore.activeSessions
        let distinctActivities = Array(Set(sessions.map(\.activity)))
            .sorted { WorkoutDisplaySummary.activitySortOrder($0) < WorkoutDisplaySummary.activitySortOrder($1) }
        let hasMultipleActivities = distinctActivities.count >= 2
        let matchedCount = sessions.filter(Filter.matched.includes).count
        let watchCount = sessions.filter(Filter.watch.includes).count
        let ambiguousCount = sessions.filter(Filter.review.includes).count

        let activityFilters: [Filter] = hasMultipleActivities ? distinctActivities.map(Filter.activity) : []
        let sourceFilters: [Filter] = {
            var items: [Filter] = []
            if matchedCount > 0 && matchedCount < sessions.count { items.append(.matched) }
            if watchCount > 0 && watchCount < sessions.count { items.append(.watch) }
            if ambiguousCount > 0 && ambiguousCount < sessions.count { items.append(.review) }
            return items
        }()
        let nonAllFilters = activityFilters + sourceFilters
        let shouldShowFilters = sessions.count >= 2 && (nonAllFilters.count >= 2 || (ambiguousCount > 0 && ambiguousCount < sessions.count))
        let visibleFilters: [Filter] = shouldShowFilters ? ([.all] + nonAllFilters) : []
        let activeFilter: Filter = visibleFilters.contains(filter) ? filter : .all

        let isCalendarMode = calendar && sessions.count >= 2
        let visible = sessions.filter(activeFilter.includes)
        let monthGroups = isCalendarMode ? [] : groupedByMonth(visible)
        let highlightFilter: ((MatchedRunSession) -> Bool)? = activeFilter == .all
            ? nil
            : { session in activeFilter.includes(session) }
        let activeFilterLabel: String? = activeFilter == .all ? nil : activeFilter.title

        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                if sessions.count >= 2 {
                    topControls(
                        activityFilters: activityFilters,
                        sourceFilters: sourceFilters,
                        visibleFilters: visibleFilters,
                        ambiguousCount: ambiguousCount,
                        activeFilter: activeFilter
                    )
                }

                if isCalendarMode {
                    calendarContent(
                        sessions: sessions,
                        highlightFilter: highlightFilter,
                        filterLabel: activeFilterLabel
                    )
                } else {
                    listContent(
                        sessions: sessions,
                        visible: visible,
                        monthGroups: monthGroups,
                        activeFilter: activeFilter
                    )
                }
            }
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
            .monospacedDigit()
            .navigationTitle("Workouts")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: UUID.self) { id in
                WorkoutDetailView(appStore: appStore, sessionID: id, onOpenSettings: onOpenSettings)
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Log Workout", systemImage: "plus") { adding = true }
                    Button("Settings", systemImage: "gearshape", action: onOpenSettings)
                }
            }
            .sheet(isPresented: $adding) {
                ManualConsoleEntrySheet(appStore: appStore, existingSessionID: nil)
            }
            .sheet(item: $matchTarget) { target in
                SessionMatchSheet(appStore: appStore, sessionID: target.id)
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
            .onChange(of: sessions.count) { _, newCount in
                if newCount < 2 && calendar { calendar = false }
            }
            .onChange(of: visibleFilters) { _, newFilters in
                if !newFilters.contains(filter) { filter = .all }
            }
            .alert("Mark as Outdoor?", isPresented: .init(
                get: { outdoorConfirmSession != nil }, set: { if !$0 { outdoorConfirmSession = nil } }
            ), presenting: outdoorConfirmSession) { session in
                Button("Mark as Outdoor") {
                    classify(session.id, indoor: false)
                }
                Button("Cancel", role: .cancel) {}
            } message: { session in
                Text("Keeps this workout in history and excludes it from indoor statistics. Apple Health is unchanged.")
            }
            .alert(deletion.map { "Delete \(WorkoutDisplaySummary.singularNoun(for: $0.activity).capitalized)?" } ?? "Delete Workout?", isPresented: .init(
                get: { deletion != nil }, set: { if !$0 { deletion = nil } }
            ), presenting: deletion) { session in
                Button("Delete", role: .destructive) {
                    update(session.id) { try await appStore.deleteSession(id: session.id) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { session in
                Text("Removes \(session.displayTitle) locally. Apple Health is unchanged.")
            }
            .alert("Error", isPresented: .init(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {} message: { Text(failure ?? "") }
        }
    }

    private func topControls(
        activityFilters: [Filter],
        sourceFilters: [Filter],
        visibleFilters: [Filter],
        ambiguousCount: Int,
        activeFilter: Filter
    ) -> some View {
        VStack(spacing: RunLabSpacing.sm) {
            Picker("View", selection: $calendar) {
                Text("List").tag(false)
                Text("Calendar").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, RunLabSpacing.lg)

            if !visibleFilters.isEmpty {
                filters(
                    activityFilters: activityFilters,
                    sourceFilters: sourceFilters,
                    ambiguousCount: ambiguousCount,
                    activeFilter: activeFilter
                )
            }
        }
        .padding(.top, RunLabSpacing.xs)
        .padding(.bottom, RunLabSpacing.sm)
    }

    private func listContent(
        sessions: [MatchedRunSession],
        visible: [MatchedRunSession],
        monthGroups: [(month: Date, sessions: [MatchedRunSession])],
        activeFilter: Filter
    ) -> some View {
        List {
            if sessions.isEmpty {
                RunLabEmptyStateView(
                    title: "No Workouts",
                    systemImage: "figure.mixed.cardio",
                    description: "Record a workout on Apple Watch, connect a treadmill, or log a run or walk manually.",
                    onConnectTreadmill: onOpenCapture,
                    onLogManualRun: { adding = true }
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else if visible.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("No Matching Workouts", systemImage: "line.3.horizontal.decrease.circle")
                    } actions: {
                        if activeFilter != .all {
                            Button("Show All Workouts") {
                                filter = .all
                            }
                            .buttonStyle(RunLabSecondaryButtonStyle())
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            } else {
                ForEach(monthGroups, id: \.month) { group in
                    Section {
                        ForEach(group.sessions) { session in
                            row(session)
                        }
                    } header: {
                        monthHeader(month: group.month, sessions: group.sessions)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .contentMargins(.top, RunLabSpacing.xs, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .refreshable {
            await appStore.syncHealthKit(forceFullRefresh: false)
        }
    }

    private func calendarContent(
        sessions: [MatchedRunSession],
        highlightFilter: ((MatchedRunSession) -> Bool)?,
        filterLabel: String?
    ) -> some View {
        ScrollView {
            RunCalendarView(
                sessions: sessions,
                units: appStore.preferences.units,
                highlightFilter: highlightFilter,
                filterLabel: filterLabel,
                onOpenSession: { id in
                    path.append(id)
                }
            ) { session, isMatching in
                calendarRow(
                    session,
                    isMatching: isMatching,
                    nonMatchingFilterLabel: filterLabel
                )
            }
            .padding(.horizontal, RunLabSpacing.lg)
            .padding(.top, RunLabSpacing.xs)
            .padding(.bottom, RunLabSpacing.xxl)
        }
        .scrollContentBackground(.hidden)
        .refreshable {
            await appStore.syncHealthKit(forceFullRefresh: false)
        }
    }

    private func consumeDeepLink() {
        guard let id = selectedSessionID else { return }
        path = [id]
        selectedSessionID = nil
    }

    private func groupedByMonth(_ sessions: [MatchedRunSession]) -> [(month: Date, sessions: [MatchedRunSession])] {
        let grouped = Dictionary(grouping: sessions) { session -> Date in
            let components = deviceCalendar.dateComponents([.year, .month], from: session.startDate)
            return deviceCalendar.date(from: components) ?? deviceCalendar.startOfDay(for: session.startDate)
        }
        return grouped.keys.sorted(by: >).map { month in
            let items = (grouped[month] ?? []).sorted { $0.startDate > $1.startDate }
            return (month: month, sessions: items)
        }
    }

    @ViewBuilder
    private func monthHeader(month: Date, sessions: [MatchedRunSession]) -> some View {
        let summaryText = WorkoutDisplaySummary.summary(for: sessions, units: appStore.preferences.units)

        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                Text(month, format: .dateTime.month(.wide).year())
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                Text(summaryText)
                    .font(.caption.weight(.medium))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .textCase(nil)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                Text(month, format: .dateTime.month(.wide).year())
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                Spacer(minLength: RunLabSpacing.xs)
                Text(summaryText)
                    .font(.caption.weight(.medium))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .textCase(nil)
        }
    }

    private func filters(
        activityFilters: [Filter],
        sourceFilters: [Filter],
        ambiguousCount: Int,
        activeFilter: Filter
    ) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: RunLabSpacing.sm) {
                filterChip(.all, activeFilter: activeFilter, ambiguousCount: ambiguousCount)

                ForEach(activityFilters, id: \.self) { option in
                    filterChip(option, activeFilter: activeFilter, ambiguousCount: ambiguousCount)
                }

                if !activityFilters.isEmpty && !sourceFilters.isEmpty {
                    Rectangle()
                        .fill(RunLabTheme.hairlineBorder)
                        .frame(width: 1, height: 22)
                        .accessibilityHidden(true)
                }

                ForEach(sourceFilters, id: \.self) { option in
                    filterChip(option, activeFilter: activeFilter, ambiguousCount: ambiguousCount)
                }
            }
            .padding(.horizontal, RunLabSpacing.lg)
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func filterChip(_ option: Filter, activeFilter: Filter, ambiguousCount: Int) -> some View {
        let isSelected = activeFilter == option
        return Button { filter = option } label: {
            HStack(spacing: 5) {
                if let symbolName = option.symbolName {
                    Image(systemName: symbolName)
                        .font(.caption.weight(.semibold))
                        .imageScale(.small)
                        .accessibilityHidden(true)
                }
                Text(option.title)
                if option == .review {
                    Text("\(ambiguousCount)")
                        .font(.caption2.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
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
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityLabel(option == .review ? "Review, \(ambiguousCount) needing review" : option.title)
    }

    private func row(_ session: MatchedRunSession) -> some View {
        let canMatch = !session.isMatched && appStore.hasMatchCandidates(for: session.id)
        let isPending = pending.contains(session.id)

        return rowContent(
            session,
            isInList: true,
            isMatching: true,
            nonMatchingFilterLabel: nil
        )
        .opacity(isPending ? 0.6 : 1.0)
        .disabled(isPending)
        .listRowBackground(RunLabTheme.surfacePrimary)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive) { deletion = session }
            if canMatch {
                Button("Match", systemImage: "link") {
                    matchTarget = MatchTarget(id: session.id)
                }
                .tint(RunLabTheme.speed)
            }
        }
    }

    private func calendarRow(_ session: MatchedRunSession, isMatching: Bool, nonMatchingFilterLabel: String?) -> some View {
        let canMatch = !session.isMatched && appStore.hasMatchCandidates(for: session.id)
        let isPending = pending.contains(session.id)

        return rowContent(
            session,
            isInList: false,
            isMatching: isMatching,
            nonMatchingFilterLabel: nonMatchingFilterLabel
        )
        .padding(.horizontal, RunLabSpacing.lg)
        .padding(.vertical, RunLabSpacing.md)
        .contentShape(Rectangle())
        .opacity(isPending ? 0.6 : (isMatching ? 1.0 : 0.50))
        .disabled(isPending)
        .contextMenu {
            if canMatch {
                Button("Match", systemImage: "link") {
                    matchTarget = MatchTarget(id: session.id)
                }
            }
            Button("Delete", systemImage: "trash", role: .destructive) {
                deletion = session
            }
        }
    }

    private func rowContent(
        _ session: MatchedRunSession,
        isInList: Bool,
        isMatching: Bool,
        nonMatchingFilterLabel: String?
    ) -> some View {
        let analysis = appStore.analysisBySessionID[session.id]
        let showsDistanceAsHero = showsDistancePrimary(for: session)
        let heroText = heroValueText(for: session, showsDistance: showsDistanceAsHero)
        let showsActivitySubtitle = session.hasDistinctDisplayTitle

        let linkContent = HStack(alignment: .center, spacing: RunLabSpacing.sm) {
            HStack(alignment: .top, spacing: RunLabSpacing.md) {
                if !typeSize.isAccessibilitySize {
                    activityBadge(for: session)
                        .padding(.top, 2)
                }

                VStack(alignment: .leading, spacing: 5) {
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                                Image(systemName: session.activitySymbol)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                                Text(session.displayTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            HStack(spacing: 4) {
                                sourceCue(session)
                                Text(session.startDate, format: .dateTime.month(.abbreviated).day())
                                    .font(.caption.weight(.medium))
                                    .fontDesign(.rounded)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                            Text(session.displayTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: RunLabSpacing.xs)
                            HStack(spacing: 4) {
                                sourceCue(session)
                                Text(session.startDate, format: .dateTime.month(.abbreviated).day())
                                    .font(.caption.weight(.medium))
                                    .fontDesign(.rounded)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .layoutPriority(1)
                        }
                    }

                    if showsActivitySubtitle {
                        Text(session.activityTitle)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Text(heroText)
                        .font(.title2.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.primary)

                    metricsStrip(
                        session: session,
                        analysis: analysis,
                        distanceIsHero: showsDistanceAsHero
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !isInList {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, isInList ? 4 : 0)

        let accessibilityLabelText = rowAccessibilityLabel(
            session: session,
            analysis: analysis,
            distanceIsHero: showsDistanceAsHero,
            nonMatchingFilterLabel: isMatching ? nil : nonMatchingFilterLabel
        )

        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            if isInList {
                NavigationLink(value: session.id) {
                    linkContent
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabelText)
                .accessibilityHint("Opens \(WorkoutDisplaySummary.singularNoun(for: session.activity)) details.")
            } else {
                NavigationLink(value: session.id) {
                    linkContent
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabelText)
                .accessibilityHint("Opens \(WorkoutDisplaySummary.singularNoun(for: session.activity)) details.")
            }

            if session.healthKitWorkout?.indoorClassification == .ambiguousNeedsReview {
                reviewPrompt(for: session)
            }
        }
    }

    private func activityBadge(for session: MatchedRunSession) -> some View {
        Image(systemName: session.activitySymbol)
            .font(.callout.weight(.semibold))
            .foregroundStyle(.primary.opacity(0.88))
            .frame(width: 34, height: 34)
            .background(RunLabTheme.surfaceInset, in: Circle())
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func reviewPrompt(for session: MatchedRunSession) -> some View {
        let prompt = "Indoor \(WorkoutDisplaySummary.singularNoun(for: session.activity))?"
        let buttons = HStack(spacing: RunLabSpacing.sm) {
            Button { classify(session.id, indoor: true) } label: {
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

            Button { outdoorConfirmSession = session } label: {
                Text("Outdoor")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RunLabTheme.tint)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(RunLabTheme.tint.opacity(0.14), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
        }

        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                Text(prompt)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                buttons
            }
        } else {
            HStack(spacing: RunLabSpacing.sm) {
                Text(prompt)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: RunLabSpacing.xs)
                buttons
            }
        }
    }

    private func showsDistancePrimary(for session: MatchedRunSession) -> Bool {
        session.displayDistance != nil
    }

    private func heroValueText(for session: MatchedRunSession, showsDistance: Bool) -> String {
        guard showsDistance, let distance = session.displayDistance else {
            return RunLabFormatting.formatWorkoutTime(session.activeDurationSeconds)
        }
        return WorkoutTelemetryFormatting.formatDistance(meters: distance.value, activity: session.activity, units: appStore.preferences.units)
    }

    private func sourceDescription(_ session: MatchedRunSession) -> String? {
        if session.isMatched {
            return session.treadmillSession?.manualEntry != nil ? "Watch + Manual" : "Watch + Treadmill"
        }
        if session.healthKitWorkout != nil {
            return "Watch"
        }
        if session.treadmillSession?.manualEntry != nil {
            return "Manual"
        }
        if session.treadmillSession != nil {
            return "Treadmill"
        }
        return nil
    }

    @ViewBuilder
    private func sourceCue(_ session: MatchedRunSession) -> some View {
        if session.isMatched {
            let isManual = session.treadmillSession?.manualEntry != nil
            HStack(spacing: 2) {
                Image(systemName: "applewatch")
                Image(systemName: isManual ? "pencil.line" : "dot.radiowaves.left.and.right")
            }
            .font(.caption)
            .imageScale(.small)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        } else if session.healthKitWorkout != nil {
            Image(systemName: "applewatch")
                .font(.caption)
                .imageScale(.small)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        } else if session.treadmillSession?.manualEntry != nil {
            Image(systemName: "pencil.line")
                .font(.caption)
                .imageScale(.small)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        } else if session.treadmillSession != nil {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.caption)
                .imageScale(.small)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private struct MetricItem: Identifiable {
        let id: String
        let text: String
        let accessibilityText: String
        let isHeartRate: Bool
    }

    private func metricItems(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?,
        distanceIsHero: Bool
    ) -> [MetricItem] {
        var items: [MetricItem] = []

        if distanceIsHero {
            let durationText = RunLabFormatting.formatWorkoutTime(session.activeDurationSeconds)
            items.append(MetricItem(
                id: "duration",
                text: durationText,
                accessibilityText: "Duration \(Duration.seconds(session.activeDurationSeconds).formatted(.units()))",
                isHeartRate: false
            ))
        }

        let averageSpeed: Double? = {
            if let s = analysis?.averageSpeedMetersPerSecond, s > 0, s.isFinite {
                return s
            }
            if let d = session.displayDistance?.value, d > 0, session.activeDurationSeconds > 0 {
                return d / session.activeDurationSeconds
            }
            return nil
        }()

        if session.activity == .hiking, let ascent = session.healthKitWorkout?.elevationAscendedMeters,
           ascent >= 1, ascent.isFinite {
            let elevation = "+\(RunLabFormatting.formatElevation(meters: ascent, units: appStore.preferences.units))"
            items.append(MetricItem(id: "elev", text: elevation, accessibilityText: "Elevation gain \(elevation)", isHeartRate: false))
        } else if session.activity.usesDistance, let speed = averageSpeed {
            let value = WorkoutTelemetryFormatting.formatSpeedOrPace(
                metersPerSecond: speed, activity: session.activity, units: appStore.preferences.units
            )
            if value != "—" {
                let label = WorkoutTelemetryFormatting.speedDisplayMode(for: session.activity) == .speed ? "speed" : "pace"
                items.append(MetricItem(id: label, text: value, accessibilityText: "Average \(label) \(value)", isHeartRate: false))
            }
        }

        if let bpmDouble = analysis?.averageHeartRateBPM, bpmDouble.isFinite, bpmDouble > 0 {
            let bpm = Int(bpmDouble.rounded())
            items.append(MetricItem(
                id: "hr",
                text: "\(bpm) bpm",
                accessibilityText: "Average heart rate \(bpm) beats per minute",
                isHeartRate: true
            ))
        }

        let showsCalories = !distanceIsHero || items.count <= 1
        if showsCalories, let kcalDouble = session.healthKitWorkout?.activeKilocalories, kcalDouble.isFinite, kcalDouble >= 1 {
            let kcal = Int(kcalDouble.rounded())
            items.append(MetricItem(
                id: "kcal",
                text: "\(kcal) kcal",
                accessibilityText: "\(kcal) active kilocalories",
                isHeartRate: false
            ))
        }

        return items
    }

    @ViewBuilder
    private func metricsStrip(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?,
        distanceIsHero: Bool
    ) -> some View {
        let items = metricItems(session: session, analysis: analysis, distanceIsHero: distanceIsHero)

        if !items.isEmpty {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(items) { item in
                        metricItemView(item)
                    }
                }
                .font(.subheadline.weight(.medium))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            dotSeparator
                        }
                        metricItemView(item)
                    }
                }
                .font(.subheadline.weight(.medium))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
        }
    }

    @ViewBuilder
    private func metricItemView(_ item: MetricItem) -> some View {
        if item.isHeartRate {
            HStack(spacing: 3) {
                Image(systemName: "heart.fill")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text(item.text)
            }
            .foregroundStyle(RunLabTheme.heartRate)
        } else {
            Text(item.text)
        }
    }

    private func rowAccessibilityLabel(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?,
        distanceIsHero: Bool,
        nonMatchingFilterLabel: String? = nil
    ) -> String {
        var parts: [String] = [session.displayTitle]
        if session.hasDistinctDisplayTitle {
            parts.append(session.activityTitle)
        }
        parts.append(session.startDate.formatted(date: .abbreviated, time: .omitted))
        if let source = sourceDescription(session) {
            parts.append(source)
        }
        if distanceIsHero, let distance = session.displayDistance {
            parts.append(WorkoutTelemetryFormatting.formatDistance(meters: distance.value, activity: session.activity, units: appStore.preferences.units))
        } else {
            parts.append("Duration \(Duration.seconds(session.activeDurationSeconds).formatted(.units()))")
        }
        for item in metricItems(session: session, analysis: analysis, distanceIsHero: distanceIsHero) {
            parts.append(item.accessibilityText)
        }
        if session.healthKitWorkout?.indoorClassification == .ambiguousNeedsReview {
            parts.append("Needs review")
        }
        if let nonMatchingFilterLabel {
            parts.append("Does not match \(nonMatchingFilterLabel)")
        }
        return parts.joined(separator: ", ")
    }

    private var dotSeparator: some View {
        Text("·")
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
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
