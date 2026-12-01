# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""VUnit configurations of the core testbenches (verification plan, section 2): o1553_core_tb with the tests of the RT
role in c100 (also in c100_bc and c100_bm), the ones marked "all" also in c16, c400, s4, l2 and l7; the tests of the BC
role in c100_bc (also in c100_bcbm), the ones marked "all" also in c16_bc, c400_bc and l7_bc, test_bc_frames also in
c100_open; test_no_bc in c100; the tests of the BM in c100_bm, the ones marked "all" also in c16_bm, c400_bm and l7_bm,
test_bm_load also in c16_bm, test_bm_bc_exclusion in c100_bcbm, test_no_bm in c100 and c100_bc; the tests of DB-1 in
c100_dbt and l7_dbt, test_dbt_beside_bm in c20_bmdbt, test_dbt_bc_role in c100_bcdbt, test_no_dbt in c100 and c100_bc;
the tests of the RT role in c100 also in c100_dbt.
o1553_core_role_tb with a post check of the assertion of o1553_core_role, test_role_log_coincidence alone with the
assertion stop level failure (run.py checks that no other simulation gets it)."""


def _cfg(f, sync, lat, ecc, bc=False, allow=False, bm=False, dbt=False):
    return {"ClkFreqHz_g": f, "SyncStages_g": sync, "RamRdLatency_g": lat, "EccPipeline_g": ecc,
            "IncludeBc_g": bc, "AllowOpenProfile_g": allow, "IncludeBm_g": bm, "IncludeDbt_g": dbt}


CONFIGS = {
    "c100": _cfg(100_000_000, 2, 1, 1),
    "c16": _cfg(16_000_000, 2, 1, 1),
    "c400": _cfg(400_000_000, 2, 1, 1),
    "s4": _cfg(16_000_000, 4, 1, 1),
    "l2": _cfg(100_000_000, 2, 1, 0),
    "l7": _cfg(16_000_000, 2, 4, 2),
    "c100_bc": _cfg(100_000_000, 2, 1, 1, True),
    "c16_bc": _cfg(16_000_000, 2, 1, 1, True),
    "c400_bc": _cfg(400_000_000, 2, 1, 1, True),
    "l7_bc": _cfg(16_000_000, 2, 4, 2, True),
    "c100_open": _cfg(100_000_000, 2, 1, 1, True, True),
    "c100_bm": _cfg(100_000_000, 2, 1, 1, bm=True),
    "c16_bm": _cfg(16_000_000, 2, 1, 1, bm=True),
    "c400_bm": _cfg(400_000_000, 2, 1, 1, bm=True),
    "l7_bm": _cfg(16_000_000, 2, 4, 2, bm=True),
    "c100_bcbm": _cfg(100_000_000, 2, 1, 1, True, bm=True),
    "c100_dbt": _cfg(100_000_000, 2, 1, 1, dbt=True),
    "l7_dbt": _cfg(16_000_000, 2, 4, 2, dbt=True),
    "c20_bmdbt": _cfg(20_000_000, 2, 1, 1, bm=True, dbt=True),
    "c100_bcdbt": _cfg(100_000_000, 2, 1, 1, True, dbt=True),
}

RT_CONFIGS = ("c100", "c16", "c400", "s4", "l2", "l7")
BC_CONFIGS = ("c100_bc", "c16_bc", "c400_bc", "l7_bc")
BM_CONFIGS = ("c100_bm", "c16_bm", "c400_bm", "l7_bm")

ALL_TESTS = ("test_messages", "test_response_time", "test_receive_lock", "test_transmit_switch", "test_memory_errors")

BC_TESTS = ("test_bc_frames", "test_bc_start", "test_bc_role_error", "test_bc_memory_errors")
BC_ALL_TESTS = ("test_bc_frames", "test_bc_role_error")

# Tests of the BM with their own configurations; the ones marked "all"
BM_TESTS = {"test_bm_load": ("c100_bm", "c16_bm"), "test_bm_bc_exclusion": ("c100_bcbm",),
            "test_bm_memory_errors": ("c100_bm",), "test_no_bm": ("c100", "c100_bc")}
BM_ALL_TESTS = ("test_bm_alone", "test_bm_beside_rt")

# Tests of DB-1 with their configurations
DBT_TESTS = {"test_dbt_distribution": ("c100_dbt", "l7_dbt"), "test_dbt_acquisition": ("c100_dbt", "l7_dbt"),
             "test_dbt_beside_bm": ("c20_bmdbt",), "test_dbt_bc_role": ("c100_bcdbt",),
             "test_dbt_memory_errors": ("c100_dbt", "l7_dbt"), "test_no_dbt": ("c100", "c100_bc")}

# Message of the assertion of o1553_core_role and the end marker of o1553_core_role_tb
ROLE_ASSERT = "o1553_core_role: record events of both engines in one cycle"
ROLE_END = "o1553_core_role_tb: end of the test"


def post_check_count(expected):
    """Post check of a role test: the assertion message exactly `expected` times, and the end marker of the test, so
    that a simulation that ended before the end of the test cannot pass."""

    def post_check(output):
        return output.count(ROLE_ASSERT) == expected and ROLE_END in output

    return post_check


def config_names(test):
    """Configurations of a test of o1553_core_tb."""
    if test == "test_no_bc":
        return ("c100",)
    if test in BM_TESTS:
        return BM_TESTS[test]
    if test in DBT_TESTS:
        return DBT_TESTS[test]
    if test in BM_ALL_TESTS:
        return BM_CONFIGS
    if test in BC_TESTS:
        names = BC_CONFIGS if test in BC_ALL_TESTS else ("c100_bc",)
        names = names + ("c100_bcbm",)
        return names + ("c100_open",) if test == "test_bc_frames" else names
    return (RT_CONFIGS if test in ALL_TESTS else ("c100",)) + ("c100_bc", "c100_bm", "c100_dbt")


def configure(lib):
    tb = lib.test_bench("o1553_core_tb")
    for test in tb.get_tests():
        for name in config_names(test.name):
            test.add_config(name=name, generics=CONFIGS[name])

    role = lib.test_bench("o1553_core_role_tb")
    for test in role.get_tests():
        if test.name == "test_role_log_coincidence":
            test.add_config(name="coincidence", sim_options={"vhdl_assert_stop_level": "failure"},
                            post_check=post_check_count(1))
        else:
            test.add_config(name="role", post_check=post_check_count(0))
