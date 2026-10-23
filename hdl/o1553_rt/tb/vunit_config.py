# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""VUnit configurations of the RT testbench (verification plan, section 2): c100 for every test, c16, c16_s4, c400,
c100_l1 and c100_l8 for the tests marked "all", c100_l1 and c100_l8 also for the tests marked "latency"."""

CONFIGS = {
    "c100": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "MemLatency_g": 3},
    "c16": {"ClkFreqHz_g": 16_000_000, "SyncStages_g": 2, "MemLatency_g": 3},
    "c16_s4": {"ClkFreqHz_g": 16_000_000, "SyncStages_g": 4, "MemLatency_g": 3},
    "c400": {"ClkFreqHz_g": 400_000_000, "SyncStages_g": 2, "MemLatency_g": 3},
    "c100_l1": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "MemLatency_g": 1},
    "c100_l8": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "MemLatency_g": 8},
}

ALL_TESTS = ("test_reset_state", "test_receive", "test_transmit", "test_response_time", "test_mode_codes",
             "test_data_errors", "test_illegal", "test_short_message")

# Cycle sweeps against the memory reads in flight: every memory latency
LATENCY_TESTS = ("test_superseding", "test_disable")


def configure(lib):
    tb = lib.test_bench("o1553_rt_tb")
    for test in tb.get_tests():
        if test.name in ALL_TESTS:
            names = CONFIGS
        elif test.name in LATENCY_TESTS:
            names = ("c100", "c100_l1", "c100_l8")
        else:
            names = ("c100",)
        for name in names:
            test.add_config(name=name, generics=CONFIGS[name])
