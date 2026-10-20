---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Verification helpers shared by all Open1553 testbenches (VUnit runner plus UVVM): the test end
-- check and timed waits that check their condition.
--
-- Documentation: docs/conventions.md (section Verification)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library uvvm_util;
    context uvvm_util.uvvm_util_context;

library vunit_lib;
    context vunit_lib.vunit_run_context;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_tb_pkg is

    -- Ends a test: prints the UVVM alert summary, raises a TB_ERROR when an unexpected alert occurred
    -- or an expected alert did not occur (this stops the simulation and fails the VUnit test) and
    -- hands over to the VUnit runner.
    procedure o1553TestEnd (signal runner : inout runner_sync_t);

    -- Timed waits that must end with their condition: each waits as "wait until <condition> for timeout" does
    -- (for an event, also when the condition already holds) and then raises an ERROR unless the condition ended
    -- the wait before the timeout. A caller that accepts a condition that holds already does not enter the wait.
    -- Until sig is '1'
    procedure o1553WaitHigh (
        signal sig : in std_logic;
        timeout    : in time;
        msg        : in string);

    -- Until a rising edge of clk with sig '1'
    procedure o1553WaitHighAtEdge (
        signal clk : in std_logic;
        signal sig : in std_logic;
        timeout    : in time;
        msg        : in string);

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_tb_pkg is

    procedure o1553TestEnd (signal runner : inout runner_sync_t) is
    begin
        report_alert_counters(FINAL);
        if shared_uvvm_status.mismatch_on_expected_simulation_warnings_or_worse /= 0 then
            alert(TB_ERROR, "UVVM alert counters do not match the expected alerts", "o1553TestEnd");
        end if;
        test_runner_cleanup(runner);
    end procedure;

    procedure o1553WaitHigh (
        signal sig : in std_logic;
        timeout    : in time;
        msg        : in string) is
        variable T0_v : time;
    begin
        T0_v := now;
        wait until sig = '1' for timeout;
        check_value(sig = '1' and now - T0_v < timeout, ERROR,
                    msg & ": '1' within " & to_string(timeout / 1 ns) & " ns");
    end procedure;

    procedure o1553WaitHighAtEdge (
        signal clk : in std_logic;
        signal sig : in std_logic;
        timeout    : in time;
        msg        : in string) is
        variable T0_v : time;
    begin
        T0_v := now;
        wait until rising_edge(clk) and sig = '1' for timeout;
        check_value(sig = '1' and now - T0_v < timeout, ERROR,
                    msg & ": '1' at a rising edge within " & to_string(timeout / 1 ns) & " ns");
    end procedure;

end package body;
