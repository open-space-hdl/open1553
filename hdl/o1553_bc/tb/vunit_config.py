# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""VUnit configurations of the BC testbench (verification plan, section 2): c100 for every test; c16, c16_s4, c400,
c100_l1 and c100_l8 for the tests marked "all"; c100_l1 and c100_l8 for the tests marked "latency"; c100_open for
test_profile."""

CONFIGS = {
    "c100": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "MemLatency_g": 3, "AllowOpenProfile_g": False},
    "c16": {"ClkFreqHz_g": 16_000_000, "SyncStages_g": 2, "MemLatency_g": 3, "AllowOpenProfile_g": False},
    "c16_s4": {"ClkFreqHz_g": 16_000_000, "SyncStages_g": 4, "MemLatency_g": 3, "AllowOpenProfile_g": False},
    "c400": {"ClkFreqHz_g": 400_000_000, "SyncStages_g": 2, "MemLatency_g": 3, "AllowOpenProfile_g": False},
    "c100_l1": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "MemLatency_g": 1, "AllowOpenProfile_g": False},
    "c100_l8": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "MemLatency_g": 8, "AllowOpenProfile_g": False},
    "c100_open": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2, "MemLatency_g": 3, "AllowOpenProfile_g": True},
}

ALL_TESTS = ("test_reset_state", "test_frames_no_sync", "test_frames_time_sync", "test_bc_to_rt", "test_rt_to_bc",
             "test_timing", "test_response_errors", "test_slots", "test_latch", "test_frame_guard", "test_event_log")

LATENCY_TESTS = ("test_memory_errors",)

OPEN_TESTS = ("test_profile", "test_rt_to_rt")


def configure(lib):
    tb = lib.test_bench("o1553_bc_tb")
    for test in tb.get_tests():
        if test.name in ALL_TESTS:
            names = [n for n in CONFIGS if n != "c100_open"]
        elif test.name in LATENCY_TESTS:
            names = ("c100", "c100_l1", "c100_l8")
        elif test.name in OPEN_TESTS:
            names = ("c100", "c100_open")
        else:
            names = ("c100",)
        for name in names:
            test.add_config(name=name, generics=CONFIGS[name])
