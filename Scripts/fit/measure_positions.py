# Created by Zehui Wu (吴泽荟) on 2026/12/8.

"""Measure the stopped-string recordings: pitch, harmonic series, decay.

The force-level batch covers the four open strings, but it says nothing about
what happens further up the neck. The position batch does: four strings, three
positions, three takes each.

What came out of it is a clean ladder. Every string sits at the same three
places:

    low    +5 semitones   xiang wu
    mid   +12 semitones   xiang liu, pin liu
    high  +24 semitones   xiang liu, pin shi ba

All four strings agree and the three takes of each group agree to within a
tenth of a semitone, so the position names in the file names can be trusted.

What the positions do to the tone is the interesting part, and it is what this
script measures: the harmonic series of every note, the decay of three
harmonic groups, and the overall envelope slope.
"""
import json
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from fitlib import harmonic_table, harmonic_decay, envelope_db
from pitch_measure import find_f0, load24

SR = 48000
REC = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), 'Recordings')
OUT = f'{REC}/pilot/fit_test'

OPEN_F = {'s1': 220.00, 's2': 164.81, 's3': 146.83, 's4': 110.00}

#: Where the three positions sit above the open string.
POSITION_SEMITONES = {'low': 5, 'mid': 12, 'high': 24}

BATCHES = {
    's1': f'{REC}/zoom0020/split',
    's2': f'{REC}/zoom0020/split',
    's3': f'{REC}/zoom0025/split',
    's4': f'{REC}/zoom0025/split',
}


def measure_note(path, tag, f0=None):
    """Pitch, harmonic series and decay of one stopped note.

    The fundamental can be passed in when it has already been measured. Finding
    it means sweeping a few thousand candidates over the spectrum, which is
    slow enough that doing it twice for the same file is worth avoiding.
    """
    x = load24(path)
    if f0 is None:
        f0 = find_f0(x, OPEN_F[tag] * 0.90, min(OPEN_F[tag] * 2 ** (31 / 12), 1500))
    if f0 is None:
        return None
    y = x.mean(axis=1)
    rel, _, ks = harmonic_table(y, SR, f0, kmax=14)
    dec = harmonic_decay(y, SR, f0)
    e = envelope_db(y, SR, 0.02)
    t = np.arange(len(e)) * 0.02
    m = (t > 0.35) & (t < 3.0)
    slope = float(np.polyfit(t[m], e[m], 1)[0])
    semitones = 12 * np.log2(f0 / OPEN_F[tag])
    return {
        'f0': float(f0),
        'semitones': float(semitones),
        'harmonics': {int(k): float(v) for k, v in zip(ks, rel)},
        'decay': {g: (float(v) if not np.isnan(v) else None) for g, v in dec.items()},
        'envelope_slope': slope,
        'peak': float(np.max(np.abs(x))),
    }


def main():
    # The fundamentals were measured once and are reused here; re-deriving
    # them costs a few thousand spectral evaluations per file.
    cache = {}
    cache_path = '/tmp/position_f0_cache.json'
    if os.path.exists(cache_path):
        cache = json.load(open(cache_path))

    out = {}
    for tag in ('s4', 's3', 's2', 's1'):
        out[tag] = {}
        for position in ('low', 'mid', 'high'):
            takes = []
            for k in range(1, 4):
                path = f'{BATCHES[tag]}/pipa01_{tag}_{position}_tan_medium_{k:02d}.wav'
                if not os.path.exists(path):
                    continue
                m = measure_note(path, tag, cache.get(os.path.basename(path)))
                if m is None:
                    continue
                m['file'] = os.path.basename(path)
                takes.append(m)
            if not takes:
                continue
            semis = [t['semitones'] for t in takes]
            harm = {}
            for t in takes:
                for k, v in t['harmonics'].items():
                    harm.setdefault(k, []).append(v)
            harm = {k: float(np.mean(v)) for k, v in harm.items()}
            dec = {}
            for t in takes:
                for g, v in t['decay'].items():
                    if v is not None:
                        dec.setdefault(g, []).append(v)
            dec = {g: float(np.mean(v)) for g, v in dec.items()}
            out[tag][position] = {
                'expected_semitones': POSITION_SEMITONES[position],
                'measured_semitones': [round(s, 3) for s in semis],
                'semitones_median': round(float(np.median(semis)), 3),
                'f0': [round(t['f0'], 2) for t in takes],
                'harmonics': harm,
                'decay': dec,
                'envelope_slope': [round(t['envelope_slope'], 2) for t in takes],
                'peak': [round(t['peak'], 4) for t in takes],
                'files': [t['file'] for t in takes],
            }
            print(f'{tag} {position:5s}  +{np.median(semis):5.2f} semitones'
                  f'   slope {np.mean([t["envelope_slope"] for t in takes]):6.1f} dB/s'
                  f'   decay mid {dec.get("mid", float("nan")):6.1f}'
                  f'   high {dec.get("high", float("nan")):6.1f}')
    with open(f'{OUT}/position_targets.json', 'w') as fh:
        json.dump(out, fh, indent=2)
    print('\nwrote', f'{OUT}/position_targets.json')


if __name__ == '__main__':
    main()
