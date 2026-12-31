import Charts
import RunLabCore
import SwiftUI

struct RunCompareView: View {
    @Bindable var appStore: RunLabAppStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var sessionAID: UUID?
    @State private var sessionBID: UUID?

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
                        runPickerCard(sessionA: sessionA, sessionB: sessionB)

                        if sessionA.id == sessionB.id {
                            Text("Choose two different runs.")
                        } else if let payload = comparisonPayload {
                            ComparisonChart(
                                analysisA: payload.analysisA,
                                analysisB: payload.analysisB,
                                units: units
                            )

                            let hiddenIDs: Set<String> = ["efficiency", "cardiac_drift", "device_disagreement"]
                            comparisonRowsCard(payload.result.rows.filter { !hiddenIDs.contains($0.id) })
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

    private var emptyStateCard: some View {
        Text("Add two runs to compare them.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(RunLabSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
    }

    private var loadingCard: some View {
        HStack(spacing: RunLabSpacing.md) {
            ProgressView()
                .controlSize(.small)
            Text("Analyzing…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(RunLabSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func runPickerCard(sessionA: MatchedRunSession, sessionB: MatchedRunSession) -> some View {
        HStack(alignment: .center, spacing: RunLabSpacing.md) {
            VStack(alignment: .leading, spacing: 0) {
                pickerRow(
                    label: "A",
                    accessibilityName: "Run A",
                    tint: RunLabTheme.speed,
                    selection: Binding(
                        get: { sessionAID ?? sessionA.id },
                        set: { newID in
                            let currentA = sessionAID ?? sessionA.id
                            let currentB = sessionBID ?? sessionB.id
                            guard newID != currentA else { return }
                            if newID == currentB {
                                sessionAID = currentB
                                sessionBID = currentA
                            } else {
                                sessionAID = newID
                            }
                        }
                    ),
                    selectedSession: sessionA
                )

                Divider()
                    .padding(.vertical, RunLabSpacing.xs)

                pickerRow(
                    label: "B",
                    accessibilityName: "Run B",
                    tint: RunLabTheme.heartRate,
                    selection: Binding(
                        get: { sessionBID ?? sessionB.id },
                        set: { newID in
                            let currentA = sessionAID ?? sessionA.id
                            let currentB = sessionBID ?? sessionB.id
                            guard newID != currentB else { return }
                            if newID == currentA {
                                sessionBID = currentA
                                sessionAID = currentB
                            } else {
                                sessionBID = newID
                            }
                        }
                    ),
                    selectedSession: sessionB
                )
            }

            Button {
                let currentA = sessionAID ?? sessionA.id
                let currentB = sessionBID ?? sessionB.id
                sessionAID = currentB
                sessionBID = currentA
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RunLabTheme.tint)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(sessionA.id == sessionB.id)
            .accessibilityLabel("Swap runs")
        }
        .padding(.leading, RunLabSpacing.lg)
        .padding(.trailing, RunLabSpacing.xs)
        .padding(.vertical, RunLabSpacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .runLabSurface()
    }

    private func pickerRow(
        label: String,
        accessibilityName: String,
        tint: Color,
        selection: Binding<UUID>,
        selectedSession: MatchedRunSession
    ) -> some View {
        HStack(alignment: .center, spacing: RunLabSpacing.md) {
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            Text(label)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)

            Spacer(minLength: RunLabSpacing.xs)

            Picker(accessibilityName, selection: selection) {
                ForEach(sessions) { session in
                    Text(sessionDisplayLabel(session))
                        .tag(session.id)
                }
            }
            .pickerStyle(.menu)
            .fontDesign(.rounded)
            .monospacedDigit()
            .labelsHidden()
            .frame(minHeight: 44)
            .accessibilityLabel("Select \(accessibilityName)")
            .accessibilityValue(sessionDisplayLabel(selectedSession))
        }
    }

    private func sessionDisplayLabel(_ session: MatchedRunSession) -> String {
        let date = session.startDate.formatted(.dateTime.month(.abbreviated).day())
        if let distance = session.primaryDistanceMeters, distance.value.isFinite, distance.value > 0 {
            return "\(RunLabFormatting.formatDistance(meters: distance.value, units: units)) · \(date)"
        }
        return "\(session.displayTitle) · \(date)"
    }

    private func comparisonRowsCard(_ rows: [RunMetricDelta]) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text("Metrics").font(.headline).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                if !dynamicTypeSize.isAccessibilitySize {
                    Grid(alignment: .trailing, horizontalSpacing: RunLabSpacing.sm, verticalSpacing: RunLabSpacing.sm) {
                        GridRow {
                            Text("Metric").gridColumnAlignment(.leading)
                            Text("A").foregroundStyle(RunLabTheme.speed)
                            Text("B").foregroundStyle(RunLabTheme.heartRate)
                            Text("B − A")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)

                        ForEach(rows) { row in
                            Divider().gridCellUnsizedAxes(.horizontal)
                            GridRow(alignment: .firstTextBaseline) {
                                Text(row.label)
                                Text(row.runAFormatted).foregroundStyle(RunLabTheme.speed)
                                Text(row.runBFormatted).foregroundStyle(RunLabTheme.heartRate)
                                Text(row.deltaFormatted).bold()
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(metricDescription(row))
                        }
                    }
                    .font(.footnote.monospacedDigit())
                    .fontDesign(.rounded)

                    Grid(alignment: .leading, horizontalSpacing: RunLabSpacing.md, verticalSpacing: RunLabSpacing.sm) {
                        GridRow {
                            Text("Run A").foregroundStyle(RunLabTheme.speed)
                            Text("Run B").foregroundStyle(RunLabTheme.heartRate)
                            Text("B − A")
                        }
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                        ForEach(rows) { row in
                            Divider().gridCellUnsizedAxes(.horizontal)
                            GridRow {
                                Text(row.label).font(.subheadline.weight(.semibold))
                                    .gridCellColumns(3)
                                    .accessibilityHidden(true)
                            }
                            GridRow(alignment: .firstTextBaseline) {
                                Text(row.runAFormatted).foregroundStyle(RunLabTheme.speed)
                                Text(row.runBFormatted).foregroundStyle(RunLabTheme.heartRate)
                                Text(row.deltaFormatted).bold()
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(metricDescription(row))
                        }
                    }
                    .font(.footnote.monospacedDigit())
                    .fontDesign(.rounded)
                }
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Divider() }
                        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                            Text(row.label).font(.subheadline.weight(.semibold))
                            labeledValueLine(title: "Run A", value: row.runAFormatted, tint: RunLabTheme.speed)
                            labeledValueLine(title: "Run B", value: row.runBFormatted, tint: RunLabTheme.heartRate)
                            labeledValueLine(title: "B − A", value: row.deltaFormatted, tint: .primary)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(metricDescription(row))
                    }
                }
            }
            .padding(RunLabSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
        }
    }

    private func metricDescription(_ row: RunMetricDelta) -> String {
        "\(row.label). Run A \(row.runAFormatted). Run B \(row.runBFormatted). B minus A \(row.deltaFormatted). Source: \(row.provenance.displayName)."
    }

    private func labeledValueLine(title: String, value: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: RunLabSpacing.xs)
            Text(value)
                .font(.footnote.weight(.semibold).monospacedDigit())
                .fontDesign(.rounded)
                .foregroundStyle(tint)
        }
    }
}


private enum ComparisonMetric: String, CaseIterable {
    case heart = "Heart Rate", speed = "Speed", grade = "Grade"

    func value(_ point: SynchronizedTracePoint, units: UnitPreference) -> Double? {
        guard !point.isGap else { return nil }
        switch self {
        case .heart:
            guard let hr = point.heartRateBPM, hr.isFinite, hr > 0 else { return nil }
            return hr
        case .speed:
            guard let speed = point.speedMetersPerSecond, speed.isFinite, speed >= 0 else { return nil }
            return speed * (units == .imperial ? 3600 / 1609.344 : 3.6)
        case .grade:
            guard let grade = point.inclinePercent, grade.isFinite else { return nil }
            return grade
        }
    }

    func unit(_ units: UnitPreference) -> String {
        switch self {
        case .heart: "bpm"
        case .speed: units == .imperial ? "mph" : "km/h"
        case .grade: "%"
        }
    }
}

private struct ComparisonChart: View {
    let analysisA: WorkoutAnalysisSnapshot
    let analysisB: WorkoutAnalysisSnapshot
    let units: UnitPreference
    @State private var selection = ComparisonMetric.heart

    var body: some View {
        let metrics = ComparisonMetric.allCases.filter { metric in
            analysisA.synchronizedTrace.contains { metric.value($0, units: units) != nil }
                && analysisB.synchronizedTrace.contains { metric.value($0, units: units) != nil }
        }
        if let first = metrics.first {
            let active = metrics.contains(selection) ? selection : first
            if metrics.count > 1 {
                Picker("Compare", selection: Binding(get: { active }, set: { selection = $0 })) {
                    ForEach(metrics, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            OverlayChartCard(analysisA: analysisA, analysisB: analysisB, metric: active, units: units)
                .id(active)
        } else {
            Text("These runs have no chart data in common.").foregroundStyle(.secondary)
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

private struct OverlayChartCard: View {
    private let accessibilitySummary: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let averageA: String?
    private let averageB: String?
    private let latestA: String?
    private let latestB: String?
    private let samplesA: [OverlaySample]
    private let samplesB: [OverlaySample]
    private let combinedSamples: [OverlaySample]
    private let yDomain: ClosedRange<Double>
    @State private var selectedPercent: Double?

    private let metric: ComparisonMetric
    private let unit: String

    init(analysisA: WorkoutAnalysisSnapshot, analysisB: WorkoutAnalysisSnapshot, metric: ComparisonMetric, units: UnitPreference) {
        self.metric = metric
        let unit = metric.unit(units)
        self.unit = unit
        let read = { (point: SynchronizedTracePoint) in metric.value(point, units: units) }
        let valuesA = analysisA.synchronizedTrace.compactMap(read)
        let valuesB = analysisB.synchronizedTrace.compactMap(read)
        func average(_ values: [Double]) -> String? {
            guard !values.isEmpty else { return nil }
            return Self.format(values.reduce(0, +) / Double(values.count), unit: unit)
        }
        let a = average(valuesA)
        let b = average(valuesB)
        averageA = a
        averageB = b
        accessibilitySummary = "\(metric.rawValue) sample averages. A \(a ?? "unavailable"), B \(b ?? "unavailable")"
        let builtA = Self.buildSamples(from: analysisA.synchronizedTrace, runLabel: "Run A", read: read)
        let builtB = Self.buildSamples(from: analysisB.synchronizedTrace, runLabel: "Run B", read: read)
        samplesA = builtA
        samplesB = builtB
        latestA = builtA.last?.id
        latestB = builtB.last?.id
        let combined = builtA + builtB
        self.combinedSamples = combined

        let values = valuesA + valuesB
        if let rawMin = values.min(), let rawMax = values.max() {
            let span = max(0, rawMax - rawMin)
            let center = (rawMin + rawMax) / 2
            let radius = max(metric == .heart ? 10 : 1, span * 0.6)
            let lower = metric == .grade ? center - radius : max(0, center - radius)
            yDomain = lower...(center + radius)
        } else {
            yDomain = 0...1
        }
    }

    private static func format(_ value: Double, unit: String) -> String {
        String(format: unit == "bpm" ? "%.0f %@" : "%.1f %@", value, unit)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            HStack(alignment: .firstTextBaseline) {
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

            VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                if combinedSamples.isEmpty {
                    Text("No samples.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, RunLabSpacing.sm)
                } else {
                    let pointA = selectedPercent.flatMap { Self.nearestSample(in: samplesA, to: $0) }
                    let pointB = selectedPercent.flatMap { Self.nearestSample(in: samplesB, to: $0) }
                    let labelA = selectedPercent.map { String(format: "A · %.0f%%", $0) } ?? "A avg"
                    let labelB = selectedPercent.map { String(format: "B · %.0f%%", $0) } ?? "B avg"
                    let valueA = selectedPercent != nil ? (pointA.map { Self.format($0.reading, unit: unit) } ?? "—") : (averageA ?? "—")
                    let valueB = selectedPercent != nil ? (pointB.map { Self.format($0.reading, unit: unit) } ?? "—") : (averageB ?? "—")

                    HStack(alignment: .top) {
                        let layout = dynamicTypeSize >= .xxLarge
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.md))
                            : AnyLayout(HStackLayout(spacing: RunLabSpacing.sm))
                        layout {
                            metricReadout(labelA, value: valueA, color: RunLabTheme.speed)
                            metricReadout(labelB, value: valueB, color: RunLabTheme.heartRate)
                        }
                        Button {
                            selectedPercent = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear selection")
                        .opacity(selectedPercent == nil ? 0 : 1)
                        .disabled(selectedPercent == nil)
                        .accessibilityHidden(selectedPercent == nil)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)

                    Chart {
                        ForEach(combinedSamples) { sample in
                            if sample.runLabel == "Run A" && !sample.isSingleton {
                                AreaMark(
                                    x: .value("Elapsed (%)", sample.elapsedPercent),
                                    yStart: .value(metric.rawValue, yDomain.lowerBound),
                                    yEnd: .value(metric.rawValue, sample.reading),
                                    series: .value("Segment", sample.seriesKey)
                                )
                                .interpolationMethod(.linear)
                                .foregroundStyle(LinearGradient(
                                    colors: [RunLabTheme.speed.opacity(0.26), RunLabTheme.speed.opacity(0)],
                                    startPoint: .top, endPoint: .bottom
                                ))
                            }
                            if sample.isSingleton || (selectedPercent == nil && (sample.id == latestA || sample.id == latestB)) {
                                PointMark(
                                    x: .value("Elapsed (%)", sample.elapsedPercent),
                                    y: .value(metric.rawValue, sample.reading)
                                )
                                .foregroundStyle(by: .value("Run", sample.runLabel))
                                .symbolSize(48)
                            }
                            if !sample.isSingleton {
                                LineMark(
                                    x: .value("Elapsed (%)", sample.elapsedPercent),
                                    y: .value(metric.rawValue, sample.reading),
                                    series: .value("Segment", sample.seriesKey)
                                )
                                .foregroundStyle(by: .value("Run", sample.runLabel))
                                .interpolationMethod(.linear)
                                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: sample.runLabel == "Run B" ? [6, 4] : []))
                            }
                        }
                        if let pct = selectedPercent {
                            RuleMark(x: .value("Elapsed (%)", pct))
                                .foregroundStyle(Color.primary.opacity(0.4))
                                .lineStyle(StrokeStyle(lineWidth: 1.25))
                            if let a = pointA {
                                PointMark(x: .value("Elapsed (%)", a.elapsedPercent), y: .value(metric.rawValue, a.reading))
                                    .foregroundStyle(RunLabTheme.speed.opacity(0.28))
                                    .symbolSize(130)
                                PointMark(x: .value("Elapsed (%)", a.elapsedPercent), y: .value(metric.rawValue, a.reading))
                                    .foregroundStyle(RunLabTheme.speed)
                                    .symbolSize(48)
                            }
                            if let b = pointB {
                                PointMark(x: .value("Elapsed (%)", b.elapsedPercent), y: .value(metric.rawValue, b.reading))
                                    .foregroundStyle(RunLabTheme.heartRate.opacity(0.28))
                                    .symbolSize(130)
                                PointMark(x: .value("Elapsed (%)", b.elapsedPercent), y: .value(metric.rawValue, b.reading))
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
                    .chartXScale(domain: 0.0...100.0, range: .plotDimension(padding: 5))
                    .chartYScale(domain: yDomain)
                    .chartXAxisLabel("Elapsed time (%)")
                    .chartYAxisLabel(unit)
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
                        AxisMarks(values: .automatic(desiredCount: 4)) { value in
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
                    .chartGesture { proxy in
                        SpatialTapGesture()
                            .onEnded { tap in
                                updateSelection(at: tap.location.x, proxy: proxy, toggleIfClose: true)
                            }
                            .exclusively(
                                before: LongPressGesture(minimumDuration: 0.20)
                                    .sequenced(before: DragGesture(minimumDistance: 0))
                                    .onChanged { value in
                                        guard case let .second(true, drag?) = value else { return }
                                        updateSelection(at: drag.location.x, proxy: proxy, toggleIfClose: false)
                                    }
                            )
                    }
                    .sensoryFeedback(.selection, trigger: selectedPercent.map { Int($0.rounded()) }) { _, new in new != nil }
                    .frame(height: 184)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(accessibilitySummary)
                }
            }
            .padding(RunLabSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
        }
    }

    private func updateSelection(at x: CGFloat, proxy: ChartProxy, toggleIfClose: Bool) {
        guard let pct = proxy.value(atX: x, as: Double.self) else { return }
        let clamped = min(100, max(0, pct))
        if toggleIfClose, let current = selectedPercent, abs(current - clamped) < 4 {
            selectedPercent = nil
        } else if let current = selectedPercent, abs(current - clamped) < 0.1 {
            return
        } else {
            selectedPercent = clamped
        }
    }

    private func metricReadout(_ label: String, value: String, color: Color) -> some View {
        LabReadout(label, value: value)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .minimumScaleFactor(0.75)
            .lineLimit(1, reservesSpace: true)
    }

    private func legendSwatch(label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1))
                path.addLine(to: CGPoint(x: 26, y: 1))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: label == "B" ? [6, 4] : []))
            .frame(width: 26, height: 2)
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
        let candidate = samples.min { abs($0.elapsedPercent - percent) < abs($1.elapsedPercent - percent) }
        guard let candidate, abs(candidate.elapsedPercent - percent) <= 0.6 else { return nil }
        return candidate
    }

    private static func buildSamples(from trace: [SynchronizedTracePoint], runLabel: String, read: (SynchronizedTracePoint) -> Double?) -> [OverlaySample] {
        guard !trace.isEmpty else { return [] }
        let totalDuration = max(1.0, trace.last?.elapsedSeconds ?? 0)

        var segments: [[(index: Int, pct: Double, reading: Double)]] = []
        var current: [(index: Int, pct: Double, reading: Double)] = []

        for (index, point) in trace.enumerated() {
            guard let reading = read(point) else {
                if !current.isEmpty {
                    segments.append(current)
                    current = []
                }
                continue
            }
            let pct = min(100, max(0, (point.elapsedSeconds / totalDuration) * 100.0))
            current.append((index: index, pct: pct, reading: reading))
        }
        if !current.isEmpty {
            segments.append(current)
        }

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
