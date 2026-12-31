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
    @State private var comparing = false
    @State private var showShareCard = false
    @State private var showSegmentInspector = false
    @State private var confirmDelete = false

    private var units: UnitPreference { appStore.preferences.units }

    private var session: MatchedRunSession? {
        if let run = appStore.session(byID: sessionID) { return run }
        guard let beltID else { return nil }
        return appStore.activeSessions.first { $0.treadmillSession?.id == beltID }
    }

    private func deleteTitle(for run: MatchedRunSession) -> String {
        run.isRun ? "Delete Run" : "Delete Workout"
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
                            Menu("Actions", systemImage: "ellipsis") {
                                if hasAnalysis && run.activeDurationSeconds >= 60 {
                                    Button("Inspect Segment", systemImage: "slider.horizontal.3") {
                                        showSegmentInspector = true
                                    }
                                }
                                if run.isRun && appStore.runningSessions.count > 1 {
                                    Button("Compare Runs", systemImage: "arrow.left.arrow.right") {
                                        comparing = true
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
                                Button(deleteTitle(for: run), systemImage: "trash", role: .destructive) {
                                    confirmDelete = true
                                }
                            }
                        }
                    }
                    .onAppear { beltID = run.treadmillSession?.id }
            } else {
                ContentUnavailableView("Workout Unavailable", systemImage: "figure.mixed.cardio")
            }
        }
        .navigationTitle(run?.activityTitle ?? "Workout")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $comparing) {
            RunCompareView(appStore: appStore, initialID: run?.id)
        }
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
            } else {
                NavigationStack {
                    ContentUnavailableView("Segment Unavailable", systemImage: "slider.horizontal.3")
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showSegmentInspector = false }
                            }
                        }
                }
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
                NavigationStack {
                    ContentUnavailableView("Summary Unavailable", systemImage: "photo")
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showShareCard = false }
                            }
                        }
                }
            }
        }
        .alert(run.map { "\(deleteTitle(for: $0))?" } ?? "Delete Workout?", isPresented: $confirmDelete) {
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
            Text("Removes this \(run?.isRun == true ? "run" : "workout") locally. Apple Health is unchanged.")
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
        if run.isIndoorFootWorkout && !run.isMatched && appStore.hasMatchCandidates(for: run.id) {
            Button(run.healthKitWorkout == nil ? "Match with Watch" : "Match with Treadmill",
                   systemImage: "link") { matching = true }
        }
        if run.isIndoorFootWorkout && run.treadmillSession == nil {
            Button("Add Incline", systemImage: "arrow.up.right") {
                focusInclineOnManual = true
                manual = true
            }
        } else if run.isIndoorFootWorkout && run.treadmillSession?.manualEntry != nil {
            Button(run.isRun ? "Edit Run" : "Edit Workout", systemImage: "pencil.line") {
                focusInclineOnManual = false
                manual = true
            }
        }
    }

    private func content(_ run: MatchedRunSession) -> some View {
        let analysis = appStore.analysis(for: run.id)
        let canMatch = run.isIndoorFootWorkout && !run.isMatched && appStore.hasMatchCandidates(for: run.id)
        return ScrollView {
            VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
                heroSummary(run, analysis: analysis, canMatch: canMatch)

                warningsBanner(run)

                if let analysis {
                    if run.isIndoorRun, case let .available(result, _, quality, _, _) = analysis.flatEquivalent {
                        FlatEquivalentDeltaBanner(result: result, units: units, quality: quality)
                    }

                    let intervals = run.isIndoorRun ? (analysis.intervals.value?.intervals ?? []) : []
                    if WorkoutTelemetryFormatting.hasPlottableChartData(session: run, analysis: analysis) {
                        SynchronizedChartsView(
                            trace: analysis.synchronizedTrace,
                            intervals: intervals,
                            units: units,
                            session: run
                        )
                    }

                    let rows = secondaryMetricRows(analysis, run: run)
                    if !rows.isEmpty {
                        heading("Metrics")
                        metricsCard(rows)
                    }

                    if run.isIndoorRun, let intervalResult = analysis.intervals.value, !intervalResult.intervals.isEmpty {
                        heading("Intervals")
                        intervalsSection(intervalResult)
                    }
                }

                if let splitsResult = SplitCalculator.compute(session: run, units: units),
                   !splitsResult.splits.isEmpty {
                    splitsSection(splitsResult, run: run)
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
            .runLabSectionHeading()
            .padding(.top, RunLabSpacing.xs)
    }

    private struct HeroStat: Identifiable {
        let id: String
        let label: String
        let value: String
        let tint: Color
    }

    private func computedHeroStats(
        run: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?,
        avgSpeed: Double?,
        includeTime: Bool
    ) -> [HeroStat] {
        var items: [HeroStat] = []
        if includeTime {
            items.append(HeroStat(id: "time", label: "Time", value: RunLabFormatting.formatWorkoutTime(run.activeDurationSeconds), tint: .primary))
        }
        if run.activity.usesDistance, let avgSpeed {
            let mode = WorkoutTelemetryFormatting.speedDisplayMode(for: run.activity)
            let label = mode == .speed ? "Speed" : "Pace"
            let formatted = WorkoutTelemetryFormatting.formatSpeedOrPace(
                metersPerSecond: avgSpeed,
                activity: run.activity,
                units: units
            )
            items.append(HeroStat(id: "speed_pace", label: label, value: formatted, tint: RunLabTheme.speed))
        }
        if let hr = analysis?.averageHeartRateBPM {
            items.append(HeroStat(id: "avg_hr", label: "Avg HR", value: "\(number(hr, 0)) bpm", tint: RunLabTheme.heartRate))
        }

        if run.isIndoorRun {
            if let grade = analysis?.averageInclinePercent {
                items.append(HeroStat(id: "grade", label: "Grade", value: RunLabFormatting.formatGrade(percent: grade), tint: RunLabTheme.incline))
            } else if let peak = analysis?.peakHeartRateBPM {
                items.append(HeroStat(id: "peak_hr", label: "Peak HR", value: "\(number(peak, 0)) bpm", tint: RunLabTheme.heartRate))
            }
        } else if run.activity == .swimming {
            if let peak = analysis?.peakHeartRateBPM {
                items.append(HeroStat(id: "peak_hr", label: "Peak HR", value: "\(number(peak, 0)) bpm", tint: RunLabTheme.heartRate))
            }
        } else if run.isIndoorFootWorkout, let grade = analysis?.averageInclinePercent {
            items.append(HeroStat(id: "grade", label: "Grade", value: RunLabFormatting.formatGrade(percent: grade), tint: RunLabTheme.incline))
        } else if let climb = climbMeters(for: run) {
            items.append(HeroStat(id: "climb", label: "Climb", value: "+\(RunLabFormatting.formatElevation(meters: climb, units: units))", tint: RunLabTheme.incline))
        } else if let peak = analysis?.peakHeartRateBPM {
            items.append(HeroStat(id: "peak_hr", label: "Peak HR", value: "\(number(peak, 0)) bpm", tint: RunLabTheme.heartRate))
        }

        if items.count < 3, let active = run.healthKitWorkout?.activeKilocalories, active.isFinite, active > 0 {
            items.append(HeroStat(id: "active_energy", label: "Active", value: "\(number(active, 0)) kcal", tint: .primary))
        }
        if items.count < 3, let recovery = run.healthKitWorkout?.cardioRecoveryBPM, recovery.isFinite, recovery > 0 {
            items.append(HeroStat(id: "cardio_recovery", label: "Recovery", value: "\(number(recovery, 0)) bpm", tint: .primary))
        }
        return Array(items.prefix(4))
    }

    private func climbMeters(for run: MatchedRunSession) -> Double? {
        guard run.activity != .swimming,
              let elevation = run.healthKitWorkout?.elevationAscendedMeters,
              elevation.isFinite,
              elevation > 0 else { return nil }
        return elevation
    }

    private func heroSummary(_ run: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?, canMatch: Bool) -> some View {
        let primaryDistance = run.displayDistance
        let avgSpeed: Double? = {
            if let s = analysis?.averageSpeedMetersPerSecond, s > 0.1, s.isFinite {
                return s
            }
            if let d = primaryDistance?.value, d > 0, run.activeDurationSeconds > 0 {
                return d / run.activeDurationSeconds
            }
            return nil
        }()
        let stats = computedHeroStats(run: run, analysis: analysis, avgSpeed: avgSpeed, includeTime: primaryDistance != nil)
        let dateLabel = Label {
            Text(run.startDate, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
        } icon: {
            Image(systemName: run.activitySymbol)
        }

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            if run.hasDistinctDisplayTitle {
                Text(run.displayTitle)
                    .font(.headline)
                    .lineLimit(2)
            }
            ViewThatFits(in: .horizontal) {
                HStack {
                    dateLabel
                        .fixedSize()
                    Spacer()
                    sourceLabel(run).fixedSize()
                }
                VStack(alignment: .leading) {
                    dateLabel
                    sourceLabel(run)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)

            if let primary = primaryDistance {
                Text(WorkoutTelemetryFormatting.formatDistance(meters: primary.value, activity: run.activity, units: units))
                    .font(.largeTitle.bold())
                    .fontDesign(.rounded)
                    .foregroundStyle(.primary)
                    .padding(.vertical, 2)
            } else {
                Text(RunLabFormatting.formatWorkoutTime(run.activeDurationSeconds))
                    .font(.largeTitle.bold())
                    .fontDesign(.rounded)
                    .foregroundStyle(.primary)
                    .padding(.vertical, 2)
            }

            if !stats.isEmpty {
                Divider()
                heroStatStrip(stats)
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
        let info: (symbols: [String], text: String) = {
            if run.isMatched {
                if run.treadmillSession?.manualEntry != nil {
                    return (["applewatch", "pencil.line"], "Watch + Manual")
                }
                return (["applewatch", run.activitySymbol], "Watch + Treadmill")
            } else if run.healthKitWorkout != nil {
                return (["applewatch"], "Watch")
            } else if run.treadmillSession?.manualEntry != nil {
                return (["pencil.line"], "Manual")
            } else {
                return ([run.activitySymbol], "Treadmill")
            }
        }()

        return HStack(spacing: 4) {
            HStack(spacing: 2) {
                ForEach(info.symbols, id: \.self) { symbol in
                    Image(systemName: symbol)
                        .imageScale(.small)
                }
            }
            Text(info.text)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .layoutPriority(1)
    }

    @ViewBuilder
    private func heroStatStrip(_ stats: [HeroStat]) -> some View {
        if typeSize.isAccessibilitySize {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), alignment: .leading),
                    GridItem(.flexible(), alignment: .leading)
                ],
                spacing: RunLabSpacing.sm
            ) {
                ForEach(stats) { stat in
                    heroStatCell(stat.label, stat.value, tint: stat.tint)
                }
            }
        } else {
            HStack(spacing: RunLabSpacing.md) {
                ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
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
        let primaryDistance = run.displayDistance
        let avgSpeed: Double? = {
            if let s = analysis.averageSpeedMetersPerSecond, s > 0.1, s.isFinite {
                return s
            }
            if let d = primaryDistance?.value, d > 0, run.activeDurationSeconds > 0 {
                return d / run.activeDurationSeconds
            }
            return nil
        }()
        let heroIDs = Set(
            computedHeroStats(run: run, analysis: analysis, avgSpeed: avgSpeed, includeTime: primaryDistance != nil)
                .map(\.id)
        )

        if run.isIndoorRun {
            let vo2Result = appStore.effectiveVO2Max(for: run.id)
            switch vo2Result {
            case .available(let v, _, _, _, _):
                rows.append(
                    MetricRow(
                        id: "vo2max",
                        title: "VO₂ Max",
                        value: number(v.vo2MaxMLKgMin),
                        unit: nil,
                        subtitle: nil,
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
                        id: "flat_pace_add",
                        title: "Flat Pace",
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
        }

        if !heroIDs.contains("peak_hr"), let peak = analysis.peakHeartRateBPM, peak.isFinite, peak > 0 {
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

        if !heroIDs.contains("climb"),
           let climb = climbMeters(for: run),
           !(run.isIndoorRun && analysis.flatEquivalent.isAvailable) {
            rows.append(
                MetricRow(
                    id: "climb",
                    title: "Climb",
                    value: "+\(number(RunLabFormatting.elevationValue(meters: climb, units: units), 0))",
                    unit: units.elevationUnitShort,
                    subtitle: nil,
                    accent: RunLabTheme.incline
                )
            )
        }

        if run.activity.isFootActivity {
            let stepSummary = WorkoutTelemetryFormatting.stepCountSummary(for: run, analysis: analysis)
            if let cadence = stepSummary?.cadenceSPM {
                rows.append(
                    MetricRow(
                        id: "cadence",
                        title: "Cadence",
                        value: number(cadence, 0),
                        unit: "spm",
                        subtitle: nil,
                        accent: nil
                    )
                )
            }
            if let totalSteps = stepSummary?.totalSteps, totalSteps.isFinite, totalSteps >= 1 {
                rows.append(
                    MetricRow(
                        id: "steps",
                        title: "Steps",
                        value: number(totalSteps, 0),
                        unit: nil,
                        subtitle: nil,
                        accent: nil
                    )
                )
            }

            var stepLengthMeters = analysis.biomechanics.value?.averageStepLengthMeters
            if stepLengthMeters == nil, run.isRun, let watch = run.healthKitWorkout {
                let valid = watch.watchStrideLengthSamples.map(\.value).filter { $0.isFinite && $0 > 0.3 && $0 < 3.0 }
                if !valid.isEmpty {
                    stepLengthMeters = valid.reduce(0, +) / Double(valid.count)
                }
            }
            if let length = stepLengthMeters, length.isFinite, length > 0 {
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
        }

        if let watch = run.healthKitWorkout {
            if !heroIDs.contains("active_energy"), let active = watch.activeKilocalories, active.isFinite, active > 0 {
                let totalSubtitle: String? = {
                    guard let total = watch.totalKilocalories, total.isFinite, total > active + 1 else { return nil }
                    return "\(number(total, 0)) kcal total"
                }()
                rows.append(
                    MetricRow(
                        id: "active_energy",
                        title: "Active Calories",
                        value: number(active, 0),
                        unit: "kcal",
                        subtitle: totalSubtitle,
                        accent: nil
                    )
                )
            } else if !heroIDs.contains("active_energy"), let total = watch.totalKilocalories, total.isFinite, total > 0 {
                rows.append(
                    MetricRow(
                        id: "total_energy",
                        title: "Total Calories",
                        value: number(total, 0),
                        unit: "kcal",
                        subtitle: nil,
                        accent: nil
                    )
                )
            }

            if !heroIDs.contains("cardio_recovery"), let recovery = watch.cardioRecoveryBPM, recovery.isFinite, recovery > 0 {
                rows.append(
                    MetricRow(
                        id: "cardio_recovery",
                        title: "Cardio Recovery",
                        value: number(recovery, 0),
                        unit: "bpm",
                        subtitle: "Peak to 1 min after finish",
                        accent: nil
                    )
                )
            }

            if run.isRun {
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
        }

        let pauses = WorkoutTelemetryFormatting.mergedPauseIntervals(for: run)
        let pausedSeconds = pauses.reduce(0.0) { $0 + $1.duration }
        if pausedSeconds >= 5 {
            if let watch = run.healthKitWorkout {
                rows.append(MetricRow(id: "elapsed_time", title: "Elapsed Time",
                                      value: RunLabFormatting.formatWorkoutTime(watch.window.duration),
                                      unit: nil, subtitle: nil, accent: nil))
            }
            rows.append(
                MetricRow(
                    id: "paused_time",
                    title: "Paused",
                    value: RunLabFormatting.formatWorkoutTime(pausedSeconds),
                    unit: nil,
                    subtitle: pauses.count > 1 ? "\(pauses.count) pauses" : nil,
                    accent: nil
                )
            )
        }
        return rows
    }

    private func metricsCard(_ rows: [MetricRow]) -> some View {
        VStack(spacing: 0) {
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
                            .multilineTextAlignment(.trailing)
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
        .frame(minHeight: 44)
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

    private func formatSplitDistance(_ meters: Double, unit: UnitPreference) -> String {
        RunLabFormatting.formatDistance(meters: meters, units: unit, decimals: 2)
    }

    @ViewBuilder
    private func splitsSection(_ result: WorkoutSplitsResult, run: MatchedRunSession) -> some View {
        let mode = WorkoutTelemetryFormatting.speedDisplayMode(for: run.activity)
        let speedLabel = mode == .speed ? "Speed" : "Pace"
        let fullSpeeds = result.splits.filter { !$0.isPartial }.compactMap(\.averageSpeedMetersPerSecond)
        let allSpeeds = result.splits.compactMap(\.averageSpeedMetersPerSecond)
        let maxSpeed = (fullSpeeds.isEmpty ? allSpeeds : fullSpeeds).max()
        let minSpeed = (fullSpeeds.isEmpty ? allSpeeds : fullSpeeds).min()
        let showBars = allSpeeds.count >= 2 && {
            guard let maxSpeed, let minSpeed else { return false }
            return maxSpeed - minSpeed > 0.05
        }()

        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            heading("Splits")
            if let note = result.note, result.hasAnyGaps || result.isIncompleteCoverage {
                Label(note, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(RunLabTheme.warning)
            }

            VStack(spacing: 0) {
                if !typeSize.isAccessibilitySize {
                    HStack(spacing: RunLabSpacing.sm) {
                        Text(result.unit == .imperial ? "Mi" : "Km")
                            .frame(width: 48, alignment: .leading)
                        Text(speedLabel)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("Time")
                            .frame(width: 56, alignment: .trailing)
                        Text("Avg HR")
                            .frame(width: 46, alignment: .trailing)
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, RunLabSpacing.sm)
                    Divider()
                }

                ForEach(Array(result.splits.enumerated()), id: \.element.id) { index, split in
                    if index > 0 {
                        Divider()
                    }
                    splitRow(
                        split,
                        unit: result.unit,
                        run: run,
                        maxSpeed: showBars ? maxSpeed : nil
                    )
                }
            }
            .padding(.horizontal, RunLabSpacing.lg)
            .padding(.vertical, RunLabSpacing.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
        }
    }

    @ViewBuilder
    private func splitRow(
        _ split: WorkoutSplit,
        unit: UnitPreference,
        run: MatchedRunSession,
        maxSpeed: Double?
    ) -> some View {
        let paceText: String = {
            guard let speed = split.averageSpeedMetersPerSecond else { return "—" }
            return WorkoutTelemetryFormatting.formatSpeedOrPace(
                metersPerSecond: speed,
                activity: run.activity,
                units: unit
            )
        }()
        let barFraction: Double? = {
            guard let maxSpeed, maxSpeed > 0, let speed = split.averageSpeedMetersPerSecond, speed > 0 else {
                return nil
            }
            return min(1.0, max(0.12, speed / maxSpeed))
        }()
        let splitLabel = split.isPartial
            ? "\(formatSplitDistance(split.distanceMeters, unit: unit)) partial"
            : "\(unit == .imperial ? "Mile" : "Kilometer") \(split.index)"
        let accessibilityParts: [String] = [
            splitLabel,
            paceText,
            "active time \(time(split.durationSeconds))",
            split.averageHeartRateBPM.map { "average heart rate \(bpm($0)) bpm" },
            split.averageInclinePercent.map { "grade \(RunLabFormatting.formatGrade(percent: $0))" },
            split.hasPause ? "paused \(time(split.pausedDurationSeconds))" : nil,
            split.hasGap ? "signal gap \(time(split.gapDurationSeconds))" : nil
        ].compactMap { $0 }

        let rowContent = Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(split.isPartial ? formatSplitDistance(split.distanceMeters, unit: unit) : "\(split.index)")
                            .font(.subheadline.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(split.isPartial ? Color.secondary : RunLabTheme.speed)
                        if split.isPartial {
                            Text("Partial")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    Text("\(paceText) · \(time(split.durationSeconds))")
                        .font(.subheadline.weight(.semibold))
                        .fontDesign(.rounded)
                    HStack(spacing: RunLabSpacing.sm) {
                        if let hr = split.averageHeartRateBPM {
                            Text("\(bpm(hr)) bpm")
                                .font(.caption)
                                .fontDesign(.rounded)
                                .foregroundStyle(RunLabTheme.heartRate)
                        }
                        if let grade = split.averageInclinePercent {
                            Text(RunLabFormatting.formatGrade(percent: grade))
                                .font(.caption)
                                .fontDesign(.rounded)
                                .foregroundStyle(RunLabTheme.incline)
                        }
                    }
                    splitFlagLine(split)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                    VStack(alignment: .leading, spacing: 1) {
                        if split.isPartial {
                            Text(RunLabFormatting.distanceValue(meters: split.distanceMeters, units: unit)
                                .formatted(.number.precision(.fractionLength(2))))
                                .font(.subheadline.weight(.semibold))
                                .fontDesign(.rounded)
                                .foregroundStyle(.primary)
                            Text("Partial")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        } else {
                            Text("\(split.index)")
                                .font(.subheadline.weight(.bold))
                                .fontDesign(.rounded)
                                .foregroundStyle(RunLabTheme.speed)
                        }
                    }
                    .frame(width: 48, alignment: .leading)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                            Text(paceText)
                                .font(.subheadline.weight(.semibold))
                                .fontDesign(.rounded)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            if let grade = split.averageInclinePercent {
                                Text(RunLabFormatting.formatGrade(percent: grade))
                                    .font(.caption2.weight(.medium))
                                    .fontDesign(.rounded)
                                    .foregroundStyle(RunLabTheme.incline)
                                    .lineLimit(1)
                            }
                        }

                        if let barFraction {
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(RunLabTheme.surfaceInset)
                                    Capsule()
                                        .fill(RunLabTheme.speed.opacity(0.55))
                                        .frame(width: max(4, proxy.size.width * barFraction))
                                }
                            }
                            .frame(height: 3)
                            .accessibilityHidden(true)
                        }

                        splitFlagLine(split)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text(time(split.durationSeconds))
                        .font(.subheadline.weight(.medium))
                        .fontDesign(.rounded)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: 56, alignment: .trailing)

                    Text(bpm(split.averageHeartRateBPM))
                        .font(.subheadline)
                        .fontDesign(.rounded)
                        .foregroundStyle(split.averageHeartRateBPM != nil ? RunLabTheme.heartRate : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: 46, alignment: .trailing)

                }
            }
        }
        .padding(.vertical, RunLabSpacing.sm)
        .frame(minHeight: 44)
        .contentShape(Rectangle())

        rowContent
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityParts.joined(separator: ", "))
    }

    @ViewBuilder
    private func splitFlagLine(_ split: WorkoutSplit) -> some View {
        if split.hasPause || split.hasGap {
            HStack(spacing: RunLabSpacing.sm) {
                if split.hasPause {
                    Text("Paused \(time(split.pausedDurationSeconds))")
                        .foregroundStyle(.secondary)
                }
                if split.hasGap {
                    Text("Gap \(time(split.gapDurationSeconds))")
                        .foregroundStyle(RunLabTheme.warning)
                }
            }
            .font(.caption2.weight(.medium))
            .fontDesign(.rounded)
        }
    }

    @ViewBuilder
    private func intervalsSection(_ intervalResult: IntervalAnalysisResult) -> some View {
        let intervals = intervalResult.intervals
        let showHRR = intervals.contains { $0.heartRateRecovery30sBPM != nil || $0.heartRateRecovery60sBPM != nil }
        let baselinePace = RunLabFormatting.formatPace(
            metersPerSecond: intervalResult.baselineSpeedMetersPerSecond,
            units: units
        )

        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            Text("\(intervals.count) intervals · Baseline \(baselinePace)")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(spacing: 0) {
                if !typeSize.isAccessibilitySize {
                    HStack(spacing: 6) {
                        Text("#")
                            .frame(width: 20, alignment: .leading)
                        Text("Work")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("Pace")
                            .frame(width: 58, alignment: .trailing)
                        Text(showHRR ? "HR" : "Avg / Peak")
                            .frame(width: showHRR ? 56 : 70, alignment: .trailing)
                        if showHRR {
                            Text("HRR")
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, RunLabSpacing.sm)
                    Divider()
                }

                ForEach(Array(intervals.enumerated()), id: \.element.id) { index, interval in
                    if index > 0 {
                        Divider()
                    }
                    intervalRow(
                        interval,
                        showHRR: showHRR
                    )
                }

                if intervalResult.meanHRR30sBPM != nil || intervalResult.meanHRR60sBPM != nil {
                    Divider()
                    Text("Mean HRR · 30s \(hrrValue(intervalResult.meanHRR30sBPM)) · 60s \(hrrValue(intervalResult.meanHRR60sBPM)) bpm")
                        .font(.caption2.weight(.medium))
                        .fontDesign(.rounded)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, RunLabSpacing.sm)
                }
            }
            .padding(.horizontal, RunLabSpacing.lg)
            .padding(.vertical, RunLabSpacing.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
        }
    }

    @ViewBuilder
    private func intervalRow(_ interval: DetectedInterval, showHRR: Bool) -> some View {
        let paceText = RunLabFormatting.formatPace(metersPerSecond: interval.meanSpeedMetersPerSecond, units: units)
        let distText = interval.distanceMeters > 0
            ? RunLabFormatting.formatDistance(meters: interval.distanceMeters, units: units, decimals: 2)
            : nil
        let windowText = "\(time(interval.startOffsetSeconds))–\(time(interval.endOffsetSeconds))"
        let hrText = "\(bpm(interval.meanHeartRateBPM))/\(bpm(interval.peakHeartRateBPM))"
        let accessibilityParts: [String] = [
            "Interval \(interval.id)",
            "\(time(interval.durationSeconds))",
            distText,
            "from \(windowText)",
            paceText,
            interval.meanInclinePercent.map { "grade \(RunLabFormatting.formatGrade(percent: $0))" },
            "heart rate average \(bpm(interval.meanHeartRateBPM)), peak \(bpm(interval.peakHeartRateBPM)) bpm",
            (interval.heartRateRecovery30sBPM != nil || interval.heartRateRecovery60sBPM != nil)
                ? "heart rate recovery 30s \(bpm(interval.heartRateRecovery30sBPM)), 60s \(bpm(interval.heartRateRecovery60sBPM))"
                : nil
        ].compactMap { $0 }

        let rowContent = Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("#\(interval.id) · \(time(interval.durationSeconds))")
                            .font(.subheadline.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    Text([distText, windowText].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .fontDesign(.rounded)
                        .foregroundStyle(.secondary)
                    HStack(spacing: RunLabSpacing.sm) {
                        Text(paceText)
                            .font(.subheadline.weight(.semibold))
                            .fontDesign(.rounded)
                        if let grade = interval.meanInclinePercent {
                            Text(RunLabFormatting.formatGrade(percent: grade))
                                .font(.caption)
                                .fontDesign(.rounded)
                                .foregroundStyle(RunLabTheme.incline)
                        }
                    }
                    Text("\(bpm(interval.meanHeartRateBPM)) / \(bpm(interval.peakHeartRateBPM)) bpm")
                        .font(.subheadline)
                        .fontDesign(.rounded)
                        .foregroundStyle(RunLabTheme.heartRate)
                    if interval.heartRateRecovery30sBPM != nil || interval.heartRateRecovery60sBPM != nil {
                        Text("HRR 30/60s · \(hrrValue(interval.heartRateRecovery30sBPM)) / \(hrrValue(interval.heartRateRecovery60sBPM)) bpm")
                            .font(.caption)
                            .fontDesign(.rounded)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .center, spacing: 6) {
                    Text("\(interval.id)")
                        .font(.subheadline.weight(.bold))
                        .fontDesign(.rounded)
                        .foregroundStyle(RunLabTheme.speed)
                        .frame(width: 20, alignment: .leading)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(time(interval.durationSeconds))
                            .font(.subheadline.weight(.semibold))
                            .fontDesign(.rounded)
                            .foregroundStyle(.primary)
                        Text([distText, windowText].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption2)
                            .fontDesign(.rounded)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .trailing, spacing: 1) {
                        Text(paceText)
                            .font(.subheadline.weight(.medium))
                            .fontDesign(.rounded)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        if let grade = interval.meanInclinePercent {
                            Text(RunLabFormatting.formatGrade(percent: grade))
                                .font(.caption2)
                                .fontDesign(.rounded)
                                .foregroundStyle(RunLabTheme.incline)
                        }
                    }
                    .frame(width: 58, alignment: .trailing)

                    Text(hrText)
                        .font(.subheadline)
                        .fontDesign(.rounded)
                        .foregroundStyle((interval.meanHeartRateBPM != nil || interval.peakHeartRateBPM != nil) ? RunLabTheme.heartRate : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: showHRR ? 56 : 70, alignment: .trailing)

                    if showHRR {
                        Text("\(hrrValue(interval.heartRateRecovery30sBPM))/\(hrrValue(interval.heartRateRecovery60sBPM))")
                            .font(.caption)
                            .fontDesign(.rounded)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(width: 44, alignment: .trailing)
                    }

                }
            }
        }
        .padding(.vertical, RunLabSpacing.sm)
        .frame(minHeight: 44)
        .contentShape(Rectangle())

        rowContent
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityParts.joined(separator: ", "))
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
    private func bpm(_ n: Double?) -> String { n.map { "\(number($0, 0))" } ?? "—" }
    private func hrrValue(_ n: Double?) -> String { n.map { number($0, 0) } ?? "—" }
    private func time(_ n: Double) -> String { RunLabFormatting.formatDuration(seconds: n) }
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
