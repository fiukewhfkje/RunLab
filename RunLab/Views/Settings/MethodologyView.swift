import RunLabCore
import SwiftUI

struct MethodologyView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init() {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
                overviewCard
                provenanceTaxonomySection
                formulasSection
                dublinValidationSection
                privacyAndSafetySection
                referencesSection
            }
            .padding(.horizontal, RunLabSpacing.lg)
            .padding(.top, RunLabSpacing.sm)
            .padding(.bottom, RunLabSpacing.xxl)
        }
        .background(RunLabTheme.canvasBackground.ignoresSafeArea())
        .navigationTitle("Methodology")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    // MARK: - Overview

    private var overviewCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            Text("Scientific Transparency")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)

            Text(
                "RunLab separates directly measured hardware telemetry from derived ratios and experimental physiological estimates. When required data are missing, noisy, or outside validated bounds, metrics are explicitly withheld rather than fabricated."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface(elevated: true)
    }

    // MARK: - Provenance Taxonomy

    private var provenanceTaxonomySection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("Provenance Taxonomy")

            VStack(alignment: .leading, spacing: 0) {
                provenanceRow(
                    provenance: .watchMeasured,
                    description: "Read-only workout totals, heart rate, step counts, and running dynamics reported directly by Apple Watch via Apple Health."
                )
                divider
                provenanceRow(
                    provenance: .treadmillMeasured,
                    description: "Read-only Bluetooth FTMS (0x2ACD) belt speed, incline, and cumulative distance streamed from the treadmill."
                )
                divider
                provenanceRow(
                    provenance: .manualInput,
                    description: "Totals or constant-workload settings typed by you from the treadmill console."
                )
                divider
                provenanceRow(
                    provenance: .derived,
                    description: "Deterministic calculations over measured data, such as Watch-vs-belt agreement, cardiac drift, running efficiency, and single-source step length."
                )
                divider
                provenanceRow(
                    provenance: .experimentalEstimate,
                    description: "Physiological model extrapolations (VO₂ max, flat-equivalent time, race predictions, HR deflection point). Always shown with uncertainty or limitations."
                )
            }
            .runLabSurface()
        }
    }

    private func provenanceRow(
        provenance: MeasurementProvenance,
        description: String
    ) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            ProvenanceBadge(provenance: provenance)

            Text(description)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Formulas

    private var formulasSection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("Models & Formulas")

            formulaCard(
                title: "ACSM Running Equation & Submaximal VO₂ Max",
                formula: "VO₂ = 3.5 + 0.2v + 0.9vg   ·   HRmax = 208 − 0.7 × age",
                methodVersion: MethodVersion.vo2SubmaxLinear,
                provenance: .experimentalEstimate,
                explanation: "Speed v is in meters per minute and fractional grade g is nonnegative incline (incline% ÷ 100), valid above 8.04 km/h (5.0 mph). RunLab pools steady stages lasting at least 150 s (ignoring the first 60 s transient), requires ≥3 distinct workloads, ≥60% heart rate coverage per stage, ≥20 bpm HR span, and caps submaximal points at 85% of assumed HRmax. Ordinary least-squares regression extrapolates VO₂ to Tanaka HRmax (or your custom HRmax) with a 95% interval combining a 3.5 mL/kg/min baseline error and regression leverage."
            )

            formulaCard(
                title: "Minetti (2002) Flat-Equivalent Time",
                formula: "C(i) = 155.4i⁵ − 30.4i⁴ − 43.3i³ + 46.3i² + 19.5i + 3.6",
                methodVersion: MethodVersion.flatEquivalentMinetti,
                provenance: .experimentalEstimate,
                explanation: "Energy cost relative to level running (3.6 J/kg/m) converts recorded moving time on incline i (clamped between −15% and +30%, ratio floor 0.70) into equivalent flat duration and elevation climb. RunLab requires known grade across at least 80% of moving time (or a manually supplied console average). Missing incline is never assumed to be 0%."
            )

            formulaCard(
                title: "Decoupled Race Time Predictions",
                formula: "T₂ = [T₁ ÷ (1 + reserve)] × (D₂ ÷ D₁)ᵇ",
                methodVersion: MethodVersion.racePredictionRiegelEffort,
                provenance: .experimentalEstimate,
                explanation: "Calculated strictly from your best sustained treadmill effort within the last 56 days (≥12 continuous minutes, ≥2 km, ≥70% HR coverage, ≥65% HRmax)—completely decoupled from VO₂ max so errors in HRmax extrapolation cannot corrupt predicted finishing times. Uses flat-equivalent time when grade is fully known, exponent b = 1.06 for 1 Mile–10K and 1.08 for Half Marathon, and caps the submaximal effort adjustment reserve at 10%."
            )

            formulaCard(
                title: "Cardiac Drift & 30-Second Bin Medians",
                formula: "Drift% = 100 × (HR_late ÷ HR_early − 1)",
                methodVersion: MethodVersion.cardiacDriftHalfMedian,
                provenance: .derived,
                explanation: "Evaluates the longest uninterrupted constant-workload segment of at least 20 minutes (dropping the first 3 minutes when duration is ≥23 minutes). Each half is divided into 30-second bins taking the median heart rate per bin to dampen optical sensor spikes. Both halves must have ≥90% populated bins and no adjacent empty bins."
            )

            formulaCard(
                title: "Single-Source Step Deduplication",
                formula: "Step Length = Treadmill Distance ÷ Selected Source Steps",
                methodVersion: MethodVersion.biomechanicsSingleSource,
                provenance: .derived,
                explanation: "Apple Health often stores overlapping step intervals from both iPhone and Apple Watch. RunLab picks exactly one highest-ranked source (preferring Apple Watch and the workout's owning source) to prevent double-counting. Step length is withheld whenever step intervals cross workout boundaries or matched treadmill distance is unavailable."
            )
        }
    }

    private func formulaCard(
        title: String,
        formula: String,
        methodVersion: String,
        provenance: MeasurementProvenance,
        explanation: String
    ) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: RunLabSpacing.xs)

                ProvenanceBadge(provenance: provenance, compact: true)
            }

            Text(formula)
                .font(.footnote.monospaced())
                .foregroundStyle(RunLabTheme.tint)
                .padding(.horizontal, RunLabSpacing.md)
                .padding(.vertical, RunLabSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RunLabTheme.surfaceElevated,
                    in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
                )

            Text(explanation)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(methodVersion)
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    // MARK: - Dublin Dataset Validation

    private var dublinValidationSection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("Trinity College Dublin Lab Validation")

            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                Text(
                    "Aggregate benchmarks computed against the Trinity College Dublin Human Performance Laboratory Graded Incremental Test Dataset (doi:\(DublinBenchmarkReference.datasetDOI), \(DublinBenchmarkReference.license)). Aggregate statistics only; zero participant records are bundled in RunLab."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                            statSummary(label: "Total Tests", value: "\(DublinBenchmarkReference.totalRunningTests)")
                            statSummary(label: "Eligible Adults", value: "\(DublinBenchmarkReference.eligiblePrimaryAdultTests)")
                            statSummary(label: "Subjects", value: "\(DublinBenchmarkReference.uniquePrimarySubjects)")
                        }
                    } else {
                        HStack(spacing: RunLabSpacing.lg) {
                            statSummary(label: "Total Tests", value: "\(DublinBenchmarkReference.totalRunningTests)")
                            statSummary(label: "Eligible Adults", value: "\(DublinBenchmarkReference.eligiblePrimaryAdultTests)")
                            statSummary(label: "Subjects", value: "\(DublinBenchmarkReference.uniquePrimarySubjects)")
                        }
                    }
                }
                .padding(.top, RunLabSpacing.xs)
            }
            .padding(RunLabSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()

            vo2BenchmarkTable

            lactateBenchmarkCard

            teenExploratoryWarningCard
        }
    }

    private func statSummary(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .combine)
    }

    private var vo2BenchmarkTable: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            Text("Submaximal VO₂ Max Model Comparison (Adults)")
                .font(.headline)
                .foregroundStyle(.primary)

            VStack(spacing: 0) {
                ForEach(Array(DublinBenchmarkReference.vo2Models.enumerated()), id: \.element.id) { index, model in
                    vo2ModelRow(model, isPrimary: model.id == "model_a_tanaka")

                    if index < DublinBenchmarkReference.vo2Models.count - 1 {
                        divider
                    }
                }
            }
            .runLabSurface()
        }
    }

    private func vo2ModelRow(_ model: DublinModelBenchmark, isPrimary: Bool) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                Text(model.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: RunLabSpacing.xs)

                if isPrimary {
                    Text("Primary")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(RunLabTheme.onTint)
                        .padding(.horizontal, RunLabSpacing.sm)
                        .padding(.vertical, 2)
                        .background(RunLabTheme.tint, in: Capsule())
                }
            }

            let columns: [GridItem] = dynamicTypeSize.isAccessibilitySize
                ? [GridItem(.flexible(), alignment: .leading)]
                : [
                    GridItem(.flexible(), alignment: .leading),
                    GridItem(.flexible(), alignment: .leading),
                    GridItem(.flexible(), alignment: .leading)
                ]

            LazyVGrid(columns: columns, alignment: .leading, spacing: RunLabSpacing.sm) {
                benchmarkCell(label: "MAPE", value: String(format: "%.2f%%", model.mapePercent))
                benchmarkCell(label: "MAE", value: String(format: "%.2f mL/kg/min", model.maeMLKgMin))
                benchmarkCell(label: "Bias", value: String(format: "%+.2f", model.biasMLKgMin))
                benchmarkCell(label: "Within ±5%", value: String(format: "%.1f%%", model.within5Percent))
                benchmarkCell(label: "Pearson r", value: String(format: "%.3f", model.pearsonR))
                benchmarkCell(label: "Sample (n)", value: "\(model.sampleCount)")
            }

            Text(
                String(
                    format: "95%% Limits of Agreement: %+.2f to %+.2f mL/kg/min",
                    model.loaLowerMLKgMin,
                    model.loaUpperMLKgMin
                )
            )
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var lactateBenchmarkCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    Text("Lactate Threshold — HR Deflection Point (HRDP)")
                        .font(.headline)
                        .foregroundStyle(.primary)

                    Text(
                        String(
                            format: "Detection rate: %.1f%% · Systematic speed underestimation of −1.23 to −2.23 km/h across lab criteria, so RunLab labels HRDP strictly Experimental.",
                            DublinBenchmarkReference.lactateDetectionRatePercent
                        )
                    )
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: RunLabSpacing.xs)

                ProvenanceBadge(provenance: .experimentalEstimate, compact: true)
            }

            Divider()

            VStack(spacing: 0) {
                ForEach(Array(DublinBenchmarkReference.lactateBenchmarks.enumerated()), id: \.element.id) { index, row in
                    lactateRow(row)

                    if index < DublinBenchmarkReference.lactateBenchmarks.count - 1 {
                        Divider()
                    }
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func lactateRow(_ row: DublinLactateBenchmark) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            HStack {
                Text(row.comparisonLabel)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("n=\(row.sampleCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            let columns: [GridItem] = dynamicTypeSize.isAccessibilitySize
                ? [GridItem(.flexible(), alignment: .leading)]
                : [
                    GridItem(.flexible(), alignment: .leading),
                    GridItem(.flexible(), alignment: .leading),
                    GridItem(.flexible(), alignment: .leading)
                ]

            LazyVGrid(columns: columns, alignment: .leading, spacing: RunLabSpacing.xs) {
                benchmarkCell(label: "Speed Bias", value: String(format: "%+.2f km/h", row.speedBiasKmh))
                benchmarkCell(label: "Speed MAE", value: String(format: "%.2f km/h", row.speedMAEKmh))
                benchmarkCell(label: "Speed r", value: String(format: "%.3f", row.speedR))
                benchmarkCell(label: "HR Bias", value: String(format: "%+.1f bpm", row.hrBiasBPM))
                benchmarkCell(label: "HR MAE", value: String(format: "%.1f bpm", row.hrMAEBPM))
            }
        }
        .padding(.vertical, RunLabSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var teenExploratoryWarningCard: some View {
        let shape = RoundedRectangle(cornerRadius: RunLabRadius.card, style: .continuous)

        return HStack(alignment: .top, spacing: RunLabSpacing.md) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title3)
                .foregroundStyle(RunLabTheme.warning)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                Text("Exploratory Youth Cohort (Age < 18)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Text(
                    String(
                        format: "The Dublin validation dataset included only n=%d eligible tests under age 18. Observed error was substantially higher (MAE %.2f mL/kg/min, MAPE %.2f%%) than in adults. Estimates for runners under 18 are always flagged Exploratory (<18) and should never be used as medical or clinical assessments.",
                        DublinBenchmarkReference.teenExploratoryEligibleTests,
                        DublinBenchmarkReference.teenExploratoryMAEMLKgMin,
                        DublinBenchmarkReference.teenExploratoryMAPEPercent
                    )
                )
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RunLabTheme.demoBannerBackground, in: shape)
        .overlay {
            shape.strokeBorder(RunLabTheme.warning.opacity(0.35), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private func benchmarkCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
        }
    }

    // MARK: - Privacy & Safety

    private var privacyAndSafetySection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("Privacy & Safety Guarantees")

            VStack(alignment: .leading, spacing: 0) {
                guaranteeRow(
                    symbol: "lock.shield",
                    title: "Local-Only Storage",
                    detail: "Workout history and profile settings live in RunLab's app storage directory excluded from iCloud Backup. There is no RunLab cloud backend or analytics telemetry."
                )
                divider
                guaranteeRow(
                    symbol: "heart.slash",
                    title: "Zero Apple Health Writes",
                    detail: "RunLab opens Apple Health strictly read-only. Derived ratios, experimental estimates, and synthetic demo workouts are never written back to Health."
                )
                divider
                guaranteeRow(
                    symbol: "dot.radiowaves.left.and.right",
                    title: "Read-Only Bluetooth FTMS",
                    detail: "RunLab listens to treadmill broadcast telemetry only. It never requests control or sends speed/incline adjustment commands to your treadmill."
                )
                divider
                guaranteeRow(
                    symbol: "figure.indoor.run",
                    title: "No Maximal-Effort Prompts",
                    detail: "Submaximal modeling operates on ordinary steady running below 85% HRmax. RunLab includes no coaching directives, RPE prompts, training zones, or target speeds."
                )
                divider
                guaranteeRow(
                    symbol: "doc.text",
                    title: "Sanitized Exports",
                    detail: "Optional CSV exports omit names, device serial numbers, and Bluetooth MAC addresses. Destination apps such as iCloud Drive may still sync exported files."
                )
            }
            .runLabSurface()
        }
    }

    private func guaranteeRow(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: RunLabSpacing.md) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(RunLabTheme.tint)
                .frame(width: 22)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - References

    private var referencesSection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("References")

            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                referenceLine("American College of Sports Medicine. ACSM’s Guidelines for Exercise Testing and Prescription (running metabolic equation).")
                referenceLine("Tanaka, H., Monahan, K. D., & Seals, D. R. (2001). Age-predicted maximal heart rate revisited. Journal of the American College of Cardiology, 37(1), 153–156.")
                referenceLine("Minetti, A. E., Moia, C., Roi, G. S., Susta, D., & Ferretti, G. (2002). Energy cost of walking and running at extreme uphill and downhill slopes. Journal of Applied Physiology, 93(3), 1039–1046.")
                referenceLine("Riegel, P. S. (1981). Athletic records and human endurance. American Scientist, 69(3), 285–290.")
                referenceLine("Trinity College Dublin Human Performance Laboratory Graded Incremental Test Data. Zenodo. doi:\(DublinBenchmarkReference.datasetDOI) (\(DublinBenchmarkReference.license)).")
            }
            .padding(RunLabSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
        }
    }

    private func referenceLine(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Helpers

    private var divider: some View {
        Rectangle()
            .fill(RunLabTheme.hairlineBorder)
            .frame(height: 1)
            .padding(.leading, RunLabSpacing.lg)
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isHeader)
    }
}
