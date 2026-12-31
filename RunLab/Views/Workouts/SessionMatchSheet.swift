import RunLabCore
import SwiftUI

struct SessionMatchSheet: View {
    @Bindable var appStore: RunLabAppStore
    let sessionID: UUID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selected: UUID?
    @State private var offset = 0
    @State private var saving = false
    @State private var failure: String?

    private static let quickOffsets = [-15, -5, 0, 5, 15]

    private struct Pair: Identifiable {
        let watch: UUID
        let treadmill: UUID
        let id: UUID
        let title: String
        let date: Date
        let candidate: SessionMatchCandidate
    }

    private var sourceRun: MatchedRunSession? {
        appStore.session(byID: sessionID)
    }

    private var units: UnitPreference {
        appStore.preferences.units
    }

    private var pairs: [Pair] {
        guard let run = sourceRun else { return [] }
        let watches = appStore.unmatchedHealthWorkouts
        let belts = appStore.unmatchedTreadmillSessions
        return appStore.matchCandidates(for: run).compactMap { candidate in
            guard let watch = watches.first(where: { $0.healthKitWorkout?.id == candidate.workout.id }),
                  let belt = belts.first(where: { $0.treadmillSession?.id == candidate.treadmillSession.id }) else { return nil }
            let other = sessionID == watch.id ? belt : watch
            return Pair(watch: watch.id, treadmill: belt.id, id: other.id, title: other.displayTitle,
                        date: other.startDate, candidate: candidate)
        }
    }

    var body: some View {
        let options = pairs
        let activePair = options.first(where: { $0.id == selected })
        let activeOverlap = activePair.map { overlapSeconds(for: $0) } ?? 0

        NavigationStack {
            List {
                if let sourceRun {
                    Section("Selected Workout") {
                        sourceHeader(sourceRun)
                    }
                }

                if options.isEmpty {
                    ContentUnavailableView("No Nearby Workouts", systemImage: "clock")
                } else {
                    Section("Candidates") {
                        ForEach(options) { pair in candidateRow(pair) }
                    }

                    if let activePair {
                        Section {
                            overlapPreview(activePair, overlap: activeOverlap)

                            Stepper(
                                "Clock offset: \(offset.formatted(.number.sign(strategy: .always())))s",
                                value: $offset,
                                in: -60...60
                            )

                            quickOffsetStrip

                            LabeledContent("Shared moving time") {
                                Text(activeOverlap >= SessionMatcher.minimumSharedMovingSeconds ? time(activeOverlap) : "None")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(activeOverlap >= SessionMatcher.minimumSharedMovingSeconds ? Color.primary : RunLabTheme.warning)
                            }
                        } header: {
                            Text("Alignment")
                        } footer: {
                            if activeOverlap < SessionMatcher.minimumSharedMovingSeconds {
                                Text("Matching requires at least one shared second after pauses and treadmill stops.")
                            } else {
                                Text("Keep at 0s unless device clocks differed.")
                            }
                        }
                    }
                }
            }
            .monospacedDigit()
            .safeAreaInset(edge: .bottom) {
                if let activePair {
                    VStack(spacing: 0) {
                        Divider()
                        Button {
                            confirm(activePair)
                        } label: {
                            Text(saving ? "Matching…" : "Confirm Match")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(RunLabPrimaryButtonStyle())
                        .disabled(activeOverlap < SessionMatcher.minimumSharedMovingSeconds || saving)
                        .padding(.horizontal, RunLabSpacing.lg)
                        .padding(.vertical, RunLabSpacing.md)
                    }
                    .background(RunLabTheme.surfacePrimary)
                }
            }
            .navigationTitle("Match Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onChange(of: options.map(\.id), initial: true) { _, ids in
                if let current = selected, ids.contains(current) { return }
                selected = ids.first
                offset = 0
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .alert("Match Failed", isPresented: .init(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {} message: { Text(failure ?? "") }
        }
    }

    @ViewBuilder
    private var quickOffsetStrip: some View {
        let isAX = dynamicTypeSize.isAccessibilitySize
        let buttons = HStack(spacing: RunLabSpacing.xs) {
            ForEach(Self.quickOffsets, id: \.self) { value in
                let isActive = offset == value
                Button {
                    offset = value
                } label: {
                    Text(value == 0 ? "0s" : "\(value.formatted(.number.sign(strategy: .always())))s")
                        .font(.caption.weight(.semibold))
                        .fontDesign(.rounded)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(isActive ? RunLabTheme.onTint : Color.primary)
                        .padding(.horizontal, isAX ? RunLabSpacing.md : 0)
                        .frame(maxWidth: isAX ? nil : .infinity, minHeight: 34)
                        .background(
                            isActive ? RunLabTheme.tint : RunLabTheme.surfaceInset,
                            in: Capsule()
                        )
                        .overlay {
                            if !isActive {
                                Capsule().strokeBorder(RunLabTheme.hairlineBorder, lineWidth: 1)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Set clock offset to \(value) seconds")
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
        .padding(.vertical, 2)

        if isAX {
            ScrollView(.horizontal, showsIndicators: false) {
                buttons
            }
        } else {
            buttons
        }
    }

    private func sourceHeader(_ run: MatchedRunSession) -> some View {
        let isWatch = run.healthKitWorkout != nil
        return HStack(spacing: RunLabSpacing.md) {
            Image(systemName: isWatch ? "applewatch" : (run.treadmillSession?.manualEntry != nil ? "pencil.line" : run.activity.symbol))
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(run.displayTitle)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(run.startDate, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: RunLabSpacing.sm) {
                    Text(RunLabFormatting.formatWorkoutTime(run.activeDurationSeconds))
                    if let distance = run.primaryDistanceMeters {
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(RunLabFormatting.formatDistance(meters: distance.value, units: units))
                    }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func overlapSeconds(for pair: Pair) -> Double {
        let c = pair.candidate
        return SessionMatcher.computeMatchedMovingIntervals(
            workoutWindow: c.workout.window,
            pauseIntervals: c.workout.pauseIntervals,
            treadmillWindow: c.treadmillSession.window,
            treadmillInterruptions: c.treadmillSession.interruptionIntervals,
            clockOffsetSeconds: Double(offset)
        ).reduce(0) { $0 + $1.duration }
    }

    private func overlapPreview(_ pair: Pair, overlap: Double) -> some View {
        let watch = pair.candidate.workout.window
        let beltBase = pair.candidate.treadmillSession.window
        let belt = TimeIntervalWindow(
            start: beltBase.start.addingTimeInterval(Double(offset)),
            end: beltBase.end.addingTimeInterval(Double(offset))
        )

        let spanStart = min(watch.start, belt.start)
        let spanEnd = max(watch.end, belt.end)
        let totalSpan = max(1, spanEnd.timeIntervalSince(spanStart))

        let overlapStart = max(watch.start, belt.start)
        let overlapEnd = min(watch.end, belt.end)

        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let x: (Date) -> CGFloat = { date in
                    CGFloat(min(1, max(0, date.timeIntervalSince(spanStart) / totalSpan))) * width
                }

                ZStack(alignment: .leading) {
                    if overlapEnd > overlapStart {
                        Rectangle()
                            .fill(RunLabTheme.tint.opacity(0.14))
                            .frame(width: max(2, x(overlapEnd) - x(overlapStart)))
                            .offset(x: x(overlapStart))
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Capsule()
                            .fill(RunLabTheme.provenanceWatch)
                            .frame(width: max(6, x(watch.end) - x(watch.start)), height: 10)
                            .offset(x: x(watch.start))

                        Capsule()
                            .fill(RunLabTheme.provenanceTreadmill)
                            .frame(width: max(6, x(belt.end) - x(belt.start)), height: 10)
                            .offset(x: x(belt.start))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 36)

            HStack(spacing: RunLabSpacing.md) {
                Label("Watch", systemImage: "circle.fill")
                    .font(.caption2)
                    .foregroundStyle(RunLabTheme.provenanceWatch)
                Label("Treadmill", systemImage: "circle.fill")
                    .font(.caption2)
                    .foregroundStyle(RunLabTheme.provenanceTreadmill)
                Spacer()
                Text(startAlignmentSummary(watch: watch, belt: belt))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Alignment preview: \(startAlignmentSummary(watch: watch, belt: belt)), shared moving time \(overlap >= SessionMatcher.minimumSharedMovingSeconds ? time(overlap) : "none")")
    }

    private func startAlignmentSummary(watch: TimeIntervalWindow, belt: TimeIntervalWindow) -> String {
        let delta = belt.start.timeIntervalSince(watch.start)
        if abs(delta) < 0.5 {
            return "Same start"
        }
        let amount = time(abs(delta))
        return delta > 0 ? "Watch started \(amount) earlier" : "Treadmill started \(amount) earlier"
    }

    private func candidateRow(_ pair: Pair) -> some View {
        let c = pair.candidate
        let isSelected = selected == pair.id
        let dateText = pair.date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        let machine = c.treadmillSession.machineLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let metadataText = machine.isEmpty ? dateText : "\(dateText) · \(machine)"

        return Button {
            if !isSelected { offset = 0 }
            selected = pair.id
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pair.title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(metadataText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? RunLabTheme.tint : Color.secondary)
                }

                HStack(spacing: RunLabSpacing.sm) {
                    Text("Clock overlap \(time(c.overlapSeconds))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(c.overlapRatio.formatted(.percent.precision(.fractionLength(0))))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(c.overlapRatio >= 1 ? RunLabTheme.positiveDelta : RunLabTheme.warning)
                    if c.overlapRatio > 0 && c.overlapRatio < 1 {
                        Text("Partial")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(RunLabTheme.warning)
                    }
                }

                HStack(spacing: RunLabSpacing.md) {
                    Text(shortStartDelta(c.startDeltaSeconds))
                    if c.workoutPauseCount > 0 {
                        Text("Pauses \(c.workoutPauseCount)")
                    }
                    if c.treadmillInterruptionCount > 0 {
                        Text("Stops \(c.treadmillInterruptionCount)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                ForEach(c.warnings.indices, id: \.self) { i in
                    Label(c.warnings[i], systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(RunLabTheme.warning)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func shortStartDelta(_ seconds: Double) -> String {
        guard abs(seconds) >= 0.5 else { return "Same start" }
        let magnitude = time(abs(seconds))
        return seconds > 0 ? "Watch started \(magnitude) earlier" : "Treadmill started \(magnitude) earlier"
    }

    private func time(_ seconds: Double) -> String { RunLabFormatting.formatDuration(seconds: seconds) }

    private func confirm(_ pair: Pair) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                _ = try await appStore.confirmSessionMatch(
                    workoutSessionID: pair.watch, treadmillSessionID: pair.treadmill,
                    clockOffsetSeconds: Double(offset)
                )
                dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}
