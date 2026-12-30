import RunLabCore
import SwiftUI

struct PersonalRecordsSectionView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Bindable var appStore: RunLabAppStore
    let onSelectSession: (UUID) -> Void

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
        VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
            recordsListCard
            VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                Text("Totals").font(.headline).accessibilityAddTraits(.isHeader)
                totalsCard
            }
        }
    }

    private var totalsCard: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Total Distance").font(.subheadline).foregroundStyle(.secondary)
            Text(RunLabFormatting.formatDistance(meters: stats.totalDistanceMeters, units: units))
                .font(.title.bold().monospacedDigit())
                .fontDesign(.rounded)
                .foregroundStyle(.primary)
                .accessibilityLabel("Total indoor distance: \(RunLabFormatting.formatDistance(meters: stats.totalDistanceMeters, units: units)).")

            Divider()

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: RunLabSpacing.md, alignment: .leading),
                               count: dynamicTypeSize.isAccessibilitySize ? 1 : 2),
                spacing: RunLabSpacing.md
            ) {
                compactStat(label: "Runs", value: "\(stats.totalRuns)")
                compactStat(label: "Matched", value: "\(stats.matchedRuns)")
                compactStat(label: "Time", value: RunLabFormatting.formatDuration(seconds: stats.totalActiveDurationSeconds))
                compactStat(label: "Climb", value: RunLabFormatting.formatElevation(meters: stats.totalEquivalentElevationGainMeters, units: units))
            }
        }
        .padding(RunLabSpacing.lg)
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
        let categories: [PersonalRecordCategory] = [
            .fastestMile, .fastest5K, .fastest10K, .longestDistance, .greatestElevationGain
        ]
        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Personal Records").font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(categories) { category in
                    if category != categories.first { Divider() }
                    if let record = records[category] {
                        achievedRecordRow(record)
                    } else {
                        unachievedRecordRow(for: category)
                    }
                }
            }
            .padding(.horizontal, RunLabSpacing.lg)
            .runLabSurface()
        }
    }

    private func achievedRecordRow(_ record: PersonalRecord) -> some View {
        let formattedDate = record.date.formatted(date: .abbreviated, time: .omitted)
        let pace = derivedPace(for: record)
        let stacked = dynamicTypeSize >= .xxLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.xs))
            : AnyLayout(HStackLayout(spacing: RunLabSpacing.sm))

        return NavigationLink(value: record.sessionID) {
            HStack(spacing: RunLabSpacing.md) {
                Image(systemName: symbolName(for: record.category))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(record.category == .greatestElevationGain ? RunLabTheme.incline : RunLabTheme.speed)
                    .frame(width: 24)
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
        .accessibilityHint("Opens the workout where this record was set.")
    }

    private func unachievedRecordRow(for category: PersonalRecordCategory) -> some View {
        HStack(alignment: .center, spacing: RunLabSpacing.md) {
            Image(systemName: symbolName(for: category))
                .font(.subheadline)
                .foregroundStyle(.tertiary)
                .frame(width: 24, alignment: .center)
                .accessibilityHidden(true)

            Text(shortName(for: category))
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Spacer(minLength: RunLabSpacing.xs)

            Text("—")
                .font(.headline.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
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
            guard let speed = appStore.analysis(for: record.sessionID)?.averageSpeedMetersPerSecond,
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
        case .greatestElevationGain: "Biggest Climb"
        default: category.displayName
        }
    }

    private func symbolName(for category: PersonalRecordCategory) -> String {
        switch category {
        case .longestDistance: "ruler"
        case .greatestElevationGain: "mountain.2"
        default: "stopwatch"
        }
    }
}
