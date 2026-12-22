// Created by Zehui Wu (吴泽荟) on 2026/12/20.

import Foundation

/// The instrument as modelled by ElectricPipaKit 2.0.0, with the final6 attack
/// layer, played through the app's own engine.
///
/// This replaces the earlier measured modal engine: instead of four open-string
/// presets shifted by pitch, `clean.json` supplies one fitted recipe for each
/// of the 4 strings x 32 positions, and the 44 measured anchors carry the
/// final6 3 s residual extracted from the stage-3 recordings. The voice bank is
/// built once on the main thread; the render thread only starts and renders
/// the pre-built voices, with no allocation or locking.
///
/// The body filter bank is not applied: the 2.0.0 parameters and the residual
/// layers were fitted through the instrument's body already.
final class PipaKitSynth: PipaSoundEngine {

    static let stringCount = 4
    static let fretCount = PipaKitModel.fretsPerString

    /// The stopped positions that were recorded in the earlier stopped-note
    /// set, and the fret each one stands in for (low/mid/high = fifth, twelfth,
    /// twenty-fourth fret).
    static let recordedFretForPosition: [PipaRecordedNotes.Position: Int] = [
        .low: 5, .mid: 12, .high: 24
    ]

    /// Each recorded position and how many semitones either side of its anchor
    /// the recording covers. The middle position reaches six semitones so that
    /// fret 18 (pin 12) is covered: it sits exactly between the middle and high
    /// anchors and was the only stopped position that fell into the gap and
    /// dropped back to the fitted model. Six semitones is still within the
    /// stretch the recording was measured to tolerate; the high anchor stays
    /// at five so the top of the range is not pulled in.
    static let recordedAnchors: [(fret: Int, position: PipaRecordedNotes.Position, coverage: Int)] = [
        (5, .low, 5), (12, .mid, 6), (24, .high, 5)
    ]

    /// Default coverage for a recorded anchor. Kept for callers that reason
    /// about the recording layout; the anchors above carry their own reach.
    static let recordedCoverage = 5

    private var recordedNotes: PipaRecordedNotes?
    private var recordedPlayer: PipaRecordedPlayer?
    var usesRecordedFrettedNotes: Bool = false
    private(set) var recordedNoteCount: Int = 0
    private(set) var recordedNoteError: String?

    let sampleRate: Double
    private let model: PipaKitModel

    /// All 128 voices, indexed [appString][fret]. The app string index 0 is
    /// Chan (thickest); the model mapping happens in PipaKitModel.
    private let voices: [[PipaKitVoice]]
    /// Which fret is currently active on each string (render-thread state).
    private var activeFret: [Int]
    private var resonators: [SympatheticString]

    /// Kit output gain puts one note at the level of the take it was accepted
    /// at; master gain is the volume control on top.
    var masterGain: Float = 0.5

    /// Spectral tilt from the brightness control: 0 is the 2.0.0 tone.
    private var tilt: Double = 0

    /// Diagnosis only. See PipaSoundEngine.
    var diagnosticVoices: Int {
        var count = 0
        for string in 0..<Self.stringCount where voices[string][activeFret[string]].isSounding {
            count += 1
        }
        return count
    }
    private(set) var diagnosticPluckCount = 0

    init(model: PipaKitModel, sampleRate: Double) {
        self.model = model
        self.sampleRate = sampleRate
        self.masterGain = 0.5

        var built: [[PipaKitVoice]] = []
        built.reserveCapacity(Self.stringCount)
        var resonatorList: [SympatheticString] = []
        resonatorList.reserveCapacity(Self.stringCount)
        for string in 0..<Self.stringCount {
            var perString: [PipaKitVoice] = []
            perString.reserveCapacity(Self.fretCount)
            for fret in 0..<Self.fretCount {
                perString.append(model.makeVoice(appString: string, fret: fret, sampleRate: sampleRate))
            }
            built.append(perString)
            let target = PipaTuning.frequency(string: string, fret: 0)
            resonatorList.append(SympatheticString(
                frequency: target, sampleRate: sampleRate,
                decayTime: PipaSynth.stringDecayTime[string]))
        }
        self.voices = built
        self.activeFret = [Int](repeating: 0, count: Self.stringCount)
        self.resonators = resonatorList
    }

    // MARK: - Playing

    func pluck(string: Int, fret: Int, velocity: Double = 0.85, position: Double = 0.5) {
        guard voices.indices.contains(string) else { return }
        diagnosticPluckCount += 1
        let clampedFret = max(0, min(fret, Self.fretCount - 1))

        // The optional recorded stopped notes still sit above the model where
        // one exists; the model handles every other position itself.
        if usesRecordedFrettedNotes,
           let recorded = recordedPosition(for: clampedFret),
           let player = recordedPlayer {
            let ratio = recordedPitchRatio(string: string, fret: clampedFret, position: recorded)
            if player.pluck(string: string, position: recorded, velocity: velocity,
                            pitchRatio: ratio) {
                exciteOthers(string: string, velocity: velocity)
                return
            }
        }

        let previous = activeFret[string]
        if previous != clampedFret {
            // Restarting on a new fret behaves like the old per-string voice:
            // the previous note stops, the new recipe starts from frame zero.
            voices[string][previous].silence()
            activeFret[string] = clampedFret
        }
        voices[string][clampedFret].start(velocity: velocity, position: position, tilt: tilt)
        exciteOthers(string: string, velocity: velocity)
    }

    /// The recorded position a fret lands on, if any. A recording covers
    /// within `recordedCoverage` semitones of its anchor.
    private func recordedPosition(for fret: Int) -> PipaRecordedNotes.Position? {
        guard fret > 0 else { return nil }
        var best: (position: PipaRecordedNotes.Position, distance: Int)?
        for anchor in Self.recordedAnchors {
            let distance = abs(anchor.fret - fret)
            guard distance <= anchor.coverage else { continue }
            if best == nil || distance < best!.distance {
                best = (anchor.position, distance)
            }
        }
        return best?.position
    }

    private func recordedPitchRatio(string: Int, fret: Int, position: PipaRecordedNotes.Position) -> Double {
        guard let notes = recordedNotes,
              let note = notes.note(string: string, position: position),
              note.frequency > 0 else { return 1.0 }
        let target = PipaTuning.frequency(string: string, fret: fret)
        guard target > 0 else { return 1.0 }
        return target / note.frequency
    }

    /// Take the recorded stopped notes, which were read elsewhere.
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
        let open = model.openFrequency(appString: string)
        guard open > 0 else { return }
        let active = activeFret[string]
        voices[string][active].retune(shift: frequency / open)
    }

    func damp(string: Int) {
        guard voices.indices.contains(string) else { return }
        let active = activeFret[string]
        voices[string][active].damp()
        resonators[string].damp()
    }

    func dampAll() {
        for string in 0..<Self.stringCount {
            let active = activeFret[string]
            voices[string][active].damp()
            resonators[string].damp()
        }
        recordedPlayer?.dampAll()
    }

    /// The brightness control becomes a spectral tilt around 1 kHz. The 2.0.0
    /// fit is the neutral point; a note already ringing keeps the tone it was
    /// struck with.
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
        for string in 0..<Self.stringCount {
            let active = activeFret[string]
            let frame = voices[string][active].renderSample()
            left += frame.left
            right += frame.right
            let sympathetic = resonators[string].renderSample()
            left += sympathetic
            right += sympathetic
        }
        if let recordedPlayer {
            let frame = recordedPlayer.renderFrame()
            left += frame.left
            right += frame.right
        }
        return PipaFrame(left: left * masterGain, right: right * masterGain)
    }
}
