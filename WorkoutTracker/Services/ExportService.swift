import Foundation
import SwiftData

/// CSV and JSON export with a **stable and documented** schema so exported training logs can be
/// analyzed in any spreadsheet, script, or external tool without breaking between releases.
///
/// One row per set. Everything needed to reason about progression is in the row itself: the load,
/// the reps, the tempo, the difficulty, and crucially `tempoHeld` / `isCalibration` / `isAccessory`
/// — without those you can't tell an earned rep from a rushed one, and any analysis of the numbers
/// would be wrong in the same way the app would be wrong if it ignored them.
@MainActor
enum ExportService {

    /// Bump when the columns change, so an old file is never silently misread.
    static let schemaVersion = 1

    static let csvColumns = [
        "date", "session_id", "routine", "focus", "variant",
        "exercise", "muscle_group", "load_type",
        "set_index", "weight_lb", "load_value", "reps", "duration_s",
        "tempo", "tempo_held", "difficulty",
        "is_warmup", "is_calibration", "is_accessory",
        "completed_at",
    ]

    // MARK: CSV

    static func csv(context: ModelContext) -> String {
        var lines = [csvColumns.joined(separator: ",")]

        for session in sessions(context: context) {
            for set in session.completedSets {
                let exercise = set.exercise
                let tempo = set.tempoActual ?? exercise?.defaultTempo ?? .standard

                let row: [String] = [
                    iso(session.date),
                    session.id.uuidString,
                    session.routineName,
                    session.focusLabel,
                    session.variant.rawValue,
                    exercise?.name ?? "",
                    exercise?.volumeGroup ?? "",
                    exercise?.loadType.rawValue ?? "",
                    "\(set.setIndex)",
                    set.weight.clean,
                    set.loadValue.map { $0.clean } ?? "",
                    "\(set.reps)",
                    set.durationSeconds.map(String.init) ?? "",
                    tempo.display,
                    set.tempoHeld ? "true" : "false",
                    set.difficulty.rawValue,
                    set.isWarmup ? "true" : "false",
                    set.isCalibration ? "true" : "false",
                    set.isAccessory ? "true" : "false",
                    set.completedAt.map(iso) ?? "",
                ]
                lines.append(row.map(escaped).joined(separator: ","))
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    /// RFC 4180: quote anything containing a comma, quote or newline, and double any inner quotes.
    /// Exercise names are user-editable, so this is not theoretical.
    private static func escaped(_ field: String) -> String {
        guard field.contains(",") || field.contains("\"") || field.contains("\n") else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // MARK: JSON

    struct Export: Codable {
        var schemaVersion: Int
        var exportedAt: Date
        var sessions: [ExportSession]
    }

    struct ExportSession: Codable {
        var id: UUID
        var date: Date
        var routine: String
        var focus: String
        var variant: String
        var durationSeconds: Int?
        var totalVolume: Double
        var sets: [ExportSet]
    }

    struct ExportSet: Codable {
        var exercise: String
        var muscleGroup: String
        var loadType: String
        var setIndex: Int
        var weight: Double
        var loadValue: Double?
        var reps: Int
        var durationSeconds: Int?
        var tempo: String
        /// The clean-rep gate. A set with `tempoHeld: false` did NOT count toward progression —
        /// any analysis that ignores this will conclude you're stronger than you are.
        var tempoHeld: Bool
        var difficulty: String
        var isWarmup: Bool
        var isCalibration: Bool
        var isAccessory: Bool
        var completedAt: Date?
    }

    static func json(context: ModelContext) throws -> Data {
        let export = Export(
            schemaVersion: schemaVersion,
            exportedAt: Date(),
            sessions: sessions(context: context).map { session in
                ExportSession(
                    id: session.id,
                    date: session.date,
                    routine: session.routineName,
                    focus: session.focusLabel,
                    variant: session.variant.rawValue,
                    durationSeconds: session.durationSeconds,
                    totalVolume: session.totalVolume,
                    sets: session.completedSets.map { set in
                        let exercise = set.exercise
                        return ExportSet(
                            exercise: exercise?.name ?? "",
                            muscleGroup: exercise?.volumeGroup ?? "",
                            loadType: exercise?.loadType.rawValue ?? "",
                            setIndex: set.setIndex,
                            weight: set.weight,
                            loadValue: set.loadValue,
                            reps: set.reps,
                            durationSeconds: set.durationSeconds,
                            tempo: (set.tempoActual ?? exercise?.defaultTempo ?? .standard).display,
                            tempoHeld: set.tempoHeld,
                            difficulty: set.difficulty.rawValue,
                            isWarmup: set.isWarmup,
                            isCalibration: set.isCalibration,
                            isAccessory: set.isAccessory,
                            completedAt: set.completedAt
                        )
                    }
                )
            }
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(export)
    }

    // MARK: Files

    /// Writes both files to a temp directory and returns them for the share sheet.
    static func exportFiles(context: ModelContext) throws -> [URL] {
        let stamp = iso(Date()).prefix(10)
        let directory = FileManager.default.temporaryDirectory

        let csvURL = directory.appendingPathComponent("workouts-\(stamp).csv")
        try csv(context: context).write(to: csvURL, atomically: true, encoding: .utf8)

        let jsonURL = directory.appendingPathComponent("workouts-\(stamp).json")
        try json(context: context).write(to: jsonURL, options: .atomic)

        return [csvURL, jsonURL]
    }

    // MARK: Helpers

    private static func sessions(context: ModelContext) -> [WorkoutSession] {
        let descriptor = FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.date)])
        return ((try? context.fetch(descriptor)) ?? []).filter { !$0.isDeleted && $0.isComplete }
    }

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
