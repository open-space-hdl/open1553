---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Package of the Open1553 remote terminal: memory map and word formats of the buffer memory, fields of
-- the command word, error codes of the event record and the timing functions of the response.
--
-- Documentation: hdl/o1553_rt/docs/architecture.md (sections 4 and 8)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_codec_pkg.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_rt_pkg is

    -- Word address of the buffer memory (8192 words)
    subtype MemAddr_t is unsigned(12 downto 0);

    -- Regions of the memory map (architecture section 4.1)
    constant MemDesc_c  : natural := 16#0000#;
    constant MemTable_c : natural := 16#0100#;
    constant MemLog_c   : natural := 16#0800#;
    constant MemBuf_c   : natural := 16#1000#;

    -- Words of a subaddress descriptor
    constant DescCtrl_c   : natural := 0;
    constant DescStatus_c : natural := 1;
    constant DescCount_c  : natural := 2;

    -- Bits of the control word
    constant CtrlTxBuf_c : natural := 0;
    constant CtrlLog_c   : natural := 1;
    constant CtrlIrq_c   : natural := 2;

    -- Words of an event record
    constant RecordWords_c : positive := 8;

    -- Error codes of the event record (architecture section 4.5)
    subtype RtErr_t is std_logic_vector(3 downto 0);

    constant RtErrNone_c       : RtErr_t := x"0";
    constant RtErrWord_c       : RtErr_t := x"1";
    constant RtErrSyncType_c   : RtErr_t := x"2";
    constant RtErrGap_c        : RtErr_t := x"3";
    constant RtErrCountLow_c   : RtErr_t := x"4";
    constant RtErrCountHigh_c  : RtErr_t := x"5";
    constant RtErrRtRtTime_c   : RtErr_t := x"6";
    constant RtErrRtRtForm_c   : RtErr_t := x"7";
    constant RtErrIllegal_c    : RtErr_t := x"8";
    constant RtErrSuperseded_c : RtErr_t := x"9";
    constant RtErrMemory_c     : RtErr_t := x"A";
    constant RtErrBusy_c       : RtErr_t := x"B";
    constant RtErrTransmit_c   : RtErr_t := x"C";
    constant RtErrDisabled_c   : RtErr_t := x"D";
    constant RtErrPublish_c    : RtErr_t := x"E";

    -- Fields of a command word (MIL 4.3.3.5.1)
    function cmdAddr (cw : std_logic_vector(15 downto 0)) return std_logic_vector;

    function cmdSa (cw : std_logic_vector(15 downto 0)) return natural;

    function cmdWc (cw : std_logic_vector(15 downto 0)) return natural;

    -- Number of data words of a word count field: 1 to 32 (0 = 32)
    function wcWords (wc : natural) return natural;

    -- Addresses of the memory map
    function descAddr (
        tr   : std_logic;
        sa   : natural;
        word : natural) return MemAddr_t;

    function tableAddr (
        tr   : std_logic;
        sa   : natural;
        bcst : std_logic;
        wc   : natural) return MemAddr_t;

    function bufAddr (
        tr   : std_logic;
        sa   : natural;
        buf  : std_logic;
        word : natural) return MemAddr_t;

    function logAddr (
        idx  : std_logic_vector(7 downto 0);
        word : natural) return MemAddr_t;

    -- Clock cycles from a command event to the result of its lookup, including one wait cycle for a host access on
    -- each of its two reads (architecture section 6.2)
    function rtDecision (memLatency : positive) return positive;

    -- Smallest effective response time in clock cycles at the ports (architecture section 8)
    function rtRespMin (
        clkFreq    : real;
        syncStages : positive;
        memLatency : positive) return positive;

    -- Largest effective response time in clock cycles: 12.0 us
    function rtRespMax (clkFreq : real) return positive;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_rt_pkg is

    function cmdAddr (cw : std_logic_vector(15 downto 0)) return std_logic_vector is
    begin
        return cw(15 downto 11);
    end function;

    function cmdSa (cw : std_logic_vector(15 downto 0)) return natural is
    begin
        return to_integer(unsigned(cw(9 downto 5)));
    end function;

    function cmdWc (cw : std_logic_vector(15 downto 0)) return natural is
    begin
        return to_integer(unsigned(cw(4 downto 0)));
    end function;

    function wcWords (wc : natural) return natural is
    begin
        if wc = 0 then
            return 32;
        end if;
        return wc;
    end function;

    function descAddr (
        tr   : std_logic;
        sa   : natural;
        word : natural) return MemAddr_t is
        variable TrN_v : natural;
    begin
        TrN_v := 1 when tr = '1' else 0;
        return to_unsigned(MemDesc_c + TrN_v * 128 + sa * 4 + word, 13);
    end function;

    function tableAddr (
        tr   : std_logic;
        sa   : natural;
        bcst : std_logic;
        wc   : natural) return MemAddr_t is
        variable TrN_v  : natural;
        variable Word_v : natural;
    begin
        TrN_v  := 1 when tr = '1' else 0;
        Word_v := 2 when bcst = '1' else 0;
        if wc >= 16 then
            Word_v := Word_v + 1;
        end if;
        return to_unsigned(MemTable_c + TrN_v * 128 + sa * 4 + Word_v, 13);
    end function;

    function bufAddr (
        tr   : std_logic;
        sa   : natural;
        buf  : std_logic;
        word : natural) return MemAddr_t is
        variable TrN_v  : natural;
        variable BufN_v : natural;
    begin
        TrN_v  := 1 when tr = '1' else 0;
        BufN_v := 1 when buf = '1' else 0;
        return to_unsigned(MemBuf_c + TrN_v * 2048 + sa * 64 + BufN_v * 32 + word, 13);
    end function;

    function logAddr (
        idx  : std_logic_vector(7 downto 0);
        word : natural) return MemAddr_t is
    begin
        return to_unsigned(MemLog_c + to_integer(unsigned(idx)) * RecordWords_c + word, 13);
    end function;

    function rtDecision (memLatency : positive) return positive is
    begin
        return memLatency + 9;
    end function;

    function rtRespMin (
        clkFreq    : real;
        syncStages : positive;
        memLatency : positive) return positive is
        constant H_c : positive := halfBitCycles(clkFreq);
    begin
        return maximum(8 * H_c, rxLatency(clkFreq, syncStages) + 3 * H_c + TxLatency_c + rtDecision(memLatency) + 1);
    end function;

    function rtRespMax (clkFreq : real) return positive is
    begin
        return 24 * halfBitCycles(clkFreq);
    end function;

end package body;
