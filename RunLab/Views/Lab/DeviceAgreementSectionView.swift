import Charts
import RunLabCore
import SwiftUI

struct DeviceAgreementSectionView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Bindable var appStore: RunLabAppStore
    let onSelectSession: (UUID) -> Void

    @State private var reportURL: URL?
    @State private var reportError: String?
    private let reportExporter = BMEReportExporter()

    private var units: UnitPreference {
        appStore.preferences.units
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
            switch appStore.deviceAgreementSummary {
            case .available(let summary, _, _, _, _):
                summaryCard(summary: summary)
                agreementScatterCard(summary: summary)
                if summary.speedBands.count >= 2 {
                    speedBandTableCard(summary: summary)
                }
                matchedRunsListCard(summary: summary)
                exportReportSection

            case .unavailable:
                Text("Match a Watch run with a treadmill run to compare distance.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(RunLabSpacing.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .runLabSurface()

                if !appStore.activeSessions.isEmpty {
                    exportReportSection
                }
            }
        }
        .onChange(of: appStore.isDemoMode) { clearReport() }
        .onChange(of: appStore.preferences.units) { clearReport() }
        .onChange(of: appStore.activeProfile) { clearReport() }
        .onChange(of: sessionSnapshotKey) { clearReport() }
        .onDisappear {
            clearReport()
        }
    }

    private var sessionSnapshotKey: [String] {
        appStore.activeSessions.map { "\($0.id.uuidString):\($0.updatedAt.timeIntervalSince1970)" }
    }

    private func clearReport() {
        if let url = reportURL {
            reportExporter.cleanup(at: url)
            reportURL = nil
        }
    }

    private func summaryCard(summary: DeviceAgreementSummary) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    summaryStat(
                        label: "Avg Diff %",
                        value: "\(formatSigned(summary.meanSignedPercent, decimals: 1))%",
                        tint: disagreementColor(absPercent: abs(summary.meanSignedPercent))
                    )
                    summaryStat(
                        label: "Abs Err",
                        value: String(format: "%.1f%%", summary.meanAbsolutePercent),
                        tint: .primary
                    )
                    summaryStat(
                        label: "Matched Runs",
                        value: "\(summary.points.count)",
                        tint: .primary
                    )
                }
            } else {
                HStack(alignment: .top, spacing: RunLabSpacing.md) {
                    summaryStat(
                        label: "Avg Diff %",
                        value: "\(formatSigned(summary.meanSignedPercent, decimals: 1))%",
                        tint: disagreementColor(absPercent: abs(summary.meanSignedPercent))
                    )
                    summaryStat(
                        label: "Abs Err",
                        value: String(format: "%.1f%%", summary.meanAbsolutePercent),
                        tint: .primary
                    )
                    summaryStat(
                        label: "Matched Runs",
                        value: "\(summary.points.count)",
                        tint: .primary
                    )
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Average difference \(formatSigned(summary.meanSignedPercent, decimals: 1)) percent. Absolute error \(String(format: "%.1f", summary.meanAbsolutePercent)) percent. \(summary.points.count) matched runs."
        )
    }

    private func summaryStat(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func agreementScatterCard(summary: DeviceAgreementSummary) -> some View {
        let xDomain = speedDomain(for: summary.points)
        let yDomain = disagreementDomain(for: summary)

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Watch vs. Belt (%)")
                .font(.headline)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)

            Chart {
                RuleMark(y: .value("Zero", 0))
                    .foregroundStyle(Color.secondary.opacity(0.65))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                RuleMark(y: .value("Upper LoA", summary.upperLimitOfAgreementPercent))
                    .foregroundStyle(RunLabTheme.warning.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .annotation(position: .top, alignment: .trailing) {
                        Text("\(formatSigned(summary.upperLimitOfAgreementPercent, decimals: 1))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(RunLabTheme.warning)
                    }

                RuleMark(y: .value("Lower LoA", summary.lowerLimitOfAgreementPercent))
                    .foregroundStyle(RunLabTheme.warning.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .annotation(position: .bottom, alignment: .trailing) {
                        Text("\(formatSigned(summary.lowerLimitOfAgreementPercent, decimals: 1))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(RunLabTheme.warning)
                    }

                RuleMark(y: .value("Avg Diff", summary.meanSignedPercent))
                    .foregroundStyle(RunLabTheme.speed)
                    .lineStyle(StrokeStyle(lineWidth: 1.75))
                    .annotation(position: .top, alignment: .leading) {
                        Text("\(formatSigned(summary.meanSignedPercent, decimals: 1))%")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(RunLabTheme.speed)
                    }

                ForEach(summary.points) { point in
                    let speed = RunLabFormatting.speedValue(
                        metersPerSecond: point.meanSpeedMetersPerSecond,
                        units: units
                    )
                    PointMark(
                        x: .value("Speed (\(units.speedUnitShort))", speed),
                        y: .value("Delta (%)", point.signedDisagreementPercent)
                    )
                    .foregroundStyle(point.treadmillProvenance.badgeTint)
                    .symbol(point.treadmillProvenance == .manualInput ? BasicChartSymbolShape.diamond : BasicChartSymbolShape.circle)
                    .symbolSize(72)
                }
            }
            .chartXScale(domain: xDomain)
            .chartYScale(domain: yDomain)
            .chartXAxisLabel("Speed (\(units.speedUnitShort))")
            .chartYAxisLabel("Delta (%)")
            .chartXAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(String(format: "%.1f", v))
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text("\(formatSigned(v, decimals: 0))%")
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .frame(height: 240)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(scatterAccessibilitySummary(summary: summary))

            chartLegendRow(includesDerived: summary.points.contains { $0.treadmillProvenance == .derived })
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func chartLegendRow(includesDerived: Bool) -> some View {
        var items: [(String, Color, Bool)] = [
            ("FTMS", RunLabTheme.provenanceTreadmill, false),
            ("Manual", RunLabTheme.provenanceManual, true)
        ]
        if includesDerived {
            items.append(("Derived", RunLabTheme.provenanceDerived, false))
        }

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: RunLabSpacing.md) {
                ForEach(items, id: \.0) { item in
                    legendPointItem(label: item.0, color: item.1, isDiamond: item.2)
                }
                legendLineItem(label: "Avg", color: RunLabTheme.speed, dashed: false)
                legendLineItem(label: "LoA", color: RunLabTheme.warning, dashed: true)
            }
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                HStack(spacing: RunLabSpacing.md) {
                    ForEach(items, id: \.0) { item in
                        legendPointItem(label: item.0, color: item.1, isDiamond: item.2)
                    }
                }
                HStack(spacing: RunLabSpacing.md) {
                    legendLineItem(label: "Avg", color: RunLabTheme.speed, dashed: false)
                    legendLineItem(label: "LoA", color: RunLabTheme.warning, dashed: true)
                }
            }
        }
    }

    private func legendPointItem(label: String, color: Color, isDiamond: Bool) -> some View {
        HStack(spacing: 5) {
            if isDiamond {
                Rectangle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                    .rotationEffect(.degrees(45))
            } else {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
            }
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }

    private func legendLineItem(label: String, color: Color, dashed: Bool) -> some View {
        HStack(spacing: 5) {
            Rectangle()
                .fill(color)
                .frame(width: 14, height: dashed ? 1.5 : 2)
                .opacity(dashed ? 0.85 : 1.0)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }

    private func speedBandTableCard(summary: DeviceAgreementSummary) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Speed Bands")
                .font(.headline)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)

            if !dynamicTypeSize.isAccessibilitySize {
                HStack {
                    Text("Band")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("n")
                        .frame(width: 30, alignment: .trailing)
                    Text("Avg")
                        .frame(width: 66, alignment: .trailing)
                    Text("Err")
                        .frame(width: 62, alignment: .trailing)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            }

            Divider()

            ForEach(Array(summary.speedBands.enumerated()), id: \.element.id) { index, band in
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(band.label) · \(bandRangeText(for: band.label))")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("n=\(band.sampleCount) · Avg \(formatSigned(band.meanSignedPercent, decimals: 1))% · Err \(String(format: "%.1f%%", band.meanAbsolutePercent))")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(band.label)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(bandRangeText(for: band.label))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Text("\(band.sampleCount)")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 30, alignment: .trailing)

                            Text("\(formatSigned(band.meanSignedPercent, decimals: 1))%")
                                .font(.subheadline.weight(.medium).monospacedDigit())
                                .foregroundStyle(.primary)
                                .frame(width: 66, alignment: .trailing)

                            Text(String(format: "%.1f%%", band.meanAbsolutePercent))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 62, alignment: .trailing)
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(band.label) (\(bandRangeText(for: band.label))), \(band.sampleCount) runs. Average difference \(formatSigned(band.meanSignedPercent, decimals: 1)) percent, absolute error \(String(format: "%.1f", band.meanAbsolutePercent)) percent."
                )

                if index < summary.speedBands.count - 1 {
                    Divider()
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func matchedRunsListCard(summary: DeviceAgreementSummary) -> some View {
        let sortedPoints = summary.points.sorted { $0.date > $1.date }

        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            Text("Matched Runs")
                .font(.headline)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, RunLabSpacing.xs)

            VStack(spacing: 0) {
                ForEach(Array(sortedPoints.enumerated()), id: \.element.id) { index, point in
                    matchedRunRow(point)
                    if index < sortedPoints.count - 1 {
                        Divider()
                    }
                }
            }
            .padding(.horizontal, RunLabSpacing.md)
            .runLabSurface()
        }
    }

    private func matchedRunRow(_ point: DeviceAgreementPoint) -> some View {
        let title = appStore.session(byID: point.sessionID)?.title ?? "Matched Run"
        let dateText = point.date.formatted(date: .abbreviated, time: .omitted)
        let speedText = RunLabFormatting.formatSpeed(metersPerSecond: point.meanSpeedMetersPerSecond, units: units)
        let watchText = RunLabFormatting.formatDistance(meters: point.watchDistanceMeters, units: units)
        let beltText = RunLabFormatting.formatDistance(meters: point.treadmillDistanceMeters, units: units)
        let deltaText = "\(formatSigned(point.signedDisagreementPercent, decimals: 1))%"

        return Button {
            onSelectSession(point.sessionID)
        } label: {
            HStack(alignment: .center, spacing: RunLabSpacing.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text("\(dateText) · \(speedText)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Text("W \(watchText) · B \(beltText)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: RunLabSpacing.xs)

                Text(deltaText)
                    .font(.headline.weight(.bold).monospacedDigit())
                    .foregroundStyle(disagreementColor(absPercent: point.absoluteDisagreementPercent))

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, RunLabSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(title), \(dateText), \(speedText). Watch \(watchText), belt \(beltText). Delta \(deltaText). Source: \(point.treadmillProvenance.displayName)."
        )
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens this matched run.")
    }

    private var exportReportSection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            if let url = reportURL {
                ShareLink(item: url) {
                    Label("Share Report", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(RunLabPrimaryButtonStyle())
            } else {
                Button {
                    generateReport()
                } label: {
                    Label("Export Report", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RunLabSecondaryButtonStyle())
            }

            if let reportError {
                Text(reportError)
                    .font(.caption)
                    .foregroundStyle(RunLabTheme.critical)
                    .padding(.horizontal, RunLabSpacing.xs)
            }
        }
    }

    private func generateReport() {
        reportError = nil
        if let existing = reportURL {
            reportExporter.cleanup(at: existing)
            reportURL = nil
        }
        do {
            let markdown = reportExporter.generateMarkdownReport(
                sessions: appStore.activeSessions,
                analyses: appStore.analysisBySessionID,
                agreement: appStore.deviceAgreementSummary,
                vo2Max: appStore.longitudinalVO2Max,
                units: units,
                isDemo: appStore.isDemoMode
            )
            reportURL = try reportExporter.exportReportToTemporaryFile(
                markdown: markdown,
                isDemo: appStore.isDemoMode
            )
        } catch {
            reportError = error.localizedDescription
        }
    }

    private func bandRangeText(for label: String) -> String {
        switch (label, units) {
        case ("Easy", .imperial): "< 6.0 mph"
        case ("Moderate", .imperial): "6.0–7.5 mph"
        case ("Fast", .imperial): "> 7.5 mph"
        case ("Easy", .metric): "< 9.7 km/h"
        case ("Moderate", .metric): "9.7–12.1 km/h"
        case ("Fast", .metric): "> 12.1 km/h"
        default: ""
        }
    }

    private func disagreementColor(absPercent: Double) -> Color {
        if absPercent <= 3.0 {
            return RunLabTheme.positiveDelta
        } else if absPercent <= 7.0 {
            return RunLabTheme.warning
        } else {
            return RunLabTheme.critical
        }
    }

    private func speedDomain(for points: [DeviceAgreementPoint]) -> ClosedRange<Double> {
        let speeds = points.map {
            RunLabFormatting.speedValue(metersPerSecond: $0.meanSpeedMetersPerSecond, units: units)
        }
        let minVal = speeds.min() ?? 5.0
        let maxVal = speeds.max() ?? 8.0
        let pad = max(0.4, (maxVal - minVal) * 0.16)
        return max(0, minVal - pad)...(maxVal + pad)
    }

    private func disagreementDomain(for summary: DeviceAgreementSummary) -> ClosedRange<Double> {
        var values = summary.points.map(\.signedDisagreementPercent)
        values.append(0)
        values.append(summary.lowerLimitOfAgreementPercent)
        values.append(summary.upperLimitOfAgreementPercent)
        let minVal = values.min() ?? -5
        let maxVal = values.max() ?? 5
        let span = max(4.0, maxVal - minVal)
        let pad = span * 0.2
        return (minVal - pad)...(maxVal + pad)
    }

    private func formatSigned(_ value: Double, decimals: Int) -> String {
        let sign = value < 0 ? "−" : "+"
        return "\(sign)\(String(format: "%.\(decimals)f", abs(value)))"
    }

    private func scatterAccessibilitySummary(summary: DeviceAgreementSummary) -> String {
        "Bland–Altman plot of \(summary.points.count) matched runs. Average difference \(formatSigned(summary.meanSignedPercent, decimals: 1)) percent. 95 percent LoA \(formatSigned(summary.lowerLimitOfAgreementPercent, decimals: 1)) to \(formatSigned(summary.upperLimitOfAgreementPercent, decimals: 1)) percent."
    }
}
