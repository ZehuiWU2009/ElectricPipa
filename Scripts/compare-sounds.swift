// Created by Zehui Wu (吴泽荟) on 2026/12/8.
//
//  Render the same note three ways, for listening side by side.
//
//  The waveguide before the December fit, the waveguide after it, and the
//  measured modal model that the app plays by default. All three are rendered
//  by the app's own kernels, so what lands in the files is what the app
//  sounds like.

import Foundation

let sampleRate: Double = 48000

/// String index in the engine: 0 Chan, 1 Lao, 2 Zhong, 3 Zi.
let strings: [(index: Int, tag: String, f0: Double)] = [
    (0, "s4", 110.00),
    (1, "s3", 146.83),
    (2, "s2", 164.81),
    (3, "s1", 220.00),
]

/// The force levels that were recorded.
let forces: [(name: String, velocity: Double)] = [
    ("soft", 0.35),
    ("medium", 0.62),
    ("loud", 0.92),
]

let duration = 3.0
let count = Int(duration * sampleRate)

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "/tmp/pipa_compare", isDirectory: true)
try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

// The waveguide after the December fit. The waveguide before it is rendered
// by the same file with the old table, which is what the second binary is.
let newBrightness: [Double] = [0.9874, 0.9690, 0.9737, 0.9862]
let newDecay: [Double] = [11.56, 8.80, 11.41, 6.39]
let newPosition: [Double] = [0.090, 0.123, 0.121, 0.180]
let newComb: [Double] = [0.9990, 0.5317, 0.9990, 0.8810]

// The measured modal model, which the app plays by default.
let model = try PipaKitModel.load(from: URL(fileURLWithPath: "Core/KitResources"),
                                 sampleRate: sampleRate)

for entry in strings {
    let synth = PipaSynth(sampleRate: sampleRate)
    for force in forces {
        synth.pluck(string: entry.index, fret: 0, velocity: force.velocity, position: 0.5)
        var buffer = [Float](repeating: 0, count: count)
        synth.render(into: &buffer, count: count)
        let url = outputDirectory.appendingPathComponent("\(entry.tag)_\(force.name).wav")
        try? WavFile.writeMono24Bit(buffer, sampleRate: Int(sampleRate), to: url)
    }
}

// The modal model, one file per string at the medium force.
for entry in strings {
    let kit = PipaKitSynth(model: model, sampleRate: sampleRate)
    kit.pluck(string: entry.index, fret: 0, velocity: 0.62, position: 0.5)
    var buffer = [Float](repeating: 0, count: count)
    for i in 0..<count {
        buffer[i] = kit.renderFrame().left
    }
    let url = outputDirectory.appendingPathComponent("\(entry.tag)_modal.wav")
    try? WavFile.writeMono24Bit(buffer, sampleRate: Int(sampleRate), to: url)
}

print("波导(新) 与 模态模型 已写出到 \(outputDirectory.path)")
