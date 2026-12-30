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
    @State private var showUnavailable = false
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

                    if run.activeDurationSeconds >= 60 {
                        DisclosureGroup(isExpanded: $showSegmentInspector) {
                            SegmentInspectorView(
                                session: run,
                                analysis: analysis,
                                profile: appStore.activeProfile,
                                units: units
                            )
                            .padding(.top, RunLabSpacing.sm)
                        } label: {
                            Label("Inspect Segment", systemImage: "slider.horizontal.3")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .tint(RunLabTheme.tint)
                    }

                    if hasMetrics(run, analysis) {
                        heading("Metrics")
                        metricsGrid(run, analysis)
                    }

                    if !intervals.isEmpty {
                        heading("Intervals")
                        intervalsList(intervals)
                    }

                    let withheld = withheldMetrics(from: analysis)
                    if !withheld.isEmpty {
                        DisclosureGroup(isExpanded: $showUnavailable) {
                            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                                ForEach(Array(withheld.enumerated()), id: \.element.id) { index, item in
                                    if index > 0 {
                                        Rectangle()
                                            .fill(RunLabTheme.hairlineBorder)
                                            .frame(height: 1)
                                    }
                                    UnavailableMetricRow(
                                        title: item.title,
                                        reason: item.reason,
                                        guidance: item.guidance,
                                        methodVersion: item.methodVersion,
                                        showsSurface: false
                                    )
                                }
                            }
                            .padding(RunLabSpacing.lg)
                            .runLabSurface()
                            .padding(.top, RunLabSpacing.xs)
                        } label: {
                            Text("Unavailable (\(withheld.count))")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .tint(.secondary)
                    }
                }

                context(run)
            }
            .monospacedDigit()
            .padding(.horizontal, RunLabSpacing.lg)
            .padding(.top, RunLabSpacing.sm)
            .padding(.bottom, RunLabSpacing.xxl)
        }
        .background(RunLabTheme.canvasBackground)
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
        let sourceParts = [run.treadmillSession?.machineLabel, run.healthKitWorkout?.source.sourceName].compactMap { $0 }

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                Text(run.startDate, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: RunLabSpacing.xs)
                if run.isDemo {
                    Label("Demo", systemImage: "testtube.2")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(RunLabTheme.warning)
                        .padding(.horizontal, RunLabSpacing.sm)
                        .padding(.vertical, 3)
                        .background(RunLabTheme.warning.opacity(0.14), in: Capsule())
                }
            }

            if let primary = primaryDistance {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                        Text(distance(primary.value))
                            .font(.largeTitle.weight(.bold))
                            .foregroundStyle(.primary)
                        ProvenanceBadge(provenance: primary.provenance, compact: true)
                    }
                    VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                        Text(distance(primary.value))
                            .font(.largeTitle.weight(.bold))
                            .foregroundStyle(.primary)
                        ProvenanceBadge(provenance: primary.provenance, compact: true)
                    }
                }
            } else {
                Text(time(run.activeDurationSeconds))
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(.primary)
            }

            heroStatStrip(run: run, analysis: analysis, avgSpeed: avgSpeed)

            if !sourceParts.isEmpty {
                Text(sourceParts.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let watch = run.healthKitWorkout?.watchTotalDistanceMeters,
               let belt = run.treadmillSession,
               let meters = belt.manualEntry?.totalDistanceMeters ?? belt.totalDistanceMeters ??
                belt.samples.last(where: { $0.cumulativeDistanceMeters != nil })?.cumulativeDistanceMeters {
                Rectangle()
                    .fill(RunLabTheme.hairlineBorder)
                    .frame(height: 1)

                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.xs))
                    : AnyLayout(HStackLayout(spacing: RunLabSpacing.lg))
                layout {
                    comparison("Watch", watch)
                    comparison("Treadmill", meters)
                    if case let .available(v, _, _, _, _) = analysis?.deviceAgreement {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Delta").font(.caption).foregroundStyle(.secondary)
                            Text(signed(v.signedDisagreementPercent))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(abs(v.signedDisagreementPercent) <= 3 ? RunLabTheme.positiveDelta : RunLabTheme.warning)
                        }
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

    private struct WithheldMetric: Identifiable {
        let id: String
        let title: String
        let reason: String
        let guidance: String?
        let methodVersion: String?
    }

    private func withheldMetrics(from analysis: WorkoutAnalysisSnapshot) -> [WithheldMetric] {
        var items: [WithheldMetric] = []
        if case let .unavailable(reason, guidance, version) = analysis.flatEquivalent {
            items.append(WithheldMetric(id: "flat", title: "Flat-Equivalent", reason: reason, guidance: guidance, methodVersion: version))
        }
        if case let .unavailable(reason, guidance, version) = analysis.vo2Max {
            items.append(WithheldMetric(id: "vo2", title: "VO₂ Max", reason: reason, guidance: guidance, methodVersion: version))
        }
        if case let .unavailable(reason, guidance, version) = analysis.cardiacDrift {
            items.append(WithheldMetric(id: "drift", title: "Cardiac Drift", reason: reason, guidance: guidance, methodVersion: version))
        }
        if case let .unavailable(reason, guidance, version) = analysis.efficiency {
            items.append(WithheldMetric(id: "efficiency", title: "Efficiency", reason: reason, guidance: guidance, methodVersion: version))
        }
        switch analysis.biomechanics {
        case let .available(value, _, _, _, _):
            if value.averageStepLengthMeters == nil {
                items.append(WithheldMetric(
                    id: "step_length",
                    title: "Step Length",
                    reason: "Step intervals and belt distance don’t overlap.",
                    guidance: nil,
                    methodVersion: nil
                ))
            }
        case let .unavailable(reason, guidance, version):
            items.append(WithheldMetric(id: "biomechanics", title: "Running Form", reason: reason, guidance: guidance, methodVersion: version))
        }
        if case let .unavailable(reason, guidance, version) = analysis.deviceAgreement {
            items.append(WithheldMetric(id: "agreement", title: "Watch vs Belt", reason: reason, guidance: guidance, methodVersion: version))
        }
        if case let .unavailable(reason, guidance, version) = analysis.lactateThreshold {
            items.append(WithheldMetric(id: "lactate", title: "Lactate Threshold", reason: reason, guidance: guidance, methodVersion: version))
        }
        return items
    }

    private func hasMetrics(_ run: MatchedRunSession, _ analysis: WorkoutAnalysisSnapshot) -> Bool {
        analysis.vo2Max.isAvailable
            || analysis.cardiacDrift.isAvailable
            || analysis.efficiency.isAvailable
            || analysis.biomechanics.isAvailable
            || analysis.deviceAgreement.isAvailable
            || analysis.lactateThreshold.isAvailable
            || VO2MaxEstimator.estimateFlatLegerMercierNes(session: run, profile: appStore.activeProfile).isAvailable
    }

    private func metricsGrid(_ run: MatchedRunSession, _ analysis: WorkoutAnalysisSnapshot) -> some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: RunLabSpacing.md, alignment: .topLeading),
            count: typeSize.isAccessibilitySize ? 1 : 2
        )
        return LazyVGrid(columns: columns, alignment: .leading, spacing: RunLabSpacing.md) {
            if case let .available(v, source, quality, _, _) = analysis.vo2Max {
                let teen = v.isTeenExploratory || (appStore.activeProfile.ageYears ?? 18) < 18
                let range = "\(number(v.lowerBoundMLKgMin))–\(number(v.upperBoundMLKgMin))"
                MetricReadoutCard(
                    title: "VO₂ Max",
                    value: number(v.vo2MaxMLKgMin),
                    unit: "mL/kg/min",
                    subtitle: teen ? "\(range) · Exploratory <18" : range,
                    accentColor: RunLabTheme.vo2,
                    provenance: source,
                    quality: teen ? .exploratoryTeen : quality
                )
            }
            if case let .available(altVO2, altSource, altQuality, _, _) = VO2MaxEstimator.estimateFlatLegerMercierNes(session: run, profile: appStore.activeProfile) {
                let teen = altVO2.isTeenExploratory || (appStore.activeProfile.ageYears ?? 18) < 18
                let range = "\(number(altVO2.lowerBoundMLKgMin))–\(number(altVO2.upperBoundMLKgMin))"
                MetricReadoutCard(
                    title: "VO₂ Cross-Check",
                    value: number(altVO2.vo2MaxMLKgMin),
                    unit: "mL/kg/min",
                    subtitle: teen ? "\(range) · Flat · <18" : "\(range) · Flat",
                    accentColor: RunLabTheme.vo2,
                    provenance: altSource,
                    quality: teen ? .exploratoryTeen : altQuality
                )
            }
            if case let .available(v, source, quality, _, _) = analysis.cardiacDrift {
                MetricReadoutCard(
                    title: "Cardiac Drift",
                    value: signed(v.driftPercent),
                    subtitle: "\(number(v.earlyHalfMeanHRBPM, 0)) → \(number(v.lateHalfMeanHRBPM, 0)) bpm",
                    accentColor: RunLabTheme.heartRate,
                    provenance: source,
                    quality: quality
                )
            }
            if case let .available(v, source, quality, _, _) = analysis.efficiency {
                MetricReadoutCard(
                    title: "Efficiency",
                    value: number(v.metersPerBeat, 2),
                    unit: "m/beat",
                    provenance: source,
                    quality: quality
                )
            }
            if case let .available(v, source, quality, _, _) = analysis.biomechanics {
                MetricReadoutCard(
                    title: "Cadence",
                    value: number(v.cadenceStepsPerMinute, 0),
                    unit: "spm",
                    subtitle: v.stepSourceName,
                    provenance: source,
                    quality: quality
                )
                if let length = v.averageStepLengthMeters {
                    MetricReadoutCard(
                        title: "Step Length",
                        value: number(length * (units == .imperial ? RunLabFormatting.feetPerMeter : 1), 2),
                        unit: units.stepLengthUnitShort,
                        provenance: .derived,
                        quality: quality
                    )
                }
            }
            if case let .available(v, source, quality, _, _) = analysis.deviceAgreement {
                MetricReadoutCard(
                    title: "Watch vs Belt",
                    value: signed(v.signedDisagreementPercent),
                    provenance: source,
                    quality: quality
                )
            }
            if case let .available(v, source, quality, _, _) = analysis.lactateThreshold {
                MetricReadoutCard(
                    title: "Lactate Threshold",
                    value: speed(v.thresholdSpeedMetersPerSecond),
                    subtitle: "\(number(v.thresholdHeartRateBPM, 0)) bpm · Experimental",
                    provenance: source,
                    quality: quality
                )
            }
        }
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
    private func context(_ run: MatchedRunSession) -> some View {
        let belt = run.treadmillSession
        let manualEntry = belt?.manualEntry
        let warnings = (belt?.parserWarnings ?? []) + (run.matchMetadata?.warnings ?? [])
        let hasNotes = !(run.notes?.isEmpty ?? true)
        let hasIssues = (belt.map { !$0.counterResetTimestamps.isEmpty || !$0.interruptionIntervals.isEmpty } ?? false) || !warnings.isEmpty
        let hasManualDetails = manualEntry != nil
        let showUnmatched = !run.isMatched

        if hasNotes || hasIssues || hasManualDetails || showUnmatched {
            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                if showUnmatched {
                    HStack(spacing: RunLabSpacing.sm) {
                        actions(run).buttonStyle(RunLabSecondaryButtonStyle())
                    }
                }

                if hasNotes || hasManualDetails || hasIssues {
                    heading("Notes")
                    VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                        if let notes = run.notes, !notes.isEmpty {
                            Text(notes).font(.subheadline)
                        }
                        if let manual = manualEntry {
                            let tags: [String] = [
                                manual.averageInclinePercent.map { "Incline \(number($0))%" },
                                manual.isConfirmedConstantWorkload ? "Constant load" : nil,
                                manual.fanOn.map { $0 ? "Fan on" : "Fan off" },
                                manual.railUseNoted.map { $0 ? "Rails used" : "No rails" }
                            ].compactMap { $0 }
                            if !tags.isEmpty {
                                Text(tags.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let cal = manual.calibrationNotes, !cal.isEmpty {
                                Text(cal).font(.caption).foregroundStyle(.secondary)
                            }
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
