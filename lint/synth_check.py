# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""Synthesis check of Open1553 with GHDL: elaborates and synthesises o1553_codec, o1553_rt, o1553_bc, o1553_bm and
o1553_host at the ends of the clock range and at the nominal clock with every synchroniser length (o1553_rt, o1553_bc
and o1553_bm also at both ends of their memory latency, o1553_bc with and without the open profile, o1553_host at both ends of its memory latency
and with the scrub pacer), o1553_dbt at 16, 20, 100 and 400 MHz and at both ends of its memory latency, o1553_core in the same ranges without and with the BC (IncludeBc_g, also with the open
profile), with the BM (IncludeBm_g, alone and with the BC), with DB-1 (IncludeDbt_g, alone, with the BC and with the BM),
and checks that clock frequencies outside the rule CD-CF-01 and a scrub period below 1 ms stop with the message of the
core, and that the core with the BM and DB-1 below 20 MHz gives its warning and from 20 MHz none (CORE-DB-07).

Usage: python lint/synth_check.py [-j N]
Uses the libraries compiled by the regression runner (run `python run.py --compile` first). The real generics ClkFreq_g
and ScrubPeriod_g are set through the wrappers lint/<top>_synth.vhd (integer Hz and us), since GHDL cannot override a
real generic. The netlists go to vunit_out/synth_check. Exit code 0 when every configuration synthesises without error
and without inferred latch, every configuration outside the rules fails with its message, and every configuration
with an expected warning synthesises with it. This is a technology-independent check
of synthesizability; resources and timing need the FPGA tools.
"""

import argparse
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIBS = ROOT / "vunit_out" / "ghdl" / "libraries"
OUT = ROOT / "vunit_out" / "synth_check"
CLK_MSG = "ClkFreq_g must be an integer multiple of 2 MHz from 16 MHz to 400 MHz"
DBT_CLK_MSG = "with IncludeBm_g and IncludeDbt_g the clock frequency is at least 20 MHz"
SCRUB_MSG = "ScrubPeriod_g must be 0.0 or at least 1.0e-3 s"


def configs():
    """Valid configurations: (top, generics, None); frequencies outside the rule: (top, generics, expected message);
    configurations with a warning: (top, generics, ("warning", expected message))."""
    cfg = [("o1553_codec", {"ClkFreqHz_g": str(f), "SyncStages_g": "2"}, None)
           for f in (16_000_000, 100_000_000, 400_000_000)]
    cfg += [("o1553_codec", {"ClkFreqHz_g": "100000000", "SyncStages_g": str(s)}, None) for s in (3, 4)]
    cfg += [("o1553_codec", {"ClkFreqHz_g": str(f), "SyncStages_g": "2"}, CLK_MSG)
            for f in (15_000_000, 125_000_000, 156_250_000, 402_000_000)]
    cfg += [("o1553_rt", {"ClkFreqHz_g": str(f), "SyncStages_g": "2", "MemLatency_g": "3"}, None)
            for f in (16_000_000, 100_000_000, 400_000_000)]
    cfg += [("o1553_rt", {"ClkFreqHz_g": "100000000", "SyncStages_g": str(s), "MemLatency_g": "3"}, None)
            for s in (3, 4)]
    cfg += [("o1553_rt", {"ClkFreqHz_g": "100000000", "SyncStages_g": "2", "MemLatency_g": str(m)}, None)
            for m in (1, 8)]
    cfg += [("o1553_rt", {"ClkFreqHz_g": "125000000", "SyncStages_g": "2", "MemLatency_g": "3"}, CLK_MSG)]

    def bc(f, sync, lat, allow):
        return {"ClkFreqHz_g": str(f), "SyncStages_g": str(sync), "MemLatency_g": str(lat),
                "AllowOpenProfile_g": "true" if allow else "false"}

    cfg += [("o1553_bc", bc(f, 2, 3, False), None) for f in (16_000_000, 100_000_000, 400_000_000)]
    cfg += [("o1553_bc", bc(100_000_000, s, 3, False), None) for s in (3, 4)]
    cfg += [("o1553_bc", bc(100_000_000, 2, m, False), None) for m in (1, 8)]
    cfg += [("o1553_bc", bc(100_000_000, 2, 3, True), None)]
    cfg += [("o1553_bc", bc(125_000_000, 2, 3, False), CLK_MSG)]

    def bm(f, sync, lat):
        return {"ClkFreqHz_g": str(f), "SyncStages_g": str(sync), "MemLatency_g": str(lat)}

    cfg += [("o1553_bm", bm(f, 2, 3), None) for f in (16_000_000, 100_000_000, 400_000_000)]
    cfg += [("o1553_bm", bm(100_000_000, s, 3), None) for s in (3, 4)]
    cfg += [("o1553_bm", bm(100_000_000, 2, m), None) for m in (1, 8)]
    cfg += [("o1553_bm", bm(125_000_000, 2, 3), CLK_MSG)]

    def dbt(f, lat):
        return {"ClkFreqHz_g": str(f), "MemLatency_g": str(lat)}

    cfg += [("o1553_dbt", dbt(f, 3), None) for f in (16_000_000, 20_000_000, 100_000_000, 400_000_000)]
    cfg += [("o1553_dbt", dbt(f, m), None) for f, m in ((100_000_000, 1), (100_000_000, 8), (16_000_000, 8))]
    cfg += [("o1553_dbt", dbt(125_000_000, 3), CLK_MSG)]

    def host(f, lat, ecc, scrub):
        return {"ClkFreqHz_g": str(f), "RamRdLatency_g": str(lat), "EccPipeline_g": str(ecc),
                "ScrubPeriodUs_g": str(scrub)}

    cfg += [("o1553_host", host(f, 1, 1, 0), None) for f in (16_000_000, 100_000_000, 400_000_000)]
    cfg += [("o1553_host", host(100_000_000, lat, ecc, 0), None) for lat, ecc in ((1, 0), (4, 2))]
    cfg += [("o1553_host", host(100_000_000, 1, 1, 1000), None)]
    cfg += [("o1553_host", host(125_000_000, 1, 1, 0), CLK_MSG)]
    cfg += [("o1553_host", host(100_000_000, 1, 1, 999), SCRUB_MSG)]

    def core(f, sync, lat, ecc, scrub, bc=False, allow=False, bm=False, dbt=False):
        return {"ClkFreqHz_g": str(f), "ScrubPeriodUs_g": str(scrub), "SyncStages_g": str(sync),
                "RamRdLatency_g": str(lat), "EccPipeline_g": str(ecc), "IncludeBc_g": "true" if bc else "false",
                "AllowOpenProfile_g": "true" if allow else "false", "IncludeBm_g": "true" if bm else "false",
                "IncludeDbt_g": "true" if dbt else "false"}

    # Without the BC and the BM (CORE-CF-02), with the BC (CORE-CF-03), with the BM alone and with both (CORE-CF-04)
    for bc, bm in ((False, False), (True, False), (False, True)):
        cfg += [("o1553_core", core(f, 2, 1, 1, 0, bc, bm=bm), None)
                for f in (16_000_000, 100_000_000, 400_000_000)]
        cfg += [("o1553_core", core(100_000_000, 4, 1, 1, 0, bc, bm=bm), None)]
        cfg += [("o1553_core", core(100_000_000, 2, lat, ecc, 0, bc, bm=bm), None)
                for lat, ecc in ((1, 0), (4, 2))]
    cfg += [("o1553_core", core(f, 2, 1, 1, 0, True, bm=True), None) for f in (16_000_000, 400_000_000)]
    cfg += [("o1553_core", core(100_000_000, 2, 4, 2, 0, True, bm=True), None)]
    cfg += [("o1553_core", core(100_000_000, 2, 1, 1, 0, True, True), None)]
    cfg += [("o1553_core", core(100_000_000, 2, 1, 1, 1000), None)]
    # With DB-1 (CORE-CF-05): alone at the ends of the ranges, with the BC, with the BM from 20 MHz, and below 20 MHz
    # beside the BM with the warning of CORE-DB-07
    cfg += [("o1553_core", core(f, 2, 1, 1, 0, dbt=True), None) for f in (16_000_000, 100_000_000, 400_000_000)]
    cfg += [("o1553_core", core(100_000_000, 2, lat, ecc, 0, dbt=True), None) for lat, ecc in ((1, 0), (4, 2))]
    cfg += [("o1553_core", core(100_000_000, 2, 1, 1, 0, True, dbt=True), None)]
    cfg += [("o1553_core", core(f, 2, 1, 1, 0, bm=True, dbt=True), None) for f in (20_000_000, 400_000_000)]
    cfg += [("o1553_core", core(100_000_000, 2, 4, 2, 0, True, bm=True, dbt=True), None)]
    cfg += [("o1553_core", core(16_000_000, 2, 1, 1, 0, bm=True, dbt=True), ("warning", DBT_CLK_MSG))]
    cfg += [("o1553_core", core(125_000_000, 2, 1, 1, 0), CLK_MSG)]
    cfg += [("o1553_core", core(125_000_000, 2, 1, 1, 0, True), CLK_MSG)]
    cfg += [("o1553_core", core(125_000_000, 2, 1, 1, 0, bm=True), CLK_MSG)]
    cfg += [("o1553_core", core(100_000_000, 2, 1, 1, 999), SCRUB_MSG)]
    return cfg


def synth(top, generics, expected):
    name = top + "".join(f"_{k[:-2]}{v}" for k, v in generics.items())
    work = OUT / ("work_" + name)
    work.mkdir(parents=True, exist_ok=True)
    common = ["--std=08", "-frelaxed", f"-P{LIBS / 'olo'}", f"-P{LIBS / 'open1553'}", f"--workdir={work}"]
    res = subprocess.run(["ghdl", "-a", *common, str(ROOT / "lint" / f"{top}_synth.vhd")], capture_output=True,
                         text=True)
    if res.returncode != 0:
        return False, f"{name}: wrapper analysis FAILED", res.stderr.splitlines()[:20]
    cmd = ["ghdl", "--synth", *common, *[f"-g{k}={v}" for k, v in generics.items()], f"{top}_synth"]
    with open(OUT / f"{name}.vhd", "w") as netlist:
        res = subprocess.run(cmd, stdout=netlist, stderr=subprocess.PIPE, text=True)
    log = res.stderr
    warn = None
    if isinstance(expected, tuple):
        warn = expected[1]
        expected = None
    elif expected is None and generics.get("IncludeDbt_g") == "true" and generics.get("IncludeBm_g") == "true":
        # From 20 MHz with the BM and DB-1: no warning (CORE-DB-07)
        if DBT_CLK_MSG in log:
            return False, f"{name}: UNEXPECTED WARNING", [ln for ln in log.splitlines() if DBT_CLK_MSG in ln][:5]
    if expected is not None:
        ok = res.returncode != 0 and expected in log
        return ok, f"{name}: {'rejected' if ok else 'NOT REJECTED as expected'}", [] if ok else log.splitlines()[:20]
    # Inferred latches are reported as "latch" warnings
    latches = [line for line in log.splitlines() if re.search(r"\blatch\b", line, re.IGNORECASE)]
    errors = [line for line in log.splitlines() if "error" in line.lower() or "exception" in line.lower()]
    missing = [f"expected warning missing: {warn}"] if warn is not None and warn not in log else []
    ok = res.returncode == 0 and not latches and not errors and not missing
    tag = "OK with the expected warning" if ok and warn is not None else ("OK" if ok else "FAILED")
    return ok, f"{name}: {tag}", (errors + latches + missing)[:20]


def main():
    parser = argparse.ArgumentParser(description="GHDL synthesis check of Open1553")
    parser.add_argument("-j", type=int, default=1, help="parallel GHDL processes")
    args = parser.parse_args()
    if not LIBS.exists():
        raise SystemExit("compiled libraries not found, run: python run.py --compile")
    OUT.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(max_workers=args.j) as pool:
        results = list(pool.map(lambda c: synth(*c), configs()))
    for ok, line, details in results:
        print(line)
        for detail in details:
            print("  " + detail)
    failed = sum(not ok for ok, _, _ in results)
    print(f"{len(results)} configurations, {failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
