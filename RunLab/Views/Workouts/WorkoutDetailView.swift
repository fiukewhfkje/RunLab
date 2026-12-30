import RunLabCore
import SwiftUI
import UniformTypeIdentifiers

struct WorkoutDetailView: View {
    @Bindable var appStore: RunLabAppStore
    let sessionID: UUID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var manual = false
    @State private var matching = false
    @State private var beltID: UUID?
    @State private var warnExport = false
    @State private var exporting = false
    @State private var document: RunCSV?
    @State private var filename = ""
    @State private var failure: String?
    @State private var failureTitle = "Action Failed"
    @State private var showShareCard = false
    @State private var showSegmentInspector = false
    @State private var confirmDelete = false

    private var units: UnitPreference { appStore.preferences.units }

    private var session: MatchedRunSession? {
        if let run = appStore.session(byID: sessionID) { return run }
        guard let beltID else { return nil }
        return appStore.activeSessions.first { $0.treadmillSession?.id == beltID }
    }

    var body: some View {
        let run = session
        Group {
            if let run {
                content(run)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu("Actions", systemImage: "ellipsis.circle") {
                                if appStore.analysis(for: run.id) != nil {
                                    if run.activeDurationSeconds >= 60 {
                                        Button("Inspect Segment", systemImage: "slider.horizontal.3") {
                                            showSegmentInspector = true
                                        }
                                    }
                                    Button("Share Card", systemImage: "photo") { showShareCard = true }
                                }
                                Button("Export CSV", systemImage: "square.and.arrow.up") { warnExport = true }
                                actions(run)
                                Divider()
                                Button("Delete Run", systemImage: "trash", role: .destructive) {
                                    confirmDelete = true
                                }
                            }
                        }
                    }
                    .onAppear { beltID = run.treadmillSession?.id }
            } else {
                ContentUnavailableView("Run Unavailable", systemImage: "figure.run")
            }
        }
        .navigationTitle("Workout")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showSegmentInspector) {
            if let run, let analysis = appStore.analysis(for: run.id) {
                NavigationStack {
                    ScrollView {
                        SegmentInspectorView(
                            session: run,
                            analysis: analysis,
                            profile: appStore.activeProfile,
                            units: units
                        )
                        .padding(RunLabSpacing.lg)
                    }
                    .background(RunLabTheme.canvasBackground.ignoresSafeArea())
                    .navigationTitle("Inspect Segment")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showSegmentInspector = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
        .sheet(isPresented: $manual) {
            ManualConsoleEntrySheet(appStore: appStore, existingSessionID: run?.id ?? sessionID)
        }
        .sheet(isPresented: $matching) {
            SessionMatchSheet(appStore: appStore, sessionID: run?.id ?? sessionID)
        }
        .sheet(isPresented: $showShareCard) {
            if let run, let analysis = appStore.analysis(for: run.id) {
                RunShareCardSheet(session: run, analysis: analysis, units: units)
            } else {
                ContentUnavailableView("Summary Unavailable", systemImage: "photo")
            }
        }
        .alert("Export CSV?", isPresented: $warnExport) {
            Button("Choose Destination") { if let run { export(run.id) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Contains local workout data.")
        }
        .alert("Delete Run?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                guard let run else { return }
                Task {
                    do {
                        try await appStore.deleteSession(id: run.id)
                        dismiss()
                    } catch {
                        failureTitle = "Delete Failed"
                        failure = error.localizedDescription
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes this run locally. Apple Health is unchanged.")
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .commaSeparatedText,
                      defaultFilename: filename) { result in
            if case .failure(let error) = result {
                failureTitle = "Export Failed"
                failure = error.localizedDescription
            }
        }
        .onChange(of: exporting) { if !exporting { document = nil } }
        .alert(failureTitle, isPresented: .init(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {} message: { Text(failure ?? "") }
    }

    private func export(_ id: UUID) {
        do {
            let url = try appStore.exportSessionCSVFile(sessionID: id)
            defer { appStore.cleanupExportFile(at: url) }
            document = RunCSV(data: try Data(contentsOf: url))
            filename = url.deletingPathExtension().lastPathComponent
            exporting = true
        } catch {
            failureTitle = "Export Failed"
            failure = error.localizedDescription
        }
    }

    @ViewBuilder
    private func actions(_ run: MatchedRunSession) -> some View {
        if run.treadmillSession == nil || run.treadmillSession?.manualEntry != nil {
            Button(run.treadmillSession == nil ? "Add Console Data" : "Edit Console Data",
                   systemImage: "pencil.line") { manual = true }
        }
        if !run.isMatched && !appStore.matchCandidates(for: run).isEmpty {
            Button(run.healthKitWorkout == nil ? "Match with Watch" : "Match with Treadmill",
                   systemImage: "link") { matching = true }
        }
    }

    private func content(_ run: MatchedRunSession) -> some View {
        let analysis = appStore.analysis(for: run.id)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: RunLabSpacing.lg) {
                heroSummary(run, analysis: analysis)

                if let analysis {
                    if case let .available(result, _, quality, _, _) = analysis.flatEquivalent {
                        FlatEquivalentDeltaBanner(result: result, units: units, quality: quality)
                    }

                    let intervals = analysis.intervals.value?.intervals ?? []
                    if analysis.synchronizedTrace.contains(where: {
                        !$0.isGap && ($0.heartRateBPM != nil || $0.speedMetersPerSecond != nil || $0.inclinePercent != nil)
                    }) {
                        SynchronizedChartsView(trace: analysis.synchronizedTrace, intervals: intervals, units: units)
                    }

                    if hasMetrics(analysis) {
                        metricsGrid(analysis)
                    }

                    if !intervals.isEmpty {
                        heading("Intervals")
                        intervalsList(intervals)
                    }
                }

                notesSection(run)
            }
            .monospacedDigit()
            .padding(.horizontal, RunLabSpacing.lg)
            .padding(.top, RunLabSpacing.sm)
            .padding(.bottom, RunLabSpacing.xxl)
        }
        .background(RunLabTheme.canvasBackground.ignoresSafeArea())
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, RunLabSpacing.xs)
    }

    private func heroSummary(_ run: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?) -> some View {
        let primaryDistance = run.primaryDistanceMeters
        let avgSpeed: Double? = {
            if let s = analysis?.averageSpeedMetersPerSecond, s > 0.1, s.isFinite {
                return s
            }
            if let d = primaryDistance?.value, d > 0, run.activeDurationSeconds > 0 {
                return d / run.activeDurationSeconds
            }
            return nil
        }()

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(run.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(run.startDate, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let primary = primaryDistance {
                Text(distance(primary.value))
                    .font(.largeTitle.bold())
                    .foregroundStyle(.primary)
            } else {
                Text(time(run.activeDurationSeconds))
                    .font(.largeTitle.bold())
                    .foregroundStyle(.primary)
            }

            heroStatStrip(run: run, analysis: analysis, avgSpeed: avgSpeed)

            if let watch = run.healthKitWorkout?.watchTotalDistanceMeters,
               let belt = run.treadmillSession,
               let meters = belt.manualEntry?.totalDistanceMeters ?? belt.totalDistanceMeters ??
                belt.samples.last(where: { $0.cumulativeDistanceMeters != nil })?.cumulativeDistanceMeters {
                Rectangle()
                    .fill(RunLabTheme.hairlineBorder)
                    .frame(height: 1)

                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.xs))
                    : AnyLayout(HStackLayout(spacing: RunLabSpacing.md))
                layout {
                    comparison("Watch", watch)
                    comparison("Belt", meters)
                    if case let .available(v, _, _, _, _) = analysis?.deviceAgreement {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Diff").font(.caption).foregroundStyle(.secondary)
                            Text(signed(v.signedDisagreementPercent))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(abs(v.signedDisagreementPercent) <= 3 ? RunLabTheme.positiveDelta : RunLabTheme.warning)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(RunLabSpacing.lg)
        .runLabSurface(elevated: true)
    }

    @ViewBuilder
    private func heroStatStrip(run: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?, avgSpeed: Double?) -> some View {
        let stats: [(label: String, value: String, tint: Color)] = {
            var items: [(String, String, Color)] = [
                ("Time", time(run.activeDurationSeconds), .primary)
            ]
            if let avgSpeed {
                items.append(("Pace", RunLabFormatting.formatPace(metersPerSecond: avgSpeed, units: units), .primary))
            }
            if let hr = analysis?.averageHeartRateBPM {
                items.append(("Avg HR", "\(number(hr, 0)) bpm", RunLabTheme.heartRate))
            }
            if let grade = analysis?.averageInclinePercent {
                items.append(("Grade", RunLabFormatting.formatGrade(percent: grade), RunLabTheme.incline))
            } else if let peak = analysis?.peakHeartRateBPM {
                items.append(("Peak HR", "\(number(peak, 0))", RunLabTheme.heartRate))
            }
            return items
        }()

        if typeSize.isAccessibilitySize {
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: RunLabSpacing.sm) {
                ForEach(stats, id: \.label) { stat in
                    heroStatCell(stat.label, stat.value, tint: stat.tint)
                }
            }
        } else {
            HStack(spacing: RunLabSpacing.md) {
                ForEach(Array(stats.enumerated()), id: \.element.label) { index, stat in
                    if index > 0 {
                        Rectangle()
                            .fill(RunLabTheme.hairlineBorder)
                            .frame(width: 1, height: 28)
                    }
                    heroStatCell(stat.label, stat.value, tint: stat.tint)
                }
            }
        }
    }

    private func heroStatCell(_ label: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.weight(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func comparison(_ title: String, _ meters: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(distance(meters)).font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func hasMetrics(_ analysis: WorkoutAnalysisSnapshot) -> Bool {
        analysis.vo2Max.isAvailable
            || analysis.cardiacDrift.isAvailable
            || analysis.efficiency.isAvailable
            || analysis.biomechanics.isAvailable
            || analysis.deviceAgreement.isAvailable
            || analysis.lactateThreshold.isAvailable
    }

    private func metricsGrid(_ analysis: WorkoutAnalysisSnapshot) -> some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: RunLabSpacing.md, alignment: .topLeading),
            count: typeSize.isAccessibilitySize ? 1 : 2
        )
        return LazyVGrid(columns: columns, alignment: .leading, spacing: RunLabSpacing.md) {
            if case let .available(v, _, _, _, _) = analysis.vo2Max {
                let teen = v.isTeenExploratory || (appStore.activeProfile.ageYears ?? 18) < 18
                let range = "\(number(v.lowerBoundMLKgMin))–\(number(v.upperBoundMLKgMin))"
                statCard(
                    title: "VO₂ Max",
                    value: number(v.vo2MaxMLKgMin),
                    unit: "mL/kg/min",
                    subtitle: teen ? "\(range) · <18" : range,
                    accent: RunLabTheme.vo2
                )
            }
            if case let .available(v, _, _, _, _) = analysis.cardiacDrift {
                statCard(
                    title: "Drift",
                    value: signed(v.driftPercent),
                    subtitle: "\(number(v.earlyHalfMeanHRBPM, 0))→\(number(v.lateHalfMeanHRBPM, 0)) bpm",
                    accent: RunLabTheme.heartRate
                )
            }
            if case let .available(v, _, _, _, _) = analysis.efficiency {
                statCard(
                    title: "Efficiency",
                    value: number(v.metersPerBeat, 2),
                    unit: "m/beat"
                )
            }
            if case let .available(v, _, _, _, _) = analysis.biomechanics {
                statCard(
                    title: "Cadence",
                    value: number(v.cadenceStepsPerMinute, 0),
                    unit: "spm"
                )
                if let length = v.averageStepLengthMeters {
                    statCard(
                        title: "Step Length",
                        value: number(length * (units == .imperial ? RunLabFormatting.feetPerMeter : 1), 2),
                        unit: units.stepLengthUnitShort
                    )
                }
            }
            if case let .available(v, _, _, _, _) = analysis.deviceAgreement {
                statCard(
                    title: "Watch vs Belt",
                    value: signed(v.signedDisagreementPercent)
                )
            }
            if case let .available(v, _, _, _, _) = analysis.lactateThreshold {
                statCard(
                    title: "Lactate",
                    value: speed(v.thresholdSpeedMetersPerSecond),
                    subtitle: "\(number(v.thresholdHeartRateBPM, 0)) bpm"
                )
            }
        }
    }

    private func statCard(
        title: String,
        value: String,
        unit: String? = nil,
        subtitle: String? = nil,
        accent: Color? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Text(value)
                        .font(.title2.bold())
                        .foregroundStyle(accent ?? .primary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    if let unit {
                        Text(unit)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                    Text(value)
                        .font(.title2.bold())
                        .foregroundStyle(accent ?? .primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if let unit {
                        Text(unit)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(RunLabSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .runLabSurface()
        .accessibilityElement(children: .combine)
    }

    private func intervalsList(_ intervals: [DetectedInterval]) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            ForEach(Array(intervals.enumerated()), id: \.element.id) { index, interval in
                if index > 0 {
                    Rectangle()
                        .fill(RunLabTheme.hairlineBorder)
                        .frame(height: 1)
                }
                intervalRow(interval)
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func intervalRow(_ interval: DetectedInterval) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                Text("#\(interval.id)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(RunLabTheme.speed)
                Text("\(time(interval.startOffsetSeconds))–\(time(interval.endOffsetSeconds))")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: RunLabSpacing.xs)
                Text("\(time(interval.durationSeconds)) · \(distance(interval.distanceMeters))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            let statsLayout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: RunLabSpacing.md))

            statsLayout {
                Text(RunLabFormatting.formatPace(metersPerSecond: interval.meanSpeedMetersPerSecond, units: units))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                Text("\(bpm(interval.meanHeartRateBPM)) / \(bpm(interval.peakHeartRateBPM))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(RunLabTheme.heartRate)
                Spacer(minLength: 0)
                if interval.heartRateRecovery30sBPM != nil || interval.heartRateRecovery60sBPM != nil {
                    Text("HRR \(hrrValue(interval.heartRateRecovery30sBPM)) / \(hrrValue(interval.heartRateRecovery60sBPM))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Heart rate recovery 30s \(bpm(interval.heartRateRecovery30sBPM)), 60s \(bpm(interval.heartRateRecovery60sBPM))")
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func notesSection(_ run: MatchedRunSession) -> some View {
        let belt = run.treadmillSession
        let calibrationNotes = belt?.manualEntry?.calibrationNotes
        let warnings = (belt?.parserWarnings ?? []) + (run.matchMetadata?.warnings ?? [])
        let hasNotes = !(run.notes?.isEmpty ?? true)
        let hasCalibration = !(calibrationNotes?.isEmpty ?? true)
        let hasIssues = (belt.map { !$0.counterResetTimestamps.isEmpty || !$0.interruptionIntervals.isEmpty } ?? false) || !warnings.isEmpty

        if hasNotes || hasCalibration || hasIssues {
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                heading("Notes")
                if let notes = run.notes, !notes.isEmpty {
                    Text(notes).font(.subheadline)
                }
                if let calibrationNotes, !calibrationNotes.isEmpty {
                    Text(calibrationNotes).font(.caption).foregroundStyle(.secondary)
                }
                if let belt, !belt.counterResetTimestamps.isEmpty || !belt.interruptionIntervals.isEmpty {
                    Text("Resets \(belt.counterResetTimestamps.count) · Interruptions \(belt.interruptionIntervals.count)")
                        .font(.caption)
                        .foregroundStyle(RunLabTheme.warning)
                }
                ForEach(warnings.indices, id: \.self) { index in
                    Label(warnings[index], systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(RunLabTheme.warning)
                }
            }
        }
    }

    private func number(_ n: Double, _ digits: Int = 1) -> String {
        n.formatted(.number.precision(.fractionLength(digits)))
    }
    private func signed(_ n: Double) -> String { n.formatted(.number.sign(strategy: .always()).precision(.fractionLength(1))) + "%" }
    private func bpm(_ n: Double?) -> String { n.map { "\(number($0, 0))" } ?? "—" }
    private func hrrValue(_ n: Double?) -> String { n.map { number($0, 0) } ?? "—" }
    private func time(_ n: Double) -> String { RunLabFormatting.formatDuration(seconds: n) }
    private func speed(_ n: Double) -> String { RunLabFormatting.formatSpeed(metersPerSecond: n, units: units) }
    private func distance(_ n: Double) -> String { RunLabFormatting.formatDistance(meters: n, units: units) }
}

private struct RunCSV: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
