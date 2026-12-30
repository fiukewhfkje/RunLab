import RunLabCore
import SwiftUI
import UniformTypeIdentifiers

struct WorkoutDetailView: View {
    @Bindable var appStore: RunLabAppStore
    let sessionID: UUID
    var onOpenSettings: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var manual = false
    @State private var focusInclineOnManual = false
    @State private var matching = false
    @State private var beltID: UUID?
    @State private var exporting = false
    @State private var document: RunCSV?
    @State private var filename = ""
    @State private var failure: String?
    @State private var failureTitle = "Error"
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
                let hasAnalysis = appStore.analysis(for: run.id) != nil
                content(run)
                    .toolbar {
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            if hasAnalysis {
                                Button("Share Card", systemImage: "square.and.arrow.up") {
                                    showShareCard = true
                                }
                            }
                            Menu("Actions", systemImage: "ellipsis.circle") {
                                if hasAnalysis && run.activeDurationSeconds >= 60 {
                                    Button("Inspect Segment", systemImage: "slider.horizontal.3") {
                                        showSegmentInspector = true
                                    }
                                }
                                actions(run)
                                if run.healthKitWorkout != nil {
                                    Button("Open Apple Health", systemImage: "heart.text.square") {
                                        RunLabTheme.openAppleHealth()
                                    }
                                }
                                Button("Export CSV", systemImage: "doc.text") {
                                    export(run.id)
                                }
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
                .presentationDetents([.large])
            }
        }
        .sheet(isPresented: $manual) {
            ManualConsoleEntrySheet(
                appStore: appStore,
                existingSessionID: run?.id ?? sessionID,
                focusIncline: focusInclineOnManual
            )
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
        .alert("Delete Run?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                guard let run else { return }
                Task {
                    do {
                        try await appStore.deleteSession(id: run.id)
                        dismiss()
                    } catch {
                        failureTitle = "Error"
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
                failureTitle = "Error"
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
            failureTitle = "Error"
            failure = error.localizedDescription
        }
    }

    @ViewBuilder
    private func actions(_ run: MatchedRunSession) -> some View {
        if !run.isMatched && !appStore.matchCandidates(for: run).isEmpty {
            Button(run.healthKitWorkout == nil ? "Match with Watch" : "Match with Treadmill",
                   systemImage: "link") { matching = true }
        }
        if run.treadmillSession == nil || run.treadmillSession?.manualEntry != nil {
            Button(run.treadmillSession == nil ? "Add Console Data" : "Edit Console Data",
                   systemImage: "pencil.line") {
                focusInclineOnManual = false
                manual = true
            }
        }
    }

    private func content(_ run: MatchedRunSession) -> some View {
        let analysis = appStore.analysis(for: run.id)
        let canMatch = !run.isMatched && !appStore.matchCandidates(for: run).isEmpty
        return ScrollView {
            VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
                heroSummary(run, analysis: analysis, canMatch: canMatch)

                warningsBanner(run)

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

                    if hasSecondaryMetrics(analysis, run: run) {
                        heading("Metrics")
                        metricsCard(analysis, run: run)
                    }

                    if !intervals.isEmpty {
                        heading("Intervals")
                        intervalsGrid(intervals)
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
            .font(.title3.weight(.bold))
            .fontDesign(.rounded)
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, RunLabSpacing.xs)
    }

    private func heroSummary(_ run: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?, canMatch: Bool) -> some View {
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
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                    Text(run.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Spacer(minLength: RunLabSpacing.xs)
                    sourceLabel(run)
                }
                Text(run.startDate, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let primary = primaryDistance {
                Text(distance(primary.value))
                    .font(.largeTitle.bold())
                    .fontDesign(.rounded)
                    .foregroundStyle(.primary)
                    .padding(.vertical, 2)
            } else {
                Text(time(run.activeDurationSeconds))
                    .font(.largeTitle.bold())
                    .fontDesign(.rounded)
                    .foregroundStyle(.primary)
                    .padding(.vertical, 2)
            }

            Divider()

            heroStatStrip(run: run, analysis: analysis, avgSpeed: avgSpeed, includeTime: primaryDistance != nil)

            if let watch = run.healthKitWorkout?.watchTotalDistanceMeters,
               let belt = run.treadmillSession,
               let meters = belt.manualEntry?.totalDistanceMeters ?? belt.totalDistanceMeters ??
                belt.samples.last(where: { $0.cumulativeDistanceMeters != nil })?.cumulativeDistanceMeters {
                Divider()

                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.xs))
                        : AnyLayout(HStackLayout(spacing: RunLabSpacing.md))
                    layout {
                        comparison("Watch", watch)
                        comparison("Belt", meters)
                    }
                    if case let .available(v, _, _, _, _) = analysis?.deviceAgreement {
                        Text("Watch \(signed(v.signedDisagreementPercent)) vs Belt")
                            .font(.caption.weight(.semibold))
                            .fontDesign(.rounded)
                            .foregroundStyle(abs(v.signedDisagreementPercent) <= 3 ? RunLabTheme.positiveDelta : RunLabTheme.warning)
                            .accessibilityLabel("Watch is \(signed(v.signedDisagreementPercent)) compared to belt")
                    }
                }
            }

            if canMatch {
                Button {
                    matching = true
                } label: {
                    Label(
                        run.healthKitWorkout == nil ? "Match with Watch" : "Match with Treadmill",
                        systemImage: "link"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(RunLabSecondaryButtonStyle())
            }

            Divider()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, RunLabSpacing.xs)
    }

    private func sourceLabel(_ run: MatchedRunSession) -> some View {
        let info: (symbol: String, text: String) = {
            if run.isMatched {
                let beltText = run.treadmillSession?.manualEntry != nil ? "Manual" : "Belt"
                return ("applewatch", "Watch + \(beltText)")
            } else if run.healthKitWorkout != nil {
                return ("applewatch", "Watch")
            } else if run.treadmillSession?.manualEntry != nil {
                return ("pencil.line", "Manual")
            } else {
                return ("figure.run", "Belt")
            }
        }()

        return HStack(spacing: 4) {
            Image(systemName: info.symbol)
                .imageScale(.small)
            Text(info.text)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    @ViewBuilder
    private func heroStatStrip(run: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?, avgSpeed: Double?, includeTime: Bool) -> some View {
        let stats: [(label: String, value: String, tint: Color)] = {
            var items: [(String, String, Color)] = []
            if includeTime {
                items.append(("Time", time(run.activeDurationSeconds), .primary))
            }
            if let avgSpeed {
                items.append(("Pace", RunLabFormatting.formatPace(metersPerSecond: avgSpeed, units: units), .primary))
            }
            if let hr = analysis?.averageHeartRateBPM {
                items.append(("Avg HR", "\(number(hr, 0)) bpm", RunLabTheme.heartRate))
            }
            if let grade = analysis?.averageInclinePercent {
                items.append(("Grade", RunLabFormatting.formatGrade(percent: grade), RunLabTheme.incline))
            } else if let peak = analysis?.peakHeartRateBPM {
                items.append(("Peak HR", "\(number(peak, 0)) bpm", RunLabTheme.heartRate))
            }
            return items
        }()

        if typeSize.isAccessibilitySize {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), alignment: .leading),
                    GridItem(.flexible(), alignment: .leading)
                ],
                spacing: RunLabSpacing.sm
            ) {
                ForEach(stats, id: \.label) { stat in
                    heroStatCell(stat.label, stat.value, tint: stat.tint)
                }
            }
        } else {
            HStack(spacing: RunLabSpacing.md) {
                ForEach(Array(stats.enumerated()), id: \.element.label) { index, stat in
                    if index > 0 {
                        Divider()
                    }
                    heroStatCell(stat.label, stat.value, tint: stat.tint)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func heroStatCell(_ label: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.weight(.semibold))
                .fontDesign(.rounded)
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
            Text(distance(meters))
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func warningsBanner(_ run: MatchedRunSession) -> some View {
        let belt = run.treadmillSession
        let resetCount = belt?.counterResetTimestamps.count ?? 0
        let interruptionCount = belt?.interruptionIntervals.count ?? 0
        let warnings = (belt?.parserWarnings ?? []) + (run.matchMetadata?.warnings ?? [])
        let hasIssues = resetCount > 0 || interruptionCount > 0 || !warnings.isEmpty

        if hasIssues {
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                if resetCount > 0 || interruptionCount > 0 {
                    Label(
                        "Resets: \(resetCount) · Interruptions: \(interruptionCount)",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(RunLabTheme.warning)
                }
                ForEach(warnings.indices, id: \.self) { index in
                    Label(warnings[index], systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(RunLabTheme.warning)
                }
            }
            .padding(RunLabSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RunLabTheme.warning.opacity(0.10),
                in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
                    .strokeBorder(RunLabTheme.warning.opacity(0.25), lineWidth: 1)
            }
        }
    }

    private struct MetricRow: Identifiable {
        let id: String
        let title: String
        let value: String
        let unit: String?
        let subtitle: String?
        let accent: Color?
        var isPlaceholder: Bool = false
        var action: (() -> Void)? = nil
    }

    private func secondaryMetricRows(_ analysis: WorkoutAnalysisSnapshot, run: MatchedRunSession) -> [MetricRow] {
        var rows: [MetricRow] = []

        let vo2Result = analysis.vo2Max.isAvailable
            ? analysis.vo2Max
            : VO2MaxEstimator.estimateSingleRun(session: run, profile: appStore.activeProfile)
        switch vo2Result {
        case .available(let v, _, _, _, _):
            let teen = v.isTeenExploratory || (appStore.activeProfile.ageYears ?? 18) < 18
            let subtitle: String? = teen ? "Exploratory (<18)" : (v.stageCount == 1 ? "Single-run est." : nil)
            rows.append(
                MetricRow(
                    id: "vo2max",
                    title: "VO₂ Max",
                    value: number(v.vo2MaxMLKgMin),
                    unit: "mL/kg/min",
                    subtitle: subtitle,
                    accent: RunLabTheme.vo2
                )
            )
        case .unavailable(let reason, _, _):
            let opensSettings = reason.localizedCaseInsensitiveContains("Settings") && onOpenSettings != nil
            rows.append(
                MetricRow(
                    id: "vo2max_unavailable",
                    title: "VO₂ Max",
                    value: reason,
                    unit: nil,
                    subtitle: nil,
                    accent: opensSettings ? RunLabTheme.tint : .secondary,
                    isPlaceholder: true,
                    action: opensSettings ? onOpenSettings : nil
                )
            )
        }

        if !analysis.flatEquivalent.isAvailable,
           run.treadmillSession == nil || run.treadmillSession?.manualEntry != nil {
            rows.append(
                MetricRow(
                    id: "flat_adj_add",
                    title: "Flat-Adj Pace",
                    value: "Add incline",
                    unit: nil,
                    subtitle: nil,
                    accent: RunLabTheme.tint,
                    isPlaceholder: true,
                    action: {
                        focusInclineOnManual = true
                        manual = true
                    }
                )
            )
        }

        if analysis.averageInclinePercent != nil, let peak = analysis.peakHeartRateBPM {
            rows.append(
                MetricRow(
                    id: "peak_hr",
                    title: "Peak HR",
                    value: number(peak, 0),
                    unit: "bpm",
                    subtitle: nil,
                    accent: RunLabTheme.heartRate
                )
            )
        }

        if case let .available(v, _, _, _, _) = analysis.cardiacDrift {
            rows.append(
                MetricRow(
                    id: "drift",
                    title: "Cardiac Drift",
                    value: signed(v.driftPercent),
                    unit: nil,
                    subtitle: "\(number(v.earlyHalfMeanHRBPM, 0)) → \(number(v.lateHalfMeanHRBPM, 0)) bpm",
                    accent: RunLabTheme.heartRate
                )
            )
        }

        var stepLengthMeters: Double?
        if case let .available(v, _, _, _, _) = analysis.biomechanics {
            rows.append(
                MetricRow(
                    id: "cadence",
                    title: "Cadence",
                    value: number(v.cadenceStepsPerMinute, 0),
                    unit: "spm",
                    subtitle: nil,
                    accent: nil
                )
            )
            stepLengthMeters = v.averageStepLengthMeters
        }
        if stepLengthMeters == nil, let watch = run.healthKitWorkout {
            let valid = watch.watchStrideLengthSamples.map(\.value).filter { $0.isFinite && $0 > 0.3 && $0 < 3.0 }
            if !valid.isEmpty {
                stepLengthMeters = valid.reduce(0, +) / Double(valid.count)
            }
        }
        if let length = stepLengthMeters {
            rows.append(
                MetricRow(
                    id: "step_length",
                    title: "Step Length",
                    value: number(length * (units == .imperial ? RunLabFormatting.feetPerMeter : 1), 2),
                    unit: units.stepLengthUnitShort,
                    subtitle: nil,
                    accent: nil
                )
            )
        }
        if let watch = run.healthKitWorkout {
            let gct = watch.watchGroundContactTimeSamples.map(\.value).filter { $0.isFinite && $0 >= 100 && $0 <= 500 }
            if !gct.isEmpty {
                let avgGCT = gct.reduce(0, +) / Double(gct.count)
                rows.append(
                    MetricRow(
                        id: "ground_contact",
                        title: "Ground Contact",
                        value: number(avgGCT, 0),
                        unit: "ms",
                        subtitle: nil,
                        accent: nil
                    )
                )
            }
        }
        return rows
    }

    private func hasSecondaryMetrics(_ analysis: WorkoutAnalysisSnapshot, run: MatchedRunSession) -> Bool {
        !secondaryMetricRows(analysis, run: run).isEmpty
    }

    private func metricsCard(_ analysis: WorkoutAnalysisSnapshot, run: MatchedRunSession) -> some View {
        let rows = secondaryMetricRows(analysis, run: run)
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Divider()
                }
                metricCardRow(row)
            }
        }
        .padding(.horizontal, RunLabSpacing.lg)
        .padding(.vertical, RunLabSpacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    @ViewBuilder
    private func metricCardRow(_ row: MetricRow) -> some View {
        let content = Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                        Text(row.value)
                            .font(row.isPlaceholder ? .subheadline.weight(.medium) : .headline.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(row.accent ?? .primary)
                        if let unit = row.unit {
                            Text(unit)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let subtitle = row.subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .fontDesign(.rounded)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .center, spacing: RunLabSpacing.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        if let subtitle = row.subtitle {
                            Text(subtitle)
                                .font(.caption)
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: RunLabSpacing.sm)
                    HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                        Text(row.value)
                            .font(row.isPlaceholder ? .subheadline.weight(.medium) : .headline.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(row.accent ?? .primary)
                        if let unit = row.unit {
                            Text(unit)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        if row.action != nil {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
        .padding(.vertical, RunLabSpacing.md)
        .contentShape(Rectangle())

        if let action = row.action {
            Button(action: action) {
                content
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
        } else {
            content
                .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func intervalsGrid(_ intervals: [DetectedInterval]) -> some View {
        let showHRR = intervals.contains { $0.heartRateRecovery30sBPM != nil || $0.heartRateRecovery60sBPM != nil }

        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            if typeSize.isAccessibilitySize {
                ForEach(Array(intervals.enumerated()), id: \.element.id) { index, interval in
                    if index > 0 {
                        Divider()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("#\(interval.id) · \(time(interval.durationSeconds))")
                            .font(.subheadline.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(.primary)
                        Text(RunLabFormatting.formatPace(metersPerSecond: interval.meanSpeedMetersPerSecond, units: units))
                            .font(.subheadline)
                            .fontDesign(.rounded)
                        Text("\(bpm(interval.meanHeartRateBPM)) / \(bpm(interval.peakHeartRateBPM)) bpm")
                            .font(.subheadline)
                            .fontDesign(.rounded)
                            .foregroundStyle(RunLabTheme.heartRate)
                        if interval.heartRateRecovery30sBPM != nil || interval.heartRateRecovery60sBPM != nil {
                            Text("HRR \(hrrValue(interval.heartRateRecovery30sBPM)) / \(hrrValue(interval.heartRateRecovery60sBPM))")
                                .font(.caption)
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                }
            } else {
                Grid(alignment: .leading, horizontalSpacing: RunLabSpacing.sm, verticalSpacing: RunLabSpacing.sm) {
                    GridRow {
                        Text("#")
                        Text("Time")
                        Text("Pace")
                        Text("Avg / Peak bpm")
                            .gridColumnAlignment(.trailing)
                        if showHRR {
                            Text("HRR")
                                .gridColumnAlignment(.trailing)
                        }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                    Divider()

                    ForEach(intervals) { interval in
                        GridRow {
                            Text("\(interval.id)")
                                .font(.subheadline.weight(.bold))
                                .fontDesign(.rounded)
                                .foregroundStyle(RunLabTheme.speed)
                            Text(time(interval.durationSeconds))
                                .font(.subheadline.weight(.medium))
                                .fontDesign(.rounded)
                                .foregroundStyle(.primary)
                            Text(RunLabFormatting.formatPace(metersPerSecond: interval.meanSpeedMetersPerSecond, units: units))
                                .font(.subheadline)
                                .fontDesign(.rounded)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text("\(bpm(interval.meanHeartRateBPM)) / \(bpm(interval.peakHeartRateBPM))")
                                .font(.subheadline)
                                .fontDesign(.rounded)
                                .foregroundStyle(RunLabTheme.heartRate)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            if showHRR {
                                Text("\(hrrValue(interval.heartRateRecovery30sBPM)) / \(hrrValue(interval.heartRateRecovery60sBPM))")
                                    .font(.caption)
                                    .fontDesign(.rounded)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .accessibilityLabel("Heart rate recovery 30s \(bpm(interval.heartRateRecovery30sBPM)), 60s \(bpm(interval.heartRateRecovery60sBPM))")
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    @ViewBuilder
    private func notesSection(_ run: MatchedRunSession) -> some View {
        let calibrationNotes = run.treadmillSession?.manualEntry?.calibrationNotes
        let hasNotes = !(run.notes?.isEmpty ?? true)
        let hasCalibration = !(calibrationNotes?.isEmpty ?? true)

        if hasNotes || hasCalibration {
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                heading("Notes")
                if let notes = run.notes, !notes.isEmpty {
                    Text(notes).font(.subheadline)
                }
                if let calibrationNotes, !calibrationNotes.isEmpty {
                    Text(calibrationNotes).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func number(_ n: Double, _ digits: Int = 1) -> String {
        n.formatted(.number.precision(.fractionLength(digits)))
    }
    private func signed(_ n: Double) -> String {
        n.formatted(.number.sign(strategy: .always()).precision(.fractionLength(1))) + "%"
    }
    private func bpm(_ n: Double?) -> String { n.map { "\(number($0, 0))" } ?? "—" }
    private func hrrValue(_ n: Double?) -> String { n.map { number($0, 0) } ?? "—" }
    private func time(_ n: Double) -> String { RunLabFormatting.formatDuration(seconds: n) }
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
