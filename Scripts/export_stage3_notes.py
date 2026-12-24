# Created by Zehui Wu (吴泽荟) on 2026/12/23.
"""Export the stage-3 per-fret recordings as the app's playback source.

Stage 3 (ZOOM0041-0046, 2026-12-16) holds 44 measured positions (11 frets x
4 strings) with 3 takes each. Every position gets one take, chosen by pitch
accuracy, tail noise and low-frequency rumble. The files are cut to 4.3 s
around the attack, cleaned of mains hum and tail hiss off line, and levelled
to the 2.0.0 model at the same position so the model/recorded seam has no
loudness step. One anchor is substituted from a neighbouring recorded anchor
when all three of its own takes decay into noise too quickly.
"""
import json
import math
import os
import struct
import numpy as np
from scipy.signal import butter, sosfilt, sosfiltfilt


def read_wav24(path):
    """Read a 16/24-bit PCM WAV into float channels, shape (channels, frames)."""
    with open(path, 'rb') as fh:
        data = fh.read()
    fmt, channels, rate, bits, body = 1, 1, SR, 16, None
    off = 12
    while off + 8 <= len(data):
        cid = data[off:off + 4]
        size = struct.unpack('<I', data[off + 4:off + 8])[0]
        start = off + 8
        if cid == b'fmt ':
            fmt, channels, rate, _, _, bits = struct.unpack('<HHIIHH', data[start:start + 16])
        elif cid == b'data':
            body = data[start:start + size]
        off = start + size + (size % 2)
    if body is None:
        raise ValueError('missing data chunk: ' + path)
    bps = bits // 8
    n = len(body) // (bps * channels)
    raw = np.frombuffer(body[:n * bps * channels], dtype=np.uint8).reshape(n, channels, bps)
    if fmt == 3 and bits == 32:
        arr = raw.view('<f4').reshape(n, channels).T.astype(np.float64)
    elif bps == 2:
        arr = raw.view('<i2').reshape(n, channels).T.astype(np.float64) / 32768.0
    elif bps == 3:
        b = raw.astype(np.int32)
        v = b[:, :, 0] | (b[:, :, 1] << 8) | (b[:, :, 2] << 16)
        v = np.where(v >= 0x800000, v - 0x1000000, v)
        arr = (v.T.astype(np.float64) / 8388608.0)
    else:
        raise ValueError('unsupported bit depth %d' % bits)
    return arr, rate

ROOT = '/Users/lujing/Downloads/wzh/ElectricPipa'
REC = os.path.join(ROOT, 'Recordings')
OUT = os.path.join(ROOT, 'Core/RecordedNotes')
SR = 48000
FRETS = [0, 5, 7, 9, 12, 15, 18, 21, 24, 27, 30]
OPEN_MIDI = {'s4': 45, 's3': 50, 's2': 52, 's1': 57}
# Measured from PipaKitSynth at default velocity 0.85 and masterGain 0.5:
# 0.05-0.55 s RMS on each of the 44 anchors, in app string order s4..s1.
# The earlier table was shifted by one string because the probe labelled
# app string 0..3 as s3..s0 instead of s4..s1.
MODEL_RMS = {
    's4': [0.0198, 0.0218, 0.0219, 0.0257, 0.0207, 0.0275, 0.0211, 0.0248, 0.0186, 0.0230, 0.0263],
    # The 2.0.0 fit at s3 pin21 (fret 27) has an SNR of 4.6 and fails the
    # fundamental-share check, so its 0.0092 target is replaced by the
    # interpolation between the two neighbouring anchors 0.0243 and 0.0268.
    's3': [0.0197, 0.0183, 0.0180, 0.0248, 0.0172, 0.0227, 0.0227, 0.0208, 0.0243, 0.0255, 0.0268],
    's2': [0.0181, 0.0168, 0.0233, 0.0181, 0.0194, 0.0253, 0.0183, 0.0223, 0.0210, 0.0344, 0.0267],
    's1': [0.0200, 0.0168, 0.0195, 0.0232, 0.0189, 0.0234, 0.0288, 0.0231, 0.0215, 0.0127, 0.0152],
}

# Identical to PipaHumFilter.swift: 100 Hz 4th-order zero-phase high-pass,
# then a 4 kHz 2nd-order zero-phase low-pass blended in from 0.5 s to 1.5 s.
HUM_SOS = butter(4, 100, fs=SR, btype='highpass', output='sos')
HISS_SOS = butter(2, 4000, fs=SR, btype='lowpass', output='sos')
RUMBLE_SOS = butter(4, 100, fs=SR, btype='lowpass', output='sos')

# Positions that need a specific take the automatic score misses:
# s2 pin12 take 3 has strong off-harmonic resonances at 541/809/1349/1622 Hz,
# while take 1 has a clean harmonic series. s4 pin09 take 2 has a -46.8 dBFS
# burst at 3.0 s, and s1 pin09 take 1 has a -49.3 dBFS burst at 2.5 s; the
# chosen takes for both stay clean around -59 to -64 dBFS.
# s1 pin09 take 2 removes an off-harmonic 2114 Hz peak (25% of H1..H8);
# s1 pin12 take 3 has the smoothest decay and tail noise for the f18 anchor.
TAKE_OVERRIDES = {('s2', 18): 1, ('s4', 15): 1, ('s1', 15): 2, ('s1', 18): 3}

# Narrowband spectral unification for the three s1 anchors spanning pins 7-11.
# The lower anchor has almost no fundamental while the upper ones are
# fundamental-dominated, which makes both seams sound abrupt. Harmonic gains
# are zero-phase so phase and the non-harmonic noise floor stay untouched.
S1_UNIFY = dict(
    fundamentalCapDb=7.0,
    f12Alpha=0.60,
    f15Alpha=0.45,
    f12DecayDb=-23.0,
    decayStart=0.55,
    decayEnd=2.20,
)

# Positions whose three own takes all lose the fundamental into noise within
# 1.5 s. Reuse a neighbouring recorded anchor, resampled to the target pitch.
ANCHOR_SUBSTITUTES = {('s4', 27): ('s4', 30)}


def stage3_files():
    out = []
    for d in sorted(__import__('glob').glob(os.path.join(REC, 'ZOOM00*/split/manifest.json'))):
        if int(os.path.basename(os.path.dirname(os.path.dirname(d)))[-4:]) < 41:
            continue
        m = json.load(open(d))
        for f in m['files']:
            p = os.path.join(os.path.dirname(d), f['file'])
            if os.path.exists(p):
                f['_path'] = p
                f['_zoom'] = os.path.basename(os.path.dirname(os.path.dirname(d)))
                out.append(f)
    return out


def measure_hz(x, target, sr=SR, t0=0.08, t1=0.7):
    """Autocorrelation near the known fret, so an octave below is never picked."""
    seg = x[int(t0 * sr):min(int(t1 * sr), len(x))].astype(float)
    seg -= seg.mean()
    lo = max(1, int(sr / (target * 2 ** (3 / 12))))
    hi = min(int(sr / (target * 2 ** (-3 / 12))), len(seg) - 1)
    n = 1 << 20
    f = np.fft.rfft(seg, n)
    ac = np.fft.irfft(f * np.conj(f), n)[:len(seg)]
    v = ac[lo:hi + 1]
    i = int(np.argmax(v))
    shift = 0.0
    if 0 < i < len(v) - 1:
        a, b, c = v[i - 1], v[i], v[i + 1]
        den = a - 2 * b + c
        if abs(den) > 1e-20:
            cand = 0.5 * (a - c) / den
            if abs(cand) < 1:
                shift = cand
    return sr / (lo + i + shift)


def tail_noise(x, sr=SR, t=3.0):
    n = 8192
    w = np.hanning(n)
    seg = x[int(t * sr):int(t * sr) + n]
    if len(seg) < n:
        return -999.0
    S = np.abs(np.fft.rfft(seg * w))
    fr = np.fft.rfftfreq(n, 1 / sr)
    m = (fr >= 2000) & (fr < 10000)
    return 20 * np.log10(np.sqrt(np.mean(S[m] ** 2)) + 1e-12)


def rumble_db(x, sr=SR):
    """Sub-100 Hz RMS over the sustained part, after the hum filter."""
    seg = x[int(0.5 * sr):int(3.5 * sr)]
    low = sosfilt(RUMBLE_SOS, seg)
    return 20 * np.log10(float(np.sqrt(np.mean(low ** 2))) + 1e-9)


def clean_channel(x):
    y = sosfiltfilt(HUM_SOS, x)
    lp = sosfiltfilt(HISS_SOS, y)
    a, b = int(0.5 * SR), int(1.5 * SR)
    t = np.concatenate([np.zeros(a), np.linspace(0, 1, b - a), np.ones(max(0, len(y) - b))])[:len(y)]
    return y * (1 - t) + lp * t


def peak_hz(x, target, sr=SR, t0=0.05, t1=0.7):
    """FFT peak within +/-3 semitones of target, with parabolic interpolation."""
    seg = x[int(t0 * sr):int(t1 * sr)].astype(float)
    seg -= seg.mean()
    n = 1 << 18
    S = np.abs(np.fft.rfft(seg * np.hanning(len(seg)), n))
    fr = np.fft.rfftfreq(n, 1 / sr)
    m = (fr >= target * 2 ** (-3 / 12)) & (fr <= target * 2 ** (3 / 12))
    ii = np.where(m)[0]
    i = int(ii[np.argmax(S[ii])])
    if 0 < i < len(S) - 1:
        a, b, c = S[i - 1], S[i], S[i + 1]
        den = a - 2 * b + c
        if abs(den) > 1e-20:
            d = 0.5 * (a - c) / den
            if abs(d) < 1:
                return fr[i] + d * (fr[1] - fr[0])
    return fr[i]


def resample_stereo(x, length_ratio):
    """Resample to length_ratio times the duration; pitch scales by 1/length_ratio."""
    n = int(round(x.shape[1] * length_ratio))
    idx = np.arange(n) / length_ratio
    i0 = np.floor(idx).astype(int)
    frac = (idx - i0)[None, :]
    i0 = np.clip(i0, 0, x.shape[1] - 2)
    return x[:, i0] * (1.0 - frac) + x[:, i0 + 1] * frac


def write_wav16(path, stereo):
    """stereo: shape (2, frames), float in [-1, 1]."""
    pcm = np.clip(stereo, -1.0, 1.0)
    q = np.round(pcm * 32767.0).astype('<i2')
    frames = q.shape[1]
    data = q.T.tobytes()
    header = b'RIFF' + struct.pack('<I', 36 + len(data)) + b'WAVEfmt '
    header += struct.pack('<IHHIIHH', 16, 1, 2, SR, SR * 4, 4, 16)
    header += b'data' + struct.pack('<I', len(data))
    with open(path, 'wb') as fh:
        fh.write(header + data)
    return frames


def apply_substitutes(manifest):
    """Replace anchors whose own takes are unusable with a shifted neighbour."""
    by_name = {n['file']: n for n in manifest}
    for entry in manifest:
        sub = ANCHOR_SUBSTITUTES.get((entry['string'], entry['fret']))
        if sub is None:
            continue
        src_label, src_fret = sub
        src_name = '%s_f%02d.wav' % (src_label, src_fret)
        src = by_name[src_name]
        x, sr = read_wav24(os.path.join(OUT, src_name))
        target = entry['targetHz']
        src_hz = peak_hz(x.mean(0), src['targetHz'], sr)
        length_ratio = src_hz / target
        y = resample_stereo(x, length_ratio)
        frames = int(4.3 * SR)
        if y.shape[1] < frames:
            y = np.pad(y, ((0, 0), (0, frames - y.shape[1])))
        else:
            y = y[:, :frames]
        a, b = int(0.05 * SR), int(0.55 * SR)
        rms = float(np.sqrt(np.mean(y[:, a:b] ** 2)))
        y *= entry['modelRMS'] / max(rms, 1e-6)
        write_wav16(os.path.join(OUT, entry['file']), y)
        post_hz = peak_hz(y.mean(0), target, SR)
        entry.update(
            source=src['source'], zoom=src['zoom'], take=src['take'],
            substitutedFrom=src_name, resampleRatio=round(length_ratio, 5),
            sourceCents=src['sourceCents'], pitchHz=round(post_hz, 2),
            pitchRatio=round(target / post_hz, 5),
            sourceRMS=round(rms, 5),
            trim=round(entry['modelRMS'] / max(rms, 1e-6), 3),
            noiseDb=src['noiseDb'], rumbleDb=src['rumbleDb'],
            peak=round(float(np.max(np.abs(y))), 3),
        )
        print('%-12s substituted from %s ratio=%.4f peak=%.3f pitch=%.1fHz'
              % (entry['file'], src_name, length_ratio, np.max(np.abs(y)), post_hz))
    return manifest


def harmonic_peaks(x, hz, kmax=8, t0=0.05, t1=0.55):
    """Narrow peak amplitude of harmonics 1..kmax over the note body."""
    seg = (x.mean(0) if x.ndim == 2 else x)[int(t0 * SR):int(t1 * SR)]
    n = 1 << 17
    spec = np.abs(np.fft.rfft(seg * np.hanning(len(seg)), n))
    fr = np.fft.rfftfreq(n, 1 / SR)
    return np.array([
        float(np.max(spec[(fr >= k * hz * .96) & (fr <= k * hz * 1.04)]))
        for k in range(1, kmax + 1)
    ])


def shape_from_peaks(peaks):
    """Normalise harmonic peaks to a share of 1..8, for shape comparison."""
    return peaks / peaks.sum()


def shape_distance(a, b):
    """RMS log distance between two harmonic shapes."""
    return float(np.sqrt(np.mean((np.log10(a + 1e-4) - np.log10(b + 1e-4)) ** 2)))


def note_decay_db(x, t0=0.9, t1=1.9):
    """Body-to-sustain level drop in dB, used for decay alignment."""
    y = x.mean(0) if x.ndim == 2 else x
    body = 20 * np.log10(np.sqrt(np.mean(y[int(.05 * SR):int(.55 * SR)] ** 2)) + 1e-9)
    sustain = 20 * np.log10(np.sqrt(np.mean(y[int(t0 * SR):int(t1 * SR)] ** 2)) + 1e-9)
    return sustain - body


def harmonic_eq(x, hz, gains):
    """Apply per-harmonic zero-phase band gains; leaves the noise floor as is."""
    y = x.copy()
    for k, g in enumerate(gains, start=1):
        if abs(g - 1.0) < 1e-4:
            continue
        sos = butter(4, [k * hz * .96, k * hz * 1.04], fs=SR, btype='bandpass', output='sos')
        band = np.stack([sosfiltfilt(sos, x[0]), sosfiltfilt(sos, x[1])])
        y += (g - 1.0) * band
    return y


def level_to(x, reference):
    """Match the 0.05-0.55 s RMS of x to that of reference."""
    a, b = int(.05 * SR), int(.55 * SR)
    return x * np.sqrt(np.mean(reference[:, a:b] ** 2)) / np.sqrt(np.mean(x[:, a:b] ** 2))


def attenuate_tail_to(x, target, t0, t_end):
    """Extra decay from t0 to t_end, then a flat plateau, solved by bisection.

    Only attenuates: never amplifies the tail or its noise floor. Keeping the
    extra slope finite avoids cutting the note off or changing its tail rate.
    """
    n = x.shape[1]
    t = np.arange(n) / SR
    span = t_end - t0

    def with_rate(rate):
        d = rate * np.clip(t - t0, 0.0, span)
        return x * (10.0 ** (-d / 20.0))[None, :]

    lo, hi = 0.0, 40.0
    for _ in range(18):
        mid = .5 * (lo + hi)
        if note_decay_db(with_rate(mid)) > target:
            lo = mid
        else:
            hi = mid
    return with_rate(.5 * (lo + hi))


def apply_timbre_unification(manifest):
    """Smooth the s1 timbre step across f12 -> f15 -> f18 (pins 7-11)."""
    by_key = {(n['string'], n['fret']): n for n in manifest}
    x0, x1, x2 = (read_wav24(os.path.join(OUT, 's1_f%02d.wav' % f))[0] for f in (12, 15, 18))
    hz = {f: measure_hz(x.mean(0), by_key[('s1', f)]['targetHz'], SR)
          for f, x in ((12, x0), (15, x1), (18, x2))}
    s0 = shape_from_peaks(harmonic_peaks(x0, hz[12]))
    s1 = shape_from_peaks(harmonic_peaks(x1, hz[15]))
    s2 = shape_from_peaks(harmonic_peaks(x2, hz[18]))

    # f12: lift the missing fundamental (capped) and trim the upper partials.
    g12 = (s1 / s0) ** S1_UNIFY['f12Alpha']
    g12[0] = min(g12[0], 10 ** (S1_UNIFY['fundamentalCapDb'] / 20))
    y0 = level_to(harmonic_eq(x0, hz[12], g12), x0)
    y0 = attenuate_tail_to(y0, S1_UNIFY['f12DecayDb'],
                           S1_UNIFY['decayStart'], S1_UNIFY['decayEnd'])
    r0 = shape_from_peaks(harmonic_peaks(y0, hz[12]))

    # f15: move toward the geometric midpoint of the finished f12 and f18.
    mid = np.exp(.5 * (np.log(r0 + 1e-6) + np.log(s2 + 1e-6)))
    mid /= mid.sum()
    g15 = (mid / s1) ** S1_UNIFY['f15Alpha']
    y1 = level_to(harmonic_eq(x1, hz[15], g15), x1)

    for fret, y, orig in ((12, y0, x0), (15, y1, x1)):
        entry = by_key[('s1', fret)]
        write_wav16(os.path.join(OUT, entry['file']), y)
        entry.update(
            noiseDb=round(tail_noise(y.mean(0), SR), 1),
            rumbleDb=round(rumble_db(y.mean(0), SR), 1),
            peak=round(float(np.max(np.abs(y))), 3),
            timbreUnified=True,
        )
        print('%-12s unified: d12-15=%.3f d15-18=%.3f decay=%.1f noise=%.1f'
              % (entry['file'],
                 shape_distance(shape_from_peaks(harmonic_peaks(y0, hz[12])),
                                shape_from_peaks(harmonic_peaks(y1, hz[15]))),
                 shape_distance(shape_from_peaks(harmonic_peaks(y1, hz[15])), s2),
                 note_decay_db(y), tail_noise(y.mean(0), SR)))
    return manifest


def main():
    files = stage3_files()
    by_pos = {}
    for f in files:
        by_pos.setdefault((f['pin_n'], f['string']), []).append(f)

    manifest = []
    for fret in FRETS:
        for label in ('s4', 's3', 's2', 's1'):
            cands = by_pos.get((fret, label), [])
            target = 440.0 * 2 ** ((OPEN_MIDI[label] + fret - 69) / 12)
            scored = []
            for f in cands:
                ch, sr = read_wav24(f['_path'])
                x = ch.mean(0)
                hz = measure_hz(x, target, sr)
                cents = 1200 * math.log2(hz / target)
                noise = tail_noise(x, sr)
                # Penalise noisy takes beyond -55 dBFS, pitch error, and
                # sub-100 Hz rumble above -80 dBFS after the hum filter.
                # Tail noise alone misses handling rumble, which the level
                # trim can amplify into an audible low roar.
                a, b = int(0.25 * sr), int(4.55 * sr)
                cut = ch[:, a:b]
                cleaned_cand = np.stack([clean_channel(cut[0]), clean_channel(cut[1])])
                low = rumble_db(cleaned_cand.mean(0), sr)
                score = (abs(cents) + 3.0 * max(0.0, noise + 55.0)
                         + 1.5 * max(0.0, low + 80.0))
                scored.append((score, f, cents, hz, noise, low))
            scored.sort(key=lambda r: r[0])
            _, best, cents, hz, noise, low = scored[0]
            override = TAKE_OVERRIDES.get((label, fret))
            if override is not None:
                for row in scored:
                    if row[1]['take'] == override:
                        _, best, cents, hz, noise, low = row
                        break
            outname = '%s_f%02d.wav' % (label, fret)
            ch, sr = read_wav24(best['_path'])
            # Cut 0.25 s .. 4.55 s: 0.05 s before the 0.3 s attack plus 4 s of note.
            a, b = int(0.25 * sr), int(4.55 * sr)
            cut = ch[:, a:b]
            cleaned = np.stack([clean_channel(cut[0]), clean_channel(cut[1])])
            # Level against the 2.0 model at the same position, over 0.05-0.55 s.
            seg = cleaned[:, int(0.05 * sr):int(0.55 * sr)]
            rms = float(np.sqrt(np.mean(seg ** 2)))
            # MODEL_RMS is the synth's final output at its default masterGain
            # of 0.5; the recorded player mixes before that gain, so the file
            # itself has to be twice as loud to meet the model at the seam.
            model_rms = MODEL_RMS[label][FRETS.index(fret)] * 2.0
            trim = float(np.clip(model_rms / max(rms, 1e-6), 0.25, 8.0))
            cleaned *= trim
            app_string = {'s4': 0, 's3': 1, 's2': 2, 's1': 3}[label]
            write_wav16(os.path.join(OUT, outname), cleaned)
            post_hz = measure_hz(cleaned.mean(0), target, sr, t0=0.05, t1=0.7)
            manifest.append(dict(
                file=outname, appString=app_string, string=label, fret=fret,
                source=best['file'], zoom=best['_zoom'], take=best['take'],
                sourceCents=round(cents, 1), pitchHz=round(post_hz, 2),
                targetHz=round(target, 2),
                pitchRatio=round(target / post_hz, 5),
                modelRMS=model_rms, sourceRMS=round(rms, 5),
                trim=round(trim, 3), noiseDb=round(noise, 1),
                rumbleDb=round(low, 1),
                peak=round(float(np.max(np.abs(cleaned))), 3),
            ))
            print('%-12s pick t%d cents=%+6.1f noise=%6.1f low=%6.1f trim=%5.2f peak=%.3f ratio=%.4f'
                  % (outname, best['take'], cents, noise, low, trim,
                     np.max(np.abs(cleaned)), target / post_hz))

    apply_substitutes(manifest)
    apply_timbre_unification(manifest)
    with open(os.path.join(OUT, 'stage3-notes-manifest.json'), 'w') as fh:
        json.dump(dict(source='ZOOM0041-0046 (stage 3, 2026-12-16)',
                       sampleRate=SR, duration=4.3, frets=FRETS, notes=manifest),
                  fh, ensure_ascii=False, indent=2)
    total = sum(os.path.getsize(os.path.join(OUT, n['file'])) for n in manifest)
    print('\n导出 %d 条, 总体积 %.1f MB' % (len(manifest), total / 1024 / 1024))


if __name__ == '__main__':
    main()
