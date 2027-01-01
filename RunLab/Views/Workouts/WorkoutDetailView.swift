import RunLabCore
import SwiftUI
import UniformTypeIdentifiers

struct WorkoutDetailView: View {
    @Bindable var appStore: RunLabAppStore
    let sessionID: UUID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openRunLabSettings) private var openSettings
    @State private var manual = false
    @State private var beltID: UUID?
    @State private var savingToHealth = false
    @State private var exporting = false
    @State private var document: RunCSV?
    @State private var filename = ""
    @State private var failure: String?
    @State private var failureTitle = "Error"
    @State private var comparing = false
    @State private var showShareCard = false
    @State private var showSegmentInspector = false
    @State private var showVO2Reason = false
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
                existingSessionID: run?.id ?? sessionID
            )
        }
        .sheet(isPresented: $showShareCard) {
            if let run, let analysis = appStore.analysis(for: run.id) {
                RunShareCardSheet(
                    session: run,
                    analysis: analysis,
                    units: units,
                    effectiveVO2Max: appStore.effectiveVO2Max(for: run.id)
                )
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
            if let run, run.isExportedManualOnly {
                Button("Delete from RunLab & Health", role: .destructive) {
                    delete(run.id, alsoDeleteFromHealth: true)
                }
                Button("Delete from RunLab Only", role: .destructive) {
                    delete(run.id)
                }
            } else {
                Button("Delete", role: .destructive) {
                    guard let run else { return }
                    delete(run.id)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if run?.healthKitWorkout != nil { Text("The original stays in Apple Health.") }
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

    private func delete(_ id: UUID, alsoDeleteFromHealth: Bool = false) {
        Task {
            do {
                try await appStore.deleteSession(id: id, alsoDeleteFromHealth: alsoDeleteFromHealth)
                dismiss()
            } catch {
                failureTitle = "Error"
                failure = error.localizedDescription
            }
        }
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
        if run.isManualOnly, !run.isDemo, run.exportedWorkoutID == nil {
            Button("Save to Apple Health", systemImage: "heart.text.square") {
                savingToHealth = true
                Task {
                    defer { savingToHealth = false }
                    do {
                        _ = try await appStore.retryManualWorkoutHealthExport(sessionID: run.id)
                    } catch ManualSaveError.healthLinkNotSaved {
                        failureTitle = "Workout Saved"
                        failure = "Apple Health saved the workout, but RunLab couldn’t link it."
                    } catch {
                        failureTitle = "Apple Health"
                        failure = error.localizedDescription
                    }
                }
            }
            .disabled(savingToHealth)
        }
        if run.isIndoorFootWorkout && run.treadmillSession == nil {
            Button("Add Treadmill Details", systemImage: "figure.run.treadmill") {
                manual = true
            }
        } else if (run.isIndoorFootWorkout || run.isManualOnly) && run.treadmillSession?.manualEntry != nil {
            Button(run.isRun ? "Edit Run" : "Edit Workout", systemImage: "pencil.line") {
                manual = true
            }
        }
    }

    private func content(_ run: MatchedRunSession) -> some View {
        let analysis = appStore.analysis(for: run.id)
        let stats = computedHeroStats(run: run, analysis: analysis)
        return ScrollView {
            VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
                heroSummary(run, stats: stats)

                #if PERSONAL
                if run.isIndoorFootWorkout, !run.isDemo, let watch = run.healthKitWorkout {
                    SavedTraceLabel(start: watch.startDate, end: watch.endDate)
                }
                #endif

                if let analysis {
                    if run.isIndoorRun, case let .available(result, _, quality, _, _) = analysis.flatEquivalent {
                        FlatEquivalentDeltaBanner(result: result, units: units, quality: quality)
                    }

                    let intervals = run.isIndoorRun ? (analysis.intervals.value?.intervals ?? []) : []
                    SynchronizedChartsView(
                        trace: analysis.synchronizedTrace,
                        intervals: intervals,
                        units: units,
                        session: run
                    )

                    let rows = secondaryMetricRows(analysis, run: run, heroIDs: Set(stats.map(\.id)))
                    if !rows.isEmpty {
                        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                            heading("Metrics")
                            metricsCard(rows)
                        }
                    }

                    if run.isIndoorRun, let intervalResult = analysis.intervals.value, !intervalResult.intervals.isEmpty {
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
        analysis: WorkoutAnalysisSnapshot?
    ) -> [HeroStat] {
        let primaryDistance = run.displayDistance
        let avgSpeed: Double? = {
            if let speed = analysis?.averageSpeedMetersPerSecond, speed.isFinite, speed > 0.1 {
                return speed
            }
            guard let distance = primaryDistance?.value, run.activeDurationSeconds > 0 else { return nil }
            return distance / run.activeDurationSeconds
        }()
        var items: [HeroStat] = []
        if primaryDistance != nil, run.activeDurationSeconds > 0 {
            items.append(HeroStat(id: "time", label: "Time", value: RunLabFormatting.formatWorkoutTime(run.activeDurationSeconds), tint: .primary))
        }
        if run.activity.usesDistance, let avgSpeed, let formatted = WorkoutTelemetryFormatting.speedOrPace(avgSpeed, activity: run.activity, units: units) {
            let mode = WorkoutTelemetryFormatting.speedDisplayMode(for: run.activity)
            let label = mode == .speed ? "Speed" : "Pace"
            items.append(HeroStat(id: "speed_pace", label: label, value: formatted, tint: RunLabTheme.speed))
        }
        if let hr = analysis?.averageHeartRateBPM, hr.isFinite, hr > 0 {
            items.append(HeroStat(id: "avg_hr", label: "Avg HR", value: "\(number(hr, 0)) bpm", tint: RunLabTheme.heartRate))
        }

        if run.isIndoorFootWorkout, let grade = analysis?.averageInclinePercent, grade.isFinite {
            items.append(HeroStat(id: "grade", label: "Grade", value: RunLabFormatting.formatGrade(percent: grade), tint: RunLabTheme.incline))
        } else if !run.isIndoorRun, let climb = climbMeters(for: run) {
            items.append(HeroStat(id: "climb", label: "Climb", value: "+\(RunLabFormatting.formatElevation(meters: climb, units: units))", tint: RunLabTheme.incline))
        } else if let peak = analysis?.peakHeartRateBPM, peak.isFinite, peak > 0 {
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

    private func heroSummary(_ run: MatchedRunSession, stats: [HeroStat]) -> some View {
        let primaryDistance = run.displayDistance
        let dateStyle = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()
        let thisYear = calendar.isDate(run.startDate, equalTo: .now, toGranularity: .year)
        let dateLabel = Label {
            Text(run.startDate, format: thisYear ? dateStyle : dateStyle.year())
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
                heroStatStrip(stats)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, RunLabSpacing.xs)
    }

    private func sourceLabel(_ run: MatchedRunSession) -> some View {
        Text(run.recordingSourceLabel)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .layoutPriority(1)
    }

    @ViewBuilder
    private func heroStatStrip(_ stats: [HeroStat]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: RunLabSpacing.md) {
                ForEach(stats) { stat in
                    heroStatCell(stat.label, stat.value, tint: stat.tint)
                        .fixedSize()
                    if stat.id != stats.last?.id { Spacer(minLength: 0) }
                }
            }
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 220 : 132), alignment: .leading)],
                spacing: RunLabSpacing.md
            ) {
                ForEach(stats) { stat in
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
                .fontDesign(.rounded)
                .foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private struct VO2SkipInfo: Equatable {
        let title: String
        let message: String
        let needsSettings: Bool
    }

    private struct MetricRow: Identifiable {
        let id: String
        let title: String
        let value: String
        let unit: String?
        let subtitle: String?
        let accent: Color?
        var unavailableInfo: VO2SkipInfo? = nil
    }

    private static func vo2SkipInfo(for reason: String) -> VO2SkipInfo {
        switch reason {
        case "Add age in Settings", "Missing age or maximum heart rate.":
            return VO2SkipInfo(
                title: "Age needed",
                message: "Add your age in Settings to estimate indoor VO₂ max.",
                needsSettings: true
            )
        case "Check HR in Settings":
            return VO2SkipInfo(
                title: "Check Max HR",
                message: "Max HR in Settings looks too low. Update or clear it to use your age.",
                needsSettings: true
            )
        case "Missing treadmill workload.":
            return VO2SkipInfo(
                title: "Needs GymKit treadmill",
                message: "Apple Watch indoor runs alone don’t include belt speed or incline.",
                needsSettings: false
            )
        case "Needs a recorded incline history.":
            return VO2SkipInfo(
                title: "Skipped for this run",
                message: "Too much climb without hill-by-hill incline data.",
                needsSettings: false
            )
        case "Estimate depends too much on assumed incline.":
            return VO2SkipInfo(
                title: "Skipped for this run",
                message: "Incline timing changed this estimate too much to show reliably.",
                needsSettings: false
            )
        case "Missing treadmill incline.":
            return VO2SkipInfo(
                title: "Skipped for this run",
                message: "Incline wasn’t recorded for this run.",
                needsSettings: false
            )
        case "Insufficient speed resolution.":
            return VO2SkipInfo(
                title: "Skipped for this run",
                message: "Speed wasn’t recorded frequently enough for this run.",
                needsSettings: false
            )
        case "Inconsistent speed and distance.":
            return VO2SkipInfo(
                title: "Skipped for this run",
                message: "Saved speed data didn’t match total workout distance.",
                needsSettings: false
            )
        case "Insufficient speed or heart rate coverage.":
            return VO2SkipInfo(
                title: "Skipped for this run",
                message: "Not enough steady speed or heart rate was recorded.",
                needsSettings: false
            )
        case "Needs 4+ min", "Needs 5+ min", "Needs 3 min steady aerobic effort":
            return VO2SkipInfo(
                title: "Skipped for this run",
                message: "Needs at least 4 minutes of steady running.",
                needsSettings: false
            )
        case "HR outside range", "Estimate out of range":
            return VO2SkipInfo(
                title: "Skipped for this run",
                message: "Heart rate was too easy or too close to max for an estimate.",
                needsSettings: false
            )
        default:
            return VO2SkipInfo(
                title: "Skipped for this run",
                message: reason,
                needsSettings: false
            )
        }
    }

    private func secondaryMetricRows(_ analysis: WorkoutAnalysisSnapshot, run: MatchedRunSession, heroIDs: Set<String>) -> [MetricRow] {
        var rows: [MetricRow] = []
        if run.isIndoorRun {
            let vo2 = appStore.effectiveVO2Max(for: run.id)
            if let estimate = vo2.value {
                rows.append(MetricRow(id: "vo2max", title: "VO₂ Max", value: number(estimate.vo2MaxMLKgMin),
                                      unit: nil, subtitle: nil, accent: RunLabTheme.vo2))
            } else if !run.isManualOnly, case .unavailable(let reason, _, _) = vo2 {
                rows.append(MetricRow(id: "vo2max", title: "VO₂ Max", value: "—",
                                      unit: nil, subtitle: nil, accent: .secondary,
                                      unavailableInfo: Self.vo2SkipInfo(for: reason)))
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
            if let cadence = stepSummary?.cadenceSPM, cadence.isFinite, cadence > 0 {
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
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.xs))
            : AnyLayout(HStackLayout(spacing: RunLabSpacing.md))
        let content = layout {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: RunLabSpacing.xs) {
                    Text(row.title)
                        .font(.subheadline.weight(.medium))
                    if let info = row.unavailableInfo {
                        Button {
                            showVO2Reason = true
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.footnote)
                                .foregroundStyle(showVO2Reason ? RunLabTheme.vo2 : .secondary)
                                .frame(minWidth: 32, minHeight: 32)
                                .contentShape(Rectangle())
                        }
                        .padding(.vertical, -8)
                        .padding(.horizontal, -6)
                        .buttonStyle(.plain)
                        .accessibilityLabel("Why \(row.title) was skipped")
                        .popover(isPresented: $showVO2Reason, arrowEdge: .top) {
                            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                                Text(info.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(info.message)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if info.needsSettings, let openSettings {
                                    Button {
                                        showVO2Reason = false
                                        openSettings()
                                    } label: {
                                        Text("Open Settings")
                                            .font(.footnote.weight(.semibold))
                                            .foregroundStyle(RunLabTheme.onTint)
                                            .padding(.horizontal, RunLabSpacing.md)
                                            .frame(minHeight: 34)
                                            .background(RunLabTheme.tint, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.top, RunLabSpacing.xs)
                                }
                            }
                            .padding(RunLabSpacing.md)
                            .frame(maxWidth: 260, alignment: .leading)
                            .presentationBackground(RunLabTheme.surfaceElevated)
                            .presentationCompactAdaptation(.popover)
                        }
                    }
                }
                if let subtitle = row.subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                Text(row.value)
                    .font(.headline.bold())
                    .foregroundStyle(row.accent ?? .primary)
                if let unit = row.unit {
                    Text(unit)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .fontDesign(.rounded)
            .layoutPriority(1)
        }
        .padding(.vertical, RunLabSpacing.md)
        .frame(minHeight: 44)
        if row.unavailableInfo != nil {
            content.accessibilityElement(children: .contain)
        } else {
            content.accessibilityElement(children: .combine)
        }
    }

    private func formatSplitDistance(_ meters: Double, unit: UnitPreference) -> String {
        RunLabFormatting.formatDistance(meters: meters, units: unit, decimals: 2)
    }

    @ViewBuilder
    private func splitsSection(_ result: WorkoutSplitsResult, run: MatchedRunSession) -> some View {
        let mode = WorkoutTelemetryFormatting.speedDisplayMode(for: run.activity)
        let hasPace = result.splits.contains { split in
            guard let speed = split.averageSpeedMetersPerSecond else { return false }
            return WorkoutTelemetryFormatting.speedOrPace(speed, activity: run.activity, units: result.unit) != nil
        }
        let speedLabel = hasPace ? (mode == .speed ? "Speed" : "Pace") : nil
        let gradeLabel = result.splits.contains { $0.averageInclinePercent != nil } ? "Grade" : nil
        let detailLabel = [speedLabel, gradeLabel].compactMap { $0 }.joined(separator: " · ")
        let splitTimes = RunLabFormatting.splitTimes(result.splits.map(\.durationSeconds))
        let fullSpeeds = result.splits.filter { !$0.isPartial }.compactMap(\.averageSpeedMetersPerSecond)
        let allSpeeds = result.splits.compactMap(\.averageSpeedMetersPerSecond)
        let maxSpeed = (fullSpeeds.isEmpty ? allSpeeds : fullSpeeds).max()
        let minSpeed = (fullSpeeds.isEmpty ? allSpeeds : fullSpeeds).min()
        let showBars = allSpeeds.count >= 2 && {
            guard let maxSpeed, let minSpeed else { return false }
            return maxSpeed - minSpeed > 0.05
        }()
        let showAvgHR = result.splits.contains { $0.averageHeartRateBPM != nil }

        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            heading("Splits")
            VStack(spacing: 0) {
                if !typeSize.isAccessibilitySize {
                    HStack(spacing: RunLabSpacing.sm) {
                        Text(result.unit == .imperial ? "Mi" : "Km")
                            .frame(width: 48, alignment: .leading)
                        if !detailLabel.isEmpty {
                            Text(detailLabel)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Spacer(minLength: 0)
                        }
                        Text("Time")
                            .frame(width: 56, alignment: .trailing)
                        if showAvgHR {
                            Text("Avg HR")
                                .frame(width: 46, alignment: .trailing)
                        }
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
                        timeText: splitTimes[index],
                        unit: result.unit,
                        run: run,
                        maxSpeed: showBars ? maxSpeed : nil,
                        showAvgHR: showAvgHR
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
        timeText: String,
        unit: UnitPreference,
        run: MatchedRunSession,
        maxSpeed: Double?,
        showAvgHR: Bool
    ) -> some View {
        let paceText = split.averageSpeedMetersPerSecond.flatMap { WorkoutTelemetryFormatting.speedOrPace($0, activity: run.activity, units: unit) }
        let barFraction: Double? = {
            guard paceText != nil, let maxSpeed, maxSpeed > 0, let speed = split.averageSpeedMetersPerSecond, speed > 0 else {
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
            "active time \(timeText)",
            split.averageHeartRateBPM.map { "average heart rate \(bpm($0)) bpm" },
            split.averageInclinePercent.map { "grade \(RunLabFormatting.formatGrade(percent: $0))" }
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
                    Text([paceText, timeText].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline.weight(.semibold))
                        .fontDesign(.rounded)
                    if split.averageHeartRateBPM != nil || split.averageInclinePercent != nil {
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
                            if let paceText {
                                Text(paceText)
                                    .font(.subheadline.weight(.semibold))
                                    .fontDesign(.rounded)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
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
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text(timeText)
                        .font(.subheadline.weight(.medium))
                        .fontDesign(.rounded)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: 56, alignment: .trailing)

                    if showAvgHR {
                        Text(split.averageHeartRateBPM.map { bpm($0) } ?? "")
                            .font(.subheadline)
                            .fontDesign(.rounded)
                            .foregroundStyle(split.averageHeartRateBPM != nil ? RunLabTheme.heartRate : .secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(width: 46, alignment: .trailing)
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
    private func intervalsSection(_ intervalResult: IntervalAnalysisResult) -> some View {
        let intervals = intervalResult.intervals
        let baseline = WorkoutTelemetryFormatting.speedOrPace(intervalResult.baselineSpeedMetersPerSecond, activity: .running, units: units)
        let recovery = recoveryText(intervalResult.meanHRR30sBPM, intervalResult.meanHRR60sBPM)
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            heading("Intervals")
            if let baseline {
                Text("\(intervals.count) intervals · Baseline \(baseline)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(Array(intervals.enumerated()), id: \.element.id) { index, interval in
                    if index > 0 { Divider() }
                    intervalRow(interval)
                }
                if intervals.count > 1, !recovery.isEmpty {
                    Divider()
                    Text("Mean HRR · \(recovery)")
                        .font(.caption.weight(.medium))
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

    private func recoveryText(_ at30: Double?, _ at60: Double?) -> String {
        [at30.map { "30s \(bpm($0)) bpm" }, at60.map { "60s \(bpm($0)) bpm" }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func intervalRow(_ interval: DetectedInterval) -> some View {
        let pace = WorkoutTelemetryFormatting.speedOrPace(interval.meanSpeedMetersPerSecond, activity: .running, units: units)
        let distance = interval.distanceMeters > 0
            ? RunLabFormatting.formatDistance(meters: interval.distanceMeters, units: units, decimals: 2)
            : nil
        let window = "\(time(interval.startOffsetSeconds))–\(time(interval.endOffsetSeconds))"
        let heartRate = [
            interval.meanHeartRateBPM.map { "Avg \(bpm($0)) bpm" },
            interval.peakHeartRateBPM.map { "Peak \(bpm($0)) bpm" }
        ].compactMap { $0 }.joined(separator: " · ")
        let recovery = recoveryText(interval.heartRateRecovery30sBPM, interval.heartRateRecovery60sBPM)

        return VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text(["#\(interval.id)", time(interval.durationSeconds), pace].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline.bold())
            Text([distance, window, interval.meanInclinePercent.map { RunLabFormatting.formatGrade(percent: $0) }]
                .compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(.secondary)
            if !heartRate.isEmpty {
                Text(heartRate)
                    .foregroundStyle(RunLabTheme.heartRate)
            }
            if !recovery.isEmpty {
                Text("HRR · \(recovery)")
                    .accessibilityLabel("Heart rate recovery, \(recovery)")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .fontDesign(.rounded)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, RunLabSpacing.sm)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func notesSection(_ run: MatchedRunSession) -> some View {
        let notes = run.notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        let calibrationNotes = run.treadmillSession?.manualEntry?.calibrationNotes?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasNotes = !(notes?.isEmpty ?? true)
        let hasCalibration = !(calibrationNotes?.isEmpty ?? true)

        if hasNotes || hasCalibration {
            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                heading("Notes")
                if let notes, !notes.isEmpty {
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
    private func bpm(_ n: Double) -> String { number(n, 0) }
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
