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

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
            recordsListCard
            VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                Text("Running Totals").runLabSectionHeading()
                totalsCard
            }
        }
    }

    private var totalsCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            Text("Distance").font(.subheadline).foregroundStyle(.secondary)
            Text(RunLabFormatting.formatDistance(meters: stats.totalDistanceMeters, units: units))
                .font(.title.bold().monospacedDigit())
                .fontDesign(.rounded)
                .foregroundStyle(.primary)
                .accessibilityLabel("Total running distance: \(RunLabFormatting.formatDistance(meters: stats.totalDistanceMeters, units: units)).")

            Divider()

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: RunLabSpacing.md, alignment: .leading),
                               count: dynamicTypeSize.isAccessibilitySize ? 1 : 2),
                spacing: RunLabSpacing.sm
            ) {
                compactStat(label: "Runs", value: "\(stats.totalRuns)")
                if stats.matchedRuns > 0 {
                    compactStat(label: "Matched", value: "\(stats.matchedRuns)")
                }
                compactStat(label: "Time", value: RunLabFormatting.formatDuration(seconds: stats.totalActiveDurationSeconds))
                if stats.totalEquivalentElevationGainMeters > 0 {
                    compactStat(label: "Indoor Climb", value: RunLabFormatting.formatElevation(meters: stats.totalEquivalentElevationGainMeters, units: units))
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

    private var recordsListCard: some View {
        let records = recordsByCategory
        var categories: [PersonalRecordCategory] = [
            .fastestMile, .fastest5K, .fastest10K, .longestDistance
        ]
        if records[.greatestElevationGain] != nil || stats.totalEquivalentElevationGainMeters > 0 {
            categories.append(.greatestElevationGain)
        }
        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Running PRs").runLabSectionHeading()
            VStack(spacing: 0) {
                ForEach(categories) { category in
                    if category != categories.first { Divider().padding(.horizontal, RunLabSpacing.lg) }
                    if let record = records[category] {
                        achievedRecordRow(record)
                    } else {
                        unachievedRecordRow(for: category)
                    }
                }
            }
            .runLabSurface()
            Text("Timed PRs use continuous treadmill or Watch intervals. Workout totals alone count toward longest run.")
                .font(.caption)
                .foregroundStyle(.secondary)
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

    private func unachievedRecordRow(for category: PersonalRecordCategory) -> some View {
        HStack(alignment: .center, spacing: RunLabSpacing.md) {
            Image(systemName: symbolName(for: category))
                .font(.subheadline)
                .foregroundStyle(.tertiary)
                .frame(width: 30, height: 30)
                .background(Color.primary.opacity(0.05), in: Circle())
                .accessibilityHidden(true)

            Text(shortName(for: category))
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Spacer(minLength: RunLabSpacing.xs)

            Text("—")
                .font(.headline.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, RunLabSpacing.lg)
        .padding(.vertical, RunLabSpacing.md)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(category.displayName): not yet recorded.")
    }

    private func derivedPace(for record: PersonalRecord) -> String? {
        guard record.value > 0, record.value.isFinite else { return nil }
        switch record.category {
        case .fastestMile:
            return RunLabFormatting.formatPace(metersPerSecond: RunLabFormatting.metersPerMile / record.value, units: units)
        case .fastest5K:
            return RunLabFormatting.formatPace(metersPerSecond: 5000.0 / record.value, units: units)
        case .fastest10K:
            return RunLabFormatting.formatPace(metersPerSecond: 10000.0 / record.value, units: units)
        case .longestDistance, .greatestElevationGain:
            guard let speed = appStore.analysisBySessionID[record.sessionID]?.averageSpeedMetersPerSecond,
                  speed.isFinite, speed > 0.1 else { return nil }
            return RunLabFormatting.formatPace(metersPerSecond: speed, units: units)
        default: return nil
        }
    }

    private func shortName(for category: PersonalRecordCategory) -> String {
        switch category {
        case .fastestMile: "1 Mile"
        case .fastest5K: "5K"
        case .fastest10K: "10K"
        case .longestDistance: "Longest Run"
        case .greatestElevationGain: "Indoor Climb"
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
