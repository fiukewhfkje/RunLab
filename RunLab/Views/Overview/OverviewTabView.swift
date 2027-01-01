import RunLabCore
import SwiftUI

struct OverviewTabView: View {
    @Bindable var appStore: RunLabAppStore
    let isLaunching: Bool
    let onOpenHealth: () -> Void
    let onOpenManualEntry: () -> Void
    let onOpenWorkouts: () -> Void
    let onOpenLab: (LabSection, LabTrendAnchor?) -> Void
    let onOpenSettings: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if PERSONAL
    @AppStorage("personalMode") private var personalMode = true
    @ObservedObject private var recorder = Recorder.shared
    #endif

    @ScaledMetric(relativeTo: .largeTitle) private var heroDistanceSize: CGFloat = 42
    @ScaledMetric(relativeTo: .title) private var bentoNumberSize: CGFloat = 32
    @ScaledMetric(relativeTo: .largeTitle) private var emptyIconSize: CGFloat = 42
    @ScaledMetric(relativeTo: .largeTitle) private var emptyBadgeSize: CGFloat = 88
    @State private var navPath: [UUID] = []

    private var units: UnitPreference {
        appStore.preferences.units
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
                    #if PERSONAL
                    TraceControl(units: units)
                    #endif
                    if let notice = appStore.statusNotice {
                        SyncStatusBanner(
                            tone: bannerTone(for: notice.tone),
                            message: notice.message,
                            detail: notice.detail,
                            actionTitle: notice.retryHealthSync ? "Retry" : nil,
                            action: { Task { await appStore.syncHealthKit() } },
                            onDismiss: { appStore.dismissStatusNotice() }
                        )
                    }

                    if isLaunching || (appStore.activeSessions.isEmpty && appStore.isSyncingHealth) {
                        OverviewSkeleton()
                    } else if appStore.activeSessions.isEmpty {
                        emptyContent
                    } else {
                        populatedContent
                    }
                }
                .padding(.horizontal, RunLabSpacing.lg)
                .padding(.top, RunLabSpacing.sm)
                .padding(.bottom, RunLabSpacing.xxl)
            }
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
            .refreshable {
                await appStore.syncHealthKit(forceFullRefresh: false)
            }
            .navigationTitle("RunLab")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .navigationDestination(for: UUID.self) { id in
                WorkoutDetailView(appStore: appStore, sessionID: id)
            }
            .toolbar {
                toolbarContent
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button(action: onOpenManualEntry) {
                Image(systemName: "plus")
            }
            .accessibilityLabel("Log workout")
            .accessibilityHint("Opens manual workout entry.")

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("Settings")
            .accessibilityHint("Opens app settings.")
        }
    }

    // MARK: - Empty State

    private var emptyContent: some View {
        VStack(spacing: RunLabSpacing.lg) {
            if appStore.showHealthAccessHint {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    Label("Missing workouts?", systemImage: "heart.text.square")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Text("In Health, go to your profile → Apps → RunLab and check that Workouts is on under Read.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: RunLabSpacing.lg) { hintActions.fixedSize() }
                        VStack(alignment: .leading, spacing: 0) { hintActions }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(RunLabSpacing.lg)
                .runLabSurface()
            }

            VStack(spacing: RunLabSpacing.md) {
                Image(systemName: "figure.run")
                    .font(.system(size: emptyIconSize, weight: .medium))
                    .foregroundStyle(RunLabTheme.tint)
                    .frame(width: emptyBadgeSize, height: emptyBadgeSize)
                    .background(RunLabTheme.tint.opacity(0.12), in: Circle())
                    .accessibilityHidden(true)
                Text("No workouts yet")
                    .font(.title2.bold())
                    .fontDesign(.rounded)
                    .accessibilityAddTraits(.isHeader)
                Text("Record one on Apple Watch or log it here.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 265)
                Button(action: onOpenManualEntry) {
                    Label("Log Workout", systemImage: "plus")
                }
                .buttonStyle(RunLabPrimaryButtonStyle())
                .padding(.top, RunLabSpacing.sm)
            }
            .multilineTextAlignment(.center)
            .padding(.top, appStore.showHealthAccessHint ? 40 : 104)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var hintActions: some View {
        Button("Open Health", action: onOpenHealth)
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityHint("Opens Apple Health to review permissions.")
        Button("Don’t show again") {
            Task { await appStore.dismissHealthAccessHint() }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    // MARK: - Populated Dashboard

    @ViewBuilder
    private var populatedContent: some View {
        if let latest = appStore.latestSession {
            latestWorkoutSection(for: latest)
        }

        if hasTrendsContent {
            trendsSection
        }

        if appStore.activeSessions.count > 1 {
            recentWorkoutsSection
        }
    }

    // MARK: - Latest Workout

    private func latestWorkoutSection(for session: MatchedRunSession) -> some View {
        let analysis = appStore.analysisBySessionID[session.id]

        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            sectionHeading("Latest Workout")

            NavigationLink(value: session.id) {
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                        Image(systemName: session.activitySymbol)
                            .foregroundStyle(RunLabTheme.tint)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                                Text(session.displayTitle)
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                #if PERSONAL
                                if let traceCoverage = traceCoverage(for: session) {
                                    SavedTraceIcon(coverage: traceCoverage, font: .subheadline.weight(.semibold))
                                }
                                #endif
                            }

                            Text(session.startDate.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: RunLabSpacing.xs)

                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 2)
                            .accessibilityHidden(true)
                    }

                    if let distance = session.displayDistance, distance.value.isFinite, distance.value > 0 {
                        Text(WorkoutTelemetryFormatting.formatDistance(meters: distance.value, activity: session.activity, units: units))
                            .font(.system(size: heroDistanceSize, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            .minimumScaleFactor(0.75)
                    } else {
                        Text(RunLabFormatting.formatWorkoutTime(session.activeDurationSeconds))
                            .font(.system(size: heroDistanceSize, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            .minimumScaleFactor(0.75)
                    }

                    latestCompactMetrics(session: session, analysis: analysis)

                    if let flat = availableFlatEquivalent(from: analysis) {
                        Divider()
                        flatEquivalentFooter(result: flat.result, flatPace: flat.paceText)
                    }
                }
                .padding(RunLabSpacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .runLabSurface()
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(latestWorkoutAccessibilityLabel(session: session, analysis: analysis))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens workout details.")
        }
    }

    private func availableFlatEquivalent(
        from analysis: WorkoutAnalysisSnapshot?
    ) -> (result: FlatEquivalentResult, quality: QualityFlag, paceText: String)? {
        guard case .available(let result, _, let quality, _, _)? = analysis?.flatEquivalent,
              result.equivalentFlatSpeedMetersPerSecond.isFinite,
              result.equivalentFlatSpeedMetersPerSecond > 0.1 else {
            return nil
        }
        let flatPace = RunLabFormatting.formatPace(
            metersPerSecond: result.equivalentFlatSpeedMetersPerSecond,
            units: units
        )
        guard flatPace != "—" else { return nil }
        return (result, quality, flatPace)
    }

    private func positiveElevationText(for result: FlatEquivalentResult) -> String? {
        guard result.equivalentElevationGainMeters.isFinite,
              RunLabFormatting.elevationValue(meters: result.equivalentElevationGainMeters, units: units).rounded() > 0 else {
            return nil
        }
        return RunLabFormatting.formatElevation(
            meters: result.equivalentElevationGainMeters,
            units: units
        )
    }

    private func flatEquivalentFooter(result: FlatEquivalentResult, flatPace: String) -> some View {
        let paceDeltaSeconds = flatPaceDeltaSeconds(for: result)
        let deltaText = paceDeltaSeconds.flatMap { formatPaceDelta($0) }
        let deltaColor: Color = {
            guard let delta = paceDeltaSeconds else { return .secondary }
            if delta <= -0.5 { return RunLabTheme.positiveDelta }
            if delta >= 0.5 { return RunLabTheme.warning }
            return .secondary
        }()
        let elevation = positiveElevationText(for: result)

        return adaptiveRow {
            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("Flat Pace")
                        .foregroundStyle(.secondary)
                    Text(flatPace)
                        .foregroundStyle(.primary)
                }
                .font(.subheadline.weight(.medium))
                .fontDesign(.rounded)
                .monospacedDigit()
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.85)

                if let deltaText {
                    Text(deltaText)
                        .font(.caption.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(deltaColor)
                        .padding(.horizontal, RunLabSpacing.sm)
                        .padding(.vertical, 2)
                        .background(deltaColor.opacity(0.14), in: Capsule())
                        .fixedSize()
                }
            }

            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: RunLabSpacing.xs)
            }

            if let elevation {
                Text("+\(elevation)")
                    .font(.caption.weight(.medium))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func latestCompactMetrics(session: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?) -> some View {
        let metrics = workoutMetrics(for: session, analysis: analysis)
        if !metrics.isEmpty {
            Divider()
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.md))
                : AnyLayout(HStackLayout(alignment: .top, spacing: RunLabSpacing.md))
            layout {
                ForEach(metrics.indices, id: \.self) { index in
                    if index > 0 && !dynamicTypeSize.isAccessibilitySize {
                        Divider().frame(height: 36)
                    }
                    let item = metrics[index]
                    metric(item.label, item.value, color: item.color)
                }
            }
        }
    }

    // MARK: - Trends Bento Row

    private var resolvedVO2Max: ResolvedVO2Max? {
        for session in appStore.indoorRuns {
            if let single = appStore.effectiveVO2Max(for: session.id).value,
               single.vo2MaxMLKgMin.isFinite,
               single.vo2MaxMLKgMin > 0 {
                return ResolvedVO2Max(
                    estimate: single,
                    date: session.startDate
                )
            }
        }
        return nil
    }

    private var latestOutdoorVO2Sample: OutdoorVO2MaxSample? {
        appStore.activeOutdoorVO2Samples.first {
            $0.vo2MaxMLKgMin.isFinite && $0.vo2MaxMLKgMin > 0
        }
    }

    private var hasVolumeTrend: Bool {
        let stats = appStore.runningStats
        return stats.totalRuns > 0
            && stats.totalDistanceMeters.isFinite
            && stats.totalDistanceMeters > 0
    }

    private var hasTrendsContent: Bool {
        resolvedVO2Max != nil || latestOutdoorVO2Sample != nil || hasVolumeTrend
    }

    private var trendsSection: some View {
        let indoor = resolvedVO2Max
        let outdoor = latestOutdoorVO2Sample
        let hasVO2 = indoor != nil || outdoor != nil
        let hasVolume = hasVolumeTrend

        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            sectionHeading("Running Trends")

            if hasVO2 && hasVolume {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(spacing: RunLabSpacing.md) {
                        if let reading = latestVO2Reading(indoor: indoor, outdoor: outdoor) {
                            vo2MaxBentoCard(reading: reading, fillsHeight: false, showsUnit: true)
                        }
                        volumeBentoCard(fillsHeight: false)
                    }
                } else {
                    Grid(horizontalSpacing: RunLabSpacing.md, verticalSpacing: RunLabSpacing.md) {
                        GridRow {
                            if let reading = latestVO2Reading(indoor: indoor, outdoor: outdoor) {
                                vo2MaxBentoCard(reading: reading, fillsHeight: true, showsUnit: false)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            }
                            volumeBentoCard(fillsHeight: true)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                }
            } else if let reading = latestVO2Reading(indoor: indoor, outdoor: outdoor) {
                vo2MaxBentoCard(reading: reading, fillsHeight: false, showsUnit: true)
            } else if hasVolume {
                volumeBentoCard(fillsHeight: false)
            }
        }
    }

    private func latestVO2Reading(
        indoor: ResolvedVO2Max?,
        outdoor: OutdoorVO2MaxSample?
    ) -> (value: Double, date: Date?, isIndoor: Bool)? {
        switch (indoor, outdoor) {
        case let (inReading?, outReading?):
            if let inDate = inReading.date {
                if inDate >= outReading.date {
                    return (inReading.estimate.vo2MaxMLKgMin, inDate, true)
                } else {
                    return (outReading.vo2MaxMLKgMin, outReading.date, false)
                }
            }
            return (inReading.estimate.vo2MaxMLKgMin, nil, true)
        case let (inReading?, nil):
            return (inReading.estimate.vo2MaxMLKgMin, inReading.date, true)
        case let (nil, outReading?):
            return (outReading.vo2MaxMLKgMin, outReading.date, false)
        case (nil, nil):
            return nil
        }
    }

    private func vo2MaxBentoCard(
        reading: (value: Double, date: Date?, isIndoor: Bool),
        fillsHeight: Bool,
        showsUnit: Bool
    ) -> some View {
        let valueText = String(format: "%.1f", reading.value)
        let accent = reading.isIndoor ? RunLabTheme.vo2 : RunLabTheme.provenanceWatch
        let dateText = reading.date?.formatted(.dateTime.month(.abbreviated).day())
        let sourceName = reading.isIndoor ? "RunLab" : "Apple Health"
        let subtitle = [sourceName, dateText].compactMap { $0 }.joined(separator: " · ")
        let accessibilityParts = [
            "Latest VO2 Max \(valueText) milliliters per kilogram per minute",
            sourceName,
            dateText
        ].compactMap { $0 }

        return bentoCardButton(
            icon: "waveform.path.ecg",
            iconColor: accent,
            title: "Latest VO₂ Max",
            fillsHeight: fillsHeight,
            action: { onOpenLab(.trends, .vo2Max) },
            accessibilityLabel: accessibilityParts.joined(separator: ", "),
            accessibilityHint: "Opens Trends in Progress."
        ) {
            HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                Text(valueText)
                    .font(.system(size: bentoNumberSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(0.75)

                if showsUnit {
                    Text("mL/kg/min")
                        .font(.caption.weight(.medium))
                        .fontDesign(.rounded)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }

            Text(subtitle)
                .font(.caption.weight(.medium))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.85)
        }
    }

    private func volumeBentoCard(fillsHeight: Bool) -> some View {
        let stats = appStore.runningStats
        let title = "Total Distance"
        let value = RunLabFormatting.formatDistance(meters: stats.totalDistanceMeters, units: units)
        let primarySubtitle = stats.totalRuns == 1 ? "1 run" : "\(stats.totalRuns) runs"
        let accessibilitySummary = "\(title), \(value), \(primarySubtitle)"

        return bentoCardButton(
            icon: "chart.bar.fill",
            iconColor: RunLabTheme.speed,
            title: title,
            fillsHeight: fillsHeight,
            action: { onOpenLab(.trends, .runningDistance) },
            accessibilityLabel: accessibilitySummary,
            accessibilityHint: "Opens Trends in Progress."
        ) {
            Text(value)
                .font(.system(size: bentoNumberSize, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.75)

            Text(primarySubtitle)
                .font(.caption.weight(.medium))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.85)
        }
    }

    private func bentoCardButton<Content: View>(
        icon: String,
        iconColor: Color,
        title: String,
        fillsHeight: Bool = true,
        action: @escaping () -> Void,
        accessibilityLabel: String,
        accessibilityHint: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(iconColor)
                        .accessibilityHidden(true)

                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Spacer(minLength: RunLabSpacing.xs)

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    content()
                }

                if fillsHeight {
                    Spacer(minLength: 0)
                }
            }
            .padding(RunLabSpacing.lg)
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
            .runLabSurface()
            .contentShape(RoundedRectangle(cornerRadius: RunLabRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(accessibilityHint)
    }

    // MARK: - Recent Workouts

    private var recentWorkoutsSection: some View {
        let recentWorkouts = Array(appStore.activeSessions.dropFirst().prefix(3))

        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            sectionHeaderLink(
                "Recent Workouts",
                actionLabel: "See All",
                hint: "Opens all workouts.",
                action: onOpenWorkouts
            )

            VStack(spacing: 0) {
                ForEach(Array(recentWorkouts.enumerated()), id: \.element.id) { index, session in
                    recentWorkoutRow(session)

                    if index < recentWorkouts.count - 1 {
                        Divider()
                            .padding(.leading, RunLabSpacing.lg)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
        }
    }

    private func recentWorkoutRow(_ session: MatchedRunSession) -> some View {
        let analysis = appStore.analysisBySessionID[session.id]
        let distance = session.displayDistance.flatMap {
            $0.value.isFinite && $0.value > 0
                ? WorkoutTelemetryFormatting.formatDistance(meters: $0.value, activity: session.activity, units: units)
                : nil
        }
        let duration = RunLabFormatting.formatWorkoutTime(session.activeDurationSeconds)
        let summary = workoutMetrics(for: session, analysis: analysis, includeTime: false)
            .map(\.value)
            .joined(separator: " · ")

        return NavigationLink(value: session.id) {
            HStack(spacing: RunLabSpacing.sm) {
                Image(systemName: session.activitySymbol)
                    .foregroundStyle(RunLabTheme.tint)
                    .accessibilityHidden(true)
                adaptiveRow {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                            Text(session.displayTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            #if PERSONAL
                            if let traceCoverage = traceCoverage(for: session) {
                                SavedTraceIcon(coverage: traceCoverage)
                            }
                            #endif
                        }
                        Text(session.startDate.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(
                        alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing,
                        spacing: 2
                    ) {
                        Text(distance ?? duration)
                            .font(.headline.weight(.bold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                        if !summary.isEmpty {
                            Text(summary)
                                .font(.caption)
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .layoutPriority(1)
                }

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, RunLabSpacing.lg)
            .padding(.vertical, RunLabSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(workoutAccessibilityLabel(session: session, analysis: analysis))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens workout details.")
    }

    // MARK: - Helpers

    private var adaptiveRow: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm))
    }

    private func flatPaceDeltaSeconds(for result: FlatEquivalentResult) -> TimeInterval? {
        guard result.actualDistanceMeters.isFinite, result.actualDistanceMeters > 0,
              result.equivalentFlatSpeedMetersPerSecond.isFinite, result.equivalentFlatSpeedMetersPerSecond > 0.1,
              result.timeDeltaSeconds.isFinite else {
            return nil
        }
        let unitMeters = units == .imperial ? RunLabFormatting.metersPerMile : 1000.0
        let delta = result.timeDeltaSeconds / (result.actualDistanceMeters / unitMeters)
        return delta.isFinite ? delta : nil
    }

    private func formatPaceDelta(_ seconds: TimeInterval) -> String? {
        guard seconds.isFinite else { return nil }
        return abs(seconds) < 0.5
            ? "0:00\(units.paceUnitShort)"
            : "\(RunLabFormatting.formatSignedDurationDelta(seconds: seconds))\(units.paceUnitShort)"
    }

    private struct WorkoutMetric {
        let label: String
        let value: String
        let color: Color
    }

    private func workoutMetrics(
        for session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?,
        includeTime: Bool = true
    ) -> [WorkoutMetric] {
        var metrics: [WorkoutMetric] = []
        if let distance = session.displayDistance, distance.value.isFinite, distance.value > 0 {
            let duration = session.activeDurationSeconds
            if includeTime {
                let time = RunLabFormatting.formatDuration(seconds: duration)
                metrics.append(WorkoutMetric(label: "Time", value: time, color: .primary))
            }
            let measuredSpeed = analysis?.averageSpeedMetersPerSecond
            let speed = measuredSpeed.flatMap { $0.isFinite && $0 > 0.1 ? $0 : nil }
                ?? (duration > 0 ? distance.value / duration : 0)
            let value = WorkoutTelemetryFormatting.formatSpeedOrPace(
                metersPerSecond: speed, activity: session.activity, units: units
            )
            if value != "—" {
                let mode = WorkoutTelemetryFormatting.speedDisplayMode(for: session.activity)
                metrics.append(WorkoutMetric(label: mode == .speed ? "Speed" : "Pace", value: value, color: RunLabTheme.speed))
            }
        } else if let energy = session.healthKitWorkout?.activeKilocalories, energy.isFinite, energy > 0 {
            metrics.append(WorkoutMetric(label: "Active", value: String(format: "%.0f kcal", energy), color: .primary))
        }
        if let hr = analysis?.averageHeartRateBPM, hr.isFinite, hr > 0 {
            metrics.append(WorkoutMetric(label: "Avg HR", value: String(format: "%.0f bpm", hr), color: RunLabTheme.heartRate))
        }
        return metrics
    }

    private func metric(_ name: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.weight(.bold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(value == "—" ? Color.secondary : color)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .runLabSectionHeading()
    }

    private func sectionHeaderLink(
        _ title: String,
        actionLabel: String,
        hint: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: RunLabSpacing.sm) {
            sectionHeading(title)

            Spacer(minLength: RunLabSpacing.xs)

            Button(action: action) {
                HStack(spacing: RunLabSpacing.xs) {
                    Text(actionLabel)
                        .font(.subheadline.weight(.medium))
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(RunLabTheme.tint)
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, -10)
            .accessibilityHint(hint)
        }
    }

    private func bannerTone(for tone: AppNoticeTone) -> SyncBannerTone {
        switch tone {
        case .info: .info
        case .syncing: .syncing
        case .warning: .warning
        case .error: .error
        case .success: .success
        }
    }

    private func latestWorkoutAccessibilityLabel(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?
    ) -> String {
        var parts = ["Latest workout", workoutAccessibilityLabel(session: session, analysis: analysis)]
        if let flat = availableFlatEquivalent(from: analysis) {
            let delta = flatPaceDeltaSeconds(for: flat.result).flatMap { formatPaceDelta($0) }
            let elevation = positiveElevationText(for: flat.result)
            var flatParts = ["Flat pace \(flat.paceText)"]
            if let delta {
                flatParts.append("delta \(delta)")
            }
            if let elevation {
                flatParts.append("climb plus \(elevation)")
            }
            parts.append(flatParts.joined(separator: ", "))
            if flat.quality.showsWarningPill {
                parts.append("Quality: \(flat.quality.displayLabel)")
            }
        }
        return parts.joined(separator: ". ")
    }

    private func workoutAccessibilityLabel(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?
    ) -> String {
        var parts: [String] = [
            session.displayTitle,
            session.startDate.formatted(date: .abbreviated, time: .shortened)
        ]
        #if PERSONAL
        if let traceCoverage = traceCoverage(for: session) {
            parts.append(traceCoverage.accessibilityText)
        }
        #endif
        if let distance = session.displayDistance, distance.value.isFinite, distance.value > 0 {
            parts.append(
                "\(WorkoutTelemetryFormatting.formatDistance(meters: distance.value, activity: session.activity, units: units)), source \(distance.provenance.displayName)"
            )
        }
        parts.append("Duration \(RunLabFormatting.formatWorkoutTime(session.activeDurationSeconds))")
        for item in workoutMetrics(for: session, analysis: analysis, includeTime: false) {
            let label = item.label == "Avg HR" ? "Average heart rate" : item.label
            parts.append("\(label) \(item.value)")
        }
        return parts.joined(separator: ". ")
    }

    #if PERSONAL
    private func traceCoverage(for session: MatchedRunSession) -> TraceCoverage? {
        TraceCoverage.best(for: session, enabled: personalMode, traces: recorder.saved)
    }
    #endif
}

private struct ResolvedVO2Max {
    let estimate: VO2MaxEstimate
    let date: Date?
}

private struct OverviewSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var dimmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
            section("Latest Workout") {
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    row
                    bar(150, 40).frame(height: 50)
                    Divider()
                    columns {
                        ForEach(0..<3, id: \.self) { index in
                            if index > 0 && !dynamicTypeSize.isAccessibilitySize {
                                Divider().frame(height: 36)
                            }
                            lines(45, 72).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Divider()
                    HStack {
                        bar(132, 15)
                        bar(68, 18)
                        Spacer()
                        bar(32, 12)
                    }
                    .frame(height: 20)
                }
                .padding(RunLabSpacing.lg)
                .runLabSurface()
            }
            section("Running Trends") {
                columns {
                    ForEach(0..<2, id: \.self) { index in
                        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                            bar(110, 14)
                            bar(index == 0 ? 74 : 128, 30)
                            bar(48, 12)
                        }
                        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
                        .padding(RunLabSpacing.lg)
                        .runLabSurface()
                    }
                }
            }
            section("Recent Workouts") {
                VStack(spacing: RunLabSpacing.md) {
                    ForEach(0..<3, id: \.self) { index in
                        if index > 0 { Divider() }
                        HStack {
                            row
                            lines(56, 96)
                        }
                    }
                }
                .padding(RunLabSpacing.lg)
                .runLabSurface()
            }
        }
        .task(id: reduceMotion) {
            guard !reduceMotion else {
                dimmed = false
                return
            }
            withAnimation(.easeInOut(duration: 0.95).repeatCount(4, autoreverses: true)) {
                dimmed = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading workouts…")
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            Text(title).runLabSectionHeading()
            content()
                .foregroundStyle(.primary.opacity(0.15))
                .opacity(dimmed && !reduceMotion ? 0.68 : 1)
        }
    }

    private var row: some View {
        HStack(spacing: RunLabSpacing.sm) {
            Circle().frame(width: 24, height: 24)
            lines(108, 136)
            Spacer(minLength: 0)
        }
        .frame(height: 40)
    }

    private func lines(_ top: CGFloat, _ bottom: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            bar(top, 14)
            bar(bottom, 12)
        }
    }

    private func bar(_ width: CGFloat, _ height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: min(height / 2, 8))
            .frame(maxWidth: width)
            .frame(height: height)
    }

    private func columns(@ViewBuilder content: () -> some View) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.md))
            : AnyLayout(HStackLayout(alignment: .top, spacing: RunLabSpacing.md))
        return layout { content() }
    }
}
