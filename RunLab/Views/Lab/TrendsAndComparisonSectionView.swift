import Charts
import RunLabCore
import SwiftUI

struct TrendsAndComparisonSectionView: View {
    @Bindable var appStore: RunLabAppStore
    let onSelectSession: (UUID) -> Void

    @State private var showClimb = false

    private var units: UnitPreference { appStore.preferences.units }

    var body: some View {
        let stats = appStore.runningStats
        let buckets = stats.weeklyBuckets
        let hasDistance = buckets.contains { $0.distanceMeters > 0 }
        let hasClimb = buckets.contains { $0.elevationGainMeters > 0 }
        let sessions = appStore.activeSessions.reversed()
        let indoor = sessions.compactMap { session -> TrendPoint? in
            guard let estimate = appStore.analysis(for: session.id)?.vo2Max.value
                ?? VO2MaxEstimator.estimateSingleRun(session: session, profile: appStore.activeProfile).value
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
                source: "Outdoor Watch",
                color: RunLabTheme.provenanceWatch
            )
        }
        let drift = sessions.compactMap { session -> TrendPoint? in
            guard let metric = appStore.analysis(for: session.id)?.cardiacDrift.value else { return nil }
            return TrendPoint(
                id: session.id,
                sessionID: session.id,
                date: session.startDate,
                value: metric.driftPercent,
                source: "Cardiac drift",
                color: RunLabTheme.heartRate
            )
        }

        VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
            if hasDistance || hasClimb {
                let climb = hasClimb && (showClimb || !hasDistance)
                section(climb ? "Weekly Climb" : "Weekly Distance") {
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
            }

            if !indoor.isEmpty || !outdoor.isEmpty {
                section("VO₂ Max") {
                    VO2TrendCardContent(
                        indoor: indoor,
                        outdoor: outdoor,
                        pooled: appStore.longitudinalVO2Max.value
                    )
                }
            }

            if !drift.isEmpty {
                section("Cardiac Drift") {
                    DriftTrendCardContent(points: drift)
                }
            }

            if !hasDistance && !hasClimb && indoor.isEmpty && outdoor.isEmpty && drift.isEmpty {
                ContentUnavailableView("No Trends Yet", systemImage: "chart.xyaxis.line",
                                       description: Text("Add a run with distance or heart rate data."))
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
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

// MARK: - Weekly Distance / Climb (Scrollable + Tappable)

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
        guard let first = buckets.first?.weekStart, let last = buckets.last?.weekStart else { return [] }
        let byWeek = Dictionary(uniqueKeysWithValues: buckets.map { ($0.weekStart, $0) })
        var calendar = Calendar(identifier: .iso8601)
        calendar.firstWeekday = 2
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
            result.append(.init(id: cursor.description, sessionID: nil, date: cursor, value: val, color: color))
            guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    var body: some View {
        let bars = continuousWeeks
        let selectedBar = selectedWeek.flatMap { date in bars.first { $0.date == date } }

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
        } else if climb {
            LabReadout("Total climb", value: RunLabFormatting.formatElevation(
                meters: stats.totalEquivalentElevationGainMeters, units: units))
        } else {
            let week = RunLabFormatting.formatDistance(meters: stats.last7DaysDistanceMeters, units: units)
            let month = RunLabFormatting.formatDistance(meters: stats.last30DaysDistanceMeters, units: units)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RunLabSpacing.xl) {
                    LabReadout("Last 7 days", value: week)
                    LabReadout("Last 30 days", value: month)
                }
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    LabReadout("Last 7 days", value: week)
                    LabReadout("Last 30 days", value: month)
                }
            }
        }

        TrendBarChart(
            bars: bars,
            unit: unit,
            weekly: true,
            selectedID: Binding(
                get: { selectedWeek?.description },
                set: { newID in
                    selectedWeek = bars.first { $0.id == newID }?.date
                }
            )
        )
        .onChange(of: climb) {
            selectedWeek = nil
        }
    }
}

// MARK: - VO₂ Max History (Full Apple Health + Indoor, Scrollable 3M / 1Y / All + Tappable)

private enum TrendHistoryRange: String, CaseIterable, Identifiable {
    case threeMonths = "3M"
    case oneYear = "1Y"
    case all = "All"

    var id: String { rawValue }

    var windowSeconds: TimeInterval? {
        switch self {
        case .threeMonths: 90 * 86400
        case .oneYear: 365 * 86400
        case .all: nil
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

    private var totalSpanSeconds: TimeInterval {
        guard let first = allPoints.first?.date, let last = allPoints.last?.date else { return 0 }
        return last.timeIntervalSince(first)
    }

    private var selectedPoint: TrendPoint? {
        guard let id = selectedPointID else { return nil }
        return allPoints.first { $0.id == id }
    }

    var body: some View {
        let points = allPoints

        if let point = selectedPoint {
            HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                let date = point.date.formatted(date: .abbreviated, time: .omitted)
                LabReadout("\(point.source) · \(date)", value: String(format: "%.1f mL/kg/min", point.value))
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
        } else {
            let indoorHeader = Group {
                if let pooled {
                    VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                        LabReadout("Indoor", value: String(format: "%.1f mL/kg/min", pooled.vo2MaxMLKgMin))
                            .foregroundStyle(RunLabTheme.vo2)
                            .accessibilityValue(String(format: "%.1f mL/kg/min, interval %.1f to %.1f",
                                                       pooled.vo2MaxMLKgMin, pooled.lowerBoundMLKgMin, pooled.upperBoundMLKgMin))
                        if pooled.isTeenExploratory {
                            Text("Exploratory under 18").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else if let latest = indoor.last {
                    latestReadout("Indoor", point: latest)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: RunLabSpacing.xl) {
                    indoorHeader
                    if let latest = outdoor.last {
                        latestReadout("Outdoor", point: latest)
                    }
                }
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    indoorHeader
                    if let latest = outdoor.last {
                        latestReadout("Outdoor", point: latest)
                    }
                }
            }
        }

        if totalSpanSeconds > 45 * 86400 {
            Picker("Range", selection: $range) {
                ForEach(TrendHistoryRange.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
        }

        TrendLineChart(
            points: points,
            unit: "mL/kg/min",
            minimumSpan: 8,
            decimals: 1,
            range: totalSpanSeconds > 45 * 86400 ? range : .all,
            selectedID: $selectedPointID
        )

        if !indoor.isEmpty && !outdoor.isEmpty {
            HStack(spacing: RunLabSpacing.md) {
                legendItem(label: "Indoor", color: RunLabTheme.vo2, dashed: false)
                legendItem(label: "Outdoor Watch", color: RunLabTheme.provenanceWatch, dashed: true)
            }
            .accessibilityHidden(true)
        }

        if !outdoor.isEmpty {
            Button("Open Apple Health") {
                RunLabTheme.openAppleHealth()
            }
            .font(.footnote.weight(.medium))
            .frame(minHeight: 44)
        }

        if let latest = indoor.last {
            jumpRow("Latest · \(latest.date.formatted(.dateTime.month(.abbreviated).day()))", id: latest.id)
        }
    }

    private func latestReadout(_ label: String, point: TrendPoint) -> some View {
        let date = point.date.formatted(date: .abbreviated, time: .omitted)
        return LabReadout("\(label) · \(date)", value: String(format: "%.1f mL/kg/min", point.value))
            .foregroundStyle(point.color)
    }

    private func legendItem(label: String, color: Color, dashed: Bool) -> some View {
        HStack(spacing: 5) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1))
                path.addLine(to: CGPoint(x: 18, y: 1))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: dashed ? [4, 3] : []))
            .frame(width: 18, height: 2)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func jumpRow(_ label: String, id: UUID) -> some View {
        VStack(spacing: 0) {
            Divider()
            NavigationLink(value: id) {
                HStack {
                    Text(label)
                    Spacer()
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
                .font(.footnote.weight(.medium))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityHint("Opens workout detail.")
        }
    }
}

// MARK: - Cardiac Drift (Scrollable + Tappable)

private struct DriftTrendCardContent: View {
    let points: [TrendPoint]
    @State private var selectedID: String?

    var body: some View {
        let bars = points.map {
            TrendBarChart.Bar(id: $0.id.uuidString, sessionID: $0.sessionID, date: $0.date, value: $0.value, color: $0.color)
        }
        let selected = selectedID.flatMap { id in bars.first { $0.id == id } }

        if let bar = selected {
            HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                let date = bar.date.formatted(date: .abbreviated, time: .omitted)
                LabReadout("Drift · \(date)", value: String(format: "%+.1f%%", bar.value))
                    .foregroundStyle(bar.color)
                Spacer(minLength: 0)
                if let sessionID = bar.sessionID {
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
                    selectedID = nil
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
        } else if let latest = points.last {
            let date = latest.date.formatted(date: .abbreviated, time: .omitted)
            LabReadout("Latest · \(date)", value: String(format: "%+.1f%%", latest.value))
                .foregroundStyle(latest.color)
        }

        TrendBarChart(bars: bars, unit: "%", weekly: false, selectedID: $selectedID)

        if let latest = points.last {
            VStack(spacing: 0) {
                Divider()
                NavigationLink(value: latest.id) {
                    HStack {
                        Text("Latest · \(latest.date.formatted(.dateTime.month(.abbreviated).day()))")
                        Spacer()
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .font(.footnote.weight(.medium))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Opens workout detail.")
            }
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

private struct TrendLineChart: View {
    let points: [TrendPoint]
    let unit: String
    let minimumSpan: Double
    let decimals: Int
    let range: TrendHistoryRange
    @Binding var selectedID: UUID?

    private var yDomain: ClosedRange<Double> {
        let values = points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return 0...minimumSpan }
        let span = max(minimumSpan, (high - low) * 1.3)
        let start = max(0, (low + high - span) / 2)
        return start...(start + span)
    }

    private var totalSpanSeconds: TimeInterval {
        guard let first = points.first?.date, let last = points.last?.date else { return 0 }
        return max(86400, last.timeIntervalSince(first))
    }

    private var scrollableWindowSeconds: TimeInterval? {
        guard let window = range.windowSeconds, totalSpanSeconds > window else { return nil }
        return window
    }

    private var initialScrollDate: Date {
        guard let last = points.last?.date, let window = scrollableWindowSeconds else {
            return points.first?.date ?? Date()
        }
        return last.addingTimeInterval(-window * 0.92)
    }

    private var xDomain: ClosedRange<Date> {
        guard let first = points.first?.date, let last = points.last?.date else {
            let now = Date()
            return now.addingTimeInterval(-86400)...now
        }
        let span = last.timeIntervalSince(first)
        let pad = max(86400, span * 0.06)
        return first.addingTimeInterval(-pad)...last.addingTimeInterval(pad)
    }

    private func description(_ point: TrendPoint) -> String {
        let date = point.date.formatted(date: .abbreviated, time: .shortened)
        return "\(point.source) · \(date) · \(String(format: "%.*f", decimals, point.value)) \(unit)"
    }

    var body: some View {
        let bounds = yDomain
        let latest = Dictionary(grouping: points, by: \.source).compactMapValues { $0.last?.id }
        let selected = selectedID.flatMap { id in points.first { $0.id == id } }
        let visibleSpan = scrollableWindowSeconds ?? max(86400, xDomain.upperBound.timeIntervalSince(xDomain.lowerBound))
        let ySpan = max(1, bounds.upperBound - bounds.lowerBound)
        let showDots = points.count <= 45

        let baseChart = Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Date", point.date),
                         yStart: .value(unit, bounds.lowerBound), yEnd: .value(unit, point.value),
                         series: .value("Source", point.source))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(LinearGradient(colors: [point.color.opacity(0.24), point.color.opacity(0)],
                                                     startPoint: .top, endPoint: .bottom))
                    .accessibilityHidden(true)
                LineMark(x: .value("Date", point.date), y: .value(unit, point.value),
                         series: .value("Source", point.source))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(point.color)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round,
                                           dash: point.source == "Outdoor Watch" ? [6, 4] : []))
                    .accessibilityLabel(description(point))
                if showDots || latest[point.source] == point.id {
                    PointMark(x: .value("Date", point.date), y: .value(unit, point.value))
                        .foregroundStyle(point.color)
                        .symbol(point.source == "Outdoor Watch" ? BasicChartSymbolShape.diamond : .circle)
                        .symbolSize(latest[point.source] == point.id ? 54 : 26)
                        .accessibilityHidden(true)
                }
            }
            if let point = selected {
                RuleMark(x: .value("Date", point.date))
                    .foregroundStyle(Color.primary.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1.25))
                    .annotation(
                        position: .top,
                        spacing: 6,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                    ) {
                        VStack(spacing: 1) {
                            Text(String(format: "%.*f", decimals, point.value))
                                .font(.caption.bold().monospacedDigit())
                                .fontDesign(.rounded)
                                .foregroundStyle(point.color)
                            Text(point.date.formatted(.dateTime.month(.abbreviated).day()))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RunLabTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
                    }
                PointMark(x: .value("Date", point.date), y: .value(unit, point.value))
                    .foregroundStyle(point.color.opacity(0.28))
                    .symbolSize(150)
                PointMark(x: .value("Date", point.date), y: .value(unit, point.value))
                    .foregroundStyle(RunLabTheme.surfacePrimary)
                    .symbolSize(76)
                PointMark(x: .value("Date", point.date), y: .value(unit, point.value))
                    .foregroundStyle(point.color)
                    .symbolSize(42)
            }
        }
        .chartYScale(domain: bounds)
        .chartYAxisLabel(unit)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisValueLabel(format: range == .all && totalSpanSeconds > 300 * 86400
                               ? .dateTime.month(.abbreviated).year(.twoDigits)
                               : .dateTime.month(.abbreviated).day())
                    .font(.caption2).foregroundStyle(Color.secondary)
            }
        }
        .trendAxes()
        .chartGesture { proxy in
            SpatialTapGesture()
                .onEnded { tap in
                    selectNearest(at: tap.location, proxy: proxy, visibleSpan: visibleSpan, ySpan: ySpan, toggleSame: true)
                }
                .exclusively(before:
                    LongPressGesture(minimumDuration: 0.25)
                        .sequenced(before: DragGesture(minimumDistance: 0))
                        .onChanged { value in
                            guard case let .second(true, drag) = value, let loc = drag?.location else { return }
                            selectNearest(at: loc, proxy: proxy, visibleSpan: visibleSpan, ySpan: ySpan, toggleSame: false)
                        }
                )
        }
        .sensoryFeedback(.selection, trigger: selectedID)
        .accessibilityLabel("Trend, \(points.count) measurements in \(unit)")

        if let window = scrollableWindowSeconds {
            baseChart
                .chartXScale(domain: xDomain)
                .chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: window)
                .chartScrollPosition(initialX: initialScrollDate)
                .id(range)
        } else {
            baseChart
                .chartXScale(domain: xDomain, range: .plotDimension(padding: 6))
                .id(range)
        }
    }

    private func selectNearest(
        at location: CGPoint,
        proxy: ChartProxy,
        visibleSpan: TimeInterval,
        ySpan: Double,
        toggleSame: Bool
    ) {
        guard let tapDate = proxy.value(atX: location.x, as: Date.self) else { return }
        let tapValue = proxy.value(atY: location.y, as: Double.self)
        var best: (id: UUID, dist: Double)?
        for point in points {
            let dx = abs(point.date.timeIntervalSince(tapDate)) / max(1, visibleSpan)
            let dy = tapValue.map { abs(point.value - $0) / ySpan } ?? 0
            let dist = toggleSame ? hypot(dx, dy * 0.6) : dx
            if best == nil || dist < best!.dist {
                best = (point.id, dist)
            }
        }
        if let hit = best, hit.dist <= (toggleSame ? 0.18 : 0.35) {
            if toggleSame && selectedID == hit.id {
                selectedID = nil
            } else {
                selectedID = hit.id
            }
        } else if toggleSame {
            selectedID = nil
        }
    }
}

private struct TrendBarChart: View {
    struct Bar: Identifiable {
        let id: String
        let sessionID: UUID?
        let date: Date
        let value: Double
        let color: Color
    }

    let bars: [Bar]
    let unit: String
    let weekly: Bool
    @Binding var selectedID: String?

    private var domain: ClosedRange<Double> {
        let values = bars.map(\.value)
        let low = min(0, values.min() ?? 0)
        let high = max(0, values.max() ?? 0)
        if weekly { return 0...max(1, high * 1.15) }
        let padding = max(0.8, (high - low) * 0.15)
        return (low - padding)...(high + padding)
    }

    private var visibleCount: Double {
        weekly ? 12.0 : 10.0
    }

    private var isScrollable: Bool {
        Double(bars.count) > visibleCount
    }

    private func description(_ bar: Bar) -> String {
        let date = bar.date.formatted(date: .abbreviated, time: weekly ? .omitted : .shortened)
        let value = String(format: weekly ? "%.2f" : "%+.1f", bar.value)
        return "\(weekly ? "Week of " : "")\(date) · \(value) \(unit)"
    }

    var body: some View {
        let lastIndex = Double(max(0, bars.count - 1))
        let halfWidth = isScrollable ? 0.34 : min(0.36, 0.085 * (lastIndex + 1))

        let chart = Chart {
            if !weekly {
                RuleMark(y: .value("Zero", 0)).foregroundStyle(Color.primary.opacity(0.06))
                    .accessibilityHidden(true)
            }
            ForEach(bars.indices, id: \.self) { index in
                let bar = bars[index]
                let isSelected = selectedID == bar.id
                let dimmed = selectedID != nil && !isSelected
                RectangleMark(
                    xStart: .value("Start", Double(index) - halfWidth),
                    xEnd: .value("End", Double(index) + halfWidth),
                    yStart: .value(unit, 0.0),
                    yEnd: .value(unit, bar.value)
                )
                .foregroundStyle(LinearGradient(
                    colors: [
                        bar.color.opacity(dimmed ? 0.3 : 1.0),
                        bar.color.opacity(dimmed ? 0.15 : 0.55)
                    ],
                    startPoint: bar.value < 0 ? .bottom : .top,
                    endPoint: bar.value < 0 ? .top : .bottom
                ))
                .cornerRadius(6)
                .accessibilityLabel(description(bar))
            }
        }
        .chartXScale(domain: -0.5...(lastIndex + 0.5))
        .chartYScale(domain: domain)
        .chartYAxisLabel(unit)
        .chartXAxis {
            let strideStep = max(1, Int(ceil(Double(min(bars.count, Int(visibleCount))) / 3.0)))
            let ticks = stride(from: 0, to: bars.count, by: strideStep).map(Double.init)
            AxisMarks(values: ticks) { tick in
                AxisValueLabel {
                    if let value = tick.as(Double.self) {
                        let idx = Int(value.rounded())
                        if bars.indices.contains(idx) {
                            Text(bars[idx].date, format: .dateTime.month(.abbreviated).day())
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .trendAxes()
        .chartGesture { proxy in
            SpatialTapGesture()
                .onEnded { tap in
                    selectBar(at: tap.location.x, proxy: proxy, toggleSame: true)
                }
                .exclusively(before:
                    LongPressGesture(minimumDuration: 0.25)
                        .sequenced(before: DragGesture(minimumDistance: 0))
                        .onChanged { value in
                            guard case let .second(true, drag) = value, let loc = drag?.location else { return }
                            selectBar(at: loc.x, proxy: proxy, toggleSame: false)
                        }
                )
        }
        .sensoryFeedback(.selection, trigger: selectedID)
        .accessibilityLabel(weekly ? "Weekly totals, \(bars.count) weeks" : "Cardiac drift, \(bars.count) runs")

        if isScrollable {
            chart
                .chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: visibleCount)
                .chartScrollPosition(initialX: max(-0.5, lastIndex + 0.5 - visibleCount))
        } else {
            chart
        }
    }

    private func selectBar(at x: CGFloat, proxy: ChartProxy, toggleSame: Bool) {
        guard let xVal = proxy.value(atX: x, as: Double.self) else { return }
        let idx = Int(xVal.rounded())
        guard bars.indices.contains(idx), abs(Double(idx) - xVal) <= (toggleSame ? 0.55 : 0.75) else {
            if toggleSame { selectedID = nil }
            return
        }
        let tappedID = bars[idx].id
        if toggleSame && selectedID == tappedID {
            selectedID = nil
        } else {
            selectedID = tappedID
        }
    }
}

private extension View {
    func trendAxes() -> some View {
        chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                AxisValueLabel().font(.caption2).foregroundStyle(Color.secondary)
            }
        }
        .frame(height: 184)
    }
}
