import RunLabCore
import SwiftUI

struct RunCalendarView<Row: View>: View {
    let sessions: [MatchedRunSession]
    let units: UnitPreference
    @ViewBuilder let row: (MatchedRunSession) -> Row

    @Environment(\.calendar) private var calendar
    @State private var month = Date.now
    @State private var selection: Date?

    var body: some View {
        if let interval = calendar.dateInterval(of: .month, for: month) {
            let runs = sessions.filter { $0.startDate >= interval.start && $0.startDate < interval.end }
            let dates = Dictionary(grouping: runs) { calendar.startOfDay(for: $0.startDate) }
            let day = selection.flatMap { dates[$0] == nil ? nil : $0 } ?? dates.keys.max()
            Section {
                VStack(spacing: 8) {
                    HStack {
                        monthButton(-1)
                        Text(month, format: .dateTime.month(.wide).year())
                            .font(.headline).frame(maxWidth: .infinity)
                        monthButton(1)
                    }
                    Text(summary(runs)).font(.subheadline)
                    if !runs.isEmpty { ProvenanceBadge(provenance: .derived, compact: true) }
                    grid(interval.start, dates: dates, selection: day)
                }
                .padding(.vertical, 8)
                .listRowInsets(EdgeInsets())
                .listRowBackground(RunLabTheme.surfacePrimary)
            }
            if let day, let selected = dates[day] {
                Section {
                    ForEach(selected) { run in row(run) }
                } header: {
                    Text("\(day.formatted(date: .abbreviated, time: .omitted)) · \(summary(selected))")
                        .textCase(nil)
                }
            }
        }
    }

    private func grid(_ start: Date, dates: [Date: [MatchedRunSession]], selection: Date?) -> some View {
        let blanks = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let days = calendar.range(of: .day, in: .month, for: start)?.count ?? 0
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                Text(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + index) % 7])
                    .font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            ForEach(-blanks..<days, id: \.self) { index in
                if index >= 0, let date = calendar.date(byAdding: .day, value: index, to: start) {
                    let runs = dates[date] ?? []
                    let selected = date == selection
                    Button { self.selection = date } label: {
                        VStack(spacing: 3) {
                            Text("\(index + 1)").font(.callout).lineLimit(1).minimumScaleFactor(0.6)
                            Circle().fill(runs.isEmpty ? Color.clear : RunLabTheme.tint).frame(width: 6, height: 6)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? RunLabTheme.tint.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(runs.isEmpty)
                    .accessibilityLabel("\(date.formatted(date: .complete, time: .omitted)), \(summary(runs))")
                    .accessibilityAddTraits(selected ? .isSelected : [])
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
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(amount < 0 ? "Previous month" : "Next month")
    }

    private func summary(_ runs: [MatchedRunSession]) -> String {
        let distances = runs.compactMap { $0.primaryDistanceMeters?.value }
        let count = runs.count == 1 ? "1 run" : "\(runs.count) runs"
        guard !distances.isEmpty else { return count }
        let total = RunLabFormatting.formatDistance(meters: distances.reduce(0, +), units: units)
        return "\(count) · \(total)" + (distances.count == runs.count ? "" : " recorded")
    }
}
