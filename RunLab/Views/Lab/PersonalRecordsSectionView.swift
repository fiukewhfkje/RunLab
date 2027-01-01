import RunLabCore
import SwiftUI

struct PersonalRecordsSectionView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Bindable var appStore: RunLabAppStore

    private var stats: RunningStatsSummary {
        appStore.runningStats
    }

    private var units: UnitPreference {
        appStore.preferences.units
    }

    private var recordsByCategory: [PersonalRecordCategory: PersonalRecord] {
        Dictionary(uniqueKeysWithValues: stats.personalRecords.map { ($0.category, $0) })
    }

    private var hasDistance: Bool {
        stats.totalDistanceMeters.isFinite && stats.totalDistanceMeters > 0
    }

    private var hasDuration: Bool {
        stats.totalActiveDurationSeconds.isFinite && stats.totalActiveDurationSeconds > 0
    }

    private var hasClimb: Bool {
        stats.totalEquivalentElevationGainMeters.isFinite && stats.totalEquivalentElevationGainMeters > 0
    }

    var body: some View {
        let records = recordsByCategory
        let categories: [PersonalRecordCategory] = [
            .fastestMile, .fastest5K, .fastest10K, .longestDistance, .greatestElevationGain
        ]
        let achieved = categories.compactMap { records[$0] }
        VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
            if !achieved.isEmpty {
                recordsListCard(achieved)
            }
            VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                Text("Running Totals").runLabSectionHeading()
                totalsCard
            }
        }
    }

    private var totalsCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            if hasDistance {
                Text("Distance").font(.subheadline).foregroundStyle(.secondary)
                Text(RunLabFormatting.formatDistance(meters: stats.totalDistanceMeters, units: units))
                    .font(.title.bold().monospacedDigit())
                    .fontDesign(.rounded)
                    .foregroundStyle(.primary)
                    .accessibilityLabel("Total running distance: \(RunLabFormatting.formatDistance(meters: stats.totalDistanceMeters, units: units)).")
                Divider()
            } else if hasDuration {
                Text("Time").font(.subheadline).foregroundStyle(.secondary)
                Text(RunLabFormatting.formatDuration(seconds: stats.totalActiveDurationSeconds))
                    .font(.title.bold().monospacedDigit())
                    .fontDesign(.rounded)
                    .foregroundStyle(.primary)
                    .accessibilityLabel("Total running time: \(RunLabFormatting.formatDuration(seconds: stats.totalActiveDurationSeconds)).")
                Divider()
            }

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: RunLabSpacing.md, alignment: .leading),
                               count: dynamicTypeSize.isAccessibilitySize ? 1 : 2),
                spacing: RunLabSpacing.sm
            ) {
                compactStat(label: "Runs", value: "\(stats.totalRuns)")
                if stats.matchedRuns > 0 {
                    compactStat(label: "Matched", value: "\(stats.matchedRuns)")
                }
                if hasDistance && hasDuration {
                    compactStat(label: "Time", value: RunLabFormatting.formatDuration(seconds: stats.totalActiveDurationSeconds))
                }
                if hasClimb {
                    compactStat(label: "Climb", value: RunLabFormatting.formatElevation(meters: stats.totalEquivalentElevationGainMeters, units: units))
                }
            }
        }
        .padding(.horizontal, RunLabSpacing.lg)
        .padding(.vertical, RunLabSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func compactStat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.bold().monospacedDigit())
                .fontDesign(.rounded)
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value).")
    }

    private func recordsListCard(_ records: [PersonalRecord]) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Running PRs").runLabSectionHeading()
            VStack(spacing: 0) {
                ForEach(records) { record in
                    if record.id != records.first?.id { Divider().padding(.horizontal, RunLabSpacing.lg) }
                    achievedRecordRow(record)
                }
            }
            .runLabSurface()
        }
    }

    private func achievedRecordRow(_ record: PersonalRecord) -> some View {
        let date = record.date.formatted(date: .abbreviated, time: .omitted)
        let activity = appStore.runScope == .all ? appStore.session(byID: record.sessionID)?.activityTitle : nil
        let formattedDate = [activity, date].compactMap { $0 }.joined(separator: " · ")
        let pace = derivedPace(for: record)
        let tint = symbolColor(for: record.category)
        let stacked = dynamicTypeSize >= .xxLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.xs))
            : AnyLayout(HStackLayout(spacing: RunLabSpacing.sm))

        return NavigationLink(value: record.sessionID) {
            HStack(spacing: RunLabSpacing.md) {
                Image(systemName: symbolName(for: record.category))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.14), in: Circle())
                    .accessibilityHidden(true)
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shortName(for: record.category)).font(.subheadline.weight(.semibold))
                        Text(formattedDate).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: stacked ? .leading : .trailing, spacing: 2) {
                        Text(record.formattedPrimary)
                            .font(.headline.bold().monospacedDigit())
                            .fontDesign(.rounded)
                        if let pace {
                            Text(pace).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .layoutPriority(1)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, RunLabSpacing.lg)
            .padding(.vertical, RunLabSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(record.category.displayName): \(record.formattedPrimary)\(pace.map { ", pace \($0)" } ?? ""). \(formattedDate). Source: \(record.provenance.displayName)."
        )
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens run details.")
    }

    private func derivedPace(for record: PersonalRecord) -> String? {
        guard record.value > 0, record.value.isFinite else { return nil }
        let pace: String?
        switch record.category {
        case .fastestMile:
            pace = RunLabFormatting.formatPace(metersPerSecond: RunLabFormatting.metersPerMile / record.value, units: units)
        case .fastest5K:
            pace = RunLabFormatting.formatPace(metersPerSecond: 5000.0 / record.value, units: units)
        case .fastest10K:
            pace = RunLabFormatting.formatPace(metersPerSecond: 10000.0 / record.value, units: units)
        case .longestDistance, .greatestElevationGain:
            guard let speed = appStore.analysisBySessionID[record.sessionID]?.averageSpeedMetersPerSecond,
                  speed.isFinite, speed > 0.1 else { return nil }
            pace = RunLabFormatting.formatPace(metersPerSecond: speed, units: units)
        default:
            return nil
        }
        return pace == "—" ? nil : pace
    }

    private func shortName(for category: PersonalRecordCategory) -> String {
        switch category {
        case .fastestMile: "1 Mile"
        case .fastest5K: "5K"
        case .fastest10K: "10K"
        case .longestDistance: "Longest Run"
        case .greatestElevationGain: "Climb"
        default: category.displayName
        }
    }

    private func symbolName(for category: PersonalRecordCategory) -> String {
        switch category {
        case .fastestMile: "stopwatch.fill"
        case .fastest5K: "timer"
        case .fastest10K: "flag.checkered"
        case .longestDistance: "ruler.fill"
        case .greatestElevationGain: "mountain.2.fill"
        default: "stopwatch.fill"
        }
    }

    private func symbolColor(for category: PersonalRecordCategory) -> Color {
        switch category {
        case .fastestMile, .fastest5K: RunLabTheme.speed
        case .fastest10K: RunLabTheme.vo2
        case .longestDistance: RunLabTheme.positiveDelta
        case .greatestElevationGain: RunLabTheme.incline
        default: RunLabTheme.speed
        }
    }
}
