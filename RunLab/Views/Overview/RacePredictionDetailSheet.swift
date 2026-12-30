import RunLabCore
import SwiftUI

struct RacePredictionDetailSheet: View {
    let predictionSet: RacePredictionSet
    let units: UnitPreference
    let quality: QualityFlag
    let onOpenAnchorSession: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(predictionSet.predictions) { prediction in
                        predictionRangeRow(prediction)
                    }
                } header: {
                    Text("Finish Time Range")
                } footer: {
                    if quality.showsWarningPill {
                        Text(quality.displayLabel)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Optimistic to conservative estimate per distance.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Based On") {
                    VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                        Text(predictionSet.anchorDescription)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Text(predictionSet.anchorDate.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, RunLabSpacing.xs)

                    Button {
                        onOpenAnchorSession(predictionSet.anchorSessionID)
                    } label: {
                        HStack {
                            Text("Open Anchor Run")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .tint(RunLabTheme.tint)
                    .accessibilityHint("Opens the run recorded \(predictionSet.anchorDate.formatted(date: .abbreviated, time: .shortened)).")
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
            .navigationTitle("Race Estimates")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }

    private func predictionRangeRow(_ prediction: RacePrediction) -> some View {
        let predicted = RunLabFormatting.formatDuration(seconds: prediction.predictedSeconds)
        let optimistic = RunLabFormatting.formatDuration(seconds: prediction.optimisticSeconds)
        let conservative = RunLabFormatting.formatDuration(seconds: prediction.conservativeSeconds)
        let pace = RunLabFormatting.formatPace(metersPerSecond: prediction.predictedPaceMetersPerSecond, units: units)
        let fraction = estimateFraction(for: prediction)

        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    Text(prediction.distance.raceLabel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(predicted)
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(.primary)
                    Text(pace)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(RunLabTheme.speed)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                    Text(prediction.distance.raceLabel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Spacer(minLength: RunLabSpacing.xs)

                    Text(predicted)
                        .font(.headline.bold().monospacedDigit())
                        .foregroundStyle(.primary)

                    Text(pace)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(RunLabTheme.speed)
                }
            }

            GeometryReader { geometry in
                let width = max(1, geometry.size.width)
                let dotDiameter: CGFloat = 10
                let usableWidth = max(1, width - dotDiameter)
                let dotX = dotDiameter / 2 + fraction * usableWidth

                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(RunLabTheme.speed.opacity(0.24))
                        .frame(width: width, height: 6)

                    Circle()
                        .fill(RunLabTheme.speed)
                        .frame(width: dotDiameter, height: dotDiameter)
                        .overlay {
                            Circle()
                                .strokeBorder(RunLabTheme.surfacePrimary, lineWidth: 1.5)
                        }
                        .position(x: dotX, y: geometry.size.height / 2)
                }
            }
            .frame(height: 14)
            .accessibilityHidden(true)

            HStack(spacing: RunLabSpacing.sm) {
                Text(optimistic)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: RunLabSpacing.xs)
                Text(conservative)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, RunLabSpacing.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(prediction.distance.displayName): estimate \(predicted), pace \(pace), range \(optimistic) to \(conservative)."
        )
    }

    private func estimateFraction(for prediction: RacePrediction) -> Double {
        let span = prediction.conservativeSeconds - prediction.optimisticSeconds
        guard span > 0 else { return 0.5 }
        return min(1, max(0, (prediction.predictedSeconds - prediction.optimisticSeconds) / span))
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
