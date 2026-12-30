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
        VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
            switch appStore.deviceAgreementSummary {
            case .available(let summary, _, _, _, _):
                section("Watch vs Belt") { agreementScatterCard(summary: summary) }
                if summary.speedBands.count >= 2 {
                    section("Speed Bands") { speedBandTableCard(summary: summary) }
                }
                matchedRunsListCard(summary: summary)
                exportReportSection

            case .unavailable:
                let hasMatch = appStore.activeSessions.contains {
                    DeviceAgreementAnalyzer.analyze(session: $0).value != nil
                }
                ContentUnavailableView {
                    Label("Need 2 Matched Runs", systemImage: "arrow.left.arrow.right")
                } description: {
                    Text("\(hasMatch ? 1 : 0) of 2 matched runs")
                    Text("Open an indoor workout and tap Match to pair Watch and treadmill data.")
                }

                if !appStore.activeSessions.isEmpty {
                    exportReportSection
                }
            }
        }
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

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func agreementScatterCard(summary: DeviceAgreementSummary) -> some View {
        let xDomain = speedDomain(for: summary.points)
        let yDomain = disagreementDomain(for: summary)

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            let metricsLayout = dynamicTypeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.md))
                : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: RunLabSpacing.md))
            metricsLayout {
                LabReadout("Average gap", value: "\(formatSigned(summary.meanSignedPercent, decimals: 1))%")
                LabReadout("Average abs. difference", value: String(format: "%.1f%%", summary.meanAbsolutePercent))
                LabReadout("Matched runs", value: "\(summary.points.count)")
            }
            Text("+3% means your Watch recorded 3% farther than the belt.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Divider()

            Chart {
                if summary.upperLimitOfAgreementPercent > summary.lowerLimitOfAgreementPercent {
                    RectangleMark(
                        xStart: .value("Speed", xDomain.lowerBound),
                        xEnd: .value("Speed", xDomain.upperBound),
                        yStart: .value("Lower range", summary.lowerLimitOfAgreementPercent),
                        yEnd: .value("Upper range", summary.upperLimitOfAgreementPercent)
                    )
                    .foregroundStyle(RunLabTheme.speed.opacity(0.08))
                    RuleMark(y: .value("Upper range", summary.upperLimitOfAgreementPercent))
                        .foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    RuleMark(y: .value("Lower range", summary.lowerLimitOfAgreementPercent))
                        .foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                }
                RuleMark(y: .value("Average gap", summary.meanSignedPercent))
                    .foregroundStyle(Color.primary)
                    .lineStyle(StrokeStyle(lineWidth: 1.75))

                ForEach(summary.points) { point in
                    let speed = RunLabFormatting.speedValue(
                        metersPerSecond: point.meanSpeedMetersPerSecond,
                        units: units
                    )
                    PointMark(
                        x: .value("Speed (\(units.speedUnitShort))", speed),
                        y: .value("Gap (%)", point.signedDisagreementPercent)
                    )
                    .foregroundStyle(point.treadmillProvenance.badgeTint)
                    .symbol(point.treadmillProvenance == .manualInput ? BasicChartSymbolShape.diamond : BasicChartSymbolShape.circle)
                    .symbolSize(54)
                }
            }
            .chartXScale(domain: xDomain)
            .chartYScale(domain: yDomain)
            .chartXAxisLabel("Speed (\(units.speedUnitShort))")
            .chartYAxisLabel("Gap (%)")
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(String(format: "%.1f", v))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text("\(formatSigned(v, decimals: 1))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(height: 184)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(scatterAccessibilitySummary(summary: summary))

            let sources = Set(summary.points.map(\.treadmillProvenance))
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.md))
                : AnyLayout(HStackLayout(spacing: RunLabSpacing.md))
            layout {
                ForEach(MeasurementProvenance.allCases.filter { sources.contains($0) }, id: \.self) { source in
                    legendPointItem(label: sourceLabel(source), color: source.badgeTint, isDiamond: source == .manualInput)
                }
            }
            legendLineItem(label: "Average gap", color: .primary, dashed: false)
            if summary.upperLimitOfAgreementPercent > summary.lowerLimitOfAgreementPercent {
                let low = formatSigned(summary.lowerLimitOfAgreementPercent, decimals: 1)
                let high = formatSigned(summary.upperLimitOfAgreementPercent, decimals: 1)
                legendLineItem(label: "Typical range  \(low)% to \(high)%", color: .secondary, dashed: true)
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func sourceLabel(_ source: MeasurementProvenance) -> String {
        switch source {
        case .treadmillMeasured: "Bluetooth"
        case .manualInput: "Manual"
        default: source.displayName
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
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1))
                path.addLine(to: CGPoint(x: 24, y: 1))
            }
            .stroke(color, style: StrokeStyle(lineWidth: dashed ? 1 : 1.75, dash: dashed ? [5, 4] : []))
            .frame(width: 24, height: 2)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }

    private func speedBandTableCard(summary: DeviceAgreementSummary) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            ForEach(Array(summary.speedBands.enumerated()), id: \.element.id) { index, band in
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    Text("\(band.label) · \(bandRangeText(for: band.label))").fontWeight(.semibold)
                    LabeledContent("Runs", value: "\(band.sampleCount)")
                    LabeledContent("Average gap", value: "\(formatSigned(band.meanSignedPercent, decimals: 1))%")
                    LabeledContent("Average abs. difference", value: String(format: "%.1f%%", band.meanAbsolutePercent))
                }
                .font(.subheadline.monospacedDigit())
                .accessibilityElement(children: .combine)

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
        let sortedPoints = summary.points.reversed()

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Matched Runs")
                .font(.headline)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)

            LazyVStack(spacing: 0) {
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

        return NavigationLink(value: point.sessionID) {
            HStack(alignment: .center, spacing: RunLabSpacing.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text("\(dateText) · \(speedText)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Text("Watch \(watchText) · Belt \(beltText)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: RunLabSpacing.xs)

                Text(deltaText)
                    .font(.headline.weight(.bold).monospacedDigit())
                    .fontDesign(.rounded)
                    .foregroundStyle(.primary)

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
            "\(title), \(dateText), \(speedText). Watch \(watchText), belt \(beltText). Gap \(deltaText). Source: \(sourceLabel(point.treadmillProvenance))."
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
                isDemo: false
            )
            reportURL = try reportExporter.exportReportToTemporaryFile(
                markdown: markdown,
                isDemo: false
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
        "Bland–Altman plot of \(summary.points.count) matched runs. Average difference \(formatSigned(summary.meanSignedPercent, decimals: 1)) percent. Typical range \(formatSigned(summary.lowerLimitOfAgreementPercent, decimals: 1)) to \(formatSigned(summary.upperLimitOfAgreementPercent, decimals: 1)) percent."
    }
}
