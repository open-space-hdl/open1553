---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Signals between the test sequence and the harness of the o1553_bm testbench, the memory model of
-- the memory port (latency in the harness, regions that the BM may write and read, error injection on
-- reads, logs) and the log of the events of the BM.
--
-- Documentation: hdl/o1553_bm/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_bm_tb_pkg is

    signal TbClk : std_logic := '0';
    signal TbRst : std_logic := '1';
    -- Time of the clock edge that ended the reset: the time base counts from there
    signal TbT0  : time := 0 ns;

    -- Configuration and command of the BM (o1553_bm architecture section 3)
    signal TbCfgEn       : std_logic                     := '0';
    signal TbCfgFilter   : std_logic                     := '0';
    signal TbCfgOutside  : std_logic                     := '1';
    signal TbCfgActivity : std_logic                     := '1';
    signal TbCfgTimeout  : std_logic_vector(15 downto 0) := (others => '0');
    signal TbCfgRingBase : std_logic_vector(12 downto 0) := std_logic_vector(to_unsigned(16#0300#, 13));
    signal TbCfgRingSize : std_logic_vector(13 downto 0) := std_logic_vector(to_unsigned(1280, 14));
    signal TbCfgFiltBase : std_logic_vector(12 downto 0) := std_logic_vector(to_unsigned(16#0200#, 13));
    signal TbCfgRdIdx    : std_logic_vector(12 downto 0) := (others => '0');
    signal TbCfgIrqLevel : std_logic_vector(12 downto 0) := (others => '1');
    signal TbCmdLostClr  : std_logic                     := '0';
    signal TbBcActive    : std_logic                     := '0';
    signal TbMemInitDone : std_logic                     := '1';
    signal TbErrFlip     : std_logic_vector(43 downto 0) := (others => '0');
    signal TbErrValid    : std_logic_vector(1 downto 0)  := "00";

    -- Codec: bus enables and the transmit stream (own words, as the RT would send them)
    signal TbCfgBusEn : std_logic_vector(1 downto 0)  := "11";
    signal TbTxValid  : std_logic                     := '0';
    signal TbTxSync   : std_logic                     := '0';
    signal TbTxData   : std_logic_vector(15 downto 0) := (others => '0');
    signal TbTxLast   : std_logic                     := '0';
    signal TbTxBus    : std_logic                     := '0';
    signal TbTxReady  : std_logic;

    -- State outputs of the BM and the time tag of the harness
    signal TbStatActive : std_logic;
    signal TbStatWrIdx  : std_logic_vector(12 downto 0);
    signal TbStatLost   : std_logic_vector(15 downto 0);
    signal TbStatSeq    : std_logic_vector(15 downto 0);
    signal TbTimeTag    : std_logic_vector(31 downto 0) := (others => '0');

    -- Memory model
    type TbMemErr_t is (TbMemOk, TbMemSingle, TbMemDouble);

    -- TbWaitWorst: every request waits one cycle (a host access) and the memory serves no request of the BM for
    -- 20 cycles of every word time (the requests of the RT, o1553_bm architecture section 7). TbWaitStop: no request
    -- is served (a partner that holds the port for longer than a word time, BM-RG-05)
    type TbMemWait_t is (TbWaitNone, TbWaitRandom, TbWaitAlways, TbWaitWorst, TbWaitStop);

    constant TbMemWords_c : positive := 8192;
    constant TbMemLog_c   : positive := 65536;

    type TbMemArr_t is array (0 to TbMemWords_c - 1) of std_logic_vector(15 downto 0);

    type TbErrArr_t is array (0 to TbMemWords_c - 1) of TbMemErr_t;

    type TbTimeArr_t is array (0 to TbMemLog_c - 1) of time;

    -- Pattern of a word that depends on every address bit
    function tbPattern (
        addr : natural;
        seed : natural) return std_logic_vector;

    type TbMem_t is protected

        -- Pattern in every word, no errors, random waits, no regions, empty logs
        procedure clear (seed : natural);

        -- Accesses of the host (the test sequence)
        procedure hostWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0));

        impure function hostRead (addr : natural) return std_logic_vector;

        -- Error of the next reads of a word by the BM
        procedure setErr (
            addr : natural;
            err  : TbMemErr_t);

        procedure setWait (mode : TbMemWait_t);

        impure function getWait return TbMemWait_t;

        -- Regions of the BM: the ring (writes) and the filter table (reads) (BM-RG-04)
        procedure setRegions (
            ringBase : natural;
            ringSize : natural;
            filtBase : natural);

        -- Accesses of the BM; ok is false for an access outside its region
        procedure bmWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0);
            t    : time;
            ok   : out boolean);

        procedure bmRead (
            addr : natural;
            t    : time;
            data : out std_logic_vector(15 downto 0);
            ded  : out std_logic;
            ok   : out boolean);

        impure function wrCount return natural;
        impure function rdCount return natural;

        -- Time of write i of the BM
        impure function wrTime (i : natural) return time;

    end protected;

    -- Events of the BM
    type TbEvKind_t is (TbEvRecord, TbEvOverflow, TbEvLevel);

    constant TbEvLog_c : positive := 4096;

    type TbTimeLog_t is array (0 to TbEvLog_c - 1) of time;

    type TbBmEv_t is protected

        procedure push (
            kind : TbEvKind_t;
            t    : time);

        impure function count (kind : TbEvKind_t) return natural;

        impure function get (
            kind : TbEvKind_t;
            i    : natural) return time;

        procedure clear;

    end protected;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_bm_tb_pkg is

    function tbPattern (
        addr : natural;
        seed : natural) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned((addr * 40503 + seed * 7919 + 12345) mod 65536, 16));
    end function;

    type TbMem_t is protected body

        variable Mem_v      : TbMemArr_t;
        variable Err_v      : TbErrArr_t;
        variable Wait_v     : TbMemWait_t := TbWaitRandom;
        variable RingBase_v : natural     := 0;
        variable RingSize_v : natural     := 0;
        variable FiltBase_v : integer     := -1;
        variable WrCnt_v    : natural     := 0;
        variable RdCnt_v    : natural     := 0;
        variable WrT_v      : TbTimeArr_t;

        procedure clear (seed : natural) is
        begin

            for a in 0 to TbMemWords_c - 1 loop
                Mem_v(a) := tbPattern(a, seed);
                Err_v(a) := TbMemOk;
            end loop;

            Wait_v     := TbWaitRandom;
            RingBase_v := 0;
            RingSize_v := 0;
            FiltBase_v := -1;
            WrCnt_v    := 0;
            RdCnt_v    := 0;
        end procedure;

        procedure hostWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0)) is
        begin
            Mem_v(addr mod TbMemWords_c) := data;
        end procedure;

        impure function hostRead (addr : natural) return std_logic_vector is
        begin
            return Mem_v(addr mod TbMemWords_c);
        end function;

        procedure setErr (
            addr : natural;
            err  : TbMemErr_t) is
        begin
            Err_v(addr mod TbMemWords_c) := err;
        end procedure;

        procedure setWait (mode : TbMemWait_t) is
        begin
            Wait_v := mode;
        end procedure;

        impure function getWait return TbMemWait_t is
        begin
            return Wait_v;
        end function;

        procedure setRegions (
            ringBase : natural;
            ringSize : natural;
            filtBase : natural) is
        begin
            RingBase_v := ringBase;
            RingSize_v := ringSize;
            FiltBase_v := filtBase;
        end procedure;

        procedure bmWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0);
            t    : time;
            ok   : out boolean) is
        begin
            ok                            := (addr - RingBase_v) mod TbMemWords_c < RingSize_v;
            Mem_v(addr)                   := data;
            WrT_v(WrCnt_v mod TbMemLog_c) := t;
            WrCnt_v                       := WrCnt_v + 1;
        end procedure;

        procedure bmRead (
            addr : natural;
            t    : time;
            data : out std_logic_vector(15 downto 0);
            ded  : out std_logic;
            ok   : out boolean) is
        begin
            ok      := FiltBase_v >= 0 and addr >= FiltBase_v and addr < FiltBase_v + 256;
            data    := Mem_v(addr);
            ded     := '0';
            RdCnt_v := RdCnt_v + 1;
            if Err_v(addr) = TbMemDouble then
                data := Mem_v(addr) xor x"0003";
                ded  := '1';
            end if;
        end procedure;

        impure function wrCount return natural is
        begin
            return WrCnt_v;
        end function;

        impure function wrTime (i : natural) return time is
        begin
            return WrT_v(i mod TbMemLog_c);
        end function;

        impure function rdCount return natural is
        begin
            return RdCnt_v;
        end function;

    end protected body;

    type TbBmEv_t is protected body

        type LogArr_t is array (TbEvKind_t) of TbTimeLog_t;

        type CntArr_t is array (TbEvKind_t) of natural;

        variable Log_v : LogArr_t;
        variable Cnt_v : CntArr_t := (others => 0);

        procedure push (
            kind : TbEvKind_t;
            t    : time) is
        begin
            if Cnt_v(kind) < TbEvLog_c then
                Log_v(kind)(Cnt_v(kind)) := t;
            end if;
            Cnt_v(kind) := Cnt_v(kind) + 1;
        end procedure;

        impure function count (kind : TbEvKind_t) return natural is
        begin
            return Cnt_v(kind);
        end function;

        impure function get (
            kind : TbEvKind_t;
            i    : natural) return time is
        begin
            return Log_v(kind)(i mod TbEvLog_c);
        end function;

        procedure clear is
        begin
            Cnt_v := (others => 0);
        end procedure;

    end protected body;

end package body;
