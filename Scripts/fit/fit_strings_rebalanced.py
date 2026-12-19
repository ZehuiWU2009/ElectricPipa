# Created by Zehui Wu (吴泽荟) on 2026/12/8.

"""Fit the per-string parameters against a batch of recordings.

The open-string fit that is currently in the engine was measured against the
pilot takes, recorded on 2026-11-15. The force-level batch was recorded on
2026-12-05 and the two do not agree: the pluck point that best explains the
pilot takes is around 0.145 of the speaking length, while the force-level
batch sits at 0.180. The hand moved between the two sessions, and the comb
notch that the pluck point carves is deep enough that the difference shows up
in every harmonic. The two batches therefore cannot be mixed, and each has to
be fitted on its own.

Two things had to be fixed in the loss before the fit could be trusted.

The decay parameter was almost unconstrained. Sweeping it on the pilot takes
moves the harmonic error by about 3 dB while the decay rate it produces moves
by 15 dB/s, so the optimiser was free to leave it wherever the bound was. It
had ended up at 40 s, the top of its range, which happens to reproduce the
measured decay rate but only because the range was wide enough to reach it.
The decay error is now measured in the same units as the harmonic error: a
group whose decay rate is off by 3 dB/s costs as much as a harmonic that is
off by 3 dB.

The envelope slope was normalised by 3 dB/s, which made it nearly free as
well, while the slope is the one measure that says how long the note actually
lasts. It now carries the same weight as the harmonic error.

The body stays shared and frozen. It is a property of the box, not of a
string, and fitting four bodies would give four different instruments.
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

#: A harmonic that is off by this many dB costs one unit of loss, and so does
#: a decay group that is off by this many dB/s.
HARMONIC_SCALE_DB = 1.0
DECAY_SCALE_DB_PER_S = 3.0
DECAY_WEIGHT = 1.0
SLOPE_SCALE_DB_PER_S = 3.0
SLOPE_WEIGHT = 1.0


def measure(y, f0, kmax=14):
    """Harmonic series in dB below the strongest partial, plus decay and slope."""
    rel, _, ks = harmonic_table(y, SR, f0, kmax=kmax)
    dec = harmonic_decay(y, SR, f0)
    e = envelope_db(y, SR, 0.02)
    t = np.arange(len(e)) * 0.02
    m = (t > 0.35) & (t < 3.0)
    slope = float(np.polyfit(t[m], e[m], 1)[0])
    return rel, ks, dec, slope


def target_from_paths(paths, f0):
    """Average the three takes of one group into a single target."""
    rels, decs, slopes = [], [], []
    for path in paths:
        x = load24(path)
        measured = find_f0(x, f0 * 0.90, f0 * 2.0)
        rel, ks, dec, slope = measure(x.mean(axis=1), measured)
        rels.append(rel)
        decs.append(dec)
        slopes.append(slope)
    rel = np.mean(rels, axis=0)
    dec = {}
    for g in ('low', 'mid', 'high'):
        vals = [d[g] for d in decs if g in d and not np.isnan(d[g])]
        dec[g] = float(np.mean(vals)) if vals else float('nan')
    return rel, ks, dec, float(np.mean(slopes)), slopes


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
        harm = float(np.sum(w * np.minimum(((rel - real_rel) / HARMONIC_SCALE_DB) ** 2,
                                           3600.0)) / np.sum(w))
        dt = [((dec[g] - real_dec[g]) / DECAY_SCALE_DB_PER_S) ** 2
              for g in ('mid', 'high')
              if not (np.isnan(dec.get(g, np.nan)) or np.isnan(real_dec.get(g, np.nan)))]
        decay_term = DECAY_WEIGHT * (float(np.mean(dt)) if dt else 100.0)
        slope_term = SLOPE_WEIGHT * ((slope - real_slope) / SLOPE_SCALE_DB_PER_S) ** 2
        return harm + decay_term + slope_term

    return f


def fit_string(index, tag, f0, paths, body, seed):
    """Fit brightness, decay, pluck position and comb depth for one string."""
    real_rel, real_ks, real_dec, real_slope, slopes = target_from_paths(paths, f0)
    loss = make_loss(f0, int(DURATION * SR), SR, body,
                     real_rel, real_ks, real_dec, real_slope)
    x0 = [seed['brightness'], seed['decay'], seed['position'], seed['combDepth']]
    bounds = [(0.05, 1.0), (0.5, 40.0), (0.06, 0.50), (0.30, 0.985)]
    res = differential_evolution(loss, bounds, seed=11, maxiter=140, popsize=16,
                                 tol=1e-7, mutation=(0.5, 1.2), recombination=0.75,
                                 polish=False, workers=1, init='sobol', x0=x0)
    r2 = minimize(loss, res.x, method='L-BFGS-B', bounds=bounds,
                  options={'maxiter': 5000, 'ftol': 1e-12})
    best = r2.x if r2.fun < res.fun else res.x
    p = best if loss(best) <= loss(x0) else np.array(x0)

    y = np.asarray(render_at(f0, p[0], p[1], p[2], peaks=peaks_of(body), n=int(DURATION * SR),
                             sr=SR, shelf=body[1], velocity=0.9, comb_depth=p[3]),
                   dtype=np.float64)
    y = y / max(np.max(np.abs(y)), 1e-12)
    srel, _, sdec, sslope = measure(y, f0)
    return {
        'index': index, 'f0': f0,
        'brightness': float(p[0]), 'decay': float(p[1]), 'position': float(p[2]),
        'combDepth': float(p[3]),
        'loss': float(loss(p)), 'seed_loss': float(loss(x0)),
        'slope_real': real_slope, 'slope_fitted': sslope,
        'slope_real_per_take': slopes,
        'decay_real': real_dec, 'decay_fitted': sdec,
        'harm_residual': [float(v) for v in (srel - real_rel)],
    }


def peaks_of(body):
    return body[0]


def main():
    z = json.load(open(f'{OUT_DIR}/fit_s1_v2.json'))
    peaks = [tuple(p) for p in z['params']['peaks']]
    shelf = tuple(z['params']['shelf'])
    body = (peaks, shelf)
    print('shared body:', [f'{p[0]:.0f}Hz/{p[2]:+.1f}dB' for p in peaks], 'shelf', shelf)

    seed = json.load(open(f'{OUT_DIR}/fit_strings_v2.json'))
    out = {'body': {'peaks': [list(p) for p in peaks], 'shelf': list(shelf)}, 'strings': {}}
    for index, tag, f0 in STRINGS:
        paths = [f'{REC}/zoom0017/split/pipa01_{tag}_open_tan_medium_{k:02d}.wav'
                 for k in range(1, 4)]
        r = fit_string(index, tag, f0, paths, body, seed['strings'][tag])
        out['strings'][tag] = r
        print(f'\n{tag} (string {index}, {f0:.2f} Hz)  loss {r["loss"]:.2f}'
              f'   旧值 loss {seed["strings"][tag]["loss"]:.2f}')
        print(f'  brightness {r["brightness"]:.4f}  decay {r["decay"]:.2f}s'
              f'  position {r["position"]:.3f}  combDepth {r["combDepth"]:.4f}')
        print(f'  旧值: brightness {seed["strings"][tag]["brightness"]:.4f}'
              f'  decay {seed["strings"][tag]["decay"]:.2f}s'
              f'  position {seed["strings"][tag]["position"]:.3f}'
              f'  combDepth {seed["strings"][tag]["combDepth"]:.4f}')
        print(f'  slope real {r["slope_real"]:.1f}  fitted {r["slope_fitted"]:.1f} dB/s')
        print(f'  decay real ' + ' '.join(f'{g}={r["decay_real"].get(g, float("nan")):.1f}'
                                         for g in ('mid', 'high')))
        print(f'  decay fit  ' + ' '.join(f'{g}={r["decay_fitted"].get(g, float("nan")):.1f}'
                                         for g in ('mid', 'high')))
        print('  resid ' + ' '.join(f'k{int(k)}={v:+.0f}'
                                    for k, v in enumerate(r['harm_residual'], 1)))
        with open(f'{OUT_DIR}/fit_strings_rebalanced.json', 'w') as fh:
            json.dump(out, fh, indent=2)
    print('\nwrote', f'{OUT_DIR}/fit_strings_rebalanced.json')


if __name__ == '__main__':
    main()
