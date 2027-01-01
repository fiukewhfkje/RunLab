import RunLabCore
import SwiftUI

struct RacePredictionDetailSheet: View {
    let predictionSet: RacePredictionSet
    let units: UnitPreference
    let quality: QualityFlag
    let onOpenAnchorSession: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var paceColumnWidth: CGFloat = 56

    private var anchorSummary: String {
        let distance = RunLabFormatting.formatDistance(meters: predictionSet.anchorDistanceMeters, units: units)
        let effort = predictionSet.anchorEffortFraction.formatted(.percent.precision(.fractionLength(0)))
        let time = predictionSet.usesFlatEquivalentAnchor ? "flat-equivalent" : "recorded"
        return "\(distance) at \(effort) of estimated max HR, using \(time) time."
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(predictionSet.predictions) { prediction in
                        predictionRangeRow(prediction)
                    }
                } header: {
                    Text("Time Ranges")
                } footer: {
                    if quality.showsWarningPill {
                        Text(quality.displayLabel)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Fast to conservative.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Anchor Run") {
                    VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                        Text(anchorSummary)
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
                            Text("View Run")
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
                    .accessibilityHint("Opens the anchor run.")
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
            .navigationTitle("Race Times")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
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
                        .font(.title2.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    Text(pace)
                        .font(.caption.weight(.medium))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(RunLabTheme.speed)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                    Text(prediction.distance.raceLabel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Spacer(minLength: RunLabSpacing.xs)

                    Text(predicted)
                        .font(.title3.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.primary)

                    Text(pace)
                        .font(.caption.weight(.medium))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(RunLabTheme.speed)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(minWidth: paceColumnWidth, alignment: .trailing)
                }
            }

            GeometryReader { geometry in
                let width = max(1, geometry.size.width)
                let trackHeight: CGFloat = 6
                let dotDiameter: CGFloat = 14
                let usableWidth = max(1, width - dotDiameter)
                let dotX = dotDiameter / 2 + fraction * usableWidth
                let centerStop = max(0.08, min(0.92, fraction))

                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(RunLabTheme.surfaceInset)
                        .frame(width: width, height: trackHeight)

                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: RunLabTheme.speed.opacity(0.22), location: 0),
                                    .init(color: RunLabTheme.speed.opacity(0.92), location: centerStop),
                                    .init(color: RunLabTheme.speed.opacity(0.22), location: 1)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: width, height: trackHeight)

                    Circle()
                        .fill(RunLabTheme.speed)
                        .frame(width: dotDiameter, height: dotDiameter)
                        .overlay {
                            Circle()
                                .strokeBorder(RunLabTheme.surfacePrimary, lineWidth: 2)
                        }
                        .shadow(color: RunLabTheme.speed.opacity(0.3), radius: 3, y: 1)
                        .position(x: dotX, y: geometry.size.height / 2)
                }
            }
            .frame(height: 16)
            .accessibilityHidden(true)

            HStack(spacing: RunLabSpacing.sm) {
                Text(optimistic)
                    .font(.caption)
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer(minLength: RunLabSpacing.xs)
                Text(conservative)
                    .font(.caption)
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, RunLabSpacing.sm)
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
