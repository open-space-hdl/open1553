# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""VUnit configurations of the core testbench (verification plan, section 2): c100 for every test; c16, c400, s4, l2 and
l7 for the tests marked "all"."""

CONFIGS = {
    "c100": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "RamRdLatency_g": 1, "EccPipeline_g": 1},
    "c16": {"ClkFreqHz_g": 16_000_000, "SyncStages_g": 2, "RamRdLatency_g": 1, "EccPipeline_g": 1},
    "c400": {"ClkFreqHz_g": 400_000_000, "SyncStages_g": 2, "RamRdLatency_g": 1, "EccPipeline_g": 1},
    "s4": {"ClkFreqHz_g": 16_000_000, "SyncStages_g": 4, "RamRdLatency_g": 1, "EccPipeline_g": 1},
    "l2": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "RamRdLatency_g": 1, "EccPipeline_g": 0},
    "l7": {"ClkFreqHz_g": 16_000_000, "SyncStages_g": 2, "RamRdLatency_g": 4, "EccPipeline_g": 2},
}

ALL_TESTS = ("test_messages", "test_response_time", "test_receive_lock", "test_transmit_switch", "test_memory_errors")


def configure(lib):
    tb = lib.test_bench("o1553_core_tb")
    for test in tb.get_tests():
        names = CONFIGS if test.name in ALL_TESTS else ("c100",)
        for name in names:
            test.add_config(name=name, generics=CONFIGS[name])
