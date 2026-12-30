import Charts
import RunLabCore
import SwiftUI

struct TrendsAndComparisonSectionView: View {
    private enum VolumeMetric: String, CaseIterable, Identifiable {
        case distance = "Distance"
        case elevation = "Equiv. Climb"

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
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                    Text("Weekly Volume")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer(minLength: RunLabSpacing.xs)
                    if volumeMetric == .elevation {
                        ProvenanceBadge(provenance: .derived, compact: true)
                    }
                }

                Picker("Volume Metric", selection: $volumeMetric) {
                    ForEach(VolumeMetric.allCases) { metric in
                        Text(metric.rawValue).tag(metric)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Weekly volume chart metric")
            }

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    weeklyRollingStats
                }
            } else {
                HStack(spacing: RunLabSpacing.lg) {
                    weeklyRollingStats
                }
            }

            if buckets.isEmpty {
                UnavailableMetricRow(
                    title: "Weekly Volume",
                    reason: "No weekly buckets available yet.",
                    guidance: "Add indoor workouts to visualize weekly totals.",
                    showsSurface: false
                )
            } else if volumeMetric == .distance && !hasDistanceData {
                UnavailableMetricRow(
                    title: "Weekly Distance",
                    reason: "No distance telemetry recorded yet for weekly totals.",
                    guidance: "Sync an Apple Watch indoor run, record FTMS data, or enter manual console distance.",
                    showsSurface: false
                )
            } else if volumeMetric == .elevation && !hasClimbData {
                UnavailableMetricRow(
                    title: "Equivalent Climb",
                    reason: "No incline telemetry recorded yet for equivalent elevation gain.",
                    guidance: "Record FTMS incline data or enter average incline on a manual run.",
                    showsSurface: false
                )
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
                .frame(height: 210)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(weeklyVolumeAccessibilityLabel(buckets: buckets))
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    @ViewBuilder
    private var weeklyRollingStats: some View {
        if volumeMetric == .distance {
            rollingStat(
                label: "Last 7 Days",
                value: RunLabFormatting.formatDistance(meters: stats.last7DaysDistanceMeters, units: units)
            )
            rollingStat(
                label: "Last 30 Days",
                value: RunLabFormatting.formatDistance(meters: stats.last30DaysDistanceMeters, units: units)
            )
        } else {
            rollingStat(
                label: "Total Equiv. Climb",
                value: RunLabFormatting.formatElevation(meters: stats.totalEquivalentElevationGainMeters, units: units)
            )
            rollingStat(
                label: "Weeks Logged",
                value: "\(stats.weeklyBuckets.count)"
            )
        }
    }

    private func rollingStat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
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
            VStack(alignment: .leading, spacing: 2) {
                Text("Indoor vs. Outdoor VO\u{2082} Max")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("Shared date axis · mL/kg/min")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if combined.isEmpty {
                UnavailableMetricRow(
                    title: "VO\u{2082} Max Comparison",
                    reason: "No eligible indoor VO\u{2082} Max estimates or outdoor Apple Health Cardio Fitness samples yet.",
                    guidance: "Record multi-stage treadmill runs with heart rate, or sync outdoor Apple Watch runs from Apple Health.",
                    methodVersion: MethodVersion.vo2SubmaxLinear,
                    showsSurface: false
                )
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
                .frame(height: 230)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(vo2AccessibilityLabel(indoor: indoor, outdoor: outdoor))

                if outdoor.isEmpty {
                    Text("No outdoor Apple Health Cardio Fitness samples synced yet. Showing RunLab indoor estimates only.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if indoor.isEmpty {
                    Text("No eligible indoor runs with multi-stage HR and speed data yet. Showing Apple Health outdoor samples only.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let latestIndoorSessionID = indoor.last?.sessionID {
                    latestSessionJumpRow(
                        label: "Open Latest Indoor Estimate Run",
                        sessionID: latestIndoorSessionID
                    )
                }
            }

            Divider()

            Text("Apple Cardio Fitness uses outdoor GPS pace + optical HR; RunLab uses submaximal treadmill ACSM extrapolation. Differences reflect model assumptions as well as indoor heat/biomechanics.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if isTeen {
                Text("Exploratory (<18): Adult HRmax formulas carry higher uncertainty for adolescent runners.")
                    .font(.caption)
                    .foregroundStyle(RunLabTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func vo2ReadoutStrip(
        latestIndoor: VO2ComparisonPoint?,
        latestOutdoor: VO2ComparisonPoint?,
        isTeen: Bool
    ) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    vo2SeriesReadouts(latestIndoor: latestIndoor, latestOutdoor: latestOutdoor, isTeen: isTeen)
                }
            } else {
                HStack(alignment: .top, spacing: RunLabSpacing.lg) {
                    vo2SeriesReadouts(latestIndoor: latestIndoor, latestOutdoor: latestOutdoor, isTeen: isTeen)
                }
            }
        }
    }

    @ViewBuilder
    private func vo2SeriesReadouts(
        latestIndoor: VO2ComparisonPoint?,
        latestOutdoor: VO2ComparisonPoint?,
        isTeen: Bool
    ) -> some View {
        if let pooled = appStore.longitudinalVO2Max.value {
            VStack(alignment: .leading, spacing: 2) {
                Text("Indoor Estimate")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(String(format: "%.1f mL/kg/min", pooled.vo2MaxMLKgMin))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(RunLabTheme.vo2)
                Text("[\(String(format: "%.1f", pooled.lowerBoundMLKgMin)), \(String(format: "%.1f", pooled.upperBoundMLKgMin))]")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                ProvenanceBadge(
                    provenance: .experimentalEstimate,
                    quality: isTeen ? .exploratoryTeen : nil,
                    compact: true
                )
                .padding(.top, 2)
            }
        } else if let latestIndoor {
            VStack(alignment: .leading, spacing: 2) {
                Text("Latest Indoor")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(String(format: "%.1f mL/kg/min", latestIndoor.value))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(RunLabTheme.vo2)
                ProvenanceBadge(
                    provenance: .experimentalEstimate,
                    quality: isTeen ? .exploratoryTeen : nil,
                    compact: true
                )
                .padding(.top, 2)
            }
        }

        if let latestOutdoor {
            VStack(alignment: .leading, spacing: 2) {
                Text("Latest Outdoor · Apple Health")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(String(format: "%.1f mL/kg/min", latestOutdoor.value))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(RunLabTheme.positiveDelta)
                Text(latestOutdoor.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ProvenanceBadge(
                    provenance: .watchMeasured,
                    compact: true
                )
                .padding(.top, 2)
            }
        }
    }

    // MARK: - Aerobic Efficiency

    private var aerobicEfficiencyCard: some View {
        let points = efficiencyPoints

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Aerobic Efficiency")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("Meters traveled per heartbeat (m/beat)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: RunLabSpacing.xs)
                ProvenanceBadge(provenance: .derived, compact: true)
            }

            if points.isEmpty {
                UnavailableMetricRow(
                    title: "Aerobic Efficiency",
                    reason: "No runs with both reliable speed and heart rate data yet.",
                    guidance: "Match an Apple Watch heart-rate workout with treadmill or manual distance.",
                    methodVersion: MethodVersion.efficiencyMetersPerBeat,
                    showsSurface: false
                )
            } else {
                if let latest = points.last {
                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                                    Text(String(format: "%.2f", latest.value))
                                        .font(.title2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(RunLabTheme.tint)
                                    Text("m/beat")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                Text("Latest · \(latest.date.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                                Text(String(format: "%.2f", latest.value))
                                    .font(.title2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(RunLabTheme.tint)
                                Text("m/beat")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: RunLabSpacing.xs)
                                Text("Latest · \(latest.date.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }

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
                .frame(height: 190)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "Aerobic efficiency chart across \(points.count) runs. Latest value \(String(format: "%.2f", points.last?.value ?? 0)) meters per beat."
                )

                if let latest = points.last {
                    latestSessionJumpRow(
                        label: "Open \(latest.title)",
                        sessionID: latest.sessionID
                    )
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
            HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cardiac Drift History")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("Late-half vs. early-half median HR across steady runs (%)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: RunLabSpacing.xs)
                ProvenanceBadge(provenance: .derived, compact: true)
            }

            if points.isEmpty {
                UnavailableMetricRow(
                    title: "Cardiac Drift",
                    reason: "No steady-state runs met heart-rate coverage requirements yet.",
                    guidance: "Record a continuous run with steady speed and Apple Watch heart rate.",
                    methodVersion: MethodVersion.cardiacDriftHalfMedian,
                    showsSurface: false
                )
            } else {
                if let latest = points.last {
                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(formatSigned(latest.value, decimals: 1))%")
                                    .font(.title2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(RunLabTheme.heartRate)
                                Text("Latest · \(latest.date.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                                Text("\(formatSigned(latest.value, decimals: 1))%")
                                    .font(.title2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(RunLabTheme.heartRate)
                                Spacer(minLength: RunLabSpacing.xs)
                                Text("Latest · \(latest.date.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }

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
                .frame(height: 190)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "Cardiac drift chart across \(points.count) steady runs. Latest value \(formatSigned(points.last?.value ?? 0, decimals: 1)) percent."
                )

                if let latest = points.last {
                    latestSessionJumpRow(
                        label: "Open \(latest.title)",
                        sessionID: latest.sessionID
                    )
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    // MARK: - Helpers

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
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)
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
        let vals = points.map(\.value)
        return metricDomain(for: vals, minimumSpan: 8.0)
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
            return "Weekly distance bar chart across \(buckets.count) weeks. Most recent week \(RunLabFormatting.formatDistance(meters: latest.distanceMeters, units: units))."
        }
        return "Weekly equivalent elevation gain bar chart across \(buckets.count) weeks. Most recent week \(RunLabFormatting.formatElevation(meters: latest.elevationGainMeters, units: units))."
    }

    private func vo2AccessibilityLabel(
        indoor: [VO2ComparisonPoint],
        outdoor: [VO2ComparisonPoint]
    ) -> String {
        var parts: [String] = ["Cardiovascular fitness comparison chart."]
        if let latestIndoor = indoor.last {
            parts.append(String(format: "Latest RunLab indoor experimental estimate %.1f mL/kg/min across %d point(s).", latestIndoor.value, indoor.count))
        } else {
            parts.append("No indoor RunLab estimates yet.")
        }
        if let latestOutdoor = outdoor.last {
            parts.append(String(format: "Latest Apple Health outdoor sample %.1f mL/kg/min across %d point(s).", latestOutdoor.value, outdoor.count))
        } else {
            parts.append("No outdoor Apple Health samples yet.")
        }
        return parts.joined(separator: " ")
    }
}
