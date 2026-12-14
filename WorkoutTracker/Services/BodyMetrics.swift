import Foundation

/// Your bodyweight (and height/age), from Health if it's there and from you if it isn't.
///
/// The energy model needs a bodyweight and there is no sane default — a 40 kg error is a 40% error
/// in every calorie the app reports. So the rule is: use Health, else use what you typed, else show
/// no number and ask. Never guess.
enum BodyMetrics {
    private static let weightKey = "body.weightLb"
    private static let heightKey = "body.heightIn"
    private static let birthYearKey = "body.birthYear"

    private static var defaults: UserDefaults { .standard }

    static var manualWeightLb: Double? {
        get { defaults.object(forKey: weightKey) as? Double }
        set { defaults.set(newValue, forKey: weightKey) }
    }

    static var manualHeightIn: Double? {
        get { defaults.object(forKey: heightKey) as? Double }
        set { defaults.set(newValue, forKey: heightKey) }
    }

    static var manualBirthYear: Int? {
        get { defaults.object(forKey: birthYearKey) as? Int }
        set { defaults.set(newValue, forKey: birthYearKey) }
    }

    static var manual: EnergyEstimator.Body? {
        guard let pounds = manualWeightLb, pounds > 0 else { return nil }
        return EnergyEstimator.Body(
            weightKg: pounds * 0.45359237,
            heightCm: manualHeightIn.map { $0 * 2.54 },
            age: manualBirthYear.map { Calendar.current.component(.year, from: Date()) - $0 }
        )
    }

    /// Health wins — it's the number you actually weighed, and it moves. What you typed is the
    /// fallback, and it only fills the gaps Health left.
    static func resolve(healthKit: EnergyEstimator.Body?) -> EnergyEstimator.Body? {
        guard let health = healthKit else { return manual }
        guard let typed = manual else { return health }

        return EnergyEstimator.Body(
            weightKg: health.weightKg,
            heightCm: health.heightCm ?? typed.heightCm,
            age: health.age ?? typed.age
        )
    }
}
