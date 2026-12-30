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
    @State private var inspectedRacePrediction: InspectedRacePrediction?

    private var units: UnitPreference {
        appStore.preferences.units
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: RunLabSpacing.xl) {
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
                        onSelectSession(anchorID)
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
            .accessibilityHint("Connect a Bluetooth treadmill or log a manual console run.")

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("Settings")
            .accessibilityHint("Opens units, profile, Apple Health, and export settings.")
        }
    }

    // MARK: - Empty State

    @ViewBuilder
    private var emptyContent: some View {
        if appStore.healthAuthState == .requested || appStore.healthAuthState == .failed {
            ContentUnavailableView {
                Label("No Indoor Runs Found", systemImage: "figure.run")
            } description: {
                Text("Record an indoor run on Apple Watch, connect a treadmill, or verify permissions in Health → Sharing → Apps → RunLab.")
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
                            Text(appStore.isSyncingHealth ? "Checking…" : "Check Again")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RunLabPrimaryButtonStyle())
                    .disabled(appStore.isSyncingHealth)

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
                Text("Connect a Bluetooth treadmill or log a run manually.")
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

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("Latest Run")

            Button {
                onSelectSession(session.id)
            } label: {
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                            Text(session.startDate.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            Text(session.title)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                        }

                        Spacer(minLength: RunLabSpacing.xs)

                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .padding(.top, RunLabSpacing.xs)
                            .accessibilityHidden(true)
                    }

                    if let distance = session.primaryDistanceMeters {
                        Text(RunLabFormatting.formatDistance(meters: distance.value, units: units))
                            .font(.largeTitle.bold().monospacedDigit())
                            .foregroundStyle(.primary)
                    } else {
                        Text(RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds))
                            .font(.largeTitle.bold().monospacedDigit())
                            .foregroundStyle(.primary)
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
                .runLabSurface(elevated: true)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(latestRunAccessibilityLabel(session: session, analysis: analysis))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens full workout telemetry and charts.")
        }
    }

    private func flatEquivalentFooter(result: FlatEquivalentResult) -> some View {
        let flatTime = RunLabFormatting.formatDuration(seconds: result.estimatedFlatDurationSeconds)
        let deltaText = abs(result.timeDeltaSeconds) < 0.5
            ? "0:00"
            : RunLabFormatting.formatSignedDurationDelta(seconds: result.timeDeltaSeconds)
        let deltaColor: Color = result.timeDeltaSeconds <= -0.5
            ? RunLabTheme.positiveDelta
            : (result.timeDeltaSeconds >= 0.5 ? RunLabTheme.warning : .secondary)
        let elevation = RunLabFormatting.formatElevation(meters: result.equivalentElevationGainMeters, units: units)

        return adaptiveRow {
            HStack(spacing: RunLabSpacing.sm) {
                Text("Est. flat: \(flatTime)")
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .foregroundStyle(.primary)

                Text(deltaText)
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(deltaColor)
                    .padding(.horizontal, RunLabSpacing.sm)
                    .padding(.vertical, 2)
                    .background(deltaColor.opacity(0.12), in: Capsule())
            }

            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: RunLabSpacing.xs)
            }

            Text("+\(elevation)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private func latestCompactMetrics(session: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?) -> some View {
        LazyVGrid(columns: columns(session.primaryDistanceMeters == nil ? 2 : 3), spacing: RunLabSpacing.md) {
            if session.primaryDistanceMeters != nil {
                metric("Time", RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds))
            }
            metric("Pace", pace(for: session, analysis: analysis) ?? "—", color: RunLabTheme.speed)
            metric(
                "Avg HR",
                analysis?.averageHeartRateBPM.map { String(format: "%.0f bpm", $0) } ?? "—",
                color: RunLabTheme.heartRate
            )
        }
    }

    // MARK: - Fitness & Volume

    private var fitnessSection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("Fitness")

            vo2MaxCard

            volumeCard
        }
    }

    @ViewBuilder
    private var vo2MaxCard: some View {
        switch appStore.longitudinalVO2Max {
        case .available(let estimate, _, _, _, _):
            let range = String(format: "%.0f–%.0f", estimate.lowerBoundMLKgMin, estimate.upperBoundMLKgMin)
            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                Text("VO₂ Max")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)

                adaptiveRow {
                    Text(String(format: "%.1f", estimate.vo2MaxMLKgMin))
                        .font(.largeTitle.bold().monospacedDigit())
                        .foregroundStyle(RunLabTheme.vo2)
                    Text("mL/kg/min")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)

                Text(estimate.isTeenExploratory ? "\(range) range · Exploratory (under 18)" : "\(range) range")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(RunLabSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
        case .unavailable:
            if appStore.activeProfile.resolvedMaxHeartRate() == nil {
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    Text("VO₂ Max")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)

                    Button(action: onOpenSettings) {
                        HStack(spacing: RunLabSpacing.sm) {
                            Text("Set age in Settings")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(RunLabTheme.tint)
                            Spacer(minLength: RunLabSpacing.xs)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens Settings to enter age for VO₂ Max estimates.")
                }
                .padding(RunLabSpacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .runLabSurface()
            }
        }
    }

    private var volumeCard: some View {
        let stats = appStore.runningStats

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Volume")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: columns(2), spacing: RunLabSpacing.md) {
                metric("7 Days", RunLabFormatting.formatDistance(meters: stats.last7DaysDistanceMeters, units: units))
                metric("30 Days", RunLabFormatting.formatDistance(meters: stats.last30DaysDistanceMeters, units: units))
                metric("Runs", "\(stats.totalRuns)")
                metric("+Climb", "+\(RunLabFormatting.formatElevation(meters: stats.totalEquivalentElevationGainMeters, units: units))")
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    // MARK: - Race Estimates

    @ViewBuilder
    private var racePredictionsSection: some View {
        if case .available(let predictionSet, _, let quality, _, _) = appStore.racePredictions {
            VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                    sectionHeading("Race Estimates")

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
                    .accessibilityHint("Opens finish time ranges and the anchor run.")
                }

                Button {
                    inspectedRacePrediction = InspectedRacePrediction(predictionSet: predictionSet, quality: quality)
                } label: {
                    LazyVGrid(columns: columns(2), spacing: RunLabSpacing.md) {
                        ForEach(predictionSet.predictions) { prediction in
                            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                                Text(prediction.distance.raceLabel)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Text(RunLabFormatting.formatDuration(seconds: prediction.predictedSeconds))
                                    .font(.title2.bold().monospacedDigit())
                                    .foregroundStyle(.primary)
                                Text(RunLabFormatting.formatPace(metersPerSecond: prediction.predictedPaceMetersPerSecond, units: units))
                                    .font(.footnote.monospacedDigit())
                                    .foregroundStyle(RunLabTheme.speed)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(RunLabSpacing.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .runLabSurface()
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(racePredictionsAccessibilityLabel(predictionSet: predictionSet, quality: quality))
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens finish time ranges and the anchor run.")
            }
        }
    }

    // MARK: - Recent Runs

    private var recentRunsSection: some View {
        let recentRuns = Array(appStore.activeSessions.dropFirst().prefix(3))

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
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

        return Button {
            onSelectSession(session.id)
        } label: {
            HStack(spacing: RunLabSpacing.sm) {
                adaptiveRow {
                    VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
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
                        spacing: RunLabSpacing.xs
                    ) {
                        Text(distance ?? duration)
                            .font(.headline.bold().monospacedDigit())
                            .foregroundStyle(.primary)
                        if !summary.isEmpty {
                            Text(summary)
                                .font(.caption.monospacedDigit())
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

    private func columns(_ count: Int) -> [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: RunLabSpacing.md, alignment: .topLeading),
            count: dynamicTypeSize.isAccessibilitySize ? 1 : count
        )
    }

    private func pace(for session: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?) -> String? {
        if let speed = analysis?.averageSpeedMetersPerSecond, speed > 0.1 {
            return RunLabFormatting.formatPace(metersPerSecond: speed, units: units)
        }
        guard let distance = session.primaryDistanceMeters, session.activeDurationSeconds > 0 else { return nil }
        return RunLabFormatting.formatPace(metersPerSecond: distance.value / session.activeDurationSeconds, units: units)
    }

    private func metric(_ name: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.bold().monospacedDigit())
                .foregroundStyle(value == "—" ? Color.secondary : color)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.8)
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
            let flatTime = RunLabFormatting.formatDuration(seconds: result.estimatedFlatDurationSeconds)
            let delta = abs(result.timeDeltaSeconds) < 0.5
                ? "0:00"
                : RunLabFormatting.formatSignedDurationDelta(seconds: result.timeDeltaSeconds)
            let elevation = RunLabFormatting.formatElevation(meters: result.equivalentElevationGainMeters, units: units)
            parts.append("Estimated flat-equivalent time \(flatTime), delta \(delta), equivalent climb plus \(elevation)")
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
            "Race estimates",
            items.joined(separator: ". "),
            "Source: \(MeasurementProvenance.experimentalEstimate.displayName)"
        ]
        if quality.showsWarningPill {
            parts.append("Quality: \(quality.displayLabel)")
        }
        parts.append("Inspect anchor and uncertainty bands.")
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

private struct InspectedRacePrediction: Identifiable {
    let id = UUID()
    let predictionSet: RacePredictionSet
    let quality: QualityFlag
}
