// Created by Zehui Wu (吴泽荟) on 2026/12/8.
//
//  Verify the force-dependent timbre model against the recordings.
//
//  Renders the same note at three forces with the real engine, so the result
//  can be measured with the same harmonic-concentration measure that the
//  recordings were measured with.

import Foundation

let sampleRate: Double = 48000

/// String index in the engine: 0 Chan, 1 Lao, 2 Zhong, 3 Zi.
let strings: [(index: Int, tag: String, f0: Double)] = [
    (0, "s4", 110.00),
    (1, "s3", 146.83),
    (2, "s2", 164.81),
    (3, "s1", 220.00),
]

/// The three forces that were recorded.
let forces: [(name: String, velocity: Double)] = [
    ("soft", 0.35),
    ("medium", 0.62),
    ("loud", 0.92),
]

let duration = 3.0
let count = Int(duration * sampleRate)

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "/tmp/pipa_force_check", isDirectory: true)
try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

for entry in strings {
    let synth = PipaSynth(sampleRate: sampleRate)
    for force in forces {
        synth.pluck(string: entry.index, fret: 0, velocity: force.velocity, position: 0.5)
        var buffer = [Float](repeating: 0, count: count)
        synth.render(into: &buffer, count: count)
        let url = outputDirectory.appendingPathComponent("\(entry.tag)_\(force.name).wav")
        try? WavFile.writeMono24Bit(buffer, sampleRate: Int(sampleRate), to: url)
        let peak = buffer.map { abs($0) }.max() ?? 0
        print("\(entry.tag) \(force.name): wrote \(url.path)  peak \(peak)")
    }
}
