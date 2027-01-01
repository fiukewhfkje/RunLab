import RunLabCore
import SwiftUI

struct WorkoutsTabView: View {
    @Bindable var appStore: RunLabAppStore
    var resetToken: UUID = UUID()
    let onOpenSettings: () -> Void
    var onOpenHealth: (() -> Void)? = nil

    private enum Filter: Hashable {
        case all
        case activity(WorkoutActivity)
        case review

        var title: String {
            switch self {
            case .all: "All"
            case .activity(let activity): activity.name
            case .review: "Review"
            }
        }

        var symbolName: String? {
            switch self {
            case .activity(let activity): activity.symbol
            case .all, .review: nil
            }
        }

        func includes(_ session: MatchedRunSession) -> Bool {
            switch self {
            case .all: true
            case .activity(let activity): session.activity == activity
            case .review: session.healthKitWorkout?.indoorClassification == .ambiguousNeedsReview
            }
        }
    }

    @State private var path: [UUID] = []
    @State private var calendar = false
    @State private var filter: Filter = .all
    @State private var adding = false
    @State private var deletion: MatchedRunSession?
    @State private var outdoorConfirmSession: MatchedRunSession?
    @State private var failure: String?
    @State private var pending = Set<UUID>()

    @Environment(\.calendar) private var deviceCalendar
    @Environment(\.dynamicTypeSize) private var typeSize
    #if PERSONAL
    @AppStorage("personalMode") private var personalMode = true
    @ObservedObject private var recorder = Recorder.shared
    #endif

    var body: some View {
        let sessions = appStore.activeSessions
        let distinctActivities = Array(Set(sessions.map(\.activity)))
            .sorted { WorkoutDisplaySummary.activitySortOrder($0) < WorkoutDisplaySummary.activitySortOrder($1) }
        let hasMultipleActivities = distinctActivities.count >= 2
        let ambiguousCount = sessions.filter(Filter.review.includes).count

        let activityFilters: [Filter] = hasMultipleActivities ? distinctActivities.map(Filter.activity) : []
        let reviewFilters: [Filter] = (ambiguousCount > 0 && ambiguousCount < sessions.count) ? [.review] : []
        let nonAllFilters = activityFilters + reviewFilters
        let shouldShowFilters = sessions.count >= 2 && !nonAllFilters.isEmpty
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
                        reviewFilters: reviewFilters,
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
                WorkoutDetailView(appStore: appStore, sessionID: id)
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Log Workout", systemImage: "plus") { adding = true }
                    Button("Settings", systemImage: "gearshape", action: onOpenSettings)
                }
            }
            .sheet(isPresented: $adding) {
                ManualConsoleEntrySheet(appStore: appStore, existingSessionID: nil, onOpenHealth: onOpenHealth)
            }
            .onChange(of: resetToken) { _, _ in
                path = []
                filter = .all
                calendar = false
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
            } message: { _ in
                Text("This workout will stay in your history.")
            }
            .alert(deletion.map { "Delete \(WorkoutDisplaySummary.singularNoun(for: $0.activity).capitalized)?" } ?? "Delete Workout?", isPresented: .init(
                get: { deletion != nil }, set: { if !$0 { deletion = nil } }
            ), presenting: deletion) { session in
                if session.isExportedManualOnly {
                    Button("Delete from RunLab & Health", role: .destructive) {
                        update(session.id) { try await appStore.deleteSession(id: session.id, alsoDeleteFromHealth: true) }
                    }
                    Button("Delete from RunLab Only", role: .destructive) {
                        update(session.id) { try await appStore.deleteSession(id: session.id) }
                    }
                } else {
                    Button("Delete", role: .destructive) {
                        update(session.id) { try await appStore.deleteSession(id: session.id) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { session in
                if session.healthKitWorkout != nil { Text("The original stays in Apple Health.") }
            }
            .alert("Error", isPresented: .init(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {} message: { Text(failure ?? "") }
        }
    }

    private func topControls(
        activityFilters: [Filter],
        reviewFilters: [Filter],
        visibleFilters: [Filter],
        ambiguousCount: Int,
        activeFilter: Filter
    ) -> some View {
        VStack(spacing: 14) {
            Picker("View", selection: $calendar) {
                Text("List").tag(false)
                Text("Calendar").tag(true)
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
            .accessibilityLabel("Workouts view mode")
            .padding(.horizontal, RunLabSpacing.lg)

            if !visibleFilters.isEmpty {
                filters(
                    activityFilters: activityFilters,
                    reviewFilters: reviewFilters,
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
                    description: "Record a workout on Apple Watch or log a run or walk manually.",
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
                    .foregroundStyle(Color.primary)
                    .accessibilityAddTraits(.isHeader)
                Text(summaryText)
                    .font(.caption.weight(.medium))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondary)
            }
            .textCase(nil)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                Text(month, format: .dateTime.month(.wide).year())
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(Color.primary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: RunLabSpacing.xs)
                Text(summaryText)
                    .font(.caption.weight(.medium))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondary)
            }
            .textCase(nil)
        }
    }

    private func filters(
        activityFilters: [Filter],
        reviewFilters: [Filter],
        ambiguousCount: Int,
        activeFilter: Filter
    ) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                filterChip(.all, activeFilter: activeFilter, ambiguousCount: ambiguousCount)

                ForEach(activityFilters, id: \.self) { option in
                    filterChip(option, activeFilter: activeFilter, ambiguousCount: ambiguousCount)
                }

                if !activityFilters.isEmpty && !reviewFilters.isEmpty {
                    Rectangle()
                        .fill(RunLabTheme.hairlineBorder)
                        .frame(width: 1, height: 22)
                        .accessibilityHidden(true)
                }

                ForEach(reviewFilters, id: \.self) { option in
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
            HStack(spacing: 6) {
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
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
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
        .accessibilityHint("Filters workouts.")
    }

    private func row(_ session: MatchedRunSession) -> some View {
        let isPending = pending.contains(session.id)

        return rowContent(
            session,
            isInList: true,
            isMatching: true,
            nonMatchingFilterLabel: nil
        )
        .opacity(isPending ? 0.6 : 1.0)
        .disabled(isPending)
        .accessibilityValue(isPending ? "Updating…" : "")
        .listRowBackground(RunLabTheme.surfacePrimary)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive) { deletion = session }
        }
    }

    private func calendarRow(_ session: MatchedRunSession, isMatching: Bool, nonMatchingFilterLabel: String?) -> some View {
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
        .opacity(isPending ? 0.6 : 1.0)
        .disabled(isPending)
        .accessibilityValue(isPending ? "Updating…" : "")
        .contextMenu {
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
        #if PERSONAL
        let traceCoverage = traceCoverage(for: session)
        #endif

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
                                #if PERSONAL
                                if let traceCoverage {
                                    SavedTraceIcon(coverage: traceCoverage)
                                }
                                #endif
                            }
                            Text(session.startDate, format: .dateTime.month(.abbreviated).day())
                                .font(.caption.weight(.medium))
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                            Text(session.displayTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            #if PERSONAL
                            if let traceCoverage {
                                SavedTraceIcon(coverage: traceCoverage)
                            }
                            #endif
                            Spacer(minLength: RunLabSpacing.xs)
                            Text(session.startDate, format: .dateTime.month(.abbreviated).day())
                                .font(.caption.weight(.medium))
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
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
            .accessibilityLabel("Mark as Indoor")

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
            .accessibilityLabel("Mark as Outdoor")
        }

        ViewThatFits(in: .horizontal) {
            HStack(spacing: RunLabSpacing.sm) {
                Text(prompt)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: RunLabSpacing.xs)
                buttons
                    .fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                Text(prompt)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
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

        if let heartRate = WorkoutAnalyzer.displayHeartRate(session: session, analysis: analysis) {
            let bpm = Int(heartRate.averageBPM.rounded())
            let treadmill = heartRate.source == .treadmill
            items.append(MetricItem(
                id: "hr",
                text: treadmill && session.healthKitWorkout != nil ? "\(bpm) bpm (treadmill)" : "\(bpm) bpm",
                accessibilityText: treadmill
                    ? "Average treadmill heart rate \(bpm) beats per minute"
                    : "Average heart rate \(bpm) beats per minute",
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
        parts.append(session.recordingSourceLabel)
        #if PERSONAL
        if let traceCoverage = traceCoverage(for: session) {
            parts.append(traceCoverage.accessibilityText)
        }
        #endif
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

    #if PERSONAL
    private func traceCoverage(for session: MatchedRunSession) -> TraceCoverage? {
        TraceCoverage.best(for: session, enabled: personalMode, traces: recorder.saved)
    }
    #endif
}

extension MatchedRunSession {
    var isExportedManualOnly: Bool {
        isManualOnly && exportedWorkoutID != nil
    }

    var recordingSourceLabel: String {
        if isMatched {
            return treadmillSession?.manualEntry != nil ? "Watch + Manual" : "Watch + Treadmill"
        }
        if healthKitWorkout != nil { return "Watch" }
        return treadmillSession?.manualEntry != nil ? "Manual" : "Treadmill"
    }
}
