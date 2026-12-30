import Charts
import RunLabCore
import SwiftUI

struct LabTabView: View {
    private enum LabSection: String, CaseIterable, Identifiable {
        case records = "PRs"
        case trends = "Trends"
        case agreement = "Agree"
        case validation = "Bench"

        var id: String { rawValue }

        var accessibilityName: String {
            switch self {
            case .records: "Personal Records"
            case .trends: "Trends"
            case .agreement: "Watch vs Treadmill Agreement"
            case .validation: "Dublin Validation Benchmarks"
            }
        }
    }

    @Bindable var appStore: RunLabAppStore
    let onSelectSession: (UUID) -> Void
    let onOpenSettings: () -> Void

    @State private var selectedSection: LabSection = .records

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
                    DemoModeBanner(isDemoModeEnabled: appStore.isDemoMode) {
                        Task {
                            await appStore.toggleDemoMode(false)
                        }
                    }

                    Picker("Lab Section", selection: $selectedSection) {
                        ForEach(LabSection.allCases) { section in
                            Text(section.rawValue)
                                .accessibilityLabel(section.accessibilityName)
                                .tag(section)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Lab view section")

                    sectionContent
                }
                .padding(.horizontal, RunLabSpacing.lg)
                .padding(.vertical, RunLabSpacing.md)
            }
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
            .navigationTitle("Lab")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onOpenSettings) {
                        Image(systemName: "gearshape")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Settings")
                    .accessibilityHint("Opens units, profile, and Apple Health settings.")
                }
            }
        }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch selectedSection {
        case .validation:
            DublinValidationSectionView()
        case .records:
            if appStore.activeSessions.isEmpty {
                emptyState(
                    title: "No Personal Records Yet",
                    systemImage: "stopwatch",
                    description: "Record a Bluetooth FTMS treadmill session, sync Apple Health workouts, or explore synthetic demo runs to populate indoor personal records."
                )
            } else {
                PersonalRecordsSectionView(
                    appStore: appStore,
                    onSelectSession: onSelectSession
                )
            }
        case .trends:
            if appStore.activeSessions.isEmpty {
                emptyState(
                    title: "No Longitudinal Trends Yet",
                    systemImage: "chart.xyaxis.line",
                    description: "Add indoor workouts to track weekly volume, indoor versus outdoor VO\u{2082} Max comparisons, aerobic efficiency, and cardiac drift."
                )
            } else {
                TrendsAndComparisonSectionView(
                    appStore: appStore,
                    onSelectSession: onSelectSession
                )
            }
        case .agreement:
            if appStore.activeSessions.isEmpty {
                emptyState(
                    title: "No Agreement Data Yet",
                    systemImage: "arrow.left.and.right.square",
                    description: "Pair Apple Watch indoor runs with treadmill telemetry or manual console totals to evaluate device disagreement across speeds."
                )
            } else {
                DeviceAgreementSectionView(
                    appStore: appStore,
                    onSelectSession: onSelectSession
                )
            }
        }
    }

    private func emptyState(title: String, systemImage: String, description: String) -> some View {
        RunLabEmptyStateView(
            title: title,
            systemImage: systemImage,
            description: description,
            onExploreDemoMode: {
                Task {
                    await appStore.toggleDemoMode(true)
                }
            }
        )
        .padding(.vertical, RunLabSpacing.xl)
        .frame(maxWidth: .infinity)
        .runLabSurface()
    }
}

private struct DublinValidationSectionView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var models: [DublinModelBenchmark] {
        DublinBenchmarkReference.vo2Models
    }

    private var chartAccessibilitySummary: String {
        let entries = models.map { model in
            "\(shortLabel(for: model)): \(String(format: "%.2f", model.maeMLKgMin)) milliliters per kilogram per minute MAE"
        }
        return "Mean absolute error comparison across \(DublinBenchmarkReference.eligiblePrimaryAdultTests) eligible adult laboratory tests. " + entries.joined(separator: ". ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
            overviewHeaderCard
            maeComparisonChartCard
            vo2SummaryTableCard
            lactateValidationCard
            teenExploratoryCaveatCard
        }
    }

    private var overviewHeaderCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            Text("Trinity College Dublin Validation")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)

            Text("Aggregate benchmark metrics reproduced against graded incremental treadmill laboratory tests (doi:\(DublinBenchmarkReference.datasetDOI), \(DublinBenchmarkReference.license)). Zero participant-level data is bundled in RunLab.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            LazyVGrid(
                columns: dynamicTypeSize.isAccessibilitySize
                    ? [GridItem(.flexible())]
                    : [GridItem(.flexible(), spacing: RunLabSpacing.sm), GridItem(.flexible(), spacing: RunLabSpacing.sm)],
                spacing: RunLabSpacing.sm
            ) {
                benchmarkStatTile(
                    label: "Eligible Adult Tests",
                    value: "\(DublinBenchmarkReference.eligiblePrimaryAdultTests)",
                    detail: "of \(DublinBenchmarkReference.totalRunningTests) total tests"
                )
                benchmarkStatTile(
                    label: "Unique Subjects",
                    value: "\(DublinBenchmarkReference.uniquePrimarySubjects)",
                    detail: "primary adult cohort"
                )
            }
            .padding(.top, RunLabSpacing.xs)

            Label("Published Lab Reference", systemImage: "books.vertical")
                .font(.caption2.weight(.medium))
                .foregroundStyle(RunLabTheme.provenanceDerived)
                .padding(.horizontal, RunLabSpacing.sm)
                .padding(.vertical, 3)
                .background(RunLabTheme.provenanceDerived.opacity(0.13), in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(RunLabTheme.provenanceDerived.opacity(0.28), lineWidth: 0.75)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.top, 2)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func benchmarkStatTile(label: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
            Text(detail)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(RunLabSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RunLabTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value), \(detail).")
    }

    private var maeComparisonChartCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("VO\u{2082} Max Mean Absolute Error")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("Lower is better · n = \(DublinBenchmarkReference.eligiblePrimaryAdultTests) adult lab tests (mL/kg/min)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Chart(models) { model in
                BarMark(
                    x: .value("MAE (mL/kg/min)", model.maeMLKgMin),
                    y: .value("Model", shortLabel(for: model))
                )
                .foregroundStyle(barColor(for: model))
                .cornerRadius(6)
                .annotation(position: .trailing, alignment: .leading, spacing: 6) {
                    Text(String(format: "%.2f", model.maeMLKgMin))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                }
            }
            .chartXScale(domain: 0...max(1.0, (DublinBenchmarkReference.vo2Models.map(\.maeMLKgMin).max() ?? 10.76) * 1.18))
            .chartXAxisLabel("MAE (mL/kg/min)")
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(String(format: "%.0f", v))
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks { _ in
                    AxisValueLabel()
                        .font(.caption.weight(.medium))
                }
            }
            .frame(height: 190)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(chartAccessibilitySummary)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private var vo2SummaryTableCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("VO\u{2082} Max Model Error Table")
                .font(.headline)
                .foregroundStyle(.primary)

            ForEach(Array(models.enumerated()), id: \.element.id) { index, model in
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                        Circle()
                            .fill(barColor(for: model))
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)

                        Text(model.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)

                        Spacer(minLength: RunLabSpacing.xs)

                        Text("n = \(model.sampleCount)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    LazyVGrid(
                        columns: dynamicTypeSize.isAccessibilitySize
                            ? [GridItem(.flexible())]
                            : [
                                GridItem(.flexible(), spacing: RunLabSpacing.sm),
                                GridItem(.flexible(), spacing: RunLabSpacing.sm),
                                GridItem(.flexible(), spacing: RunLabSpacing.sm)
                            ],
                        alignment: .leading,
                        spacing: RunLabSpacing.sm
                    ) {
                        metricCell(label: "Bias", value: formatSigned(model.biasMLKgMin, decimals: 2))
                        metricCell(label: "MAE", value: String(format: "%.2f", model.maeMLKgMin))
                        metricCell(label: "MAPE", value: String(format: "%.2f%%", model.mapePercent))
                        metricCell(
                            label: "95% LoA",
                            value: "[\(formatSigned(model.loaLowerMLKgMin, decimals: 2)), \(formatSigned(model.loaUpperMLKgMin, decimals: 2))]"
                        )
                        metricCell(label: "Within 5%", value: String(format: "%.1f%%", model.within5Percent))
                        metricCell(label: "Pearson r", value: String(format: "%.3f", model.pearsonR))
                    }
                }
                .padding(.vertical, RunLabSpacing.xs)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(vo2RowAccessibilityLabel(model))

                if index < models.count - 1 {
                    Divider()
                }
            }

            Text("Units for Bias, MAE, and 95% Bland–Altman Limits of Agreement (LoA) are mL/kg/min.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func metricCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.footnote.weight(.medium).monospacedDigit())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var lactateValidationCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            HStack(alignment: .top, spacing: RunLabSpacing.md) {
                Image(systemName: "waveform.path.ecg")
                    .font(.title3)
                    .foregroundStyle(RunLabTheme.vo2)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    Text("Experimental Lactate Threshold Validation")
                        .font(.headline)
                        .foregroundStyle(.primary)

                    Text("Heart-rate deflection was detected in \(String(format: "%.1f%%", DublinBenchmarkReference.lactateDetectionRatePercent)) of incremental tests, but systematically underestimated reference speed by −1.23 to −2.23 km/h across lab criteria.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                Text(String(format: "%.1f%%", DublinBenchmarkReference.lactateDetectionRatePercent))
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(RunLabTheme.vo2)
                Text("HR-deflection detection rate")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            Divider()

            ForEach(Array(DublinBenchmarkReference.lactateBenchmarks.enumerated()), id: \.element.id) { index, item in
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.comparisonLabel)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer(minLength: RunLabSpacing.xs)
                        Text("n = \(item.sampleCount)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    LazyVGrid(
                        columns: dynamicTypeSize.isAccessibilitySize
                            ? [GridItem(.flexible())]
                            : [
                                GridItem(.flexible(), spacing: RunLabSpacing.sm),
                                GridItem(.flexible(), spacing: RunLabSpacing.sm),
                                GridItem(.flexible(), spacing: RunLabSpacing.sm)
                            ],
                        alignment: .leading,
                        spacing: RunLabSpacing.sm
                    ) {
                        metricCell(label: "Speed Bias", value: "\(formatSigned(item.speedBiasKmh, decimals: 2)) km/h")
                        metricCell(label: "Speed MAE", value: String(format: "%.2f km/h", item.speedMAEKmh))
                        metricCell(label: "Speed r", value: String(format: "%.3f", item.speedR))
                        metricCell(label: "HR Bias", value: "\(formatSigned(item.hrBiasBPM, decimals: 1)) bpm")
                        metricCell(label: "HR MAE", value: String(format: "%.1f bpm", item.hrMAEBPM))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(item.comparisonLabel), \(item.sampleCount) tests. Speed bias \(formatSigned(item.speedBiasKmh, decimals: 2)) kilometers per hour, speed MAE \(String(format: "%.2f", item.speedMAEKmh)) kilometers per hour, correlation \(String(format: "%.3f", item.speedR)). Heart rate bias \(formatSigned(item.hrBiasBPM, decimals: 1)) beats per minute, heart rate MAE \(String(format: "%.1f", item.hrMAEBPM)) beats per minute."
                )

                if index < DublinBenchmarkReference.lactateBenchmarks.count - 1 {
                    Divider()
                }
            }

            ProvenanceBadge(provenance: .experimentalEstimate, compact: true)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private var teenExploratoryCaveatCard: some View {
        let shape = RoundedRectangle(cornerRadius: RunLabRadius.card, style: .continuous)
        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            HStack(alignment: .top, spacing: RunLabSpacing.md) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title3)
                    .foregroundStyle(RunLabTheme.warning)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    Text("Teen (<18) Exploratory Caveat")
                        .font(.headline)
                        .foregroundStyle(.primary)

                    Text("Only n = \(DublinBenchmarkReference.teenExploratoryEligibleTests) eligible adolescent tests exist in the Dublin reference set, with higher error than adults. Adult HRmax formulas (Tanaka) and submaximal ACSM regressions do not generalize reliably to runners under 18.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            LazyVGrid(
                columns: dynamicTypeSize.isAccessibilitySize
                    ? [GridItem(.flexible())]
                    : [
                        GridItem(.flexible(), spacing: RunLabSpacing.sm),
                        GridItem(.flexible(), spacing: RunLabSpacing.sm),
                        GridItem(.flexible(), spacing: RunLabSpacing.sm)
                    ],
                alignment: .leading,
                spacing: RunLabSpacing.sm
            ) {
                metricCell(label: "Eligible Tests", value: "n = \(DublinBenchmarkReference.teenExploratoryEligibleTests)")
                metricCell(label: "MAE", value: String(format: "%.2f mL/kg/min", DublinBenchmarkReference.teenExploratoryMAEMLKgMin))
                metricCell(label: "MAPE", value: String(format: "%.2f%%", DublinBenchmarkReference.teenExploratoryMAPEPercent))
            }
            .padding(.top, RunLabSpacing.xs)

            ProvenanceBadge(provenance: .experimentalEstimate, quality: .exploratoryTeen, compact: true)
                .padding(.top, 2)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RunLabTheme.surfacePrimary, in: shape)
        .overlay {
            shape.strokeBorder(RunLabTheme.warning.opacity(0.4), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private func shortLabel(for model: DublinModelBenchmark) -> String {
        switch model.id {
        case "model_a_tanaka": "A: ACSM +\nTanaka"
        case "model_b_fox": "B: ACSM +\nFox HRmax"
        case "model_c_swain": "C: Single\nSwain"
        default: model.name
        }
    }

    private func barColor(for model: DublinModelBenchmark) -> Color {
        switch model.id {
        case "model_a_tanaka": RunLabTheme.vo2
        case "model_b_fox": RunLabTheme.speed
        case "model_c_swain": RunLabTheme.warning
        default: RunLabTheme.provenanceDerived
        }
    }

    private func formatSigned(_ value: Double, decimals: Int) -> String {
        let sign = value < 0 ? "−" : "+"
        return "\(sign)\(String(format: "%.\(decimals)f", abs(value)))"
    }

    private func vo2RowAccessibilityLabel(_ model: DublinModelBenchmark) -> String {
        "\(model.name), n equals \(model.sampleCount). Bias \(formatSigned(model.biasMLKgMin, decimals: 2)), MAE \(String(format: "%.2f", model.maeMLKgMin)), MAPE \(String(format: "%.2f", model.mapePercent)) percent, 95 percent limits of agreement \(formatSigned(model.loaLowerMLKgMin, decimals: 2)) to \(formatSigned(model.loaUpperMLKgMin, decimals: 2)) milliliters per kilogram per minute, within 5 percent \(String(format: "%.1f", model.within5Percent)) percent, Pearson r \(String(format: "%.3f", model.pearsonR))."
    }
}
