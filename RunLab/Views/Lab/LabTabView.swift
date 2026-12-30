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
                    title: "No PRs Yet",
                    systemImage: "stopwatch",
                    description: "Log or sync an indoor run to unlock PRs."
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
                    title: "No Trends Yet",
                    systemImage: "chart.xyaxis.line",
                    description: "Add indoor runs to track volume, VO\u{2082} Max, and drift."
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
                    title: "No Agreement Data",
                    systemImage: "arrow.left.and.right.square",
                    description: "Pair Watch and treadmill runs to compare distance."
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
        var combined: [DublinModelBenchmark] = [DublinBenchmarkReference.bestMechanisticFlatModel]
        for model in DublinBenchmarkReference.vo2Models where !combined.contains(where: { $0.id == model.id }) {
            combined.append(model)
        }
        return combined
    }

    private var chartAccessibilitySummary: String {
        let entries = models.map { model in
            "\(shortLabel(for: model)): \(String(format: "%.2f", model.maeMLKgMin)) mL/kg/min MAE"
        }
        return "Mean absolute error across \(DublinBenchmarkReference.eligiblePrimaryAdultTests) adult lab tests. " + entries.joined(separator: ". ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
            overviewHeaderCard
            maeComparisonChartCard
            OpticalHRNoiseCardView()
            vo2SummaryTableCard
            domainShiftAuditCard
            lactateValidationCard
            teenExploratoryCaveatCard
        }
    }

    private var overviewHeaderCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text("Dublin Lab Benchmark")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)

            Text("\(DublinBenchmarkReference.eligiblePrimaryAdultTests) adult tests · \(DublinBenchmarkReference.uniquePrimarySubjects) runners · \(DublinBenchmarkReference.license)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private var maeComparisonChartCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("VO\u{2082} Max Error")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
                Text("MAE (mL/kg/min) · lower is better")
                    .font(.caption)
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
            .frame(height: 224)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(chartAccessibilitySummary)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private var vo2SummaryTableCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            HStack(alignment: .firstTextBaseline) {
                Text("Model Error Table")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: RunLabSpacing.xs)
                Text("mL/kg/min")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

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

                        Text("n=\(model.sampleCount)")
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
                        metricCell(label: "MAPE", value: String(format: "%.1f%%", model.mapePercent))
                        metricCell(
                            label: "95% LoA",
                            value: "\(formatSigned(model.loaLowerMLKgMin, decimals: 1))…\(formatSigned(model.loaUpperMLKgMin, decimals: 1))"
                        )
                        metricCell(label: "±5%", value: String(format: "%.1f%%", model.within5Percent))
                        metricCell(label: "r", value: String(format: "%.3f", model.pearsonR))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(vo2RowAccessibilityLabel(model))

                if index < models.count - 1 {
                    Divider()
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private var domainShiftAuditCard: some View {
        let items = DublinBenchmarkReference.domainShiftWarnings
        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: RunLabSpacing.sm) {
                    Image(systemName: "exclamationmark.shield")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(RunLabTheme.critical)
                        .accessibilityHidden(true)
                    Text("ML Domain-Shift Audit")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                }

                Text("Rejected: +9 to +12 bias on everyday runners")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                        Text(item.modelName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        Spacer(minLength: RunLabSpacing.xs)
                        verdictPill("Rejected")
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
                        metricCell(label: "OOF MAE", value: String(format: "%.2f", item.dublinOOFMAE))
                        metricCell(label: "Rec. 38", value: String(format: "%.1f", item.recreational38Prediction))
                        metricCell(label: "Bias", value: formatSigned(item.recreational38Bias, decimals: 1))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(item.modelName), rejected. Dublin OOF MAE \(String(format: "%.2f", item.dublinOOFMAE)). Recreational 38 prediction \(String(format: "%.1f", item.recreational38Prediction)), bias \(formatSigned(item.recreational38Bias, decimals: 1)) mL/kg/min."
                )

                if index < items.count - 1 {
                    Divider()
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private var lactateValidationCard: some View {
        let biases = DublinBenchmarkReference.lactateBenchmarks.map { abs($0.speedBiasKmh) }
        let minBias = biases.min() ?? 1.2
        let maxBias = biases.max() ?? 2.2
        let detection = String(format: "%.0f%%", DublinBenchmarkReference.lactateDetectionRatePercent)

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                    Text("Lactate Threshold")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: RunLabSpacing.xs)
                    ProvenanceBadge(provenance: .experimentalEstimate, compact: true)
                }

                Text("Detects \(detection) of tests, runs \(String(format: "%.1f–%.1f", minBias, maxBias)) km/h slow")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            ForEach(Array(DublinBenchmarkReference.lactateBenchmarks.enumerated()), id: \.element.id) { index, item in
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(shortLactateLabel(item.comparisonLabel))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer(minLength: RunLabSpacing.xs)
                        Text("n=\(item.sampleCount)")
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
                        metricCell(label: "Spd Bias", value: "\(formatSigned(item.speedBiasKmh, decimals: 2))")
                        metricCell(label: "Spd MAE", value: String(format: "%.2f", item.speedMAEKmh))
                        metricCell(label: "r", value: String(format: "%.3f", item.speedR))
                        metricCell(label: "HR Bias", value: "\(formatSigned(item.hrBiasBPM, decimals: 1)) bpm")
                        metricCell(label: "HR MAE", value: String(format: "%.1f bpm", item.hrMAEBPM))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(item.comparisonLabel), n equals \(item.sampleCount). Speed bias \(formatSigned(item.speedBiasKmh, decimals: 2)) km/h, MAE \(String(format: "%.2f", item.speedMAEKmh)) km/h, r \(String(format: "%.3f", item.speedR)). HR bias \(formatSigned(item.hrBiasBPM, decimals: 1)) bpm, MAE \(String(format: "%.1f", item.hrMAEBPM)) bpm."
                )

                if index < DublinBenchmarkReference.lactateBenchmarks.count - 1 {
                    Divider()
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private var teenExploratoryCaveatCard: some View {
        let shape = RoundedRectangle(cornerRadius: RunLabRadius.card, style: .continuous)
        let n = DublinBenchmarkReference.teenExploratoryEligibleTests
        let mae = String(format: "%.1f", DublinBenchmarkReference.teenExploratoryMAEMLKgMin)
        let mape = String(format: "%.1f%%", DublinBenchmarkReference.teenExploratoryMAPEPercent)

        return HStack(alignment: .center, spacing: RunLabSpacing.md) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title3)
                .foregroundStyle(RunLabTheme.warning)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Teen (<18) Caveat")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("Exploratory under 18 (n=\(n) · MAE \(mae) · MAPE \(mape))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RunLabTheme.surfacePrimary, in: shape)
        .overlay {
            shape.strokeBorder(RunLabTheme.warning.opacity(0.4), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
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

    private func shortLactateLabel(_ label: String) -> String {
        label.replacingOccurrences(of: "HR Deflection vs. ", with: "vs. ")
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
        "\(model.name), n equals \(model.sampleCount). Bias \(formatSigned(model.biasMLKgMin, decimals: 2)), MAE \(String(format: "%.2f", model.maeMLKgMin)), MAPE \(String(format: "%.2f", model.mapePercent)) percent, 95 percent limits of agreement \(formatSigned(model.loaLowerMLKgMin, decimals: 2)) to \(formatSigned(model.loaUpperMLKgMin, decimals: 2)) mL/kg/min, within 5 percent \(String(format: "%.1f", model.within5Percent)) percent, Pearson r \(String(format: "%.3f", model.pearsonR))."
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
        case gaussianOnly = "Gaussian"
        case withOutlier = "+ ±10 bpm"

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
                NoiseSeriesPoint(id: "\(point.id)-huber", sigmaBPM: point.noiseSigmaBPM, model: "Huber (M4)", mae: point.huberMAE),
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
        return "Optical wrist heart rate noise chart, \(scenario.rawValue). " + entries.joined(separator: ". ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Optical HR Noise")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)

                Text("Simulated MAE vs. sensor noise σ")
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
                "Huber (M4)": RunLabTheme.warning,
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
            .frame(height: 216)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(chartAccessibilitySummary)

            if let maxSigma = filteredPoints.last {
                Divider()
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.sm))
                    : AnyLayout(HStackLayout(spacing: RunLabSpacing.lg))
                layout {
                    rejectionStat(
                        label: "OLS Rejected (σ=\(String(format: "%.0f", maxSigma.noiseSigmaBPM)))",
                        value: String(format: "%.1f%%", maxSigma.olsRejectedPercent),
                        tint: RunLabTheme.critical
                    )
                    rejectionStat(
                        label: "Stabilized Rejected",
                        value: String(format: "%.1f%%", maxSigma.stabilizedRejectedPercent),
                        tint: RunLabTheme.positiveDelta
                    )
                    if !dynamicTypeSize.isAccessibilitySize {
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func rejectionStat(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value).")
    }
}
