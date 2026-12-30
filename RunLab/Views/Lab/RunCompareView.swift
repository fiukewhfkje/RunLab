import Charts
import RunLabCore
import SwiftUI

struct RunCompareView: View {
    @Bindable var appStore: RunLabAppStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var sessionAID: UUID?
    @State private var sessionBID: UUID?

    init(appStore: RunLabAppStore) {
        self.appStore = appStore
        let sessions = appStore.activeSessions
        _sessionAID = State(initialValue: sessions.first?.id)
        _sessionBID = State(initialValue: sessions.dropFirst().first?.id)
    }

    private var sessions: [MatchedRunSession] {
        appStore.activeSessions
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
                VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
                    if sessions.count < 2 {
                        emptyStateCard
                    } else if let sessionA = resolvedSessionA, let sessionB = resolvedSessionB {
                        runPickerCard(sessionA: sessionA, sessionB: sessionB)

                        if let payload = comparisonPayload {
                            if sessionA.id == sessionB.id {
                                sameRunNotice
                            }

                            if !payload.result.headlines.isEmpty {
                                headlinesCard(payload.result.headlines)
                            }

                            HeartRateOverlayChartCard(
                                analysisA: payload.analysisA,
                                analysisB: payload.analysisB
                            )

                            comparisonRowsCard(payload.result.rows)
                        } else {
                            loadingCard
                        }
                    }
                }
                .padding(.horizontal, RunLabSpacing.lg)
                .padding(.vertical, RunLabSpacing.md)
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
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
            }
            .onAppear {
                normalizeSelections()
            }
        }
    }

    private func normalizeSelections() {
        guard sessions.count >= 2 else { return }
        if sessionAID == nil || !sessions.contains(where: { $0.id == sessionAID }) {
            sessionAID = sessions[0].id
        }
        if sessionBID == nil || !sessions.contains(where: { $0.id == sessionBID }) {
            sessionBID = sessions.first(where: { $0.id != sessionAID })?.id ?? sessions[1].id
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: RunLabSpacing.md) {
            Image(systemName: "arrow.left.arrow.right")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("Need Two Runs to Compare")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)

            Text("Record another Bluetooth FTMS treadmill session, sync Apple Health, or turn on Demo Mode to compare heart rate curves and metrics side by side.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(RunLabSpacing.xl)
        .frame(maxWidth: .infinity)
        .runLabSurface()
    }

    private var loadingCard: some View {
        HStack(spacing: RunLabSpacing.sm) {
            ProgressView()
                .controlSize(.small)
            Text("Preparing workout analyses…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private var sameRunNotice: some View {
        HStack(alignment: .top, spacing: RunLabSpacing.sm) {
            Image(systemName: "info.circle")
                .font(.footnote)
                .foregroundStyle(RunLabTheme.warning)
                .padding(.top, 2)
                .accessibilityHidden(true)

            Text("Run A and Run B point to the same session. Choose two different runs to inspect meaningful deltas.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(RunLabSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RunLabTheme.surfaceElevated,
            in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
        )
    }

    private func runPickerCard(sessionA: MatchedRunSession, sessionB: MatchedRunSession) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            pickerRow(
                label: "Run A",
                tint: RunLabTheme.speed,
                selection: Binding(
                    get: { sessionAID ?? sessionA.id },
                    set: { sessionAID = $0 }
                ),
                selectedSession: sessionA
            )

            Divider()
                .padding(.vertical, RunLabSpacing.xs)

            pickerRow(
                label: "Run B",
                tint: RunLabTheme.heartRate,
                selection: Binding(
                    get: { sessionBID ?? sessionB.id },
                    set: { sessionBID = $0 }
                ),
                selectedSession: sessionB
            )

            Divider()
                .padding(.vertical, RunLabSpacing.xs)

            Button {
                let currentA = sessionAID ?? sessionA.id
                let currentB = sessionBID ?? sessionB.id
                sessionAID = currentB
                sessionBID = currentA
            } label: {
                Label("Swap Run A and Run B", systemImage: "arrow.up.arrow.down")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(RunLabTheme.tint)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(sessionA.id == sessionB.id)
        }
        .padding(.horizontal, RunLabSpacing.lg)
        .padding(.vertical, RunLabSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func pickerRow(
        label: String,
        tint: Color,
        selection: Binding<UUID>,
        selectedSession: MatchedRunSession
    ) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    runLabelBadge(label: label, tint: tint)
                    pickerMenu(label: label, selection: selection, selectedSession: selectedSession)
                }
            } else {
                HStack(alignment: .center, spacing: RunLabSpacing.md) {
                    runLabelBadge(label: label, tint: tint)
                    Spacer(minLength: RunLabSpacing.xs)
                    pickerMenu(label: label, selection: selection, selectedSession: selectedSession)
                }
            }
        }
        .frame(minHeight: 44)
    }

    private func runLabelBadge(label: String, tint: Color) -> some View {
        HStack(spacing: RunLabSpacing.sm) {
            Circle()
                .fill(tint)
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)

            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        }
    }

    private func pickerMenu(
        label: String,
        selection: Binding<UUID>,
        selectedSession: MatchedRunSession
    ) -> some View {
        Picker(label, selection: selection) {
            ForEach(sessions) { session in
                Text(sessionDisplayLabel(session))
                    .tag(session.id)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(minHeight: 44)
        .accessibilityLabel("Select \(label)")
        .accessibilityValue(sessionDisplayLabel(selectedSession))
    }

    private func sessionDisplayLabel(_ session: MatchedRunSession) -> String {
        let dateText = session.startDate.formatted(date: .abbreviated, time: .omitted)
        return "\(session.title) · \(dateText)"
    }

    private func headlinesCard(_ headlines: [String]) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            Text("Summary")
                .font(.headline)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)

            ForEach(Array(headlines.enumerated()), id: \.offset) { _, headline in
                HStack(alignment: .top, spacing: RunLabSpacing.sm) {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RunLabTheme.tint)
                        .padding(.top, 3)
                        .accessibilityHidden(true)

                    Text(headline)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func comparisonRowsCard(_ rows: [RunMetricDelta]) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Metric Comparison")
                .font(.headline)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)

            if !dynamicTypeSize.isAccessibilitySize {
                HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                    Text("Metric")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Run A")
                        .foregroundStyle(RunLabTheme.speed)
                        .frame(minWidth: 58, alignment: .trailing)
                    Text("Run B")
                        .foregroundStyle(RunLabTheme.heartRate)
                        .frame(minWidth: 58, alignment: .trailing)
                    Text("Delta")
                        .frame(minWidth: 58, alignment: .trailing)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

                Divider()
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    metricDeltaRow(row)

                    if index < rows.count - 1 {
                        Divider()
                            .padding(.vertical, RunLabSpacing.sm)
                    }
                }
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func metricDeltaRow(_ row: RunMetricDelta) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    Text(row.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    ProvenanceBadge(provenance: row.provenance, compact: true)

                    labeledValueLine(title: "Run A", value: row.runAFormatted, tint: RunLabTheme.speed)
                    labeledValueLine(title: "Run B", value: row.runBFormatted, tint: RunLabTheme.heartRate)
                    labeledValueLine(title: "Delta", value: row.deltaFormatted, tint: .primary)
                }
            } else {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: RunLabSpacing.sm) {
                        Text(row.label)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Text(row.runAFormatted)
                            .font(.footnote.weight(.medium).monospacedDigit())
                            .foregroundStyle(RunLabTheme.speed)
                            .frame(minWidth: 58, alignment: .trailing)

                        Text(row.runBFormatted)
                            .font(.footnote.weight(.medium).monospacedDigit())
                            .foregroundStyle(RunLabTheme.heartRate)
                            .frame(minWidth: 58, alignment: .trailing)

                        Text(row.deltaFormatted)
                            .font(.footnote.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .frame(minWidth: 58, alignment: .trailing)
                    }

                    ProvenanceBadge(provenance: row.provenance, compact: true)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(row.label). Run A \(row.runAFormatted). Run B \(row.runBFormatted). Delta \(row.deltaFormatted). Source: \(row.provenance.displayName)."
        )
    }

    private func labeledValueLine(title: String, value: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: RunLabSpacing.xs)
            Text(value)
                .font(.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
        }
    }
}

private struct OverlayHeartRateSample: Identifiable {
    let id: String
    let runLabel: String
    let seriesKey: String
    let elapsedPercent: Double
    let bpm: Double
    let isSingleton: Bool
}

private struct HeartRateOverlayChartCard: View {
    let analysisA: WorkoutAnalysisSnapshot
    let analysisB: WorkoutAnalysisSnapshot

    private let samplesA: [OverlayHeartRateSample]
    private let samplesB: [OverlayHeartRateSample]
    private let combinedSamples: [OverlayHeartRateSample]
    private let yDomain: ClosedRange<Double>

    init(analysisA: WorkoutAnalysisSnapshot, analysisB: WorkoutAnalysisSnapshot) {
        self.analysisA = analysisA
        self.analysisB = analysisB
        let builtA = Self.buildSamples(from: analysisA.synchronizedTrace, runLabel: "Run A")
        let builtB = Self.buildSamples(from: analysisB.synchronizedTrace, runLabel: "Run B")
        self.samplesA = builtA
        self.samplesB = builtB
        let combined = builtA + builtB
        self.combinedSamples = combined

        let values = combined.map(\.bpm)
        if let rawMin = values.min(), let rawMax = values.max() {
            let span = max(0, rawMax - rawMin)
            let minSpan = 20.0
            if span >= minSpan {
                let pad = span * 0.1
                self.yDomain = max(30, rawMin - pad)...(rawMax + pad)
            } else {
                let center = (rawMin + rawMax) / 2.0
                self.yDomain = max(30, center - minSpan / 2.0)...(center + minSpan / 2.0)
            }
        } else {
            self.yDomain = 90...190
        }
    }

    private var accessibilitySummary: String {
        var parts: [String] = ["Heart rate versus elapsed percent overlay chart."]
        parts.append(summarySentence(label: "Run A", samples: samplesA))
        parts.append(summarySentence(label: "Run B", samples: samplesB))
        return parts.joined(separator: " ")
    }

    private func summarySentence(label: String, samples: [OverlayHeartRateSample]) -> String {
        guard !samples.isEmpty else {
            return "\(label) has no heart rate trace."
        }
        let bpms = samples.map(\.bpm)
        let avg = bpms.reduce(0, +) / Double(bpms.count)
        let minVal = bpms.min() ?? avg
        let maxVal = bpms.max() ?? avg
        return String(
            format: "%@ average %.0f beats per minute, range %.0f to %.0f beats per minute.",
            label,
            avg,
            minVal,
            maxVal
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Heart Rate Overlay")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)

                Text("Normalized to elapsed percent · telemetry gaps omitted")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if combinedSamples.isEmpty {
                Text("Heart rate telemetry is unavailable for the selected runs.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, RunLabSpacing.sm)
            } else {
                HStack(spacing: RunLabSpacing.md) {
                    legendSwatch(label: "Run A", color: RunLabTheme.speed)
                    legendSwatch(label: "Run B", color: RunLabTheme.heartRate)
                }
                .accessibilityHidden(true)

                Chart {
                    ForEach(combinedSamples) { sample in
                        if sample.isSingleton {
                            PointMark(
                                x: .value("Elapsed (%)", sample.elapsedPercent),
                                y: .value("Heart Rate (bpm)", sample.bpm)
                            )
                            .foregroundStyle(by: .value("Run", sample.runLabel))
                            .symbolSize(24)
                        } else {
                            LineMark(
                                x: .value("Elapsed (%)", sample.elapsedPercent),
                                y: .value("Heart Rate (bpm)", sample.bpm),
                                series: .value("Segment", sample.seriesKey)
                            )
                            .foregroundStyle(by: .value("Run", sample.runLabel))
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        }
                    }
                }
                .chartForegroundStyleScale([
                    "Run A": RunLabTheme.speed,
                    "Run B": RunLabTheme.heartRate
                ])
                .chartLegend(.hidden)
                .chartXScale(domain: 0...100)
                .chartYScale(domain: yDomain)
                .chartXAxisLabel("Elapsed (%)")
                .chartYAxisLabel("bpm")
                .chartXAxis {
                    AxisMarks(values: [0, 25, 50, 75, 100]) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let pct = value.as(Double.self) {
                                Text(String(format: "%.0f%%", pct))
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let bpm = value.as(Double.self) {
                                Text(String(format: "%.0f", bpm))
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .frame(height: 220)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilitySummary)
            }
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func legendSwatch(label: String, color: Color) -> some View {
        HStack(spacing: RunLabSpacing.xs) {
            Capsule()
                .fill(color)
                .frame(width: 16, height: 3)
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }

    private static func buildSamples(from trace: [SynchronizedTracePoint], runLabel: String) -> [OverlayHeartRateSample] {
        guard !trace.isEmpty else { return [] }
        let totalDuration = max(1.0, trace.last?.elapsedSeconds ?? 0)

        var segments: [[(index: Int, pct: Double, bpm: Double)]] = []
        var current: [(index: Int, pct: Double, bpm: Double)] = []

        for (index, point) in trace.enumerated() {
            guard !point.isGap, let bpm = point.heartRateBPM, bpm.isFinite else {
                if !current.isEmpty {
                    segments.append(current)
                    current = []
                }
                continue
            }
            let pct = min(100, max(0, (point.elapsedSeconds / totalDuration) * 100.0))
            current.append((index: index, pct: pct, bpm: bpm))
        }
        if !current.isEmpty {
            segments.append(current)
        }

        let maxTotalPoints = 220
        let totalValid = segments.reduce(0) { $0 + $1.count }
        let strideStep = max(1, Int(ceil(Double(totalValid) / Double(maxTotalPoints))))

        var output: [OverlayHeartRateSample] = []
        for (segmentIndex, segment) in segments.enumerated() {
            let seriesKey = "\(runLabel)-\(segmentIndex)"
            if segment.count == 1, let only = segment.first {
                output.append(
                    OverlayHeartRateSample(
                        id: "\(seriesKey)-\(only.index)",
                        runLabel: runLabel,
                        seriesKey: seriesKey,
                        elapsedPercent: only.pct,
                        bpm: only.bpm,
                        isSingleton: true
                    )
                )
                continue
            }

            for (offset, item) in segment.enumerated() {
                let isEndpoint = offset == 0 || offset == segment.count - 1
                if isEndpoint || offset % strideStep == 0 {
                    output.append(
                        OverlayHeartRateSample(
                            id: "\(seriesKey)-\(item.index)",
                            runLabel: runLabel,
                            seriesKey: seriesKey,
                            elapsedPercent: item.pct,
                            bpm: item.bpm,
                            isSingleton: false
                        )
                    )
                }
            }
        }
        return output
    }
}
