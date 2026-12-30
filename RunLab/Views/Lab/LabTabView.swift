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
    @State private var showCompareSheet = false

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
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showCompareSheet = true
                    } label: {
                        Image(systemName: "arrow.left.arrow.right")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(appStore.activeSessions.count < 2)
                    .accessibilityLabel("Compare runs")
                    .accessibilityHint(
                        appStore.activeSessions.count < 2
                            ? "Requires at least two recorded or demo runs."
                            : "Opens side-by-side heart rate and metric comparison."
                    )

                    Button(action: onOpenSettings) {
                        Image(systemName: "gearshape")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Settings")
                    .accessibilityHint("Opens units, profile, and Apple Health settings.")
                }
            }
            .sheet(isPresented: $showCompareSheet) {
                RunCompareView(appStore: appStore)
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
                VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
                    IndoorRecapCardView(
                        sessions: appStore.activeSessions,
                        analyses: appStore.analysisBySessionID,
                        stats: appStore.runningStats,
                        units: appStore.preferences.units,
                        onSelectSession: onSelectSession
                    )

                    PersonalRecordsSectionView(
                        appStore: appStore,
                        onSelectSession: onSelectSession
                    )
                }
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
        var combined: [DublinModelBenchmark] = []
        let flatModel = DublinBenchmarkReference.bestMechanisticFlatModel
        combined.append(flatModel)
        for model in DublinBenchmarkReference.vo2Models where !combined.contains(where: { $0.id == model.id }) {
            combined.append(model)
        }
        return combined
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
            OpticalHRNoiseCardView()
            domainShiftAuditCard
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
            .chartXScale(domain: 0...max(1.0, (models.map(\.maeMLKgMin).max() ?? 10.76) * 1.18))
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
            .frame(height: 228)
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

    private var domainShiftAuditCard: some View {
        let items = DublinBenchmarkReference.domainShiftWarnings
        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            HStack(alignment: .top, spacing: RunLabSpacing.md) {
                Image(systemName: "exclamationmark.shield")
                    .font(.title3)
                    .foregroundStyle(RunLabTheme.critical)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    Text("ML Domain-Shift Audit")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)

                    Text("Dublin-trained Ridge regression models achieved strong out-of-fold error (4.57 mL/kg/min MAE) on competitive adults, but were rejected from shipping after inflating recreational runner estimates by +9.3 to +12.3 mL/kg/min.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                            Text(item.modelName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            verdictPill("Rejected")
                        }
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                            Text(item.modelName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer(minLength: RunLabSpacing.xs)
                            verdictPill("Rejected")
                        }
                    }

                    Text(item.verdict)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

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
                        metricCell(label: "Dublin OOF MAE", value: String(format: "%.2f", item.dublinOOFMAE))
                        metricCell(label: "Rec. 38 Pred.", value: String(format: "%.1f", item.recreational38Prediction))
                        metricCell(label: "Rec. 38 Bias", value: formatSigned(item.recreational38Bias, decimals: 1))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(item.modelName), verdict \(item.verdict). Dublin out-of-fold MAE \(String(format: "%.2f", item.dublinOOFMAE)) milliliters per kilogram per minute. Recreational 38 prediction \(String(format: "%.1f", item.recreational38Prediction)), bias \(formatSigned(item.recreational38Bias, decimals: 1)) milliliters per kilogram per minute."
                )

                if index < items.count - 1 {
                    Divider()
                }
            }

            Text("Units are mL/kg/min. Low cross-validation error inside one athletic cohort does not guarantee safe generalization.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func verdictPill(_ verdict: String) -> some View {
        Text(verdict)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(RunLabTheme.critical)
            .padding(.horizontal, RunLabSpacing.sm)
            .padding(.vertical, 3)
            .background(RunLabTheme.critical.opacity(0.14), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(RunLabTheme.critical.opacity(0.32), lineWidth: 0.75)
            }
            .fixedSize(horizontal: true, vertical: false)
    }

    private func shortLabel(for model: DublinModelBenchmark) -> String {
        if model.id == "model_a_tanaka" { return "A: ACSM +\nTanaka" }
        if model.id == "model_b_fox" { return "B: ACSM +\nFox HRmax" }
        if model.id == "model_c_swain" { return "C: Single\nSwain" }
        if model.id == DublinBenchmarkReference.bestMechanisticFlatModel.id {
            return "S3: Léger–\nMercier + Nes"
        }
        return model.name
    }

    private func barColor(for model: DublinModelBenchmark) -> Color {
        if model.id == "model_a_tanaka" { return RunLabTheme.vo2 }
        if model.id == "model_b_fox" { return RunLabTheme.speed }
        if model.id == "model_c_swain" { return RunLabTheme.warning }
        if model.id == DublinBenchmarkReference.bestMechanisticFlatModel.id {
            return RunLabTheme.positiveDelta
        }
        return RunLabTheme.provenanceDerived
    }

    private func formatSigned(_ value: Double, decimals: Int) -> String {
        let sign = value < 0 ? "−" : "+"
        return "\(sign)\(String(format: "%.\(decimals)f", abs(value)))"
    }

    private func vo2RowAccessibilityLabel(_ model: DublinModelBenchmark) -> String {
        "\(model.name), n equals \(model.sampleCount). Bias \(formatSigned(model.biasMLKgMin, decimals: 2)), MAE \(String(format: "%.2f", model.maeMLKgMin)), MAPE \(String(format: "%.2f", model.mapePercent)) percent, 95 percent limits of agreement \(formatSigned(model.loaLowerMLKgMin, decimals: 2)) to \(formatSigned(model.loaUpperMLKgMin, decimals: 2)) milliliters per kilogram per minute, within 5 percent \(String(format: "%.1f", model.within5Percent)) percent, Pearson r \(String(format: "%.3f", model.pearsonR))."
    }
}

private struct NoiseSeriesPoint: Identifiable {
    let id: String
    let sigmaBPM: Double
    let model: String
    let mae: Double
}

private struct OpticalHRNoiseCardView: View {
    private enum NoiseScenario: String, CaseIterable, Identifiable {
        case gaussianOnly = "Gaussian Only"
        case withOutlier = "+ ±10 bpm Outlier"

        var id: String { rawValue }

        var includesOutlier: Bool {
            self == .withOutlier
        }
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var scenario: NoiseScenario = .gaussianOnly

    private var filteredPoints: [OpticalHRNoisePoint] {
        DublinBenchmarkReference.opticalHRNoisePoints
            .filter { $0.includesOutlier == scenario.includesOutlier }
            .sorted { $0.noiseSigmaBPM < $1.noiseSigmaBPM }
    }

    private var chartData: [NoiseSeriesPoint] {
        filteredPoints.flatMap { point in
            [
                NoiseSeriesPoint(id: "\(point.id)-ols", sigmaBPM: point.noiseSigmaBPM, model: "OLS (M1)", mae: point.olsMAE),
                NoiseSeriesPoint(id: "\(point.id)-huber", sigmaBPM: point.noiseSigmaBPM, model: "Huber IRLS (M4)", mae: point.huberMAE),
                NoiseSeriesPoint(id: "\(point.id)-stab", sigmaBPM: point.noiseSigmaBPM, model: "Stabilized (M5)", mae: point.stabilizedMAE)
            ]
        }
    }

    private var yDomain: ClosedRange<Double> {
        let values = chartData.map(\.mae)
        let low = max(0, (values.min() ?? 4.0) - 0.8)
        let high = (values.max() ?? 10.0) + 0.8
        return low...max(low + 2.0, high)
    }

    private var chartAccessibilitySummary: String {
        let entries = filteredPoints.map { point in
            String(
                format: "Sigma %.0f bpm: OLS %.2f, Huber %.2f, Stabilized %.2f mL/kg/min MAE",
                point.noiseSigmaBPM,
                point.olsMAE,
                point.huberMAE,
                point.stabilizedMAE
            )
        }
        return "Optical wrist heart rate noise degradation chart, \(scenario.rawValue). " + entries.joined(separator: ". ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Optical Wrist-HR Noise Robustness")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)

                Text("Simulated MAE degradation across sensor noise σ (mL/kg/min)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Picker("Noise scenario", selection: $scenario) {
                ForEach(NoiseScenario.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Optical heart rate noise scenario")

            Chart(chartData) { item in
                LineMark(
                    x: .value("Noise σ (bpm)", item.sigmaBPM),
                    y: .value("MAE (mL/kg/min)", item.mae)
                )
                .foregroundStyle(by: .value("Model", item.model))
                .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

                PointMark(
                    x: .value("Noise σ (bpm)", item.sigmaBPM),
                    y: .value("MAE (mL/kg/min)", item.mae)
                )
                .foregroundStyle(by: .value("Model", item.model))
                .symbolSize(36)
            }
            .chartForegroundStyleScale([
                "OLS (M1)": RunLabTheme.critical,
                "Huber IRLS (M4)": RunLabTheme.warning,
                "Stabilized (M5)": RunLabTheme.positiveDelta
            ])
            .chartLegend(position: .bottom, alignment: .leading, spacing: RunLabSpacing.sm)
            .chartXScale(domain: 0...6)
            .chartYScale(domain: yDomain)
            .chartXAxisLabel("Noise σ (bpm)")
            .chartYAxisLabel("MAE")
            .chartXAxis {
                AxisMarks(values: [0, 2, 4, 6]) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let sigma = value.as(Double.self) {
                            Text(String(format: "%.0f", sigma))
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let mae = value.as(Double.self) {
                            Text(String(format: "%.1f", mae))
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .frame(height: 220)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(chartAccessibilitySummary)

            if let maxSigma = filteredPoints.last {
                LazyVGrid(
                    columns: dynamicTypeSize.isAccessibilitySize
                        ? [GridItem(.flexible())]
                        : [
                            GridItem(.flexible(), spacing: RunLabSpacing.sm),
                            GridItem(.flexible(), spacing: RunLabSpacing.sm)
                        ],
                    spacing: RunLabSpacing.sm
                ) {
                    rejectionTile(
                        label: "OLS Rejected (σ = \(String(format: "%.0f", maxSigma.noiseSigmaBPM)))",
                        value: String(format: "%.1f%%", maxSigma.olsRejectedPercent),
                        tint: RunLabTheme.critical
                    )
                    rejectionTile(
                        label: "Stabilized Rejected (σ = \(String(format: "%.0f", maxSigma.noiseSigmaBPM)))",
                        value: String(format: "%.1f%%", maxSigma.stabilizedRejectedPercent),
                        tint: RunLabTheme.positiveDelta
                    )
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func rejectionTile(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
        }
        .padding(RunLabSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RunLabTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value).")
    }
}
