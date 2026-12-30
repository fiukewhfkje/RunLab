import Charts
import RunLabCore
import SwiftUI

struct TrendsAndComparisonSectionView: View {
    @Bindable var appStore: RunLabAppStore
    var forceDistanceToken: UUID? = nil

    @State private var showClimb = false

    private var units: UnitPreference { appStore.preferences.units }

    var body: some View {
        let stats = appStore.runningStats
        let buckets = stats.weeklyBuckets
        let hasDistance = buckets.contains { $0.distanceMeters > 0 }
        let hasClimb = buckets.contains { $0.elevationGainMeters > 0 }
        let sessions = appStore.activeSessions.reversed()
        let indoor = sessions.compactMap { session -> TrendPoint? in
            guard let estimate = appStore.effectiveVO2Max(for: session.id).value
            else { return nil }
            return TrendPoint(
                id: session.id,
                sessionID: session.id,
                date: session.startDate,
                value: estimate.vo2MaxMLKgMin,
                source: "Indoor",
                color: RunLabTheme.vo2
            )
        }
        let outdoor = appStore.activeOutdoorVO2Samples.reversed().map {
            TrendPoint(
                id: $0.id,
                sessionID: nil,
                date: $0.date,
                value: $0.vo2MaxMLKgMin,
                source: "Outdoor",
                color: RunLabTheme.provenanceWatch
            )
        }

        VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
            if !indoor.isEmpty || !outdoor.isEmpty {
                section("VO₂ Max") {
                    VO2TrendCardContent(
                        indoor: indoor,
                        outdoor: outdoor,
                        pooled: appStore.longitudinalVO2Max.value
                    )
                }
                .id(LabTrendAnchor.vo2Max)
            }

            if hasDistance || hasClimb {
                let climb = hasClimb && (showClimb || !hasDistance)
                section(climb ? "Indoor Climb" : "Indoor Distance") {
                    if hasDistance && hasClimb {
                        Picker("Weekly metric", selection: $showClimb) {
                            Text("Distance").tag(false)
                            Text("Climb").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                    WeeklyTrendCardContent(
                        buckets: buckets,
                        climb: climb,
                        stats: stats,
                        units: units
                    )
                }
                .id(LabTrendAnchor.indoorDistance)
            }

            if !hasDistance && !hasClimb && indoor.isEmpty && outdoor.isEmpty {
                ContentUnavailableView("No Trends Yet", systemImage: "chart.xyaxis.line",
                                       description: Text("Add an indoor run with distance or heart rate data."))
            }
        }
        .onChange(of: forceDistanceToken) { _, newValue in
            if newValue != nil {
                showClimb = false
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text(title).runLabSectionHeading()
            VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                content()
            }
            .font(.subheadline.monospacedDigit())
            .padding(RunLabSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
        }
    }
}

// MARK: - Weekly Distance / Climb

private struct WeeklyTrendCardContent: View {
    let buckets: [WeeklyVolumeBucket]
    let climb: Bool
    let stats: RunningStatsSummary
    let units: UnitPreference

    @State private var selectedWeek: Date?

    private var unit: String {
        climb ? units.elevationUnitShort : units.distanceUnitShort
    }

    private var continuousWeeks: [TrendBarChart.Bar] {
        guard let earliestBucket = buckets.first?.weekStart,
              let latestBucket = buckets.last?.weekStart else { return [] }
        let byWeek = Dictionary(uniqueKeysWithValues: buckets.map { ($0.weekStart, $0) })
        var calendar = Calendar(identifier: .iso8601)
        calendar.firstWeekday = 2
        let currentWeekStart = calendar.date(
            from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: .now)
        ) ?? latestBucket
        let last = max(latestBucket, currentWeekStart)
        let minStart = calendar.date(byAdding: .weekOfYear, value: -5, to: last) ?? last
        let first = min(earliestBucket, minStart)
        var result: [TrendBarChart.Bar] = []
        var cursor = first
        let color = climb ? RunLabTheme.incline : RunLabTheme.speed
        var safety = 0
        while cursor <= last && safety < 520 {
            safety += 1
            let bucket = byWeek[cursor]
            let val: Double
            if let bucket {
                val = climb
                    ? RunLabFormatting.elevationValue(meters: bucket.elevationGainMeters, units: units)
                    : RunLabFormatting.distanceValue(meters: bucket.distanceMeters, units: units)
            } else {
                val = 0
            }
            result.append(.init(id: cursor.description, date: cursor, value: val, color: color))
            guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    @ViewBuilder
    private var weeklySummary: some View {
        if climb {
            LabReadout("Total climb", value: RunLabFormatting.formatElevation(
                meters: stats.totalEquivalentElevationGainMeters, units: units))
        } else if stats.last7DaysDistanceMeters > 0 {
            let first = LabReadout(
                "Last 7 days",
                value: RunLabFormatting.formatDistance(meters: stats.last7DaysDistanceMeters, units: units)
            )
            let showTotalInstead = abs(stats.last30DaysDistanceMeters - stats.last7DaysDistanceMeters) < 1
                && stats.totalDistanceMeters > stats.last30DaysDistanceMeters + 1
            let second = LabReadout(
                showTotalInstead ? "Total" : "Last 30 days",
                value: RunLabFormatting.formatDistance(
                    meters: showTotalInstead ? stats.totalDistanceMeters : stats.last30DaysDistanceMeters,
                    units: units
                )
            )
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RunLabSpacing.xl) {
                    first
                    second
                }
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    first
                    second
                }
            }
        } else if stats.last30DaysDistanceMeters > 0 {
            let thirtyDay = LabReadout(
                "Last 30 days",
                value: RunLabFormatting.formatDistance(meters: stats.last30DaysDistanceMeters, units: units)
            )
            if abs(stats.totalDistanceMeters - stats.last30DaysDistanceMeters) >= 1 {
                let total = LabReadout(
                    "Total",
                    value: RunLabFormatting.formatDistance(meters: stats.totalDistanceMeters, units: units)
                )
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: RunLabSpacing.xl) {
                        thirtyDay
                        total
                    }
                    VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                        thirtyDay
                        total
                    }
                }
            } else {
                thirtyDay
            }
        } else {
            LabReadout(
                "Total",
                value: RunLabFormatting.formatDistance(meters: stats.totalDistanceMeters, units: units)
            )
        }
    }

    var body: some View {
        let bars = continuousWeeks
        let selectedBar = selectedWeek.flatMap { date in bars.first { $0.date == date } }

        ZStack(alignment: .topLeading) {
            weeklySummary
                .opacity(selectedBar == nil ? 1 : 0)
                .accessibilityHidden(selectedBar != nil)

            if let bar = selectedBar {
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                    let valueText = climb
                        ? String(format: "+%.0f %@", bar.value, unit)
                        : String(format: "%.2f %@", bar.value, unit)
                    LabReadout("Week of \(bar.date.formatted(date: .abbreviated, time: .omitted))", value: valueText)
                        .foregroundStyle(bar.color)
                    Spacer(minLength: 0)
                    Button {
                        selectedWeek = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear selection")
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
        .onChange(of: climb) { selectedWeek = nil }

        TrendBarChart(
            bars: bars,
            unit: unit,
            selectedID: Binding(
                get: { selectedWeek?.description },
                set: { newID in
                    selectedWeek = bars.first { $0.id == newID }?.date
                }
            )
        )
    }
}

// MARK: - VO₂ Max (Connected Dots, Dot-Snapping Hover, Scrollable 3M / 1Y)

private enum TrendHistoryRange: String, CaseIterable, Identifiable {
    case threeMonths = "3M"
    case oneYear = "1Y"

    var id: String { rawValue }

    var windowSeconds: TimeInterval {
        switch self {
        case .threeMonths: 90 * 86400
        case .oneYear: 365 * 86400
        }
    }
}

private struct VO2TrendCardContent: View {
    let indoor: [TrendPoint]
    let outdoor: [TrendPoint]
    let pooled: VO2MaxEstimate?

    @State private var range: TrendHistoryRange = .threeMonths
    @State private var selectedPointID: UUID?

    private var allPoints: [TrendPoint] {
        (indoor + outdoor).sorted { $0.date < $1.date }
    }

    var body: some View {
        let points = allPoints
        let span = points.first.flatMap { first in points.last?.date.timeIntervalSince(first.date) } ?? 0
        let showsRange = span > TrendHistoryRange.threeMonths.windowSeconds
        let activePoint = points.first { $0.id == selectedPointID }

        ZStack(alignment: .topLeading) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: RunLabSpacing.xl) {
                    indoorSummary
                    outdoorSummary
                }
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    indoorSummary
                    outdoorSummary
                }
            }
            .opacity(activePoint == nil ? 1 : 0)
            .accessibilityHidden(activePoint != nil)

            if let point = activePoint {
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                    let dateText = point.date.formatted(.dateTime.month(.abbreviated).day().year())
                    LabReadout("\(point.source) · \(dateText)", value: String(format: "%.1f", point.value))
                        .foregroundStyle(point.color)
                    Spacer(minLength: 0)
                    if let sessionID = point.sessionID {
                        NavigationLink(value: sessionID) {
                            HStack(spacing: 3) {
                                Text("View")
                                Image(systemName: "chevron.right")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(RunLabTheme.tint)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                    }
                    Button {
                        selectedPointID = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear selection")
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)

        if showsRange {
            Picker("Range", selection: $range) {
                ForEach(TrendHistoryRange.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: range) { selectedPointID = nil }
        }

        VO2HistoryChart(
            points: points,
            range: showsRange ? range : .threeMonths,
            selectedPointID: $selectedPointID,
            activePoint: activePoint
        )

        if !outdoor.isEmpty {
            HStack(spacing: RunLabSpacing.md) {
                if !indoor.isEmpty {
                    legendDot(label: "Indoor", color: RunLabTheme.vo2)
                }
                legendDot(label: "Outdoor", color: RunLabTheme.provenanceWatch)
                Spacer(minLength: 0)
                Button {
                    RunLabTheme.openAppleHealth()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "heart.text.square")
                            .foregroundStyle(RunLabTheme.heartRate)
                        Text("Health")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Apple Health")
            }
        }

        if let latest = indoor.last {
            let label = indoor.count == 1
                ? "Latest Indoor Run"
                : "Latest Indoor · \(latest.date.formatted(.dateTime.month(.abbreviated).day()))"
            jumpRow(label, id: latest.id)
        }
    }

    @ViewBuilder
    private var indoorSummary: some View {
        if let pooled {
            LabReadout("Indoor", value: String(format: "%.1f", pooled.vo2MaxMLKgMin))
                .foregroundStyle(RunLabTheme.vo2)
        } else if let latest = indoor.last {
            let date = latest.date.formatted(.dateTime.month(.abbreviated).day())
            LabReadout("Indoor · \(date)", value: String(format: "%.1f", latest.value))
                .foregroundStyle(latest.color)
        }
    }

    @ViewBuilder
    private var outdoorSummary: some View {
        if let latest = outdoor.last {
            let date = latest.date.formatted(.dateTime.month(.abbreviated).day())
            LabReadout("Outdoor · \(date)", value: String(format: "%.1f", latest.value))
                .foregroundStyle(latest.color)
        }
    }

    private func legendDot(label: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }

    private func jumpRow(_ label: String, id: UUID) -> some View {
        VStack(spacing: 0) {
            Divider()
            NavigationLink(value: id) {
                HStack {
                    Text(label)
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .font(.footnote.weight(.medium))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens run details.")
        }
    }
}

// MARK: - Shared Readout & Chart Components

struct LabReadout: View {
    let label: String
    let value: String

    init(_ label: String, value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text(label).font(.caption).foregroundStyle(Color.secondary)
            Text(value).font(.title2.bold().monospacedDigit()).fontDesign(.rounded)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct TrendPoint: Identifiable {
    let id: UUID
    let sessionID: UUID?
    let date: Date
    let value: Double
    let source: String
    let color: Color
}

/// Connected linear VO₂ Max timeline with dot-snapping hover and Apple Health horizontal scroll.
private struct VO2HistoryChart: View {
    let points: [TrendPoint]
    let range: TrendHistoryRange
    @Binding var selectedPointID: UUID?
    let activePoint: TrendPoint?
    @State private var rawSelectedDate: Date?

    private var yDomain: ClosedRange<Double> {
        let values = points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return 30...60 }
        let span = max(8.0, (high - low) * 1.35)
        let start = max(0, (low + high - span) / 2)
        return start...(start + span)
    }

    private var totalSpanSeconds: TimeInterval {
        guard let first = points.first?.date, let last = points.last?.date else { return 0 }
        return max(86400, last.timeIntervalSince(first))
    }

    private var scrollableWindowSeconds: TimeInterval? {
        let window = range.windowSeconds
        return totalSpanSeconds > window ? window : nil
    }

    private var explicitDateTicks: [Date]? {
        let days = min(totalSpanSeconds, range.windowSeconds) / 86400
        guard days < 60,
              points.count >= 2,
              let first = points.first?.date,
              let last = points.last?.date,
              last.timeIntervalSince(first) >= 3 * 86400 else {
            return nil
        }
        let span = last.timeIntervalSince(first)
        let tickCount = span >= 14 * 86400 ? 4 : 3
        let step = span / Double(tickCount - 1)
        return (0..<tickCount).map { idx in
            idx == tickCount - 1 ? last : first.addingTimeInterval(step * Double(idx))
        }
    }

    private var strideDateTicks: AxisMarkValues {
        let days = min(totalSpanSeconds, range.windowSeconds) / 86400
        if days > 180 {
            return .stride(by: .month, count: days > 270 ? 3 : 2)
        }
        if days >= 60 {
            return .stride(by: .month)
        }
        return .stride(by: .day, count: max(1, Int(ceil((days + 4) / 4))))
    }

    private var initialScrollDate: Date {
        guard let window = scrollableWindowSeconds else {
            return points.first?.date ?? Date()
        }
        return xDomain.upperBound.addingTimeInterval(-window)
    }

    private var xDomain: ClosedRange<Date> {
        guard let first = points.first?.date, let last = points.last?.date else {
            let now = Date()
            return now.addingTimeInterval(-86400)...now
        }
        let span = min(totalSpanSeconds, range.windowSeconds)
        let pad = max(2 * 86400, span * 0.06)
        return first.addingTimeInterval(-pad)...last.addingTimeInterval(pad)
    }

    var body: some View {
        let bounds = yDomain

        let baseChart = Chart {
            ForEach(points) { point in
                AreaMark(
                    x: .value("Date", point.date),
                    yStart: .value("Base", bounds.lowerBound),
                    yEnd: .value("VO2", point.value)
                )
                .interpolationMethod(.linear)
                .foregroundStyle(
                    LinearGradient(
                        colors: [RunLabTheme.vo2.opacity(0.11), RunLabTheme.vo2.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .accessibilityHidden(true)

                LineMark(
                    x: .value("Date", point.date),
                    y: .value("VO2", point.value)
                )
                .interpolationMethod(.linear)
                .foregroundStyle(Color.primary.opacity(0.60))
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }

            ForEach(points) { point in
                let isSelected = activePoint?.id == point.id
                if !isSelected {
                    PointMark(
                        x: .value("Date", point.date),
                        y: .value("VO2", point.value)
                    )
                    .foregroundStyle(RunLabTheme.surfacePrimary)
                    .symbolSize(58)
                    .accessibilityHidden(true)
                }
                PointMark(
                    x: .value("Date", point.date),
                    y: .value("VO2", point.value)
                )
                .foregroundStyle(point.color)
                .symbolSize(isSelected ? 64 : 34)
                .accessibilityLabel("\(point.source), \(point.date.formatted(date: .abbreviated, time: .omitted)), \(String(format: "%.1f", point.value))")
            }

            if let point = activePoint {
                RuleMark(x: .value("Date", point.date))
                    .foregroundStyle(point.color.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1.25))

                PointMark(
                    x: .value("Date", point.date),
                    y: .value("VO2", point.value)
                )
                .foregroundStyle(point.color.opacity(0.30))
                .symbolSize(170)

                PointMark(
                    x: .value("Date", point.date),
                    y: .value("VO2", point.value)
                )
                .foregroundStyle(RunLabTheme.surfacePrimary)
                .symbolSize(82)

                PointMark(
                    x: .value("Date", point.date),
                    y: .value("VO2", point.value)
                )
                .foregroundStyle(point.color)
                .symbolSize(46)
            }
        }
        .chartYScale(domain: bounds)
        .chartPlotStyle { plotArea in
            plotArea.clipped()
        }
        .chartXAxis {
            let fmt: Date.FormatStyle = min(totalSpanSeconds, range.windowSeconds) > 180 * 86400
                ? .dateTime.month(.abbreviated)
                : .dateTime.month(.abbreviated).day()
            if let explicitDates = explicitDateTicks {
                AxisMarks(values: explicitDates) {
                    AxisValueLabel(format: fmt)
                        .font(.caption2)
                        .foregroundStyle(Color.secondary)
                }
            } else {
                AxisMarks(values: strideDateTicks) {
                    AxisValueLabel(format: fmt)
                        .font(.caption2)
                        .foregroundStyle(Color.secondary)
                }
            }
        }
        .trendAxes()
        .sensoryFeedback(.selection, trigger: selectedPointID) { _, new in new != nil }
        .accessibilityLabel("VO₂ Max history, \(points.count) readings")

        if let window = scrollableWindowSeconds {
            baseChart
                .chartXScale(domain: xDomain)
                .chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: window)
                .chartScrollPosition(initialX: initialScrollDate)
                .chartXSelection(value: $rawSelectedDate)
                .onChange(of: rawSelectedDate) { _, newDate in
                    guard let newDate else { return }
                    selectNearestDot(for: newDate, toggleSame: false)
                }
                .onChange(of: selectedPointID) { _, newID in
                    if newID == nil && rawSelectedDate != nil {
                        rawSelectedDate = nil
                    }
                }
                .onChange(of: range) { _, _ in
                    rawSelectedDate = nil
                }
                .id(range)
        } else {
            baseChart
                .chartXScale(domain: xDomain, range: .plotDimension(startPadding: 10, endPadding: 10))
                .chartGesture { proxy in
                    SpatialTapGesture()
                        .onEnded { tap in
                            selectNearestDot(at: tap.location.x, proxy: proxy, toggleSame: true)
                        }
                        .exclusively(
                            before: LongPressGesture(minimumDuration: 0.20)
                                .sequenced(before: DragGesture(minimumDistance: 0))
                                .onChanged { value in
                                    guard case let .second(true, drag?) = value else { return }
                                    selectNearestDot(at: drag.location.x, proxy: proxy, toggleSame: false)
                                }
                        )
                }
                .id(range)
        }
    }

    private func selectNearestDot(at x: CGFloat, proxy: ChartProxy, toggleSame: Bool) {
        guard let date = proxy.value(atX: x, as: Date.self) else { return }
        selectNearestDot(for: date, toggleSame: toggleSame)
    }

    private func selectNearestDot(for date: Date, toggleSame: Bool) {
        guard !points.isEmpty else { return }
        var low = 0
        var high = points.count - 1
        while low < high {
            let mid = (low + high) / 2
            if points[mid].date < date {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let nearest: TrendPoint
        if low > 0 && abs(points[low - 1].date.timeIntervalSince(date)) <= abs(points[low].date.timeIntervalSince(date)) {
            nearest = points[low - 1]
        } else {
            nearest = points[low]
        }
        if toggleSame && selectedPointID == nearest.id {
            selectedPointID = nil
        } else if selectedPointID != nearest.id {
            selectedPointID = nearest.id
        }
    }
}

private struct TrendBarChart: View {
    struct Bar: Identifiable {
        let id: String
        let date: Date
        let value: Double
        let color: Color
    }

    let bars: [Bar]
    let unit: String
    @Binding var selectedID: String?
    @State private var rawSelectedSlot: Double?

    private var domain: ClosedRange<Double> {
        let high = max(0, bars.map(\.value).max() ?? 0)
        return 0...max(1, high * 1.15)
    }

    private let visibleCount: Double = 12.0

    private var isScrollable: Bool {
        Double(bars.count) > visibleCount
    }

    private var slotCount: Int {
        bars.count
    }

    private var xAxisTicks: [Double] {
        guard !bars.isEmpty else { return [] }
        if bars.count == 1 { return [0] }
        if isScrollable {
            let strideStep = max(1, Int(ceil(visibleCount / 3.0)))
            var ticks = stride(from: 0, to: bars.count, by: strideStep).map(Double.init)
            let last = Double(bars.count - 1)
            if let prev = ticks.last, last - prev >= 2 {
                ticks.append(last)
            } else if ticks.last != last {
                ticks[ticks.count - 1] = last
            }
            return ticks
        }
        let targetCount = bars.count >= 8 ? 4 : min(3, bars.count)
        if targetCount <= 1 { return [0] }
        let lastIndex = bars.count - 1
        var indices: [Int] = []
        for step in 0..<targetCount {
            let idx = Int((Double(step * lastIndex) / Double(targetCount - 1)).rounded())
            if indices.last != idx {
                indices.append(idx)
            }
        }
        if indices.last != lastIndex {
            indices.append(lastIndex)
        }
        return indices.map(Double.init)
    }

    private func description(_ bar: Bar) -> String {
        let date = bar.date.formatted(date: .abbreviated, time: .omitted)
        let value = String(format: "%.2f", bar.value)
        return "Week of \(date) · \(value) \(unit)"
    }

    var body: some View {
        let lastSlot = Double(max(slotCount - 1, 0))
        let halfWidth = 0.34

        let chart = Chart {
            ForEach(bars.indices, id: \.self) { index in
                let bar = bars[index]
                if bar.value > 0 {
                    let slot = Double(index)
                    let isSelected = selectedID == bar.id
                    let dimmed = selectedID != nil && !isSelected
                    RectangleMark(
                        xStart: .value("Start", slot - halfWidth),
                        xEnd: .value("End", slot + halfWidth),
                        yStart: .value(unit, 0.0),
                        yEnd: .value(unit, bar.value)
                    )
                    .foregroundStyle(LinearGradient(
                        colors: [
                            bar.color.opacity(dimmed ? 0.3 : 1.0),
                            bar.color.opacity(dimmed ? 0.15 : 0.55)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .cornerRadius(6)
                    .accessibilityLabel(description(bar))
                }
            }
        }
        .chartXScale(domain: -0.5...(lastSlot + 0.5))
        .chartYScale(domain: domain)
        .chartXAxis {
            AxisMarks(values: xAxisTicks) { tick in
                AxisValueLabel {
                    if let value = tick.as(Double.self) {
                        let idx = Int(value.rounded())
                        if bars.indices.contains(idx) {
                            Text(bars[idx].date, format: .dateTime.month(.abbreviated).day())
                                .font(.caption2)
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .trendAxes()
        .sensoryFeedback(.selection, trigger: selectedID)
        .accessibilityLabel("Weekly totals, \(bars.count) weeks")

        if isScrollable {
            chart
                .chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: visibleCount)
                .chartScrollPosition(initialX: max(-0.5, lastSlot + 0.5 - visibleCount))
                .chartXSelection(value: $rawSelectedSlot)
                .onChange(of: rawSelectedSlot) { _, newSlot in
                    guard let newSlot else { return }
                    selectBar(atSlot: newSlot, toggleSame: false)
                }
                .onChange(of: selectedID) { _, newID in
                    if newID == nil && rawSelectedSlot != nil {
                        rawSelectedSlot = nil
                    }
                }
        } else {
            chart
                .chartGesture { proxy in
                    SpatialTapGesture()
                        .onEnded { tap in
                            selectBar(at: tap.location.x, proxy: proxy, toggleSame: true)
                        }
                        .exclusively(
                            before: LongPressGesture(minimumDuration: 0.20)
                                .sequenced(before: DragGesture(minimumDistance: 0))
                                .onChanged { value in
                                    guard case let .second(true, drag?) = value else { return }
                                    selectBar(at: drag.location.x, proxy: proxy, toggleSame: false)
                                }
                        )
                }
        }
    }

    private func selectBar(at x: CGFloat, proxy: ChartProxy, toggleSame: Bool) {
        guard let xVal = proxy.value(atX: x, as: Double.self) else { return }
        selectBar(atSlot: xVal, toggleSame: toggleSame)
    }

    private func selectBar(atSlot xVal: Double, toggleSame: Bool) {
        let idx = Int(xVal.rounded())
        guard bars.indices.contains(idx),
              abs(Double(idx) - xVal) <= (toggleSame ? 0.55 : 0.75),
              bars[idx].value > 0 else {
            selectedID = nil
            return
        }
        let tappedID = bars[idx].id
        if toggleSame && selectedID == tappedID {
            selectedID = nil
        } else if selectedID != tappedID {
            selectedID = tappedID
        }
    }
}

private extension View {
    func trendAxes() -> some View {
        chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                AxisValueLabel()
                    .font(.caption2)
                    .foregroundStyle(Color.secondary)
            }
        }
        .frame(height: 184)
    }
}
