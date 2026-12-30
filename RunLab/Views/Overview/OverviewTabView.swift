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
        let canConnect = !appStore.isDemoMode && appStore.healthAuthState != .notAvailableOnDevice
        VStack(spacing: RunLabSpacing.md) {
            Image(systemName: "figure.run")
                .font(.largeTitle)
                .foregroundStyle(RunLabTheme.tint)
                .accessibilityHidden(true)
            Text("No indoor runs yet").font(.title2.bold())
            if canConnect {
                Button {
                    Task { await appStore.requestHealthAccessAndSync() }
                } label: {
                    Text(appStore.isSyncingHealth ? "Syncing…" :
                            appStore.healthAuthState == .notRequested ? "Connect Apple Health" : "Retry Apple Health")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RunLabPrimaryButtonStyle())
                .disabled(appStore.isSyncingHealth)
                .accessibilityHint("Requests read access to Apple Health.")
                Button("Try Demo Runs") { Task { await appStore.toggleDemoMode(true) } }
                    .frame(minHeight: 44)
            } else if !appStore.isDemoMode {
                Button {
                    Task { await appStore.toggleDemoMode(true) }
                } label: {
                    Text("Try Demo Runs").frame(maxWidth: .infinity)
                }
                .buttonStyle(RunLabPrimaryButtonStyle())
            }
            Menu {
                Button("Connect Treadmill", systemImage: "antenna.radiowaves.left.and.right", action: onOpenCapture)
                Button("Log Manually", systemImage: "pencil.line", action: onOpenManualEntry)
                if canConnect {
                    Button("App Settings", systemImage: "gearshape", action: openSystemSettings)
                }
            } label: {
                Label("Treadmill or Manual Log", systemImage: "plus").frame(minHeight: 44)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(RunLabSpacing.xxl)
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
                            Text(session.title)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)

                            Text(session.startDate.formatted(date: .abbreviated, time: .omitted))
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
                        Text(RunLabFormatting.formatDistance(meters: distance.value, units: units))
                            .font(.largeTitle.bold().monospacedDigit())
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

            if case .available(let result, _, let quality, _, _)? = analysis?.flatEquivalent {
                FlatEquivalentDeltaBanner(
                    result: result,
                    units: units,
                    quality: quality,
                    showsDisclosure: true,
                    action: { onSelectSession(session.id) }
                )
            }
        }
    }

    private var adaptiveRow: AnyLayout {
        dynamicTypeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm))
    }

    private func columns(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: RunLabSpacing.sm, alignment: .topLeading),
              count: dynamicTypeSize >= .xxLarge ? 1 : count)
    }

    private func pace(for session: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?) -> String? {
        if let speed = analysis?.averageSpeedMetersPerSecond, speed > 0.1 {
            return RunLabFormatting.formatPace(metersPerSecond: speed, units: units)
        }
        guard let distance = session.primaryDistanceMeters, session.activeDurationSeconds > 0 else { return nil }
        return RunLabFormatting.formatPace(metersPerSecond: distance.value / session.activeDurationSeconds, units: units)
    }

    private func latestCompactMetrics(session: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?) -> some View {
        LazyVGrid(columns: columns(session.primaryDistanceMeters == nil ? 2 : 3), spacing: RunLabSpacing.md) {
            if session.primaryDistanceMeters != nil {
                metric("Time", RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds))
            }
            metric("Pace", pace(for: session, analysis: analysis) ?? "—", color: RunLabTheme.speed)
            metric("Avg HR", analysis?.averageHeartRateBPM.map { String(format: "%.0f bpm", $0) } ?? "—",
                   color: RunLabTheme.heartRate)
        }
    }

    private func metric(_ name: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline.bold().monospacedDigit())
                .foregroundStyle(value == "—" ? Color.secondary : color)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var vo2MaxSection: some View {
        switch appStore.longitudinalVO2Max {
        case .available(let estimate, _, _, _, _):
            let range = String(format: "%.0f–%.0f", estimate.lowerBoundMLKgMin, estimate.upperBoundMLKgMin)
            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                sectionHeading("VO₂ Max")
                adaptiveRow {
                    Text(String(format: "%.1f", estimate.vo2MaxMLKgMin))
                        .font(.largeTitle.bold().monospacedDigit())
                        .foregroundStyle(RunLabTheme.vo2)
                    Text("mL/kg/min").font(.subheadline).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                Text(estimate.isTeenExploratory ? "\(range) · Exploratory <18" : "\(range) range")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(RunLabSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
        case .unavailable:
            if appStore.activeProfile.resolvedMaxHeartRate() == nil {
                Button("Add age in Settings for VO₂ Max", action: onOpenSettings)
                    .font(.subheadline)
                    .frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder
    private var racePredictionsSection: some View {
        if case .available(let predictionSet, _, let quality, _, _) = appStore.racePredictions {
            Button {
                inspectedRacePrediction = InspectedRacePrediction(predictionSet: predictionSet, quality: quality)
            } label: {
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    HStack(spacing: RunLabSpacing.xs) {
                        sectionHeading("Race Estimates")
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    LazyVGrid(columns: columns(2), spacing: RunLabSpacing.lg) {
                        ForEach(predictionSet.predictions) { prediction in
                            VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                                Text(prediction.distance.raceLabel).font(.subheadline.weight(.medium))
                                Text(RunLabFormatting.formatDuration(seconds: prediction.predictedSeconds))
                                    .font(.title2.bold().monospacedDigit())
                                Text(RunLabFormatting.formatPace(metersPerSecond: prediction.predictedPaceMetersPerSecond, units: units))
                                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(RunLabSpacing.lg)
                .runLabSurface()
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(racePredictionsAccessibilityLabel(predictionSet: predictionSet, quality: quality))
            .accessibilityHint("Opens finish time ranges and the anchor run.")
        }
    }

    private var volumeSection: some View {
        let stats = appStore.runningStats

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("Volume")
            LazyVGrid(columns: columns(2), spacing: RunLabSpacing.lg) {
                metric("7 Days", RunLabFormatting.formatDistance(meters: stats.last7DaysDistanceMeters, units: units))
                metric("30 Days", RunLabFormatting.formatDistance(meters: stats.last30DaysDistanceMeters, units: units))
                metric("Runs", "\(stats.totalRuns)")
                metric("Climb", RunLabFormatting.formatElevation(meters: stats.totalEquivalentElevationGainMeters, units: units))
            }
        }
        .padding(RunLabSpacing.lg)
        .runLabSurface()
    }

    // MARK: - Recent Runs

    private var recentRunsSection: some View {
        let recentRuns = Array(appStore.activeSessions.prefix(4))

        return VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            sectionHeading("Recent")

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
        let analysis = appStore.analysis(for: session.id)
        let distance = session.primaryDistanceMeters.map { RunLabFormatting.formatDistance(meters: $0.value, units: units) }
        let duration = RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds)
        let heartRate = analysis?.averageHeartRateBPM.map { String(format: "%.0f bpm", $0) }
        let summary = [pace(for: session, analysis: analysis), heartRate].compactMap { $0 }.joined(separator: " · ")

        return Button {
            onSelectSession(session.id)
        } label: {
            HStack(spacing: RunLabSpacing.sm) {
                adaptiveRow {
                    VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                        Text(session.title).font(.subheadline.weight(.semibold))
                        Text(session.startDate.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: dynamicTypeSize >= .xxLarge ? .leading : .trailing, spacing: RunLabSpacing.xs) {
                        Text(distance ?? duration).font(.headline.bold().monospacedDigit())
                        if !summary.isEmpty {
                            Text(summary).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .layoutPriority(1)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.bold()).foregroundStyle(.secondary)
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
        .accessibilityLabel(recentRunAccessibilityLabel(session: session))
        .accessibilityValue(summary)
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

private struct InspectedRacePrediction: Identifiable {
    let id = UUID()
    let predictionSet: RacePredictionSet
    let quality: QualityFlag
}
