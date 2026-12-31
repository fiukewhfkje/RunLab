import Charts
import RunLabCore
import SwiftUI

struct TrendsAndComparisonSectionView: View {
    @Bindable var appStore: RunLabAppStore
    var forceDistanceToken: UUID? = nil

    @State private var showClimb = false

    private var units: UnitPreference { appStore.preferences.units }

    var body: some View {
        let now = Date()
        let sessions = appStore.selectedRuns.reversed()
        let volumeSamples: [VolumeSessionSample] = sessions.compactMap { session in
            guard session.startDate <= now else { return nil }
            let analysis = appStore.analysisBySessionID[session.id]
            let distance = session.primaryDistanceMeters?.value
                ?? analysis?.flatEquivalent.value?.actualDistanceMeters
                ?? 0
            let elevation = analysis?.flatEquivalent.value?.equivalentElevationGainMeters ?? 0
            guard distance.isFinite, elevation.isFinite, distance > 0 || elevation > 0 else { return nil }
            return VolumeSessionSample(
                id: session.id,
                date: session.startDate,
                distanceMeters: max(0, distance),
                elevationGainMeters: max(0, elevation)
            )
        }
        let hasDistance = volumeSamples.contains { $0.distanceMeters > 0 }
        let hasClimb = volumeSamples.contains { $0.elevationGainMeters > 0 }

        let indoor = sessions.compactMap { session -> TrendPoint? in
            guard session.isIndoorRun, let estimate = appStore.effectiveVO2Max(for: session.id).value
            else { return nil }
            return TrendPoint(
                id: session.id,
                sessionID: session.id,
                date: session.startDate,
                value: estimate.vo2MaxMLKgMin,
                source: "Indoor",
                color: RunLabTheme.vo2
            )
        }
        let outdoor: [TrendPoint] = appStore.runScope == .indoor ? [] : appStore.activeOutdoorVO2Samples.reversed().map {
            TrendPoint(
                id: $0.id,
                sessionID: nil,
                date: $0.date,
                value: $0.vo2MaxMLKgMin,
                source: "Outdoor",
                color: RunLabTheme.provenanceWatch
            )
        }

        VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
            if !indoor.isEmpty || !outdoor.isEmpty {
                section("VO₂ Max") {
                    VO2TrendCardContent(
                        indoor: indoor,
                        outdoor: outdoor,
                        pooled: appStore.runScope == .outdoor ? nil : appStore.longitudinalVO2Max.value
                    )
                }
                .id(LabTrendAnchor.vo2Max)
            }

            if hasDistance || hasClimb {
                let climb = hasClimb && (showClimb || !hasDistance)
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                        Text(climb ? "Indoor Climb" : "Running Distance")
                            .runLabSectionHeading()
                        Spacer(minLength: RunLabSpacing.xs)
                        if hasDistance && hasClimb {
                            metricSwitchPill(showClimb: $showClimb)
                        }
                    }

                    VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                        VolumeTrendCardContent(
                            samples: volumeSamples,
                            climb: climb,
                            units: units
                        )
                    }
                    .font(.subheadline.monospacedDigit())
                    .padding(RunLabSpacing.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .runLabSurface()
                }
                .id(LabTrendAnchor.runningDistance)
            }

            if !hasDistance && !hasClimb && indoor.isEmpty && outdoor.isEmpty {
                ContentUnavailableView(
                    "No Trends Yet",
                    systemImage: "chart.xyaxis.line",
                    description: Text("Choose another filter or add a run with distance data.")
                )
            }
        }
        .onChange(of: forceDistanceToken) { _, newValue in
            if newValue != nil {
                showClimb = false
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            Text(title).runLabSectionHeading()
            VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                content()
            }
            .font(.subheadline.monospacedDigit())
            .padding(RunLabSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .runLabSurface()
        }
    }

    private func metricSwitchPill(showClimb: Binding<Bool>) -> some View {
        HStack(spacing: 2) {
            pillButton(title: "Distance", selected: !showClimb.wrappedValue, accent: RunLabTheme.speed) {
                showClimb.wrappedValue = false
            }
            pillButton(title: "Climb", selected: showClimb.wrappedValue, accent: RunLabTheme.incline) {
                showClimb.wrappedValue = true
            }
        }
        .padding(3)
        .background(RunLabTheme.surfaceInset, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Volume metric")
    }

    private func pillButton(title: String, selected: Bool, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle()
                    .fill(accent)
                    .frame(width: 6, height: 6)
                    .opacity(selected ? 1 : 0.45)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selected ? .primary : .secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(selected ? RunLabTheme.surfaceElevated : Color.clear, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .padding(.vertical, -8)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Scalable Running Volume (1M Daily · 3M Weekly · 1Y Monthly)

private struct VolumeSessionSample {
    let id: UUID
    let date: Date
    let distanceMeters: Double
    let elevationGainMeters: Double
}

private enum VolumeScale: String, CaseIterable, Identifiable {
    case month = "1M"
    case threeMonths = "3M"
    case year = "1Y"

    var id: String { rawValue }

    var visibleSlots: Int {
        switch self {
        case .month: 30
        case .threeMonths: 13
        case .year: 12
        }
    }

    var halfBarWidth: Double {
        switch self {
        case .month: 0.30
        case .threeMonths: 0.26
        case .year: 0.26
        }
    }

    var barCornerRadius: CGFloat {
        switch self {
        case .month: 3
        case .threeMonths: 5
        case .year: 5
        }
    }

    var periodTitle: String {
        switch self {
        case .month: "Last 30 days"
        case .threeMonths: "Last 3 months"
        case .year: "Last 12 months"
        }
    }
}

private struct VolumeBar: Identifiable {
    let id: String
    let date: Date
    let value: Double
    let runCount: Int
    let singleSessionID: UUID?
    let color: Color
}

private struct VolumeTrendCardContent: View {
    let samples: [VolumeSessionSample]
    let climb: Bool
    let units: UnitPreference

    @State private var scale: VolumeScale = .month
    @State private var didInitializeScale = false
    @State private var selectedBarID: String?

    private var unit: String {
        climb ? units.elevationUnitShort : units.distanceUnitShort
    }

    private var activeColor: Color {
        climb ? RunLabTheme.incline : RunLabTheme.speed
    }

    private var bars: [VolumeBar] {
        buildBars(for: scale)
    }

    private var visibleWindowSummary: (value: Double, runCount: Int) {
        let slice = bars.suffix(scale.visibleSlots)
        let total = slice.reduce(0.0) { $0 + $1.value }
        let runs = slice.reduce(0) { $0 + $1.runCount }
        return (total, runs)
    }

    private var allTimeSummary: (value: Double, runCount: Int) {
        let total = bars.reduce(0.0) { $0 + $1.value }
        let runs = bars.reduce(0) { $0 + $1.runCount }
        return (total, runs)
    }

    var body: some View {
        let currentBars = bars
        let selectedBar = selectedBarID.flatMap { id in currentBars.first { $0.id == id } }
        let yScale = VolumeYAxisScale.make(
            maxValue: currentBars.map(\.value).max() ?? 0,
            integerOnly: climb
        )

        ZStack(alignment: .topLeading) {
            idleSummary
                .opacity(selectedBar == nil ? 1 : 0)
                .accessibilityHidden(selectedBar != nil)

            if let bar = selectedBar {
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                    LabReadout(selectedTitle(for: bar), value: formattedValue(bar.value))
                        .foregroundStyle(bar.color)
                    Spacer(minLength: 0)
                    if let sessionID = bar.singleSessionID {
                        NavigationLink(value: sessionID) {
                            HStack(spacing: 3) {
                                Text("View")
                                Image(systemName: "chevron.right")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(RunLabTheme.tint)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                    }
                    Button {
                        selectedBarID = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear selection")
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)

        Picker("Timeframe", selection: $scale) {
            ForEach(VolumeScale.allCases) { item in
                Text(item.rawValue).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .onChange(of: scale) { selectedBarID = nil }
        .onChange(of: climb) { selectedBarID = nil }

        VolumeBarChart(
            bars: currentBars,
            scale: scale,
            climb: climb,
            unit: unit,
            yScale: yScale,
            selectedID: $selectedBarID
        )
        .onAppear {
            guard !didInitializeScale else { return }
            didInitializeScale = true
            if let earliest = samples.first?.date {
                let ageDays = Date.now.timeIntervalSince(earliest) / 86400
                scale = ageDays <= 30 ? .month : .threeMonths
            }
        }
    }

    @ViewBuilder
    private var idleSummary: some View {
        let period = visibleWindowSummary
        let total = allTimeSummary
        let useAllTime = period.value <= 0 && total.value > 0
        let label = useAllTime ? "Total" : scale.periodTitle
        let displayValue = useAllTime ? total.value : period.value
        let displayRuns = useAllTime ? total.runCount : period.runCount
        let runSuffix = displayRuns == 1 ? "1 run" : "\(displayRuns) runs"

        HStack(alignment: .lastTextBaseline, spacing: RunLabSpacing.sm) {
            LabReadout(label, value: formattedValue(displayValue))
            if displayRuns > 0 {
                Text("· \(runSuffix)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func formattedValue(_ value: Double) -> String {
        if climb {
            return String(format: "+%.0f %@", value, unit)
        }
        return String(format: "%.2f %@", value, unit)
    }

    private func selectedTitle(for bar: VolumeBar) -> String {
        let base: String
        switch scale {
        case .month:
            base = bar.date.formatted(.dateTime.month(.abbreviated).day().year())
        case .threeMonths:
            base = "Week of \(bar.date.formatted(.dateTime.month(.abbreviated).day()))"
        case .year:
            base = bar.date.formatted(.dateTime.month(.abbreviated).year())
        }
        if bar.runCount > 1 {
            return "\(base) · \(bar.runCount) runs"
        }
        return base
    }

    private func buildBars(for scale: VolumeScale) -> [VolumeBar] {
        let now = Date()
        let color = activeColor
        let relevant = samples.filter { climb ? $0.elevationGainMeters > 0 : $0.distanceMeters > 0 }

        var cal: Calendar
        let stepComponent: Calendar.Component
        let bucketStart: (Date) -> Date

        switch scale {
        case .month:
            cal = Calendar.current
            stepComponent = .day
            bucketStart = { cal.startOfDay(for: $0) }
        case .threeMonths:
            var iso = Calendar(identifier: .iso8601)
            iso.firstWeekday = 2
            cal = iso
            stepComponent = .weekOfYear
            bucketStart = { date in
                cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)) ?? date
            }
        case .year:
            cal = Calendar.current
            stepComponent = .month
            bucketStart = { date in
                let comps = cal.dateComponents([.year, .month], from: date)
                return cal.date(from: comps) ?? date
            }
        }

        let currentStart = bucketStart(now)
        let minStart = cal.date(byAdding: stepComponent, value: -(scale.visibleSlots - 1), to: currentStart) ?? currentStart
        let earliestSampleStart = samples.first.map { bucketStart($0.date) } ?? currentStart
        let first = min(earliestSampleStart, minStart)

        var sums: [Date: (value: Double, count: Int, singleID: UUID?)] = [:]
        for sample in relevant {
            let key = bucketStart(sample.date)
            let val = climb
                ? RunLabFormatting.elevationValue(meters: sample.elevationGainMeters, units: units)
                : RunLabFormatting.distanceValue(meters: sample.distanceMeters, units: units)
            if var existing = sums[key] {
                existing.value += val
                existing.count += 1
                existing.singleID = nil
                sums[key] = existing
            } else {
                sums[key] = (val, 1, sample.id)
            }
        }

        var result: [VolumeBar] = []
        var cursor = first
        var safety = 0
        let maxSlots = scale == .month ? 365 : (scale == .threeMonths ? 260 : 120)
        if scale == .month,
           let capStart = cal.date(byAdding: .day, value: -(maxSlots - 1), to: currentStart),
           cursor < capStart {
            cursor = capStart
        }
        while cursor <= currentStart && safety < maxSlots {
            safety += 1
            let entry = sums[cursor]
            result.append(VolumeBar(
                id: "\(scale.rawValue)-\(Int(cursor.timeIntervalSince1970))",
                date: cursor,
                value: entry?.value ?? 0,
                runCount: entry?.count ?? 0,
                singleSessionID: entry?.singleID,
                color: color
            ))
            guard let next = cal.date(byAdding: stepComponent, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }
}

private struct VolumeYAxisScale {
    let upperBound: Double
    let ticks: [Double]
    let integerOnly: Bool

    static func make(maxValue: Double, integerOnly: Bool) -> VolumeYAxisScale {
        let floorMax: Double = integerOnly ? 30 : 0.3
        let padded = max(maxValue * 1.08, floorMax)
        let rawStep = padded / 3.0

        let magnitude = pow(10.0, floor(log10(rawStep)))
        let normalized = rawStep / magnitude
        let niceCandidates: [Double] = [1.0, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0]
        let niceMultiplier = niceCandidates.first { normalized <= $0 } ?? 10.0

        var step = niceMultiplier * magnitude
        if integerOnly {
            step = max(10, (step / 5.0).rounded(.up) * 5.0)
        } else if step < 0.25 {
            step = 0.25
        }

        let ticks = [0, step, step * 2, step * 3]
        return VolumeYAxisScale(upperBound: step * 3, ticks: ticks, integerOnly: integerOnly)
    }

    func label(for value: Double) -> String {
        if value <= 0.0001 { return "0" }
        if value >= 1000 {
            let k = value / 1000
            return abs(k - k.rounded()) < 0.05
                ? String(format: "%.0fk", k)
                : String(format: "%.1fk", k)
        }
        if integerOnly || abs(value - value.rounded()) < 0.01 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.1f", value)
    }
}

private struct VolumeBarChart: View {
    let bars: [VolumeBar]
    let scale: VolumeScale
    let climb: Bool
    let unit: String
    let yScale: VolumeYAxisScale
    @Binding var selectedID: String?

    @State private var rawSelectedSlot: Double?
    @State private var lastDragScrubAt: Date = .distantPast

    private var visibleCount: Double {
        Double(scale.visibleSlots)
    }

    private var isScrollable: Bool {
        bars.count > scale.visibleSlots
    }

    private var spansMultipleYears: Bool {
        guard let first = bars.first?.date, let last = bars.last?.date else { return false }
        let cal = Calendar.current
        return cal.component(.year, from: first) != cal.component(.year, from: last)
    }

    private var xAxisTicks: [Double] {
        guard !bars.isEmpty else { return [] }
        let last = bars.count - 1
        let step: Int
        let anchorIndex: Int
        switch scale {
        case .month:
            step = 7
            anchorIndex = max(0, last - 1)
        case .threeMonths:
            step = 4
            anchorIndex = max(0, last - 1)
        case .year:
            step = 2
            anchorIndex = last
        }
        var indices: [Int] = []
        var idx = anchorIndex
        while idx >= 0 {
            indices.append(idx)
            idx -= step
        }
        return indices.reversed().map(Double.init)
    }

    private func xAxisLabel(for date: Date) -> String {
        switch scale {
        case .month, .threeMonths:
            return date.formatted(.dateTime.month(.abbreviated).day())
        case .year:
            let cal = Calendar.current
            if spansMultipleYears && cal.component(.month, from: date) == 1 {
                let yr = cal.component(.year, from: date) % 100
                return "Jan '\(String(format: "%02d", yr))"
            }
            return date.formatted(.dateTime.month(.abbreviated))
        }
    }

    private func accessibilityDescription(_ bar: VolumeBar) -> String {
        let dateText = xAxisLabel(for: bar.date)
        let valueText = yScale.integerOnly
            ? String(format: "%.0f %@", bar.value, unit)
            : String(format: "%.2f %@", bar.value, unit)
        return "\(dateText) · \(valueText)"
    }

    var body: some View {
        let lastSlot = Double(max(bars.count - 1, 0))
        let halfWidth = scale.halfBarWidth

        let chart = Chart {
            ForEach(bars.indices, id: \.self) { index in
                let bar = bars[index]
                let slot = Double(index)
                if bar.value > 0 {
                    let isSelected = selectedID == bar.id
                    let dimmed = selectedID != nil && !isSelected
                    RectangleMark(
                        xStart: .value("Start", slot - halfWidth),
                        xEnd: .value("End", slot + halfWidth),
                        yStart: .value(unit, 0.0),
                        yEnd: .value(unit, bar.value)
                    )
                    .foregroundStyle(LinearGradient(
                        colors: [
                            bar.color.opacity(dimmed ? 0.30 : 1.0),
                            bar.color.opacity(dimmed ? 0.14 : 0.62)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .cornerRadius(scale.barCornerRadius)
                    .accessibilityLabel(accessibilityDescription(bar))
                } else {
                    PointMark(
                        x: .value("Slot", slot),
                        y: .value(unit, 0.0)
                    )
                    .foregroundStyle(Color.primary.opacity(0.16))
                    .symbolSize(scale == .month ? 4 : 6)
                    .accessibilityHidden(true)
                }
            }
        }
        .chartXScale(domain: -0.6...(lastSlot + 0.6))
        .chartYScale(domain: 0...yScale.upperBound)
        .chartXAxis {
            AxisMarks(values: xAxisTicks) { tick in
                AxisValueLabel {
                    if let value = tick.as(Double.self) {
                        let idx = Int(value.rounded())
                        if bars.indices.contains(idx) {
                            Text(xAxisLabel(for: bars[idx].date))
                                .font(.caption2)
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: yScale.ticks) { tick in
                AxisGridLine()
                    .foregroundStyle(Color.primary.opacity(0.07))
                AxisValueLabel {
                    if let val = tick.as(Double.self) {
                        Text(yScale.label(for: val))
                            .font(.caption2)
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                }
            }
        }
        .frame(height: 184)
        .transaction { $0.animation = nil }
        .sensoryFeedback(.selection, trigger: selectedID) { _, new in new != nil }
        .accessibilityLabel("\(climb ? "Indoor climb" : "Running distance"), \(scale.periodTitle)")

        if isScrollable {
            chart
                .chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: visibleCount)
                .chartScrollPosition(initialX: max(-0.6, lastSlot + 0.6 - visibleCount))
                .chartXSelection(value: $rawSelectedSlot)
                .onChange(of: rawSelectedSlot) { _, newSlot in
                    guard let newSlot else { return }
                    lastDragScrubAt = .now
                    selectBar(atSlot: newSlot, toggleSame: false)
                }
                .onChange(of: selectedID) { _, newID in
                    if newID == nil && rawSelectedSlot != nil {
                        rawSelectedSlot = nil
                    }
                }
                .chartGesture { proxy in
                    SpatialTapGesture().onEnded { tap in
                        let allowToggle = Date.now.timeIntervalSince(lastDragScrubAt) >= 0.25
                        selectBar(at: tap.location.x, proxy: proxy, toggleSame: allowToggle)
                    }
                }
                .id(scale)
        } else {
            chart
                .chartGesture { proxy in
                    SpatialTapGesture()
                        .onEnded { tap in
                            selectBar(at: tap.location.x, proxy: proxy, toggleSame: true)
                        }
                        .exclusively(
                            before: LongPressGesture(minimumDuration: 0.20)
                                .sequenced(before: DragGesture(minimumDistance: 0))
                                .onChanged { value in
                                    guard case let .second(true, drag?) = value else { return }
                                    selectBar(at: drag.location.x, proxy: proxy, toggleSame: false)
                                }
                        )
                }
                .id(scale)
        }
    }

    private func selectBar(at x: CGFloat, proxy: ChartProxy, toggleSame: Bool) {
        guard let xVal = proxy.value(atX: x, as: Double.self) else { return }
        selectBar(atSlot: xVal, toggleSame: toggleSame)
    }

    private func selectBar(atSlot xVal: Double, toggleSame: Bool) {
        let radius = scale == .month ? 1.5 : 0.75
        let bestIndex = bars.indices
            .filter { bars[$0].value > 0 && abs(Double($0) - xVal) <= radius }
            .min { abs(Double($0) - xVal) < abs(Double($1) - xVal) }

        guard let idx = bestIndex else {
            selectedID = nil
            return
        }
        let tappedID = bars[idx].id
        if toggleSame && selectedID == tappedID {
            selectedID = nil
        } else if selectedID != tappedID {
            selectedID = tappedID
        }
    }
}

// MARK: - VO₂ Max (Connected Dots, Dot-Snapping Tap & Hold, Scrollable 3M / 1Y)

private enum TrendHistoryRange: String, CaseIterable, Identifiable {
    case threeMonths = "3M"
    case oneYear = "1Y"

    var id: String { rawValue }

    var windowSeconds: TimeInterval {
        switch self {
        case .threeMonths: 90 * 86400
        case .oneYear: 365 * 86400
        }
    }
}

private struct VO2TrendCardContent: View {
    let indoor: [TrendPoint]
    let outdoor: [TrendPoint]
    let pooled: VO2MaxEstimate?

    @State private var range: TrendHistoryRange = .threeMonths
    @State private var selectedPointID: UUID?

    private var allPoints: [TrendPoint] {
        (indoor + outdoor).sorted { $0.date < $1.date }
    }

    var body: some View {
        let points = allPoints
        let span = points.first.flatMap { first in points.last?.date.timeIntervalSince(first.date) } ?? 0
        let showsRange = span > TrendHistoryRange.threeMonths.windowSeconds
        let activePoint = points.first { $0.id == selectedPointID }

        ZStack(alignment: .topLeading) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: RunLabSpacing.xl) {
                    indoorSummary
                    outdoorSummary
                }
                VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                    indoorSummary
                    outdoorSummary
                }
            }
            .opacity(activePoint == nil ? 1 : 0)
            .accessibilityHidden(activePoint != nil)

            if let point = activePoint {
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                    let dateText = point.date.formatted(.dateTime.month(.abbreviated).day().year())
                    LabReadout("\(point.source) · \(dateText)", value: String(format: "%.1f", point.value))
                        .foregroundStyle(point.color)
                    Spacer(minLength: 0)
                    if let sessionID = point.sessionID {
                        NavigationLink(value: sessionID) {
                            HStack(spacing: 3) {
                                Text("View")
                                Image(systemName: "chevron.right")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(RunLabTheme.tint)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                    }
                    Button {
                        selectedPointID = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear selection")
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)

        if showsRange {
            Picker("Range", selection: $range) {
                ForEach(TrendHistoryRange.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: range) { selectedPointID = nil }
        }

        VO2HistoryChart(
            points: points,
            range: showsRange ? range : .threeMonths,
            selectedPointID: $selectedPointID,
            activePoint: activePoint
        )

        if !outdoor.isEmpty {
            HStack(spacing: RunLabSpacing.md) {
                if !indoor.isEmpty {
                    legendDot(label: "Indoor", color: RunLabTheme.vo2)
                }
                legendDot(label: "Outdoor", color: RunLabTheme.provenanceWatch)
                Spacer(minLength: 0)
                Button {
                    RunLabTheme.openAppleHealth()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "heart.text.square")
                            .foregroundStyle(RunLabTheme.heartRate)
                        Text("Health")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Apple Health")
            }
        }

        if let latest = indoor.last {
            let label = indoor.count == 1
                ? "Latest Indoor Run"
                : "Latest Indoor · \(latest.date.formatted(.dateTime.month(.abbreviated).day()))"
            jumpRow(label, id: latest.id)
        }
    }

    @ViewBuilder
    private var indoorSummary: some View {
        if let pooled {
            LabReadout("Indoor", value: String(format: "%.1f", pooled.vo2MaxMLKgMin))
                .foregroundStyle(RunLabTheme.vo2)
        } else if let latest = indoor.last {
            let date = latest.date.formatted(.dateTime.month(.abbreviated).day())
            LabReadout("Indoor · \(date)", value: String(format: "%.1f", latest.value))
                .foregroundStyle(latest.color)
        }
    }

    @ViewBuilder
    private var outdoorSummary: some View {
        if let latest = outdoor.last {
            let date = latest.date.formatted(.dateTime.month(.abbreviated).day())
            LabReadout("Outdoor · \(date)", value: String(format: "%.1f", latest.value))
                .foregroundStyle(latest.color)
        }
    }

    private func legendDot(label: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }

    private func jumpRow(_ label: String, id: UUID) -> some View {
        VStack(spacing: 0) {
            Divider()
            NavigationLink(value: id) {
                HStack {
                    Text(label)
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .font(.footnote.weight(.medium))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens run details.")
        }
    }
}

// MARK: - Shared Readout & VO₂ Chart

struct LabReadout: View {
    let label: String
    let value: String

    init(_ label: String, value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            Text(label).font(.caption).foregroundStyle(Color.secondary)
            Text(value).font(.title2.bold().monospacedDigit()).fontDesign(.rounded)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct TrendPoint: Identifiable {
    let id: UUID
    let sessionID: UUID?
    let date: Date
    let value: Double
    let source: String
    let color: Color
}

/// Connected linear VO₂ Max timeline with instant tap, dot-snapping hold scrub, and Apple Health horizontal scroll.
private struct VO2HistoryChart: View {
    let points: [TrendPoint]
    let range: TrendHistoryRange
    @Binding var selectedPointID: UUID?
    let activePoint: TrendPoint?

    @State private var rawSelectedDate: Date?
    @State private var lastDragScrubAt: Date = .distantPast

    private var yDomain: ClosedRange<Double> {
        let values = points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return 30...60 }
        let span = max(8.0, (high - low) * 1.35)
        let start = max(0, (low + high - span) / 2)
        return start...(start + span)
    }

    private var totalSpanSeconds: TimeInterval {
        guard let first = points.first?.date, let last = points.last?.date else { return 0 }
        return max(86400, last.timeIntervalSince(first))
    }

    private var scrollableWindowSeconds: TimeInterval? {
        let window = range.windowSeconds
        return totalSpanSeconds > window ? window : nil
    }

    private var explicitDateTicks: [Date]? {
        let days = min(totalSpanSeconds, range.windowSeconds) / 86400
        guard days < 60,
              points.count >= 2,
              let first = points.first?.date,
              let last = points.last?.date,
              last.timeIntervalSince(first) >= 3 * 86400 else {
            return nil
        }
        let span = last.timeIntervalSince(first)
        let tickCount = span >= 14 * 86400 ? 4 : 3
        let step = span / Double(tickCount - 1)
        return (0..<tickCount).map { idx in
            idx == tickCount - 1 ? last : first.addingTimeInterval(step * Double(idx))
        }
    }

    private var strideDateTicks: AxisMarkValues {
        let days = min(totalSpanSeconds, range.windowSeconds) / 86400
        if days > 180 {
            return .stride(by: .month, count: days > 270 ? 3 : 2)
        }
        if days >= 60 {
            return .stride(by: .month)
        }
        return .stride(by: .day, count: max(1, Int(ceil((days + 4) / 4))))
    }

    private var initialScrollDate: Date {
        guard let window = scrollableWindowSeconds else {
            return points.first?.date ?? Date()
        }
        return xDomain.upperBound.addingTimeInterval(-window)
    }

    private var xDomain: ClosedRange<Date> {
        guard let first = points.first?.date, let last = points.last?.date else {
            let now = Date()
            return now.addingTimeInterval(-86400)...now
        }
        let span = min(totalSpanSeconds, range.windowSeconds)
        let pad = max(2 * 86400, span * 0.06)
        return first.addingTimeInterval(-pad)...last.addingTimeInterval(pad)
    }

    var body: some View {
        let bounds = yDomain

        let baseChart = Chart {
            ForEach(points) { point in
                AreaMark(
                    x: .value("Date", point.date),
                    yStart: .value("Base", bounds.lowerBound),
                    yEnd: .value("VO2", point.value)
                )
                .interpolationMethod(.linear)
                .foregroundStyle(
                    LinearGradient(
                        colors: [RunLabTheme.vo2.opacity(0.11), RunLabTheme.vo2.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .accessibilityHidden(true)

                LineMark(
                    x: .value("Date", point.date),
                    y: .value("VO2", point.value)
                )
                .interpolationMethod(.linear)
                .foregroundStyle(Color.primary.opacity(0.60))
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }

            ForEach(points) { point in
                let isSelected = activePoint?.id == point.id
                if !isSelected {
                    PointMark(
                        x: .value("Date", point.date),
                        y: .value("VO2", point.value)
                    )
                    .foregroundStyle(RunLabTheme.surfacePrimary)
                    .symbolSize(58)
                    .accessibilityHidden(true)
                }
                PointMark(
                    x: .value("Date", point.date),
                    y: .value("VO2", point.value)
                )
                .foregroundStyle(point.color)
                .symbolSize(isSelected ? 64 : 34)
                .accessibilityLabel("\(point.source), \(point.date.formatted(date: .abbreviated, time: .omitted)), \(String(format: "%.1f", point.value))")
            }

            if let point = activePoint {
                RuleMark(x: .value("Date", point.date))
                    .foregroundStyle(point.color.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1.25))

                PointMark(
                    x: .value("Date", point.date),
                    y: .value("VO2", point.value)
                )
                .foregroundStyle(point.color.opacity(0.30))
                .symbolSize(170)

                PointMark(
                    x: .value("Date", point.date),
                    y: .value("VO2", point.value)
                )
                .foregroundStyle(RunLabTheme.surfacePrimary)
                .symbolSize(82)

                PointMark(
                    x: .value("Date", point.date),
                    y: .value("VO2", point.value)
                )
                .foregroundStyle(point.color)
                .symbolSize(46)
            }
        }
        .chartYScale(domain: bounds)
        .chartPlotStyle { plotArea in
            plotArea.clipped()
        }
        .chartXAxis {
            let fmt: Date.FormatStyle = min(totalSpanSeconds, range.windowSeconds) > 180 * 86400
                ? .dateTime.month(.abbreviated)
                : .dateTime.month(.abbreviated).day()
            if let explicitDates = explicitDateTicks {
                AxisMarks(values: explicitDates) {
                    AxisValueLabel(format: fmt)
                        .font(.caption2)
                        .foregroundStyle(Color.secondary)
                }
            } else {
                AxisMarks(values: strideDateTicks) {
                    AxisValueLabel(format: fmt)
                        .font(.caption2)
                        .foregroundStyle(Color.secondary)
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                AxisValueLabel()
                    .font(.caption2)
                    .foregroundStyle(Color.secondary)
            }
        }
        .frame(height: 184)
        .sensoryFeedback(.selection, trigger: selectedPointID) { _, new in new != nil }
        .accessibilityLabel("VO₂ Max history, \(points.count) readings")

        if let window = scrollableWindowSeconds {
            baseChart
                .chartXScale(domain: xDomain)
                .chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: window)
                .chartScrollPosition(initialX: initialScrollDate)
                .chartXSelection(value: $rawSelectedDate)
                .onChange(of: rawSelectedDate) { _, newDate in
                    guard let newDate else { return }
                    lastDragScrubAt = .now
                    selectNearestDot(for: newDate, toggleSame: false)
                }
                .onChange(of: selectedPointID) { _, newID in
                    if newID == nil && rawSelectedDate != nil {
                        rawSelectedDate = nil
                    }
                }
                .onChange(of: range) { _, _ in
                    rawSelectedDate = nil
                }
                .chartGesture { proxy in
                    SpatialTapGesture().onEnded { tap in
                        let allowToggle = Date.now.timeIntervalSince(lastDragScrubAt) >= 0.25
                        selectNearestDot(at: tap.location.x, proxy: proxy, toggleSame: allowToggle)
                    }
                }
                .id(range)
        } else {
            baseChart
                .chartXScale(domain: xDomain, range: .plotDimension(startPadding: 10, endPadding: 10))
                .chartGesture { proxy in
                    SpatialTapGesture()
                        .onEnded { tap in
                            selectNearestDot(at: tap.location.x, proxy: proxy, toggleSame: true)
                        }
                        .exclusively(
                            before: LongPressGesture(minimumDuration: 0.20)
                                .sequenced(before: DragGesture(minimumDistance: 0))
                                .onChanged { value in
                                    guard case let .second(true, drag?) = value else { return }
                                    selectNearestDot(at: drag.location.x, proxy: proxy, toggleSame: false)
                                }
                        )
                }
                .id(range)
        }
    }

    private func selectNearestDot(at x: CGFloat, proxy: ChartProxy, toggleSame: Bool) {
        guard let date = proxy.value(atX: x, as: Date.self) else { return }
        selectNearestDot(for: date, toggleSame: toggleSame)
    }

    private func selectNearestDot(for date: Date, toggleSame: Bool) {
        guard !points.isEmpty else { return }
        var low = 0
        var high = points.count - 1
        while low < high {
            let mid = (low + high) / 2
            if points[mid].date < date {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let nearest: TrendPoint
        if low > 0 && abs(points[low - 1].date.timeIntervalSince(date)) <= abs(points[low].date.timeIntervalSince(date)) {
            nearest = points[low - 1]
        } else {
            nearest = points[low]
        }
        if toggleSame && selectedPointID == nearest.id {
            selectedPointID = nil
        } else if selectedPointID != nearest.id {
            selectedPointID = nearest.id
        }
    }
}
