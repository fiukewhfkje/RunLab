import Foundation
import Testing
@testable import RunLabCore

private func makeTempStoreDirectory() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("runlab-store-tests-\(UUID().uuidString.lowercased())", isDirectory: true)
}

private func makeSampleRealSession(
    id: UUID = UUID(),
    title: String = "Real Test Run",
    startDate: Date = Date(timeIntervalSince1970: 1_767_000_000),
    durationSeconds: TimeInterval = 1800,
    watchDistanceMeters: Double? = 4800,
    treadmillDistanceMeters: Double? = 5000,
    inclinePercent: Double? = 1.0,
    notes: String? = nil,
    machineLabel: String = "Gym Treadmill",
    isDemo: Bool = false
) -> MatchedRunSession {
    let endDate = startDate.addingTimeInterval(durationSeconds)
    let source = SampleSourceMetadata(
        sourceName: "Apple Watch",
        bundleIdentifier: "com.apple.health.workout",
        deviceModel: "Watch SE",
        isWatch: true
    )
    let hk = HealthKitWorkoutRecord(
        id: UUID(),
        startDate: startDate,
        endDate: endDate,
        activeDurationSeconds: durationSeconds,
        indoorClassification: .confirmedIndoor,
        source: source,
        watchTotalDistanceMeters: watchDistanceMeters,
        heartRateSamples: [
            HeartRateSample(timestamp: startDate, bpm: 140, source: source),
            HeartRateSample(timestamp: endDate, bpm: 155, source: source)
        ],
        stepCountSamples: [
            QuantityIntervalSample(start: startDate, end: startDate.addingTimeInterval(60), value: 170, source: source)
        ],
        lastSyncedAt: endDate
    )
    let tm = TreadmillSessionRecord(
        id: UUID(),
        startDate: startDate,
        endDate: endDate,
        captureMode: .ftmsLive,
        machineLabel: machineLabel,
        samples: [
            TreadmillSample(
                timestamp: startDate,
                elapsedMonotonicSeconds: 0,
                speedMetersPerSecond: 2.8,
                inclinePercent: inclinePercent,
                cumulativeDistanceMeters: 0,
                qualityFlag: .good,
                distanceProvenance: .treadmillMeasured
            ),
            TreadmillSample(
                timestamp: endDate,
                elapsedMonotonicSeconds: durationSeconds,
                speedMetersPerSecond: 2.8,
                inclinePercent: inclinePercent,
                cumulativeDistanceMeters: treadmillDistanceMeters,
                qualityFlag: .good,
                distanceProvenance: .treadmillMeasured
            )
        ],
        totalDistanceMeters: treadmillDistanceMeters,
        totalDistanceProvenance: .treadmillMeasured
    )
    return MatchedRunSession(
        id: id,
        title: title,
        notes: notes,
        healthKitWorkout: hk,
        treadmillSession: tm,
        matchMetadata: SessionMatchMetadata(
            overlapSeconds: durationSeconds,
            overlapRatio: 1.0,
            userConfirmed: true,
            matchedMovingIntervals: [TimeIntervalWindow(start: startDate, end: endDate)]
        ),
        isDemo: isDemo,
        createdAt: startDate,
        updatedAt: endDate
    )
}

@Suite("LocalSessionStore Tests")
struct LocalSessionStoreTests {
    @Test("Round-trips real sessions sorted newest-first with backup exclusion and sorted ISO8601 JSON")
    func roundTripAndBackupExclusion() async throws {
        let root = makeTempStoreDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalSessionStore(rootDirectory: root)

        let older = makeSampleRealSession(
            title: "Older Run",
            startDate: Date(timeIntervalSince1970: 1_766_900_000)
        )
        let newer = makeSampleRealSession(
            title: "Newer Run",
            startDate: Date(timeIntervalSince1970: 1_767_000_000)
        )

        try await store.saveSession(older)
        try await store.saveSession(newer)

        let loaded = try await store.loadAllSessions()
        #expect(loaded.count == 2)
        #expect(loaded[0].id == newer.id)
        #expect(loaded[1].id == older.id)
        #expect(loaded[0].title == "Newer Run")

        let rootExcluded = try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(rootExcluded == true)

        let sessionFile = root
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent("\(newer.id.uuidString.lowercased()).json")
        let fileExcluded = try sessionFile.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(fileExcluded == true)

        let rawJSON = try String(contentsOf: sessionFile, encoding: .utf8)
        #expect(rawJSON.contains("T"))
        #expect(rawJSON.contains("Z"))

        let summary = await store.storageSummary()
        #expect(summary.sessionCount == 2)
        #expect(summary.fileCount == 2)
        #expect(summary.totalBytes > 0)
        #expect(summary.excludedFromBackup == true)
        #expect(summary.quarantineCount == 0)
    }

    @Test("Rejects synthetic demo sessions strictly")
    func rejectsDemoSessions() async throws {
        let root = makeTempStoreDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalSessionStore(rootDirectory: root)

        let demoSession = DemoDatasetGenerator().generateCohort(referenceDate: Date(timeIntervalSince1970: 1_767_000_000)).sessions[0]
        await #expect(throws: LocalStoreError.demoSessionRejected) {
            try await store.saveSession(demoSession)
        }

        let loaded = try await store.loadAllSessions()
        #expect(loaded.isEmpty)
        let summary = await store.storageSummary()
        #expect(summary.sessionCount == 0)
    }

    @Test("Atomically overwrites existing sessions and supports deletion")
    func atomicOverwriteAndDeletion() async throws {
        let root = makeTempStoreDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalSessionStore(rootDirectory: root)

        let id = UUID()
        var session = makeSampleRealSession(id: id, title: "Initial Title")
        try await store.saveSession(session)

        session.title = "Updated Title"
        try await store.saveSession(session)

        let afterOverwrite = try await store.loadAllSessions()
        #expect(afterOverwrite.count == 1)
        #expect(afterOverwrite[0].title == "Updated Title")

        let sessionsDir = root.appendingPathComponent("sessions", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(atPath: sessionsDir.path)
        #expect(files == ["\(id.uuidString.lowercased()).json"])

        try await store.deleteSession(id: id)
        #expect(try await store.loadAllSessions().isEmpty)

        // Idempotent delete
        try await store.deleteSession(id: id)

        try await store.saveSession(makeSampleRealSession())
        try await store.saveSession(makeSampleRealSession())
        try await store.deleteAllRealSessions()
        #expect(try await store.loadAllSessions().isEmpty)
    }

    @Test func unreadableFilesStayInPlace() async throws {
        let root = makeTempStoreDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalSessionStore(rootDirectory: root)
        for name in ["preferences.json", "outdoor_vo2.json", "hidden_healthkit_workouts.json", "sessions/unreadable.json"] {
            let url = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            await #expect(throws: (any Error).self) {
                switch name {
                case "preferences.json": _ = try await store.loadPreferences()
                case "outdoor_vo2.json": _ = try await store.loadOutdoorVO2Samples()
                case "hidden_healthkit_workouts.json": _ = try await store.loadHiddenHealthKitWorkoutIDs()
                default: _ = try await store.loadAllSessions()
                }
            }
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
        #expect(await store.storageSummary().quarantineCount == 0)
    }

    @Test("Quarantines corrupted JSON and demo-flagged files without crashing")
    func corruptionAndDemoFileQuarantine() async throws {
        let root = makeTempStoreDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalSessionStore(rootDirectory: root)

        let valid = makeSampleRealSession(title: "Valid Real Run")
        try await store.saveSession(valid)

        let sessionsDir = root.appendingPathComponent("sessions", isDirectory: true)
        let corruptURL = sessionsDir.appendingPathComponent("corrupt-entry.json")
        try Data("{ invalid json !!!".utf8).write(to: corruptURL)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var badDate = try #require(JSONSerialization.jsonObject(with: encoder.encode(valid)) as? [String: Any])
        badDate["createdAt"] = "bad-date"
        try JSONSerialization.data(withJSONObject: badDate).write(to: sessionsDir.appendingPathComponent("bad-date.json"))
        let rogueDemo = makeSampleRealSession(title: "Rogue Demo", isDemo: true)
        let rogueURL = sessionsDir.appendingPathComponent("\(rogueDemo.id.uuidString.lowercased()).json")
        try encoder.encode(rogueDemo).write(to: rogueURL)

        let loaded = try await store.loadAllSessions()
        #expect(loaded.count == 1)
        #expect(loaded[0].id == valid.id)

        let warnings = await store.lastLoadWarnings
        #expect(warnings.count == 3)
        #expect(!warnings.joined().contains("140"))
        #expect(!warnings.joined().contains(rogueURL.lastPathComponent))

        let summary = await store.storageSummary()
        #expect(summary.sessionCount == 1)
        #expect(summary.quarantineCount == 3)
    }

    @Test("Persists preferences, HealthKit anchor, and outdoor VO2 samples atomically")
    func auxiliaryPersistence() async throws {
        let root = makeTempStoreDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalSessionStore(rootDirectory: root)

        let defaultPrefs = try await store.loadPreferences()
        #expect(defaultPrefs == AppPreferences())

        let prefs = AppPreferences(
            units: .metric,
            appearance: .light,
            isDemoModeEnabled: false,
            profile: UserPhysiologyProfile(ageYears: 20, customMaxHeartRateBPM: 196, restingHeartRateBPM: 52, preferredTreadmillLabel: "Treadmill 1")
        )
        try await store.savePreferences(prefs)
        #expect(try await store.loadPreferences() == prefs)

        #expect(try await store.loadHealthKitAnchor() == nil)
        let anchorBytes = Data([0x01, 0x02, 0xA3, 0xFF])
        try await store.saveHealthKitAnchor(anchorBytes)
        #expect(try await store.loadHealthKitAnchor() == anchorBytes)
        try await store.saveHealthKitAnchor(nil)
        #expect(try await store.loadHealthKitAnchor() == nil)

        #expect(try await store.loadOutdoorVO2Samples().isEmpty)
        let samples = [
            OutdoorVO2MaxSample(id: UUID(), date: Date(timeIntervalSince1970: 1_766_800_000), vo2MaxMLKgMin: 50.2, sourceName: "Apple Health"),
            OutdoorVO2MaxSample(id: UUID(), date: Date(timeIntervalSince1970: 1_767_000_000), vo2MaxMLKgMin: 51.0, sourceName: "Apple Health")
        ]
        try await store.saveOutdoorVO2Samples(samples)
        #expect(try await store.loadOutdoorVO2Samples() == samples)

        for filename in ["preferences.json", "outdoor_vo2.json"] {
            let fileURL = root.appendingPathComponent(filename)
            let excluded = try fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
            #expect(excluded == true)
        }
    }

    @Test("Persists hidden HealthKit workout IDs, preserves them on delete-all, and quarantines corrupt data")
    func hiddenHealthKitWorkoutIDPersistence() async throws {
        let root = makeTempStoreDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalSessionStore(rootDirectory: root)

        #expect(try await store.loadHiddenHealthKitWorkoutIDs().isEmpty)
        let firstID = UUID()
        let secondID = UUID()
        try await store.saveHiddenHealthKitWorkoutIDs([firstID, secondID])

        let loaded = try await store.loadHiddenHealthKitWorkoutIDs()
        #expect(loaded == [firstID, secondID])

        let hiddenURL = root.appendingPathComponent("hidden_healthkit_workouts.json")
        #expect(try hiddenURL.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(await store.storageSummary().hiddenHealthKitWorkoutCount == 2)

        let session = makeSampleRealSession()
        try await store.saveSession(session)
        try await store.deleteSession(id: session.id)
        #expect(try await store.loadHiddenHealthKitWorkoutIDs() == [firstID, secondID])

        try await store.saveSession(makeSampleRealSession())
        try await store.deleteAllRealSessions()
        #expect(try await store.loadAllSessions().isEmpty)
        #expect(try await store.loadHiddenHealthKitWorkoutIDs() == [firstID, secondID])

        try await store.saveHiddenHealthKitWorkoutIDs([])
        #expect(!FileManager.default.fileExists(atPath: hiddenURL.path))
        #expect(await store.storageSummary().hiddenHealthKitWorkoutCount == 0)

        try Data("not valid json".utf8).write(to: hiddenURL)
        #expect(try await store.loadHiddenHealthKitWorkoutIDs().isEmpty)
        #expect(await store.lastLoadWarnings.count == 1)
        #expect(await store.storageSummary().quarantineCount == 1)
    }
}

@Suite("CSVExporter Tests")
struct CSVExporterTests {
    @Test("Exports exact schema header, round-trips via parser, leaves missing values blank, and excludes PII/hardware IDs")
    func sessionExportSchemaPrivacyAndMissingValues() {
        let exporter = CSVExporter()
        let canaryName = "ASHTON_SECRET_NAME"
        let canaryMAC = "AA:BB:CC:DD:EE:FF"
        let canarySerial = "SN-99887766"

        let session = MatchedRunSession(
            id: UUID(),
            title: canaryName,
            notes: "Private note \(canarySerial)",
            healthKitWorkout: HealthKitWorkoutRecord(
                startDate: Date(timeIntervalSince1970: 1_767_000_000),
                endDate: Date(timeIntervalSince1970: 1_767_001_200),
                source: SampleSourceMetadata(
                    sourceName: "\(canaryName)'s Watch",
                    bundleIdentifier: "com.private.\(canarySerial)",
                    deviceModel: "Watch \(canaryMAC)",
                    isWatch: true
                ),
                watchTotalDistanceMeters: nil,
                heartRateSamples: [HeartRateSample(timestamp: Date(timeIntervalSince1970: 1_767_000_000), bpm: 148.5)]
            ),
            treadmillSession: TreadmillSessionRecord(
                startDate: Date(timeIntervalSince1970: 1_767_000_000),
                endDate: Date(timeIntervalSince1970: 1_767_001_200),
                captureMode: .ftmsLive,
                machineLabel: "LifeFitness \(canaryMAC) \(canarySerial)",
                samples: [
                    TreadmillSample(
                        timestamp: Date(timeIntervalSince1970: 1_767_000_000),
                        elapsedMonotonicSeconds: 0,
                        speedMetersPerSecond: 2.8,
                        inclinePercent: nil,
                        cumulativeDistanceMeters: 0
                    )
                ],
                totalDistanceMeters: 3360
            ),
            isDemo: false
        )

        let analysis = WorkoutAnalysisSnapshot(
            sessionID: session.id,
            averageHeartRateBPM: 148.5,
            peakHeartRateBPM: nil,
            averageSpeedMetersPerSecond: 2.8,
            averageInclinePercent: nil,
            heartRateCoverageRatio: 0.9,
            flatEquivalent: .unavailable(reason: "Missing incline \(canaryName)", guidance: nil, methodVersion: MethodVersion.flatEquivalentMinetti),
            vo2Max: .unavailable(reason: "Insufficient stages", guidance: nil, methodVersion: MethodVersion.vo2SubmaxLinear),
            cardiacDrift: .unavailable(reason: "Too short", guidance: nil, methodVersion: MethodVersion.cardiacDriftHalfMedian),
            efficiency: .available(
                value: EfficiencyResult(metersPerBeat: 1.131, meanSpeedMetersPerMinute: 168.0, meanHeartRateBPM: 148.5, averageInclinePercent: nil),
                provenance: .derived,
                quality: .good,
                methodVersion: MethodVersion.efficiencyMetersPerBeat
            ),
            biomechanics: .unavailable(reason: "No steps", guidance: nil, methodVersion: MethodVersion.biomechanicsSingleSource),
            intervals: .unavailable(reason: "Steady", guidance: nil, methodVersion: MethodVersion.intervalHysteresis),
            lactateThreshold: .unavailable(reason: "Not a ramp", guidance: nil, methodVersion: MethodVersion.lactateThresholdDeflection),
            deviceAgreement: .unavailable(reason: "Watch distance missing", guidance: nil, methodVersion: MethodVersion.deviceAgreementBlandAltman)
        )

        let csv = exporter.exportSessionCSV(session, analysis: analysis)
        #expect(!csv.contains(canaryName))
        #expect(!csv.contains(canaryMAC))
        #expect(!csv.contains(canarySerial))

        let rows = exporter.parseCSV(csv)
        #expect(rows.count > 5)
        #expect(rows[0] == CSVExporter.columns)
        #expect(rows[0].joined(separator: ",") == "session_id,interval_start_iso8601,interval_end_iso8601,source,provenance,metric,value,unit,quality_flag,method_version")

        let forbiddenValues = Set(["nan", "inf", "-inf", "null"])
        for row in rows {
            #expect(row.count == 10)
            #expect(!forbiddenValues.contains(row[6].lowercased()))
        }

        let watchDistRow = rows.first { $0[5] == "watch_total_distance" }
        #expect(watchDistRow?[6] == "")
        #expect(watchDistRow?[8] == QualityFlag.insufficientData.rawValue)

        let inclineRow = rows.first { $0[5] == "treadmill_incline" }
        #expect(inclineRow?[6] == "")
        #expect(inclineRow?[8] == QualityFlag.insufficientData.rawValue)

        let flatRow = rows.first { $0[5] == "flat_equivalent_duration" }
        #expect(flatRow?[6] == "")
        #expect(flatRow?[9] == MethodVersion.flatEquivalentMinetti)

        let efficiencyRow = rows.first { $0[5] == "efficiency" }
        #expect(efficiencyRow?[6] == "1.1310")
        #expect(efficiencyRow?[3] == "runlab_analytics")
    }

    @Test("Exports longitudinal summary CSV and parses strict RFC 4180 edge cases")
    func longitudinalAndRFC4180Parsing() {
        let exporter = CSVExporter()
        let older = makeSampleRealSession(startDate: Date(timeIntervalSince1970: 1_766_900_000))
        let newer = makeSampleRealSession(startDate: Date(timeIntervalSince1970: 1_767_000_000))

        let summaryCSV = exporter.exportLongitudinalSummaryCSV(sessions: [older, newer], analyses: [:])
        let rows = exporter.parseCSV(summaryCSV)
        #expect(rows[0] == CSVExporter.columns)
        #expect(rows[1][0] == newer.id.uuidString.lowercased())
        #expect(rows.allSatisfy { $0.count == 10 })

        let tricky = "a,b,c\r\n\"hello, world\",\"say \"\"hi\"\"\",\"line1\nline2\"\r\n1,,\r\n"
        let parsed = exporter.parseCSV(tricky)
        #expect(parsed == [
            ["a", "b", "c"],
            ["hello, world", "say \"hi\"", "line1\nline2"],
            ["1", "", ""]
        ])
    }

    @Test("Writes temporary CSV export with sanitized filename and cleans it up")
    func temporaryFileLifecycle() throws {
        let exporter = CSVExporter()
        let url = try exporter.exportToTemporaryFile(csv: CSVExporter.schemaHeader + "\r\n", filename: "../../evil/run export")
        #expect(url.pathExtension == "csv")
        #expect(FileManager.default.fileExists(atPath: url.path))
        let excluded = try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(excluded == true)

        exporter.cleanupTemporaryExport(at: url)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
    }
}

@Suite("DemoDatasetGenerator Tests")
struct DemoDatasetGeneratorTests {
    private let fixedDate = Date(timeIntervalSince1970: 1_767_000_000)

    @Test("Generates deterministic cohort of 18 demo sessions, 4 outdoor VO2 readings, and teen profile")
    func reproducibilityAndCohortShape() {
        let generator = DemoDatasetGenerator()
        let first = generator.generateCohort(referenceDate: fixedDate)
        let second = generator.generateCohort(referenceDate: fixedDate)

        #expect(first == second)
        #expect(first.sessions.count == 18)
        #expect(first.outdoorVO2Samples.count == 4)
        #expect(first.demoProfile.ageYears == 17)
        #expect(first.demoProfile.restingHeartRateBPM == 54)
        #expect(first.sessions.allSatisfy { $0.isDemo })
        #expect(Set(first.sessions.map(\.id)).count == 18)

        for session in first.sessions {
            if let hk = session.healthKitWorkout {
                #expect(!hk.heartRateSamples.isEmpty)
                #expect(hk.heartRateSamples.allSatisfy { $0.bpm >= 95 && $0.bpm <= 198 && $0.bpm.isFinite })
            }
            if let tm = session.treadmillSession {
                for sample in tm.samples {
                    if let s = sample.speedMetersPerSecond {
                        #expect(s.isFinite && s > 0)
                    }
                    if let inc = sample.inclinePercent {
                        #expect(inc.isFinite && inc >= 0 && inc <= 10)
                    }
                }
            }
        }
    }

    @Test("Covers all required physiological and edge-case scenarios")
    func coversAllFourteenScenarios() {
        let cohort = DemoDatasetGenerator().generateCohort(referenceDate: fixedDate)
        let sessions = cohort.sessions

        // 1. Rolling Hills 5K
        let hills = sessions[0]
        #expect(abs((hills.treadmillSession?.totalDistanceMeters ?? 0) - 5020) < 1)
        let inclines = hills.treadmillSession?.samples.compactMap(\.inclinePercent) ?? []
        #expect((inclines.min() ?? 99) == 0.0)
        #expect((inclines.max() ?? 0) >= 5.0)
        #expect((inclines.max() ?? 0) <= 5.5)

        // Check Minetti flat-equivalent estimate is roughly ~24:40 (1400–1550 s)
        let samples1 = hills.treadmillSession?.samples ?? []
        var flatMeters = 0.0
        func minettiCost(_ g: Double) -> Double {
            155.4 * pow(g, 5) - 30.4 * pow(g, 4) - 43.3 * pow(g, 3) + 46.3 * pow(g, 2) + 19.5 * g + 3.6
        }
        let c0 = minettiCost(0)
        for i in 1..<samples1.count {
            let dt = samples1[i].elapsedMonotonicSeconds - samples1[i - 1].elapsedMonotonicSeconds
            let v = samples1[i].speedMetersPerSecond ?? 0
            let g = (samples1[i].inclinePercent ?? 0) / 100.0
            flatMeters += v * dt * (minettiCost(g) / c0)
        }
        let actualSpeed = (hills.treadmillSession?.totalDistanceMeters ?? 0) / hills.activeDurationSeconds
        let flatDuration = hills.activeDurationSeconds * ((hills.treadmillSession?.totalDistanceMeters ?? 1) / flatMeters)
        #expect(actualSpeed > 3.0)
        #expect(flatDuration < hills.activeDurationSeconds - 60)

        // 2. Multi-Stage Aerobic Progression Test (4 stages, >40 bpm HR span)
        let prog = sessions[1]
        let progHR = prog.healthKitWorkout?.heartRateSamples ?? []
        let progStageMeans = (0..<4).map { idx -> Double in
            let lo = Double(idx) * 240 + 60
            let hi = Double(idx + 1) * 240
            let vals = progHR.filter {
                let t = $0.timestamp.timeIntervalSince(prog.startDate)
                return t >= lo && t <= hi
            }.map(\.bpm)
            return vals.reduce(0, +) / Double(max(1, vals.count))
        }
        #expect(progStageMeans[3] - progStageMeans[0] >= 40.0)
        #expect(progStageMeans[0] < progStageMeans[1] && progStageMeans[1] < progStageMeans[2] && progStageMeans[2] < progStageMeans[3])

        // 3. 5x2-Min Threshold Intervals
        let intervals = sessions[2]
        let peakSpeedMPH = (intervals.treadmillSession?.samples.compactMap(\.speedMetersPerSecond).max() ?? 0) / 0.44704
        #expect(peakSpeedMPH >= 8.1 && peakSpeedMPH <= 8.3)

        // 4. Steady 30-Min Aerobic Base Run (~+4.2% cardiac drift)
        let drift = sessions[3]
        let driftHR = drift.healthKitWorkout?.heartRateSamples ?? []
        let earlyVals = driftHR.filter { $0.timestamp.timeIntervalSince(drift.startDate) < 900 }.map(\.bpm)
        let lateVals = driftHR.filter { $0.timestamp.timeIntervalSince(drift.startDate) >= 900 }.map(\.bpm)
        let earlyMean = earlyVals.reduce(0, +) / Double(earlyVals.count)
        let lateMean = lateVals.reduce(0, +) / Double(lateVals.count)
        let driftPct = 100.0 * (lateMean / earlyMean - 1.0)
        #expect(driftPct > 3.5 && driftPct < 5.0)

        // 5. Incremental 6-Stage Ramp Test (deflection above 7.6 mph)
        let ramp = sessions[4]
        let rampHR = ramp.healthKitWorkout?.heartRateSamples ?? []
        let rampMeans = (0..<6).map { idx -> Double in
            let lo = Double(idx) * 180 + 60
            let hi = Double(idx + 1) * 180
            let vals = rampHR.filter {
                let t = $0.timestamp.timeIntervalSince(ramp.startDate)
                return t >= lo && t <= hi
            }.map(\.bpm)
            return vals.reduce(0, +) / Double(vals.count)
        }
        let earlySlope = (rampMeans[3] - rampMeans[0]) / 3.0
        let lateSlope = (rampMeans[5] - rampMeans[3]) / 2.0
        #expect(lateSlope < earlySlope * 0.65)

        // 6. Long Endurance 10.5K
        let longRun = sessions[5]
        #expect(abs((longRun.treadmillSession?.totalDistanceMeters ?? 0) - 10_500) < 1)
        #expect(abs(longRun.activeDurationSeconds - 3720) < 1)

        // 7. Fast 20-Min Tempo
        let tempo = sessions[6]
        #expect(abs(tempo.activeDurationSeconds - 1200) < 1)
        let tempoHR = (tempo.healthKitWorkout?.heartRateSamples.map(\.bpm).reduce(0, +) ?? 0) / Double(max(1, tempo.healthKitWorkout?.heartRateSamples.count ?? 1))
        let hrmax = cohort.demoProfile.resolvedMaxHeartRate()!.bpm
        #expect(tempoHR / hrmax > 0.80 && tempoHR / hrmax < 0.88)

        // 8. BLE Dropout & Counter-Reset
        let dropout = sessions[7]
        let gap = dropout.treadmillSession?.interruptionIntervals.first
        #expect(gap != nil)
        #expect(abs((gap?.duration ?? 0) - 30) < 0.1)
        #expect(dropout.treadmillSession?.counterResetTimestamps.count == 1)
        let samplesInGap = dropout.treadmillSession?.samples.filter {
            $0.timestamp > gap!.start && $0.timestamp < gap!.end
        } ?? []
        #expect(samplesInGap.isEmpty)

        // 9. Missing-Incline Run
        let noIncline = sessions[8]
        #expect(noIncline.treadmillSession?.hasInclineTelemetry == false)
        #expect(noIncline.treadmillSession?.samples.allSatisfy { $0.inclinePercent == nil } == true)

        // 10. Watch-Only + Manual Console Entry
        let manual = sessions[9]
        #expect(manual.treadmillSession?.captureMode == .manualConsole)
        #expect(abs((manual.treadmillSession?.manualEntry?.totalDistanceMeters ?? 0) - 5000) < 0.1)
        #expect(abs((manual.healthKitWorkout?.watchTotalDistanceMeters ?? 0) - 4780) < 0.1)
        #expect(manual.treadmillSession?.manualEntry?.fanOn == true)
        #expect(manual.treadmillSession?.manualEntry?.railUseNoted == false)

        // 11. Unmatched Watch-Only Indoor Run
        let unmatched = sessions[10]
        #expect(unmatched.healthKitWorkout != nil)
        #expect(unmatched.treadmillSession == nil)
        #expect(!unmatched.isMatched)

        // 12–14. Agreement Pilot Runs
        let expectedDeltas = [-1.8, -4.1, -6.5]
        for (offset, expected) in expectedDeltas.enumerated() {
            let pilot = sessions[11 + offset]
            let watchDist = pilot.healthKitWorkout?.watchTotalDistanceMeters ?? 0
            let tmDist = pilot.treadmillSession?.totalDistanceMeters ?? 1
            let signedPct = 100.0 * (watchDist - tmDist) / tmDist
            #expect(abs(signedPct - expected) < 0.05)
        }
    }
}
