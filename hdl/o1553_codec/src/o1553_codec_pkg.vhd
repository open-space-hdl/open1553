---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Constants and functions of the Open1553 bus interface: timing of the half bit, the glitch filter,
-- the latencies at the ports, the codes of the word validation and of the transmission result.
--
-- Documentation: hdl/o1553_codec/docs/architecture.md (section 2.3)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_codec_pkg is

    -- Validation result of a decoded word (CD-DE-07)
    constant RxErrNone_c       : std_logic_vector(2 downto 0) := "000";
    constant RxErrSync_c       : std_logic_vector(2 downto 0) := "001";
    constant RxErrManchester_c : std_logic_vector(2 downto 0) := "010";
    constant RxErrBitCount_c   : std_logic_vector(2 downto 0) := "011";
    constant RxErrParity_c     : std_logic_vector(2 downto 0) := "100";

    -- Outcome of a transmission (CD-IF-03)
    constant TxResultComplete_c : std_logic_vector(1 downto 0) := "00";
    constant TxResultUnderrun_c : std_logic_vector(1 downto 0) := "01";
    constant TxResultAborted_c  : std_logic_vector(1 downto 0) := "10";

    -- Line state of a receiver: "10" positive, "01" negative, "00" zero
    constant LinePos_c  : std_logic_vector(1 downto 0) := "10";
    constant LineNeg_c  : std_logic_vector(1 downto 0) := "01";
    constant LineZero_c : std_logic_vector(1 downto 0) := "00";

    -- Clock cycles from the acceptance of the first word to the start of its sync at the ports (CD-EN-06)
    constant TxLatency_c : positive := 2;

    -- Largest transceiver loop delay of the own-transmission window in us (CD-DE-10)
    constant LoopDelayMaxUs_c : real := 1.0;

    -- Clock frequency in MHz (the frequency is an integer multiple of 2 MHz, CD-CF-01)
    function clkMhz (clkFreq : real) return natural;

    -- True when the clock frequency is an integer multiple of 2 MHz from 16 MHz to 400 MHz
    function clkFreqOk (clkFreq : real) return boolean;

    -- Elaboration check of CD-CF-01: stops with the rule and the remedy when the frequency is not allowed
    function checkClkFreq (clkFreq : real) return boolean;

    -- Clock cycles of a half bit (0.5 us)
    function halfBitCycles (clkFreq : real) return positive;

    -- Samples of the glitch filter: ceil(50 ns x f) + 1 (CD-DE-02)
    function glitchCycles (clkFreq : real) return positive;

    -- Clock cycles from the reference crossing at the ports to the word event (CD-DE-08); the event comes
    -- between half a cycle before and one cycle after
    function rxLatency (
        clkFreq    : real;
        syncStages : positive) return positive;

    -- Clock cycles of the largest transceiver loop delay (2 half bits)
    function loopCycles (clkFreq : real) return positive;

    -- Clock cycles of the fail-safe time-out, 700 us (CD-FS-01)
    function failSafeCycles (clkFreq : real) return positive;

    -- Parity bit that makes the number of ones of the 16 data bits and the parity bit odd
    function oddParity (data : std_logic_vector(15 downto 0)) return std_logic;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_codec_pkg is

    function clkMhz (clkFreq : real) return natural is
    begin
        return integer(clkFreq / 1.0e6);
    end function;

    function clkFreqOk (clkFreq : real) return boolean is
        constant Hz_c : integer := integer(clkFreq);
    begin
        return Hz_c mod 2000000 = 0 and Hz_c >= 16000000 and Hz_c <= 400000000;
    end function;

    function checkClkFreq (clkFreq : real) return boolean is
    begin
        assert clkFreqOk(clkFreq)
            report "o1553: ClkFreq_g must be an integer multiple of 2 MHz from 16 MHz to 400 MHz, got " &
                   integer'image(integer(clkFreq)) & " Hz; use a PLL output such as 100 MHz or 150 MHz " &
                   "for a clock of 125 MHz or 156.25 MHz"
            severity failure;
        return clkFreqOk(clkFreq);
    end function;

    function halfBitCycles (clkFreq : real) return positive is
    begin
        return maximum(1, clkMhz(clkFreq) / 2);
    end function;

    function glitchCycles (clkFreq : real) return positive is
    begin
        return (50 * clkMhz(clkFreq) + 999) / 1000 + 1;
    end function;

    function rxLatency (
        clkFreq    : real;
        syncStages : positive) return positive is
    begin
        return syncStages + glitchCycles(clkFreq) + 3 * halfBitCycles(clkFreq) + 1;
    end function;

    function loopCycles (clkFreq : real) return positive is
    begin
        return 2 * halfBitCycles(clkFreq);
    end function;

    function failSafeCycles (clkFreq : real) return positive is
    begin
        return 700 * clkMhz(clkFreq);
    end function;

    function oddParity (data : std_logic_vector(15 downto 0)) return std_logic is
        variable P_v : std_logic := '1';
    begin

        for i in data'range loop
            P_v := P_v xor data(i);
        end loop;

        return P_v;
    end function;

end package body;
