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
    @State private var segmentInspectorRange: ClosedRange<Double>?
    @State private var segmentInspectorTitle: String?
    @State private var splitUnitOverride: UnitPreference?
    @State private var confirmDelete = false
    @State private var selectedExplanation: MetricExplanation?

    private var units: UnitPreference { appStore.preferences.units }
    private var activeSplitUnit: UnitPreference { splitUnitOverride ?? units }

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
                                        openSegmentInspector(range: nil, title: nil)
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
                            units: units,
                            initialRange: segmentInspectorRange
                        )
                        .id(segmentInspectorRange.map { "\($0.lowerBound)-\($0.upperBound)" } ?? "full")
                        .padding(RunLabSpacing.lg)
                    }
                    .background(RunLabTheme.canvasBackground.ignoresSafeArea())
                    .navigationTitle(segmentInspectorTitle ?? "Inspect Segment")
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
        .sheet(item: $selectedExplanation) { explanation in
            MetricExplanationSheet(explanation: explanation)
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
                    if run.isIndoorRun, case let .available(result, provenance, quality, _, note) = analysis.flatEquivalent {
                        FlatEquivalentDeltaBanner(
                            result: result,
                            units: units,
                            quality: quality,
                            provenance: provenance,
                            note: note
                        )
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
                        intervalsSection(intervalResult, canInspect: true)
                    }
                }

                if let splitsResult = SplitCalculator.compute(session: run, units: activeSplitUnit),
                   !splitsResult.splits.isEmpty {
                    splitsSection(splitsResult, run: run, canInspect: analysis != nil)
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
        let explanation: MetricExplanation
    }

    private func computedHeroStats(
        run: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?,
        avgSpeed: Double?,
        includeTime: Bool
    ) -> [HeroStat] {
        var items: [HeroStat] = []
        if includeTime {
            let formattedTime = RunLabFormatting.formatWorkoutTime(run.activeDurationSeconds)
            items.append(
                HeroStat(
                    id: "time",
                    label: "Time",
                    value: formattedTime,
                    tint: .primary,
                    explanation: timeExplanation(run: run, formattedValue: formattedTime)
                )
            )
        }
        if run.activity.usesDistance, let avgSpeed {
            let mode = WorkoutTelemetryFormatting.speedDisplayMode(for: run.activity)
            let label = mode == .speed ? "Speed" : "Pace"
            let formatted = WorkoutTelemetryFormatting.formatSpeedOrPace(
                metersPerSecond: avgSpeed,
                activity: run.activity,
                units: units
            )
            items.append(
                HeroStat(
                    id: "speed_pace",
                    label: label,
                    value: formatted,
                    tint: RunLabTheme.speed,
                    explanation: speedPaceExplanation(
                        run: run,
                        analysis: analysis,
                        label: label,
                        formattedValue: formatted
                    )
                )
            )
        }
        if let hr = analysis?.averageHeartRateBPM {
            let formatted = "\(number(hr, 0)) bpm"
            items.append(
                HeroStat(
                    id: "avg_hr",
                    label: "Avg HR",
                    value: formatted,
                    tint: RunLabTheme.heartRate,
                    explanation: averageHRExplanation(
                        run: run,
                        analysis: analysis,
                        formattedValue: formatted
                    )
                )
            )
        }

        if run.isIndoorRun {
            if let grade = analysis?.averageInclinePercent {
                let formatted = RunLabFormatting.formatGrade(percent: grade)
                items.append(
                    HeroStat(
                        id: "grade",
                        label: "Grade",
                        value: formatted,
                        tint: RunLabTheme.incline,
                        explanation: gradeExplanation(
                            run: run,
                            analysis: analysis,
                            formattedValue: formatted
                        )
                    )
                )
            } else if let peak = analysis?.peakHeartRateBPM {
                let formatted = "\(number(peak, 0)) bpm"
                items.append(
                    HeroStat(
                        id: "peak_hr",
                        label: "Peak HR",
                        value: formatted,
                        tint: RunLabTheme.heartRate,
                        explanation: peakHRExplanation(
                            run: run,
                            analysis: analysis,
                            valueText: number(peak, 0),
                            unit: "bpm"
                        )
                    )
                )
            }
        } else if run.activity == .swimming {
            if let peak = analysis?.peakHeartRateBPM {
                let formatted = "\(number(peak, 0)) bpm"
                items.append(
                    HeroStat(
                        id: "peak_hr",
                        label: "Peak HR",
                        value: formatted,
                        tint: RunLabTheme.heartRate,
                        explanation: peakHRExplanation(
                            run: run,
                            analysis: analysis,
                            valueText: number(peak, 0),
                            unit: "bpm"
                        )
                    )
                )
            }
        } else if run.isIndoorFootWorkout, let grade = analysis?.averageInclinePercent {
            let formatted = RunLabFormatting.formatGrade(percent: grade)
            items.append(
                HeroStat(
                    id: "grade",
                    label: "Grade",
                    value: formatted,
                    tint: RunLabTheme.incline,
                    explanation: gradeExplanation(
                        run: run,
                        analysis: analysis,
                        formattedValue: formatted
                    )
                )
            )
        } else if let climb = climbMeters(for: run) {
            let formatted = "+\(RunLabFormatting.formatElevation(meters: climb, units: units))"
            items.append(
                HeroStat(
                    id: "climb",
                    label: "Climb",
                    value: formatted,
                    tint: RunLabTheme.incline,
                    explanation: climbExplanation(run: run, formattedValue: formatted, unit: nil)
                )
            )
        } else if let peak = analysis?.peakHeartRateBPM {
            let formatted = "\(number(peak, 0)) bpm"
            items.append(
                HeroStat(
                    id: "peak_hr",
                    label: "Peak HR",
                    value: formatted,
                    tint: RunLabTheme.heartRate,
                    explanation: peakHRExplanation(
                        run: run,
                        analysis: analysis,
                        valueText: number(peak, 0),
                        unit: "bpm"
                    )
                )
            )
        }

        if items.count < 3, let active = run.healthKitWorkout?.activeKilocalories, active.isFinite, active > 0 {
            items.append(
                HeroStat(
                    id: "active_energy",
                    label: "Active",
                    value: "\(number(active, 0)) kcal",
                    tint: .primary,
                    explanation: activeCaloriesExplanation(
                        run: run,
                        active: active,
                        valueText: number(active, 0),
                        unit: "kcal"
                    )
                )
            )
        }
        if items.count < 3, let recovery = run.healthKitWorkout?.cardioRecoveryBPM, recovery.isFinite, recovery > 0 {
            items.append(
                HeroStat(
                    id: "cardio_recovery",
                    label: "Recovery",
                    value: "\(number(recovery, 0)) bpm",
                    tint: .primary,
                    explanation: cardioRecoveryExplanation(
                        run: run,
                        valueText: number(recovery, 0),
                        unit: "bpm"
                    )
                )
            )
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
                let formattedDistance = WorkoutTelemetryFormatting.formatDistance(
                    meters: primary.value,
                    activity: run.activity,
                    units: units
                )
                Button {
                    selectedExplanation = heroDistanceExplanation(
                        run: run,
                        primary: primary,
                        formattedValue: formattedDistance
                    )
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                        Text(formattedDistance)
                            .font(.largeTitle.bold())
                            .fontDesign(.rounded)
                            .foregroundStyle(.primary)
                        Image(systemName: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(formattedDistance)
                .accessibilityHint("Shows how this distance is recorded and its limitations.")
            } else {
                let formattedTime = RunLabFormatting.formatWorkoutTime(run.activeDurationSeconds)
                Button {
                    selectedExplanation = timeExplanation(run: run, formattedValue: formattedTime)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                        Text(formattedTime)
                            .font(.largeTitle.bold())
                            .fontDesign(.rounded)
                            .foregroundStyle(.primary)
                        Image(systemName: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(formattedTime)
                .accessibilityHint("Shows how active time is calculated.")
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
                    heroStatCell(stat)
                }
            }
        } else {
            HStack(spacing: RunLabSpacing.md) {
                ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                    if index > 0 {
                        Divider()
                    }
                    heroStatCell(stat)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func heroStatCell(_ stat: HeroStat) -> some View {
        Button {
            selectedExplanation = stat.explanation
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 2) {
                    Text(stat.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Image(systemName: "info.circle")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                Text(stat.value)
                    .font(.headline.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(stat.tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows how \(stat.label) is recorded and its limitations.")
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
        var explanation: MetricExplanation? = nil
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
            case .available(let v, let provenance, let quality, let methodVersion, let note):
                let valueText = number(v.vo2MaxMLKgMin)
                rows.append(
                    MetricRow(
                        id: "vo2max",
                        title: "VO₂ Max",
                        value: valueText,
                        unit: nil,
                        subtitle: nil,
                        accent: RunLabTheme.vo2,
                        explanation: vo2Explanation(
                            estimate: v,
                            provenance: provenance,
                            quality: quality,
                            methodVersion: methodVersion,
                            note: note,
                            valueText: valueText
                        )
                    )
                )
            case .unavailable(let reason, let guidance, _):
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
                        action: opensSettings ? onOpenSettings : nil,
                        explanation: opensSettings ? nil : vo2UnavailableExplanation(reason: reason, guidance: guidance)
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
            let valueText = number(peak, 0)
            rows.append(
                MetricRow(
                    id: "peak_hr",
                    title: "Peak HR",
                    value: valueText,
                    unit: "bpm",
                    subtitle: nil,
                    accent: RunLabTheme.heartRate,
                    explanation: peakHRExplanation(
                        run: run,
                        analysis: analysis,
                        valueText: valueText,
                        unit: "bpm"
                    )
                )
            )
        }

        if !heroIDs.contains("climb"),
           let climb = climbMeters(for: run),
           !(run.isIndoorRun && analysis.flatEquivalent.isAvailable) {
            let valueText = "+\(number(RunLabFormatting.elevationValue(meters: climb, units: units), 0))"
            rows.append(
                MetricRow(
                    id: "climb",
                    title: "Climb",
                    value: valueText,
                    unit: units.elevationUnitShort,
                    subtitle: nil,
                    accent: RunLabTheme.incline,
                    explanation: climbExplanation(
                        run: run,
                        formattedValue: valueText,
                        unit: units.elevationUnitShort
                    )
                )
            )
        }

        if run.activity.isFootActivity {
            let stepSummary = WorkoutTelemetryFormatting.stepCountSummary(for: run, analysis: analysis)
            if let cadence = stepSummary?.cadenceSPM {
                let valueText = number(cadence, 0)
                rows.append(
                    MetricRow(
                        id: "cadence",
                        title: "Cadence",
                        value: valueText,
                        unit: "spm",
                        subtitle: nil,
                        accent: nil,
                        explanation: cadenceExplanation(
                            run: run,
                            analysis: analysis,
                            valueText: valueText,
                            totalSteps: stepSummary?.totalSteps
                        )
                    )
                )
            }
            if let totalSteps = stepSummary?.totalSteps, totalSteps.isFinite, totalSteps >= 1 {
                let valueText = number(totalSteps, 0)
                rows.append(
                    MetricRow(
                        id: "steps",
                        title: "Steps",
                        value: valueText,
                        unit: nil,
                        subtitle: nil,
                        accent: nil,
                        explanation: stepsExplanation(
                            run: run,
                            analysis: analysis,
                            valueText: valueText
                        )
                    )
                )
            }

            var stepLengthMeters = analysis.biomechanics.value?.averageStepLengthMeters
            var stepLengthFromWatch = false
            if stepLengthMeters == nil, run.isRun, let watch = run.healthKitWorkout {
                let valid = watch.watchStrideLengthSamples.map(\.value).filter { $0.isFinite && $0 > 0.3 && $0 < 3.0 }
                if !valid.isEmpty {
                    stepLengthMeters = valid.reduce(0, +) / Double(valid.count)
                    stepLengthFromWatch = true
                }
            }
            if let length = stepLengthMeters, length.isFinite, length > 0 {
                let valueText = number(length * (units == .imperial ? RunLabFormatting.feetPerMeter : 1), 2)
                rows.append(
                    MetricRow(
                        id: "step_length",
                        title: "Step Length",
                        value: valueText,
                        unit: units.stepLengthUnitShort,
                        subtitle: nil,
                        accent: nil,
                        explanation: stepLengthExplanation(
                            run: run,
                            analysis: analysis,
                            valueText: valueText,
                            unit: units.stepLengthUnitShort,
                            fromWatchSamples: stepLengthFromWatch
                        )
                    )
                )
            }
        }

        if let watch = run.healthKitWorkout {
            if !heroIDs.contains("active_energy"), let active = watch.activeKilocalories, active.isFinite, active > 0 {
                let valueText = number(active, 0)
                let totalSubtitle: String? = {
                    guard let total = watch.totalKilocalories, total.isFinite, total > active + 1 else { return nil }
                    return "\(number(total, 0)) kcal total"
                }()
                rows.append(
                    MetricRow(
                        id: "active_energy",
                        title: "Active Calories",
                        value: valueText,
                        unit: "kcal",
                        subtitle: totalSubtitle,
                        accent: nil,
                        explanation: activeCaloriesExplanation(
                            run: run,
                            active: active,
                            valueText: valueText,
                            unit: "kcal"
                        )
                    )
                )
            } else if !heroIDs.contains("active_energy"), let total = watch.totalKilocalories, total.isFinite, total > 0 {
                let valueText = number(total, 0)
                rows.append(
                    MetricRow(
                        id: "total_energy",
                        title: "Total Calories",
                        value: valueText,
                        unit: "kcal",
                        subtitle: nil,
                        accent: nil,
                        explanation: totalCaloriesExplanation(run: run, valueText: valueText)
                    )
                )
            }

            if !heroIDs.contains("cardio_recovery"), let recovery = watch.cardioRecoveryBPM, recovery.isFinite, recovery > 0 {
                let valueText = number(recovery, 0)
                rows.append(
                    MetricRow(
                        id: "cardio_recovery",
                        title: "Cardio Recovery",
                        value: valueText,
                        unit: "bpm",
                        subtitle: "Peak to 1 min after finish",
                        accent: nil,
                        explanation: cardioRecoveryExplanation(
                            run: run,
                            valueText: valueText,
                            unit: "bpm"
                        )
                    )
                )
            }

            if run.isRun {
                let gct = watch.watchGroundContactTimeSamples.map(\.value).filter { $0.isFinite && $0 >= 100 && $0 <= 500 }
                if !gct.isEmpty {
                    let avgGCT = gct.reduce(0, +) / Double(gct.count)
                    let valueText = number(avgGCT, 0)
                    rows.append(
                        MetricRow(
                            id: "ground_contact",
                            title: "Ground Contact",
                            value: valueText,
                            unit: "ms",
                            subtitle: nil,
                            accent: nil,
                            explanation: groundContactExplanation(
                                run: run,
                                valueText: valueText,
                                sampleCount: gct.count
                            )
                        )
                    )
                }
            }
        }

        let pauses = WorkoutTelemetryFormatting.mergedPauseIntervals(for: run)
        let pausedSeconds = pauses.reduce(0.0) { $0 + $1.duration }
        if pausedSeconds >= 5 {
            if let watch = run.healthKitWorkout {
                let elapsedText = RunLabFormatting.formatWorkoutTime(watch.window.duration)
                rows.append(
                    MetricRow(
                        id: "elapsed_time",
                        title: "Elapsed Time",
                        value: elapsedText,
                        unit: nil,
                        subtitle: nil,
                        accent: nil,
                        explanation: elapsedTimeExplanation(
                            run: run,
                            elapsedText: elapsedText,
                            pausedSeconds: pausedSeconds,
                            pauseCount: pauses.count
                        )
                    )
                )
            }
            let pausedText = RunLabFormatting.formatWorkoutTime(pausedSeconds)
            rows.append(
                MetricRow(
                    id: "paused_time",
                    title: "Paused",
                    value: pausedText,
                    unit: nil,
                    subtitle: pauses.count > 1 ? "\(pauses.count) pauses" : nil,
                    accent: nil,
                    explanation: pausedTimeExplanation(
                        run: run,
                        pausedText: pausedText,
                        pauseCount: pauses.count
                    )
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
        let showsInfoIcon = row.action == nil && row.explanation != nil
        let titleLabel = HStack(spacing: RunLabSpacing.xs) {
            Text(row.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
            if showsInfoIcon {
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        let content = Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    titleLabel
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
                        titleLabel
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
        } else if let explanation = row.explanation {
            Button {
                selectedExplanation = explanation
            } label: {
                content
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows how \(row.title) is recorded and its limitations.")
        } else {
            content
                .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Metric Explanations

    private func demoLimitationIfNeeded(_ run: MatchedRunSession) -> [String] {
        run.isDemo ? ["Generated from synthetic demo data, not a real workout."] : []
    }

    private func activeTimeSourceName(_ run: MatchedRunSession) -> String {
        if let intervals = run.matchMetadata?.matchedMovingIntervals, !intervals.isEmpty {
            return "Matched moving intervals overlapping Apple Watch and treadmill recordings."
        }
        if run.healthKitWorkout != nil {
            return "Apple Watch active workout duration (excludes recorded pauses)."
        }
        if run.treadmillSession != nil {
            return "Treadmill uninterrupted duration (excludes recorded interruptions)."
        }
        return "Recorded workout duration."
    }

    private func heroDistanceExplanation(
        run: MatchedRunSession,
        primary: (value: Double, provenance: MeasurementProvenance),
        formattedValue: String
    ) -> MetricExplanation {
        var details: [MetricExplanation.Detail] = []
        let treadmillDistance = run.treadmillSession?.manualEntry?.totalDistanceMeters
            ?? run.treadmillSession?.totalDistanceMeters
        let watchDistance = run.healthKitWorkout?.watchTotalDistanceMeters
        if let treadmillDistance, treadmillDistance > 0 {
            details.append(.init(
                run.treadmillSession?.manualEntry != nil ? "Manual Console" : "Treadmill",
                WorkoutTelemetryFormatting.formatDistance(meters: treadmillDistance, activity: run.activity, units: units)
            ))
        }
        if let watchDistance, watchDistance > 0 {
            details.append(.init(
                "Apple Watch",
                WorkoutTelemetryFormatting.formatDistance(meters: watchDistance, activity: run.activity, units: units)
            ))
        }
        if let treadmillDistance, treadmillDistance > 0, let watchDistance, watchDistance > 0 {
            let diff = abs(treadmillDistance - watchDistance)
            let sign = treadmillDistance >= watchDistance ? "+" : "−"
            details.append(.init(
                "Difference",
                "\(sign)\(WorkoutTelemetryFormatting.formatDistance(meters: diff, activity: run.activity, units: units))"
            ))
        }

        let source: String = switch primary.provenance {
        case .manualInput:
            "Manual console total entered in RunLab."
        case .treadmillMeasured:
            "Treadmill recorded distance (preferred over Watch when matched)."
        case .watchMeasured:
            run.isIndoorFootWorkout
                ? "Apple Watch indoor distance estimate."
                : "Apple Watch / Apple Health workout distance."
        case .derived:
            "Derived from recorded workout telemetry."
        case .experimentalEstimate:
            "Experimental distance estimate."
        }

        var limitations: [String] = []
        switch primary.provenance {
        case .watchMeasured where run.isIndoorFootWorkout:
            limitations.append("The Watch estimates indoor distance from your wrist motion and calibration. Holding the rails can change the result.")
        case .treadmillMeasured:
            limitations.append("The console calculates distance. Belt calibration can affect the result.")
        case .manualInput:
            limitations.append("Uses the total distance you entered manually.")
        default:
            limitations.append("GPS or device distance accuracy can vary with environment and sensor signal.")
        }
        if treadmillDistance != nil && watchDistance != nil {
            limitations.append("A gap between Watch and treadmill distances alone does not show which device is closer to the true distance.")
        }
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "hero_distance",
            title: "Distance",
            value: formattedValue,
            summary: "Total distance shown for this workout.",
            details: details,
            source: source,
            limitations: limitations
        )
    }

    private func timeExplanation(run: MatchedRunSession, formattedValue: String) -> MetricExplanation {
        let pauses = WorkoutTelemetryFormatting.mergedPauseIntervals(for: run)
        let pausedSeconds = pauses.reduce(0.0) { $0 + $1.duration }
        var details: [MetricExplanation.Detail] = []
        if let watch = run.healthKitWorkout, pausedSeconds >= 1 {
            details.append(.init("Elapsed Time", RunLabFormatting.formatWorkoutTime(watch.window.duration)))
            details.append(.init("Paused", RunLabFormatting.formatWorkoutTime(pausedSeconds)))
        }
        var limitations = [
            "Excludes recorded pauses or interruptions, but brief unpaused stops remain included."
        ]
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "time",
            title: "Active Time",
            value: formattedValue,
            summary: "Time spent moving during the workout.",
            details: details,
            source: activeTimeSourceName(run),
            limitations: limitations
        )
    }

    private func speedPaceExplanation(
        run: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?,
        label: String,
        formattedValue: String
    ) -> MetricExplanation {
        var details: [MetricExplanation.Detail] = []
        if let distance = run.displayDistance {
            details.append(.init(
                "Distance",
                WorkoutTelemetryFormatting.formatDistance(meters: distance.value, activity: run.activity, units: units)
            ))
        }
        details.append(.init("Active Time", RunLabFormatting.formatWorkoutTime(run.activeDurationSeconds)))
        let distanceSource: String = switch run.displayDistance?.provenance {
        case .manualInput: "manual console distance"
        case .treadmillMeasured: "treadmill distance"
        case .watchMeasured: "Apple Watch distance"
        default: "recorded distance"
        }
        let source = "Derived from \(distanceSource) divided by active duration."
        var limitations = [
            "Averages the entire active workout, including warm-up, cooldown, and speed changes."
        ]
        if run.displayDistance?.provenance == .watchMeasured && run.isIndoorFootWorkout {
            limitations.append("Based on the indoor distance your Watch estimated.")
        }
        if run.isIndoorRun {
            limitations.append("For a hill adjustment, check Flat Pace when available.")
        }
        if analysis?.averageSpeedMetersPerSecond == nil {
            limitations.append("Computed directly from total distance and active time because continuous speed telemetry was unavailable.")
        }
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "speed_pace",
            title: label == "Speed" ? "Average Speed" : "Average Pace",
            value: formattedValue,
            summary: "Overall \(label.lowercased()) across active workout time.",
            details: details,
            source: source,
            limitations: limitations
        )
    }

    private func averageHRExplanation(
        run: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?,
        formattedValue: String
    ) -> MetricExplanation {
        var details: [MetricExplanation.Detail] = []
        if let peak = analysis?.peakHeartRateBPM, peak.isFinite, peak > 0 {
            details.append(.init("Peak HR", "\(number(peak, 0)) bpm"))
        }
        if let coverage = analysis?.heartRateCoverageRatio, coverage > 0, coverage.isFinite {
            details.append(.init("Coverage", "\(Int((min(1, coverage) * 100).rounded()))%"))
        }
        let usesSummary = !run.isRun && run.healthKitWorkout?.workoutAverageHeartRateBPM != nil
        let source = usesSummary
            ? "Apple Watch / Apple Health workout summary."
            : "Arithmetic mean of recorded Apple Watch heart rate samples during active time."
        var limitations = [
            "Optical wrist heart rate can lag during rapid effort changes or be affected by motion and fit."
        ]
        if let coverage = analysis?.heartRateCoverageRatio, coverage > 0, coverage < 0.9 {
            limitations.append("Heart rate coverage was \(Int((coverage * 100).rounded()))%, so missing intervals are not represented.")
        }
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "avg_hr",
            title: "Average Heart Rate",
            value: formattedValue,
            summary: "Typical heart rate across the active workout.",
            details: details,
            source: source,
            limitations: limitations
        )
    }

    private func peakHRExplanation(
        run: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?,
        valueText: String,
        unit: String
    ) -> MetricExplanation {
        var details: [MetricExplanation.Detail] = []
        if let avg = analysis?.averageHeartRateBPM, avg.isFinite, avg > 0 {
            details.append(.init("Average HR", "\(number(avg, 0)) bpm"))
        }
        if let coverage = analysis?.heartRateCoverageRatio, coverage > 0, coverage.isFinite {
            details.append(.init("Coverage", "\(Int((min(1, coverage) * 100).rounded()))%"))
        }
        let usesSummary = !run.isRun && run.healthKitWorkout?.workoutPeakHeartRateBPM != nil
        let source = usesSummary
            ? "Apple Watch / Apple Health workout summary."
            : "Highest heart rate sample recorded during active time."
        var limitations = [
            "A single brief spike—including optical sensor noise or cadence lock—can set this value.",
            "Peak workout heart rate is not necessarily your true maximum heart rate."
        ]
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "peak_hr",
            title: "Peak Heart Rate",
            value: valueText,
            unit: unit,
            summary: "Highest heart rate recorded during this workout.",
            details: details,
            source: source,
            limitations: limitations
        )
    }

    private func gradeExplanation(
        run: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?,
        formattedValue: String
    ) -> MetricExplanation {
        var details: [MetricExplanation.Detail] = []
        if let peak = analysis?.flatEquivalent.value?.peakInclinePercent, peak.isFinite {
            details.append(.init("Peak Grade", RunLabFormatting.formatGrade(percent: peak)))
        }
        let source: String
        var limitations: [String] = []
        if run.treadmillSession?.manualEntry?.averageInclinePercent != nil {
            source = "Manual console average incline entered in RunLab."
            limitations.append("A single average grade does not capture hills or interval grade changes.")
        } else if run.treadmillSession?.samples.contains(where: { $0.inclinePercent != nil }) == true {
            source = "Time-weighted average of moving treadmill incline telemetry."
            limitations.append("The average hides individual hills. Treadmill calibration can affect it.")
        } else if run.healthKitWorkout?.elevationAscendedMeters != nil {
            source = "RunLab uses climb and distance from Apple Health to estimate horizontal distance. Grade is 100 × climb ÷ horizontal distance."
            limitations.append("Derived from total climb over distance, so it cannot separate flat segments from climbs.")
        } else {
            source = "Derived from recorded incline data."
            limitations.append("A single average grade hides changes during the workout.")
        }
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "grade",
            title: "Average Grade",
            value: formattedValue,
            summary: "Average incline percentage recorded during moving time.",
            details: details,
            source: source,
            limitations: limitations
        )
    }

    private func climbExplanation(
        run: MatchedRunSession,
        formattedValue: String,
        unit: String?
    ) -> MetricExplanation {
        var limitations = [
            "Downhill sections do not reduce this total."
        ]
        if run.isIndoorFootWorkout {
            limitations.append("Health reports a climb total here. It does not tell us which device measured the incline.")
        } else {
            limitations.append("Barometric pressure shifts and weather can affect Watch elevation totals.")
        }
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "climb",
            title: "Climb",
            value: formattedValue,
            unit: unit,
            summary: "Total vertical elevation gained during the workout.",
            details: [],
            source: "Apple Watch / Apple Health elevation ascended.",
            limitations: limitations
        )
    }

    private func vo2Explanation(
        estimate: VO2MaxEstimate,
        provenance: MeasurementProvenance,
        quality: QualityFlag,
        methodVersion: String,
        note: String?,
        valueText: String
    ) -> MetricExplanation {
        var details: [MetricExplanation.Detail] = [
            .init("Range", "\(number(estimate.lowerBoundMLKgMin))–\(number(estimate.upperBoundMLKgMin)) mL/kg/min"),
            .init("Std. Error", "±\(number(estimate.standardErrorMLKgMin)) mL/kg/min"),
            .init("Assumed HRmax", "\(number(estimate.assumedMaxHeartRateBPM, 0)) bpm"),
            .init("HRmax Source", estimate.maxHeartRateSource),
            .init("Stages Used", "\(estimate.stageCount) across \(estimate.pooledSessionCount) \(estimate.pooledSessionCount == 1 ? "run" : "runs")"),
            .init("HR Span", "\(number(estimate.heartRateSpanBPM, 0)) bpm"),
            .init("Fit (R²)", number(estimate.rSquared, 2))
        ]
        if quality != .good {
            details.append(.init("Quality", quality.displayLabel))
        }
        var sourceParts = [provenance.displayName]
        if methodVersion.contains("leger_mercier_nes") {
            sourceParts.append("Flat-only Léger–Mercier (1984) energy cost with Nes HRmax extrapolation")
        } else {
            sourceParts.append("ACSM running energy cost with submaximal heart-rate extrapolation")
        }
        if let note, !note.isEmpty {
            sourceParts.append(note.trimmingCharacters(in: CharacterSet(charactersIn: ". ")))
        }
        let source = sourceParts.joined(separator: ". ") + "."
        var limitations = [
            "This is an estimate. A lab test measures the oxygen you use directly.",
            "Strongly depends on the assumed HRmax, steady-state heart rate, and treadmill speed/incline accuracy."
        ]
        if estimate.isTeenExploratory {
            limitations.append("Treat this as exploratory under 18. These formulas were designed for adults.")
        }
        if quality == .syntheticDemo {
            limitations.append("Generated from synthetic demo data, not a real workout.")
        }

        return MetricExplanation(
            id: "vo2max",
            title: "VO₂ Max",
            value: valueText,
            unit: "mL/kg/min",
            summary: "Submaximal estimate of your peak oxygen uptake capacity based on pace, grade, and heart rate.",
            details: details,
            source: source,
            limitations: limitations
        )
    }

    private func vo2UnavailableExplanation(reason: String, guidance: String?) -> MetricExplanation {
        var details: [MetricExplanation.Detail] = [.init("Reason", reason)]
        if let guidance, !guidance.isEmpty {
            details.append(.init("What Helps", guidance))
        }
        return MetricExplanation(
            id: "vo2max_unavailable",
            title: "VO₂ Max",
            value: "Withheld",
            summary: "RunLab withholds VO₂ Max when the run does not meet minimum estimation requirements.",
            details: details,
            source: "RunLab submaximal VO₂ Max estimator.",
            limitations: [
                "RunLab needs steady sections, enough change in heart rate and an estimate of maximum heart rate."
            ]
        )
    }

    private func cadenceExplanation(
        run: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot,
        valueText: String,
        totalSteps: Double?
    ) -> MetricExplanation {
        var details: [MetricExplanation.Detail] = []
        if let totalSteps, totalSteps >= 1 {
            details.append(.init("Total Steps", number(totalSteps, 0)))
        }
        details.append(.init("Active Time", RunLabFormatting.formatWorkoutTime(run.activeDurationSeconds)))
        if let bio = analysis.biomechanics.value {
            details.append(.init("Step Source", bio.stepSourceName))
        }
        let source = if let bio = analysis.biomechanics.value {
            "Derived from single-source step counts (\(bio.stepSourceName)) divided by active duration."
        } else {
            "Derived from single-source Apple Health step counts divided by active duration."
        }
        var limitations = [
            "Counts both feet per minute averaged across active time, including warm-up and cooldown."
        ]
        if case .available(_, _, .partial, _, let note) = analysis.biomechanics, let note {
            limitations.append(note)
        }
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "cadence",
            title: "Cadence",
            value: valueText,
            unit: "spm",
            summary: "Average steps per minute across active workout time.",
            details: details,
            source: source,
            limitations: limitations
        )
    }

    private func stepsExplanation(
        run: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot,
        valueText: String
    ) -> MetricExplanation {
        var details: [MetricExplanation.Detail] = []
        if let bio = analysis.biomechanics.value {
            details.append(.init("Step Source", bio.stepSourceName))
        }
        let source = if let bio = analysis.biomechanics.value {
            "Single-source Apple Health step samples (\(bio.stepSourceName)). Prefers Watch over phone to avoid double counting."
        } else {
            "Single-source Apple Health step samples. Prefers Watch over phone to avoid double counting."
        }
        var limitations = [
            "Holding the rails can reduce the number of steps your Watch detects."
        ]
        if case .available(_, _, .partial, _, let note) = analysis.biomechanics, let note {
            limitations.append(note)
        }
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "steps",
            title: "Steps",
            value: valueText,
            summary: "Total steps recorded from one sensor source during this workout.",
            details: details,
            source: source,
            limitations: limitations
        )
    }

    private func stepLengthExplanation(
        run: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot,
        valueText: String,
        unit: String,
        fromWatchSamples: Bool
    ) -> MetricExplanation {
        var details: [MetricExplanation.Detail] = []
        if !fromWatchSamples, let bio = analysis.biomechanics.value {
            details.append(.init("Total Steps", number(bio.totalSteps, 0)))
            details.append(.init("Step Source", bio.stepSourceName))
        }
        let source = if fromWatchSamples {
            "Mean of Apple Watch stride length samples recorded during the run (filtered to 0.3–3.0 m)."
        } else {
            "Derived from matched treadmill distance divided by total single-source steps."
        }
        var limitations = [
            "The average hides changes in step length with speed or grade."
        ]
        if fromWatchSamples {
            limitations.append("Your Apple Watch estimates this from wrist motion.")
        } else {
            limitations.append("Sensitive to treadmill distance calibration and any missed steps (for example, holding rails).")
        }
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "step_length",
            title: "Step Length",
            value: valueText,
            unit: unit,
            summary: "Average distance covered per step.",
            details: details,
            source: source,
            limitations: limitations
        )
    }

    private func activeCaloriesExplanation(
        run: MatchedRunSession,
        active: Double,
        valueText: String,
        unit: String
    ) -> MetricExplanation {
        var details: [MetricExplanation.Detail] = []
        if let total = run.healthKitWorkout?.totalKilocalories, total.isFinite, total > active + 1 {
            details.append(.init("Total Calories", "\(number(total, 0)) kcal"))
        }
        var limitations = [
            "Heart rate, motion, activity type and Health profile settings can affect the estimate.",
            "Useful for rough comparisons, not exact nutrition or energy balance tracking."
        ]
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "active_energy",
            title: "Active Calories",
            value: valueText,
            unit: unit,
            summary: "Estimated energy burned above resting level during the workout.",
            details: details,
            source: "Apple Watch / Apple Health.",
            limitations: limitations
        )
    }

    private func totalCaloriesExplanation(run: MatchedRunSession, valueText: String) -> MetricExplanation {
        var limitations = [
            "Model-based estimate from Apple Watch, not directly measured."
        ]
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "total_energy",
            title: "Total Calories",
            value: valueText,
            unit: "kcal",
            summary: "Estimated active energy plus resting energy burned during the workout.",
            details: [],
            source: "Apple Watch / Apple Health.",
            limitations: limitations
        )
    }

    private func cardioRecoveryExplanation(
        run: MatchedRunSession,
        valueText: String,
        unit: String
    ) -> MetricExplanation {
        var limitations = [
            "Affected by cool-down movement, hydration, heat, fatigue, and how soon after a hard effort the workout ended."
        ]
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "cardio_recovery",
            title: "Cardio Recovery",
            value: valueText,
            unit: unit,
            summary: "Apple Health’s estimate of how far your heart rate fell in one minute.",
            details: [],
            source: "Apple Watch / Apple Health.",
            limitations: limitations
        )
    }

    private func groundContactExplanation(
        run: MatchedRunSession,
        valueText: String,
        sampleCount: Int
    ) -> MetricExplanation {
        var limitations = [
            "Wrist-based average that can vary with pace, grade, footwear, and Watch fit.",
            "Does not show changes across faster or slower segments."
        ]
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "ground_contact",
            title: "Ground Contact",
            value: valueText,
            unit: "ms",
            summary: "Average time your foot stays on the ground during each step.",
            details: [.init("Samples Used", "\(sampleCount)")],
            source: "Mean of Apple Watch ground contact time samples (filtered to 100–500 ms).",
            limitations: limitations
        )
    }

    private func elapsedTimeExplanation(
        run: MatchedRunSession,
        elapsedText: String,
        pausedSeconds: Double,
        pauseCount: Int
    ) -> MetricExplanation {
        var details: [MetricExplanation.Detail] = [
            .init("Active Time", RunLabFormatting.formatWorkoutTime(run.activeDurationSeconds)),
            .init("Paused", RunLabFormatting.formatWorkoutTime(pausedSeconds))
        ]
        if pauseCount > 1 {
            details.append(.init("Pauses", "\(pauseCount)"))
        }
        var limitations = [
            "Counts full wall-clock duration from workout start to finish, including all pauses."
        ]
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "elapsed_time",
            title: "Elapsed Time",
            value: elapsedText,
            summary: "Total clock time from start to end of the workout.",
            details: details,
            source: "Apple Watch / Apple Health workout start-to-end window.",
            limitations: limitations
        )
    }

    private func pausedTimeExplanation(
        run: MatchedRunSession,
        pausedText: String,
        pauseCount: Int
    ) -> MetricExplanation {
        var details: [MetricExplanation.Detail] = []
        if pauseCount > 0 {
            details.append(.init("Pause Count", "\(pauseCount)"))
        }
        var limitations = [
            "Only displayed when combined paused time is 5 seconds or longer.",
            "Brief stops without pausing Watch or treadmill recording are not counted here."
        ]
        limitations.append(contentsOf: demoLimitationIfNeeded(run))

        return MetricExplanation(
            id: "paused_time",
            title: "Paused Time",
            value: pausedText,
            summary: "Total time paused or interrupted during the workout window.",
            details: details,
            source: "Merged Apple Watch pause intervals and treadmill interruption windows.",
            limitations: limitations
        )
    }

    private func openSegmentInspector(range: ClosedRange<Double>?, title: String?) {
        segmentInspectorRange = range
        segmentInspectorTitle = title
        showSegmentInspector = true
    }

    private func splitSheetTitle(_ split: WorkoutSplit, unit: UnitPreference) -> String {
        let unitWord = unit == .imperial ? "Mile" : "Kilometer"
        return split.isPartial ? "Partial \(unitWord) \(split.index)" : "\(unitWord) \(split.index)"
    }

    private func formatSplitDistance(_ meters: Double, unit: UnitPreference) -> String {
        RunLabFormatting.formatDistance(meters: meters, units: unit, decimals: 2)
    }

    @ViewBuilder
    private func splitsSection(_ result: WorkoutSplitsResult, run: MatchedRunSession, canInspect: Bool) -> some View {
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
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    heading("Splits")
                    splitUnitPicker
                }
            } else {
                HStack(alignment: .center, spacing: RunLabSpacing.md) {
                    heading("Splits")
                    Spacer(minLength: RunLabSpacing.sm)
                    splitUnitPicker
                }
            }

            splitsMetadataLine(result, run: run)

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
                        if canInspect {
                            Color.clear
                                .frame(width: 10, height: 1)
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
                        unit: result.unit,
                        run: run,
                        maxSpeed: showBars ? maxSpeed : nil,
                        canInspect: canInspect && split.endOffsetSeconds > split.startOffsetSeconds
                    )
                }
            }
            .padding(.horizontal, RunLabSpacing.lg)
            .padding(.vertical, RunLabSpacing.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
        }
    }

    private var splitUnitPicker: some View {
        Picker(
            "Split Unit",
            selection: Binding(
                get: { activeSplitUnit },
                set: { splitUnitOverride = $0 }
            )
        ) {
            Text("mi").tag(UnitPreference.imperial)
            Text("km").tag(UnitPreference.metric)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: typeSize.isAccessibilitySize ? 140 : 96)
        .accessibilityLabel("Split unit")
    }

    @ViewBuilder
    private func splitsMetadataLine(_ result: WorkoutSplitsResult, run: MatchedRunSession) -> some View {
        let sourceText = result.provenance == .watchMeasured ? "Watch samples" : "Treadmill samples"
        let sourceSymbol = result.provenance == .watchMeasured ? "applewatch" : run.activitySymbol
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: sourceSymbol)
                    .imageScale(.small)
                Text("\(sourceText) · \(formatSplitDistance(result.recordedDistanceMeters, unit: result.unit))")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if let note = result.note {
                Label(note, systemImage: (result.hasAnyGaps || result.isIncompleteCoverage) ? "exclamationmark.triangle" : "info.circle")
                    .font(.caption)
                    .foregroundStyle((result.hasAnyGaps || result.isIncompleteCoverage) ? RunLabTheme.warning : .secondary)
            }
        }
    }

    @ViewBuilder
    private func splitRow(
        _ split: WorkoutSplit,
        unit: UnitPreference,
        run: MatchedRunSession,
        maxSpeed: Double?,
        canInspect: Bool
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
                        if canInspect {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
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

                    if canInspect {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 10, alignment: .trailing)
                    }
                }
            }
        }
        .padding(.vertical, RunLabSpacing.sm)
        .frame(minHeight: 44)
        .contentShape(Rectangle())

        if canInspect {
            Button {
                openSegmentInspector(range: split.range, title: splitSheetTitle(split, unit: unit))
            } label: {
                rowContent
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityParts.joined(separator: ", "))
            .accessibilityHint("Opens segment inspector for this split")
        } else {
            rowContent
                .accessibilityElement(children: .combine)
                .accessibilityLabel(accessibilityParts.joined(separator: ", "))
        }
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
    private func intervalsSection(_ intervalResult: IntervalAnalysisResult, canInspect: Bool) -> some View {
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
                        if canInspect {
                            Color.clear
                                .frame(width: 8, height: 1)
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
                        showHRR: showHRR,
                        canInspect: canInspect && interval.endOffsetSeconds > interval.startOffsetSeconds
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
    private func intervalRow(_ interval: DetectedInterval, showHRR: Bool, canInspect: Bool) -> some View {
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
                        if canInspect {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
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

                    if canInspect {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 8, alignment: .trailing)
                    }
                }
            }
        }
        .padding(.vertical, RunLabSpacing.sm)
        .frame(minHeight: 44)
        .contentShape(Rectangle())

        if canInspect {
            Button {
                openSegmentInspector(
                    range: interval.startOffsetSeconds...interval.endOffsetSeconds,
                    title: "Interval \(interval.id)"
                )
            } label: {
                rowContent
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityParts.joined(separator: ", "))
            .accessibilityHint("Opens segment inspector for this interval")
        } else {
            rowContent
                .accessibilityElement(children: .combine)
                .accessibilityLabel(accessibilityParts.joined(separator: ", "))
        }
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
