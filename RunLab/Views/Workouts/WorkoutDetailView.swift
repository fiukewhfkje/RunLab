import RunLabCore
import SwiftUI
import UniformTypeIdentifiers

struct WorkoutDetailView: View {
    @Bindable var appStore: RunLabAppStore
    let sessionID: UUID

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var manual = false
    @State private var matching = false
    @State private var beltID: UUID?
    @State private var warnExport = false
    @State private var exporting = false
    @State private var document: RunCSV?
    @State private var filename = ""
    @State private var failure: String?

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
                            Menu("Run actions", systemImage: "ellipsis.circle") {
                                Button("Export CSV", systemImage: "square.and.arrow.up") { warnExport = true }
                                actions(run)
                            }
                        }
                    }
                    .onAppear { beltID = run.treadmillSession?.id }
            } else {
                ContentUnavailableView("Run Unavailable", systemImage: "figure.indoor.run")
            }
        }
        .navigationTitle(run?.title ?? "Workout")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $manual) {
            ManualConsoleEntrySheet(appStore: appStore, existingSessionID: run?.id ?? sessionID)
        }
        .sheet(isPresented: $matching) {
            SessionMatchSheet(appStore: appStore, sessionID: run?.id ?? sessionID)
        }
        .alert("Export workout data?", isPresented: $warnExport) {
            Button("Choose Destination") { if let run { export(run.id) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This CSV includes private workout data. A cloud destination may sync the file to other devices.")
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .commaSeparatedText,
                      defaultFilename: filename) { result in
            if case .failure(let error) = result { failure = error.localizedDescription }
        }
        .onChange(of: exporting) { if !exporting { document = nil } }
        .alert("Couldn’t export CSV", isPresented: .init(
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
        } catch { failure = error.localizedDescription }
    }

    @ViewBuilder
    private func actions(_ run: MatchedRunSession) -> some View {
        if run.treadmillSession == nil || run.treadmillSession?.manualEntry != nil {
            Button(run.treadmillSession == nil ? "Add Manual Console Data" : "Edit Manual Console Data",
                   systemImage: "pencil.line") { manual = true }
        }
        if !run.isMatched && !appStore.matchCandidates(for: run).isEmpty {
            Button(run.healthKitWorkout == nil ? "Match with Watch" : "Match with Treadmill",
                   systemImage: "link") { matching = true }
        }
    }

    private func content(_ run: MatchedRunSession) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if run.isDemo {
                    Label("Demo Mode · Synthetic data", systemImage: "testtube.2")
                        .font(.footnote).foregroundStyle(RunLabTheme.warning)
                }
                summary(run)
                if let analysis = appStore.analysis(for: run.id) {
                    metric("Flat-Equivalent Time", analysis.flatEquivalent) { result, _, quality in
                        FlatEquivalentDeltaBanner(result: result, units: units, quality: quality)
                    }
                    let intervals = analysis.intervals.value?.intervals ?? []
                    if analysis.synchronizedTrace.contains(where: {
                        !$0.isGap && ($0.heartRateBPM != nil || $0.speedMetersPerSecond != nil || $0.inclinePercent != nil)
                    }) {
                        heading("Synchronized telemetry")
                        SynchronizedChartsView(trace: analysis.synchronizedTrace, intervals: intervals, units: units)
                    } else if analysis.synchronizedTrace.contains(where: { $0.heartRateBPM != nil || $0.speedMetersPerSecond != nil }) {
                        UnavailableMetricRow(title: "Synchronized telemetry",
                            reason: "The recordings have no shared samples outside signal gaps.")
                    }
                    heading("Physiology & biomechanics")
                    physiology(analysis)
                    if !intervals.isEmpty {
                        heading("Detected intervals")
                        ForEach(intervals) { interval in intervalRow(interval) }
                    }
                }
                context(run)
            }
            .monospacedDigit()
            .padding(16)
        }
        .background(RunLabTheme.canvasBackground)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader).padding(.top, 8)
    }

    private func summary(_ run: MatchedRunSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(run.startDate, format: .dateTime.weekday().month().day().year().hour().minute())
                .font(.subheadline).foregroundStyle(.secondary)
            if let primary = run.primaryDistanceMeters {
                Text(distance(primary.value)).font(.largeTitle.bold())
                ProvenanceBadge(provenance: primary.provenance, compact: true)
            }
            Label("Active \(time(run.activeDurationSeconds))", systemImage: "timer")
                .accessibilityLabel("Active duration \(Duration.seconds(run.activeDurationSeconds).formatted(.units()))")
            if let name = run.treadmillSession?.machineLabel { Label(name, systemImage: "figure.indoor.run") }
            if let source = run.healthKitWorkout?.source.sourceName { Label(source, systemImage: "applewatch") }
            if let watch = run.healthKitWorkout?.watchTotalDistanceMeters,
               let belt = run.treadmillSession,
               let meters = belt.manualEntry?.totalDistanceMeters ?? belt.totalDistanceMeters ??
                belt.samples.last(where: { $0.cumulativeDistanceMeters != nil })?.cumulativeDistanceMeters {
                Divider()
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    comparison("Watch", watch, .watchMeasured)
                    comparison("Treadmill", meters, belt.totalDistanceProvenance)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .runLabSurface()
    }

    private func comparison(_ title: String, _ meters: Double, _ source: MeasurementProvenance) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(distance(meters)).font(.headline)
            ProvenanceBadge(provenance: source, compact: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func metric<Value, Content: View>(_ name: String, _ metric: MetricAvailability<Value>,
        @ViewBuilder display: (Value, MeasurementProvenance, QualityFlag) -> Content) -> some View {
        switch metric {
        case let .available(value, source, quality, _, _):
            display(value, source, quality)
        case let .unavailable(reason, guidance, version):
            UnavailableMetricRow(title: name, reason: reason, guidance: guidance, methodVersion: version)
        }
    }

    private func physiology(_ analysis: WorkoutAnalysisSnapshot) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .topLeading),
                            count: typeSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            metric("Indoor VO₂ max", analysis.vo2Max) { v, source, quality in
                let teen = v.isTeenExploratory || (appStore.activeProfile.ageYears ?? 18) < 18
                let range = "\(number(v.lowerBoundMLKgMin))–\(number(v.upperBoundMLKgMin)) mL/kg/min"
                MetricReadoutCard(title: "Indoor VO₂ max", value: number(v.vo2MaxMLKgMin),
                    subtitle: "mL/kg/min\nRange \(range)" + (teen ? "\nTeen exploratory estimate" : ""),
                    accentColor: RunLabTheme.vo2, provenance: source, quality: teen ? .exploratoryTeen : quality)
            }
            metric("Cardiac drift proxy", analysis.cardiacDrift) { v, source, quality in
                MetricReadoutCard(title: "Cardiac drift proxy", value: signed(v.driftPercent),
                    subtitle: "Early \(number(v.earlyHalfMeanHRBPM, 0)) · Late \(number(v.lateHalfMeanHRBPM, 0)) bpm",
                    accentColor: RunLabTheme.heartRate, provenance: source, quality: quality)
            }
            metric("Aerobic efficiency", analysis.efficiency) { v, source, quality in
                MetricReadoutCard(title: "Aerobic efficiency", value: number(v.metersPerBeat, 2),
                                  subtitle: "m/beat", provenance: source, quality: quality)
            }
            metric("Cadence & step length", analysis.biomechanics) { v, source, quality in
                MetricReadoutCard(title: "Cadence", value: number(v.cadenceStepsPerMinute, 0),
                                  subtitle: "steps/min · \(v.stepSourceName)", provenance: source, quality: quality)
                if let length = v.averageStepLengthMeters {
                    MetricReadoutCard(title: "Average step length",
                        value: number(length * (units == .imperial ? RunLabFormatting.feetPerMeter : 1), 2),
                        unit: units.stepLengthUnitShort, subtitle: "Treadmill distance per step",
                        provenance: .derived, quality: quality)
                } else {
                    UnavailableMetricRow(title: "Average step length", reason: "The step intervals or treadmill distance don’t cover the same active time.")
                }
            }
            metric("Distance disagreement", analysis.deviceAgreement) { v, source, quality in
                MetricReadoutCard(title: "Distance disagreement", value: signed(v.signedDisagreementPercent),
                    subtitle: "Watch relative to treadmill", provenance: source, quality: quality)
            }
            metric("Experimental lactate threshold", analysis.lactateThreshold) { v, source, quality in
                MetricReadoutCard(title: "Lactate threshold", value: speed(v.thresholdSpeedMetersPerSecond),
                    subtitle: "HR deflection at \(number(v.thresholdHeartRateBPM, 0)) bpm. \(v.methodNote)",
                    provenance: source, quality: quality)
            }
        }
    }

    private func intervalRow(_ interval: DetectedInterval) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Work \(interval.id) · \(time(interval.startOffsetSeconds))–\(time(interval.endOffsetSeconds))")
                .font(.headline)
            ProvenanceBadge(provenance: .derived, compact: true)
            Text("\(time(interval.durationSeconds)) · \(distance(interval.distanceMeters))")
            Text("Average speed \(speed(interval.meanSpeedMetersPerSecond))")
            Text("Watch HR · Avg \(bpm(interval.meanHeartRateBPM)) · Peak \(bpm(interval.peakHeartRateBPM))")
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                recovery(30, interval.heartRateRecovery30sBPM)
                recovery(60, interval.heartRateRecovery60sBPM)
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .runLabSurface()
        .accessibilityElement(children: .combine)
    }

    private func recovery(_ seconds: Int, _ value: Double?) -> some View {
        Text("HRR-\(seconds)s \(bpm(value))")
            .font(.caption.weight(.medium))
            .padding(8)
            .background(RunLabTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityLabel("Derived heart rate recovery at \(seconds) seconds, \(bpm(value))")
    }

    private func context(_ run: MatchedRunSession) -> some View {
        let belt = run.treadmillSession
        let warnings = (belt?.parserWarnings ?? []) + (run.matchMetadata?.warnings ?? [])
        return VStack(alignment: .leading, spacing: 10) {
            heading("Session notes & context")
            if let notes = run.notes, !notes.isEmpty { Text(notes) }
            else { Text("No session notes.").foregroundStyle(.secondary) }
            if let manual = belt?.manualEntry {
                ProvenanceBadge(provenance: .manualInput, compact: true)
                if let grade = manual.averageInclinePercent { Text("Average incline \(number(grade))%") }
                if manual.isConfirmedConstantWorkload { Text("Constant speed and grade confirmed") }
                if let fan = manual.fanOn { Text(fan ? "Fan on" : "Fan off") }
                if let rails = manual.railUseNoted { Text(rails ? "Rails used" : "Rails not used") }
                if let notes = manual.calibrationNotes { Text("Calibration · \(notes)") }
            }
            if let belt, !belt.counterResetTimestamps.isEmpty || !belt.interruptionIntervals.isEmpty {
                Text("Counter resets \(belt.counterResetTimestamps.count) · Interruptions \(belt.interruptionIntervals.count)")
                    .foregroundStyle(RunLabTheme.warning)
            }
            ForEach(warnings.indices, id: \.self) { index in
                Label(warnings[index], systemImage: "exclamationmark.triangle")
                    .foregroundStyle(RunLabTheme.warning)
            }
            if !run.isMatched {
                Text(run.healthKitWorkout == nil ? "No Watch workout linked." : "No treadmill recording linked.")
                actions(run).buttonStyle(RunLabSecondaryButtonStyle())
            }
        }
        .font(.subheadline)
    }

    private func number(_ n: Double, _ digits: Int = 1) -> String {
        n.formatted(.number.precision(.fractionLength(digits)))
    }
    private func signed(_ n: Double) -> String { n.formatted(.number.sign(strategy: .always()).precision(.fractionLength(1))) + "%" }
    private func bpm(_ n: Double?) -> String { n.map { "\(number($0, 0)) bpm" } ?? "—" }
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
