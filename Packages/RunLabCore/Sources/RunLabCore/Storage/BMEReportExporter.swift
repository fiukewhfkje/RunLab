import Foundation

internal enum ExportPrivacySanitizer {
    private static let uuidRegex = try! NSRegularExpression(
        pattern: #"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"#
    )
    private static let macRegex = try! NSRegularExpression(
        pattern: #"\b(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b"#
    )
    private static let labeledSerialRegex = try! NSRegularExpression(
        pattern: #"(?i)\b(?:serial(?:\s*(?:number|no\.?|#))?|s/n|sn)\s*[:=#-]?\s*[A-Z0-9][A-Z0-9-]{3,}\b"#
    )
    private static let controlCharSet = CharacterSet.controlCharacters.subtracting(.newlines)

    static func sanitizeText(_ raw: String, fallback: String = "") -> String {
        let cleanedScalars = raw.unicodeScalars.filter { !controlCharSet.contains($0) }
        var text = String(String.UnicodeScalarView(cleanedScalars))
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")

        text = replaceMatches(in: text, using: macRegex, with: "[REDACTED_MAC]")
        text = replaceMatches(in: text, using: uuidRegex, with: "[REDACTED_ID]")
        text = replaceMatches(in: text, using: labeledSerialRegex, with: "[REDACTED_SERIAL]")

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    static func sanitizeDeviceLabel(_ raw: String, fallback: String = "FTMS Treadmill") -> String {
        let sanitized = sanitizeText(raw, fallback: fallback)
        if sanitized.count > 64 {
            return String(sanitized.prefix(64)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return sanitized
    }

    static func safeTempFileURL(directoryPrefix: String, filename: String) throws -> URL {
        let rawBase = (filename as NSString).lastPathComponent
        let sanitizedCharacters = rawBase.map { ch -> Character in
            if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == "." {
                return ch
            }
            return "_"
        }
        let cleanName = String(sanitizedCharacters).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let finalName = cleanName.isEmpty ? "runlab_export.txt" : cleanName

        let uniqueDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(directoryPrefix)\(UUID().uuidString.lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: uniqueDir, withIntermediateDirectories: true)

        var dirURL = uniqueDir
        var dirValues = URLResourceValues()
        dirValues.isExcludedFromBackup = true
        try? dirURL.setResourceValues(dirValues)

        return uniqueDir.appendingPathComponent(finalName, isDirectory: false)
    }

    static func writeProtectedTempFile(content: String, to fileURL: URL) throws {
        try Data(content.utf8).write(to: fileURL, options: .atomic)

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
    }

    static func cleanupTempFile(at url: URL, directoryPrefix: String) {
        let fm = FileManager.default
        let tempRootPath = fm.temporaryDirectory.standardizedFileURL.path
        let scopedTempRoot = tempRootPath.hasSuffix("/") ? tempRootPath : tempRootPath + "/"
        let target = url.standardizedFileURL
        guard target.path.hasPrefix(scopedTempRoot) else { return }

        if fm.fileExists(atPath: target.path) {
            try? fm.removeItem(at: target)
        }

        let parent = target.deletingLastPathComponent()
        if parent.lastPathComponent.hasPrefix(directoryPrefix),
           parent.standardizedFileURL.path.hasPrefix(scopedTempRoot),
           let remaining = try? fm.contentsOfDirectory(atPath: parent.path),
           remaining.isEmpty {
            try? fm.removeItem(at: parent)
        }
    }

    static func exportTimestampSlug(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return formatter.string(from: date)
    }

    private static func replaceMatches(in text: String, using regex: NSRegularExpression, with replacement: String) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: replacement)
    }
}

public struct PilotRepeatabilityProgress: Sendable, Equatable {
    public let easyRepeatsCount: Int
    public let fastRepeatsCount: Int
    public let targetPerBand: Int
    public let distinctDaysCount: Int
    public let isPilotComplete: Bool

    public init(
        easyRepeatsCount: Int,
        fastRepeatsCount: Int,
        targetPerBand: Int = 3,
        distinctDaysCount: Int,
        isPilotComplete: Bool? = nil
    ) {
        self.easyRepeatsCount = easyRepeatsCount
        self.fastRepeatsCount = fastRepeatsCount
        self.targetPerBand = targetPerBand
        self.distinctDaysCount = distinctDaysCount
        self.isPilotComplete = isPilotComplete ?? (
            easyRepeatsCount >= targetPerBand && fastRepeatsCount >= targetPerBand
        )
    }
}

public struct BMEReportExporter: Sendable {
    public static let easyPaceCutoffMPH = 6.0
    public static let easyPaceCutoffKmh = 9.66
    public static let targetRepeatsPerBand = 3

    private static let tempDirectoryPrefix = "runlab-report-"
    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let isoTimestampStyle = Date.ISO8601FormatStyle(timeZone: .gmt)

    private static func formatISODate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = posixLocale
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    public init() {}

    public func pilotProgress(
        sessions: [MatchedRunSession],
        calendar: Calendar = .current
    ) -> PilotRepeatabilityProgress {
        var seenIDs = Set<UUID>()
        var easyDays = Set<Date>()
        var fastDays = Set<Date>()
        var allDays = Set<Date>()

        for session in sessions {
            guard seenIDs.insert(session.id).inserted else { continue }
            guard let point = DeviceAgreementAnalyzer.analyze(session: session).value else { continue }

            let day = calendar.startOfDay(for: point.date)
            allDays.insert(day)

            let speedMPH = RunLabFormatting.speedValue(
                metersPerSecond: point.meanSpeedMetersPerSecond,
                units: .imperial
            )
            if speedMPH < Self.easyPaceCutoffMPH {
                easyDays.insert(day)
            } else {
                fastDays.insert(day)
            }
        }

        return PilotRepeatabilityProgress(
            easyRepeatsCount: easyDays.count,
            fastRepeatsCount: fastDays.count,
            targetPerBand: Self.targetRepeatsPerBand,
            distinctDaysCount: allDays.count
        )
    }

    public func generateMarkdownReport(
        sessions: [MatchedRunSession],
        analyses: [UUID: WorkoutAnalysisSnapshot],
        agreement: MetricAvailability<DeviceAgreementSummary>,
        vo2Max: MetricAvailability<VO2MaxEstimate>,
        units: UnitPreference,
        isDemo: Bool,
        generatedAt: Date = Date()
    ) -> String {
        let containsDemoSessions = sessions.contains(where: \.isDemo)
        let flaggedDemo = isDemo || containsDemoSessions
        let pilot = pilotProgress(sessions: sessions)

        let sortedSessions = sessions.sorted { lhs, rhs in
            if lhs.startDate != rhs.startDate {
                return lhs.startDate > rhs.startDate
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        var lines: [String] = []

        if flaggedDemo {
            lines.append("# [SYNTHETIC DEMO DATA] RunLab BME Experiment Report")
            lines.append("")
            lines.append("> **[SYNTHETIC DEMO DATA]** This report was generated from isolated synthetic demo sessions and does not represent real physiological measurements or Apple Health records.")
        } else {
            lines.append("# RunLab BME Experiment Report")
        }

        lines.append("")
        lines.append("- **Generated (UTC):** \(generatedAt.formatted(Self.isoTimestampStyle))")
        lines.append("- **Units:** \(units == .imperial ? "Miles / mph" : "Kilometers / km/h")")
        lines.append("- **Sessions Included:** \(sortedSessions.count) (\(sortedSessions.filter(\.isMatched).count) matched Watch + treadmill)")
        lines.append("- **Privacy Notice:** De-identified local summary containing no user names, no serial numbers, no Bluetooth MAC addresses, and no full hardware or session UUIDs.")
        lines.append("")

        // Section 1: Repeatability Pilot Progress
        lines.append("## 1. Watch vs. Treadmill Repeatability Pilot Progress")
        lines.append("")
        lines.append("Protocol target (`docs/Methods.md` §1): **\(pilot.targetPerBand) repeats at Easy pace** (`< 6.0 mph` / `< 9.66 km/h`) and **\(pilot.targetPerBand) repeats at Faster pace** (`≥ 6.0 mph` / `≥ 9.66 km/h`) across distinct calendar days with matched Watch and treadmill distance.")
        lines.append("")
        lines.append("- **Easy:** \(pilot.easyRepeatsCount)/\(pilot.targetPerBand) distinct day(s)")
        lines.append("- **Faster:** \(pilot.fastRepeatsCount)/\(pilot.targetPerBand) distinct day(s)")
        lines.append("- **Distinct Days:** \(pilot.distinctDaysCount)")
        lines.append("- **Status:** \(pilot.isPilotComplete ? "Pilot Complete" : "In Progress")")
        lines.append("")

        // Section 2: Watch vs. Treadmill Agreement Summary
        lines.append("## 2. Watch vs. Treadmill Agreement Summary")
        lines.append("")
        lines.append("Signed disagreement is defined as `100 × (d_watch − d_treadmill) / d_treadmill`. Neither device is a calibrated laboratory reference; repeated runs on distinct days are treated as the unit of analysis.")
        lines.append("")

        switch agreement {
        case .available(let summary, _, let quality, let methodVersion, _):
            lines.append("- **Matched Trials (n):** \(summary.points.count)")
            lines.append("- **Mean Signed Bias:** \(formatSignedPercent(summary.meanSignedPercent))")
            lines.append("- **Mean Absolute Error (MAE):** \(formatPercent(summary.meanAbsolutePercent))")
            lines.append("- **Sample SD:** \(formatPercent(summary.standardDeviationPercent))")
            lines.append("- **Bland-Altman 95% LoA:** [\(formatSignedPercent(summary.lowerLimitOfAgreementPercent)), \(formatSignedPercent(summary.upperLimitOfAgreementPercent))]")
            lines.append("- **Quality / Method:** `\(quality.rawValue)` / `\(methodVersion)`")
            lines.append("")

            if !summary.speedBands.isEmpty {
                lines.append("### Speed-Band Breakdown")
                lines.append("")
                lines.append("| Speed Band | n | Mean Signed Bias | Mean Absolute Error |")
                lines.append("|---|---:|---:|---:|")
                for band in summary.speedBands {
                    lines.append("| \(escapeTableCell(band.label)) | \(band.sampleCount) | \(formatSignedPercent(band.meanSignedPercent)) | \(formatPercent(band.meanAbsolutePercent)) |")
                }
                lines.append("")
            }
        case .unavailable(let reason, let guidance, let methodVersion):
            lines.append("*Withheld (`\(methodVersion)`):* \(ExportPrivacySanitizer.sanitizeText(reason))")
            if let guidance {
                lines.append("  \(ExportPrivacySanitizer.sanitizeText(guidance))")
            }
            lines.append("")
        }

        // Section 3: Per-Run Trial Table
        lines.append("## 3. Per-Run Trial Summary")
        lines.append("")
        if sortedSessions.isEmpty {
            lines.append("*No sessions available.*")
            lines.append("")
        } else {
            lines.append("| Session | Date (UTC) | Speed | Watch Dist | Treadmill Dist | Signed Disagreement | Provenance | Conditions |")
            lines.append("|---|---|---:|---:|---:|---:|---|---|")

            for session in sortedSessions {
                let idPrefix = String(session.id.uuidString.lowercased().prefix(8))
                let dateText = Self.formatISODate(session.startDate)
                let analysis = analyses[session.id]
                let agreementPoint = analysis?.deviceAgreement.value ?? DeviceAgreementAnalyzer.analyze(session: session).value

                let speedText: String
                if let speed = agreementPoint?.meanSpeedMetersPerSecond ?? analysis?.averageSpeedMetersPerSecond, speed.isFinite, speed > 0 {
                    speedText = RunLabFormatting.formatSpeed(metersPerSecond: speed, units: units)
                } else {
                    speedText = "—"
                }

                let watchDistValue = agreementPoint?.watchDistanceMeters ?? session.healthKitWorkout?.watchTotalDistanceMeters
                let watchDistText = formatDistanceIfFinite(watchDistValue, units: units)

                let treadmillDistValue = agreementPoint?.treadmillDistanceMeters
                    ?? session.treadmillSession?.manualEntry?.totalDistanceMeters
                    ?? session.treadmillSession?.totalDistanceMeters
                let treadmillDistText = formatDistanceIfFinite(treadmillDistValue, units: units)

                let disagreementText = agreementPoint.map { formatSignedPercent($0.signedDisagreementPercent) } ?? "—"
                let provenanceText = sessionProvenanceLabel(for: session)
                let conditionsText = experimentalConditionsLabel(for: session)

                lines.append(
                    "| `\(idPrefix)` | \(dateText) | \(speedText) | \(watchDistText) | \(treadmillDistText) | \(disagreementText) | \(escapeTableCell(provenanceText)) | \(escapeTableCell(conditionsText)) |"
                )
            }
            lines.append("")
        }

        // Section 4: Submaximal VO2 Max Summary & Benchmark Citation
        lines.append("## 4. Submaximal VO₂ Max Summary & Validation Benchmark")
        lines.append("")

        switch vo2Max {
        case .available(let estimate, let provenance, let quality, let methodVersion, let note):
            let sanitizedHRSource = ExportPrivacySanitizer.sanitizeText(estimate.maxHeartRateSource, fallback: "Model assumption")
            lines.append("- **Estimate:** \(formatDecimal(estimate.vo2MaxMLKgMin, decimals: 1)) mL/kg/min (95% band: \(formatDecimal(estimate.lowerBoundMLKgMin, decimals: 1))–\(formatDecimal(estimate.upperBoundMLKgMin, decimals: 1)), SE: \(formatDecimal(estimate.standardErrorMLKgMin, decimals: 1)))")
            lines.append("- **Assumed HRmax:** \(formatDecimal(estimate.assumedMaxHeartRateBPM, decimals: 0)) bpm (\(sanitizedHRSource))")
            lines.append("- **Regression Fit:** R² = \(formatDecimal(estimate.rSquared, decimals: 3)), HR span = \(formatDecimal(estimate.heartRateSpanBPM, decimals: 1)) bpm, \(estimate.stageCount) stage(s) across \(estimate.pooledSessionCount) session(s)")
            lines.append("- **Provenance / Quality / Method:** \(provenance.displayName) / `\(quality.rawValue)` / `\(methodVersion)`")
            if estimate.isTeenExploratory {
                lines.append("- **Teen Exploratory Warning (`age < 18`):** Flagged as exploratory. In the Trinity College Dublin `< 18` subgroup (n = \(DublinBenchmarkReference.teenExploratoryEligibleTests) eligible), MAE rose to \(formatDecimal(DublinBenchmarkReference.teenExploratoryMAEMLKgMin, decimals: 2)) mL/kg/min (MAPE \(formatDecimal(DublinBenchmarkReference.teenExploratoryMAPEPercent, decimals: 2))%).")
            }
            if let note {
                lines.append("- **Note:** \(ExportPrivacySanitizer.sanitizeText(note))")
            }
        case .unavailable(let reason, let guidance, let methodVersion):
            lines.append("*Withheld (`\(methodVersion)`):* \(ExportPrivacySanitizer.sanitizeText(reason))")
            if let guidance {
                lines.append("  \(ExportPrivacySanitizer.sanitizeText(guidance))")
            }
        }

        lines.append("")
        lines.append("### External Validation Reference")
        lines.append("")
        lines.append("Submaximal VO₂ max and heart-rate deflection models are benchmarked against the **Trinity College Dublin Human Performance Laboratory Graded Incremental Test Dataset** (`doi:\(DublinBenchmarkReference.datasetDOI)`, \(DublinBenchmarkReference.license); n = \(DublinBenchmarkReference.eligiblePrimaryAdultTests) eligible adult tests across \(DublinBenchmarkReference.uniquePrimarySubjects) proxy subjects, out of \(DublinBenchmarkReference.totalRunningTests) total running tests).")
        lines.append("")
        if let primaryModel = DublinBenchmarkReference.vo2Models.first {
            lines.append("- **Primary Benchmark (\(primaryModel.name)):** bias \(formatSignedDecimal(primaryModel.biasMLKgMin, decimals: 2)) mL/kg/min, MAE \(formatDecimal(primaryModel.maeMLKgMin, decimals: 2)) mL/kg/min, MAPE \(formatDecimal(primaryModel.mapePercent, decimals: 2))%, 95% LoA [\(formatSignedDecimal(primaryModel.loaLowerMLKgMin, decimals: 2)), \(formatSignedDecimal(primaryModel.loaUpperMLKgMin, decimals: 2))], within ±5: \(formatDecimal(primaryModel.within5Percent, decimals: 1))%, r = \(formatDecimal(primaryModel.pearsonR, decimals: 3)).")
        }
        lines.append("")

        // Section 5: Scientific Limitations
        lines.append("## 5. Scientific Limitations")
        lines.append("")
        lines.append("1. **No calibrated lab reference:** Neither Apple Watch arm-swing distance nor home treadmill console/belt distance is a laboratory-calibrated gold standard; belt speed can drift under load.")
        lines.append("2. **Independent trial unit:** Repeatability must be evaluated across distinct runs/days, never by treating individual telemetry packets as independent samples.")
        lines.append("3. **Sensor mismatch:** Validation used Cosmed radio-telemetry HR and motorized lab treadmills; consumer optical wrist HR introduces additional motion and lag artifacts.")
        lines.append("4. **Zero-incline reference only:** All Trinity College Dublin running tests used 0% grade. The ACSM grade term (`0.9vg`) and Minetti flat-equivalent model are not externally validated against gas exchange here.")
        lines.append("5. **Cohort generalizability & individual spread:** The benchmark cohort consists mainly of well-trained young adults (ages 18.5–44.0, n = 0 for age 45+); `< 18` agreement is weak. Even for the primary model, 95% LoA span 26.9 mL/kg/min and 44.7% of estimates miss by more than ±5 mL/kg/min.")
        lines.append("6. **Decoupled predictions & safety:** Indoor race predictions never consume estimated VO₂ max, and RunLab never writes synthetic or estimated values to Apple Health or prompts maximal exercise tests.")
        lines.append("")

        return lines.joined(separator: "\n")
    }

    public func generateHTMLReport(
        markdown: String,
        isDemo: Bool,
        generatedAt: Date = Date()
    ) -> String {
        let title = isDemo ? "[SYNTHETIC DEMO DATA] RunLab BME Experiment Report" : "RunLab BME Experiment Report"
        let bodyHTML = renderMarkdownToSafeHTML(markdown)

        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escapeHTML(title))</title>
        <style>
        :root { color-scheme: dark light; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif; line-height: 1.5; }
        body { max-width: 960px; margin: 0 auto; padding: 24px; }
        h1, h2, h3 { line-height: 1.25; }
        blockquote { border-left: 3px solid #d97706; margin: 16px 0; padding: 8px 14px; background: rgba(217, 119, 6, 0.12); }
        table { border-collapse: collapse; width: 100%; margin: 16px 0; font-size: 0.92rem; }
        th, td { border: 1px solid rgba(128, 128, 128, 0.35); padding: 6px 10px; text-align: left; }
        td.num, th.num { text-align: right; font-variant-numeric: tabular-nums; }
        code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 0.9em; }
        footer { margin-top: 32px; font-size: 0.8rem; opacity: 0.72; }
        </style>
        </head>
        <body>
        \(bodyHTML)
        <footer>Exported locally by RunLab on \(escapeHTML(generatedAt.formatted(Self.isoTimestampStyle))). No external resources or scripts.</footer>
        </body>
        </html>
        """
    }

    public func exportReportToTemporaryFile(
        markdown: String,
        isDemo: Bool,
        generatedAt: Date = Date()
    ) throws -> URL {
        let stamp = ExportPrivacySanitizer.exportTimestampSlug(generatedAt)
        let prefix = isDemo ? "runlab-demo-bme-report" : "runlab-bme-report"
        let fileURL = try ExportPrivacySanitizer.safeTempFileURL(
            directoryPrefix: Self.tempDirectoryPrefix,
            filename: "\(prefix)-\(stamp).md"
        )
        try ExportPrivacySanitizer.writeProtectedTempFile(content: markdown, to: fileURL)
        return fileURL
    }

    public func cleanup(at url: URL) {
        ExportPrivacySanitizer.cleanupTempFile(at: url, directoryPrefix: Self.tempDirectoryPrefix)
    }

    // MARK: - Formatting & Sanitization Helpers

    private func sessionProvenanceLabel(for session: MatchedRunSession) -> String {
        if session.isDemo {
            return "Synthetic Demo"
        }
        var parts: [String] = []
        if session.healthKitWorkout != nil {
            parts.append(MeasurementProvenance.watchMeasured.shortBadge)
        }
        if let tm = session.treadmillSession {
            if tm.captureMode == .manualConsole {
                parts.append(MeasurementProvenance.manualInput.shortBadge)
            } else {
                parts.append(tm.totalDistanceProvenance.shortBadge)
            }
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " + ")
    }

    private func experimentalConditionsLabel(for session: MatchedRunSession) -> String {
        guard let manual = session.treadmillSession?.manualEntry else { return "—" }
        var tags: [String] = []
        if let fanOn = manual.fanOn {
            tags.append(fanOn ? "Fan: On" : "Fan: Off")
        }
        if let railUse = manual.railUseNoted {
            tags.append(railUse ? "Rail use: Yes" : "Rail use: No")
        }
        return tags.isEmpty ? "—" : tags.joined(separator: ", ")
    }

    private func formatDistanceIfFinite(_ meters: Double?, units: UnitPreference) -> String {
        guard let meters, meters.isFinite, meters >= 0 else { return "—" }
        return RunLabFormatting.formatDistance(meters: meters, units: units)
    }

    private func formatDecimal(_ value: Double, decimals: Int) -> String {
        guard value.isFinite else { return "—" }
        let normalized = value == 0 ? 0.0 : value
        return String(format: "%.\(decimals)f", locale: Self.posixLocale, normalized)
    }

    private func formatSignedDecimal(_ value: Double, decimals: Int) -> String {
        guard value.isFinite else { return "—" }
        let normalized = value == 0 ? 0.0 : value
        return String(format: "%+.\(decimals)f", locale: Self.posixLocale, normalized)
    }

    private func formatPercent(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        let normalized = value == 0 ? 0.0 : value
        return String(format: "%.2f%%", locale: Self.posixLocale, normalized)
    }

    private func formatSignedPercent(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        let normalized = value == 0 ? 0.0 : value
        return String(format: "%+.2f%%", locale: Self.posixLocale, normalized)
    }

    private func escapeTableCell(_ text: String) -> String {
        ExportPrivacySanitizer.sanitizeText(text)
            .replacingOccurrences(of: "|", with: "\\|")
    }

    private func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private func renderInlineMarkdown(_ text: String) -> String {
        var escaped = escapeHTML(text)
        escaped = applyInlineWrap(escaped, marker: "**", openTag: "<strong>", closeTag: "</strong>")
        escaped = applyInlineWrap(escaped, marker: "`", openTag: "<code>", closeTag: "</code>")
        escaped = applyInlineWrap(escaped, marker: "*", openTag: "<em>", closeTag: "</em>")
        return escaped
    }

    private func applyInlineWrap(_ text: String, marker: String, openTag: String, closeTag: String) -> String {
        let components = text.components(separatedBy: marker)
        guard components.count >= 3 else { return text }
        var result = ""
        for (index, part) in components.enumerated() {
            if index == components.count - 1 && components.count.isMultiple(of: 2) {
                result += marker + part
            } else if index > 0 {
                result += index.isMultiple(of: 2) ? closeTag + part : openTag + part
            } else {
                result += part
            }
        }
        return result
    }

    private func renderMarkdownToSafeHTML(_ markdown: String) -> String {
        let rawLines = markdown.components(separatedBy: .newlines)
        var html: [String] = []
        var inList = false
        var inOrderedList = false
        var inTable = false
        var isTableHeader = false

        func closeLists() {
            if inList { html.append("</ul>"); inList = false }
            if inOrderedList { html.append("</ol>"); inOrderedList = false }
        }
        func closeTable() {
            if inTable { html.append("</tbody></table>"); inTable = false; isTableHeader = false }
        }

        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                closeLists()
                closeTable()
                continue
            }
            if trimmed.hasPrefix("# ") {
                closeLists(); closeTable()
                html.append("<h1>\(renderInlineMarkdown(String(trimmed.dropFirst(2))))</h1>")
            } else if trimmed.hasPrefix("## ") {
                closeLists(); closeTable()
                html.append("<h2>\(renderInlineMarkdown(String(trimmed.dropFirst(3))))</h2>")
            } else if trimmed.hasPrefix("### ") {
                closeLists(); closeTable()
                html.append("<h3>\(renderInlineMarkdown(String(trimmed.dropFirst(4))))</h3>")
            } else if trimmed.hasPrefix("> ") {
                closeLists(); closeTable()
                html.append("<blockquote><p>\(renderInlineMarkdown(String(trimmed.dropFirst(2))))</p></blockquote>")
            } else if trimmed.hasPrefix("|") && trimmed.hasSuffix("|") {
                closeLists()
                let cells = splitMarkdownRow(trimmed)
                if cells.allSatisfy({ $0.trimmingCharacters(in: CharacterSet(charactersIn: "-: ")).isEmpty }) {
                    if isTableHeader {
                        html.append("</thead><tbody>")
                        isTableHeader = false
                    }
                    continue
                }
                if !inTable {
                    html.append("<table><thead><tr>")
                    for cell in cells {
                        html.append("<th>\(renderInlineMarkdown(cell))</th>")
                    }
                    html.append("</tr>")
                    inTable = true
                    isTableHeader = true
                } else {
                    html.append("<tr>")
                    for cell in cells {
                        html.append("<td>\(renderInlineMarkdown(cell))</td>")
                    }
                    html.append("</tr>")
                }
            } else if trimmed.hasPrefix("- ") {
                closeTable()
                if inOrderedList { html.append("</ol>"); inOrderedList = false }
                if !inList { html.append("<ul>"); inList = true }
                html.append("<li>\(renderInlineMarkdown(String(trimmed.dropFirst(2))))</li>")
            } else if let dotRange = trimmed.range(of: ". "),
                      Int(trimmed[..<dotRange.lowerBound]) != nil {
                closeTable()
                if inList { html.append("</ul>"); inList = false }
                if !inOrderedList { html.append("<ol>"); inOrderedList = true }
                html.append("<li>\(renderInlineMarkdown(String(trimmed[dotRange.upperBound...])))</li>")
            } else {
                closeLists(); closeTable()
                html.append("<p>\(renderInlineMarkdown(trimmed))</p>")
            }
        }

        closeLists()
        closeTable()
        return html.joined(separator: "\n")
    }

    private func splitMarkdownRow(_ row: String) -> [String] {
        var inner = row
        if inner.hasPrefix("|") { inner.removeFirst() }
        if inner.hasSuffix("|") { inner.removeLast() }
        return inner
            .replacingOccurrences(of: "\\|", with: "\u{0000}")
            .components(separatedBy: "|")
            .map { $0.replacingOccurrences(of: "\u{0000}", with: "|").trimmingCharacters(in: .whitespaces) }
    }
}
