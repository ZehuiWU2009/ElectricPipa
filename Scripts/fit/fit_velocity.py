# Created by Zehui Wu (吴泽荟) on 2026/12/8.

"""Fit how brightness depends on how hard the string is plucked.

Until now the engine treated velocity as loudness only: `pluck(amplitude:)`
scaled the excitation and left the timbre alone. The force-level recordings
show that this is wrong. On the Zi string the soft and medium plucks both put
their strongest partial at the fourth harmonic, but a hard pluck moves it to
the third and lifts the fifth and sixth by several dB. The spectrum changes
shape, it is not merely scaled.

Brightness in this engine is the energy the string keeps per round trip at the
fundamental, so raising it is what makes a note brighter. That gives the fit
one physical knob per string and per force level: find the brightness that
reproduces the measured harmonic series, and let the app interpolate between
the levels.

The pluck point has to be fitted at the same time. It turned out to matter
more than the brightness: on these recordings the point that best explains
the spectrum is around 0.18 of the speaking length, and fixing it at the
value from the earlier batch left a systematic error of 8 to 12 dB in the
third harmonic that no amount of brightness could remove.

Each force level is fitted on all three takes of that level at once, so a
single outlier cannot pull the answer.
"""
import json
import os
import sys

import numpy as np
from scipy.optimize import differential_evolution, minimize

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from fitlib import harmonic_table
from fast_kernel import render_at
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

#: Force levels in the recordings, from softest to hardest.
DYNAMICS = ['soft', 'medium', 'loud']

DURATION = 3.0


def target(path, f0):
    """Harmonic series of one recording, in dB below its strongest partial."""
    x = load24(path)
    measured = find_f0(x, f0 * 0.90, f0 * 2.0)
    rel, _, ks = harmonic_table(x.mean(axis=1), SR, measured, kmax=14)
    return rel, ks, measured


def fit_level(tag, f0, dynamic, body, seed):
    """Brightness and pluck point for one string at one force level."""
    peaks, shelf = body
    paths = [f'{REC}/zoom0017/split/pipa01_{tag}_open_tan_{dynamic}_{k:02d}.wav'
             for k in range(1, 4)]
    targets = [target(p, f0) for p in paths]

    decay = seed['decay']
    comb = seed['combDepth']

    def loss(p):
        brightness, position = p[0], p[1]
        total = 0.0
        for rel, ks, measured in targets:
            y = np.asarray(render_at(measured, brightness, decay, position, peaks=peaks,
                                     n=int(DURATION * SR), sr=SR, shelf=shelf,
                                     velocity=0.9, comb_depth=comb), dtype=np.float64)
            y = y / max(np.max(np.abs(y)), 1e-12)
            srel, _, _ = harmonic_table(y, SR, measured, kmax=14)
            if len(srel) != len(rel):
                srel = np.interp(ks, np.arange(1, len(srel) + 1), srel)
            w = np.where(ks <= 2, 0.2, 1.0) * np.where(ks <= 8, 1.0, 0.5)
            total += float(np.sum(w * np.minimum((srel - rel) ** 2, 3600.0)) / np.sum(w))
        return total / len(targets)

    bounds = [(0.05, 1.0), (0.06, 0.50)]
    x0 = [seed['brightness'], seed['position']]
    res = differential_evolution(loss, bounds, seed=23, maxiter=110, popsize=14,
                                 tol=1e-7, mutation=(0.5, 1.2), recombination=0.75,
                                 polish=False, workers=1, init='sobol', x0=x0)
    r2 = minimize(loss, res.x, method='L-BFGS-B', bounds=bounds,
                  options={'maxiter': 4000, 'ftol': 1e-12})
    best = r2.x if r2.fun < res.fun else res.x
    p = best if loss(best) <= loss(x0) else np.array(x0)
    return float(p[0]), float(p[1]), float(loss(p))


def main():
    base = json.load(open(f'{OUT_DIR}/fit_strings_rebalanced.json'))
    peaks = [tuple(p) for p in base['body']['peaks']]
    shelf = tuple(base['body']['shelf'])
    body = (peaks, shelf)
    print('shared body:', [f'{p[0]:.0f}Hz/{p[2]:+.1f}dB' for p in peaks], 'shelf', shelf)

    out = {'body': {'peaks': [list(p) for p in peaks], 'shelf': list(shelf)}, 'strings': {}}
    for index, tag, f0 in STRINGS:
        seed = base['strings'][tag]
        out['strings'][tag] = {'index': index, 'f0': f0, 'dynamics': {}}
        print(f'\n{tag} (string {index}, {f0:.2f} Hz)')
        for dynamic in DYNAMICS:
            brightness, position, value = fit_level(tag, f0, dynamic, body, seed)
            out['strings'][tag]['dynamics'][dynamic] = {
                'brightness': brightness, 'position': position, 'loss': value,
            }
            print(f'  {dynamic:7s} brightness {brightness:.4f}  position {position:.3f}'
                  f'  loss {value:7.2f}')
        with open(f'{OUT_DIR}/fit_velocity.json', 'w') as fh:
            json.dump(out, fh, indent=2)
    print('\nwrote', f'{OUT_DIR}/fit_velocity.json')


if __name__ == '__main__':
    main()
