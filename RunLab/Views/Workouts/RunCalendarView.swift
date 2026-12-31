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
    static let rowSpacing: CGFloat = 4
    static let maxWeekRows: Int = 6
    static let gridHeight: CGFloat = CGFloat(maxWeekRows) * rowHeight + CGFloat(maxWeekRows - 1) * rowSpacing + 4
    static let maxMonthSpan: Int = 240
}

struct RunCalendarView<Row: View>: View {
    let sessions: [MatchedRunSession]
    let units: UnitPreference
    var highlightFilter: ((MatchedRunSession) -> Bool)? = nil
    var filterLabel: String? = nil
    var emptyMessage: String = "No workouts this month"
    @ViewBuilder let row: (MatchedRunSession, Bool) -> Row

    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedMonthIndex: Int
    @State private var selection: Date?
    @State private var pendingSelection: (month: Date, day: Date)?

    init(
        sessions: [MatchedRunSession],
        units: UnitPreference,
        highlightFilter: ((MatchedRunSession) -> Bool)? = nil,
        filterLabel: String? = nil,
        emptyMessage: String = "No workouts this month",
        @ViewBuilder row: @escaping (MatchedRunSession, Bool) -> Row
    ) {
        self.sessions = sessions
        self.units = units
        self.highlightFilter = highlightFilter
        self.filterLabel = filterLabel
        self.emptyMessage = emptyMessage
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
        let activeMatchingSessions = highlightFilter.map { filter in activeMonthSessions.filter(filter) } ?? activeMonthSessions
        let selectedDay = resolvedSelectedDay(in: activeDates)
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
                        let pageSelectedDay = index == safeIndex ? selectedDay : resolvedSelectedDay(in: monthDates)
                        monthGrid(
                            start: monthDate,
                            dates: monthDates,
                            selectedDay: pageSelectedDay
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

            if let selectedDay, let selected = activeDates[selectedDay], !selected.isEmpty {
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    Text(selectedDayHeaderText(selectedDay: selectedDay, selected: selected))
                        .font(.caption.weight(.semibold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, RunLabSpacing.xs)
                        .accessibilityAddTraits(.isHeader)

                    VStack(spacing: 0) {
                        ForEach(Array(selected.enumerated()), id: \.element.id) { index, session in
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
        .onChange(of: selectedMonthIndex) { _, newIndex in
            if let pending = pendingSelection,
               months.indices.contains(newIndex),
               calendar.isDate(months[newIndex], equalTo: pending.month, toGranularity: .month) {
                selection = pending.day
                pendingSelection = nil
            } else {
                selection = nil
                pendingSelection = nil
            }
        }
        .onChange(of: filterLabel) { _, _ in
            guard let current = selection, let daySessions = activeDates[current] else {
                selection = nil
                return
            }
            if let highlightFilter, !daySessions.contains(where: highlightFilter) {
                selection = nil
            }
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

    private func monthGrid(start: Date, dates: [Date: [MatchedRunSession]], selectedDay: Date?) -> some View {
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
                    let isSelected = dayKey == selectedDay
                    let isToday = calendar.isDateInToday(dayKey)
                    let displayedSessions = Array(daySessions.prefix(2))

                    Button { selection = dayKey } label: {
                        VStack(spacing: 2) {
                            Text("\(index + 1)")
                                .font(.callout.weight(dayNumberWeight(hasSessions: hasSessions, isDimmedOnly: isDimmedOnly, isToday: isToday, isSelected: isSelected)))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(dayNumberForeground(hasSessions: hasSessions, isDimmedOnly: isDimmedOnly, isToday: isToday, isSelected: isSelected))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .frame(width: 32, height: 32)
                                .background {
                                    dayCircleBackground(
                                        isFiltering: isFiltering,
                                        hasMatching: hasMatching,
                                        isDimmedOnly: isDimmedOnly,
                                        isSelected: isSelected,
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
                                            .frame(width: 11, height: 11)
                                            .foregroundStyle(sessionMatches ? RunLabTheme.tint : Color.secondary.opacity(0.45))
                                    }
                                    if daySessions.count > 2 {
                                        let extraMatches = highlightFilter.map { filter in daySessions.dropFirst(2).contains(where: filter) } ?? true
                                        Image(systemName: "plus")
                                            .resizable()
                                            .scaledToFit()
                                            .frame(width: 7, height: 7)
                                            .foregroundStyle(extraMatches ? RunLabTheme.tint : Color.secondary.opacity(0.45))
                                    }
                                } else {
                                    Color.clear
                                        .frame(width: 11, height: 11)
                                }
                            }
                            .frame(height: 12)
                            .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: RunCalendarLayout.rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!hasSessions)
                    .accessibilityLabel(dayAccessibilityLabel(date: dayKey, sessions: daySessions, isToday: isToday, hasMatching: hasMatching, isDimmedOnly: isDimmedOnly))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                } else {
                    Color.clear.frame(height: RunCalendarLayout.rowHeight)
                }
            }
        }
    }

    private func dayNumberWeight(hasSessions: Bool, isDimmedOnly: Bool, isToday: Bool, isSelected: Bool) -> Font.Weight {
        if isSelected || isToday { return .bold }
        if hasSessions && !isDimmedOnly { return .bold }
        return .regular
    }

    private func dayNumberForeground(hasSessions: Bool, isDimmedOnly: Bool, isToday: Bool, isSelected: Bool) -> Color {
        if isSelected {
            return isDimmedOnly ? .primary : RunLabTheme.onTint
        }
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
        isFiltering: Bool,
        hasMatching: Bool,
        isDimmedOnly: Bool,
        isSelected: Bool,
        isToday: Bool
    ) -> some View {
        if isSelected {
            if isDimmedOnly {
                Circle()
                    .fill(Color.secondary.opacity(0.22))
                    .overlay {
                        Circle()
                            .strokeBorder(Color.secondary.opacity(0.45), lineWidth: 1)
                    }
            } else {
                Circle()
                    .fill(RunLabTheme.tint)
            }
        } else if isFiltering && hasMatching {
            Circle()
                .fill(RunLabTheme.tint.opacity(0.16))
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
                    .controlSize(.small)
                    .frame(minHeight: 44)
                }

                if !isCurrentMonth {
                    Button("Today") {
                        jumpToMonth(containing: .now, in: months)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .frame(minHeight: 44)
                }
            }
        }
        .padding(.top, RunLabSpacing.xs)
    }

    private func jumpToMonth(containing date: Date, in months: [Date]) {
        let targetMonth = Self.startOfMonth(for: date, calendar: calendar)
        guard let targetIndex = months.firstIndex(where: { calendar.isDate($0, equalTo: targetMonth, toGranularity: .month) }) else {
            return
        }
        let targetDay = calendar.startOfDay(for: date)
        if targetIndex == selectedMonthIndex {
            selection = targetDay
        } else {
            pendingSelection = (month: targetMonth, day: targetDay)
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) {
                selectedMonthIndex = targetIndex
            }
        }
    }

    private func resolvedSelectedDay(in dates: [Date: [MatchedRunSession]]) -> Date? {
        if let selection, dates[selection] != nil {
            return selection
        }
        if let highlightFilter,
           let latestMatchingDay = dates.keys.filter({ key in
               dates[key]?.contains(where: highlightFilter) == true
           }).max() {
            return latestMatchingDay
        }
        return dates.keys.max()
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

    private func selectedDayHeaderText(selectedDay: Date, selected: [MatchedRunSession]) -> String {
        let dayText = selectedDay.formatted(.dateTime.month(.abbreviated).day())
        guard let highlightFilter else {
            return "\(dayText) · \(WorkoutDisplaySummary.summary(for: selected, units: units))"
        }
        let matching = selected.filter(highlightFilter)
        if matching.count == selected.count {
            return "\(dayText) · \(WorkoutDisplaySummary.summary(for: selected, units: units))"
        }
        if matching.isEmpty {
            let label = filterLabel ?? "matching"
            return "\(dayText) · 0 \(label) · \(WorkoutDisplaySummary.summary(for: selected, units: units))"
        }
        return "\(dayText) · \(WorkoutDisplaySummary.summary(for: matching, units: units)) · \(selected.count) total"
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
                .foregroundStyle(isDisabled ? Color.secondary.opacity(0.3) : Color.secondary)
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
}
