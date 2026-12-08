# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""VUnit configurations of the host interface testbench (verification plan, section 2): c100 for every test; c16,
c400, l2, l7 and p1 for the tests marked "all"; test_scrub_pacer only in p1; test_bc_registers also in c100_bc,
test_bm_registers also in c100_bm, test_dbt_registers also in c100_dbt."""

BASE = {"ClkFreqHz_g": 100_000_000, "RamRdLatency_g": 1, "EccPipeline_g": 1, "ScrubPeriodUs_g": 0,
        "IncludeBc_g": False, "AllowOpenProfile_g": False, "IncludeBm_g": False, "IncludeDbt_g": False}

CONFIGS = {
    "c100": dict(BASE),
    "c16": {**BASE, "ClkFreqHz_g": 16_000_000},
    "c400": {**BASE, "ClkFreqHz_g": 400_000_000},
    "l2": {**BASE, "EccPipeline_g": 0},
    "l7": {**BASE, "RamRdLatency_g": 4, "EccPipeline_g": 2},
    "p1": {**BASE, "ScrubPeriodUs_g": 1000},
    "c100_bc": {**BASE, "IncludeBc_g": True, "AllowOpenProfile_g": True},
    "c100_bm": {**BASE, "IncludeBm_g": True},
    "c100_dbt": {**BASE, "IncludeDbt_g": True},
}

# Configurations of the generic fields of CORE_STATUS only
GENERIC_CONFIGS = ("c100_bc", "c100_bm", "c100_dbt")

ALL_TESTS = ("test_reset_init", "test_memory_window", "test_arbitration", "test_errors", "test_time_base",
             "test_two_engines", "test_bm_port", "test_dbt_port")

GENERIC_TESTS = {"test_bc_registers": ("c100", "c100_bc"), "test_bm_registers": ("c100", "c100_bm"),
                 "test_dbt_registers": ("c100", "c100_dbt")}


def configure(lib):
    tb = lib.test_bench("o1553_host_tb")
    for test in tb.get_tests():
        if test.name == "test_scrub_pacer":
            names = ("p1",)
        elif test.name in ALL_TESTS:
            names = [name for name in CONFIGS if name not in GENERIC_CONFIGS]
        elif test.name in GENERIC_TESTS:
            names = GENERIC_TESTS[test.name]
        else:
            names = ("c100",)
        for name in names:
            test.add_config(name=name, generics=CONFIGS[name])
