import RunLabCore
import SwiftUI

struct SegmentInspectorView: View {
    let session: MatchedRunSession
    let analysis: WorkoutAnalysisSnapshot
    let profile: UserPhysiologyProfile
    let units: UnitPreference
    let initialRange: ClosedRange<Double>?

    private let hrSeries: (segments: [[TimelinePoint]], range: ClosedRange<Double>?)
    private let spdSeries: (segments: [[TimelinePoint]], range: ClosedRange<Double>?)
    private let pauseBands: [ClosedRange<Double>]

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var startSeconds: Double = 0
    @State private var endSeconds: Double = 60
    @State private var didInitializeRange = false
    @State private var cachedResult: SegmentAnalysisResult?

    init(
        session: MatchedRunSession,
        analysis: WorkoutAnalysisSnapshot,
        profile: UserPhysiologyProfile,
        units: UnitPreference,
        initialRange: ClosedRange<Double>? = nil
    ) {
        self.session = session
        self.analysis = analysis
        self.profile = profile
        self.units = units
        self.initialRange = initialRange

        let origin = session.healthKitWorkout?.startDate ?? session.startDate
        let duration = max(1.0, (session.healthKitWorkout?.endDate ?? session.endDate).timeIntervalSince(origin))
        if let initialRange {
            let rawStart = initialRange.lowerBound.isFinite ? initialRange.lowerBound : 0
            let rawEnd = initialRange.upperBound.isFinite ? initialRange.upperBound : duration
            let minSpan = min(duration, min(30.0, max(1.0, rawEnd - rawStart)))
            let safeStart = max(0, min(max(0, duration - minSpan), rawStart))
            let safeEnd = max(min(duration, safeStart + minSpan), min(duration, rawEnd))
            _startSeconds = State(initialValue: safeStart)
            _endSeconds = State(initialValue: safeEnd)
            _didInitializeRange = State(initialValue: true)
        }
        let pauses = WorkoutTelemetryFormatting.mergedPauseIntervals(for: session).compactMap { win -> ClosedRange<Double>? in
            let s = max(0, win.start.timeIntervalSince(origin))
            let e = min(duration, win.end.timeIntervalSince(origin))
            return e - s >= 3 ? s...e : nil
        }
        self.pauseBands = pauses

        let traceHR = Self.buildTimelineSegments(trace: analysis.synchronizedTrace) { $0.heartRateBPM }
        if traceHR.range != nil {
            self.hrSeries = traceHR
        } else if let watch = session.healthKitWorkout, !watch.heartRateSamples.isEmpty {
            let pts = watch.heartRateSamples.compactMap { sample -> TimelinePoint? in
                guard sample.bpm.isFinite, sample.bpm > 0 else { return nil }
                let sec = sample.timestamp.timeIntervalSince(origin)
                guard sec >= 0, sec <= duration else { return nil }
                return TimelinePoint(elapsed: sec, value: sample.bpm)
            }
            self.hrSeries = Self.buildTimedTimelineSegments(points: pts, pauseBands: pauses, gapThreshold: 20)
        } else {
            self.hrSeries = traceHR
        }

        let traceSpd = Self.buildTimelineSegments(trace: analysis.synchronizedTrace) { $0.speedMetersPerSecond }
        if traceSpd.range != nil {
            self.spdSeries = traceSpd
        } else {
            let watchSpd = WorkoutTelemetryFormatting.watchSpeedSamples(for: session, origin: origin, end: duration)
            let pts = watchSpd.points.map { TimelinePoint(elapsed: $0.second, value: $0.speedMPS) }
            self.spdSeries = Self.buildTimedTimelineSegments(points: pts, pauseBands: pauses, gapThreshold: watchSpd.gapThreshold)
        }
    }

    private struct SegmentPreset: Identifiable {
        let id: String
        let title: String
        let start: Double
        let end: Double
    }

    private struct TimelinePoint {
        let elapsed: Double
        let value: Double
    }

    private var totalDuration: Double {
        let origin = session.healthKitWorkout?.startDate ?? session.startDate
        let endDate = session.healthKitWorkout?.endDate ?? session.endDate
        return max(0, endDate.timeIntervalSince(origin))
    }

    private var stepSeconds: Double {
        totalDuration >= 60 ? 5.0 : max(1.0, (totalDuration / 4.0).rounded(.down))
    }

    private var minimumSpan: Double {
        guard totalDuration > 0 else { return 0 }
        if let initialRange {
            let span = max(1.0, initialRange.upperBound - initialRange.lowerBound)
            return min(totalDuration, min(30.0, span))
        }
        return min(30.0, totalDuration)
    }

    private var clampedStart: Double {
        min(max(0, startSeconds), max(0, totalDuration - minimumSpan))
    }

    private var clampedEnd: Double {
        max(min(totalDuration, endSeconds), min(totalDuration, clampedStart + minimumSpan))
    }

    private var currentResult: SegmentAnalysisResult {
        if let cachedResult { return cachedResult }
        return WorkoutAnalyzer.analyzeSegment(
            session: session,
            startElapsedSeconds: clampedStart,
            endElapsedSeconds: clampedEnd,
            profile: profile
        )
    }

    private var presets: [SegmentPreset] {
        guard totalDuration > 0 else { return [] }
        let half = totalDuration / 2.0
        var items: [SegmentPreset] = [
            SegmentPreset(id: "first_half", title: "1st Half", start: 0, end: half),
            SegmentPreset(id: "second_half", title: "2nd Half", start: half, end: totalDuration),
            SegmentPreset(id: "middle_50", title: "Mid 50%", start: totalDuration * 0.25, end: totalDuration * 0.75)
        ]

        if session.isIndoorRun, let intervals = analysis.intervals.value?.intervals {
            for interval in intervals.prefix(3) {
                let s = max(0, min(max(0, totalDuration - minimumSpan), interval.startOffsetSeconds))
                let e = max(min(totalDuration, s + minimumSpan), min(totalDuration, interval.endOffsetSeconds))
                guard e > s else { continue }
                items.append(
                    SegmentPreset(
                        id: "interval_\(interval.id)",
                        title: "Int \(interval.id)",
                        start: s,
                        end: e
                    )
                )
            }
        }
        return items
    }

    private var startSliderBinding: Binding<Double> {
        Binding(
            get: { clampedStart },
            set: { proposed in
                let rounded = proposed.rounded()
                let maxAllowed = max(0, clampedEnd - minimumSpan)
                startSeconds = min(max(0, rounded), maxAllowed)
            }
        )
    }

    private var endSliderBinding: Binding<Double> {
        Binding(
            get: { clampedEnd },
            set: { proposed in
                let rounded = proposed >= totalDuration - 0.5 ? totalDuration : proposed.rounded()
                let minAllowed = min(totalDuration, clampedStart + minimumSpan)
                endSeconds = max(minAllowed, min(totalDuration, rounded))
            }
        )
    }

    var body: some View {
        let result = currentResult
        VStack(alignment: .leading, spacing: RunLabSpacing.lg) {
            rangeHeader(result)
            presetStrip
            rangeTimeline
            rangeControls
            Divider()
            telemetryGrid(result)
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            initializeRangeIfNeeded()
            recomputeResult()
        }
        .onChange(of: session.id) {
            didInitializeRange = false
            initializeRangeIfNeeded()
            recomputeResult()
        }
        .onChange(of: initialRange) {
            didInitializeRange = false
            initializeRangeIfNeeded()
            recomputeResult()
        }
        .onChange(of: startSeconds) {
            recomputeResult()
        }
        .onChange(of: endSeconds) {
            recomputeResult()
        }
    }

    private func initializeRangeIfNeeded() {
        guard !didInitializeRange else { return }
        if let initialRange, totalDuration > 0 {
            let rawStart = initialRange.lowerBound.isFinite ? initialRange.lowerBound : 0
            let rawEnd = initialRange.upperBound.isFinite ? initialRange.upperBound : totalDuration
            let safeStart = max(0, min(max(0, totalDuration - minimumSpan), rawStart))
            let safeEnd = max(min(totalDuration, safeStart + minimumSpan), min(totalDuration, rawEnd))
            startSeconds = safeStart
            endSeconds = safeEnd
        } else {
            startSeconds = 0
            endSeconds = totalDuration
        }
        didInitializeRange = true
    }

    private func recomputeResult() {
        cachedResult = WorkoutAnalyzer.analyzeSegment(
            session: session,
            startElapsedSeconds: clampedStart,
            endElapsedSeconds: clampedEnd,
            profile: profile
        )
    }

    private func isActivePreset(_ preset: SegmentPreset) -> Bool {
        abs(clampedStart - preset.start) < 0.5 && abs(clampedEnd - preset.end) < 0.5
    }

    private func applyPreset(_ preset: SegmentPreset) {
        let safeStart = max(0, min(max(0, totalDuration - minimumSpan), preset.start))
        let safeEnd = max(min(totalDuration, safeStart + minimumSpan), min(totalDuration, preset.end))
        startSeconds = safeStart
        endSeconds = safeEnd
    }

    private func rangeHeader(_ result: SegmentAnalysisResult) -> some View {
        let coveragePct = Int((min(1, max(0, result.sampleCoverageRatio)) * 100).rounded())
        let readoutText = "\(formatTime(result.startOffsetSeconds)) – \(formatTime(result.endOffsetSeconds))"

        let paused = max(0, result.endOffsetSeconds - result.startOffsetSeconds - result.durationSeconds).rounded()
        let coverageLabel = result.durationSeconds > 0 ? ", \(coveragePct) percent data" : ""
        return VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: RunLabSpacing.xs) {
                    Text("\(readoutText) · \(formatTime(result.durationSeconds))")
                        .font(.headline.weight(.bold))
                        .fontDesign(.rounded)
                        .foregroundStyle(.primary)
                    if result.hasGap {
                        Text("Signal gap · \(coveragePct)%")
                            .font(.caption.weight(.semibold))
                            .fontDesign(.rounded)
                            .foregroundStyle(RunLabTheme.warning)
                    } else if result.durationSeconds > 0 && coveragePct < 100 {
                        Text("\(coveragePct)% data")
                            .font(.caption.weight(.medium))
                            .fontDesign(.rounded)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                HStack(alignment: .center, spacing: RunLabSpacing.sm) {
                    Text(readoutText)
                        .font(.headline.weight(.bold))
                        .fontDesign(.rounded)
                        .foregroundStyle(.primary)
                    Text(formatTime(result.durationSeconds))
                        .font(.subheadline.weight(.medium))
                        .fontDesign(.rounded)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: RunLabSpacing.xs)
                    if result.hasGap {
                        Text("Signal gap · \(coveragePct)%")
                            .font(.caption.weight(.semibold))
                            .fontDesign(.rounded)
                            .foregroundStyle(RunLabTheme.warning)
                    } else if result.durationSeconds > 0 && coveragePct < 100 {
                        Text("\(coveragePct)% data")
                            .font(.caption.weight(.medium))
                            .fontDesign(.rounded)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if paused > 0 {
                Text("Paused · \(formatTime(paused))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "Segment \(Duration.seconds(result.startOffsetSeconds).formatted(.units())) to \(Duration.seconds(result.endOffsetSeconds).formatted(.units())), \(formatTime(result.durationSeconds)) active, \(formatTime(paused)) paused\(coverageLabel)\(result.hasGap ? ", signal gap" : "")"
        )
    }

    private var presetStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: RunLabSpacing.sm) {
                ForEach(presets) { preset in
                    let active = isActivePreset(preset)
                    Button {
                        applyPreset(preset)
                    } label: {
                        Text(preset.title)
                            .font(.caption.weight(.semibold))
                            .fontDesign(.rounded)
                            .foregroundStyle(active ? RunLabTheme.onTint : Color.primary)
                            .padding(.horizontal, RunLabSpacing.md)
                            .padding(.vertical, 6)
                            .background(
                                active ? RunLabTheme.tint : RunLabTheme.surfaceElevated,
                                in: Capsule()
                            )
                            .overlay {
                                if !active {
                                    Capsule().strokeBorder(RunLabTheme.hairlineBorder, lineWidth: 1)
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(preset.title), \(formatTime(preset.start)) to \(formatTime(preset.end))")
                    .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
    }

    private var rangeTimeline: some View {
        let duration = max(1.0, totalDuration)

        return VStack(spacing: 4) {
            Canvas { context, size in
                func xFor(_ seconds: Double) -> CGFloat {
                    CGFloat(min(1, max(0, seconds / duration))) * size.width
                }

                let startX = xFor(clampedStart)
                let endX = xFor(clampedEnd)

                // Shade pauses subtly across timeline
                for band in pauseBands {
                    let left = xFor(band.lowerBound)
                    let right = xFor(band.upperBound)
                    if right > left {
                        context.fill(
                            Path(CGRect(x: left, y: 0, width: right - left, height: size.height)),
                            with: .color(Color.secondary.opacity(0.16))
                        )
                    }
                }

                // Draw Speed and HR traces across full duration
                if let range = spdSeries.range {
                    drawMiniLine(
                        context: &context,
                        size: size,
                        segments: spdSeries.segments,
                        range: range,
                        minimumSpan: 0.5,
                        color: RunLabTheme.speed,
                        xFor: xFor
                    )
                }
                if let range = hrSeries.range {
                    drawMiniLine(
                        context: &context,
                        size: size,
                        segments: hrSeries.segments,
                        range: range,
                        minimumSpan: 20,
                        color: RunLabTheme.heartRate,
                        xFor: xFor
                    )
                }

                // Dim outside regions
                if startX > 0 {
                    context.fill(
                        Path(CGRect(x: 0, y: 0, width: startX, height: size.height)),
                        with: .color(RunLabTheme.canvasBackground.opacity(0.68))
                    )
                }
                if endX < size.width {
                    context.fill(
                        Path(CGRect(x: endX, y: 0, width: size.width - endX, height: size.height)),
                        with: .color(RunLabTheme.canvasBackground.opacity(0.68))
                    )
                }

                // Highlight selected border
                let selectionRect = CGRect(
                    x: startX,
                    y: 1.5,
                    width: max(3, endX - startX),
                    height: size.height - 3
                )
                context.stroke(
                    Path(roundedRect: selectionRect, cornerRadius: 8),
                    with: .color(RunLabTheme.tint),
                    lineWidth: 2
                )
            }
            .frame(height: 68)
            .background(
                RunLabTheme.surfacePrimary,
                in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
            )
            .clipShape(RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
                    .strokeBorder(RunLabTheme.hairlineBorder, lineWidth: 1)
            }
            .accessibilityHidden(true)

            HStack {
                Text("0:00")
                Spacer()
                Text(formatTime(totalDuration))
            }
            .font(.caption2.weight(.medium))
            .fontDesign(.rounded)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
    }

    private static func buildTimelineSegments(
        trace: [SynchronizedTracePoint],
        value: (SynchronizedTracePoint) -> Double?
    ) -> (segments: [[TimelinePoint]], range: ClosedRange<Double>?) {
        var segments: [[TimelinePoint]] = []
        var current: [TimelinePoint] = []
        var low = Double.infinity
        var high = -Double.infinity

        for point in trace {
            guard !point.isGap, let y = value(point), y.isFinite else {
                if !current.isEmpty {
                    segments.append(current)
                    current = []
                }
                continue
            }
            current.append(TimelinePoint(elapsed: point.elapsedSeconds, value: y))
        }
        if !current.isEmpty {
            segments.append(current)
        }

        // Light 3-point moving-average smoothing strictly inside contiguous non-gap segments
        let smoothedSegments: [[TimelinePoint]] = segments.map { seg in
            guard seg.count >= 3 else { return seg }
            var out = seg
            for i in 1..<(seg.count - 1) {
                out[i] = TimelinePoint(
                    elapsed: seg[i].elapsed,
                    value: (seg[i - 1].value + seg[i].value + seg[i + 1].value) / 3.0
                )
            }
            return out
        }

        for seg in smoothedSegments {
            for pt in seg {
                low = min(low, pt.value)
                high = max(high, pt.value)
            }
        }
        let range = low <= high ? low...high : nil
        return (smoothedSegments, range)
    }

    private static func buildTimedTimelineSegments(
        points: [TimelinePoint],
        pauseBands: [ClosedRange<Double>],
        gapThreshold: Double
    ) -> (segments: [[TimelinePoint]], range: ClosedRange<Double>?) {
        let sorted = points.sorted { $0.elapsed < $1.elapsed }
        var segments: [[TimelinePoint]] = []
        var current: [TimelinePoint] = []
        var low = Double.infinity
        var high = -Double.infinity
        for point in sorted {
            if let prev = current.last {
                let crossesPause = pauseBands.contains { $0.lowerBound < point.elapsed && $0.upperBound > prev.elapsed }
                if crossesPause || point.elapsed - prev.elapsed >= gapThreshold {
                    segments.append(current)
                    current = []
                }
            }
            low = min(low, point.value)
            high = max(high, point.value)
            current.append(point)
        }
        if !current.isEmpty { segments.append(current) }
        return (segments, low <= high ? low...high : nil)
    }

    private func drawMiniLine(
        context: inout GraphicsContext,
        size: CGSize,
        segments: [[TimelinePoint]],
        range: ClosedRange<Double>,
        minimumSpan: Double,
        color: Color,
        xFor: (Double) -> CGFloat
    ) {
        let pad: CGFloat = 8
        let usableHeight = max(1, size.height - pad * 2)
        let rawSpan = range.upperBound - range.lowerBound
        let lower: Double
        let upper: Double
        if rawSpan >= minimumSpan {
            let margin = rawSpan * 0.12
            lower = range.lowerBound - margin
            upper = range.upperBound + margin
        } else {
            let mid = (range.lowerBound + range.upperBound) / 2
            lower = mid - minimumSpan / 2
            upper = mid + minimumSpan / 2
        }
        let span = max(0.0001, upper - lower)

        for segment in segments {
            guard segment.count >= 2 else { continue }
            let points: [CGPoint] = segment.map { pt in
                let x = xFor(pt.elapsed)
                let fraction = min(1, max(0, (pt.value - lower) / span))
                let y = size.height - pad - CGFloat(fraction) * usableHeight
                return CGPoint(x: x, y: y)
            }

            // Smooth Catmull-Rom cubic Bezier path
            var linePath = Path()
            linePath.move(to: points[0])
            for i in 0..<(points.count - 1) {
                let p0 = points[max(0, i - 1)]
                let p1 = points[i]
                let p2 = points[i + 1]
                let p3 = points[min(points.count - 1, i + 2)]
                let c1 = CGPoint(
                    x: p1.x + (p2.x - p0.x) / 6.0,
                    y: min(size.height - pad, max(pad, p1.y + (p2.y - p0.y) / 6.0))
                )
                let c2 = CGPoint(
                    x: p2.x - (p3.x - p1.x) / 6.0,
                    y: min(size.height - pad, max(pad, p2.y - (p3.y - p1.y) / 6.0))
                )
                linePath.addCurve(to: p2, control1: c1, control2: c2)
            }

            var fillPath = linePath
            if let last = points.last, let first = points.first {
                fillPath.addLine(to: CGPoint(x: last.x, y: size.height))
                fillPath.addLine(to: CGPoint(x: first.x, y: size.height))
                fillPath.closeSubpath()
                context.fill(
                    fillPath,
                    with: .linearGradient(
                        Gradient(colors: [color.opacity(0.24), color.opacity(0.0)]),
                        startPoint: CGPoint(x: 0, y: pad),
                        endPoint: CGPoint(x: 0, y: size.height)
                    )
                )
            }

            context.stroke(
                linePath,
                with: .color(color.opacity(0.95)),
                style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
            )
        }
    }

    private var rangeControls: some View {
        let startUpper = max(0, totalDuration - minimumSpan)
        let endLower = min(minimumSpan, totalDuration)

        return VStack(alignment: .leading, spacing: RunLabSpacing.sm) {
            boundControl(
                title: "Start",
                value: clampedStart,
                canDecrement: clampedStart > 0,
                canIncrement: clampedStart + stepSeconds <= max(0, clampedEnd - minimumSpan),
                decrementAction: {
                    startSeconds = max(0, clampedStart - stepSeconds)
                },
                incrementAction: {
                    let maxAllowed = max(0, clampedEnd - minimumSpan)
                    startSeconds = min(maxAllowed, clampedStart + stepSeconds)
                },
                decrementLabel: "Move segment start earlier by \(Int(stepSeconds)) seconds",
                incrementLabel: "Move segment start later by \(Int(stepSeconds)) seconds",
                sliderRange: startUpper >= stepSeconds ? (0...startUpper) : nil,
                sliderBinding: startSliderBinding
            )

            boundControl(
                title: "End",
                value: clampedEnd,
                canDecrement: clampedEnd - stepSeconds >= min(totalDuration, clampedStart + minimumSpan),
                canIncrement: clampedEnd < totalDuration,
                decrementAction: {
                    let minAllowed = min(totalDuration, clampedStart + minimumSpan)
                    endSeconds = max(minAllowed, clampedEnd - stepSeconds)
                },
                incrementAction: {
                    endSeconds = min(totalDuration, clampedEnd + stepSeconds)
                },
                decrementLabel: "Move segment end earlier by \(Int(stepSeconds)) seconds",
                incrementLabel: "Move segment end later by \(Int(stepSeconds)) seconds",
                sliderRange: totalDuration > endLower ? (endLower...totalDuration) : nil,
                sliderBinding: endSliderBinding
            )
        }
    }

    private func boundControl(
        title: String,
        value: Double,
        canDecrement: Bool,
        canIncrement: Bool,
        decrementAction: @escaping () -> Void,
        incrementAction: @escaping () -> Void,
        decrementLabel: String,
        incrementLabel: String,
        sliderRange: ClosedRange<Double>?,
        sliderBinding: Binding<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            let headerLayout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: RunLabSpacing.xs))
                : AnyLayout(HStackLayout(alignment: .center, spacing: RunLabSpacing.sm))

            headerLayout {
                HStack(spacing: RunLabSpacing.sm) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(formatTime(value))
                        .font(.subheadline.weight(.bold))
                        .fontDesign(.rounded)
                        .foregroundStyle(.primary)
                }

                if !typeSize.isAccessibilitySize {
                    Spacer(minLength: RunLabSpacing.xs)
                }

                HStack(spacing: RunLabSpacing.xs) {
                    stepButton(systemImage: "minus", enabled: canDecrement, label: decrementLabel, action: decrementAction)
                    stepButton(systemImage: "plus", enabled: canIncrement, label: incrementLabel, action: incrementAction)
                }
            }

            if let sliderRange, sliderRange.upperBound > sliderRange.lowerBound {
                Slider(value: sliderBinding, in: sliderRange)
                    .tint(RunLabTheme.tint)
                    .accessibilityLabel(title)
                    .accessibilityValue(Duration.seconds(value).formatted(.units()))
            }
        }
    }

    private func stepButton(
        systemImage: String,
        enabled: Bool,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.caption.weight(.bold))
                .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.45))
                .frame(minWidth: 44, minHeight: 44)
                .background(
                    RunLabTheme.surfaceElevated,
                    in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private struct MetricTile: Identifiable {
        let id: String
        let title: String
        let value: String
        let subtitle: String?
        let accent: Color?
    }

    private func telemetryGrid(_ result: SegmentAnalysisResult) -> some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: RunLabSpacing.sm, alignment: .topLeading),
            count: typeSize.isAccessibilitySize ? 1 : 2
        )

        var tiles: [MetricTile] = [
            MetricTile(
                id: "duration",
                title: "Active Time",
                value: formatTime(result.durationSeconds),
                subtitle: nil,
                accent: nil
            )
        ]

        if session.activity.usesDistance, let distance = result.distanceMeters ?? segmentFallbackDistance(result) {
            tiles.append(
                MetricTile(
                    id: "distance",
                    title: "Distance",
                    value: WorkoutTelemetryFormatting.formatDistance(meters: distance, activity: session.activity, units: units),
                    subtitle: nil,
                    accent: nil
                )
            )
        }

        if session.activity.usesDistance, let speed = result.averageSpeedMetersPerSecond ?? segmentFallbackSpeed(result) {
            let mode = WorkoutTelemetryFormatting.speedDisplayMode(for: session.activity)
            let formatted = WorkoutTelemetryFormatting.formatSpeedOrPace(metersPerSecond: speed, activity: session.activity, units: units)
            tiles.append(
                MetricTile(
                    id: "pace",
                    title: mode == .speed ? "Speed" : "Pace",
                    value: formatted,
                    subtitle: mode == .speed ? nil : RunLabFormatting.formatSpeed(metersPerSecond: speed, units: units),
                    accent: RunLabTheme.speed
                )
            )
        }

        if let grade = result.averageInclinePercent, session.activity != .swimming {
            tiles.append(
                MetricTile(
                    id: "grade",
                    title: "Grade",
                    value: RunLabFormatting.formatGrade(percent: grade),
                    subtitle: nil,
                    accent: RunLabTheme.incline
                )
            )
        }

        if session.isIndoorRun, let flatPace = flatAdjustedPace(result) {
            tiles.append(
                MetricTile(
                    id: "flat_pace",
                    title: "Flat Pace",
                    value: flatPace,
                    subtitle: flatAdjustedPaceDelta(result),
                    accent: nil
                )
            )
        }

        if let stepInfo = segmentStepMetrics(result) {
            tiles.append(
                MetricTile(
                    id: "steps",
                    title: "Steps",
                    value: number(stepInfo.steps, 0),
                    subtitle: stepInfo.cadenceSPM.map { "\(number($0, 0)) spm" },
                    accent: nil
                )
            )
        }

        switch (result.averageHeartRateBPM, result.peakHeartRateBPM) {
        case let (avg?, peak?):
            tiles.append(
                MetricTile(
                    id: "hr",
                    title: "Heart Rate",
                    value: "\(number(avg, 0)) / \(number(peak, 0))",
                    subtitle: "avg / peak bpm",
                    accent: RunLabTheme.heartRate
                )
            )
        case let (avg?, nil):
            tiles.append(
                MetricTile(
                    id: "hr",
                    title: "Avg HR",
                    value: "\(number(avg, 0)) bpm",
                    subtitle: nil,
                    accent: RunLabTheme.heartRate
                )
            )
        case let (nil, peak?):
            tiles.append(
                MetricTile(
                    id: "hr",
                    title: "Peak HR",
                    value: "\(number(peak, 0)) bpm",
                    subtitle: nil,
                    accent: RunLabTheme.heartRate
                )
            )
        case (nil, nil):
            break
        }

        return LazyVGrid(columns: columns, alignment: .leading, spacing: RunLabSpacing.sm) {
            ForEach(tiles) { item in
                tile(
                    title: item.title,
                    value: item.value,
                    subtitle: item.subtitle,
                    accent: item.accent
                )
            }
        }
    }

    private func segmentFallbackDistance(_ result: SegmentAnalysisResult) -> Double? {
        guard let watch = session.healthKitWorkout,
              !watch.watchDistanceSamples.isEmpty,
              result.durationSeconds > 0 else { return nil }
        let origin = watch.startDate
        let segWindow = TimeIntervalWindow(
            start: origin.addingTimeInterval(result.startOffsetSeconds),
            end: origin.addingTimeInterval(result.endOffsetSeconds)
        )
        let pauses = WorkoutTelemetryFormatting.mergedPauseIntervals(for: session)
        let activeWindows = WorkoutTelemetryFormatting.subtractWindows(from: [segWindow], removing: pauses)
        var meters = 0.0
        var covered = 0.0
        for sample in watch.watchDistanceSamples {
            let dt = sample.duration
            guard dt > 0, sample.value.isFinite, sample.value >= 0 else { continue }
            let sampleWin = TimeIntervalWindow(start: sample.start, end: sample.end)
            for active in activeWindows where active.intersects(sampleWin) {
                let overlap = active.overlapDuration(with: sampleWin)
                if overlap > 0 {
                    meters += sample.value * (overlap / dt)
                    covered += overlap
                }
            }
        }
        guard covered >= result.durationSeconds * 0.5, meters > 0, meters.isFinite else { return nil }
        return meters * (result.durationSeconds / covered)
    }

    private func segmentFallbackSpeed(_ result: SegmentAnalysisResult) -> Double? {
        guard result.durationSeconds > 0 else { return nil }
        if let meters = segmentFallbackDistance(result) {
            let mps = meters / result.durationSeconds
            return mps.isFinite && mps > 0.1 ? mps : nil
        }
        guard session.isRun, let watch = session.healthKitWorkout, !watch.watchRunningSpeedSamples.isEmpty else {
            return nil
        }
        let origin = watch.startDate
        let segWindow = TimeIntervalWindow(
            start: origin.addingTimeInterval(result.startOffsetSeconds),
            end: origin.addingTimeInterval(result.endOffsetSeconds)
        )
        var weightedSpeed = 0.0
        var totalWeight = 0.0
        for sample in watch.watchRunningSpeedSamples {
            let dt = sample.duration
            guard dt > 0, sample.value.isFinite, sample.value > 0.1 else { continue }
            let overlap = TimeIntervalWindow(start: sample.start, end: sample.end).overlapDuration(with: segWindow)
            if overlap > 0 {
                weightedSpeed += sample.value * overlap
                totalWeight += overlap
            }
        }
        guard totalWeight >= result.durationSeconds * 0.5, totalWeight > 0 else { return nil }
        let mps = weightedSpeed / totalWeight
        return mps.isFinite && mps > 0.1 ? mps : nil
    }

    private func segmentStepMetrics(_ result: SegmentAnalysisResult) -> (steps: Double, cadenceSPM: Double?)? {
        guard session.activity.isFootActivity, let watch = session.healthKitWorkout else { return nil }
        let origin = watch.startDate
        let segWindow = TimeIntervalWindow(
            start: origin.addingTimeInterval(result.startOffsetSeconds),
            end: origin.addingTimeInterval(result.endOffsetSeconds)
        )
        let pauses = WorkoutTelemetryFormatting.mergedPauseIntervals(for: session)
        let activeWindows = WorkoutTelemetryFormatting.subtractWindows(from: [segWindow], removing: pauses)
        let samples = WorkoutTelemetryFormatting.singleSourceSteps(for: watch, activeWindows: activeWindows)
        guard !samples.isEmpty else { return nil }
        var totalSteps = 0.0
        for sample in samples {
            let dt = sample.duration
            guard dt > 0 else { continue }
            let sampleWin = TimeIntervalWindow(start: sample.start, end: sample.end)
            let overlap = activeWindows.reduce(0.0) { $0 + $1.overlapDuration(with: sampleWin) }
            if overlap > 0 {
                totalSteps += sample.value * (overlap / dt)
            }
        }
        guard totalSteps.isFinite, totalSteps >= 1 else { return nil }
        let cadence = result.durationSeconds > 0 ? totalSteps / result.durationSeconds * 60.0 : nil
        let validCadence = cadence.flatMap { ($0.isFinite && $0 >= 20 && $0 <= 260) ? $0 : nil }
        return (totalSteps, validCadence)
    }

    private func flatAdjustedPace(_ result: SegmentAnalysisResult) -> String? {
        guard let flatSeconds = result.flatEquivalentDurationSeconds,
              let distance = result.distanceMeters,
              flatSeconds > 0, distance > 0 else { return nil }
        return RunLabFormatting.formatPace(metersPerSecond: distance / flatSeconds, units: units)
    }

    private func flatAdjustedPaceDelta(_ result: SegmentAnalysisResult) -> String? {
        guard let flatSeconds = result.flatEquivalentDurationSeconds,
              let distance = result.distanceMeters,
              flatSeconds > 0, distance > 0 else { return nil }
        let unitMeters = units == .imperial ? RunLabFormatting.metersPerMile : 1000.0
        let unitsCovered = distance / unitMeters
        guard unitsCovered > 0 else { return nil }
        let deltaPerUnit = (flatSeconds - result.durationSeconds) / unitsCovered
        return abs(deltaPerUnit) < 0.5 ? "Flat" : "\(RunLabFormatting.formatSignedDurationDelta(seconds: deltaPerUnit))\(units.paceUnitShort)"
    }

    private func tile(
        title: String,
        value: String,
        subtitle: String?,
        accent: Color?
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(value == "—" ? Color.secondary : (accent ?? Color.primary))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let subtitle {
                Text(subtitle)
                    .font(.caption2.weight(.medium))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(RunLabSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RunLabTheme.surfacePrimary, in: RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: RunLabRadius.compact, style: .continuous)
                .strokeBorder(RunLabTheme.hairlineBorder, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(value)\(subtitle.map { ", \($0)" } ?? "")")
    }

    private func formatTime(_ seconds: Double) -> String {
        RunLabFormatting.formatDuration(seconds: seconds)
    }

    private func number(_ value: Double, _ digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }
}
