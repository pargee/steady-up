import SwiftData
import XCTest
@testable import WorkoutTracker

/// The export is the input to your own analysis, so a wrong file is worse than no file: it fails
/// silently and confidently. These pin the schema and the escaping.
@MainActor
final class ExportServiceTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() async throws {
        container = try ModelContainer(
            for: AppSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = container.mainContext
        SeedImporter.importIfNeeded(context: context, bundle: .main)
    }

    @discardableResult
    private func loggedSession(tempoHeld: Bool = true, difficulty: Difficulty = .moderate) throws -> WorkoutSession {
        let schedule = try XCTUnwrap(try context.fetch(FetchDescriptor<WeeklySchedule>()).first)
        let monday = try XCTUnwrap(schedule.day(for: .monday))
        let session = WorkoutService.startSession(
            routine: try XCTUnwrap(monday.routineFull),
            focusLabel: monday.focusLabel,
            variant: .full,
            context: context
        )
        for set in (session.setLogs ?? []).filter({ $0.exercise?.seedID == "db-bench-press" }) {
            set.weight = 30
            set.reps = 10
            set.tempoHeld = tempoHeld
            set.difficulty = difficulty
            WorkoutService.log(set, context: context)
        }
        WorkoutService.finish(session, context: context)
        return session
    }

    func testCSVHasAStableHeaderAndOneRowPerSet() throws {
        try loggedSession()

        let csv = ExportService.csv(context: context)
        let lines = csv.split(separator: "\n").map(String.init)

        XCTAssertEqual(lines.first, ExportService.csvColumns.joined(separator: ","))
        XCTAssertEqual(lines.count, 4, "Header + the 3 bench sets we logged")

        let row = lines[1].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(row.count, ExportService.csvColumns.count, "Every row matches the header width")
        XCTAssertTrue(lines[1].contains("Flat DB Bench Press"))
        XCTAssertTrue(lines[1].contains("4/0/2/0"), "Tempo must be in the row")
    }

    /// Without `tempo_held`, an analysis can't tell an earned rep from a rushed one — and would
    /// conclude you're stronger than you are.
    func testTempoHeldSurvivesTheRoundTrip() throws {
        try loggedSession(tempoHeld: false)

        let csv = ExportService.csv(context: context)
        let heldIndex = try XCTUnwrap(ExportService.csvColumns.firstIndex(of: "tempo_held"))
        let row = csv.split(separator: "\n")[1].split(separator: ",", omittingEmptySubsequences: false)
        XCTAssertEqual(String(row[heldIndex]), "false", "A rushed set must export as rushed")

        let data = try ExportService.json(context: context)
        let export = try JSONDecoder.iso.decode(ExportService.Export.self, from: data)
        XCTAssertEqual(export.sessions.first?.sets.first?.tempoHeld, false)
    }

    /// Exercise names are user-editable, so a comma in one would otherwise shift every column
    /// after it — corrupting the file in a way nothing would flag.
    func testCommasAndQuotesInNamesAreEscaped() throws {
        let exercise = try XCTUnwrap(
            try context.fetch(FetchDescriptor<Exercise>()).first { $0.seedID == "db-bench-press" }
        )
        exercise.name = "Bench, \"heavy\" variant"
        try context.save()

        try loggedSession()

        let csv = ExportService.csv(context: context)
        XCTAssertTrue(
            csv.contains("\"Bench, \"\"heavy\"\" variant\""),
            "Commas quoted, inner quotes doubled — RFC 4180"
        )

        // Still the right number of fields once parsed properly.
        let row = csv.split(separator: "\n")[1]
        XCTAssertEqual(parseCSV(String(row)).count, ExportService.csvColumns.count)
    }

    func testJSONCarriesTheSchemaVersionAndTheProgressionFlags() throws {
        try loggedSession()

        let data = try ExportService.json(context: context)
        let export = try JSONDecoder.iso.decode(ExportService.Export.self, from: data)

        XCTAssertEqual(export.schemaVersion, ExportService.schemaVersion)
        let set = try XCTUnwrap(export.sessions.first?.sets.first)
        XCTAssertEqual(set.exercise, "Flat DB Bench Press")
        XCTAssertEqual(set.weight, 30)
        XCTAssertEqual(set.reps, 10)
        XCTAssertEqual(set.tempo, "4/0/2/0")
        XCTAssertEqual(set.difficulty, "moderate")
        XCTAssertFalse(set.isWarmup)
    }

    func testExportWritesBothFiles() throws {
        try loggedSession()

        let urls = try ExportService.exportFiles(context: context)
        XCTAssertEqual(urls.count, 2)
        XCTAssertTrue(urls.contains { $0.pathExtension == "csv" })
        XCTAssertTrue(urls.contains { $0.pathExtension == "json" })
        for url in urls {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "\(url.lastPathComponent) missing")
        }
    }

    /// Minimal RFC 4180 parser, so the escaping test verifies against real parsing rather than
    /// against string matching that could agree with a bug.
    private func parseCSV(_ line: String) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        var iterator = line.makeIterator()

        while let character = iterator.next() {
            if inQuotes {
                if character == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" { current.append("\"") }
                        else if next == "," { fields.append(current); current = ""; inQuotes = false }
                        else { inQuotes = false; current.append(next) }
                    } else {
                        inQuotes = false
                    }
                } else {
                    current.append(character)
                }
            } else if character == "\"" {
                inQuotes = true
            } else if character == "," {
                fields.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        fields.append(current)
        return fields
    }
}

private extension JSONDecoder {
    static var iso: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
