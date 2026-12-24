// Created by Zehui Wu (吴泽荟) on 2026/12/20.

import Foundation

/// The ElectricPipaKit 2.0.0 modal model (128 fitted notes) plus the final6
/// attack layer, packaged for the app's own audio engine.
///
/// Ported from the ElectricPipaKit 2.0.0 `PipaModel.swift` (2026/12/18): 44
/// measured anchors, 80 interpolated and 4 extrapolated positions drive 128
/// independent sinusoidal recipes (`clean.json`, 24 oscillators per note in
/// the common case). The kit's own player addresses one note by string and
/// fret; the app owns the audio graph, so the model is loaded here once and
/// its voices are started on the render thread.
///
/// Every one of the 128 notes carries a 3 s mono final6 residual layer, so
/// the fitted 2.0.0 voice never lacks a pick transient. The 44 measured
/// anchors store residuals extracted from the stage-3 recordings with the
/// fixed-parameter final6 chain: 20% peak onset, 50 ms / 25 ms segmented
/// least squares, 2.85 s fade, resampled onto the fitted note pitch. The five
/// anchors whose steady state sits near the noise floor use the same adjacent
/// healthy donors as `clean_substitute.py`, namely s1/s2/s3/s4 pin21 and
/// s3 pin09. The other 84 notes interpolate the two adjacent measured
/// residuals on the same string, pitch-aligned to the target fret and scaled
/// by the final6 calibration against that note's fitted steady-state RMS.
///
/// Voice numbering: the app indexes strings from the thickest (0, Chan) to
/// the thinnest (3, Zi); the kit numbers them the other way round (first is
/// the thinnest). Everything crossing that boundary goes through
/// `note(appString:fret:)`.
struct PipaKitModel {

    /// One oscillator recipe in the 2.0.0 parameter pack. `frames` are
    /// reference frames at 48 kHz and `levels` the piecewise-linear amplitude
    /// at each breakpoint.
    struct Mode {
        let hz: Double
        let phase: Double
        let frames: [Int]
        let levels: [Double]
    }

    /// The final6 residual layer of one measured anchor, stored as normalized
    /// little-endian Int16 plus the scale back into the raw 2.0.0 voice domain.
    struct AttackLayer {
        let samples: [Int16]
        let scale: Double
        /// Where the layer came from, for inspection and documentation.
        let source: String
        let donor: Bool
        let sourceF0: Double
        let modelF0: Double
        let ratio: Double
    }

    struct Note {
        let gain: Double
        let modes: [Mode]
        let attack: AttackLayer?
    }

    /// Reference sampling rate of `clean.json`, of the envelope frame indices
    /// and of the stored attack layers.
    static let sourceSampleRate = 48_000.0
    static let fretsPerString = 32
    static let expectedNoteCount = 128
    static let expectedAttackAnchors = 128
    static let attackFrameCount = 144_000

    /// Kit order: 4 strings (s1 thinnest .. s4 thickest) x 32 frets.
    let notes: [Note]
    let attackAnchorCount: Int

    // MARK: - Decoding

    private struct CleanFileNote: Decodable {
        let gain: Double
        let modes: [CleanFileMode]
    }

    private struct CleanFileMode: Decodable {
        let hz: Double
        let phase: Double
        let frames: [Int]
        let levels: [Double]
    }

    private struct AttackFile: Decodable {
        let format: String
        let sampleRate: Int
        let frameCount: Int
        let encoding: String
        let kitCleanSha256: String
        let notes: [String: [String: AttackEntry]]
    }

    private struct AttackEntry: Decodable {
        let pos: String
        let offsetFrames: Int
        let frames: Int
        let scale: Double
        let source: String
        let donor: Bool
        let sourceF0: Double
        let modelF0: Double
        let ratio: Double
    }

    enum LoadError: Error, CustomStringConvertible {
        case missing(String)
        case invalid(String)

        var description: String {
            switch self {
            case .missing(let name): return "音色资源缺失：\(name)"
            case .invalid(let reason): return "音色资源不可用：\(reason)"
            }
        }
    }

    /// Load `clean.json` and the final6 attack layer.
    /// - Parameters:
    ///   - directory: folder holding `clean.json`, `attack.json` and
    ///     `attack-residuals.bin`. Nil means the app bundle (files copied flat
    ///     into it, or under a `KitResources` subfolder).
    ///   - sampleRate: retained for call-site compatibility; the model stores
    ///     the 48 kHz parameter pack and each voice adapts to the actual rate.
    static func load(from directory: URL? = nil, sampleRate: Double = sourceSampleRate) throws -> PipaKitModel {
        guard sampleRate > 0, sampleRate.isFinite else {
            throw LoadError.invalid("采样率 \(sampleRate)")
        }
        let cleanURL = try locate("clean", withExtension: "json", in: directory)
        let attackURL = try locate("attack", withExtension: "json", in: directory)
        let attackBinURL = try locate("attack-residuals", withExtension: "bin", in: directory)

        let decoder = JSONDecoder()
        let rawNotes: [CleanFileNote]
        do {
            rawNotes = try decoder.decode([CleanFileNote].self, from: Data(contentsOf: cleanURL))
        } catch {
            throw LoadError.invalid("clean.json 解析失败：\(error)")
        }
        guard rawNotes.count == expectedNoteCount else {
            throw LoadError.invalid("clean.json 音数 \(rawNotes.count)，应为 \(expectedNoteCount)")
        }

        let attackFile: AttackFile
        do {
            attackFile = try decoder.decode(AttackFile.self, from: Data(contentsOf: attackURL))
        } catch {
            throw LoadError.invalid("attack.json 解析失败：\(error)")
        }
        guard attackFile.format == "final6-attack-v1",
              attackFile.sampleRate == Int(sourceSampleRate),
              attackFile.frameCount == attackFrameCount,
              attackFile.encoding == "int16le" else {
            throw LoadError.invalid("attack.json 格式不是 final6-attack-v1 / 48 kHz / 3 s")
        }
        let binData: Data
        do {
            binData = try Data(contentsOf: attackBinURL)
        } catch {
            throw LoadError.missing(attackBinURL.lastPathComponent)
        }
        let expectedBytes = expectedAttackAnchors * attackFrameCount * MemoryLayout<Int16>.size
        guard binData.count == expectedBytes else {
            throw LoadError.invalid("attack-residuals.bin 大小 \(binData.count) B，应为 \(expectedBytes) B")
        }

        // Build the attack map by kit-order note index.
        var attackByIndex: [Int: AttackLayer] = [:]
        let tagToKitString = ["s1": 0, "s2": 1, "s3": 2, "s4": 3]
        for (tag, entries) in attackFile.notes {
            guard let kitString = tagToKitString[tag] else {
                throw LoadError.invalid("attack.json 未知弦号 \(tag)")
            }
            for (fretText, entry) in entries {
                guard let fret = Int(fretText), (0..<fretsPerString).contains(fret) else {
                    throw LoadError.invalid("attack.json 音位越界 \(tag) \(fretText)")
                }
                guard entry.frames == attackFrameCount,
                      entry.offsetFrames >= 0,
                      entry.offsetFrames + entry.frames <= expectedAttackAnchors * attackFrameCount,
                      entry.scale.isFinite, entry.scale > 0 else {
                    throw LoadError.invalid("attack.json 条目越界 \(tag) \(fretText)")
                }
                let byteOffset = entry.offsetFrames * MemoryLayout<Int16>.size
                let byteCount = entry.frames * MemoryLayout<Int16>.size
                var samples = [Int16](repeating: 0, count: entry.frames)
                binData.withUnsafeBytes { raw in
                    let base = raw.baseAddress!.advanced(by: byteOffset)
                    samples.withUnsafeMutableBytes { destination in
                        destination.copyMemory(from: UnsafeRawBufferPointer(start: base, count: byteCount))
                    }
                }
                // The stored file is little endian; make that explicit so the
                // loader stays correct if it ever runs on a big-endian host.
                if Int16(littleEndian: 1) != 1 {
                    for index in samples.indices { samples[index] = Int16(littleEndian: samples[index]) }
                }
                // The take's mains hum sits in this residual too. Strip it
                // once at load time, off the audio thread; the peak scale
                // stays valid because the hum is small relative to the peak.
                let cleanSamples = PipaHumFilter.removeHum(samples)
                let index = kitString * fretsPerString + fret
                attackByIndex[index] = AttackLayer(samples: cleanSamples, scale: entry.scale,
                                                   source: entry.source, donor: entry.donor,
                                                   sourceF0: entry.sourceF0,
                                                   modelF0: entry.modelF0, ratio: entry.ratio)
            }
        }
        guard attackByIndex.count == expectedAttackAnchors else {
            throw LoadError.invalid("attack.json 只有 \(attackByIndex.count) 个锚点，应为 \(expectedAttackAnchors)")
        }

        var notes: [Note] = []
        notes.reserveCapacity(rawNotes.count)
        for (index, raw) in rawNotes.enumerated() {
            guard raw.gain.isFinite, raw.gain > 0, !raw.modes.isEmpty else {
                throw LoadError.invalid("第 \(index) 条参数越界")
            }
            var modes: [Mode] = []
            modes.reserveCapacity(raw.modes.count)
            for mode in raw.modes {
                guard mode.hz.isFinite, mode.hz > 0, mode.hz < sourceSampleRate / 2,
                      mode.phase.isFinite,
                      mode.frames.count == mode.levels.count,
                      mode.frames.first == 0,
                      mode.levels.allSatisfy({ $0.isFinite }),
                      zip(mode.frames, mode.frames.dropFirst()).allSatisfy({ $0 < $1 }) else {
                    throw LoadError.invalid("第 \(index) 条含非法振荡器包络")
                }
                modes.append(Mode(hz: mode.hz, phase: mode.phase,
                                  frames: mode.frames, levels: mode.levels))
            }
            notes.append(Note(gain: raw.gain, modes: modes, attack: attackByIndex[index]))
        }
        return PipaKitModel(notes: notes, attackAnchorCount: attackByIndex.count,
                            cleanSHA256: attackFile.kitCleanSha256)
    }

    /// SHA-256 of the bundled `clean.json`, as recorded in `attack.json`.
    let cleanSHA256: String

    private init(notes: [Note], attackAnchorCount: Int, cleanSHA256: String) {
        self.notes = notes
        self.attackAnchorCount = attackAnchorCount
        self.cleanSHA256 = cleanSHA256
    }

    /// Loader lookup: explicit folder, bundle root, or the KitResources subfolder.
    private static func locate(_ name: String, withExtension suffix: String?, in directory: URL?) throws -> URL {
        let fileManager = FileManager.default
        if let directory {
            let candidate = directory.appendingPathComponent(suffix.map { "\(name).\($0)" } ?? name)
            guard fileManager.fileExists(atPath: candidate.path) else { throw LoadError.missing(candidate.path) }
            return candidate
        }
        if let url = Bundle.main.url(forResource: name, withExtension: suffix) { return url }
        if let url = Bundle.main.url(forResource: name, withExtension: suffix, subdirectory: "KitResources") {
            return url
        }
        throw LoadError.missing(suffix.map { "\(name).\($0)" } ?? name)
    }

    // MARK: - Addressing

    /// Note for one app string and fret.
    /// - Parameters:
    /// - string: app index, 0 is the Chan string (thickest, kit s4), 3 is the Zi string (kit s1).
    ///   - fret: 0 open string, 0...31.
    func note(appString: Int, fret: Int) -> Note {
        let clampedString = min(max(appString, 0), 3)
        let clampedFret = min(max(fret, 0), Self.fretsPerString - 1)
        let kitString = 3 - clampedString
        return notes[kitString * Self.fretsPerString + clampedFret]
    }

    /// Open-string frequency of an app string in the 2.0.0 fit (220 / 164.814 /
    /// 146.832 / 110 Hz for Zi, Zhong, Lao, Chan).
    func openFrequency(appString: Int) -> Double {
        note(appString: appString, fret: 0).modes[0].hz
    }

    /// Build one voice. The app pre-builds every voice outside the render
    /// thread and only starts them inside the callback.
    func makeVoice(appString: Int, fret: Int, sampleRate: Double) -> PipaKitVoice {
        PipaKitVoice(note: note(appString: appString, fret: fret), sampleRate: sampleRate)
    }
}
