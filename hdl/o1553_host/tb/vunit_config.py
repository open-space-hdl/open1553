# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""VUnit configurations of the host interface testbench (verification plan, section 2): c100 for every test; c16,
c400, l2, l7 and p1 for the tests marked "all"; test_scrub_pacer only in p1; test_bc_registers also in c100_bc."""

BASE = {"ClkFreqHz_g": 100_000_000, "RamRdLatency_g": 1, "EccPipeline_g": 1, "ScrubPeriodUs_g": 0,
        "IncludeBc_g": False, "AllowOpenProfile_g": False}

CONFIGS = {
    "c100": dict(BASE),
    "c16": {**BASE, "ClkFreqHz_g": 16_000_000},
    "c400": {**BASE, "ClkFreqHz_g": 400_000_000},
    "l2": {**BASE, "EccPipeline_g": 0},
    "l7": {**BASE, "RamRdLatency_g": 4, "EccPipeline_g": 2},
    "p1": {**BASE, "ScrubPeriodUs_g": 1000},
    "c100_bc": {**BASE, "IncludeBc_g": True, "AllowOpenProfile_g": True},
}

ALL_TESTS = ("test_reset_init", "test_memory_window", "test_arbitration", "test_errors", "test_time_base",
             "test_two_engines")

BC_TESTS = ("test_bc_registers",)


def configure(lib):
    tb = lib.test_bench("o1553_host_tb")
    for test in tb.get_tests():
        if test.name == "test_scrub_pacer":
            names = ("p1",)
        elif test.name in ALL_TESTS:
            names = [name for name in CONFIGS if name != "c100_bc"]
        elif test.name in BC_TESTS:
            names = ("c100", "c100_bc")
        else:
            names = ("c100",)
        for name in names:
            test.add_config(name=name, generics=CONFIGS[name])
