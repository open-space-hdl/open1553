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

    -- Ends a test: prints the UVVM alert summary, compares the alert counters of every level with the
    -- expected counts and ends the simulation with a failure when they differ (a missing expected alert
    -- as well as an unexpected one fails the VUnit test, whatever the stop limits of the test), then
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
        variable Mismatch_v : boolean := false;
    begin
        report_alert_counters(FINAL);

        -- The counters of every level are compared here, so the result does not depend on the end status of UVVM
        -- and a TB_ERROR raised here could not be absorbed by a raised stop limit of the test
        for L in WARNING to TB_FAILURE loop

            if L /= MANUAL_CHECK and get_alert_counter(L, REGARD) /= get_alert_counter(L, EXPECT) then
                Mismatch_v := true;
                log(ID_SEQUENCER, t_alert_level'image(L) & ": " & integer'image(get_alert_counter(L, REGARD))
                                  & " alerts, " & integer'image(get_alert_counter(L, EXPECT)) & " expected",
                    "o1553TestEnd");
            end if;

        end loop;

        -- A failure ends the simulation, whatever the stop limits of the test
        assert not Mismatch_v
            report "o1553TestEnd: the alerts of the test differ from the expected alerts (summary above)"
            severity failure;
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
