import Charts
import RunLabCore
import SwiftUI

private enum RunSlot: String, Identifiable {
    case a
    case b

    var id: String { rawValue }

    var label: String {
        switch self {
        case .a: "Run A"
        case .b: "Run B"
        }
    }

    var accent: Color {
        switch self {
        case .a: RunLabTheme.speed
        case .b: RunLabTheme.heartRate
        }
    }
}

struct RunCompareView: View {
    @Bindable var appStore: RunLabAppStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var sessionAID: UUID?
    @State private var sessionBID: UUID?
    @State private var activePickerSlot: RunSlot?

    init(appStore: RunLabAppStore, initialID: UUID? = nil) {
        self.appStore = appStore
        let sessions = appStore.runningSessions
        let first = initialID ?? sessions.first?.id
        _sessionAID = State(initialValue: first)
        _sessionBID = State(initialValue: sessions.first { $0.id != first }?.id)
    }

    private var sessions: [MatchedRunSession] {
        appStore.runningSessions
    }

    private var units: UnitPreference {
        appStore.preferences.units
    }

    private var resolvedSessionA: MatchedRunSession? {
        guard !sessions.isEmpty else { return nil }
        if let id = sessionAID, let match = sessions.first(where: { $0.id == id }) {
            return match
        }
        return sessions.first
    }

    private var resolvedSessionB: MatchedRunSession? {
        guard sessions.count >= 2 else { return nil }
        if let id = sessionBID, let match = sessions.first(where: { $0.id == id }) {
            return match
        }
        let fallback = sessions.first(where: { $0.id != resolvedSessionA?.id })
        return fallback ?? sessions.dropFirst().first
    }

    private var comparisonPayload: (result: RunComparisonResult, analysisA: WorkoutAnalysisSnapshot, analysisB: WorkoutAnalysisSnapshot)? {
        guard let sessionA = resolvedSessionA,
              let sessionB = resolvedSessionB,
              sessionA.id != sessionB.id,
              let analysisA = appStore.analysis(for: sessionA.id),
              let analysisB = appStore.analysis(for: sessionB.id)
        else {
            return nil
        }
        let result = RunComparisonEngine.compare(
            sessionA: sessionA,
            analysisA: analysisA,
            sessionB: sessionB,
            analysisB: analysisB,
            units: units
        )
        return (result, analysisA, analysisB)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
                    if sessions.count < 2 {
                        emptyStateCard
                    } else if let sessionA = resolvedSessionA, let sessionB = resolvedSessionB {
                        runSelectorSection(sessionA: sessionA, sessionB: sessionB)

                        if sessionA.id == sessionB.id {
                            Text("Choose two different runs to compare.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else if let payload = comparisonPayload {
                            ComparisonChart(
                                sessionA: sessionA,
                                analysisA: payload.analysisA,
                                sessionB: sessionB,
                                analysisB: payload.analysisB,
                                units: units
                            )

                            let rows = buildMetricRows(
                                sessionA: sessionA,
                                analysisA: payload.analysisA,
                                sessionB: sessionB,
                                analysisB: payload.analysisB,
                                baseRows: payload.result.rows
                            )
                            if !rows.isEmpty {
                                comparisonMetricsSection(rows)
                            }
                        } else {
                            loadingCard
                        }
                    }
                }
                .padding(.horizontal, RunLabSpacing.lg)
                .padding(.top, RunLabSpacing.sm)
                .padding(.bottom, RunLabSpacing.xxl)
            }
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
            .navigationTitle("Compare Runs")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .sheet(item: $activePickerSlot) { slot in
                if let sessionA = resolvedSessionA, let sessionB = resolvedSessionB {
                    RunSelectionSheet(
                        slot: slot,
                        sessions: sessions,
                        currentID: slot == .a ? sessionA.id : sessionB.id,
                        otherID: slot == .a ? sessionB.id : sessionA.id,
                        units: units,
                        analysisProvider: { appStore.analysisBySessionID[$0] },
                        onSelect: { selectedID in
                            selectSession(selectedID, for: slot)
                        }
                    )
                }
            }
            .onChange(of: sessions.map(\.id), initial: true) {
                normalizeSelections()
            }
        }
    }

    private func normalizeSelections() {
        guard sessions.count >= 2 else { return }
        if sessionAID == nil || !sessions.contains(where: { $0.id == sessionAID }) {
            sessionAID = sessions[0].id
        }
        if sessionBID == sessionAID || sessionBID == nil || !sessions.contains(where: { $0.id == sessionBID }) {
            sessionBID = sessions.first(where: { $0.id != sessionAID })?.id ?? sessions[1].id
        }
    }

    private func selectSession(_ newID: UUID, for slot: RunSlot) {
        guard let currentA = resolvedSessionA?.id,
              let currentB = resolvedSessionB?.id
        else { return }
        switch slot {
        case .a:
            guard newID != currentA else { return }
            if newID == currentB {
                sessionAID = currentB
                sessionBID = currentA
            } else {
                sessionAID = newID
            }
        case .b:
            guard newID != currentB else { return }
            if newID == currentA {
                sessionBID = currentA
                sessionAID = currentB
            } else {
                sessionBID = newID
            }
        }
    }

    private func swapSelections() {
        guard let currentA = resolvedSessionA?.id,
              let currentB = resolvedSessionB?.id,
              currentA != currentB
        else { return }
        sessionAID = currentB
        sessionBID = currentA
    }

    // MARK: - Empty & Loading States

    private var emptyStateCard: some View {
        ContentUnavailableView(
            "Need Two Runs",
            systemImage: "arrow.left.arrow.right",
            description: Text("Log two runs to compare them.")
        )
        .frame(maxWidth: .infinity)
        .padding(.vertical, RunLabSpacing.xl)
        .runLabSurface()
    }

    private var loadingCard: some View {
        HStack(spacing: RunLabSpacing.md) {
            ProgressView()
                .controlSize(.small)
                .tint(RunLabTheme.tint)
            Text("Analyzing runs…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    // MARK: - Visual Side-by-Side Run Selector Cards

    private func runSelectorSection(sessionA: MatchedRunSession, sessionB: MatchedRunSession) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: RunLabSpacing.sm) {
                    runSelectorCard(
                        slot: .a,
                        session: sessionA,
                        analysis: appStore.analysisBySessionID[sessionA.id]
                    )
                    swapButton(systemImage: "arrow.up.arrow.down")
                    runSelectorCard(
                        slot: .b,
                        session: sessionB,
                        analysis: appStore.analysisBySessionID[sessionB.id]
                    )
                }
            } else {
                HStack(alignment: .center, spacing: RunLabSpacing.xs) {
                    runSelectorCard(
                        slot: .a,
                        session: sessionA,
                        analysis: appStore.analysisBySessionID[sessionA.id]
                    )
                    swapButton(systemImage: "arrow.left.arrow.right")
                    runSelectorCard(
                        slot: .b,
                        session: sessionB,
                        analysis: appStore.analysisBySessionID[sessionB.id]
                    )
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func runSelectorCard(
        slot: RunSlot,
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot?
    ) -> some View {
        let heroText: String = {
            if let distance = session.primaryDistanceMeters, distance.value.isFinite, distance.value > 0 {
                return RunLabFormatting.formatDistance(meters: distance.value, units: units)
            }
            return RunLabFormatting.formatWorkoutTime(session.activeDurationSeconds)
        }()

        let paceText = formattedPace(for: session, analysis: analysis)
        let dateText = session.startDate.formatted(.dateTime.month(.abbreviated).day().year())

        return Button {
            activePickerSlot = slot
        } label: {
            VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                HStack(spacing: RunLabSpacing.xs) {
                    Circle()
                        .fill(slot.accent)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)

                    Text(slot.label)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(slot.accent)

                    Spacer(minLength: RunLabSpacing.xs)

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(session.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .minimumScaleFactor(0.85)

                    Text(dateText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .minimumScaleFactor(0.85)
                }

                Spacer(minLength: 0)

                VStack(alignment: .leading, spacing: 2) {
                    Text(heroText)
                        .font(.title2.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .minimumScaleFactor(0.75)

                    Text(paceText ?? "—")
                        .font(.footnote.weight(.medium))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(RunLabSpacing.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .runLabSurface(elevated: true)
            .overlay {
                RoundedRectangle(cornerRadius: RunLabRadius.card, style: .continuous)
                    .strokeBorder(slot.accent.opacity(0.30), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: RunLabRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(selectorCardAccessibilityLabel(slot: slot, session: session, hero: heroText, pace: paceText, date: dateText))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Changes \(slot.label).")
    }

    private func swapButton(systemImage: String) -> some View {
        Button(action: swapSelections) {
            ZStack {
                Circle()
                    .fill(RunLabTheme.surfaceElevated)
                    .frame(width: 34, height: 34)
                    .overlay {
                        Circle()
                            .strokeBorder(RunLabTheme.hairlineBorder, lineWidth: 1)
                    }

                Image(systemName: systemImage)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(RunLabTheme.tint)
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Swap Run A and Run B")
        .sensoryFeedback(.selection, trigger: sessionAID)
    }

    private func selectorCardAccessibilityLabel(
        slot: RunSlot,
        session: MatchedRunSession,
        hero: String,
        pace: String?,
        date: String
    ) -> String {
        var parts = [slot.label, session.displayTitle, date, hero]
        if let pace { parts.append("pace \(pace)") }
        return parts.joined(separator: ", ")
    }

    private func formattedPace(for session: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?) -> String? {
        let speed = averageSpeedMPS(for: session, analysis: analysis)
        guard let speed else { return nil }
        let pace = RunLabFormatting.formatPace(metersPerSecond: speed, units: units)
        return pace == "—" ? nil : pace
    }

    private func averageSpeedMPS(for session: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?) -> Double? {
        if let measured = analysis?.averageSpeedMetersPerSecond, measured.isFinite, measured > 0.1 {
            return measured
        }
        if let dist = session.primaryDistanceMeters?.value,
           dist.isFinite, dist > 0,
           session.activeDurationSeconds.isFinite, session.activeDurationSeconds > 0 {
            let derived = dist / session.activeDurationSeconds
            return derived > 0.1 ? derived : nil
        }
        return nil
    }

    // MARK: - Key Metrics Comparison

    private struct ComparisonDisplayRow: Identifiable {
        let id: String
        let label: String
        let runAValue: String
        let runBValue: String
        let deltaText: String?
        let isPositiveDelta: Bool
        let provenance: MeasurementProvenance
    }

    private func buildMetricRows(
        sessionA: MatchedRunSession,
        analysisA: WorkoutAnalysisSnapshot,
        sessionB: MatchedRunSession,
        analysisB: WorkoutAnalysisSnapshot,
        baseRows: [RunMetricDelta]
    ) -> [ComparisonDisplayRow] {
        let hiddenIDs: Set<String> = ["efficiency", "cardiac_drift", "device_disagreement"]
        let filteredBase = baseRows.filter { !hiddenIDs.contains($0.id) }

        var rows: [ComparisonDisplayRow] = []

        for row in filteredBase {
            switch row.id {
            case "speed_pace":
                let speedA = averageSpeedMPS(for: sessionA, analysis: analysisA)
                let speedB = averageSpeedMPS(for: sessionB, analysis: analysisB)
                let paceA = speedA.map { RunLabFormatting.formatPace(metersPerSecond: $0, units: units) } ?? "—"
                let paceB = speedB.map { RunLabFormatting.formatPace(metersPerSecond: $0, units: units) } ?? "—"
                let unitMeters = units == .imperial ? RunLabFormatting.metersPerMile : 1000.0
                let paceDeltaSeconds: Double? = {
                    guard let a = speedA, let b = speedB, a > 0.1, b > 0.1 else { return nil }
                    let delta = (unitMeters / b) - (unitMeters / a)
                    return delta.isFinite && abs(delta) < 3600 ? delta : nil
                }()
                let paceDeltaText = paceDeltaSeconds.map { delta -> String in
                    abs(delta) < 0.5
                        ? "0:00\(units.paceUnitShort)"
                        : "\(RunLabFormatting.formatSignedDurationDelta(seconds: delta))\(units.paceUnitShort)"
                }
                if paceA != "—" || paceB != "—" {
                    rows.append(
                        ComparisonDisplayRow(
                            id: "avg_pace",
                            label: "Avg Pace",
                            runAValue: paceA,
                            runBValue: paceB,
                            deltaText: paceDeltaText,
                            isPositiveDelta: (paceDeltaSeconds ?? 0) <= -0.5,
                            provenance: .derived
                        )
                    )
                }

                let spdTextA = speedA.map { RunLabFormatting.formatSpeed(metersPerSecond: $0, units: units) } ?? "—"
                let spdTextB = speedB.map { RunLabFormatting.formatSpeed(metersPerSecond: $0, units: units) } ?? "—"
                let speedDeltaMPS: Double? = {
                    guard let a = speedA, let b = speedB else { return nil }
                    return b - a
                }()
                let speedDeltaText = speedDeltaMPS.map { delta -> String in
                    let converted = RunLabFormatting.speedValue(metersPerSecond: delta, units: units)
                    return formatSigned(converted, decimals: 1, suffix: " \(units.speedUnitShort)")
                }
                if spdTextA != "—" || spdTextB != "—" {
                    rows.append(
                        ComparisonDisplayRow(
                            id: "avg_speed",
                            label: "Avg Speed",
                            runAValue: spdTextA,
                            runBValue: spdTextB,
                            deltaText: speedDeltaText,
                            isPositiveDelta: RunLabFormatting.speedValue(metersPerSecond: speedDeltaMPS ?? 0, units: units) >= 0.05,
                            provenance: .derived
                        )
                    )
                }

            case "flat_equiv_time":
                guard row.runAFormatted != "—" || row.runBFormatted != "—" else { continue }
                let flatA = analysisA.flatEquivalent.value?.estimatedFlatDurationSeconds
                let flatB = analysisB.flatEquivalent.value?.estimatedFlatDurationSeconds
                let isFaster = (flatA != nil && flatB != nil) ? ((flatB! - flatA!) <= -0.5) : false
                rows.append(
                    ComparisonDisplayRow(
                        id: row.id,
                        label: row.label,
                        runAValue: row.runAFormatted,
                        runBValue: row.runBFormatted,
                        deltaText: row.deltaFormatted == "—" ? nil : row.deltaFormatted,
                        isPositiveDelta: isFaster,
                        provenance: row.provenance
                    )
                )

            case "equiv_climb":
                let climbA = resolvedClimbMeters(session: sessionA, analysis: analysisA)
                let climbB = resolvedClimbMeters(session: sessionB, analysis: analysisB)
                guard climbA != nil || climbB != nil else { continue }
                let aText = climbA.map { RunLabFormatting.formatElevation(meters: $0, units: units) } ?? "—"
                let bText = climbB.map { RunLabFormatting.formatElevation(meters: $0, units: units) } ?? "—"
                let deltaText: String? = {
                    guard let a = climbA, let b = climbB else { return nil }
                    let converted = RunLabFormatting.elevationValue(meters: b - a, units: units)
                    return formatSigned(converted, decimals: 0, suffix: " \(units.elevationUnitShort)")
                }()
                let isIndoorClimb = analysisA.flatEquivalent.value != nil || analysisB.flatEquivalent.value != nil
                rows.append(
                    ComparisonDisplayRow(
                        id: "climb",
                        label: isIndoorClimb ? "Climb" : "Elevation Gain",
                        runAValue: aText,
                        runBValue: bText,
                        deltaText: deltaText,
                        isPositiveDelta: false,
                        provenance: isIndoorClimb ? .derived : .watchMeasured
                    )
                )

            default:
                guard row.runAFormatted != "—" || row.runBFormatted != "—" else { continue }
                rows.append(
                    ComparisonDisplayRow(
                        id: row.id,
                        label: row.label,
                        runAValue: row.runAFormatted,
                        runBValue: row.runBFormatted,
                        deltaText: row.deltaFormatted == "—" ? nil : row.deltaFormatted,
                        isPositiveDelta: false,
                        provenance: row.provenance
                    )
                )
            }
        }

        let vo2A = appStore.effectiveVO2Max(for: sessionA.id).value?.vo2MaxMLKgMin
        let vo2B = appStore.effectiveVO2Max(for: sessionB.id).value?.vo2MaxMLKgMin
        if let a = vo2A, a.isFinite, a > 0 {
            let bVal = (vo2B?.isFinite == true && (vo2B ?? 0) > 0) ? vo2B : nil
            let delta = bVal.map { $0 - a }
            rows.append(
                ComparisonDisplayRow(
                    id: "vo2_max",
                    label: "VO₂ Max",
                    runAValue: String(format: "%.1f", a),
                    runBValue: bVal.map { String(format: "%.1f", $0) } ?? "—",
                    deltaText: delta.map { formatSigned($0, decimals: 1, suffix: "") },
                    isPositiveDelta: (delta ?? 0) >= 0.1,
                    provenance: .experimentalEstimate
                )
            )
        } else if let b = vo2B, b.isFinite, b > 0 {
            rows.append(
                ComparisonDisplayRow(
                    id: "vo2_max",
                    label: "VO₂ Max",
                    runAValue: "—",
                    runBValue: String(format: "%.1f", b),
                    deltaText: nil,
                    isPositiveDelta: false,
                    provenance: .experimentalEstimate
                )
            )
        }

        return rows
    }

    private func resolvedClimbMeters(session: MatchedRunSession, analysis: WorkoutAnalysisSnapshot) -> Double? {
        if let eq = analysis.flatEquivalent.value?.equivalentElevationGainMeters, eq.isFinite, eq >= 0 {
            return eq
        }
        if let ascended = session.healthKitWorkout?.elevationAscendedMeters, ascended.isFinite, ascended >= 0 {
            return ascended
        }
        return nil
    }

    private func formatSigned(_ value: Double, decimals: Int, suffix: String) -> String {
        guard value.isFinite else { return "—" }
        let threshold = 0.5 * pow(10.0, -Double(decimals))
        if abs(value) < threshold {
            return String(format: "%.\(decimals)f%@", 0.0, suffix)
        }
        let sign = value < 0 ? "−" : "+"
        return "\(sign)\(String(format: "%.\(decimals)f", abs(value)))\(suffix)"
    }

    private func comparisonMetricsSection(_ rows: [ComparisonDisplayRow]) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Key Metrics")
                    .runLabSectionHeading()
                Spacer(minLength: RunLabSpacing.xs)
                Text("Δ = B − A")
                    .font(.caption.weight(.medium))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    metricComparisonRow(row)
                    if index < rows.count - 1 {
                        Divider()
                            .padding(.leading, RunLabSpacing.lg)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
        }
    }

    private func metricComparisonRow(_ row: ComparisonDisplayRow) -> some View {
        let deltaColor: Color = row.isPositiveDelta ? RunLabTheme.positiveDelta : .secondary

        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                        Text(row.label)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        if let deltaText = row.deltaText {
                            deltaPill(deltaText, color: deltaColor)
                        }
                    }
                } else {
                    HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                        Text(row.label)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: RunLabSpacing.xs)
                        if let deltaText = row.deltaText {
                            deltaPill(deltaText, color: deltaColor)
                        }
                    }
                }
            }

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    slotMetricValue(slot: .a, value: row.runAValue)
                    slotMetricValue(slot: .b, value: row.runBValue)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.md) {
                    slotMetricValue(slot: .a, value: row.runAValue)
                    slotMetricValue(slot: .b, value: row.runBValue)
                }
            }
        }
        .padding(.horizontal, RunLabSpacing.lg)
        .padding(.vertical, RunLabSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metricAccessibilityLabel(row))
    }

    private func deltaPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption.weight(.bold))
            .fontDesign(.rounded)
            .monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, RunLabSpacing.sm)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
            .fixedSize()
    }

    private func slotMetricValue(slot: RunSlot, value: String) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(slot.accent)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)

            Text(value)
                .font(.headline.weight(.bold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(value == "—" ? Color.secondary : .primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metricAccessibilityLabel(_ row: ComparisonDisplayRow) -> String {
        var parts = [
            row.label,
            "Run A \(row.runAValue)",
            "Run B \(row.runBValue)"
        ]
        if let delta = row.deltaText {
            parts.append("Difference B minus A \(delta)")
        }
        parts.append("Source: \(row.provenance.displayName)")
        return parts.joined(separator: ". ")
    }
}

// MARK: - Run Selection Sheet

private struct RunSelectionSheet: View {
    let slot: RunSlot
    let sessions: [MatchedRunSession]
    let currentID: UUID
    let otherID: UUID
    let units: UnitPreference
    let analysisProvider: (UUID) -> WorkoutAnalysisSnapshot?
    let onSelect: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    #if PERSONAL
    @AppStorage("personalMode") private var personalMode = true
    @ObservedObject private var recorder = Recorder.shared
    #endif

    var body: some View {
        NavigationStack {
            List {
                ForEach(sessions) { session in
                    let isSelected = session.id == currentID
                    let isOtherSlot = session.id == otherID
                    Button {
                        onSelect(session.id)
                        dismiss()
                    } label: {
                        runRow(session: session, isSelected: isSelected, isOtherSlot: isOtherSlot)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(RunLabTheme.surfacePrimary)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(RunLabTheme.canvasBackground.ignoresSafeArea())
            .navigationTitle("Select \(slot.label)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }

    private func runRow(session: MatchedRunSession, isSelected: Bool, isOtherSlot: Bool) -> some View {
        let analysis = analysisProvider(session.id)
        let statsSummary = buildStatsSummary(session: session, analysis: analysis)
        let dateText = session.startDate.formatted(.dateTime.month(.abbreviated).day().year())
        #if PERSONAL
        let traceCoverage = traceCoverage(for: session)
        #endif

        return HStack(spacing: RunLabSpacing.md) {
            Image(systemName: session.activitySymbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(isSelected ? slot.accent : .secondary)
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: RunLabSpacing.xs) {
                        Text(session.displayTitle).font(.subheadline.weight(.semibold))
                        #if PERSONAL
                        if let traceCoverage {
                            SavedTraceIcon(coverage: traceCoverage)
                        }
                        #endif
                        Text("·").foregroundStyle(.tertiary)
                        Text(dateText).font(.caption).foregroundStyle(.secondary)
                    }
                    .fixedSize()
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.xs) {
                            Text(session.displayTitle).font(.subheadline.weight(.semibold))
                            #if PERSONAL
                            if let traceCoverage {
                                SavedTraceIcon(coverage: traceCoverage)
                            }
                            #endif
                        }
                        Text(dateText).font(.caption).foregroundStyle(.secondary)
                    }
                }

                if !statsSummary.isEmpty {
                    Text(statsSummary)
                        .font(.footnote)
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isSelected {
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(slot.accent)
                    .accessibilityHidden(true)
            } else if isOtherSlot {
                let otherSlot: RunSlot = slot == .a ? .b : .a
                Text(otherSlot.label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(otherSlot.accent)
                    .padding(.horizontal, RunLabSpacing.sm)
                    .padding(.vertical, 3)
                    .background(otherSlot.accent.opacity(0.14), in: Capsule())
            }
        }
        .padding(.vertical, RunLabSpacing.xs)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rowAccessibilityLabel(session: session, dateText: dateText, stats: statsSummary, isSelected: isSelected, isOtherSlot: isOtherSlot))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func buildStatsSummary(session: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?) -> String {
        var parts: [String] = []
        if let distance = session.primaryDistanceMeters, distance.value.isFinite, distance.value > 0 {
            parts.append(RunLabFormatting.formatDistance(meters: distance.value, units: units))
        }
        if session.activeDurationSeconds.isFinite, session.activeDurationSeconds > 0 {
            parts.append(RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds))
        }
        let speed: Double? = {
            if let measured = analysis?.averageSpeedMetersPerSecond, measured.isFinite, measured > 0.1 {
                return measured
            }
            if let dist = session.primaryDistanceMeters?.value,
               dist.isFinite, dist > 0,
               session.activeDurationSeconds > 0 {
                let derived = dist / session.activeDurationSeconds
                return derived > 0.1 ? derived : nil
            }
            return nil
        }()
        if let speed {
            let pace = RunLabFormatting.formatPace(metersPerSecond: speed, units: units)
            if pace != "—" {
                parts.append(pace)
            }
        }
        if let hr = analysis?.averageHeartRateBPM, hr.isFinite, hr > 0 {
            parts.append(String(format: "%.0f bpm", hr))
        }
        return parts.joined(separator: " · ")
    }

    private func rowAccessibilityLabel(
        session: MatchedRunSession,
        dateText: String,
        stats: String,
        isSelected: Bool,
        isOtherSlot: Bool
    ) -> String {
        var parts = [session.displayTitle, dateText]
        #if PERSONAL
        if let traceCoverage = traceCoverage(for: session) {
            parts.append(traceCoverage.accessibilityText)
        }
        #endif
        if !stats.isEmpty { parts.append(stats) }
        if isSelected {
            parts.append("Selected for \(slot.label)")
        } else if isOtherSlot {
            let otherSlot: RunSlot = slot == .a ? .b : .a
            parts.append("Currently \(otherSlot.label). Tap to swap.")
        }
        return parts.joined(separator: ". ")
    }

    #if PERSONAL
    private func traceCoverage(for session: MatchedRunSession) -> TraceCoverage? {
        TraceCoverage.best(for: session, enabled: personalMode, traces: recorder.saved)
    }
    #endif
}

// MARK: - Normalized Telemetry Overlay Chart

private enum ComparisonMetric: String, CaseIterable {
    case heart = "Heart Rate"
    case speed = "Speed"
    case grade = "Grade"

    func value(_ point: SynchronizedTracePoint, units: UnitPreference) -> Double? {
        guard !point.isGap else { return nil }
        switch self {
        case .heart:
            guard let hr = point.heartRateBPM, hr.isFinite, hr > 0 else { return nil }
            return hr
        case .speed:
            guard let speed = point.speedMetersPerSecond, speed.isFinite, speed >= 0 else { return nil }
            return RunLabFormatting.speedValue(metersPerSecond: speed, units: units)
        case .grade:
            guard let grade = point.inclinePercent, grade.isFinite else { return nil }
            return grade
        }
    }

    func unit(_ units: UnitPreference) -> String {
        switch self {
        case .heart: "bpm"
        case .speed: units.speedUnitShort
        case .grade: "%"
        }
    }
}

private struct OverlaySample: Identifiable {
    let id: String
    let runLabel: String
    let seriesKey: String
    let elapsedPercent: Double
    let reading: Double
    let isSingleton: Bool
}

private struct ExtractedSeries {
    let samples: [OverlaySample]
    let values: [Double]
    let average: Double?
}

private enum ComparisonSeriesExtractor {
    static func hasData(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot,
        metric: ComparisonMetric,
        units: UnitPreference
    ) -> Bool {
        if analysis.synchronizedTrace.contains(where: { metric.value($0, units: units) != nil }) {
            return true
        }
        switch metric {
        case .heart:
            guard let watch = session.healthKitWorkout else { return false }
            return watch.heartRateSamples.contains { $0.bpm.isFinite && $0.bpm > 0 }
        case .speed:
            let origin = session.healthKitWorkout?.startDate ?? session.startDate
            let end = resolvedDurationSeconds(session: session, analysis: analysis, origin: origin)
            return !WorkoutTelemetryFormatting.watchSpeedSamples(for: session, origin: origin, end: end).points.isEmpty
        case .grade:
            return false
        }
    }

    static func extract(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot,
        metric: ComparisonMetric,
        runLabel: String,
        units: UnitPreference
    ) -> ExtractedSeries {
        let origin = session.healthKitWorkout?.startDate ?? session.startDate
        let end = resolvedDurationSeconds(session: session, analysis: analysis, origin: origin)
        let resolvedPauses = WorkoutTelemetryFormatting.mergedPauseIntervals(for: session)
        let pauseRanges = resolvedPauses.compactMap { win -> ClosedRange<Double>? in
            let s = max(0, win.start.timeIntervalSince(origin))
            let e = min(end, win.end.timeIntervalSince(origin))
            return e - s >= 3 ? s...e : nil
        }

        let preferWatchHeart = metric == .heart
            && session.treadmillSession == nil
            && !(session.healthKitWorkout?.heartRateSamples.isEmpty ?? true)

        let trace = analysis.synchronizedTrace
        let readTrace = { (point: SynchronizedTracePoint) in metric.value(point, units: units) }
        let traceValues = preferWatchHeart ? [] : trace.compactMap(readTrace)

        if !traceValues.isEmpty {
            let totalDuration = max(1.0, trace.last?.elapsedSeconds ?? 0)
            let timed: [(pct: Double, reading: Double)?] = trace.map { point in
                guard let reading = readTrace(point) else { return nil }
                let pct = min(100, max(0, (point.elapsedSeconds / totalDuration) * 100.0))
                return (pct: pct, reading: reading)
            }
            let samples = buildSamples(fromSegments: splitOnNil(timed), runLabel: runLabel)
            let avg = traceValues.reduce(0, +) / Double(traceValues.count)
            return ExtractedSeries(samples: samples, values: traceValues, average: avg)
        }

        switch metric {
        case .heart:
            guard let watch = session.healthKitWorkout else {
                return ExtractedSeries(samples: [], values: [], average: nil)
            }
            let timed = watch.heartRateSamples.compactMap { sample -> (second: Double, reading: Double)? in
                guard sample.bpm.isFinite, sample.bpm > 0 else { return nil }
                let insidePause = resolvedPauses.contains { $0.start <= sample.timestamp && sample.timestamp < $0.end }
                guard !insidePause else { return nil }
                let sec = sample.timestamp.timeIntervalSince(origin)
                guard sec >= 0, sec <= end else { return nil }
                return (sec, sample.bpm)
            }.sorted { $0.second < $1.second }

            guard !timed.isEmpty else {
                return ExtractedSeries(samples: [], values: [], average: nil)
            }
            var spacings: [Double] = []
            if timed.count >= 2 {
                for i in 1..<timed.count {
                    let prev = timed[i - 1].second
                    let curr = timed[i].second
                    let crossesPause = pauseRanges.contains { $0.lowerBound < curr && $0.upperBound > prev }
                    let dt = curr - prev
                    if !crossesPause && dt > 0 && dt.isFinite { spacings.append(dt) }
                }
                spacings.sort()
            }
            let medianSpacing = spacings.isEmpty ? 15.0 : spacings[spacings.count / 2]
            let hrGap = min(90.0, max(40.0, medianSpacing * 3.0))
            let total = max(1.0, end)
            let segments = splitOnGap(timed, totalDuration: total, pauseRanges: pauseRanges, gapThreshold: hrGap)
            let values = timed.map(\.reading)
            let avg = values.reduce(0, +) / Double(values.count)
            return ExtractedSeries(
                samples: buildSamples(fromSegments: segments, runLabel: runLabel),
                values: values,
                average: avg
            )

        case .speed:
            let watchSpeed = WorkoutTelemetryFormatting.watchSpeedSamples(for: session, origin: origin, end: end)
            let timed = watchSpeed.points.map { point in
                (second: point.second, reading: RunLabFormatting.speedValue(metersPerSecond: point.speedMPS, units: units))
            }.sorted { $0.second < $1.second }

            guard !timed.isEmpty else {
                return ExtractedSeries(samples: [], values: [], average: nil)
            }
            let total = max(1.0, end)
            let segments = splitOnGap(timed, totalDuration: total, pauseRanges: pauseRanges, gapThreshold: watchSpeed.gapThreshold)
            let values = timed.map(\.reading)
            let avg = values.reduce(0, +) / Double(values.count)
            return ExtractedSeries(
                samples: buildSamples(fromSegments: segments, runLabel: runLabel),
                values: values,
                average: avg
            )

        case .grade:
            return ExtractedSeries(samples: [], values: [], average: nil)
        }
    }

    private static func resolvedDurationSeconds(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot,
        origin: Date
    ) -> Double {
        let traceEnd = analysis.synchronizedTrace.last?.elapsedSeconds ?? 0
        let watchEnd = (session.healthKitWorkout?.endDate ?? session.endDate).timeIntervalSince(origin)
        return max(1.0, traceEnd, watchEnd, session.activeDurationSeconds)
    }

    private static func splitOnNil(_ items: [(pct: Double, reading: Double)?]) -> [[(index: Int, pct: Double, reading: Double)]] {
        var segments: [[(index: Int, pct: Double, reading: Double)]] = []
        var current: [(index: Int, pct: Double, reading: Double)] = []
        for (index, item) in items.enumerated() {
            guard let item else {
                if !current.isEmpty {
                    segments.append(current)
                    current = []
                }
                continue
            }
            current.append((index: index, pct: item.pct, reading: item.reading))
        }
        if !current.isEmpty { segments.append(current) }
        return segments
    }

    private static func splitOnGap(
        _ items: [(second: Double, reading: Double)],
        totalDuration: Double,
        pauseRanges: [ClosedRange<Double>],
        gapThreshold: Double
    ) -> [[(index: Int, pct: Double, reading: Double)]] {
        var segments: [[(index: Int, pct: Double, reading: Double)]] = []
        var current: [(index: Int, pct: Double, reading: Double)] = []
        var previousSecond: Double?
        for (index, item) in items.enumerated() {
            if let prev = previousSecond, !current.isEmpty {
                let crossesPause = pauseRanges.contains { $0.lowerBound < item.second && $0.upperBound > prev }
                if crossesPause || item.second - prev > gapThreshold {
                    segments.append(current)
                    current = []
                }
            }
            let pct = min(100, max(0, (item.second / totalDuration) * 100.0))
            current.append((index: index, pct: pct, reading: item.reading))
            previousSecond = item.second
        }
        if !current.isEmpty { segments.append(current) }
        return segments
    }

    private static func buildSamples(
        fromSegments segments: [[(index: Int, pct: Double, reading: Double)]],
        runLabel: String
    ) -> [OverlaySample] {
        let maxTotalPoints = 220
        let totalValid = segments.reduce(0) { $0 + $1.count }
        let strideStep = max(1, Int(ceil(Double(totalValid) / Double(maxTotalPoints))))

        var output: [OverlaySample] = []
        for (segmentIndex, segment) in segments.enumerated() {
            let seriesKey = "\(runLabel)-\(segmentIndex)"
            if segment.count == 1, let only = segment.first {
                output.append(
                    OverlaySample(
                        id: "\(seriesKey)-\(only.index)",
                        runLabel: runLabel,
                        seriesKey: seriesKey,
                        elapsedPercent: only.pct,
                        reading: only.reading,
                        isSingleton: true
                    )
                )
                continue
            }

            for (offset, item) in segment.enumerated() {
                let isEndpoint = offset == 0 || offset == segment.count - 1
                if isEndpoint || offset % strideStep == 0 {
                    output.append(
                        OverlaySample(
                            id: "\(seriesKey)-\(item.index)",
                            runLabel: runLabel,
                            seriesKey: seriesKey,
                            elapsedPercent: item.pct,
                            reading: item.reading,
                            isSingleton: false
                        )
                    )
                }
            }
        }
        return output
    }
}

private struct ComparisonChart: View {
    let sessionA: MatchedRunSession
    let analysisA: WorkoutAnalysisSnapshot
    let sessionB: MatchedRunSession
    let analysisB: WorkoutAnalysisSnapshot
    let units: UnitPreference

    @State private var selection: ComparisonMetric = .heart

    var body: some View {
        let metrics = ComparisonMetric.allCases.filter { metric in
            ComparisonSeriesExtractor.hasData(session: sessionA, analysis: analysisA, metric: metric, units: units)
                && ComparisonSeriesExtractor.hasData(session: sessionB, analysis: analysisB, metric: metric, units: units)
        }

        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            if let first = metrics.first {
                let active = metrics.contains(selection) ? selection : first

                if metrics.count >= 2 {
                    Picker("Chart Metric", selection: Binding(get: { active }, set: { selection = $0 })) {
                        ForEach(metrics, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.large)
                }

                OverlayChartCard(
                    sessionA: sessionA,
                    analysisA: analysisA,
                    sessionB: sessionB,
                    analysisB: analysisB,
                    metric: active,
                    units: units
                )
                .id("\(sessionA.id)-\(sessionB.id)-\(active.rawValue)-\(units.rawValue)")
            } else {
                Text("No metrics in common.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(RunLabSpacing.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .runLabSurface()
            }
        }
    }
}

private struct OverlayChartCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let metric: ComparisonMetric
    private let unit: String
    private let averageA: Double?
    private let averageB: Double?
    private let samplesA: [OverlaySample]
    private let samplesB: [OverlaySample]
    private let combinedSamples: [OverlaySample]
    private let yDomain: ClosedRange<Double>
    private let accessibilitySummary: String

    @State private var selectedPercent: Double?
    @State private var isPinnedByTap = false

    init(
        sessionA: MatchedRunSession,
        analysisA: WorkoutAnalysisSnapshot,
        sessionB: MatchedRunSession,
        analysisB: WorkoutAnalysisSnapshot,
        metric: ComparisonMetric,
        units: UnitPreference
    ) {
        self.metric = metric
        let unit = metric.unit(units)
        self.unit = unit

        let seriesA = ComparisonSeriesExtractor.extract(
            session: sessionA,
            analysis: analysisA,
            metric: metric,
            runLabel: "Run A",
            units: units
        )
        let seriesB = ComparisonSeriesExtractor.extract(
            session: sessionB,
            analysis: analysisB,
            metric: metric,
            runLabel: "Run B",
            units: units
        )

        self.samplesA = seriesA.samples
        self.samplesB = seriesB.samples
        self.combinedSamples = seriesA.samples + seriesB.samples
        self.averageA = seriesA.average
        self.averageB = seriesB.average

        let avgAString = seriesA.average.map { Self.format($0, unit: unit) } ?? "unavailable"
        let avgBString = seriesB.average.map { Self.format($0, unit: unit) } ?? "unavailable"
        self.accessibilitySummary = "\(metric.rawValue) overlay chart. Run A average \(avgAString), Run B average \(avgBString)."

        let allValues = seriesA.values + seriesB.values
        if let low = allValues.min(), let high = allValues.max() {
            let pad = max(metric == .heart ? 3.0 : 1.0, (high - low) * 0.10)
            let lower = metric == .grade ? low - pad : max(0, low - pad)
            let upper = high + pad
            self.yDomain = lower...max(lower + 0.5, upper)
        } else {
            self.yDomain = 0...1
        }
    }

    private static func format(_ value: Double, unit: String) -> String {
        let number = String(format: unit == "bpm" ? "%.0f" : "%.1f", value)
        return unit == "%" ? "\(number)%" : "\(number) \(unit)"
    }

    private static func formatDelta(_ value: Double, unit: String) -> String {
        let threshold = unit == "bpm" ? 0.5 : 0.05
        if abs(value) < threshold {
            return unit == "%" ? "0.0%" : (unit == "bpm" ? "0 bpm" : "0.0 \(unit)")
        }
        let sign = value < 0 ? "−" : "+"
        let number = String(format: unit == "bpm" ? "%.0f" : "%.1f", abs(value))
        return unit == "%" ? "\(sign)\(number)%" : "\(sign)\(number) \(unit)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            HStack(alignment: .center) {
                Text(metric.rawValue)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: RunLabSpacing.xs)

                if !combinedSamples.isEmpty {
                    HStack(spacing: RunLabSpacing.md) {
                        if averageA != nil { legendSwatch(label: "A", color: RunLabTheme.speed) }
                        if averageB != nil { legendSwatch(label: "B", color: RunLabTheme.heartRate) }
                    }
                    .accessibilityHidden(true)
                }
            }

            if combinedSamples.isEmpty {
                Text("No samples available.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, RunLabSpacing.sm)
            } else {
                let pointA = selectedPercent.flatMap { Self.nearestSample(in: samplesA, to: $0) }
                let pointB = selectedPercent.flatMap { Self.nearestSample(in: samplesB, to: $0) }
                let rawA = selectedPercent != nil ? pointA?.reading : averageA
                let rawB = selectedPercent != nil ? pointB?.reading : averageB
                let delta = (rawA != nil && rawB != nil) ? (rawB! - rawA!) : nil

                let labelA = selectedPercent.map { String(format: "A · %.0f%%", $0) } ?? "A avg"
                let labelB = selectedPercent.map { String(format: "B · %.0f%%", $0) } ?? "B avg"
                let deltaLabel = selectedPercent != nil ? "Δ at point" : "B − A avg"

                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.sm))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: RunLabSpacing.sm))

                layout {
                    readoutCell(labelA, value: rawA.map { Self.format($0, unit: unit) } ?? "—", dot: RunLabTheme.speed)
                    readoutCell(labelB, value: rawB.map { Self.format($0, unit: unit) } ?? "—", dot: RunLabTheme.heartRate)
                    readoutCell(deltaLabel, value: delta.map { Self.formatDelta($0, unit: unit) } ?? "—", dot: nil)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    selectedPercent = nil
                    isPinnedByTap = false
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .topLeading)

                Chart {
                    ForEach(combinedSamples) { sample in
                        if sample.isSingleton {
                            PointMark(
                                x: .value("Progress (%)", sample.elapsedPercent),
                                y: .value(metric.rawValue, sample.reading)
                            )
                            .foregroundStyle(by: .value("Run", sample.runLabel))
                            .symbolSize(44)
                        } else {
                            LineMark(
                                x: .value("Progress (%)", sample.elapsedPercent),
                                y: .value(metric.rawValue, sample.reading),
                                series: .value("Segment", sample.seriesKey)
                            )
                            .foregroundStyle(by: .value("Run", sample.runLabel))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        }
                    }

                    if let pct = selectedPercent {
                        RuleMark(x: .value("Progress (%)", pct))
                            .foregroundStyle(Color.primary.opacity(0.35))
                            .lineStyle(StrokeStyle(lineWidth: 1.25))

                        if let a = pointA {
                            PointMark(x: .value("Progress (%)", a.elapsedPercent), y: .value(metric.rawValue, a.reading))
                                .foregroundStyle(RunLabTheme.speed.opacity(0.28))
                                .symbolSize(130)
                            PointMark(x: .value("Progress (%)", a.elapsedPercent), y: .value(metric.rawValue, a.reading))
                                .foregroundStyle(RunLabTheme.speed)
                                .symbolSize(48)
                        }

                        if let b = pointB {
                            PointMark(x: .value("Progress (%)", b.elapsedPercent), y: .value(metric.rawValue, b.reading))
                                .foregroundStyle(RunLabTheme.heartRate.opacity(0.28))
                                .symbolSize(130)
                            PointMark(x: .value("Progress (%)", b.elapsedPercent), y: .value(metric.rawValue, b.reading))
                                .foregroundStyle(RunLabTheme.heartRate)
                                .symbolSize(48)
                        }
                    }
                }
                .chartForegroundStyleScale([
                    "Run A": RunLabTheme.speed,
                    "Run B": RunLabTheme.heartRate
                ])
                .chartLegend(.hidden)
                .chartXScale(domain: 0.0...100.0, range: .plotDimension(padding: 4))
                .chartYScale(domain: yDomain)
                .chartXAxis {
                    AxisMarks(values: [0.0, 25, 50, 75, 100]) { value in
                        AxisValueLabel {
                            if let pct = value.as(Double.self) {
                                Text(String(format: "%.0f%%", pct))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                        AxisValueLabel {
                            if let reading = value.as(Double.self) {
                                Text(String(format: metric == .heart ? "%.0f" : "%.1f", reading))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        #if canImport(UIKit)
                        HoldScrubOverlay(
                            isInPlot: { locationX in
                                guard let plotFrame = proxy.plotFrame else { return false }
                                let frame = geo[plotFrame]
                                return (frame.minX...frame.maxX).contains(locationX)
                            },
                            onTap: { locationX in
                                guard let plotFrame = proxy.plotFrame else { return }
                                let frame = geo[plotFrame]
                                guard (frame.minX...frame.maxX).contains(locationX) else { return }
                                updateSelection(at: locationX - frame.origin.x, proxy: proxy, pinned: true)
                            },
                            onScrub: { locationX in
                                guard let plotFrame = proxy.plotFrame else { return }
                                let frame = geo[plotFrame]
                                let clampedX = min(frame.maxX, max(frame.minX, locationX))
                                updateSelection(at: clampedX - frame.origin.x, proxy: proxy, pinned: false)
                            },
                            onEnd: {
                                if !isPinnedByTap {
                                    selectedPercent = nil
                                }
                            }
                        )
                        #else
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { location in
                                guard let plotFrame = proxy.plotFrame else { return }
                                let frame = geo[plotFrame]
                                guard (frame.minX...frame.maxX).contains(location.x) else { return }
                                updateSelection(at: location.x - frame.origin.x, proxy: proxy, pinned: true)
                            }
                            .gesture(
                                LongPressGesture(minimumDuration: 0.14)
                                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                                    .onChanged { value in
                                        guard case let .second(true, drag) = value,
                                              let location = drag?.location,
                                              let plotFrame = proxy.plotFrame else { return }
                                        let frame = geo[plotFrame]
                                        guard (frame.minX...frame.maxX).contains(location.x) else { return }
                                        updateSelection(at: location.x - frame.origin.x, proxy: proxy, pinned: false)
                                    }
                                    .onEnded { _ in
                                        if !isPinnedByTap {
                                            selectedPercent = nil
                                        }
                                    }
                            )
                        #endif
                    }
                }
                .sensoryFeedback(.selection, trigger: selectedPercent.map { Int($0.rounded()) }) { _, new in new != nil }
                .frame(height: 204)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilitySummary)
                .accessibilityValue(comparisonValue(rawA, rawB))
                .accessibilityAdjustableAction { direction in
                    let start = selectedPercent ?? (direction == .increment ? 0 : 100)
                    selectedPercent = min(100, max(0, start + (direction == .increment ? 1 : -1)))
                    isPinnedByTap = true
                }
                .accessibilityAction(named: "Show averages") {
                    selectedPercent = nil
                    isPinnedByTap = false
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func comparisonValue(_ a: Double?, _ b: Double?) -> String {
        guard let selectedPercent else { return "" }
        let first = a.map { Self.format($0, unit: unit) } ?? "No data"
        let second = b.map { Self.format($0, unit: unit) } ?? "No data"
        return "\(Int(selectedPercent.rounded())) percent. A \(first), B \(second)"
    }

    private func updateSelection(at x: CGFloat, proxy: ChartProxy, pinned: Bool) {
        guard let pct = proxy.value(atX: x, as: Double.self) else { return }
        let clamped = min(100, max(0, pct))
        if pinned {
            if isPinnedByTap, let current = selectedPercent, abs(current - clamped) < 5.0 {
                selectedPercent = nil
                isPinnedByTap = false
            } else {
                selectedPercent = clamped
                isPinnedByTap = true
            }
        } else {
            if let current = selectedPercent, abs(current - clamped) < 0.1 {
                if isPinnedByTap {
                    isPinnedByTap = false
                }
                return
            }
            isPinnedByTap = false
            selectedPercent = clamped
        }
    }

    private func readoutCell(_ label: String, value: String, dot: Color?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if let dot {
                    Circle()
                        .fill(dot)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text(value)
                .font(.subheadline.weight(.bold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(value == "—" ? Color.secondary : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func legendSwatch(label: String, color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(color)
                .frame(width: 14, height: 3)
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private static func nearestSample(
        in samples: [OverlaySample],
        to percent: Double
    ) -> OverlaySample? {
        guard !samples.isEmpty else { return nil }
        guard let candidate = samples.min(by: { abs($0.elapsedPercent - percent) < abs($1.elapsedPercent - percent) }),
              abs(candidate.elapsedPercent - percent) <= 4.0
        else {
            return nil
        }
        return candidate
    }
}
