# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""VUnit configurations of the bus monitor testbench (verification plan, section 2): c100 for every test, the other
configurations for the tests marked "all" and "latency"."""

CONFIGS = {
    "c100": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "MemLatency_g": 3},
    "c16": {"ClkFreqHz_g": 16_000_000, "SyncStages_g": 2, "MemLatency_g": 3},
    "c16_s4": {"ClkFreqHz_g": 16_000_000, "SyncStages_g": 4, "MemLatency_g": 3},
    "c400": {"ClkFreqHz_g": 400_000_000, "SyncStages_g": 2, "MemLatency_g": 3},
    "c100_l1": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "MemLatency_g": 1},
    "c100_l8": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "MemLatency_g": 8},
    "c16_l8": {"ClkFreqHz_g": 16_000_000, "SyncStages_g": 2, "MemLatency_g": 8},
}

ALL_TESTS = ("test_reset_state", "test_formats", "test_response_window", "test_activity")
THROUGHPUT_CONFIGS = ("c100", "c100_l1", "c100_l8", "c16", "c16_l8")
LATENCY_TESTS = ("test_filter",)
LATENCY_CONFIGS = ("c100", "c100_l1", "c100_l8", "c16_l8")


def configure(lib):
    tb = lib.test_bench("o1553_bm_tb")
    for test in tb.get_tests():
        if test.name in ALL_TESTS:
            names = CONFIGS
        elif test.name in LATENCY_TESTS:
            names = LATENCY_CONFIGS
        elif test.name == "test_throughput":
            names = THROUGHPUT_CONFIGS
        else:
            names = ("c100",)
        for name in names:
            test.add_config(name=name, generics=CONFIGS[name])
