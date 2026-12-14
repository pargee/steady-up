import Foundation
import SwiftData

/// Cardio pulled from HealthKit (Phase 4), or entered manually as a fallback.
@Model
final class CardioActivity {
    var id: UUID = UUID()
    var typeRaw: String = CardioType.run.rawValue
    var date: Date = Date()
    var durationSeconds: Int = 0
    var distanceMeters: Double?
    var activeEnergy: Double?
    var avgHR: Double?
    var sourceRaw: String = CardioSource.manual.rawValue
    var healthUUID: String?
    var notes: String?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(
        type: CardioType = .run,
        date: Date = Date(),
        durationSeconds: Int = 0,
        distanceMeters: Double? = nil,
        source: CardioSource = .manual,
        healthUUID: String? = nil
    ) {
        self.id = UUID()
        self.typeRaw = type.rawValue
        self.date = date
        self.durationSeconds = durationSeconds
        self.distanceMeters = distanceMeters
        self.sourceRaw = source.rawValue
        self.healthUUID = healthUUID
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    var type: CardioType {
        get { CardioType(rawValue: typeRaw) ?? .other }
        set { typeRaw = newValue.rawValue }
    }

    var source: CardioSource {
        get { CardioSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }
}

/// Optional progress photo. The image lives in the app's Documents directory —
/// a file reference, never a blob in the store (keeps the store sync-friendly).
@Model
final class ProgressPhoto {
    var id: UUID = UUID()
    var date: Date = Date()
    var imageFileRef: String = ""
    var note: String?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(date: Date = Date(), imageFileRef: String = "", note: String? = nil) {
        self.id = UUID()
        self.date = date
        self.imageFileRef = imageFileRef
        self.note = note
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}
