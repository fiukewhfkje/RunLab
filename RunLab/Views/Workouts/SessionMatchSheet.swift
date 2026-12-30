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
                    ContentUnavailableView("No Nearby Recordings", systemImage: "clock")
                } else {
                    Section("Ranked by recorded overlap") {
                        ForEach(options) { pair in candidateRow(pair) }
                    }
                    Section {
                        Stepper("Clock offset \(offset.formatted(.number.sign(strategy: .always()))) s",
                                value: $offset, in: -60...60)
                        if let pair = options.first(where: { $0.id == selected }) {
                            adjustedOverlap(pair)
                        }
                    } footer: {
                        Text("Positive offsets shift treadmill timestamps later. RunLab never auto-shifts heart rate peaks to match speed peaks because heart rate lags physiologically.")
                    }
                }
            }
            .monospacedDigit()
            .navigationTitle("Match Recordings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear { if selected == nil { selected = options.first?.id } }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .alert("Couldn’t match recordings", isPresented: .init(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {} message: { Text(failure ?? "") }
        }
    }

    private func candidateRow(_ pair: Pair) -> some View {
        let c = pair.candidate
        return Button {
            if selected != pair.id { offset = 0 }
            selected = pair.id
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(pair.title).font(.headline)
                    Spacer()
                    Image(systemName: selected == pair.id ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(RunLabTheme.tint)
                }
                Text(pair.date, format: .dateTime.month().day().year().hour().minute())
                Text(c.treadmillSession.machineLabel)
                Text("Overlap \(time(c.overlapSeconds)) · \(c.overlapRatio.formatted(.percent.precision(.fractionLength(1))))")
                    .font(.subheadline.bold())
                Text("Treadmill − Watch")
                    .accessibilityLabel("Treadmill relative to Watch")
                Text("Start \(delta(c.startDeltaSeconds)) · End \(delta(c.endDeltaSeconds))")
                    .accessibilityLabel("Start \(spokenDelta(c.startDeltaSeconds)), End \(spokenDelta(c.endDeltaSeconds))")
                Text("Watch pauses \(c.workoutPauseCount) · \(time(c.workoutPauseSeconds))")
                Text("Treadmill interruptions \(c.treadmillInterruptionCount) · \(time(c.treadmillInterruptionSeconds))")
                if c.overlapRatio > 0 && c.overlapRatio < 1 {
                    Text("Partial overlap").foregroundStyle(RunLabTheme.warning)
                }
                ForEach(c.warnings.indices, id: \.self) { i in
                    Text(c.warnings[i]).foregroundStyle(RunLabTheme.warning)
                }
            }
            .font(.footnote)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected == pair.id ? .isSelected : [])
    }

    private func adjustedOverlap(_ pair: Pair) -> some View {
        let c = pair.candidate
        let belt = c.treadmillSession.window
        let shifted = TimeIntervalWindow(start: belt.start.addingTimeInterval(Double(offset)),
                                         end: belt.end.addingTimeInterval(Double(offset)))
        let overlap = c.workout.window.overlapDuration(with: shifted)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Adjusted overlap \(time(overlap))")
            if overlap == 0 { Text("The recordings don’t overlap.").foregroundStyle(RunLabTheme.warning) }
            Button("Confirm Match") { confirm(pair) }
                .buttonStyle(RunLabPrimaryButtonStyle())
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
