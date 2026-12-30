import RunLabCore
import SwiftUI

struct SessionMatchSheet: View {
    @Bindable var appStore: RunLabAppStore
    let sessionID: UUID

    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID?
    @State private var offset = 0
    @State private var saving = false
    @State private var failure: String?

    private struct Pair: Identifiable {
        let watch: UUID
        let treadmill: UUID
        let id: UUID
        let title: String
        let date: Date
        let candidate: SessionMatchCandidate
    }

    private var pairs: [Pair] {
        guard let run = appStore.session(byID: sessionID) else { return [] }
        let watches = appStore.unmatchedHealthWorkouts
        let belts = appStore.unmatchedTreadmillSessions
        return appStore.matchCandidates(for: run).compactMap { candidate in
            guard let watch = watches.first(where: { $0.healthKitWorkout?.id == candidate.workout.id }),
                  let belt = belts.first(where: { $0.treadmillSession?.id == candidate.treadmillSession.id }) else { return nil }
            let other = sessionID == watch.id ? belt : watch
            return Pair(watch: watch.id, treadmill: belt.id, id: other.id, title: other.title,
                        date: other.startDate, candidate: candidate)
        }
    }

    var body: some View {
        let options = pairs
        NavigationStack {
            List {
                if options.isEmpty {
                    ContentUnavailableView("No Nearby Runs", systemImage: "clock")
                } else {
                    Section("Candidates") {
                        ForEach(options) { pair in candidateRow(pair) }
                    }

                    Section {
                        Stepper(
                            "Clock offset: \(offset.formatted(.number.sign(strategy: .always())))s",
                            value: $offset,
                            in: -60...60
                        )
                        if let pair = options.first(where: { $0.id == selected }) {
                            adjustedOverlap(pair)
                        }
                    } footer: {
                        Text("Keep at 0s unless device clocks differed.")
                    }
                }
            }
            .monospacedDigit()
            .navigationTitle("Match Run")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear { if selected == nil { selected = options.first?.id } }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .alert("Match Failed", isPresented: .init(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {} message: { Text(failure ?? "") }
        }
    }

    private func candidateRow(_ pair: Pair) -> some View {
        let c = pair.candidate
        let isSelected = selected == pair.id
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
                        Text("\(pair.date.formatted(.dateTime.month(.abbreviated).day().hour().minute())) · \(c.treadmillSession.machineLabel)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? RunLabTheme.tint : Color.secondary)
                }

                HStack(spacing: RunLabSpacing.sm) {
                    Text("Overlap \(time(c.overlapSeconds))")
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
                    Text("Start \(delta(c.startDeltaSeconds))")
                        .accessibilityLabel("Start \(spokenDelta(c.startDeltaSeconds))")
                    Text("End \(delta(c.endDeltaSeconds))")
                        .accessibilityLabel("End \(spokenDelta(c.endDeltaSeconds))")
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

    private func adjustedOverlap(_ pair: Pair) -> some View {
        let c = pair.candidate
        let belt = c.treadmillSession.window
        let shifted = TimeIntervalWindow(start: belt.start.addingTimeInterval(Double(offset)),
                                         end: belt.end.addingTimeInterval(Double(offset)))
        let overlap = c.workout.window.overlapDuration(with: shifted)
        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            LabeledContent("Overlap") {
                Text(overlap > 0 ? time(overlap) : "None")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(overlap > 0 ? Color.primary : RunLabTheme.warning)
            }
            Button("Confirm Match") { confirm(pair) }
                .buttonStyle(RunLabPrimaryButtonStyle())
                .frame(maxWidth: .infinity)
                .disabled(overlap == 0 || saving)
        }
    }

    private func time(_ seconds: Double) -> String { RunLabFormatting.formatDuration(seconds: seconds) }
    private func delta(_ seconds: Double) -> String { RunLabFormatting.formatSignedDurationDelta(seconds: seconds) }
    private func spokenDelta(_ seconds: Double) -> String {
        guard abs(seconds) >= 0.5 else { return "same time" }
        let magnitude = Duration.seconds(abs(seconds)).formatted(.units())
        return "\(magnitude) \(seconds < 0 ? "earlier" : "later")"
    }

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
