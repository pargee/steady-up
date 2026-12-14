import Foundation
import SwiftData

/// Snapshots of your training history, and the ability to roll back to one.
///
/// The thing this insures against is **not** disk failure — iCloud already backs up the app
/// container. It's bad data that *propagates*: a mis-tapped weight feeds the progression engine,
/// becomes next session's target, and is then indistinguishable from a real one. Editing a set fixes
/// a row; a snapshot fixes a *state*.
///
/// Design decisions worth knowing:
/// - **A snapshot is taken after every finished workout**, so the last known-good state is never
///   more than one session behind, and you never have to remember to take one.
/// - **Only what you did is stored** — sessions and sets. The exercise library and the weekly
///   schedule are rebuilt from `seed.json`, so a restore can never resurrect a stale library.
/// - **Progression state is not stored.** It's derived, and it's recomputed from the restored
///   history on the way out. Anything derived that's also persisted is a second source of truth
///   waiting to disagree with the first.
/// - **Restore replaces, and it snapshots first** — so restoring is itself undoable.
@MainActor
enum BackupService {

    static let schemaVersion = 1

    /// Keep a month of density plus a long tail: recent snapshots are what you actually roll back to,
    /// and one-per-month keeps a year of history for the price of twelve files.
    private static let recentToKeep = 30

    // MARK: Payload

    struct Snapshot: Codable {
        var schemaVersion: Int
        var createdAt: Date
        var reason: String
        var sessions: [Session]

        var sessionCount: Int { sessions.count }
        var setCount: Int { sessions.reduce(0) { $0 + $1.sets.count } }
    }

    struct Session: Codable {
        var id: UUID
        var date: Date
        var startTime: Date?
        var endTime: Date?
        var routineName: String
        var focusLabel: String
        var variant: String
        var notes: String?
        var coachNote: String?
        var warmupDone: Bool
        var sets: [Set]
    }

    struct Set: Codable {
        var id: UUID
        /// How a set finds its exercise again. `seedID` is stable across reinstalls; `exerciseName`
        /// is the fallback for anything you created yourself.
        var exerciseSeedID: String?
        var exerciseName: String
        var setIndex: Int
        var weight: Double
        var loadValue: Double?
        var reps: Int
        var durationSeconds: Int?
        var tempo: Tempo?
        var tempoHeld: Bool
        var difficulty: String
        var isWarmup: Bool
        var isCalibration: Bool
        var isAccessory: Bool
        var plannedOrder: Int
        var supersetGroup: String?
        var completedAt: Date?
        var notes: String?
    }

    // MARK: Files

    static var directory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    struct StoredSnapshot: Identifiable, Equatable {
        var id: URL { url }
        var url: URL
        var createdAt: Date
        var reason: String
        var sessionCount: Int
        var setCount: Int
        var byteCount: Int
    }

    /// Newest first.
    static func list() -> [StoredSnapshot] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []

        return urls
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> StoredSnapshot? in
                guard let data = try? Data(contentsOf: url),
                      let snapshot = try? decoder.decode(Snapshot.self, from: data)
                else { return nil }
                return StoredSnapshot(
                    url: url,
                    createdAt: snapshot.createdAt,
                    reason: snapshot.reason,
                    sessionCount: snapshot.sessionCount,
                    setCount: snapshot.setCount,
                    byteCount: data.count
                )
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: Writing

    @discardableResult
    static func snapshot(reason: String, context: ModelContext, now: Date = Date()) -> URL? {
        let sessions = ((try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? [])
            .filter { $0.isComplete }

        let payload = Snapshot(
            schemaVersion: schemaVersion,
            createdAt: now,
            reason: reason,
            sessions: sessions.map(encode)
        )

        guard let data = try? encoder.encode(payload) else { return nil }

        let url = uniqueURL(at: now)
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }

        prune()
        return url
    }

    /// Snapshots are named by timestamp, and two can land in the same second — finish a workout,
    /// then immediately take a manual snapshot. Without this, the second one silently overwrites the
    /// first, and the checkpoint you meant to keep is gone.
    private static func uniqueURL(at now: Date) -> URL {
        let stamp = ISO8601DateFormatter.filenameSafe.string(from: now)
        var url = directory.appendingPathComponent("workit-\(stamp).json")
        var suffix = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("workit-\(stamp)-\(suffix).json")
            suffix += 1
        }
        return url
    }

    private static func encode(_ session: WorkoutSession) -> Session {
        Session(
            id: session.id,
            date: session.date,
            startTime: session.startTime,
            endTime: session.endTime,
            routineName: session.routineName,
            focusLabel: session.focusLabel,
            variant: session.variantRaw,
            notes: session.notes,
            coachNote: session.coachNote,
            warmupDone: session.warmupDone,
            sets: session.completedSets.map { log in
                Set(
                    id: log.id,
                    exerciseSeedID: log.exercise?.seedID,
                    exerciseName: log.exercise?.name ?? "",
                    setIndex: log.setIndex,
                    weight: log.weight,
                    loadValue: log.loadValue,
                    reps: log.reps,
                    durationSeconds: log.durationSeconds,
                    tempo: log.tempoActual,
                    tempoHeld: log.tempoHeld,
                    difficulty: log.difficultyRaw,
                    isWarmup: log.isWarmup,
                    isCalibration: log.isCalibration,
                    isAccessory: log.isAccessory,
                    plannedOrder: log.plannedOrder,
                    supersetGroup: log.supersetGroup,
                    completedAt: log.completedAt,
                    notes: log.notes
                )
            }
        )
    }

    /// Keeps the 30 most recent, plus the newest snapshot from each earlier month.
    static func prune() {
        let all = list()
        guard all.count > recentToKeep else { return }

        let calendar = Calendar.current
        var keep = Swift.Set(all.prefix(recentToKeep).map(\.url))

        var seenMonths = Swift.Set<DateComponents>()
        for snapshot in all {
            let month = calendar.dateComponents([.year, .month], from: snapshot.createdAt)
            if seenMonths.insert(month).inserted {
                keep.insert(snapshot.url)
            }
        }

        for snapshot in all where !keep.contains(snapshot.url) {
            try? FileManager.default.removeItem(at: snapshot.url)
        }
    }

    // MARK: Restoring

    enum RestoreError: Error, LocalizedError {
        case unreadable
        case incompatible(Int)

        var errorDescription: String? {
            switch self {
            case .unreadable:
                return "That snapshot couldn't be read."
            case .incompatible(let version):
                return "That snapshot is from a newer version of Steady Up (format \(version))."
            }
        }
    }

    struct RestoreResult: Equatable {
        var sessions: Int
        var sets: Int
        /// Sets whose exercise no longer exists in the library. Surfaced rather than swallowed —
        /// a silent partial restore is worse than a loud one.
        var orphanedSets: Int
    }

    /// Replaces all history with the snapshot's.
    ///
    /// Takes a safety snapshot first, so a restore you regret is itself undoable.
    @discardableResult
    static func restore(from url: URL, context: ModelContext) throws -> RestoreResult {
        guard let data = try? Data(contentsOf: url),
              let payload = try? decoder.decode(Snapshot.self, from: data)
        else { throw RestoreError.unreadable }

        guard payload.schemaVersion <= schemaVersion else {
            throw RestoreError.incompatible(payload.schemaVersion)
        }

        snapshot(reason: "Before restore", context: context)

        // Index the library once. Seed IDs survive reinstalls; names cover custom exercises.
        let exercises = (try? context.fetch(FetchDescriptor<Exercise>())) ?? []
        var bySeedID: [String: Exercise] = [:]
        var byName: [String: Exercise] = [:]
        for exercise in exercises {
            if let seedID = exercise.seedID { bySeedID[seedID] = exercise }
            byName[exercise.name.lowercased()] = exercise
        }

        wipeHistory(context: context)

        var orphaned = 0
        var touched: [UUID: Exercise] = [:]

        for storedSession in payload.sessions {
            let session = WorkoutSession(
                date: storedSession.date,
                routineName: storedSession.routineName,
                focusLabel: storedSession.focusLabel,
                variant: SessionVariant(rawValue: storedSession.variant) ?? .full
            )
            session.id = storedSession.id
            session.startTime = storedSession.startTime
            session.endTime = storedSession.endTime
            session.notes = storedSession.notes
            session.coachNote = storedSession.coachNote
            session.warmupDone = storedSession.warmupDone
            context.insert(session)

            var logs: [SetLog] = []
            for storedSet in storedSession.sets {
                let exercise = storedSet.exerciseSeedID.flatMap { bySeedID[$0] }
                    ?? byName[storedSet.exerciseName.lowercased()]

                guard let exercise else {
                    orphaned += 1
                    continue
                }
                touched[exercise.id] = exercise

                let log = SetLog(
                    session: session,
                    exercise: exercise,
                    setIndex: storedSet.setIndex,
                    weight: storedSet.weight,
                    loadValue: storedSet.loadValue,
                    reps: storedSet.reps,
                    durationSeconds: storedSet.durationSeconds,
                    tempoActual: storedSet.tempo,
                    difficulty: Difficulty(rawValue: storedSet.difficulty) ?? .moderate,
                    isCalibration: storedSet.isCalibration,
                    isAccessory: storedSet.isAccessory
                )
                log.id = storedSet.id
                log.tempoHeld = storedSet.tempoHeld
                log.isWarmup = storedSet.isWarmup
                log.plannedOrder = storedSet.plannedOrder
                log.supersetGroup = storedSet.supersetGroup
                log.completedAt = storedSet.completedAt
                log.notes = storedSet.notes
                context.insert(log)
                log.session = session
                logs.append(log)
            }
            session.setLogs = logs
        }

        try? context.save()

        // Progression is derived, so it's rebuilt from the history we just restored rather than
        // carried in the file. One source of truth.
        ProgressionService.refreshStates(for: Array(touched.values), context: context)

        return RestoreResult(
            sessions: payload.sessions.count,
            sets: payload.setCount - orphaned,
            orphanedSets: orphaned
        )
    }

    /// Deletes sets explicitly rather than leaning on the cascade: a cascade-deleted SwiftData model
    /// is invalidated but still reports `isDeleted == false`, so anything that reads it afterwards
    /// traps.
    private static func wipeHistory(context: ModelContext) {
        for session in (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? [] {
            for log in session.setLogs ?? [] {
                context.delete(log)
            }
            session.setLogs = []
            context.delete(session)
        }
        // Orphans, if any ever escaped a session.
        for log in (try? context.fetch(FetchDescriptor<SetLog>())) ?? [] {
            context.delete(log)
        }
        try? context.save()
    }

    static func delete(_ snapshot: StoredSnapshot) {
        try? FileManager.default.removeItem(at: snapshot.url)
    }

    // MARK: Coders

    /// Sub-second precision is load-bearing, not fussiness: `.iso8601` truncates to the second, so
    /// two snapshots taken in the same second decode to the *same* `createdAt` and "the newest one"
    /// becomes a coin flip — including when picking which state a restore is about to replace.
    private static let precise: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(precise.string(from: date))
        }
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = precise.date(from: text) { return date }
            // Snapshots written before fractional seconds — still perfectly readable.
            if let date = ISO8601DateFormatter().date(from: text) { return date }
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Bad date: \(text)")
            )
        }
        return decoder
    }
}

extension ISO8601DateFormatter {
    /// Colons are legal in a filename but a nuisance everywhere the file might end up.
    static let filenameSafe: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withYear, .withMonth, .withDay, .withTime]
        formatter.timeZone = .current
        return formatter
    }()
}
