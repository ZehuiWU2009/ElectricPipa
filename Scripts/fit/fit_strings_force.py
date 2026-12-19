# Created by Zehui Wu (吴泽荟) on 2026/12/8.

"""Fit the per-string parameters against the force-level recordings.

The open-string fit that is currently in the engine was measured against the
pilot takes, recorded on 2026-11-15. The force-level batch was recorded on
2026-12-05, and the two do not agree: the pluck point that best explains the
pilot takes is around 0.145 of the speaking length, while the force-level
batch sits at 0.180. The hand moved between the two sessions, and the
comb notch that the pluck point carves into the spectrum is large enough that
the difference shows up in every harmonic.

So the parameters have to be refitted against whichever batch the engine
should follow, and the two fits compared before anything is published. The
body stays shared and frozen: it is a property of the box, not of a string,
and fitting four bodies would give four different instruments.

The measure is the harmonic series in narrow windows around k*f0, relative to
the strongest partial. Nothing else is compared. A band average is dominated
by whatever else lives in the band, including the sympathetic ring of the
three strings that were not played, and the optimiser answers that by
inventing resonances the instrument does not have.
"""
import json
import os
import sys

import numpy as np
from scipy.optimize import differential_evolution, minimize

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from fitlib import harmonic_table, harmonic_decay, envelope_db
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

DURATION = 3.0


def measure(y, f0, kmax=14):
    """Harmonic series in dB below the strongest partial, plus the decay groups."""
    rel, _, ks = harmonic_table(y, SR, f0, kmax=kmax)
    dec = harmonic_decay(y, SR, f0)
    e = envelope_db(y, SR, 0.02)
    t = np.arange(len(e)) * 0.02
    m = (t > 0.35) & (t < 3.0)
    slope = float(np.polyfit(t[m], e[m], 1)[0])
    return rel, ks, dec, slope


def target(tag, f0):
    """The medium-force notes of one string, all three takes.

    All three are kept and averaged into one target. One note is not enough
    to pin a timbre down, and the takes disagree by a few dB in the upper
    partials.
    """
    rels, decs, slopes = [], [], []
    for k in range(1, 4):
        path = f'{REC}/zoom0017/split/pipa01_{tag}_open_tan_medium_{k:02d}.wav'
        x = load24(path)
        measured = find_f0(x, f0 * 0.90, f0 * 2.0)
        y = x.mean(axis=1)
        rel, ks, dec, slope = measure(y, measured)
        rels.append(rel)
        decs.append(dec)
        slopes.append(slope)
    rel = np.mean(rels, axis=0)
    dec = {}
    for g in ('low', 'mid', 'high'):
        vals = [d[g] for d in decs if g in d and not np.isnan(d[g])]
        dec[g] = float(np.mean(vals)) if vals else float('nan')
    return rel, ks, dec, float(np.mean(slopes))


def make_loss(f0, n, sr, body, real_rel, real_ks, real_dec, real_slope):
    peaks, shelf = body

    def f(p):
        y = np.asarray(render_at(f0, p[0], p[1], p[2], peaks=peaks, n=n, sr=sr,
                                 shelf=shelf, velocity=0.9, comb_depth=p[3]),
                       dtype=np.float64)
        y = y / max(np.max(np.abs(y)), 1e-12)
        rel, ks, dec, slope = measure(y, f0)
        if len(ks) != len(real_ks):
            rel = np.interp(real_ks, ks, rel)
        w = np.where(real_ks <= 2, 0.2, 1.0) * np.where(real_ks <= 8, 1.0, 0.5)
        harm = float(np.sum(w * np.minimum((rel - real_rel) ** 2, 3600.0)) / np.sum(w))
        dt = [((dec[g] - real_dec[g]) / 10.0) ** 2 for g in ('mid', 'high')
              if not (np.isnan(dec.get(g, np.nan)) or np.isnan(real_dec.get(g, np.nan)))]
        return harm + 1.2 * (float(np.mean(dt)) if dt else 100.0) \
            + 2.0 * ((slope - real_slope) / 3.0) ** 2

    return f


def main():
    z = json.load(open(f'{OUT_DIR}/fit_s1_v2.json'))
    peaks = [tuple(p) for p in z['params']['peaks']]
    shelf = tuple(z['params']['shelf'])
    body = (peaks, shelf)
    print('shared body:', [f'{p[0]:.0f}Hz/{p[2]:+.1f}dB' for p in peaks], 'shelf', shelf)

    old = json.load(open(f'{OUT_DIR}/fit_strings_v2.json'))
    out = {'body': {'peaks': [list(p) for p in peaks], 'shelf': list(shelf)}, 'strings': {}}
    for index, tag, f0 in STRINGS:
        real_rel, real_ks, real_dec, real_slope = target(tag, f0)
        loss = make_loss(f0, int(DURATION * SR), SR, body,
                         real_rel, real_ks, real_dec, real_slope)
        prev = old['strings'][tag]
        x0 = [prev['brightness'], prev['decay'], prev['position'], prev['combDepth']]
        bounds = [(0.05, 1.0), (0.5, 40.0), (0.06, 0.50), (0.30, 0.985)]
        res = differential_evolution(loss, bounds, seed=11, maxiter=120, popsize=14,
                                     tol=1e-6, mutation=(0.5, 1.2), recombination=0.75,
                                     polish=False, workers=1, init='sobol', x0=x0)
        r2 = minimize(loss, res.x, method='L-BFGS-B', bounds=bounds,
                      options={'maxiter': 4000, 'ftol': 1e-11})
        best = r2.x if r2.fun < res.fun else res.x
        p = best if loss(best) <= loss(x0) else np.array(x0)

        y = np.asarray(render_at(f0, p[0], p[1], p[2], peaks=peaks, n=int(DURATION * SR),
                                 sr=SR, shelf=shelf, velocity=0.9, comb_depth=p[3]),
                       dtype=np.float64)
        y = y / max(np.max(np.abs(y)), 1e-12)
        srel, _, sdec, sslope = measure(y, f0)
        res_rel = srel - real_rel
        print(f'\n{tag} (string {index}, {f0:.2f} Hz)  loss {loss(p):.2f}'
              f'   pilot 批次 loss {prev["loss"]:.2f}')
        print(f'  brightness {p[0]:.4f}  decay {p[1]:.2f}s  position {p[2]:.3f}'
              f'  combDepth {p[3]:.4f}')
        print(f'  pilot 值:  brightness {prev["brightness"]:.4f}  decay {prev["decay"]:.2f}s'
              f'  position {prev["position"]:.3f}  combDepth {prev["combDepth"]:.4f}')
        print(f'  slope real {real_slope:.1f}  fitted {sslope:.1f} dB/s')
        print('  resid ' + ' '.join(f'k{int(k)}={v:+.0f}' for k, v in zip(real_ks, res_rel)))
        out['strings'][tag] = {
            'index': index, 'f0': f0,
            'brightness': float(p[0]), 'decay': float(p[1]), 'position': float(p[2]),
            'combDepth': float(p[3]),
            'loss': float(loss(p)), 'pilot_loss': prev['loss'],
            'slope_real': real_slope, 'slope_fitted': sslope,
            'decay_real': real_dec, 'decay_fitted': sdec,
            'harm_residual': [float(v) for v in res_rel],
        }
        with open(f'{OUT_DIR}/fit_strings_force_batch.json', 'w') as fh:
            json.dump(out, fh, indent=2)
    print('\nwrote', f'{OUT_DIR}/fit_strings_force_batch.json')


if __name__ == '__main__':
    main()
