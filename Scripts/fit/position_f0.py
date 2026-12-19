# Created by Zehui Wu (吴泽荟) on 2026/12/8.

"""Find the true fundamental of each stopped-string recording.

Autocorrelation and plain harmonic summation both lock onto a harmonic instead
of the fundamental here: on this instrument the fundamental sits 35-40 dB below
the fourth harmonic, and the take itself is a single stopped note whose
harmonics run all the way up. So the estimate has to satisfy two conditions at
once:

1. Every strong spectral peak has to land on an integer multiple of it.
2. There has to be actual energy at the candidate itself, however weak.

Condition 1 alone leaves the octave ambiguity open (220 Hz explains peaks at
660, 880, 1100 and 1320 just as well as 1760 Hz does). Condition 2 closes it,
because the real fundamental is audible even when it is far down.
"""
import wave
import numpy as np

SR = 48000


def load24(path):
    """Read a 24-bit stereo WAV as float in [-1, 1]."""
    with wave.open(path, 'rb') as w:
        raw = w.readframes(w.getnframes())
    a = np.frombuffer(raw, dtype=np.uint8).reshape(-1, 3).astype(np.int64)
    v = (a[:, 0] | (a[:, 1] << 8) | (a[:, 2] << 16))
    v = np.where(v >= 0x800000, v - 0x1000000, v).astype(np.float32) / 8388608.0
    return v.reshape(-1, 2)


def spectrum(seg, fmax=2400.0):
    """Magnitude spectrum of the steady part of one note."""
    y = seg.mean(axis=1)[int(0.08 * SR):int(0.85 * SR)]
    y = y - np.mean(y)
    n = 1 << 17
    S = np.abs(np.fft.rfft(y * np.hanning(len(y)), n))
    fr = np.fft.rfftfreq(n, 1.0 / SR)
    return fr, S


def strong_peaks(fr, S, fmax=2400.0, top=12, rel_db=-42.0):
    """Local maxima worth explaining, as (frequency, relative amplitude)."""
    idx = np.where((S[1:-1] > S[:-2]) & (S[1:-1] > S[2:]))[0] + 1
    idx = idx[(fr[idx] > 70) & (fr[idx] < fmax)]
    if len(idx) == 0:
        return []
    top_idx = idx[np.argsort(S[idx])[::-1][:top]]
    mx = S.max()
    out = []
    for k in sorted(top_idx):
        out.append((float(fr[k]), float(S[k] / mx)))
    return out


def energy_at(fr, S, f, tol=0.012):
    """Relative amplitude of the spectrum right around f."""
    m = (fr >= f * (1 - tol)) & (fr <= f * (1 + tol))
    if not m.any():
        return 0.0
    return float(S[m].max() / S.max())


def fundamental(seg, fmin=70.0, fmax=1400.0, step=0.05, peak_tol=0.018):
    """Return (f0, explanation, coverage) for one note.

    explanation is the mean relative error of the peak alignment, coverage the
    summed relative amplitude of the peaks that were explained.
    """
    fr, S = spectrum(seg)
    peaks = strong_peaks(fr, S)
    if not peaks:
        return None, None, None
    # Only the peaks that carry real energy have to be explained.
    peaks = [p for p in peaks if p[1] > 10 ** (-42.0 / 20.0)]
    if not peaks:
        return None, None, None

    best = None
    f = fmin
    while f <= fmax:
        ok = True
        err = 0.0
        wsum = 0.0
        for pf, pa in peaks:
            if pf < f * 0.85:
                # A peak below the candidate cannot be explained by it, but it
                # might be a harmonic of a lower candidate, so it disqualifies
                # this one.
                ok = False
                break
            k = round(pf / f)
            if k < 1:
                ok = False
                break
            d = abs(pf - k * f) / pf
            if d > peak_tol:
                ok = False
                break
            err += pa * d * d
            wsum += pa
        if ok and wsum > 0:
            # The candidate must itself be present in the spectrum, even if far
            # below the strongest harmonic.
            if energy_at(fr, S, f) > 10 ** (-52.0 / 20.0):
                cand = (err / wsum, -wsum, f)
                if best is None or cand < best[0]:
                    best = (cand, f, err / wsum, wsum)
        f += step
    if best is None:
        return None, None, None
    _, f0, err, wsum = best
    return f0, err, wsum
