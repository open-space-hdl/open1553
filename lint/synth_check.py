# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""Synthesis check of Open1553 with GHDL: elaborates and synthesises o1553_codec at the ends of its clock range and
at the nominal clock with every synchroniser length, and checks that clock frequencies outside the rule CD-CF-01 stop
with the message of the core.

Usage: python lint/synth_check.py [-j N]
Uses the libraries compiled by the regression runner (run `python run.py --compile` first). The real generic ClkFreq_g
is set through the wrapper lint/o1553_codec_synth.vhd (integer Hz), since GHDL cannot override a real generic. The
netlists go to vunit_out/synth_check. Exit code 0 when every configuration synthesises without error and without
inferred latch, and every frequency outside the rule fails with its message. This is a technology-independent check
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
WRAPPER = ROOT / "lint" / "o1553_codec_synth.vhd"
CLK_MSG = "ClkFreq_g must be an integer multiple of 2 MHz from 16 MHz to 400 MHz"


def configs():
    """Valid configurations: (generics, None); frequencies outside the rule: (generics, expected message)."""
    cfg = [({"ClkFreqHz_g": str(f), "SyncStages_g": "2"}, None) for f in (16_000_000, 100_000_000, 400_000_000)]
    cfg += [({"ClkFreqHz_g": "100000000", "SyncStages_g": str(s)}, None) for s in (3, 4)]
    cfg += [({"ClkFreqHz_g": str(f), "SyncStages_g": "2"}, CLK_MSG)
            for f in (15_000_000, 125_000_000, 156_250_000, 402_000_000)]
    return cfg


def synth(generics, expected):
    work = OUT / ("work_" + "_".join(generics.values()))
    work.mkdir(parents=True, exist_ok=True)
    common = ["--std=08", "-frelaxed", f"-P{LIBS / 'olo'}", f"-P{LIBS / 'open1553'}", f"--workdir={work}"]
    res = subprocess.run(["ghdl", "-a", *common, str(WRAPPER)], capture_output=True, text=True)
    name = "o1553_codec" + "".join(f"_{k[:-2]}{v}" for k, v in generics.items())
    if res.returncode != 0:
        return False, f"{name}: wrapper analysis FAILED", res.stderr.splitlines()[:20]
    cmd = ["ghdl", "--synth", *common, *[f"-g{k}={v}" for k, v in generics.items()], "o1553_codec_synth"]
    with open(OUT / f"{name}.vhd", "w") as netlist:
        res = subprocess.run(cmd, stdout=netlist, stderr=subprocess.PIPE, text=True)
    log = res.stderr
    if expected is not None:
        ok = res.returncode != 0 and expected in log
        return ok, f"{name}: {'rejected' if ok else 'NOT REJECTED as expected'}", [] if ok else log.splitlines()[:20]
    # Inferred latches are reported as "latch" warnings
    latches = [line for line in log.splitlines() if re.search(r"\blatch\b", line, re.IGNORECASE)]
    errors = [line for line in log.splitlines() if "error" in line.lower() or "exception" in line.lower()]
    ok = res.returncode == 0 and not latches and not errors
    return ok, f"{name}: {'OK' if ok else 'FAILED'}", (errors + latches)[:20]


def main():
    parser = argparse.ArgumentParser(description="GHDL synthesis check of o1553_codec")
    parser.add_argument("-j", type=int, default=1, help="parallel GHDL processes")
    args = parser.parse_args()
    if not LIBS.exists():
        raise SystemExit("compiled libraries not found, run: python run.py --compile")
    OUT.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(max_workers=args.j) as pool:
        results = list(pool.map(lambda c: synth(c[0], c[1]), configs()))
    for ok, line, details in results:
        print(line)
        for detail in details:
            print("  " + detail)
    failed = sum(not ok for ok, _, _ in results)
    print(f"{len(results)} configurations, {failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
