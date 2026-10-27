---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Package of the o1553_bc testbench: signals between the test sequence and the harness, the memory
-- model of the memory port (ownership of every word, publication order, error injection, wait cycles,
-- access logs) and the log of the outputs of the BC.
--
-- Documentation: hdl/o1553_bc/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_bc_tb_pkg is

    signal TbClk : std_logic := '0';
    signal TbRst : std_logic := '1';

    -- Configuration and commands (o1553_bc architecture section 3)
    signal TbCfgRtEn        : std_logic                     := '0';
    signal TbCfgLogErrors   : std_logic                     := '1';
    signal TbCfgProfile     : std_logic_vector(1 downto 0)  := "00";
    signal TbCfgTimeSync    : std_logic                     := '0';
    signal TbCfgTickSrc     : std_logic                     := '0';
    signal TbCfgFrames      : std_logic_vector(8 downto 0)  := std_logic_vector(to_unsigned(4, 9));
    signal TbCfgFrameTime   : std_logic_vector(19 downto 0) := std_logic_vector(to_unsigned(2000, 20));
    signal TbCfgTickTimeout : std_logic_vector(23 downto 0) := std_logic_vector(to_unsigned(20000, 24));
    signal TbCfgTsDelay     : std_logic_vector(15 downto 0) := std_logic_vector(to_unsigned(200, 16));
    signal TbCfgLatchTime   : std_logic_vector(9 downto 0)  := std_logic_vector(to_unsigned(200, 10));
    signal TbCfgTimeout     : std_logic_vector(15 downto 0) := (others => '0');
    signal TbCfgGap         : std_logic_vector(15 downto 0) := (others => '0');
    signal TbCfgFrameTable  : std_logic_vector(12 downto 0) := std_logic_vector(to_unsigned(16#0200#, 13));
    signal TbCfgStatusTable : std_logic_vector(7 downto 0)  := std_logic_vector(to_unsigned(16#0300# / 32, 8));
    signal TbCfgRtBus       : std_logic_vector(31 downto 0) := (others => '0');
    signal TbCfgFrameRsvd   : std_logic_vector(7 downto 0)  := (others => '0');
    signal TbCmdStart       : std_logic                     := '0';
    signal TbCmdStop        : std_logic                     := '0';
    signal TbCmdTick        : std_logic                     := '0';
    signal TbCmdFsClr       : std_logic_vector(1 downto 0)  := "00";
    signal TbTick           : std_logic                     := '0';
    signal TbRoleFlip       : std_logic                     := '0';
    signal TbRtMsgActive    : std_logic                     := '0';
    signal TbMemInitDone    : std_logic                     := '1';
    -- Codec: bus enables; transmitter forced off as by the fail-safe timer
    signal TbCfgBusEn       : std_logic_vector(1 downto 0) := "11";
    signal TbForceTxOff     : std_logic_vector(1 downto 0) := "00";
    -- Transmission result forced to "ended after an underrun" ("01") or "aborted" ("10"), results the codec does
    -- not produce with this BC; "00": the result of the codec
    signal TbForceTxResult  : std_logic_vector(1 downto 0) := "00";
    -- Shutdown commands of the codec (as the mode codes of an RT would give them)
    signal TbSdSet          : std_logic_vector(1 downto 0) := "00";
    signal TbSdClr          : std_logic_vector(1 downto 0) := "00";

    -- State outputs
    signal TbStatActive     : std_logic;
    signal TbStatState      : std_logic_vector(1 downto 0);
    signal TbStatFrameNum   : std_logic_vector(7 downto 0);
    signal TbStatFrameCount : std_logic_vector(15 downto 0);
    signal TbFrameSync      : std_logic;
    signal TbFrameNum       : std_logic_vector(7 downto 0);

    -- Host roles of the harness: event log index, time tag
    signal TbLogWrIdx : std_logic_vector(7 downto 0)  := (others => '0');
    signal TbTimeTag  : std_logic_vector(31 downto 0) := (others => '0');

    -- Memory model
    type TbMemErr_t is (TbMemOk, TbMemSingle, TbMemDouble);

    type TbMemWait_t is (TbWaitNone, TbWaitRandom, TbWaitAlways);

    -- Initial result word of a descriptor: code 15, which the BC never writes
    constant ResInit_c : std_logic_vector(15 downto 0) := x"000F";

    -- Owner of a memory word: nobody (the BC must not write it), the host, the BC
    type TbOwner_t is (TbOwnFree, TbOwnHost, TbOwnBc);

    constant TbMemWords_c : positive := 8192;
    constant TbMemLog_c   : positive := 16384;
    constant TbDescMax_c  : positive := 64;

    type TbMemArr_t is array (0 to TbMemWords_c - 1) of std_logic_vector(15 downto 0);

    type TbErrArr_t is array (0 to TbMemWords_c - 1) of TbMemErr_t;

    type TbOwnArr_t is array (0 to TbMemWords_c - 1) of TbOwner_t;

    type TbNatLog_t is array (0 to TbMemLog_c - 1) of natural;

    type TbDataLog_t is array (0 to TbMemLog_c - 1) of std_logic_vector(15 downto 0);

    type TbTimeLog_t is array (0 to TbMemLog_c - 1) of time;

    type TbDescReg_t is record
        Idx   : natural;
        Buf   : natural;
        N     : natural;
        Rx    : boolean; -- the BC receives data into the buffers
        ResWr : boolean; -- result word written since the last message count write
    end record;

    type TbDescArr_t is array (0 to TbDescMax_c - 1) of TbDescReg_t;

    -- Pattern of a word that depends on every address bit
    function tbPattern (
        addr : natural;
        seed : natural) return std_logic_vector;

    type TbMem_t is protected

        -- Fills every word with the pattern of seed; every word free, the event log owned by the BC; no errors, no
        -- wait cycles, no descriptors, empty logs
        procedure clear (seed : natural);

        -- Host write: the word becomes a word of the host
        procedure hostWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0));

        -- Initial value of a word of the BC
        procedure bcInit (
            addr : natural;
            data : std_logic_vector(15 downto 0));

        -- Host write of a word of the BC while the BC is inactive (the repair of a double error, user guide section
        -- 7): the word stays a word of the BC, and the write clears its injected error
        procedure hostRepair (
            addr : natural;
            data : std_logic_vector(15 downto 0));

        impure function hostRead (addr : natural) return std_logic_vector;

        -- Descriptor idx with its data buffers at buf, n words each; rx: the BC writes them
        procedure regDesc (
            idx : natural;
            buf : natural;
            n   : natural;
            rx  : boolean);

        procedure setErr (
            addr : natural;
            err  : TbMemErr_t);

        procedure setWait (mode : TbMemWait_t);

        impure function getWait return TbMemWait_t;

        -- Accesses of the BC: a read returns the data and the error flags; a write is checked against the owners,
        -- the published buffer and the publication order, and clears an injected error of its word
        procedure bcRead (
            addr : natural;
            t    : time;
            data : out std_logic_vector(15 downto 0);
            ded  : out std_logic);

        procedure bcWrite (
            addr   : natural;
            data   : std_logic_vector(15 downto 0);
            t      : time;
            logIdx : natural;
            ok     : out boolean);

        impure function wrCount return natural;
        impure function wrAddr (i : natural) return natural;
        impure function wrData (i : natural) return std_logic_vector;
        impure function wrTime (i : natural) return time;
        impure function rdCount return natural;
        impure function rdAddr (i : natural) return natural;
        impure function rdTime (i : natural) return time;

    end protected;

    -- Events of the BC outputs; T is the clock edge at which the output was set
    type TbEvKind_t is (
        TbEvFrame, TbEvBusy, TbEvNotSent, TbEvLate, TbEvTickMissing, TbEvTickEarly, TbEvListEnd, TbEvStopped,
        TbEvStartRefused, TbEvRoleErr, TbEvLogPush, TbEvFsClr, TbEvTxAbort, TbEvFrameSync,
        TbEvRxWord -- word event of the codec: Info = bus (7), sync (6), own (5), contiguous (4), error (2:0)
    );

    type TbEv_t is record
        Kind : TbEvKind_t;
        T    : time;
        Data : std_logic_vector(15 downto 0);
        Info : std_logic_vector(7 downto 0);
    end record;

    constant TbEvMax_c : positive := 4096;

    type TbEvArr_t is array (0 to TbEvMax_c - 1) of TbEv_t;

    type TbBcEv_t is protected

        procedure push (ev : TbEv_t);

        impure function count (kind : TbEvKind_t) return natural;

        impure function get (
            kind : TbEvKind_t;
            i    : natural) return TbEv_t;

        procedure clear;

    end protected;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_bc_tb_pkg is

    function tbPattern (
        addr : natural;
        seed : natural) return std_logic_vector is
    begin
        -- An odd factor maps the 13 address bits to distinct values; the seed shifts the whole pattern
        return std_logic_vector(to_unsigned((addr * 40503 + seed * 7919 + 4660) mod 65536, 16));
    end function;

    type TbMem_t is protected body

        variable Mem_v    : TbMemArr_t;
        variable Err_v    : TbErrArr_t;
        variable Own_v    : TbOwnArr_t;
        variable Wait_v   : TbMemWait_t := TbWaitRandom;
        variable Desc_v   : TbDescArr_t;
        variable NDesc_v  : natural     := 0;
        variable WrCnt_v  : natural     := 0;
        variable WrAddr_v : TbNatLog_t;
        variable WrData_v : TbDataLog_t;
        variable WrTime_v : TbTimeLog_t;
        variable RdCnt_v  : natural     := 0;
        variable RdAddr_v : TbNatLog_t;
        variable RdTime_v : TbTimeLog_t;

        procedure clear (seed : natural) is
        begin

            for a in 0 to TbMemWords_c - 1 loop
                Mem_v(a) := tbPattern(a, seed);
                Err_v(a) := TbMemOk;
                Own_v(a) := TbOwnFree;
            end loop;

            for a in 16#0800# to 16#0FFF# loop
                Own_v(a) := TbOwnBc;
            end loop;

            -- Host accesses hold requests back at random (verification plan section 1)
            Wait_v  := TbWaitRandom;
            NDesc_v := 0;
            WrCnt_v := 0;
            RdCnt_v := 0;
        end procedure;

        procedure hostWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0)) is
        begin
            Mem_v(addr) := data;
            Own_v(addr) := TbOwnHost;
        end procedure;

        procedure bcInit (
            addr : natural;
            data : std_logic_vector(15 downto 0)) is
        begin
            Mem_v(addr) := data;
            Own_v(addr) := TbOwnBc;
        end procedure;

        procedure hostRepair (
            addr : natural;
            data : std_logic_vector(15 downto 0)) is
        begin
            Mem_v(addr) := data;
            Err_v(addr) := TbMemOk;
        end procedure;

        impure function hostRead (addr : natural) return std_logic_vector is
        begin
            return Mem_v(addr);
        end function;

        procedure regDesc (
            idx : natural;
            buf : natural;
            n   : natural;
            rx  : boolean) is
        begin

            for i in 0 to NDesc_v - 1 loop
                if Desc_v(i).Idx = idx then
                    Desc_v(i) := (Idx => idx,
                                  Buf => buf,
                                  N => n,
                                  Rx => rx,
                                  ResWr => false);
                    return;
                end if;
            end loop;

            assert NDesc_v < TbDescMax_c
                report "o1553_bc_tb_pkg: too many descriptors"
                severity failure;
            Desc_v(NDesc_v) := (Idx => idx,
                                Buf => buf,
                                N => n,
                                Rx => rx,
                                ResWr => false);
            NDesc_v         := NDesc_v + 1;
        end procedure;

        procedure setErr (
            addr : natural;
            err  : TbMemErr_t) is
        begin
            Err_v(addr) := err;
        end procedure;

        procedure setWait (mode : TbMemWait_t) is
        begin
            Wait_v := mode;
        end procedure;

        impure function getWait return TbMemWait_t is
        begin
            return Wait_v;
        end function;

        procedure bcRead (
            addr : natural;
            t    : time;
            data : out std_logic_vector(15 downto 0);
            ded  : out std_logic) is
        begin
            data := Mem_v(addr);
            ded  := '0';
            if Err_v(addr) = TbMemDouble then
                data := Mem_v(addr) xor x"8001";
                ded  := '1';
            end if;
            if RdCnt_v < TbMemLog_c then
                RdAddr_v(RdCnt_v) := addr;
                RdTime_v(RdCnt_v) := t;
                RdCnt_v           := RdCnt_v + 1;
            end if;
        end procedure;

        procedure bcWrite (
            addr   : natural;
            data   : std_logic_vector(15 downto 0);
            t      : time;
            logIdx : natural;
            ok     : out boolean) is
            variable Pub_v : natural;
            variable D_v   : natural;
        begin
            ok := Own_v(addr) = TbOwnBc;
            if addr >= 16#0800# and addr < 16#1000# then
                -- Event log: only the record at the index of the event log
                ok := (addr - 16#0800#) / 8 = logIdx;
            end if;

            for i in 0 to NDesc_v - 1 loop
                D_v := Desc_v(i).Idx * 16;
                -- Receive buffers: never the published one (D9)
                if Desc_v(i).Rx and addr >= Desc_v(i).Buf and addr < Desc_v(i).Buf + 2 * Desc_v(i).N then
                    Pub_v := 1 when Mem_v(D_v + 8)(6) = '1' else 0;
                    ok    := ok and (addr - Desc_v(i).Buf) / Desc_v(i).N /= Pub_v;
                end if;
                -- Publication order: result word, then message count (BC-DX-02)
                if addr = D_v + 8 then
                    Desc_v(i).ResWr := true;
                elsif addr = D_v + 11 then
                    ok              := ok and Desc_v(i).ResWr;
                    Desc_v(i).ResWr := false;
                end if;
            end loop;

            Mem_v(addr) := data;
            Err_v(addr) := TbMemOk;
            if WrCnt_v < TbMemLog_c then
                WrAddr_v(WrCnt_v) := addr;
                WrData_v(WrCnt_v) := data;
                WrTime_v(WrCnt_v) := t;
                WrCnt_v           := WrCnt_v + 1;
            end if;
        end procedure;

        impure function wrCount return natural is
        begin
            return WrCnt_v;
        end function;

        impure function wrAddr (i : natural) return natural is
        begin
            return WrAddr_v(i);
        end function;

        impure function wrData (i : natural) return std_logic_vector is
        begin
            return WrData_v(i);
        end function;

        impure function wrTime (i : natural) return time is
        begin
            return WrTime_v(i);
        end function;

        impure function rdCount return natural is
        begin
            return RdCnt_v;
        end function;

        impure function rdAddr (i : natural) return natural is
        begin
            return RdAddr_v(i);
        end function;

        impure function rdTime (i : natural) return time is
        begin
            return RdTime_v(i);
        end function;

    end protected body;

    type TbBcEv_t is protected body

        variable Ev_v  : TbEvArr_t;
        variable Cnt_v : natural := 0;

        procedure push (ev : TbEv_t) is
        begin
            assert Cnt_v < TbEvMax_c
                report "o1553_bc_tb_pkg: event log full"
                severity failure;
            Ev_v(Cnt_v) := ev;
            Cnt_v       := Cnt_v + 1;
        end procedure;

        impure function count (kind : TbEvKind_t) return natural is
            variable N_v : natural := 0;
        begin

            for i in 0 to Cnt_v - 1 loop
                if Ev_v(i).Kind = kind then
                    N_v := N_v + 1;
                end if;
            end loop;

            return N_v;
        end function;

        impure function get (
            kind : TbEvKind_t;
            i    : natural) return TbEv_t is
            variable N_v : natural := 0;
        begin

            for k in 0 to Cnt_v - 1 loop
                if Ev_v(k).Kind = kind then
                    if N_v = i then
                        return Ev_v(k);
                    end if;
                    N_v := N_v + 1;
                end if;
            end loop;

            return (Kind => kind, T => 0 ns, Data => x"0000", Info => x"00");
        end function;

        procedure clear is
        begin
            Cnt_v := 0;
        end procedure;

    end protected body;

end package body;
