# Created by Zehui Wu (吴泽荟) on 2026/12/8.

"""Fit the per-string parameters against the steady part of the note.

The first fits measured the harmonic series over 0.10 to 1.60 s. That window
includes the first tenth of a second, where the string is still settling and
the spectrum is not the one the note will keep. It is also the part where the
recording is least clean: the pick noise and the room are still loud.

This fit uses 0.15 to 0.50 s instead, which is the settled state of the note
and the part that decides how it sounds. The force-level recordings show that
this is also where the force of the strike shows up: the attack of a soft, a
medium and a hard pluck are nearly identical, and the three settle into
different spectra afterwards.

What the measurements say about force, measured on the Zi string:

    soft    k1 -42  k2 -24  k3  +0  k4  -1  k5  -7  k6 -15
    medium  k1 -46  k2 -24  k3  +0  k4  +0  k5  -4  k6 -11
    hard    k1 -44  k2 -22  k3  +0  k4  -1  k5  -2  k6  -2

The fifth and sixth partials move by 13 dB between the extremes, and the
fundamental barely moves at all. A single brightness knob cannot do that on
its own: raising the brightness lifts every partial above the fundamental,
not just the upper ones.

The comb notch is fitted together with the rest. The deep notch that the
pluck point carves is what keeps the upper partials down, and it is also what
makes a hard pluck brighter: the notch is dug by the plectrum, and a harder
stroke digs a slightly different one.
"""
import json
import os
import sys

import numpy as np
from scipy.optimize import differential_evolution, minimize

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from fast_kernel import render_at
from fitlib import harmonic_decay, harmonic_table
from pitch_measure import find_f0, load24

SR = 48000
REC = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), 'Recordings')
OUT_DIR = f'{REC}/pilot/fit_test'

#: String index in the engine, recording tag, open-string frequency.
STRINGS = [
    (0, 's4', 110.00),
    (1, 's3', 146.83),
    (2, 's2', 164.81),
    (3, 's1', 220.00),
]

DYNAMICS = ['soft', 'medium', 'loud']

#: The window that carries the settled tone.
STEADY = (0.15, 0.50)


def steady_spectrum(x, f0, kmax=12):
    """Harmonic series of the settled part of one note, in dB below the peak."""
    y = x.mean(axis=1)[int(STEADY[0] * SR):int(STEADY[1] * SR)]
    y = y - np.mean(y)
    n = 1 << 17
    S = np.abs(np.fft.rfft(y * np.hanning(len(y)), n))
    fr = np.fft.rfftfreq(n, 1.0 / SR)
    values = []
    for k in range(1, kmax + 1):
        f = k * f0
        if f > 0.45 * SR:
            break
        m = (fr >= f * 0.975) & (fr <= f * 1.025)
        if not m.any():
            continue
        values.append((k, 20 * np.log10(S[m].max() / S.max() + 1e-20)))
    return values


def target(tag, f0, dynamic):
    """The three takes of one force level, averaged into one target."""
    spectra = []
    for k in range(1, 4):
        x = load24(f'{REC}/zoom0017/split/pipa01_{tag}_open_tan_{dynamic}_{k:02d}.wav')
        measured = find_f0(x, f0 * 0.90, f0 * 2.0)
        spectra.append(steady_spectrum(x, measured))
    ks = [k for k, _ in spectra[0]]
    rel = np.mean([[v for _, v in s] for s in spectra], axis=0)
    return ks, rel


def make_loss(f0, body, ks, rel):
    peaks, shelf = body

    def f(p):
        brightness, decay, position, comb = p
        y = np.asarray(render_at(f0, brightness, decay, position, peaks=peaks,
                                 n=int((STEADY[1] + 0.2) * SR), sr=SR, shelf=shelf,
                                 velocity=0.9, comb_depth=comb), dtype=np.float64)
        y = y / max(np.max(np.abs(y)), 1e-12)
        got = steady_spectrum(y.reshape(-1, 1), f0)
        if len(got) != len(rel):
            return 1e6
        srel = np.array([v for _, v in got])
        w = np.where(np.array(ks) <= 2, 0.2, 1.0) * np.where(np.array(ks) <= 8, 1.0, 0.5)
        return float(np.sum(w * np.minimum((srel - rel) ** 2, 3600.0)) / np.sum(w))

    return f


def fit_level(tag, f0, dynamic, body, seed):
    peaks, shelf = body
    ks, rel = target(tag, f0, dynamic)
    loss = make_loss(f0, body, ks, rel)
    x0 = [seed['brightness'], seed['decay'], seed['position'], seed['combDepth']]
    bounds = [(0.05, 1.0), (0.5, 40.0), (0.06, 0.50), (0.30, 0.999)]
    res = differential_evolution(loss, bounds, seed=31, maxiter=160, popsize=18,
                                 tol=1e-8, mutation=(0.5, 1.2), recombination=0.75,
                                 polish=False, workers=1, init='sobol', x0=x0)
    r2 = minimize(loss, res.x, method='L-BFGS-B', bounds=bounds,
                  options={'maxiter': 6000, 'ftol': 1e-13})
    best = r2.x if r2.fun < res.fun else res.x
    p = best if loss(best) <= loss(x0) else np.array(x0)
    return {'brightness': float(p[0]), 'decay': float(p[1]), 'position': float(p[2]),
            'combDepth': float(p[3]), 'loss': float(loss(p))}


def main():
    base = json.load(open(f'{OUT_DIR}/fit_s1_v2.json'))
    peaks = [tuple(p) for p in base['params']['peaks']]
    shelf = tuple(base['params']['shelf'])
    body = (peaks, shelf)
    prev = json.load(open(f'{OUT_DIR}/fit_strings_rebalanced.json'))
    print('shared body:', [f'{p[0]:.0f}Hz/{p[2]:+.1f}dB' for p in peaks], 'shelf', shelf)

    out = {'body': {'peaks': [list(p) for p in peaks], 'shelf': list(shelf)}, 'strings': {}}
    for index, tag, f0 in STRINGS:
        seed = prev['strings'][tag]
        out['strings'][tag] = {'index': index, 'f0': f0, 'dynamics': {}}
        print(f'\n{tag} (string {index}, {f0:.2f} Hz)')
        for dynamic in DYNAMICS:
            r = fit_level(tag, f0, dynamic, body, seed)
            out['strings'][tag]['dynamics'][dynamic] = r
            print(f'  {dynamic:7s} brightness {r["brightness"]:.4f}  decay {r["decay"]:6.2f}s'
                  f'  position {r["position"]:.3f}  combDepth {r["combDepth"]:.4f}'
                  f'  loss {r["loss"]:7.2f}')
        with open(f'{OUT_DIR}/fit_steady.json', 'w') as fh:
            json.dump(out, fh, indent=2)
    print('\nwrote', f'{OUT_DIR}/fit_steady.json')


if __name__ == '__main__':
    main()
