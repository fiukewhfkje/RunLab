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

        switch first {
        case .running, .walking, .cycling, .hiking:
            let distances = sessions.compactMap { $0.primaryDistanceMeters?.value }
            if !distances.isEmpty {
                let total = RunLabFormatting.formatDistance(meters: distances.reduce(0, +), units: units)
                return "\(count) · \(total)"
            }
            guard totalDuration >= 30 else { return count }
            return "\(count) · \(formatCompactDuration(seconds: totalDuration))"
        case .swimming:
            let distances = sessions.compactMap { $0.primaryDistanceMeters?.value }
            if !distances.isEmpty {
                return "\(count) · \(formatSwimDistance(meters: distances.reduce(0, +), units: units))"
            }
            guard totalDuration >= 30 else { return count }
            return "\(count) · \(formatCompactDuration(seconds: totalDuration))"
        case .other:
            guard totalDuration >= 30 else { return count }
            return "\(count) · \(formatCompactDuration(seconds: totalDuration))"
        }
    }

    static func formatSwimDistance(meters: Double, units: UnitPreference) -> String {
        guard meters.isFinite, meters > 0 else { return "—" }
        switch units {
        case .metric:
            return "\(Int(meters.rounded()).formatted()) m"
        case .imperial:
            let yards = meters * 1.0936133
            return "\(Int(yards.rounded()).formatted()) yd"
        }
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

struct RunCalendarView<Row: View>: View {
    let sessions: [MatchedRunSession]
    let units: UnitPreference
    var emptyMessage: String = "No workouts this month"
    @ViewBuilder let row: (MatchedRunSession) -> Row

    @Environment(\.calendar) private var calendar
    @State private var month: Date
    @State private var selection: Date?

    init(
        sessions: [MatchedRunSession],
        units: UnitPreference,
        emptyMessage: String = "No workouts this month",
        @ViewBuilder row: @escaping (MatchedRunSession) -> Row
    ) {
        self.sessions = sessions
        self.units = units
        self.emptyMessage = emptyMessage
        self.row = row
        let anchor = sessions.map(\.startDate).max() ?? .now
        let startOfMonth = Calendar.current.dateInterval(of: .month, for: anchor)?.start ?? anchor
        _month = State(initialValue: startOfMonth)
    }

    var body: some View {
        if let interval = calendar.dateInterval(of: .month, for: month) {
            let monthSessions = sessions.filter { $0.startDate >= interval.start && $0.startDate < interval.end }
            let dates = Dictionary(grouping: monthSessions) { calendar.startOfDay(for: $0.startDate) }
                .mapValues { $0.sorted { $0.startDate > $1.startDate } }
            let selectedDay = selection.flatMap { dates[$0] == nil ? nil : $0 } ?? dates.keys.max()
            let latestSessionDate = sessions.map(\.startDate).max()
            let isCurrentMonth = calendar.isDate(month, equalTo: .now, toGranularity: .month)
            let isLatestMonth = latestSessionDate.map { calendar.isDate(month, equalTo: $0, toGranularity: .month) } ?? true

            Section {
                VStack(spacing: RunLabSpacing.md) {
                    HStack {
                        monthButton(-1)
                        VStack(spacing: 2) {
                            Text(month, format: .dateTime.month(.wide).year())
                                .font(.headline.weight(.bold))
                                .fontDesign(.rounded)
                            Text(WorkoutDisplaySummary.summary(for: monthSessions, units: units))
                                .font(.caption.weight(.medium))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        monthButton(1)
                    }

                    grid(interval.start, dates: dates, selection: selectedDay)

                    if monthSessions.isEmpty {
                        VStack(spacing: RunLabSpacing.sm) {
                            Text(emptyMessage)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)

                            HStack(spacing: RunLabSpacing.sm) {
                                if let latestSessionDate, !isLatestMonth {
                                    Button("Latest") {
                                        if let target = calendar.dateInterval(of: .month, for: latestSessionDate)?.start {
                                            month = target
                                            selection = calendar.startOfDay(for: latestSessionDate)
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.capsule)
                                    .controlSize(.small)
                                    .frame(minHeight: 44)
                                }

                                if !isCurrentMonth {
                                    Button("Today") {
                                        if let target = calendar.dateInterval(of: .month, for: .now)?.start {
                                            month = target
                                            selection = calendar.startOfDay(for: .now)
                                        }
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
                }
                .padding(RunLabSpacing.md)
                .runLabSurface()
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if let selectedDay, let selected = dates[selectedDay] {
                Section {
                    ForEach(selected) { session in row(session) }
                } header: {
                    Text("\(selectedDay.formatted(.dateTime.month(.abbreviated).day())) · \(WorkoutDisplaySummary.summary(for: selected, units: units))")
                        .font(.caption.weight(.semibold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                }
            }
        }
    }

    private func grid(_ start: Date, dates: [Date: [MatchedRunSession]], selection: Date?) -> some View {
        let blanks = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let days = calendar.range(of: .day, in: .month, for: start)?.count ?? 0
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 4) {
            ForEach(0..<7, id: \.self) { index in
                Text(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + index) % 7])
                    .font(.caption2.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
            }
            ForEach(-blanks..<days, id: \.self) { index in
                if index >= 0, let date = calendar.date(byAdding: .day, value: index, to: start) {
                    let daySessions = dates[date] ?? []
                    let hasSessions = !daySessions.isEmpty
                    let isSelected = date == selection
                    let isToday = calendar.isDateInToday(date)
                    let dotCount = min(daySessions.count, 3)

                    Button { self.selection = date } label: {
                        VStack(spacing: 3) {
                            Text("\(index + 1)")
                                .font(.callout.weight(hasSessions || isToday || isSelected ? .bold : .regular))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(
                                    isSelected
                                        ? RunLabTheme.onTint
                                        : (hasSessions ? Color.primary : (isToday ? RunLabTheme.tint : Color.secondary))
                                )
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .frame(width: 34, height: 34)
                                .background {
                                    if isSelected {
                                        Circle()
                                            .fill(RunLabTheme.tint)
                                    } else if isToday {
                                        Circle()
                                            .strokeBorder(RunLabTheme.tint, lineWidth: 1.75)
                                    }
                                }

                            HStack(spacing: 2) {
                                if hasSessions {
                                    ForEach(0..<dotCount, id: \.self) { _ in
                                        Circle()
                                            .fill(isSelected ? RunLabTheme.tint.opacity(0.65) : RunLabTheme.tint)
                                            .frame(width: 4, height: 4)
                                    }
                                } else {
                                    Color.clear
                                        .frame(width: 4, height: 4)
                                }
                            }
                            .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!hasSessions)
                    .accessibilityLabel(dayAccessibilityLabel(date: date, sessions: daySessions, isToday: isToday))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                } else {
                    Color.clear.frame(height: 44)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func dayAccessibilityLabel(date: Date, sessions: [MatchedRunSession], isToday: Bool) -> String {
        var parts = [date.formatted(date: .complete, time: .omitted)]
        if isToday { parts.append("today") }
        if sessions.isEmpty {
            parts.append("no workouts")
        } else {
            parts.append(WorkoutDisplaySummary.summary(for: sessions, units: units))
            if sessions.contains(where: { $0.healthKitWorkout?.indoorClassification == .ambiguousNeedsReview }) {
                parts.append("needs review")
            }
        }
        return parts.joined(separator: ", ")
    }

    private func monthButton(_ amount: Int) -> some View {
        Button {
            if let next = calendar.date(byAdding: .month, value: amount, to: month) {
                month = next
                selection = nil
            }
        } label: {
            Image(systemName: amount < 0 ? "chevron.left" : "chevron.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(amount < 0 ? "Previous month" : "Next month")
    }
}
