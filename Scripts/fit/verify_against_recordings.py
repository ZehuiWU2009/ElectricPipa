# Created by Zehui Wu (吴泽荟) on 2026/12/8.

"""Compare the Swift kernel against the recordings, in the settled part of a note.

The window is 0.15 to 0.50 s after the attack. That is where the note has
settled and where the force of the strike shows up, and it is the part that
decides how the note sounds.

The measure is the harmonic series in narrow windows around k*f0, in dB below
the strongest partial, and nothing else. A band average would be dominated by
whatever else lives in the band, including the sympathetic ring of the three
strings that were not played.

Run it after compiling the kernel:

    xcrun swiftc -O -sdk "$(xcrun --sdk macosx --show-sdk-path)" -swift-version 6 \
        Core/PipaSynth.swift Core/PipaString.swift Core/PipaBody.swift \
        Core/PipaTuning.swift Core/PipaSoundEngine.swift Core/WavFile.swift \
        Scripts/verify-force-model.swift -o /tmp/verify_force
    /tmp/verify_force /tmp/pipa_force_check
    python3 Scripts/fit/verify_against_recordings.py
"""
import os
import sys
import wave

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from pitch_measure import load24

REC_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), 'Recordings', 'zoom0017', 'split')
SYN_DIR = '/tmp/pipa_force_check'

OPEN_F = {'s4': 110.0, 's3': 146.83, 's2': 164.81, 's1': 220.0}
DYNAMICS = ('soft', 'medium', 'loud')


def load_mono(path):
    with wave.open(path, 'rb') as w:
        raw = w.readframes(w.getnframes())
    a = np.frombuffer(raw, dtype=np.uint8).reshape(-1, 3).astype(np.int64)
    v = (a[:, 0] | (a[:, 1] << 8) | (a[:, 2] << 16))
    v = np.where(v >= 0x800000, v - 0x1000000, v).astype(np.float32) / 8388608.0
    return v.reshape(-1, 1)


def steady(y, f0, kmax=12):
    """Harmonic series of the settled part of one note, in dB below the peak."""
    y = np.asarray(y).reshape(-1)
    y = y[int(0.15 * 48000):int(0.50 * 48000)]
    y = y - y.mean()
    n = 1 << 17
    S = np.abs(np.fft.rfft(y * np.hanning(len(y)), n))
    fr = np.fft.rfftfreq(n, 1.0 / 48000)
    out = []
    for k in range(1, kmax + 1):
        f = k * f0
        if f > 0.45 * 48000:
            break
        m = (fr >= f * 0.975) & (fr <= f * 1.025)
        if not m.any():
            continue
        out.append((k, 20 * np.log10(S[m].max() / S.max() + 1e-20)))
    return out


def main():
    losses = []
    for tag in ('s1', 's2', 's3', 's4'):
        print(f'===== {tag} =====')
        for dyn in DYNAMICS:
            rec = load24(f'{REC_DIR}/pipa01_{tag}_open_tan_{dyn}_01.wav')
            syn = load_mono(f'{SYN_DIR}/{tag}_{dyn}.wav')
            rd = steady(rec.mean(axis=1), OPEN_F[tag])
            sd = steady(syn, OPEN_F[tag])
            ks = np.array([k for k, _ in rd])
            r = np.array([v for _, v in rd])
            s = np.array([v for _, v in sd])
            d = s - r
            w = np.where(ks <= 2, 0.2, 1.0) * np.where(ks <= 8, 1.0, 0.5)
            loss = float(np.sum(w * np.minimum(d ** 2, 3600)) / np.sum(w))
            losses.append(loss)
            print(f'  {dyn:7s} rec ' + ' '.join(f'{v:+5.0f}' for v in r[:8]))
            print(f'  {dyn:7s} syn ' + ' '.join(f'{v:+5.0f}' for v in s[:8]))
            print(f'  {dyn:7s} d   ' + ' '.join(f'{v:+5.0f}' for v in d[:8])
                  + f'   loss {loss:.1f}')
    print(f'\nmean loss {np.mean(losses):.1f}')


if __name__ == '__main__':
    main()
