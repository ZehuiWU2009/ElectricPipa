> Sound model update (2026-12-20, refined through v2.34): the default voice is ElectricPipaKit 2.0.0 — 128 fitted notes, each a sum of 17 to 30 damped oscillators — with the final6 attack residual layer on all 128 notes, 44 measured and 84 interpolated. The 44 cleaned stage-3 takes stay bundled as an optional switch, off by default since v2.34. The earlier open-string modal engine is retired. See v2.25, v2.33, v2.34 and Contribution 4 below.
>
> Interface update (2026-12-16): the app opens on the 3D Gaussian splat of my own instrument. The 开始体验 button on that page leads straight into the 2D board for playing. The globe icon in the player returns to the scan; the photo icon opens the older Canvas photo board as a backup. Plucking and strumming happen only in 2D, so a sideways strum is never read as a camera rotation. See v2.2 and later below; older descriptions document previous versions.

# Electric Pipa · 电子琵琶

> 本 README 英文在前、中文在后。
> This README is in English first, then Chinese.

---

# Electric Pipa

A physical-modelling synthesiser for the Pipa that runs on iPhone and iPad. Every note of the instrument is computed on the device, in real time, from a model of the string rather than streamed from a sample library; the viewing page carries a bundled background-music track, which is not part of the instrument. Two models ship. The first is a Karplus-Strong digital waveguide that synthesises each note from its equations, and it still covers all 32 positions of all four strings. The second, the default since v2.7 and since v2.25 the ElectricPipaKit 2.0.0 modal model, is fitted from my own recordings: 128 notes, each a sum of 17 to 30 sinusoidal oscillators with their own initial phase and piecewise-linear amplitude envelope — 44 positions measured on the instrument, 80 interpolated between them, 4 at the top fret extrapolated — and all 128 positions carry a 3 s attack residual layer from the final6 chain: the take minus its sinusoidal reconstruction, pitch-aligned and added back to restore the broadband touch and the tail resonance that pure sines cannot carry, with 44 residuals measured and 84 interpolated from adjacent anchors. The 44 cleaned takes from the same session stay bundled as an optional "measured stopped notes" switch, off by default since v2.34 so the whole range plays one continuous fitted voice. The direction of travel is the 2020s differentiable physical modelling paradigm: keep the physical equations and obtain their parameters from recordings. The fitting here is numerical optimisation in a Python mirror of the Swift kernel, not an autodiff training pipeline.

> Personal project · grown out of my own Pipa practice, still evolving
>
> Developer: Zehui Wu (吴泽荟)
> School: Wuhan Cogdel Cranleigh High School (武汉康礼高级中学)

I have played the Pipa since childhood. Most software instruments cover the Western orchestra, and the Pipa rarely gets a physically modelled implementation, so I set out to build one myself and to understand the acoustics of my own instrument along the way. This repository is that exploration.

An earlier project of mine, PluckBuddy, helps a learner practise the Pipa, but it has a catch: you need a real instrument in hand. When I tried to share it with people around me, I found that most had never heard of the Pipa, and with no instrument at home they could not use the app at all. The barrier was owning the instrument itself. So I decided to build the instrument in software — one that anyone can open on a phone and hear, see, and play without a Pipa of their own.

## Related repositories

| Repository | What it holds | How it relates to this app |
|---|---|---|
| [ElectricPipa](https://github.com/ZehuiWU2009/ElectricPipa) | This repository: the iOS app, the real-time engines and the 3DGS viewer | Ships the fitted 2.0.0 pack, the final6 attack layer and the recorded-note anchors; it does not publish the raw recordings |
| [ElectricPipa-Recordings](https://github.com/ZehuiWU2009/ElectricPipa-Recordings) | 265 cut wav files, 744 MB, in three stages: a recording check, a tone experiment, and a position ladder (ZOOM0041–0046) | The common measurement source. Stages 1–2 fitted the waveguide; stage 3 supplied the anchors for the `ElectricPipaKit-2.0.0` pack and the material for the final6 attack layer now shipped here. CC BY 4.0 |
| [ElectricPipa-Modal](https://github.com/ZehuiWU2009/ElectricPipa-Modal) | My modal-fitting and attack-enhancement work: two fitted kits (`ElectricPipaKit` 1.x and 2.0.0) plus the offline attack-enhancement experiments (a pitch-aligned residual method, 44-note quality criteria, a parameterisation route and the negative results) | The source of the engine this app now plays: the 2.0.0 kit and the fixed-parameter `final6` result, measured on 44 anchors and interpolated onto all 128 notes, are reproduced here from its scripts and data. The 1.x kit and the rejected experiments stay there as the method record |

The Pipa on the viewing page is not a mesh but a Gaussian splat, and the photographs it was reconstructed from are published in [ElectricPipa-Scan](https://github.com/ZehuiWU2009/ElectricPipa-Scan): 215 turntable frames, the shooting plan written before they were taken, the reconstruction scripts, and the splat the app renders. CC BY 4.0.

## Technical Contributions of This Project

### Contribution 1 · Three fixes to the textbook Karplus-Strong waveguide, so that it sounds across the whole range

The core is a digital waveguide model of a single string, running the classic Karplus-Strong plucked-string algorithm:

> Fill a delay line exactly one fundamental period long with shaped noise, which stands in for the string's initial displacement. Each sample reads out of the far end, passes through a loop low-pass, is scaled by the loop gain and is written back where it came from. High frequencies lose more energy on every round trip, so the noise settles into a pitched tone. The length of the line sets the pitch; the loop low-pass sets the timbre and the tail.

References:

- Karplus, K., & Strong, A. (1983). *Digital Synthesis of Plucked-String and Drum Timbres.* Computer Music Journal, 7(2), 43-55. The original algorithm.
- Jaffe, D. A., & Smith, J. O. (1983). *Extensions of the Karplus-Strong Plucked-String Algorithm.* Computer Music Journal, 7(2), 56-69. Introduced a tunable low-pass in place of the fixed average, which is where the brightness parameter of this project's loop filter comes from.
- Smith, J. O. *Physical Audio Signal Processing* (online text, CCRMA, Stanford). The basis for the all-pass fractional delay, commuted synthesis and the physical bound on loop gain.

Those are the textbook model. The waveguide is the acoustic skeleton of this project, and making it sound across the whole neck of a Pipa took three fixes on top of it.

The textbook algorithm behaves well in the low and middle registers, but on a Pipa the high positions end up "a waveform with no pitch": FFT measurements show nothing left but a cloud of low-frequency noise. Rather than stopping at the textbook implementation, this project located and fixed three faults that break the whole range. This is the real technical content of the project.

**1. The loop low-pass response has to scale with the fundamental.**

Every loss in the loop is charged per round trip, and the number of round trips per second is the fundamental frequency itself. A ratio that is harmless at 220 Hz compounds more than two thousand times a second at 2349 Hz and wipes the fundamental out instantly.

- The cutoff of the loop low-pass is no longer fixed. Bisection solves for the coefficient that puts the magnitude at the fundamental exactly on a target gain (`solveLoopCoefficient` in `PipaString.swift`). The fraction of energy kept per round trip at the fundamental is governed by one brightness parameter, so the high and low registers stay consistent.
- A side constraint: for a given loss per round trip there is a physical ceiling on the longest tail that can still fall 60 dB (the local `maximumDecay` ceiling in `applyDecay`). Exceeding it pushes total loop gain above 1 and the string self-oscillates, so the requested tail is clamped inside 85% of that ceiling (`applyDecay`).

**2. Fractional delay uses a first-order all-pass, not linear interpolation.**

The delay-line length is generally not an integer, and the naive implementation fills the remainder with linear interpolation. But linear interpolation is itself a low-pass, and its loss at the fundamental compounds in exactly the same way, stealing energy from the high register.

- A first-order all-pass `(a + z^-1)/(1 + a*z^-1)` carries the fractional part instead (`solveAllpassCoefficient`). Its magnitude is identically 1, so it contributes phase delay only and takes no energy away, which is precisely why it can replace linear interpolation as fractional delay.
- Total delay = integer part of the delay line + low-pass phase delay + all-pass phase delay. `actualFrequency` is computed analytically along this chain and drives the whole-range tuning check, so it depends on no signal analysis and cannot misjudge the high register.

**3. The excitation has to be strictly zero-mean.**

The loop low-pass has unity gain at DC, where decay runs tens of times slower than at the fundamental. Any non-zero mean in the excitation noise therefore survives as a low-frequency hum in the tail.

- The pluck excitation has its overall mean subtracted before normalisation (`pluck`), so the DC component is stripped completely.

### Contribution 2 · Body resonances and commuted synthesis

The four strings are separate digital waveguides. They are mixed and then fed through the body filter bank together, because on a real instrument all four strings couple into one box, so the body is applied once rather than once per string.

This is the waveguide's account of the box: the modal model carries the same box inside its fitted partials instead (Contribution 4).

- A low-shelf filter and five peaking filters stand in for the resonances of the half-pear-shaped wooden box (air cavity, soundboard bending modes, high-frequency brightness), and they form the tonal skeleton that says this is a Pipa and not a guitar (`PipaBody.swift`). Their frequencies and gains are fitted from recordings rather than guessed.
- Commuted synthesis is provided: the very short excitation is convolved with the body impulse response once using `vDSP_conv` from Accelerate, and the result drives the string model. The timbre is equivalent while the cost drops by two or three orders of magnitude. The impulse response can either be measured on a real instrument or synthesised from the filter bank as a fallback (`synthesizeImpulseResponse`).
- The tone is now calibrated against the real instrument: the filter bank is fitted from its recordings, which pulls the sound from "plastic electronics" toward the instrument itself.

### Contribution 3 · Technique modelling on the waveguide: velocity, pluck point and the comb notch

The techniques are scheduled in the audio core and work with either model; what is modelled on this side of the line is how the waveguide answers them.

- Velocity is not only loudness here. The brightness of the loop filter, the pluck point, the depth of the comb notch and the pitch of the note all follow the force of the strike, because the recordings of my own instrument show that they do. The comb notch matters as much as the brightness: it is what keeps the upper partials down, and a harder stroke fills it in
- A harder stroke also pulls the string up in pitch, by about a quarter of a semitone on the Zi string and an eighth on the Chan string, and the waveguide follows that as well
- Pitch is defined in Hz, so the same note is correct at any sample rate; a bend only recomputes the delay and leaves the timbre alone, so the tone does not jump while the pitch glides
- The offline renderer (`Renderer/main.swift`) verifies tuning across the whole range: open strings within ±0.2 cents, all 128 positions within 0.00 cents by the analytic method, and the high register within ±0.5 cents under autocorrelation. All far inside the roughly ±5 cents a human ear can resolve. The check plucks at the softest recorded force, because a hard stroke pulls the string up in pitch and the check is about the delay line rather than about the playing
- The renderer writes seven 24-bit WAV pieces to `PipaAudio/` when it runs: open strings, a pentatonic scale, tremolo, strum, a push-pull slide, a short phrase, and the synthesised body impulse response. They are outputs of the run rather than files in the repository

### Contribution 4 · A second voice: 128 fitted notes, and the attack layer sines cannot carry

**The 2.0.0 modal model.**

- The default voice is ElectricPipaKit 2.0.0. Four strings by 32 stops, 128 notes in all, are synthesised from one parameter pack: each note is a sum of 17 to 30 damped sinusoidal modes (24 on average), each with its own frequency, initial phase and piecewise-linear amplitude envelope. There are no audio files and no recording bank behind it, and every number was fitted from recordings of my own instrument.
- Forty-four of the 128 positions were measured, eleven per string: the open string, xiang 5, and frets 1, 3, 6, 9, 12, 15, 18, 21 and 24. For each take the fundamental is located jointly from the first several harmonics, peaks are searched near every harmonic and up to 24 partials are kept with their envelopes taken by complex demodulation; a partial that keeps undulating, like the fourth string's fret-18 pair 439.70 and 441.06 Hz, 1.36 Hz apart, is tracked mode by mode. The other 80 positions are interpolated between those anchors, and the four at fret 25 reuse fret 24's timbre raised one semitone. The fitting report states plainly that measurements on the 44 positions do not extrapolate to the other 84, and I do not claim them there
- The kit's voice is kept as it was voiced: the note starts at frame 0 with the leading alignment silence of the audition files removed, opens with a 2 ms linear fade and a 4 ms sine-squared fade, follows its fitted envelopes, ends with a fade over the last 100 ms of an eight-second lifetime, and is mono. Two app-side controls sit on top: brightness tilts each mode by (f / 1000 Hz)^tilt, and pluck position reweights each mode by the node the pick leaves under it, |sin(kπp)| against the neutral spot 0.25 of the speaking length. At the neutral settings both are exactly the identity, so the note that sounds is the fitted one
- The pack is byte-identical to the `clean.json` published with the fitting scripts (SHA-256 18d42c83…, 11 MB) and is checked on load: 128 notes, every mode inside the audio band with a monotone envelope starting from zero

**The final6 attack layer.**

- A sum of steady sines gets the partials right and still misses the touch. The 2.0.0 modes start with independent phases (coherence 0.03–0.22), so at the onset they interfere and the first milliseconds swell instead of striking; and pure sines carry neither broadband pick noise nor the response of the rest of the instrument: in the 1.6–2.8 s tail of the recordings non-harmonic peaks — the other strings driven through the bridge, and the body — make up 32.9% of the spectrum on the first string and 35.7% on the fourth, against 1.2% in the 2.0.0 output
- The remedy shipped here is `final6`, the fixed-parameter result of the attack-enhancement experiments. For each of the 44 measured anchors the residual — the take minus a time-varying harmonic reconstruction: onset at 20% of peak on a 0.5 ms hop, 26 harmonics fitted by a Hann-weighted least squares in 50 ms windows every 25 ms — is resampled onto the fitted note's pitch, cut to 3 s with a linear fade from 2.85 s, and added on top of the 2.0.0 voice at 2.4× the residual amplitude (the chain's 1.5 × 1.6), both expressed in the chain's normalisation where the voice's 0.4–0.8 s steady RMS is 0.025. The 20% threshold is not a detail: at 5% the detector fired 9.5 to 14 ms before the pluck on the second and third strings, where the recording is still silent but the reconstruction is already at full amplitude, and the "residual" became a phantom transient
- Five anchors have no usable residual of their own because their steady state sits near the noise floor: fret 21 on all four strings and fret 9 on the third. Each borrows the residual of a healthy neighbour of the same string — fret 18 for the first, third and fourth strings, fret 24 for the second, fret 6 for the third string's fret 9 — resampled to the missing note's pitch, the same substitutions as `clean_substitute.py`. The 84 interpolated and extrapolated notes have no recording to subtract and stay pure 2.0.0
- On the 44 measured positions the layer brings the first-15 ms relative-energy error against the recording from 2.96 to 1.57 dB and the spectral-flatness error from 0.0929 to 0.0248, and raises the tail's non-harmonic share on the first string from 1.2% to 32.1% (the recording has 32.9%). The first-4 ms error goes the other way, 3.11 to 4.02 dB: the layer restores the texture of a real touch, not a sharper impact. These are numbers on my own metric scale, and acceptance is still mine, by ear, one listener with no blind ABX test
- In the app the 44 layers are packed as 12,672,000 bytes of mono Int16 (12.7 MB, one 3 s 48 kHz layer per anchor), each with a scale back into the raw 2.0.0 voice domain and its provenance (measured or donor, source pitch, ratio, peak) in `attack.json`. The voice reads its layer from the note's onset with linear interpolation; velocity and the master gain treat note and layer alike, nothing is allocated on the render thread, and 止音 fades the whole output
- Checked against the final6 chain on the four open strings at 48 kHz, strings 4 to 1: raw peaks 0.484 / 0.315 / 0.328 / 0.333 against the chain's 0.480 / 0.316 / 0.334 / 0.327, and first-5 ms to steady ratios 5.44 / 4.47 / 3.65 / 3.85 against 5.72 / 4.68 / 3.78 / 4.12; the ratio holds at 44.1 kHz (3.85 becomes 3.84), every voice releases by 8 s, and across the 44 anchors no layer exceeds 0.582 and no combined note exceeds 0.970, so nothing clips

**The recorded stopped notes stay as an option.**

- Since v2.28 the recorded voice uses the stage-3 session: eleven measured frets on every string, 44 cleaned takes in all, played inside the same render loop. Between v2.28 and v2.31 every fret took the nearest take and stretched it onto the pitch the app names; since v2.32 only the 44 measured anchors play a take. The switch has been off by default since v2.34 so all 128 positions share one continuous fitted voice without a source change at the anchor boundaries. Those eleven frets are also the measured anchors of the 2.0.0 model, so the switch compares the recording against a fitted note at the same position
- The waveguide stays in the app as the second model, switchable in the playing settings and taking over if the kit resources fail to load. The event queue, the roll clock and the render block are shared, so the choice is made once at start-up and nothing in the audio path branches per sample.

### Contribution 5 · The techniques both models share

- The techniques are not features of one model. They are scheduled in the audio core as sample-accurate sequences of plucks — a single pluck with adjustable velocity and right-hand position, tremolo (轮指), strum in either direction, tan-tiao (弹挑, a quick outward then inward strike on one string), push-pull pitch bends and damping — so all of them work whichever model is playing. The core knows one protocol, `PipaSoundEngine`, and the choice of model is made when the engine is built, not inside the render loop
- What differs is the answer. The waveguide weighs each partial by the node the pick leaves under it and fills the comb notch deeper on a harder stroke. The modal model has no loop filter to recompute, so it tilts the mode weights instead, and a bend retunes the oscillators' frequencies rather than the delay line. A position whose take was recorded can answer with the recording itself when that option is on
- Every one of these techniques is a decision about when and how hard to strike, so the two models can be compared on the same phrase without the comparison turning into a comparison of the technique

### Contribution 6 · Real-time audio engineering on the render thread

`AudioEngine.swift` wires the synth into `AVAudioEngine`. CoreAudio demands that a real-time callback never allocate memory, never lock and never touch a locking random source, so the render path is built to that spec:

- The event queue is a bounded ring buffer with plain integer indices plus `OSMemoryBarrier()`, single producer on the main thread and single consumer on the render thread. Lock-free, allocation-free.
- Every write to the synth, brightness and master gain included, happens on the render thread only. The main thread just drops performance intent into the queue, which also removes any data race between the main and real-time threads.
- The pluck excitation uses an xorshift32 pseudo-random source instead of a runtime random source: deterministic, no allocation, no locking.
- Two crash-level findings from bringing this up under iOS 26 are recorded in the code comments of `AudioEngine.swift`, since both cost a full debugging cycle to find:
  - The `AVAudioSourceNode` format has to match the engine's real output format exactly, sample rate and channel count alike, and the node connects straight to the output node, bypassing the spatial mixer iOS 26 installs by default. Otherwise a converter is inserted and CoreAudio's internal assertion kills the real-time thread (`CrashIfClientProvidedBogusAudioBufferList`).
  - The render block must be built in a `nonisolated` factory. Written directly inside the `@MainActor` start method, the closure inherits MainActor isolation, and the Swift 6 runtime traps when CoreAudio calls it from the IO thread.

### Contribution 7 · Reconstruct Pipa by 3D Gaussian Splatting, so that every detail of it can be looked at from any side

- The viewing page is not a drawing of a Pipa. It is a scan of one: 115 photographs of my own instrument rebuilt into a 3D Gaussian splat, cut out of a larger scan of the room with the hanging rope trimmed away. The model is a few hundred thousand Gaussian blobs, each with a position, a colour and an opacity, which the device renders from any angle and which can be turned and zoomed. The viewer ships as one self-contained HTML file with the splat embedded as base64, so it runs offline on the device with no server and runs smoothly on a real iPhone and iPad
- The eleven parts of the instrument are annotated on that scan rather than on a diagram: seven on the front, three on the back and one on the side, each with its Chinese and English note on the craft and the culture behind it. A scan has no real depth, so the hotspots are filtered by face — only the seven front parts appear until the instrument is turned — and tapping a part aims the camera at that part and moves in. The annotations are kept apart from the splat on purpose: a click lands on the splat and the annotation says what was hit, so the two can be changed independently
- The photographs and the pipeline that made them are published as well, so the reconstruction can be repeated instead of taken on trust: two sets of turntable frames, 115 from a rooftop video and 100 shot indoors against a grey backdrop; the capture plan written before the photographs were taken; the scripts that recover the camera poses with COLMAP and then run 30 000 steps of 3DGS; and the splat the app shows, with the eleven part annotations beside it. All of it under CC BY 4.0
- The plan matters as much as the frames. A Pipa is about a metre long, its finish is glossy, and it has 24 frets and four thin strings, which makes it one of the harder things to photograph for this kind of reconstruction: the exposure is locked because automatic exposure leaves patches in the result, the polariser is on because a highlight on lacquer is read as geometry, the focus is locked once because a focus that hunts between frames loses the matches, and the camera stays put while the turntable moves. The pipeline refuses to train on a bad reconstruction: it stops if fewer than 80 per cent of the frames were registered, because a training run on a model that lost most of its cameras is a lot of GPU time spent on nothing
- The playing side uses the same photographs a different way. The three-dimensional board fits the four string segments and the thirty-two fret planes to the front photo by least squares, so a touch can be traced to a string and a fret by ray-cast; it has since been kept for reference, and the playing view is the flat photo board of the same instrument
- What the scan cost is in the version history: the first hotspot on the scan page costs more than the ones after it, because the near detail of the instrument is decoded on that first move. Several ways of paying that cost early were tried and taken back out again; the plain behaviour is what ships

## Field Context · From 1983 to Differentiable Physical Modelling

**The 1983 algorithm is the starting point, not the ceiling.** A textbook Karplus-Strong loop is one line of code. Everything layered on top of it in this project, the frequency-scaled loop low-pass, the all-pass fractional delay, the body filter bank and commuted synthesis, comes from extensions published in the decades after 1983, and together they form the standard modern shape of the algorithm. What is genuinely new in the 2020s is not the equations but the way the parameters are obtained.

**Differentiable physical modelling keeps the equations and changes the fitting method.** Re-implement the same physical model inside an autodiff framework and the whole chain can be fitted end-to-end by gradient descent:

- Engel, J. H., Hantrakul, L., Gu, L., & Roberts, A. (2020). *DDSP: Differentiable Digital Signal Processing.* ICLR 2020, arXiv:2001.04643. Established differentiable DSP as a composable building block, including a differentiable Karplus-Strong loop in its teaching material.
- Tablas de Paula, P., Südholt, D., & Reiss, J. D. (2025). *Differentiable Karplus-Strong.* DMRN+20 Workshop, King's College London, Centre for Digital Music, Queen Mary University of London. A fully differentiable, time-domain extended KSA optimised end to end; gradient descent beat a genetic algorithm on an acoustic guitar dataset. The two future directions the paper names, body resonances from parallel filters and inharmonicity from an all-pass in the string loop, are both already implemented in this project.
- Diaz, R., et al. (2025). *Fast Differentiable Modal Simulation of Non-linear Strings, Membranes, and Plates.* arXiv:2505.05940. A differentiable GPU framework in JAX for nonlinear modal synthesis; it recovers tension, stiffness and geometry from recordings and runs about twice real-time at 100 modes.
- Zheleznov, V., Bilbao, S., Wright, A., & King, S. (2025). *Learning Nonlinear Dynamics in Physical Modelling Synthesis using Neural Ordinary Differential Equations.* Proceedings of DAFx25, Ancona. arXiv:2505.10511. A hybrid model: the linear modal part stays analytic and exact, and a small network learns only the nonlinear coupling that produces pitch glides and amplitude-dependent brightness. A journal version, *Stable Differentiable Modal Synthesis for Learning Nonlinear Dynamics*, appeared in Journal of the Audio Engineering Society 74(7/8), 513-523 (2026), DOI 10.17743/jaes.2026.0269.

**Why this project keeps a physical core instead of training a neural waveform model.** A WaveNet-class model can match a timbre, but it is a black box: large, latency-heavy, and silent on why a Pipa sounds like a Pipa. A differentiable physical model stays interpretable. Every parameter remains a physical quantity that can be read off and written back into the Swift kernel, and the whole thing still runs in real time on an iPhone.

**From plan to measurement.** Parameter identification started as manual estimation and is now fitted against recordings of my own instrument. The fitting code reproduces the exact Swift kernel in Python, measures each harmonic peak against the real sound and refines per-string brightness, decay and pluck position together with the body resonances. The resulting table is written back into `PipaString`, `PipaBody` and `PipaTuning`. That is the waveguide the differentiable route is aimed at, and it is one of the two families of modelling here: the modal family is the other, where the partials are located in the spectrum of each take and fitted one by one — 44 measured positions, 80 interpolated between them, and a residual layer added back for what the partials leave behind. The two meet in the work that reverses the physical quantities themselves — tension, stiffness, geometry — out of the recording instead of out of a string model. Sympathetic resonance between strings is already in both engines, with six coupling coefficients measured at open pitch. The force-dependent rise in pitch is currently a fitted table rather than a continuous tension-modulation nonlinearity; that nonlinearity is the next layer to build.

## System Architecture

The signal path is short and every stage is on device. The main thread only forwards intent; all sound is computed on the audio render thread. The viewing page is built around the 3D Gaussian splat, with the photographed projection kept as a lighter fallback.

```mermaid
flowchart TB
    subgraph MAIN ["Main thread"]
        U2["PipaView<br/>stage switching, technique buttons, brightness and volume"]
        U1["Pipa3DBrowseView (3DGS viewing, photo fallback) + FretboardView (2D playing)<br/>4 strings x 32 stops"]
        U3["AudioEngine (@MainActor)<br/>session and graph wiring"]
    end
    subgraph AUDIO ["Audio render thread"]
        Q["SPSC event queue<br/>lock-free, sample-accurate"]
        M["PipaKitSynth<br/>ElectricPipaKit 2.0.0, 128 fitted notes<br/>final6 attack layer at all 128 notes<br/>recorded stopped notes (off by default)"]
        S1["PipaString × 4<br/>digital waveguide"]
        B["PipaBody<br/>low-shelf filter + five peaking resonances"]
        G["master gain"]
    end
    U2 --> U1
    U2 --> U3
    U3 -->|"intent only"| Q
    Q --> M
    Q --> S1
    M --> G
    S1 --> B
    B --> G
    G --> OUT["AVAudioSourceNode → output node, stereo"]
```

| Stage | Responsibility | Key file |
| --- | --- | --- |
| Interaction | Two stages: a 3DGS viewing page for the instrument, with the photographed projection kept as a fallback, then a 2D photo board for playing. Only the 2D board handles plucks and strums, so a sideways strum is never read as a camera rotation | `App/PipaView.swift`, `App/PipaSplatView.swift`, `App/Pipa3DBrowseView.swift`, `App/PipaPartAnnotations.swift`, `App/FretboardView.swift` (`PipaBoardView`), `App/PipaGeometry.swift` |
| Graph wiring | Audio session, source node format, render block factory | `Audio/AudioEngine.swift` |
| Event queue | Lock-free SPSC ring buffer, sample-accurate scheduling | `Audio/PipaAudioCore.swift` |
| Sound model | Both models implement one interface, chosen when the engine is built | `Core/PipaSoundEngine.swift` |
| Fitted modal model | ElectricPipaKit 2.0.0: 128 notes (44 measured, 80 interpolated, 4 extrapolated), 17 to 30 sinusoidal modes each; the 44 measured anchors add the final6 3 s attack residual layer; sympathetic resonators are driven through the bridge | `Core/PipaKitModel.swift`, `Core/PipaKitVoice.swift`, `Core/PipaKitSynth.swift`, `Core/KitResources/` |
| Recorded stopped notes | Eleven measured frets on each string, 44 cleaned stage-3 takes played as themselves at those anchors in the same render loop. Off by default since v2.34; can be switched on in the playing settings, and only on the modal model | `Core/PipaRecordedNotes.swift`, `Core/PipaRecordedPlayer.swift`, `Core/RecordedNotes/` |
| String model | Digital waveguide, loop low-pass, all-pass fractional delay | `Core/PipaString.swift` |
| Body | Low-shelf filter and five peaking resonances, commuted synthesis | `Core/PipaBody.swift` |
| Four-string engine | Per-string timbre gradient, sympathetic coupling, technique scheduling | `Core/PipaSynth.swift` |
| Tuning table | Standard tuning, six xiang and twenty-five frets, pitch conversion | `Core/PipaTuning.swift` |

## Core Features

| Module | Description | Key file |
| --- | --- | --- |
| Viewing page | A rotatable, pinch-zoomable 3D Gaussian splat of my own instrument, rendered from a self-contained viewer. Eleven named parts across the front, back and side, each with a bilingual note on the craft and the culture behind it. Tapping a highlight reveals the name, tapping the name opens the note. The earlier photographed projection, built from two photographs, stays in the app as a lighter fallback | `App/PipaSplatView.swift`, `App/Pipa3DBrowseView.swift`, `App/PipaPartAnnotations.swift` |
| Playing board | A 2D photo board with four strings, six xiang and twenty-five frets; touch anywhere near a string and the nearest stop sounds, drag across the strings to strum | `App/FretboardView.swift`, `App/PipaGeometry.swift` |
| Technique buttons | Strum up (fu), strum down (sao), tremolo (lun), tan-tiao (弹挑) and damping, each triggering on the sample-accurate event queue. Continuous mode keeps lun and tan-tiao running while a tap moves them to a new string or stop; the position panel gives exact high-register stops | `App/PipaView.swift`, `Audio/PipaAudioCore.swift` |
| Recorded stopped notes | Eleven frets on each string, measured from recordings of the instrument, played as themselves at the 44 anchors instead of the fitted note. Off by default since v2.34 and can be switched on in the playing settings; the other 84 positions keep the 2.0.0 notes, so the two ways of reaching a note can be compared by ear | `Core/PipaRecordedNotes.swift`, `Core/PipaRecordedPlayer.swift` |
| Timbre and volume | On the waveguide the brightness slider moves the loop low-pass of all four strings; on the modal model it tilts each mode's weight around 1 kHz, (f / 1000 Hz)^tilt, and the pluck-position control reweights the modes by the pick's node. Both act on the next pluck, and the volume slider moves master gain | `Core/PipaString.swift`, `Core/PipaKitSynth.swift`, `Audio/AudioEngine.swift` |
| Viewing audio | The viewing page has a bundled background-music track. It shares the audio session with the instrument but is not part of the instrument sound and is not published in the repository | `App/PipaSplatView.swift` |
| Offline renderer | Command-line tool that verifies tuning across the whole range and writes the seven demo WAV pieces | `Renderer/main.swift` |
| Real-time safety | Lock-free event queue, allocation-free render thread, deterministic excitation source | `Audio/PipaAudioCore.swift`, `Core/PipaString.swift` |

## Tech Stack

- Swift 6 with SwiftUI for the interface; the DSP kernel is pure Swift with no third-party audio dependency
- iOS 17 or later, iPhone and iPad, real-time rendering through `AVAudioEngine` and `AVAudioSourceNode`
- `vDSP_conv` from the Accelerate framework for the commuted-synthesis convolution
- 48 kHz preferred session rate; the source node follows the engine's real output format, and pitch is defined in Hz so any rate stays correct
- The offline renderer is plain Swift compiled by hand with `swiftc`, outside the Xcode target
- The 3DGS viewing page is a `WKWebView` running a self-contained HTML/WebGL viewer with the splat embedded as base64, so it needs no network. The photographed projection and the playing board are SwiftUI Canvas views; the playing board keeps its strings, 32 stops and hit testing in `App/PipaGeometry.swift`. The playing path has no third-party drawing dependency; the splat viewer is a bundled asset

## Project Structure

Below is the published tree. `Scanning/`, `Models/`, `UIBackups/`, `UIPreviews/`, `.push-prep/` and `.backups/` stay on the local disk and are not in the repository.

```
ElectricPipa/
├── Core/                     # Pure Swift DSP kernel, no third-party dependency
│   ├── PipaTuning.swift      # Standard tuning, 6 xiang + 25 frets (32 positions), pitch conversion
│   ├── PipaString.swift      # Single-string digital waveguide, with the three fixes
│   ├── PipaBody.swift        # Low-shelf filter, five peaking resonances, commuted synthesis, Biquad
│   ├── PipaSynth.swift       # Four-string engine, sympathetic coupling, technique scheduling
│   ├── PipaSoundEngine.swift # The interface both sound models implement
│   ├── PipaKitModel.swift    # ElectricPipaKit 2.0.0 pack and final6 layers: decoding and validation
│   ├── PipaKitVoice.swift    # One note: 17–30 oscillators, envelopes, attack layer, pluck weighting, damping
│   ├── PipaKitSynth.swift    # 128 pre-built voices, one active slot per string, sympathetic resonators, mono mix
│   ├── PipaRecordedNotes.swift # Reads the measured stopped notes and measures their pitch
│   ├── PipaRecordedPlayer.swift # Plays a recorded note at the pitch the app names
│   ├── RecordedNotes/        # Twelve recorded takes and their provenance
│   ├── KitResources/         # clean.json, attack.json and attack-residuals.bin (ElectricPipaKit 2.0.0 + final6)
│   └── WavFile.swift         # 24-bit WAV reading and writing
├── Audio/
│   ├── AudioEngine.swift     # AVAudioEngine real-time rendering, session and render block factory
│   └── PipaAudioCore.swift   # Lock-free SPSC event queue and sample-accurate scheduling
├── App/                      # SwiftUI interface
│   ├── Assets.xcassets/      # Front and back photographs of the instrument
│   ├── ElectricPipaApp.swift
│   ├── PipaView.swift        # Two stages: browse (3DGS) and play (2D board)
│   ├── PipaSplatView.swift   # WKWebView host for the self-contained 3DGS viewer
│   ├── SplatResources/       # The splat viewer HTML; background music stays local
│   ├── Pipa3DBrowseView.swift # Photographed projection fallback, hotspots and bilingual notes
│   ├── PipaPartAnnotations.swift # 11 named parts on front/back/side, bilingual craft notes
│   ├── FretboardView.swift   # 2D photo Pipa panel: soundboard, strings, stops, touch gestures
│   ├── Pipa3DGeometry.swift  # 3D geometry for the fallback: string segments, fret planes, camera, ray cast
│   ├── PipaGeometry.swift    # 2D panel geometry and hit testing
│   ├── Pipa3DBoardView.swift # Earlier 3D playing board, kept for reference
│   └── Info.plist
├── Scripts/                  # Verification, recording analysis and parameter fitting
│   ├── compare-sounds.swift
│   ├── verify-ui-geometry.swift
│   ├── verify-3d-geometry.swift
│   ├── verify-3d-app-geometry.swift
│   ├── verify-force-model.swift
│   ├── verify-kit-model.swift # 2.0.0 + final6: package integrity, open-string attack ratios, 44.1 kHz, controls
│   ├── kit-fixtures/         # Golden samples from ElectricPipaKit 1.0.0, kept for reference
│   ├── export_attack_layer.py # Recomputes the 44 final6 residual layers from the stage-3 recordings
│   ├── export_fret_anchors.py
│   ├── inspect-recordings.py
│   ├── pack_recordings.py
│   ├── prepare_back_asset.py
│   ├── verify-recorded-pitch.swift # Checks the measured pitch of the recorded notes
│   ├── verify-recorded-playback.swift # Checks the pitch after the note is stretched
│   ├── render-recorded-compare.swift # Renders the recorded and the model path side by side
│   └── fit/                  # Per-string and body fit from measured harmonics
├── Docs/                     # Maps and figures of the instrument and the recordings
├── Recordings/               # Recording protocol, session notes and fitted parameters
├── INTEGRATION_2026-12-10.md # The write-up of the recorded stopped notes
├── UI-UPDATE.md
├── Renderer/
│   └── main.swift            # Offline renderer, tuning verification, demo WAV output
├── PipaAudio/                # Written by the renderer when it runs
├── pipa_A.jpg
├── pipa_B.jpg
└── ElectricPipa.xcodeproj    # Standard Xcode project, runs with Cmd+R
```

## How to Run

**The app**

1. Open `ElectricPipa.xcodeproj` with Xcode 16 or later.
2. Pick an iPhone simulator or a real device and press Cmd+R.
3. The first sound needs one user gesture, a tap on the board, because the audio session is configured as `.playback` and iOS requires it to start from a gesture.

**The offline renderer**

```
xcrun swiftc -swift-version 6 -o PipaRenderer \
  Renderer/main.swift Core/*.swift -framework Accelerate
./PipaRenderer --out ./PipaAudio
```

It prints the tuning verification tables and writes the seven WAV pieces.

> Note: the Bundle Identifier is `com.zehuiwu.electricpipa`. Swap in your own team's identifier before shipping.

## Version History

Each round below was driven by something the previous round could not do. The first three rounds all ran into the same real-time crash, and the first two fixes turned out not to be the root cause; the third one was. The trail is kept in full because it shows how the fault was actually narrowed down.

### v1.0 · First complete edition (2026-10-17)

- Karplus-Strong digital waveguide with the three whole-range fixes, five-peak body model and commuted synthesis
- Four-string engine with per-string timbre gradient, technique scheduling and push-pull bends
- iOS app with a 4 × 32 touch board, technique buttons and brightness and volume sliders
- Offline renderer with whole-range tuning verification: open strings ±0.2 cents, 128 positions 0.00 cents analytically, high register ±0.5 cents
- 10 Swift files, seven 24-bit WAV demo pieces

### v1.1 · Real-time thread safety (2026-10-17)

- Triggering a sound crashed the audio thread with `AURemoteIO::IOThread: EXC_BREAKPOINT`. First hypothesis: the render callback broke real-time rules, with a per-frame heap allocation, an `NSLock` and a locking random source all on the IO thread
- The event queue became a lock-free SPSC ring buffer with `OSMemoryBarrier()`, and every synth write, brightness and master gain included, moved onto the render thread so the main thread only queues intent
- The pluck excitation moved from `Float.random` to an xorshift32 source: deterministic, no allocation, no locking
- Verified with an independent DSP stress run of 510,000 samples across the whole range: zero NaN, zero crash. The crash survived, so this was hardening rather than the fix, but it is kept

### v1.2 · Audio graph assembly (2026-10-17)

- Second hypothesis: the graph itself. The source node was hard-wired to mono at 48 kHz and connected to the main mixer node, which on iOS 26 is a spatial mixer, so a sample-rate and channel converter sat between source and output and CoreAudio judged its input buffer list bogus
- The session is now activated first, the real output format is read from `engine.outputNode.inputFormat(forBus: 0)`, the source node is built with that explicit format, and it connects straight to the output node. The DSP kernel is rebuilt at the real rate
- Verified on macOS with a real `AVAudioEngine` and `AVAudioSourceNode`, which ran clean and ruled out the DSP algorithm as the cause. The crash survived this too, which finally pointed away from the graph

### v1.3 · Swift 6 actor isolation, the actual cause (2026-10-17)

- With the algorithm and the graph both cleared, the crash was reproduced in the sandbox: a UIKit probe app driving the project's own `AudioEngine.swift`, launched without a debugger so the crash landed on disk as an `.ips`
- The backtrace ran through `libdispatch` and `libswift_Concurrency`, and disassembling the render closure showed it calling the lazy protocol witness accessor for `Swift.MainActor`. The closure, written inside the `@MainActor` start method, had inherited MainActor isolation, and `MainActor.assumeIsolated` trapped when CoreAudio called it from the IO thread
- The render block is now built in a `nonisolated` static factory, free of any actor isolation. Verified end to end with the probe driving the project's own `AudioEngine.swift` through strum, single pluck, tremolo, bend and damping: zero crashes

### v1.4 · English comments and bilingual README (2026-10-17)

- All code comments moved to English, with the two crash-level findings from contribution 6 written up in the code
- README rebuilt as English first with the full Chinese edition following, both covering the same sections

### v1.5 · Field context and the differentiable roadmap (2026-10-17)

- Added a field-context section to the README: where the 1983 core sits in the field, the 2020-2025 differentiable physical modelling line of work, and why the core stays physical instead of becoming a neural waveform model
- Upgraded the planned parameter identification from manual estimation to differentiable fitting, with the 2025 literature that motivates it

### v1.6 · A real instrument panel (2026-10-19)

- Replaced the grid position board with a vector-drawn Pipa: half-pear soundboard with wood grain, four strings with sag, six xiang on the neck, twenty-five frets on the soundboard, bridge with four string seats, and tuning pegs. Everything is a SwiftUI path, no image assets
- Stop positions are placed at 2^(-n/12) of the open string length, exactly as on the real instrument. A touch anywhere near a string sounds the nearest stop, and the touch point along the string becomes the excitation point of the pluck, so timbre follows where the finger lands
- The plucked string shimmers, the stop position lights up, and a sideways drag across the strings still strums. The header shows the current stop as string, position and note name
- New `App/PipaGeometry.swift` holds the panel geometry and hit testing; type-checked against the iOS simulator SDK in the sandbox, and the two UI views verified through macro-stubbed copies since SwiftUI macros cannot expand in the sandbox

### v1.7 · Animated strings and the tan-tiao stroke (2026-10-19)

- Every string now carries a live vibration animation: a decaying envelope times a fast oscillation phase, drawn as a swinging curve whose mid-point swings sideways and settles, so plucking a stop position visibly rings the string.
- Strum (fu/sao) and tremolo (lun) animate the strings in sequence or in a sustained ring, matching the audio order and spacing. A sideways drag across the strings triggers the same animation through the new `onStrum` callback.
- Added tan-tiao (弹挑): one string struck twice in quick succession, first outward then inward about 85 ms apart, with the string visibly snapping back and forth. `AudioEngine.tanTiao` schedules the two plucks with slightly different right-hand positions, and a new 弹挑 button drives both the sound and the reversed animation.

### v2.0 · Photo-derived instrument panel (2026-10-20)

- The vector Pipa panel is replaced by a photo-derived instrument asset: the real instrument photo is cropped to its alpha bounds and becomes the board, so the drawn surface and the touch coordinates share one source of truth
- A light, Chinese-inspired interface replaces the earlier dark theme, with a large-target note panel that shows the current stop as string, position and note name
- See [UI-UPDATE.md](UI-UPDATE.md) for the full UI change log

### v2.1 · 3D rotatable board, photo texture and real-device audio (2026-11-13)

- New `App/Pipa3DGeometry.swift` upgrades the 2D panel constants to four 3D string segments and 32 fret planes, with a perspective camera, ray-cast hit testing and a procedural pear-shaped body outline
- Verified 32,256 hits across 4 screen sizes × 21 angle pairs × 3 view transforms; the 3D round-trip error is zero, and the legacy 2D lookup collapses to 7% accuracy once the model is dragged, which is what motivated the upgrade
- New `App/Pipa3DBoardView.swift` is a drop-in for the photo board with the same interface: rotatable (±20° yaw, ±14° pitch) and pinch-zoomable (0.85×–1.6×), carrying the string/fret animations, note labels and cinnabar hit marker. The real instrument photo is texture-mapped onto the 3D body through a horizontal-band affine approximation — exact on the front view, under 1 pt residual when tilted
- `AudioEngine` is now robust on real devices: the audio core is optional, `ensureStarted()` returns a Bool and writes a `startupError`, and all six play-entry points guard against a failed session instead of force-unwrapping and crashing on the first pluck. Audio pre-starts on appearance, with a visible error banner on failure
- `Info.plist` addressed the iPad multitasking orientation warning and dropped the legacy `armv7` capability; the current build declares all four interface orientations and no longer sets `UIRequiresFullScreen`
- New `Scripts/`: `verify-3d-app-geometry.swift` (regression for the shipping geometry), `verify-3d-geometry.swift`, and `export_fret_anchors.py` (semantic-3DGS 32-fret anchor export used in the interaction study)

### v2.2 · Fitting the instrument from its own recordings (2026-11-16)

- Recorded three takes of the four open strings on my own Dalbergia cochinchinensis Pipa at 48 kHz / 24 bit, with the protocol and session notes kept under `Recordings/`
- Settled the measurement method after two false starts: comparing band-averaged dB made a sympathetic resonance on the fourth string look like a missing fundamental, and an unweighted Goertzel window read the silent lead-in. The fit now compares narrow peaks at each harmonic against the strongest harmonic, which confirmed the tuning instead of fighting it
- Corrected the tuning table to the real instrument: A2 / d3 / e3 / a3 rather than the octave-higher set. Loop brightness, 60 dB decay and pluck position are now per-string values measured from the recordings instead of one midpoint shared by all four strings
- Added a low-shelf stage ahead of the five body peaks and fitted them together. A narrow notch at 219 Hz was rejected because it would carve a hole in the scale. The four open strings now decay at rates within a few dB per second of the real instrument

### v2.3 · A viewing page for the instrument, a 2D board for playing (2026-11-16)

- Split the app into two stages: it opens on a rotatable 3D viewing page, then leads into a 2D playing board. Plucking and strumming happen only in 2D, so a sideways strum can no longer be mistaken for a camera rotation
- The viewing page turns a full 180 degrees. Front and back are textured from photos of the real instrument; the back photo is cut out from a separate shot and shares the front's coordinate frame. The side shows the rib band between soundboard and back
- Rewrote the part semantics for the three faces: seven parts on the front, three on the back, one on the side, each with a bilingual note on the craft and the culture behind it, from the ruyi head and the phoenix platform to Zhu Zaiyu's twelve-tone equal temperament and the Pipa Xing. Static dots became breathing points of light; a tap reveals the part name, a second tap opens the note
- Recalibrated the hotspots against the photos: the front peg anchor had been sitting in empty space and the xiang anchor fell between two strips. A return button on the playing board goes back to the viewing page

### v2.4 · Letting the recordings set the pluck and the ringing (2026-11-17)

- The comb notch left by the plectrum was pinned to an integer delay and a fixed depth. Both are now continuous: the notch lands at the measured point between samples, and each string carries its own depth. A hard pick digs a deep notch, a thick wound string smears it; the fit decides which is which. Against the Swift kernel itself the weighted harmonic error dropped from 286 to 229, with the Zhong string's ninth harmonic moving from +22 dB to +1.8 dB of the recording
- Plucking one string now drives the other three through the shared bridge. Six couplings, one per pair, came from narrow peaks at the other strings' fundamentals in the same takes: a 110 Hz peak during a 220 Hz pluck can only be the Chan string answering. The direct voice and the ringing voices are rendered separately through the same body filter, which is exact because the filter is linear
- The new voices are quiet and slow to build, so they do not disturb the fitted attack. Rendering all four strings through the real Swift kernel, adding them cut the cross-string peak error from 66 dB to 6 dB while leaving the direct-string harmonic error unchanged. The fit and the app now run the same numbers

### v2.5 · Steel where the recording has steel (2026-11-17)

- The brightness fit left the Zi string's loop filter too dark, rolling off the 8-12 kHz partials that give a steel Pipa its edge. On the recording those partials sit 22.8 dB above the model; on the old synth they sat 20.6 dB below it. The Zi string now pins its loop coefficient directly instead of deriving it from brightness, leaving the other three on the fitted route. Its high band moved to within 4.7 dB of the recording while every other string stayed byte-for-byte the same

### v2.6 · The shape of the first 30 milliseconds (2026-11-17)

- The old attack was a monotonic cosine ramp a few milliseconds long. It could not produce the overshoot a real pluck has, and it was too short to hear. Comparing Hilbert envelopes across the takes showed the recorded attack rises over 8-12 ms to about 1.4 times its steady level, then settles back by 20-30 ms
- The onset is now a transient gain measured from the recording rather than a guessed ramp. It rises past unity and falls back, following the fitted curve at 1 ms resolution. Past 30 ms it is exactly one, so the steady spectrum is untouched: comparing the real Swift kernel with and without it, every harmonic from 100-300 ms is identical. The attack envelope error against the recording dropped by about a third
- The gain is applied per string inside the synthesiser before the body filter, so the fitted spectral shape and the sympathetic voices are left alone

### v2.7 · The instrument as it was measured (2026-11-18)

- The four open strings now sound from a modal model fitted to the takes instead of the waveguide: 44 to 90 partials per string, each with a fast and a slow decay, split pairs for the beating, a stereo gain and phase per partial, and a 1.5 s residual layer. Against the accepted 24-bit audio of the same take the worst sample differs by 6e-10, which is that file's own rounding
- The fit measured the open strings at 110.585, 147.19, 165.255 and 221.44 Hz, four to eleven cents above A-d-e-a. Each string is pulled onto the equal-tempered table so the note readout, the tuner and the ear agree; the partial stack is scaled from there for every stop position, and the pluck point weighs each partial by the node under the pick, which is the identity at the spot the fit was measured at
- Brightness became a spectral tilt and 止音 a fast fade, while the event queue, the roll clock, the sympathetic couplings and the render block are unchanged. The waveguide is still in the app and switchable in the playing settings, so both models can be heard on the same phrase
- Verification in `Scripts/verify-kit-model.swift`: 17 golden samples per string within 1.2e-9, open strings and sampled frets within 3 cents by autocorrelation, a running roll silent 100 ms after 止音, four voices at 20 times real time, about 5% of one core on an M-series Mac, and a 44.1 kHz device keeping pitch and level (0.1%) once the residual is resampled
- Fixed on the way: the touch position was mirrored. The audio side measures the pluck point from the bridge, the board measured it from the nut, so tapping by the bridge used to sound like tapping by the xiang

### v2.8 · Why the instrument went quiet after a few plucks (2026-11-18)

- A bug that only showed on a real device: after three or four plucks the strings stopped sounding, and 止音 brought them back for another few. The cause was the render callback overrunning its deadline, not the audio session. CoreAudio said so directly with `IOWorkLoop: skipping cycle due to overload`, and it was right: the Debug configuration compiled the synthesis loop unoptimised, where one ringing string alone needs more than the time a buffer allows, and every string struck added its own 44 to 90 partials to that load for good
- Two changes. The Debug configuration now optimises Swift like Release does, which is the difference between 384% and 5% of one core for four strings; and a voice releases itself once its partials and residual have faded below -120 dBFS, so a string that has gone quiet stops costing the render thread anything until it is struck again
- The sound is unchanged: the same 39 checks still pass, golden samples still within 1.2e-9, and the release only fires at a level below the speaker's own noise floor
- The console probes are quiet again. What is left prints only when the render thread produces no samples while a voice is sounding, which is the one condition that used to be invisible


### v2.9 · A scan of my own instrument in the viewing page (2026-11-23)

- The viewing page gained a cube button that opens a WebGL viewer of a 3D Gaussian scan of my own Pipa, rebuilt from 115 photographs. The model was cut out of a larger scan of the room, leaving the instrument alone, with the hanging rope trimmed away
- The viewer ships as one self-contained HTML file with the model embedded, so it runs offline on the device with no server. It runs smoothly on a real iPhone and iPad
- Getting it into WKWebView took a few fixes. The page loads from a string instead of a file URL to avoid the sandbox error, resource lookup accepts both group and folder-reference layouts, and the web gestures no longer swallow touches, so dragging rotates the instrument. The overlay layers let taps through to the canvas
- The app now declares all four interface orientations

### v2.10 · Eleven parts, and a walk from front to back (2026-11-25)

- The hand-written viewer gave way to PlayCanvas's annotated viewer. All eleven part notes from the viewing page moved onto the scan: seven on the front, three on the back and one on the side, each keeping its Chinese and English text
- A scan has no real depth, so back and side hotspots used to show through on the front and pile up on one another. Hotspots are now filtered by face, so only the seven front parts appear until the instrument is turned, and a vertical bar on the right lists the parts by face
- The opening view starts at the front and the automatic turn runs front, side, then back. Clicking a part now aims the camera at that part itself and moves in, so the bridge block, the back board and the head sit near the middle of the frame instead of disappearing behind their labels

### v2.11 · Notes that stay off the instrument (2026-11-27)

- Eight of the eleven parts now sit at half the camera distance, with a narrower field of view. The soundboard, the back board and the side keep the wider view, because those three are about a whole face of wood rather than a single part
- Every note is pinned to its own side of the hotspot, left or right, above or below, each with its own gap, so the text falls on black background instead of across the grain. Giving all eleven the same placement was what herded them into one column beside the instrument
- The note box is measured from the viewport width and stops short of the part list on the right, which it used to slide under on a phone. The first width is set the same frame the text changes, so the side is chosen against the size the box will actually have
- The viewer opens on a three-quarter front with the instrument turning toward the viewer, rather than already facing away by the time the first frame appears

### v2.12 · Both views fit their frames (2026-11-28)

- The viewing page opens at 0.9 zoom, so the head no longer touches the top edge and the whole instrument sits inside the frame. The reset button returns to that same scale
- The scan opens full screen rather than in a card. Its opening camera moves closer and centres on the instrument, so the scan fills about nine tenths of the height while the part list on the right stays clear

### v2.13 · Two notes placed by hand (2026-11-28)

- The head and phoenix-platform notes now have their own horizontal offset in addition to the side, vertical alignment and gap. Each box lands where it was asked to on the reference iPad frame instead of sitting a fixed distance from its hotspot
- The offset is applied after the side is chosen and before the viewport clamp, so the box still stays inside a phone screen and clear of the part list

### v2.14 · A clear close button and a note below its part (2026-11-30)

- The head fret note now sits below its hotspot instead of across the neck, in the open space beside the instrument
- The scan sheet drops its inline title, which used to sit on top of the head of the instrument. The close button becomes a white capsule with dark text so it reads against the dark scan

### v2.15 · Notes sized for the phone (2026-11-30)

- The close button stays hidden until the scan has actually rendered, then fades in as a low-contrast outline; it no longer flashes over an empty dark screen while the model loads
- The head and fret notes are wider, so their text wraps into a few readable lines instead of a narrow column. The soundboard note moves below and to the right of its hotspot
- The side a note opens on is now decided after its horizontal offset is applied, and the right edge follows where the part list actually sits. Notes above or below the list can use the full screen width without flipping across the instrument

### v2.16 · A calmer scan page (2026-11-30)

- The scan page can play background music once the model has finished rendering. A small note toggle sits beside the close control; the audio ships with the app bundle, not the repository
- The close control used to wait out a fixed 15-second timer because the page never reported that rendering had finished. It now listens for the renderer's own loaded signal and appears about five seconds after the scan comes up, when the model is actually ready
- The eleven hotspots are renumbered to follow the viewing route: 1-7 across the front, 8 for the body from the side, and 9-11 across the back. Each note is placed against the instrument's outline on a phone screen, with the head, frets, pegs and back panel sitting in the open space beside their part

### v2.17 · Paying the first-anchor cost before it is asked for (2026-12-01)

- The scan page stuttered once and only on the first hotspot, and the background music broke up with it. Clicking the hotspots in the opposite order moved the stutter to whichever one came first, so it belonged to the first click rather than to a particular part
- It was three costs that only happen once per page load: the near-detail LOD layer decoded and uploaded to the GPU, the first annotation's Chinese text laid out for the first time, and the animation track handing the camera over to the orbit controller. Measured on a warm cache the LOD upload dominates, at four to six times the steady-state frame
- The engine counts down to releasing an LOD file in frames, keeping it 100 frames after it stops being used, so a warm-up that walks away and waits undoes itself. The parked page suspends the frame loop, and with no frames the count never advances, so the near detail stays resident
- The page warms up behind a black loading cover: it flies to the first hotspot, holds while the detail settles, returns to the overview, then reports ready. The cover stays opaque for the whole of it, so the walk is never on screen
- In this version the app loads the page at launch behind the main interface and suspends its frame loop once it is ready. Opening the scan page hands over a page that is already warm, so the first hotspot no longer pays for a first time that has already happened
- Music no longer ducks per flight: it plays through, since the move itself is no longer the expensive part

### v2.18 · The scan page always starts from the same place (2026-12-02)

- Leaving the scan page after tapping a hotspot and coming back left the instrument frozen at that close-up, which read as a stuck page. Opening it now returns the camera to where it started and sets the slow rotation going again
- The reset also clears the annotation that was selected: the note beside the instrument, the numbered part that was highlighted in the route on the right, and the filter that keeps only the hotspots of the side you were looking at

### v2.19 · Backing out of the first-anchor workarounds (2026-12-02)

- The stutter on the first hotspot was still there on a phone, so every attempt to pay that cost early has been taken back out. The scan page no longer warms up behind the loading cover, no longer flies to a hotspot and back before it reports ready, and the app no longer loads the page in the background at launch
- The engine releases a detail file a hundred frames after the camera stops needing it, so a warm-up that walks away and waits undoes itself. Suspending the frame loop kept the detail resident, but the page still had to be loaded twice over: once at launch, once when the phone got around to opening it
- Keeping the detail resident for the whole session by raising that frame count did not help either, and the stutter came back unchanged
- What is left is the plain behaviour: the page loads when you open it, reports ready when the model is there, and the first hotspot costs what it costs. The reset from v2.18 stays, since it is about where you land rather than how fast you get there
- The music is never paused for a camera move

### v2.20 · The force of the strike, and a second batch of recordings (2026-12-08)

- Recorded the four open strings at three levels of force, soft, medium and hard, three takes each, and then the same four strings at three positions along the neck: a fifth above the open string, a twelfth, and two octaves. With the earlier takes that is 89 files of cut audio and 20 minutes of it, drawn from 13 original recordings totalling 42 minutes. Every file is 48 kHz, 24 bit, stereo, cut from the original by speech timestamp and by an energy envelope rather than by hand
- The four stopped positions turned out to land in a clean ladder, the same on all four strings: a fifth, a twelfth and two octaves above the open string. The announcements did not name the frets, so the positions were measured from the recordings themselves
- Force turned out to change the timbre, not only the loudness, which the engine had assumed. On the Zi string a soft and a medium pluck both put their strongest partial at the fourth harmonic, but a hard pluck moves it to the third and lifts the fifth and sixth by up to 13 dB. The attacks of the three levels are nearly identical; the three settle into different spectra afterwards, so the difference is in the note rather than in the stroke
- The brightness, the pluck point and the depth of the comb notch are now fitted per string and per force level, against the settled part of the note between 0.15 and 0.50 s after the attack. The comb notch matters as much as the brightness: it is what keeps the upper partials down, and a harder stroke fills it in. A hard stroke also pulls the string up in pitch, by about a quarter of a semitone on the Zi string and an eighth on the Chan string, and the engine now does that too
- A harder stroke also changes how fast a stopped note dies, and the old rule had it backwards: it slowed the note down, while the recordings show a note a fifth above the open string falling about 1.2 times as fast, a twelfth about 1.35 times and two octaves about 1.6 times. The rate now follows the logarithm of the position rather than the position itself, because what sets it is the tension in the string and not how much of it is left to speak
- The fit had a defect worth recording. The decay error was measured in dB per second and normalised by ten, which left it an order of magnitude weaker than the harmonic error, so the optimiser was free to leave the decay wherever the bound was. It had ended up at the top of its range. With the decay error scaled to the same units as the harmonic error, the fitted decay of the Chan string came down from 40 s to 11.6 s and its rendered decay rate came within 2 dB per second of the recording
- The recordings of November and December turned out to use different pluck points, about 0.145 and 0.18 of the speaking length, and the two sets of parameters do not fit each other: each is better on the session it was measured in. The December batch is the one in the engine now, since it is the more recent playing and it carries the force levels and the stopped notes as well. The room noise is identical between the two, so the difference is in the playing and not in the recording setup
- The Zi string used to carry a correction that overrode its loop filter so that the 8-12 kHz partials of a steel string would survive. With the brightness now fitted against the force levels and the comb notch fitted alongside it, that correction is no longer needed: against the recordings it made the Zi string worse. It is now zero on all four strings, and the brightness of the Zi string follows the force of the strike like the others
- Measured against the force-level recordings, on the harmonic series of the settled part of the note, the weighted harmonic error of the four strings fell from 88.7 to 42.0. The two sets of parameters are each better on the session they were measured on: on the November takes the old parameters score 72.0 and the new ones 84.5, which is why the December batch is in the engine and the November one is not. The Swift kernel itself, rendered and measured the same way on a single note, scores 63.1
- The note readout and the tuner are unchanged by the pitch that the force adds, because both report the position that was asked for rather than the pitch that came out of it. A hard strike therefore sounds a little sharp against its own label, which is what the instrument does as well
- The offline tuning check now plucks at the softest recorded force, because a hard stroke pulls the string up in pitch and the check is about the delay line rather than about the playing. It still lands within 0.1 cents on the four open strings and 0.00 cents on all 128 positions

### v2.21 · The recorded stopped notes (2026-12-10)

- The app could reach a stopped note two ways before: the fitted model shifted up by the number of frets, which is a rule rather than a measurement, and nothing else. There are now real notes for three positions on each string, and they can be played instead
- The recordings came with the positions labelled low, middle and high on the neck. Measured against the open string they come out a fifth, an octave and two octaves above it, on every string alike, which puts them on the fifth, the twelfth and the twenty-fourth fret. Each recording sits a few cents above the equal-tempered pitch of its fret, the way a finger a little to one side of the fret does, so it is stretched onto the pitch the app names when it plays — the same treatment the fitted open strings already get
- The recordings are played inside the app's own render loop rather than through a separate player, so the mix goes through one path and the master gain applies to them as it does to everything else. A note that is already ringing keeps the tone it was struck with
- The setting is on by default. It is a comparison between two ways of reaching the same note, and the choice belongs to the player
- Reading the recordings takes long enough to be felt on the main thread — twelve recordings of eight seconds each, and every one of them has to be measured before it can be played at the right pitch. The reading now happens in the background as soon as the engine exists, so turning the setting on is instant
- The measurement of a recorded note is done in the time domain over the lags that matter. A transform would be faster in principle and was tried first, but the version that came out chose the wrong peak on notes whose second partial is the loudest, and a wrong pitch here means every recorded note plays out of tune
- Eight experimental loudness layers came with the same package and are not in the app. They are the synthesised note spectrally shaped towards the recordings rather than a recording, and they switch between three levels with no interpolation between them. Whether they are worth having has to be settled on a device, with headphones and with the speaker. The files are kept under `Recordings/VelocityCandidates/` and are not published. The measurement behind the three positions, the verification numbers and the rest of this integration are written up in [`INTEGRATION_2026-12-10.md`](INTEGRATION_2026-12-10.md)

### v2.22 · The recorded notes that sound, and what sits next to them (2026-12-12)

- Turning the setting on made the three recorded positions silent, and the cause was mine: the player carried its own on/off flag and nothing ever set it, so the note took the recorded path, found nothing to play and stayed quiet. There is one switch now, held by the synthesiser, and a position without a recording falls back to the model instead of going silent
- A note that had been ringing for about four seconds used to stop the app. The playhead advanced in single samples while the interpolation read the buffer as if those samples were frames, so it ran off the end of the recording. Both are counted in the same unit now, and a recorded note can ring for as long as it likes
- Reading a recording no longer allocates or locks on the audio thread: the note is taken straight out of its slot by index, and there is only one take of each position to choose from
- With that fixed the seam became audible, and it can be measured instead of guessed. On the middle string the model path has no fundamental in the octave positions: 53 dB below its strongest partial at the twenty-fourth position and 71 dB below at the twelfth. The recording carries it at the level of the strongest partial. The model was fitted on the open strings, where the fundamental is the strongest thing there is, so scaling the stack up for a stopped note leaves that note without its own base
- That is why the three recorded positions sound like a different instrument from the notes around them, and why the gap is one of kind rather than of amount. The way out is more anchors: six positions spaced three semitones apart, each one stretched over its neighbours, so the recorded timbre holds everywhere instead of only at three points
- The three that exist are the fifth, the twelfth and the twenty-fourth position — xiang five, pin six, pin eighteen. The ones still to record are pin three, pin twelve and pin twenty-two, which are the ninth, the eighteenth and the twenty-eighth position. The map is drawn on the front photo of the instrument in [`Docs/recording-anchors.png`](Docs/recording-anchors.png)
- Before recording anything, the cheap test comes first: let each anchor stretch over its neighbours and listen to whether the seam closes. If it does, the gap is only about how many anchors there are; if it does not, more recordings will not fix it and the problem is somewhere else
- The write-up of the integration, the measurement behind the three positions and the verification numbers are in [`INTEGRATION_2026-12-10.md`](INTEGRATION_2026-12-10.md)

### v2.23 · Three recordings, twenty-eight positions (2026-12-12)

- The three recordings used to answer for three positions and nothing else. A recording stretched by up to five semitones keeps its timbre, so each of them now answers for its neighbours as well: the fifth covers the first to the tenth, the twelfth the seventh to the seventeenth, the twenty-fourth the nineteenth to the twenty-ninth. Twenty-eight of the thirty-one stopped positions are played from a recording now. The recordings used to be islands with a model note on either side; they are now stretches of the neck, and the model is left with three positions
- The stretch is done by resampling, so only the pitch moves. A recording taken by a finger a few cents away from the fret is stretched onto the pitch the app names, which is the treatment the fitted open strings already get
- A stretched note now ends when the recording ends, not after a fixed number of output frames. Before this, a note stretched down would have lost the last sixth of its tail and a note stretched up would have ended early. The durations now follow the rate: 8.00 s at the recorded pitch, 9.51 s stretched down three semitones, 6.73 s stretched up
- The twelve recordings did not come out at the same level either: 12.6 dB apart from one another, with the quietest one needing a 12 dB lift to match the model at the same note. So the seam was loudness as much as timbre. Each recording is now trimmed to the level the model puts that note at, and the two paths agree within 2.7 dB everywhere, most of them within a decibel. The largest trim is on the top position of the first string, where the take is simply quiet; the room noise in these takes sits 39 to 56 dB below the note, so it does not come up with it
- The positions that still follow the shifted model are the open string, the twelfth pin, and the twenty-fourth and twenty-fifth pins. There the fundamental is still 30 to 70 dB below the strongest partial, which is what the seam sounds like
- Two more recordings would close them: the twelfth pin and the twenty-second pin. With the reach at four semitones the six anchors then cover every stopped position but the first xiang
- Checked by rendering all 128 positions of the four strings through the app's own kernel and by matching every rendered position against the three recordings it could have come from: each one is the nearest recording, resampled, and the three positions that keep the model match none of them
- The recordings do not all carry a fundamental, and the seam follows that rather than the position. On the raw files the fundamental of the stopped note sits 43 to 55 dB below the strongest partial at the fifth position, 22 to 36 dB below it at the twelfth, and is the strongest partial itself at the twenty-fourth, on all four strings alike. The model path has none either: the fitted open-string stack holds no partial at the fundamental for three of the four strings, because the open-string recordings do not carry one either. So the two paths agree where the recording is thin — 11 to 14 dB of profile difference at the fifth position — and differ most where the recording is full: 12 to 34 dB at the twelfth and 23 to 31 dB at the twenty-fourth
- The fundamental of a stopped note grows while the note rings. On the fifth position it comes up from 54.6 dB below the strongest partial at the attack to 30.9 dB two seconds later and 23.5 dB at five seconds, so the two paths agree at the attack and drift apart as the note rings
- The recording chain is the likely reason the low positions have no fundamental: the microphone sat close to the soundboard, and a panel radiates its own range well and a string's low fundamental poorly. The higher the stopped note, the better the panel carries it, which is why the fundamental is missing at the bottom of the neck and dominant at the top. Re-recording the low positions with the microphone further from the panel would bring it back, and would make the seam there wider, because the model is the one that is wrong
- The three anchors are also kept in a fixed order now. A fret exactly between two recordings has to pick the same one every time the app is launched, and a dictionary does not keep its order

### v2.24 · A scan at the door (2026-12-16)

- The app now opens on the 3D Gaussian splat of my own instrument instead of on the Canvas photo board. The scan is what the instrument looks like; the photo board is kept as a lighter second view behind the photo icon
- The button on the scan page, now labelled 开始体验, used to be a 完成 that only dismissed the page and left the user on the viewing layer. It now goes straight to the 2D playing board, so the path from seeing the instrument to playing it is one tap
- The player carries two ways back to looking: the globe icon returns to the scan, the photo icon opens the Canvas board. Both are also in the settings sheet. The old rotate icon is gone, because there is no longer a viewing page to rotate into
- From the Canvas board the cube icon still opens the scan, and 开始体验 there lands on the player as well. Whichever view a player comes from, that button always ends up at the strings
- The sound picker now names the two voices by role: the measured modal model is marked as the default, the waveguide as the backup. Nothing changed in which one actually sounds — the measured model has been the default since v2.7 and the waveguide still takes over if its resources fail to load. The labels just make the order of preference visible in the settings

### v2.25 · The 2.0.0 fit and the final6 attack, in the app (2026-12-20)

- The default voice is now the ElectricPipaKit 2.0.0 model. The open-string modal engine of v2.7–v2.24 — four presets shifted up the neck, 44 to 90 partials each with a 1.5 s residual — is retired together with its `model.json`, `provenance.json` and four residual layers; in their place `Core/KitResources/` holds `clean.json`, `attack.json` and `attack-residuals.bin`
- All 128 notes — 44 measured, 80 interpolated, 4 extrapolated at fret 25 — come from the one parameter pack: 17 to 30 damped sinusoidal modes per note (24 on average), each with its own frequency, initial phase and piecewise-linear envelope. The pack is byte-identical to the published `clean.json` (SHA-256 18d42c83…) and is checked on load
- The 44 measured anchors carry the fixed-parameter `final6` result of the attack-enhancement experiments: the take minus its time-varying harmonic reconstruction (20% onset at 0.5 ms hop, 26 harmonics in 50 ms / 25 ms least squares), resampled onto the fitted pitch, 3 s long with a linear fade from 2.85 s, added at 2.4× the residual level (1.5 × 1.6). Five anchors near the noise floor — fret 21 on all four strings and fret 9 on the third — borrow a healthy neighbour's layer pitched to the note, the same substitutions as `clean_substitute.py`; the other 84 notes have no take to subtract from and stay pure 2.0.0
- The layers are stored in the raw 2.0.0 voice domain as 12,672,000 bytes of mono Int16, with the scale and provenance of each in `attack.json`, so velocity, 止音, brightness and master gain act on the note and its layer together. `Scripts/export_attack_layer.py` recomputes all 44 layers from the stage-3 recordings
- On the 44 anchors the layer moves the first-15 ms energy error against the recording from 2.96 to 1.57 dB and the spectral-flatness error from 0.0929 to 0.0248, and raises the tail's non-harmonic share on the first string from 1.2% to 32.1% (the recording has 32.9%); the first-4 ms error is 4.02 dB against the plain model's 3.11 dB. Against the final6 chain at 48 kHz the four open strings come out at peaks 0.484 / 0.315 / 0.328 / 0.333 (chain: 0.480 / 0.316 / 0.334 / 0.327) and first-5 ms to steady ratios 5.44 / 4.47 / 3.65 / 3.85 (chain: 5.72 / 4.68 / 3.78 / 4.12), strings 4 to 1. No layer exceeds 0.582 and no combined note exceeds 0.970, so nothing clips
- The new voice plays at any output rate: envelope breakpoints stay in the 48 kHz reference domain and the voice advances a fractional reference position per sample, so 44.1 kHz keeps the attack ratio (3.85 becomes 3.84). Every voice releases by 8 s; 止音 is a 6 ms exponential fade
- Brightness is now a spectral tilt around 1 kHz, (f / 1000 Hz)^tilt with tilt = (value − 0.5) × 0.7, and the pluck-position control reweights each mode by the pick's node against the neutral spot 0.25 of the speaking length (|sin(kπp)| against the neutral value, capped at 2.5, RMS-normalised). Both are exactly the identity at neutral settings, so the default note is the fitted one
- In the engine all 128 voices are built once on the main thread and stored per string and fret; a string holds one active fret and a strike at a new fret silences the previous note at once. Voices and layers are rendered on the audio thread with no allocation, lock or per-sample branching; the sympathetic resonators, bend retuning, the optional recorded stopped notes (now sitting over the 2.0.0 notes at the same three positions) and the waveguide fallback are kept
- `Scripts/verify-kit-model.swift` was rewritten for the new engine and passes: package integrity, the four open-string peaks and attack ratios against the chain, 44.1 kHz, 8 s release, brightness, pluck position, 止音 and voice counting

### v2.26 · Recorded notes on by default, no role labels (2026-12-20)

- The recorded stopped notes now play by default. The 2.0.0 model already covers all 128 positions, so the switch is no longer a comparison between a model and a gap: it lets the real instrument answer for the three positions it was recorded at, and the fitted note answer everywhere else. The recordings load in the background, so the fitted note sounds first and the kernel is rebuilt the moment they arrive — no second tap, and no stale "still loading" notice once they are in
- The two voices in the sound picker are now named plainly — 2.0 模态 and 波导模型. The "default" and "backup" role labels from v2.24 are gone; the order of preference has not changed, only the wording on the control

### v2.27 · Pin 12 finds its recording, and the recorder hum is filtered (2026-12-22)

- Pin 12 was the one stopped position that fell between two recorded anchors. The middle take reached as far as fret 17 and the high take began at fret 19, so fret 18 alone fell back to the fitted model while its neighbours played the real instrument. I widened the middle take to six semitones so pin 12 plays the recording too. All four strings now climb cleanly from pin 11 through pin 12 to pin 13, and the top of the range is untouched.
- The takes carry a steady hum near 48.8 Hz from the recorder. It sat under the note but came through in the tail as a small electrical buzz, in both the recorded notes and the final6 residual. A fourth-order high-pass at 100 Hz now runs over each buffer once, forward and back, at load time and off the audio thread. It takes the hum band down by about 20 dB and leaves every note's fundamental alone; the lowest stopped note loses under half a decibel. There is no phase shift to move the attack, and nothing new runs while playing.

### v2.28 · The stage-3 recordings become the recorded voice (2026-12-23)

- The recorded voice now comes from the stage-3 session (ZOOM0041–0046) instead of the three-position takes of v2.21. That session measured eleven frets on every string — open, xiang 5, and pin 1/3/6/9/12/15/18/21/24 — three takes each. One take per position was chosen by pitch accuracy and tail noise, giving 44 recordings. Every fret in the app uses the nearest one, at most two semitones away, so the playback-rate correction stays within roughly 12% instead of the former 41%, and the four timbre jumps at the old anchor boundaries disappear.
- Each recording is cut to 4.3 s with 0.05 s of silence before the attack, cleaned of the recorder hum and the broad tail hiss off line, and levelled to the 2.0.0 model at the same position so the seam has no loudness step. The bundle replaces twelve 8 s takes with forty-four 4.3 s takes, 34.6 MB in place of 25.7 MB.
- `PipaRecordedPlayer` now knows the real output sample rate and advances its playhead by `48000 / outputRate` as well as the pitch correction. Previously it assumed 48 kHz no matter what the device produced; if the session fell back to 44.1 kHz, the model stayed in tune while every recorded note played about 145 cents flat. Verified at both 48 kHz and 44.1 kHz: the two now agree within 0.1 cent.

### v2.29 · The recorded notes are levelled against the right string (2026-12-23)

- The reference level table used by `Scripts/export_stage3_notes.py` had its four string rows shifted by one. The Swift probe that produced it labelled app strings 0–3 as s3 down to s0 instead of s4 down to s1, and the rows were copied into the table under that wrong label. All 44 recordings were therefore levelled against another string's target, with the largest mismatch on the second string at fret 27, which came out about 7.5 dB quieter than its neighbours and made the upper frets of that string drop away.
- I re-measured the 44 reference levels by rendering the real 2.0.0 engine in Swift with the string labels corrected, rewrote the table, and re-exported all 44 WAV files and the manifest. Every note now sits within 0.89 dB of its intended level, median −0.33 dB, with no clipping limiter hit. The second string at fret 27 gains about 10 dB in the tail and the first string at the same fret loses its excess level. The model itself is unchanged; only the offline export table and the bundled recordings were rebuilt.

### v2.30 · Clean up three upper-fret takes (2026-12-24)

- The third string at fret 27 was quiet because its reference level in `MODEL_RMS` came out as 0.0092, an outlier from the 2.0.0 fit at that anchor (SNR 4.6, fundamental share below threshold), about 8.5 dB below its neighbours at fret 24 and fret 30. It pulled a healthy take down to 0.358×. Replacing that one entry with 0.0255, interpolated between the two neighbours, brings the note back to 0.0493 attack RMS with a 0.433 peak, in line with the two adjacent frets.
- The take selection used to score only pitch error and 2–10 kHz tail noise, which let two flawed takes through. The second string at fret 18 had strong non-harmonic resonances at 541 / 809 / 1349 / 1622 Hz, about 10 dB above the other takes; it now uses take 1, where only the fundamental and its harmonics remain. The first string at fret 27 carried sub-100 Hz rumble at −76.4 dBFS in take 2 and a late spike in take 3; it now uses take 1, with seven narrow room-mode notches, a second 100 Hz high-pass and an early tail fade applied to that file alone.
- The exporter now also measures sub-100 Hz rumble and tail noise at several points in the decay, and records `rumbleDb` in the manifest. Only `s2_f18.wav`, `s3_f27.wav` and `s4_f27.wav` changed; the other 41 recordings are byte-identical to v2.29. Source comments across the project were translated to English.

### v2.31 · Smooth the first string's upper-middle transition (2026-12-24)

- The fourth string at pin 9 (fret 15) moved to take 1. At pin 21 (fret 27) all three takes lost the fundamental into noise too quickly, so that anchor no longer uses its own recording: it is resampled from the healthy fret-30 anchor of the same string by 1.24531× (651.61 → 523.23 Hz), with `substitutedFrom` and `resampleRatio` recorded in the manifest. The first string at pin 9 first tried take 3, then settled on take 2 in the unified pass below.
- On the first string the seams at pins 7–8 and 10–11, that is anchors f12 → f15 → f18, still sounded abrupt. Narrow-band harmonic analysis over 0.05–0.55 s explained why. At f12 all three takes put only 2.4–4.3% of their H1–H8 energy in the fundamental and 48–58% in the second harmonic, giving a thin, whistle-like tone. At f15 take 3 the fundamental rose to 32.6% while H4 carried a 25.3% spike at 2114 Hz; takes 1 and 2 sit at 6–8% there. At f18 take 2 the fundamental reached 54.4% with weak upper partials. Decay also stepped down: −18.1 / −26.6 / −28.0 dB from 0.05–0.55 s to 0.9–1.9 s.
- Swapping takes removes the 2114 Hz spike but cannot close the f12 → f15 gap, since every f12 take has the same missing fundamental. `apply_timbre_unification()` in `Scripts/export_stage3_notes.py` applies zero-phase narrowband band-pass gains to the harmonics of f12 and f15, capped at +7 dB on the fundamental, leaving phase and the non-harmonic noise floor untouched. The tail of f12 then gets a bounded exponential slope solved by bisection, so no tail is ever amplified; f18 uses take 3 unchanged.
- Log harmonic-shape distance across the two seams drops from 0.454 / 0.562 to 0.209 / 0.355, decay becomes −23.0 / −24.9 / −26.0 dB, and tail noise −85.2 / −57.6 / −58.2 dBFS. Five WAV files differ from v2.30 (`s4_f15`, `s4_f27`, `s1_f12`, `s1_f15`, `s1_f18`); the other 39 are byte-identical. The recorded branch is built on the 2.0.0 fit rather than independent of it: the exported WAVs are levelled against `MODEL_RMS`, the per-anchor output RMS of `PipaKitSynth`, and the 44-anchor quality criteria from the attack experiments govern take selection and neighbour substitution; at runtime the recorded player attaches inside `PipaKitSynth` and shares its render loop and master gain. At v2.31, with the recorded setting on and the 44 WAV files loaded, `PipaKitSynth.pluck` returned before the oscillator voice at every one of the 128 positions; v2.32 restricts the recorded takes to the 44 measured anchors. The full diagnostic chain, rejected alternatives and criteria are recorded in `ElectricPipa-Modal/recorded-playback-refinement/`.

### v2.32 · Play recorded takes only at the 44 measured anchors (2026-12-24)

- The 2.0 modal voice keeps recorded playback on by default, but now plays a cleaned stage-3 take only at the 44 measured anchors, eleven frets per string. The other 84 positions use their own fitted 2.0.0 recipe from `clean.json`: no neighbour take is stretched by up to two semitones, and no `final6` residual is added, because the residual layer exists only on those 44 anchors. Turning the recorded switch off keeps the full 2.0.0 model plus the fixed-parameter `final6` layer on the anchors.
- `PipaKitSynth.pluck` now checks `PipaRecordedNotes.frets.contains(clampedFret)` before entering the recorded player, and `PipaRecordedNotes.nearestFret(for:)` was removed. Verified on the real engine over the first 0.1 s: all 44 anchors correlate 0.49–0.997 with the recorded player and −0.25–0.33 with the pure model, while all 84 non-anchor positions correlate 0.65–0.96 with the pure model.

### v2.33 · Extend the final6 attack layer to all 128 notes (2026-12-24)

- The fitted 2.0.0 voice is a sum of sinusoidal modes and has no broadband pick transient of its own. Under v2.32 the 44 measured anchors carried the fixed-parameter `final6` residual while the other 84 positions had no attack at all. `Scripts/extend_attack_layer_128.py` fills those 84 positions by pitch-aligned interpolation of the two adjacent measured residuals on the same string, so every note of the fitted voice now has a pick transient.
- For a target fret between anchors L and R, each anchor residual is resampled by `target_hz / anchor_hz`, normalised to unit peak, mixed by semitone distance `alpha = (f - L) / (R - L)`, and scaled by the final6 calibration `K * 1.6 * r_steady(f) / NORM_RMS` times the interpolated anchor peak factor. The 44 measured layers stay byte-identical, including their five donor substitutions. `attack.json` now carries 128 entries and `attack-residuals.bin` 35.2 MB; `PipaKitModel.expectedAttackAnchors` is 128 and `PipaKitVoice` adds the layer on every note. This also fills the four fret-30 notes that the original 44-anchor pack left uncovered because its highest anchor was pin31.
- Real-engine verification: all 128 notes load with a non-nil attack layer; the 44 measured anchors render sample-for-sample identically to the v2.32 pack with maximum difference 0.0 over 105,600 samples; the 84 interpolated positions reach a median first-15 ms attack/steady ratio of 20.0 dB against 20.2 dB on the anchors, with no clipping. The interpolated layers are derived from adjacent anchors, not independently measured, so the 44-position fitting metrics are still not claimed for the other 84. Method record: `ElectricPipa-Modal/attack-enhancement/docs/method.md`.

### v2.34 · Recorded playback off by default (2026-12-24)

- `AudioEngine.usesRecordedFrettedNotes` now defaults to `false`. All 128 positions share one continuous 2.0.0 fitted voice with its `final6` attack layer, so there is no source change between the 44 measured anchors and the other 84 positions. The 44 cleaned takes stay bundled and can be switched on in the playing settings for A/B listening.
- The choice was checked on both complete 128-note paths rendered through the real Swift kernels. Under v2.31's nearest-anchor extrapolation, 84 positions were stretched by a median 5.61% and up to 12.25%; the harmonic-shape distance between adjacent frets had a median of 0.029 when both frets shared one source anchor but 0.422 at the 40 anchor switches (p95 0.754, max 0.854). Under v2.33 with recorded playback off, the same distance is 0.141 median and 0.330 p95 across all 124 adjacent pairs, with no cliff. Pitch error against nominal equal temperament is 0.01 cents median for the fitted voice and −4.00 cents for the extrapolated takes; onset latency is 0 ms versus a median 26.9 ms from the 50 ms pre-roll in the exported takes. On the 44 anchors the extrapolated takes match the cleaned reference harmonic shape at 0.006 median distance against 0.214 for the fitted voice. The fitted voice is louder by 1.7 dB median and has a 3.3 dB wider level spread across the 128 positions, with a 20–100 Hz rumble bed 20 dB higher than the filtered takes.
- Listening comparison and full metric table are recorded in `ElectricPipa-Modal/recorded-playback-refinement/method.md` §7.

## Known Limitations / To Be Improved

- The body filter bank and the per-string loop parameters of the waveguide are fitted from recordings of my own instrument, now at three levels of force. With the optional recorded switch on, the 44 measured anchors, eleven frets per string, play cleaned takes while the other 84 positions play their fitted 2.0.0 recipe, so a timbre step can still be heard at anchor boundaries; with the switch off, all 128 positions share the fitted voice and its measured or interpolated final6 layer
- The modal model is measured at 44 of its 128 positions, eleven per string; the other 80 are interpolated between those anchors, and the four at fret 25 reuse fret 24's timbre raised a semitone. Its fitted metrics hold on the 44 anchors only: the fitting report warns that the 44-position metrics cannot be extrapolated to the other 84, and I do not claim them there. Since v2.33 those 84 notes also carry a final6 attack layer, but it is interpolated from adjacent anchors rather than measured on its own note
- The final6 attack layer is a residual rather than a model: 3 s of the difference between a take and its harmonic reconstruction, resampled onto the fitted note's pitch, carrying the pick noise and the sympathetic and body resonance the sine sum lacks. It is sampled sound, 12.7 MB for the 44 measured anchors and 22.5 MB for the 84 interpolated ones, 35.2 MB in total. Five measured anchors (fret 21 on all four strings, fret 9 on the third) borrow a healthy neighbour's layer because their own steady state sits near the noise floor. Measured against the recording it improves the first-15 ms energy error and the spectral flatness, while the first-4 ms error is slightly worse than the plain 2.0.0 note (4.02 against 3.11 dB). Acceptance is by my ear alone: one listener, no blind ABX test, and no listening test by others
- The chain's tail measurement on the second string overshoots: with the layer its non-harmonic share reaches 48% against the recording's 35.2%, possibly over-compensated there. One listening pass did not flag it as a problem, and it stays as a recorded caveat
- The layer's gain (1.5 × 1.6), onset threshold (20% of peak), 3 s length and 2.85 s fade are fixed-parameter values of the final6 chain, kept because they passed listening. A parameterised 9 KB version of the attack was tried and not shipped: its white-noise texture was heard as sandy and its flatness error stayed at 0.1307 against final6's 0.0218
- The model synthesises at the nominal equal-tempered pitch, while some takes it was fitted from are not at nominal: on the third string fret 21 all three takes peak near 657 Hz against a nominal 698 Hz, and the fret-24 takes are offset as well. Comparisons at those anchors therefore include a pitch difference. The fit keeps target pitch on purpose; the fourth string's fret 18 keeps its own accepted dedicated fit
- The 44 optional stage-3 recordings are levelled to the 2.0.0 model at the same eleven frets, but the sympathetic resonators still ring at the open-string frequencies, so a recorded note and its fitted counterpart are close in level yet not identical in spectrum
- The six sympathetic couplings are measured at open pitch, at one dynamic level, with the undamped strings ringing freely. On the modal model the four sympathetic resonators sit at the open-string frequencies (220 / 164.814 / 146.832 / 110 Hz), excited from the pluck through those couplings and damped with their string; stopped notes and the damping of a string under the finger still use the general model
- The first hotspot on the scan page still costs more than the ones after it, because the near detail of the instrument is decoded on that first move. Several ways of paying that cost early have been tried and taken back out again; the plain behaviour is what ships
- The Bundle Identifier is `com.zehuiwu.electricpipa`; swap in your own team's identifier before shipping
- The brightness slider moves all four strings together; per-string brightness is already in the engine and only needs surfacing in the UI
- Audio on the simulator works, but a real device is the better reference for how the tone sits

## License

Source code of a personal project; discussion and learning welcome.

---

# 电子琵琶 · Electric Pipa

> 音色更新（2026-12-20，v2.34 续修）：默认音色是 ElectricPipaKit 2.0.0——128 个拟合音位、每音由 17 到 30 路衰减振荡器合成——全部 128 个音位都叠 final6 起音残差层，其中 44 个实测、84 个由相邻锚点插值。同批 44 段清洗实录保留为可选开关，自 v2.34 起默认关闭。原空弦模态引擎已停用。详见下方 v2.25、v2.33、v2.34 与贡献 4。
>
> 界面更新（2026-12-16）：App 打开后直接进入自己那把琴的三维高斯泼溅观琴页,点「开始体验」后直达二维演奏板。演奏板上的地球图标回到三维扫描,照片图标打开备用的 Canvas 照片投影页。弹挑只在二维板上完成,横扫不会被误判成转动琴身。详见下方 v2.2 及之后;更早的描述对应旧版本。

一款可在 iPhone / iPad 上弹奏的**物理建模合成**电子琵琶。乐器的每个音都在手机本地实时算出来,不播放采样库里的音频;观琴页另有一段随包附带的背景音乐,不属于乐器发声。现在有两套模型:一套 Karplus-Strong 数字波导,从方程出发把每个音算出来,四弦 32 音位全靠它;一套从自己录音里拟合的模态模型,v2.7 起作为默认音色、v2.25 起换成 ElectricPipaKit 2.0.0:128 个音位,每个音由 17 到 30 路正弦振荡器叠加、各带初始相位与分段线性振幅包络——44 个音位在实琴上实测,80 个由锚点插值,4 个最高品外推——全部 128 个音位都叠 final6 起音残差层:录音减去正弦重建,按音高对齐后加回去,补上纯正弦带不动的宽带触弦声与尾音共鸣,其中 44 层实测、84 层由相邻锚点插值。同批 44 段清洗实录留作可选开关,自 v2.34 起默认关闭,让全音域共用一套连贯的拟合音色。演进方向是 2020 年代的可微分物理建模:方程不变,参数从真实乐器的录音里拟合出来。这里的做法是在 Python 里复刻 Swift 内核后做数值优化,不是自动微分训练。

> 个人项目 · 源于自己的习琴需要,在长期练习中持续打磨
>
> 开发者:吴泽荟（Zehui Wu）
> 学校:武汉康礼高级中学（Wuhan Cogdel Cranleigh High School）

我自幼学习琵琶演奏。软件乐器大多覆盖西方管弦,琵琶很少有用物理建模做的实现,于是我自己写了一个,顺带把自己这件乐器的声学原理弄明白。这个仓库就是这条探索线。

我之前做的一个项目 PluckBuddy 是琵琶陪练工具,但它有个前提:手里得有一把真琴。想把它分享给身边人时我发现,多数人根本不认识琵琶,家里也没有琴,于是这个 App 就用不上——门槛卡在「得先有一把琴」上。所以我决定在软件里造一把:打开手机就能听、能看、能弹,不需要自己有琵琶。

## 相关仓库

| 仓库 | 内容 | 与本项目 App 的关系 |
|---|---|---|
| [ElectricPipa](https://github.com/ZehuiWU2009/ElectricPipa) | 本仓库：iOS App、实时合成内核与三维泼溅观琴页 | 随包携带拟合好的 2.0.0 参数包、final6 起音层与按弦实录锚点，不公开原始录音 |
| [ElectricPipa-Recordings](https://github.com/ZehuiWU2009/ElectricPipa-Recordings) | 265 个切分 wav、744 MB，分三阶段：试录检查、音色试验、把位阶梯（ZOOM0041–0046） | 共同实测来源。阶段一、二用于拟合波导；阶段三提供了 `ElectricPipaKit-2.0.0` 参数包的锚点与如今随 App 发布的 final6 起音层的素材。CC BY 4.0 |
| [ElectricPipa-Modal](https://github.com/ZehuiWU2009/ElectricPipa-Modal) | 我的模态拟合与起音增强工作：两代拟合套件（`ElectricPipaKit` 1.x 与 2.0.0）加上离线起音增强实验（音高对齐残差方法、44 音质量判据、参数化路线与负面结果） | App 现在所发音色的来源：2.0.0 参数包与固定参数的 `final6` 层可从该库的脚本与数据复现。1.x 套件与被否掉的实验留在那里作为方法记录 |

观琴页上那把琵琶不是网格而是一片高斯泼溅,重建它所用的照片公开在 [ElectricPipa-Scan](https://github.com/ZehuiWU2009/ElectricPipa-Scan):215 张转台照片、拍摄前写下的拍摄计划、重建脚本,以及 App 渲染的那个泼溅。CC BY 4.0。

## 本项目的技术贡献

### 贡献 1 · 对朴素 Karplus-Strong 数字波导的三处修正,让它全音域都能出声

核心是一根弦的数字波导模型,采用经典的 Karplus-Strong 拨弦合成算法:

> 把一段经过塑形的噪声填入长度恰好等于一个基频周期的延迟线,作为弦的初始位移;每个样本从延迟线末端读出、过一个环路低通、乘以环路增益后写回原处。高频每绕一圈损失更多能量,噪声逐渐收敛为乐音。**延迟线的长度决定音高,环路低通的系数决定音色与余音。**

引用:

- Karplus, K., & Strong, A. (1983). *Digital Synthesis of Plucked-String and Drum Timbres.* Computer Music Journal, 7(2), 43-55. 原始算法。
- Jaffe, D. A., & Smith, J. O. (1983). *Extensions of the Karplus-Strong Plucked-String Algorithm.* Computer Music Journal, 7(2), 56-69. 提出用可调低通替代固定平均,本项目环路低通的「亮度」参数即源于此。
- Smith, J. O. *Physical Audio Signal Processing*（在线教材,CCRMA, Stanford）。分数延迟全通、Commuted Synthesis 与环路增益物理上界的推导依据。

上面这些是教科书模型。数字波导是本项目的声学骨架,要让它在琵琶的整条琴颈上都发得出声,还得在上面做三处修正。

朴素 Karplus-Strong 在中低音区表现良好,但在琵琶的高品位会「有波形、没音高」——FFT 实测高音区只剩一团低频杂波。本项目没有停留在教科书实现,而是定位并修正了三个会让全音域失效的坑。这是本项目真正的技术含量所在。

**1. 环路低通的响应必须随基频缩放。**

环路里的任何衰减都按「每绕一圈」计,而每秒绕的圈数就等于基频。同样比例在 220 Hz 上无伤大雅,在 2349 Hz 上每秒复利两千多次,基频瞬间归零。

- 环路低通截止不再固定,而是用二分法解出「在基频处幅度恰为指定增益」的系数（`PipaString.swift` 的 `solveLoopCoefficient`）。基频处每圈能量保留比例由统一的「亮度」参数决定,高音低音一致。
- 附带约束:每圈损失给定时,衰减 60 dB 的最长余音存在物理上限（`maximumDecay`）。超过它会让总环路增益大于 1 而自激,因此期望余音被夹在上限的 85% 内（`applyDecay`）。

**2. 分数延迟用一阶全通,不用线性插值。**

延迟线长度一般不是整数,朴素实现用线性插值补零头,但线性插值本身就是低通,它在基频处的衰减同样逃不过复利,把高音能量偷走。

- 改用一阶全通 `(a + z⁻¹)/(1 + a·z⁻¹)` 承担分数延迟（`solveAllpassCoefficient`）。全通幅度恒等于 1,只贡献相位延迟,不带来任何能量损失——这正是它能替代线性插值的原因。
- 总延迟 = 延迟线整数部分 + 低通相位延迟 + 全通相位延迟。`actualFrequency` 沿这条链路解析算出,用作全音域音准校验,不依赖任何信号分析,高音区也不会误判。

**3. 激励必须严格零均值。**

环路低通在直流处增益恰好为 1,直流比基频衰减慢几十倍。只要激励均值不为零,余音尾部就会塌缩成一团低频哼声。

- 拨弦激励填入延迟线后先减去整体均值再归一化（`pluck`）,直流被彻底剥离。

### 贡献 2 · 琴体共振与 Commuted Synthesis

四根弦各自是一段数字波导,混合后再统一进入琴体滤波器组——真实乐器里四根弦耦合到同一个音箱,所以琴体只算一次。

这一节讲的是波导对琴体的处理;模态模型把同一个箱子装进了拟合出的分音里(见贡献 4)。

- 用一个低频搁架加 5 个 peaking 滤波器逼近半梨形木箱的共振峰（空气腔、面板弯曲模式、高频亮度）,构成「这是琵琶而不是吉他」的音色骨架（`PipaBody.swift`）。滤波器参数由录音拟合,而非手拍。
- 提供 Commuted Synthesis:把极短的激励与琴体脉冲响应用 Accelerate 的 `vDSP_conv` 卷积一次,再用结果驱动弦模型,音色等效但计算量下降两三个数量级。脉冲响应既可实测,也可由滤波器组合成兜底（`synthesizeImpulseResponse`）。
- 音色现已按真琴校准:滤波器组从它的录音拟合而来,把声音从「塑料电子声」拉近到乐器本身。

### 贡献 3 · 波导这条路的技法建模:力度、拨弦点与梳状零点

技法本身在音频核心里调度,两套模型都能用;这一侧建模的是波导怎么回应它们。

- 在这条路上,力度不只是音量:环路低通的亮度、拨弦位置、梳状零点的深度、连音高都跟着拨弦的力度走,因为我自己那把琴的录音就是这样。梳状零点跟亮度一样重要:它才是压住高次分音的东西,拨得重就把零点填浅
- 拨得重还会把弦拉紧:子弦约拉高四分之一音程、缠弦约八分之一,波导现在也这么做
- 音高以 Hz 定义,所以同一个音在任何采样率上都准;推拉音只重算延迟线,音色不变,音滑过去的时候声音不跳
- 离线渲染器(`Renderer/main.swift`)做全音域音准校验:四空弦在 ±0.2 音分内,128 个音位解析法 0.00 音分,高把位自相关 ±0.5 音分,都在人耳大约 ±5 音分的分辨力之内。校验用最轻的那档力度拨弦,因为拨得重会把弦拉紧,而这里量的是延迟线准不准,不是演奏出来的效果
- 渲染器运行时往 `PipaAudio/` 写出 7 段 24-bit WAV:空弦、五声音阶、轮指、扫弦、推拉滑音、一小段乐句,以及合成的琴体脉冲响应。它们是运行的产物,不是仓库里的文件

### 贡献 4 · 第二种声音:128 个拟合音位,以及纯正弦带不动的起音层

**2.0.0 模态模型。**

- 默认音色是 ElectricPipaKit 2.0.0。四弦 × 32 音位共 128 个音,全由同一份参数包合成:每个音是 17 到 30 路衰减正弦模态之和(平均 24 路),每路各有频率、初始相位与分段线性振幅包络。背后没有任何音频文件或录音库,每个数都拟合自我自己乐器的录音
- 128 个音位里 44 个是实测的,每弦 11 个:空弦、相五,以及品 1、3、6、9、12、15、18、21、24。每遍录音先由前几个谐波共同定位基频,再在各谐波附近搜峰,最多保留 24 个分音,用复数解调取其包络;会持续起伏的分音,如第四弦品 18 相距 1.36 Hz 的 439.70 Hz 与 441.06 Hz 一对,逐个模态追踪。其余 80 个音位由这些锚点插值,品 25 的 4 个音位沿用自己品 24 的音色再升半音。拟合报告写明 44 个位置的测量不能外推到另外 84 个,我也不在那 84 个上作此声明
- 音色包里的声部原样保留:音从第 0 帧起(去掉试听文件开头用于对齐的静音),前 2 ms 线性淡入加前 4 ms 正弦平方淡入,按拟合包络衰减,8 秒生命期最后 100 ms 淡出,单声道。App 在上面另加两个控制:明暗把每个模态按 (f / 1000 Hz)^tilt 倾斜,拨弦位置按拨片留下的节点重新加权,即 |sin(kπp)| 相对有效弦长 0.25 处的中性位置。中性设置下两者都恰好是恒等变换,发出来的就是拟合的那个音
- 参数包与拟合脚本公开的 `clean.json` 逐字节一致(SHA-256 18d42c83…,11 MB),加载时逐项检查:128 个音、每个模态都在音频带内、包络单调且从零起

**final6 起音层。**

- 一组稳态正弦能把分音演对,却演不出「碰弦」那一下。2.0.0 的模态初始相位各自独立(相干度 0.03–0.22),起音瞬间互相干涉,前几毫秒是先涨再响而不是一记冲击;纯正弦也不带宽带拨片噪声和琴体其余部分的响应:录音 1.6–2.8 s 的尾音里,非谐波峰——琴码带响的其他弦与琴体——在第一弦占频谱的 32.9%、第四弦 35.7%,2.0.0 输出里只有 1.2%
- 随 App 一起落地的是固定参数的 `final6` 层,来自起音增强实验。对 44 个实测锚点逐个求残差——录音减去时变谐波重建:按峰值 20% 检测起点、步进 0.5 ms,26 个谐波用 Hann 加权最小二乘、50 ms 窗每 25 ms 拟合一次——再重采样到拟合音位的音高,截到 3 s 并从 2.85 s 起线性淡出,以 2.4 倍残差幅度(链路里的 1.5 × 1.6)叠在 2.0.0 声部之上;两者都用链路自己的归一化,声部 0.4–0.8 s 稳态 RMS 为 0.025。20% 这个阈值不是细节:用 5% 时,第二、三弦的检测点比真正拨弦早 9.5 到 14 ms,那段录音还静着、重建已经满幅,「残差」就成了凭空的瞬态
- 有五个锚点自身稳态贴近底噪,没有可用的残差:四根弦的品 21 与第三弦的品 9。它们各借同弦一个健康邻居的层——第一、三、四弦借品 18,第二弦借品 24,第三弦品 9 借品 6——再重采样到缺失音位的音高,替法与 `clean_substitute.py` 相同。其余 84 个插值与外推音位没有录音可减,保持纯 2.0.0
- 在 44 个实测位置上,这层把相对录音的前 15 ms 能量误差从 2.96 降到 1.57 dB,频谱平坦度误差从 0.0929 降到 0.0248,第一弦尾音的非谐波占比从 1.2% 抬到 32.1%(录音为 32.9%);前 4 ms 误差反向变化,从 3.11 升到 4.02 dB:这层补的是真实触弦的质感,不是更硬的冲击。这些数出自我自己的度量尺度,验收也仍是我一个人听,没有盲 ABX 测试
- App 里 44 层打成 12,672,000 字节的单声道 Int16(12.7 MB,每个锚点一段 3 s、48 kHz),每段带回到 2.0.0 原始声部域的缩放系数,来源(实测或供体、源音高、比例、峰值)记在 `attack.json`。声部从音的起点起线性插值读自己的层;力度与总增益对音和层一视同仁,渲染线程零分配,止音把整个输出一起淡掉
- 和 final6 链在 48 kHz 下核对四根空弦(第四弦到第一弦):原始峰值 0.484 / 0.315 / 0.328 / 0.333,链为 0.480 / 0.316 / 0.334 / 0.327;前 5 ms 与稳态之比 5.44 / 4.47 / 3.65 / 3.85,链为 5.72 / 4.68 / 3.78 / 4.12。44.1 kHz 下比例保持(3.85 变 3.84),每个声部到 8 s 自然释放;44 个锚点里没有一层超过 0.582,合成后没有一音超过 0.970,不会削波

**按弦实录保留为可选项。**

- v2.28 起实录音色换用 stage3 那批录音:每弦 11 个实测品位、四弦共 44 段,在同一个渲染循环里播放。v2.28 至 v2.31 每个品位都取最近的录音、最多拉伸约 12% 落到 App 报的音高;v2.32 起只在这 44 个实测锚点播实录。自 v2.34 起开关默认关闭,让 128 个音位共用一套拟合音色,不在锚点边界换声源。这 11 个品位同时也是 2.0.0 模型的实测锚点,所以开关打开时比较的是同一位置上的实录与拟合音
- 波导仍留在 App 内作第二套模型,可在演奏设置里切换,参数包资源加载失败时由它接管。事件队列、滚奏时钟与渲染块两套共用,所以选择只在启动时做一次,音频路径里没有逐采样分支

### 贡献 5 · 两套模型共用的那一层技法

- 技法不是某一个模型的特性。它们在音频核心里排成样本精度的拨弦序列——单弦拨奏（力度与右手拨弦位置可调）、轮指、双向扫弦、弹挑（单弦先向外拨再向内挑的快速两下）、推拉弦滑音、止音——所以不管当前是哪套模型都能用。核心只认一个协议 `PipaSoundEngine`,选模型是建引擎时定的一次决定,不是渲染循环里的分支
- 不一样的是回答。波导按拨片压在节点上的程度给分音加权,拨得重就把梳状零点填浅;模态模型没有环路低通可以重算,只能改各模态权重的倾斜,推拉音则是重新给振荡器定音高,而不是重算延迟线。打开按弦实录开关时,录过的位置可以直接用实录回答
- 这些技法说的都是「什么时候拨、拨多狠」,所以两套模型可以在同一段乐句上比较,比较的不是技法本身

### 贡献 6 · 实时线程上的音频工程

`AudioEngine.swift` 把合成器接进 `AVAudioEngine`。CoreAudio 要求实时回调不得分配内存、不得加锁、不得调用带锁随机源,渲染链路照此构建:

- 事件队列是有界环形缓冲,用普通整数下标加 `OSMemoryBarrier()` 同步,主线程生产、渲染线程消费,全程无锁、零分配。
- 所有对合成器的改写（含亮度与总增益）都只在渲染线程发生,主线程只投递演奏意图,顺带消除主/实时线程的数据竞争。
- 激励噪声用 xorshift32 伪随机源,确定性、无分配、无锁。
- 在 iOS 26 上把这条链路跑通的过程中,两个崩溃级发现已写进 `AudioEngine.swift` 的注释,因为每一个都花了整整一轮调试才定位:
  - `AVAudioSourceNode` 的格式必须与引擎真实输出格式完全一致（采样率与声道数）,并直连 output node,绕开 iOS 26 默认装上的空间混音器;否则中间会被插入转换器,CoreAudio 内部断言直接崩掉实时线程（`CrashIfClientProvidedBogusAudioBufferList`）。
  - 渲染块必须在 `nonisolated` 工厂里创建。直接写在 `@MainActor` 的 start 方法里,闭包会继承 MainActor 隔离,CoreAudio 从 IO 线程调用时 Swift 6 运行时直接 trap。

### 贡献 7 · 用三维高斯泼溅重建的琵琶模型,全方位看清外观细节

- 观琴页上那把 Pipa 不是画出来的,是被扫出来的:115 张实琴照片重建成的三维高斯泼溅,从整院子的扫描里切出来,吊绳的残留也修掉了。那个模型是几十万个高斯小斑点,每个带着位置、颜色和不透明度,由设备从任意角度渲染,可以转、可以缩放。查看器是一段自包含的 HTML,泼溅数据以 base64 内嵌其中,离线就能跑,不依赖服务器,真机 iPhone 与 iPad 上运行流畅
- 十一个部位标在这片泼溅上,不是标在示意图上:正面 7 处、背面 3 处、侧面 1 处,每处配中英文的工艺与文化说明。扫描没有真实深度,所以热点按面过滤——不转过去就只出现正面的 7 个——点某个部位时相机对准它并拉近。标注与泼溅分开存是有意的:点击落在泼溅上,由标注说明碰到的是什么,这样两者可以各自改
- 照片和做成它们的流程也一并公开,重建因此可以重做而不必只靠信任:两套转台照片,115 张来自天台上的一段视频、100 张室内灰色幕布前;拍摄前写下的清单;先用 COLMAP 解位姿再跑 3 万步 3DGS 的脚本;以及 App 渲染的那个泼溅与十一个部位的标注。全部 CC BY 4.0
- 清单和照片一样重要。琵琶长约一米、漆面反光、有 24 品和四根细弦,是这类重建里最难拍的东西之一:曝光要锁死,因为自动曝光会在结果上留下斑块;偏振镜要装上,因为漆面的高光会被当成几何;焦点一次锁住,因为焦点在帧之间游走会丢掉匹配;相机不动而转动转台。流程还会拒绝在坏结果上训练:COLMAP 注册率低于 80% 就停手,在一台丢掉了大半相机的模型上训练,只等于白烧 GPU
- 演奏那边用同一批照片换了另一种用法:三维那块把四段弦与 32 个品平面按最小二乘贴到正面照片上,触摸经射线求交落到具体的弦和品;它现在退作参考,演奏走的是同一把琴的平面照片板
- 代价记在版本演进里:观琴页的第一个锚点比后面的贵,因为近景细节是在第一次移动时才解码的。提前替它付账的做法试过几轮又都撤掉了,最后保留的是最朴素的行为

## 领域坐标 · 从 1983 到可微分物理建模

**1983 年的算法是起点,不是天花板。** 教科书版 Karplus-Strong 环路只有一行代码。本项目叠加在它之上的一切,随基频缩放的环路低通、全通分数延迟、琴体滤波器组、Commuted Synthesis,都来自 1983 年之后几十年间的扩展,合起来就是这个算法的标准现代形态。2020 年代真正的新东西不在方程,而在参数的获取方式。

**可微分物理建模保留方程,改变拟合方法。** 把同一套物理模型搬进自动微分框架,整条链就能用梯度下降端到端拟合:

- Engel, J. H., Hantrakul, L., Gu, L., & Roberts, A. (2020). *DDSP: Differentiable Digital Signal Processing.* ICLR 2020,arXiv:2001.04643。把可微分 DSP 确立为可组合的基础件,其教学材料里就包含一个可微分的 Karplus-Strong 环路。
- Tablas de Paula, P., Südholt, D., & Reiss, J. D. (2025). *Differentiable Karplus-Strong.* DMRN+20 研讨会,伦敦国王学院,伦敦玛丽女王大学数字音乐中心。完全可微分的时域扩展 KSA,端到端优化,在吉他数据集上梯度下降优于遗传算法。论文点出的两个未来方向,琴体用并行滤波器、非谐性用弦环路里的全通,本项目都已经实现。
- Diaz, R., et al. (2025). *Fast Differentiable Modal Simulation of Non-linear Strings, Membranes, and Plates.* arXiv:2505.05940。JAX 写的可微分 GPU 模态合成框架,能从录音反演张力、刚度与几何参数,100 个模态下约为两倍实时。
- Zheleznov, V., Bilbao, S., Wright, A., & King, S. (2025). *Learning Nonlinear Dynamics in Physical Modelling Synthesis using Neural Ordinary Differential Equations.* DAFx25 会议论文集,安科纳,arXiv:2505.10511。混合模型:线性模态部分保持解析精确,只让一个小网络学非线性耦合,而滑音与亮度随力度变化正来自这部分耦合。其期刊版 *Stable Differentiable Modal Synthesis for Learning Nonlinear Dynamics* 发表于 Journal of the Audio Engineering Society 74(7/8), 513-523 (2026),DOI 10.17743/jaes.2026.0269。

**为什么本项目保留物理内核,而不是训一个神经波形模型。** WaveNet 一类模型能拟合音色,但它是黑箱:模型大、延迟高,而且回答不了「为什么琵琶像琵琶」。可微分物理模型保持可解释,每个参数都是一个可以读出来、写回 Swift 内核的物理量,整套东西还能在 iPhone 上实时跑。

**从计划到实测。** 参数辨识已从手工估计变成对自己乐器的录音拟合:拟合脚本在 Python 里精确复刻 Swift 内核,逐个谐波量出真实峰值,再对每弦亮度、衰减、拨弦位置与琴体共振峰做优化,结果写回 `PipaString`、`PipaBody` 与 `PipaTuning`。这一步走的是可微分那条路,对应的是波导;模态是另一族做法,分音在每遍录音的频谱里定位出来、再逐个拟合——44 个位置实测,80 个插值,再加一层补回分音所缺的残差。两族真正交汇的地方,是把张力、刚度、几何这些物理量本身从录音里反演出来,而不是从弦模型里反演。弦间同情共振已经在两套引擎里,六对耦合系数是在空弦上量出来的。强拨时音高上移目前是拟合表,还不是连续的张力调制非线性模型;那一步才是下一步。

## 系统架构

信号链很短,每一级都在本机完成。主线程只转发意图,声音全部算在音频渲染线程上。观琴页以三维高斯泼溅为主,照片投影留作更轻的备用路径。

```mermaid
flowchart TB
    subgraph MAIN ["主线程"]
        U2["PipaView<br/>画面切换、技法按钮、明暗与音量"]
        U1["Pipa3DBrowseView（3DGS 观琴,照片投影备用）+ FretboardView（2D 演奏）<br/>4 弦 × 32 音位"]
        U3["AudioEngine (@MainActor)<br/>会话与音频图装配"]
    end
    subgraph AUDIO ["音频渲染线程"]
        Q["SPSC 事件队列<br/>无锁、样本精度"]
        M["PipaKitSynth<br/>ElectricPipaKit 2.0.0,128 个拟合音位<br/>全部 128 音叠 final6 起音层<br/>按弦实录（默认关）"]
        S1["PipaString × 4<br/>数字波导"]
        B["PipaBody<br/>低频搁架 + 五个 peaking 共振"]
        G["总增益"]
    end
    U2 --> U1
    U2 --> U3
    U3 -->|"只传意图"| Q
    Q --> M
    Q --> S1
    M --> G
    S1 --> B
    B --> G
    G --> OUT["AVAudioSourceNode → output node, 立体声"]
```

| 阶段 | 职责 | 关键文件 |
| --- | --- | --- |
| 交互 | 两段式:以 3DGS 观琴页看构造,照片投影留作备用;再到 2D 照片琴面演奏。只有 2D 面接拨弦与扫弦,横划扫弦不再被当作转视角 | `App/PipaView.swift`、`App/PipaSplatView.swift`、`App/Pipa3DBrowseView.swift`、`App/PipaPartAnnotations.swift`、`App/FretboardView.swift`（`PipaBoardView`）、`App/PipaGeometry.swift` |
| 音频图装配 | 音频会话、源节点格式、渲染块工厂 | `Audio/AudioEngine.swift` |
| 事件队列 | 无锁 SPSC 环形缓冲,样本精度调度 | `Audio/PipaAudioCore.swift` |
| 音源 | 两套模型实现同一个接口,启动时选一套 | `Core/PipaSoundEngine.swift` |
| 模态模型 | ElectricPipaKit 2.0.0：128 个音位（44 实测、80 插值、4 外推），每音 17 到 30 路正弦模态；44 个实测锚点叠 final6 的 3 s 起音残差层；同情共振器经琴码耦合受激 | `Core/PipaKitModel.swift`、`Core/PipaKitVoice.swift`、`Core/PipaKitSynth.swift`、`Core/KitResources/` |
| 按弦实录 | 每根弦 11 个实测品位,四弦共 44 段清洗后的 stage3 录音,在实测锚点上原样播放;自 v2.34 起默认关闭,可在演奏设置里打开,且只在模态模型下可用 | `Core/PipaRecordedNotes.swift`、`Core/PipaRecordedPlayer.swift`、`Core/RecordedNotes/` |
| 弦模型 | 数字波导、环路低通、全通分数延迟 | `Core/PipaString.swift` |
| 琴体 | 低频搁架加五个 peaking 共振、Commuted Synthesis | `Core/PipaBody.swift` |
| 四弦引擎 | 分弦音色梯度、同情共振耦合、技法调度 | `Core/PipaSynth.swift` |
| 音位表 | 定弦、六相二十五品、音高换算 | `Core/PipaTuning.swift` |

## 核心功能

| 模块 | 说明 | 关键文件 |
| --- | --- | --- |
| 观琴页 | 用自己琴的三维高斯泼溅重建,可旋转、可缩放,查看器自包含在 App 内。正、背、侧三面共 11 个部位,每个配一段讲工艺与文化的中英介绍;点亮后先出部位名称,再点名称展开介绍。早期只用两张照片的投影视图留作更轻的备用路径 | `App/PipaSplatView.swift`、`App/Pipa3DBrowseView.swift`、`App/PipaPartAnnotations.swift` |
| 演奏琴面 | 2D 照片指板,四根带垂度的弦、六相二十五品;弦附近任意位置按下发最近音位,横划四弦扫弦 | `App/FretboardView.swift`、`App/PipaGeometry.swift` |
| 技法按钮 | 拂弦、扫弦、轮指、弹挑、止音,全部走样本精度事件队列。连续模式让轮指与弹挑一直演奏,点琴弦或音位就换弦换品;音位面板用于高把位精确演奏 | `App/PipaView.swift`、`Audio/PipaAudioCore.swift` |
| 按弦实录 | 每根弦 11 个品位是从自己琴上录下来量出来的,按到这 44 个锚点时原样播,而不是放拟合出的那个音。自 v2.34 起默认关闭,可在演奏设置里打开;其余 84 个音位仍走 2.0.0 音色,所以同一个音的两种走法可以并排比 | `Core/PipaRecordedNotes.swift`、`Core/PipaRecordedPlayer.swift` |
| 音色与音量 | 波导上明暗滑块移动四弦环路低通;模态模型上改成把各模态权重绕 1 kHz 倾斜,即 (f / 1000 Hz)^tilt,拨弦位置滑块按拨片节点重新加权各模态。两者都从下一次拨弦生效。音量滑块移动总增益 | `Core/PipaString.swift`、`Core/PipaKitSynth.swift`、`Audio/AudioEngine.swift` |
| 观琴页音频 | 观琴页有一段随包附带的背景音乐,与乐器共用音频会话,但不属于乐器发声,也不随仓库发布 | `App/PipaSplatView.swift` |
| 离线渲染器 | 命令行工具,做全音域音准校验并写出 7 段演示 WAV | `Renderer/main.swift` |
| 实时安全 | 无锁事件队列、渲染线程零分配、确定性激励源 | `Audio/PipaAudioCore.swift`、`Core/PipaString.swift` |

## 技术栈

- Swift 6,界面用 SwiftUI;DSP 内核纯 Swift,无第三方音频依赖
- iOS 17 及以上,iPhone / iPad,经 `AVAudioEngine` 与 `AVAudioSourceNode` 实时渲染
- Commuted Synthesis 的卷积用 Accelerate 框架的 `vDSP_conv`
- 会话优先 48 kHz,源节点跟随引擎真实输出格式;音高以 Hz 定义,换采样率仍正确
- 离线渲染器是纯 Swift,用 `swiftc` 手工编译,不在 Xcode target 里
- 3DGS 观琴页用 `WKWebView` 跑一段自包含的 HTML/WebGL 查看器,泼溅数据以 base64 内嵌,不依赖网络。照片投影视图与演奏琴面是 SwiftUI Canvas 视图,演奏琴面的弦、32 个音位与命中测试在 `App/PipaGeometry.swift`。演奏路径无第三方绘图依赖;3DGS 查看器是随包附带的一份资产

## 项目结构

下面是已发布到仓库的目录树。`Scanning/`、`Models/`、`UIBackups/`、`UIPreviews/`、`.push-prep/` 和 `.backups/` 只留在本地,不进仓库。

```
ElectricPipa/
├── Core/                     # 纯 Swift DSP 内核,无第三方依赖
│   ├── PipaTuning.swift      # 定弦、六相二十五品（32 音位）、音高换算
│   ├── PipaString.swift      # 单弦数字波导,含上述三处修正
│   ├── PipaBody.swift        # 低频搁架、五个 peaking 共振、Commuted Synthesis、Biquad
│   ├── PipaSynth.swift       # 四弦引擎、同情共振、技法调度
│   ├── PipaSoundEngine.swift # 两套音源共同实现的接口
│   ├── PipaKitModel.swift    # ElectricPipaKit 2.0.0 参数包与 final6 层的解码与合法性检查
│   ├── PipaKitVoice.swift    # 一个音:17–30 路振荡器、包络、起音层、拨弦加权、止音淡出
│   ├── PipaKitSynth.swift    # 128 个预建声部、每弦一个活动品、同情共振、单声道混音
│   ├── PipaRecordedNotes.swift # 读取按弦实录并测量它们的音高
│   ├── PipaRecordedPlayer.swift # 把一段实录播到 App 报的那个音高上
│   ├── RecordedNotes/        # 十二段实录与其来源记录
│   ├── KitResources/         # clean.json、attack.json 与 attack-residuals.bin（ElectricPipaKit 2.0.0 + final6）
│   └── WavFile.swift         # 24-bit WAV 读写
├── Audio/
│   ├── AudioEngine.swift     # AVAudioEngine 实时渲染、会话与渲染块工厂
│   └── PipaAudioCore.swift   # 无锁 SPSC 事件队列、样本精度调度
├── App/                      # SwiftUI 界面
│   ├── Assets.xcassets/      # 真琴正反面照片
│   ├── ElectricPipaApp.swift
│   ├── PipaView.swift        # 两段式:观琴(3DGS)与演奏(2D)
│   ├── PipaSplatView.swift   # 承载自包含 3DGS 查看器的 WKWebView
│   ├── SplatResources/       # 3DGS 查看器 HTML;背景音乐只留本地
│   ├── Pipa3DBrowseView.swift # 照片投影备用视图、热点名称与中英介绍
│   ├── PipaPartAnnotations.swift # 正反侧三面 11 个部位与双语工艺介绍
│   ├── FretboardView.swift   # 2D 照片琵琶面板:琴身、琴弦、音位、触摸手势
│   ├── Pipa3DGeometry.swift  # 备用投影的 3D 几何:四段弦、32 个品平面、相机、射线求交
│   ├── PipaGeometry.swift    # 2D 面板几何与命中测试
│   ├── Pipa3DBoardView.swift # 早期 3D 演奏琴面,保留作参考
│   └── Info.plist
├── Scripts/                  # 离线校验、录音分析与参数拟合
│   ├── compare-sounds.swift
│   ├── verify-ui-geometry.swift
│   ├── verify-3d-geometry.swift
│   ├── verify-3d-app-geometry.swift
│   ├── verify-force-model.swift
│   ├── verify-kit-model.swift # 2.0.0 + final6:参数包完整性、空弦起音比例、44.1 kHz、演奏控制
│   ├── kit-fixtures/         # ElectricPipaKit 1.0.0 的基准采样,留作参考
│   ├── export_attack_layer.py # 从阶段三录音重算 44 个 final6 残差层
│   ├── export_fret_anchors.py
│   ├── inspect-recordings.py
│   ├── pack_recordings.py
│   ├── prepare_back_asset.py
│   ├── verify-recorded-pitch.swift # 校验实录音位的测量
│   ├── verify-recorded-playback.swift # 校验拉伸之后播放出来的音高
│   ├── render-recorded-compare.swift # 把实录与模型两条路并排渲出来
│   └── fit/                  # 逐谐波拟合琴弦与琴体参数
├── Docs/                     # 乐器与录音的图示
├── Recordings/               # 采集协议、录音记录与拟合参数表
├── INTEGRATION_2026-12-10.md # 按弦实录这次整合的变更说明
├── UI-UPDATE.md
├── Renderer/
│   └── main.swift            # 离线渲染器、音准校验、演示 WAV 输出
├── PipaAudio/                # 渲染器运行时写出
├── pipa_A.jpg
├── pipa_B.jpg
└── ElectricPipa.xcodeproj    # 标准 Xcode 工程,Cmd+R 即跑
```

## 运行方式

**App**

1. 用 Xcode 16 或更高版本打开 `ElectricPipa.xcodeproj`。
2. 选 iPhone 模拟器或真机,Cmd+R 运行。
3. 首次发声需要一次用户手势（点一下指板）——音频会话设为 `.playback`,iOS 要求它由手势启动。

**离线渲染器**

```
xcrun swiftc -swift-version 6 -o PipaRenderer \
  Renderer/main.swift Core/*.swift -framework Accelerate
./PipaRenderer --out ./PipaAudio
```

会打印全音域音准校验表,并写出 7 段 WAV。

> 注意:Bundle Identifier 现在是 `com.zehuiwu.electricpipa`,真机调试或上架前换成你自己的团队标识。

## 版本演进

下面每一轮都由上一轮做不到的事情驱动。前三轮都在追同一个实时线程崩溃,前两轮修完都不是根因,第三轮才是。完整留痕是因为它能看出这个故障是怎么被一步步收窄的。

### v1.0 · 首个完整版本（2026-10-17）

- Karplus-Strong 数字波导 + 三处全音域修正 + 五峰琴体模型 + Commuted Synthesis
- 四弦引擎带分弦音色梯度、技法调度与推拉弦滑音
- iOS 应用:4 弦 × 32 触摸指板、技法按钮、明暗与音量滑块
- 离线渲染器全音域校验:四空弦 ±0.2 音分、128 音位解析法 0.00 音分、高音区 ±0.5 音分
- 10 个 Swift 文件、7 段 24-bit WAV 演示素材

### v1.1 · 实时线程安全（2026-10-17）

- 一触发声音音频线程就崩:`AURemoteIO::IOThread: EXC_BREAKPOINT`。第一假设是渲染回调违反实时规则:每帧堆分配、`NSLock` 加锁、带锁随机源全在 IO 线程上
- 事件队列改为无锁 SPSC 环形缓冲加 `OSMemoryBarrier()`;所有合成器改写（含亮度与总增益）移到渲染线程,主线程只投递意图
- 激励从 `Float.random` 换成 xorshift32:确定性、无分配、无锁
- 独立 DSP 压力测试 51 万样本零 NaN 零崩溃。崩溃依旧,说明这一轮是加固而非修复,但改动全部保留

### v1.2 · 音频图装配（2026-10-17）

- 第二假设指向音频图:源节点被硬编码 mono / 48000 并接到 mainMixerNode,iOS 26 上它是空间混音器,源与输出之间被插入采样率/声道转换器,CoreAudio 判其输入缓冲区列表 bogus
- 改为先激活会话,读 `engine.outputNode.inputFormat(forBus: 0)` 的真实格式,源节点用该显式格式构造并直连 output node,DSP 内核按真实采样率重建
- 在 macOS 上用真实 `AVAudioEngine` + `AVAudioSourceNode` 复现验证,运行干净,排除 DSP 算法嫌疑。崩溃依旧,这才把矛头从音频图移开

### v1.3 · Swift 6 actor 隔离,真正的根因（2026-10-17）

- 算法与音频图都排除后,在沙箱内自建复现链:UIKit 探针 App 驱动本工程 `AudioEngine.swift` 本体,不带调试器启动,让崩溃正式落盘成 `.ips`
- 回溯穿过 `libdispatch` 与 `libswift_Concurrency`;反汇编渲染闭包,看到它调用 `Swift.MainActor` 的 lazy witness 访问器——写在 `@MainActor` start 方法里的闭包继承了 MainActor 隔离,CoreAudio 从 IO 线程调用时 `assumeIsolated` 检查失败直接 trap
- 渲染块改由 `nonisolated` 静态工厂创建,不带任何 actor 隔离。端到端探针驱动本工程 `AudioEngine.swift`,扫弦/单音/轮指/推弦/止音全部通过,零崩溃

### v1.4 · 注释英文化与双语 README（2026-10-17）

- 全部代码注释改为英文,贡献 6 的两个崩溃级发现写进代码注释
- README 重构为英文完整版在前、中文完整版在后,两版覆盖相同章节

### v1.5 · 领域坐标与可微分路线（2026-10-17）

- README 增加领域坐标一节:1983 年内核在领域中的位置、2020-2025 可微分物理建模这条线、以及为什么内核保持物理而不是换成神经波形模型
- 参数辨识计划从手工估计升级为可微分拟合,并补上支撑这一升级的 2025 年文献

### v1.6 · 真琵琶面板（2026-10-19）

- 格子指板换成矢量绘制的整琴:半梨形琴身带木纹、四根带垂度的弦、颈部六相、琴身二十五品、带四个弦枕的覆手、轸子。全部是 SwiftUI path,无图片资源
- 音位按空弦弦长的 2^(-n/12) 排布,与真实乐器一致。弦附近任意位置按下即发最近音位的声,且落点沿弦的位置成为拨弦激励点——音色跟着手指落点走
- 被拨的弦会振动,音位会点亮,横向拂过四弦仍然是扫弦;顶部信息栏显示当前音位为「弦名 · 相品 · 音名」
- 新增 `App/PipaGeometry.swift` 承载面板几何与命中测试,已在沙箱内经 iOS 模拟器 SDK 类型检查;两个视图文件因沙箱内 SwiftUI 宏无法展开,改用宏替身副本完成验证

### v1.7 · 琴弦动画与弹挑指法（2026-10-19）

- 每根弦现在都有实时振动动画:一个衰减包络乘以一段高频振荡相位,画成中段左右摆动并逐渐平息的曲线,拨响一个音位就看得弦在响。
- 扫弦（拂/扫）和轮指按音频顺序与间隔依次或持续摆动琴弦;横向拂过四弦经由新增的 `onStrum` 回调触发同样的动画。
- 新增弹挑:单弦快速两下,先向外拨再向内挑,间隔约 85 毫秒,弦可见地来回弹动。`AudioEngine.tanTiao` 用略不同的右手拨弦位置排布两次拨弦,新的「弹挑」按钮同时驱动声音与反向动画。

### v2.0 · 照片化琴面（2026-10-20）

- 矢量面板换成照片化乐器素材:真实琵琶照片按 alpha 裁边后成为琴面,绘制表面与触摸坐标共用同一真值来源
- 浅色、带中式韵味的界面取代此前的深色主题,并加大音位信息面板的触控目标,显示当前音位为「弦名 · 相品 · 音名」
- 完整 UI 变更见 [UI-UPDATE.md](UI-UPDATE.md)

### v2.1 · 三维琴面、照片贴图与真机音频健壮性（2026-11-13）

- 新增 `App/Pipa3DGeometry.swift`,把二维面板常量升维成四段弦与 32 个品平面,带透视相机、射线求交命中与程序化半梨形琴身轮廓
- 在 4 种屏幕尺寸 × 21 组角度 × 3 组视图变换下验证 32256 次命中全中,3D 往返误差为 0;沿用旧二维查表在模型被拖动时准确率跌到 7%,正是这次升维的动机
- 新增 `App/Pipa3DBoardView.swift`,接口与照片面板完全一致:可旋转(偏航 ±20°、俯仰 ±14°)、可双指缩放(0.85×–1.6×),保留琴弦/品动画、音名标注与朱砂命中点。真实乐器照片以水平分带仿射近似贴到三维琴面——正面精确,倾斜时残差小于 1 pt
- `AudioEngine` 真机健壮性:音频内核改为可选;`ensureStarted()` 返回 Bool 并写入 `startupError`;六个发声入口在会话启动失败时改为保护而非强制解包、首拨即崩。音频随界面出现预启动,失败时顶部显示红色提示
- `Info.plist` 处理了 iPad 多任务的方向警告并删除古董 `armv7` 能力;当前构建声明全部四个方向,不再设置 `UIRequiresFullScreen`
- 新增 `Scripts/`:`verify-3d-app-geometry.swift`(工程内几何回归)、`verify-3d-geometry.swift`、`export_fret_anchors.py`(语义 3DGS 的 32 品锚点导出,用于交互研究)

### v2.2 · 用自己的录音拟合乐器（2026-11-16）

- 用自己的交趾黄檀琵琶录了三套四空弦,48 kHz / 24 bit,采集协议与录音记录留在 `Recordings/`
- 两次试错后才定下测量口径:比较频带平均 dB 会把第四弦的同情共振当成缺基频,未去直流的 Goertzel 窗口会读到前段静音。改为逐谐波窄峰对比最强谐波,结果证实定弦正确,而不是去迁就错误结论
- 定弦表改回真乐器:A2 / d3 / e3 / a3,取代高八度的旧值。环路亮度、60 dB 余音与拨弦位置改成逐弦实测值,不再四弦共用一个弦中点
- 琴体在 5 个共振峰前加低频搁架并一起拟合。219 Hz 的窄坑被否决,因为它会在音阶上挖洞。四空弦的衰减率现在与真琴相差每秒几个 dB 以内

### v2.3 · 观琴归观琴,演奏归演奏（2026-11-16）

- App 拆成两段:先进可旋转的 3D 观琴页,再引导进 2D 演奏琴面。拨弦与扫弦只在 2D 面发生,横划扫弦不再被误判为转视角
- 观琴页可转到 ±180°,正反面用真琴照片贴图;背面照片从另一张照片抠出,与正面共用坐标系;侧面画面板与背板之间的肋板带
- 按三面重写部位语义:正面 7 个、背面 3 个、侧面 1 个,每个配一段讲工艺与文化的中英介绍——如意头、凤凰台、朱载堉十二平均律、《琵琶行》都在其中。静态红点改成呼吸亮点;点一下出部位名称,再点名称展开介绍
- 按照片重新校准热点:正面弦轴原先悬在空白处,「相」落在两根相条之间。演奏琴面另加返回按钮回到观琴页

### v2.4 · 让录音决定拨弦形状与余音(2026-11-17)

- 义甲留下的梳状零点原先钉在整数延迟上,深度固定。现在两处都放开:零点落在两个采样点之间的实测位置,每根弦各有自己的深度。硬甲片挖得深,粗缠弦抹得浅,由数据决定。用 Swift 真内核复核,加权谐波误差从 286 降到 229,中弦第 9 谐波从偏离录音 +22 dB 收到 +1.8 dB
- 拨响一根弦时,另外三根现在会经共用琴码被带动。六对耦合系数来自同一批录音里其他弦基频处的窄峰:220 Hz 拨弦时出现的 110 Hz 分量,只能是缠弦在应和。拨弦声与共鸣声分别经过同一组琴体滤波,因为滤波器是线性的,分开滤再相加与混在一起滤完全等价
- 共鸣声很轻、起振也慢,不会破坏已拟合的音头。四根弦全部经真 Swift 内核渲染后,交叉弦频点误差从 66 dB 降到 6 dB,拨弦弦自身的谐波误差不变。拟合脚本与 App 现在跑的是同一组数

### v2.5 · 录音里有钢,就还原钢(2026-11-17)

- 亮度拟合把子弦的环路滤波留得太暗,8–12 kHz 那批泛音正是钢丝琵琶的锋芒所在,却被压掉了。录音里这段比模型高 22.8 dB,老合成比录音低 20.6 dB,两头差了 43 dB。现在子弦直接锁定环路系数,不再由亮度推算,另外三根仍走拟合路线。子弦高频段收敛到离录音 4.7 dB,其余三根逐采样不变

### v2.6 · 前 30 毫秒的形状(2026-11-17)

- 老音头是一条几毫秒的单调余弦斜坡,做不出真拨弦的过冲,短到也听不出来。对多遍录音比 Hilbert 包络,真琴起音用 8–12 ms 升到稳态的约 1.4 倍,再在 20–30 ms 内落回。三遍取中位数后过冲峰落在 11 ms
- 现在音头改用从录音测出的瞬态增益,不再是猜出来的斜坡。它升过 1 再回落,按 1 ms 一条的拟合曲线走。30 ms 之后增益精确等于 1,稳态谱一点不动:真 Swift 内核开与不开这条曲线,100–300 ms 的每个谐波完全一致,音头包络对录音的误差降了约三分之一
- 增益在琴体滤波之前、按弦分别施加,已拟合的频谱形状和共鸣声都不受影响

### v2.7 · 把乐器按实测的样子发声（2026-11-18）

- 四根空弦现在由拟合自录音的模态模型发声:每弦 44 到 90 个分音,各带快慢两段衰减、邻近拍频对、逐分音的立体声增益与相位,外加 1.5 s 残余层。与同一遍录音的 24-bit 验收音频逐采样比对,最大误差 6e-10,也就是这个文件本身的量化误差
- 拟合测出的空弦是 110.585、147.19、165.255、221.44 Hz,比 A-d-e-a 高 4 到 11 音分。现在每根弦都拉回平均律,让音名读数、调音器与耳朵三者一致;音域靠整体缩放分音组延伸,拨弦点则按拨片下节点的位置给分音加权,在拟合所用的那个拨弦点上这个权重恰好等于 1
- 明暗改成频谱倾斜,止音改成快速淡出,事件队列、滚奏时钟、同情共振与渲染块都没有动。波导模型仍留在 App 内,可在演奏设置中切换,同一段乐句能直接对比两种做法
- 校验（`Scripts/verify-kit-model.swift`）:每弦 17 个基准采样点误差在 1.2e-9 内,四空弦与抽样音位自相关都在 ±3 音分内,滚奏止音后 100 ms 静音,四弦同时发声约 20 倍实时（M 系列 Mac 上占单核约 5%）,44.1 kHz 设备在残余层重采样后音高与电平都不变（电平差 0.1%）
- 顺带修正:触摸位置此前左右反了。音频侧把拨弦点算作离琴桥的距离,琴面却按离弦枕的距离上报,于是贴着琴桥拨弦听起来像贴着相拨

### v2.8 · 弹几下就不出声的原因（2026-11-18）

- 一个只在真机上出现的问题:弹三四下之后琴弦不再发声,按一次止音又能再响几下。根因不在音频会话,而在渲染回调超时。CoreAudio 自己就把答案打了出来:`IOWorkLoop: skipping cycle due to overload`。Debug 配置把合成循环按未优化编译,一根在响的弦就已经超出单个缓冲区的时间预算,而每拨一根弦,它的 44 到 90 个分音都会永久加进这份负载
- 两处改动。Debug 配置现在和 Release 一样优化编译,四弦齐鸣从占单核 384% 降到 5%;声部在分音与残余层衰减到 -120 dBFS 以下后自行释放,响完的弦不再占用渲染线程,直到下一次被拨响
- 音色没有变:39 项校验照旧全过,基准采样点仍在 1.2e-9 内,而释放门槛落在扬声器自身底噪之下
- 控制台探针也收起来了。剩下的日志只在"有声部在响却一个样本都没输出"时才打印,而这正是过去唯一看不见的那种状态


### v2.9 · 把真琴的扫描放进观琴页（2026-11-23）

- 观琴页多了一个立方体按钮,点开是一个 WebGL 查看器,里面是从 115 张照片重建的自己那把 Pipa 的三维高斯扫描。模型从整院子的扫描里切出来,只留下琴本身,吊绳残留也修掉了
- 查看器是一个自包含的 HTML 文件,模型内嵌其中,真机上离线就能跑,不依赖服务器,iPhone 与 iPad 上运行流畅
- 让它进 WKWebView 要处理几处细节:页面改成从字符串加载而不是文件 URL,绕开沙箱报错;资源查找同时兼容 group 与 folder reference 两种导入方式;网页手势不再吞掉触摸,拖动能转动琴身;浮层让点击穿透到画布
- App 现在声明全部四个方向

### v2.10 · 十一个部位与一遍从正到背的观琴（2026-11-25）

- 手写查看器换成 PlayCanvas 的标注查看器。观琴页原有的 11 条部位讲解全部搬到扫描模型上:正面 7 处、背面 3 处、侧面 1 处,中英文案原样保留
- 扫描没有真实深度,过去背面的热点会透到正面、几个标签叠在一起。现在热点按面过滤,正面只出现 7 个,转到背面或侧面才显示对应的;右侧竖排导航按面列出各部位
- 初始视角从正面起步,自动转动依次经过正面、侧面、背面。点某个部位时,相机对准这个部位本身并拉近,覆手木块、背板与琴头都落在画面中央,不再只剩一个文字框

### v2.11 · 讲解文字不压在琴上（2026-11-27）

- 十一个部位里有八个把镜头距离减半,视角也收窄。面板、背板、琴腹保持原来的距离,这三处看的是一整块木面,不是某一个小部件
- 每条讲解单独定它贴在热点的哪一侧、落在上方还是下方、离多远,文字因此落在琴身外的黑底上,不横跨木纹。十一个都用同一种摆法,正是它们全被挤到琴边一列的原因
- 文字框的宽度按屏幕宽度量,右边界停在竖排导航之前——窄屏上它原本会滑到导航底下。宽度和文字在同一帧内换好再量尺寸,判断"这一侧放不放得下"用的才是框的真实宽度
- 开场停在四分之三侧面的正面,琴身朝观者转过来,不是第一帧就已经转过去的样子

### v2.12 · 两个画面都装得下（2026-11-28）

- 观琴页默认缩到 0.9 倍,琴头不再顶着上边缘,整把琴都落在画面里;复位按钮也回到这个比例
- 三维扫描从卡片改成全屏显示,开场镜头拉近并把中心对准琴身,扫描约占画面高度的九成,右侧部位导航仍留得下

### v2.13 · 两条讲解单独定位（2026-11-28）

- 琴头与凤凰台的讲解框在侧别、上下、间距之外,还可以单独给一个水平偏移,框会落在指定位置上,不再只能贴着热点固定距离
- 偏移在选定侧别之后、视口夹取之前生效,手机上仍完整留在屏内,也不会滑到右侧导航底下

### v2.14 · 关闭按钮清楚、讲解落在部位下方（2026-11-30）

- 「相」的讲解框改到热点下方,落在琴颈旁的空处,不再横压琴颈
- 扫描页去掉顶部标题,不再压住琴头;「完成」改成白底深字的胶囊按钮,在深色扫描上清楚可读

### v2.15 · 手机上的文字框尺寸（2026-11-30）

- 「完成」按钮等模型真正渲染出来才淡入,样式压成低对比的描边小字,加载期间不再抢眼
- 琴头与「相」的讲解框加宽,文字从窄列变成几行好读的文字;面板讲解移到热点右下方
- 文字框判侧改为先算水平偏移再看放不放得下,右边界跟着部位列表的实际位置走;列表上下的框可以用满屏宽,不再被误翻到琴的另一边

### v2.16 · 更安静的扫描页（2026-11-30）

- 扫描页在模型渲染完成后可以放背景音乐,关闭按钮旁多了一个音符开关。音频随 App 资源一起分发,不进公开仓库
- 「完成」按钮原来固定等 15 秒才出现,因为页面始终没报告渲染完成。现在改听渲染器自己的完成信号,模型出来约五秒后按钮就出现,不再空等
- 十一个热点按观琴顺序重新编号:正面 1 至 7,侧面琴腹 8,背面 9 至 11。手机上的讲解框按琴身轮廓逐个摆位,琴头、品、弦轴、背板都落在部位旁边的空处

### v2.17 · 把第一个锚点的开销提前付掉（2026-12-01）

- 扫描页只在第一次点锚点时顿一下,背景音乐跟着断。把点击顺序倒过来,顿挫就跑到另一个锚点上,说明它属于「第一次点击」而不是某一个部位
- 那是三笔每次加载只发生一次的成本:近景那层 LOD 解码并上传显存、首个讲解框的中文首次排版、动画轨把相机交给轨道控制器。热缓存下实测以 LOD 上传为主,是稳定帧的四到六倍
- 引擎是按帧给 LOD 文件倒计时的,引用归零后再保留 100 帧才释放,所以飞过去再等一会儿的预热会自己失效。停在后台的页面把帧循环挂起了,不出帧就不倒计时,近景数据会一直留在显存里
- 页面在黑色加载遮罩后面预热:先飞到第一个热点、停住等细节落稳、再飞回全景,然后才报就绪。整段遮罩保持不透明,用户看不到相机在动
- 这一版 App 启动时就在主界面背后把页面加载好,就绪后挂起帧循环。点进观琴页拿到的是一个已经热好的页面,第一个锚点不再为「第一次」付账
- 不再每次飞行都暂停音乐:既然飞本身不再是开销,音乐就一路放下去

### v2.18 · 观琴页每次都从同一个起点开始（2026-12-02）

- 点过锚点后退出观琴页,再进来时琵琶停在上次那个特写上,看着像页面卡住了。现在打开就回到最初的机位,自转重新开始
- 复位一并清掉上次的选中:琴旁的讲解框、右侧路线里被标红的那个部位、以及只显示当前朝向那一组热点的筛选,都回到初始状态

### v2.19 · 把首锚点的绕路全部撤掉（2026-12-02）

- 首个锚点那一下卡顿在手机上还在,凡是提前替它付账的做法都撤了。观琴页不再在加载遮罩后面预热,不再先飞到一个锚点再飞回全景才报就绪,App 也不再在启动时把页面放到后台加载
- 引擎是在相机不再需要某个细节文件之后按帧倒计时,一百帧后才释放。飞过去再等一会儿的预热会自己失效。把帧循环挂起能让细节留在显存里,但页面因此要加载两次:启动时一次,等用户真正打开时再一次
- 把那个帧数调大、让细节整个会话都留着,也没有用,卡顿原样回来
- 剩下的是最朴素的行为:打开才加载,模型在了就报就绪,第一个锚点该花多少就花多少。v2.18 的复位保留,因为它管的是落在哪里,不是到得多快
- 相机移动时音乐不会暂停

### v2.20 · 拨弦的力度,以及第二批录音（2026-12-08）

- 录了四根空弦的轻、中、重三档力度各三拍,又录了同样四根弦在琴颈上的三个位置:比空弦高五度、十二度和两个八度。加上此前那几批,切分后一共 89 个音频文件、20 分钟,来自 13 份原始录音共 42 分钟。每个文件都是 48 kHz、24 bit、立体声,用报幕时间戳加能量包络自动切分,没有手工剪
- 四个按弦位置落在一条很干净的阶梯上,四根弦完全一致:比空弦高五度、十二度和两个八度。报幕没报品号,位置是从录音里量出来的
- 力度会改变音色,不只是改变音量,而引擎原先假设的是后者。子弦上轻拨和中拨的最强分音都在第四谐波,重拨却把它挪到第三谐波,第五和第六抬起来最多 13 dB。三档力度的音头几乎一样,之后才各自稳定成不同的频谱,所以差别在音本身,不在那一拨
- 亮度、拨弦位置和梳状零点的深度,现在按弦、按力度档分别拟合,目标是音头后 0.15 到 0.50 秒那段稳定下来的部分。梳状零点跟亮度一样重要:它才是压住高次分音的东西,拨得重就把零点填浅。拨得重还会把弦拉紧,子弦约拉高四分之一音程、缠弦约八分之一,引擎现在也这么做
- 拨得重同样会改变按弦音的衰减速度,而老规则的方向是反的:它让音变慢,实测却是比空弦高五度的音衰减快约 1.2 倍、十二度约 1.35 倍、两个八度约 1.6 倍。现在衰减速度跟把位的对数成正比而不是跟把位本身成正比,因为决定它的是弦的张力,不是还剩多长一段在响
- 拟合器有一处缺陷值得记下来。衰减误差以 dB/s 计、却除以 10 归一,比谐波项弱了一个数量级,优化器等于可以随便放衰减参数,它最后停在了边界上。把衰减误差改成跟谐波误差同一量级后,缠弦拟合出的衰减从 40 秒降到 11.6 秒,渲染出的衰减率与实测相差不到 2 dB/s
- 十一月和十二月两批录音的拨弦位置不一样,约 0.145 和 0.18 个发声音长,两套参数互相套不上:各自在自己那批数据上都更好。现在引擎用的是十二月那批,因为它是较近的演奏,而且同时带了力度层和按弦音。两批的房间底噪完全一致,所以差别出在演奏上,不在录音设置
- 子弦原先带一个修正,直接覆盖环路滤波器,好让钢弦的 8-12 kHz 分音活下来。现在亮度是照着力度档拟合的、梳状零点也一起拟合,这个修正不再需要:对着录音量,它让子弦更差。现在四根弦都是零,子弦的亮度跟其他弦一样跟着力度走
- 对着力度录音量,在音符稳定段的谐波列上,四根弦的加权谐波误差从 88.7 降到 42.0。两套参数各自在拟合它的那一批上更好:在 11 月那批上旧参数得 72.0、新参数得 84.5,所以引擎里用的是 12 月这批而不是 11 月那批。Swift 内核本身渲染后按同样口径量,单音是 63.1
- 音名读数和 tuner 不受力度带来的音高变化影响,因为两者报的都是弹的那个音位,不是发出来的音高。所以拨得重时声音会比自己的标签偏高一点,真琴也是这样
- 离线音准校验改用最轻的那档力度拨弦,因为拨得重会把弦拉紧,而这里量的是延迟线准不准,不是演奏出来的效果。改完之后四空弦仍在 0.1 音分内,128 个音位仍是 0.00 音分

### v2.21 · 按弦的实录（2026-12-10）

- 以前 App 到达按弦音只有一条路：把拟合好的模态模型按品数移调。那是规则，不是测量。现在每根弦有三个把位的实琴录音，可以换过来用
- 录音里的把位标着低、中、高。对着空弦量下来，四根弦一致地分别是高五度、高八度、高两个八度，也就是第 5、12、24 个音位，在 App 里叫相五、品六、品十八。每段录音都比它那个品位的等律音高略高——手指落得稍偏就是这个样子——所以播放时会被拉回 App 报的那个音高，这跟拟合的空弦本来就在用的处理是一样的
- 录音是在 App 自己的渲染循环里播的，不另开一路播放器：混音只走一条路，总增益对它们跟对别的声音一样。已经响着的音不会被改掉
- 这个开关默认是开的。它是同一个音的两种到达方式的比较，该选哪个是演奏者的事
- 读这些录音要花的时间在主线程上是能感觉到的：十二段各八秒，每一段都得先量出音高才能按对的音高播。所以读取改到后台，在引擎建好的时候就开始，开关一拨就生效
- 录音的音高测量放在时域里做，只算用得上的那些滞后量。用变换原则上更快，先试过，但出来的版本在「二次分音最响」的音上会选错峰，而这里音高错了，每一个实录都会走音
- 同一个包里另附的八段力度候选没进 App。它们是把合成音往录音的频谱上塑形的结果，不是录音，而且是三档硬切、档间没有插值。值不值得用，得在真机上拿耳机和扬声器都比过才算数。文件留在 `Recordings/VelocityCandidates/`，不随仓库发布。这次整合的来龙去脉、把位的测量依据和验证数据，记在 [`INTEGRATION_2026-12-10.md`](INTEGRATION_2026-12-10.md)

### v2.22 · 录得出声的按弦音,以及它旁边的品位（2026-12-12）

- 打开开关,那三个按弦位反而没声音,原因在我:播放器自己带了一个开关,却从来没人把它打开,于是音走了实录这条路、发现没东西可播,就哑了。现在只有一个开关,归合成器管;某个音位没有录音就退回模型,不会静默
- 一个响了大约四秒的音以前会把 App 打断。播放头按单样本推进,插值却把缓冲当帧号去读,于是读到了录音末尾之外。两个数现在用同一个单位,实录想响多久都行
- 读录音不再在音频线程上分配内存、也不再加锁:按索引直接从槽里取出那一段,而且每个把位只有一遍录音可选
- 修好之后,接缝听得出来了,而且能量出来而不是猜出来。中弦上,模型那一条路在高把位根本没有基频:第二十四音位比它自己最强的分音低 53 dB,第十二音位低 71 dB;实录里基频就在最强分音那一级。模型是在空弦上拟合的,空弦上基频本就是最强的东西,把整组分音按品数往上缩放,就把这个音的底子缩掉了
- 这就是为什么那三个实录把位听着像另一件乐器,为什么差距是质变而不是量变。出路是加锚点:六个位置,每相邻三个半音一个,每个锚点自己拉过去覆盖邻居,实录的音色就处处都在,而不只在三个点上
- 已经有了的是第五、第十二、第二十四个音位,也就是相五、品六、品十八;还要补的是品三、品十二、品二十二,即第九、第十八、第二十八个音位。位置图画在真琴正面照上,见 [`Docs/recording-anchors.png`](Docs/recording-anchors.png)
- 补录之前先做那个便宜试验:让每个锚点拉过去覆盖邻居,听接缝会不会合上。合上了,差距就只是锚点多少的问题;合不上,再多录也补不上,问题在别处
- 这次整合的来龙去脉、三个把位的测量依据和验证数据,记在 [`INTEGRATION_2026-12-10.md`](INTEGRATION_2026-12-10.md)

### v2.23 · 三段录音,二十八个音位（2026-12-12）

- 那三段录音以前只管三个音位。一段录音拉开五个半音之内音色不变,所以现在每段也管邻居:相五管第一到第十,品六管第七到第十七,品十八管第十九到第二十九。打开按弦实录开关后,三十一个按弦音位里有二十八个由录音来播。以前那三段是海中的孤岛,前后都是模型音;现在连成一整片,只剩三个音位留给模型
- 拉伸靠重采样,所以动的只有音高。一段录音比它那个品位的等律音高几个音分,播放时被拉回 App 报的音名,这跟拟合的空弦本来就在用的处理一样
- 拉过的音现在在录音结束时结束,不再是数够固定帧数就停。之前往下拉的音会丢掉最后六分之一的余音,往上拉的会提前收尾。现在时长跟着速率走:原速 8.00 秒,下拉三半音 9.51 秒,上拉 6.73 秒
- 十二段录音彼此差 12.6 dB,最轻的一段要抬 12 dB 才能对上模型在同一音位的响度。所以接缝一半是音色、一半是响度。现在每段录音都按模型给同一个音的响度做了校准,两条路处处差在 2.7 dB 以内,大部分在一个分贝以内。校准最大的一段是缠弦的高把位,那段录音本来就轻;这批录音的底噪比乐音低 39 到 56 dB,抬起来也不会把底噪带出来
- 仍然走移调模型的是空弦、品十二、品二十四、品二十五。那几处基频仍比最强分音低 30 到 70 dB,接缝听起来就是这个样
- 再录两段就能全补上:品十二和品二十二。射程放到四个半音,六个锚点就把除相一以外的全部按弦音位盖住
- 校验方式是把四根弦的 128 个音位全部用 App 自己的内核渲一遍,再拿每一个渲出来的音位去和它可能来自的三段录音对:每一个都是最近的那段录音重采样出来的,留模型的三个音位则三段都不像
- 录音也不都带基频,接缝跟着基频走,不是跟着音位走。原始录音里,按弦音的基频在相五比最强分音低 43 到 55 dB,品六低 22 到 36 dB,品十八就是最强分音本身,四根弦都一样。模型那一条路也没有:拟合用的空弦分音栈里,三根弦根本没有基频那一项,因为空弦录音本身也没有。两边都在薄的地方就合得上——相五那一片两条路的分音轮廓只差 11 到 14 dB——在实录饱满的地方差得最开:品六 12 到 34 dB,品十八 23 到 31 dB
- 按弦音的基频会随音长出来。相五那段从起音的低于最强分音 54.6 dB,到两秒后的 30.9 dB、五秒后的 23.5 dB。所以两条路在起音那一瞬间最像,音拖长了才慢慢分开
- 录音链路大概是低把位没有基频的原因:话筒贴着面板,面板自己的频段辐射得好,弦的低基频辐射得差。按弦音越高,面板越能把它带出来,所以基频在琴颈下段没有、在上段最强。低把位换远一点的话筒摆位重录,基频能回来——接缝反而会更大,因为错的是模型
- 三个锚点的顺序也定死了。正好夹在两段录音中间的音位,每次启动都得挑同一段,而字典是不保顺序的

### v2.24 · 开门就是三维扫描（2026-12-16）

- App 启动时直接进自己那把琴的三维高斯泼溅页,不再是 Canvas 照片投影页。扫描呈现的是琴真正的样子,照片投影留作照片图标后面的一层轻量备用视图
- 扫描页的按钮现在写成「开始体验」。以前叫「完成」,只是关掉这一层,把人留在观琴页;现在直接进二维演奏板,从看到琴到弹琴只要点一下
- 演奏板上留了两个回看入口:地球图标回三维扫描,照片图标打开 Canvas 照片投影页;设置里也有这两项。原来的旋转图标撤掉了,因为不再有需要转进去的观琴页
- 从 Canvas 页点立方体仍然进三维扫描,那边的「开始体验」同样落到演奏板。无论从哪个视图过来,这个按钮最后都在琴弦上
- 声音选择现在按角色标注两套音色:实测模态标为默认,波导模型标为备用。实际发声没有变——实测模态从 v2.7 起就是默认,资源加载失败时仍由波导接管。标注只是把这套先后关系显示出来

### v2.25 · 2.0.0 拟合与 final6 起音层进 App（2026-12-20）

- 默认音色换成 ElectricPipaKit 2.0.0。v2.7–v2.24 的空弦模态引擎——四组沿品移调的空弦预置、每弦 44 到 90 个分音加 1.5 s 残余——随它的 `model.json`、`provenance.json` 与四条残余层一起退役;`Core/KitResources/` 换成 `clean.json`、`attack.json` 与 `attack-residuals.bin`
- 128 个音位——44 实测、80 插值、品 25 的 4 个外推——全部出自同一份参数包:每音 17 到 30 路衰减正弦模态(平均 24 路),各有频率、初始相位与分段线性包络。参数包与公开的 `clean.json` 逐字节一致(SHA-256 18d42c83…),加载时逐项检查
- 44 个实测锚点叠的是起音增强实验固定参数的 `final6` 层:录音减去时变谐波重建(20% 起点、0.5 ms 步进,26 个谐波、50 ms / 25 ms 最小二乘),重采样到拟合音高,截到 3 s 并从 2.85 s 线性淡出,按残差幅度的 2.4 倍(1.5 × 1.6)叠上去。稳态贴近底噪的五个锚点——四根弦的品 21 与第三弦的品 9——借同弦健康邻居的层重采样到该音高,替法与 `clean_substitute.py` 相同;其余 84 个音位没有录音可减,保持纯 2.0.0
- 残差层以 2.0.0 原始声部域存放,共 12,672,000 字节单声道 Int16,每段的缩放与来源记在 `attack.json`,力度、止音、明暗与总增益对音和层一起生效。`Scripts/export_attack_layer.py` 能从阶段三录音重算全部 44 层
- 44 个锚点上,这层把相对录音的前 15 ms 能量误差从 2.96 降到 1.57 dB,频谱平坦度误差从 0.0929 降到 0.0248,第一弦尾音的非谐波占比从 1.2% 抬到 32.1%(录音 32.9%);前 4 ms 误差 4.02 dB,纯模型为 3.11 dB。48 kHz 下四根空弦与 final6 链核对:峰值 0.484 / 0.315 / 0.328 / 0.333(链 0.480 / 0.316 / 0.334 / 0.327),前 5 ms 与稳态之比 5.44 / 4.47 / 3.65 / 3.85(链 5.72 / 4.68 / 3.78 / 4.12),顺序为第四弦到第一弦。没有一层超过 0.582,没有一音超过 0.970,不会削波
- 新声部支持任意输出采样率:包络断点留在 48 kHz 参考域,声部每输出采样前进一个分数参考位置,44.1 kHz 下起音比例保持(3.85 变 3.84)。每个声部 8 s 自然释放;止音是 6 ms 指数淡出
- 明暗改成绕 1 kHz 的频谱倾斜:(f / 1000 Hz)^tilt,tilt = (值 − 0.5) × 0.7;拨弦位置按拨片节点相对有效弦长 0.25 处的中性位置重新加权(|sin(kπp)| 对中性值,上限 2.5,再做 RMS 归一)。两者在中性设置下都恰好是恒等变换,默认发出来的就是拟合音
- 引擎里 128 个声部在主线程一次建好,按弦号与品号存放;每根弦只有一个活动品,拨到新品时前一个音立即止住。声部与残差层在音频线程渲染,零分配、无锁、无逐采样分支;同情共振器、推拉音的重新定音、可选按弦实录(如今叠在同三个位置的 2.0.0 音之上)与波导兜底都保留
- `Scripts/verify-kit-model.swift` 为新引擎重写并通过:参数包完整性、四空弦峰值与起音比例对 final6 链、44.1 kHz、8 s 释放、明暗、拨弦位置、止音与发声计数

### v2.26 · 按弦实录默认打开、去掉角色标注（2026-12-20）

- 按弦实录现在默认播放。2.0.0 模型已经覆盖全部 128 个音位,所以这个开关不再是「有模型」和「有空缺」之间的比较:它让实琴在那三个录过的位置上发声,其余音位仍由拟合音发声。录音在后台读取,因此先听到拟合音,录音一到就重建内核,不用再点一次,录好之后也不会留下「还在读取」的旧提示
- 声音选择里的两套音色现在只写名字——2.0 模态与波导模型。v2.24 加的「默认」「备用」角色标注去掉了;先后关系没变,只是控件上不再写这些字

### v2.27 · 品12接上实录,录音的嗡声滤掉（2026-12-22）

- 品12原先是整个音域里唯一夹在两段实录之间的把位。中把位的录音只管到 fret 17,高把位从 fret 19 起,于是 fret 18 一个音掉回拟合模型,旁边的音却都是实琴在响。我把中把位的覆盖扩到六个半音,品12现在也走实录。四根弦的品11、品12、品13都逐级上行,高把位没有受影响
- 录音里有一段来自设备的 48.8 Hz 嗡声。它在音下面听不出来,尾音里却露出来变成一点电流声,按弦实录和 final6 残差层里都有。现在每段音频在加载时、离开音频线程的情况下,过一遍 100 Hz 的四阶高通,前后各走一次。嗡声频段降了约 20 dB,每个音的基频基本不动,最低的按弦音损失不到半分贝。起音没有被搬位,播放时也没有新增计算

### v2.28 · stage3 按品录音成为实录音色（2026-12-23）

- 实录音色改用 stage3 那批录音(ZOOM0041–0046),不再用 v2.21 的三把位录音。那批在每根弦上实测了 11 个品位——空弦、相五、品 1/3/6/9/12/15/18/21/24——每音三遍。按音准和尾段底噪每处挑一遍,得 44 段。App 里每个品位取最近的一条,最多差两个半音,播放速率修正从原来的 41% 收窄到约 12%,旧锚点边界上的四处音色跳变随之消失
- 每段裁成 4.3 s,起音前留 0.05 s 静音,离线滤掉设备嗡声和尾段宽频沙沙,并按同一品位的 2.0.0 模型电平校平,实录与模型之间不再有音量台阶。包内由十二段 8 s 录音换成四十四段 4.3 s,总体积 34.6 MB 替代 25.7 MB
- `PipaRecordedPlayer` 现在知道输出端的真实采样率,播放头除了音高修正之外还按 `48000 / outputRate` 推进。此前它一律按 48 kHz 算,一旦系统把会话降到 44.1 kHz,模型仍准、所有实录却整体低约 145 音分。48 kHz 与 44.1 kHz 两种输出各测一遍,现在两者相差不到 0.1 音分

### v2.29 · 实录按正确的弦校平（2026-12-23）

- `Scripts/export_stage3_notes.py` 里的参考电平表四行弦号错开了一位。当初测这张表的 Swift 探针把 App 弦号 0–3 标成 s3 到 s0,而正确写法是 s4 到 s1,抄表时便按错标签落了行。于是 44 段录音全部拿别的弦的目标电平校平,其中二弦 fret 27 偏差最大,尾音比邻居低约 7.5 dB,高把位一路掉下去
- 用修正弦号后的 Swift 探针重新渲染 2.0.0 真引擎,测得 44 个准确参考电平,重写表格后重导全部 44 段 WAV 与清单。每段起音后的电平与目标偏差不超过 0.89 dB,中位 −0.33 dB,没有触发限幅。二弦 fret 27 尾音回升约 10 dB,一弦同一位置多余的音量被压回。模型本身没动,只重建了离线校平表与包内录音

### v2.30 · 清理三处高把位录音（2026-12-24）

- 三弦 fret 27 偏轻,是因为 `MODEL_RMS` 里这一格的目标值 0.0092 来自 2.0.0 模型在该锚点的失真拟合(信噪比 4.6、基频占比不合格),比相邻的 fret 24 与 fret 30 低约 8.5 dB,把一条原本正常的录音压到 0.358 倍。改用相邻两格插值的 0.0255 后,起音电平回到 0.0493、峰值 0.433,与上下两品持平
- 原先选 take 只看音准和 2–10 kHz 尾段底噪,放过了两条有问题的录音。二弦 fret 18 的 take 3 在 541 / 809 / 1349 / 1622 Hz 有很强的非谐波共振峰,比另外两遍高约 10 dB,现改 take 1,只剩基频与谐波。一弦 fret 27 的 take 2 带 100 Hz 以下的低频隆隆声(−76.4 dBFS),take 3 尾段有突刺,现改 take 1,并只对这一条加七道窄带房间驻波陷波、第二级 100 Hz 高通和提前淡出
- 导出脚本现在也量 100 Hz 以下的隆隆声,并在衰减的多个时刻取尾噪,清单增加 `rumbleDb` 字段。44 段里只有 `s2_f18.wav`、`s3_f27.wav`、`s4_f27.wav` 变化,其余 41 段与 v2.29 逐字节一致。工程源码注释统一改成英文

### v2.31 · 抹平一弦中高把位的音色过渡（2026-12-24）

- 四弦品 9（内部 fret 15）改用 take 1。四弦品 21（fret 27）三遍录音的基频都太快掉进底噪,于是不再用它自己的录音,改由同弦健康的 fret 30 锚点重采样 1.24531 倍得到（651.61 → 523.23 Hz）,清单里记下 `substitutedFrom` 与 `resampleRatio`。一弦品 9 先试过 take 3,在下面的统一处理里定为 take 2
- 一弦品 7→品 8 与品 10→品 11 两处接缝,也就是锚点 f12 → f15 → f18,听感上仍显得突兀。对 0.05–0.55 s 做窄带谐波分析后原因很清楚:f12 的三遍录音基频只占 H1–H8 能量的 2.4–4.3%,二倍频占 48–58%,声音薄而发哨;f15 的 take 3 基频升到 32.6%,四倍频却在 2114 Hz 有个占 25.3% 的尖峰,take 1/2 同处只有 6–8%;f18 的 take 2 基频占 54.4%,高次谐波很弱。衰减也一级一级往下掉:从 0.05–0.55 s 到 0.9–1.9 s 分别是 −18.1 / −26.6 / −28.0 dB
- 单靠换 take 能去掉 2114 Hz 尖峰,却抹不平 f12→f15,因为 f12 三遍录音的基频都同样缺失。`Scripts/export_stage3_notes.py` 新增 `apply_timbre_unification()`:对 f12 与 f15 的各次谐波加零相位窄带带通增益,基频抬升上限 +7 dB,相位与非谐波噪声底都不动;再对 f12 尾音用二分求解一条有上限的指数斜率,只压不放大。f18 保持 take 3 不动
- 两处接缝的谐波形状对数距离从 0.454 / 0.562 降到 0.209 / 0.355,衰减变为 −23.0 / −24.9 / −26.0 dB,尾噪 −85.2 / −57.6 / −58.2 dBFS。与 v2.30 相比只有五个 WAV 变化（`s4_f15`、`s4_f27`、`s1_f12`、`s1_f15`、`s1_f18`）,其余 39 段逐字节一致。实录分支建立在 2.0.0 拟合之上,并非独立:导出的 WAV 按 `MODEL_RMS` 校平,这张表是 `PipaKitSynth` 逐锚点实测的输出电平;起音实验阶段建立的 44 锚点质量判据决定 take 选择与相邻锚点替代;运行时实录播放器挂在 `PipaKitSynth` 内,与模型共用渲染循环和 masterGain。在 v2.31 当时的实现下,默认开关打开且 44 段录音加载完成后,`PipaKitSynth.pluck` 在全部 128 个音位上都先于振荡器声部返回;v2.32 已把实测录音收回到 44 个锚点。完整诊断链、被否方案与判据记在 `ElectricPipa-Modal/recorded-playback-refinement/`

### v2.32 · 实测录音只用于 44 个实测锚点（2026-12-24）

- 2.0 模态音色仍默认打开按弦实录,但只在 44 个实测锚点(每弦 11 个品位)播清洗后的 stage3 录音;其余 84 个音位走各自 `clean.json` 里的 2.0.0 拟合配方,不再把相邻锚点拉扯最多两个半音,也不叠加 `final6` 残差——残差层本来就只存在于这 44 个锚点。关掉实录开关时,全部 128 个音位走 2.0.0 模型,这 44 个锚点再叠固定参数的 `final6` 层
- `PipaKitSynth.pluck` 现在先检查 `PipaRecordedNotes.frets.contains(clampedFret)` 才进入实录播放器,并删掉了 `PipaRecordedNotes.nearestFret(for:)`。用真实引擎渲染前 0.1 s 验证:44 个锚点与实录播放器的相关系数为 0.49–0.997、与纯模型为 −0.25–0.33;84 个非锚点音位与纯模型的相关系数为 0.65–0.96

### v2.33 · final6 起音层扩展到全部 128 个音位（2026-12-24）

- 2.0.0 拟合配方是正弦模态之和,自身没有宽带拨片起音。v2.32 下 44 个实测锚点有固定参数的 `final6` 残差,其余 84 个音位却完全没有起音。`Scripts/extend_attack_layer_128.py` 用同弦左右相邻两个实测锚点的残差做音高对齐插值,给这 84 个音位补上起音层,这样全部 128 个音位的拟合音色都有拨片瞬态
- 对位于锚点 L 与 R 之间的目标品位,先把两条锚点残差按 `target_hz / anchor_hz` 重采样,各自归一到单位峰值,再按半音距离 `alpha = (f - L) / (R - L)` 混合,最后按 final6 的标定 `K * 1.6 * r_steady(f) / NORM_RMS` 乘以两个锚点的峰值系数插值定标。44 条实测残差逐字节不变,含五个 donor 替代;`attack.json` 现有 128 个条目、`attack-residuals.bin` 35.2 MB,`PipaKitModel.expectedAttackAnchors` 改为 128,`PipaKitVoice` 对每个音位都叠加起音层。原先 44 锚点包的最高锚点是 pin31,漏掉了四个 fret 30 音位,这次也一并补上
- 真实引擎验证:128 个音位全部加载到非空起音层;44 个实测锚点渲染结果与 v2.32 逐样本完全一致,105600 个样本最大差 0.0;84 个插值音位的前 15 ms 起音/稳态比中位 20.0 dB,锚点为 20.2 dB,没有削波。插值残差来自相邻锚点而非本音位实测,因此拟合报告的 44 位置指标仍不外推到这 84 个音位。方法记录见 `ElectricPipa-Modal/attack-enhancement/docs/method.md`

### v2.34 · 按弦实录默认关闭（2026-12-24）

- `AudioEngine.usesRecordedFrettedNotes` 默认改为 `false`。128 个音位统一走 2.0.0 拟合音色与 `final6` 起音层,44 个锚点与其余 84 个音位之间不再发生声源切换。44 段清洗实录仍随包,可在演奏设置里打开做 A/B 对比
- 用真实 Swift 内核把两条完整 128 音位路径都渲染出来核对过:v2.31 的就近锚点外推下,84 个音位被拉伸,中位 5.61%、最大 12.25%;相邻品位的谐波形状对数距离在共用同一锚点的 84 对上是中位 0.029,但在 40 处换锚点处跳到中位 0.422(p95 0.754、最大 0.854)。v2.33 拟合音色关掉实录后,全部 124 对相邻品位的同一距离是中位 0.141、p95 0.330,没有断崖。相对十二平均律的音高误差,拟合音色中位 0.01 音分、外推实录中位 −4.00 音分;起音延迟 0 ms 对中位 26.9 ms,后者来自导出录音自带的 50 ms 前置静音。在 44 个锚点上,外推实录对清洗参考的谐波形状距离中位 0.006,拟合音色为 0.214。拟合音色的中位电平高 1.7 dB、128 音位电平跨度宽 3.3 dB,20–100 Hz 隆隆声比滤过的实录高约 20 dB
- 试听对照与完整指标表记在 `ElectricPipa-Modal/recorded-playback-refinement/method.md` 第 7 节

## 已知限制 / 待改进

- 琴体滤波器与每弦环路参数已用自己的录音拟合,现在覆盖三档力度。打开可选的按弦实录开关时,44 个实测锚点(每弦 11 个品位)播清洗后的录音,其余 84 个音位走各自的 2.0.0 拟合配方,锚点边界上仍可能听出音色台阶;关掉开关后,128 个音位共用拟合音色与实测或插值的 final6 起音层
- 模态模型只在 128 个音位里的 44 个上实测(每弦 11 个);其余 80 个由这些锚点插值,品 25 的 4 个沿用自己品 24 的音色升半音。拟合指标只在 44 个锚点上成立:拟合报告写明 44 个位置的指标不能外推到另外 84 个,我也不在那 84 个上作此声明。v2.33 起这 84 个音位也带 final6 起音层,但它由相邻锚点插值而来,不是本音位的实测起音
- final6 起音层是残差而不是模型:一段长 3 s 的「录音减谐波重建」,重采样到拟合音位的音高,带着拨片噪声与正弦叠加缺掉的同情共振和琴体共鸣。它是采样声音,44 个实测锚点 12.7 MB、84 个插值音位 22.5 MB,合计 35.2 MB;其中五个锚点(四根弦的品 21、第三弦的品 9)自身稳态贴近底噪,借同弦健康邻居的层。对录音量,它改善了前 15 ms 能量误差与频谱平坦度,前 4 ms 误差反比纯 2.0.0 略差(4.02 对 3.11 dB)。验收只有我一个人听:单一听者、没有盲 ABX 测试,也没有他人的听音测试
- 链路自己量到的第二弦尾音偏高:叠层后非谐波占比达到 48%,录音为 35.2%,可能补过了头。一轮试听没有把它判成问题,这里作为记录在案的保留
- 这层的增益(1.5 × 1.6)、起点阈值(峰值 20%)、3 s 长度与 2.85 s 淡出都是 final6 链的固定参数值,留下是因为过了听感验收。9 KB 的参数化起音曾试过但未发布:白噪声的质感听上去发「沙」,平坦度误差 0.1307,而 final6 是 0.0218
- 模型按标称十二平均律音高合成,拟合所用的部分录音却不在标称音高上:第三弦品 21 的三遍录音强峰都在 657 Hz 附近,标称约 698 Hz,品 24 的录音也有偏移。在这些锚点上做对比因此包含音高差。拟合有意保留目标音高;第四弦品 18 沿用自己那套已认可的专门拟合
- 可选的 44 段 stage3 实录已按同一品位的 2.0.0 模型校平,但同情共振器仍固定在空弦频率上,所以实录与拟合音音量接近、频谱并不完全一样
- 六对同情共振耦合系数是在空弦、单一力度、其他弦自由共振的条件下测的。模态模型上四个同情共振器固定在空弦频率(220 / 164.814 / 146.832 / 110 Hz),由拨弦经这些耦合系数激发,并随该弦一起止音;按弦音与手指止音仍沿用通用模型
- 扫描页第一个锚点仍然比后面的贵,近景细节是在第一次移动时才解码的。提前替它付账的做法试过几轮又都撤掉了,最后保留的是最朴素的行为
- Bundle Identifier 现在是 `com.zehuiwu.electricpipa`,上架前换成你自己的团队标识
- 明暗滑块统一移动四根弦;分弦亮度引擎里已经有,只需在界面上暴露
- 模拟器上音频可用,但音色落位以真机为更可靠的参考

## 许可证

个人项目源码,欢迎交流与学习。
