# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""Timing budget of the data block transfer engine DB-1 (o1553_dbt architecture, section 7).

A cycle model of the memory job unit o1553_dbt_mem and of the order in which the protocol control o1553_dbt_rt issues
its jobs, under the load of the memory port that the verification applies (o1553_dbt verification plan, section 2):
in every word time of 40 H cycles the ports of higher priority take the first B cycles (the RT 20; the RT and the BM
at its limit 260), and in the rest DB-1 gets every second cycle (a host access between two of its requests). A read is
answered MemLatency_g cycles after the memory takes it.

A job decided at cycle t has its first request valid at t + 3; a request is valid the cycle after it is set; the job is
done in the cycle of its last response or of its last write taken, and the protocol control decides the next job two
cycles later. A copy holds at most 4 words read and not yet written and writes a word two cycles after its response
at the earliest. Every decision takes a due watch round first; a watch round is due 8H + 2 cycles after the start of
the one before.

For every clock frequency, memory latency and load the model gives, as the worst case over the phase of the load
against the event that starts the path:

- the paths of the table of section 7 (DB-TM-01 to DB-TM-03), in us;
- the evaluation time of a 1024-byte mode 0 block and of a mode 1 block with 2016 words written as zeros (DB-DI-07);
- T_min: the earliest start of the first message of a frame to a data block subaddress or to the mode 1 subaddress,
  after the end of the frame synchronization message, at which a one-word message to that subaddress is published
  (command, data word, a response time of 4 us, status word: 64 us after its start) only after the sequence lock of
  the segment that DB-1 copies there; not less than the shortest intermessage gap of 4 us.

The path from the frame synchronization starts with the longer of a watch round and a copy chunk of lower priority in
progress, the DTD not read yet and one mode 1 transmit selection.

python tools/dbt_budget.py            the tables of section 7 and of the user guide (integration constraints)
python tools/dbt_budget.py --serial   the same for jobs of one read each and watch rounds during the evaluation, the
                                      design before the listed reads (verification report, findings)
"""

import argparse
import math

FDEPTH = 4
CHUNK = 8
SEGS = 16
MSG_PUBLISH_US = 64.0
GAP_US = 4.0


class Port:
    """The memory port of DB-1: in each word time busy for the first `busy` cycles, then every second cycle free."""

    def __init__(self, f_mhz, busy, phase):
        self.w = 20 * f_mhz
        self.busy = busy
        self.phase = phase

    def ready(self, c):
        x = (c + self.phase) % self.w
        return x >= self.busy and (x - self.busy) % 2 == 1


def job(port, lat, t, kind, n=1):
    """A job decided at cycle t; returns the cycle at which the next job is decided. kind: 'read' (n listed reads),
    'lock' (a sequence-locked read of n listed reads whose reads after the first, the status word, wait for its
    response: their addresses lie in the buffer it names), 'copy' (n words read and written), 'write' (n words), 'ctrl'
    (a control word read and written)."""
    r = {"req": False, "wr": False, "rdk": 0, "wrk": 0, "wrdone": 0, "infl": 0, "fcnt": 0, "rsp": 0}
    rsp_at = []
    c = t + 2
    while True:
        v = dict(r)
        if r["req"] and port.ready(c):
            v["req"] = False
            if r["wr"]:
                v["wrdone"] += 1
            else:
                rsp_at.append(c + lat)
        rsp = bool(rsp_at) and rsp_at[0] == c
        if rsp:
            rsp_at.pop(0)
        if kind == "copy":
            if not v["req"] and r["fcnt"] > 0:
                v.update(req=True, wr=True, wrk=r["wrk"] + 1, fcnt=r["fcnt"] - 1)
            if rsp:
                v["fcnt"] += 1
                v["infl"] -= 1
            if not v["req"] and r["rdk"] < n and r["infl"] + r["fcnt"] < FDEPTH:
                v.update(req=True, wr=False, rdk=r["rdk"] + 1, infl=v["infl"] + 1)
            if v["wrdone"] == n:
                return c + 2
        elif kind in ("read", "lock"):
            # A request of a sequence-locked read after the first is set in the cycle of the first response at the
            # earliest
            dep_ok = kind == "read" or r["rdk"] == 0 or r["rsp"] > 0 or rsp
            if not v["req"] and r["rdk"] < n and dep_ok:
                v.update(req=True, wr=False, rdk=r["rdk"] + 1)
            if rsp:
                v["rsp"] += 1
                if v["rsp"] == n:
                    return c + 2
        elif kind == "write":
            if not v["req"] and r["wrk"] < n:
                v.update(req=True, wr=True, wrk=r["wrk"] + 1)
            if v["wrdone"] == n:
                return c + 2
        else:
            if not v["req"] and r["rdk"] == 0:
                v.update(req=True, wr=False, rdk=1)
            if rsp:
                v["rsp"] = 1
            if not v["req"] and r["rsp"] == 1 and r["wrk"] == 0:
                v.update(req=True, wr=True, wrk=1)
            if v["wrdone"] == 1:
                return c + 2
        r = v
        c += 1


class Engine:
    """The jobs of DB-1 in their order, with the watch rounds of the design."""

    def __init__(self, serial, f_mhz, busy, lat, phase):
        self.serial = serial
        self.port = Port(f_mhz, busy, phase)
        self.lat = lat
        self.watch = 8 * (f_mhz // 2)
        self.next_watch = None

    def run(self, kind, n=1, t=0):
        return job(self.port, self.lat, t, kind, n)

    def reads(self, t, n):
        # n reads: one job each (serial), or jobs of up to 4 listed reads
        if self.serial:
            for _ in range(n):
                t = self.due(t)
                t = self.run("read", 1, t)
            return t
        for k in range(0, n, 4):
            t = self.run("read", min(4, n - k), t)
        return t

    def watch_round(self, t):
        if self.serial:
            for _ in range(4):
                t = self.run("read", 1, t)
            return t
        return self.run("read", 4, t)

    def due(self, t):
        while self.next_watch is not None and t >= self.next_watch:
            start = t
            t = self.watch_round(t)
            self.next_watch = start + self.watch + 2
        return t


def frame_path(serial, f, busy, lat, phase, first, segs=SEGS, fix=0, bench=False):
    """From Rt_FrameSync (cycle 0): the job in progress, a selection, the frame round, the DTD read, the status words
    and the decision, then the copies (the segment on the mode 1 subaddress first), the zero words, the header. bench:
    the case of the testbench (TC-DB-09), without the selection and with the DTD read before."""
    e = Engine(serial, f, busy, lat, phase)
    m = {}
    t = e.watch_round(0) if first == "round" else e.run("copy", CHUNK, 0)
    if not bench:
        t = e.run("ctrl", 1, t)
    # Frame round: the counts of subaddresses 11 to 26, 27, 28 and 1 (no watch round until the decision, unless serial)
    if serial:
        for _ in range(19):
            t = e.run("read", 1, t)
        e.next_watch = t
    else:
        t = e.reads(t, 19)
    m["frame round"] = t
    if not bench:
        # The DTD: status word, its two words in the buffer it names, the count
        t = e.reads(t, 4) if serial else e.run("lock", 4, t)
    t = e.reads(t, segs)
    m["decision"] = t
    if not serial:
        e.next_watch = t
    order = ([segs - 1] if segs else []) + list(range(segs - 1))
    for k in order:
        for _ in range(32 // CHUNK):
            t = e.due(t)
            t = e.run("copy", CHUNK, t)
        t = e.due(t)
        t = e.run("read", 1, t)
        m["lock m1" if k == segs - 1 else f"lock {k}"] = t
    for _ in range(0, fix, CHUNK):
        t = e.due(t)
        t = e.run("write", CHUNK, t)
    m["end"] = e.run("write", 4, t)
    return m


def m1_copy(serial, f, busy, lat, phase):
    """Mode 1 receive copy from the publication of a message (cycle 0): the next watch round at most 8H + 2 cycles
    later, after the chunk of lower priority decided just before it; the copy (status, 4 chunks, count) with two
    selections between its chunks."""
    e = Engine(serial, f, busy, lat, phase)
    t = e.run("copy", CHUNK, e.watch + 1)
    t = e.watch_round(t)
    t = e.run("read", 1, t)
    for i in range(4):
        t = e.run("copy", CHUNK, t)
        if i < 2:
            t = e.run("ctrl", 1, t)
    return e.run("read", 1, t)


def selection(serial, f, busy, lat, phase):
    """Mode 1 transmit selection from the latch of a buffer (cycle 0): the chunk of lower priority decided just before,
    then the control word."""
    e = Engine(serial, f, busy, lat, phase)
    return e.run("ctrl", 1, e.run("copy", CHUNK, -1))


def refill(serial, f, busy, lat, phase):
    """Mode 1 transmit refill from the end of a message (cycle 0): the chunk of lower priority decided just before,
    the 32 words in 4 chunks and a selection between them."""
    e = Engine(serial, f, busy, lat, phase)
    t = e.run("copy", CHUNK, -1)
    for i in range(4):
        t = e.run("copy", CHUNK, t)
        if i == 1:
            t = e.run("ctrl", 1, t)
    return t


def budget(serial, f, busy, lat, phases):
    """Worst case over the phase of the load, in us."""
    ph = [p * 20 * f // phases for p in range(phases)]
    ev = [frame_path(serial, f, busy, lat, p, first) for p in ph for first in ("round", "chunk")]
    fx = [frame_path(serial, f, busy, lat, p, "chunk", segs=0, fix=2016) for p in ph]
    res = {k: max(r[k] for r in ev) / f for k in ("frame round", "decision", "lock m1", "lock 0", "end")}
    res["per segment"] = max((r["end"] - r["lock 0"]) / (SEGS - 1) for r in ev) / f
    res["fix"] = max(r["end"] for r in fx) / f
    res["m1 copy"] = max(m1_copy(serial, f, busy, lat, p) for p in ph) / f
    res["selection"] = max(selection(serial, f, busy, lat, p) for p in ph) / f
    res["refill"] = max(refill(serial, f, busy, lat, p) for p in ph) / f
    res["tmin"] = max(GAP_US, math.ceil(max(res["lock m1"], res["lock 0"]) - MSG_PUBLISH_US))
    return res


def bench_ranges(serial, phases):
    """The case of TC-DB-09 in its timing configurations: a 1024-byte mode 0 block, a watch round in progress at the
    frame synchronization, the DTD read before it; the range over the phase of the load, in us from Rt_FrameSync, of
    the locks of segments 0, 1 and 14 and of the event "block", to set beside the request log of the testbench."""
    print("| Configuration | Lock 0 | Lock 1 | Lock 14 | Event \"block\" |")
    print("| --- | --- | --- | --- | --- |")
    for name, f, busy, lat in (("c16", 16, 20, 3), ("c16_l8", 16, 20, 8), ("c20_bm", 20, 260, 3),
                               ("c20_bm_l8", 20, 260, 8)):
        ev = [frame_path(serial, f, busy, lat, p * 20 * f // phases, "round", bench=True) for p in range(phases)]
        cells = []
        for key in ("lock 0", "lock 1", "lock 14", "end"):
            vals = [r[key] / f for r in ev]
            cells.append(f"{min(vals):.0f} to {max(vals):.0f} us")
        print(f"| `{name}` | " + " | ".join(cells) + " |")


def main():
    parser = argparse.ArgumentParser(description="Timing budget of DB-1 (o1553_dbt architecture, section 7)")
    parser.add_argument("--serial", action="store_true", help="jobs of one read each (verification report)")
    parser.add_argument("--bench", action="store_true", help="the case of TC-DB-09, as a range over the phase")
    parser.add_argument("--phases", type=int, default=40, help="phases of the load (default 40)")
    parser.add_argument("--clock", type=int, help="T_min and the paths for this clock frequency in MHz only")
    parser.add_argument("--latency", type=int, default=7, help="with --clock: MemLatency (default 7)")
    parser.add_argument("--bm", action="store_true", help="with --clock: the BM active at its load limit")
    args = parser.parse_args()
    if args.clock:
        res = budget(args.serial, args.clock, 260 if args.bm else 20, args.latency, args.phases)
        for key, val in res.items():
            print(f"{key}: {val:.0f} us")
        return
    if args.bench:
        bench_ranges(args.serial, args.phases)
        return
    cols = [(16, 20, 3), (16, 20, 8), (20, 260, 3), (20, 260, 8)]
    res = {c: budget(args.serial, c[0], c[1], c[2], args.phases) for c in cols}
    head = ["Path (deadline)"] + [f"{f} MHz{', BM' if b > 20 else ''}, L = {lat}" for f, b, lat in cols]
    rows = [
        ("Mode 1 transmit selection (68 us)", "selection"),
        ("Mode 1 transmit refill (700 us)", "refill"),
        ("Mode 1 receive copy (68 us)", "m1 copy"),
        ("Frame round", "frame round"),
        ("Decision of the frame ended", "decision"),
        ("Lock of the segment on the mode 1 subaddress", "lock m1"),
        ("Lock of segment 0", "lock 0"),
        ("Each further segment", "per segment"),
        ("Evaluation of a 1024-byte mode 0 block", "end"),
        ("Evaluation of a mode 1 block with 2016 zero words", "fix"),
        ("T_min", "tmin"),
    ]
    print("| " + " | ".join(head) + " |")
    print("| " + " | ".join("---" for _ in head) + " |")
    for label, key in rows:
        print(f"| {label} | " + " | ".join(f"{res[c][key]:.0f} us" for c in cols) + " |")
    print()
    print("| Clock, BM | L = 3 | L = 7 | L = 8 |")
    print("| --- | --- | --- | --- |")
    for f in (16, 20):
        for b in (20, 260):
            if f == 16 and b == 260:
                print("| 16 MHz, BM active | not supported (DB-TM-02) | not supported | not supported |")
                continue
            vals = [budget(args.serial, f, b, lat, args.phases)["tmin"] for lat in (3, 7, 8)]
            print(f"| {f} MHz{', BM active' if b > 20 else ''} | " + " | ".join(f"{v:.0f} us" for v in vals) + " |")


if __name__ == "__main__":
    main()
