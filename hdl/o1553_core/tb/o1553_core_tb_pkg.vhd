---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Package of the o1553_core testbench: signals between the test sequence and the harness, the memory
-- map of the buffer memory, the words of the messages of the host sequence tests and the record of the
-- valid messages of the bus controller process.
--
-- Documentation: hdl/o1553_core/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_core_tb_pkg is

    -- Clock (harness), reset input, straps and error injection (test sequence)
    signal TbClk         : std_logic                     := '0';
    signal TbRst         : std_logic                     := '1';
    signal TbRtAddr      : std_logic_vector(4 downto 0)  := "00101";
    signal TbRtAddrPar   : std_logic                     := '1';
    signal TbErrInjFlip  : std_logic_vector(21 downto 0) := (others => '0');
    signal TbErrInjValid : std_logic                     := '0';
    -- Error injection into the message buffers of the BM: bus b in bits 22b + 21 to 22b and bit b
    signal TbBmErrFlip   : std_logic_vector(43 downto 0) := (others => '0');
    signal TbBmErrValid  : std_logic_vector(1 downto 0)  := (others => '0');

    -- Outputs of the core
    signal TbIrq       : std_logic;
    signal TbTimeSync  : std_logic;
    signal TbFrameSync : std_logic;
    signal TbSyncData  : std_logic_vector(15 downto 0);
    signal TbResetReq  : std_logic;
    signal TbSelfTest  : std_logic;

    -- Indications logged by the harness: count and time of the last pulse; 0 time sync, 1 frame sync with the data
    -- word, 2 reset request, 3 self test request
    type TbNatArr4_t is array (0 to 3) of natural;

    type TbTimeArr4_t is array (0 to 3) of time;

    signal TbIndCnt      : TbNatArr4_t                   := (others => 0);
    signal TbIndTime     : TbTimeArr4_t                  := (others => 0 ns);
    signal TbIndSyncData : std_logic_vector(15 downto 0) := (others => '0');

    -- Host port monitor (harness): cycles from the read address handshake to the read data handshake
    signal TbRdLatMax   : natural                      := 0;
    signal TbRdLatLast  : natural                      := 0;
    signal TbRdRespLast : std_logic_vector(1 downto 0) := "00";
    signal TbRdLatClr   : boolean                      := false;

    -- BC role: tick and role injection (test sequence); frame start outputs of the core, logged by the harness: count
    -- of the cycles with Bc_FrameSync = '1', the start time of entry i mod 256 of these cycles with Bc_FrameNum, the
    -- cycles in which Bc_FrameNum is not 0 without Bc_FrameSync
    type TbTimeArr256_t is array (0 to 255) of time;

    type TbByteArr256_t is array (0 to 255) of std_logic_vector(7 downto 0);

    signal TbBcTick      : std_logic      := '0';
    signal TbRoleFlip    : std_logic      := '0';
    signal TbBcFrameSync : std_logic;
    signal TbBcFrameNum  : std_logic_vector(7 downto 0);
    signal TbFsCnt       : natural        := 0;
    signal TbFsTime      : TbTimeArr256_t := (others => 0 ns);
    signal TbFsNum       : TbByteArr256_t := (others => x"00");
    signal TbFsNumOther  : natural        := 0;

    -- Bus controller process of the host sequence tests (TC-CORE-08, TC-CORE-09) and of the load of the BM
    -- (TC-CORE-24: receive and transmit messages of 32 data words to the core and RT to RT transfers of 32 data words
    -- between other terminals, in turn, on both buses in turn)
    type TbBcMode_t is (TbBcOff, TbBcReceive, TbBcTransmit, TbBcLoad);

    signal TbBcMode : TbBcMode_t := TbBcOff;
    signal TbBcSa   : natural    := 0;
    signal TbBcMsgs : natural    := 40;
    signal TbBcDone : boolean    := false;
    signal TbBcLast : natural    := 0;

    -- Memory map (o1553_rt architecture section 4.1): word addresses
    function tbDesc (
        tr   : std_logic;
        sa   : natural;
        word : natural) return natural;

    function tbTable (
        tr   : std_logic;
        sa   : natural;
        word : natural) return natural;

    function tbBuf (
        tr   : std_logic;
        sa   : natural;
        buf  : natural;
        word : natural) return natural;

    function tbLog (
        idx  : natural;
        word : natural) return natural;

    -- Data word i of message (or version) m of the host sequence tests: the message number in bits 15 to 5, the index
    -- in bits 4 to 0
    function tbMsgWord (
        m : natural;
        i : natural) return std_logic_vector;

    -- Valid messages of the bus controller process: the word count of message m, 0 for a message that is not valid
    type TbMsgArr_t is array (0 to 2047) of natural;

    type TbMsgLog_t is protected

        procedure clear;

        procedure setWc (
            m  : natural;
            wc : natural);

        impure function getWc (m : natural) return natural;

    end protected;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_core_tb_pkg is

    function tbDesc (
        tr   : std_logic;
        sa   : natural;
        word : natural) return natural is
    begin
        if tr = '1' then
            return 16#0080# + sa * 4 + word;
        else
            return sa * 4 + word;
        end if;
    end function;

    function tbTable (
        tr   : std_logic;
        sa   : natural;
        word : natural) return natural is
    begin
        return 16#0100# + tbDesc(tr, sa, word);
    end function;

    function tbBuf (
        tr   : std_logic;
        sa   : natural;
        buf  : natural;
        word : natural) return natural is
    begin
        if tr = '1' then
            return 16#1800# + sa * 64 + buf * 32 + word;
        else
            return 16#1000# + sa * 64 + buf * 32 + word;
        end if;
    end function;

    function tbLog (
        idx  : natural;
        word : natural) return natural is
    begin
        return 16#0800# + (idx mod 256) * 8 + word;
    end function;

    function tbMsgWord (
        m : natural;
        i : natural) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(m mod 2048, 11)) & std_logic_vector(to_unsigned(i mod 32, 5));
    end function;

    type TbMsgLog_t is protected body

        variable Wc_v : TbMsgArr_t := (others => 0);

        procedure clear is
        begin
            Wc_v := (others => 0);
        end procedure;

        procedure setWc (
            m  : natural;
            wc : natural) is
        begin
            Wc_v(m mod 2048) := wc;
        end procedure;

        impure function getWc (m : natural) return natural is
        begin
            return Wc_v(m mod 2048);
        end function;

    end protected body;

end package body;
