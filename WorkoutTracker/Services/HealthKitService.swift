import Foundation
import HealthKit
import SwiftData

/// Apple Health: writes your strength sessions out, reads your body back.
///
/// Two rules run through everything here:
///
/// 1. **Denial is a normal outcome, not an error state.** Every call degrades to "we don't have
///    that" and the app keeps working. Health is a bonus, not a dependency.
/// 2. **Estimated is never presented as measured.** If a session has no Apple Watch behind it, the
///    energy is a MET model of your bodyweight and the clock — it is written to Health *and* stored
///    with `energyIsEstimated`, and every surface that shows it says so.
@MainActor
final class HealthKitService {
    static let shared = HealthKitService()

    private let store = HKHealthStore()

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private var writeTypes: Swift.Set<HKSampleType> {
        var types: Swift.Set<HKSampleType> = [HKObjectType.workoutType()]
        if let energy = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
            types.insert(energy)
        }
        return types
    }

    private var readTypes: Swift.Set<HKObjectType> {
        var types: Swift.Set<HKObjectType> = [HKObjectType.workoutType()]
        for identifier: HKQuantityTypeIdentifier in [.bodyMass, .height, .heartRate, .activeEnergyBurned] {
            if let type = HKQuantityType.quantityType(forIdentifier: identifier) { types.insert(type) }
        }
        if let dob = HKCharacteristicType.characteristicType(forIdentifier: .dateOfBirth) {
            types.insert(dob)
        }
        return types
    }

    /// - Returns: false if Health isn't available or the user declined the prompt.
    @discardableResult
    func requestAuthorization() async -> Bool {
        guard isAvailable else { return false }
        do {
            try await store.requestAuthorization(toShare: writeTypes, read: readTypes)
            return true
        } catch {
            return false
        }
    }

    /// Whether we're allowed to *write* workouts. Read permission is deliberately unknowable by
    /// design in HealthKit — you can't tell "denied" from "no data", so we never branch on it.
    var canWriteWorkouts: Bool {
        guard isAvailable else { return false }
        return store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized
    }

    // MARK: Body

    /// Bodyweight, height and age, for the energy model. Any of them may be missing.
    func body() async -> EnergyEstimator.Body? {
        guard isAvailable else { return nil }

        async let weight = mostRecent(.bodyMass, unit: .gramUnit(with: .kilo))
        async let height = mostRecent(.height, unit: .meterUnit(with: .centi))

        guard let weightKg = await weight else { return nil }
        return EnergyEstimator.Body(weightKg: weightKg, heightCm: await height, age: age())
    }

    private func age() -> Int? {
        guard let components = try? store.dateOfBirthComponents(),
              let birthday = Calendar.current.date(from: components)
        else { return nil }
        return Calendar.current.dateComponents([.year], from: birthday, to: Date()).year
    }

    private func mostRecent(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit) async -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }

        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: nil,
                limit: 1,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
            ) { _, samples, _ in
                let value = (samples?.first as? HKQuantitySample)?.quantity.doubleValue(for: unit)
                continuation.resume(returning: value)
            }
            store.execute(query)
        }
    }

    // MARK: Writing workouts

    enum SyncError: Error, LocalizedError {
        case unavailable
        case notAuthorized

        var errorDescription: String? {
            switch self {
            case .unavailable: return "Health isn't available on this device."
            case .notAuthorized: return "Steady Up can't write to Health yet — turn it on in Settings › Health › Data Access."
            }
        }
    }

    /// Writes one session to Health as a strength-training workout.
    ///
    /// Health accepts back-dated workouts, so this works exactly the same for a session you finished
    /// two minutes ago and one you did last week — which is what makes the backfill possible.
    ///
    /// Idempotent: a session that already carries a `healthKitUUID` is skipped, so running the
    /// backfill twice doesn't double your rings.
    @discardableResult
    func save(_ session: WorkoutSession, body: EnergyEstimator.Body?, context: ModelContext) async throws -> Bool {
        guard isAvailable else { throw SyncError.unavailable }
        guard canWriteWorkouts else { throw SyncError.notAuthorized }
        guard session.healthKitUUID == nil,
              let start = session.startTime,
              let end = session.endTime,
              end > start
        else { return false }

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining

        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        try await builder.beginCollection(at: start)

        // Energy, if we can estimate it. No bodyweight → no number, rather than a fabricated one.
        let workingSeconds = session.completedSets.reduce(0) { total, log in
            total + EnergyEstimator.workingSeconds(
                tempo: log.tempoActual,
                reps: log.reps,
                durationSeconds: log.durationSeconds
            )
        }
        let kcal = EnergyEstimator.activeEnergy(
            durationSeconds: session.durationSeconds ?? Int(end.timeIntervalSince(start)),
            workingSeconds: workingSeconds,
            body: body
        )

        if let kcal, kcal > 0, let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
            let sample = HKQuantitySample(
                type: energyType,
                quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal),
                start: start,
                end: end
            )
            try await builder.addSamples([sample])
        }

        builder.addMetadata([
            HKMetadataKeyWorkoutBrandName: "Steady Up",
            "WorkitFocus": session.focusLabel.isEmpty ? session.routineName : session.focusLabel,
            "WorkitSets": session.completedSetCount
        ]) { _, _ in }

        try await builder.endCollection(at: end)
        let workout = try await builder.finishWorkout()

        session.healthKitUUID = workout?.uuid.uuidString
        session.healthKitSyncedAt = Date()
        if let kcal {
            session.activeEnergy = kcal
            // Nothing here came from a heart rate — say so, and keep saying so.
            session.energyIsEstimated = true
        }
        session.updatedAt = Date()
        try? context.save()

        return true
    }

    // MARK: Apple Watch

    /// Finds the Apple Watch workout that *is* this session, and adopts its numbers.
    ///
    /// The double-count trap: we may already have written our own estimated workout for this session.
    /// Linking the Watch's without removing ours would leave Health with two workouts for one hour of
    /// training and inflate your rings. So ours is deleted first — we can, because we authored it.
    ///
    /// - Returns: true if a Watch workout was found and linked.
    @discardableResult
    func linkWatchWorkout(for session: WorkoutSession, context: ModelContext) async -> Bool {
        guard isAvailable,
              let start = session.startTime,
              let end = session.endTime,
              end > start
        else { return false }

        let candidates = await watchCandidates(from: start, to: end)
        guard let match = WorkoutMatcher.best(
            among: candidates,
            sessionStart: start,
            sessionEnd: end
        ) else { return false }

        // Remove our estimate before adopting the real thing, or Health counts the hour twice.
        if let ours = session.healthKitUUID, let uuid = UUID(uuidString: ours), uuid != match.id {
            await deleteOurWorkout(uuid: uuid)
        }

        session.linkedHealthWorkoutUUID = match.id.uuidString
        session.healthKitUUID = match.id.uuidString
        session.healthKitSyncedAt = Date()
        session.avgHR = match.avgHeartRate
        if let energy = match.activeEnergy {
            session.activeEnergy = energy
            // Measured, not modelled — the tag comes off.
            session.energyIsEstimated = false
        }
        session.updatedAt = Date()
        try? context.save()

        return true
    }

    /// Workouts overlapping the session's window, with a generous margin: you start the Watch in the
    /// locker room and the app at the first dumbbell.
    private func watchCandidates(from start: Date, to end: Date) async -> [WorkoutMatcher.Candidate] {
        let window = HKQuery.predicateForSamples(
            withStart: start.addingTimeInterval(-30 * 60),
            end: end.addingTimeInterval(30 * 60)
        )
        let ourBundle = Bundle.main.bundleIdentifier

        let workouts: [HKWorkout] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(),
                predicate: window,
                limit: 20,
                sortDescriptors: nil
            ) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKWorkout]) ?? [])
            }
            store.execute(query)
        }

        var candidates: [WorkoutMatcher.Candidate] = []
        for workout in workouts {
            // Never match our own estimate to itself.
            guard workout.sourceRevision.source.bundleIdentifier != ourBundle else { continue }

            let isWatch = workout.sourceRevision.productType?.hasPrefix("Watch") ?? false
            let energy = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?
                .sumQuantity()?
                .doubleValue(for: .kilocalorie())

            candidates.append(
                WorkoutMatcher.Candidate(
                    id: workout.uuid,
                    start: workout.startDate,
                    end: workout.endDate,
                    isWatch: isWatch,
                    activeEnergy: energy,
                    avgHeartRate: await averageHeartRate(during: workout)
                )
            )
        }
        return candidates
    }

    /// Average heart rate over the samples the Watch attached to that workout.
    private func averageHeartRate(during workout: HKWorkout) async -> Double? {
        let type = HKQuantityType(.heartRate)
        let predicate = HKQuery.predicateForObjects(from: workout)

        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .discreteAverage
            ) { _, statistics, _ in
                let bpm = statistics?.averageQuantity()?
                    .doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
                continuation.resume(returning: bpm)
            }
            store.execute(query)
        }
    }

    /// Deletes a workout *we* wrote. HealthKit only permits deleting your own samples, which is
    /// exactly the guarantee we want here — this can never remove the Watch's data.
    private func deleteOurWorkout(uuid: UUID) async {
        let predicate = HKQuery.predicateForObject(with: uuid)
        let workouts: [HKWorkout] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(),
                predicate: predicate,
                limit: 1,
                sortDescriptors: nil
            ) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKWorkout]) ?? [])
            }
            store.execute(query)
        }
        guard let ours = workouts.first,
              ours.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier
        else { return }

        try? await store.delete(ours)
    }

    struct LinkResult: Equatable {
        var linked: Int
        var unmatched: Int
    }

    /// Sweeps history for Watch workouts to adopt. Safe to run repeatedly.
    ///
    /// `since` scopes the sweep. The manual Settings button passes nil to reach all of history; the
    /// automatic on-open retry passes a recent cutoff, because a Watch workout that hasn't synced
    /// wrist→iPhone within a few days is not going to.
    @discardableResult
    func linkWatchWorkouts(since cutoff: Date? = nil, context: ModelContext) async -> LinkResult {
        let sessions = Self.linkableSessions(since: cutoff, context: context)

        var linked = 0
        for session in sessions {
            if await linkWatchWorkout(for: session, context: context) { linked += 1 }
        }
        return LinkResult(linked: linked, unmatched: sessions.count - linked)
    }

    /// Completed sessions not yet tied to a Watch workout, optionally limited to those that ended on
    /// or after `cutoff`. Pulled out so the `since` filter is one testable place.
    static func linkableSessions(since cutoff: Date?, context: ModelContext) -> [WorkoutSession] {
        ((try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? [])
            .filter { session in
                session.isComplete
                    && session.linkedHealthWorkoutUUID == nil
                    && (cutoff == nil || (session.endTime ?? session.date) >= cutoff!)
            }
    }

    /// Sessions Health hasn't seen yet — the backlog the backfill button clears.
    static func unsynced(context: ModelContext) -> [WorkoutSession] {
        let sessions = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        return sessions
            .filter { $0.isComplete && $0.healthKitUUID == nil }
            .sorted { $0.date < $1.date }
    }

    struct BackfillResult: Equatable {
        var written: Int
        var skipped: Int
    }

    /// Pushes every unsynced session into Health, oldest first.
    @discardableResult
    func backfill(context: ModelContext) async throws -> BackfillResult {
        let body = await body()
        var written = 0
        var skipped = 0

        for session in Self.unsynced(context: context) {
            if try await save(session, body: body, context: context) {
                written += 1
            } else {
                skipped += 1
            }
        }
        return BackfillResult(written: written, skipped: skipped)
    }
}
