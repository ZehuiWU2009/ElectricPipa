# Created by Zehui Wu (吴泽荟) on 2026/12/24.

"""Extend the final6 attack layer from the 44 measured anchors to all 128 notes.

Keeps the 44 measured anchor residuals byte-identical and synthesises the 84
unmeasured positions by pitch-aligned interpolation of the two adjacent
measured residuals on the same string. The V2.0 fitted model has no broadband
pick transient of its own, so without this layer the 84 non-anchor notes have
no attack while the 44 anchors do.

For a target fret f between anchors L < f < R on the same string:
  1. Decode both anchor residuals into raw 2.0.0 voice domain (int16 * scale).
  2. Resample each to the target pitch with ratio = target_hz / anchor_hz,
     using the same linear interpolation as export_attack_layer.py.
  3. Normalise each shifted waveform to unit peak, then mix by semitone
     distance alpha = (f - L) / (R - L).
  4. Set the mixed peak from the final6 calibration
     K * RESIDUAL_SCALE * r_steady(f) / NORM_RMS times the linearly
     interpolated anchor peak factor, where r_steady(f) is measured from the
     fitted 2.0.0 note at fret f.

Inputs:
  Core/KitResources/clean.json          128-note fitted parameter pack
  Core/KitResources/attack.json         44 measured anchors
  Core/KitResources/attack-residuals.bin
Outputs:
  Core/KitResources/attack.json         128 entries (44 measured + 84 interpolated)
  Core/KitResources/attack-residuals.bin 128 * 144000 int16 samples

Usage:
  python3 Scripts/extend_attack_layer_128.py
"""
import hashlib
import json
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import export_attack_layer as base

SR = base.SR
N = base.N
K = base.K
RESIDUAL_SCALE = base.RESIDUAL_SCALE
NORM_RMS = base.NORM_RMS
ROOT = base.ROOT
OUT_DIR = os.path.join(ROOT, "Core", "KitResources")
OUT_JSON = os.path.join(OUT_DIR, "attack.json")
OUT_BIN = os.path.join(OUT_DIR, "attack-residuals.bin")


def decode_layer(raw, entry):
    """Return the anchor residual in raw 2.0.0 voice domain, length N."""
    off = entry["offsetFrames"] * 2
    q = np.frombuffer(raw[off:off + N * 2], dtype="<i2").astype(np.float64)
    return q * entry["scale"]


def main():
    clean_raw = open(base.CLEAN, "rb").read()
    clean = json.loads(clean_raw)
    meta = json.load(open(OUT_JSON))
    raw = open(OUT_BIN, "rb").read()
    assert meta["frameCount"] == N and meta["format"] == "final6-attack-v1"
    assert len(raw) == 44 * N * 2, f"unexpected 44-anchor bin size {len(raw)}"
    assert len(meta["notes"]["s1"]) == 11

    anchor_frets = sorted(int(f) for f in meta["notes"]["s1"])
    assert anchor_frets == [0, 5, 7, 9, 12, 15, 18, 21, 24, 27, 31]

    # Keep the 44 measured chunk intact and append the 84 interpolated layers.
    chunks = [raw]
    offset = 44 * N
    notes_out = {tag: dict(entries) for tag, entries in meta["notes"].items()}
    rows = []

    for tag, si in (("s1", 0), ("s2", 1), ("s3", 2), ("s4", 3)):
        entries = meta["notes"][tag]
        anchor_layer = {}
        anchor_norm = {}
        for f in anchor_frets:
            e = entries[str(f)]
            layer = decode_layer(raw, e)
            anchor_layer[f] = layer
            r_steady = base.rms(base.render_note_raw(clean[si * 32 + f], N)[int(0.4 * SR):int(0.8 * SR)])
            expected = K * RESIDUAL_SCALE * r_steady / NORM_RMS
            anchor_norm[f] = float(np.abs(layer).max()) / expected

        for f in range(32):
            if f in anchor_layer:
                continue
            left = max(a for a in anchor_frets if a < f)
            right = min(a for a in anchor_frets if a > f)
            alpha = (f - left) / (right - left)
            target_hz = clean[si * 32 + f]["modes"][0]["hz"]

            shifted = []
            for a in (left, right):
                anchor_hz = clean[si * 32 + a]["modes"][0]["hz"]
                ratio = target_hz / anchor_hz
                y = base.pitch_shift(anchor_layer[a], ratio)
                buf = np.zeros(N)
                n = min(N, len(y))
                buf[:n] = y[:n]
                pk = float(np.abs(buf).max())
                shifted.append(buf / pk if pk > 0 else buf)

            mix = (1.0 - alpha) * shifted[0] + alpha * shifted[1]
            r_steady = base.rms(base.render_note_raw(clean[si * 32 + f], N)[int(0.4 * SR):int(0.8 * SR)])
            norm_factor = (1.0 - alpha) * anchor_norm[left] + alpha * anchor_norm[right]
            expected_peak = K * RESIDUAL_SCALE * r_steady / NORM_RMS * norm_factor
            layer = mix * expected_peak

            peak = float(np.abs(layer).max())
            scale = peak / 32767.0 if peak > 0 else 1.0
            q = np.round(layer / scale).astype(np.int16) if peak > 0 else np.zeros(N, np.int16)
            chunks.append(q.tobytes())

            v = base.render_note_raw(clean[si * 32 + f], N)
            mix_peak = float(np.abs(v + layer).max())
            e_left, e_right = entries[str(left)], entries[str(right)]
            notes_out[tag][str(f)] = {
                "pos": f"fret{f:02d}",
                "offsetFrames": offset,
                "frames": N,
                "scale": float(f"{scale:.12g}"),
                "source": f"interpolated from {e_left['source']} + {e_right['source']}",
                "donor": bool(e_left["donor"] or e_right["donor"]),
                "sourceF0": round(target_hz, 3),
                "modelF0": round(target_hz, 3),
                "ratio": 1.0,
                "interpolation": {"leftFret": left, "rightFret": right,
                                  "alpha": float(f"{alpha:.6f}")},
                "layerPeak": float(f"{peak:.6g}"),
                "mixPeak": float(f"{mix_peak:.4f}"),
            }
            rows.append((tag, f, left, right, alpha, float(np.abs(mix).max()),
                         peak, expected_peak, mix_peak))
            offset += N

    joined = b"".join(chunks)
    meta["notes"] = notes_out
    meta["coverage"] = ("128 positions: 44 measured anchors plus 84 interpolated "
                        "from adjacent anchors on the same string")
    meta["residualsSha256"] = hashlib.sha256(joined).hexdigest()
    with open(OUT_BIN, "wb") as fh:
        fh.write(joined)
    with open(OUT_JSON, "w") as fh:
        json.dump(meta, fh, indent=2, ensure_ascii=False)

    print(f"wrote {OUT_BIN} ({len(joined) / 1024 / 1024:.1f} MB, 128 layers)")
    print(f"wrote {OUT_JSON} ({sum(len(v) for v in notes_out.values())} entries)")
    print("tag fret  L   R  alpha  mixPeak  layerPeak  expected   mixPeakTotal")
    for r in rows[:12]:
        print(f"{r[0]}  {r[1]:2d}  {r[2]:2d}  {r[3]:2d}  {r[4]:.2f}   {r[5]:.3f}    "
              f"{r[6]:.4f}    {r[7]:.4f}    {r[8]:.3f}")
    print("...")
    print("min/max mixed unit peak:", min(r[5] for r in rows), max(r[5] for r in rows))
    print("min/max total mix peak:", min(r[8] for r in rows), max(r[8] for r in rows))


if __name__ == "__main__":
    main()
