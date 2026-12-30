import RunLabCore
import SwiftUI

struct IndoorRecapCardView: View {
    private enum RecapWindow: String, CaseIterable, Identifiable {
        case allTime = "All"
        case last30Days = "30d"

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
            return String(format: "≈ %.1f× Mt. Washington", meters / 1917.0)
        }
        return String(format: "≈ %.1f× Empire State", meters / 381.0)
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
        return (values.reduce(0, +) / Double(values.count), values.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            headerRow

            Divider()

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    distanceCell
                    Divider()
                    elevationCell
                    Divider()
                    efficiencyCell
                    if let agreement = averageAgreementOffset {
                        Divider()
                        agreementCell(meanSignedPercent: agreement.meanSignedPercent, count: agreement.count)
                    }
                }
            } else {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: RunLabSpacing.lg),
                        GridItem(.flexible(), spacing: RunLabSpacing.lg)
                    ],
                    alignment: .leading,
                    spacing: RunLabSpacing.md
                ) {
                    distanceCell
                    elevationCell
                    efficiencyCell
                    if let agreement = averageAgreementOffset {
                        agreementCell(meanSignedPercent: agreement.meanSignedPercent, count: agreement.count)
                    }
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    @ViewBuilder
    private var headerRow: some View {
        let countText = "\(scopedSessions.count) run\(scopedSessions.count == 1 ? "" : "s")"
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                    Text("Recap")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                    Text(countText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                windowPicker
            }
        } else {
            HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                    Text("Recap")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                    Text(countText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: RunLabSpacing.xs)
                windowPicker
                    .frame(maxWidth: 120)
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

    private var distanceCell: some View {
        let formatted = RunLabFormatting.formatDistance(meters: displayDistanceMeters, units: units)
        return VStack(alignment: .leading, spacing: 2) {
            Text("Distance")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(formatted)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
                .minimumScaleFactor(0.75)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(selectedWindow == .allTime ? "All-time" : "30-day") indoor distance: \(formatted)."
        )
    }

    private var elevationCell: some View {
        let formatted = RunLabFormatting.formatElevation(meters: displayElevationMeters, units: units)
        return VStack(alignment: .leading, spacing: 2) {
            Text("Equiv. Climb")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(formatted)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(RunLabTheme.incline)
                .minimumScaleFactor(0.75)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            if let landmarkComparison {
                Text(landmarkComparison)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            landmarkComparison.map {
                "Equivalent climb: \(formatted). \($0). Derived."
            } ?? "Equivalent climb: \(formatted). Derived."
        )
    }

    @ViewBuilder
    private var efficiencyCell: some View {
        if let best = highestEfficiencyRun {
            let valueText = String(format: "%.2f m/beat", best.efficiency.metersPerBeat)
            let dateText = best.session.startDate.formatted(date: .abbreviated, time: .omitted)

            let content = VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: RunLabSpacing.xs) {
                    Text("Best Efficiency")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if onSelectSession != nil {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                Text(valueText)
                    .font(.title2.weight(.bold).monospacedDigit())
                    .foregroundStyle(RunLabTheme.positiveDelta)
                    .minimumScaleFactor(0.75)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                Text(dateText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let onSelectSession {
                Button {
                    onSelectSession(best.session.id)
                } label: {
                    content
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Best efficiency: \(valueText) on \(best.session.title), \(dateText). Derived.")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens this workout.")
            } else {
                content
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Best efficiency: \(valueText) on \(best.session.title), \(dateText). Derived.")
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("Best Efficiency")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("—")
                    .font(.title2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Best efficiency unavailable.")
        }
    }

    private func agreementCell(meanSignedPercent: Double, count: Int) -> some View {
        let sign = meanSignedPercent < 0 ? "−" : "+"
        let formatted = String(format: "%@%.1f%%", sign, abs(meanSignedPercent))
        let tint: Color = abs(meanSignedPercent) > 10 ? RunLabTheme.warning : RunLabTheme.positiveDelta

        return VStack(alignment: .leading, spacing: 2) {
            Text("Watch vs. Belt")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(formatted)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
                .minimumScaleFactor(0.75)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            Text("n=\(count)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Average Watch versus belt offset: \(meanSignedPercent < 0 ? "minus" : "plus") \(String(format: "%.1f", abs(meanSignedPercent))) percent across \(count) matched runs."
        )
    }
}
