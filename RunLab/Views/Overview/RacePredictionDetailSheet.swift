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
                    uncertaintyChartCard
                    anchorRun
                }
                .padding(.horizontal, RunLabSpacing.lg)
                .padding(.vertical, RunLabSpacing.md)
            }
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
            .navigationTitle("Race Estimates")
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

    private var anchorRun: some View {
        let distance = RunLabFormatting.formatDistance(meters: predictionSet.anchorDistanceMeters, units: units)
        let duration = RunLabFormatting.formatDuration(seconds: predictionSet.anchorDurationSeconds)
        let mode = predictionSet.usesFlatEquivalentAnchor ? "Flat equivalent" : "Recorded"
        let date = predictionSet.anchorDate.formatted(date: .abbreviated, time: .shortened)

        return Button {
            onOpenAnchorSession(predictionSet.anchorSessionID)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    Text("Open Anchor Run").font(.headline)
                    Text("\(distance) · \(duration) · \(mode)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold()).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(RunLabSpacing.lg)
            .runLabSurface()
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the run recorded \(date).")
    }

    private var uncertaintyChartCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                Text("Finish Time")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                if quality == .exploratoryTeen {
                    Text("Exploratory under 18").font(.footnote).foregroundStyle(RunLabTheme.warning)
                } else if quality == .syntheticDemo {
                    Text("Demo run").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Chart(predictionSet.predictions) { prediction in
                let label = prediction.distance.raceLabel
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
                    Text("Range")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: RunLabSpacing.xs) {
                    Circle()
                        .fill(RunLabTheme.speed)
                        .frame(width: 8, height: 8)
                    Text("Estimate")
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
            if dynamicTypeSize >= .xxLarge {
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
                    Text(pace)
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
                        Text(pace)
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
}

extension RaceDistance {
    var raceLabel: String {
        switch self {
        case .oneMile: "1 Mi"
        case .fiveK: "5K"
        case .tenK: "10K"
        case .halfMarathon: "Half"
        }
    }
}
