import Foundation

public struct DeduplicatedSampleSelection: Sendable, Equatable {
    public let selectedSourceName: String?
    public let selectedSourceBundleIdentifier: String?
    public let selectedSamples: [QuantityIntervalSample]
    public let droppedDuplicateSourceNames: [String]
    public let hasStraddlingCoalescedSamples: Bool

    public init(
        selectedSourceName: String?,
        selectedSourceBundleIdentifier: String? = nil,
        selectedSamples: [QuantityIntervalSample],
        droppedDuplicateSourceNames: [String],
        hasStraddlingCoalescedSamples: Bool
    ) {
        self.selectedSourceName = selectedSourceName
        self.selectedSourceBundleIdentifier = selectedSourceBundleIdentifier
        self.selectedSamples = selectedSamples
        self.droppedDuplicateSourceNames = droppedDuplicateSourceNames
        self.hasStraddlingCoalescedSamples = hasStraddlingCoalescedSamples
    }
}

public enum SourceDeduplicator: Sendable {
    public static let straddleToleranceSeconds: TimeInterval = 15
    public static let minHeartRateBPM: Double = 25
    public static let maxHeartRateBPM: Double = 240

    private struct SourceKey: Hashable, Sendable {
        let bundleIdentifier: String
        let sourceName: String
        let isWatch: Bool
    }

    private struct SourceGroup: Sendable {
        let key: SourceKey
        let samples: [QuantityIntervalSample]
        let coverageSeconds: TimeInterval

        var displayName: String {
            key.sourceName.isEmpty ? key.bundleIdentifier : key.sourceName
        }
    }

    /// Selects samples from a single defensible source without summing across devices.
    ///
    /// Selection priority:
    /// 1. Exact Watch source matching `preferredSource.bundleIdentifier` with `isWatch == true`.
    /// 2. Single Watch source (`isWatch == true`) with the highest merged coverage inside `workoutWindow`.
    /// 3. Single non-Watch source with the highest merged coverage inside `workoutWindow`.
    static func nonOverlapping(_ sorted: [QuantityIntervalSample], cumulative: Bool) -> [QuantityIntervalSample] {
        var through = Date.distantPast
        var lastInstant: Date?
        return sorted.compactMap { sample in
            if sample.duration == 0 {
                guard sample.start >= through, sample.start != lastInstant else { return nil }
                lastInstant = sample.start
                return sample
            }
            guard sample.end > through else { return nil }
            var clipped = sample
            clipped.start = max(through, sample.start)
            if cumulative { clipped.value *= clipped.duration / sample.duration }
            through = sample.end
            return clipped
        }
    }

    public static func runningSpeedIntervals(_ watch: HealthKitWorkoutRecord, pauses: [TimeIntervalWindow]) -> [QuantityIntervalSample] {
        let valid = watch.watchRunningSpeedSamples.filter {
            $0.value.isFinite && $0.value > 0.1 && $0.value <= 12 && $0.end >= watch.startDate && $0.start <= watch.endDate
        }
        let selected = selectSingleSourceSamples(valid, preferredSource: watch.source, workoutWindow: watch.window)
        let active = subtractWindows(from: [watch.window], removing: pauses)
        return nonOverlapping(selected.selectedSamples, cumulative: false).flatMap { sample -> [QuantityIntervalSample] in
            if sample.duration == 0 {
                return active.contains { $0.start <= sample.start && sample.start < $0.end } ? [sample] : []
            }
            return active.compactMap { window in
                let start = max(sample.start, window.start)
                let end = min(sample.end, window.end)
                guard end > start else { return nil }
                return QuantityIntervalSample(start: start, end: end, value: sample.value, source: sample.source)
            }
        }
    }

    public static func selectSingleSourceSamples(
        _ samples: [QuantityIntervalSample],
        preferredSource: SampleSourceMetadata,
        workoutWindow: TimeIntervalWindow
    ) -> DeduplicatedSampleSelection {
        let validSamples = samples.filter { $0.value.isFinite && $0.value >= 0 }
        guard !validSamples.isEmpty else {
            return DeduplicatedSampleSelection(
                selectedSourceName: nil,
                selectedSourceBundleIdentifier: nil,
                selectedSamples: [],
                droppedDuplicateSourceNames: [],
                hasStraddlingCoalescedSamples: false
            )
        }

        let grouped = Dictionary(grouping: validSamples) { sample -> SourceKey in
            if let source = sample.source {
                return SourceKey(
                    bundleIdentifier: source.bundleIdentifier,
                    sourceName: source.sourceName,
                    isWatch: source.isWatch
                )
            }
            return SourceKey(
                bundleIdentifier: "unknown",
                sourceName: "Unknown Source",
                isWatch: false
            )
        }

        let sourceGroups: [SourceGroup] = grouped.map { key, groupSamples in
            let clampedWindows = groupSamples.compactMap { sample -> TimeIntervalWindow? in
                let start = max(sample.start, workoutWindow.start)
                let end = min(sample.end, workoutWindow.end)
                guard end > start else { return nil }
                return TimeIntervalWindow(start: start, end: end)
            }
            let coverage = mergedWindows(clampedWindows).reduce(0.0) { $0 + $1.duration }
            return SourceGroup(key: key, samples: groupSamples, coverageSeconds: coverage)
        }

        let exactPreferredWatch = sourceGroups.filter {
            $0.key.isWatch && $0.key.bundleIdentifier == preferredSource.bundleIdentifier
        }
        let anyWatch = sourceGroups.filter { $0.key.isWatch }

        let candidatePool: [SourceGroup]
        if !exactPreferredWatch.isEmpty {
            candidatePool = exactPreferredWatch
        } else if !anyWatch.isEmpty {
            candidatePool = anyWatch
        } else {
            candidatePool = sourceGroups
        }

        guard let selectedGroup = candidatePool.max(by: { lhs, rhs in
            if !exactPreferredWatch.isEmpty {
                let lhsNameMatch = lhs.key.sourceName == preferredSource.sourceName
                let rhsNameMatch = rhs.key.sourceName == preferredSource.sourceName
                if lhsNameMatch != rhsNameMatch {
                    return !lhsNameMatch && rhsNameMatch
                }
            }
            if abs(lhs.coverageSeconds - rhs.coverageSeconds) > 1e-6 {
                return lhs.coverageSeconds < rhs.coverageSeconds
            }
            if lhs.samples.count != rhs.samples.count {
                return lhs.samples.count < rhs.samples.count
            }
            if lhs.displayName != rhs.displayName {
                return lhs.displayName > rhs.displayName
            }
            return lhs.key.bundleIdentifier > rhs.key.bundleIdentifier
        }) else {
            return DeduplicatedSampleSelection(
                selectedSourceName: nil,
                selectedSourceBundleIdentifier: nil,
                selectedSamples: [],
                droppedDuplicateSourceNames: [],
                hasStraddlingCoalescedSamples: false
            )
        }

        let sortedSelected = selectedGroup.samples.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.end < $1.end
        }

        let droppedNames = Set(
            sourceGroups
                .filter { $0.key != selectedGroup.key }
                .map(\.displayName)
        ).sorted()

        let earliestAllowedStart = workoutWindow.start.addingTimeInterval(-straddleToleranceSeconds)
        let latestAllowedEnd = workoutWindow.end.addingTimeInterval(straddleToleranceSeconds)
        let hasStraddling = sortedSelected.contains { sample in
            sample.start < earliestAllowedStart || sample.end > latestAllowedEnd
        }

        return DeduplicatedSampleSelection(
            selectedSourceName: selectedGroup.displayName,
            selectedSourceBundleIdentifier: selectedGroup.key.bundleIdentifier,
            selectedSamples: sortedSelected,
            droppedDuplicateSourceNames: droppedNames,
            hasStraddlingCoalescedSamples: hasStraddling
        )
    }

    /// Sorts chronologically, removes physiologically impossible values (< 25 or > 240 bpm),
    /// and resolves exact-timestamp duplicates preferring Watch sources.
    public static func deduplicateHeartRateSamples(_ samples: [HeartRateSample]) -> [HeartRateSample] {
        var bestByTimestamp: [Date: HeartRateSample] = [:]
        bestByTimestamp.reserveCapacity(samples.count)

        for sample in samples {
            guard sample.bpm.isFinite,
                  sample.bpm >= minHeartRateBPM,
                  sample.bpm <= maxHeartRateBPM else {
                continue
            }

            if let existing = bestByTimestamp[sample.timestamp] {
                if heartRatePriorityRank(sample) > heartRatePriorityRank(existing) {
                    bestByTimestamp[sample.timestamp] = sample
                }
            } else {
                bestByTimestamp[sample.timestamp] = sample
            }
        }

        return bestByTimestamp.values.sorted { $0.timestamp < $1.timestamp }
    }

    private static func heartRatePriorityRank(_ sample: HeartRateSample) -> Int {
        guard let source = sample.source else { return 0 }
        return source.isWatch ? 2 : 1
    }

    static func mergedWindows(_ windows: [TimeIntervalWindow]) -> [TimeIntervalWindow] {
        let nonEmpty = windows
            .filter { $0.duration > 0 }
            .sorted {
                if $0.start != $1.start { return $0.start < $1.start }
                return $0.end < $1.end
            }

        guard let first = nonEmpty.first else { return [] }
        var result: [TimeIntervalWindow] = [first]

        for window in nonEmpty.dropFirst() {
            let lastIndex = result.count - 1
            if window.start <= result[lastIndex].end {
                result[lastIndex] = TimeIntervalWindow(
                    start: result[lastIndex].start,
                    end: max(result[lastIndex].end, window.end)
                )
            } else {
                result.append(window)
            }
        }

        return result
    }

    static func subtractWindows(
        from baseWindows: [TimeIntervalWindow],
        removing exclusions: [TimeIntervalWindow]
    ) -> [TimeIntervalWindow] {
        let mergedBase = mergedWindows(baseWindows)
        let mergedExclusions = mergedWindows(exclusions)
        guard !mergedBase.isEmpty else { return [] }
        guard !mergedExclusions.isEmpty else { return mergedBase }

        var remaining = mergedBase
        for exclusion in mergedExclusions {
            var next: [TimeIntervalWindow] = []
            for window in remaining {
                if !window.intersects(exclusion) {
                    next.append(window)
                    continue
                }
                if exclusion.start > window.start {
                    next.append(TimeIntervalWindow(start: window.start, end: exclusion.start))
                }
                if exclusion.end < window.end {
                    next.append(TimeIntervalWindow(start: exclusion.end, end: window.end))
                }
            }
            remaining = next
            if remaining.isEmpty { break }
        }

        return remaining.filter { $0.duration > 0 }
    }
}
