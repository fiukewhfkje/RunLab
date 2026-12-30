import Foundation
import Testing
@testable import RunLabCore

private func makePilotSession(
    id: UUID = UUID(),
    startDate: Date,
    durationSeconds: TimeInterval = 1800,
    speedMPH: Double,
    watchDeltaFraction: Double = -0.03,
    title: String = "Pilot Run",
    notes: String? = nil,
    machineLabel: String = "FTMS Treadmill",
    manualEntry: ManualConsoleEntry? = nil,
    includeWatch: Bool = true,
    includeTreadmill: Bool = true,
    isDemo: Bool = false
) -> MatchedRunSession {
    let mps = speedMPH * 0.44704
    let tmDistance = mps * durationSeconds
    let watchDistance = tmDistance * (1.0 + watchDeltaFraction)
    let endDate = startDate.addingTimeInterval(durationSeconds)

    let hk: HealthKitWorkoutRecord? = includeWatch
        ? HealthKitWorkoutRecord(
            id: UUID(),
            startDate: startDate,
            endDate: endDate,
            activeDurationSeconds: durationSeconds,
            indoorClassification: .confirmedIndoor,
            source: SampleSourceMetadata(
                sourceName: "Apple Watch",
                bundleIdentifier: "com.apple.health.workout",
                deviceModel: "Watch SE",
                isWatch: true
            ),
            watchTotalDistanceMeters: watchDistance,
            heartRateSamples: [
                HeartRateSample(timestamp: startDate, bpm: 138),
                HeartRateSample(timestamp: endDate, bpm: 152)
            ]
        )
        : nil

    let tm: TreadmillSessionRecord? = includeTreadmill
        ? TreadmillSessionRecord(
            id: UUID(),
            startDate: startDate,
            endDate: endDate,
            captureMode: manualEntry == nil ? .ftmsLive : .manualConsole,
            machineLabel: machineLabel,
            samples: manualEntry == nil
                ? [
                    TreadmillSample(timestamp: startDate, elapsedMonotonicSeconds: 0, speedMetersPerSecond: mps, inclinePercent: 1.0, cumulativeDistanceMeters: 0),
                    TreadmillSample(timestamp: endDate, elapsedMonotonicSeconds: durationSeconds, speedMetersPerSecond: mps, inclinePercent: 1.0, cumulativeDistanceMeters: tmDistance)
                ]
                : [],
            manualEntry: manualEntry,
            totalDistanceMeters: manualEntry?.totalDistanceMeters ?? tmDistance,
            totalDistanceProvenance: manualEntry == nil ? .treadmillMeasured : .manualInput
        )
        : nil

    return MatchedRunSession(
        id: id,
        title: title,
        notes: notes,
        healthKitWorkout: hk,
        treadmillSession: tm,
        matchMetadata: (hk != nil && tm != nil)
            ? SessionMatchMetadata(
                overlapSeconds: durationSeconds,
                overlapRatio: 1.0,
                userConfirmed: true,
                matchedMovingIntervals: [TimeIntervalWindow(start: startDate, end: endDate)]
            )
            : nil,
        isDemo: isDemo,
        createdAt: startDate,
        updatedAt: endDate
    )
}

@Suite("BMEReportExporter Tests")
struct BMEReportExporterTests {
    private let referenceDate = Date(timeIntervalSince1970: 1_767_000_000)

    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    @Test("Computes repeatability pilot progress across distinct days and bands while ignoring unmatched runs")
    func pilotProgressTracking() {
        let exporter = BMEReportExporter()
        let empty = exporter.pilotProgress(sessions: [], calendar: utcCalendar)
        #expect(empty == PilotRepeatabilityProgress(easyRepeatsCount: 0, fastRepeatsCount: 0, targetPerBand: 3, distinctDaysCount: 0, isPilotComplete: false))

        let day1 = utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 9))!
        let day1Evening = utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 18))!
        let day2 = utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 9))!
        let day3 = utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 9))!
        let day4 = utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 9))!

        // Duplicate easy day + 1 fast on day 1 + unmatched runs should be counted properly
        let sessions: [MatchedRunSession] = [
            makePilotSession(startDate: day1, speedMPH: 5.4),
            makePilotSession(startDate: day1Evening, speedMPH: 5.6), // same day easy -> still 1 easy repeat
            makePilotSession(startDate: day1Evening, speedMPH: 6.0), // exact cutoff -> Faster band
            makePilotSession(startDate: day2, speedMPH: 5.8),
            makePilotSession(startDate: day2, speedMPH: 5.2, includeTreadmill: false), // unmatched Watch-only
            makePilotSession(startDate: day2, speedMPH: 7.0, includeWatch: false), // unmatched treadmill-only
            makePilotSession(startDate: day3, speedMPH: 6.8)
        ]

        let partial = exporter.pilotProgress(sessions: sessions, calendar: utcCalendar)
        #expect(partial.easyRepeatsCount == 2)
        #expect(partial.fastRepeatsCount == 2)
        #expect(partial.distinctDaysCount == 3)
        #expect(partial.targetPerBand == 3)
        #expect(!partial.isPilotComplete)

        let completeSessions = sessions + [
            makePilotSession(startDate: day3, speedMPH: 5.5),
            makePilotSession(startDate: day4, speedMPH: 7.4)
        ]
        let complete = exporter.pilotProgress(sessions: completeSessions, calendar: utcCalendar)
        #expect(complete.easyRepeatsCount == 3)
        #expect(complete.fastRepeatsCount == 3)
        #expect(complete.distinctDaysCount == 4)
        #expect(complete.isPilotComplete)
    }

    @Test("Generates Markdown report on demo cohort with watermark, Dublin citation, limitations, and metrics")
    func markdownReportOnDemoCohort() {
        let exporter = BMEReportExporter()
        let cohort = DemoDatasetGenerator().generateCohort(referenceDate: referenceDate)
        var analyses: [UUID: WorkoutAnalysisSnapshot] = [:]
        for session in cohort.sessions {
            analyses[session.id] = WorkoutAnalyzer.analyze(session: session, profile: cohort.demoProfile)
        }
        let agreement = DeviceAgreementAnalyzer.summarize(sessions: cohort.sessions)
        let vo2 = VO2MaxEstimator.estimateLongitudinal(sessions: cohort.sessions, profile: cohort.demoProfile, referenceDate: referenceDate)

        let markdown = exporter.generateMarkdownReport(
            sessions: cohort.sessions,
            analyses: analyses,
            agreement: agreement,
            vo2Max: vo2,
            units: .imperial,
            isDemo: true,
            generatedAt: referenceDate
        )

        #expect(markdown.contains("[SYNTHETIC DEMO DATA]"))
        #expect(markdown.contains("**Easy:**"))
        #expect(markdown.contains("**Faster:**"))
        #expect(markdown.contains("**Distinct Days:**"))
        #expect(markdown.contains("Bland-Altman 95% LoA"))
        #expect(markdown.contains("Speed-Band Breakdown"))
        #expect(markdown.contains("doi:\(DublinBenchmarkReference.datasetDOI)"))
        #expect(markdown.contains(DublinBenchmarkReference.license))
        #expect(markdown.contains("Scientific Limitations"))
        #expect(markdown.contains("Synthetic Demo"))
        #expect(markdown.contains("Teen Exploratory Warning"))
        #expect(!markdown.contains("NaN"))
        #expect(!markdown.contains("inf%"))

        for session in cohort.sessions {
            #expect(!markdown.contains(session.id.uuidString))
            #expect(!markdown.contains(session.id.uuidString.lowercased()))
            #expect(markdown.contains(String(session.id.uuidString.lowercased().prefix(8))))
        }
    }

    @Test("Redacts PII, serial numbers, MAC addresses, and hardware IDs on real runs while preserving conditions")
    func markdownAndHTMLPrivacyOnRealRuns() {
        let exporter = BMEReportExporter()
        let canaryName = "ASHTON_PRIVATE_NAME"
        let canaryMAC = "AA:BB:CC:DD:EE:FF"
        let canarySerial = "SN-99887766"
        let canaryUUID = "12345678-1234-5678-9ABC-DEF012345678"

        let sessionID = UUID(uuidString: "A1B2C3D4-E5F6-4789-8012-3456789ABCDE")!
        let start = Date(timeIntervalSince1970: 1_766_900_000)
        let manual = ManualConsoleEntry(
            totalDistanceMeters: 5000,
            averageInclinePercent: 1.0,
            machineLabel: "BowFlex \(canaryMAC) \(canarySerial)",
            calibrationNotes: "Owner \(canaryName) serial \(canarySerial) BLE \(canaryUUID)",
            fanOn: true,
            railUseNoted: false,
            enteredAt: start
        )
        var realSession = makePilotSession(
            id: sessionID,
            startDate: start,
            speedMPH: 6.2,
            title: "\(canaryName) Secret Run",
            notes: "Private \(canaryMAC) \(canarySerial) \(canaryUUID)",
            machineLabel: "BowFlex \(canaryMAC)",
            manualEntry: manual,
            isDemo: false
        )
        realSession.healthKitWorkout?.source = SampleSourceMetadata(
            sourceName: "\(canaryName)'s Watch",
            bundleIdentifier: "com.private.\(canarySerial)",
            deviceModel: "Watch \(canaryMAC) \(canaryUUID)",
            isWatch: true
        )

        let agreement = MetricAvailability<DeviceAgreementSummary>.unavailable(
            reason: "Only 1 run logged with \(canaryMAC).",
            guidance: "Complete more runs without \(canarySerial).",
            methodVersion: MethodVersion.deviceAgreementBlandAltman
        )
        let vo2 = MetricAvailability<VO2MaxEstimate>.unavailable(
            reason: "Insufficient stages for \(canaryUUID).",
            guidance: nil,
            methodVersion: MethodVersion.vo2SubmaxLinear
        )

        let markdown = exporter.generateMarkdownReport(
            sessions: [realSession],
            analyses: [:],
            agreement: agreement,
            vo2Max: vo2,
            units: .metric,
            isDemo: false,
            generatedAt: referenceDate
        )

        #expect(!markdown.contains("[SYNTHETIC DEMO DATA]"))
        #expect(!markdown.contains(canaryName))
        #expect(!markdown.contains(canaryMAC))
        #expect(!markdown.contains(canarySerial))
        #expect(!markdown.contains(canaryUUID))
        #expect(!markdown.contains(sessionID.uuidString.lowercased()))
        #expect(markdown.contains("a1b2c3d4"))
        #expect(markdown.contains("Fan: On, Rail use: No"))
        #expect(markdown.contains("Kilometers / km/h"))

        let html = exporter.generateHTMLReport(
            markdown: markdown + "\n<script>alert('xss')</script>\n",
            isDemo: false,
            generatedAt: referenceDate
        )
        #expect(html.contains("<!DOCTYPE html>"))
        #expect(!html.contains("<script>"))
        #expect(html.contains("&lt;script&gt;"))
        #expect(!html.contains(canaryMAC))
        #expect(!html.contains(canarySerial))
        #expect(!html.contains(canaryUUID))
    }

    @Test("Exports Markdown report to excluded temporary file and cleans up safely")
    func tempFileLifecycle() throws {
        let exporter = BMEReportExporter()
        let content = "# [SYNTHETIC DEMO DATA] RunLab BME Experiment Report\n"
        let url = try exporter.exportReportToTemporaryFile(markdown: content, isDemo: true, generatedAt: referenceDate)

        #expect(url.pathExtension == "md")
        #expect(url.lastPathComponent.hasPrefix("runlab-demo-bme-report-"))
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(try String(contentsOf: url, encoding: .utf8) == content)
        let excluded = try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(excluded == true)

        exporter.cleanup(at: url)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
    }
}

@Suite("BLERawLogExporter Tests")
struct BLERawLogExporterTests {
    private let referenceDate = Date(timeIntervalSince1970: 1_767_000_000)

    @Test("Produces valid chronological JSONL with feature flag hex and decoded capabilities")
    func jsonlRoundTripAndOrdering() throws {
        let exporter = BLERawLogExporter()
        let decoder = JSONDecoder()

        let flags = TreadmillFeatureFlags(
            rawMachineFeatures: (1 << 0) | (1 << 2) | (1 << 3) | (1 << 10) | (1 << 12),
            rawTargetSettingFeatures: 0x0000_0003
        )
        let t1 = referenceDate.addingTimeInterval(1.125)
        let t2 = referenceDate.addingTimeInterval(2.500)
        let t3 = referenceDate.addingTimeInterval(3.750)

        // Intentionally pass out of order to verify chronological sorting
        let packets = [
            BLEDiagnosticPacket(receivedAt: t3, characteristicUUID: "2ACD", rawHex: "01 02 03", summary: "Packet 3", warning: nil),
            BLEDiagnosticPacket(receivedAt: t1, characteristicUUID: "00002ACC-0000-1000-8000-00805F9B34FB", rawHex: "05 14 00 00 03 00 00 00", summary: "Feature Flags"),
            BLEDiagnosticPacket(receivedAt: t2, characteristicUUID: "2ACD", rawHex: "0C 00 88 03", summary: "Packet 2", warning: "Split continuation frame")
        ]

        let jsonl = try exporter.exportJSONL(
            deviceLabel: "BowFlex T6",
            featureFlags: flags,
            packets: packets,
            parserWarnings: ["Decoded 16-bit pace from packet length."],
            isReplay: true,
            exportedAt: referenceDate
        )

        let lines = jsonl.split(separator: "\n", omittingEmptySubsequences: true)
        #expect(lines.count == 4)

        let header = try decoder.decode(BLERawLogHeader.self, from: Data(lines[0].utf8))
        #expect(header.schema == "runlab_ble_probe_v1")
        #expect(header.deviceLabel == "BowFlex T6")
        #expect(header.isReplay == true)
        #expect(header.packetCount == 3)
        #expect(header.machineFeaturesHex == "0x0000140D")
        #expect(header.targetSettingFeaturesHex == "0x00000003")
        #expect(header.supportedCapabilities == ["Average Speed", "Total Distance", "Inclination", "Heart Rate", "Elapsed Time"])
        #expect(header.parserWarnings == ["Decoded 16-bit pace from packet length."])

        let entry1 = try decoder.decode(BLERawLogEntry.self, from: Data(lines[1].utf8))
        let entry2 = try decoder.decode(BLERawLogEntry.self, from: Data(lines[2].utf8))
        let entry3 = try decoder.decode(BLERawLogEntry.self, from: Data(lines[3].utf8))

        #expect(entry1.characteristicUUID == "2ACC")
        #expect(entry1.summary == "Feature Flags")
        #expect(entry1.timestampISO8601.contains(".125Z"))

        #expect(entry2.summary == "Packet 2")
        #expect(entry2.warning == "Split continuation frame")
        #expect(entry2.timestampISO8601.contains(".500Z"))

        #expect(entry3.summary == "Packet 3")
        #expect(entry3.warning == nil)
        #expect(entry3.timestampISO8601.contains(".750Z"))
        #expect(entry1.timestampISO8601 < entry2.timestampISO8601)
        #expect(entry2.timestampISO8601 < entry3.timestampISO8601)
    }

    @Test("Scrubs peripheral UUIDs, packet UUIDs, MAC addresses, and serial numbers")
    func privacySanitization() throws {
        let exporter = BLERawLogExporter()
        let canaryMAC = "DE:AD:BE:EF:01:23"
        let canaryPeripheralUUID = "9F1A2B3C-4D5E-4F60-8123-456789ABCDEF"
        let canarySerial = "SN-44556677"
        let packetID = UUID(uuidString: "11112222-3333-4444-8555-666677778888")!

        let packet = BLEDiagnosticPacket(
            id: packetID,
            receivedAt: referenceDate,
            characteristicUUID: "2ACD",
            rawHex: "00 00",
            summary: "Connected \(canaryPeripheralUUID) MAC \(canaryMAC)",
            warning: "Serial \(canarySerial) mismatch"
        )

        let jsonl = try exporter.exportJSONL(
            deviceLabel: "BowFlex T6 \(canaryMAC) \(canarySerial) \(canaryPeripheralUUID)",
            featureFlags: nil,
            packets: [packet],
            parserWarnings: ["Peripheral \(canaryPeripheralUUID) warned \(canaryMAC)"],
            isReplay: false,
            exportedAt: referenceDate
        )

        #expect(!jsonl.contains(canaryMAC))
        #expect(!jsonl.contains(canaryPeripheralUUID))
        #expect(!jsonl.contains(canarySerial))
        #expect(!jsonl.contains(packetID.uuidString))
        #expect(!jsonl.contains(packetID.uuidString.lowercased()))

        let lines = jsonl.split(separator: "\n", omittingEmptySubsequences: true)
        #expect(lines.count == 2)
        let header = try JSONDecoder().decode(BLERawLogHeader.self, from: Data(lines[0].utf8))
        #expect(header.machineFeaturesHex == nil)
        #expect(header.targetSettingFeaturesHex == nil)
        #expect(header.supportedCapabilities.isEmpty)
        #expect(header.packetCount == 1)
    }

    @Test("Handles empty packet logs and temporary JSONL file lifecycle")
    func emptyLogAndTempFileLifecycle() throws {
        let exporter = BLERawLogExporter()
        let jsonl = try exporter.exportJSONL(
            deviceLabel: "BowFlex T6",
            featureFlags: nil,
            packets: [],
            parserWarnings: [],
            isReplay: false,
            exportedAt: referenceDate
        )

        let lines = jsonl.split(separator: "\n", omittingEmptySubsequences: true)
        #expect(lines.count == 1)
        let header = try JSONDecoder().decode(BLERawLogHeader.self, from: Data(lines[0].utf8))
        #expect(header.packetCount == 0)

        let url = try exporter.exportToTemporaryFile(jsonl: jsonl, isReplay: false, exportedAt: referenceDate)
        #expect(url.pathExtension == "jsonl")
        #expect(url.lastPathComponent.hasPrefix("runlab-ble-probe-"))
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(try String(contentsOf: url, encoding: .utf8) == jsonl)
        let excluded = try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(excluded == true)

        exporter.cleanup(at: url)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
    }
}
