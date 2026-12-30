import RunLabCore
import SwiftUI

struct IndoorRecapCardView: View {
    private enum RecapWindow: String, CaseIterable, Identifiable {
        case allTime = "All-Time"
        case last30Days = "30 Days"

        var id: String { rawValue }
    }

    let sessions: [MatchedRunSession]
    let analyses: [UUID: WorkoutAnalysisSnapshot]
    let stats: RunningStatsSummary
    let units: UnitPreference
    let onSelectSession: ((UUID) -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedWindow: RecapWindow = .allTime

    init(
        sessions: [MatchedRunSession],
        analyses: [UUID: WorkoutAnalysisSnapshot],
        stats: RunningStatsSummary,
        units: UnitPreference,
        onSelectSession: ((UUID) -> Void)? = nil
    ) {
        self.sessions = sessions
        self.analyses = analyses
        self.stats = stats
        self.units = units
        self.onSelectSession = onSelectSession
    }

    private var referenceDate: Date {
        let now = Date()
        if let latest = sessions.map(\.startDate).max(), latest > now {
            return latest
        }
        return now
    }

    private var scopedSessions: [MatchedRunSession] {
        switch selectedWindow {
        case .allTime:
            return sessions
        case .last30Days:
            let ref = referenceDate
            return sessions.filter {
                let age = ref.timeIntervalSince($0.startDate)
                return age >= 0 && age < 30 * 86400
            }
        }
    }

    private var displayDistanceMeters: Double {
        switch selectedWindow {
        case .allTime:
            return stats.totalDistanceMeters
        case .last30Days:
            if stats.last30DaysDistanceMeters > 0 {
                return stats.last30DaysDistanceMeters
            }
            return scopedSessions.reduce(0.0) { $0 + ($1.primaryDistanceMeters?.value ?? 0) }
        }
    }

    private var displayElevationMeters: Double {
        switch selectedWindow {
        case .allTime:
            return stats.totalEquivalentElevationGainMeters
        case .last30Days:
            return scopedSessions.reduce(0.0) { sum, session in
                sum + (analyses[session.id]?.flatEquivalent.value?.equivalentElevationGainMeters ?? 0)
            }
        }
    }

    private var landmarkComparison: String? {
        let meters = displayElevationMeters
        guard meters >= 20 else { return nil }
        if meters > 1000 {
            let ratio = meters / 1917.0
            return String(format: "≈ %.1f× Mt. Washington", ratio)
        }
        let ratio = meters / 381.0
        return String(format: "≈ %.1f× Empire State Building", ratio)
    }

    private var highestEfficiencyRun: (session: MatchedRunSession, efficiency: EfficiencyResult)? {
        scopedSessions.compactMap { session -> (MatchedRunSession, EfficiencyResult)? in
            guard let result = analyses[session.id]?.efficiency.value,
                  result.metersPerBeat.isFinite,
                  result.metersPerBeat > 0
            else {
                return nil
            }
            return (session, result)
        }
        .max { $0.1.metersPerBeat < $1.1.metersPerBeat }
    }

    private var averageAgreementOffset: (meanSignedPercent: Double, count: Int)? {
        let values = scopedSessions.compactMap { analyses[$0.id]?.deviceAgreement.value?.signedDisagreementPercent }
            .filter(\.isFinite)
        guard !values.isEmpty else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        return (mean, values.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            headerRow

            LazyVGrid(
                columns: dynamicTypeSize.isAccessibilitySize
                    ? [GridItem(.flexible())]
                    : [
                        GridItem(.flexible(), spacing: RunLabSpacing.sm),
                        GridItem(.flexible(), spacing: RunLabSpacing.sm)
                    ],
                spacing: RunLabSpacing.sm
            ) {
                distanceTile
                elevationTile
                efficiencyTile

                if let agreement = averageAgreementOffset {
                    agreementTile(meanSignedPercent: agreement.meanSignedPercent, count: agreement.count)
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    @ViewBuilder
    private var headerRow: some View {
        let subtitle = "\(scopedSessions.count) indoor run\(scopedSessions.count == 1 ? "" : "s")"

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Indoor Recap")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                    Text(subtitle)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                windowPicker
            }
        } else {
            HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Indoor Recap")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                    Text(subtitle)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: RunLabSpacing.xs)

                windowPicker
                    .frame(maxWidth: 168)
            }
        }
    }

    private var windowPicker: some View {
        Picker("Recap Window", selection: $selectedWindow) {
            ForEach(RecapWindow.allCases) { window in
                Text(window.rawValue).tag(window)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("Indoor recap timeframe")
    }

    private var distanceTile: some View {
        let formatted = RunLabFormatting.formatDistance(meters: displayDistanceMeters, units: units)
        return VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Label {
                Text(selectedWindow == .allTime ? "All-Time Distance" : "30-Day Distance")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "figure.indoor.run")
                    .font(.caption)
                    .foregroundStyle(RunLabTheme.tint)
            }

            Text(formatted)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .minimumScaleFactor(0.8)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)

            Text(selectedWindow == .allTime ? "Total recorded indoor volume" : "Rolling last 30 days")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(RunLabSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RunLabTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(selectedWindow == .allTime ? "All-time" : "30-day") indoor distance: \(formatted)."
        )
    }

    private var elevationTile: some View {
        let formatted = RunLabFormatting.formatElevation(meters: displayElevationMeters, units: units)
        return VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Label {
                Text("Equiv. Climb")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "mountain.2")
                    .font(.caption)
                    .foregroundStyle(RunLabTheme.incline)
            }

            Text(formatted)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .minimumScaleFactor(0.8)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)

            if let landmarkComparison {
                Text("\(landmarkComparison) (fun equivalence)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Requires positive incline")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ProvenanceBadge(provenance: .derived, compact: true)
                .padding(.top, 1)
        }
        .padding(RunLabSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RunLabTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            landmarkComparison.map {
                "Equivalent elevation climbed: \(formatted). Fun equivalence: \($0). Source: Derived."
            } ?? "Equivalent elevation climbed: \(formatted). Source: Derived."
        )
    }

    @ViewBuilder
    private var efficiencyTile: some View {
        if let best = highestEfficiencyRun {
            let valueText = String(format: "%.2f m/beat", best.efficiency.metersPerBeat)
            let dateText = best.session.startDate.formatted(date: .abbreviated, time: .omitted)

            let tileContent = VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                HStack(alignment: .top, spacing: RunLabSpacing.xs) {
                    Label {
                        Text("Peak Efficiency")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "bolt.heart")
                            .font(.caption)
                            .foregroundStyle(RunLabTheme.positiveDelta)
                    }

                    Spacer(minLength: 2)

                    if onSelectSession != nil {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }

                Text(valueText)
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.8)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)

                Text("\(best.session.title) · \(dateText)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)

                ProvenanceBadge(provenance: .derived, compact: true)
                    .padding(.top, 1)
            }
            .padding(RunLabSpacing.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RunLabTheme.surfaceElevated,
                in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
            )

            if let onSelectSession {
                Button {
                    onSelectSession(best.session.id)
                } label: {
                    tileContent
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .contentShape(RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "Highest aerobic efficiency: \(valueText) on \(best.session.title), \(dateText). Source: Derived."
                )
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens this workout.")
            } else {
                tileContent
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        "Highest aerobic efficiency: \(valueText) on \(best.session.title), \(dateText). Source: Derived."
                    )
            }
        } else {
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                Label {
                    Text("Peak Efficiency")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "bolt.heart")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("—")
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)

                Text("Needs steady heart rate and speed")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(RunLabSpacing.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RunLabTheme.surfaceElevated,
                in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Highest aerobic efficiency unavailable. Requires steady heart rate and speed.")
        }
    }

    private func agreementTile(meanSignedPercent: Double, count: Int) -> some View {
        let sign = meanSignedPercent < 0 ? "−" : "+"
        let formatted = String(format: "%@%.1f%%", sign, abs(meanSignedPercent))
        let tint: Color = abs(meanSignedPercent) > 10 ? RunLabTheme.warning : RunLabTheme.positiveDelta

        return VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Label {
                Text("Watch vs. Belt")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "arrow.left.and.right.square")
                    .font(.caption)
                    .foregroundStyle(tint)
            }

            Text(formatted)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
                .minimumScaleFactor(0.8)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)

            Text("Avg signed offset · n = \(count)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ProvenanceBadge(provenance: .derived, compact: true)
                .padding(.top, 1)
        }
        .padding(RunLabSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RunLabTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Average Watch versus treadmill offset: \(meanSignedPercent < 0 ? "minus" : "plus") \(String(format: "%.1f", abs(meanSignedPercent))) percent across \(count) matched runs. Source: Derived."
        )
    }
}
