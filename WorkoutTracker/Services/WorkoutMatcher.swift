import Foundation

/// Deciding whether an Apple Watch workout *is* the session you logged.
///
/// Clocks disagree. You start the Watch workout in the locker room and the app when you pick up the
/// first dumbbell; you forget to end one for ten minutes. So this matches on overlap, not on equal
/// timestamps — and it refuses to match when the overlap is weak, because linking the wrong workout
/// would attach someone else's heart rate to your session and there'd be no way to tell.
///
/// Pure, so the judgement can be tested without a Watch on someone's wrist.
enum WorkoutMatcher {

    struct Candidate: Equatable {
        var id: UUID
        var start: Date
        var end: Date
        /// Written by an Apple Watch (as opposed to the phone, or by us).
        var isWatch: Bool
        var activeEnergy: Double?
        var avgHeartRate: Double?
    }

    /// The candidate must cover most of the session — a five-minute walk that happens to touch the
    /// end of your workout is not your workout.
    static let minimumOverlapFraction = 0.5

    static func overlapSeconds(_ candidate: Candidate, start: Date, end: Date) -> TimeInterval {
        let from = max(candidate.start, start)
        let to = min(candidate.end, end)
        return max(0, to.timeIntervalSince(from))
    }

    /// The best Watch workout for this session, or nil if none is convincing.
    ///
    /// Watch-sourced candidates win outright: a phone-written workout is either our own estimate or a
    /// duplicate, and neither carries a heart rate worth having.
    static func best(
        among candidates: [Candidate],
        sessionStart: Date,
        sessionEnd: Date
    ) -> Candidate? {
        let sessionSeconds = sessionEnd.timeIntervalSince(sessionStart)
        guard sessionSeconds > 0 else { return nil }

        return candidates
            .filter(\.isWatch)
            .map { ($0, overlapSeconds($0, start: sessionStart, end: sessionEnd) / sessionSeconds) }
            .filter { $0.1 >= minimumOverlapFraction }
            .max { $0.1 < $1.1 }?
            .0
    }
}
