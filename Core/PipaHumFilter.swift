// Created by Zehui Wu (吴泽荟) on 2026/12/22.

import Foundation

/// Removes the low-frequency hum that the recorder left in the takes.
///
/// The stage-3 recordings carry a steady mains hum near 48.8 Hz with a second
/// partial near 97.6 Hz and a little energy up to about 130 Hz. It is quiet
/// under a note but plainly audible in the tail once the string has decayed,
/// where it reads as a small electrical buzz. The recorded notes and the
/// final6 attack layers both inherit it.
///
/// A fourth-order Butterworth high-pass at 100 Hz removes the band by about
/// 20 dB while leaving the lowest stopped note (146.8 Hz) and every partial
/// above it untouched. It runs forward and then backward over the whole
/// buffer, so there is no phase shift to move the attack away from the pick.
/// The work is done once, off the audio thread, as each resource is loaded.
enum PipaHumFilter {

    /// High-pass corner. Above the hum band and below the lowest stopped note.
    private static let cutoff = 100.0

    /// Biquad high-pass coefficients for a 4th-order Butterworth at `cutoff`,
    /// expressed as two cascaded second-order sections. Values are precomputed
    /// for the fixed 48 kHz sample rate of the recorded resources.
    private struct Section {
        let b0: Double, b1: Double, b2: Double
        let a1: Double, a2: Double
    }

    // Computed for fs = 48000, fc = 100, Q1 = 0.5411961, Q2 = 1.3065630.
    private static let sections: [Section] = butterHighpassSections()

    private static func butterHighpassSections() -> [Section] {
        let fs = 48_000.0
        let fc = cutoff
        let w0 = 2.0 * Double.pi * fc / fs
        let cosw = cos(w0)
        let sinw = sin(w0)
        // 4th-order Butterworth normalized poles give these two Q values.
        let qs = [0.541196100146197, 1.3065629648763766]
        return qs.map { q in
            let alpha = sinw / (2.0 * q)
            let b0 = (1.0 + cosw) / 2.0
            let b1 = -(1.0 + cosw)
            let b2 = (1.0 + cosw) / 2.0
            let a0 = 1.0 + alpha
            return Section(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0,
                           a1: (-2.0 * cosw) / a0, a2: (1.0 - alpha) / a0)
        }
    }

    /// One causal biquad pass over a mono signal.
    private static func forward(_ input: [Float], through section: Section) -> [Float] {
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        var out = [Float](repeating: 0, count: input.count)
        for i in input.indices {
            let x = Double(input[i])
            let y = section.b0 * x + section.b1 * x1 + section.b2 * x2
                    - section.a1 * y1 - section.a2 * y2
            x2 = x1; x1 = x
            y2 = y1; y1 = y
            out[i] = Float(y)
        }
        return out
    }

    /// One reverse biquad pass. Running forward then backward doubles the
    /// slope to 4th order and cancels the phase response of each section.
    private static func backward(_ input: [Float], through section: Section) -> [Float] {
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        var out = [Float](repeating: 0, count: input.count)
        for i in input.indices.reversed() {
            let x = Double(input[i])
            let y = section.b0 * x + section.b1 * x1 + section.b2 * x2
                    - section.a1 * y1 - section.a2 * y2
            x2 = x1; x1 = x
            y2 = y1; y1 = y
            out[i] = Float(y)
        }
        return out
    }

    /// Zero-phase high-pass one mono buffer. Safe to call on load only.
    static func removeHum(_ samples: [Float]) -> [Float] {
        guard !samples.isEmpty else { return samples }
        var buffer = samples
        for section in sections {
            buffer = forward(buffer, through: section)
            buffer = backward(buffer, through: section)
        }
        return buffer
    }

    /// High-pass a normalized Int16 layer in place, keeping its peak scale.
    ///
    /// The final6 attack layers store the waveform as peak-normalized Int16
    /// plus a scale back into the voice domain. Filtering the integers and
    /// clipping them back into range keeps that scale valid: the hum is a
    /// small part of the peak, so removing it barely changes the level.
    static func removeHum(_ samples: [Int16]) -> [Int16] {
        guard !samples.isEmpty else { return samples }
        let asFloats = samples.map { Float($0) }
        let filtered = removeHum(asFloats)
        return filtered.map { value in
            let clamped = max(-32768.0, min(32767.0, Double(value)))
            return Int16(clamped.rounded())
        }
    }

    /// Take the hiss out of the tail of a recorded note without touching its
    /// attack.
    ///
    /// The recorder's wide-band noise floor sits near 59 dB below the peak.
    /// Under a plucked note it is inaudible, but the top string's high-position
    /// take is the quietest of the set and is raised about four times to match
    /// the others, which lifts the noise with it. Once the string has decayed
    /// the note falls to the noise floor and the tail turns to a soft hiss.
    ///
    /// The hiss lives above 4 kHz, where the note itself has little energy: at
    /// the attack the 2-4 kHz band is 20 dB above the 8 kHz band, and by 3 s the
    /// note has fallen away while the noise floor stays flat. A 4 kHz low-pass
    /// run forward and back over the buffer therefore takes about 12 dB out of
    /// the 4-8 kHz band and 36 dB out of the band above 8 kHz in the tail.
    ///
    /// The filtered copy is mixed in slowly from 0.5 s to 1.5 s. The attack,
    /// where the crisp top of the pluck lives, is left byte for byte alone;
    /// only after the note has begun to decay does the hiss suppression take
    /// hold. This keeps the colour of the pick and avoids a new seam at the
    /// front of the note. Done once on load, off the audio thread.
    private static let deHissSection = Section(
        b0: 0.04948996, b1: 0.09897991, b2: 0.04948996,
        a1: -1.27963242, a2: 0.47759225)

    static func deHiss(_ samples: [Float], sampleRate: Double = 48_000) -> [Float] {
        guard !samples.isEmpty, sampleRate > 0 else { return samples }
        var filtered = forward(samples, through: deHissSection)
        filtered = backward(filtered, through: deHissSection)

        let start = Int(0.5 * sampleRate)
        let finish = Int(1.5 * sampleRate)
        guard start < samples.count else { return samples }
        var out = samples
        for i in start..<samples.count {
            let t: Double
            if i >= finish {
                t = 1.0
            } else {
                t = Double(i - start) / Double(finish - start)
            }
            out[i] = samples[i] * Float(1.0 - t) + filtered[i] * Float(t)
        }
        return out
    }

    /// Apply the same filter to one channel of an interleaved stereo buffer,
    /// leaving the other channel alone unless asked. Recorded notes are stereo;
    /// the hum is common to both channels, so both are filtered.
    static func removeHumInterleaved(_ samples: [Float], channels: Int) -> [Float] {
        guard channels == 2, !samples.isEmpty else { return samples }
        let frames = samples.count / 2
        var left = [Float](repeating: 0, count: frames)
        var right = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            left[i] = samples[i * 2]
            right[i] = samples[i * 2 + 1]
        }
        left = removeHum(left)
        right = removeHum(right)
        var out = [Float](repeating: 0, count: samples.count)
        for i in 0..<frames {
            out[i * 2] = left[i]
            out[i * 2 + 1] = right[i]
        }
        return out
    }
}
