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

    @ScaledMetric(relativeTo: .largeTitle) private var heroDistanceSize: CGFloat = 42
    @ScaledMetric(relativeTo: .title) private var bentoNumberSize: CGFloat = 32
    @State private var navPath: [UUID] = []
    @State private var inspectedRacePrediction: InspectedRacePrediction?
    @State private var pendingAnchorRunID: UUID?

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
                WorkoutDetailView(appStore: appStore, sessionID: id, onOpenSettings: onOpenSettings)
            }
            .toolbar {
                toolbarContent
            }
            .sheet(
                item: $inspectedRacePrediction,
                onDismiss: {
                    if let id = pendingAnchorRunID {
                        pendingAnchorRunID = nil
                        if navPath.last != id {
                            navPath.append(id)
                        }
                    }
                }
            ) { inspected in
                RacePredictionDetailSheet(
                    predictionSet: inspected.predictionSet,
                    units: units,
                    quality: inspected.quality,
                    onOpenAnchorSession: { anchorID in
                        pendingAnchorRunID = anchorID
                        inspectedRacePrediction = nil
                    }
                )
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
                    .font(.system(size: 42, weight: .medium))
                    .foregroundStyle(RunLabTheme.tint)
                    .frame(width: 88, height: 88)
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
        Button("Don’t show again") {
            Task { await appStore.dismissHealthAccessHint() }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(minHeight: 44)
    }

    // MARK: - Populated Dashboard

    @ViewBuilder
    private var populatedContent: some View {
        if let latest = appStore.latestSession {
            latestWorkoutSection(for: latest)
        }

        if appStore.activeSessions.contains(where: \.isRun) || !appStore.activeOutdoorVO2Samples.isEmpty {
            trendsSection
        }

        racePredictionsSection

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
                            Text(session.displayTitle)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)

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

                    if let distance = session.displayDistance {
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

                    if case .available(let result, _, _, _, _)? = analysis?.flatEquivalent {
                        Divider()
                        flatEquivalentFooter(result: result)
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

    private func flatEquivalentFooter(result: FlatEquivalentResult) -> some View {
        let flatPace = RunLabFormatting.formatPace(
            metersPerSecond: result.equivalentFlatSpeedMetersPerSecond,
            units: units
        )
        let paceDeltaSeconds = flatPaceDeltaSeconds(for: result)
        let deltaText = paceDeltaSeconds.map { formatPaceDelta($0) }
        let deltaColor: Color = {
            guard let delta = paceDeltaSeconds else { return .secondary }
            if delta <= -0.5 { return RunLabTheme.positiveDelta }
            if delta >= 0.5 { return RunLabTheme.warning }
            return .secondary
        }()
        let elevation = RunLabFormatting.formatElevation(
            meters: result.equivalentElevationGainMeters,
            units: units
        )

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

            Text("+\(elevation)")
                .font(.caption.weight(.medium))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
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
            if let single = appStore.effectiveVO2Max(for: session.id).value {
                return ResolvedVO2Max(
                    estimate: single,
                    date: session.startDate
                )
            }
        }
        return nil
    }

    private var trendsSection: some View {
        let indoor = resolvedVO2Max
        let outdoor = appStore.activeOutdoorVO2Samples.first
        let showsVO2MaxCard = indoor != nil || outdoor != nil || (!appStore.indoorRuns.isEmpty && appStore.activeProfile.resolvedMaxHeartRate() == nil)

        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            sectionHeading("Running Trends")

            if showsVO2MaxCard {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(spacing: RunLabSpacing.md) {
                        vo2MaxBentoCard(indoor: indoor, outdoor: outdoor)
                        volumeBentoCard
                    }
                } else {
                    Grid(horizontalSpacing: RunLabSpacing.md, verticalSpacing: RunLabSpacing.md) {
                        GridRow {
                            vo2MaxBentoCard(indoor: indoor, outdoor: outdoor)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            volumeBentoCard
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                }
            } else {
                volumeBentoCard
            }
        }
    }

    @ViewBuilder
    private func vo2MaxBentoCard(indoor: ResolvedVO2Max?, outdoor: OutdoorVO2MaxSample?) -> some View {
        let latestReading: (value: Double, date: Date?, isIndoor: Bool)? = {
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
        }()

        if let latestReading {
            let valueText = String(format: "%.1f", latestReading.value)
            let accent = latestReading.isIndoor ? RunLabTheme.vo2 : RunLabTheme.provenanceWatch
            let dateText = latestReading.date?.formatted(.dateTime.month(.abbreviated).day())
            let sourceName = latestReading.isIndoor ? "RunLab" : "Apple Health"
            let accessibilityParts = [
                "Latest VO2 Max \(valueText) milliliters per kilogram per minute",
                sourceName,
                dateText
            ].compactMap { $0 }

            bentoCardButton(
                icon: "waveform.path.ecg",
                iconColor: accent,
                title: "Latest VO₂ Max",
                action: { onOpenLab(.trends, .vo2Max) },
                accessibilityLabel: accessibilityParts.joined(separator: ", "),
                accessibilityHint: "Opens Trends in Progress."
            ) {
                Text(valueText)
                    .font(.system(size: bentoNumberSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(0.75)

                if let dateText {
                    Text("\(sourceName) · \(dateText)")
                        .font(.caption.weight(.medium))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .minimumScaleFactor(0.85)
                }
            }
        } else {
            bentoCardButton(
                icon: "waveform.path.ecg",
                iconColor: RunLabTheme.vo2,
                title: "Latest VO₂ Max",
                action: onOpenSettings,
                accessibilityLabel: "Latest VO2 Max. Set age in Settings.",
                accessibilityHint: "Opens Settings to set age."
            ) {
                Text("Set Age")
                    .font(.title2.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(RunLabTheme.tint)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(0.8)

                Text("Needs age")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var volumeBentoCard: some View {
        let stats = appStore.runningStats
        let title = "Total Distance"
        let value = RunLabFormatting.formatDistance(meters: stats.totalDistanceMeters, units: units)
        let primarySubtitle = stats.totalRuns == 1 ? "1 run" : "\(stats.totalRuns) runs"
        let accessibilitySummary = "\(title), \(value), \(primarySubtitle)"

        return bentoCardButton(
            icon: "chart.bar.fill",
            iconColor: RunLabTheme.speed,
            title: title,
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

                Spacer(minLength: 0)
            }
            .padding(RunLabSpacing.lg)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .runLabSurface()
            .contentShape(RoundedRectangle(cornerRadius: RunLabRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(accessibilityHint)
    }

    // MARK: - Race Times

    @ViewBuilder
    private var racePredictionsSection: some View {
        if case .available(let predictionSet, _, let quality, _, _) = appStore.racePredictions {
            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                sectionHeaderLink(
                    "Race Estimates",
                    actionLabel: "Details",
                    hint: "Shows time ranges and anchor run."
                ) {
                    inspectedRacePrediction = InspectedRacePrediction(predictionSet: predictionSet, quality: quality)
                }

                Button {
                    inspectedRacePrediction = InspectedRacePrediction(predictionSet: predictionSet, quality: quality)
                } label: {
                    racePredictionsGrid(predictionSet.predictions)
                        .padding(RunLabSpacing.lg)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .runLabSurface()
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(racePredictionsAccessibilityLabel(predictionSet: predictionSet, quality: quality))
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Shows time ranges and anchor run.")
            }
        }
    }

    @ViewBuilder
    private func racePredictionsGrid(_ predictions: [RacePrediction]) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                ForEach(Array(predictions.enumerated()), id: \.element.id) { index, prediction in
                    racePredictionCell(prediction)
                    if index < predictions.count - 1 {
                        Divider()
                    }
                }
            }
        } else {
            let rows = stride(from: 0, to: predictions.count, by: 2).map { start in
                Array(predictions[start..<min(start + 2, predictions.count)])
            }
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    HStack(alignment: .top, spacing: RunLabSpacing.lg) {
                        racePredictionCell(row[0])
                        if row.count > 1 {
                            Divider()
                                .frame(height: 44)
                            racePredictionCell(row[1])
                        } else {
                            Spacer()
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 4)

                    if rowIndex < rows.count - 1 {
                        Divider()
                            .padding(.vertical, RunLabSpacing.xs)
                    }
                }
            }
        }
    }

    private func racePredictionCell(_ prediction: RacePrediction) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(prediction.distance.raceLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(RunLabFormatting.formatDuration(seconds: prediction.predictedSeconds))
                .font(.title2.weight(.bold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.8)
            Text(RunLabFormatting.formatPace(metersPerSecond: prediction.predictedPaceMetersPerSecond, units: units))
                .font(.caption.weight(.medium))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(RunLabTheme.speed)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        let distance = session.displayDistance.map { WorkoutTelemetryFormatting.formatDistance(meters: $0.value, activity: session.activity, units: units) }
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
                        Text(session.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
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

    private func formatPaceDelta(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "—" }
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
        if let distance = session.displayDistance {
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
        if case .available(let result, _, let quality, _, _)? = analysis?.flatEquivalent {
            let flatPace = RunLabFormatting.formatPace(
                metersPerSecond: result.equivalentFlatSpeedMetersPerSecond,
                units: units
            )
            let delta = flatPaceDeltaSeconds(for: result).map { formatPaceDelta($0) }
            let elevation = RunLabFormatting.formatElevation(meters: result.equivalentElevationGainMeters, units: units)
            if let delta {
                parts.append("Flat pace \(flatPace), delta \(delta), climb plus \(elevation)")
            } else {
                parts.append("Flat pace \(flatPace), climb plus \(elevation)")
            }
            if quality.showsWarningPill {
                parts.append("Quality: \(quality.displayLabel)")
            }
        }
        return parts.joined(separator: ". ")
    }

    private func racePredictionsAccessibilityLabel(
        predictionSet: RacePredictionSet,
        quality: QualityFlag
    ) -> String {
        let items = predictionSet.predictions.map { prediction in
            let predicted = RunLabFormatting.formatDuration(seconds: prediction.predictedSeconds)
            let optimistic = RunLabFormatting.formatDuration(seconds: prediction.optimisticSeconds)
            let conservative = RunLabFormatting.formatDuration(seconds: prediction.conservativeSeconds)
            return "\(prediction.distance.displayName) \(predicted), range \(optimistic) to \(conservative)"
        }
        var parts: [String] = [
            "Race times",
            items.joined(separator: ". "),
            "Source: \(MeasurementProvenance.experimentalEstimate.displayName)"
        ]
        if quality.showsWarningPill {
            parts.append("Quality: \(quality.displayLabel)")
        }
        parts.append("Inspect anchor run and time ranges.")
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
        if let distance = session.displayDistance {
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
}

private struct ResolvedVO2Max {
    let estimate: VO2MaxEstimate
    let date: Date?
}

private struct InspectedRacePrediction: Identifiable {
    let id = UUID()
    let predictionSet: RacePredictionSet
    let quality: QualityFlag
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
