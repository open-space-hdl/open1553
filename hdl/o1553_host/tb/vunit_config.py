# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""VUnit configurations of the host interface testbench (verification plan, section 2): c100 for every test; c16,
c400, l2, l7 and p1 for the tests marked "all"; test_scrub_pacer only in p1."""

CONFIGS = {
    "c100": {"ClkFreqHz_g": 100_000_000, "RamRdLatency_g": 1, "EccPipeline_g": 1, "ScrubPeriodUs_g": 0},
    "c16": {"ClkFreqHz_g": 16_000_000, "RamRdLatency_g": 1, "EccPipeline_g": 1, "ScrubPeriodUs_g": 0},
    "c400": {"ClkFreqHz_g": 400_000_000, "RamRdLatency_g": 1, "EccPipeline_g": 1, "ScrubPeriodUs_g": 0},
    "l2": {"ClkFreqHz_g": 100_000_000, "RamRdLatency_g": 1, "EccPipeline_g": 0, "ScrubPeriodUs_g": 0},
    "l7": {"ClkFreqHz_g": 100_000_000, "RamRdLatency_g": 4, "EccPipeline_g": 2, "ScrubPeriodUs_g": 0},
    "p1": {"ClkFreqHz_g": 100_000_000, "RamRdLatency_g": 1, "EccPipeline_g": 1, "ScrubPeriodUs_g": 1000},
}

ALL_TESTS = ("test_reset_init", "test_memory_window", "test_arbitration", "test_errors", "test_time_base")


def configure(lib):
    tb = lib.test_bench("o1553_host_tb")
    for test in tb.get_tests():
        if test.name == "test_scrub_pacer":
            names = ("p1",)
        elif test.name in ALL_TESTS:
            names = CONFIGS
        else:
            names = ("c100",)
        for name in names:
            test.add_config(name=name, generics=CONFIGS[name])
