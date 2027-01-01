import RunLabCore
import SwiftUI

enum WorkoutDisplaySummary {
    static func activitySortOrder(_ activity: WorkoutActivity) -> (Int, String) {
        switch activity {
        case .running: (0, "")
        case .walking: (1, "")
        case .cycling: (2, "")
        case .swimming: (3, "")
        case .hiking: (4, "")
        case .other(let label): (5, label.lowercased())
        }
    }

    static func countLabel(for sessions: [MatchedRunSession]) -> String {
        let count = sessions.count
        guard count > 0 else { return "0 workouts" }
        guard let first = sessions.first?.activity,
              sessions.allSatisfy({ $0.activity == first }) else {
            return count == 1 ? "1 workout" : "\(count) workouts"
        }
        return countLabel(count: count, activity: first)
    }

    static func singularNoun(for activity: WorkoutActivity) -> String {
        switch activity {
        case .running: "run"
        case .walking: "walk"
        case .cycling: "ride"
        case .swimming: "swim"
        case .hiking: "hike"
        case .other: "workout"
        }
    }

    static func countLabel(count: Int, activity: WorkoutActivity) -> String {
        let noun = singularNoun(for: activity)
        return count == 1 ? "1 \(noun)" : "\(count) \(noun)s"
    }

    static func summary(for sessions: [MatchedRunSession], units: UnitPreference) -> String {
        guard !sessions.isEmpty else { return "0 workouts" }
        let count = countLabel(for: sessions)
        let totalDuration = sessions.reduce(0.0) { $0 + max(0, $1.activeDurationSeconds) }

        guard let first = sessions.first?.activity,
              sessions.allSatisfy({ $0.activity == first }) else {
            guard totalDuration >= 30 else { return count }
            return "\(count) · \(formatCompactDuration(seconds: totalDuration))"
        }

        let distances = sessions.compactMap { $0.displayDistance?.value }
        if !distances.isEmpty {
            let total = WorkoutTelemetryFormatting.formatDistance(meters: distances.reduce(0, +), activity: first, units: units)
            return "\(count) · \(total)"
        }
        guard totalDuration >= 30 else { return count }
        return "\(count) · \(formatCompactDuration(seconds: totalDuration))"
    }

    static func formatCompactDuration(seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0m" }
        let totalMinutes = Int((seconds / 60).rounded())
        if totalMinutes < 1 {
            return "\(Int(seconds.rounded()))s"
        }
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        if hours > 0 {
            return mins > 0 ? "\(hours)h \(mins)m" : "\(hours)h"
        }
        return "\(mins)m"
    }
}

private enum RunCalendarLayout {
    static let rowHeight: CGFloat = 46
    static let rowSpacing: CGFloat = 3
    static let maxWeekRows: Int = 6
    static let gridHeight: CGFloat = CGFloat(maxWeekRows) * rowHeight + CGFloat(maxWeekRows - 1) * rowSpacing + 2
    static let maxMonthSpan: Int = 240
}

private struct CalendarDayButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.90 : 1.0)
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct RunCalendarView<Row: View>: View {
    let sessions: [MatchedRunSession]
    let units: UnitPreference
    var highlightFilter: ((MatchedRunSession) -> Bool)? = nil
    var filterLabel: String? = nil
    var emptyMessage: String = "No workouts this month"
    let onOpenSession: (UUID) -> Void
    @ViewBuilder let row: (MatchedRunSession, Bool) -> Row

    private struct DayPickerTarget: Identifiable {
        let date: Date
        let sessions: [MatchedRunSession]
        var id: Date { date }
    }

    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    #if PERSONAL
    @AppStorage("personalMode") private var personalMode = true
    @ObservedObject private var recorder = Recorder.shared
    #endif
    @State private var selectedMonthIndex: Int
    @State private var dayPicker: DayPickerTarget?
    @State private var pendingOpenSessionID: UUID?

    init(
        sessions: [MatchedRunSession],
        units: UnitPreference,
        highlightFilter: ((MatchedRunSession) -> Bool)? = nil,
        filterLabel: String? = nil,
        emptyMessage: String = "No workouts this month",
        onOpenSession: @escaping (UUID) -> Void,
        @ViewBuilder row: @escaping (MatchedRunSession, Bool) -> Row
    ) {
        self.sessions = sessions
        self.units = units
        self.highlightFilter = highlightFilter
        self.filterLabel = filterLabel
        self.emptyMessage = emptyMessage
        self.onOpenSession = onOpenSession
        self.row = row

        let currentCalendar = Calendar.current
        let months = Self.buildMonths(sessions: sessions, calendar: currentCalendar)
        let anchor = sessions.map(\.startDate).max() ?? .now
        let anchorMonth = Self.startOfMonth(for: anchor, calendar: currentCalendar)
        let initialIndex = months.firstIndex(where: { currentCalendar.isDate($0, equalTo: anchorMonth, toGranularity: .month) }) ?? max(0, months.count - 1)
        _selectedMonthIndex = State(initialValue: initialIndex)
    }

    var body: some View {
        let months = Self.buildMonths(sessions: sessions, calendar: calendar)
        let safeIndex = months.indices.contains(selectedMonthIndex) ? selectedMonthIndex : max(0, months.count - 1)
        let activeMonth = months[safeIndex]

        let sessionsByMonth: [Date: [Date: [MatchedRunSession]]] = Dictionary(grouping: sessions) { session in
            Self.startOfMonth(for: session.startDate, calendar: calendar)
        }.mapValues { monthItems in
            Dictionary(grouping: monthItems) { calendar.startOfDay(for: $0.startDate) }
                .mapValues { sortSessions($0) }
        }

        let activeDates = sessionsByMonth[activeMonth] ?? [:]
        let activeMonthSessions = activeDates.values.flatMap { $0 }
        let monthListSessions = activeMonthSessions.sorted { $0.startDate > $1.startDate }
        let activeMatchingSessions = highlightFilter.map { filter in activeMonthSessions.filter(filter) } ?? activeMonthSessions
        let latestSessionDate = sessions.map(\.startDate).max()
        let isCurrentMonth = calendar.isDate(activeMonth, equalTo: .now, toGranularity: .month)
        let isLatestMonth = latestSessionDate.map { calendar.isDate(activeMonth, equalTo: $0, toGranularity: .month) } ?? true

        VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
            VStack(spacing: RunLabSpacing.sm) {
                HStack(spacing: RunLabSpacing.xs) {
                    monthButton(-1, isDisabled: safeIndex <= 0, monthCount: months.count)
                    VStack(spacing: 2) {
                        Text(activeMonth, format: .dateTime.month(.wide).year())
                            .font(.headline.weight(.bold))
                            .fontDesign(.rounded)
                            .accessibilityAddTraits(.isHeader)
                        Text(monthSummaryText(monthSessions: activeMonthSessions, matchingSessions: activeMatchingSessions))
                            .font(.caption.weight(.medium))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    monthButton(1, isDisabled: safeIndex >= months.count - 1, monthCount: months.count)
                }
                .padding(.horizontal, RunLabSpacing.sm)

                weekdayHeader
                    .padding(.horizontal, RunLabSpacing.md)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)

                TabView(selection: $selectedMonthIndex) {
                    ForEach(Array(months.enumerated()), id: \.offset) { index, monthDate in
                        let monthDates = sessionsByMonth[monthDate] ?? [:]
                        monthGrid(
                            start: monthDate,
                            dates: monthDates
                        )
                        .padding(.horizontal, RunLabSpacing.md)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: RunCalendarLayout.gridHeight)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)

                if activeMonthSessions.isEmpty {
                    emptyMonthFooter(
                        months: months,
                        latestSessionDate: latestSessionDate,
                        isLatestMonth: isLatestMonth,
                        isCurrentMonth: isCurrentMonth
                    )
                    .padding(.horizontal, RunLabSpacing.md)
                }
            }
            .padding(.vertical, RunLabSpacing.md)
            .runLabSurface()

            if !monthListSessions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(monthListSessions.enumerated()), id: \.element.id) { index, session in
                        if index > 0 {
                            Rectangle()
                                .fill(RunLabTheme.hairlineBorder)
                                .frame(height: 1)
                                .padding(.leading, typeSize.isAccessibilitySize ? RunLabSpacing.lg : RunLabSpacing.lg + 34 + RunLabSpacing.md)
                                .accessibilityHidden(true)
                        }
                        let isMatching = highlightFilter?(session) ?? true
                        row(session, isMatching)
                    }
                }
                .runLabSurface()
            }
        }
        .sheet(item: $dayPicker, onDismiss: {
            if let id = pendingOpenSessionID {
                pendingOpenSessionID = nil
                onOpenSession(id)
            }
        }) { target in
            dayPickerSheet(for: target)
        }
        .onChange(of: months) { oldMonths, newMonths in
            guard !newMonths.isEmpty else {
                selectedMonthIndex = 0
                return
            }
            if oldMonths.indices.contains(selectedMonthIndex) {
                let previousMonth = oldMonths[selectedMonthIndex]
                if let preservedIndex = newMonths.firstIndex(where: { calendar.isDate($0, equalTo: previousMonth, toGranularity: .month) }) {
                    selectedMonthIndex = preservedIndex
                    return
                }
            }
            let anchor = sessions.map(\.startDate).max() ?? .now
            let anchorMonth = Self.startOfMonth(for: anchor, calendar: calendar)
            selectedMonthIndex = newMonths.firstIndex(where: { calendar.isDate($0, equalTo: anchorMonth, toGranularity: .month) }) ?? (newMonths.count - 1)
        }
    }

    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                Text(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + index) % 7])
                    .font(.caption2.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }
        }
        .padding(.bottom, 2)
    }

    private func monthGrid(start: Date, dates: [Date: [MatchedRunSession]]) -> some View {
        let blanks = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let days = calendar.range(of: .day, in: .month, for: start)?.count ?? 0
        let isFiltering = highlightFilter != nil

        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: RunCalendarLayout.rowSpacing) {
            ForEach(-blanks..<days, id: \.self) { index in
                if index >= 0, let date = calendar.date(byAdding: .day, value: index, to: start) {
                    let dayKey = calendar.startOfDay(for: date)
                    let daySessions = dates[dayKey] ?? []
                    let hasSessions = !daySessions.isEmpty
                    let hasMatching = hasSessions && (highlightFilter.map { filter in daySessions.contains(where: filter) } ?? true)
                    let isDimmedOnly = isFiltering && hasSessions && !hasMatching
                    let isToday = calendar.isDateInToday(dayKey)
                    let displayedSessions = Array(daySessions.prefix(2))

                    Button {
                        handleDayTap(date: dayKey, sessions: daySessions)
                    } label: {
                        VStack(spacing: 2) {
                            Text("\(index + 1)")
                                .font(.callout.weight(dayNumberWeight(hasSessions: hasSessions, isDimmedOnly: isDimmedOnly, isToday: isToday)))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(dayNumberForeground(hasSessions: hasSessions, isDimmedOnly: isDimmedOnly, isToday: isToday))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .frame(width: 32, height: 32)
                                .background {
                                    dayCircleBackground(
                                        hasSessions: hasSessions,
                                        isFiltering: isFiltering,
                                        hasMatching: hasMatching,
                                        isToday: isToday
                                    )
                                }

                            HStack(spacing: 2) {
                                if hasSessions {
                                    ForEach(displayedSessions) { session in
                                        let sessionMatches = highlightFilter?(session) ?? true
                                        Image(systemName: session.activitySymbol)
                                            .resizable()
                                            .scaledToFit()
                                            .frame(width: 12, height: 12)
                                            .foregroundStyle(sessionMatches ? RunLabTheme.tint : Color.secondary.opacity(0.42))
                                    }
                                    if daySessions.count > 2 {
                                        let extraMatches = highlightFilter.map { filter in daySessions.dropFirst(2).contains(where: filter) } ?? true
                                        Image(systemName: "plus")
                                            .resizable()
                                            .scaledToFit()
                                            .frame(width: 7, height: 7)
                                            .foregroundStyle(extraMatches ? RunLabTheme.tint : Color.secondary.opacity(0.42))
                                    }
                                } else {
                                    Color.clear
                                        .frame(width: 12, height: 12)
                                }
                            }
                            .frame(height: 12)
                            .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: RunCalendarLayout.rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(CalendarDayButtonStyle(reduceMotion: reduceMotion))
                    .disabled(!hasSessions)
                    .accessibilityLabel(dayAccessibilityLabel(date: dayKey, sessions: daySessions, isToday: isToday, hasMatching: hasMatching, isDimmedOnly: isDimmedOnly))
                    .accessibilityHint(dayAccessibilityHint(sessions: daySessions))
                } else {
                    Color.clear.frame(height: RunCalendarLayout.rowHeight)
                }
            }
        }
    }

    private func handleDayTap(date: Date, sessions daySessions: [MatchedRunSession]) {
        guard !daySessions.isEmpty else { return }
        if daySessions.count == 1 {
            onOpenSession(daySessions[0].id)
        } else {
            dayPicker = DayPickerTarget(date: date, sessions: daySessions)
        }
    }

    private func dayPickerSheet(for target: DayPickerTarget) -> some View {
        NavigationStack {
            List {
                Section {
                    ForEach(target.sessions) { session in
                        let isMatching = highlightFilter?(session) ?? true
                        Button {
                            pendingOpenSessionID = session.id
                            dayPicker = nil
                        } label: {
                            dayPickerRow(session)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .opacity(isMatching ? 1.0 : 0.50)
                        .listRowBackground(RunLabTheme.surfacePrimary)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(dayPickerAccessibilityLabel(session: session, isMatching: isMatching))
                        .accessibilityHint("Opens \(WorkoutDisplaySummary.singularNoun(for: session.activity)) details.")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
            .navigationTitle(target.date.formatted(.dateTime.month(.abbreviated).day().year()))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dayPicker = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func dayPickerRow(_ session: MatchedRunSession) -> some View {
        let heroText: String = {
            if let distance = session.displayDistance {
                return WorkoutTelemetryFormatting.formatDistance(
                    meters: distance.value,
                    activity: session.activity,
                    units: units
                )
            }
            return RunLabFormatting.formatWorkoutTime(session.activeDurationSeconds)
        }()

        let secondaryText: String? = {
            var parts: [String] = []
            if session.displayDistance != nil {
                parts.append(RunLabFormatting.formatWorkoutTime(session.activeDurationSeconds))
            }
            if session.activity.usesDistance,
               let distance = session.displayDistance?.value,
               distance > 0,
               session.activeDurationSeconds > 0 {
                let speed = distance / session.activeDurationSeconds
                let pace = WorkoutTelemetryFormatting.formatSpeedOrPace(
                    metersPerSecond: speed,
                    activity: session.activity,
                    units: units
                )
                if pace != "—" {
                    parts.append(pace)
                }
            }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }()

        #if PERSONAL
        let traceCoverage = traceCoverage(for: session)
        #endif

        return HStack(alignment: .center, spacing: RunLabSpacing.sm) {
            HStack(alignment: .top, spacing: RunLabSpacing.md) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: session.activitySymbol)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary.opacity(0.88))
                        .frame(width: 34, height: 34)
                        .background(RunLabTheme.surfaceInset, in: Circle())
                        .padding(.top, 2)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 3) {
                    if typeSize.isAccessibilitySize {
                        HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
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
                        Text(session.startDate.formatted(date: .omitted, time: .shortened))
                            .font(.caption.weight(.medium))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                            Text(session.displayTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            #if PERSONAL
                            if let traceCoverage {
                                SavedTraceIcon(coverage: traceCoverage)
                            }
                            #endif
                            Spacer(minLength: RunLabSpacing.xs)
                            Text(session.startDate.formatted(date: .omitted, time: .shortened))
                                .font(.caption.weight(.medium))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .layoutPriority(1)
                        }
                    }

                    if session.hasDistinctDisplayTitle {
                        Text(session.activityTitle)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Text(heroText)
                        .font(.title3.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.primary)

                    if let secondaryText {
                        Text(secondaryText)
                            .font(.caption.weight(.medium))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .frame(minHeight: 44)
    }

    private func dayPickerAccessibilityLabel(session: MatchedRunSession, isMatching: Bool) -> String {
        var parts: [String] = [session.displayTitle]
        if session.hasDistinctDisplayTitle {
            parts.append(session.activityTitle)
        }
        parts.append(session.startDate.formatted(date: .omitted, time: .shortened))
        #if PERSONAL
        if let traceCoverage = traceCoverage(for: session) {
            parts.append(traceCoverage.accessibilityText)
        }
        #endif
        if let distance = session.displayDistance {
            parts.append(WorkoutTelemetryFormatting.formatDistance(meters: distance.value, activity: session.activity, units: units))
        }
        parts.append("Duration \(Duration.seconds(session.activeDurationSeconds).formatted(.units()))")
        if !isMatching, let filterLabel {
            parts.append("Does not match \(filterLabel)")
        }
        return parts.joined(separator: ", ")
    }

    private func dayNumberWeight(hasSessions: Bool, isDimmedOnly: Bool, isToday: Bool) -> Font.Weight {
        if isToday { return .bold }
        if hasSessions && !isDimmedOnly { return .bold }
        return .regular
    }

    private func dayNumberForeground(hasSessions: Bool, isDimmedOnly: Bool, isToday: Bool) -> Color {
        if isDimmedOnly {
            return .secondary
        }
        if hasSessions {
            return .primary
        }
        return isToday ? RunLabTheme.tint : .secondary
    }

    @ViewBuilder
    private func dayCircleBackground(
        hasSessions: Bool,
        isFiltering: Bool,
        hasMatching: Bool,
        isToday: Bool
    ) -> some View {
        if isFiltering && hasMatching {
            Circle()
                .fill(RunLabTheme.tint.opacity(0.22))
                .overlay {
                    if isToday {
                        Circle()
                            .strokeBorder(RunLabTheme.tint, lineWidth: 1.75)
                    }
                }
        } else if !isFiltering && hasSessions {
            Circle()
                .fill(RunLabTheme.surfaceInset)
                .overlay {
                    if isToday {
                        Circle()
                            .strokeBorder(RunLabTheme.tint, lineWidth: 1.75)
                    }
                }
        } else if isToday {
            Circle()
                .strokeBorder(RunLabTheme.tint, lineWidth: 1.75)
        }
    }

    private func emptyMonthFooter(
        months: [Date],
        latestSessionDate: Date?,
        isLatestMonth: Bool,
        isCurrentMonth: Bool
    ) -> some View {
        VStack(spacing: RunLabSpacing.sm) {
            Text(emptyMessage)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(spacing: RunLabSpacing.sm) {
                if let latestSessionDate, !isLatestMonth {
                    Button("Latest") {
                        jumpToMonth(containing: latestSessionDate, in: months)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.regular)
                    .frame(minHeight: 44)
                    .accessibilityLabel("Jump to latest workout month")
                }

                if !isCurrentMonth {
                    Button("Today") {
                        jumpToMonth(containing: .now, in: months)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.regular)
                    .frame(minHeight: 44)
                    .accessibilityLabel("Jump to current month")
                }
            }
        }
        .padding(.top, RunLabSpacing.xs)
    }

    private func jumpToMonth(containing date: Date, in months: [Date]) {
        let targetMonth = Self.startOfMonth(for: date, calendar: calendar)
        guard let targetIndex = months.firstIndex(where: { calendar.isDate($0, equalTo: targetMonth, toGranularity: .month) }),
              targetIndex != selectedMonthIndex else {
            return
        }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) {
            selectedMonthIndex = targetIndex
        }
    }

    private func sortSessions(_ items: [MatchedRunSession]) -> [MatchedRunSession] {
        guard let highlightFilter else {
            return items.sorted { $0.startDate > $1.startDate }
        }
        return items.sorted { lhs, rhs in
            let lhsMatch = highlightFilter(lhs)
            let rhsMatch = highlightFilter(rhs)
            if lhsMatch != rhsMatch {
                return lhsMatch && !rhsMatch
            }
            return lhs.startDate > rhs.startDate
        }
    }

    private func monthSummaryText(monthSessions: [MatchedRunSession], matchingSessions: [MatchedRunSession]) -> String {
        guard highlightFilter != nil else {
            return WorkoutDisplaySummary.summary(for: monthSessions, units: units)
        }
        if !matchingSessions.isEmpty {
            return WorkoutDisplaySummary.summary(for: matchingSessions, units: units)
        }
        let label = filterLabel ?? "matching"
        if monthSessions.isEmpty {
            return "0 \(label)"
        }
        return "0 \(label) · \(monthSessions.count) total"
    }

    private func dayAccessibilityHint(sessions: [MatchedRunSession]) -> String {
        guard !sessions.isEmpty else { return "" }
        if sessions.count == 1 {
            return "Opens \(WorkoutDisplaySummary.singularNoun(for: sessions[0].activity)) details."
        }
        return "Shows \(sessions.count) workouts for this day."
    }

    private func dayAccessibilityLabel(
        date: Date,
        sessions: [MatchedRunSession],
        isToday: Bool,
        hasMatching: Bool,
        isDimmedOnly: Bool
    ) -> String {
        var parts = [date.formatted(date: .complete, time: .omitted)]
        if isToday { parts.append("today") }
        if sessions.isEmpty {
            parts.append("no workouts")
        } else {
            parts.append(WorkoutDisplaySummary.summary(for: sessions, units: units))
            parts.append(Set(sessions.map(\.activityTitle)).sorted().joined(separator: ", "))
            if isDimmedOnly, let filterLabel {
                parts.append("does not match \(filterLabel)")
            } else if highlightFilter != nil && hasMatching, let filterLabel {
                parts.append("matches \(filterLabel)")
            }
            if sessions.contains(where: { $0.healthKitWorkout?.indoorClassification == .ambiguousNeedsReview }) {
                parts.append("needs review")
            }
        }
        return parts.joined(separator: ", ")
    }

    private func monthButton(_ amount: Int, isDisabled: Bool, monthCount: Int) -> some View {
        Button {
            let target = selectedMonthIndex + amount
            guard target >= 0 && target < monthCount else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) {
                selectedMonthIndex = target
            }
        } label: {
            Image(systemName: amount < 0 ? "chevron.left" : "chevron.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isDisabled ? Color.secondary.opacity(0.30) : Color.primary)
                .frame(width: 36, height: 36)
                .background(
                    RunLabTheme.surfaceInset.opacity(isDisabled ? 0.45 : 1.0),
                    in: Circle()
                )
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(amount < 0 ? "Previous month" : "Next month")
    }

    private static func startOfMonth(for date: Date, calendar: Calendar) -> Date {
        let components = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: components) ?? calendar.startOfDay(for: date)
    }

    private static func buildMonths(sessions: [MatchedRunSession], calendar: Calendar) -> [Date] {
        let currentMonth = startOfMonth(for: .now, calendar: calendar)
        let sessionDates = sessions.map(\.startDate)
        let earliestSessionMonth = sessionDates.min().map { startOfMonth(for: $0, calendar: calendar) } ?? currentMonth
        let latestSessionMonth = sessionDates.max().map { startOfMonth(for: $0, calendar: calendar) } ?? currentMonth

        let lastMonth = max(latestSessionMonth, currentMonth)
        let rawFirstMonth = min(earliestSessionMonth, currentMonth)
        let earliestAllowed = calendar.date(byAdding: .month, value: -(RunCalendarLayout.maxMonthSpan - 1), to: lastMonth) ?? rawFirstMonth
        let firstMonth = max(rawFirstMonth, earliestAllowed)

        var result: [Date] = []
        var cursor = firstMonth
        while cursor <= lastMonth {
            result.append(cursor)
            guard let next = calendar.date(byAdding: .month, value: 1, to: cursor), next > cursor else {
                break
            }
            cursor = next
        }
        return result.isEmpty ? [currentMonth] : result
    }

    #if PERSONAL
    private func traceCoverage(for session: MatchedRunSession) -> TraceCoverage? {
        TraceCoverage.best(for: session, enabled: personalMode, traces: recorder.saved)
    }
    #endif
}
