// Created by Zehui Wu (吴泽荟) on 2026/11/18.

import Foundation

/// The instrument as it was measured: four strings of fitted partials, played
/// through the app's own engine.
///
/// This replaces the waveguide bank as the app's voice. It sounds the model
/// that was accepted by ear for the four open strings, and reaches every stop
/// position by scaling the partial stack of the same fitted string. The body
/// filter bank is deliberately not applied here — the fitted amplitudes and the
/// residual layer were measured through the instrument's body, so running the
/// peaking filter bank again would colour the tone twice.
///
/// Bridge coupling is kept: a strike on one string still sets the other three
/// ringing at their own pitches, which the four single-string fits do not
/// contain.
final class PipaKitSynth: PipaSoundEngine {

    static let stringCount = 4

    /// Pluck spots the fit was made at, one per string, in the same order as
    /// `PipaTuning`: index 0 is 缠弦 (thickest). These are the positions the
    /// fitted modal amplitudes already assume, so a pluck asking for the neutral
    /// 0.5 is passed through untouched.
    static let fittedPluckPosition: [Double] = [0.263, 0.129, 0.114, 0.306]

    /// The stopped positions that were recorded, and the fret each one stands
    /// in for.
    ///
    /// The recordings came with the positions labelled low, middle and high
    /// on the neck. Measured against the open string they come out a fifth,
    /// an octave and two octaves above it, on every string alike, which puts
    /// them on the fifth, the twelfth and the twenty-fourth fret.
    ///
    /// Each recording sits a few cents above the equal-tempered pitch of its
    /// fret, the way a finger a little to one side of the fret does, so the
    /// recording is stretched onto the pitch the app names when it plays.
    static let recordedFretForPosition: [PipaRecordedNotes.Position: Int] = [
        .low: 5, .mid: 12, .high: 24
    ]

    /// The same three recordings in the order they sit on the neck.
    ///
    /// A dictionary does not keep its order, and a fret exactly between two
    /// recordings has to pick one of them the same way every time the app is
    /// launched. This list does.
    static let recordedAnchors: [(fret: Int, position: PipaRecordedNotes.Position)] = [
        (5, .low), (12, .mid), (24, .high)
    ]

    /// The recorded notes, when they have been loaded.
    private var recordedNotes: PipaRecordedNotes?

    /// The recorded notes being played.
    private var recordedPlayer: PipaRecordedPlayer?

    /// Whether the recorded stopped notes are used instead of the shifted
    /// model where a recording exists.
    ///
    /// Off by default: the recordings are an addition to what the app could
    /// already do, and the switch lets the two be compared on the same
    /// instrument.
    /// Decided by the main thread when the engine is rebuilt. The player's
    /// voice list belongs to the render thread; stopping it from here would
    /// mutate that list from the main thread while the IO thread was reading
    /// it. A rebuild makes a fresh kernel instead, which is where the switch
    /// takes effect.
    var usesRecordedFrettedNotes: Bool = false

    /// How many recorded notes were loaded, for the settings row.
    private(set) var recordedNoteCount: Int = 0

    /// Why the recorded notes are missing, when they are.
    private(set) var recordedNoteError: String?

    let sampleRate: Double
    private let model: PipaKitModel
    private var voices: [PipaKitVoice]
    private var resonators: [SympatheticString]

    /// Frequency multiplier that brings each fitted open string onto the app's
    /// equal-tempered table. The fit measured 221.44 / 165.255 / 147.19 /
    /// 110.585 Hz, up to eleven cents above the A-d-e-a the app names, so every
    /// string is pulled onto its note instead of sounding sharp against the
    /// readout and against the tuner.
    private let tuningShift: [Double]

    /// The kit's output gain already puts one open string at the level of the
    /// take it was accepted at, so nothing else is applied here: at 1.0 the
    /// single note is exactly the accepted audio, and four strings struck
    /// together peak near 0.84 before this control, which leaves headroom.
    var masterGain: Float = 0.5

    /// Spectral tilt from the brightness control: 0 is the measured tone.
    private var tilt: Double = 0

    /// Diagnosis only. See PipaSoundEngine.
    var diagnosticVoices: Int { voices.reduce(0) { $0 + ($1.isSounding ? 1 : 0) } }
    private(set) var diagnosticPluckCount = 0

    init(model: PipaKitModel, sampleRate: Double) {
        self.model = model
        self.sampleRate = sampleRate
        self.masterGain = 0.5

        var shift: [Double] = []
        var voiceList: [PipaKitVoice] = []
        var resonatorList: [SympatheticString] = []
        shift.reserveCapacity(Self.stringCount)
        voiceList.reserveCapacity(Self.stringCount)
        resonatorList.reserveCapacity(Self.stringCount)
        for string in 0..<Self.stringCount {
            let measured = model.measuredFrequency(string: string)
            let target = PipaTuning.frequency(string: string, fret: 0)
            shift.append(measured > 0 ? target / measured : 1)
            voiceList.append(model.makeVoice(string: string,
                                             fittedPosition: Self.fittedPluckPosition[string]))
            resonatorList.append(SympatheticString(
                frequency: target, sampleRate: sampleRate,
                decayTime: PipaSynth.stringDecayTime[string]))
        }
        self.voices = voiceList
        self.resonators = resonatorList
        self.tuningShift = shift
    }

    // MARK: - Playing

    func pluck(string: Int, fret: Int, velocity: Double = 0.85, position: Double = 0.5) {
        guard voices.indices.contains(string) else { return }
        diagnosticPluckCount += 1
        let clampedFret = max(0, fret)

        // A recording exists for three of the stopped positions. Where there is
        // one, it is the real note and it plays instead of the shifted model.
        // Anywhere else the model is shifted, which is what the app has always
        // done and is still a rule rather than a measurement.
        if usesRecordedFrettedNotes,
           let recorded = recordedPosition(for: clampedFret),
           let player = recordedPlayer {
            // The recording was taken a few cents away from where the app puts
            // the note, so it is stretched onto the pitch the app names.
            let ratio = recordedPitchRatio(string: string, fret: clampedFret, position: recorded)
            // Only give the note to the recording when it actually started a
            // voice. Otherwise fall through to the model rather than leaving
            // the player silent.
            if player.pluck(string: string, position: recorded, velocity: velocity,
                            pitchRatio: ratio) {
                exciteOthers(string: string, velocity: velocity)
                return
            }
        }

        let shift = tuningShift[string] * pow(2.0, Double(clampedFret) / 12.0)
        voices[string].start(shift: shift, velocity: velocity, position: position, tilt: tilt)
        exciteOthers(string: string, velocity: velocity)
    }

    /// How many semitones a recording reaches out from the position it was
    /// taken at.
    ///
    /// A recording stretched by up to five semitones keeps its timbre, so three
    /// recordings can cover almost the whole range instead of three points in
    /// it. The stretch is done by resampling, so only the pitch moves. At five
    /// semitones the model is left with three positions of its own; the two
    /// recordings that would close them are the ones still to be recorded.
    static let recordedCoverage = 5

    /// The recorded position that a fret lands on, if there is one.
    ///
    /// The three recordings sit on the fifth, the twelfth and the twenty-fourth
    /// position. A fret within three semitones of one of them is played from
    /// that recording, stretched onto the pitch the app names, so the recorded
    /// timbre holds across the range rather than only at three points in it.
    private func recordedPosition(for fret: Int) -> PipaRecordedNotes.Position? {
        guard fret > 0 else { return nil }
        var best: (position: PipaRecordedNotes.Position, distance: Int)?
        for anchor in Self.recordedAnchors {
            let distance = abs(anchor.fret - fret)
            guard distance <= Self.recordedCoverage else { continue }
            if best == nil || distance < best!.distance {
                best = (anchor.position, distance)
            }
        }
        return best?.position
    }

    /// How much a recording has to be stretched to reach the pitch the app
    /// names for a fret.
    ///
    /// The recording was made by a finger at a place on the string, not at a
    /// fret, so it sits a few cents away from the equal-tempered pitch the
    /// app plays and shows. Playing it as it was would put the note out of
    /// tune against the readout and against the tuner.
    private func recordedPitchRatio(string: Int, fret: Int, position: PipaRecordedNotes.Position) -> Double {
        guard let notes = recordedNotes,
              let note = notes.note(string: string, position: position),
              note.frequency > 0 else { return 1.0 }
        let target = PipaTuning.frequency(string: string, fret: fret)
        guard target > 0 else { return 1.0 }
        return target / note.frequency
    }

    /// Take the recorded stopped notes, which were read elsewhere.
    ///
    /// The reading is done away from the main thread, because it is a few
    /// hundred megabytes of audio and a measurement of every note.
    func attachRecordedNotes(_ notes: PipaRecordedNotes) {
        recordedNotes = notes
        recordedPlayer = PipaRecordedPlayer(notes: notes)
        recordedNoteCount = notes.loadedCount
        recordedNoteError = notes.loadError
    }

    /// A strike reaches the other three strings through the bridge.
    private func exciteOthers(string: Int, velocity: Double) {
        let level = Float(min(max(velocity, 0), 1))
        for other in resonators.indices where other != string {
            let coupling = PipaSynth.sympatheticCoupling[string][other]
            resonators[other].excite(Float(coupling) * level)
        }
    }

    func bend(string: Int, to frequency: Double) {
        guard voices.indices.contains(string), frequency > 0 else { return }
        let measured = model.measuredFrequency(string: string)
        guard measured > 0 else { return }
        voices[string].retune(shift: frequency / measured)
    }

    func damp(string: Int) {
        guard voices.indices.contains(string) else { return }
        voices[string].damp()
        resonators[string].damp()
    }

    func dampAll() {
        for index in voices.indices {
            voices[index].damp()
            resonators[index].damp()
        }
        recordedPlayer?.dampAll()
    }

    /// The brightness control becomes a spectral tilt. The fitted tone is the
    /// neutral point; there is no brightness route to recompute as there is on
    /// the waveguide, and shifting the partial weights is the closest honest
    /// equivalent. A note already ringing keeps the tone it was struck with.
    func setBrightness(_ value: Double) {
        tilt = (min(max(value, 0), 1) - 0.5) * 0.7
    }

    // MARK: - Rendering

    func renderSample() -> Float {
        renderFrame().left
    }

    func renderFrame() -> PipaFrame {
        var left: Float = 0
        var right: Float = 0
        for index in voices.indices {
            // A voice that has finished fading returns zero without touching
            // its partial stack.
            let frame = voices[index].renderSample()
            left += frame.left
            right += frame.right
            let sympathetic = resonators[index].renderSample()
            left += sympathetic
            right += sympathetic
        }
        // The recorded notes are mixed in at the same place as the model, so
        // that the master gain applies to them the same way.
        if let recordedPlayer {
            let frame = recordedPlayer.renderFrame()
            left += frame.left
            right += frame.right
        }
        return PipaFrame(left: left * masterGain, right: right * masterGain)
    }
}
