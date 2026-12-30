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
            case .available(let summary, let provenance, let quality, let methodVersion, let note):
                summaryStrip(summary: summary, provenance: provenance, quality: quality, note: note)
                pilotProgressCard
                agreementScatterCard(summary: summary, methodVersion: methodVersion)
                if !summary.speedBands.isEmpty {
                    speedBandTableCard(summary: summary)
                }
                trialsListCard(summary: summary)

            case .unavailable(let reason, let guidance, let methodVersion):
                UnavailableMetricRow(
                    title: "Watch vs. Treadmill Agreement",
                    reason: reason,
                    guidance: guidance ?? "Complete at least 2 matched runs with both Apple Watch distance and treadmill or manual console distance.",
                    methodVersion: methodVersion
                )
                pilotProgressCard
                pilotProtocolCard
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

    private var pilotProgressCard: some View {
        let progress = reportExporter.pilotProgress(sessions: appStore.activeSessions)
        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Repeatability Pilot Progress")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("Target: \(progress.targetPerBand) Easy (< 6.0 mph) & \(progress.targetPerBand) Faster (≥ 6.0 mph) matched runs on separate days")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: RunLabSpacing.xs)
                if progress.isPilotComplete {
                    Label("Complete", systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RunLabTheme.positiveDelta)
                }
            }

            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.sm))
                : AnyLayout(HStackLayout(spacing: RunLabSpacing.sm))
            layout {
                pilotCounterTile(title: "Easy Pace", count: progress.easyRepeatsCount, target: progress.targetPerBand)
                pilotCounterTile(title: "Faster Pace", count: progress.fastRepeatsCount, target: progress.targetPerBand)
                pilotCounterTile(title: "Distinct Days", count: progress.distinctDaysCount, target: progress.targetPerBand * 2)
            }

            if let url = reportURL {
                ShareLink(item: url) {
                    Label("Share Ready BME Report (.md)", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(RunLabPrimaryButtonStyle())
            } else {
                Button {
                    generatePilotReport()
                } label: {
                    Label("Export BME Pilot Report (.md)", systemImage: "doc.richtext")
                }
                .buttonStyle(RunLabSecondaryButtonStyle())
                .disabled(appStore.activeSessions.isEmpty)
            }

            if let reportError {
                Text(reportError)
                    .font(.caption)
                    .foregroundStyle(RunLabTheme.critical)
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func pilotCounterTile(title: String, count: Int, target: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(count) / \(target)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(count >= target ? RunLabTheme.positiveDelta : .primary)
        }
        .padding(RunLabSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RunLabTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }

    private func generatePilotReport() {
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

    private func summaryStrip(
        summary: DeviceAgreementSummary,
        provenance: MeasurementProvenance,
        quality: QualityFlag,
        note: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                Text("Watch vs. Treadmill Agreement")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)

                Text("Each matched run counts as 1 independent trial. Neither Apple Watch nor a treadmill console is a calibrated laboratory reference.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let note, !note.isEmpty {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            LazyVGrid(
                columns: dynamicTypeSize.isAccessibilitySize
                    ? [GridItem(.flexible())]
                    : [
                        GridItem(.flexible(), spacing: RunLabSpacing.sm),
                        GridItem(.flexible(), spacing: RunLabSpacing.sm)
                    ],
                spacing: RunLabSpacing.sm
            ) {
                MetricReadoutCard(
                    title: "Mean Signed Bias",
                    value: formatSigned(summary.meanSignedPercent, decimals: 1),
                    unit: "%",
                    subtitle: "100 × (Watch − Belt) / Belt",
                    accentColor: RunLabTheme.speed,
                    provenance: provenance,
                    quality: quality,
                    accessibilityValueLabel: "\(formatSigned(summary.meanSignedPercent, decimals: 1)) percent"
                )

                MetricReadoutCard(
                    title: "Mean Absolute Error",
                    value: String(format: "%.1f", summary.meanAbsolutePercent),
                    unit: "%",
                    subtitle: "Unsigned distance gap",
                    provenance: provenance,
                    quality: quality,
                    accessibilityValueLabel: "\(String(format: "%.1f", summary.meanAbsolutePercent)) percent"
                )
            }

            MetricReadoutCard(
                title: "95% Limits of Agreement",
                value: "[\(formatSigned(summary.lowerLimitOfAgreementPercent, decimals: 1)), \(formatSigned(summary.upperLimitOfAgreementPercent, decimals: 1))]",
                unit: "%",
                subtitle: "SD \(String(format: "%.1f", summary.standardDeviationPercent))% (Bland–Altman)",
                accentColor: RunLabTheme.warning,
                provenance: provenance,
                quality: quality,
                accessibilityValueLabel: "\(formatSigned(summary.lowerLimitOfAgreementPercent, decimals: 1)) to \(formatSigned(summary.upperLimitOfAgreementPercent, decimals: 1)) percent"
            )

            MetricReadoutCard(
                title: "Matched Runs",
                value: "\(summary.points.count)",
                unit: summary.points.count == 1 ? "trial" : "trials",
                subtitle: "1 independent trial per run",
                provenance: provenance,
                quality: quality,
                accessibilityValueLabel: "\(summary.points.count) matched runs"
            )
        }
    }

    private func agreementScatterCard(summary: DeviceAgreementSummary, methodVersion: String) -> some View {
        let xDomain = speedDomain(for: summary.points)
        let yDomain = disagreementDomain(for: summary)

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Disagreement by Belt Speed")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("Signed Watch − Treadmill (%) across mean treadmill speed (\(units.speedUnitShort))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Chart {
                RuleMark(y: .value("Zero Agreement", 0))
                    .foregroundStyle(Color.secondary.opacity(0.65))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                RuleMark(y: .value("Upper 95% LoA", summary.upperLimitOfAgreementPercent))
                    .foregroundStyle(RunLabTheme.warning.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .annotation(position: .top, alignment: .trailing) {
                        Text("Upper LoA \(formatSigned(summary.upperLimitOfAgreementPercent, decimals: 1))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(RunLabTheme.warning)
                    }

                RuleMark(y: .value("Lower 95% LoA", summary.lowerLimitOfAgreementPercent))
                    .foregroundStyle(RunLabTheme.warning.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .annotation(position: .bottom, alignment: .trailing) {
                        Text("Lower LoA \(formatSigned(summary.lowerLimitOfAgreementPercent, decimals: 1))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(RunLabTheme.warning)
                    }

                RuleMark(y: .value("Mean Bias", summary.meanSignedPercent))
                    .foregroundStyle(RunLabTheme.speed)
                    .lineStyle(StrokeStyle(lineWidth: 1.75))
                    .annotation(position: .top, alignment: .leading) {
                        Text("Bias \(formatSigned(summary.meanSignedPercent, decimals: 1))%")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(RunLabTheme.speed)
                    }

                ForEach(summary.points) { point in
                    let speed = RunLabFormatting.speedValue(
                        metersPerSecond: point.meanSpeedMetersPerSecond,
                        units: units
                    )
                    PointMark(
                        x: .value("Mean Speed (\(units.speedUnitShort))", speed),
                        y: .value("Signed Disagreement (%)", point.signedDisagreementPercent)
                    )
                    .foregroundStyle(point.treadmillProvenance.badgeTint)
                    .symbol(point.treadmillProvenance == .manualInput ? BasicChartSymbolShape.diamond : BasicChartSymbolShape.circle)
                    .symbolSize(72)
                }
            }
            .chartXScale(domain: xDomain)
            .chartYScale(domain: yDomain)
            .chartXAxisLabel("Mean Treadmill Speed (\(units.speedUnitShort))")
            .chartYAxisLabel("Disagreement (%)")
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
            .frame(height: 250)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(scatterAccessibilitySummary(summary: summary))

            chartLegendRow(includesDerived: summary.points.contains { $0.treadmillProvenance == .derived })

            Text(methodVersion)
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func chartLegendRow(includesDerived: Bool) -> some View {
        var items: [(String, Color, Bool)] = [
            ("Treadmill", RunLabTheme.provenanceTreadmill, false),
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
                legendLineItem(label: "Bias", color: RunLabTheme.speed, dashed: false)
                legendLineItem(label: "95% LoA", color: RunLabTheme.warning, dashed: true)
            }
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                HStack(spacing: RunLabSpacing.md) {
                    ForEach(items, id: \.0) { item in
                        legendPointItem(label: item.0, color: item.1, isDiamond: item.2)
                    }
                }
                HStack(spacing: RunLabSpacing.md) {
                    legendLineItem(label: "Bias", color: RunLabTheme.speed, dashed: false)
                    legendLineItem(label: "95% LoA", color: RunLabTheme.warning, dashed: true)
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
            Text("Speed-Band Breakdown")
                .font(.headline)
                .foregroundStyle(.primary)

            if !dynamicTypeSize.isAccessibilitySize {
                HStack {
                    Text("Band")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("n")
                        .frame(width: 34, alignment: .trailing)
                    Text("Signed")
                        .frame(width: 72, alignment: .trailing)
                    Text("Abs. Err")
                        .frame(width: 72, alignment: .trailing)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            }

            Divider()

            ForEach(Array(summary.speedBands.enumerated()), id: \.element.id) { index, band in
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                            Text(band.label)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(bandRangeText(for: band.label))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text("Runs (n): \(band.sampleCount)")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text("Signed: \(formatSigned(band.meanSignedPercent, decimals: 1))%")
                                .font(.subheadline.weight(.medium).monospacedDigit())
                                .foregroundStyle(.primary)
                            Text(String(format: "Abs. Err: %.1f%%", band.meanAbsolutePercent))
                                .font(.subheadline.monospacedDigit())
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
                                .frame(width: 34, alignment: .trailing)

                            Text("\(formatSigned(band.meanSignedPercent, decimals: 1))%")
                                .font(.subheadline.weight(.medium).monospacedDigit())
                                .foregroundStyle(.primary)
                                .frame(width: 72, alignment: .trailing)

                            Text(String(format: "%.1f%%", band.meanAbsolutePercent))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 72, alignment: .trailing)
                        }
                    }
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(band.label) speed band (\(bandRangeText(for: band.label))), \(band.sampleCount) runs. Mean signed disagreement \(formatSigned(band.meanSignedPercent, decimals: 1)) percent. Mean absolute error \(String(format: "%.1f", band.meanAbsolutePercent)) percent."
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

    private func trialsListCard(summary: DeviceAgreementSummary) -> some View {
        let sortedPoints = summary.points.sorted { $0.date > $1.date }

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Per-Run Trials")
                .font(.headline)
                .foregroundStyle(.primary)

            VStack(spacing: RunLabSpacing.sm) {
                ForEach(sortedPoints) { point in
                    trialRow(point)
                }
            }
        }
    }

    private func trialRow(_ point: DeviceAgreementPoint) -> some View {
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
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text("\(dateText) · \(speedText)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Text("Watch \(watchText) · Belt \(beltText)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    ProvenanceBadge(provenance: point.treadmillProvenance, compact: true)
                        .padding(.top, 1)
                }

                Spacer(minLength: RunLabSpacing.xs)

                HStack(spacing: RunLabSpacing.xs) {
                    Text(deltaText)
                        .font(.headline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(disagreementColor(absPercent: point.absoluteDisagreementPercent))

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .padding(RunLabSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .runLabSurface()
            .contentShape(RoundedRectangle(cornerRadius: RunLabRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(title), \(dateText), \(speedText). Watch \(watchText), treadmill \(beltText). Signed disagreement \(deltaText). Source: \(point.treadmillProvenance.displayName)."
        )
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens this matched run.")
    }

    private var pilotProtocolCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            Label("How to Populate This Study", systemImage: "checklist")
                .font(.headline)
                .foregroundStyle(.primary)

            Text("1. Record an Indoor Run on Apple Watch so HealthKit stores Watch distance.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("2. Capture the same run over Bluetooth FTMS or enter the treadmill console total manually.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("3. Confirm the session match in Workouts. Once 2 or more matched runs exist, RunLab computes Bland–Altman disagreement across speeds.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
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
        "Bland–Altman scatter plot of \(summary.points.count) matched runs. Mean signed disagreement \(formatSigned(summary.meanSignedPercent, decimals: 1)) percent. 95 percent limits of agreement from \(formatSigned(summary.lowerLimitOfAgreementPercent, decimals: 1)) to \(formatSigned(summary.upperLimitOfAgreementPercent, decimals: 1)) percent."
    }
}
