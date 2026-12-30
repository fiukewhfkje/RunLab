#if canImport(HealthKit)
import Foundation
import HealthKit
import RunLabCore

/// Apple HealthKit client for RunLab.
/// Reads indoor running workouts/telemetry and optionally saves indoor VO₂ max estimates to Cardio Fitness.
public actor HealthKitService: HealthKitServiceProtocol {
    private let healthStore: HKHealthStore
    private var observerQuery: HKObserverQuery?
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
            return .failed
        }
    }

    public func fetchWorkoutDelta(anchorData: Data?) async throws -> HealthSyncDelta {
        guard isHealthDataAvailable else {
            return HealthSyncDelta()
        }

        let needsBackfill = anchorData.map { !$0.starts(with: Self.anchorVersion) } ?? false
        let initialAnchor = Self.unarchiveAnchor(from: anchorData)
        let runningPredicate = HKQuery.predicateForWorkouts(with: .running)
        let anchorBatch = try await executeAnchoredWorkoutQuery(
            predicate: runningPredicate,
            anchor: initialAnchor
        )

        let workouts = needsBackfill
            ? try await executeWorkoutSampleQuery(predicate: runningPredicate)
            : anchorBatch.addedWorkouts
        let syncedAt = Date()
        var workoutRecords: [HealthKitWorkoutRecord] = []
        workoutRecords.reserveCapacity(workouts.count)

        for workout in workouts {
            let classification = Self.classifyIndoor(workout)
            if classification == .confirmedOutdoor {
                continue
            }
            let record = await buildWorkoutRecord(
                from: workout,
                classification: classification,
                syncedAt: syncedAt
            )
            workoutRecords.append(record)
        }

        let vo2Samples = try? await fetchOutdoorVO2Max(limit: HKObjectQueryNoLimit)
        let restingSamples = try? await executeQuantitySampleQuery(
            quantityType: HKQuantityType(.restingHeartRate),
            predicate: HKQuery.predicateForSamples(withStart: syncedAt.addingTimeInterval(-30 * 86400),
                                                   end: syncedAt, options: [.strictStartDate, .strictEndDate]),
            limit: 1,
            sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
        )
        let detectedAgeYears = readAgeYearsSafely(referenceDate: syncedAt)
        let archivedAnchor = anchorBatch.newAnchor.flatMap(Self.archiveAnchor)

        try Task.checkCancellation()
        return HealthSyncDelta(
            addedOrUpdatedWorkouts: workoutRecords,
            deletedWorkoutIDs: anchorBatch.deletedWorkoutIDs,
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
        let syncedAt = Date()

        var records: [HealthKitWorkoutRecord] = []
        records.reserveCapacity(workouts.count)

        for workout in workouts where workout.workoutActivityType == .running {
            let classification = Self.classifyIndoor(workout)
            if classification == .confirmedOutdoor {
                continue
            }
            let record = await buildWorkoutRecord(
                from: workout,
                classification: classification,
                syncedAt: syncedAt
            )
            records.append(record)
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

    private var lastVO2Save: Task<Void, Never>?

    public func saveIndoorVO2MaxSamples(_ samples: [IndoorVO2HealthSample]) async {
        guard isHealthDataAvailable, !samples.isEmpty else { return }
        let previous = lastVO2Save
        let save = Task {
            await previous?.value
            await persistIndoorVO2MaxSamples(samples)
        }
        lastVO2Save = save
        await save.value
    }

    private func persistIndoorVO2MaxSamples(_ samples: [IndoorVO2HealthSample]) async {
        let vo2Type = HKQuantityType(.vo2Max)
        guard healthStore.authorizationStatus(for: vo2Type) == .sharingAuthorized else { return }

        let vo2Unit = HKUnit.literUnit(with: .milli)
            .unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute()))
        var syncedMap = UserDefaults.standard.dictionary(forKey: Self.syncedVO2DefaultsKey) as? [String: Double] ?? [:]
        let legacyDefaultsKey = "runlab.indoorVO2LegacyKeys"
        let previousKeys = UserDefaults.standard.dictionary(forKey: legacyDefaultsKey) as? [String: String] ?? [:]
        var legacyKeys = previousKeys
        let versionKey = "runlab.indoorVO2SyncVersion"
        let previousVersion = UserDefaults.standard.integer(forKey: versionKey)
        guard previousVersion < Int.max else { return }
        let version = max(previousVersion + 1, Int(Date().timeIntervalSince1970 * 1000))
        var toSave: [HKQuantitySample] = []
        var pendingUpdates: [(key: String, value: Double)] = []

        var seen = Set<UUID>()
        for item in samples.reversed() {
            guard item.startDate.timeIntervalSinceReferenceDate.isFinite,
                  item.endDate.timeIntervalSinceReferenceDate.isFinite,
                  item.vo2MaxMLKgMin.isFinite, (20...90).contains(item.vo2MaxMLKgMin),
                  seen.insert(item.sessionID).inserted else { continue }
            let rounded = (item.vo2MaxMLKgMin * 10).rounded() / 10
            let key = item.syncKey(savedValues: syncedMap, legacyKeys: &legacyKeys)
            if let existing = syncedMap[key], abs(existing - rounded) < 0.05 {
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

        if legacyKeys != previousKeys {
            UserDefaults.standard.set(legacyKeys, forKey: legacyDefaultsKey)
        }
        guard !toSave.isEmpty else { return }
        UserDefaults.standard.set(version, forKey: versionKey)
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                healthStore.save(toSave) { success, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if success {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: NSError(domain: "RunLab.HealthKit", code: -1))
                    }
                }
            }
            for entry in pendingUpdates {
                syncedMap[entry.key] = entry.value
            }
            UserDefaults.standard.set(syncedMap, forKey: Self.syncedVO2DefaultsKey)
        } catch {
            return
        }
    }

    public func startObservingWorkouts(onChange: @escaping @Sendable () -> Void) async {
        guard isHealthDataAvailable else { return }
        stopActiveObserverQuery()

        let workoutType = HKWorkoutType.workoutType()
        let predicate = HKQuery.predicateForWorkouts(with: .running)
        let query = HKObserverQuery(
            sampleType: workoutType,
            predicate: predicate
        ) { _, completionHandler, error in
            if error == nil {
                onChange()
            }
            completionHandler()
        }

        observerQuery = query
        healthStore.execute(query)
    }

    public func stopObservingWorkouts() async {
        stopActiveObserverQuery()
    }

    private func stopActiveObserverQuery() {
        guard let existingQuery = observerQuery else { return }
        observerQuery = nil
        healthStore.stop(existingQuery)
    }

    // MARK: - Workout Hydration

    private func buildWorkoutRecord(
        from workout: HKWorkout,
        classification: IndoorClassification,
        syncedAt: Date
    ) async -> HealthKitWorkoutRecord {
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

        let rawHR = (try? await fetchHeartRateSamples(predicate: associatedPredicate, unit: hrUnit)) ?? []
        let dedupedHR = SourceDeduplicator.deduplicateHeartRateSamples(rawHR)

        let rawDistance = (try? await fetchIntervalSamples(
            typeIdentifier: .distanceWalkingRunning,
            predicate: associatedPredicate,
            unit: .meter()
        )) ?? []
        let distanceSelection = SourceDeduplicator.selectSingleSourceSamples(
            rawDistance,
            preferredSource: source,
            workoutWindow: workoutWindow
        )

        var rawSteps = (try? await fetchIntervalSamples(
            typeIdentifier: .stepCount,
            predicate: associatedPredicate,
            unit: .count()
        )) ?? []
        if rawSteps.isEmpty {
            let fallbackPredicate = HKQuery.predicateForSamples(
                withStart: workout.startDate,
                end: workout.endDate,
                options: []
            )
            rawSteps = (try? await fetchIntervalSamples(
                typeIdentifier: .stepCount,
                predicate: fallbackPredicate,
                unit: .count()
            )) ?? []
        }
        let stepSelection = SourceDeduplicator.selectSingleSourceSamples(
            rawSteps,
            preferredSource: source,
            workoutWindow: workoutWindow
        )

        let rawStride = (try? await fetchIntervalSamples(
            typeIdentifier: .runningStrideLength,
            predicate: associatedPredicate,
            unit: .meter()
        )) ?? []
        let strideSelection = SourceDeduplicator.selectSingleSourceSamples(
            rawStride,
            preferredSource: source,
            workoutWindow: workoutWindow
        )

        let rawSpeed = (try? await fetchIntervalSamples(
            typeIdentifier: .runningSpeed,
            predicate: associatedPredicate,
            unit: speedUnit
        )) ?? []
        let speedSelection = SourceDeduplicator.selectSingleSourceSamples(
            rawSpeed,
            preferredSource: source,
            workoutWindow: workoutWindow
        )

        let rawGCT = (try? await fetchIntervalSamples(
            typeIdentifier: .runningGroundContactTime,
            predicate: associatedPredicate,
            unit: gctUnit
        )) ?? []
        let gctSelection = SourceDeduplicator.selectSingleSourceSamples(
            rawGCT,
            preferredSource: source,
            workoutWindow: workoutWindow
        )

        let distanceType = HKQuantityType(.distanceWalkingRunning)
        let statsDistance = workout.statistics(for: distanceType)?.sumQuantity()?.doubleValue(for: .meter())
        let watchTotalDistanceMeters: Double?
        if let statsDistance, statsDistance.isFinite, statsDistance > 0 {
            watchTotalDistanceMeters = statsDistance
        } else {
            let total = distanceSelection.selectedSamples.reduce(0.0) { sum, sample in
                sample.value.isFinite && sample.value > 0 ? sum + sample.value : sum
            }
            watchTotalDistanceMeters = total.isFinite && total > 0 ? total : nil
        }

        let rawElevation = (workout.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?
            .doubleValue(for: .meter())
        let elevationAscendedMeters: Double? = {
            guard let rawElevation, rawElevation.isFinite, rawElevation > 0 else { return nil }
            return rawElevation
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

        return HealthKitWorkoutRecord(
            id: workout.uuid,
            startDate: workout.startDate,
            endDate: workout.endDate,
            activeDurationSeconds: workout.duration,
            indoorClassification: classification,
            source: source,
            pauseIntervals: pauseIntervals,
            watchTotalDistanceMeters: watchTotalDistanceMeters,
            elevationAscendedMeters: elevationAscendedMeters,
            activeKilocalories: activeKilocalories,
            totalKilocalories: totalKilocalories,
            cardioRecoveryBPM: recovery,
            watchDistanceSamples: distanceSelection.selectedSamples,
            heartRateSamples: dedupedHR,
            stepCountSamples: stepSelection.selectedSamples,
            watchStrideLengthSamples: strideSelection.selectedSamples,
            watchRunningSpeedSamples: speedSelection.selectedSamples,
            watchGroundContactTimeSamples: gctSelection.selectedSamples,
            lastSyncedAt: syncedAt
        )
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
        return samples.map { sample in
            HeartRateSample(
                timestamp: sample.startDate,
                bpm: sample.quantity.doubleValue(for: unit),
                source: Self.sourceMetadata(from: sample.sourceRevision, device: sample.device)
            )
        }
    }

    private func fetchIntervalSamples(
        typeIdentifier: HKQuantityTypeIdentifier,
        predicate: NSPredicate,
        unit: HKUnit
    ) async throws -> [QuantityIntervalSample] {
        let samples = try await executeQuantitySampleQuery(
            quantityType: HKQuantityType(typeIdentifier),
            predicate: predicate,
            limit: HKObjectQueryNoLimit,
            sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]
        )
        return samples.map { sample in
            QuantityIntervalSample(
                start: sample.startDate,
                end: sample.endDate,
                value: sample.quantity.doubleValue(for: unit),
                source: Self.sourceMetadata(from: sample.sourceRevision, device: sample.device)
            )
        }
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

    private static func classifyIndoor(_ workout: HKWorkout) -> IndoorClassification {
        guard let isIndoor = workout.metadata?[HKMetadataKeyIndoorWorkout] as? Bool else {
            return .ambiguousNeedsReview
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

    private static let anchorVersion = Data("RunLab.workouts.v3:".utf8)

    private static func archiveAnchor(_ anchor: HKQueryAnchor) -> Data? {
        try? anchorVersion + NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true)
    }

    private static func unarchiveAnchor(from data: Data?) -> HKQueryAnchor? {
        guard let data else { return nil }
        let archive = data.starts(with: anchorVersion) ? Data(data.dropFirst(anchorVersion.count)) : data
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: archive)
    }
}
#endif
