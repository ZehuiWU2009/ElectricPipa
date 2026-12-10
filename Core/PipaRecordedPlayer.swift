// Created by Zehui Wu (吴泽荟) on 2026/12/10.
//
//  Playing the recorded stopped notes inside the app's render loop.
//
//  A recorded note is a stretch of audio that plays out once. It is mixed into
//  the same frame the modal model produces, so there is still only one render
//  path and one master gain.
//
//  The recorded notes are long: eight seconds at the slowest, and the tail is
//  what they are for. That is why the number of voices that can sound at once
//  is small, and why a voice that has finished returns its memory.

import Foundation

/// A recorded note that is currently sounding.
private struct RecordedVoice {

    /// The samples, interleaved.
    let samples: [Float]

    /// How many frames are left to play.
    var remaining: Int

    /// Where the play head is in the samples, counted in single samples: two
    /// of them make a frame.
    var position: Double

    /// The level this voice plays at.
    var gain: Float

    /// How much faster the play head moves than the recording, to bring the
    /// note onto the pitch the app names.
    var rate: Float
}

/// The recorded stopped notes, played.
final class PipaRecordedPlayer {

    /// How many recorded notes can sound at once. A wheel is four strings at
    /// once and a tremolo wants more, but every voice holds eight seconds of
    /// audio, so the count has to stay small.
    static let voiceCount = 6

    private var voices: [RecordedVoice?]

    /// The notes this player draws from.
    private let notes: PipaRecordedNotes

    /// Whether the recorded notes are used at all.
    var isEnabled: Bool = false

    /// How many recorded voices are sounding. For diagnosis.
    var soundingVoices: Int { voices.filter { $0 != nil }.count }

    init(notes: PipaRecordedNotes) {
        self.notes = notes
        self.voices = Array(repeating: nil, count: Self.voiceCount)
    }

    /// Start a recorded note.
    ///
    /// Does nothing when the recorded notes are off, when the string and
    /// position have no recording, or when every voice is busy.
    ///
    /// `pitchRatio` is how much the recording has to be stretched to reach the
    /// pitch the app names for this fret. A recording taken by a finger a
    /// little to one side of the fret is a few cents off, and the note would
    /// otherwise sound out of tune against the readout and against the tuner.
    func pluck(string: Int, position: PipaRecordedNotes.Position, velocity: Double,
               pitchRatio: Double = 1.0) {
        guard isEnabled else { return }
        guard let note = notes.next(string: string, position: position) else { return }
        let level = Float(min(max(velocity, 0), 1))
        let rate = Float(min(max(pitchRatio, 0.5), 2.0))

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
    }

    /// The next frame of every recorded voice, summed into the stereo pair.
    ///
    /// A voice that plays at a rate other than one is read with a fractional
    /// position, so the pitch comes out where it should.
    func renderFrame() -> PipaFrame {
        var left: Float = 0
        var right: Float = 0
        for index in voices.indices {
            guard var voice = voices[index] else { continue }
            if voice.remaining <= 0 || Int(voice.position) + 1 >= voice.samples.count {
                voices[index] = nil
                continue
            }
            let at = Int(voice.position)
            guard at + 2 < voice.samples.count else {
                voices[index] = nil
                continue
            }
            // Four-point interpolation. The recording is played at a slightly
            // different rate from the one it was taken at, and a linear
            // interpolation of that leaves the note a few cents off its own
            // pitch; four points bring the error down by two orders of
            // magnitude.
            let fraction = Float(voice.position - Double(at))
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
    ///
    /// The samples are interleaved, so one channel is every other one.
    private static func interpolate(_ samples: [Float], at index: Int,
                                    fraction: Float, stride: Int) -> Float {
        let count = samples.count
        guard index >= 1, index + 2 < count else {
            let safe = min(max(index, 0), count - 1)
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
