import AVFoundation
import Foundation

/// The audio language of the guided set (PROJECT-PLAN §6b) — beeps only, no speech.
///
/// Tones are synthesised rather than bundled so the palette stays tweakable and the app ships no
/// audio assets. The session category is `.playback` with `.mixWithOthers` + `.duckOthers`, so cues
/// cut through your music instead of stopping it, and keep firing with the screen off.
@MainActor
final class ToneEngine {
    static let shared = ToneEngine()

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var isRunning = false

    /// Each cue is a sequence of (frequency, duration) steps.
    enum Cue {
        case countIn        // one rising blip per second, "3-2-1"
        case eccentric      // low: start of the DOWN phase
        case concentric     // higher: start of the UP phase
        case hold           // soft mid tone for a loaded pause
        case sideSwitch     // LEFT -> RIGHT: a rising pair, "keep going, other side"
        case setComplete    // triple ascending
        case restStart      // the cooldown: a falling pair, "stand down"
        case swapStart      // superset swap: an urgent double, "move NOW, no rest"
        case transition     // walking to a new exercise: three descending, "go set up"
        case getReady       // warning that the next exercise is about to auto-start
        case workoutDone    // the whole session: a fanfare, and it should feel like one
        case start          // go

        var steps: [(frequency: Double, duration: Double)] {
            switch self {
            case .countIn: [(660, 0.09)]
            case .eccentric: [(330, 0.14)]
            case .concentric: [(660, 0.11)]
            case .hold: [(495, 0.08)]
            // Every gap has to be distinguishable BY EAR — you shouldn't have to look at the
            // phone to know whether you're switching sides, resting, or walking to a new exercise.
            case .sideSwitch: [(740, 0.10), (0, 0.05), (988, 0.14)]                 // rising pair
            case .setComplete: [(523, 0.11), (659, 0.11), (784, 0.20)]              // triple up
            case .restStart: [(659, 0.14), (0, 0.05), (440, 0.22)]                  // falling pair
            case .swapStart: [(880, 0.07), (0, 0.05), (880, 0.07), (0, 0.05), (880, 0.16)]  // urgent
            case .transition: [(784, 0.12), (622, 0.12), (494, 0.22)]               // three down
            case .getReady: [(440, 0.12), (0, 0.08), (440, 0.12)]
            case .workoutDone:
                [(523, 0.13), (659, 0.13), (784, 0.13), (0, 0.06),
                 (1047, 0.30), (0, 0.05), (784, 0.10), (1047, 0.42)]                // fanfare
            case .start: [(784, 0.18)]
            }
        }
    }

    private init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    /// Called when a guided session starts. Keeping the engine running for the whole session
    /// (rather than starting it per beep) is what lets cues fire while the phone is locked.
    func activate() {
        guard !isRunning else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playback,
                mode: .default,
                options: [.mixWithOthers, .duckOthers]
            )
            try session.setActive(true)
            try engine.start()
            player.play()
            isRunning = true
        } catch {
            // Audio is an enhancement, not a requirement — the on-screen countdown still works.
            print("[ToneEngine] Could not start audio: \(error.localizedDescription)")
        }
    }

    func deactivate() {
        guard isRunning else { return }
        player.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        isRunning = false
    }

    func play(_ cue: Cue) {
        guard isRunning, let buffer = buffer(for: cue) else { return }
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
    }

    /// Drops anything still queued. Jumping phases (ending a set early, skipping) would otherwise
    /// play the cue you just interrupted *and* the new one back to back — the "double beep".
    func flush() {
        guard isRunning else { return }
        player.stop()
        player.play()
    }

    private var cache: [String: AVAudioPCMBuffer] = [:]

    private func buffer(for cue: Cue) -> AVAudioPCMBuffer? {
        let key = String(describing: cue)
        if let cached = cache[key] { return cached }

        let steps = cue.steps
        let sampleRate = format.sampleRate
        let totalFrames = steps.reduce(0.0) { $0 + $1.duration } * sampleRate
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(totalFrames)
        ) else { return nil }

        buffer.frameLength = AVAudioFrameCount(totalFrames)
        guard let samples = buffer.floatChannelData?[0] else { return nil }

        var frame = 0
        for step in steps {
            let frames = Int(step.duration * sampleRate)
            for i in 0..<frames {
                guard frame < Int(totalFrames) else { break }
                if step.frequency == 0 {
                    samples[frame] = 0   // a gap, for double-beeps
                } else {
                    let t = Double(i) / sampleRate
                    // Short attack/release envelope, otherwise each beep clicks.
                    let envelope = min(1.0, min(Double(i), Double(frames - i)) / (0.005 * sampleRate))
                    samples[frame] = Float(sin(2 * .pi * step.frequency * t) * envelope * 0.35)
                }
                frame += 1
            }
        }

        cache[key] = buffer
        return buffer
    }
}
