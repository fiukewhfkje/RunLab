import RunLabCore
import SwiftUI

struct OverviewTabView: View {
    @Bindable var appStore: RunLabAppStore
    let onSelectSession: (UUID) -> Void
    let onOpenCapture: () -> Void
    let onOpenManualEntry: () -> Void
    let onOpenLab: () -> Void
    let onOpenSettings: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .largeTitle) private var heroDistanceSize: CGFloat = 42
    @ScaledMetric(relativeTo: .title) private var bentoNumberSize: CGFloat = 32
    @State private var navPath: [UUID] = []
    @State private var inspectedRacePrediction: InspectedRacePrediction?

    private var units: UnitPreference {
        appStore.preferences.units
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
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
                WorkoutDetailView(appStore: appStore, sessionID: id)
            }
            .toolbar {
                toolbarContent
            }
            .sheet(item: $inspectedRacePrediction) { inspected in
                RacePredictionDetailSheet(
                    predictionSet: inspected.predictionSet,
                    units: units,
                    quality: inspected.quality,
                    onOpenAnchorSession: { anchorID in
                        inspectedRacePrediction = nil
                        if navPath.last != anchorID {
                            navPath.append(anchorID)
                        }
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
                    Label("Log Manually", systemImage: "pencil.line")
                }
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("Add workout")
            .accessibilityHint("Connect a treadmill or log a run.")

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
                Label("No Indoor Runs Found", systemImage: "figure.run")
            } description: {
                Text("Record an indoor run on Apple Watch or check Apple Health access.")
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
                        Label("Log Manually", systemImage: "pencil.line")
                            .frame(minHeight: 44)
                    }
                    .font(.subheadline.weight(.medium))
                }
                .padding(.top, RunLabSpacing.sm)
            }
            .padding(.top, RunLabSpacing.xl)
        } else {
            ContentUnavailableView {
                Label("No Indoor Runs Yet", systemImage: "figure.run")
            } description: {
                Text("Connect a treadmill or log a run manually.")
            } actions: {
                VStack(spacing: RunLabSpacing.sm) {
                    Button(action: onOpenCapture) {
                        Label("Connect Treadmill", systemImage: "dot.radiowaves.left.and.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabPrimaryButtonStyle())

                    Button(action: onOpenManualEntry) {
                        Label("Log Manually", systemImage: "pencil.line")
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
            latestRunSection(for: latest)
        }

        fitnessSection

        racePredictionsSection

        if appStore.activeSessions.count > 1 {
            recentRunsSection
        }
    }

    // MARK: - Latest Run

    private func latestRunSection(for session: MatchedRunSession) -> some View {
        let analysis = appStore.analysis(for: session.id)

        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            sectionHeading("Latest")

            NavigationLink(value: session.id) {
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    HStack(alignment: .top, spacing: RunLabSpacing.sm) {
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

                    if let distance = session.primaryDistanceMeters {
                        Text(RunLabFormatting.formatDistance(meters: distance.value, units: units))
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

                    Divider()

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
            .accessibilityLabel(latestRunAccessibilityLabel(session: session, analysis: analysis))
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
            HStack(spacing: RunLabSpacing.sm) {
                HStack(spacing: 5) {
                    Text("Flat-adj. pace")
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
        let hasDistance = session.primaryDistanceMeters != nil
        let paceValue = pace(for: session, analysis: analysis) ?? "—"
        let hrValue = analysis?.averageHeartRateBPM.map { String(format: "%.0f bpm", $0) } ?? "—"

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                if hasDistance {
                    metric("Time", RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds))
                }
                metric("Pace", paceValue, color: RunLabTheme.speed)
                metric("Avg HR", hrValue, color: RunLabTheme.heartRate)
            }
        } else {
            HStack(alignment: .top, spacing: RunLabSpacing.md) {
                if hasDistance {
                    metric("Time", RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds))
                    Divider()
                        .frame(height: 36)
                }
                metric("Pace", paceValue, color: RunLabTheme.speed)
                Divider()
                    .frame(height: 36)
                metric("Avg HR", hrValue, color: RunLabTheme.heartRate)
            }
        }
    }

    // MARK: - Fitness Bento Row

    private var resolvedVO2Max: ResolvedVO2Max? {
        if let longitudinal = appStore.longitudinalVO2Max.value {
            return ResolvedVO2Max(estimate: longitudinal, isSingleRunFallback: false)
        }
        guard appStore.activeProfile.resolvedMaxHeartRate() != nil else { return nil }
        for session in appStore.activeSessions.prefix(10) {
            if let single = VO2MaxEstimator.estimateSingleRun(
                session: session,
                profile: appStore.activeProfile
            ).value {
                return ResolvedVO2Max(estimate: single, isSingleRunFallback: true)
            }
        }
        return nil
    }

    private var fitnessSection: some View {
        let vo2Max = resolvedVO2Max
        let showsVO2MaxCard = vo2Max != nil || appStore.activeProfile.resolvedMaxHeartRate() == nil

        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            sectionHeading("Fitness")

            if showsVO2MaxCard {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(spacing: RunLabSpacing.md) {
                        vo2MaxBentoCard(resolved: vo2Max)
                        volumeBentoCard(fullWidth: false)
                    }
                } else {
                    Grid(horizontalSpacing: RunLabSpacing.md, verticalSpacing: RunLabSpacing.md) {
                        GridRow {
                            vo2MaxBentoCard(resolved: vo2Max)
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
    private func vo2MaxBentoCard(resolved: ResolvedVO2Max?) -> some View {
        if let resolved {
            let estimate = resolved.estimate
            let range = String(format: "%.0f–%.0f", estimate.lowerBoundMLKgMin, estimate.upperBoundMLKgMin)
            let footnote: String = {
                if estimate.isTeenExploratory && resolved.isSingleRunFallback {
                    return "\(range) · 1 run · <18"
                }
                if estimate.isTeenExploratory {
                    return "\(range) · Under 18"
                }
                if resolved.isSingleRunFallback {
                    return "\(range) · 1 run"
                }
                return "\(range) range"
            }()

            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RunLabTheme.vo2)
                        .accessibilityHidden(true)
                    Text("VO₂ Max")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: RunLabSpacing.xs)

                Text(String(format: "%.1f", estimate.vo2MaxMLKgMin))
                    .font(.system(size: bentoNumberSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(RunLabTheme.vo2)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(0.75)

                Text("mL/kg/min")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(footnote)
                    .font(.caption.weight(.medium))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
            .padding(RunLabSpacing.lg)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .runLabSurface()
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RunLabTheme.vo2)
                        .accessibilityHidden(true)
                    Text("VO₂ Max")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: RunLabSpacing.xs)

                Text("Needs age")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button(action: onOpenSettings) {
                    HStack(spacing: RunLabSpacing.xs) {
                        Text("Set Age")
                            .font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(RunLabTheme.tint)
                    .padding(.horizontal, RunLabSpacing.md)
                    .padding(.vertical, RunLabSpacing.xs)
                    .frame(minHeight: 36)
                    .background(RunLabTheme.tint.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Settings to set age.")
            }
            .padding(RunLabSpacing.lg)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .runLabSurface()
        }
    }

    private func volumeBentoCard(fullWidth: Bool) -> some View {
        let stats = appStore.runningStats
        let weekDistance = RunLabFormatting.formatDistance(meters: stats.last7DaysDistanceMeters, units: units)
        let monthDistance = RunLabFormatting.formatDistance(meters: stats.last30DaysDistanceMeters, units: units)
        let runLabel = stats.totalRuns == 1 ? "1 run" : "\(stats.totalRuns) runs"
        let climb = "+\(RunLabFormatting.formatElevation(meters: stats.totalEquivalentElevationGainMeters, units: units))"

        return VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            HStack(spacing: 6) {
                Image(systemName: "flame.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RunLabTheme.tint)
                    .accessibilityHidden(true)
                Text("7-Day Volume")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: RunLabSpacing.xs)

            Text(weekDistance)
                .font(.system(size: bentoNumberSize, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.75)

            if fullWidth && !dynamicTypeSize.isAccessibilitySize {
                Text("30d \(monthDistance) · \(runLabel) · \(climb)")
                    .font(.caption.weight(.medium))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            } else {
                Text("30d · \(monthDistance)")
                    .font(.caption.weight(.medium))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                Text("\(runLabel) · \(climb)")
                    .font(.caption)
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .runLabSurface()
        .accessibilityElement(children: .combine)
    }

    // MARK: - Race Times

    @ViewBuilder
    private var racePredictionsSection: some View {
        if case .available(let predictionSet, _, let quality, _, _) = appStore.racePredictions {
            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                    sectionHeading("Race Times")

                    Spacer(minLength: RunLabSpacing.xs)

                    Button {
                        inspectedRacePrediction = InspectedRacePrediction(predictionSet: predictionSet, quality: quality)
                    } label: {
                        HStack(spacing: RunLabSpacing.xs) {
                            Text("Details")
                                .font(.subheadline.weight(.medium))
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(RunLabTheme.tint)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows time ranges and anchor run.")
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
                                .frame(height: 54)
                            racePredictionCell(row[1])
                        } else {
                            Spacer()
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, RunLabSpacing.sm)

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

    // MARK: - Recent Runs

    private var recentRunsSection: some View {
        let recentRuns = Array(appStore.activeSessions.dropFirst().prefix(3))

        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            sectionHeading("Recent")

            VStack(spacing: 0) {
                ForEach(Array(recentRuns.enumerated()), id: \.element.id) { index, session in
                    recentRunRow(session)

                    if index < recentRuns.count - 1 {
                        Divider()
                            .padding(.leading, RunLabSpacing.lg)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
        }
    }

    private func recentRunRow(_ session: MatchedRunSession) -> some View {
        let analysis = appStore.analysis(for: session.id)
        let distance = session.primaryDistanceMeters.map { RunLabFormatting.formatDistance(meters: $0.value, units: units) }
        let duration = RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds)
        let heartRate = analysis?.averageHeartRateBPM.map { String(format: "%.0f bpm", $0) }
        let paceText = pace(for: session, analysis: analysis)
        let summary = [paceText, heartRate].compactMap { $0 }.joined(separator: " · ")

        return NavigationLink(value: session.id) {
            HStack(spacing: RunLabSpacing.sm) {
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
        .accessibilityLabel(recentRunAccessibilityLabel(session: session, analysis: analysis))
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

    private func pace(for session: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?) -> String? {
        if let speed = analysis?.averageSpeedMetersPerSecond, speed > 0.1 {
            return RunLabFormatting.formatPace(metersPerSecond: speed, units: units)
        }
        guard let distance = session.primaryDistanceMeters, session.activeDurationSeconds > 0 else { return nil }
        return RunLabFormatting.formatPace(metersPerSecond: distance.value / session.activeDurationSeconds, units: units)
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
            .font(.title3.weight(.semibold))
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isHeader)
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

    private func latestRunAccessibilityLabel(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?
    ) -> String {
        var parts: [String] = [
            "Latest run: \(session.title)",
            session.startDate.formatted(date: .abbreviated, time: .shortened)
        ]
        if let distance = session.primaryDistanceMeters {
            parts.append(
                "\(RunLabFormatting.formatDistance(meters: distance.value, units: units)), source \(distance.provenance.displayName)"
            )
        }
        parts.append("Duration \(RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds))")
        if let paceText = pace(for: session, analysis: analysis) {
            parts.append("Average pace \(paceText)")
        }
        if let hr = analysis?.averageHeartRateBPM {
            parts.append(String(format: "Average heart rate %.0f beats per minute", hr))
        }
        if case .available(let result, _, let quality, _, _)? = analysis?.flatEquivalent {
            let flatPace = RunLabFormatting.formatPace(
                metersPerSecond: result.equivalentFlatSpeedMetersPerSecond,
                units: units
            )
            let delta = flatPaceDeltaSeconds(for: result).map { formatPaceDelta($0) }
            let elevation = RunLabFormatting.formatElevation(meters: result.equivalentElevationGainMeters, units: units)
            if let delta {
                parts.append("Flat-adjusted pace \(flatPace), delta \(delta), climb plus \(elevation)")
            } else {
                parts.append("Flat-adjusted pace \(flatPace), climb plus \(elevation)")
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

    private func recentRunAccessibilityLabel(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?
    ) -> String {
        var parts: [String] = [
            session.title,
            session.startDate.formatted(date: .abbreviated, time: .shortened)
        ]
        if let distance = session.primaryDistanceMeters {
            parts.append(
                "\(RunLabFormatting.formatDistance(meters: distance.value, units: units)), source \(distance.provenance.displayName)"
            )
        }
        parts.append("Duration \(RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds))")
        if let paceText = pace(for: session, analysis: analysis) {
            parts.append("Pace \(paceText)")
        }
        if let hr = analysis?.averageHeartRateBPM {
            parts.append(String(format: "Average heart rate %.0f beats per minute", hr))
        }
        return parts.joined(separator: ". ")
    }
}

private struct ResolvedVO2Max {
    let estimate: VO2MaxEstimate
    let isSingleRunFallback: Bool
}

private struct InspectedRacePrediction: Identifiable {
    let id = UUID()
    let predictionSet: RacePredictionSet
    let quality: QualityFlag
}
