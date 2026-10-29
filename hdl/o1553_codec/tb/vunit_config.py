# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""VUnit configurations of the codec testbench (verification plan, section 2): c100 for every test, c16, c400,
c100_s3 and c100_s4 for the tests marked "all"."""

CONFIGS = {
    "c100": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 2},
    "c16": {"ClkFreqHz_g": 16_000_000, "SyncStages_g": 2},
    "c400": {"ClkFreqHz_g": 400_000_000, "SyncStages_g": 2},
    "c100_s3": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 3},
    "c100_s4": {"ClkFreqHz_g": 100_000_000, "SyncStages_g": 4},
}

ALL_TESTS = ("test_reset_idle", "test_encode_words", "test_decode_words", "test_decode_latency",
             "test_decode_tolerance", "test_decode_glitches", "test_decode_errors", "test_own_words",
             "test_decode_first_sync", "test_line_activity", "test_activity_without_word")


def configure(lib):
    tb = lib.test_bench("o1553_codec_tb")
    for test in tb.get_tests():
        names = CONFIGS if test.name in ALL_TESTS else ("c100",)
        for name in names:
            test.add_config(name=name, generics=CONFIGS[name])
