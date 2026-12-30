import RunLabCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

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
                    bannersSection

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
                guard !appStore.isDemoMode else { return }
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
            Button {
                Task { await appStore.syncHealthKit(forceFullRefresh: false) }
            } label: {
                if appStore.isSyncingHealth {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
            }
            .disabled(appStore.isSyncingHealth || appStore.isDemoMode)
            .accessibilityLabel(appStore.isSyncingHealth ? "Syncing Apple Health" : "Sync Apple Health")
            .accessibilityHint(
                appStore.isDemoMode
                    ? "Unavailable while Demo Mode is active."
                    : "Fetches new indoor running workouts from Apple Health."
            )

            Menu {
                Button {
                    onOpenCapture()
                } label: {
                    Label("Connect FTMS Treadmill", systemImage: "dot.radiowaves.left.and.right")
                }

                Button {
                    onOpenManualEntry()
                } label: {
                    Label("Log Manual Console Run", systemImage: "pencil.line")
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
            .accessibilityHint("Opens units, profile, Apple Health, demo mode, and export settings.")
        }
    }

    // MARK: - Banners

    @ViewBuilder
    private var bannersSection: some View {
        if appStore.isDemoMode || appStore.statusNotice != nil {
            VStack(spacing: RunLabSpacing.sm) {
                DemoModeBanner(isDemoModeEnabled: appStore.isDemoMode) {
                    Task { await appStore.toggleDemoMode(false) }
                }

                if let notice = appStore.statusNotice {
                    SyncStatusBanner(
                        tone: bannerTone(for: notice.tone),
                        message: notice.message,
                        detail: notice.detail,
                        onDismiss: { appStore.dismissStatusNotice() }
                    )
                }
            }
        }
    }

    // MARK: - Empty State

    @ViewBuilder
    private var emptyContent: some View {
        VStack(spacing: RunLabSpacing.lg) {
            if !appStore.isDemoMode {
                HealthPermissionGuidanceCard(
                    state: appStore.healthAuthState,
                    isRequesting: appStore.isSyncingHealth,
                    onRequestAccess: {
                        Task { await appStore.requestHealthAccessAndSync() }
                    },
                    onOpenSettings: openSystemSettings
                )
            }

            RunLabEmptyStateView(
                onConnectTreadmill: onOpenCapture,
                onLogManualRun: onOpenManualEntry,
                onExploreDemoMode: appStore.isDemoMode
                    ? nil
                    : { Task { await appStore.toggleDemoMode(true) } }
            )
            .padding(.vertical, RunLabSpacing.md)
            .runLabSurface()
        }
    }

    // MARK: - Populated Dashboard

    @ViewBuilder
    private var populatedContent: some View {
        if let latest = appStore.latestSession {
            latestRunSection(for: latest)
        }

        vo2MaxSection

        racePredictionsSection

        volumeSection

        recentRunsSection
    }

    // MARK: - 1. Latest Run Spotlight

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
                            Text(session.title)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)

                            Text(session.startDate.formatted(date: .abbreviated, time: .shortened))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: RunLabSpacing.xs)

                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 4)
                            .accessibilityHidden(true)
                    }

                    if let distance = session.primaryDistanceMeters {
                        HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                            Text(RunLabFormatting.formatDistance(meters: distance.value, units: units))
                                .font(.largeTitle.weight(.bold).monospacedDigit())
                                .foregroundStyle(.primary)

                            Spacer(minLength: RunLabSpacing.xs)

                            ProvenanceBadge(
                                provenance: distance.provenance,
                                quality: session.isDemo ? .syntheticDemo : nil,
                                compact: true
                            )
                        }
                    } else {
                        Text(RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds))
                            .font(.largeTitle.weight(.bold).monospacedDigit())
                            .foregroundStyle(.primary)
                    }

                    Rectangle()
                        .fill(RunLabTheme.hairlineBorder)
                        .frame(height: 1)

                    latestCompactMetrics(session: session, analysis: analysis)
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

            if let flatEquivalent = analysis?.flatEquivalent {
                switch flatEquivalent {
                case .available(let flatResult, _, let quality, _, _):
                    FlatEquivalentDeltaBanner(
                        result: flatResult,
                        units: units,
                        quality: quality,
                        showsDisclosure: true,
                        action: { onSelectSession(session.id) }
                    )
                case .unavailable(let reason, let guidance, let version):
                    UnavailableMetricRow(
                        title: "Flat-Equivalent Time",
                        reason: reason,
                        guidance: guidance,
                        methodVersion: version,
                        showsSurface: false
                    )
                    .padding(.horizontal, RunLabSpacing.xs)
                }
            }
        }
    }

    @ViewBuilder
    private func latestCompactMetrics(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?
    ) -> some View {
        let items = spotlightMetricItems(session: session, analysis: analysis)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                ForEach(items) { item in
                    spotlightMetricCell(item)
                }
            }
        } else {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), alignment: .leading),
                    GridItem(.flexible(), alignment: .leading),
                    GridItem(.flexible(), alignment: .leading)
                ],
                alignment: .leading,
                spacing: RunLabSpacing.md
            ) {
                ForEach(items) { item in
                    spotlightMetricCell(item)
                }
            }
        }
    }

    private func spotlightMetricItems(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?
    ) -> [SpotlightMetricItem] {
        var items: [SpotlightMetricItem] = [
            SpotlightMetricItem(
                id: "duration",
                label: "Duration",
                value: RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds),
                tint: .primary,
                sourceTag: nil
            )
        ]

        if let speed = analysis?.averageSpeedMetersPerSecond, speed > 0.1 {
            items.append(
                SpotlightMetricItem(
                    id: "pace",
                    label: "Avg Pace",
                    value: RunLabFormatting.formatPace(metersPerSecond: speed, units: units),
                    tint: RunLabTheme.speed,
                    sourceTag: "Derived"
                )
            )
        } else if let distance = session.primaryDistanceMeters, session.activeDurationSeconds > 0 {
            let speed = distance.value / session.activeDurationSeconds
            items.append(
                SpotlightMetricItem(
                    id: "pace",
                    label: "Avg Pace",
                    value: RunLabFormatting.formatPace(metersPerSecond: speed, units: units),
                    tint: RunLabTheme.speed,
                    sourceTag: "Derived"
                )
            )
        }

        if let hr = analysis?.averageHeartRateBPM {
            items.append(
                SpotlightMetricItem(
                    id: "hr",
                    label: "Avg HR",
                    value: String(format: "%.0f bpm", hr),
                    tint: RunLabTheme.heartRate,
                    sourceTag: "Watch"
                )
            )
        }

        if let agreement = analysis?.deviceAgreement.value {
            let sign = agreement.signedDisagreementPercent >= 0 ? "+" : "−"
            let value = String(format: "%@%.1f%%", sign, abs(agreement.signedDisagreementPercent))
            let absPct = agreement.absoluteDisagreementPercent
            let color: Color = absPct > 10 ? RunLabTheme.warning : RunLabTheme.positiveDelta
            items.append(
                SpotlightMetricItem(
                    id: "agreement",
                    label: "Watch vs Belt",
                    value: value,
                    tint: color,
                    sourceTag: "Derived"
                )
            )
        } else if let stepMeters = analysis?.biomechanics.value?.averageStepLengthMeters {
            let formatted: String = units == .imperial
                ? String(format: "%.2f ft", stepMeters * RunLabFormatting.feetPerMeter)
                : String(format: "%.2f m", stepMeters)
            items.append(
                SpotlightMetricItem(
                    id: "step_length",
                    label: "Step Length",
                    value: formatted,
                    tint: .primary,
                    sourceTag: "Derived"
                )
            )
        }

        return items
    }

    private func spotlightMetricCell(_ item: SpotlightMetricItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(item.value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(item.tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            if let sourceTag = item.sourceTag {
                Text(sourceTag)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - 2. Indoor VO₂ Max

    private var vo2MaxSection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("Indoor Cardiovascular Fitness")

            switch appStore.longitudinalVO2Max {
            case .available(let estimate, let provenance, let quality, _, _):
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                            Text("Estimated Indoor VO₂ Max")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)

                            if dynamicTypeSize.isAccessibilitySize {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(String(format: "%.1f", estimate.vo2MaxMLKgMin))
                                        .font(.largeTitle.weight(.bold).monospacedDigit())
                                        .foregroundStyle(RunLabTheme.vo2)
                                    Text("mL/kg/min")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                                    Text(String(format: "%.1f", estimate.vo2MaxMLKgMin))
                                        .font(.largeTitle.weight(.bold).monospacedDigit())
                                        .foregroundStyle(RunLabTheme.vo2)
                                    Text("mL/kg/min")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        Spacer(minLength: RunLabSpacing.xs)

                        ProvenanceBadge(
                            provenance: provenance,
                            quality: quality,
                            compact: true
                        )
                    }

                    VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                        Text(
                            String(
                                format: "95%% uncertainty interval: %.1f–%.1f mL/kg/min",
                                estimate.lowerBoundMLKgMin,
                                estimate.upperBoundMLKgMin
                            )
                        )
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .foregroundStyle(.primary)

                        Text(
                            "\(estimate.stageCount) steady stage\(estimate.stageCount == 1 ? "" : "s") across \(estimate.pooledSessionCount) session\(estimate.pooledSessionCount == 1 ? "" : "s") · \(estimate.maxHeartRateSource)"
                        )
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                        if estimate.isTeenExploratory {
                            HStack(alignment: .top, spacing: RunLabSpacing.xs) {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(RunLabTheme.warning)
                                    .padding(.top, 2)
                                    .accessibilityHidden(true)

                                Text(
                                    String(
                                        format: "Exploratory under age 18: validated Dublin lab cohort had only n=%d youth tests (MAE %.2f mL/kg/min).",
                                        DublinBenchmarkReference.teenExploratoryEligibleTests,
                                        DublinBenchmarkReference.teenExploratoryMAEMLKgMin
                                    )
                                )
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(RunLabTheme.warning)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.top, 2)
                        }
                    }
                    .accessibilityElement(children: .combine)

                    Rectangle()
                        .fill(RunLabTheme.hairlineBorder)
                        .frame(height: 1)

                    NavigationLink {
                        MethodologyView()
                    } label: {
                        HStack(spacing: RunLabSpacing.sm) {
                            Label("Model & Dublin Dataset Validation", systemImage: "doc.text.magnifyingglass")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(RunLabTheme.tint)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(RunLabSpacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .runLabSurface()

            case .unavailable(let reason, let guidance, let methodVersion):
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    UnavailableMetricRow(
                        title: "Indoor VO₂ Max",
                        reason: reason,
                        guidance: guidance,
                        methodVersion: methodVersion
                    )

                    HStack(spacing: RunLabSpacing.md) {
                        NavigationLink {
                            MethodologyView()
                        } label: {
                            Label("Methodology", systemImage: "doc.text.magnifyingglass")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(RunLabTheme.tint)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if reason.localizedCaseInsensitiveContains("age") ||
                            reason.localizedCaseInsensitiveContains("heart rate")
                        {
                            Button(action: onOpenSettings) {
                                Label("Open Profile Settings", systemImage: "person.crop.circle")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, RunLabSpacing.xs)
                }
            }
        }
    }

    // MARK: - 3. Decoupled Race Time Predictions

    private var racePredictionsSection: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("Indoor Race Time Predictions")

            switch appStore.racePredictions {
            case .available(let predictionSet, let provenance, let quality, _, _):
                Button {
                    inspectedRacePrediction = InspectedRacePrediction(
                        predictionSet: predictionSet,
                        quality: quality
                    )
                } label: {
                    VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                        HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                            Text("Calculated from sustained treadmill pace — decoupled from VO₂ max")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)

                            Spacer(minLength: RunLabSpacing.xs)

                            ProvenanceBadge(
                                provenance: provenance,
                                quality: quality,
                                compact: true
                            )
                        }

                        let columns: [GridItem] = dynamicTypeSize.isAccessibilitySize
                            ? [GridItem(.flexible(), alignment: .leading)]
                            : [
                                GridItem(.flexible(), spacing: RunLabSpacing.md, alignment: .leading),
                                GridItem(.flexible(), spacing: RunLabSpacing.md, alignment: .leading)
                            ]

                        LazyVGrid(columns: columns, spacing: RunLabSpacing.md) {
                            ForEach(predictionSet.predictions) { prediction in
                                racePredictionTile(prediction)
                            }
                        }

                        Rectangle()
                            .fill(RunLabTheme.hairlineBorder)
                            .frame(height: 1)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Anchor effort")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(predictionSet.anchorDescription)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Rectangle()
                            .fill(RunLabTheme.hairlineBorder)
                            .frame(height: 1)

                        HStack(spacing: RunLabSpacing.sm) {
                            Label("Inspect Anchor & Bands", systemImage: "chart.bar.xaxis")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(RunLabTheme.tint)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .padding(RunLabSpacing.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .runLabSurface()
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(racePredictionsAccessibilityLabel(predictionSet: predictionSet, quality: quality))
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens uncertainty band chart, anchor effort details, and Riegel methodology.")

            case .unavailable(let reason, let guidance, let methodVersion):
                UnavailableMetricRow(
                    title: "Race Time Predictions",
                    reason: reason,
                    guidance: guidance,
                    methodVersion: methodVersion
                )
            }
        }
    }

    private func racePredictionTile(_ prediction: RacePrediction) -> some View {
        let primaryTime = RunLabFormatting.formatDuration(seconds: prediction.predictedSeconds)
        let optimistic = RunLabFormatting.formatDuration(seconds: prediction.optimisticSeconds)
        let conservative = RunLabFormatting.formatDuration(seconds: prediction.conservativeSeconds)
        let pace = RunLabFormatting.formatPace(
            metersPerSecond: prediction.predictedPaceMetersPerSecond,
            units: units
        )

        return VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text(prediction.distance.displayName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Text(primaryTime)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)

            Text("\(optimistic)–\(conservative)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Text("\(pace) pace")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(RunLabTheme.speed)
        }
        .padding(RunLabSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RunLabTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(prediction.distance.displayName) predicted time \(primaryTime), range \(optimistic) to \(conservative), pace \(pace). Experimental estimate from sustained pace."
        )
    }

    // MARK: - 4. Weekly Indoor Volume & Lab Shortcut

    private var volumeSection: some View {
        let stats = appStore.runningStats

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("Indoor Volume")

            VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                let columns: [GridItem] = dynamicTypeSize.isAccessibilitySize
                    ? [GridItem(.flexible(), alignment: .leading)]
                    : [
                        GridItem(.flexible(), spacing: RunLabSpacing.md, alignment: .leading),
                        GridItem(.flexible(), spacing: RunLabSpacing.md, alignment: .leading)
                    ]

                LazyVGrid(columns: columns, spacing: RunLabSpacing.md) {
                    volumeMetricCell(
                        label: "Last 7 Days",
                        value: RunLabFormatting.formatDistance(meters: stats.last7DaysDistanceMeters, units: units),
                        symbol: "calendar",
                        tint: RunLabTheme.speed
                    )

                    volumeMetricCell(
                        label: "Last 30 Days",
                        value: RunLabFormatting.formatDistance(meters: stats.last30DaysDistanceMeters, units: units),
                        symbol: "calendar.badge.clock",
                        tint: .primary
                    )

                    volumeMetricCell(
                        label: "Equiv. Climb",
                        value: RunLabFormatting.formatElevation(
                            meters: stats.totalEquivalentElevationGainMeters,
                            units: units
                        ),
                        symbol: "mountain.2",
                        tint: RunLabTheme.incline,
                        provenance: .derived
                    )

                    volumeMetricCell(
                        label: "Total Runs",
                        value: "\(stats.totalRuns)",
                        symbol: "figure.indoor.run",
                        tint: RunLabTheme.positiveDelta
                    )
                }

                Rectangle()
                    .fill(RunLabTheme.hairlineBorder)
                    .frame(height: 1)

                Button(action: onOpenLab) {
                    HStack(spacing: RunLabSpacing.sm) {
                        Label("Open Lab Analytics", systemImage: "chart.xyaxis.line")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(RunLabTheme.tint)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(RunLabSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
        }
    }

    private func volumeMetricCell(
        label: String,
        value: String,
        symbol: String,
        tint: Color,
        provenance: MeasurementProvenance? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Label {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: symbol)
                    .font(.caption)
                    .foregroundStyle(tint)
            }

            Text(value)
                .font(.headline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)

            if let provenance {
                ProvenanceBadge(provenance: provenance, compact: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - 5. Recent Runs Strip

    private var recentRunsSection: some View {
        let recentRuns = Array(appStore.activeSessions.prefix(4))

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("Recent Runs")

            VStack(spacing: 0) {
                ForEach(Array(recentRuns.enumerated()), id: \.element.id) { index, session in
                    recentRunRow(session)

                    if index < recentRuns.count - 1 {
                        Rectangle()
                            .fill(RunLabTheme.hairlineBorder)
                            .frame(height: 1)
                            .padding(.leading, RunLabSpacing.lg)
                    }
                }
            }
            .runLabSurface()
        }
    }

    private func recentRunRow(_ session: MatchedRunSession) -> some View {
        let distance = session.primaryDistanceMeters
        let durationText = RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds)

        return Button {
            onSelectSession(session.id)
        } label: {
            HStack(alignment: .center, spacing: RunLabSpacing.md) {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    Text(session.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(session.startDate.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let distance {
                        ProvenanceBadge(
                            provenance: distance.provenance,
                            quality: session.isDemo ? .syntheticDemo : nil,
                            compact: true
                        )
                        .padding(.top, 2)
                    }
                }

                Spacer(minLength: RunLabSpacing.xs)

                VStack(alignment: .trailing, spacing: 2) {
                    if let distance {
                        Text(RunLabFormatting.formatDistance(meters: distance.value, units: units))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                    }

                    Text(durationText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, RunLabSpacing.lg)
            .padding(.vertical, RunLabSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(recentRunAccessibilityLabel(session: session))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens workout details.")
    }

    // MARK: - Helpers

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
        if let speed = analysis?.averageSpeedMetersPerSecond, speed > 0.1 {
            parts.append("Average pace \(RunLabFormatting.formatPace(metersPerSecond: speed, units: units)), source Derived")
        } else if let distance = session.primaryDistanceMeters, session.activeDurationSeconds > 0 {
            let speed = distance.value / session.activeDurationSeconds
            parts.append("Average pace \(RunLabFormatting.formatPace(metersPerSecond: speed, units: units)), source Derived")
        }
        if let hr = analysis?.averageHeartRateBPM {
            parts.append(String(format: "Average heart rate %.0f beats per minute, source Watch", hr))
        }
        if let agreement = analysis?.deviceAgreement.value {
            let sign = agreement.signedDisagreementPercent >= 0 ? "plus" : "minus"
            parts.append(
                String(
                    format: "Watch versus treadmill disagreement %@ %.1f percent, source Derived",
                    sign,
                    abs(agreement.signedDisagreementPercent)
                )
            )
        } else if let stepMeters = analysis?.biomechanics.value?.averageStepLengthMeters {
            let formatted: String = units == .imperial
                ? String(format: "%.2f feet", stepMeters * RunLabFormatting.feetPerMeter)
                : String(format: "%.2f meters", stepMeters)
            parts.append("Step length \(formatted), source Derived")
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
            "Indoor race time predictions, decoupled from VO2 max",
            items.joined(separator: ". "),
            "Anchor effort: \(predictionSet.anchorDescription)",
            "Source: \(MeasurementProvenance.experimentalEstimate.displayName)"
        ]
        if quality.showsWarningPill {
            parts.append("Quality: \(quality.displayLabel)")
        }
        parts.append("Inspect anchor and uncertainty bands.")
        return parts.joined(separator: ". ")
    }

    private func recentRunAccessibilityLabel(session: MatchedRunSession) -> String {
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
        return parts.joined(separator: ". ")
    }

    private func openSystemSettings() {
        #if canImport(UIKit)
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
        #endif
    }
}

private struct SpotlightMetricItem: Identifiable {
    let id: String
    let label: String
    let value: String
    let tint: Color
    let sourceTag: String?
}

private struct InspectedRacePrediction: Identifiable {
    let id = UUID()
    let predictionSet: RacePredictionSet
    let quality: QualityFlag
}
