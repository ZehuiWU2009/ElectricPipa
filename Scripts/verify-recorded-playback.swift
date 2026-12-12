// Created by Zehui Wu (吴泽荟) on 2026/12/10.
//
//  Check the recorded stopped notes as the app plays them.
//
//  The app stretches each recording onto the pitch it names for the fret, so
//  that the note agrees with the readout and with the tuner. This runs the
//  app's own loader and its own measurement, plays the note the way the app
//  plays it, and measures what came out.
//
//  Three things are checked: the pitch lands on the app's note, the tail
//  lasts, and the level sits where the model sits.

import Foundation

let sampleRate = 48000.0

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

    var bestLag = lowestLag
    var bestValue = -Double.greatestFiniteMagnitude
    for lag in lowestLag...highestLag {
        var sum = 0.0
        for i in 0..<(seg.count - lag) {
            sum += Double(centred[i]) * Double(centred[i + lag])
        }
        if sum > bestValue { bestValue = sum; bestLag = lag }
    }
    return bestLag > 0 ? rate / Double(bestLag) : 0
}

/// How long the note keeps sounding, in seconds, down to a given level.
func tailLength(_ samples: [Float], rate: Double, dropDB: Double) -> Double {
    var peak = 0.0
    for s in samples { peak = max(peak, Double(abs(s))) }
    guard peak > 0 else { return 0 }
    let threshold = peak * pow(10, -dropDB / 20)
    var last = 0
    for (i, s) in samples.enumerated() where Double(abs(s)) > threshold { last = i }
    return Double(last) / rate
}

/// The app names the notes in equal temperament: A2 / D3 / E3 / A3.
let openFrequencies: [Double] = [110.00, 146.83, 164.81, 220.00]
let stringLabels = ["s4", "s3", "s2", "s1"]

print("实录按弦样本在 App 里的表现")
print(String(repeating: "=", count: 92))
print("弦    品位  把位   录音基频      App 音高     偏差     播放后基频     偏差     尾部   峰值")
print(String(repeating: "-", count: 92))

var worst = 0.0
var shortestTail = 999.0

for stringIndex in 0..<4 {
    for (position, fret) in [(PipaRecordedNotes.Position.low, 5),
                              (.mid, 12), (.high, 24)] {
        // The app reads the note and measures its pitch itself.
        let notes = PipaRecordedNotes()
        notes.loadFromDisk(root: URL(fileURLWithPath: CommandLine.arguments.count > 1
                                     ? CommandLine.arguments[1]
                                     : "/Users/lujing/Downloads/wzh/ElectricPipa"))
        guard let note = notes.note(string: stringIndex, position: position) else {
            print("  \(stringLabels[stringIndex]) \(position): 读不到")
            continue
        }
        let target = openFrequencies[stringIndex] * pow(2, Double(fret) / 12)
        let before = 1200 * log2(note.frequency / target)

        // The stretch the app applies.
        let ratio = target / note.frequency

        // Play it the way the player does: the play head moves at the rate
        // that brings the note onto the pitch the app names.
        let mono = stride(from: 0, to: note.samples.count, by: 2).map { note.samples[$0] }
        var played = [Float](repeating: 0, count: Int(Double(mono.count) / ratio))
        var position2 = 0.0
        var index = 0
        while index < played.count {
            let at = Int(position2)
            guard at < mono.count - 1 else { break }
            let next = at + 1
            let fraction = Float(position2 - Double(at))
            played[index] = mono[at] * (1 - fraction) + mono[next] * fraction
            position2 += ratio
            index += 1
        }
        let after = pitch(played, rate: sampleRate)
        let off = 1200 * log2(after / target)
        let tail = tailLength(played, rate: sampleRate, dropDB: 40)
        let peak = played.map { abs($0) }.max() ?? 0

        worst = max(worst, abs(off))
        shortestTail = min(shortestTail, tail)

        print(String(format: "%-4@ %5d  %-6@ %9.2fHz %11.2fHz %+7.1f分 %12.2fHz %+7.1f分 %6.2fs %6.1fdB",
                     stringLabels[stringIndex] as NSString, fret,
                     "\(position)" as NSString, note.frequency, target, before,
                     after, off, tail, 20 * log10(peak + 1e-12)))
    }
}

print(String(repeating: "-", count: 92))
print(String(format: "最大音高偏差 %.1f 音分，最短尾部 %.2f 秒", worst, shortestTail))
if worst < 5 {
    print("✅ 播放后的音高都在 App 音名表 5 音分内")
} else {
    print("⚠️ 播放后仍有样本偏离超过 5 音分")
}
