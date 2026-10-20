# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""VUnit configurations of the RT testbench (verification plan, section 2): c100 for every test, c16, c16_s4, c400,
c100_l1 and c100_l8 for the tests marked "all"."""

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


def configure(lib):
    tb = lib.test_bench("o1553_rt_tb")
    for test in tb.get_tests():
        names = CONFIGS if test.name in ALL_TESTS else ("c100",)
        for name in names:
            test.add_config(name=name, generics=CONFIGS[name])
