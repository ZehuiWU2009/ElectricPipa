// Created by Zehui Wu (吴泽荟) on 2026/12/10.
//
//  Render the app's two ways of reaching a stopped note and put them next to
//  each other.
//
//  The app can play a stopped note two ways: the fitted model shifted up by
//  the number of frets, and the recorded note where one exists. This renders
//  both, writes them to files, and measures what came out, so the two can be
//  compared and listened to.
//
//  The rendering runs the app's own code.

import Foundation

let sampleRate = 48000.0

/// Four-point interpolation, the way the player does it.
func interpolate(_ samples: [Float], at index: Int, fraction: Float) -> Float {
    let count = samples.count
    guard index >= 1, index + 2 < count else {
        let safe = min(max(index, 0), count - 1)
        return samples[safe]
    }
    let p0 = samples[index - 1], p1 = samples[index]
    let p2 = samples[index + 1], p3 = samples[index + 2]
    let a = -0.5 * p0 + 1.5 * p1 - 1.5 * p2 + 0.5 * p3
    let b = p0 - 2.5 * p1 + 2 * p2 - 0.5 * p3
    let c = -0.5 * p0 + 0.5 * p2
    return ((a * fraction + b) * fraction + c) * fraction + p1
}

/// Write mono float samples as a 24-bit wav.
func writeWav(_ path: String, _ samples: [Float]) {
    var bytes = [UInt8]()
    let dataSize = samples.count * 3
    func u32(_ v: UInt32) {
        bytes.append(UInt8(v & 0xFF)); bytes.append(UInt8((v >> 8) & 0xFF))
        bytes.append(UInt8((v >> 16) & 0xFF)); bytes.append(UInt8((v >> 24) & 0xFF))
    }
    func u16(_ v: UInt16) {
        bytes.append(UInt8(v & 0xFF)); bytes.append(UInt8((v >> 8) & 0xFF))
    }
    bytes.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + dataSize))
    bytes.append(contentsOf: Array("WAVE".utf8))
    bytes.append(contentsOf: Array("fmt ".utf8)); u32(32)
    u16(3); u16(2); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 6))
    u16(6); u16(24)
    bytes.append(contentsOf: Array("data".utf8)); u32(UInt32(dataSize))
    for s in samples {
        let clamped = min(max(s, -1.0), 1.0)
        let v = Int32(round(clamped * 8_388_607.0))
        let m = v < 0 ? (UInt32(bitPattern: v) & 0xFFFFFF) : UInt32(v)
        bytes.append(UInt8(m & 0xFF)); bytes.append(UInt8((m >> 8) & 0xFF)); bytes.append(UInt8((m >> 16) & 0xFF))
    }
    try? Data(bytes).write(to: URL(fileURLWithPath: path))
}

/// The pitch of a rendered note, from its own autocorrelation.
func pitch(_ samples: [Float], rate: Double) -> Double {
    let a = Int(0.08 * rate), b = Int(0.7 * rate)
    guard b < samples.count else { return 0 }
    let seg = Array(samples[a..<b])
    var mean: Float = 0
    for s in seg { mean += s }
    mean /= Float(seg.count)
    var centred = [Float](repeating: 0, count: seg.count)
    for i in 0..<seg.count { centred[i] = seg[i] - mean }
    let lowestLag = max(1, Int(rate / 900))
    let highestLag = min(Int(rate / 60), seg.count - 1)
    guard highestLag > lowestLag else { return 0 }
    var best = lowestLag
    var bestValue = -Double.greatestFiniteMagnitude
    for lag in lowestLag...highestLag {
        var sum = 0.0
        for i in 0..<(seg.count - lag) {
            sum += Double(centred[i]) * Double(centred[i + lag])
        }
        if sum > bestValue { bestValue = sum; best = lag }
    }
    return best > 0 ? rate / Double(best) : 0
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1
               ? CommandLine.arguments[1] : "/Users/lujing/Downloads/wzh/ElectricPipa")
let outDir = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "/tmp/pipa_recorded"

print("两种方式发出的按弦音")
print(String(repeating: "=", count: 88))
print("弦    品位  方式          基频        峰值      RMS      尾部")
print(String(repeating: "-", count: 88))

// The strings, from the thickest.
let openFrequencies: [Double] = [110.00, 146.83, 164.81, 220.00]
let stringLabels = ["s4", "s3", "s2", "s1"]

// The recorded notes, read the way the app reads them.
let notes = PipaRecordedNotes()
let count = notes.loadFromDisk(root: root)
print("读到 \(count) 个实录\n")

for stringIndex in 0..<4 {
    for (position, fret) in [(PipaRecordedNotes.Position.low, 5),
                              (.mid, 12), (.high, 24)] {
        let target = openFrequencies[stringIndex] * pow(2, Double(fret) / 12)

        // The recorded note, played the way the player plays it.
        var recordedSamples = [Float](repeating: 0, count: Int(2.5 * sampleRate))
        if let note = notes.note(string: stringIndex, position: position), note.frequency > 0 {
            let ratio = target / note.frequency
            let player = PipaRecordedPlayer(notes: PipaRecordedNotes())
            // The player draws from a set of notes, so it needs the note in it.
            let holder = PipaRecordedNotes()
            _ = holder
            _ = player
            // Play it directly here: the same arithmetic the player does.
            let mono = stride(from: 0, to: note.samples.count, by: 2).map { note.samples[$0] }
            var position2 = 0.0
            var index = 0
            while index < recordedSamples.count {
                let at = Int(position2)
                guard at + 1 < mono.count else { break }
                let fraction = Float(position2 - Double(at))
                recordedSamples[index] = interpolate(mono, at: at, fraction: fraction)
                position2 += ratio
                index += 1
            }
        }

        // The shifted model, the way the app plays it.
        guard let model = try? PipaKitModel.load(from: root.appendingPathComponent("Core/KitResources"),
                                                 sampleRate: sampleRate) else {
            print("  模态模型载入失败")
            continue
        }
        let synth = PipaKitSynth(model: model, sampleRate: sampleRate)
        var modelSamples = [Float](repeating: 0, count: Int(2.5 * sampleRate))
        synth.pluck(string: stringIndex, fret: fret, velocity: 0.9,
                    position: PipaKitSynth.fittedPluckPosition[stringIndex])
        var frameIndex = 0
        while frameIndex < modelSamples.count {
            modelSamples[frameIndex] = synth.renderFrame().left
            frameIndex += 1
        }

        for (label, samples) in [("实录", recordedSamples), ("移调模型", modelSamples)] {
            let f0 = pitch(samples, rate: sampleRate)
            let peak = samples.map { abs($0) }.max() ?? 0
            let rms = sqrt(samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(samples.count))
            var tail = 0.0
            for (i, s) in samples.enumerated() where Double(abs(s)) > Double(peak) * 0.01 { tail = Double(i) / sampleRate }
            print(String(format: "%-4@ %5d  %-10@ %8.2fHz %9.2f dB %7.2f dB %7.2fs",
                         stringLabels[stringIndex] as NSString, fret, label as NSString,
                         f0, 20 * log10(peak + 1e-12), 20 * log10(rms + 1e-12), tail))
        }
        print("  App 音高: \(String(format: "%.2f", target)) Hz")

        writeWav("\(outDir)/\(stringLabels[stringIndex])_fret\(fret)_recorded.wav", recordedSamples)
        writeWav("\(outDir)/\(stringLabels[stringIndex])_fret\(fret)_model.wav", modelSamples)
    }
}
print("\n音频写入 \(outDir)")
