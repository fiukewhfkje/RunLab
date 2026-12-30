import RunLabCore
import SwiftUI

struct MethodologyView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init() {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
                formulasSection
                dublinValidationSection
                DisclosureGroup("Data Sources") { provenanceTaxonomySection }
                DisclosureGroup("Privacy & Safety") { privacyAndSafetySection }
                DisclosureGroup("References") { referencesSection }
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

    private var provenanceTaxonomySection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            provenanceRow(provenance: .watchMeasured, description: "Apple Health totals, heart rate, steps and running dynamics.")
            provenanceRow(provenance: .treadmillMeasured, description: "Bluetooth FTMS (0x2ACD) speed, incline and distance.")
            provenanceRow(provenance: .manualInput, description: "Console totals or steady settings you enter.")
            provenanceRow(provenance: .derived, description: "Agreement, drift, efficiency and step length calculated from measurements.")
            provenanceRow(provenance: .experimentalEstimate, description: "Model estimates with uncertainty or limitations.")
        }
        .padding(.top, RunLabSpacing.md)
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
        .accessibilityElement(children: .combine)
    }

    // MARK: - Formulas

    private var formulasSection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("Models & Formulas")
            Text("Missing or unreliable data can prevent a result.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            formulaCard(
                title: "Indoor VO₂ Max",
                formula: "VO₂ = 3.5 + 0.2v + 0.9vg\nHRmax = 208 − 0.7 × age",
                methodVersion: MethodVersion.vo2SubmaxLinear,
                provenance: .experimentalEstimate,
                facts: [
                    "ACSM speed v in m/min, above 8.04 km/h (5 mph). Grade g = nonnegative incline % ÷ 100.",
                    "≥3 steady workloads, each ≥150 s. Skip the first 60 s per stage.",
                    "≥60% HR coverage per stage, ≥20 bpm span, ≤85% of max HR.",
                    "Least squares projects VO₂ to Tanaka or custom max HR.",
                    "95% interval includes regression leverage and 3.5 mL/kg/min baseline error."
                ]
            )

            formulaCard(
                title: "Flat-Equivalent Time",
                formula: "C(i) = 155.4i⁵ − 30.4i⁴ − 43.3i³ + 46.3i² + 19.5i + 3.6",
                methodVersion: MethodVersion.flatEquivalentMinetti,
                provenance: .experimentalEstimate,
                facts: [
                    "Minetti (2002) uses fractional grade i, limited to −15% through +30%.",
                    "Flat time sums each duration ÷ max(0.70, C(i) ÷ 3.6), with level cost 3.6 J/kg/m.",
                    "Requires grade for ≥80% of moving time or a console average.",
                    "Time and climb exclude missing grades. Only uphill segments add climb."
                ]
            )

            formulaCard(
                title: "Race Predictions",
                formula: "T₂ = [T₁ ÷ (1 + reserve)] × (D₂ ÷ D₁)ᵇ",
                methodVersion: MethodVersion.racePredictionRiegelEffort,
                provenance: .experimentalEstimate,
                facts: [
                    "Best sustained treadmill effort in 56 days, independent of VO₂ max.",
                    "≥12 continuous minutes, ≥2 km, ≥70% HR coverage and ≥65% of max HR.",
                    "Full grade coverage enables flat-equivalent time. Reserve caps at 10%.",
                    "Riegel exponent b = 1.06 for 1 mile to 10K, 1.08 for half marathon."
                ]
            )

            formulaCard(
                title: "Cardiac Drift",
                formula: "Drift% = 100 × (HR_late ÷ HR_early − 1)",
                methodVersion: MethodVersion.cardiacDriftHalfMedian,
                provenance: .derived,
                facts: [
                    "Longest steady segment ≥20 min. Skip 3 min for segments ≥23 min.",
                    "Median HR in 30 s bins reduces sensor spikes.",
                    "Each half needs ≥90% filled bins with no consecutive gaps."
                ]
            )

            formulaCard(
                title: "Step Length",
                formula: "Step length = belt distance ÷ steps",
                methodVersion: MethodVersion.biomechanicsSingleSource,
                provenance: .derived,
                facts: [
                    "One step source prevents double counting. Apple Watch and the workout source take priority.",
                    "Requires matched treadmill distance and step intervals within the workout."
                ]
            )
        }
    }

    private func formulaCard(
        title: String,
        formula: String,
        methodVersion: String,
        provenance: MeasurementProvenance,
        facts: [String]
    ) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                Text(formula)
                    .font(.footnote.monospaced())
                    .foregroundStyle(RunLabTheme.tint)
                ForEach(facts, id: \.self) { fact in
                    HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                        Text("•").accessibilityHidden(true)
                        Text(fact)
                    }
                    .font(.footnote)
                }
                Text(methodVersion)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
            .padding(.top, RunLabSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    ProvenanceBadge(provenance: provenance, compact: true)
                }
                VStack(alignment: .leading) {
                    Text(title).font(.headline)
                    ProvenanceBadge(provenance: provenance, compact: true)
                }
            }
        }
        .padding(RunLabSpacing.md)
        .runLabSurface()
    }

    private var dublinValidationSection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("Trinity College Dublin")
            Text("Lab results only. No participant records are included.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading))
                : AnyLayout(HStackLayout(spacing: RunLabSpacing.lg))
            layout {
                statSummary(label: "Total tests", value: "\(DublinBenchmarkReference.totalRunningTests)")
                statSummary(label: "Adult tests used", value: "\(DublinBenchmarkReference.eligiblePrimaryAdultTests)")
                statSummary(label: "Participants", value: "\(DublinBenchmarkReference.uniquePrimarySubjects)")
            }
            DisclosureGroup("Adult VO₂ Max") { vo2BenchmarkTable }
            teenExploratoryWarningCard
            DisclosureGroup("Lactate Threshold") { lactateBenchmarkCard }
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
            Text("Heart Rate Deflection Point (HRDP)").font(.headline)
            ProvenanceBadge(provenance: .experimentalEstimate, compact: true)
            LabeledContent("Detection", value: String(format: "%.1f%%", DublinBenchmarkReference.lactateDetectionRatePercent))
            Text("HRDP underestimated threshold speed by 1.23–2.23 km/h across lab criteria.")
                .font(.footnote)
                .foregroundStyle(.secondary)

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
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            Text("Under 18 · Exploratory")
                .font(.headline)
                .foregroundStyle(RunLabTheme.warning)
            LabeledContent("Eligible tests", value: "\(DublinBenchmarkReference.teenExploratoryEligibleTests)")
            LabeledContent("MAE", value: String(format: "%.2f mL/kg/min", DublinBenchmarkReference.teenExploratoryMAEMLKgMin))
            LabeledContent("MAPE", value: String(format: "%.2f%%", DublinBenchmarkReference.teenExploratoryMAPEPercent))
            Text("Higher error than adults. Unsuitable for clinical assessment.")
                .foregroundStyle(.secondary)
        }
        .font(.footnote.monospacedDigit())
        .padding(RunLabSpacing.lg)
        .runLabSurface()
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
            guaranteeRow(symbol: "lock.shield", title: "Local storage", detail: "Runs and profiles stay off iCloud Backup. No servers or analytics.")
            guaranteeRow(symbol: "heart.slash", title: "Read-only Apple Health", detail: "No estimates or demo runs written to Health.")
            guaranteeRow(symbol: "dot.radiowaves.left.and.right", title: "Read-only Bluetooth FTMS", detail: "No belt or incline control.")
            guaranteeRow(symbol: "figure.indoor.run", title: "Submaximal estimates", detail: "No maximal tests, coaching, effort ratings, zones or speed targets.")
            guaranteeRow(symbol: "doc.text", title: "CSV exports", detail: "Names, serial numbers and Bluetooth addresses omitted. Destination apps may sync files.")
        }
        .padding(.top, RunLabSpacing.md)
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
        .accessibilityElement(children: .combine)
    }

    // MARK: - References

    private var referencesSection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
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
