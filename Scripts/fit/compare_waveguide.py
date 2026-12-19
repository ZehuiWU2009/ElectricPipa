# Created by Zehui Wu (吴泽荟) on 2026/12/8.

"""Put the two waveguide fits and the recording itself side by side.

Three things are compared, on the same measure, so that the numbers mean the
same thing everywhere:

    the recording, which is the instrument
    the waveguide as it was fitted in November, on the November takes
    the waveguide as it was fitted in December, on the December takes

The two fits cannot both be judged against one recording, because the two
sessions used different pluck points and the comb notch that the pluck point
carves is deep enough that the parameters do not fit each other. So each fit
is judged against the session it came from, and the two recordings are also
compared with each other, which shows how much the playing moved between the
sessions.

What is measured:

    the harmonic series of the settled part of the note, in dB below the
    strongest partial, in narrow windows around k*f0
    the decay rate of three harmonic groups
    the overall envelope slope

The window for the harmonics is 0.15 to 0.50 s after the attack, which is
where the note has settled and where the force of the strike shows up. The
envelope and the group decays are measured over a longer stretch because
they need the tail.
"""
import json
import os
import sys

import numpy as np
from scipy.signal import butter, sosfiltfilt, hilbert

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from fast_kernel import render_at
from pitch_measure import find_f0, load24

SR = 48000
REC = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), 'Recordings')
FIT = f'{REC}/pilot/fit_test'

#: The window the harmonic series is measured in, in seconds.
HARMONIC_WINDOW = (0.15, 0.50)

#: The window the decay rates are measured in, in seconds.
DECAY_WINDOW = (0.35, 2.50)

#: String index in the engine, recording tag, open-string frequency.
STRINGS = [
    (0, 's4', 110.00),
    (1, 's3', 146.83),
    (2, 's2', 164.81),
    (3, 's1', 220.00),
]


def pluck_segment(y, threshold_db=-45.0, gap_frames=75):
    """The first plucked note in a file, and where it starts.

    The November takes hold three notes in one file with the announcements
    in front of them, so the note is found by looking for a stretch of sound
    rather than for the loudest moment in the file: the speech at the start
    is louder than the pluck.
    """
    hop = 480
    count = len(y) // hop
    env = np.array([np.sqrt(np.mean(y[i * hop:(i + 1) * hop] ** 2))
                    for i in range(count)])
    db = 20 * np.log10(env + 1e-12)
    loud = np.where(db > threshold_db)[0]
    if len(loud) == 0:
        return y, 0.0
    groups = np.split(loud, np.where(np.diff(loud) > gap_frames)[0] + 1)
    groups = [g for g in groups if len(g) >= 3]
    if not groups:
        return y, 0.0
    # The first group that is a note rather than speech: a note starts fast
    # and is over within a couple of seconds, speech is longer.
    for g in groups:
        span = (g[-1] - g[0]) * hop / SR
        if span < 4.0:
            start = int(g[0] * hop)
            return y[start:], start / SR
    g = groups[0]
    start = int(g[0] * hop)
    return y[start:], start / SR


def harmonics(y, f0, kmax=12):
    """Harmonic series in dB below the strongest partial, in the window."""
    a = int(HARMONIC_WINDOW[0] * SR)
    b = int(HARMONIC_WINDOW[1] * SR)
    seg = y[a:b]
    if len(seg) < 1024:
        return [], []
    seg = seg - seg.mean()
    n = 1 << 17
    S = np.abs(np.fft.rfft(seg * np.hanning(len(seg)), n))
    fr = np.fft.rfftfreq(n, 1.0 / SR)
    out = []
    for k in range(1, kmax + 1):
        f = k * f0
        if f > 0.45 * SR:
            break
        m = (fr >= f * 0.975) & (fr <= f * 1.025)
        if not m.any():
            continue
        out.append((k, 20 * np.log10(S[m].max() / S.max() + 1e-20)))
    return [k for k, _ in out], [v for _, v in out]


def group_decays(y, f0):
    """The decay rate of three harmonic groups, in dB per second.

    The groups are the low ones, the middle ones and the high ones. Each is
    taken out with a narrow band and its envelope is read from the analytic
    signal, both in the time domain.
    """
    groups = {'low': [1, 2], 'mid': [3, 4, 5], 'high': [6, 7, 8, 9]}
    out = {}
    for name, ks in groups.items():
        slopes = []
        for k in ks:
            f = k * f0
            if f > 0.45 * SR:
                continue
            width = max(f * 0.03, 6.0)
            low = max(f - width, 20.0)
            high = min(f + width, SR * 0.45)
            if high - low < 4.0:
                continue
            sos = butter(4, [low / (SR / 2), high / (SR / 2)],
                         btype='band', output='sos')
            filtered = sosfiltfilt(sos, y)
            env = np.abs(hilbert(filtered))
            hop = int(0.01 * SR)
            count = len(env) // hop
            e = env[:count * hop].reshape(count, hop).max(axis=1)
            t = np.arange(count) * 0.01
            db = 20 * np.log10(e + 1e-20)
            m = (t >= DECAY_WINDOW[0]) & (t <= DECAY_WINDOW[1]) & (db > db.max() - 40)
            if m.sum() < 10:
                continue
            slope = float(np.polyfit(t[m], db[m], 1)[0])
            if slope < 0:
                slopes.append(slope)
        out[name] = float(np.mean(slopes)) if slopes else float('nan')
    return out


def envelope_slope(y):
    """The overall slope of the envelope, in dB per second."""
    hop = int(0.02 * SR)
    count = len(y) // hop
    e = y[:count * hop].reshape(count, hop)
    e = np.sqrt(np.mean(e ** 2, axis=1))
    t = np.arange(count) * 0.02
    db = 20 * np.log10(e + 1e-20)
    m = (t >= 0.35) & (t <= 3.0)
    if m.sum() < 10:
        return float('nan')
    return float(np.polyfit(t[m], db[m], 1)[0])


def load_recording(path, f0_hint):
    """A recording, lined up so that its pluck starts at zero."""
    x = load24(path)
    y = x.mean(axis=1)
    shifted, offset = pluck_segment(y)
    # The fundamental is found on the note itself, not on the whole file.
    f0 = find_f0(shifted.reshape(-1, 1), f0_hint * 0.90, f0_hint * 2.0)
    return shifted, f0


def render(params, f0, body, seconds=3.0, velocity=0.9):
    """The waveguide, rendered with the given parameters."""
    peaks, shelf = body
    y = render_at(f0, params['brightness'], params['decay'], params['position'],
                  peaks=peaks, n=int(seconds * SR), sr=SR, shelf=shelf,
                  velocity=velocity, comb_depth=params['combDepth'])
    y = np.asarray(y, dtype=np.float64)
    peak = np.max(np.abs(y))
    return y / peak if peak > 0 else y


def harmonic_error(real_ks, real_rel, syn_ks, syn_rel):
    """The weighted harmonic error, in dB squared."""
    if not real_ks or not syn_ks:
        return float('nan')
    if len(real_ks) != len(syn_ks):
        syn_rel = np.interp(real_ks, syn_ks, syn_rel)
    ks = np.array(real_ks)
    w = np.where(ks <= 2, 0.2, 1.0) * np.where(ks <= 8, 1.0, 0.5)
    d = np.array(syn_rel) - np.array(real_rel)
    return float(np.sum(w * np.minimum(d ** 2, 3600.0)) / np.sum(w))


def main():
    old = json.load(open(f'{FIT}/fit_strings_v2.json'))
    new = json.load(open(f'{FIT}/fit_strings_rebalanced.json'))
    steady = json.load(open(f'{FIT}/fit_steady.json'))
    body = ([tuple(p) for p in new['body']['peaks']], tuple(new['body']['shelf']))

    print('两批录音的对照，以及两套波导参数各自的表现')
    print('=' * 78)
    print('谐波序列取音头后 0.15–0.50 秒的稳定段，dB，相对最强分音。')
    print('误差是加权谐波误差，越小越好。')
    print()

    rows = []
    for index, tag, f0 in STRINGS:
        # The November recording, and the December one.
        nov_path = f'{REC}/pilot/raw/take1/pipa01_{tag}_open_tan_medium.wav'
        nov_y, nov_f0 = load_recording(nov_path, f0)

        dec_path = f'{REC}/zoom0017/split/pipa01_{tag}_open_tan_medium_01.wav'
        dec_y, dec_f0 = load_recording(dec_path, f0)

        old_p = old['strings'][tag]
        new_p = new['strings'][tag]
        med = steady['strings'][tag]['dynamics']['medium']
        new_params = {'brightness': med['brightness'], 'decay': new_p['decay'],
                      'position': med['position'], 'combDepth': med['combDepth']}

        nov_syn = render(old_p, nov_f0, body)
        dec_syn = render(new_params, dec_f0, body)

        nk, nr = harmonics(nov_y, nov_f0)
        dk, dr = harmonics(dec_y, dec_f0)
        nsk, nsr = harmonics(nov_syn, nov_f0)
        dsk, dsr = harmonics(dec_syn, dec_f0)

        e_old = harmonic_error(nk, nr, nsk, nsr)
        e_new = harmonic_error(dk, dr, dsk, dsr)
        e_cross = harmonic_error(dk, dr, nsk, nsr)
        e_cross2 = harmonic_error(nk, nr, dsk, dsr)

        rows.append({
            'tag': tag,
            'nov': (nk, nr, nov_f0, nov_y),
            'dec': (dk, dr, dec_f0, dec_y),
            'nov_syn': (nsk, nsr),
            'dec_syn': (dsk, dsr),
            'e_old': e_old, 'e_new': e_new,
            'e_cross': e_cross, 'e_cross2': e_cross2,
            'decay_nov': group_decays(nov_y, nov_f0),
            'decay_dec': group_decays(dec_y, dec_f0),
            'decay_old': group_decays(nov_syn, nov_f0),
            'decay_new': group_decays(dec_syn, dec_f0),
            'slope_nov': envelope_slope(nov_y),
            'slope_dec': envelope_slope(dec_y),
            'slope_old': envelope_slope(nov_syn),
            'slope_new': envelope_slope(dec_syn),
        })

        print(f'--- {tag} (开弦 {f0:.2f} Hz) ---')
        print(f'  11月录音 f0={nov_f0:.2f}   ' + ' '.join(f'k{k}={v:+.0f}' for k, v in list(zip(nk, nr))[:8]))
        print(f'  11月波导       ' + ' '.join(f'k{k}={v:+.0f}' for k, v in list(zip(nsk, nsr))[:8]))
        print(f'  12月录音 f0={dec_f0:.2f}   ' + ' '.join(f'k{k}={v:+.0f}' for k, v in list(zip(dk, dr))[:8]))
        print(f'  12月波导       ' + ' '.join(f'k{k}={v:+.0f}' for k, v in list(zip(dsk, dsr))[:8]))
        print(f'  误差：旧波导对11月录音 {e_old:6.2f}   新波导对12月录音 {e_new:6.2f}'
              f'   旧波导对12月录音 {e_cross:6.2f}')
        print(f'  衰减 dB/s  录音 11月 低 {rows[-1]["decay_nov"]["low"]:6.1f} 中 {rows[-1]["decay_nov"]["mid"]:6.1f} 高 {rows[-1]["decay_nov"]["high"]:6.1f}')
        print(f'             12月   低 {rows[-1]["decay_dec"]["low"]:6.1f} 中 {rows[-1]["decay_dec"]["mid"]:6.1f} 高 {rows[-1]["decay_dec"]["high"]:6.1f}')
        print(f'  包络斜率 11月 录音 {rows[-1]["slope_nov"]:6.1f} 波导 {rows[-1]["slope_old"]:6.1f}'
              f'   12月 录音 {rows[-1]["slope_dec"]:6.1f} 波导 {rows[-1]["slope_new"]:6.1f}')
        print()

    print('=' * 78)
    print('汇总（加权谐波误差）')
    print(f"{'弦':4s} {'旧波导对11月录音':>16s} {'新波导对12月录音':>16s} "
          f"{'旧波导对12月录音':>16s} {'新波导对11月录音':>16s}")
    for r in rows:
        e_new_on_nov = harmonic_error(r['nov'][0], r['nov'][1], *r['dec_syn'])
        print(f"{r['tag']:4s} {r['e_old']:16.2f} {r['e_new']:16.2f} "
              f"{r['e_cross']:16.2f} {e_new_on_nov:16.2f}")
    print(f"{'平均':4s} {np.mean([r['e_old'] for r in rows]):16.2f} "
          f"{np.mean([r['e_new'] for r in rows]):16.2f} "
          f"{np.mean([r['e_cross'] for r in rows]):16.2f} "
          f"{np.mean([harmonic_error(r['nov'][0], r['nov'][1], *r['dec_syn']) for r in rows]):16.2f}")

    print()
    print('两批录音之间的差（同一根弦，两个月录的）')
    for r in rows:
        print(f"{r['tag']:4s} " + ' '.join(
            f'k{k}={v:+.0f}' for k, v in
            list(zip(r['dec'][0], np.array(r['dec'][1]) - np.array(r['nov'][1])))[:8]))

    with open(f'{FIT}/compare_waveguide.json', 'w') as fh:
        json.dump([{k: (v if not isinstance(v, (list, dict)) else v)
                    for k, v in r.items()} for r in rows], fh, indent=2, default=str)
    print(f"\n写出 {FIT}/compare_waveguide.json")


if __name__ == '__main__':
    main()
