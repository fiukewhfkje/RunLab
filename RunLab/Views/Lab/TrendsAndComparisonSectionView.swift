import Charts
import RunLabCore
import SwiftUI

struct TrendsAndComparisonSectionView: View {
    private enum VolumeMetric: String, CaseIterable, Identifiable {
        case distance = "Distance"
        case elevation = "Climb"

        var id: String { rawValue }
    }

    private struct VO2ComparisonPoint: Identifiable {
        let id: String
        let sessionID: UUID?
        let date: Date
        let value: Double
        let source: String
    }

    private struct SessionMetricPoint: Identifiable {
        let id: UUID
        let sessionID: UUID
        let title: String
        let date: Date
        let value: Double
        let provenance: MeasurementProvenance
        let quality: QualityFlag
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Bindable var appStore: RunLabAppStore
    let onSelectSession: (UUID) -> Void

    @State private var volumeMetric: VolumeMetric = .distance

    private var units: UnitPreference {
        appStore.preferences.units
    }

    private var stats: RunningStatsSummary {
        appStore.runningStats
    }

    private var indoorVO2Points: [VO2ComparisonPoint] {
        appStore.activeSessions
            .compactMap { session -> VO2ComparisonPoint? in
                guard let estimate = appStore.analysis(for: session.id)?.vo2Max.value else { return nil }
                return VO2ComparisonPoint(
                    id: "indoor-\(session.id.uuidString)",
                    sessionID: session.id,
                    date: session.startDate,
                    value: estimate.vo2MaxMLKgMin,
                    source: "Indoor (RunLab)"
                )
            }
            .sorted { $0.date < $1.date }
    }

    private var outdoorVO2Points: [VO2ComparisonPoint] {
        appStore.activeOutdoorVO2Samples
            .map { sample in
                VO2ComparisonPoint(
                    id: "outdoor-\(sample.id.uuidString)",
                    sessionID: nil,
                    date: sample.date,
                    value: sample.vo2MaxMLKgMin,
                    source: "Outdoor (Apple Health)"
                )
            }
            .sorted { $0.date < $1.date }
    }

    private var efficiencyPoints: [SessionMetricPoint] {
        appStore.activeSessions
            .compactMap { session -> SessionMetricPoint? in
                let metric = appStore.analysis(for: session.id)?.efficiency
                guard case .available(let value, let provenance, let quality, _, _) = metric else {
                    return nil
                }
                return SessionMetricPoint(
                    id: session.id,
                    sessionID: session.id,
                    title: session.title,
                    date: session.startDate,
                    value: value.metersPerBeat,
                    provenance: provenance,
                    quality: quality
                )
            }
            .sorted { $0.date < $1.date }
    }

    private var driftPoints: [SessionMetricPoint] {
        appStore.activeSessions
            .compactMap { session -> SessionMetricPoint? in
                let metric = appStore.analysis(for: session.id)?.cardiacDrift
                guard case .available(let value, let provenance, let quality, _, _) = metric else {
                    return nil
                }
                return SessionMetricPoint(
                    id: session.id,
                    sessionID: session.id,
                    title: session.title,
                    date: session.startDate,
                    value: value.driftPercent,
                    provenance: provenance,
                    quality: quality
                )
            }
            .sorted { $0.date < $1.date }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
            weeklyVolumeCard
            vo2ComparisonCard
            aerobicEfficiencyCard
            cardiacDriftCard
        }
    }

    // MARK: - Weekly Volume

    private var weeklyVolumeCard: some View {
        let buckets = stats.weeklyBuckets
        let hasDistanceData = buckets.contains { $0.distanceMeters > 0 }
        let hasClimbData = buckets.contains { $0.elevationGainMeters > 0 }
        let maxYVal = buckets.map {
            volumeMetric == .distance
                ? RunLabFormatting.distanceValue(meters: $0.distanceMeters, units: units)
                : RunLabFormatting.elevationValue(meters: $0.elevationGainMeters, units: units)
        }.max() ?? 0

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    Text("Weekly Volume")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                    Picker("Volume Metric", selection: $volumeMetric) {
                        ForEach(VolumeMetric.allCases) { metric in
                            Text(metric.rawValue).tag(metric)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Weekly volume chart metric")
                }
            } else {
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                    Text("Weekly Volume")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: RunLabSpacing.xs)
                    Picker("Volume Metric", selection: $volumeMetric) {
                        ForEach(VolumeMetric.allCases) { metric in
                            Text(metric.rawValue).tag(metric)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 164)
                    .accessibilityLabel("Weekly volume chart metric")
                }
            }

            HStack(spacing: RunLabSpacing.lg) {
                if volumeMetric == .distance {
                    compactStat(
                        label: "7d",
                        value: RunLabFormatting.formatDistance(meters: stats.last7DaysDistanceMeters, units: units)
                    )
                    compactStat(
                        label: "30d",
                        value: RunLabFormatting.formatDistance(meters: stats.last30DaysDistanceMeters, units: units)
                    )
                } else {
                    compactStat(
                        label: "Total",
                        value: RunLabFormatting.formatElevation(meters: stats.totalEquivalentElevationGainMeters, units: units)
                    )
                    compactStat(label: "Weeks", value: "\(stats.weeklyBuckets.count)")
                }
            }

            if buckets.isEmpty {
                inlineEmpty("No weekly data yet.")
            } else if volumeMetric == .distance && !hasDistanceData {
                inlineEmpty("No distance recorded yet.")
            } else if volumeMetric == .elevation && !hasClimbData {
                inlineEmpty("No incline telemetry yet.")
            } else {
                Chart(buckets) { bucket in
                    let yVal = volumeMetric == .distance
                        ? RunLabFormatting.distanceValue(meters: bucket.distanceMeters, units: units)
                        : RunLabFormatting.elevationValue(meters: bucket.elevationGainMeters, units: units)
                    BarMark(
                        x: .value("Week", bucket.weekStart, unit: .weekOfYear),
                        y: .value(
                            volumeMetric == .distance ? units.distanceUnitShort : units.elevationUnitShort,
                            yVal
                        )
                    )
                    .foregroundStyle(volumeMetric == .distance ? RunLabTheme.speed : RunLabTheme.incline)
                    .cornerRadius(5)
                }
                .chartYScale(domain: 0...max(1.0, maxYVal * 1.15))
                .chartYAxisLabel(volumeMetric == .distance ? units.distanceUnitShort : units.elevationUnitShort)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: min(5, max(2, buckets.count)))) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            .font(.caption2)
                    }
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text(volumeMetric == .distance ? String(format: "%.1f", v) : String(format: "%.0f", v))
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .frame(height: 204)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(weeklyVolumeAccessibilityLabel(buckets: buckets))
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func compactStat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Indoor vs. Outdoor VO2 Max

    private var vo2ComparisonCard: some View {
        let indoor = indoorVO2Points
        let outdoor = outdoorVO2Points
        let combined = indoor + outdoor
        let isTeen = appStore.longitudinalVO2Max.value?.isTeenExploratory == true
            || appStore.activeProfile.resolvedMaxHeartRate()?.isTeen == true

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            HStack(alignment: .firstTextBaseline) {
                Text("VO\u{2082} Max")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: RunLabSpacing.xs)
                Text("mL/kg/min")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if combined.isEmpty {
                inlineEmpty("No indoor or outdoor VO\u{2082} Max samples yet.")
            } else {
                vo2ReadoutStrip(latestIndoor: indoor.last, latestOutdoor: outdoor.last, isTeen: isTeen)

                Chart(combined) { point in
                    LineMark(
                        x: .value("Date", point.date),
                        y: .value("VO\u{2082} Max", point.value),
                        series: .value("Source", point.source)
                    )
                    .foregroundStyle(by: .value("Source", point.source))
                    .lineStyle(StrokeStyle(lineWidth: 2))

                    PointMark(
                        x: .value("Date", point.date),
                        y: .value("VO\u{2082} Max", point.value)
                    )
                    .foregroundStyle(by: .value("Source", point.source))
                    .symbol(by: .value("Source", point.source))
                    .symbolSize(58)
                }
                .chartForegroundStyleScale([
                    "Indoor (RunLab)": RunLabTheme.vo2,
                    "Outdoor (Apple Health)": RunLabTheme.positiveDelta
                ])
                .chartSymbolScale([
                    "Indoor (RunLab)": BasicChartSymbolShape.circle,
                    "Outdoor (Apple Health)": BasicChartSymbolShape.diamond
                ])
                .chartYScale(domain: vo2Domain(for: combined))
                .chartYAxisLabel("mL/kg/min")
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            .font(.caption2)
                    }
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text(String(format: "%.0f", v))
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(height: 224)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(vo2AccessibilityLabel(indoor: indoor, outdoor: outdoor))

                if let latestIndoorSessionID = indoor.last?.sessionID {
                    latestSessionJumpRow(label: "Latest indoor run", sessionID: latestIndoorSessionID)
                }
            }

            if isTeen {
                Text("Exploratory under 18")
                    .font(.caption)
                    .foregroundStyle(RunLabTheme.warning)
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    @ViewBuilder
    private func vo2ReadoutStrip(
        latestIndoor: VO2ComparisonPoint?,
        latestOutdoor: VO2ComparisonPoint?,
        isTeen: Bool
    ) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.sm))
            : AnyLayout(HStackLayout(alignment: .top, spacing: RunLabSpacing.lg))

        layout {
            if let pooled = appStore.longitudinalVO2Max.value {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Indoor")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(String(format: "%.1f", pooled.vo2MaxMLKgMin))
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(RunLabTheme.vo2)
                    Text("\(String(format: "%.1f", pooled.lowerBoundMLKgMin))–\(String(format: "%.1f", pooled.upperBoundMLKgMin))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    String(
                        format: "Indoor VO2 Max estimate %.1f mL/kg/min, interval %.1f to %.1f%@",
                        pooled.vo2MaxMLKgMin,
                        pooled.lowerBoundMLKgMin,
                        pooled.upperBoundMLKgMin,
                        isTeen ? ", exploratory under 18." : "."
                    )
                )
            } else if let latestIndoor {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Indoor")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(String(format: "%.1f", latestIndoor.value))
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(RunLabTheme.vo2)
                }
                .accessibilityElement(children: .combine)
            }

            if let latestOutdoor {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Outdoor")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(String(format: "%.1f", latestOutdoor.value))
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(RunLabTheme.positiveDelta)
                    Text(latestOutdoor.date.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }

            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Aerobic Efficiency

    private var aerobicEfficiencyCard: some View {
        let points = efficiencyPoints

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                Text("Efficiency")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: RunLabSpacing.xs)

                if let latest = points.last {
                    HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                        Text(String(format: "%.2f", latest.value))
                            .font(.title3.weight(.bold).monospacedDigit())
                            .foregroundStyle(RunLabTheme.tint)
                        Text("m/beat")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if points.isEmpty {
                inlineEmpty("Needs speed and heart rate data.")
            } else {
                Chart(points) { point in
                    LineMark(
                        x: .value("Date", point.date),
                        y: .value("m/beat", point.value)
                    )
                    .foregroundStyle(RunLabTheme.tint)
                    .lineStyle(StrokeStyle(lineWidth: 2))

                    PointMark(
                        x: .value("Date", point.date),
                        y: .value("m/beat", point.value)
                    )
                    .foregroundStyle(RunLabTheme.tint)
                    .symbolSize(52)
                }
                .chartYScale(domain: metricDomain(for: points.map(\.value), minimumSpan: 0.12))
                .chartYAxisLabel("m/beat")
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            .font(.caption2)
                    }
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text(String(format: "%.2f", v))
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .frame(height: 184)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "Aerobic efficiency across \(points.count) runs. Latest \(String(format: "%.2f", points.last?.value ?? 0)) meters per beat."
                )

                if let latest = points.last {
                    latestSessionJumpRow(label: latest.title, sessionID: latest.sessionID)
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    // MARK: - Cardiac Drift

    private var cardiacDriftCard: some View {
        let points = driftPoints

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Cardiac Drift")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                    Text("2nd vs. 1st half HR")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: RunLabSpacing.xs)

                if let latest = points.last {
                    Text("\(formatSigned(latest.value, decimals: 1))%")
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(RunLabTheme.heartRate)
                }
            }

            if points.isEmpty {
                inlineEmpty("Needs steady speed and heart rate.")
            } else {
                Chart {
                    RuleMark(y: .value("0%", 0))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                    ForEach(points) { point in
                        BarMark(
                            x: .value("Date", point.date),
                            y: .value("Drift (%)", point.value),
                            width: .fixed(14)
                        )
                        .foregroundStyle(point.value >= 0 ? RunLabTheme.heartRate : RunLabTheme.positiveDelta)
                        .cornerRadius(4)
                    }
                }
                .chartYScale(domain: driftDomain(for: points.map(\.value)))
                .chartYAxisLabel("Drift (%)")
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            .font(.caption2)
                    }
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text("\(formatSigned(v, decimals: 0))%")
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .frame(height: 184)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "Cardiac drift across \(points.count) steady runs. Latest \(formatSigned(points.last?.value ?? 0, decimals: 1)) percent."
                )

                if let latest = points.last {
                    latestSessionJumpRow(label: latest.title, sessionID: latest.sessionID)
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    // MARK: - Helpers

    private func inlineEmpty(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.vertical, RunLabSpacing.sm)
    }

    private func latestSessionJumpRow(label: String, sessionID: UUID) -> some View {
        VStack(spacing: 0) {
            Divider()
            Button {
                onSelectSession(sessionID)
            } label: {
                HStack {
                    Text(label)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(RunLabTheme.tint)
                        .lineLimit(1)
                    Spacer(minLength: RunLabSpacing.xs)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RunLabTheme.tint)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens workout detail.")
        }
    }

    private func vo2Domain(for points: [VO2ComparisonPoint]) -> ClosedRange<Double> {
        metricDomain(for: points.map(\.value), minimumSpan: 8.0)
    }

    private func metricDomain(for values: [Double], minimumSpan: Double) -> ClosedRange<Double> {
        let minVal = values.min() ?? 0
        let maxVal = values.max() ?? minimumSpan
        let span = max(minimumSpan, maxVal - minVal)
        let pad = span * 0.2
        return max(0, minVal - pad)...(maxVal + pad)
    }

    private func driftDomain(for values: [Double]) -> ClosedRange<Double> {
        let all = values + [0]
        let minVal = all.min() ?? -2
        let maxVal = all.max() ?? 5
        let span = max(4.0, maxVal - minVal)
        let pad = span * 0.2
        return (minVal - pad)...(maxVal + pad)
    }

    private func formatSigned(_ value: Double, decimals: Int) -> String {
        let sign = value < 0 ? "−" : "+"
        return "\(sign)\(String(format: "%.\(decimals)f", abs(value)))"
    }

    private func weeklyVolumeAccessibilityLabel(buckets: [WeeklyVolumeBucket]) -> String {
        guard let latest = buckets.last else { return "No weekly volume data." }
        if volumeMetric == .distance {
            return "Weekly distance across \(buckets.count) weeks. Latest week \(RunLabFormatting.formatDistance(meters: latest.distanceMeters, units: units))."
        }
        return "Weekly climb across \(buckets.count) weeks. Latest week \(RunLabFormatting.formatElevation(meters: latest.elevationGainMeters, units: units))."
    }

    private func vo2AccessibilityLabel(
        indoor: [VO2ComparisonPoint],
        outdoor: [VO2ComparisonPoint]
    ) -> String {
        var parts: [String] = ["VO2 Max comparison chart."]
        if let latestIndoor = indoor.last {
            parts.append(String(format: "Latest indoor %.1f mL/kg/min.", latestIndoor.value))
        }
        if let latestOutdoor = outdoor.last {
            parts.append(String(format: "Latest outdoor %.1f mL/kg/min.", latestOutdoor.value))
        }
        return parts.joined(separator: " ")
    }
}
