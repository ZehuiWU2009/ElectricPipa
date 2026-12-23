# Created by Zehui Wu (吴泽荟) on 2026/12/23.
"""Export the stage-3 per-fret recordings as the app's playback source.

Stage 3 (ZOOM0041-0046, 2026-12-16) holds 44 measured positions (11 frets x
4 strings) with 3 takes each. Every position gets one take, chosen by pitch
accuracy, tail noise and low-frequency rumble. The files are cut to 4.3 s
around the attack, cleaned of mains hum and tail hiss off line, and levelled
to the 2.0.0 model at the same position so the model/recorded seam has no
loudness step.
"""
import json
import math
import os
import struct
import numpy as np
from scipy.signal import butter, iirnotch, sosfilt, sosfiltfilt, tf2sos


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

# Two positions need a specific take that the automatic score misses:
# s2 pin12 take 3 has strong off-harmonic resonances at 541/809/1349/1622 Hz,
# while take 1 has a clean harmonic series. s4 pin21 take 1 has no sub-100 Hz
# rumble and no late burst, whereas take 2 has rumble and take 3 has a burst
# at 4.0 s (its raw tail noise misqualified it in the earlier score).
TAKE_OVERRIDES = {('s2', 18): 1, ('s4', 27): 1}

# Stationary room modes that show up in the s4 pin21 sustain. The string's
# fundamental there is weak, so these off-harmonic modes dominate the tail and
# read as a buzz. All of them sit well away from the 523.3 Hz harmonics, so
# narrow zero-phase notches remove them without touching the note itself.
ROOM_NOTCHES = {'s4_f27.wav': (133.6, 440.9, 496.0, 588.7, 660.3, 1104.9, 1158.3)}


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


def remove_room_modes(x, freqs, q=30.0):
    """Notch stationary room modes with zero-phase narrow filters."""
    y = x
    for fq in freqs:
        b, a = iirnotch(fq, q, fs=SR)
        y = sosfiltfilt(tf2sos(b, a), y)
    return y


def fade_tail(x, start=1.5, end=2.6):
    """Fade out an inaudible tail so its stationary hiss does not linger."""
    a, b = int(start * SR), int(end * SR)
    t = np.concatenate([np.zeros(a), np.linspace(0, 1, b - a),
                        np.ones(max(0, len(x) - b))])[:len(x)]
    return x * (1 - t)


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
            if outname in ROOM_NOTCHES:
                modes = ROOM_NOTCHES[outname]
                fixed = []
                for channel in cleaned:
                    # A second hum pass removes the residual low roar without
                    # touching the 523 Hz fundamental.
                    channel = sosfiltfilt(HUM_SOS, channel)
                    channel = remove_room_modes(channel, modes)
                    fixed.append(fade_tail(channel))
                cleaned = np.stack(fixed)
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

    with open(os.path.join(OUT, 'stage3-notes-manifest.json'), 'w') as fh:
        json.dump(dict(source='ZOOM0041-0046 (stage 3, 2026-12-16)',
                       sampleRate=SR, duration=4.3, frets=FRETS, notes=manifest),
                  fh, ensure_ascii=False, indent=2)
    total = sum(os.path.getsize(os.path.join(OUT, n['file'])) for n in manifest)
    print('\n导出 %d 条, 总体积 %.1f MB' % (len(manifest), total / 1024 / 1024))


if __name__ == '__main__':
    main()
