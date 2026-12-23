// Created by Zehui Wu (吴泽荟) on 2026/12/10.
//
//  The recorded notes played for each fret, taken from the stage-3 session.
//
//  Stage 3 (ZOOM0041-0046) recorded the real instrument at eleven frets on
//  every string, three takes each. One take per position was selected for
//  pitch and tail noise, cleaned of mains hum and tail hiss, cut to 4.3 s,
//  and levelled to the 2.0.0 model at the same position. The app only has to
//  read those files and play them; no filtering happens on launch.
//
//  Each fret in the app maps to the nearest recorded fret, at most two
//  semitones away. Pitch is brought onto the app's note name with a small
//  playback-rate correction, so a note never stretches more than a few
//  percent and neighbouring frets keep the same timbre.

import Foundation

/// One recorded note, held as interleaved stereo samples.
struct RecordedNote {

    /// Left and right channels, interleaved: left, right, left, right.
    let samples: [Float]

    /// The pitch the note was recorded at, in Hz, measured from the samples.
    let frequency: Double

    /// How many frames the note holds.
    var frameCount: Int { samples.count / 2 }

    /// The recorded length in seconds.
    var duration: Double { Double(frameCount) / PipaRecordedNotes.sampleRate }
}

/// The stage-3 recorded notes, indexed by string and fret.
///
/// The notes are reached from the render thread, so every lookup is a plain
/// array read: no allocation and no lock on the audio path.
final class PipaRecordedNotes: @unchecked Sendable {

    /// The sample rate every recorded file is at.
    static let sampleRate: Double = 48000

    /// The eleven frets that were recorded on every string:
    /// open, xiang 5, pin 1/3/6/9/12/15/18/21/24.
    static let frets: [Int] = [0, 5, 7, 9, 12, 15, 18, 21, 24, 27, 30]

    /// `notes[string][fret]`, with the string index in the app's order:
    /// 0 is Chan (thickest), 3 is Zi (thinnest).
    private var notes: [[RecordedNote?]]

    private(set) var isLoaded = false
    private(set) var loadedCount: Int = 0
    private(set) var loadError: String?

    init() {
        notes = (0..<PipaKitSynth.stringCount).map { _ in
            Array(repeating: nil, count: PipaKitModel.fretsPerString)
        }
    }

    /// Load every recorded note from the app bundle.
    @discardableResult
    func load() -> Int {
        guard !isLoaded else { return 0 }
        var count = 0
        for string in 0..<PipaKitSynth.stringCount {
            for fret in Self.frets {
                let name = Self.fileName(string: string, fret: fret)
                guard let url = Self.resourceURL(named: name) else {
                    loadError = loadError ?? "找不到录音 \(name).wav"
                    continue
                }
                do {
                    notes[string][fret] = try Self.readNote(
                        from: url,
                        expected: PipaTuning.frequency(string: string, fret: fret))
                    count += 1
                } catch {
                    loadError = loadError ?? "读不出 \(name).wav: \(error)"
                }
            }
        }
        loadedCount = count
        isLoaded = count > 0
        return count
    }

    /// Load every recorded note from a directory on disk, for command-line checks.
    @discardableResult
    func loadFromDisk(root: URL) -> Int {
        guard !isLoaded else { return 0 }
        var count = 0
        for string in 0..<PipaKitSynth.stringCount {
            for fret in Self.frets {
                let name = Self.fileName(string: string, fret: fret)
                let url = root.appendingPathComponent("Core/RecordedNotes/\(name).wav")
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                do {
                    notes[string][fret] = try Self.readNote(
                        from: url,
                        expected: PipaTuning.frequency(string: string, fret: fret))
                    count += 1
                } catch {
                    loadError = loadError ?? "读不出 \(name).wav: \(error)"
                }
            }
        }
        loadedCount = count
        isLoaded = count > 0
        return count
    }

    /// The recorded note at an exact recorded fret, if any.
    func note(string: Int, fret: Int) -> RecordedNote? {
        guard notes.indices.contains(string),
              notes[string].indices.contains(fret) else { return nil }
        guard let note = notes[string][fret], note.frameCount > 0 else { return nil }
        return note
    }

    /// The recorded fret nearest a requested fret.
    static func nearestFret(for fret: Int) -> Int {
        var best = frets[0]
        var distance = Int.max
        for candidate in frets {
            let d = abs(candidate - fret)
            if d < distance {
                distance = d
                best = candidate
            }
        }
        return best
    }

    // MARK: - Resources

    /// The file name stem for a string and fret, in the app's order.
    private static func fileName(string: Int, fret: Int) -> String {
        // The recordings number the strings from the thin one, the opposite
        // of the engine's order.
        let label: String
        switch string {
        case 0: label = "s4"
        case 1: label = "s3"
        case 2: label = "s2"
        default: label = "s1"
        }
        return String(format: "%@_f%02d", label, fret)
    }

    static func resourceURL(named name: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: "wav") {
            return url
        }
        if let url = Bundle.main.url(forResource: name, withExtension: "wav",
                                     subdirectory: "RecordedNotes") {
            return url
        }
        return nil
    }

    // MARK: - Reading

    /// Read a PCM WAV into interleaved floats and measure its pitch.
    private static func readNote(from url: URL, expected: Double) throws -> RecordedNote {
        let data = try Data(contentsOf: url)
        guard data.count > 44 else { throw NoteError.fileTooShort }

        var offset = 12
        var format: UInt16 = 0
        var channels: UInt16 = 0
        var sampleRate: UInt32 = 0
        var bitsPerSample: UInt16 = 0
        var dataRange: Range<Int>?

        while offset + 8 <= data.count {
            let id = String(decoding: data[offset..<(offset + 4)], as: UTF8.self)
            let size = Int(readUInt32(data, offset + 4))
            let bodyStart = offset + 8
            if id == "fmt " {
                format = readUInt16(data, bodyStart)
                channels = readUInt16(data, bodyStart + 2)
                sampleRate = readUInt32(data, bodyStart + 4)
                bitsPerSample = readUInt16(data, bodyStart + 14)
            } else if id == "data" {
                dataRange = bodyStart..<(bodyStart + size)
            }
            offset = bodyStart + size + (size % 2)
        }

        guard let range = dataRange, channels >= 1, bitsPerSample > 0 else {
            throw NoteError.missingChunks
        }
        guard range.upperBound <= data.count else { throw NoteError.truncatedData }
        guard sampleRate == UInt32(Self.sampleRate) else {
            throw NoteError.wrongSampleRate(Int(sampleRate))
        }

        let bytesPerSample = Int(bitsPerSample) / 8
        let frameCount = range.count / (bytesPerSample * Int(channels))
        var output = [Float](repeating: 0, count: frameCount * Int(channels))

        for frame in 0..<frameCount {
            for channel in 0..<Int(channels) {
                let base = range.lowerBound + (frame * Int(channels) + channel) * bytesPerSample
                output[frame * Int(channels) + channel] = decode(data, base, bits: Int(bitsPerSample),
                                                                 format: format)
            }
        }
        let frequency = measureFrequency(output, sampleRate: Self.sampleRate, expected: expected)
        return RecordedNote(samples: output, frequency: frequency)
    }

    /// The pitch of a recorded note, measured near the fret it was taken at.
    ///
    /// The lag search is limited to within three semitones of the expected
    /// pitch. On high frets the second period of a wave can correlate almost
    /// as strongly as the first, and an unbounded search picks it and reports
    /// an octave too low; knowing which fret a file belongs to removes that
    /// ambiguity while still measuring the real pitch of the take.
    private static func measureFrequency(_ interleaved: [Float], sampleRate: Double,
                                         expected: Double) -> Double {
        let frames = interleaved.count / 2
        let a = Int(0.08 * sampleRate)
        let b = min(Int(0.7 * sampleRate), frames)
        guard b - a > 1024, expected > 0 else { return expected }

        var mono = [Float](repeating: 0, count: b - a)
        var mean: Float = 0
        for i in a..<b { mean += interleaved[i * 2] }
        mean /= Float(b - a)
        var energy: Float = 0
        for i in 0..<(b - a) {
            mono[i] = interleaved[(a + i) * 2] - mean
            energy += mono[i] * mono[i]
        }
        guard energy > 0 else { return expected }

        let lowestLag = max(1, Int(sampleRate / (expected * pow(2, 3.0 / 12.0))))
        let highestLag = min(Int(sampleRate / (expected * pow(2, -3.0 / 12.0))), mono.count - 1)
        guard highestLag > lowestLag else { return expected }

        var bestLag = lowestLag
        var bestValue = -Double.greatestFiniteMagnitude
        for lag in lowestLag...highestLag {
            let sum = correlation(mono, at: lag)
            if sum > bestValue {
                bestValue = sum
                bestLag = lag
            }
        }
        guard bestLag > 0 else { return expected }

        var shift = 0.0
        if bestLag > lowestLag, bestLag < highestLag {
            let before = correlation(mono, at: bestLag - 1)
            let after = correlation(mono, at: bestLag + 1)
            let denominator = before - 2 * bestValue + after
            if abs(denominator) > 1e-20 {
                let candidate = 0.5 * (before - after) / denominator
                if abs(candidate) < 1 { shift = candidate }
            }
        }
        return sampleRate / (Double(bestLag) + shift)
    }

    private static func correlation(_ samples: [Float], at lag: Int) -> Double {
        guard lag > 0, lag < samples.count else { return 0 }
        var sum = 0.0
        for i in 0..<(samples.count - lag) {
            sum += Double(samples[i]) * Double(samples[i + lag])
        }
        return sum
    }

    private static func decode(_ data: Data, _ offset: Int, bits: Int, format: UInt16) -> Float {
        if format == 3 && bits == 32 {
            return Float(bitPattern: readUInt32(data, offset))
        }
        switch bits {
        case 16:
            let raw = UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
            let signed = raw >= 0x8000 ? Int32(raw) - 0x10000 : Int32(raw)
            return Float(signed) / 32768.0
        case 24:
            let raw = UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8) | (UInt32(data[offset + 2]) << 16)
            let signed = raw >= 0x800000 ? Int32(raw) - 0x1000000 : Int32(raw)
            return Float(signed) / 8_388_608.0
        case 32:
            let raw = readUInt32(data, offset)
            let signed = raw >= 0x80000000 ? Int64(raw) - 0x100000000 : Int64(raw)
            return Float(signed) / 2_147_483_648.0
        default:
            return 0
        }
    }

    private static func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
    }

    enum NoteError: Error, CustomStringConvertible {
        case fileTooShort
        case missingChunks
        case truncatedData
        case wrongSampleRate(Int)

        var description: String {
            switch self {
            case .fileTooShort: return "文件过短"
            case .missingChunks: return "缺少 fmt 或 data 块"
            case .truncatedData: return "data 块被截断"
            case .wrongSampleRate(let rate): return "采样率是 \(rate)，不是 48000"
            }
        }
    }
}
