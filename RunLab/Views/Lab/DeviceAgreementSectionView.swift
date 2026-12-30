import Charts
import RunLabCore
import SwiftUI

struct DeviceAgreementSectionView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Bindable var appStore: RunLabAppStore
    let onSelectSession: (UUID) -> Void

    @State private var reportURL: URL?
    @State private var reportError: String?
    @State private var selectedPointID: UUID?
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
                let matchedPoints = appStore.activeSessions.compactMap {
                    DeviceAgreementAnalyzer.analyze(session: $0).value
                }
                ContentUnavailableView {
                    Label("Watch vs Belt", systemImage: "arrow.left.arrow.right")
                } description: {
                    Text(matchedPoints.count == 1
                         ? "Match 1 more indoor run with your treadmill to compare distance."
                         : "Match 2 indoor runs with your treadmill to compare distance.")
                }

                if matchedPoints.count == 1, let point = matchedPoints.first {
                    section("Matched Run") {
                        matchedRunRow(point)
                            .padding(.horizontal, RunLabSpacing.md)
                            .runLabSurface()
                    }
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
        let selectedPoint = summary.points.first { $0.id == selectedPointID }

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            if let point = selectedPoint {
                let speed = RunLabFormatting.speedValue(
                    metersPerSecond: point.meanSpeedMetersPerSecond,
                    units: units
                )
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(point.date.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("\(formatSigned(point.signedDisagreementPercent, decimals: 1))% · \(String(format: "%.1f", speed)) \(units.speedUnitShort)")
                            .font(.title3.bold().monospacedDigit())
                            .fontDesign(.rounded)
                            .foregroundStyle(point.treadmillProvenance.badgeTint)
                    }
                    Spacer(minLength: 0)
                    NavigationLink(value: point.sessionID) {
                        HStack(spacing: 3) {
                            Text("View")
                            Image(systemName: "chevron.right")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RunLabTheme.tint)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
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
                let metricsLayout = dynamicTypeSize >= .xxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.md))
                    : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: RunLabSpacing.md))
                metricsLayout {
                    LabReadout("Avg Diff", value: "\(formatSigned(summary.meanSignedPercent, decimals: 1))%")
                    LabReadout("Avg Spread", value: String(format: "%.1f%%", summary.meanAbsolutePercent))
                    LabReadout("Matched runs", value: "\(summary.points.count)")
                }
                Text("+% = Watch farther")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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
                RuleMark(y: .value("Avg Diff", summary.meanSignedPercent))
                    .foregroundStyle(Color.primary)
                    .lineStyle(StrokeStyle(lineWidth: 1.75))

                ForEach(summary.points) { point in
                    let speed = RunLabFormatting.speedValue(
                        metersPerSecond: point.meanSpeedMetersPerSecond,
                        units: units
                    )
                    let isSelected = selectedPointID == point.id
                    if isSelected {
                        RuleMark(x: .value("Speed", speed))
                            .foregroundStyle(Color.primary.opacity(0.3))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                        PointMark(
                            x: .value("Speed (\(units.speedUnitShort))", speed),
                            y: .value("Gap (%)", point.signedDisagreementPercent)
                        )
                        .foregroundStyle(point.treadmillProvenance.badgeTint.opacity(0.28))
                        .symbolSize(160)
                    }
                    PointMark(
                        x: .value("Speed (\(units.speedUnitShort))", speed),
                        y: .value("Gap (%)", point.signedDisagreementPercent)
                    )
                    .foregroundStyle(point.treadmillProvenance.badgeTint.opacity(selectedPointID == nil || isSelected ? 1 : 0.35))
                    .symbol(point.treadmillProvenance == .manualInput ? BasicChartSymbolShape.diamond : BasicChartSymbolShape.circle)
                    .symbolSize(isSelected ? 78 : 54)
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
            .chartGesture { proxy in
                SpatialTapGesture()
                    .onEnded { tap in
                        guard let (tapSpeed, tapGap) = proxy.value(at: tap.location, as: (Double, Double).self) else {
                            return
                        }
                        let xSpan = max(0.5, xDomain.upperBound - xDomain.lowerBound)
                        let ySpan = max(1.0, yDomain.upperBound - yDomain.lowerBound)
                        var best: (id: UUID, dist: Double)?
                        for point in summary.points {
                            let speed = RunLabFormatting.speedValue(
                                metersPerSecond: point.meanSpeedMetersPerSecond,
                                units: units
                            )
                            let dx = (speed - tapSpeed) / xSpan
                            let dy = (point.signedDisagreementPercent - tapGap) / ySpan
                            let dist = hypot(dx, dy)
                            if best == nil || dist < best!.dist {
                                best = (point.id, dist)
                            }
                        }
                        if let hit = best, hit.dist <= 0.16 {
                            selectedPointID = selectedPointID == hit.id ? nil : hit.id
                        } else {
                            selectedPointID = nil
                        }
                    }
            }
            .sensoryFeedback(.selection, trigger: selectedPointID)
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
            legendLineItem(label: "Avg Diff", color: .primary, dashed: false)
            if summary.upperLimitOfAgreementPercent > summary.lowerLimitOfAgreementPercent {
                let low = formatSigned(summary.lowerLimitOfAgreementPercent, decimals: 1)
                let high = formatSigned(summary.upperLimitOfAgreementPercent, decimals: 1)
                legendLineItem(label: "Typical range \(low)% to \(high)%", color: .secondary, dashed: true)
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
                    LabeledContent("Avg Diff", value: "\(formatSigned(band.meanSignedPercent, decimals: 1))%")
                    LabeledContent("Avg Spread", value: String(format: "%.1f%%", band.meanAbsolutePercent))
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
