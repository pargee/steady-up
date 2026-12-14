import Foundation
import Testing

@testable import WorkoutTracker

/// The calorie number is a model, and a model that can't be checked shouldn't be shown.
@MainActor
struct EnergyEstimatorTests {

    private let body = EnergyEstimator.Body(weightKg: 80, heightCm: 180, age: 40)

    @Test("No bodyweight, no number — the app asks instead of inventing one")
    func noBodyNoEstimate() {
        #expect(EnergyEstimator.activeEnergy(durationSeconds: 3000, body: nil) == nil)
        #expect(EnergyEstimator.activeEnergy(
            durationSeconds: 3000,
            body: EnergyEstimator.Body(weightKg: 0)
        ) == nil)
    }

    /// The Compendium formula, by hand: 3.5 METs × 3.5 × 80 kg / 200 = 4.9 kcal/min × 50 min = 245.
    @Test("A session with no time-under-tension recorded uses the whole-session resting MET")
    func restingRateMatchesTheCompendium() throws {
        let kcal = try #require(EnergyEstimator.activeEnergy(
            durationSeconds: 50 * 60,
            workingSeconds: 0,
            body: body
        ))
        #expect(abs(kcal - 245) < 0.5)
    }

    /// 10 min under tension at 6.0 METs (8.4 kcal/min = 84) + 40 min rest at 3.5 (4.9 × 40 = 196).
    @Test("Time under tension is billed at the working rate, rest at the resting rate")
    func workAndRestAreBilledDifferently() throws {
        let kcal = try #require(EnergyEstimator.activeEnergy(
            durationSeconds: 50 * 60,
            workingSeconds: 10 * 60,
            body: body
        ))
        #expect(abs(kcal - 280) < 0.5)

        // And it must be more than the same session spent entirely at rest.
        let allRest = try #require(EnergyEstimator.activeEnergy(
            durationSeconds: 50 * 60, workingSeconds: 0, body: body
        ))
        #expect(kcal > allRest)
    }

    /// The failure mode this guards against: crediting a whole 50-minute session at the *vigorous*
    /// rate, which roughly doubles the truth for a hypertrophy session that is mostly rest.
    @Test("A rest-heavy session is not billed as if it were all work")
    func doesNotOverstateARestHeavySession() throws {
        let honest = try #require(EnergyEstimator.activeEnergy(
            durationSeconds: 50 * 60, workingSeconds: 8 * 60, body: body
        ))
        let ifItWereAllVigorous = EnergyEstimator.workingMET * 3.5 * 80 / 200 * 50

        #expect(honest < ifItWereAllVigorous * 0.75)
    }

    @Test("Time under tension can't exceed the clock")
    func workingTimeIsClamped() throws {
        // A bad duration (a session left running, say) must not manufacture energy.
        let kcal = try #require(EnergyEstimator.activeEnergy(
            durationSeconds: 60, workingSeconds: 9999, body: body
        ))
        let allWorkForOneMinute = EnergyEstimator.workingMET * 3.5 * 80 / 200
        #expect(abs(kcal - allWorkForOneMinute) < 0.01)
    }

    @Test("Tempo drives time under tension; a timed hold reports its own duration")
    func workingSecondsFromTempo() {
        // 4/0/2/0 = 6s per rep × 10 reps.
        let tempo = Tempo(eccentric: 4, bottomPause: 0, concentric: 2, topPause: 0)
        #expect(EnergyEstimator.workingSeconds(tempo: tempo, reps: 10, durationSeconds: nil) == 60)

        // A plank reports the hold, not a rep count.
        #expect(EnergyEstimator.workingSeconds(tempo: nil, reps: 0, durationSeconds: 45) == 45)

        // No tempo recorded: assume a plain rep rather than claiming no work happened.
        #expect(EnergyEstimator.workingSeconds(tempo: nil, reps: 10, durationSeconds: nil) == 30)
    }

    @Test("Health's weight wins; what you typed fills only the gaps it left")
    func healthKitBeatsManualEntry() {
        BodyMetrics.manualWeightLb = 200      // 90.7 kg
        BodyMetrics.manualHeightIn = 70
        BodyMetrics.manualBirthYear = 1985
        defer {
            BodyMetrics.manualWeightLb = nil
            BodyMetrics.manualHeightIn = nil
            BodyMetrics.manualBirthYear = nil
        }

        let fromHealth = EnergyEstimator.Body(weightKg: 80, heightCm: nil, age: nil)
        let resolved = BodyMetrics.resolve(healthKit: fromHealth)

        #expect(resolved?.weightKg == 80)          // Health's weight, not the typed one
        #expect(resolved?.heightCm == 70 * 2.54)   // the gap Health left, filled from what you typed

        // And with no Health at all, what you typed is used outright.
        let manualOnly = BodyMetrics.resolve(healthKit: nil)
        #expect(abs((manualOnly?.weightKg ?? 0) - 90.718) < 0.01)
    }
}
