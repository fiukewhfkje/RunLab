import Foundation

public struct CSVExporter: Sendable {
    public static let columns: [String] = [
        "session_id",
        "interval_start_iso8601",
        "interval_end_iso8601",
        "source",
        "provenance",
        "metric",
        "value",
        "unit",
        "quality_flag",
        "method_version"
    ]

    public static let schemaHeader: String = columns.joined(separator: ",")

    private static let sourceAppleWatch = "apple_watch"
    private static let sourceFTMSTreadmill = "ftms_treadmill"
    private static let sourceManualConsole = "manual_console"
    private static let sourceRunLabAnalytics = "runlab_analytics"
    private static let lineSeparator = "\r\n"
    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let isoStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt)

    public init() {}

    public func exportSessionCSV(_ session: MatchedRunSession, analysis: WorkoutAnalysisSnapshot?) -> String {
        var rows: [[String]] = [Self.columns]
        let sessionID = session.id.uuidString.lowercased()
        let sessionStart = formatDate(session.startDate)
        let sessionEnd = formatDate(session.endDate)
        let baseQuality: QualityFlag = session.isDemo ? .syntheticDemo : .good

        if let workout = session.healthKitWorkout {
            let hkStart = formatDate(workout.startDate)
            let hkEnd = formatDate(workout.endDate)
            rows.append(makeRow(
                sessionID: sessionID,
                start: hkStart,
                end: hkEnd,
                source: Self.sourceAppleWatch,
                provenance: .watchMeasured,
                metric: "active_duration",
                value: formatNumber(workout.activeDurationSeconds, decimals: 2),
                unit: "s",
                quality: baseQuality,
                methodVersion: MethodVersion.csvExportSchema
            ))
            rows.append(makeRow(
                sessionID: sessionID,
                start: hkStart,
                end: hkEnd,
                source: Self.sourceAppleWatch,
                provenance: .watchMeasured,
                metric: "watch_total_distance",
                value: formatNumber(workout.watchTotalDistanceMeters, decimals: 2),
                unit: "m",
                quality: workout.watchTotalDistanceMeters == nil ? .insufficientData : baseQuality,
                methodVersion: MethodVersion.csvExportSchema
            ))

            for sample in workout.heartRateSamples {
                let ts = formatDate(sample.timestamp)
                rows.append(makeRow(
                    sessionID: sessionID,
                    start: ts,
                    end: ts,
                    source: Self.sourceAppleWatch,
                    provenance: .watchMeasured,
                    metric: "watch_heart_rate",
                    value: formatNumber(sample.bpm, decimals: 1),
                    unit: "bpm",
                    quality: sample.bpm.isFinite ? baseQuality : .insufficientData,
                    methodVersion: MethodVersion.csvExportSchema
                ))
            }

            for sample in workout.watchDistanceSamples {
                rows.append(makeRow(
                    sessionID: sessionID,
                    start: formatDate(sample.start),
                    end: formatDate(sample.end),
                    source: Self.sourceAppleWatch,
                    provenance: .watchMeasured,
                    metric: "watch_distance_interval",
                    value: formatNumber(sample.value, decimals: 2),
                    unit: "m",
                    quality: sample.value.isFinite ? baseQuality : .insufficientData,
                    methodVersion: MethodVersion.csvExportSchema
                ))
            }

            for sample in workout.stepCountSamples {
                rows.append(makeRow(
                    sessionID: sessionID,
                    start: formatDate(sample.start),
                    end: formatDate(sample.end),
                    source: Self.sourceAppleWatch,
                    provenance: .watchMeasured,
                    metric: "watch_step_count",
                    value: formatNumber(sample.value, decimals: 0),
                    unit: "steps",
                    quality: sample.value.isFinite ? baseQuality : .insufficientData,
                    methodVersion: MethodVersion.csvExportSchema
                ))
            }
        }

        if let treadmill = session.treadmillSession {
            let tmStart = formatDate(treadmill.startDate)
            let tmEnd = formatDate(treadmill.endDate)
            let isManual = treadmill.captureMode == .manualConsole
            let tmSource = isManual ? Self.sourceManualConsole : Self.sourceFTMSTreadmill
            let tmProvenance: MeasurementProvenance = isManual ? .manualInput : treadmill.totalDistanceProvenance
            let tmMethod = isManual ? MethodVersion.csvExportSchema : MethodVersion.ftmsParser

            rows.append(makeRow(
                sessionID: sessionID,
                start: tmStart,
                end: tmEnd,
                source: tmSource,
                provenance: tmProvenance,
                metric: "treadmill_total_distance",
                value: formatNumber(treadmill.totalDistanceMeters, decimals: 2),
                unit: "m",
                quality: treadmill.totalDistanceMeters == nil ? .insufficientData : baseQuality,
                methodVersion: tmMethod
            ))

            if let manual = treadmill.manualEntry {
                rows.append(makeRow(
                    sessionID: sessionID,
                    start: tmStart,
                    end: tmEnd,
                    source: Self.sourceManualConsole,
                    provenance: .manualInput,
                    metric: "manual_console_distance",
                    value: formatNumber(manual.totalDistanceMeters, decimals: 2),
                    unit: "m",
                    quality: manual.totalDistanceMeters.isFinite ? baseQuality : .insufficientData,
                    methodVersion: MethodVersion.csvExportSchema
                ))
                rows.append(makeRow(
                    sessionID: sessionID,
                    start: tmStart,
                    end: tmEnd,
                    source: Self.sourceManualConsole,
                    provenance: .manualInput,
                    metric: "manual_average_incline",
                    value: formatNumber(manual.averageInclinePercent, decimals: 2),
                    unit: "percent",
                    quality: manual.averageInclinePercent == nil ? .insufficientData : baseQuality,
                    methodVersion: MethodVersion.csvExportSchema
                ))
                rows.append(makeRow(
                    sessionID: sessionID,
                    start: tmStart,
                    end: tmEnd,
                    source: Self.sourceManualConsole,
                    provenance: .manualInput,
                    metric: "manual_constant_speed",
                    value: formatNumber(manual.constantSpeedMetersPerSecond, decimals: 3),
                    unit: "m/s",
                    quality: manual.constantSpeedMetersPerSecond == nil ? .insufficientData : baseQuality,
                    methodVersion: MethodVersion.csvExportSchema
                ))
            }

            for sample in treadmill.samples {
                let ts = formatDate(sample.timestamp)
                let sampleQuality: QualityFlag = session.isDemo ? .syntheticDemo : sample.qualityFlag
                let speedQuality: QualityFlag = sample.speedMetersPerSecond?.isFinite == true ? sampleQuality : .insufficientData
                let inclineQuality: QualityFlag = sample.inclinePercent?.isFinite == true ? sampleQuality : .insufficientData
                let distanceQuality: QualityFlag = sample.cumulativeDistanceMeters?.isFinite == true ? sampleQuality : .insufficientData

                rows.append(makeRow(
                    sessionID: sessionID,
                    start: ts,
                    end: ts,
                    source: tmSource,
                    provenance: .treadmillMeasured,
                    metric: "treadmill_speed",
                    value: formatNumber(sample.speedMetersPerSecond, decimals: 3),
                    unit: "m/s",
                    quality: speedQuality,
                    methodVersion: MethodVersion.ftmsParser
                ))
                rows.append(makeRow(
                    sessionID: sessionID,
                    start: ts,
                    end: ts,
                    source: tmSource,
                    provenance: .treadmillMeasured,
                    metric: "treadmill_incline",
                    value: formatNumber(sample.inclinePercent, decimals: 2),
                    unit: "percent",
                    quality: inclineQuality,
                    methodVersion: MethodVersion.ftmsParser
                ))
                rows.append(makeRow(
                    sessionID: sessionID,
                    start: ts,
                    end: ts,
                    source: tmSource,
                    provenance: sample.distanceProvenance,
                    metric: "treadmill_cumulative_distance",
                    value: formatNumber(sample.cumulativeDistanceMeters, decimals: 2),
                    unit: "m",
                    quality: distanceQuality,
                    methodVersion: MethodVersion.ftmsParser
                ))
            }
        }

        if let analysis {
            appendAnalysisRows(
                to: &rows,
                sessionID: sessionID,
                start: sessionStart,
                end: sessionEnd,
                isDemo: session.isDemo,
                analysis: analysis,
                includeDetailedIntervals: true
            )
        }

        return serialize(rows)
    }

    public func exportLongitudinalSummaryCSV(
        sessions: [MatchedRunSession],
        analyses: [UUID: WorkoutAnalysisSnapshot]
    ) -> String {
        var rows: [[String]] = [Self.columns]
        let sorted = sessions.sorted { lhs, rhs in
            if lhs.startDate != rhs.startDate {
                return lhs.startDate > rhs.startDate
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        for session in sorted {
            let sessionID = session.id.uuidString.lowercased()
            let start = formatDate(session.startDate)
            let end = formatDate(session.endDate)
            let baseQuality: QualityFlag = session.isDemo ? .syntheticDemo : .good
            let analysis = analyses[session.id]

            rows.append(makeRow(
                sessionID: sessionID,
                start: start,
                end: end,
                source: Self.sourceRunLabAnalytics,
                provenance: .derived,
                metric: "active_duration",
                value: formatNumber(session.activeDurationSeconds, decimals: 2),
                unit: "s",
                quality: baseQuality,
                methodVersion: MethodVersion.csvExportSchema
            ))

            let primary = session.primaryDistanceMeters
            rows.append(makeRow(
                sessionID: sessionID,
                start: start,
                end: end,
                source: Self.sourceRunLabAnalytics,
                provenance: primary?.provenance ?? .derived,
                metric: "primary_distance",
                value: formatNumber(primary?.value, decimals: 2),
                unit: "m",
                quality: primary == nil ? .insufficientData : baseQuality,
                methodVersion: MethodVersion.csvExportSchema
            ))

            let watchDist = session.healthKitWorkout?.watchTotalDistanceMeters
            rows.append(makeRow(
                sessionID: sessionID,
                start: start,
                end: end,
                source: Self.sourceAppleWatch,
                provenance: .watchMeasured,
                metric: "watch_distance",
                value: formatNumber(watchDist, decimals: 2),
                unit: "m",
                quality: watchDist == nil ? .insufficientData : baseQuality,
                methodVersion: MethodVersion.csvExportSchema
            ))

            let tmDist = session.treadmillSession?.manualEntry?.totalDistanceMeters ?? session.treadmillSession?.totalDistanceMeters
            let isManual = session.treadmillSession?.captureMode == .manualConsole
            rows.append(makeRow(
                sessionID: sessionID,
                start: start,
                end: end,
                source: isManual ? Self.sourceManualConsole : Self.sourceFTMSTreadmill,
                provenance: isManual ? .manualInput : (session.treadmillSession?.totalDistanceProvenance ?? .treadmillMeasured),
                metric: "treadmill_distance",
                value: formatNumber(tmDist, decimals: 2),
                unit: "m",
                quality: tmDist == nil ? .insufficientData : baseQuality,
                methodVersion: isManual ? MethodVersion.csvExportSchema : MethodVersion.ftmsParser
            ))

            if let analysis {
                appendAnalysisRows(
                    to: &rows,
                    sessionID: sessionID,
                    start: start,
                    end: end,
                    isDemo: session.isDemo,
                    analysis: analysis,
                    includeDetailedIntervals: false
                )
            } else {
                appendUnavailableSummaryRows(to: &rows, sessionID: sessionID, start: start, end: end)
            }
        }

        return serialize(rows)
    }

    public func exportToTemporaryFile(csv: String, filename: String) throws -> URL {
        let rawBase = (filename as NSString).lastPathComponent
        let sanitizedCharacters = rawBase.map { ch -> Character in
            if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == "." {
                return ch
            }
            return "_"
        }
        var cleanName = String(sanitizedCharacters).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if cleanName.isEmpty {
            cleanName = "runlab_export"
        }
        if !cleanName.lowercased().hasSuffix(".csv") {
            cleanName += ".csv"
        }

        let uniqueDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("runlab-export-\(UUID().uuidString.lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: uniqueDir, withIntermediateDirectories: true)

        var dirURL = uniqueDir
        var dirValues = URLResourceValues()
        dirValues.isExcludedFromBackup = true
        try? dirURL.setResourceValues(dirValues)

        let fileURL = uniqueDir.appendingPathComponent(cleanName, isDirectory: false)
        let data = Data(csv.utf8)
        try data.write(to: fileURL, options: .atomic)

        var mutableFileURL = fileURL
        var fileValues = URLResourceValues()
        fileValues.isExcludedFromBackup = true
        try? mutableFileURL.setResourceValues(fileValues)

        #if os(iOS)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUnlessOpen],
            ofItemAtPath: fileURL.path
        )
        #endif

        return fileURL
    }

    public func sweepOrphanedTemporaryExports(olderThanSeconds: TimeInterval = 3600) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard olderThanSeconds.isFinite, olderThanSeconds >= 0,
              let items = try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: Array(keys)) else { return }
        let cutoff = Date().addingTimeInterval(-olderThanSeconds)
        let dirPrefixes = ["runlab-export-", "runlab-report-", "runlab-ble-log-", "runlab-share-"]
        for item in items {
            let name = item.lastPathComponent
            guard let info = try? item.resourceValues(forKeys: keys),
                  info.isSymbolicLink == false,
                  let modified = info.contentModificationDate,
                  modified < cutoff else { continue }
            if info.isDirectory == true,
               let matchedPrefix = dirPrefixes.first(where: { name.hasPrefix($0) }),
               UUID(uuidString: String(name.dropFirst(matchedPrefix.count))) != nil {
                try? fm.removeItem(at: item)
            } else if info.isDirectory == false,
                      name.hasPrefix("runlab-summary-"),
                      name.hasSuffix(".png") {
                try? fm.removeItem(at: item)
            }
        }
    }

    public func cleanupTemporaryExport(at url: URL) {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.standardizedFileURL.path
        let target = url.standardizedFileURL
        guard target.path.hasPrefix(tempRoot) else { return }

        if fm.fileExists(atPath: target.path) {
            try? fm.removeItem(at: target)
        }

        let parent = target.deletingLastPathComponent()
        if parent.lastPathComponent.hasPrefix("runlab-export-"),
           parent.standardizedFileURL.path.hasPrefix(tempRoot) {
            if let remaining = try? fm.contentsOfDirectory(atPath: parent.path), remaining.isEmpty {
                try? fm.removeItem(at: parent)
            }
        }
    }

    public func parseCSV(_ text: String) -> [[String]] {
        guard !text.isEmpty else { return [] }

        var rows: [[String]] = []
        var currentRow: [String] = []
        var currentField = String.UnicodeScalarView()
        var inQuotes = false

        let scalars = Array(text.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let scalar = scalars[i]
            if inQuotes {
                if scalar == "\"" {
                    if i + 1 < scalars.count && scalars[i + 1] == "\"" {
                        currentField.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    currentField.append(scalar)
                }
            } else {
                if scalar == "\"" {
                    inQuotes = true
                } else if scalar == "," {
                    currentRow.append(String(currentField))
                    currentField = String.UnicodeScalarView()
                } else if scalar == "\r" {
                    currentRow.append(String(currentField))
                    rows.append(currentRow)
                    currentRow = []
                    currentField = String.UnicodeScalarView()
                    if i + 1 < scalars.count && scalars[i + 1] == "\n" {
                        i += 1
                    }
                } else if scalar == "\n" {
                    currentRow.append(String(currentField))
                    rows.append(currentRow)
                    currentRow = []
                    currentField = String.UnicodeScalarView()
                } else {
                    currentField.append(scalar)
                }
            }
            i += 1
        }

        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(String(currentField))
            rows.append(currentRow)
        }

        return rows
    }

    private func appendAnalysisRows(
        to rows: inout [[String]],
        sessionID: String,
        start: String,
        end: String,
        isDemo: Bool,
        analysis: WorkoutAnalysisSnapshot,
        includeDetailedIntervals: Bool
    ) {
        let baseQuality: QualityFlag = isDemo ? .syntheticDemo : .good

        rows.append(makeRow(
            sessionID: sessionID,
            start: start,
            end: end,
            source: Self.sourceRunLabAnalytics,
            provenance: .derived,
            metric: "average_heart_rate",
            value: formatNumber(analysis.averageHeartRateBPM, decimals: 1),
            unit: "bpm",
            quality: analysis.averageHeartRateBPM == nil ? .insufficientData : baseQuality,
            methodVersion: MethodVersion.csvExportSchema
        ))
        rows.append(makeRow(
            sessionID: sessionID,
            start: start,
            end: end,
            source: Self.sourceRunLabAnalytics,
            provenance: .derived,
            metric: "peak_heart_rate",
            value: formatNumber(analysis.peakHeartRateBPM, decimals: 1),
            unit: "bpm",
            quality: analysis.peakHeartRateBPM == nil ? .insufficientData : baseQuality,
            methodVersion: MethodVersion.csvExportSchema
        ))
        rows.append(makeRow(
            sessionID: sessionID,
            start: start,
            end: end,
            source: Self.sourceRunLabAnalytics,
            provenance: .derived,
            metric: "average_speed",
            value: formatNumber(analysis.averageSpeedMetersPerSecond, decimals: 3),
            unit: "m/s",
            quality: analysis.averageSpeedMetersPerSecond == nil ? .insufficientData : baseQuality,
            methodVersion: MethodVersion.csvExportSchema
        ))
        rows.append(makeRow(
            sessionID: sessionID,
            start: start,
            end: end,
            source: Self.sourceRunLabAnalytics,
            provenance: .derived,
            metric: "average_incline",
            value: formatNumber(analysis.averageInclinePercent, decimals: 2),
            unit: "percent",
            quality: analysis.averageInclinePercent == nil ? .insufficientData : baseQuality,
            methodVersion: MethodVersion.csvExportSchema
        ))

        switch analysis.flatEquivalent {
        case .available(let value, let prov, let quality, let method, _):
            let q: QualityFlag = isDemo ? .syntheticDemo : quality
            rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "flat_equivalent_duration", value: formatNumber(value.estimatedFlatDurationSeconds, decimals: 2), unit: "s", quality: q, methodVersion: method))
            if includeDetailedIntervals {
                rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "flat_equivalent_delta", value: formatNumber(value.timeDeltaSeconds, decimals: 2), unit: "s", quality: q, methodVersion: method))
                rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "flat_equivalent_speed", value: formatNumber(value.equivalentFlatSpeedMetersPerSecond, decimals: 3), unit: "m/s", quality: q, methodVersion: method))
                rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "equivalent_elevation_gain", value: formatNumber(value.equivalentElevationGainMeters, decimals: 1), unit: "m", quality: q, methodVersion: method))
            }
        case .unavailable(_, _, let method):
            rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: .experimentalEstimate, metric: "flat_equivalent_duration", value: "", unit: "s", quality: .insufficientData, methodVersion: method))
        }

        switch analysis.vo2Max {
        case .available(let value, let prov, let quality, let method, _):
            let q: QualityFlag = isDemo ? .syntheticDemo : quality
            rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "vo2_max_estimate", value: formatNumber(value.vo2MaxMLKgMin, decimals: 2), unit: "mL/kg/min", quality: q, methodVersion: method))
            if includeDetailedIntervals {
                rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "vo2_max_lower_bound", value: formatNumber(value.lowerBoundMLKgMin, decimals: 2), unit: "mL/kg/min", quality: q, methodVersion: method))
                rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "vo2_max_upper_bound", value: formatNumber(value.upperBoundMLKgMin, decimals: 2), unit: "mL/kg/min", quality: q, methodVersion: method))
                rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "vo2_max_r_squared", value: formatNumber(value.rSquared, decimals: 4), unit: "ratio", quality: q, methodVersion: method))
            }
        case .unavailable(_, _, let method):
            rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: .experimentalEstimate, metric: "vo2_max_estimate", value: "", unit: "mL/kg/min", quality: .insufficientData, methodVersion: method))
        }

        switch analysis.cardiacDrift {
        case .available(let value, let prov, let quality, let method, _):
            let q: QualityFlag = isDemo ? .syntheticDemo : quality
            rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "cardiac_drift", value: formatNumber(value.driftPercent, decimals: 2), unit: "percent", quality: q, methodVersion: method))
        case .unavailable(_, _, let method):
            rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: .derived, metric: "cardiac_drift", value: "", unit: "percent", quality: .insufficientData, methodVersion: method))
        }

        switch analysis.efficiency {
        case .available(let value, let prov, let quality, let method, _):
            let q: QualityFlag = isDemo ? .syntheticDemo : quality
            rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "efficiency", value: formatNumber(value.metersPerBeat, decimals: 4), unit: "m/beat", quality: q, methodVersion: method))
        case .unavailable(_, _, let method):
            rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: .derived, metric: "efficiency", value: "", unit: "m/beat", quality: .insufficientData, methodVersion: method))
        }

        switch analysis.biomechanics {
        case .available(let value, let prov, let quality, let method, _):
            let q: QualityFlag = isDemo ? .syntheticDemo : quality
            rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "cadence", value: formatNumber(value.cadenceStepsPerMinute, decimals: 1), unit: "spm", quality: q, methodVersion: method))
            if includeDetailedIntervals {
                rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "step_length", value: formatNumber(value.averageStepLengthMeters, decimals: 3), unit: "m", quality: value.averageStepLengthMeters == nil ? .insufficientData : q, methodVersion: method))
            }
        case .unavailable(_, _, let method):
            rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: .derived, metric: "cadence", value: "", unit: "spm", quality: .insufficientData, methodVersion: method))
        }

        if includeDetailedIntervals {
            switch analysis.intervals {
            case .available(let value, let prov, let quality, let method, _):
                let q: QualityFlag = isDemo ? .syntheticDemo : quality
                rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "interval_count", value: "\(value.intervals.count)", unit: "count", quality: q, methodVersion: method))
                rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "interval_mean_hrr_60s", value: formatNumber(value.meanHRR60sBPM, decimals: 1), unit: "bpm", quality: value.meanHRR60sBPM == nil ? .insufficientData : q, methodVersion: method))
            case .unavailable(_, _, let method):
                rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: .derived, metric: "interval_count", value: "", unit: "count", quality: .insufficientData, methodVersion: method))
            }

            switch analysis.lactateThreshold {
            case .available(let value, let prov, let quality, let method, _):
                let q: QualityFlag = isDemo ? .syntheticDemo : quality
                rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "lactate_threshold_speed", value: formatNumber(value.thresholdSpeedMetersPerSecond, decimals: 3), unit: "m/s", quality: q, methodVersion: method))
                rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "lactate_threshold_hr", value: formatNumber(value.thresholdHeartRateBPM, decimals: 1), unit: "bpm", quality: q, methodVersion: method))
            case .unavailable(_, _, let method):
                rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: .experimentalEstimate, metric: "lactate_threshold_speed", value: "", unit: "m/s", quality: .insufficientData, methodVersion: method))
            }
        }

        switch analysis.deviceAgreement {
        case .available(let value, let prov, let quality, let method, _):
            let q: QualityFlag = isDemo ? .syntheticDemo : quality
            rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "watch_vs_treadmill_disagreement", value: formatNumber(value.signedDisagreementPercent, decimals: 2), unit: "percent", quality: q, methodVersion: method))
            if includeDetailedIntervals {
                rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: prov, metric: "watch_vs_treadmill_abs_disagreement", value: formatNumber(value.absoluteDisagreementPercent, decimals: 2), unit: "percent", quality: q, methodVersion: method))
            }
        case .unavailable(_, _, let method):
            rows.append(makeRow(sessionID: sessionID, start: start, end: end, source: Self.sourceRunLabAnalytics, provenance: .derived, metric: "watch_vs_treadmill_disagreement", value: "", unit: "percent", quality: .insufficientData, methodVersion: method))
        }
    }

    private func appendUnavailableSummaryRows(to rows: inout [[String]], sessionID: String, start: String, end: String) {
        let missing: [(String, MeasurementProvenance, String, String)] = [
            ("average_heart_rate", .derived, "bpm", MethodVersion.csvExportSchema),
            ("average_speed", .derived, "m/s", MethodVersion.csvExportSchema),
            ("average_incline", .derived, "percent", MethodVersion.csvExportSchema),
            ("flat_equivalent_duration", .experimentalEstimate, "s", MethodVersion.flatEquivalentMinetti),
            ("vo2_max_estimate", .experimentalEstimate, "mL/kg/min", MethodVersion.vo2SubmaxLinear),
            ("cardiac_drift", .derived, "percent", MethodVersion.cardiacDriftHalfMedian),
            ("efficiency", .derived, "m/beat", MethodVersion.efficiencyMetersPerBeat),
            ("cadence", .derived, "spm", MethodVersion.biomechanicsSingleSource),
            ("watch_vs_treadmill_disagreement", .derived, "percent", MethodVersion.deviceAgreementBlandAltman)
        ]
        for (metric, prov, unit, method) in missing {
            rows.append(makeRow(
                sessionID: sessionID,
                start: start,
                end: end,
                source: Self.sourceRunLabAnalytics,
                provenance: prov,
                metric: metric,
                value: "",
                unit: unit,
                quality: .insufficientData,
                methodVersion: method
            ))
        }
    }

    private func makeRow(
        sessionID: String,
        start: String,
        end: String,
        source: String,
        provenance: MeasurementProvenance,
        metric: String,
        value: String,
        unit: String,
        quality: QualityFlag,
        methodVersion: String
    ) -> [String] {
        [
            sessionID,
            start,
            end,
            source,
            provenance.rawValue,
            metric,
            value,
            unit,
            quality.rawValue,
            methodVersion
        ]
    }

    private func formatDate(_ date: Date) -> String {
        date.formatted(Self.isoStyle)
    }

    private func formatNumber(_ value: Double?, decimals: Int) -> String {
        guard let value, value.isFinite else { return "" }
        let normalized = value == 0 ? 0.0 : value
        return String(format: "%.\(decimals)f", locale: Self.posixLocale, normalized)
    }

    private func serialize(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map(escapeField).joined(separator: ",")
        }.joined(separator: Self.lineSeparator) + Self.lineSeparator
    }

    private func escapeField(_ field: String) -> String {
        let needsQuotes = field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r")
        guard needsQuotes else { return field }
        let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}
