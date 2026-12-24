// Created by Zehui Wu (吴泽荟) on 2026/12/20.

import Foundation

/// One voice of the ElectricPipaKit 2.0.0 model with its final6 attack layer.
///
/// Ported from the kit's `PipaVoice` (2026/12/18): 17-30 sinusoidal modes per
/// note, each with its own initial phase and a piecewise-linear amplitude
/// envelope, summed, faded in over 2 ms + 4 ms, faded out over the last 100 ms
/// of an 8 s lifetime and scaled by `note.gain * velocity`.
///
/// Three app-side additions sit on top of the kit voice:
/// 1. Arbitrary sample rate. Breakpoint frame numbers stay in the 48 kHz
///    reference domain and the voice tracks a fractional reference position,
///    so the 48 kHz pack can also play at 44.1 kHz or any device rate.
/// 2. Pluck position and brightness trim. Both weight the modes multiplicatively
///    and are exact no-ops at the neutral settings (position 0.5, tilt 0), so
///    the default sound is the fitted 2.0.0 note untouched.
/// 3. The final6 attack layer. All 128 notes add a 3 s residual on top of the
///    sinusoidal modes: 44 measured anchors plus 84 interpolated from adjacent
///    anchors on the same string, so every note has a pick transient.
///
/// Everything is allocated in `init`, which the synth runs on the main thread.
/// `start`, `retune`, `damp`, `silence` and `renderSample` never allocate, so
/// the render thread can own the voice.
final class PipaKitVoice {

    private struct Oscillator {
        var x: Double
        var y: Double
        var cosStep: Double
        var sinStep: Double
    }

    /// Nominal pluck spot behind the control's neutral 0.5.
    static let neutralPluckPosition = 0.25

    private let note: PipaKitModel.Note
    private let sampleRate: Double
    /// Reference (48 kHz) frames advanced per output sample.
    private let referenceStep: Double
    private let dampMultiplier: Double

    /// Immutable mode data shared with the model.
    private let modes: [PipaKitModel.Mode]
    private let baseHz: [Double]
    /// Nearest harmonic number of each mode, used by the pluck-position comb.
    private let harmonic: [Int]
    private let modeCount: Int

    private var oscillators: [Oscillator]
    private var segments: [Int]
    private var weights: [Double]

    private var refPosition: Double = 0
    private var gain: Double = 0
    private var velocityScale: Double = 0
    private var dampLevel: Double = 0
    private var started = false

    /// Ringing, or still fading after damping; a silent voice can be skipped whole.
    private(set) var isSounding = false

    init(note: PipaKitModel.Note, sampleRate: Double) {
        self.note = note
        self.modes = note.modes
        self.modeCount = note.modes.count
        self.sampleRate = sampleRate
        self.referenceStep = PipaKitModel.sourceSampleRate / sampleRate
        self.dampMultiplier = exp(-1 / (sampleRate * 0.006))

        var fundamental = note.modes.first?.hz ?? 1
        if !(fundamental > 0) { fundamental = 1 }
        var hz: [Double] = []
        var harm: [Int] = []
        var oscillators: [Oscillator] = []
        hz.reserveCapacity(modeCount)
        harm.reserveCapacity(modeCount)
        oscillators.reserveCapacity(modeCount)
        for mode in note.modes {
            hz.append(mode.hz)
            harm.append(max(1, Int((mode.hz / fundamental).rounded())))
            oscillators.append(Oscillator(x: cos(mode.phase), y: sin(mode.phase),
                                          cosStep: 1, sinStep: 0))
        }
        self.baseHz = hz
        self.harmonic = harm
        self.oscillators = oscillators
        self.segments = [Int](repeating: 0, count: modeCount)
        self.weights = [Double](repeating: 1, count: modeCount)
        self.dampLevel = 0
        tune(shift: 1)
    }

    // MARK: - Playing

    private func applyStep(shift: Double) {
        for index in 0..<modeCount {
            let omega = 2 * Double.pi * baseHz[index] * shift / sampleRate
            oscillators[index].cosStep = cos(omega)
            oscillators[index].sinStep = sin(omega)
        }
    }

    private func tune(shift: Double) {
        let safe = shift.isFinite && shift > 0 ? shift : 1
        applyStep(shift: safe)
    }

    /// Restart the voice on a new note.
    /// - Parameters:
    ///   - velocity: 0 to 1, gain only (the 2.0.0 model uses dynamics as gain).
    ///   - position: pluck point in the conventional scale, where 0.5 is the
    ///     neutral measured timbre; clamped to the playable band.
    ///   - tilt: spectral tilt from the brightness control, 0 is neutral.
    func start(velocity: Double, position: Double, tilt: Double) {
        let safeVelocity = min(max(velocity.isFinite ? velocity : 0, 0), 1)
        let safePosition = min(max(position.isFinite ? position : 0.5, 0.02), 0.98)
        let safeTilt = tilt.isFinite ? tilt : 0

        gain = note.gain * safeVelocity
        velocityScale = safeVelocity
        refPosition = 0
        dampLevel = 1
        started = true
        isSounding = true

        // Where the pick lands on the 2.0.0 string: the control's 0.5 maps to
        // a nominal pluck spot and everything else scales with it, the same
        // convention as the earlier fitted voices. The 2.0.0 recordings were
        // plucked near the bridge, so the nominal spot is 0.25 of the speaking
        // length; at 0.5 every mode weight is exactly one.
        let pluck = min(max(Self.neutralPluckPosition * (safePosition / 0.5), 0.05), 0.95)
        var weightSquareSum = 0.0
        var counted = 0
        for index in 0..<modeCount {
            segments[index] = 0
            oscillators[index].x = cos(modes[index].phase)
            oscillators[index].y = sin(modes[index].phase)

            let k = Double(harmonic[index])
            let neutral = abs(sin(k * Double.pi * Self.neutralPluckPosition))
            var weight = 1.0
            if abs(neutral) > 0.08 {
                weight = min(abs(sin(k * Double.pi * pluck)) / neutral, 2.5)
            }
            if safeTilt != 0 {
                weight *= min(max(pow(max(baseHz[index], 1) / 1000, safeTilt), 0.3), 3.5)
            }
            weights[index] = weight
            weightSquareSum += weight * weight
            counted += 1
        }
        if counted > 0 {
            let rms = (weightSquareSum / Double(counted)).squareRoot()
            if rms > 0.001, abs(rms - 1) > 1e-9 {
                for index in 0..<modeCount { weights[index] /= rms }
            }
        }
        applyStep(shift: 1)
    }

    /// Move the pitch of a note that is already ringing.
    /// - Parameter shift: multiplier against the fitted open string.
    func retune(shift: Double) {
        guard shift.isFinite, shift > 0 else { return }
        applyStep(shift: shift)
    }

    /// Damping: fast exponential fade (6 ms time constant), then self-release.
    func damp() {
        isSounding = false
    }

    /// Immediate stop, used when the same string is restruck at another fret.
    func silence() {
        isSounding = false
        dampLevel = 0
    }

    // MARK: - Rendering

    /// Render one mono frame; both channels of the returned pair are equal
    /// because the 2.0.0 pack and the final6 layer are mono.
    func renderSample() -> (left: Float, right: Float) {
        guard started, isSounding || dampLevel > 0.0001 else { return (0, 0) }
        if refPosition >= 384_000 {
            isSounding = false
            return (0, 0)
        }

        let position = refPosition
        var sum = 0.0
        for index in 0..<modeCount {
            let mode = modes[index]
            let frames = mode.frames
            let levels = mode.levels
            let last = frames.count - 1
            var segment = segments[index]
            while segment < last && position >= Double(frames[segment + 1]) {
                segment += 1
            }
            segments[index] = segment
            let amplitude: Double
            if segment == last {
                amplitude = levels[last]
            } else {
                let f0 = Double(frames[segment])
                let f1 = Double(frames[segment + 1])
                let fraction = (position - f0) / (f1 - f0)
                let l0 = levels[segment]
                let l1 = levels[segment + 1]
                amplitude = l0 + (l1 - l0) * fraction
            }
            let osc = oscillators[index]
            sum += osc.x * amplitude * weights[index]
            let nextX = osc.x * osc.cosStep - osc.y * osc.sinStep
            let nextY = osc.x * osc.sinStep + osc.y * osc.cosStep
            oscillators[index].x = nextX
            oscillators[index].y = nextY
        }

        // The kit's fade-in and tail fade, expressed in 48 kHz reference frames.
        if position < 96 { sum *= position / 95.0 }
        if position < 192 {
            let ramp = sin(position * Double.pi / 382.0)
            sum *= ramp * ramp
        }
        if position >= 381_600 { sum *= (383_999.0 - position) / 2399.0 }

        var output = sum * gain

        // final6 attack layer: already in the raw 2.0.0 voice domain, so it
        // only follows velocity and the master gain.
        if let layer = note.attack {
            let count = layer.samples.count
            if position < Double(count) {
                let i = Int(position)
                let next = min(i + 1, count - 1)
                let fraction = position - Double(i)
                let a = Double(layer.samples[i])
                let b = Double(layer.samples[next])
                output += (a + (b - a) * fraction) * layer.scale * velocityScale
            }
        }

        if !isSounding {
            dampLevel *= dampMultiplier
            if dampLevel < 0.0005 { dampLevel = 0 }
            output *= dampLevel
        }

        refPosition += referenceStep
        if refPosition >= 384_000 { isSounding = false }
        let value = Float(output)
        return (value, value)
    }
}
