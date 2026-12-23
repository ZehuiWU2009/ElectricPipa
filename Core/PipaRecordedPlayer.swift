// Created by Zehui Wu (吴泽荟) on 2026/12/10.
//
//  Playing the recorded notes inside the app's render loop.
//
//  A recorded note is a stretch of audio that plays out once. It is mixed into
//  the same frame the modal model produces, so there is still only one render
//  path and one master gain. The level of each recording was matched to the
//  2.0.0 model when the stage-3 files were exported, so no per-note trim is
//  needed here.
//
//  Recordings are 48 kHz; the render block can run at whatever rate the
//  device's output actually uses. The playhead therefore advances by
//  48000 / outputRate frames per output frame on top of the pitch correction,
//  so a 44.1 kHz output plays at the same pitch as a 48 kHz one.

import Foundation

/// A recorded note that is currently sounding.
private struct RecordedVoice {

    /// The samples, interleaved.
    let samples: [Float]

    /// How many frames of the recording are still to be played.
    var remaining: Int

    /// Where the play head is in the samples, counted in single samples: two
    /// of them make a frame.
    var position: Double

    /// The level this voice plays at.
    var gain: Float

    /// How fast the play head moves through the recording per output frame.
    var rate: Float
}

/// The stage-3 recorded notes, played.
final class PipaRecordedPlayer {

    /// How many recorded notes can sound at once. A wheel is four strings at
    /// once and a tremolo wants more, and each voice holds 4.3 seconds of audio.
    static let voiceCount = 8

    private var voices: [RecordedVoice?]

    /// The notes this player draws from.
    private let notes: PipaRecordedNotes

    /// The real sample rate of the render block.
    private let outputSampleRate: Double

    var soundingVoices: Int { voices.filter { $0 != nil }.count }

    init(notes: PipaRecordedNotes, sampleRate: Double) {
        self.notes = notes
        self.outputSampleRate = sampleRate > 0 ? sampleRate : PipaRecordedNotes.sampleRate
        self.voices = Array(repeating: nil, count: Self.voiceCount)
    }

    /// Start a recorded note at a given recorded fret.
    ///
    /// `pitchRatio` is how much the recording has to be stretched to reach the
    /// pitch the app names for this fret. It is multiplied by the sample-rate
    /// compensation so the pitch is right at any output rate.
    @discardableResult
    func pluck(string: Int, recordedFret: Int, velocity: Double,
               pitchRatio: Double = 1.0) -> Bool {
        guard let note = notes.note(string: string, fret: recordedFret) else { return false }
        let level = Float(min(max(velocity, 0), 1))
        let rateScale = PipaRecordedNotes.sampleRate / outputSampleRate
        let rate = Float(min(max(pitchRatio * rateScale, 0.5), 2.0))

        // Take the voice that has been playing longest, so that a fast passage
        // does not cut off the note that has most of its tail left.
        var slot = 0
        var fewestFrames = Int.max
        for index in voices.indices {
            guard let voice = voices[index] else {
                slot = index
                fewestFrames = -1
                break
            }
            if voice.remaining < fewestFrames {
                fewestFrames = voice.remaining
                slot = index
            }
        }
        voices[slot] = RecordedVoice(samples: note.samples,
                                     remaining: note.frameCount,
                                     position: 0,
                                     gain: level,
                                     rate: rate)
        return true
    }

    /// The next frame of every recorded voice, summed into the stereo pair.
    func renderFrame() -> PipaFrame {
        var left: Float = 0
        var right: Float = 0
        for index in voices.indices {
            guard var voice = voices[index] else { continue }
            // `position` counts single samples because the recording is
            // interleaved and advances by two samples per output frame.
            let playhead = voice.position / 2.0
            let frameCount = voice.samples.count / 2
            guard playhead >= 0, playhead + 2 < Double(frameCount) else {
                voices[index] = nil
                continue
            }
            let at = Int(playhead)
            voice.remaining = frameCount - at
            let fraction = Float(playhead - Double(at))
            let l = Self.interpolate(voice.samples, at: at, fraction: fraction, stride: 0)
            let r = Self.interpolate(voice.samples, at: at, fraction: fraction, stride: 1)
            left += l * voice.gain
            right += r * voice.gain
            voice.position += 2 * Double(voice.rate)
            voice.remaining -= 1
            voices[index] = voice
        }
        return PipaFrame(left: left, right: right)
    }

    /// Stop every recorded note.
    func dampAll() {
        for index in voices.indices { voices[index] = nil }
    }

    /// Four-point interpolation of a channel at a fractional position.
    private static func interpolate(_ samples: [Float], at index: Int,
                                    fraction: Float, stride: Int) -> Float {
        let count = samples.count
        guard count > 0 else { return 0 }
        guard index >= 1, index + 2 < count / 2 else {
            let safe = min(max(index * 2 + stride, 0), count - 1)
            return samples[safe]
        }
        let p0 = samples[(index - 1) * 2 + stride]
        let p1 = samples[index * 2 + stride]
        let p2 = samples[(index + 1) * 2 + stride]
        let p3 = samples[(index + 2) * 2 + stride]
        // Catmull-Rom
        let a = -0.5 * p0 + 1.5 * p1 - 1.5 * p2 + 0.5 * p3
        let b = p0 - 2.5 * p1 + 2 * p2 - 0.5 * p3
        let c = -0.5 * p0 + 0.5 * p2
        return ((a * fraction + b) * fraction + c) * fraction + p1
    }
}
