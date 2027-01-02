#if canImport(HealthKit)
import Foundation
import HealthKit
import OSLog
import RunLabCore

private let healthKitLogger = Logger(subsystem: "com.ashtonchang.RunLab", category: "HealthKit")

/// Apple HealthKit client for RunLab.
/// Reads workouts and associated measurements from Apple Health, and writes or deletes standalone manual running/walking totals.
public actor HealthKitService: HealthKitServiceProtocol {
    private let healthStore: HKHealthStore
    private static let manualPrefix = "com.ashtonchang.RunLab.manual-workout."
    private var readAuthTask: Task<HealthAuthorizationState, Never>?
    private var writeAuthTask: Task<Void, any Error>?
    private var inFlightManualSaves: [String: Task<UUID, any Error>] = [:]

    public init(healthStore: HKHealthStore = HKHealthStore()) {
        self.healthStore = healthStore
    }

    public nonisolated var isHealthDataAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    struct Topic: Sendable {
        let name: String
        let type: HKObjectType

        init(_ name: String, _ type: HKObjectType) {
            self.name = name
            self.type = type
        }
    }

    static let readGroups: [(name: String, topics: [Topic])] = [
        ("Body Measurements", [Topic("Date of Birth", HKCharacteristicType(.dateOfBirth))]),
        ("Heart and Lungs", [
            Topic("Cardio Fitness", HKQuantityType(.vo2Max)),
            Topic("Cardio Recovery", HKQuantityType(.heartRateRecoveryOneMinute)),
            Topic("Heart Rate", HKQuantityType(.heartRate)),
            Topic("Resting Heart Rate", HKQuantityType(.restingHeartRate))
        ]),
        ("Movement", [
            Topic("Active Energy", HKQuantityType(.activeEnergyBurned)),
            Topic("Resting Energy", HKQuantityType(.basalEnergyBurned)),
            Topic("Running Ground Contact Time", HKQuantityType(.runningGroundContactTime)),
            Topic("Running Speed", HKQuantityType(.runningSpeed)),
            Topic("Running Stride Length", HKQuantityType(.runningStrideLength)),
            Topic("Steps", HKQuantityType(.stepCount)),
            Topic("Walking + Running Distance", HKQuantityType(.distanceWalkingRunning)),
            Topic("Workouts", HKWorkoutType.workoutType())
        ])
    ]

    private static var readObjectTypes: Set<HKObjectType> {
        Set(readGroups.flatMap { $0.topics.map(\.type) })
    }

    private static var writeObjectTypes: Set<HKSampleType> {
        [
            HKWorkoutType.workoutType(),
            HKQuantityType(.distanceWalkingRunning)
        ]
    }

    public enum AuthorizationPromptStatus: Sendable, Equatable {
        case unavailable, shouldRequest, alreadyRequested, unknown
    }

    public func authorizationPromptStatus() async -> AuthorizationPromptStatus {
        guard isHealthDataAvailable else { return .unavailable }
        do {
            switch try await healthStore.statusForAuthorizationRequest(toShare: [], read: Self.readObjectTypes) {
            case .shouldRequest: return .shouldRequest
            case .unnecessary: return .alreadyRequested
            default: return .unknown
            }
        } catch {
            let nsError = error as NSError
            healthKitLogger.error("Authorization prompt status failed: domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public)")
            return .unknown
        }
    }

    public func requestReadAuthorization() async throws -> HealthAuthorizationState {
        guard isHealthDataAvailable else {
            return .notAvailableOnDevice
        }

        if let existing = readAuthTask {
            return await existing.value
        }

        let task = Task<HealthAuthorizationState, Never> {
            do {
                let success = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, any Error>) in
                    healthStore.requestAuthorization(
                        toShare: [],
                        read: Self.readObjectTypes
                    ) { success, error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else {
                            continuation.resume(returning: success)
                        }
                    }
                }
                guard success else {
                    healthKitLogger.error("Authorization request returned false without error")
                    return .failed
                }
                return .requested
            } catch {
                let nsError = error as NSError
                healthKitLogger.error("Authorization request failed: domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public)")
                return .failed
            }
        }
        readAuthTask = task
        defer { readAuthTask = nil }
        return await task.value
    }

    public var manualWriteAuthorizationStatus: HealthWriteAuthorizationStatus {
        guard isHealthDataAvailable else { return .unavailable }
        let statuses = Self.writeObjectTypes.map { healthStore.authorizationStatus(for: $0) }
        if statuses.allSatisfy({ $0 == .sharingAuthorized }) {
            return .authorized
        }
        if statuses.contains(.sharingDenied) {
            return .denied
        }
        return .notDetermined
    }

    public var canSaveManualWorkouts: Bool {
        manualWriteAuthorizationStatus == .authorized
    }

    private func requireManualPermissions() throws {
        guard isHealthDataAvailable else { throw ManualHealthWriteError.unavailable }
        guard canSaveManualWorkouts else { throw ManualHealthWriteError.permissionDenied }
    }

    private func ensureManualWritePermissions() async throws {
        guard isHealthDataAvailable else { throw ManualHealthWriteError.unavailable }
        if canSaveManualWorkouts { return }
        if let existing = writeAuthTask {
            try await existing.value
        } else {
            let task = Task<Void, any Error> {
                let status = try await healthStore.statusForAuthorizationRequest(toShare: Self.writeObjectTypes, read: [])
                switch status {
                case .shouldRequest:
                    let success = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, any Error>) in
                        healthStore.requestAuthorization(toShare: Self.writeObjectTypes, read: []) { success, error in
                            if let error {
                                continuation.resume(throwing: error)
                            } else {
                                continuation.resume(returning: success)
                            }
                        }
                    }
                    guard success else {
                        healthKitLogger.error("Write authorization request returned false without error")
                        throw ManualHealthWriteError.saveFailed
                    }
                case .unnecessary:
                    break
                case .unknown:
                    throw ManualHealthWriteError.authorizationStatusUnknown
                @unknown default:
                    throw ManualHealthWriteError.authorizationStatusUnknown
                }
            }
            writeAuthTask = task
            defer { writeAuthTask = nil }
            try await task.value
        }
        guard canSaveManualWorkouts else { throw ManualHealthWriteError.permissionDenied }
    }

    private func findExistingManualWorkoutID(syncID: String) async throws -> UUID? {
        let predicate = HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeySyncIdentifier,
            allowedValues: [syncID]
        )
        let workouts: [HKWorkout]
        do {
            workouts = try await executeWorkoutSampleQuery(predicate: predicate)
        } catch {
            if let hkError = error as? HKError,
               hkError.code == .errorNoData || hkError.code == .errorAuthorizationNotDetermined {
                return nil
            }
            throw error
        }
        return workouts.first {
            Self.isRunLabExport($0) &&
            ($0.metadata?[HKMetadataKeySyncIdentifier] as? String) == syncID
        }?.uuid
    }

    public func saveManualWorkout(_ session: MatchedRunSession) async throws -> UUID {
        guard !session.isDemo, session.isManualOnly, session.activity.supportsTreadmill,
              let record = session.treadmillSession, let entry = record.manualEntry,
              record.startDate.timeIntervalSinceReferenceDate.isFinite,
              record.endDate.timeIntervalSinceReferenceDate.isFinite,
              record.endDate > record.startDate,
              record.endDate.timeIntervalSince(record.startDate).isFinite,
              record.endDate.timeIntervalSince(record.startDate) <= 604800,
              entry.totalDistanceMeters.isFinite,
              entry.totalDistanceMeters > 0 else { throw ManualHealthWriteError.invalidWorkout }
        try await ensureManualWritePermissions()
        let syncID = Self.manualPrefix + session.id.uuidString
        if let existing = inFlightManualSaves[syncID] {
            return try await existing.value
        }
        let task = Task<UUID, any Error> {
            defer { self.inFlightManualSaves[syncID] = nil }
            return try await self.performManualWorkoutSave(record: record, entry: entry, isRun: session.isRun, syncID: syncID)
        }
        inFlightManualSaves[syncID] = task
        return try await task.value
    }

    private func performManualWorkoutSave(
        record: TreadmillSessionRecord,
        entry: ManualConsoleEntry,
        isRun: Bool,
        syncID: String
    ) async throws -> UUID {
        if let existingID = try await findExistingManualWorkoutID(syncID: syncID) {
            return existingID
        }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = isRun ? .running : .walking
        configuration.locationType = entry.isOutdoor ? .outdoor : .indoor
        let builder = HKWorkoutBuilder(healthStore: healthStore, configuration: configuration, device: nil)
        let distance = HKQuantitySample(
            type: HKQuantityType(.distanceWalkingRunning),
            quantity: HKQuantity(unit: .meter(), doubleValue: entry.totalDistanceMeters),
            start: record.startDate, end: record.endDate,
            metadata: [HKMetadataKeyWasUserEntered: true, HKMetadataKeySyncIdentifier: syncID + ".distance", HKMetadataKeySyncVersion: 1]
        )
        do {
            try await builder.beginCollection(at: record.startDate)
            try await builder.addMetadata([
                HKMetadataKeyIndoorWorkout: !entry.isOutdoor, HKMetadataKeyWasUserEntered: true,
                HKMetadataKeySyncIdentifier: syncID, HKMetadataKeySyncVersion: 1
            ])
            try await builder.addSamples([distance])
            try await builder.endCollection(at: record.endDate)
            guard let workout = try await builder.finishWorkout() else {
                throw ManualHealthWriteError.saveFailed
            }
            return workout.uuid
        } catch {
            builder.discardWorkout()
            throw error
        }
    }

    private static func isRunLabExport(_ workout: HKWorkout) -> Bool {
        workout.sourceRevision.source == HKSource.default() &&
        (workout.metadata?[HKMetadataKeySyncIdentifier] as? String)?.hasPrefix(manualPrefix) == true
    }

    public func deleteManualWorkout(id: UUID) async throws {
        try requireManualPermissions()
        let workouts: [HKWorkout]
        do {
            workouts = try await executeWorkoutSampleQuery(predicate: HKQuery.predicateForObjects(with: [id]))
        } catch {
            if let hkError = error as? HKError, hkError.code == .errorNoData {
                return
            }
            throw error
        }
        guard let workout = workouts.first(where: { $0.uuid == id }) else { return }
        guard Self.isRunLabExport(workout),
              let syncID = workout.metadata?[HKMetadataKeySyncIdentifier] as? String
        else { throw ManualHealthWriteError.unownedWorkout }
        let distances: [HKQuantitySample]
        do {
            distances = try await executeQuantitySampleQuery(
                quantityType: HKQuantityType(.distanceWalkingRunning),
                predicate: HKQuery.predicateForObjects(from: workout),
                limit: HKObjectQueryNoLimit, sortDescriptors: nil
            )
        } catch {
            if let hkError = error as? HKError, hkError.code == .errorNoData {
                distances = []
            } else {
                throw error
            }
        }
        let owned = distances.filter {
            $0.sourceRevision.source == HKSource.default() &&
            ($0.metadata?[HKMetadataKeySyncIdentifier] as? String) == syncID + ".distance"
        }
        try await healthStore.delete([workout] as [HKObject] + owned)
    }

    public func fetchWorkoutDelta(anchorData: Data?) async throws -> HealthSyncDelta {
        try await fetchWorkoutDelta(anchorData: anchorData, forceFullRefresh: false)
    }

    private static func mapTemporaryReadError(_ error: Error) -> Error {
        if (error as? HKError)?.code == .errorDatabaseInaccessible ||
            (error as? CocoaError)?.code == .xpcConnectionInterrupted {
            return TemporaryHealthReadError(error)
        }
        return error
    }

    public func fetchWorkoutDelta(anchorData: Data?, forceFullRefresh: Bool) async throws -> HealthSyncDelta {
        guard isHealthDataAvailable else { return HealthSyncDelta() }

        do {
            return try await readWorkoutDelta(anchorData: anchorData, forceFullRefresh: forceFullRefresh)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let ns = error as NSError
            healthKitLogger.error("Workout read failed. Domain=\(ns.domain, privacy: .public) code=\(ns.code, privacy: .public)")
            throw Self.mapTemporaryReadError(error)
        }
    }

    private func readWorkoutDelta(anchorData: Data?, forceFullRefresh: Bool) async throws -> HealthSyncDelta {
        let (anchor, legacyAnchor) = Self.unarchiveAnchors(from: anchorData)
        let batch = try await executeAnchoredWorkoutQuery(predicate: nil, anchor: anchor)
        var deletedIDs = Set(batch.deletedWorkoutIDs)
        if let legacyAnchor {
            let legacy = try await executeAnchoredWorkoutQuery(
                predicate: HKQuery.predicateForWorkouts(with: .running),
                anchor: legacyAnchor
            )
            deletedIDs.formUnion(legacy.deletedWorkoutIDs)
        }
        let workouts = forceFullRefresh && anchor != nil
            ? try await executeWorkoutSampleQuery(predicate: nil)
            : batch.addedWorkouts
        let syncedAt = Date()
        let workoutRecords = try await buildRecords(
            from: workouts.filter { !deletedIDs.contains($0.uuid) && !Self.isRunLabExport($0) },
            syncedAt: syncedAt
        )

        let vo2Samples = try? await fetchOutdoorVO2Max(limit: HKObjectQueryNoLimit)
        let restingSamples = try? await executeQuantitySampleQuery(
            quantityType: HKQuantityType(.restingHeartRate),
            predicate: HKQuery.predicateForSamples(withStart: syncedAt.addingTimeInterval(-30 * 86400),
                                                   end: syncedAt, options: [.strictStartDate, .strictEndDate]),
            limit: 1,
            sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
        )
        let detectedAgeYears = readAgeYearsSafely(referenceDate: syncedAt)
        let archivedAnchor = batch.newAnchor.flatMap(Self.archiveAnchor)

        try Task.checkCancellation()
        return HealthSyncDelta(
            addedOrUpdatedWorkouts: workoutRecords,
            deletedWorkoutIDs: Array(deletedIDs),
            outdoorVO2MaxSamples: vo2Samples ?? [],
            didFetchOutdoorVO2Max: vo2Samples != nil,
            detectedAgeYears: detectedAgeYears,
            detectedRestingHeartRateBPM: restingSamples?.first?.quantity.doubleValue(for: .count().unitDivided(by: .minute())),
            newAnchorData: archivedAnchor,
            syncedAt: syncedAt
        )
    }

    public func refreshSamples(forWorkoutIDs workoutIDs: [UUID]) async throws -> [HealthKitWorkoutRecord] {
        guard isHealthDataAvailable, !workoutIDs.isEmpty else {
            return []
        }

        do {
            let predicate = HKQuery.predicateForObjects(with: Set(workoutIDs))
            let workouts = try await executeWorkoutSampleQuery(predicate: predicate)
            return try await buildRecords(
                from: workouts.filter { !Self.isRunLabExport($0) },
                syncedAt: Date()
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let ns = error as NSError
            healthKitLogger.error("Sample refresh failed. Domain=\(ns.domain, privacy: .public) code=\(ns.code, privacy: .public)")
            throw Self.mapTemporaryReadError(error)
        }
    }

    private func buildRecords(from workouts: [HKWorkout], syncedAt: Date) async throws -> [HealthKitWorkoutRecord] {
        var records: [HealthKitWorkoutRecord] = []
        records.reserveCapacity(workouts.count)
        for workout in workouts {
            try Task.checkCancellation()
            records.append(try await buildWorkoutRecord(from: workout, syncedAt: syncedAt))
        }
        return records
    }

    public func fetchOutdoorVO2Max(limit: Int) async throws -> [OutdoorVO2MaxSample] {
        guard isHealthDataAvailable, limit >= 0 else {
            return []
        }

        let vo2Type = HKQuantityType(.vo2Max)
        let vo2Unit = HKUnit.literUnit(with: .milli)
            .unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute()))
        let sortDescriptor = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)

        let rawSamples = try await executeQuantitySampleQuery(
            quantityType: vo2Type,
            predicate: nil,
            limit: limit,
            sortDescriptors: [sortDescriptor]
        )

        let ownBundleID = Bundle.main.bundleIdentifier
        return rawSamples.compactMap { sample in
            if let ownBundleID, sample.sourceRevision.source.bundleIdentifier == ownBundleID {
                return nil
            }
            let value = sample.quantity.doubleValue(for: vo2Unit)
            guard value.isFinite, value > 0 else { return nil }
            return OutdoorVO2MaxSample(
                id: sample.uuid,
                date: sample.endDate,
                vo2MaxMLKgMin: value,
                sourceName: sample.sourceRevision.source.name
            )
        }
    }

    // MARK: - Workout Hydration

    private func buildWorkoutRecord(
        from workout: HKWorkout,
        syncedAt: Date
    ) async throws -> HealthKitWorkoutRecord {
        let activity = Self.activity(for: workout.workoutActivityType)
        let source = Self.sourceMetadata(
            from: workout.sourceRevision,
            device: workout.device
        )
        let pauseIntervals = Self.extractPauseIntervals(from: workout)
        let workoutWindow = TimeIntervalWindow(start: workout.startDate, end: workout.endDate)
        let associatedPredicate = HKQuery.predicateForObjects(from: workout)

        let hrUnit = HKUnit.count().unitDivided(by: .minute())
        let speedUnit = HKUnit.meter().unitDivided(by: .second())
        let gctUnit = HKUnit.secondUnit(with: .milli)

        func shouldRethrow(_ error: Error) -> Bool {
            error is CancellationError ||
            (error as? HKError)?.code == .errorDatabaseInaccessible ||
            (error as? CocoaError)?.code == .xpcConnectionInterrupted
        }

        let rawHR: [HeartRateSample]?
        do {
            rawHR = try await fetchHeartRateSamples(predicate: associatedPredicate, unit: hrUnit)
        } catch {
            if shouldRethrow(error) { throw error }
            if (error as? HKError)?.code != .errorNoData {
                let ns = error as NSError
                healthKitLogger.error("Heart rate read failed: domain=\(ns.domain, privacy: .public) code=\(ns.code, privacy: .public)")
            }
            rawHR = nil
        }
        let dedupedHR = SourceDeduplicator.deduplicateHeartRateSamples(rawHR ?? [])

        func readIntervals(_ type: HKQuantityTypeIdentifier, predicate: NSPredicate, unit: HKUnit) async throws -> [QuantityIntervalSample] {
            do {
                return try await fetchIntervalSamples(typeIdentifier: type, predicate: predicate, unit: unit)
            } catch {
                if shouldRethrow(error) { throw error }
                if (error as? HKError)?.code != .errorNoData {
                    let ns = error as NSError
                    healthKitLogger.error("Interval read failed for \(type.rawValue, privacy: .public): domain=\(ns.domain, privacy: .public) code=\(ns.code, privacy: .public)")
                }
                return []
            }
        }

        func intervals(_ type: HKQuantityTypeIdentifier, unit: HKUnit) async throws -> [QuantityIntervalSample] {
            var samples = try await readIntervals(type, predicate: associatedPredicate, unit: unit)
            if type == .stepCount && samples.isEmpty {
                let window = HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate)
                samples = try await readIntervals(type, predicate: window, unit: unit)
            }
            return SourceDeduplicator.selectSingleSourceSamples(
                samples, preferredSource: source, workoutWindow: workoutWindow
            ).selectedSamples
        }

        let distance = activity.isFootActivity ? try await intervals(.distanceWalkingRunning, unit: .meter()) : []
        let steps = activity.isFootActivity ? try await intervals(.stepCount, unit: .count()) : []
        let stride = activity == .running ? try await intervals(.runningStrideLength, unit: .meter()) : []
        let speed = activity == .running ? try await intervals(.runningSpeed, unit: speedUnit) : []
        let contact = activity == .running ? try await intervals(.runningGroundContactTime, unit: gctUnit) : []
        let watchTotalDistanceMeters = Self.distanceMeters(for: workout, samples: distance)

        let elevationAscendedMeters: Double? = {
            func meters(from metadata: [String: Any]?) -> Double? {
                guard let quantity = metadata?[HKMetadataKeyElevationAscended] as? HKQuantity,
                      quantity.is(compatibleWith: .meter()) else { return nil }
                let raw = quantity.doubleValue(for: .meter())
                return raw.isFinite && raw >= 0 ? raw : nil
            }
            if let topLevel = meters(from: workout.metadata) {
                return topLevel
            }
            let activityGain = workout.workoutActivities
                .compactMap { meters(from: $0.metadata) }
                .reduce(0, +)
            return activityGain.isFinite && activityGain > 0 ? activityGain : nil
        }()

        let activeKilocalories = Self.positiveFiniteKilocalories(
            from: workout.statistics(for: HKQuantityType(.activeEnergyBurned))
        )
        let basalKilocalories = Self.positiveFiniteKilocalories(
            from: workout.statistics(for: HKQuantityType(.basalEnergyBurned))
        )
        let totalKilocalories: Double? = {
            guard let activeKilocalories, let basalKilocalories else { return nil }
            let total = activeKilocalories + basalKilocalories
            return total.isFinite && total > 0 ? total : nil
        }()

        let recoverySamples = try? await executeQuantitySampleQuery(
            quantityType: HKQuantityType(.heartRateRecoveryOneMinute),
            predicate: associatedPredicate,
            limit: 2,
            sortDescriptors: nil
        )
        let recovery: Double? = {
            guard let recoverySamples, recoverySamples.count == 1,
                  let quantity = recoverySamples.first?.quantity else { return nil }
            let unit = quantity.is(compatibleWith: hrUnit) ? hrUnit : HKUnit.count()
            guard quantity.is(compatibleWith: unit) else { return nil }
            let value = quantity.doubleValue(for: unit)
            return value.isFinite && value > 0 ? value : nil
        }()

        var record = HealthKitWorkoutRecord(
            id: workout.uuid,
            startDate: workout.startDate,
            endDate: workout.endDate,
            activeDurationSeconds: workout.duration,
            indoorClassification: Self.classifyIndoor(workout, activity: activity),
            source: source,
            pauseIntervals: pauseIntervals,
            watchTotalDistanceMeters: watchTotalDistanceMeters,
            elevationAscendedMeters: elevationAscendedMeters,
            activeKilocalories: activeKilocalories,
            totalKilocalories: totalKilocalories,
            cardioRecoveryBPM: recovery,
            watchDistanceSamples: distance,
            heartRateSamples: dedupedHR,
            stepCountSamples: steps,
            watchStrideLengthSamples: stride,
            watchRunningSpeedSamples: speed,
            watchGroundContactTimeSamples: contact,
            lastSyncedAt: syncedAt
        )
        if let duration = workout.metadata?[HKMetadataKeyFitnessMachineDuration] as? HKQuantity,
           duration.is(compatibleWith: .second()) {
            let seconds = duration.doubleValue(for: .second())
            if seconds.isFinite && seconds > 0 { record.fitnessMachineDurationSeconds = seconds }
        }
        record.didReadHeartRateSeries = rawHR != nil
        if activity != .running, let stats = workout.statistics(for: HKQuantityType(.heartRate)) {
            func bpm(_ quantity: HKQuantity?) -> Double? {
                guard let value = quantity?.doubleValue(for: hrUnit), value.isFinite, value > 0 else { return nil }
                return value
            }
            record.workoutAverageHeartRateBPM = bpm(stats.averageQuantity())
            record.workoutPeakHeartRateBPM = bpm(stats.maximumQuantity())
        }
        record.activity = activity
        return record
    }

    private func fetchHeartRateSamples(
        predicate: NSPredicate,
        unit: HKUnit
    ) async throws -> [HeartRateSample] {
        let samples = try await executeQuantitySampleQuery(
            quantityType: HKQuantityType(.heartRate),
            predicate: predicate,
            limit: HKObjectQueryNoLimit,
            sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]
        )
        var readings = samples.filter { $0.count == 1 }.map { sample in
            HeartRateSample(
                timestamp: sample.startDate,
                bpm: sample.quantity.doubleValue(for: unit),
                source: Self.sourceMetadata(from: sample.sourceRevision, device: sample.device)
            )
        }
        let seriesIDs = Set(samples.filter { $0.count > 1 }.map(\.uuid))
        guard !seriesIDs.isEmpty else { return readings }
        let query = HKQuantitySeriesSampleQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForObjects(with: seriesIDs)),
            options: [.includeSample]
        )
        for try await entry in query.results(for: healthStore) {
            guard let sample = entry.sample else { continue }
            readings.append(HeartRateSample(
                timestamp: entry.dateInterval.start,
                bpm: entry.quantity.doubleValue(for: unit),
                source: Self.sourceMetadata(from: sample.sourceRevision, device: sample.device)
            ))
        }
        readings.sort { $0.timestamp < $1.timestamp }
        return readings
    }

    private func fetchIntervalSamples(
        typeIdentifier: HKQuantityTypeIdentifier,
        predicate: NSPredicate,
        unit: HKUnit
    ) async throws -> [QuantityIntervalSample] {
        let quantityType = HKQuantityType(typeIdentifier)
        let samples = try await executeQuantitySampleQuery(
            quantityType: quantityType,
            predicate: predicate,
            limit: HKObjectQueryNoLimit,
            sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]
        )
        var readings = samples.filter { $0.count == 1 }.map { sample in
            QuantityIntervalSample(
                start: sample.startDate,
                end: sample.endDate,
                value: sample.quantity.doubleValue(for: unit),
                source: Self.sourceMetadata(from: sample.sourceRevision, device: sample.device)
            )
        }
        let seriesIDs = Set(samples.filter { $0.count > 1 }.map(\.uuid))
        if !seriesIDs.isEmpty {
            let query = HKQuantitySeriesSampleQueryDescriptor(
                predicate: .quantitySample(type: quantityType, predicate: HKQuery.predicateForObjects(with: seriesIDs)),
                options: [.includeSample]
            )
            for try await entry in query.results(for: healthStore) {
                guard let sample = entry.sample else { continue }
                readings.append(QuantityIntervalSample(
                    start: entry.dateInterval.start,
                    end: entry.dateInterval.end,
                    value: entry.quantity.doubleValue(for: unit),
                    source: Self.sourceMetadata(from: sample.sourceRevision, device: sample.device)
                ))
            }
        }
        readings.sort { lhs, rhs in
            if lhs.start != rhs.start {
                return lhs.start < rhs.start
            }
            return lhs.end < rhs.end
        }
        return readings
    }

    // MARK: - Query Continuations

    private struct AnchoredWorkoutBatch: Sendable {
        let addedWorkouts: [HKWorkout]
        let deletedWorkoutIDs: [UUID]
        let newAnchor: HKQueryAnchor?
    }

    private func executeAnchoredWorkoutQuery(
        predicate: NSPredicate?,
        anchor: HKQueryAnchor?
    ) async throws -> AnchoredWorkoutBatch {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKAnchoredObjectQuery(
                type: HKWorkoutType.workoutType(),
                predicate: predicate,
                anchor: anchor,
                limit: HKObjectQueryNoLimit
            ) { _, addedSamples, deletedObjects, newAnchor, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let addedWorkouts = (addedSamples ?? []).compactMap { $0 as? HKWorkout }
                let deletedIDs = (deletedObjects ?? []).map(\.uuid)
                continuation.resume(
                    returning: AnchoredWorkoutBatch(
                        addedWorkouts: addedWorkouts,
                        deletedWorkoutIDs: deletedIDs,
                        newAnchor: newAnchor
                    )
                )
            }
            healthStore.execute(query)
        }
    }

    private func executeWorkoutSampleQuery(predicate: NSPredicate?) async throws -> [HKWorkout] {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKWorkoutType.workoutType(),
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(returning: (samples ?? []).compactMap { $0 as? HKWorkout })
            }
            healthStore.execute(query)
        }
    }

    private func executeQuantitySampleQuery(
        quantityType: HKQuantityType,
        predicate: NSPredicate?,
        limit: Int,
        sortDescriptors: [NSSortDescriptor]?
    ) async throws -> [HKQuantitySample] {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: quantityType,
                predicate: predicate,
                limit: limit,
                sortDescriptors: sortDescriptors
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(returning: (samples ?? []).compactMap { $0 as? HKQuantitySample })
            }
            healthStore.execute(query)
        }
    }

    // MARK: - Metadata & Anchor Helpers

    private func readAgeYearsSafely(referenceDate: Date) -> Int? {
        do {
            let components = try healthStore.dateOfBirthComponents()
            guard components.year != nil,
                  let birthDate = Calendar.current.date(from: components) else {
                return nil
            }
            let age = Calendar.current.dateComponents([.year], from: birthDate, to: referenceDate).year
            guard let age, age >= 0, age <= 120 else { return nil }
            return age
        } catch {
            return nil
        }
    }

    private static func positiveFiniteKilocalories(from statistics: HKStatistics?) -> Double? {
        guard let value = statistics?.sumQuantity()?.doubleValue(for: .kilocalorie()),
              value.isFinite,
              value > 0 else {
            return nil
        }
        return value
    }

    private static func activity(for type: HKWorkoutActivityType) -> WorkoutActivity {
        switch type {
        case .americanFootball: .other("American Football")
        case .archery: .other("Archery")
        case .australianFootball: .other("Australian Football")
        case .badminton: .other("Badminton")
        case .baseball: .other("Baseball")
        case .basketball: .other("Basketball")
        case .bowling: .other("Bowling")
        case .boxing: .other("Boxing")
        case .climbing: .other("Climbing")
        case .cricket: .other("Cricket")
        case .crossTraining: .other("Cross Training")
        case .curling: .other("Curling")
        case .cycling: .cycling
        case .dance: .other("Dance")
        case .danceInspiredTraining: .other("Dance Inspired Training")
        case .elliptical: .other("Elliptical")
        case .equestrianSports: .other("Equestrian Sports")
        case .fencing: .other("Fencing")
        case .fishing: .other("Fishing")
        case .functionalStrengthTraining: .other("Functional Strength Training")
        case .golf: .other("Golf")
        case .gymnastics: .other("Gymnastics")
        case .handball: .other("Handball")
        case .hiking: .hiking
        case .hockey: .other("Hockey")
        case .hunting: .other("Hunting")
        case .lacrosse: .other("Lacrosse")
        case .martialArts: .other("Martial Arts")
        case .mindAndBody: .other("Mind and Body")
        case .mixedMetabolicCardioTraining: .other("Mixed Metabolic Cardio Training")
        case .paddleSports: .other("Paddle Sports")
        case .play: .other("Play")
        case .preparationAndRecovery: .other("Preparation and Recovery")
        case .racquetball: .other("Racquetball")
        case .rowing: .other("Rowing")
        case .rugby: .other("Rugby")
        case .running: .running
        case .sailing: .other("Sailing")
        case .skatingSports: .other("Skating Sports")
        case .snowSports: .other("Snow Sports")
        case .soccer: .other("Soccer")
        case .softball: .other("Softball")
        case .squash: .other("Squash")
        case .stairClimbing: .other("Stair Climbing")
        case .surfingSports: .other("Surfing Sports")
        case .swimming: .swimming
        case .tableTennis: .other("Table Tennis")
        case .tennis: .other("Tennis")
        case .trackAndField: .other("Track and Field")
        case .traditionalStrengthTraining: .other("Traditional Strength Training")
        case .volleyball: .other("Volleyball")
        case .walking: .walking
        case .waterFitness: .other("Water Fitness")
        case .waterPolo: .other("Water Polo")
        case .waterSports: .other("Water Sports")
        case .wrestling: .other("Wrestling")
        case .yoga: .other("Yoga")
        case .barre: .other("Barre")
        case .coreTraining: .other("Core Training")
        case .crossCountrySkiing: .other("Cross Country Skiing")
        case .downhillSkiing: .other("Downhill Skiing")
        case .flexibility: .other("Flexibility")
        case .highIntensityIntervalTraining: .other("High Intensity Interval Training")
        case .jumpRope: .other("Jump Rope")
        case .kickboxing: .other("Kickboxing")
        case .pilates: .other("Pilates")
        case .snowboarding: .other("Snowboarding")
        case .stairs: .other("Stairs")
        case .stepTraining: .other("Step Training")
        case .wheelchairWalkPace: .other("Wheelchair Walk Pace")
        case .wheelchairRunPace: .other("Wheelchair Run Pace")
        case .taiChi: .other("Tai Chi")
        case .mixedCardio: .other("Mixed Cardio")
        case .handCycling: .other("Hand Cycling")
        case .discSports: .other("Disc Sports")
        case .fitnessGaming: .other("Fitness Gaming")
        case .cardioDance: .other("Cardio Dance")
        case .socialDance: .other("Social Dance")
        case .pickleball: .other("Pickleball")
        case .cooldown: .other("Cooldown")
        case .swimBikeRun: .other("Swim Bike Run")
        case .transition: .other("Transition")
        case .underwaterDiving: .other("Underwater Diving")
        case .other: .other("Other Workout")
        @unknown default: .other("Workout")
        }
    }

    private static func distanceMeters(for workout: HKWorkout, samples: [QuantityIntervalSample]) -> Double? {
        let type: HKQuantityTypeIdentifier?
        switch workout.workoutActivityType {
        case .running, .walking, .hiking: type = .distanceWalkingRunning
        case .cycling, .handCycling: type = .distanceCycling
        case .swimming: type = .distanceSwimming
        case .wheelchairWalkPace, .wheelchairRunPace: type = .distanceWheelchair
        case .downhillSkiing, .snowboarding, .snowSports: type = .distanceDownhillSnowSports
        case .rowing, .paddleSports, .skatingSports, .crossCountrySkiing:
            if #available(iOS 18, macOS 15, *) {
                switch workout.workoutActivityType {
                case .rowing: type = .distanceRowing
                case .paddleSports: type = .distancePaddleSports
                case .skatingSports: type = .distanceSkatingSports
                default: type = .distanceCrossCountrySkiing
                }
            } else {
                type = nil
            }
        default: return nil
        }
        if let type, let meters = workout.statistics(for: HKQuantityType(type))?.sumQuantity()?.doubleValue(for: .meter()),
           meters.isFinite, meters > 0 {
            return meters
        }
        if let meters = workout.totalDistance?.doubleValue(for: .meter()), meters.isFinite, meters > 0 {
            return meters
        }
        let total = samples.reduce(0.0) { $0 + $1.value }
        return total.isFinite && total > 0 ? total : nil
    }

    private static func classifyIndoor(_ workout: HKWorkout, activity: WorkoutActivity) -> IndoorClassification {
        guard let isIndoor = workout.metadata?[HKMetadataKeyIndoorWorkout] as? Bool else {
            return activity.supportsTreadmill ? .ambiguousNeedsReview : .unknown
        }
        return isIndoor ? .confirmedIndoor : .confirmedOutdoor
    }

    private static func extractPauseIntervals(from workout: HKWorkout) -> [TimeIntervalWindow] {
        guard let events = workout.workoutEvents, !events.isEmpty else {
            return []
        }

        let sortedEvents = events.sorted { $0.dateInterval.start < $1.dateInterval.start }
        var pauses: [TimeIntervalWindow] = []
        var activePauseStart: Date?

        for event in sortedEvents {
            switch event.type {
            case .pause, .motionPaused:
                if activePauseStart == nil {
                    activePauseStart = event.dateInterval.start
                }
            case .resume, .motionResumed:
                if let pauseStart = activePauseStart {
                    let pauseEnd = max(pauseStart, event.dateInterval.start)
                    if pauseEnd > pauseStart {
                        pauses.append(TimeIntervalWindow(start: pauseStart, end: pauseEnd))
                    }
                    activePauseStart = nil
                }
            default:
                continue
            }
        }

        if let trailingPauseStart = activePauseStart, workout.endDate > trailingPauseStart {
            pauses.append(TimeIntervalWindow(start: trailingPauseStart, end: workout.endDate))
        }

        return pauses
    }

    private static func sourceMetadata(
        from sourceRevision: HKSourceRevision,
        device: HKDevice?
    ) -> SampleSourceMetadata {
        let model = device?.model
        let productType = sourceRevision.productType ?? ""
        let isWatch =
            (model?.localizedCaseInsensitiveContains("watch") == true) ||
            productType.localizedCaseInsensitiveContains("watch") ||
            (device?.name?.localizedCaseInsensitiveContains("watch") == true)

        return SampleSourceMetadata(
            sourceName: sourceRevision.source.name,
            bundleIdentifier: sourceRevision.source.bundleIdentifier,
            deviceModel: model,
            isWatch: isWatch
        )
    }

    private static let anchorVersion = Data("RunLab.workouts.v4:".utf8)

    private static func archiveAnchor(_ anchor: HKQueryAnchor) -> Data? {
        try? anchorVersion + NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true)
    }

    private static func unarchiveAnchors(from data: Data?) -> (current: HKQueryAnchor?, legacy: HKQueryAnchor?) {
        guard let data else { return (nil, nil) }
        let legacyVersion = Data("RunLab.workouts.v3:".utf8)
        let current = data.starts(with: anchorVersion)
        let prefixLength = current ? anchorVersion.count : (data.starts(with: legacyVersion) ? legacyVersion.count : 0)
        let archive = Data(data.dropFirst(prefixLength))
        let anchor = try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: archive)
        return current ? (anchor, nil) : (nil, anchor)
    }
}
#endif
