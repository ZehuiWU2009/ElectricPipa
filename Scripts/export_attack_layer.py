# Created by Zehui Wu (吴泽荟) on 2026/12/20.

"""Build the app's attack layer from the stage-3 recordings.

The layer is the frozen final6 residual chain of ElectricPipa-Modal
(attack-enhancement/scripts/make_final6.py and batch_all.py): 20% peak onset,
time-varying segmented least-squares residual over 3 s, resampled to the fitted
note pitch. The five anchors whose steady state is near the noise floor
(s1/s2/s3/s4 pin21 and s3 pin09) borrow the residual of the donor recorded in
clean_substitute.py.

Each stored layer is expressed in the raw ElectricPipaKit 2.0.0 voice domain:
    raw V2 voice + layer
matches the relative residual level of the final6 comparison,
    align(V2.0) + 1.5 * 1.6 * residual
before final6's overall align().  Three seconds at 48 kHz, mono, Int16 + scale.

Inputs:
  Core/KitResources/clean.json   ElectricPipaKit 2.0.0 parameter pack (128 notes)
  Recordings/ZOOM004*/split/     stage-3 takes (ZOOM0041-0046)
Outputs:
  Core/KitResources/attack.json           index, scales and provenance
  Core/KitResources/attack-residuals.bin  concatenated little-endian Int16

Usage:
  python3 Scripts/export_attack_layer.py
  python3 Scripts/extend_attack_layer_128.py   # second stage: fill the 84 other notes
"""
import glob
import hashlib
import json
import os
import sys

import numpy as np

SR = 48000
N = 3 * SR
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLEAN = os.path.join(ROOT, "Core", "KitResources", "clean.json")
OUT_DIR = os.path.join(ROOT, "Core", "KitResources")
OUT_BIN = os.path.join(OUT_DIR, "attack-residuals.bin")
OUT_JSON = os.path.join(OUT_DIR, "attack.json")
RECORDINGS = os.path.join(ROOT, "Recordings")

POS_ORDER = ["open", "xiang5", "pin01", "pin03", "pin06", "pin09",
             "pin12", "pin15", "pin18", "pin21", "pin24"]
POS_FRET = {"open": 0, "xiang5": 5, "pin01": 7, "pin03": 9, "pin06": 12,
            "pin09": 15, "pin12": 18, "pin15": 21, "pin18": 24,
            "pin21": 27, "pin24": 31}
# Same five near-noise-floor anchors and donors as clean_substitute.py.
SUB = {("s1", "pin21"): ("s1", "pin18"),
       ("s2", "pin21"): ("s2", "pin24"),
       ("s3", "pin21"): ("s3", "pin18"),
       ("s4", "pin21"): ("s4", "pin18"),
       ("s3", "pin09"): ("s3", "pin06")}
K = 1.5
RESIDUAL_SCALE = 1.6
NORM_RMS = 0.025


def rd(path, ch=2):
    """Read a 24-bit PCM wav as float in [-1, 1]."""
    import wave
    w = wave.open(path, "rb")
    a = np.frombuffer(w.readframes(w.getnframes()), dtype=np.uint8).reshape(-1, 3).astype(np.int64)
    w.close()
    v = a[:, 0] | (a[:, 1] << 8) | (a[:, 2] << 16)
    return (np.where(v & 0x800000, v - 0x1000000, v).astype(np.float64) / 8388608.0).reshape(-1, ch)


def rms(x):
    return float(np.sqrt((np.asarray(x) ** 2).mean()))


def onset20(x):
    hop = int(SR * 0.0005)
    e = np.sqrt((x[:len(x) // hop * hop].reshape(-1, hop) ** 2).mean(axis=1))
    return float(np.where(e > e.max() * 0.20)[0][0] * 0.0005)


def detect_f0(x, hint):
    seg = x[int(0.3 * SR):int(1.0 * SR)]
    seg = seg - seg.mean()
    n = 1 << int(np.log2(len(seg)))
    sp = np.abs(np.fft.rfft(seg * np.hanning(len(seg)), n=n))
    ac = np.fft.irfft(np.abs(sp) ** 2)
    lag = ac[1:len(ac) // 2]
    f = SR / np.arange(1, len(lag) + 1)
    m = (f >= hint * 0.85) & (f <= hint * 1.15)
    return float(f[m][np.argmax(lag[m])])


def harmonic_freqs(seg, sr, f0, k_max=26):
    n = 1 << 18
    sp = np.abs(np.fft.rfft(seg * np.hanning(len(seg)), n=n))
    fr = np.fft.rfftfreq(n, 1 / sr)
    out = []
    for k in range(1, k_max + 1):
        fc = k * f0
        if fc > sr / 2 - 200:
            break
        band = (fr > fc * 0.97) & (fr < fc * 1.03)
        out.append(float(fr[band][np.argmax(sp[band])]) if band.any() else fc)
    return np.array(out)


def varying_residual(seg, sr, f0, win_s=0.05, hop_s=0.025):
    freqs = harmonic_freqs(seg[int(0.15 * sr):int(0.6 * sr)], sr, f0)
    n = len(seg)
    reb = np.zeros(n)
    wgt = np.zeros(n)
    win = int(win_s * sr)
    hop = int(hop_s * sr)
    wnd = np.hanning(win)
    tt = np.arange(win) / sr
    m = np.empty((win, 2 * len(freqs)))
    for i, f in enumerate(freqs):
        m[:, 2 * i] = np.cos(2 * np.pi * f * tt)
        m[:, 2 * i + 1] = np.sin(2 * np.pi * f * tt)
    for s in range(0, n - win + 1, hop):
        c, *_ = np.linalg.lstsq(m, seg[s:s + win], rcond=None)
        reb[s:s + win] += (m @ c) * wnd
        wgt[s:s + win] += wnd
    wgt[wgt < 1e-6] = 1
    res = seg - reb / wgt
    fi = int(2.85 * sr)
    if fi < n:
        res[fi:] *= np.linspace(1, 0, n - fi)
    return res


def pitch_shift(x, ratio):
    n = int(len(x) / ratio)
    return np.interp(np.arange(n) * ratio, np.arange(len(x)), x)


def find_take(tag, pos):
    hits = [p for z in ["ZOOM0041", "ZOOM0042", "ZOOM0043", "ZOOM0044",
                        "ZOOM0045", "ZOOM0046"]
            for p in glob.glob(os.path.join(RECORDINGS, z, "split",
                                            f"pipa01_{tag}_{pos}_tan_medium_01.wav"))]
    if not hits:
        raise FileNotFoundError(f"{tag} {pos} take_01 not found under Recordings/ZOOM004*/split")
    return hits[0]


def render_note_raw(note, frames=N):
    """First `frames` samples of the raw ElectricPipaKit 2.0.0 PipaVoice at velocity 1."""
    t = np.arange(frames)
    total = np.zeros(frames)
    for mode in note["modes"]:
        fr = np.asarray(mode["frames"], dtype=np.float64)
        lv = np.asarray(mode["levels"], dtype=np.float64)
        amp = np.interp(t, fr, lv)
        total += amp * np.cos(mode["phase"] + 2 * np.pi * mode["hz"] * t / SR)
    total[:96] *= np.arange(96) / 95.0
    if frames > 96:
        end = min(192, frames)
        ramp = np.sin(np.arange(96, end) * np.pi / 382.0)
        total[96:end] *= ramp * ramp
    return total * note["gain"]


def main():
    clean_raw = open(CLEAN, "rb").read()
    clean_sha = hashlib.sha256(clean_raw).hexdigest()
    clean = json.loads(clean_raw)
    if len(clean) != 128:
        raise SystemExit(f"clean.json has {len(clean)} notes, expected 128")

    tag_index = {"s1": 0, "s2": 1, "s3": 2, "s4": 3}

    # Measure f0 of every anchor once.
    measured = {}
    for tag in ["s1", "s2", "s3", "s4"]:
        si = tag_index[tag]
        for pos in POS_ORDER:
            fret = POS_FRET[pos]
            hint = clean[si * 32 + fret]["modes"][0]["hz"]
            path = find_take(tag, pos)
            left = rd(path)[:, 0]
            f0 = detect_f0(left, hint)
            vhz = [clean[si * 32 + f]["modes"][0]["hz"] for f in range(32)]
            snap = int(np.argmin([abs(1200 * np.log2(h / f0)) for h in vhz]))
            if abs(snap - fret) > 1:
                print(f"  WARN {tag} {pos}: hint fret{fret} measured snapped to fret{snap}")
            measured[(tag, pos)] = (path, left, f0, fret)

    residual_cache = {}

    def residual_for(tag, pos):
        key = (tag, pos)
        if key not in residual_cache:
            path, left, f0, _ = measured[key]
            on = onset20(left)
            start = int(on * SR)
            n = min(N, len(left) - start)
            seg = left[start:start + n]
            if n < N:
                seg = np.pad(seg, (0, N - n))
            res = varying_residual(seg, SR, f0)
            residual_cache[key] = (res, f0)
        return residual_cache[key]

    notes_out = {"s1": {}, "s2": {}, "s3": {}, "s4": {}}
    chunks = []
    offset = 0
    rows = []
    for tag in ["s1", "s2", "s3", "s4"]:
        si = tag_index[tag]
        for pos in POS_ORDER:
            target_fret = POS_FRET[pos]
            target_hz = clean[si * 32 + target_fret]["modes"][0]["hz"]
            donor = SUB.get((tag, pos))
            if donor:
                dtag, dpos = donor
                res, df0 = residual_for(dtag, dpos)
                ratio = target_hz / df0
                source = f"{dtag} {dpos} (donor)"
            else:
                path, left, f0, _ = measured[(tag, pos)]
                res, df0 = residual_for(tag, pos)
                ratio = target_hz / df0
                source = f"{tag} {pos}"

            shifted = pitch_shift(res, ratio)
            layer = np.zeros(N)
            n = min(N, len(shifted))
            layer[:n] = shifted[:n]

            # final6 mixes align(V2.0) + K*1.6*residual; align(V2.0) = V2.0 * 0.025 / R.
            # Express the same ratio in the raw V2.0 voice domain storable in the app:
            # raw V2.0 + layer, with layer = K*1.6 * residual * R / 0.025.
            v = render_note_raw(clean[si * 32 + target_fret], N)
            r_steady = rms(v[int(0.4 * SR):int(0.8 * SR)])
            layer *= K * RESIDUAL_SCALE * r_steady / NORM_RMS

            peak = float(np.abs(layer).max())
            scale = peak / 32767.0 if peak > 0 else 1.0
            q = np.round(layer / scale).astype(np.int16) if peak > 0 else np.zeros(N, np.int16)
            chunks.append(q.tobytes())
            mix_peak = float(np.abs(v + layer).max())
            notes_out[tag][str(target_fret)] = {
                "pos": pos,
                "offsetFrames": offset,
                "frames": N,
                "scale": float(f"{scale:.12g}"),
                "source": source,
                "donor": bool(donor),
                "sourceF0": round(df0, 3),
                "modelF0": round(target_hz, 3),
                "ratio": float(f"{ratio:.8f}"),
                "layerPeak": float(f"{peak:.6g}"),
                "mixPeak": float(f"{mix_peak:.4f}"),
            }
            rows.append((tag, pos, target_fret, source, ratio, r_steady, peak, mix_peak))
            offset += N

    with open(OUT_BIN, "wb") as f:
        f.write(b"".join(chunks))

    meta = {
        "format": "final6-attack-v1",
        "source": "stage-3 ZOOM0041-0046, final6 pitch-aligned 3 s residual layer",
        "sampleRate": SR,
        "frameCount": N,
        "encoding": "int16le",
        "mixGain": K * RESIDUAL_SCALE,
        "normalisationRms": NORM_RMS,
        "kitCleanSha256": clean_sha,
        "residualsSha256": hashlib.sha256(open(OUT_BIN, "rb").read()).hexdigest(),
        "coverage": "44 measured anchors (5 near-noise-floor anchors use the clean_substitute donors)",
        "notes": notes_out,
    }
    with open(OUT_JSON, "w") as f:
        json.dump(meta, f, indent=2, ensure_ascii=False)

    print(f"wrote {OUT_BIN} ({offset * 2 / 1024 / 1024:.1f} MB, {len(rows)} anchors)")
    print(f"wrote {OUT_JSON}")
    print("tag pos      fret donor? ratio    R_steady layerPeak mixPeak")
    for tag, pos, fret, source, ratio, r_steady, peak, mix_peak in rows:
        print(f"{tag} {pos:7s} {fret:2d}  {'yes' if 'donor' in source else 'no ':3s}  "
              f"{ratio:.5f}  {r_steady:.5f}  {peak:.4f}  {mix_peak:.3f}")


if __name__ == "__main__":
    main()
