import Foundation
import SwiftData

/// Per-exercise progression bookkeeping. Written by the ProgressionEngine (Phase 2);
/// defined now so the store schema is stable and history accumulates from day one.
@Model
final class ProgressionState {
    var id: UUID = UUID()
    var currentTargetWeight: Double = 0
    var currentRepRangeLow: Int = 8
    var currentRepRangeHigh: Int = 12
    /// Fatigue brake: rated hard 2 sessions running → hold or shave a rep.
    var consecutiveHardSessions: Int = 0
    /// Consolidation rule: weight only goes up after two consecutive clean sessions
    /// at the top of the range at ≤ moderate difficulty.
    var topRangeCleanStreak: Int = 0
    var lastRecommendationNote: String?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var exercise: Exercise?

    init(
        exercise: Exercise? = nil,
        currentTargetWeight: Double = 0,
        currentRepRangeLow: Int = 8,
        currentRepRangeHigh: Int = 12
    ) {
        self.id = UUID()
        self.exercise = exercise
        self.currentTargetWeight = currentTargetWeight
        self.currentRepRangeLow = currentRepRangeLow
        self.currentRepRangeHigh = currentRepRangeHigh
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}
