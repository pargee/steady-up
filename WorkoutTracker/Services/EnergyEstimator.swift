import Foundation

/// A MET-based guess at the energy a strength session cost.
///
/// This is a *model*, not a measurement, and the app is required to say so wherever it shows the
/// number. A MET estimate knows your bodyweight and how long you were in the gym; it does not know
/// how hard you worked, so it cannot tell a set of 12 grinding reps from a set of 12 easy ones.
/// Heart rate can — which is why a session with Watch data reports measured energy instead, and a
/// session without one is tagged.
///
/// Formula (the Compendium of Physical Activities standard):
///     kcal/min = MET × 3.5 × bodyweight(kg) / 200
///
/// MET choice matters and is deliberately conservative. The Compendium lists "resistance training,
/// vigorous effort" at 6.0, but that's the *working* rate — a hypertrophy session is mostly rest
/// between sets. The whole-session entry, "resistance training, multiple exercises, 8–15 reps", is
/// 3.5, and that's what a wall-clock estimate should use. Using 6.0 across a 50-minute session with
/// 3-minute rests would roughly double the truth.
enum EnergyEstimator {

    /// Whole-session resistance training, rest included.
    static let restingMET = 3.5
    /// Time actually under tension.
    static let workingMET = 6.0

    struct Body: Equatable {
        var weightKg: Double
        /// Unused by the MET formula itself, but a body without them is a body we should ask about
        /// before pretending to know an answer.
        var heightCm: Double?
        var age: Int?

        init(weightKg: Double, heightCm: Double? = nil, age: Int? = nil) {
            self.weightKg = weightKg
            self.heightCm = heightCm
            self.age = age
        }
    }

    /// - Parameters:
    ///   - workingSeconds: time under tension, if known. Splitting work from rest is the one thing
    ///     that makes a wall-clock estimate meaningfully better than a flat guess.
    /// - Returns: active energy in kilocalories, or nil when we don't know the bodyweight — in which
    ///   case the app must ask rather than invent one.
    static func activeEnergy(
        durationSeconds: Int,
        workingSeconds: Int? = nil,
        body: Body?
    ) -> Double? {
        guard let body, body.weightKg > 0, durationSeconds > 0 else { return nil }

        let totalMinutes = Double(durationSeconds) / 60
        let workMinutes = min(Double(workingSeconds ?? 0) / 60, totalMinutes)
        let restMinutes = max(0, totalMinutes - workMinutes)

        let rate = { (met: Double) in met * 3.5 * body.weightKg / 200 }

        return rate(workingMET) * workMinutes + rate(restingMET) * restMinutes
    }

    /// Time under tension for a set: the tempo, times the reps, plus a fixed hold for timed moves.
    static func workingSeconds(tempo: Tempo?, reps: Int, durationSeconds: Int?) -> Int {
        if let durationSeconds { return durationSeconds }
        guard let tempo, !tempo.isUnspecified, reps > 0 else {
            // No tempo recorded: assume a plain ~3s rep rather than claiming zero work was done.
            return reps * 3
        }
        return reps * tempo.secondsPerRep
    }
}
