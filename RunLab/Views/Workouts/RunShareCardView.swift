import RunLabCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

private enum RunShareCardPalette {
    static let backgroundTop = Color(red: 0x0B / 255.0, green: 0x0D / 255.0, blue: 0x11 / 255.0)
    static let backgroundBottom = Color(red: 0x14 / 255.0, green: 0x18 / 255.0, blue: 0x21 / 255.0)
    static let surfaceTile = Color(red: 0x1B / 255.0, green: 0x21 / 255.0, blue: 0x2E / 255.0)
    static let surfaceStrip = Color(red: 0x18 / 255.0, green: 0x1D / 255.0, blue: 0x28 / 255.0)
    static let hairline = Color.white.opacity(0.10)
    static let guideLine = Color.white.opacity(0.07)
    static let gapFill = Color.white.opacity(0.07)

    static let tint = Color(red: 0xC8 / 255.0, green: 0xFF / 255.0, blue: 0x2E / 255.0)
    static let heartRate = Color(red: 0xFF / 255.0, green: 0x4D / 255.0, blue: 0x6D / 255.0)
    static let speed = Color(red: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0)
    static let incline = Color(red: 0xF5 / 255.0, green: 0x9E / 255.0, blue: 0x0B / 255.0)
    static let vo2 = Color(red: 0xA7 / 255.0, green: 0x8B / 255.0, blue: 0xFA / 255.0)
    static let positiveDelta = Color(red: 0x34 / 255.0, green: 0xD3 / 255.0, blue: 0x99 / 255.0)
    static let warning = Color(red: 0xFB / 255.0, green: 0xBF / 255.0, blue: 0x24 / 255.0)

    static let textPrimary = Color.white.opacity(0.96)
    static let textSecondary = Color(red: 0x94 / 255.0, green: 0xA3 / 255.0, blue: 0xB8 / 255.0)
    static let textTertiary = Color(red: 0x64 / 255.0, green: 0x74 / 255.0, blue: 0x8B / 255.0)

    static func provenanceColor(_ provenance: MeasurementProvenance) -> Color {
        switch provenance {
        case .watchMeasured:
            Color(red: 0x93 / 255.0, green: 0xC5 / 255.0, blue: 0xFD / 255.0)
        case .treadmillMeasured:
            Color(red: 0x6E / 255.0, green: 0xE7 / 255.0, blue: 0xB7 / 255.0)
        case .manualInput:
            Color(red: 0xFC / 255.0, green: 0xD3 / 255.0, blue: 0x4D / 255.0)
        case .derived:
            Color(red: 0xCB / 255.0, green: 0xD5 / 255.0, blue: 0xE1 / 255.0)
        case .experimentalEstimate:
            vo2
        }
    }
}

private struct MiniTraceGeometry {
    struct Point {
        let elapsed: Double
        let value: Double
    }

    let maxElapsed: Double
    let heartSegments: [[Point]]
    let speedSegments: [[Point]]
    let heartRange: ClosedRange<Double>?
    let speedRange: ClosedRange<Double>?
    let gapBands: [ClosedRange<Double>]
    let intervalBands: [ClosedRange<Double>]

    var hasAnyTrace: Bool {
        heartRange != nil || speedRange != nil
    }

    init(trace: [SynchronizedTracePoint], intervals: [DetectedInterval], units: UnitPreference, fallbackDuration: Double) {
        let maxSecond = max(1.0, trace.last?.elapsedSeconds ?? fallbackDuration)
        self.maxElapsed = maxSecond
        self.intervalBands = intervals.compactMap { interval in
            let lower = max(0, min(maxSecond, interval.startOffsetSeconds))
            let upper = max(0, min(maxSecond, interval.endOffsetSeconds))
            return upper > lower ? lower...upper : nil
        }

        var gaps: [ClosedRange<Double>] = []
        var gapStart: Double?
        for point in trace {
            if point.isGap {
                if gapStart == nil {
                    gapStart = max(0, point.elapsedSeconds - 0.5)
                }
            } else if let start = gapStart {
                let end = min(maxSecond, max(start, point.elapsedSeconds - 0.5))
                if end > start {
                    gaps.append(start...end)
                }
                gapStart = nil
            }
        }
        if let start = gapStart, maxSecond > start {
            gaps.append(start...maxSecond)
        }
        self.gapBands = gaps

        let hrResult = Self.buildSegments(trace: trace, limit: 220) { $0.heartRateBPM }
        self.heartSegments = hrResult.segments
        self.heartRange = hrResult.range

        let spdResult = Self.buildSegments(trace: trace, limit: 220) { point in
            point.speedMetersPerSecond.map { RunLabFormatting.speedValue(metersPerSecond: $0, units: units) }
        }
        self.speedSegments = spdResult.segments
        self.speedRange = spdResult.range
    }

    private static func buildSegments(
        trace: [SynchronizedTracePoint],
        limit: Int,
        value: (SynchronizedTracePoint) -> Double?
    ) -> (segments: [[Point]], range: ClosedRange<Double>?) {
        var rawSegments: [[Point]] = []
        var current: [Point] = []
        var low = Double.infinity
        var high = -Double.infinity

        for point in trace {
            guard !point.isGap, let y = value(point), y.isFinite else {
                if !current.isEmpty {
                    rawSegments.append(current)
                    current = []
                }
                continue
            }
            low = min(low, y)
            high = max(high, y)
            current.append(Point(elapsed: point.elapsedSeconds, value: y))
        }
        if !current.isEmpty {
            rawSegments.append(current)
        }

        let range = low <= high ? low...high : nil
        let totalCount = rawSegments.reduce(0) { $0 + $1.count }
        guard totalCount > limit, limit >= 4 else {
            return (rawSegments, range)
        }

        let strideBudget = max(2, limit / max(1, rawSegments.count))
        let thinned = rawSegments.map { segment -> [Point] in
            if segment.count <= strideBudget { return segment }
            let target = max(2, Int((Double(segment.count) / Double(totalCount) * Double(limit)).rounded()))
            if segment.count <= target { return segment }
            return (0..<target).map { idx in
                let sourceIndex = idx * (segment.count - 1) / max(1, target - 1)
                return segment[sourceIndex]
            }
        }
        return (thinned, range)
    }

    static func normalizedY(value: Double, range: ClosedRange<Double>, minimumSpan: Double, height: CGFloat) -> CGFloat {
        let verticalPad: CGFloat = 10
        let drawableHeight = max(1, height - verticalPad * 2)
        let rawSpan = range.upperBound - range.lowerBound
        let lower: Double
        let upper: Double
        if rawSpan >= minimumSpan {
            let pad = rawSpan * 0.12
            lower = range.lowerBound - pad
            upper = range.upperBound + pad
        } else {
            let center = (range.lowerBound + range.upperBound) / 2
            lower = center - minimumSpan / 2
            upper = center + minimumSpan / 2
        }
        let span = max(0.0001, upper - lower)
        let fraction = min(1, max(0, (value - lower) / span))
        return height - verticalPad - CGFloat(fraction) * drawableHeight
    }
}

struct RunShareCardPoster: View {
    let session: MatchedRunSession
    let analysis: WorkoutAnalysisSnapshot
    let units: UnitPreference

    private let traceGeometry: MiniTraceGeometry

    init(session: MatchedRunSession, analysis: WorkoutAnalysisSnapshot, units: UnitPreference) {
        self.session = session
        self.analysis = analysis
        self.units = units
        self.traceGeometry = MiniTraceGeometry(
            trace: analysis.synchronizedTrace,
            intervals: analysis.intervals.value?.intervals ?? [],
            units: units,
            fallbackDuration: session.activeDurationSeconds
        )
    }

    private var effectiveAverageSpeed: Double? {
        if let speed = analysis.averageSpeedMetersPerSecond, speed > 0.1, speed.isFinite {
            return speed
        }
        if let distance = session.primaryDistanceMeters?.value,
           distance > 0,
           session.activeDurationSeconds > 0 {
            return distance / session.activeDurationSeconds
        }
        return nil
    }

    private var formattedDate: String {
        session.startDate.formatted(.dateTime.month(.abbreviated).day().year().hour().minute())
    }

    private var hrReadout: String {
        switch (analysis.averageHeartRateBPM, analysis.peakHeartRateBPM) {
        case let (avg?, peak?):
            return "\(Int(avg.rounded())) / \(Int(peak.rounded())) bpm"
        case let (avg?, nil):
            return "\(Int(avg.rounded())) bpm avg"
        case let (nil, peak?):
            return "\(Int(peak.rounded())) bpm pk"
        case (nil, nil):
            return "—"
        }
    }

    private var secondaryPhysiologyItem: (label: String, value: String, provenance: MeasurementProvenance?) {
        if let efficiency = analysis.efficiency.value {
            return (
                "Efficiency",
                "\(efficiency.metersPerBeat.formatted(.number.precision(.fractionLength(2)))) m/beat",
                analysis.efficiency.provenance ?? .derived
            )
        }
        if let stepLength = analysis.biomechanics.value?.averageStepLengthMeters {
            let scaled = stepLength * (units == .imperial ? RunLabFormatting.feetPerMeter : 1.0)
            return (
                "Step Length",
                "\(scaled.formatted(.number.precision(.fractionLength(2)))) \(units.stepLengthUnitShort)",
                .derived
            )
        }
        if let incline = analysis.averageInclinePercent {
            return (
                "Avg Incline",
                RunLabFormatting.formatGrade(percent: incline),
                .treadmillMeasured
            )
        }
        return ("Efficiency", "—", nil)
    }

    private var thirdPhysiologyItem: (label: String, value: String, accent: Color, provenance: MeasurementProvenance?) {
        if let agreement = analysis.deviceAgreement.value {
            let signText = agreement.signedDisagreementPercent
                .formatted(.number.sign(strategy: .always()).precision(.fractionLength(1))) + "%"
            let accent = abs(agreement.signedDisagreementPercent) <= 3.0
                ? RunShareCardPalette.positiveDelta
                : RunShareCardPalette.warning
            return ("Watch vs Belt", signText, accent, analysis.deviceAgreement.provenance ?? .derived)
        }
        if session.healthKitWorkout != nil {
            let pct = Int((min(1, max(0, analysis.heartRateCoverageRatio)) * 100).rounded())
            return ("HR Coverage", "\(pct)%", RunShareCardPalette.textPrimary, .derived)
        }
        return ("Watch vs Belt", "—", RunShareCardPalette.textSecondary, nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            headerSection
            heroMetricsSection
            if let flatResult = analysis.flatEquivalent.value {
                flatEquivalentStrip(flatResult)
            }
            miniTraceSection
            physiologyStrip
            footerSection
        }
        .padding(22)
        .frame(width: 390, alignment: .leading)
        .background(
            LinearGradient(
                colors: [RunShareCardPalette.backgroundTop, RunShareCardPalette.backgroundBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .overlay(alignment: .top) {
            LinearGradient(
                colors: [
                    RunShareCardPalette.tint.opacity(0.65),
                    RunShareCardPalette.speed.opacity(0.35),
                    Color.clear
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 2.5)
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(RunShareCardPalette.hairline, lineWidth: 1)
        }
        .environment(\.colorScheme, .dark)
        .monospacedDigit()
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(RunShareCardPalette.tint)
                    Text("RunLab")
                        .font(.system(size: 15, weight: .bold, design: .default))
                        .tracking(0.3)
                        .foregroundStyle(RunShareCardPalette.textPrimary)
                }

                Spacer(minLength: 8)

                if session.isDemo {
                    HStack(spacing: 4) {
                        Image(systemName: "testtube.2")
                            .font(.system(size: 9, weight: .bold))
                        Text("SYNTHETIC DEMO")
                            .font(.system(size: 9, weight: .bold))
                            .tracking(0.6)
                    }
                    .foregroundStyle(RunShareCardPalette.warning)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RunShareCardPalette.warning.opacity(0.14), in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(RunShareCardPalette.warning.opacity(0.35), lineWidth: 0.75)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(session.title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(RunShareCardPalette.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(formattedDate)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RunShareCardPalette.textSecondary)
            }
        }
    }

    private var heroMetricsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let primary = session.primaryDistanceMeters {
                    Text(RunLabFormatting.formatDistance(meters: primary.value, units: units))
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(RunShareCardPalette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    provenancePill(primary.provenance)
                } else {
                    Text("—")
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(RunShareCardPalette.textSecondary)
                }
            }

            HStack(spacing: 12) {
                heroSecondaryStat(
                    label: "Active Duration",
                    value: RunLabFormatting.formatDuration(seconds: session.activeDurationSeconds)
                )
                Rectangle()
                    .fill(RunShareCardPalette.hairline)
                    .frame(width: 1, height: 28)
                heroSecondaryStat(
                    label: "Avg Pace",
                    value: effectiveAverageSpeed.map { RunLabFormatting.formatPace(metersPerSecond: $0, units: units) } ?? "—"
                )
                if let avgIncline = analysis.averageInclinePercent {
                    Rectangle()
                        .fill(RunShareCardPalette.hairline)
                        .frame(width: 1, height: 28)
                    heroSecondaryStat(
                        label: "Avg Grade",
                        value: RunLabFormatting.formatGrade(percent: avgIncline)
                    )
                }
            }
        }
    }

    private func heroSecondaryStat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(RunShareCardPalette.textTertiary)
            Text(value)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(RunShareCardPalette.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func flatEquivalentStrip(_ result: FlatEquivalentResult) -> some View {
        let isFaster = result.timeDeltaSeconds <= -0.5
        let isSlower = result.timeDeltaSeconds >= 0.5
        let deltaText = abs(result.timeDeltaSeconds) < 0.5
            ? "0:00"
            : RunLabFormatting.formatSignedDurationDelta(seconds: result.timeDeltaSeconds)
        let deltaCaption = isFaster ? "faster flat equiv." : (isSlower ? "slower flat equiv." : "essentially flat")
        let deltaColor = isFaster
            ? RunShareCardPalette.positiveDelta
            : (isSlower ? RunShareCardPalette.warning : RunShareCardPalette.textSecondary)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Text("ACTUAL → FLAT-EQUIVALENT")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.55)
                    .foregroundStyle(RunShareCardPalette.textSecondary)
                Spacer(minLength: 4)
                provenancePill(.experimentalEstimate)
            }

            HStack(alignment: .center, spacing: 8) {
                Text(RunLabFormatting.formatDuration(seconds: result.actualDurationSeconds))
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(RunShareCardPalette.textSecondary)

                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(RunShareCardPalette.textTertiary)

                Text(RunLabFormatting.formatDuration(seconds: result.estimatedFlatDurationSeconds))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(RunShareCardPalette.textPrimary)

                Spacer(minLength: 4)

                Text(deltaText)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(deltaColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(deltaColor.opacity(0.15), in: Capsule())
            }

            HStack(spacing: 10) {
                Text(deltaCaption)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(RunShareCardPalette.textSecondary)

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Image(systemName: "mountain.2.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(RunShareCardPalette.incline)
                    Text("+\(RunLabFormatting.formatElevation(meters: result.equivalentElevationGainMeters, units: units)) equiv.")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(RunShareCardPalette.textSecondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RunShareCardPalette.surfaceStrip, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var miniTraceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("SYNCHRONIZED TRACE")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.55)
                    .foregroundStyle(RunShareCardPalette.textSecondary)

                Spacer(minLength: 4)

                if traceGeometry.heartRange != nil {
                    traceLegendDot("HR", color: RunShareCardPalette.heartRate)
                }
                if traceGeometry.speedRange != nil {
                    traceLegendDot("Speed", color: RunShareCardPalette.speed)
                }
                if !traceGeometry.gapBands.isEmpty {
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(Color.white.opacity(0.22))
                            .frame(width: 8, height: 6)
                        Text("Gap")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(RunShareCardPalette.textTertiary)
                    }
                }
            }

            if traceGeometry.hasAnyTrace {
                Canvas { context, size in
                    let maxX = max(1.0, traceGeometry.maxElapsed)
                    func xCoord(_ elapsed: Double) -> CGFloat {
                        CGFloat(min(1, max(0, elapsed / maxX))) * size.width
                    }

                    for level in [0.0, 0.5, 1.0] {
                        let y = 10 + CGFloat(level) * max(1, size.height - 20)
                        var guide = Path()
                        guide.move(to: CGPoint(x: 0, y: y))
                        guide.addLine(to: CGPoint(x: size.width, y: y))
                        context.stroke(guide, with: .color(RunShareCardPalette.guideLine), lineWidth: 0.75)
                    }

                    for interval in traceGeometry.intervalBands {
                        let left = xCoord(interval.lowerBound)
                        let right = xCoord(interval.upperBound)
                        let rect = CGRect(x: left, y: 0, width: max(1, right - left), height: size.height)
                        context.fill(Path(rect), with: .color(RunShareCardPalette.speed.opacity(0.08)))
                    }

                    for gap in traceGeometry.gapBands {
                        let left = xCoord(gap.lowerBound)
                        let right = xCoord(gap.upperBound)
                        let rect = CGRect(x: left, y: 0, width: max(1.5, right - left), height: size.height)
                        context.fill(Path(rect), with: .color(RunShareCardPalette.gapFill))
                    }

                    if let speedRange = traceGeometry.speedRange {
                        drawSeries(
                            context: &context,
                            size: size,
                            segments: traceGeometry.speedSegments,
                            range: speedRange,
                            minimumSpan: units == .imperial ? 1.0 : 1.5,
                            color: RunShareCardPalette.speed,
                            lineWidth: 2.0,
                            xCoord: xCoord
                        )
                    }

                    if let heartRange = traceGeometry.heartRange {
                        drawSeries(
                            context: &context,
                            size: size,
                            segments: traceGeometry.heartSegments,
                            range: heartRange,
                            minimumSpan: 20,
                            color: RunShareCardPalette.heartRate,
                            lineWidth: 2.0,
                            xCoord: xCoord
                        )
                    }
                }
                .frame(height: 112)
                .background(RunShareCardPalette.surfaceTile.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                HStack {
                    Text("0:00")
                    Spacer()
                    if let hr = traceGeometry.heartRange {
                        Text("\(Int(hr.lowerBound.rounded()))–\(Int(hr.upperBound.rounded())) bpm")
                            .foregroundStyle(RunShareCardPalette.heartRate.opacity(0.9))
                    }
                    if traceGeometry.heartRange != nil && traceGeometry.speedRange != nil {
                        Text("·")
                    }
                    if let spd = traceGeometry.speedRange {
                        Text("\(spd.lowerBound.formatted(.number.precision(.fractionLength(1))))–\(spd.upperBound.formatted(.number.precision(.fractionLength(1)))) \(units.speedUnitShort)")
                            .foregroundStyle(RunShareCardPalette.speed.opacity(0.9))
                    }
                    Spacer()
                    Text(RunLabFormatting.formatDuration(seconds: traceGeometry.maxElapsed))
                }
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(RunShareCardPalette.textTertiary)
            } else {
                Text("No synchronized HR or speed trace available.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(RunShareCardPalette.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .frame(height: 68)
                    .background(RunShareCardPalette.surfaceTile.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private func drawSeries(
        context: inout GraphicsContext,
        size: CGSize,
        segments: [[MiniTraceGeometry.Point]],
        range: ClosedRange<Double>,
        minimumSpan: Double,
        color: Color,
        lineWidth: CGFloat,
        xCoord: (Double) -> CGFloat
    ) {
        for segment in segments {
            guard !segment.isEmpty else { continue }
            if segment.count == 1, let only = segment.first {
                let x = xCoord(only.elapsed)
                let y = MiniTraceGeometry.normalizedY(value: only.value, range: range, minimumSpan: minimumSpan, height: size.height)
                let dot = CGRect(x: x - 2, y: y - 2, width: 4, height: 4)
                context.fill(Path(ellipseIn: dot), with: .color(color))
                continue
            }
            var path = Path()
            for (index, point) in segment.enumerated() {
                let x = xCoord(point.elapsed)
                let y = MiniTraceGeometry.normalizedY(value: point.value, range: range, minimumSpan: minimumSpan, height: size.height)
                if index == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            context.stroke(
                path,
                with: .color(color),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            )
        }
    }

    private func traceLegendDot(_ label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(RunShareCardPalette.textSecondary)
        }
    }

    private var physiologyStrip: some View {
        let secondary = secondaryPhysiologyItem
        let third = thirdPhysiologyItem

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                physiologyTile(
                    label: "Avg / Peak HR",
                    value: hrReadout,
                    accent: RunShareCardPalette.textPrimary
                )
                physiologyTile(
                    label: secondary.label,
                    value: secondary.value,
                    accent: RunShareCardPalette.textPrimary
                )
                physiologyTile(
                    label: third.label,
                    value: third.value,
                    accent: third.accent
                )
            }

            if let vo2 = analysis.vo2Max.value {
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "flask")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Exp. VO₂")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("\(vo2.vo2MaxMLKgMin.formatted(.number.precision(.fractionLength(1)))) mL/kg/min")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("(\(vo2.lowerBoundMLKgMin.formatted(.number.precision(.fractionLength(1))))–\(vo2.upperBoundMLKgMin.formatted(.number.precision(.fractionLength(1)))))")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(RunShareCardPalette.vo2.opacity(0.82))
                    }
                    .foregroundStyle(RunShareCardPalette.vo2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(RunShareCardPalette.vo2.opacity(0.14), in: Capsule())

                    if vo2.isTeenExploratory {
                        Text("<18 Exploratory")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(RunShareCardPalette.warning)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(RunShareCardPalette.warning.opacity(0.14), in: Capsule())
                    }
                }
            }
        }
    }

    private func physiologyTile(label: String, value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(.system(size: 8.5, weight: .semibold))
                .tracking(0.35)
                .foregroundStyle(RunShareCardPalette.textTertiary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RunShareCardPalette.surfaceTile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func provenancePill(_ provenance: MeasurementProvenance) -> some View {
        let color = RunShareCardPalette.provenanceColor(provenance)
        return HStack(spacing: 3) {
            Image(systemName: provenance.symbolName)
                .font(.system(size: 8.5, weight: .semibold))
            Text(provenance.shortBadge)
                .font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.13), in: Capsule())
    }

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle()
                .fill(RunShareCardPalette.hairline)
                .frame(height: 1)

            Text("Measured & computed locally on iPhone · Experimental estimates labeled")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(RunShareCardPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct RunShareCardSheet: View {
    let session: MatchedRunSession
    let analysis: WorkoutAnalysisSnapshot
    let units: UnitPreference

    @Environment(\.dismiss) private var dismiss
    @State private var renderedURL: URL?
    #if canImport(UIKit)
    @State private var renderedUIImage: UIImage?
    #endif
    @State private var renderFailed = false
    @State private var isRendering = false

    private var cardPoster: RunShareCardPoster {
        RunShareCardPoster(session: session, analysis: analysis, units: units)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: RunLabSpacing.lg) {
                    previewSection

                    if let renderedURL {
                        #if canImport(UIKit)
                        if let renderedUIImage {
                            ShareLink(
                                item: renderedURL,
                                preview: SharePreview(
                                    session.title,
                                    image: Image(uiImage: renderedUIImage)
                                )
                            ) {
                                Label("Share PNG Summary", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(RunLabPrimaryButtonStyle())
                            .accessibilityLabel("Share PNG summary card")
                        } else {
                            ShareLink(item: renderedURL) {
                                Label("Share PNG Summary", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(RunLabPrimaryButtonStyle())
                            .accessibilityLabel("Share PNG summary card")
                        }
                        #else
                        ShareLink(item: renderedURL) {
                            Label("Share PNG Summary", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(RunLabPrimaryButtonStyle())
                        #endif

                        Text("1170 px wide retina PNG rendered locally on device.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    } else if renderFailed {
                        VStack(spacing: RunLabSpacing.sm) {
                            Label("Couldn’t render summary PNG.", systemImage: "exclamationmark.triangle")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(RunLabTheme.warning)
                            Button("Try Again") {
                                renderSharePNG()
                            }
                            .buttonStyle(RunLabSecondaryButtonStyle())
                        }
                    }
                }
                .padding(RunLabSpacing.lg)
            }
            .background(RunLabTheme.canvasBackground)
            .navigationTitle("Share Summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .task {
                if renderedURL == nil && !isRendering {
                    renderSharePNG()
                }
            }
            .onDisappear {
                cleanupTemporaryFile()
            }
        }
    }

    @ViewBuilder
    private var previewSection: some View {
        #if canImport(UIKit)
        if let renderedUIImage {
            Image(uiImage: renderedUIImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: 390)
                .shadow(color: Color.black.opacity(0.32), radius: 18, x: 0, y: 10)
                .accessibilityLabel("Preview of dark-mode summary card for \(session.title)")
        } else if isRendering {
            ProgressView("Rendering summary card…")
                .frame(maxWidth: .infinity)
                .frame(minHeight: 320)
        } else {
            cardPoster
                .accessibilityHidden(true)
        }
        #else
        cardPoster
        #endif
    }

    @MainActor
    private func renderSharePNG() {
        isRendering = true
        renderFailed = false
        cleanupTemporaryFile()

        let renderer = ImageRenderer(
            content: cardPoster
                .frame(width: 390)
                .environment(\.colorScheme, .dark)
        )
        renderer.scale = 3.0
        renderer.proposedSize = ProposedViewSize(width: 390, height: nil)

        #if canImport(UIKit)
        guard let image = renderer.uiImage, let pngData = image.pngData() else {
            renderFailed = true
            isRendering = false
            return
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        let dateStamp = formatter.string(from: session.startDate)
        let idSuffix = session.id.uuidString.prefix(8).lowercased()
        let filename = "runlab-summary-\(dateStamp)-\(idSuffix).png"
        let fm = FileManager.default
        let exportDir = fm.temporaryDirectory.appendingPathComponent("runlab-share-\(UUID().uuidString)", isDirectory: true)
        let tempURL = exportDir.appendingPathComponent(filename)

        do {
            try fm.createDirectory(at: exportDir, withIntermediateDirectories: true)
            var dirValues = URLResourceValues()
            dirValues.isExcludedFromBackup = true
            var mutableDir = exportDir
            try? mutableDir.setResourceValues(dirValues)

            try pngData.write(to: tempURL, options: [.atomic])

            var fileValues = URLResourceValues()
            fileValues.isExcludedFromBackup = true
            var mutableFile = tempURL
            try? mutableFile.setResourceValues(fileValues)

            #if os(iOS)
            try? fm.setAttributes(
                [.protectionKey: FileProtectionType.completeUnlessOpen],
                ofItemAtPath: tempURL.path
            )
            #endif

            renderedUIImage = image
            renderedURL = tempURL
        } catch {
            try? fm.removeItem(at: exportDir)
            renderFailed = true
        }
        #else
        renderFailed = true
        #endif

        isRendering = false
    }

    private func cleanupTemporaryFile() {
        guard let url = renderedURL else { return }
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        let parent = url.deletingLastPathComponent()
        if parent.lastPathComponent.hasPrefix("runlab-share-") {
            try? fm.removeItem(at: parent)
        }
        renderedURL = nil
    }
}
