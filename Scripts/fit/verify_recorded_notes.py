# Created by Zehui Wu (吴泽荟) on 2026/12/10.

"""Check the recorded stopped notes against what the app expects.

The recordings cover three places on each string, labelled by how high up the
neck they are rather than by a fret number. Two things have to hold before
they can stand in for the shifted model in the app:

    the pitch has to be the one the fret says it is, so that putting the
    recording on a fret does not put the app out of tune
    the level has to sit near the level the model produces, so that a note
    switching from one to the other does not jump

The pitch is measured from the autocorrelation of the note itself, over the
settled part, and the level from the whole take.
"""
import glob
import os
import sys
import wave

import numpy as np
from scipy.signal import correlate

RECORDINGS = '/Users/lujing/Downloads/wzh/ElectricPipa/Core/RecordedNotes'

#: The strings, from the thickest, with the frequency of the open string.
STRINGS = [('s4', 110.00), ('s3', 146.83), ('s2', 164.81), ('s1', 220.00)]

#: The positions, with the fret each one lands on.
#:
#: The names are the ones the recording used and they turned out to be
#: ambiguous: measured against the open string, `high` is an octave above on
#: every string, `mid` is the open string itself, and `low` is neither — its
#: pitch differs from string to string and does not land on any fret. Only
#: `high` is a note the app can put a finger on, so only it is wired up.
POSITIONS = [('low', 5), ('mid', 12), ('high', 24)]

#: The takes that were recorded.
TAKES = [1, 3]


def read_mono(path):
    """Read a wav file as mono.

    The 24-bit case is unpacked by hand: the samples are three bytes each and
    numpy has no dtype for that, and reading the whole file as bytes and
    grouping them in threes only works when the file is mono.
    """
    with wave.open(path, 'rb') as w:
        raw = w.readframes(w.getnframes())
        channels = w.getnchannels()
        width = w.getsampwidth()
        rate = w.getframerate()
    if width == 3:
        b = np.frombuffer(raw, dtype=np.uint8)
        frames = len(b) // (3 * channels)
        b = b[:frames * 3 * channels].reshape(frames, channels, 3).astype(np.int64)
        v = (b[:, :, 0] | (b[:, :, 1] << 8) | (b[:, :, 2] << 16))
        v = np.where(v >= 0x800000, v - 0x1000000, v).astype(np.float32) / 8388608.0
        v = v.mean(axis=1) if channels > 1 else v[:, 0]
    elif width == 2:
        a = np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0
        v = a.reshape(-1, channels).mean(axis=1) if channels > 1 else a
    else:
        a = np.frombuffer(raw, dtype=np.uint8).astype(np.float32) / 128.0
        v = a.reshape(-1, channels).mean(axis=1) if channels > 1 else a
    return v, rate


def pitch(y, rate):
    """The pitch of a note, from its own autocorrelation."""
    a = int(0.08 * rate)
    b = int(0.7 * rate)
    seg = y[a:b].astype(np.float64)
    seg = seg - seg.mean()
    c = correlate(seg, seg, mode='full')[len(seg) - 1:]
    lo = int(rate / 900)
    hi = min(int(rate / 60), len(c) - 1)
    k = lo + int(np.argmax(c[lo:hi]))
    # A parabola through the peak gives a finer lag.
    if 0 < k < len(c) - 1:
        d = 0.5 * (c[k - 1] - c[k + 1]) / (c[k - 1] - 2 * c[k] + c[k + 1] + 1e-20)
    else:
        d = 0.0
    return rate / (k + d)


def harmonics(y, rate, base):
    """The first eight harmonics, in dB below the strongest."""
    a = int(0.15 * rate)
    b = int(0.5 * rate)
    seg = y[a:b]
    if len(seg) < 1024:
        return []
    n = 1 << 17
    spectrum = np.abs(np.fft.rfft(seg * np.hanning(len(seg)), n))
    values = []
    for k in range(1, 9):
        f = k * base
        if f > 0.45 * rate:
            break
        m = (np.fft.rfftfreq(n, 1 / rate) >= f * 0.975) & \
            (np.fft.rfftfreq(n, 1 / rate) <= f * 1.025)
        if m.any():
            values.append(spectrum[m].max())
    if not values:
        return []
    peak = max(values)
    return [20 * np.log10(v / (peak + 1e-20) + 1e-20) for v in values]


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else RECORDINGS
    print('实录按弦样本：音高与电平')
    print('=' * 92)
    print(f"{'弦':4s} {'把位':6s} {'取样':8s} {'基频':>9s} {'相对空弦':>10s} {'对标称偏差':>11s} "
          f"{'峰值':>8s} {'RMS':>8s}")
    print('-' * 92)

    worst_cents = 0.0
    peaks = []
    for name, open_hz in STRINGS:
        for position, fret in POSITIONS:
            for take in TAKES:
                path = os.path.join(root, f'{name}_{position}_take{take:02d}_long.wav')
                if not os.path.exists(path):
                    print(f'  {name} {position}: 缺 {path}')
                    continue
                y, rate = read_mono(path)
                peak = float(np.max(np.abs(y)))
                rms = float(np.sqrt(np.mean(y.astype(np.float64) ** 2)))
                f0 = pitch(y, rate)
                cents = 1200 * np.log2(f0 / open_hz)
                expected = open_hz * 2 ** (fret / 12)
                off = 1200 * np.log2(f0 / expected)
                worst_cents = max(worst_cents, abs(off))
                peaks.append(peak)
                print(f'{name:4s} {position:6s} take{take:<3d} {f0:8.2f}Hz {cents:+9.1f}分 '
                      f'{off:+10.1f}分 {20*np.log10(peak+1e-12):7.1f}dB '
                      f'{20*np.log10(rms+1e-12):7.1f}dB')
    print('-' * 92)
    print(f'最大音高偏差: {worst_cents:.1f} 音分')
    print(f'峰值范围: {20*np.log10(min(peaks)):.1f} .. {20*np.log10(max(peaks)):.1f} dBFS')
    if worst_cents > 20:
        print('⚠️ 有样本偏离标称把位超过 20 音分')
    else:
        print('✅ 全部样本的音高都在标称把位 20 音分内')


if __name__ == '__main__':
    main()
