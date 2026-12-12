#!/usr/bin/env python3
"""flick_lab: reference prototype of the TV-mode flick detector, plus a T2 evaluation harness.

Stdlib only. It replays Joy-Con traces (tools/joycon_probe JSONL v1) and reports how often the
detector agrees with the labels:
  * prompted sessions (flicks_*, stream_*): labels come from the probe's prompts;
  * a local song session (test/fixtures/local/, NOT committed): labels come from a Beat Saber map.
    The recording is aligned to the map's note times automatically.

The GDScript implementation (Phase 3/4) must reproduce this algorithm. Its tests replay the same
fixtures and must reach at least the baselines printed here.

Algorithm (findings from the 12 Dec 2026 recordings; see docs/TV_MODE_PLAN.md §1b):
  1. Attitude: integrate the gyro (rad/s, device frame) into a device->world quaternion. World
     axes: +Y up, +Z toward the player, +X right. Tilt is corrected toward the accelerometer's
     gravity whenever the controller is nearly still. The initial yaw puts device +Z (SDL: "toward
     the player") on world +Z.
  2. Swipe direction comes from the WORLD angular velocity w, with a virtual saber pointing
     forward out of the fist (toward the screen): tip velocity = w x (0,0,-1) = (-w.y, w.x).
     Rotating about the vertical axis means left/right, and about the horizontal right axis means
     up/down. This doesn't care how the Joy-Con is rolled in the hand, because the gyro measures the
     real rotation in the world frame.
  3. Yaw drift (from saturation at about 2000 deg/s and sample loss) is corrected per flick: the
     horizontal rotation axis of up/down-ish flicks should line up with world X. Its mod-180
     deviation is fed back with gain ~0.3.
  4. Flick = |w| rises above ON (6 rad/s) and falls below OFF (3 rad/s). Direction = |w|-weighted
     mean swipe over the samples at or above 50 % of the peak. Time = the peak sample.
"""
from __future__ import annotations

import argparse
import bisect
import glob
import json
import math
import os
import statistics as st
import sys

# ----------------------------------------------------------------------------- vector maths

def add(a, b): return [a[0] + b[0], a[1] + b[1], a[2] + b[2]]
def mul(a, s): return [a[0] * s, a[1] * s, a[2] * s]
def dot(a, b): return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
def cross(a, b): return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
def norm(a): return math.sqrt(dot(a, a))


def unit(a):
    n = norm(a)
    return [a[0] / n, a[1] / n, a[2] / n] if n > 1e-12 else [0.0, 0.0, 0.0]


def qmul(a, b):
    w1, x1, y1, z1 = a
    w2, x2, y2, z2 = b
    return [w1 * w2 - x1 * x2 - y1 * y2 - z1 * z2, w1 * x2 + x1 * w2 + y1 * z2 - z1 * y2,
            w1 * y2 - x1 * z2 + y1 * w2 + z1 * x2, w1 * z2 + x1 * y2 - y1 * x2 + z1 * w2]


def qnorm(q):
    n = math.sqrt(sum(c * c for c in q))
    return [c / n for c in q]


def qrot(q, v):
    u = q[1:]
    t = mul(cross(u, v), 2.0)
    return add(add(v, mul(t, q[0])), cross(u, t))


def qaxis(ax, ang):
    n = norm(ax)
    if n < 1e-12:
        return [1.0, 0.0, 0.0, 0.0]
    s = math.sin(ang / 2) / n
    return [math.cos(ang / 2), ax[0] * s, ax[1] * s, ax[2] * s]


def qbetween(a, b):
    a, b = unit(a), unit(b)
    d = dot(a, b)
    if d < -0.99999:
        return qaxis(cross(a, [1, 0, 0]) if abs(a[0]) < 0.9 else cross(a, [0, 1, 0]), math.pi)
    return qnorm([1 + d] + cross(a, b))


# ----------------------------------------------------------------------------- traces

S2 = 1 / math.sqrt(2)
DIRV = {0: (0, 1), 1: (0, -1), 2: (-1, 0), 3: (1, 0), 4: (-S2, S2), 5: (S2, S2), 6: (-S2, -S2), 7: (S2, -S2)}
NAMES = ["up", "down", "left", "right", "up_left", "up_right", "down_left", "down_right", "any"]


def load_trace(path):
    header, samples, events = {}, {}, []
    with open(path, encoding="utf-8") as f:
        for line in f:
            d = json.loads(line)
            t = d.get("type")
            if t == "header":
                header = d
            elif t == "s":
                samples.setdefault(int(d["d"]), []).append(d)
            elif t == "ev":
                events.append(d)
    for k in samples:
        samples[k] = sensor_stream(samples[k])
    return header, samples, events


def sensor_stream(rows):
    """Keep only rows where the sensor values changed (buttons/axes also produce rows)."""
    out, prev = [], None
    for x in sorted(rows, key=lambda r: r["t"]):
        key = (tuple(x["g"]), tuple(x["a"]))
        if key != prev:
            out.append(x)
            prev = key
    return out


def device_for_hand(header, hand):
    for d in header.get("devices", []):
        if d.get("hand") == hand and d.get("motion"):
            return int(d["id"])
    return None


def gap_stats(stream):
    dts = [(b["t"] - a["t"]) / 1000 for a, b in zip(stream, stream[1:])]
    if not dts:
        return {}
    dur = (stream[-1]["t"] - stream[0]["t"]) / 1e6
    return {"rate_hz": round((len(stream) - 1) / dur, 1), "gaps_over_50ms": sum(d > 50 for d in dts),
            "max_gap_ms": round(max(dts))}


# ----------------------------------------------------------------------------- detector

class FlickDetector:
    def __init__(self, a_still, on=6.0, off=3.0, refractory_us=60_000, tilt_gain=0.2, yaw_gain=0.3,
                 min_horizontal=0.6):
        q1 = qbetween(unit(mul(a_still, -1)), [0, 1, 0])  # accel is the gravity vector (points down)
        f = qrot(q1, [0, 0, 1])
        yaw = math.atan2(f[0], f[2]) if math.hypot(f[0], f[2]) > 1e-3 else 0.0
        self.q = qnorm(qmul(qaxis([0, 1, 0], -yaw), q1))
        self.on, self.off, self.refr = on, off, refractory_us
        self.tilt_gain, self.yaw_gain, self.min_h = tilt_gain, yaw_gain, min_horizontal
        self.t = None
        self.cur = None
        self.last_end = -10 ** 15
        self.flicks = []

    def step(self, t, g, a):
        dt = 0.0 if self.t is None else (t - self.t) / 1e6
        self.t = t
        m = norm(g)
        if dt > 0:
            self.q = qnorm(qmul(self.q, qaxis(g, m * dt)))
        an = norm(a)
        if abs(an - 9.81) < 1.5 and m < 3.0:  # nearly still: nudge tilt toward gravity
            c = qbetween(qrot(self.q, mul(a, 1 / an)), [0, -1, 0])
            ang = 2 * math.acos(min(1.0, abs(c[0])))
            if ang > 1e-6:
                ax = unit(c[1:])
                if c[0] < 0:
                    ax = mul(ax, -1)
                self.q = qnorm(qmul(qaxis(ax, ang * self.tilt_gain), self.q))
        w = qrot(self.q, g)
        s = (t, m, (-w[1], w[0]), w)
        if self.cur is None:
            if m > self.on and t - self.last_end > self.refr:
                self.cur = [s]
        else:
            self.cur.append(s)
            if m < self.off:
                self._emit()
                self.last_end = t
                self.cur = None

    def _emit(self):
        cur = self.cur or []
        pk = max(cur, key=lambda s: s[1])
        sel = [s for s in cur if s[1] >= 0.5 * pk[1]]
        dx = sum(s[2][0] * s[1] for s in sel)
        dy = sum(s[2][1] * s[1] for s in sel)
        self.flicks.append({"t": pk[0], "peak": pk[1], "dir": (dx, dy), "dur": cur[-1][0] - cur[0][0]})
        hx = sum(s[3][0] * s[1] for s in sel)
        hy = sum(s[3][1] * s[1] for s in sel)
        hz = sum(s[3][2] * s[1] for s in sel)
        tot = math.sqrt(hx * hx + hy * hy + hz * hz)
        if self.yaw_gain > 0 and tot > 0 and math.hypot(hx, hz) / tot > self.min_h:
            alpha = math.atan2(hz, hx)
            delta = 0.5 * math.atan2(math.sin(2 * alpha), math.cos(2 * alpha))
            self.q = qnorm(qmul(qaxis([0, 1, 0], delta * self.yaw_gain), self.q))


def first_still_accel(stream):
    quiet = [x for x in stream[:300] if norm(x["g"]) < 0.4] or stream[:10]
    return [st.fmean(c) for c in zip(*[x["a"] for x in quiet])]


def run_detector(stream, **kw):
    d = FlickDetector(first_still_accel(stream), **kw)
    for x in stream:
        d.step(x["t"], x["g"], x["a"])
    return d.flicks


def angle_error(vec, cut_dir):
    if cut_dir == 8:
        return 0.0
    a = math.degrees(math.atan2(vec[1], vec[0]))
    w = DIRV[cut_dir]
    return (a - math.degrees(math.atan2(w[1], w[0])) + 180) % 360 - 180


def judge(flicks, targets, window=(-0.15, 0.35), tol_deg=45.0):
    """Judge semantics from the plan (§2.4): a target is hit if ANY unused flick inside its window
    matches the direction. Wrong-direction flicks aren't penalised on their own."""
    used, hits, wrong, miss, lags = set(), 0, 0, 0, []
    ts = [f["t"] for f in flicks]
    for t_us, cut in targets:
        lo = bisect.bisect_left(ts, t_us + window[0] * 1e6)
        cands = [i for i in range(lo, len(flicks)) if flicks[i]["t"] <= t_us + window[1] * 1e6 and i not in used]
        if not cands:
            miss += 1
            continue
        good = next((i for i in cands if abs(angle_error(flicks[i]["dir"], cut)) <= tol_deg), None)
        if good is None:
            wrong += 1
        else:
            hits += 1
            used.add(good)
            lags.append((flicks[good]["t"] - t_us) / 1000)
    return {"targets": len(targets), "hit": hits, "wrong_dir": wrong, "no_flick": miss,
            "lag_ms_median": round(st.median(lags)) if lags else None}


# ----------------------------------------------------------------------------- song maps

def load_map(map_dir, difficulty_file):
    info = json.load(open(os.path.join(map_dir, "info.dat")))
    bpm = float(info["_beatsPerMinute"])
    notes = json.load(open(os.path.join(map_dir, difficulty_file)))["_notes"]
    return bpm, [n for n in notes if n["_type"] in (0, 1)]


def swing_groups(notes_one_hand):
    """Notes of one colour that form one swing: same beat (stack), or <= 1/4 beat apart with compatible
    directions (sliders, curved swings). The plan judges only the centremost note of a group; the
    others are cut along with it."""
    ns = sorted(notes_one_hand, key=lambda n: n["_time"])
    if not ns:
        return []
    groups, cur = [], [ns[0]]
    for a, b in zip(ns, ns[1:]):
        gap = b["_time"] - a["_time"]
        ca, cb = a["_cutDirection"], b["_cutDirection"]
        compat = ca == 8 or cb == 8 or (DIRV[ca][0] * DIRV[cb][0] + DIRV[ca][1] * DIRV[cb][1]) > 0.69
        if gap < 1e-6 or (gap <= 0.25 + 1e-6 and compat):
            cur.append(b)
        else:
            groups.append(cur)
            cur = [b]
    groups.append(cur)
    return groups


def centremost(group):
    if len(group) == 1:
        return group[0]
    if group[-1]["_time"] - group[0]["_time"] < 1e-6:  # stack: closest to the grid centre
        return min(group, key=lambda n: (n["_lineIndex"] - 1.5) ** 2 + (n["_lineLayer"] - 1) ** 2)
    mid = (group[0]["_time"] + group[-1]["_time"]) / 2
    return min(group, key=lambda n: abs(n["_time"] - mid))


def align_offset(note_times_s, flick_times_s, tol=0.12, search_s=30.0):
    """Recording time = map time + offset. Brute-force search, 10 ms steps."""
    best = (0, 0.0)
    base = flick_times_s[0] - note_times_s[0]
    off = base - search_s
    while off < base + search_s:
        c = 0
        for t in note_times_s:
            i = bisect.bisect_left(flick_times_s, t + off - tol)
            if i < len(flick_times_s) and flick_times_s[i] <= t + off + tol:
                c += 1
        if c > best[0]:
            best = (c, off)
        off += 0.01
    return best


# ----------------------------------------------------------------------------- evaluation

def eval_prompted(path, **kw):
    header, samples, events = load_trace(path)
    prompts = [e for e in events if e.get("kind") == "prompt"]
    hand = prompts[0].get("hand") if prompts else None
    dev = device_for_hand(header, hand)
    if dev is None or dev not in samples:
        return None
    flicks = run_detector(samples[dev], **kw)
    r = judge(flicks, [(int(p["target"]), int(p["dir"])) for p in prompts])
    r.update({"file": os.path.basename(path), "hand": hand, "flicks": len(flicks)})
    r.update(gap_stats(samples[dev]))
    return r


def eval_song(path, map_dir, hand="R", difficulty=None, **kw):
    header, samples, events = load_trace(path)
    dev = device_for_hand(header, hand)
    flicks = run_detector(samples[dev], **kw)
    ft = [f["t"] / 1e6 for f in flicks]
    colour = 1 if hand == "R" else 0
    diffs = [difficulty] if difficulty else sorted(f for f in os.listdir(map_dir) if f.endswith(".dat") and f != "info.dat")
    best = None
    for dfile in diffs:
        bpm, notes = load_map(map_dir, dfile)
        groups = swing_groups([n for n in notes if n["_type"] == colour])
        reps = [centremost(g) for g in groups]
        times = [n["_time"] * 60 / bpm for n in reps]
        score, off = align_offset(times, ft)
        if best is None or score / max(1, len(times)) > best[0]:
            best = (score / max(1, len(times)), dfile, off, reps, bpm, groups)
    assert best is not None
    _, dfile, off, reps, bpm, groups = best
    targets = [(int((n["_time"] * 60 / bpm + off) * 1e6), int(n["_cutDirection"])) for n in reps]
    r = judge(flicks, targets, window=(-0.15, 0.15))
    r.update({"file": os.path.basename(path), "hand": hand, "difficulty": dfile, "offset_s": round(off, 2),
              "flicks": len(flicks), "multi_note_swings": sum(len(g) > 1 for g in groups)})
    r.update(gap_stats(samples[dev]))
    return r


# Regression floors for the right Joy-Con traces (12 Dec 2026 fixtures). Left-hand traces are
# reported but not gated: their radio link dropped most samples (see the plan, §1b).
BASELINES = {
    "flicks_R": 0.95,  # >= 38/40 prompted single slashes
    "stream_R": 0.75,  # >= 24/32 (the probe's old count-in made the first beats messy)
    "song_R": 0.60,    # hit rate over all right-hand swings in the local song session
}


def main(argv=None):
    root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--fixtures", default=os.path.join(root, "test", "fixtures", "joycon"))
    ap.add_argument("--local", default=os.path.join(root, "test", "fixtures", "local"),
                    help="uncommitted song session + map (skipped if absent)")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args(argv)
    results, failed = [], []
    for path in sorted(glob.glob(os.path.join(a.fixtures, "*.jsonl"))):
        name = os.path.basename(path)
        if "flicks_" not in name and "stream_" not in name:
            continue
        r = eval_prompted(path)
        if r is None:
            continue
        key = ("flicks_" if "flicks_" in name else "stream_") + r["hand"]
        floor = BASELINES.get(key)
        rate = r["hit"] / r["targets"]
        r["gate"] = None if floor is None else ("pass" if rate >= floor else "FAIL")
        if r["gate"] == "FAIL":
            failed.append(name)
        results.append(r)
    song_traces = sorted(glob.glob(os.path.join(a.local, "*free*.jsonl")))
    map_dirs = [d for d in glob.glob(os.path.join(a.local, "*")) if os.path.isfile(os.path.join(d, "info.dat"))]
    if song_traces and map_dirs:
        r = eval_song(song_traces[0], map_dirs[0], "R")
        rate = r["hit"] / r["targets"]
        r["gate"] = "pass" if rate >= BASELINES["song_R"] else "FAIL"
        if r["gate"] == "FAIL":
            failed.append(r["file"])
        results.append(r)
    else:
        results.append({"file": "(local song session)", "gate": "skipped: put the recording and the map folder in " + a.local})
    if a.json:
        print(json.dumps(results, indent=1))
    else:
        for r in results:
            print(json.dumps(r))
    print("flick_lab:", "FAIL " + ", ".join(failed) if failed else "PASS")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
