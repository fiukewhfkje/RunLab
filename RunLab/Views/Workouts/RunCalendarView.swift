import RunLabCore
import SwiftUI

struct RunCalendarView<Row: View>: View {
    let sessions: [MatchedRunSession]
    let units: UnitPreference
    @ViewBuilder let row: (MatchedRunSession) -> Row

    @Environment(\.calendar) private var calendar
    @State private var month: Date
    @State private var selection: Date?

    init(
        sessions: [MatchedRunSession],
        units: UnitPreference,
        @ViewBuilder row: @escaping (MatchedRunSession) -> Row
    ) {
        self.sessions = sessions
        self.units = units
        self.row = row
        let anchor = sessions.map(\.startDate).max() ?? .now
        let startOfMonth = Calendar.current.dateInterval(of: .month, for: anchor)?.start ?? anchor
        _month = State(initialValue: startOfMonth)
    }

    var body: some View {
        if let interval = calendar.dateInterval(of: .month, for: month) {
            let runs = sessions.filter { $0.startDate >= interval.start && $0.startDate < interval.end }
            let dates = Dictionary(grouping: runs) { calendar.startOfDay(for: $0.startDate) }
            let day = selection.flatMap { dates[$0] == nil ? nil : $0 } ?? dates.keys.max()

            Section {
                VStack(spacing: RunLabSpacing.md) {
                    HStack {
                        monthButton(-1)
                        VStack(spacing: 2) {
                            Text(month, format: .dateTime.month(.wide).year())
                                .font(.headline.weight(.bold))
                                .fontDesign(.rounded)
                            Text(summary(runs))
                                .font(.caption.weight(.medium))
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        monthButton(1)
                    }
                    grid(interval.start, dates: dates, selection: day)

                    if runs.isEmpty {
                        VStack(spacing: RunLabSpacing.sm) {
                            Text("No runs this month")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if !calendar.isDate(month, equalTo: .now, toGranularity: .month) {
                                Button("Today") {
                                    month = .now
                                    selection = calendar.startOfDay(for: .now)
                                }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .controlSize(.small)
                                .frame(minHeight: 44)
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

            if let day, let selected = dates[day] {
                Section {
                    ForEach(selected) { run in row(run) }
                } header: {
                    Text("\(day.formatted(.dateTime.month(.abbreviated).day())) · \(summary(selected))")
                        .font(.caption.weight(.semibold))
                        .fontDesign(.rounded)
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
                    let runs = dates[date] ?? []
                    let hasRuns = !runs.isEmpty
                    let isSelected = date == selection
                    let isToday = calendar.isDateInToday(date)

                    Button { self.selection = date } label: {
                        VStack(spacing: 3) {
                            Text("\(index + 1)")
                                .font(.callout.weight(hasRuns || isToday || isSelected ? .bold : .regular))
                                .fontDesign(.rounded)
                                .foregroundStyle(
                                    isSelected
                                        ? RunLabTheme.onTint
                                        : (hasRuns ? Color.primary : (isToday ? RunLabTheme.tint : Color.secondary))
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
                            Circle()
                                .fill(hasRuns ? (isSelected ? RunLabTheme.tint.opacity(0.6) : RunLabTheme.tint) : Color.clear)
                                .frame(width: 5, height: 5)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!hasRuns)
                    .accessibilityLabel("\(date.formatted(date: .complete, time: .omitted))\(isToday ? ", today" : ""), \(summary(runs))")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                } else {
                    Color.clear.frame(height: 44)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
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

    private func summary(_ runs: [MatchedRunSession]) -> String {
        let distances = runs.compactMap { $0.primaryDistanceMeters?.value }
        let count = runs.count == 1 ? "1 run" : "\(runs.count) runs"
        guard !distances.isEmpty else { return count }
        let total = RunLabFormatting.formatDistance(meters: distances.reduce(0, +), units: units)
        return "\(count) · \(total)"
    }
}
