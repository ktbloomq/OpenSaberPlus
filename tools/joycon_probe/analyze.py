#!/usr/bin/env python3
"""Analyse Joy-Con probe traces (JSONL, format v1). Standard library only.

    python3 analyze.py recordings/*.jsonl            human-readable report
    python3 analyze.py --json recordings/x.jsonl     machine-readable
    python3 analyze.py --expect-synthetic selftest.jsonl   CI check of the probe's synthetic trace

For prompted flick sessions it reports, per direction, the mean gyro "signature" around the
peak (which gyro axis and sign each flick direction produces). It also reports peak timing
relative to the click, and a leave-one-out nearest-centroid accuracy, which is a first
estimate of how separable the 8 directions are. These numbers set the Phase 3/4 axis mapping
and thresholds.
"""
from __future__ import annotations

import argparse
import json
import math
import statistics as st
import sys
from collections import defaultdict

DIR_NAMES = ["up", "down", "left", "right", "up_left", "up_right", "down_left", "down_right", "any"]
WINDOW_US = 500_000
FLICK_THRESHOLD = 3.0  # rad/s, used only to count spurious peaks outside prompt windows


def norm(v):
    return math.sqrt(sum(c * c for c in v))


def unit(v):
    n = norm(v)
    return [c / n for c in v] if n > 1e-9 else [0.0, 0.0, 0.0]


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def load(path):
    header, summary, samples, events, errors = {}, {}, defaultdict(list), [], 0
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                d = json.loads(line)
            except json.JSONDecodeError:
                errors += 1
                continue
            t = d.get("type")
            if t == "header":
                header = d
            elif t == "s":
                samples[int(d["d"])].append(d)
            elif t == "ev":
                events.append(d)
            elif t == "summary":
                summary = d
            else:
                errors += 1
    for s in samples.values():
        s.sort(key=lambda x: x["t"])
    return header, summary, dict(samples), events, errors


def sensor_stream(samples):
    """Keep only lines where the sensor values changed. Button-only changes are also logged as lines."""
    out, prev = [], None
    for s in samples:
        key = (tuple(s["g"]), tuple(s["a"]))
        if key != prev:
            out.append(s)
            prev = key
    return out


def device_stats(stream):
    if len(stream) < 2:
        return {"samples": len(stream)}
    dts = [(b["t"] - a["t"]) / 1000.0 for a, b in zip(stream, stream[1:])]
    dur = (stream[-1]["t"] - stream[0]["t"]) / 1e6
    return {
        "samples": len(stream),
        "duration_s": round(dur, 3),
        "rate_hz": round((len(stream) - 1) / dur, 1) if dur > 0 else None,
        "dt_ms_median": round(st.median(dts), 2),
        "dt_ms_p95": round(sorted(dts)[int(0.95 * (len(dts) - 1))], 2),
        "dt_ms_max": round(max(dts), 2),
        "gyro_peak_rad_s": round(max(norm(s["g"]) for s in stream), 3),
    }


def still_stats(stream):
    """Gyro bias and integrated drift. Meaningful for the 'still' session."""
    if len(stream) < 20:
        return None
    g = [s["g"] for s in stream]
    mean = [st.fmean(c) for c in zip(*g)]
    sd = [st.pstdev(c) for c in zip(*g)]
    half = len(stream) // 2
    bias = [st.fmean(c) for c in zip(*g[:half])]
    ang_raw = [0.0, 0.0, 0.0]
    ang_corr = [0.0, 0.0, 0.0]
    for a, b in zip(stream[half:], stream[half + 1:]):
        dt = (b["t"] - a["t"]) / 1e6
        for i in range(3):
            ang_raw[i] += a["g"][i] * dt
            ang_corr[i] += (a["g"][i] - bias[i]) * dt
    secs = (stream[-1]["t"] - stream[half]["t"]) / 1e6
    per_min = 60.0 / secs if secs > 0 else 0.0
    deg = 180.0 / math.pi
    acc = [s["a"] for s in stream]
    return {
        "gyro_mean_deg_s": [round(c * deg, 3) for c in mean],
        "gyro_sd_deg_s": [round(c * deg, 3) for c in sd],
        "drift_raw_deg_per_min": round(norm(ang_raw) * deg * per_min, 2),
        "drift_bias_corrected_deg_per_min": round(norm(ang_corr) * deg * per_min, 2),
        "accel_mean": [round(st.fmean(c), 3) for c in zip(*acc)],
        "accel_norm": round(norm([st.fmean(c) for c in zip(*acc)]), 3),
    }


def analyse_prompts(header, streams, events):
    hand_dev = {}
    for d in header.get("devices", []):
        if d.get("hand") in ("L", "R"):
            hand_dev.setdefault(d["hand"], int(d["id"]))
    prompts = [e for e in events if e.get("kind") == "prompt"]
    if not prompts:
        return None
    results = []
    for p in prompts:
        target = int(p["target"])
        dev = hand_dev.get(p.get("hand"))
        candidates = [dev] if dev is not None and dev in streams else list(streams.keys())
        best = None
        for d in candidates:
            win = [s for s in streams[d] if abs(s["t"] - target) <= WINDOW_US]
            if not win:
                continue
            pk = max(win, key=lambda s: norm(s["g"]))
            if best is None or norm(pk["g"]) > norm(best[1]["g"]):
                best = (d, pk, win)
        if best is None:
            results.append({"dir": p["dir"], "hand": p.get("hand"), "found": False})
            continue
        d, pk, win = best
        peak = norm(pk["g"])
        strong = [s["g"] for s in win if norm(s["g"]) >= 0.5 * peak and abs(s["t"] - pk["t"]) <= 150_000]
        sig = unit([sum(c) for c in zip(*strong)]) if strong else unit(pk["g"])
        results.append({
            "dir": int(p["dir"]), "hand": p.get("hand"), "device": d, "found": True,
            "peak_rad_s": round(peak, 3), "offset_ms": round((pk["t"] - target) / 1000.0, 1),
            "signature": [round(c, 3) for c in sig], "n_strong": len(strong),
        })
    found = [r for r in results if r["found"]]
    by_dir = defaultdict(list)
    for r in found:
        by_dir[r["dir"]].append(r)
    per_dir = {}
    centroids = {}
    for dct, rs in sorted(by_dir.items()):
        c = unit([sum(c) for c in zip(*[r["signature"] for r in rs])])
        centroids[dct] = c
        per_dir[DIR_NAMES[dct]] = {
            "n": len(rs),
            "signature_mean": [round(x, 3) for x in c],
            "consistency_mean_cos": round(st.fmean(dot(r["signature"], c) for r in rs), 3),
            "peak_rad_s_median": round(st.median(r["peak_rad_s"] for r in rs), 2),
            "offset_ms_median": round(st.median(r["offset_ms"] for r in rs), 1),
        }
    # Leave-one-out nearest-centroid classification on the signatures.
    correct = total = 0
    for r in found:
        cents = {}
        for dct, rs in by_dir.items():
            others = [x["signature"] for x in rs if x is not r]
            if others:
                cents[dct] = unit([sum(c) for c in zip(*others)])
        if len(cents) < 2:
            continue
        pred = max(cents, key=lambda k: dot(cents[k], r["signature"]))
        total += 1
        correct += int(pred == r["dir"])
    offsets = [r["offset_ms"] for r in found]
    return {
        "prompts": len(prompts),
        "found": len(found),
        "offset_ms_median": round(st.median(offsets), 1) if offsets else None,
        "offset_ms_iqr": round(st.quantiles(offsets, n=4)[2] - st.quantiles(offsets, n=4)[0], 1) if len(offsets) >= 4 else None,
        "loo_accuracy": round(correct / total, 3) if total else None,
        "per_direction": per_dir,
        "items": results,
    }


def spurious_peaks(streams, events):
    targets = [int(e["target"]) for e in events if e.get("kind") == "prompt"]
    count = 0
    for stream in streams.values():
        above = False
        for s in stream:
            m = norm(s["g"])
            if m > FLICK_THRESHOLD and not above:
                above = True
                if not any(abs(s["t"] - t) <= WINDOW_US for t in targets):
                    count += 1
            elif m < FLICK_THRESHOLD * 0.5:
                above = False
    return count


def analyse(path):
    header, summary, samples, events, errors = load(path)
    streams = {d: sensor_stream(s) for d, s in samples.items()}
    report = {
        "file": path,
        "session": header.get("session"),
        "godot": header.get("godot"),
        "sdl_hints": header.get("sdl_hints"),
        "parse_errors": errors,
        "devices": {},
    }
    names = {int(d["id"]): d for d in header.get("devices", []) if "id" in d}
    for d, stream in streams.items():
        info = names.get(d, {})
        entry = {"name": info.get("name"), "hand": info.get("hand"), "motion": info.get("motion")}
        entry.update(device_stats(stream))
        if header.get("session") in ("still", "grip", "rest", "ready_stance"):
            # Only the window after the start beep counts (the count-in is for getting into position).
            starts = [int(e["t"]) for e in events if e.get("kind") == "hold_start"]
            entry["still"] = still_stats([s for s in stream if not starts or s["t"] >= starts[0]])
        report["devices"][str(d)] = entry
    pr = analyse_prompts(header, streams, events)
    if pr:
        report["prompts"] = pr
        report["spurious_peaks_outside_prompts"] = spurious_peaks(streams, events)
    report["late_prompt_usec_max"] = max([int(e.get("late_usec", 0)) for e in events if e.get("kind") == "prompt"], default=0)
    return report


def print_human(r):
    print(f"# {r['file']}")
    print(f"session={r['session']} godot={r['godot']} hints={r['sdl_hints']} parse_errors={r['parse_errors']}")
    for d, e in r["devices"].items():
        print(f"  dev {d}: {e.get('name')} hand={e.get('hand')} motion={e.get('motion')} "
              f"rate={e.get('rate_hz')} Hz dt median/p95/max={e.get('dt_ms_median')}/{e.get('dt_ms_p95')}/{e.get('dt_ms_max')} ms "
              f"peak={e.get('gyro_peak_rad_s')} rad/s")
        if e.get("still"):
            s = e["still"]
            print(f"     still: bias {s['gyro_mean_deg_s']} deg/s sd {s['gyro_sd_deg_s']}  drift raw {s['drift_raw_deg_per_min']} "
                  f"-> bias-corrected {s['drift_bias_corrected_deg_per_min']} deg/min  accel {s['accel_mean']} |a|={s['accel_norm']}")
    p = r.get("prompts")
    if p:
        print(f"  prompts: {p['found']}/{p['prompts']} found, peak offset median {p['offset_ms_median']} ms (IQR {p['offset_ms_iqr']}), "
              f"LOO direction accuracy {p['loo_accuracy']}, spurious peaks {r.get('spurious_peaks_outside_prompts')}")
        for name, v in p["per_direction"].items():
            print(f"     {name:10s} n={v['n']:2d} sig={v['signature_mean']} cos={v['consistency_mean_cos']} "
                  f"peak={v['peak_rad_s_median']} rad/s offset={v['offset_ms_median']} ms")


def expect_synthetic(r):
    """Checks the probe's synthetic self-test trace. Its axis mapping is fixed in probe.gd _self_test()."""
    want = {"down": [1, 0, 0], "up": [-1, 0, 0], "left": [0, 0, 1], "right": [0, 0, -1]}
    ok = True

    def check(cond, msg):
        nonlocal ok
        print(f"  [{'ok' if cond else 'FAIL'}] {msg}")
        ok = ok and cond

    check(r["parse_errors"] == 0, "no parse errors")
    dev = r["devices"].get("0", {})
    rate = dev.get("rate_hz")
    check(rate is not None and abs(rate - 200.0) < 1.0, f"rate {rate} Hz ~ 200")
    p = r.get("prompts") or {}
    check(p.get("found") == 5 and p.get("prompts") == 5, "5/5 prompts found")
    off = p.get("offset_ms_median")
    check(off is not None and abs(off) <= 5.0, f"peak offset {off} ms ~ 0")
    for name, vec in want.items():
        sig = (p.get("per_direction") or {}).get(name, {}).get("signature_mean")
        check(sig is not None and dot(sig, vec) > 0.99, f"{name} signature {sig}")
    check(r.get("spurious_peaks_outside_prompts") == 0, "no spurious peaks")
    print(f"analyze.py synthetic: {'PASS' if ok else 'FAIL'}")
    return ok


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("files", nargs="+")
    ap.add_argument("--json", action="store_true", help="print JSON instead of text")
    ap.add_argument("--items", action="store_true", help="include per-prompt items in JSON")
    ap.add_argument("--expect-synthetic", action="store_true")
    a = ap.parse_args(argv)
    ok = True
    reports = []
    for f in a.files:
        r = analyse(f)
        if a.expect_synthetic:
            ok = expect_synthetic(r) and ok
        elif a.json:
            if not a.items and r.get("prompts"):
                r["prompts"].pop("items", None)
            reports.append(r)
        else:
            print_human(r)
    if a.json:
        print(json.dumps(reports if len(reports) != 1 else reports[0], indent=1))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
