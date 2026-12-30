import Charts
import RunLabCore
import SwiftUI

private struct TelemetryTrack {
    struct Sample: Identifiable {
        let id: Int
        let second: Double
        let value: Double
        let segment: Int
    }

    let samples: [Sample]
    let range: ClosedRange<Double>?

    init(_ trace: [SynchronizedTracePoint], value: (SynchronizedTracePoint) -> Double?) {
        var edges = Set<Int>()
        var segments = Array(repeating: 0, count: trace.count)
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
            return Sample(id: index, second: point.elapsedSeconds, value: y, segment: segments[index])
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
        return trace[min(trace.count - 1, max(0, Int((scrubbedSecond ?? 0).rounded())))]
    }

    private var selection: Binding<Double?> {
        Binding(get: { scrubbedSecond }, set: { second in
            guard let second else { return }
            scrubbedSecond = min(end, max(0, second.rounded()))
        })
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12, pinnedViews: [.sectionHeaders]) {
            Section {
                HStack {
                    if !gaps.isEmpty { Label("Signal Gap", systemImage: "rectangle.fill").foregroundStyle(.secondary) }
                    if !intervals.isEmpty {
                        Label("Work interval", systemImage: "rectangle.fill").foregroundStyle(RunLabTheme.speed)
                    }
                }
                .font(.caption)
                if heart.range != nil {
                    track(heart, "Heart rate · bpm", .watchMeasured, RunLabTheme.heartRate, work: true)
                } else {
                    Text("Heart rate not recorded — omitted").font(.footnote).foregroundStyle(.secondary)
                }
                if speed.range != nil {
                    track(speed, "Treadmill speed · \(units.speedUnitShort)", .treadmillMeasured, RunLabTheme.speed, work: true)
                }
                if grade.range != nil {
                    track(grade, "Incline · %", .treadmillMeasured, RunLabTheme.incline, area: true)
                } else {
                    Text("Incline not recorded — omitted").font(.footnote).foregroundStyle(.secondary)
                }
                if oxygen.range != nil {
                    DisclosureGroup(isExpanded: $showOxygen) {
                        plot(oxygen, color: RunLabTheme.vo2, work: false, area: false)
                    } label: {
                        VStack(alignment: .leading) {
                            Text("Estimated VO₂ demand · mL/kg/min").font(.subheadline.bold())
                            ProvenanceBadge(provenance: .experimentalEstimate, compact: true)
                        }
                        .frame(minHeight: 44)
                    }
                }
            } header: {
                if let point = selected { readout(point) }
            }
        }
        .monospacedDigit()
        .padding(12)
        .runLabSurface()
    }

    private func readout(_ point: SynchronizedTracePoint) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Elapsed \(RunLabFormatting.formatDuration(seconds: point.elapsedSeconds))").bold()
                    .accessibilityLabel("Elapsed \(Duration.seconds(point.elapsedSeconds).formatted(.units()))")
                Spacer()
                if point.isGap {
                    Text("Gap / No Signal").foregroundStyle(RunLabTheme.warning)
                } else if scrubbedSecond == nil {
                    Text("Drag to inspect").foregroundStyle(.secondary)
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
        }
        .font(.caption)
        .padding(.vertical, 8)
        .background(RunLabTheme.surfacePrimary)
        .accessibilityElement(children: .combine)
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 1.0 : -1.0
            selection.wrappedValue = point.elapsedSeconds + step
        }
    }

    private func reading(_ name: String, _ value: Double?, _ unit: String, _ color: Color,
                         _ label: String, decimals: Int = 1) -> some View {
        let number = value.map { $0.formatted(.number.precision(.fractionLength(decimals))) } ?? "—"
        return Text("\(name) \(number) \(unit)")
            .foregroundStyle(color)
            .accessibilityLabel("\(label), \(value == nil ? "unavailable" : "\(number) \(unit)")")
    }

    private func track(_ data: TelemetryTrack, _ label: String, _ source: MeasurementProvenance,
                       _ color: Color, work: Bool = false, area: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Text(label).font(.subheadline.bold())
                ProvenanceBadge(provenance: source, compact: true)
            }
            plot(data, color: color, work: work, area: area)
        }
    }

    private func plot(_ data: TelemetryTrack, color: Color, work: Bool, area: Bool) -> some View {
        VStack(spacing: 4) {
            if let range = data.range {
                Text("Range \(range.lowerBound.formatted(.number.precision(.fractionLength(0...1))))–\(range.upperBound.formatted(.number.precision(.fractionLength(0...1))))")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Chart {
                if work {
                    ForEach(intervals) { interval in
                        RectangleMark(xStart: .value("Start", interval.startOffsetSeconds),
                                      xEnd: .value("End", interval.endOffsetSeconds))
                            .foregroundStyle(RunLabTheme.speed.opacity(0.1))
                    }
                }
                ForEach(gaps.indices, id: \.self) { i in
                    RectangleMark(xStart: .value("Gap start", gaps[i].lowerBound),
                                  xEnd: .value("Gap end", gaps[i].upperBound))
                        .foregroundStyle(Color.secondary.opacity(0.22))
                }
                ForEach(data.samples) { sample in
                    if area {
                        AreaMark(x: .value("Time", sample.second), y: .value("Grade", sample.value),
                                 series: .value("Segment", sample.segment), stacking: .unstacked)
                            .foregroundStyle(color.opacity(0.16))
                    }
                    LineMark(x: .value("Time", sample.second), y: .value("Value", sample.value),
                             series: .value("Segment", sample.segment))
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                }
                if let scrubbedSecond {
                    RuleMark(x: .value("Time", scrubbedSecond))
                        .foregroundStyle(Color.primary)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .chartXScale(domain: 0...end, range: .plotDimension(startPadding: 0, endPadding: 0))
            .chartYScale(domain: .automatic(includesZero: area))
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .chartXSelection(value: selection)
            .frame(height: 100)
            HStack {
                Text("0:00")
                Spacer()
                Text(RunLabFormatting.formatDuration(seconds: end))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
