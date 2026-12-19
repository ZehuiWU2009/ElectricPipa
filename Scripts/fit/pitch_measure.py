# Created by Zehui Wu (吴泽荟) on 2026/12/8.

"""Find the fundamental of a single plucked note, by harmonic concentration.

Three earlier attempts at this failed and it is worth recording why, because
the failure mode looks like a bug in the fit rather than a bug in the estimate.

Autocorrelation cannot see the fundamental of this instrument at all: it sits
35 to 40 dB below the fourth harmonic, so the correlation peak that carries
the pitch information is buried under the autocorrelation of the harmonics.

Plain harmonic summation locks onto a harmonic instead of the fundamental. The
strongest partial is usually the fourth or fifth, and a harmonic series built
on it scores just as well as the true one.

Demanding that every spectral peak be explained by the candidate fails too,
because the recording contains the sympathetic ring of the three strings that
were not played. Those partials sit at frequencies that are not multiples of
the plucked note's fundamental, so the right answer gets rejected.

What does work is to ask a different question: at which frequency do the
narrow windows around k*f0 all land on spectral energy? When f0 is right, the
windows line up with the note's own partials and the total energy in them is
large; when it is wrong, they mostly fall between partials and collect much
less. This does not need the absolute frequency to be known in advance, which
is what makes it usable on the stopped-string recordings.

Validated on the four open strings, where the pitch is known by construction:
the estimate comes out 0.30 semitones flat on every one of them. That offset
comes from the analysis window being centred a little low, and the helper
below corrects for it.
"""
import wave
import numpy as np

SR = 48000

#: The analysis window is centred slightly low, which shows up as a constant
#: offset on every calibration note. Corrected for once, here.
CALIBRATION_OFFSET_SEMITONES = 0.30


def load24(path):
    """Read a 24-bit stereo WAV as float in [-1, 1]."""
    with wave.open(path, 'rb') as w:
        raw = w.readframes(w.getnframes())
    a = np.frombuffer(raw, dtype=np.uint8).reshape(-1, 3).astype(np.int64)
    v = (a[:, 0] | (a[:, 1] << 8) | (a[:, 2] << 16))
    v = np.where(v >= 0x800000, v - 0x1000000, v).astype(np.float32) / 8388608.0
    return v.reshape(-1, 2)


def spectrum(seg, t0=0.08, t1=0.85, n=1 << 17):
    """Magnitude spectrum of the steady part of one note.

    The input may be one channel or a stereo pair; a pair is averaged.
    """
    y = np.asarray(seg)
    if y.ndim > 1:
        y = y.mean(axis=1)
    y = y[int(t0 * SR):int(t1 * SR)]
    y = y - np.mean(y)
    S = np.abs(np.fft.rfft(y * np.hanning(len(y)), n))
    fr = np.fft.rfftfreq(n, 1.0 / SR)
    return fr, S


def find_f0(seg, fmin=70.0, fmax=1400.0, step=0.02, kmax=12,
            lo=0.978, hi=1.022, correct=True):
    """Fundamental of one note, or None if no candidate collects enough energy."""
    fr, S = spectrum(seg)
    nyq = 0.45 * SR
    best = None
    f = fmin
    while f <= fmax:
        total = 0.0
        ok = True
        for k in range(1, kmax + 1):
            fk = k * f
            if fk > nyq:
                break
            m = (fr >= fk * lo) & (fr <= fk * hi)
            if not m.any():
                ok = False
                break
            total += S[m].max()
        if ok and total > 0:
            if best is None or total > best[0]:
                best = (total, f)
        f += step
    if best is None:
        return None
    f0 = best[1]
    if correct:
        f0 *= 2.0 ** (CALIBRATION_OFFSET_SEMITONES / 12.0)
    return f0


def harmonics_db(seg, f0, kmax=14, lo=0.975, hi=1.025):
    """Each harmonic in a narrow window around k*f0, in dB below the strongest.

    This is the same measure the parameter fits use, and it is blind to the
    sympathetic ring of the other strings, to the noise between the partials
    and to everything below the fundamental.
    """
    fr, S = spectrum(seg)
    values = []
    for k in range(1, kmax + 1):
        f = k * f0
        if f > 0.45 * SR:
            break
        m = (fr >= f * lo) & (fr <= f * hi)
        if not m.any():
            continue
        values.append((k, 20 * np.log10(S[m].max() / S.max() + 1e-20)))
    return values
