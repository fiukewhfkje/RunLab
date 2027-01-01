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
        let sessions = appStore.runningSessions.reversed()
        let volumeSamples: [VolumeSessionSample] = sessions.compactMap { session in
            guard session.startDate <= now else { return nil }
            let analysis = appStore.analysisBySessionID[session.id]
            let rawDistance = session.primaryDistanceMeters?.value
                ?? analysis?.flatEquivalent.value?.actualDistanceMeters
                ?? 0
            let rawElevation = RecordsAndStatsEngine.climbMeters(for: session) ?? 0
            let distance = rawDistance.isFinite ? max(0, rawDistance) : 0
            let elevation = rawElevation.isFinite ? max(0, rawElevation) : 0
            guard distance > 0 || elevation > 0 else { return nil }
            return VolumeSessionSample(
                id: session.id,
                date: session.startDate,
                indoor: session.isIndoorRun,
                distanceMeters: distance,
                elevationGainMeters: elevation
            )
        }
        let recovery = sessions.compactMap { session -> TrendPoint? in
            guard session.startDate <= now, let value = session.healthKitWorkout?.cardioRecoveryBPM,
                  value.isFinite, value > 0 else { return nil }
            return TrendPoint(id: session.id, sessionID: session.id, date: session.startDate,
                              value: value, source: "Apple Health", color: RunLabTheme.heartRate)
        }
        let hasDistance = volumeSamples.contains { $0.distanceMeters > 0 }
        let hasClimb = volumeSamples.contains { $0.elevationGainMeters > 0 }

        let indoor = appStore.indoorRuns.reversed().compactMap { session -> TrendPoint? in
            guard let estimate = appStore.effectiveVO2Max(for: session.id).value,
                  estimate.vo2MaxMLKgMin.isFinite,
                  estimate.vo2MaxMLKgMin > 0
            else { return nil }
            return TrendPoint(
                id: session.id,
                sessionID: session.id,
                date: session.startDate,
                value: estimate.vo2MaxMLKgMin,
                source: "RunLab",
                color: RunLabTheme.vo2
            )
        }
        let outdoorCandidates = appStore.activeSessions.filter { session in
            !session.isIndoorFootWorkout
                && (session.activity == .running || session.activity == .walking || session.activity == .hiking)
        }
        let outdoor: [TrendPoint] = appStore.activeOutdoorVO2Samples.reversed().compactMap { sample in
            guard sample.vo2MaxMLKgMin.isFinite, sample.vo2MaxMLKgMin > 0 else { return nil }
            return TrendPoint(
                id: sample.id,
                sessionID: Self.matchingOutdoorSessionID(for: sample.date, in: outdoorCandidates),
                date: sample.date,
                value: sample.vo2MaxMLKgMin,
                source: "Apple Health",
                color: RunLabTheme.provenanceWatch
            )
        }

        VStack(alignment: .leading, spacing: RunLabSpacing.xl) {
            if !indoor.isEmpty || !outdoor.isEmpty {
                section("VO₂ Max") {
                    VO2TrendCardContent(indoor: indoor, outdoor: outdoor)
                }
                .id(LabTrendAnchor.vo2Max)
            }

            if hasDistance || hasClimb {
                let climb = hasClimb && (showClimb || !hasDistance)
                VStack(alignment: .leading, spacing: RunLabSpacing.md) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                            Text(climb ? "Running Climb" : "Running Distance")
                                .runLabSectionHeading()
                                .fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: RunLabSpacing.xs)
                            if hasDistance && hasClimb {
                                metricSwitchPill(showClimb: $showClimb)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
                            Text(climb ? "Running Climb" : "Running Distance")
                                .runLabSectionHeading()
                            if hasDistance && hasClimb {
                                metricSwitchPill(showClimb: $showClimb)
                            }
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

            if recovery.count >= 2 {
                section("1-Min Cardio Recovery") {
                    RecoveryHistory(points: recovery)
                }
            }
            if recovery.count < 2 && !hasDistance && !hasClimb && indoor.isEmpty && outdoor.isEmpty {
                ContentUnavailableView(
                    "No Trends Yet",
                    systemImage: "chart.xyaxis.line",
                    description: Text("Record a run to see trends.")
                )
            }
        }
        .onChange(of: forceDistanceToken) { _, newValue in
            if newValue != nil {
                showClimb = false
            }
        }
    }

    private static func matchingOutdoorSessionID(
        for sampleDate: Date,
        in candidates: [MatchedRunSession]
    ) -> UUID? {
        let eligible = candidates.filter { session in
            let earliest = session.startDate.addingTimeInterval(-300)
            let latest = session.endDate.addingTimeInterval(1800)
            return sampleDate >= earliest && sampleDate <= latest
        }
        return eligible.min { lhs, rhs in
            let lhsRun = lhs.activity == .running
            let rhsRun = rhs.activity == .running
            if lhsRun != rhsRun { return lhsRun }
            return abs(sampleDate.timeIntervalSince(lhs.endDate)) < abs(sampleDate.timeIntervalSince(rhs.endDate))
        }?.id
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
                    .accessibilityHidden(true)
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


private struct VolumeSessionSample {
    let id: UUID
    let date: Date
    let indoor: Bool
    let distanceMeters: Double
    let elevationGainMeters: Double
}

private enum VolumeScale: String, CaseIterable, Identifiable {
    case daily = "Daily"
    case weekly = "Weekly"
    case monthly = "Monthly"

    var id: String { rawValue }

    var visibleSlots: Int {
        switch self {
        case .daily: 30
        case .weekly: 13
        case .monthly: 12
        }
    }

    var halfBarWidth: Double {
        switch self {
        case .daily: 0.30
        case .weekly: 0.26
        case .monthly: 0.26
        }
    }

    var barCornerRadius: CGFloat {
        switch self {
        case .daily: 3
        case .weekly: 5
        case .monthly: 5
        }
    }

    var periodTitle: String {
        switch self {
        case .daily: "Last 30 days"
        case .weekly: "Last 13 weeks"
        case .monthly: "Last 12 months"
        }
    }
}

private struct VolumeBar: Identifiable {
    let id: String
    let date: Date
    let value: Double
    let indoorValue: Double
    let runCount: Int
    let singleSessionID: UUID?
    let color: Color

    var outdoorValue: Double { max(0, value - indoorValue) }
}

private struct VolumeTrendCardContent: View {
    let samples: [VolumeSessionSample]
    let climb: Bool
    let units: UnitPreference

    @State private var scale: VolumeScale = .daily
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
        ZStack(alignment: .topLeading) {
            idleSummary
                .opacity(selectedBar == nil ? 1 : 0)
                .accessibilityHidden(selectedBar != nil)

            if let bar = selectedBar {
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        LabReadout(selectedTitle(for: bar), value: formattedValue(bar.value))
                            .foregroundStyle(selectedColor(for: bar))
                        if let breakdown = selectedBreakdown(for: bar) {
                            Text(breakdown)
                                .font(.caption2.weight(.medium))
                                .fontDesign(.rounded)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { selectedBarID = nil }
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
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)

        Picker("Group runs by", selection: $scale) {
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
            selectedID: $selectedBarID
        )
        .id("\(scale.rawValue)-\(climb)-\(currentBars.count)")
        .onAppear {
            guard !didInitializeScale else { return }
            didInitializeScale = true
            if let earliest = samples.first?.date {
                let ageDays = Date.now.timeIntervalSince(earliest) / 86400
                scale = ageDays <= 30 ? .daily : .weekly
            }
        }

        let hasIndoor = currentBars.contains { $0.indoorValue > 0 }
        let hasOutdoor = currentBars.contains { $0.outdoorValue > 0.0001 }
        if hasIndoor || hasOutdoor {
            HStack(spacing: RunLabSpacing.md) {
                if hasIndoor {
                    legendSwatch(label: "Indoor", color: RunLabTheme.vo2)
                }
                if hasOutdoor {
                    legendSwatch(label: "Outdoor", color: activeColor)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if selectedBarID != nil { selectedBarID = nil }
            }
        }
    }

    private func legendSwatch(label: String, color: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }

    private func selectedColor(for bar: VolumeBar) -> Color {
        if bar.indoorValue > 0 && bar.outdoorValue <= 0.0001 {
            return RunLabTheme.vo2
        }
        if bar.outdoorValue > 0.0001 && bar.indoorValue <= 0 {
            return bar.color
        }
        return .primary
    }

    private func selectedBreakdown(for bar: VolumeBar) -> String? {
        guard bar.indoorValue > 0 && bar.outdoorValue > 0.0001 else { return nil }
        return "Indoor \(formattedValue(bar.indoorValue)) · Outdoor \(formattedValue(bar.outdoorValue))"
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
        case .daily:
            base = bar.date.formatted(.dateTime.month(.abbreviated).day().year())
        case .weekly:
            base = "Week of \(bar.date.formatted(.dateTime.month(.abbreviated).day()))"
        case .monthly:
            base = bar.date.formatted(.dateTime.month(.abbreviated).year())
        }
        if bar.runCount > 1 {
            return "\(base) · \(bar.runCount) runs"
        }
        if bar.indoorValue > 0 && bar.outdoorValue <= 0.0001 {
            return "\(base) · Indoor"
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
        case .daily:
            cal = Calendar.current
            stepComponent = .day
            bucketStart = { cal.startOfDay(for: $0) }
        case .weekly:
            var iso = Calendar(identifier: .iso8601)
            iso.firstWeekday = 2
            cal = iso
            stepComponent = .weekOfYear
            bucketStart = { date in
                cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)) ?? date
            }
        case .monthly:
            cal = Calendar.current
            stepComponent = .month
            bucketStart = { date in
                let comps = cal.dateComponents([.year, .month], from: date)
                return cal.date(from: comps) ?? date
            }
        }

        let currentStart = bucketStart(now)
        let minStart = cal.date(byAdding: stepComponent, value: -(scale.visibleSlots - 1), to: currentStart) ?? currentStart
        let saneFloor = cal.date(from: DateComponents(year: 2010, month: 1, day: 1)) ?? minStart
        let earliestSampleStart = relevant.map(\.date).min().map { bucketStart($0) } ?? currentStart
        let first = max(saneFloor, min(earliestSampleStart, minStart))

        var sums: [Date: (value: Double, indoor: Double, count: Int, singleID: UUID?)] = [:]
        for sample in relevant {
            let key = bucketStart(sample.date)
            let val = climb
                ? RunLabFormatting.elevationValue(meters: sample.elevationGainMeters, units: units)
                : RunLabFormatting.distanceValue(meters: sample.distanceMeters, units: units)
            if var existing = sums[key] {
                existing.value += val
                if sample.indoor { existing.indoor += val }
                existing.count += 1
                existing.singleID = nil
                sums[key] = existing
            } else {
                sums[key] = (val, sample.indoor ? val : 0, 1, sample.id)
            }
        }

        var result: [VolumeBar] = []
        var cursor = first
        while cursor <= currentStart {
            let entry = sums[cursor]
            result.append(VolumeBar(
                id: "\(scale.rawValue)-\(Int(cursor.timeIntervalSince1970))",
                date: cursor,
                value: entry?.value ?? 0,
                indoorValue: entry?.indoor ?? 0,
                runCount: entry?.count ?? 0,
                singleSessionID: entry?.singleID,
                color: color
            ))
            guard let next = cal.date(byAdding: stepComponent, value: 1, to: cursor), next > cursor else { break }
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
        guard maxValue.isFinite, maxValue > 0 else {
            return VolumeYAxisScale(upperBound: 1.0, ticks: [0, 1], integerOnly: integerOnly)
        }
        let top = maxValue * 1.06
        if integerOnly && top < 1.5 {
            let bound = max(top, 1.06)
            return VolumeYAxisScale(upperBound: bound, ticks: [0, 1], integerOnly: true)
        }
        let raw = top / 3.0
        let base = pow(10.0, floor(log10(raw)))
        var step = ([1.0, 1.5, 2.0, 2.5, 4.0, 5.0, 10.0].last { $0 * base <= raw } ?? 1.0) * base
        if integerOnly {
            step = max(1.0, step.rounded())
        }
        let ticks = Array(stride(from: 0.0, through: top, by: step))
        return VolumeYAxisScale(upperBound: top, ticks: ticks.count >= 2 ? ticks : [0, step], integerOnly: integerOnly)
    }

    func label(for value: Double) -> String {
        if value <= 0.0001 { return "0" }
        if value >= 1000 {
            let k = value / 1000
            return abs(k - k.rounded()) < 0.05
                ? String(format: "%.0fk", k)
                : String(format: "%.1fk", k)
        }
        if integerOnly || abs(value - value.rounded()) < 0.0001 {
            return String(format: "%.0f", value)
        }
        return value.formatted(.number.precision(.fractionLength(0...2)))
    }
}

private struct VolumeBarChart: View {
    let bars: [VolumeBar]
    let scale: VolumeScale
    let climb: Bool
    let unit: String

    private var startSlot: Double {
        let trailingStart = max(-0.6, Double(bars.count) - 0.4 - visibleCount)
        let trailingLower = max(0, bars.count - scale.visibleSlots)
        if bars[trailingLower..<bars.count].contains(where: { $0.value > 0 }) {
            return trailingStart
        }
        if let latestIndex = bars.lastIndex(where: { $0.value > 0 }) {
            return max(-0.6, min(trailingStart, Double(latestIndex) + 0.6 - visibleCount))
        }
        return trailingStart
    }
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
        case .daily:
            step = 7
            anchorIndex = max(0, last - 1)
        case .weekly:
            step = 4
            anchorIndex = max(0, last - 1)
        case .monthly:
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
        case .daily, .weekly:
            return date.formatted(.dateTime.month(.abbreviated).day())
        case .monthly:
            let cal = Calendar.current
            if spansMultipleYears && cal.component(.month, from: date) == 1 {
                let yr = cal.component(.year, from: date) % 100
                return "Jan '\(String(format: "%02d", yr))"
            }
            return date.formatted(.dateTime.month(.abbreviated))
        }
    }

    private func formattedAccessibilityValue(_ value: Double) -> String {
        climb
            ? String(format: "%.0f %@", value, unit)
            : String(format: "%.2f %@", value, unit)
    }

    var body: some View {
        let lastSlot = Double(max(bars.count - 1, 0))
        let halfWidth = scale.halfBarWidth
        let topRadius = scale.barCornerRadius
        let topRounded = UnevenRoundedRectangle(
            topLeadingRadius: topRadius,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: topRadius,
            style: .continuous
        )

        let yScale = VolumeYAxisScale.make(maxValue: bars.map(\.value).max() ?? 0, integerOnly: climb)
        let chart = Chart {
            ForEach(bars.indices, id: \.self) { index in
                let bar = bars[index]
                let slot = Double(index)
                if bar.value > 0 {
                    let isSelected = selectedID == bar.id
                    let dimmed = selectedID != nil && !isSelected
                    let dateLabel = xAxisLabel(for: bar.date)
                    let hasIndoor = bar.indoorValue > 0
                    let hasOutdoor = bar.outdoorValue > 0.0001
                    if hasIndoor {
                        RectangleMark(
                            xStart: .value("Start", slot - halfWidth),
                            xEnd: .value("End", slot + halfWidth),
                            yStart: .value(unit, 0.0),
                            yEnd: .value(unit, bar.indoorValue)
                        )
                        .foregroundStyle(RunLabTheme.vo2.opacity(dimmed ? 0.30 : 1.0))
                        .clipShape(hasOutdoor ? UnevenRoundedRectangle() : topRounded)
                        .accessibilityLabel("\(dateLabel), Indoor")
                        .accessibilityValue(formattedAccessibilityValue(bar.indoorValue))
                    }
                    if hasOutdoor {
                        RectangleMark(
                            xStart: .value("Start", slot - halfWidth),
                            xEnd: .value("End", slot + halfWidth),
                            yStart: .value(unit, hasIndoor ? bar.indoorValue : 0.0),
                            yEnd: .value(unit, bar.value)
                        )
                        .foregroundStyle(bar.color.opacity(dimmed ? 0.30 : 1.0))
                        .clipShape(topRounded)
                        .accessibilityLabel("\(dateLabel), Outdoor")
                        .accessibilityValue(formattedAccessibilityValue(bar.outdoorValue))
                    }
                } else {
                    PointMark(
                        x: .value("Slot", slot),
                        y: .value(unit, 0.0)
                    )
                    .foregroundStyle(Color.primary.opacity(0.16))
                    .symbolSize(scale == .daily ? 4 : 6)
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
                            .frame(minWidth: 32, alignment: .trailing)
                    }
                }
            }
        }
        .frame(height: 184)
        .transaction { $0.animation = nil }
        .sensoryFeedback(.selection, trigger: selectedID) { _, new in new != nil }
        .accessibilityLabel("\(climb ? "Running climb" : "Running distance"), \(scale.periodTitle)")
        .accessibilityAction(named: "Clear selection") { selectedID = nil }

        if isScrollable {
            chart
                .chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: visibleCount)
                .chartScrollPosition(initialX: startSlot)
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
        }
    }

    private func selectBar(at x: CGFloat, proxy: ChartProxy, toggleSame: Bool) {
        guard let xVal = proxy.value(atX: x, as: Double.self) else { return }
        selectBar(atSlot: xVal, toggleSame: toggleSame)
    }

    private func selectBar(atSlot xVal: Double, toggleSame: Bool) {
        let radius = scale == .daily ? 1.5 : 0.75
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

private struct VO2TrendCardContent: View {
    let indoor: [TrendPoint]
    let outdoor: [TrendPoint]

    @State private var selectedPointID: UUID?

    private var allPoints: [TrendPoint] {
        (indoor + outdoor).sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    var body: some View {
        let points = allPoints
        let activePoint = points.first { $0.id == selectedPointID }

        ZStack(alignment: .topLeading) {
            if activePoint == nil, let latest = points.last {
                let date = latest.date.formatted(.dateTime.month(.abbreviated).day().year())
                LabReadout("\(latest.source) · \(date)", value: String(format: "%.1f mL/kg/min", latest.value))
                    .foregroundStyle(latest.color)
            }

            if let point = activePoint {
                let selectedIndex = points.firstIndex { $0.id == point.id }
                HStack(alignment: .center, spacing: RunLabSpacing.xs) {
                    let dateText = point.date.formatted(.dateTime.month(.abbreviated).day().year())
                    LabReadout("\(point.source) · \(dateText)", value: String(format: "%.1f mL/kg/min", point.value))
                        .foregroundStyle(point.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { selectedPointID = nil }
                    if points.count > 1, let idx = selectedIndex {
                        HStack(spacing: 0) {
                            Button {
                                if idx > 0 { selectedPointID = points[idx - 1].id }
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(idx > 0 ? Color.primary : Color.secondary.opacity(0.35))
                                    .frame(width: 28, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(idx == 0)
                            .accessibilityLabel("Previous reading")

                            Button {
                                if idx < points.count - 1 { selectedPointID = points[idx + 1].id }
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(idx < points.count - 1 ? Color.primary : Color.secondary.opacity(0.35))
                                    .frame(width: 28, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(idx == points.count - 1)
                            .accessibilityLabel("Next reading")
                        }
                    }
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
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)

        VO2HistoryChart(
            points: points,
            selectedPointID: $selectedPointID,
            activePoint: activePoint
        )

        if !outdoor.isEmpty {
            HStack(spacing: RunLabSpacing.sm) {
                HStack(spacing: RunLabSpacing.sm) {
                    if !indoor.isEmpty {
                        legendDot(label: "RunLab", color: RunLabTheme.vo2)
                    }
                    legendDot(label: "Apple Health", color: RunLabTheme.provenanceWatch)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if selectedPointID != nil { selectedPointID = nil }
                }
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
                .accessibilityHint("Opens Apple Health to review cardio fitness readings.")
            }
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
    @Binding var selectedPointID: UUID?
    let activePoint: TrendPoint?

    @State private var rawSelectedDate: Date?
    @State private var lastDragScrubAt: Date = .distantPast

    private var yDomain: ClosedRange<Double> {
        let values = points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return 30...60 }
        let rawSpan = high - low
        let pad = rawSpan > 0 ? max(1.0, rawSpan * 0.10) : 2.0
        return max(0, low - pad)...(high + pad)
    }

    private var totalSpanSeconds: TimeInterval {
        guard let first = points.first?.date, let last = points.last?.date else { return 0 }
        return max(86400, last.timeIntervalSince(first))
    }

    private static let scrollWindowSeconds: TimeInterval = 28 * 86400

    private var windowSeconds: TimeInterval {
        guard points.count > 4, totalSpanSeconds > Self.scrollWindowSeconds else {
            return totalSpanSeconds
        }
        return Self.scrollWindowSeconds
    }

    private var scrollableWindowSeconds: TimeInterval? {
        let window = windowSeconds
        return totalSpanSeconds > window ? window : nil
    }

    private var explicitDateTicks: [Date]? {
        let days = min(totalSpanSeconds, windowSeconds) / 86400
        guard scrollableWindowSeconds == nil, days < 60,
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
        let days = min(totalSpanSeconds, windowSeconds) / 86400
        if days > 180 {
            return .stride(by: .month, count: max(2, Int(ceil(days / 120))))
        }
        if days >= 60 {
            return .stride(by: .month)
        }
        if days <= 35 {
            return .stride(by: .day, count: 7)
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
        let span = min(totalSpanSeconds, windowSeconds)
        let pad = max(2 * 86400, span * 0.06)
        return first.addingTimeInterval(-pad)...last.addingTimeInterval(pad)
    }

    var body: some View {
        let bounds = yDomain

        let baseChart = Chart {
            ForEach(points) { point in
                LineMark(
                    x: .value("Date", point.date),
                    y: .value("VO2", point.value)
                )
                .interpolationMethod(.linear)
                .foregroundStyle(Color.secondary.opacity(0.45))
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }

            ForEach(points) { point in
                let isSelected = activePoint?.id == point.id
                if !isSelected {
                    PointMark(
                        x: .value("Date", point.date),
                        y: .value("VO2", point.value)
                    )
                    .foregroundStyle(RunLabTheme.surfacePrimary)
                    .symbolSize(64)
                    .accessibilityHidden(true)
                }
                PointMark(
                    x: .value("Date", point.date),
                    y: .value("VO2", point.value)
                )
                .foregroundStyle(point.color)
                .symbolSize(isSelected ? 64 : 38)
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
            let fmt: Date.FormatStyle = min(totalSpanSeconds, windowSeconds) > 180 * 86400
                ? .dateTime.month(.abbreviated).year(.twoDigits)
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
        .transaction { $0.animation = nil }
        .sensoryFeedback(.selection, trigger: selectedPointID) { _, new in new != nil }
        .accessibilityLabel("VO₂ Max history, \(points.count == 1 ? "1 reading" : "\(points.count) readings")")
        .accessibilityAction(named: "Clear selection") { selectedPointID = nil }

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
                .chartGesture { proxy in
                    SpatialTapGesture().onEnded { tap in
                        let allowToggle = Date.now.timeIntervalSince(lastDragScrubAt) >= 0.25
                        selectNearestDot(at: tap.location.x, proxy: proxy, toggleSame: allowToggle)
                    }
                }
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
        }
    }

    private func selectNearestDot(at x: CGFloat, proxy: ChartProxy, toggleSame: Bool) {
        guard let date = proxy.value(atX: x, as: Date.self),
              let nearest = nearestPoint(to: date) else {
            selectedPointID = nil
            return
        }
        if let dotX = proxy.position(forX: nearest.date), abs(dotX - x) > 28 {
            selectedPointID = nil
            return
        }
        if toggleSame && selectedPointID == nearest.id {
            selectedPointID = nil
        } else if selectedPointID != nearest.id {
            selectedPointID = nearest.id
        }
    }

    private func selectNearestDot(for date: Date, toggleSame: Bool) {
        guard let nearest = nearestPoint(to: date) else { return }
        if toggleSame && selectedPointID == nearest.id {
            selectedPointID = nil
        } else if selectedPointID != nearest.id {
            selectedPointID = nearest.id
        }
    }

    private func nearestPoint(to date: Date) -> TrendPoint? {
        guard !points.isEmpty else { return nil }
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
        if low > 0 && abs(points[low - 1].date.timeIntervalSince(date)) <= abs(points[low].date.timeIntervalSince(date)) {
            return points[low - 1]
        }
        return points[low]
    }
}

private struct RecoveryHistory: View {
    let points: [TrendPoint]
    @State private var selection: Date?

    private var yDomain: ClosedRange<Double> {
        let values = points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return 0...50 }
        let rawSpan = high - low
        let pad = rawSpan > 0 ? max(2.0, rawSpan * 0.14) : 4.0
        let lower = max(0, floor(low - pad))
        let upper = ceil(high + pad)
        return lower...max(lower + 1, upper)
    }

    var body: some View {
        let selected = selection.flatMap { date in
            points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        }
        if let point = selected ?? points.last {
            HStack(alignment: .lastTextBaseline) {
                LabReadout(
                    selected != nil
                        ? point.date.formatted(.dateTime.month(.abbreviated).day().year())
                        : "Latest · \(point.date.formatted(.dateTime.month(.abbreviated).day().year()))",
                    value: "\(Int(point.value.rounded())) bpm"
                )
                .foregroundStyle(point.color)
                Spacer()
            }
            Chart(points) { sample in
                LineMark(x: .value("Run", sample.date), y: .value("Drop in bpm", sample.value))
                    .interpolationMethod(.linear)
                    .foregroundStyle(Color.primary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                PointMark(x: .value("Run", sample.date), y: .value("Drop in bpm", sample.value))
                    .symbolSize(sample.id == point.id ? 80 : 34)
                    .foregroundStyle(sample.color.opacity(sample.id == point.id ? 1 : 0.72))
            }
            .chartYScale(domain: yDomain)
            .chartXSelection(value: $selection)
            .chartXScale(range: .plotDimension(padding: 10))
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                    AxisValueLabel()
                        .font(.caption2)
                        .foregroundStyle(Color.secondary)
                }
            }
            .frame(height: 150)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("One-minute heart rate recovery")
            .accessibilityValue("\(point.date.formatted(date: .abbreviated, time: .omitted)), \(Int(point.value.rounded())) bpm")
            .accessibilityAdjustableAction { direction in
                guard let index = points.firstIndex(where: { $0.id == point.id }) else { return }
                let next = index + (direction == .increment ? 1 : -1)
                if points.indices.contains(next) { selection = points[next].date }
            }
            .accessibilityAction(named: "Show latest") { selection = nil }
        }
    }
}
