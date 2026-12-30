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
            guard let estimate = appStore.analysis(for: session.id)?.vo2Max.value else { return nil }
            return TrendPoint(session, value: estimate.vo2MaxMLKgMin, source: "Indoor", color: RunLabTheme.vo2)
        }
        let outdoor = appStore.activeOutdoorVO2Samples.reversed().map {
            TrendPoint(id: $0.id, date: $0.date, value: $0.vo2MaxMLKgMin,
                       source: "Outdoor Watch", color: RunLabTheme.provenanceWatch)
        }
        let efficiency = sessions.compactMap { session -> TrendPoint? in
            guard let metric = appStore.analysis(for: session.id)?.efficiency.value else { return nil }
            return TrendPoint(session, value: metric.metersPerBeat, source: "Efficiency", color: RunLabTheme.speed)
        }
        let drift = sessions.compactMap { session -> TrendPoint? in
            guard let metric = appStore.analysis(for: session.id)?.cardiacDrift.value else { return nil }
            return TrendPoint(session, value: metric.driftPercent, source: "Cardiac drift", color: RunLabTheme.heartRate)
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
                    if climb {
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
                    weeklyChart(buckets, climb: climb)
                }
            }

            if !indoor.isEmpty || !outdoor.isEmpty {
                section("VO₂ Max") {
                    if let pooled = appStore.longitudinalVO2Max.value {
                        LabReadout("Pooled indoor estimate", value: String(format: "%.1f mL/kg/min", pooled.vo2MaxMLKgMin))
                            .foregroundStyle(RunLabTheme.vo2)
                            .accessibilityValue(String(format: "%.1f mL/kg/min, interval %.1f to %.1f",
                                                       pooled.vo2MaxMLKgMin, pooled.lowerBoundMLKgMin, pooled.upperBoundMLKgMin))
                        if pooled.isTeenExploratory {
                            Text("Exploratory under 18").font(.caption).foregroundStyle(.secondary)
                        }
                    } else if let latest = indoor.last {
                        latestReadout("Latest indoor estimate", point: latest)
                    }
                    if let latest = outdoor.last {
                        latestReadout("Latest outdoor Apple Watch", point: latest)
                    }
                    TrendLineChart(points: indoor + outdoor, unit: "mL/kg/min", minimumSpan: 8, decimals: 1)
                    if let latest = indoor.last { jumpRow("Latest indoor run", id: latest.id) }
                }
            }

            if let latest = efficiency.last {
                section("Efficiency") {
                    latestReadout("Latest efficiency", point: latest, format: "%.2f m/beat")
                    TrendLineChart(points: efficiency, unit: "m/beat", minimumSpan: 0.12, decimals: 2)
                    jumpRow("Latest efficiency run", id: latest.id)
                }
            }

            if let latest = drift.last {
                section("Cardiac Drift") {
                    latestReadout("Latest drift", point: latest, format: "%+.1f%%")
                    TrendBarChart(bars: drift.map { .init(date: $0.date, value: $0.value, color: $0.color) }, unit: "%", weekly: false)
                    jumpRow("Latest drift run", id: latest.id)
                }
            }

            if !hasDistance && !hasClimb && indoor.isEmpty && outdoor.isEmpty && efficiency.isEmpty && drift.isEmpty {
                ContentUnavailableView("No Trends Yet", systemImage: "chart.xyaxis.line",
                                       description: Text("Add an indoor run with distance or heart rate data."))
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

    private func weeklyChart(_ buckets: [WeeklyVolumeBucket], climb: Bool) -> some View {
        let points = buckets.map { bucket in
            TrendBarChart.Bar(
                date: bucket.weekStart,
                value: climb
                    ? RunLabFormatting.elevationValue(meters: bucket.elevationGainMeters, units: units)
                    : RunLabFormatting.distanceValue(meters: bucket.distanceMeters, units: units),
                color: climb ? RunLabTheme.incline : RunLabTheme.speed
            )
        }
        return TrendBarChart(bars: points, unit: climb ? units.elevationUnitShort : units.distanceUnitShort, weekly: true)
    }

    private func latestReadout(_ label: String, point: TrendPoint, format: String = "%.1f mL/kg/min") -> some View {
        let date = point.date.formatted(date: .abbreviated, time: .omitted)
        return LabReadout("\(label) · \(date)", value: String(format: format, point.value))
            .foregroundStyle(point.color)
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
    let date: Date
    let value: Double
    let source: String
    let color: Color
}

private extension TrendPoint {
    init(_ session: MatchedRunSession, value: Double, source: String, color: Color) {
        self.init(id: session.id, date: session.startDate, value: value, source: source, color: color)
    }
}

private struct TrendLineChart: View {
    let points: [TrendPoint]
    let unit: String
    let minimumSpan: Double
    let decimals: Int

    private var domain: ClosedRange<Double> {
        let values = points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return 0...minimumSpan }
        let span = max(minimumSpan, (high - low) * 1.3)
        let start = max(0, (low + high - span) / 2)
        return start...(start + span)
    }

    private func description(_ point: TrendPoint) -> String {
        let date = point.date.formatted(date: .abbreviated, time: .shortened)
        return "\(point.source) · \(date) · \(String(format: "%.*f", decimals, point.value)) \(unit)"
    }

    var body: some View {
        let bounds = domain
        let latest = Dictionary(grouping: points, by: \.source).compactMapValues { $0.last?.id }
        Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Date", point.date),
                         yStart: .value(unit, bounds.lowerBound), yEnd: .value(unit, point.value),
                         series: .value("Source", point.source))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(LinearGradient(colors: [point.color.opacity(0.26), point.color.opacity(0)],
                                                     startPoint: .top, endPoint: .bottom))
                    .accessibilityHidden(true)
                LineMark(x: .value("Date", point.date), y: .value(unit, point.value),
                         series: .value("Source", point.source))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(point.color)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round,
                                           dash: point.source == "Outdoor Watch" ? [6, 4] : []))
                    .accessibilityLabel(description(point))
                if latest[point.source] == point.id {
                    PointMark(x: .value("Date", point.date), y: .value(unit, point.value))
                        .foregroundStyle(point.color)
                        .symbol(point.source == "Outdoor Watch" ? BasicChartSymbolShape.diamond : .circle)
                        .symbolSize(58)
                        .accessibilityHidden(true)
                }
            }
        }
        .chartXScale(range: .plotDimension(padding: 6))
        .chartYScale(domain: bounds)
        .chartYAxisLabel(unit)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) {
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                    .font(.caption2).foregroundStyle(Color.secondary)
            }
        }
        .trendAxes()
        .accessibilityLabel("Trend, \(points.count) measurements in \(unit)")
    }
}

private struct TrendBarChart: View {
    struct Bar {
        let date: Date
        let value: Double
        let color: Color
    }

    let bars: [Bar]
    let unit: String
    let weekly: Bool

    private var domain: ClosedRange<Double> {
        let values = bars.map(\.value)
        let low = min(0, values.min() ?? 0)
        let high = max(0, values.max() ?? 0)
        if weekly { return 0...max(1, high * 1.15) }
        let padding = max(0.8, (high - low) * 0.15)
        return (low - padding)...(high + padding)
    }

    private func description(_ bar: Bar) -> String {
        let date = bar.date.formatted(date: .abbreviated, time: weekly ? .omitted : .shortened)
        let value = String(format: weekly ? "%.2f" : "%+.1f", bar.value)
        return "\(weekly ? "Week of " : "")\(date) · \(value) \(unit)"
    }

    var body: some View {
        let positions = bars.indices.map { index in
            weekly ? bars[index].date.timeIntervalSince(bars[0].date) / 604800 : Double(index)
        }
        let last = positions.last ?? 0
        let ticks = Array(Set([positions.first, positions.dropFirst(positions.count / 2).first, positions.last].compactMap { $0 })).sorted()
        let halfWidth = min(0.38, 0.085 * (last + 1))
        Chart {
            if !weekly {
                RuleMark(y: .value("Zero", 0)).foregroundStyle(Color.primary.opacity(0.06))
                    .accessibilityHidden(true)
            }
            ForEach(bars.indices, id: \.self) { index in
                let bar = bars[index]
                RectangleMark(
                    xStart: .value("Start", positions[index] - halfWidth),
                    xEnd: .value("End", positions[index] + halfWidth),
                    yStart: .value(unit, 0.0),
                    yEnd: .value(unit, bar.value)
                )
                .foregroundStyle(LinearGradient(colors: [bar.color, bar.color.opacity(0.52)],
                                                startPoint: bar.value < 0 ? .bottom : .top,
                                                endPoint: bar.value < 0 ? .top : .bottom))
                .cornerRadius(6)
                .accessibilityLabel(description(bar))
            }
        }
        .chartXScale(domain: -0.5...(last + 0.5))
        .chartYScale(domain: domain)
        .chartXAxisLabel(weekly ? "Week starting" : "Run date")
        .chartYAxisLabel(unit)
        .chartXAxis {
            AxisMarks(values: ticks) { tick in
                AxisValueLabel {
                    if let value = tick.as(Double.self), let index = positions.firstIndex(of: value) {
                        Text(bars[index].date, format: .dateTime.month(.abbreviated).day())
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .trendAxes()
        .accessibilityLabel(weekly ? "Weekly totals, \(bars.count) weeks" : "Cardiac drift, \(bars.count) runs")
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
