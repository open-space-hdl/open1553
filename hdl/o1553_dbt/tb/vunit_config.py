# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""VUnit configurations of the testbench of the data block transfer engine (verification plan, section 2): c100 for
every test, the other configurations for the tests marked "all", "latency" and "timing"."""

CONFIGS = {
    "c100": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "MemLatency_g": 3, "Load_g": 0},
    "c16": {"ClkFreqHz_g": 16_000_000, "SyncStages_g": 2, "MemLatency_g": 3, "Load_g": 1},
    "c20_bm": {"ClkFreqHz_g": 20_000_000, "SyncStages_g": 2, "MemLatency_g": 3, "Load_g": 2},
    "c400": {"ClkFreqHz_g": 400_000_000, "SyncStages_g": 2, "MemLatency_g": 3, "Load_g": 0},
    "c100_l1": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "MemLatency_g": 1, "Load_g": 0},
    "c100_l8": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "MemLatency_g": 8, "Load_g": 0},
    "c16_l8": {"ClkFreqHz_g": 16_000_000, "SyncStages_g": 2, "MemLatency_g": 8, "Load_g": 1},
    "c20_bm_l8": {"ClkFreqHz_g": 20_000_000, "SyncStages_g": 2, "MemLatency_g": 8, "Load_g": 2},
}

ALL_TESTS = ("test_reset_state", "test_distribution_mode0", "test_acquisition_mode0")
LATENCY_TESTS = ("test_ring", "test_resets", "test_double_errors")
LATENCY_CONFIGS = ("c100", "c100_l1", "c100_l8", "c16_l8")
TIMING_TESTS = ("test_deadlines",)
TIMING_CONFIGS = ("c16", "c20_bm", "c16_l8", "c20_bm_l8")


def configure(lib):
    tb = lib.test_bench("o1553_dbt_tb")
    for test in tb.get_tests():
        if test.name in ALL_TESTS:
            names = CONFIGS
        elif test.name in LATENCY_TESTS:
            names = LATENCY_CONFIGS
        elif test.name in TIMING_TESTS:
            names = TIMING_CONFIGS
        else:
            names = ("c100",)
        for name in names:
            test.add_config(name=name, generics=CONFIGS[name])
