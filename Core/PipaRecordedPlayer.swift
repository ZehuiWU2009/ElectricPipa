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

    /// How many frames of the recording are still to be played.
    ///
    /// This counts frames of audio, not frames of output, because a note that
    /// is stretched runs at a different rate: the note ends when the recording
    /// ends, not after a fixed number of output frames. A fixed counter would
    /// cut the tail off early on a stretched-up note and cut it short on a
    /// stretched-down one.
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

    /// A trim for each recording, so that a recorded note sits at the level the
    /// model puts the same note at.
    ///
    /// Measured against the model path at the same note and the same force,
    /// the recordings came out anywhere between 4 dB quieter and 8 dB louder,
    /// a spread of 12.6 dB. Left alone the seam between the two ways of
    /// reaching a note was loudness as much as timbre. The largest trim is on
    /// the top position of the first string, where the take is simply quiet;
    /// the room noise in these takes sits 39 to 56 dB below the note, so
    /// raising it by that much does not bring the noise up with it.
    ///
    /// Indexed by the engine's string, then by position: low, middle, high.
    private static let levelTrim: [[Double]] = [
        [1.56, 1.53, 3.99],   // 缠弦
        [1.16, 0.93, 1.20],   // 老弦
        [1.52, 1.29, 1.73],   // 中弦
        [1.94, 2.21, 1.29],   // 子弦
    ]

    private var voices: [RecordedVoice?]

    /// The notes this player draws from.
    private let notes: PipaRecordedNotes

    /// How many recorded voices are sounding. For diagnosis.
    var soundingVoices: Int { voices.filter { $0 != nil }.count }

    init(notes: PipaRecordedNotes) {
        self.notes = notes
        self.voices = Array(repeating: nil, count: Self.voiceCount)
    }

    /// Start a recorded note.
    ///
    /// Does nothing when the string and position have no recording. Whether
    /// recordings are used at all is decided by the synth, which owns the
    /// setting; the player only plays what it is given.
    ///
    /// `pitchRatio` is how much the recording has to be stretched to reach the
    /// pitch the app names for this fret. A recording taken by a finger a
    /// little to one side of the fret is a few cents off, and the note would
    /// otherwise sound out of tune against the readout and against the tuner.
    @discardableResult
    func pluck(string: Int, position: PipaRecordedNotes.Position, velocity: Double,
               pitchRatio: Double = 1.0) -> Bool {
        guard let note = notes.next(string: string, position: position) else { return false }
        let trim = Self.levelTrim.indices.contains(string) ? Self.levelTrim[string][position.rawValue] : 1.0
        let level = Float(min(max(velocity, 0), 1)) * Float(trim)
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
        return true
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
            // `position` counts single samples because the recording is
            // interleaved and advances by two samples per output frame. The
            // interpolator counts frames, so divide here. Mixing the two was
            // reading four times too far into the buffer: the note came out
            // two octaves high and then trapped at the end of the array.
            let playhead = voice.position / 2.0
            let frameCount = voice.samples.count / 2
            // The note ends when the recording ends. The rate decides how long
            // that takes in wall-clock time, so a note stretched down rings
            // longer, the way a slowed recording does.
            guard playhead >= 0, playhead + 2 < Double(frameCount) else {
                voices[index] = nil
                continue
            }
            let at = Int(playhead)
            voice.remaining = frameCount - at
            // Four-point interpolation. The recording is played at a slightly
            // different rate from the one it was taken at, and a linear
            // interpolation of that leaves the note a few cents off its own
            // pitch; four points bring the error down by two orders of
            // magnitude.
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
    ///
    /// The samples are interleaved, so one channel is every other one.
    private static func interpolate(_ samples: [Float], at index: Int,
                                    fraction: Float, stride: Int) -> Float {
        let count = samples.count
        guard count > 0 else { return 0 }
        // `index` is a stereo frame number; the array holds two floats per
        // frame. The last frame usable for four points is count / 2 - 3.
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
