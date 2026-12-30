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
        VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
            lifetimeTotalsSection
            recordsListSection
            telemetryIntegrityNote
        }
    }

    private var lifetimeTotalsSection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Lifetime Indoor Totals")
                .font(.headline)
                .foregroundStyle(.primary)

            VStack(spacing: RunLabSpacing.sm) {
                totalHeroTile(
                    title: "Total Distance",
                    value: RunLabFormatting.formatDistance(meters: stats.totalDistanceMeters, units: units),
                    symbolName: "figure.indoor.run",
                    accentColor: RunLabTheme.tint
                )

                LazyVGrid(
                    columns: dynamicTypeSize.isAccessibilitySize
                        ? [GridItem(.flexible())]
                        : [
                            GridItem(.flexible(), spacing: RunLabSpacing.sm),
                            GridItem(.flexible(), spacing: RunLabSpacing.sm)
                        ],
                    spacing: RunLabSpacing.sm
                ) {
                    compactTotalTile(
                        title: "Total Runs",
                        value: "\(stats.totalRuns)",
                        symbolName: "number"
                    )
                    compactTotalTile(
                        title: "Matched Runs",
                        value: "\(stats.matchedRuns)",
                        symbolName: "link"
                    )
                    compactTotalTile(
                        title: "Active Time",
                        value: RunLabFormatting.formatDuration(seconds: stats.totalActiveDurationSeconds),
                        symbolName: "clock"
                    )
                    compactTotalTile(
                        title: "Equiv. Climb",
                        value: RunLabFormatting.formatElevation(meters: stats.totalEquivalentElevationGainMeters, units: units),
                        symbolName: "mountain.2",
                        provenance: .derived
                    )
                }
            }
        }
    }

    private func totalHeroTile(
        title: String,
        value: String,
        symbolName: String,
        accentColor: Color
    ) -> some View {
        HStack(alignment: .center, spacing: RunLabSpacing.md) {
            Image(systemName: symbolName)
                .font(.title3)
                .foregroundStyle(accentColor)
                .frame(width: 32, height: 32)
                .background(accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
            }

            Spacer(minLength: 0)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value).")
    }

    private func compactTotalTile(
        title: String,
        value: String,
        symbolName: String,
        provenance: MeasurementProvenance? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            HStack(spacing: RunLabSpacing.xs) {
                Image(systemName: symbolName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)

            if let provenance {
                ProvenanceBadge(provenance: provenance, compact: true)
            }
        }
        .padding(RunLabSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .runLabSurface()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            provenance.map { "\(title): \(value). Source: \($0.displayName)." } ?? "\(title): \(value)."
        )
    }

    private var recordsListSection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Personal Records")
                .font(.headline)
                .foregroundStyle(.primary)

            VStack(spacing: RunLabSpacing.sm) {
                ForEach(PersonalRecordCategory.allCases) { category in
                    if let record = recordsByCategory[category] {
                        achievedRecordRow(record)
                    } else {
                        unachievedRecordRow(for: category)
                    }
                }
            }
        }
    }

    private func achievedRecordRow(_ record: PersonalRecord) -> some View {
        let formattedDate = record.date.formatted(date: .abbreviated, time: .omitted)
        return Button {
            onSelectSession(record.sessionID)
        } label: {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                        HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                            Image(systemName: symbolName(for: record.category))
                                .font(.body.weight(.semibold))
                                .foregroundStyle(accentColor(for: record.category))
                                .frame(width: 34, height: 34)
                                .background(
                                    accentColor(for: record.category).opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                )
                                .accessibilityHidden(true)

                            Text(record.category.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: RunLabSpacing.xs)

                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .padding(.top, 4)
                                .accessibilityHidden(true)
                        }

                        Text(record.formattedPrimary)
                            .font(.headline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(formattedDate)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        ProvenanceBadge(provenance: record.provenance, compact: true)
                    }
                } else {
                    HStack(alignment: .center, spacing: RunLabSpacing.md) {
                        Image(systemName: symbolName(for: record.category))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(accentColor(for: record.category))
                            .frame(width: 34, height: 34)
                            .background(
                                accentColor(for: record.category).opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(record.category.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)

                            HStack(spacing: RunLabSpacing.sm) {
                                Text(formattedDate)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                ProvenanceBadge(provenance: record.provenance, compact: true)
                            }
                        }

                        Spacer(minLength: RunLabSpacing.xs)

                        HStack(spacing: RunLabSpacing.xs) {
                            Text(record.formattedPrimary)
                                .font(.headline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.trailing)

                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .padding(RunLabSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .runLabSurface()
            .contentShape(RoundedRectangle(cornerRadius: RunLabRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(record.category.displayName): \(record.formattedPrimary). Achieved \(formattedDate). Source: \(record.provenance.displayName)."
        )
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the workout where this record was set.")
    }

    private func unachievedRecordRow(for category: PersonalRecordCategory) -> some View {
        HStack(alignment: .center, spacing: RunLabSpacing.md) {
            Image(systemName: symbolName(for: category))
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(width: 34, height: 34)
                .background(
                    Color.secondary.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(category.displayName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Text(requirementText(for: category))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: RunLabSpacing.xs)

            Text("—")
                .font(.headline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(RunLabSpacing.md)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .runLabSurface()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(category.displayName): not yet recorded. \(requirementText(for: category))")
    }

    private var telemetryIntegrityNote: some View {
        HStack(alignment: .top, spacing: RunLabSpacing.sm) {
            Image(systemName: "info.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
                .accessibilityHidden(true)

            Text("Sub-run distance PRs are extracted only from continuous timestamped treadmill telemetry; manual console totals are never sliced into sub-segments.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(RunLabSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface(elevated: true, cornerRadius: RunLabRadius.compact)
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
        case .fastestFlatEquivalent5K:
            RunLabTheme.vo2
        case .longestDistance:
            RunLabTheme.tint
        case .greatestElevationGain:
            RunLabTheme.incline
        }
    }

    private func requirementText(for category: PersonalRecordCategory) -> String {
        switch category {
        case .fastestMile:
            "Requires 1.0 mi continuous timestamped distance"
        case .fastest5K:
            "Requires 5.0 km continuous timestamped distance"
        case .fastest10K:
            "Requires 10.0 km continuous timestamped distance"
        case .fastestFlatEquivalent5K:
            "Requires 5.0 km continuous speed and incline telemetry"
        case .highestSpeed10Min:
            "Requires 10 min continuous timestamped speed"
        case .longestDistance:
            "Requires a recorded distance"
        case .greatestElevationGain:
            "Requires incline telemetry"
        }
    }
}
