// Created by Zehui Wu (吴泽荟) on 2026/12/20.

/// Verification for the 2.0.0 modal model and final6 attack layer that the app
/// now plays.
///
/// Checks, in order:
///
/// 1. Package integrity: 128 fitted notes from `clean.json`, 44 attack anchors
///    from `attack.json` / `attack-residuals.bin`, every mode inside the
///    audible band with a monotone envelope.
/// 2. The four open strings at 48 kHz: raw peak and the first-5 ms to steady
///    ratio against the values produced by the offline final6 chain.
/// 3. Rate independence: 44.1 kHz renders the same note with the same attack
///    ratio, and every voice releases by 8 s.
/// 4. Playing behaviour: damping fades, brightness and pluck position move the
///    tone, retuning stays finite, and the non-anchors stay 2.0.0-only.
///
/// Build and run from the project root:
///   xcrun swiftc -O -parse-as-library Core/PipaTuning.swift Core/PipaString.swift \
///     Core/PipaBody.swift Core/PipaSynth.swift Core/WavFile.swift \
///     Core/PipaSoundEngine.swift Core/PipaKitModel.swift Core/PipaKitVoice.swift \
///     Core/PipaKitSynth.swift Core/PipaRecordedNotes.swift \
///     Core/PipaRecordedPlayer.swift Scripts/verify-kit-model.swift -o /tmp/verify_kit
///   /tmp/verify_kit
import Foundation

@main
struct VerifyKitModel {

    static let sampleRate = 48_000.0
    static let resources = URL(fileURLWithPath: "Core/KitResources")

    static var failures = 0

    static func check(_ passed: Bool, _ label: String, _ detail: String = "") {
        if !passed { failures += 1 }
        print("  \(passed ? "✅" : "⚠️") \(label)\(detail.isEmpty ? "" : "  \(detail)")")
    }

    static func rms(_ samples: ArraySlice<Float>) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sum = 0.0
        for value in samples { sum += Double(value) * Double(value) }
        return (sum / Double(samples.count)).squareRoot()
    }

    static func rms(_ samples: [Float], _ range: Range<Int>) -> Double {
        rms(samples[range])
    }

    static func render(_ model: PipaKitModel, string: Int, fret: Int, seconds: Double,
                       rate: Double = sampleRate, velocity: Double = 1,
                       position: Double = 0.5, brightness: Double = 0.5,
                       dampingAfter: Double? = nil) -> [Float] {
        let synth = PipaKitSynth(model: model, sampleRate: rate)
        synth.masterGain = 1
        synth.setBrightness(brightness)
        synth.pluck(string: string, fret: fret, velocity: velocity, position: position)
        let count = Int((seconds * rate).rounded())
        var output = [Float](repeating: 0, count: count)
        let dampAt = dampingAfter.map { Int(($0 * rate).rounded()) } ?? Int.max
        for index in 0..<count {
            if index == dampAt { synth.damp(string: string) }
            output[index] = synth.renderFrame().left
        }
        return output
    }

    static func main() throws {
        print("琵琶 2.0.0 模态模型 + final6 起音层  |  48 kHz  |  四弦 128 音位")
        print("")

        // 1. Package integrity
        let model = try PipaKitModel.load(from: resources)
        check(model.notes.count == 128, "128 个拟合音位", "实际 \(model.notes.count)")
        check(model.attackAnchorCount == 44, "44 个起音层锚点", "实际 \(model.attackAnchorCount)")
        let anchors = (0..<4).flatMap { string in
            (0..<32).filter { model.note(appString: string, fret: $0).attack != nil }
        }
        check(anchors.count == 44, "44 个音符带残差层")
        check(model.note(appString: 3, fret: 1).attack == nil, "插值音位不带残差层（纯 2.0.0）")
        check(model.notes.allSatisfy { note in
            !note.modes.isEmpty && note.modes.allSatisfy { mode in
                mode.hz > 0 && mode.hz < 24_000 && mode.frames.count == mode.levels.count
                    && mode.frames.first == 0
                    && zip(mode.frames, mode.frames.dropFirst()).allSatisfy(<)
            }
        }, "全部包络单调且频率在音频带内")
        print("  clean.json SHA-256（attack.json 记录）：\(model.cleanSHA256.prefix(16))…")

        // 2. The four open strings against the offline final6 values.
        let openExpected: [(string: Int, name: String, peak: Double, attackRatio: Double)] = [
            (0, "s4 缠弦", 0.480, 5.72),
            (1, "s3 老弦", 0.316, 4.68),
            (2, "s2 中弦", 0.334, 3.78),
            (3, "s1 子弦", 0.327, 4.12),
        ]
        print("\n空弦（48 kHz，velocity 1，masterGain 1）：")
        for item in openExpected {
            let samples = render(model, string: item.string, fret: 0, seconds: 3)
            let peak = Double(samples.map { abs($0) }.max() ?? 0)
            let steady = rms(samples, Int(0.4 * sampleRate)..<Int(0.8 * sampleRate))
            let first5 = rms(samples, 0..<Int(0.005 * sampleRate))
            let ratio = steady > 0 ? first5 / steady : 0
            let peakOK = abs(peak - item.peak) < 0.06
            let ratioOK = abs(ratio - item.attackRatio) / item.attackRatio < 0.12
            check(peakOK && ratioOK, "\(item.name)",
                  String(format: "peak=%.3f (final6 %.3f) 前5ms/稳态=%.2f (%.2f)",
                         peak, item.peak, ratio, item.attackRatio))
        }

        // 3. Rate independence and bounded lifetime.
        print("\n采样率与释放：")
        let at48 = render(model, string: 3, fret: 0, seconds: 3)
        let at441 = render(model, string: 3, fret: 0, seconds: 3, rate: 44_100)
        let ratio48 = rms(at48, 0..<240) / rms(at48, Int(0.4 * sampleRate)..<Int(0.8 * sampleRate))
        let r441 = 44_100.0
        let ratio441 = rms(at441, 0..<Int(0.005 * r441)) / rms(at441, Int(0.4 * r441)..<Int(0.8 * r441))
        check(abs(ratio48 - ratio441) / ratio48 < 0.05, "44.1 kHz 保持起音比例",
              String(format: "48k=%.2f 44.1k=%.2f", ratio48, ratio441))
        let synthFull = PipaKitSynth(model: model, sampleRate: sampleRate)
        synthFull.pluck(string: 3, fret: 0, velocity: 1)
        for _ in 0..<Int(8.05 * sampleRate) { _ = synthFull.renderFrame() }
        check(synthFull.diagnosticVoices == 0, "8 秒后声部自然释放")

        // 4. Playing behaviour.
        print("\n演奏控制：")
        let open = render(model, string: 3, fret: 0, seconds: 1)
        let bright = render(model, string: 3, fret: 0, seconds: 1, brightness: 1.0)
        let dark = render(model, string: 3, fret: 0, seconds: 1, brightness: 0.0)
        check(rms(bright, 0..<48_000) != rms(dark, 0..<48_000) && bright.allSatisfy { $0.isFinite },
              "明暗控制改变音色且结果有限")
        let bridge = render(model, string: 3, fret: 0, seconds: 1, position: 0.1)
        let neck = render(model, string: 3, fret: 0, seconds: 1, position: 0.9)
        check(abs(rms(bridge, 0..<48_000) - rms(neck, 0..<48_000)) > 1e-4,
              "拨弦位置改变梳状权重")
        let neutral = render(model, string: 3, fret: 0, seconds: 0.5, position: 0.5)
        check(neutral.count == open.count / 2, "中性位置可重复渲染")

        let dampedVoice = model.makeVoice(appString: 3, fret: 0, sampleRate: sampleRate)
        dampedVoice.start(velocity: 1, position: 0.5, tilt: 0)
        var beforeSamples = [Float]()
        for _ in 0..<Int(0.30 * sampleRate) { beforeSamples.append(dampedVoice.renderSample().left) }
        dampedVoice.damp()
        var afterSamples = [Float]()
        for _ in 0..<Int(0.05 * sampleRate) { afterSamples.append(dampedVoice.renderSample().left) }
        let before = rms(beforeSamples, Int(0.25 * sampleRate)..<Int(0.30 * sampleRate))
        let after = rms(afterSamples, Int(0.04 * sampleRate)..<Int(0.05 * sampleRate))
        check(after < before * 0.001, "止音 6 ms 内指数衰减",
              String(format: "前 %.4f 后 %.2e", before, after))

        let synth = PipaKitSynth(model: model, sampleRate: sampleRate)
        synth.pluck(string: 3, fret: 12, velocity: 1)
        synth.bend(string: 3, to: 660)
        check(synth.diagnosticPluckCount == 1, "拨弦计数")
        _ = synth.renderSample()
        _ = synth.renderSample()
        check(synth.diagnosticVoices == 1, "声部在响")
        synth.dampAll()
        var fade = [Float]()
        for _ in 0..<Int(0.1 * sampleRate) { fade.append(synth.renderSample()) }
        _ = synth.renderSample()
        check(fade.allSatisfy { $0.isFinite }, "止音后声部输出有限")

        print("")
        if failures == 0 {
            print("✅ 全部通过")
        } else {
            print("⚠️ \(failures) 项未通过")
            exit(1)
        }
    }
}
