import Charts
import RunLabCore
import SwiftUI

struct RacePredictionDetailSheet: View {
    let predictionSet: RacePredictionSet
    let units: UnitPreference
    let quality: QualityFlag
    let onOpenAnchorSession: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var maxConservativeMinutes: Double {
        let maxSeconds = predictionSet.predictions.map(\.conservativeSeconds).max() ?? 3600
        return max(10, maxSeconds / 60.0)
    }

    private var chartAccessibilitySummary: String {
        let parts = predictionSet.predictions.map { prediction in
            let predicted = RunLabFormatting.formatDuration(seconds: prediction.predictedSeconds)
            let optimistic = RunLabFormatting.formatDuration(seconds: prediction.optimisticSeconds)
            let conservative = RunLabFormatting.formatDuration(seconds: prediction.conservativeSeconds)
            return "\(prediction.distance.displayName): predicted \(predicted), range \(optimistic) to \(conservative)"
        }
        return "Race finish time uncertainty bands. " + parts.joined(separator: ". ")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
                    anchorEffortCard
                    uncertaintyChartCard
                    methodologyCard
                }
                .padding(.horizontal, RunLabSpacing.lg)
                .padding(.vertical, RunLabSpacing.md)
            }
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
            .navigationTitle("Race Predictions")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
            }
        }
    }

    // MARK: - 1. Anchor Effort Card

    private var anchorEffortCard: some View {
        let distanceText = RunLabFormatting.formatDistance(meters: predictionSet.anchorDistanceMeters, units: units)
        let durationText = RunLabFormatting.formatDuration(seconds: predictionSet.anchorDurationSeconds)
        let effortText = String(format: "%.0f%% HRmax", predictionSet.anchorEffortFraction * 100)
        let dateText = predictionSet.anchorDate.formatted(date: .abbreviated, time: .shortened)

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                Text("Anchor Effort")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: RunLabSpacing.xs)

                ProvenanceBadge(
                    provenance: .experimentalEstimate,
                    quality: quality,
                    compact: true
                )
            }

            anchorModeBadge

            LazyVGrid(
                columns: dynamicTypeSize.isAccessibilitySize
                    ? [GridItem(.flexible())]
                    : [
                        GridItem(.flexible(), spacing: RunLabSpacing.sm),
                        GridItem(.flexible(), spacing: RunLabSpacing.sm),
                        GridItem(.flexible(), spacing: RunLabSpacing.sm)
                    ],
                spacing: RunLabSpacing.sm
            ) {
                anchorStatTile(label: "Distance", value: distanceText)
                anchorStatTile(label: "Duration", value: durationText)
                anchorStatTile(label: "Effort", value: effortText)
            }

            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                Text(predictionSet.anchorDescription)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Recorded \(dateText)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            Button {
                onOpenAnchorSession(predictionSet.anchorSessionID)
            } label: {
                Label("Open Anchor Run", systemImage: "figure.indoor.run")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(RunLabPrimaryButtonStyle())
            .accessibilityHint("Dismisses this sheet and opens the workout used as the prediction anchor.")
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private var anchorModeBadge: some View {
        let isFlat = predictionSet.usesFlatEquivalentAnchor
        let tint = isFlat ? RunLabTheme.incline : RunLabTheme.speed
        let label = isFlat ? "Flat-Equivalent Anchor" : "Raw Recorded Anchor"
        let symbol = isFlat ? "arrow.left.and.right" : "gauge.medium"

        return Label(label, systemImage: symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, RunLabSpacing.sm)
            .padding(.vertical, 4)
            .background(tint.opacity(0.14), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(tint.opacity(0.28), lineWidth: 0.75)
            }
            .fixedSize(horizontal: true, vertical: false)
    }

    private func anchorStatTile(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.8)
        }
        .padding(RunLabSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RunLabTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value).")
    }

    // MARK: - 2. Uncertainty Band Chart Card

    private var uncertaintyChartCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Uncertainty Bands")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)

                Text("Optimistic, predicted, and conservative finish times")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Chart(predictionSet.predictions) { prediction in
                let label = shortDistanceLabel(prediction.distance)
                BarMark(
                    x: .value("Distance", label),
                    yStart: .value("Optimistic (min)", prediction.optimisticSeconds / 60.0),
                    yEnd: .value("Conservative (min)", prediction.conservativeSeconds / 60.0),
                    width: .ratio(0.36)
                )
                .foregroundStyle(RunLabTheme.speed.opacity(0.28))
                .cornerRadius(6)

                RectangleMark(
                    x: .value("Distance", label),
                    y: .value("Predicted (min)", prediction.predictedSeconds / 60.0),
                    width: .ratio(0.44),
                    height: .fixed(2.5)
                )
                .foregroundStyle(RunLabTheme.speed)

                PointMark(
                    x: .value("Distance", label),
                    y: .value("Predicted (min)", prediction.predictedSeconds / 60.0)
                )
                .foregroundStyle(RunLabTheme.speed)
                .symbolSize(64)
            }
            .chartYScale(domain: 0...(maxConservativeMinutes * 1.12))
            .chartYAxisLabel("Minutes")
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let mins = value.as(Double.self) {
                            Text(String(format: "%.0f", mins))
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks { _ in
                    AxisValueLabel()
                        .font(.caption.weight(.medium))
                }
            }
            .frame(height: 230)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(chartAccessibilitySummary)

            HStack(spacing: RunLabSpacing.md) {
                HStack(spacing: RunLabSpacing.xs) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(RunLabTheme.speed.opacity(0.32))
                        .frame(width: 14, height: 10)
                    Text("Optimistic–Conservative")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: RunLabSpacing.xs) {
                    Circle()
                        .fill(RunLabTheme.speed)
                        .frame(width: 8, height: 8)
                    Text("Predicted")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityHidden(true)

            Divider()

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(predictionSet.predictions.enumerated()), id: \.element.id) { index, prediction in
                    predictionBreakdownRow(prediction)
                    if index < predictionSet.predictions.count - 1 {
                        Divider()
                            .padding(.vertical, RunLabSpacing.sm)
                    }
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func predictionBreakdownRow(_ prediction: RacePrediction) -> some View {
        let predicted = RunLabFormatting.formatDuration(seconds: prediction.predictedSeconds)
        let optimistic = RunLabFormatting.formatDuration(seconds: prediction.optimisticSeconds)
        let conservative = RunLabFormatting.formatDuration(seconds: prediction.conservativeSeconds)
        let pace = RunLabFormatting.formatPace(metersPerSecond: prediction.predictedPaceMetersPerSecond, units: units)

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Text(prediction.distance.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(predicted)
                        .font(.headline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    Text("\(optimistic)–\(conservative)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text("\(pace) pace")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(RunLabTheme.speed)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(prediction.distance.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("\(optimistic)–\(conservative)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: RunLabSpacing.xs)

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(predicted)
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                        Text("\(pace) pace")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(RunLabTheme.speed)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(prediction.distance.displayName): predicted \(predicted), range \(optimistic) to \(conservative), pace \(pace). Experimental estimate."
        )
    }

    // MARK: - 3. Methodology & Decoupling Note

    private var methodologyCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Methodology & Decoupling")
                .font(.headline)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)

            methodologyPoint(
                title: "Riegel Scaling Exponents",
                detail: "Projects finish time via T₂ = T₁ × (D₂ / D₁)ᵏ using k = 1.06 for 1 Mile, 5K, and 10K, and k = 1.08 for Half Marathon to reflect greater late-race drift."
            )

            Divider()

            methodologyPoint(
                title: "10% Submaximal Reserve Cap",
                detail: "If the anchor effort falls below 94% HRmax, a reserve factor min(10%, max(0, 0.94 − effort) × 0.35) adjusts anchor pace. Capping at 10% prevents easy runs from producing implausible race projections."
            )

            Divider()

            methodologyPoint(
                title: "Decoupled from VO₂ Max",
                detail: "RunLab strictly separates race predictions from VO₂ max estimation. Submaximal ACSM regression carries ~5.2–5.3 mL/kg/min adult MAE on the Dublin laboratory benchmark; routing that noisy estimate into finish-time tables would compound error. Anchoring directly on sustained treadmill pace (with Minetti flat-equivalence when incline telemetry exists) keeps predictions transparent and auditable."
            )

            Text(MethodVersion.racePredictionRiegelEffort)
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
                .padding(.top, RunLabSpacing.xs)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func methodologyPoint(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func shortDistanceLabel(_ distance: RaceDistance) -> String {
        switch distance {
        case .oneMile: "1 Mi"
        case .fiveK: "5K"
        case .tenK: "10K"
        case .halfMarathon: "Half"
        }
    }
}
