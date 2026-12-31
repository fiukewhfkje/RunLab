import Foundation

public enum LocalStoreError: Error, Sendable, Equatable, LocalizedError {
    case demoSessionRejected
    case encodingFailed(String)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .demoSessionRejected:
            "Synthetic demo sessions cannot be saved to the real local store."
        case .encodingFailed(let detail):
            "Failed to encode local store payload: \(detail)"
        case .writeFailed(let detail):
            "Failed to write local store payload: \(detail)"
        }
    }
}

public struct LocalStorageSummary: Codable, Sendable, Equatable {
    public var sessionCount: Int
    public var fileCount: Int
    public var totalBytes: Int64
    public var excludedFromBackup: Bool
    public var quarantineCount: Int
    public var hiddenHealthKitWorkoutCount: Int

    public init(
        sessionCount: Int,
        fileCount: Int,
        totalBytes: Int64,
        excludedFromBackup: Bool,
        quarantineCount: Int = 0,
        hiddenHealthKitWorkoutCount: Int = 0
    ) {
        self.sessionCount = sessionCount
        self.fileCount = fileCount
        self.totalBytes = totalBytes
        self.excludedFromBackup = excludedFromBackup
        self.quarantineCount = quarantineCount
        self.hiddenHealthKitWorkoutCount = hiddenHealthKitWorkoutCount
    }
}

extension MatchedRunSession {
    static func newestFirst(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.startDate != rhs.startDate { return lhs.startDate > rhs.startDate }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

public actor LocalSessionStore: SessionStoreProtocol {
    public static func defaultRootDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("RunLab", isDirectory: true)
            .appendingPathComponent("RealData", isDirectory: true)
    }

    public let rootDirectory: URL
    public private(set) var lastLoadWarnings: [String] = []

    private let sessionsDirectory: URL
    private let quarantineDirectory: URL
    private let preferencesURL: URL
    private let healthKitAnchorURL: URL
    private let hiddenHealthKitWorkoutsURL: URL
    private let outdoorVO2URL: URL

    private static let storedDates = JSONDecoder.DateDecodingStrategy.custom { decoder in
        let text = try decoder.singleValueContainer().decode(String.self)
        let style = Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains("."))
        return try style.parse(text)
    }

    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(rootDirectory: URL = LocalSessionStore.defaultRootDirectory()) {
        self.rootDirectory = rootDirectory
        self.sessionsDirectory = rootDirectory.appendingPathComponent("sessions", isDirectory: true)
        self.quarantineDirectory = rootDirectory.appendingPathComponent("quarantine", isDirectory: true)
        self.preferencesURL = rootDirectory.appendingPathComponent("preferences.json", isDirectory: false)
        self.healthKitAnchorURL = rootDirectory.appendingPathComponent("healthkit_anchor.bin", isDirectory: false)
        self.hiddenHealthKitWorkoutsURL = rootDirectory.appendingPathComponent("hidden_healthkit_workouts.json", isDirectory: false)
        self.outdoorVO2URL = rootDirectory.appendingPathComponent("outdoor_vo2.json", isDirectory: false)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.ISO8601Format(.init(includingFractionalSeconds: true)))
        }
        encoder.outputFormatting = [.sortedKeys]
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = Self.storedDates
        self.decoder = decoder
    }

    private static func readSession(at url: URL, decoder: JSONDecoder) throws -> MatchedRunSession {
        var session = try decoder.decode(MatchedRunSession.self, from: Data(contentsOf: url))
        let previousEnd = session.treadmillSession?.endDate
        session.treadmillSession?.trimTrailingSignalLoss()
        if let belt = session.treadmillSession, belt.endDate != previousEnd,
           let watch = session.healthKitWorkout, let metadata = session.matchMetadata {
            session.matchMetadata = SessionMatcher.confirmMatch(
                workout: watch, treadmill: belt, clockOffsetSeconds: metadata.clockOffsetSeconds,
                confirmedAt: metadata.confirmedAt ?? session.createdAt
            ).matchMetadata
            session.matchMetadata?.confirmedAt = metadata.confirmedAt
            session.matchMetadata?.userConfirmed = metadata.userConfirmed
        }
        return session
    }

    public func loadAllSessions() async throws -> [MatchedRunSession] {
        lastLoadWarnings = []
        let fm = FileManager.default
        guard fm.fileExists(atPath: sessionsDirectory.path) else {
            return []
        }

        let contents = try fm.contentsOfDirectory(
            at: sessionsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )

        let jsonURLs = contents.filter { $0.pathExtension.lowercased() == "json" }

        enum FileLoadResult: Sendable {
            case loaded(MatchedRunSession)
            case demo(URL, String)
            case corrupted(URL, String)
        }

        let maxConcurrency = 6
        var sessions: [MatchedRunSession] = []
        sessions.reserveCapacity(jsonURLs.count)

        try await withThrowingTaskGroup(of: FileLoadResult.self) { group in
            var nextIndex = 0

            func enqueueNext() {
                guard nextIndex < jsonURLs.count else { return }
                let fileURL = jsonURLs[nextIndex]
                nextIndex += 1
                group.addTask {
                    let filename = fileURL.lastPathComponent
                    do {
                        let localDecoder = JSONDecoder()
                        localDecoder.dateDecodingStrategy = Self.storedDates
                        let session = try Self.readSession(at: fileURL, decoder: localDecoder)
                        if session.isDemo || session.treadmillSession?.captureMode == .syntheticDemo {
                            return .demo(fileURL, filename)
                        }
                        return .loaded(session)
                    } catch let error as CocoaError where error.code == .fileReadNoPermission {
                        throw error
                    } catch {
                        return .corrupted(fileURL, filename)
                    }
                }
            }

            for _ in 0..<min(maxConcurrency, jsonURLs.count) {
                enqueueNext()
            }

            while let result = try await group.next() {
                switch result {
                case .loaded(let session):
                    sessions.append(session)
                case .demo(let fileURL, let filename):
                    quarantineFile(at: fileURL)
                    lastLoadWarnings.append("Quarantined demo-flagged session file: \(filename)")
                case .corrupted(let fileURL, let filename):
                    quarantineFile(at: fileURL)
                    lastLoadWarnings.append("Quarantined corrupted session file: \(filename)")
                }
                enqueueNext()
            }
        }

        sessions.sort(by: MatchedRunSession.newestFirst)
        return sessions
    }

    public func applyHealthChange(id: UUID, expected: MatchedRunSession?, replacement: MatchedRunSession?) async throws {
        let url = sessionFileURL(for: id)
        let current = FileManager.default.fileExists(atPath: url.path)
            ? try Self.readSession(at: url, decoder: decoder) : nil
        guard current == expected else {
            throw LocalStoreError.writeFailed("Workout changed during sync. Sync again to refresh it.")
        }
        if let replacement {
            try saveSession(replacement)
        } else {
            try deleteSession(id: id)
        }
    }

    public func saveSession(_ session: MatchedRunSession) throws {
        guard !session.isDemo, session.treadmillSession?.captureMode != .syntheticDemo else {
            throw LocalStoreError.demoSessionRejected
        }
        let data = try encodePayload(session, label: "session")
        try ensureDirectoriesAndProtection()
        let targetURL = sessionFileURL(for: session.id)
        try atomicWrite(data: data, to: targetURL)
    }

    public func deleteSession(id: UUID) throws {
        let fm = FileManager.default
        let targetURL = sessionFileURL(for: id)
        if fm.fileExists(atPath: targetURL.path) {
            try fm.removeItem(at: targetURL)
        }
    }

    public func deleteAllRealSessions() async throws {
        let fm = FileManager.default
        for directory in [sessionsDirectory, quarantineDirectory] {
            guard fm.fileExists(atPath: directory.path) else { continue }
            let contents = try fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: []
            )
            for itemURL in contents {
                try fm.removeItem(at: itemURL)
            }
        }
        lastLoadWarnings = []
    }

    public func loadPreferences() async throws -> AppPreferences {
        let fm = FileManager.default
        guard fm.fileExists(atPath: preferencesURL.path) else {
            return AppPreferences()
        }
        do {
            let data = try Data(contentsOf: preferencesURL)
            return try decoder.decode(AppPreferences.self, from: data)
        } catch {
            quarantineFile(at: preferencesURL)
            lastLoadWarnings.append("Quarantined corrupted preferences file.")
            return AppPreferences()
        }
    }

    public func savePreferences(_ preferences: AppPreferences) async throws {
        let data = try encodePayload(preferences, label: "preferences")
        try ensureDirectoriesAndProtection()
        try atomicWrite(data: data, to: preferencesURL)
    }

    public func loadHealthKitAnchor() async throws -> Data? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: healthKitAnchorURL.path) else {
            return nil
        }
        return try Data(contentsOf: healthKitAnchorURL)
    }

    public func saveHealthKitAnchor(_ data: Data?) async throws {
        let fm = FileManager.default
        guard let data else {
            if fm.fileExists(atPath: healthKitAnchorURL.path) {
                try fm.removeItem(at: healthKitAnchorURL)
            }
            return
        }
        try ensureDirectoriesAndProtection()
        try atomicWrite(data: data, to: healthKitAnchorURL)
    }

    public func loadHiddenHealthKitWorkoutIDs() async throws -> Set<UUID> {
        let fm = FileManager.default
        guard fm.fileExists(atPath: hiddenHealthKitWorkoutsURL.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: hiddenHealthKitWorkoutsURL)
            let ids = try decoder.decode([UUID].self, from: data)
            return Set(ids)
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            throw error
        } catch {
            quarantineFile(at: hiddenHealthKitWorkoutsURL)
            lastLoadWarnings.append("Quarantined corrupted hidden workouts file.")
            return []
        }
    }

    public func saveHiddenHealthKitWorkoutIDs(_ ids: Set<UUID>) async throws {
        let fm = FileManager.default
        if ids.isEmpty {
            if fm.fileExists(atPath: hiddenHealthKitWorkoutsURL.path) {
                try fm.removeItem(at: hiddenHealthKitWorkoutsURL)
            }
            return
        }
        let sorted = ids.sorted { $0.uuidString.lowercased() < $1.uuidString.lowercased() }
        let data = try encodePayload(sorted, label: "hidden_healthkit_workouts")
        try ensureDirectoriesAndProtection()
        try atomicWrite(data: data, to: hiddenHealthKitWorkoutsURL)
    }

    public func loadOutdoorVO2Samples() async throws -> [OutdoorVO2MaxSample] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: outdoorVO2URL.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: outdoorVO2URL)
            return try decoder.decode([OutdoorVO2MaxSample].self, from: data)
        } catch {
            quarantineFile(at: outdoorVO2URL)
            lastLoadWarnings.append("Quarantined corrupted outdoor VO2 cache file.")
            return []
        }
    }

    public func saveOutdoorVO2Samples(_ samples: [OutdoorVO2MaxSample]) async throws {
        let data = try encodePayload(samples, label: "outdoor_vo2")
        try ensureDirectoriesAndProtection()
        try atomicWrite(data: data, to: outdoorVO2URL)
    }

    public func storageSummary() -> LocalStorageSummary {
        let fm = FileManager.default
        guard fm.fileExists(atPath: rootDirectory.path) else {
            return LocalStorageSummary(
                sessionCount: 0,
                fileCount: 0,
                totalBytes: 0,
                excludedFromBackup: false,
                quarantineCount: 0
            )
        }

        let excluded = (try? rootDirectory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) ?? false

        var fileCount = 0
        var totalBytes: Int64 = 0
        if let enumerator = fm.enumerator(
            at: rootDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let itemURL as URL in enumerator {
                let values = try? itemURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                if values?.isRegularFile == true {
                    fileCount += 1
                    totalBytes += Int64(values?.fileSize ?? 0)
                }
            }
        }

        let sessionCount: Int
        if let items = try? fm.contentsOfDirectory(at: sessionsDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            sessionCount = items.filter { $0.pathExtension.lowercased() == "json" }.count
        } else {
            sessionCount = 0
        }

        let quarantineCount: Int
        if let items = try? fm.contentsOfDirectory(at: quarantineDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            quarantineCount = items.count
        } else {
            quarantineCount = 0
        }

        let hiddenCount: Int
        if let data = try? Data(contentsOf: hiddenHealthKitWorkoutsURL),
           let ids = try? decoder.decode([UUID].self, from: data) {
            hiddenCount = Set(ids).count
        } else {
            hiddenCount = 0
        }

        return LocalStorageSummary(
            sessionCount: sessionCount,
            fileCount: fileCount,
            totalBytes: totalBytes,
            excludedFromBackup: excluded,
            quarantineCount: quarantineCount,
            hiddenHealthKitWorkoutCount: hiddenCount
        )
    }

    private func sessionFileURL(for id: UUID) -> URL {
        sessionsDirectory.appendingPathComponent("\(id.uuidString.lowercased()).json", isDirectory: false)
    }

    private func encodePayload<T: Encodable>(_ value: T, label: String) throws -> Data {
        do {
            return try encoder.encode(value)
        } catch {
            throw LocalStoreError.encodingFailed(label)
        }
    }

    private func ensureDirectoriesAndProtection() throws {
        let fm = FileManager.default
        for directory in [rootDirectory, sessionsDirectory] {
            if !fm.fileExists(atPath: directory.path) {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            try applyProtectionAndBackupExclusion(to: directory)
        }
    }

    private func atomicWrite(data: Data, to targetURL: URL) throws {
        let fm = FileManager.default
        let directory = targetURL.deletingLastPathComponent()
        let tempURL = directory.appendingPathComponent(".\(targetURL.lastPathComponent).\(UUID().uuidString.lowercased()).tmp", isDirectory: false)

        do {
            try data.write(to: tempURL, options: [])
            try applyProtectionAndBackupExclusion(to: tempURL)

            if fm.fileExists(atPath: targetURL.path) {
                _ = try fm.replaceItemAt(targetURL, withItemAt: tempURL, backupItemName: nil, options: [])
            } else {
                try fm.moveItem(at: tempURL, to: targetURL)
            }
            try applyProtectionAndBackupExclusion(to: targetURL)
        } catch {
            try? fm.removeItem(at: tempURL)
            throw LocalStoreError.writeFailed(targetURL.lastPathComponent)
        }
    }

    private func applyProtectionAndBackupExclusion(to url: URL) throws {
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try mutableURL.setResourceValues(values)

        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUnlessOpen],
            ofItemAtPath: url.path
        )
        #endif
    }

    private func quarantineFile(at fileURL: URL) {
        let fm = FileManager.default
        do {
            if !fm.fileExists(atPath: quarantineDirectory.path) {
                try fm.createDirectory(at: quarantineDirectory, withIntermediateDirectories: true)
                try applyProtectionAndBackupExclusion(to: quarantineDirectory)
            }
            let stamp = Int(Date().timeIntervalSince1970)
            let destination = quarantineDirectory.appendingPathComponent("\(stamp)-\(UUID().uuidString.prefix(8))-\(fileURL.lastPathComponent)", isDirectory: false)
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: fileURL, to: destination)
            try? applyProtectionAndBackupExclusion(to: destination)
        } catch {
            lastLoadWarnings.append("Failed to move unreadable file to quarantine: \(fileURL.lastPathComponent)")
        }
    }
}
