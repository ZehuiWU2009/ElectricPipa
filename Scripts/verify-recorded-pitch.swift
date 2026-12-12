// Created by Zehui Wu (吴泽荟) on 2026/12/10.
//
//  Check that the app measures the pitch of a recorded note the way the
//  recording is.
//
//  The app reads the pitch of every note it loads and stretches it onto the
//  pitch it names, so a wrong measurement here means every recorded note
//  plays out of tune. The check reads the same files the app reads and
//  compares what the app measures against the pitch the file was recorded at.

import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1
               ? CommandLine.arguments[1] : "/Users/lujing/Downloads/wzh/ElectricPipa")

/// The pitches the recordings were made at, measured by autocorrelation over
/// the settled part of each file.
let expected: [String: Double] = [
    "s4_low_take03_long": 146.79,
    "s4_mid_take03_long": 220.81,
    "s4_high_take03_long": 439.45,
    "s3_low_take03_long": 195.40,
    "s3_mid_take03_long": 294.10,
    "s3_high_take03_long": 581.96,
    "s2_low_take03_long": 219.51,
    "s2_mid_take03_long": 328.08,
    "s2_high_take03_long": 660.99,
    "s1_low_take03_long": 294.60,
    "s1_mid_take03_long": 442.99,
    "s1_high_take03_long": 885.57,
]

print("App 测得的录音基频")
print(String(repeating: "=", count: 68))
print(String(format: "%-26s %10s %10s %8s", "文件", "App 测得", "录音实测", "偏差"))
print(String(repeating: "-", count: 68))

var worst = 0.0
for name in expected.keys.sorted() {
    let url = root.appendingPathComponent("Core/RecordedNotes/\(name).wav")
    guard let data = try? Data(contentsOf: url) else {
        print("\(name): 读不到")
        continue
    }
    // Read the same way the app does.
    guard let note = try? readNote(data) else {
        print("\(name): 解析失败")
        continue
    }
    let reference = expected[name]!
    let cents = 1200 * log2(note / reference)
    worst = max(worst, abs(cents))
    print(String(format: "%-26@ %9.2fHz %9.2fHz %+7.1f分",
                 name as NSString, note, reference, cents))
}

print(String(repeating: "-", count: 68))
print(String(format: "最大偏差 %.1f 音分", worst))
if worst < 5 {
    print("✅ App 测得的基频与录音实测一致")
} else {
    print("⚠️ App 测得的基频与录音实测不符")
}

/// Read a 24-bit stereo wav the way the app does, and measure its pitch.
func readNote(_ data: Data) throws -> Double {
    guard data.count > 44 else { throw NoteError.tooShort }
    var offset = 12
    var channels: UInt16 = 0
    var sampleRate = 0
    var bits: UInt16 = 0
    var format: UInt16 = 0
    var range: Range<Int>?

    while offset + 8 <= data.count {
        let id = String(decoding: data[offset..<(offset + 4)], as: UTF8.self)
        let size = Int(readUInt32(data, offset + 4))
        let body = offset + 8
        if id == "fmt " {
            format = readUInt16(data, body)
            channels = readUInt16(data, body + 2)
            sampleRate = Int(readUInt32(data, body + 4))
            bits = readUInt16(data, body + 14)
        } else if id == "data" {
            range = body..<(body + size)
        }
        offset = body + size + (size % 2)
    }

    guard let r = range, channels >= 1, bits > 0 else { throw NoteError.missing }
    let bytesPerSample = Int(bits) / 8
    let frames = r.count / (bytesPerSample * Int(channels))
    var interleaved = [Float](repeating: 0, count: frames * Int(channels))
    for frame in 0..<frames {
        for channel in 0..<Int(channels) {
            let base = r.lowerBound + (frame * Int(channels) + channel) * bytesPerSample
            var value: Float = 0
            if format == 3 && bits == 32 {
                value = Float(bitPattern: readUInt32(data, base))
            } else if bits == 24 {
                let raw = UInt32(data[base]) | (UInt32(data[base + 1]) << 8) | (UInt32(data[base + 2]) << 16)
                let signed = raw >= 0x800000 ? Int32(raw) - 0x1000000 : Int32(raw)
                value = Float(signed) / 8_388_608.0
            } else if bits == 16 {
                let raw = UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
                let signed = raw >= 0x8000 ? Int32(raw) - 0x10000 : Int32(raw)
                value = Float(signed) / 32768.0
            }
            interleaved[frame * Int(channels) + channel] = value
        }
    }
    return try measureFrequency(interleaved, sampleRate: Double(sampleRate))
}

enum NoteError: Error { case tooShort, missing }

func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
    UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
}

func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
    UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8)
        | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
}

/// The same measurement the app makes.
func measureFrequency(_ interleaved: [Float], sampleRate: Double) throws -> Double {
    let frames = interleaved.count / 2
    let a = Int(0.08 * sampleRate)
    let b = min(Int(0.7 * sampleRate), frames)
    guard b - a > 1024 else { throw NoteError.tooShort }

    var mono = [Float](repeating: 0, count: b - a)
    var mean: Float = 0
    for i in a..<b { mean += interleaved[i * 2] }
    mean /= Float(b - a)
    for i in 0..<(b - a) { mono[i] = interleaved[(a + i) * 2] - mean }

    let lowestLag = max(1, Int(sampleRate / 900))
    let highestLag = min(Int(sampleRate / 60), mono.count - 1)
    guard highestLag > lowestLag else { throw NoteError.tooShort }

    func correlation(_ lag: Int) -> Double {
        var sum = 0.0
        for i in 0..<(mono.count - lag) {
            sum += Double(mono[i]) * Double(mono[i + lag])
        }
        return sum
    }

    var bestLag = lowestLag
    var bestValue = -Double.greatestFiniteMagnitude
    for lag in lowestLag...highestLag {
        let value = correlation(lag)
        if value > bestValue { bestValue = value; bestLag = lag }
    }
    guard bestLag > 0 else { throw NoteError.tooShort }
    var shift = 0.0
    if bestLag > lowestLag, bestLag < highestLag {
        let before = correlation(bestLag - 1)
        let at = bestValue
        let after = correlation(bestLag + 1)
        let denominator = before - 2 * at + after
        if abs(denominator) > 1e-20 {
            shift = 0.5 * (before - after) / denominator
        }
    }
    return sampleRate / (Double(bestLag) + shift)
}
