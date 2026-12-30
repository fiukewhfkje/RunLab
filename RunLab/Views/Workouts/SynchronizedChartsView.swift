import Charts
import RunLabCore
import SwiftUI

private struct TelemetryTrack {
    struct Sample: Identifiable {
        let id: Int
        let second: Double
        let value: Double
        let segment: Int
        let isSingleton: Bool
    }

    let samples: [Sample]
    let range: ClosedRange<Double>?

    init(_ trace: [SynchronizedTracePoint], value: (SynchronizedTracePoint) -> Double?) {
        var edges = Set<Int>()
        var segments = Array(repeating: 0, count: trace.count)
        var segmentCounts: [Int: Int] = [:]
        var segment = 0
        var previous: Int?
        var minimum: Int?
        var maximum: Int?
        var low = Double.infinity
        var high = -Double.infinity
        for (index, point) in trace.enumerated() {
            guard !point.isGap, let y = value(point) else {
                if let previous { edges.insert(previous) }
                previous = nil
                continue
            }
            if previous == nil {
                segment += 1
                edges.insert(index)
            }
            segments[index] = segment
            segmentCounts[segment, default: 0] += 1
            previous = index
            if y < low {
                low = y
                minimum = index
            }
            if y > high {
                high = y
                maximum = index
            }
        }
        if let previous { edges.insert(previous) }
        range = low <= high ? low...high : nil

        let limit = 360
        if edges.count < limit, let minimum { edges.insert(minimum) }
        if edges.count < limit, let maximum { edges.insert(maximum) }
        let extra = max(0, limit - edges.count)
        let pool = trace.indices.filter { segments[$0] != 0 && !edges.contains($0) }
        func evenlySpaced(_ indices: [Int], count: Int) -> [Int] {
            if indices.count <= count { return indices }
            return (0..<count).map { indices[$0 * (indices.count - 1) / max(1, count - 1)] }
        }
        let indices = evenlySpaced(edges.sorted(), count: limit) + evenlySpaced(pool, count: extra)
        samples = indices.sorted().compactMap { index in
            let point = trace[index]
            guard let y = value(point) else { return nil }
            let seg = segments[index]
            return Sample(id: index, second: point.elapsedSeconds, value: y, segment: seg,
                          isSingleton: segmentCounts[seg] == 1)
        }
    }
}

struct SynchronizedChartsView: View {
    let trace: [SynchronizedTracePoint]
    let intervals: [DetectedInterval]
    let units: UnitPreference

    private let heart: TelemetryTrack
    private let speed: TelemetryTrack
    private let grade: TelemetryTrack
    private let oxygen: TelemetryTrack
    private let gaps: [ClosedRange<Double>]
    private let end: Double

    @State private var scrubbedSecond: Double?
    @State private var showOxygen = false
    @Environment(\.dynamicTypeSize) private var typeSize

    init(trace: [SynchronizedTracePoint], intervals: [DetectedInterval], units: UnitPreference) {
        self.trace = trace
        self.intervals = intervals
        self.units = units
        heart = TelemetryTrack(trace) { $0.heartRateBPM }
        speed = TelemetryTrack(trace) { point in
            point.speedMetersPerSecond.map { RunLabFormatting.speedValue(metersPerSecond: $0, units: units) }
        }
        grade = TelemetryTrack(trace) { $0.inclinePercent }
        oxygen = TelemetryTrack(trace) { $0.estimatedVO2MLKgMin }
        let maximum = max(1, trace.last?.elapsedSeconds ?? 0)
        end = maximum
        var bands: [ClosedRange<Double>] = []
        var start: Double?
        for point in trace {
            if point.isGap {
                if start == nil { start = max(0, point.elapsedSeconds - 0.5) }
            } else if let left = start {
                bands.append(left...(point.elapsedSeconds - 0.5))
                start = nil
            }
        }
        if let start { bands.append(start...maximum) }
        gaps = bands
    }

    private var selected: SynchronizedTracePoint? {
        guard !trace.isEmpty else { return nil }
        return nearestTracePoint(to: scrubbedSecond ?? 0)
    }

    private func nearestTracePoint(to target: Double) -> SynchronizedTracePoint? {
        guard !trace.isEmpty else { return nil }
        var low = 0
        var high = trace.count - 1
        while low < high {
            let mid = (low + high) / 2
            if trace[mid].elapsedSeconds < target {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low == 0 { return trace[0] }
        let prev = trace[low - 1]
        let curr = trace[low]
        return abs(prev.elapsedSeconds - target) <= abs(curr.elapsedSeconds - target) ? prev : curr
    }

    private static func paddedDomain(
        values: [Double],
        minimumSpan: Double,
        floorAtZero: Bool
    ) -> ClosedRange<Double> {
        guard let rawMin = values.min(), let rawMax = values.max() else {
            return 0...max(1, minimumSpan)
        }
        let rawSpan = max(0, rawMax - rawMin)
        var lower: Double
        var upper: Double
        if rawSpan >= minimumSpan {
            let pad = rawSpan * 0.1
            lower = rawMin - pad
            upper = rawMax + pad
        } else {
            let center = (rawMin + rawMax) / 2
            lower = center - minimumSpan / 2
            upper = center + minimumSpan / 2
        }
        if floorAtZero && rawMin >= 0 && lower < 0 {
            lower = 0
            upper = max(upper, minimumSpan)
        }
        if upper <= lower {
            upper = lower + max(1, minimumSpan)
        }
        return lower...upper
    }

    private var selection: Binding<Double?> {
        Binding(get: { scrubbedSecond }, set: { second in
            guard let second else { return }
            scrubbedSecond = min(end, max(0, second))
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let point = selected {
                readout(point)
                Divider()
            }
            if !gaps.isEmpty || !intervals.isEmpty {
                HStack(spacing: RunLabSpacing.md) {
                    if !gaps.isEmpty {
                        legendSwatch("Signal Gap", fill: Color.secondary.opacity(0.22))
                    }
                    if !intervals.isEmpty {
                        legendSwatch("Work interval", fill: RunLabTheme.speed.opacity(0.10))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if heart.range != nil {
                track(heart, "Heart rate · bpm", .watchMeasured, RunLabTheme.heartRate,
                      unit: "bpm", minimumSpan: 20, floorAtZero: false, work: true)
            } else {
                Text("Heart rate not recorded — omitted").font(.footnote).foregroundStyle(.secondary)
            }
            if speed.range != nil {
                track(speed, "Treadmill speed · \(units.speedUnitShort)", .treadmillMeasured, RunLabTheme.speed,
                      unit: units.speedUnitShort, minimumSpan: units == .imperial ? 1.0 : 1.5,
                      floorAtZero: false, work: true)
            }
            if grade.range != nil {
                track(grade, "Incline · %", .treadmillMeasured, RunLabTheme.incline,
                      unit: "%", minimumSpan: 2.0, floorAtZero: true, area: true)
            } else {
                Text("Incline not recorded — omitted").font(.footnote).foregroundStyle(.secondary)
            }
            if oxygen.range != nil {
                DisclosureGroup(isExpanded: $showOxygen) {
                    plot(oxygen, title: "Estimated VO₂ demand", unit: "mL/kg/min",
                         color: RunLabTheme.vo2, minimumSpan: 10, floorAtZero: false, work: false, area: false)
                } label: {
                    VStack(alignment: .leading) {
                        Text("Estimated VO₂ demand · mL/kg/min").font(.subheadline.bold())
                        ProvenanceBadge(provenance: .experimentalEstimate, compact: true)
                    }
                    .frame(minHeight: 44)
                }
            }
        }
        .monospacedDigit()
        .padding(12)
        .runLabSurface()
    }

    private func legendSwatch(_ title: String, fill: Color) -> some View {
        HStack(spacing: RunLabSpacing.xs) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(fill)
                .frame(width: 14, height: 10)
                .accessibilityHidden(true)
            Text(title)
        }
        .accessibilityElement(children: .combine)
    }

    private func readout(_ point: SynchronizedTracePoint) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                Text("Elapsed \(RunLabFormatting.formatDuration(seconds: point.elapsedSeconds))").bold()
                    .accessibilityLabel("Elapsed \(Duration.seconds(point.elapsedSeconds).formatted(.units()))")
                Spacer()
                if point.isGap {
                    Text("Gap / No Signal").foregroundStyle(RunLabTheme.warning)
                } else if scrubbedSecond == nil {
                    Text("Drag chart to inspect").foregroundStyle(.secondary)
                }
                if scrubbedSecond != nil {
                    Button("Reset") {
                        scrubbedSecond = nil
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RunLabTheme.tint)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Reset chart inspection")
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading),
                                     count: typeSize.isAccessibilitySize ? 1 : 2), alignment: .leading) {
                reading("HR", point.heartRateBPM, "bpm", RunLabTheme.heartRate, "Watch heart rate", decimals: 0)
                reading("Speed", point.speedMetersPerSecond.map {
                    RunLabFormatting.speedValue(metersPerSecond: $0, units: units)
                }, units.speedUnitShort, RunLabTheme.speed, "Treadmill speed")
                reading("Incline", point.inclinePercent, "%", RunLabTheme.incline, "Treadmill incline")
                reading("Est. VO₂", point.estimatedVO2MLKgMin, "mL/kg/min", RunLabTheme.vo2, "Experimental oxygen demand")
            }
            .accessibilityElement(children: .combine)
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 1.0 : -1.0
                selection.wrappedValue = point.elapsedSeconds + step
            }
        }
        .font(.caption)
        .padding(.vertical, 4)
        .background(RunLabTheme.surfacePrimary)
    }

    private func reading(_ name: String, _ value: Double?, _ unit: String, _ color: Color,
                         _ label: String, decimals: Int = 1) -> some View {
        let formatted = value.map { $0.formatted(.number.precision(.fractionLength(decimals))) }
        let displayText = formatted.map { "\(name) \($0) \(unit)" } ?? "\(name) —"
        let spokenValue = formatted.map { "\($0) \(unit)" } ?? "unavailable"
        return Text(displayText)
            .foregroundStyle(color)
            .accessibilityLabel("\(label), \(spokenValue)")
    }

    private func track(_ data: TelemetryTrack, _ label: String, _ source: MeasurementProvenance,
                       _ color: Color, unit: String, minimumSpan: Double, floorAtZero: Bool,
                       work: Bool = false, area: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Text(label).font(.subheadline.bold())
                ProvenanceBadge(provenance: source, compact: true)
            }
            plot(data, title: label, unit: unit, color: color,
                 minimumSpan: minimumSpan, floorAtZero: floorAtZero, work: work, area: area)
        }
    }

    private func plot(_ data: TelemetryTrack, title: String, unit: String, color: Color,
                      minimumSpan: Double, floorAtZero: Bool, work: Bool, area: Bool) -> some View {
        let yDomain = Self.paddedDomain(
            values: data.samples.map(\.value),
            minimumSpan: minimumSpan,
            floorAtZero: floorAtZero
        )
        let summaryLabel: String = {
            if let range = data.range {
                let low = range.lowerBound.formatted(.number.precision(.fractionLength(0...1)))
                let high = range.upperBound.formatted(.number.precision(.fractionLength(0...1)))
                return "\(title) chart, range \(low) to \(high) \(unit). Use the synchronized readout above to inspect values."
            }
            return "\(title) chart."
        }()
        return VStack(spacing: 4) {
            if let range = data.range {
                Text("Range \(range.lowerBound.formatted(.number.precision(.fractionLength(0...1))))–\(range.upperBound.formatted(.number.precision(.fractionLength(0...1))))")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Chart {
                if work {
                    ForEach(intervals) { interval in
                        RectangleMark(xStart: .value("Start", interval.startOffsetSeconds),
                                      xEnd: .value("End", interval.endOffsetSeconds))
                            .foregroundStyle(RunLabTheme.speed.opacity(0.10))
                    }
                }
                ForEach(gaps.indices, id: \.self) { i in
                    RectangleMark(xStart: .value("Gap start", gaps[i].lowerBound),
                                  xEnd: .value("Gap end", gaps[i].upperBound))
                        .foregroundStyle(Color.secondary.opacity(0.22))
                }
                ForEach(data.samples) { sample in
                    if area && !sample.isSingleton {
                        AreaMark(x: .value("Time", sample.second), y: .value("Grade", sample.value),
                                 series: .value("Segment", sample.segment), stacking: .unstacked)
                            .foregroundStyle(color.opacity(0.16))
                    }
                    if sample.isSingleton {
                        PointMark(x: .value("Time", sample.second), y: .value("Value", sample.value))
                            .foregroundStyle(color)
                            .symbolSize(24)
                    } else {
                        LineMark(x: .value("Time", sample.second), y: .value("Value", sample.value),
                                 series: .value("Segment", sample.segment))
                            .foregroundStyle(color)
                            .lineStyle(StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                    }
                }
                if scrubbedSecond != nil, let point = selected {
                    RuleMark(x: .value("Time", point.elapsedSeconds))
                        .foregroundStyle(Color.primary)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .chartXScale(domain: 0...end, range: .plotDimension(startPadding: 0, endPadding: 0))
            .chartYScale(domain: yDomain)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .chartXSelection(value: selection)
            .frame(height: 100)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summaryLabel)
            HStack {
                Text("0:00")
                Spacer()
                Text(RunLabFormatting.formatDuration(seconds: end))
            }
            .accessibilityHidden(true)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
