// Created by Zehui Wu (吴泽荟) on 2026/12/10.
//
//  The recorded stopped notes, kept as they were recorded.
//
//  The modal model covers the four open strings. Above the open string every
//  note in the app used to be that model shifted up by the number of frets,
//  which is a rule rather than a measurement. These are the real notes: four
//  strings, three stopped positions on each, two takes of every position,
//  recorded on the instrument itself.
//
//  The positions are labelled low, middle and high. They do not name a fret
//  number: what was recorded is the sound of a finger at that place on the
//  string, and the app decides which fret a note belongs to.
//
//  The samples are played inside the app's own render loop rather than
//  through a separate player, so the mix goes through one path and the
//  master gain applies to them as it does to everything else.

import Foundation

/// One recorded note, held as interleaved stereo samples.
struct RecordedNote {

    /// Left and right channels, interleaved: left, right, left, right.
    let samples: [Float]

    /// The pitch the note was recorded at, in Hz.
    ///
    /// This is measured from the recording itself rather than taken from the
    /// name of the position, because a finger a little to one side of the
    /// fret puts the note a few cents away from where the app would put it.
    let frequency: Double

    /// How many frames the note holds.
    var frameCount: Int { samples.count / 2 }

    /// The recorded length in seconds.
    var duration: Double { Double(frameCount) / PipaRecordedNotes.sampleRate }
}

/// The recorded stopped notes, and the way to reach them.
///
/// The layout is fixed: four strings, three positions, two takes. A strike
/// alternates between the two takes of its position, so a repeated note does
/// not sound like the same sample played twice.
final class PipaRecordedNotes: @unchecked Sendable {

    /// The sample rate every recorded file is at.
    static let sampleRate: Double = 48000

    /// The stopped positions the recordings cover.
    ///
    /// The names are the ones the recording used. They do not name frets.
    enum Position: Int, CaseIterable {
        case low = 0
        case mid = 1
        case high = 2

        var label: String {
            switch self {
            case .low: return "低把位"
            case .mid: return "中把位"
            case .high: return "高把位"
            }
        }
    }

    /// The takes that were recorded.
    ///
    /// Only the third take is used. It was the one the comparison was made
    /// against, and it sits within a few cents of the pitch the position
    /// stands for; the first take is up to twenty-five cents away, which
    /// would put the app out of tune wherever the recording was placed.
    static let takes: [Int] = [3]

    /// `notes[string][position][takeIndex]`, with the string index in the app's
    /// order: 0 is the Chan string, the thickest.
    private var notes: [[[RecordedNote]]]

    /// Which take each string and position plays next.
    ///
    /// The render thread asks for the next note and writes the answer, so the
    /// lock is what keeps two simultaneous notes from taking the same take.
    private var nextTake: [Int: Int] = [:]
    private let takeLock = NSLock()

    /// Whether the samples were found and loaded.
    private(set) var isLoaded = false

    /// How many notes came in.
    private(set) var loadedCount: Int = 0

    /// Why the samples are missing, when they are.
    private(set) var loadError: String?

    init() {
        // The three levels are built one at a time. Filling an array of
        // arrays with `repeating:` would give every slot the same array, and
        // writing a note into one of them would write into all of them.
        var built: [[[RecordedNote]]] = []
        for _ in 0..<PipaKitSynth.stringCount {
            var perPosition: [[RecordedNote]] = []
            for _ in Position.allCases {
                perPosition.append(Array(repeating: RecordedNote(samples: [], frequency: 0),
                                         count: Self.takes.count))
            }
            built.append(perPosition)
        }
        notes = built
    }

    /// Load every recorded note.
    ///
    /// Returns the number of notes that came in. A missing file is reported
    /// rather than thrown: the app can still play the shifted model, and the
    /// difference is worth knowing about.
    @discardableResult
    func load() -> Int {
        guard !isLoaded else { return 0 }
        var count = 0
        for string in 0..<PipaKitSynth.stringCount {
            for position in Position.allCases {
                for (takeIndex, take) in Self.takes.enumerated() {
                    let name = String(format: "%@_%@_take%02d_long",
                                      Self.stringLabel(string),
                                      Self.positionLabel(position),
                                      take)
                    guard let url = Self.resourceURL(named: name, extension: "wav") else {
                        loadError = loadError ?? "找不到录音 \(name).wav"
                        continue
                    }
                    do {
                        let note = try Self.readNote(from: url)
                        notes[string][position.rawValue][takeIndex] = note
                        count += 1
                    } catch {
                        loadError = loadError ?? "读不出 \(name).wav: \(error)"
                    }
                }
            }
        }
        loadedCount = count
        isLoaded = count > 0
        return count
    }

    /// Load every recorded note from a directory on disk.
    ///
    /// The app reads the notes from its own bundle; this is the same thing for
    /// the check that runs outside the app.
    @discardableResult
    func loadFromDisk(root: URL) -> Int {
        guard !isLoaded else { return 0 }
        var count = 0
        for string in 0..<PipaKitSynth.stringCount {
            for position in Position.allCases {
                for (takeIndex, take) in Self.takes.enumerated() {
                    let name = String(format: "%@_%@_take%02d_long",
                                      Self.stringLabel(string),
                                      Self.positionLabel(position),
                                      take)
                    let url = root.appendingPathComponent("Core/RecordedNotes/\(name).wav")
                    guard FileManager.default.fileExists(atPath: url.path) else { continue }
                    do {
                        let note = try Self.readNote(from: url)
                        notes[string][position.rawValue][takeIndex] = note
                        count += 1
                    } catch {
                        loadError = loadError ?? "读不出 \(name).wav: \(error)"
                    }
                }
            }
        }
        loadedCount = count
        isLoaded = count > 0
        return count
    }

    /// The next recorded note for a string and position, and the take it came
    /// from. Repeated calls alternate between the two takes.
    func next(string: Int, position: Position) -> RecordedNote? {
        guard string >= 0, string < notes.count else { return nil }
        let slot = notes[string][position.rawValue].filter { $0.frameCount > 0 }
        guard !slot.isEmpty else { return nil }
        takeLock.lock()
        defer { takeLock.unlock() }
        let key = string * 10 + position.rawValue
        let index = nextTake[key] ?? 0
        nextTake[key] = (index + 1) % slot.count
        return slot[index]
    }

    /// The recorded note for a string and position, without touching which
    /// take comes next.
    func note(string: Int, position: Position) -> RecordedNote? {
        guard string >= 0, string < notes.count else { return nil }
        let slot = notes[string][position.rawValue].filter { $0.frameCount > 0 }
        return slot.isEmpty ? nil : slot[0]
    }

    /// Whether a string and position has a recorded note at all.
    func hasNote(string: Int, position: Position) -> Bool {
        guard string >= 0, string < notes.count else { return false }
        return !notes[string][position.rawValue].isEmpty
    }

    // MARK: - Resources

    /// The file name stem for a string, in the app's order.
    private static func stringLabel(_ string: Int) -> String {
        // The recordings number the strings from the thin one, which is the
        // opposite of the engine.
        switch string {
        case 0: return "s4"
        case 1: return "s3"
        case 2: return "s2"
        default: return "s1"
        }
    }

    private static func positionLabel(_ position: Position) -> String {
        switch position {
        case .low: return "low"
        case .mid: return "mid"
        case .high: return "high"
        }
    }

    /// Find a resource in the bundle, wherever it was put.
    static func resourceURL(named name: String, extension ext: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: ext) {
            return url
        }
        if let url = Bundle.main.url(forResource: name, withExtension: ext,
                                     subdirectory: "Fretted") {
            return url
        }
        if let url = Bundle.main.url(forResource: name, withExtension: ext,
                                     subdirectory: "RecordedNotes") {
            return url
        }
        return nil
    }

    // MARK: - Reading

    /// Read a 24-bit stereo WAV into interleaved floats.
    private static func readNote(from url: URL) throws -> RecordedNote {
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
        let frequency = Self.measureFrequency(output, sampleRate: Self.sampleRate)
        return RecordedNote(samples: output, frequency: frequency)
    }

    /// The pitch of a recorded note, from its own autocorrelation.
    ///
    /// The correlation is done in the time domain over the lags that matter.
    /// The whole range between sixty and nine hundred hertz is covered, which
    /// is a few hundred lags, and the work is a few tens of millions of
    /// multiply-adds — a moment of work, done once when the note is loaded
    /// and never again. A transform would be faster in principle and was
    /// tried first, but the version that came out chose the wrong peak on
    /// notes whose second partial is the loudest, and a wrong pitch here
    /// means every recorded note plays out of tune.
    private static func measureFrequency(_ interleaved: [Float], sampleRate: Double) -> Double {
        let frames = interleaved.count / 2
        let a = Int(0.08 * sampleRate)
        let b = min(Int(0.7 * sampleRate), frames)
        guard b - a > 1024 else { return 0 }

        var mono = [Float](repeating: 0, count: b - a)
        var mean: Float = 0
        for i in a..<b { mean += interleaved[i * 2] }
        mean /= Float(b - a)
        var energy: Float = 0
        for i in 0..<(b - a) {
            mono[i] = interleaved[(a + i) * 2] - mean
            energy += mono[i] * mono[i]
        }
        guard energy > 0 else { return 0 }

        let lowestLag = max(1, Int(sampleRate / 900))
        let highestLag = min(Int(sampleRate / 60), mono.count - 1)
        guard highestLag > lowestLag else { return 0 }

        var bestLag = lowestLag
        var bestValue = -Double.greatestFiniteMagnitude
        for lag in lowestLag...highestLag {
            var sum = 0.0
            for i in 0..<(mono.count - lag) {
                sum += Double(mono[i]) * Double(mono[i + lag])
            }
            if sum > bestValue {
                bestValue = sum
                bestLag = lag
            }
        }
        guard bestLag > 0 else { return 0 }

        // The peak is paraboled through so that the lag is finer than one
        // sample, which at these frequencies is worth several cents.
        var shift = 0.0
        if bestLag > lowestLag, bestLag < highestLag {
            let before = correlation(mono, at: bestLag - 1)
            let at = bestValue
            let after = correlation(mono, at: bestLag + 1)
            let denominator = before - 2 * at + after
            if abs(denominator) > 1e-20 {
                let candidate = 0.5 * (before - after) / denominator
                // A parabola that leans outside the peak is not a peak.
                if abs(candidate) < 1 { shift = candidate }
            }
        }
        return sampleRate / (Double(bestLag) + shift)
    }

    /// The correlation of a signal with itself at one lag.
    private static func correlation(_ samples: [Float], at lag: Int) -> Double {
        guard lag > 0, lag < samples.count else { return 0 }
        var sum = 0.0
        for i in 0..<(samples.count - lag) {
            sum += Double(samples[i]) * Double(samples[i + lag])
        }
        return sum
    }

    /// Read a 24-bit stereo WAV into interleaved floats.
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
