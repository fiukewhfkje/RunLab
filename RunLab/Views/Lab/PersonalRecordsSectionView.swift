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
                .font(.title.weight(.bold).monospacedDigit())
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
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value).")
    }

    private var recordsListCard: some View {
        let records = recordsByCategory
        let achieved = PersonalRecordCategory.allCases.compactMap { records[$0] }
        let missing = PersonalRecordCategory.allCases.filter { records[$0] == nil }

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Personal Records").font(.headline).accessibilityAddTraits(.isHeader)
            if !achieved.isEmpty {
                VStack(spacing: 0) {
                    ForEach(achieved, id: \.category) { record in
                        if record.category != achieved.first?.category { Divider() }
                        achievedRecordRow(record)
                    }
                }
                .padding(.horizontal, RunLabSpacing.md)
                .runLabSurface()
            }
            if !missing.isEmpty {
                DisclosureGroup {
                    ForEach(missing) { category in
                        unachievedRecordRow(for: category)
                    }
                } label: {
                    Text("Not yet recorded (\(missing.count))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private func recordLabel(_ category: PersonalRecordCategory) -> some View {
        HStack(spacing: RunLabSpacing.xs) {
            Text(shortName(for: category))
            if category == .fastestFlatEquivalent5K {
                Text("Est.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func achievedRecordRow(_ record: PersonalRecord) -> some View {
        let formattedDate = record.date.formatted(date: .abbreviated, time: .omitted)
        let pace = derivedPace(for: record)

        return Button {
            onSelectSession(record.sessionID)
        } label: {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                        HStack {
                            recordLabel(record.category)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        Text(record.formattedPrimary)
                            .font(.headline.weight(.bold).monospacedDigit())
                            .foregroundStyle(.primary)
                        HStack(spacing: RunLabSpacing.sm) {
                            if let pace {
                                Text(pace)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Text(formattedDate)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    HStack(alignment: .center, spacing: RunLabSpacing.md) {
                        Image(systemName: symbolName(for: record.category))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accentColor(for: record.category))
                            .frame(width: 24, alignment: .center)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 1) {
                            recordLabel(record.category)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(formattedDate)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: RunLabSpacing.xs)

                        VStack(alignment: .trailing, spacing: 1) {
                            Text(record.formattedPrimary)
                                .font(.headline.weight(.bold).monospacedDigit())
                                .foregroundStyle(.primary)
                            if let pace {
                                Text(pace)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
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

            recordLabel(category)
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
        case .fastest5K, .fastestFlatEquivalent5K:
            return RunLabFormatting.formatPace(metersPerSecond: 5000.0 / record.value, units: units)
        case .fastest10K:
            return RunLabFormatting.formatPace(metersPerSecond: 10000.0 / record.value, units: units)
        case .highestSpeed10Min:
            return RunLabFormatting.formatPace(metersPerSecond: record.value, units: units)
        case .longestDistance, .greatestElevationGain:
            return nil
        }
    }

    private func shortName(for category: PersonalRecordCategory) -> String {
        switch category {
        case .fastestMile: "Mile"
        case .fastest5K: "5K"
        case .fastest10K: "10K"
        case .fastestFlatEquivalent5K: "Flat-equivalent 5K"
        case .highestSpeed10Min: "Fastest 10 min"
        case .longestDistance: "Longest Run"
        case .greatestElevationGain: "Biggest Climb"
        }
    }

    private func symbolName(for category: PersonalRecordCategory) -> String {
        switch category {
        case .fastestMile, .fastest5K, .fastest10K:
            "stopwatch"
        case .fastestFlatEquivalent5K:
            "arrow.left.and.right"
        case .highestSpeed10Min:
            "speedometer"
        case .longestDistance:
            "ruler"
        case .greatestElevationGain:
            "mountain.2"
        }
    }

    private func accentColor(for category: PersonalRecordCategory) -> Color {
        switch category {
        case .fastestMile, .fastest5K, .fastest10K, .highestSpeed10Min:
            RunLabTheme.speed
        case .fastestFlatEquivalent5K, .longestDistance:
            RunLabTheme.speed
        case .greatestElevationGain:
            RunLabTheme.incline
        }
    }
}
