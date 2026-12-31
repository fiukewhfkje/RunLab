import RunLabCore
import SwiftUI

struct OverviewTabView: View {
    @Bindable var appStore: RunLabAppStore
    let onOpenCapture: () -> Void
    let onOpenManualEntry: () -> Void
    let onOpenWorkouts: () -> Void
    let onOpenLab: (LabSection, LabTrendAnchor?) -> Void
    let onOpenSettings: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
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
                    if let notice = appStore.statusNotice {
                        SyncStatusBanner(
                            tone: bannerTone(for: notice.tone),
                            message: notice.message,
                            detail: notice.detail,
                            onDismiss: { appStore.dismissStatusNotice() }
                        )
                    }

                    if appStore.activeSessions.isEmpty {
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
            Menu {
                Button {
                    onOpenCapture()
                } label: {
                    Label("Connect Treadmill", systemImage: "dot.radiowaves.left.and.right")
                }

                Button {
                    onOpenManualEntry()
                } label: {
                    Label("Log Workout", systemImage: "pencil.line")
                }
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("Add workout")
            .accessibilityHint("Connect a treadmill or log a workout.")

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("Settings")
            .accessibilityHint("Opens app settings.")
        }
    }

    // MARK: - Empty State

    @ViewBuilder
    private var emptyContent: some View {
        if appStore.healthAuthState == .requested || appStore.healthAuthState == .failed {
            ContentUnavailableView {
                Label("No Workouts Found", systemImage: "sportscourt")
            } description: {
                Text("Record a workout on Apple Watch or check Apple Health access.")
            } actions: {
                VStack(spacing: RunLabSpacing.sm) {
                    Button {
                        Task { await appStore.syncHealthKit(forceFullRefresh: false) }
                    } label: {
                        HStack(spacing: RunLabSpacing.xs) {
                            if appStore.isSyncingHealth {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(RunLabTheme.onTint)
                            }
                            Text(appStore.isSyncingHealth ? "Refreshing…" : "Refresh")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabPrimaryButtonStyle())
                    .disabled(appStore.isSyncingHealth)

                    Button {
                        RunLabTheme.openAppleHealth()
                    } label: {
                        Label("Open Apple Health", systemImage: "heart.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabSecondaryButtonStyle())

                    Button(action: onOpenCapture) {
                        Label("Connect Treadmill", systemImage: "dot.radiowaves.left.and.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabSecondaryButtonStyle())

                    Button(action: onOpenManualEntry) {
                        Label("Log Workout", systemImage: "pencil.line")
                            .frame(minHeight: 44)
                    }
                    .font(.subheadline.weight(.medium))
                }
                .padding(.top, RunLabSpacing.sm)
            }
            .padding(.top, RunLabSpacing.xl)
        } else {
            ContentUnavailableView {
                Label("No Workouts Yet", systemImage: "sportscourt")
            } description: {
                Text("Connect a treadmill or log a workout.")
            } actions: {
                VStack(spacing: RunLabSpacing.sm) {
                    Button(action: onOpenCapture) {
                        Label("Connect Treadmill", systemImage: "dot.radiowaves.left.and.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabPrimaryButtonStyle())

                    Button(action: onOpenManualEntry) {
                        Label("Log Workout", systemImage: "pencil.line")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabSecondaryButtonStyle())
                }
                .padding(.top, RunLabSpacing.sm)
            }
            .padding(.top, RunLabSpacing.xl)
        }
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
                            Text(session.title)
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
                        Text(RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds))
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
                .background {
                    RoundedRectangle(cornerRadius: RunLabRadius.card, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    RunLabTheme.tint.opacity(colorScheme == .dark ? 0.08 : 0.05),
                                    Color.clear
                                ],
                                startPoint: .topTrailing,
                                endPoint: .bottomLeading
                            )
                        )
                }
                .runLabSurface(elevated: true)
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
        let latestIndoorSession = appStore.indoorRuns.first {
            appStore.effectiveVO2Max(for: $0.id).value != nil
        }
        if let longitudinal = appStore.longitudinalVO2Max.value {
            return ResolvedVO2Max(
                estimate: longitudinal,
                date: latestIndoorSession?.startDate,
                isSingleRunFallback: false
            )
        }
        guard appStore.activeProfile.resolvedMaxHeartRate() != nil else { return nil }
        for session in appStore.indoorRuns.prefix(10) {
            if let single = appStore.effectiveVO2Max(for: session.id).value {
                return ResolvedVO2Max(
                    estimate: single,
                    date: session.startDate,
                    isSingleRunFallback: true
                )
            }
        }
        return nil
    }

    private var trendsSection: some View {
        let indoor = appStore.runScope == .outdoor ? nil : resolvedVO2Max
        let outdoor = appStore.runScope == .indoor ? nil : appStore.activeOutdoorVO2Samples.first
        let showsVO2MaxCard = indoor != nil || outdoor != nil || (appStore.runScope != .outdoor && !appStore.indoorRuns.isEmpty && appStore.activeProfile.resolvedMaxHeartRate() == nil)

        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            sectionHeading("Running Trends")
            RunScopePicker(selection: $appStore.runScope)

            if showsVO2MaxCard {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(spacing: RunLabSpacing.md) {
                        vo2MaxBentoCard(indoor: indoor, outdoor: outdoor)
                        volumeBentoCard(fullWidth: false)
                    }
                } else {
                    Grid(horizontalSpacing: RunLabSpacing.md, verticalSpacing: RunLabSpacing.md) {
                        GridRow {
                            vo2MaxBentoCard(indoor: indoor, outdoor: outdoor)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            volumeBentoCard(fullWidth: false)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                }
            } else {
                volumeBentoCard(fullWidth: true)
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
            let sourceName = latestReading.isIndoor ? "Indoor" : "Outdoor"
            let accessibilityParts = [
                "Latest VO2 Max \(valueText)",
                sourceName,
                dateText
            ].compactMap { $0 }

            bentoCardButton(
                icon: "waveform.path.ecg",
                iconColor: accent,
                title: "Latest VO₂ Max",
                action: { onOpenLab(.trends, .vo2Max) },
                accessibilityLabel: accessibilityParts.joined(separator: ", "),
                accessibilityHint: "Opens Trends in Lab."
            ) {
                Text(valueText)
                    .font(.system(size: bentoNumberSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(0.75)

                if let dateText {
                    Text(dateText)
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

    private func volumeBentoCard(fullWidth: Bool) -> some View {
        let stats = appStore.runningStats
        let now = Date()
        var runs7d = 0
        var runs30d = 0
        var climb30d = 0.0
        for session in appStore.selectedRuns {
            let age = now.timeIntervalSince(session.startDate)
            guard age >= 0 else { continue }
            if age < 7 * 86400 { runs7d += 1 }
            if age < 30 * 86400 {
                runs30d += 1
                climb30d += appStore.analysisBySessionID[session.id]?.flatEquivalent.value?.equivalentElevationGainMeters ?? 0
            }
        }

        func formatRunCount(_ count: Int) -> String {
            count == 1 ? "1 run" : "\(count) runs"
        }

        let title: String
        let value: String
        let primarySubtitle: String
        let secondarySubtitle: String?

        if stats.last7DaysDistanceMeters > 0 {
            let runText = formatRunCount(runs7d)
            title = "7-Day Distance"
            value = RunLabFormatting.formatDistance(meters: stats.last7DaysDistanceMeters, units: units)
            if stats.last30DaysDistanceMeters > stats.last7DaysDistanceMeters + 1 {
                let monthDistance = RunLabFormatting.formatDistance(meters: stats.last30DaysDistanceMeters, units: units)
                if fullWidth && !dynamicTypeSize.isAccessibilitySize {
                    primarySubtitle = "\(runText) · 30d \(monthDistance)"
                    secondarySubtitle = nil
                } else {
                    primarySubtitle = runText
                    secondarySubtitle = "30d · \(monthDistance)"
                }
            } else {
                primarySubtitle = runText
                secondarySubtitle = nil
            }
        } else if stats.last30DaysDistanceMeters > 0 {
            let runText = formatRunCount(runs30d)
            title = "30-Day Distance"
            value = RunLabFormatting.formatDistance(meters: stats.last30DaysDistanceMeters, units: units)
            if stats.totalDistanceMeters > stats.last30DaysDistanceMeters + 1 {
                let totalDistance = RunLabFormatting.formatDistance(meters: stats.totalDistanceMeters, units: units)
                if fullWidth && !dynamicTypeSize.isAccessibilitySize {
                    primarySubtitle = "\(runText) · Total \(totalDistance)"
                    secondarySubtitle = nil
                } else {
                    primarySubtitle = runText
                    secondarySubtitle = "Total · \(totalDistance)"
                }
            } else if appStore.runScope == .indoor && climb30d > 0 {
                let climbText = "+\(RunLabFormatting.formatElevation(meters: climb30d, units: units))"
                if fullWidth && !dynamicTypeSize.isAccessibilitySize {
                    primarySubtitle = "\(runText) · \(climbText)"
                    secondarySubtitle = nil
                } else {
                    primarySubtitle = runText
                    secondarySubtitle = climbText
                }
            } else {
                primarySubtitle = runText
                secondarySubtitle = nil
            }
        } else {
            let runText = formatRunCount(stats.totalRuns)
            title = "Total Distance"
            value = RunLabFormatting.formatDistance(meters: stats.totalDistanceMeters, units: units)
            if appStore.runScope == .indoor && stats.totalEquivalentElevationGainMeters > 0 {
                let climb = "+\(RunLabFormatting.formatElevation(meters: stats.totalEquivalentElevationGainMeters, units: units))"
                if fullWidth && !dynamicTypeSize.isAccessibilitySize {
                    primarySubtitle = "\(runText) · \(climb)"
                    secondarySubtitle = nil
                } else {
                    primarySubtitle = runText
                    secondarySubtitle = climb
                }
            } else {
                primarySubtitle = runText
                secondarySubtitle = nil
            }
        }

        let accessibilitySummary = [title, value, primarySubtitle, secondarySubtitle]
            .compactMap { $0 }
            .joined(separator: ", ")

        return bentoCardButton(
            icon: "chart.bar.fill",
            iconColor: RunLabTheme.speed,
            title: title,
            action: { onOpenLab(.trends, .runningDistance) },
            accessibilityLabel: accessibilitySummary,
            accessibilityHint: "Opens Trends in Lab."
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

            if let secondarySubtitle {
                Text(secondarySubtitle)
                    .font(.caption)
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(0.85)
            }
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
                    "Race Times",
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
        let duration = RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds)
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
                        Text(session.title)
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
        guard result.actualDistanceMeters > 0, result.equivalentFlatSpeedMetersPerSecond > 0.1 else {
            return nil
        }
        let unitMeters = units == .imperial ? RunLabFormatting.metersPerMile : 1000.0
        return result.timeDeltaSeconds / (result.actualDistanceMeters / unitMeters)
    }

    private func formatPaceDelta(_ seconds: TimeInterval) -> String {
        abs(seconds) < 0.5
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
            session.title,
            session.startDate.formatted(date: .abbreviated, time: .shortened)
        ]
        if let distance = session.displayDistance {
            parts.append(
                "\(WorkoutTelemetryFormatting.formatDistance(meters: distance.value, activity: session.activity, units: units)), source \(distance.provenance.displayName)"
            )
        }
        parts.append("Duration \(RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds))")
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
    let isSingleRunFallback: Bool
}

private struct InspectedRacePrediction: Identifiable {
    let id = UUID()
    let predictionSet: RacePredictionSet
    let quality: QualityFlag
}
