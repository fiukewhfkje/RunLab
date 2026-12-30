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
        let bottomTrackID: String? = {
            if grade.range != nil { return "grade" }
            if speed.range != nil { return "speed" }
            if heart.range != nil { return "heart" }
            return nil
        }()

        VStack(alignment: .leading, spacing: RunLabSpacing.md) {
            if let point = selected {
                readout(point)
                Rectangle()
                    .fill(RunLabTheme.hairlineBorder)
                    .frame(height: 1)
            }

            if heart.range != nil {
                track(heart, "Heart Rate", .watchMeasured, RunLabTheme.heartRate,
                      unit: "bpm", minimumSpan: 20, floorAtZero: false, work: true,
                      showTimeAxis: bottomTrackID == "heart")
            }
            if speed.range != nil {
                track(speed, "Speed", .treadmillMeasured, RunLabTheme.speed,
                      unit: units.speedUnitShort, minimumSpan: units == .imperial ? 1.0 : 1.5,
                      floorAtZero: false, work: true,
                      showTimeAxis: bottomTrackID == "speed")
            }
            if grade.range != nil {
                track(grade, "Incline", .treadmillMeasured, RunLabTheme.incline,
                      unit: "%", minimumSpan: 2.0, floorAtZero: true, area: true,
                      showTimeAxis: bottomTrackID == "grade")
            }
            if oxygen.range != nil {
                DisclosureGroup(isExpanded: $showOxygen) {
                    plot(oxygen, title: "VO₂ Demand", unit: "mL/kg/min",
                         color: RunLabTheme.vo2, minimumSpan: 10, floorAtZero: false,
                         work: false, area: false, showTimeAxis: true)
                    .padding(.top, RunLabSpacing.xs)
                } label: {
                    HStack(spacing: RunLabSpacing.sm) {
                        Text("VO₂ Demand")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        ProvenanceBadge(provenance: .experimentalEstimate, compact: true)
                    }
                    .frame(minHeight: 44)
                }
                .tint(RunLabTheme.vo2)
            }

            if !gaps.isEmpty || !intervals.isEmpty {
                HStack(spacing: RunLabSpacing.md) {
                    if !intervals.isEmpty {
                        legendSwatch("Interval", fill: RunLabTheme.speed.opacity(0.14))
                    }
                    if !gaps.isEmpty {
                        legendSwatch("Gap", fill: Color.secondary.opacity(0.24))
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .padding(RunLabSpacing.lg)
        .runLabSurface()
    }

    private func legendSwatch(_ title: String, fill: Color) -> some View {
        HStack(spacing: RunLabSpacing.xs) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(fill)
                .frame(width: 12, height: 8)
                .accessibilityHidden(true)
            Text(title)
        }
        .accessibilityElement(children: .combine)
    }

    private func readout(_ point: SynchronizedTracePoint) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                Text(RunLabFormatting.formatDuration(seconds: point.elapsedSeconds))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
                    .accessibilityLabel("Elapsed \(Duration.seconds(point.elapsedSeconds).formatted(.units()))")
                Spacer(minLength: RunLabSpacing.xs)
                if point.isGap {
                    Text("Gap")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(RunLabTheme.warning)
                } else if scrubbedSecond == nil {
                    Text("Drag to scrub")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                if scrubbedSecond != nil {
                    Button("Reset") {
                        scrubbedSecond = nil
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RunLabTheme.tint)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Reset scrubber")
                }
            }

            let columns = Array(
                repeating: GridItem(.flexible(), spacing: RunLabSpacing.sm, alignment: .leading),
                count: typeSize.isAccessibilitySize ? 2 : (oxygen.range != nil ? 4 : 3)
            )
            LazyVGrid(columns: columns, alignment: .leading, spacing: RunLabSpacing.xs) {
                reading("HR", point.heartRateBPM, "bpm", RunLabTheme.heartRate, "Heart rate", decimals: 0)
                reading("Speed", point.speedMetersPerSecond.map {
                    RunLabFormatting.speedValue(metersPerSecond: $0, units: units)
                }, units.speedUnitShort, RunLabTheme.speed, "Speed")
                reading("Incline", point.inclinePercent, "%", RunLabTheme.incline, "Incline")
                if oxygen.range != nil {
                    reading("VO₂", point.estimatedVO2MLKgMin, "", RunLabTheme.vo2, "Estimated VO₂")
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 1.0 : -1.0
                selection.wrappedValue = point.elapsedSeconds + step
            }
        }
    }

    private func reading(_ name: String, _ value: Double?, _ unit: String, _ color: Color,
                         _ label: String, decimals: Int = 1) -> some View {
        let formatted = value.map { $0.formatted(.number.precision(.fractionLength(decimals))) }
        let spokenValue = formatted.map { unit.isEmpty ? $0 : "\($0) \(unit)" } ?? "unavailable"
        return VStack(alignment: .leading, spacing: 1) {
            Text(name)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(formatted.map { unit == "%" ? "\($0)%" : $0 } ?? "—")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(formatted != nil ? color : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityLabel("\(label), \(spokenValue)")
    }

    private func track(_ data: TelemetryTrack, _ label: String, _ source: MeasurementProvenance,
                       _ color: Color, unit: String, minimumSpan: Double, floorAtZero: Bool,
                       work: Bool = false, area: Bool = false, showTimeAxis: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(color)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                if let range = data.range {
                    Text("\(range.lowerBound.formatted(.number.precision(.fractionLength(0...1))))–\(range.upperBound.formatted(.number.precision(.fractionLength(0...1)))) \(unit)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: RunLabSpacing.xs)
                if !typeSize.isAccessibilitySize {
                    ProvenanceBadge(provenance: source, compact: true)
                }
            }
            plot(data, title: label, unit: unit, color: color,
                 minimumSpan: minimumSpan, floorAtZero: floorAtZero,
                 work: work, area: area, showTimeAxis: showTimeAxis)
        }
    }

    private func plot(_ data: TelemetryTrack, title: String, unit: String, color: Color,
                      minimumSpan: Double, floorAtZero: Bool, work: Bool, area: Bool,
                      showTimeAxis: Bool) -> some View {
        let yDomain = Self.paddedDomain(
            values: data.samples.map(\.value),
            minimumSpan: minimumSpan,
            floorAtZero: floorAtZero
        )
        let summaryLabel: String = {
            if let range = data.range {
                let low = range.lowerBound.formatted(.number.precision(.fractionLength(0...1)))
                let high = range.upperBound.formatted(.number.precision(.fractionLength(0...1)))
                return "\(title), \(low) to \(high) \(unit)."
            }
            return "\(title) chart."
        }()
        return VStack(spacing: 4) {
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
                            .lineStyle(StrokeStyle(lineWidth: 1.8, lineJoin: .round))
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
            .frame(height: 96)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summaryLabel)

            if showTimeAxis {
                HStack {
                    Text("0:00")
                    Spacer()
                    Text(RunLabFormatting.formatDuration(seconds: end))
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            }
        }
    }
}
