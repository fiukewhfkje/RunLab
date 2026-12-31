#if canImport(HealthKit)
import Foundation
import HealthKit
import OSLog
import RunLabCore

private let healthKitLogger = Logger(subsystem: "com.ashtonchang.RunLab", category: "HealthKit")

/// Apple HealthKit client for RunLab.
/// Reads workouts and associated measurements and optionally saves indoor VO₂ max estimates to Cardio Fitness.
public actor HealthKitService: HealthKitServiceProtocol {
    private let healthStore: HKHealthStore
    private static let syncedVO2DefaultsKey = "runlab.syncedIndoorVO2MapV1"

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

    static let writeTopics = [Topic("Cardio Fitness", HKQuantityType(.vo2Max))]

    private static var shareObjectTypes: Set<HKSampleType> {
        Set(writeTopics.compactMap { $0.type as? HKSampleType })
    }

    private static var readObjectTypes: Set<HKObjectType> {
        Set(readGroups.flatMap { $0.topics.map(\.type) })
    }

    public enum AuthorizationPromptStatus: Sendable, Equatable {
        case unavailable, shouldRequest, alreadyRequested, unknown
    }

    public func authorizationPromptStatus() async -> AuthorizationPromptStatus {
        guard isHealthDataAvailable else { return .unavailable }
        do {
            switch try await healthStore.statusForAuthorizationRequest(toShare: Self.shareObjectTypes, read: Self.readObjectTypes) {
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

        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                healthStore.requestAuthorization(toShare: Self.shareObjectTypes, read: Self.readObjectTypes) { _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
            return .requested
        } catch {
            let nsError = error as NSError
            healthKitLogger.error("Authorization request failed: domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public)")
            return .failed
        }
    }

    public func fetchWorkoutDelta(anchorData: Data?) async throws -> HealthSyncDelta {
        try await fetchWorkoutDelta(anchorData: anchorData, forceFullRefresh: false)
    }

    public func fetchWorkoutDelta(anchorData: Data?, forceFullRefresh: Bool) async throws -> HealthSyncDelta {
        guard isHealthDataAvailable else { return HealthSyncDelta() }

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
            from: workouts.filter { !deletedIDs.contains($0.uuid) }, syncedAt: syncedAt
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

        let predicate = HKQuery.predicateForObjects(with: Set(workoutIDs))
        let workouts = try await executeWorkoutSampleQuery(predicate: predicate)
        return try await buildRecords(from: workouts, syncedAt: Date())
    }

    private func buildRecords(from workouts: [HKWorkout], syncedAt: Date) async throws -> [HealthKitWorkoutRecord] {
        var records: [HealthKitWorkoutRecord] = []
        records.reserveCapacity(workouts.count)
        for workout in workouts {
            try Task.checkCancellation()
            records.append(await buildWorkoutRecord(from: workout, syncedAt: syncedAt))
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

    private var lastVO2Save: Task<IndoorVO2ExportResult, Never>?

    public func saveIndoorVO2MaxSamples(_ samples: [IndoorVO2HealthSample]) async -> IndoorVO2ExportResult {
        guard isHealthDataAvailable else {
            healthKitLogger.notice("VO2 export skipped: Health data unavailable")
            return .healthDataUnavailable
        }
        guard !samples.isEmpty else {
            healthKitLogger.debug("VO2 export skipped: no eligible samples")
            return .noEligibleSamples
        }
        let previous = lastVO2Save
        let save = Task {
            _ = await previous?.value
            return await self.persistIndoorVO2MaxSamples(samples)
        }
        lastVO2Save = save
        return await save.value
    }

    private func persistIndoorVO2MaxSamples(_ samples: [IndoorVO2HealthSample]) async -> IndoorVO2ExportResult {
        let vo2Type = HKQuantityType(.vo2Max)
        switch healthStore.authorizationStatus(for: vo2Type) {
        case .sharingAuthorized:
            break
        case .notDetermined:
            healthKitLogger.notice("VO2 export skipped: authorization not determined")
            return .writePermissionNotDetermined
        case .sharingDenied:
            healthKitLogger.notice("VO2 export skipped: authorization denied")
            return .writePermissionDenied
        @unknown default:
            healthKitLogger.error("VO2 export skipped: unknown authorization status")
            return .failed(message: "Apple Health write permission status is unavailable.", at: Date())
        }

        let vo2Unit = HKUnit.literUnit(with: .milli)
            .unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute()))
        var syncedMap = UserDefaults.standard.dictionary(forKey: Self.syncedVO2DefaultsKey) as? [String: Double] ?? [:]
        let legacyDefaultsKey = "runlab.indoorVO2LegacyKeys"
        let previousKeys = UserDefaults.standard.dictionary(forKey: legacyDefaultsKey) as? [String: String] ?? [:]
        var legacyKeys = previousKeys
        let versionKey = "runlab.indoorVO2SyncVersion"
        let previousVersion = UserDefaults.standard.integer(forKey: versionKey)
        guard previousVersion < Int.max else {
            healthKitLogger.error("VO2 export failed: sync version limit reached")
            return .versionLimitReached
        }
        let version = max(previousVersion + 1, Int(Date().timeIntervalSince1970 * 1000))
        var toSave: [HKQuantitySample] = []
        var pendingUpdates: [(key: String, value: Double)] = []
        var skippedCount = 0

        var seen = Set<UUID>()
        for item in samples.reversed() {
            guard item.startDate.timeIntervalSinceReferenceDate.isFinite,
                  item.endDate.timeIntervalSinceReferenceDate.isFinite,
                  item.vo2MaxMLKgMin.isFinite, (20...90).contains(item.vo2MaxMLKgMin),
                  seen.insert(item.sessionID).inserted else { continue }
            let rounded = (item.vo2MaxMLKgMin * 10).rounded() / 10
            let key = item.syncKey(savedValues: syncedMap, legacyKeys: &legacyKeys)
            if let existing = syncedMap[key], abs(existing - rounded) < 0.05 {
                skippedCount += 1
                continue
            }
            let quantity = HKQuantity(unit: vo2Unit, doubleValue: rounded)
            let metadata: [String: Any] = [
                HKMetadataKeySyncIdentifier: "com.ashtonchang.RunLab.vo2max.\(key)",
                HKMetadataKeySyncVersion: NSNumber(value: version)
            ]
            let sample = HKQuantitySample(
                type: vo2Type,
                quantity: quantity,
                start: item.startDate,
                end: max(item.startDate, item.endDate),
                metadata: metadata
            )
            toSave.append(sample)
            pendingUpdates.append((key, rounded))
        }

        guard !toSave.isEmpty else {
            if legacyKeys != previousKeys { UserDefaults.standard.set(legacyKeys, forKey: legacyDefaultsKey) }
            if skippedCount > 0 {
                healthKitLogger.debug("VO2 export up to date: skipped=\(skippedCount, privacy: .public)")
                return .upToDate(skippedCount: skippedCount, checkedAt: Date())
            }
            healthKitLogger.debug("VO2 export skipped: no valid samples after filtering")
            return .noEligibleSamples
        }
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                healthStore.save(toSave) { success, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if success {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: NSError(
                            domain: "RunLab.HealthKit",
                            code: -1,
                            userInfo: [NSLocalizedDescriptionKey: "Apple Health declined to save Cardio Fitness samples."]
                        ))
                    }
                }
            }
            UserDefaults.standard.set(version, forKey: versionKey)
            if legacyKeys != previousKeys { UserDefaults.standard.set(legacyKeys, forKey: legacyDefaultsKey) }
            for entry in pendingUpdates {
                syncedMap[entry.key] = entry.value
            }
            UserDefaults.standard.set(syncedMap, forKey: Self.syncedVO2DefaultsKey)
            let savedAt = Date()
            healthKitLogger.info("VO2 export saved: count=\(toSave.count, privacy: .public) skipped=\(skippedCount, privacy: .public)")
            return .saved(count: toSave.count, skippedCount: skippedCount, savedAt: savedAt)
        } catch {
            let nsError = error as NSError
            healthKitLogger.error("VO2 export failed: domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public) count=\(toSave.count, privacy: .public)")
            if let hkError = error as? HKError {
                switch hkError.code {
                case .errorAuthorizationNotDetermined:
                    return .writePermissionNotDetermined
                case .errorAuthorizationDenied:
                    return .writePermissionDenied
                default:
                    break
                }
            }
            return .failed(message: Self.safeVO2ExportErrorMessage(for: error), at: Date())
        }
    }

    private static func safeVO2ExportErrorMessage(for error: Error) -> String {
        if let hkError = error as? HKError {
            switch hkError.code {
            case .errorAuthorizationNotDetermined:
                return "Cardio Fitness write access hasn’t been granted yet."
            case .errorAuthorizationDenied:
                return "Cardio Fitness write access is turned off in Apple Health."
            case .errorDatabaseInaccessible:
                return "Apple Health is locked right now. Unlock your iPhone and try again."
            case .errorHealthDataUnavailable:
                return "Apple Health is unavailable on this device."
            case .errorHealthDataRestricted:
                return "Apple Health access is restricted on this device."
            case .errorInvalidArgument:
                return "Apple Health rejected the Cardio Fitness sample format."
            case .errorNoData:
                return "Apple Health did not accept any Cardio Fitness samples."
            default:
                return "Apple Health error (\(hkError.errorCode))."
            }
        }
        let nsError = error as NSError
        if nsError.domain == "RunLab.HealthKit", nsError.code == -1 {
            return "Apple Health declined to save Cardio Fitness samples."
        }
        return "Could not save to Apple Health (\(nsError.domain) \(nsError.code))."
    }

    // MARK: - Workout Hydration

    private func buildWorkoutRecord(
        from workout: HKWorkout,
        syncedAt: Date
    ) async -> HealthKitWorkoutRecord {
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

        let rawHR = try? await fetchHeartRateSamples(predicate: associatedPredicate, unit: hrUnit)
        let dedupedHR = SourceDeduplicator.deduplicateHeartRateSamples(rawHR ?? [])

        func intervals(_ type: HKQuantityTypeIdentifier, unit: HKUnit) async -> [QuantityIntervalSample] {
            var samples = (try? await fetchIntervalSamples(
                typeIdentifier: type, predicate: associatedPredicate, unit: unit
            )) ?? []
            if type == .stepCount && samples.isEmpty {
                let window = HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate)
                samples = (try? await fetchIntervalSamples(typeIdentifier: type, predicate: window, unit: unit)) ?? []
            }
            return SourceDeduplicator.selectSingleSourceSamples(
                samples, preferredSource: source, workoutWindow: workoutWindow
            ).selectedSamples
        }

        let distance = activity.isFootActivity ? await intervals(.distanceWalkingRunning, unit: .meter()) : []
        let steps = activity.isFootActivity ? await intervals(.stepCount, unit: .count()) : []
        let stride = activity == .running ? await intervals(.runningStrideLength, unit: .meter()) : []
        let speed = activity == .running ? await intervals(.runningSpeed, unit: speedUnit) : []
        let contact = activity == .running ? await intervals(.runningGroundContactTime, unit: gctUnit) : []
        let watchTotalDistanceMeters = Self.distanceMeters(for: workout, samples: distance)

        let elevationAscendedMeters: Double? = {
            func meters(from metadata: [String: Any]?) -> Double? {
                guard let quantity = metadata?[HKMetadataKeyElevationAscended] as? HKQuantity,
                      quantity.is(compatibleWith: .meter()) else { return nil }
                let raw = quantity.doubleValue(for: .meter())
                return raw.isFinite && raw > 0 ? raw : nil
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
