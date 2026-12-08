---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Signals between the test sequence and the harness of the o1553_rt testbench, the addresses of the
-- memory map (architecture section 4.1, written here from the document, not taken from the RTL), the
-- protected type of the memory model (content, error injection, wait cycles, ownership check of every
-- write of the RT) and the protected type of the log of the RT outputs.
--
-- Documentation: hdl/o1553_rt/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_rt_tb_pkg is

    -- Clock (harness) and reset (test sequence)
    signal TbClk : std_logic := '0';
    signal TbRst : std_logic := '1';

    -- Configuration of the RT, driven by the test sequence (the register file role)
    signal TbCfgRtEn       : std_logic                     := '1';
    signal TbCfgBcstEn     : std_logic                     := '1';
    signal TbCfgIllegalEn  : std_logic                     := '1';
    signal TbCfgLogErrors  : std_logic                     := '1';
    signal TbCfgRespTime   : std_logic_vector(15 downto 0) := (others => '0');
    signal TbCfgServiceReq : std_logic                     := '0';
    signal TbCfgBusy       : std_logic                     := '0';
    signal TbCfgSubsysFlag : std_logic                     := '0';
    signal TbCfgTermFlag   : std_logic                     := '0';
    signal TbCfgVector     : std_logic_vector(15 downto 0) := (others => '0');
    signal TbCfgBitHost    : std_logic_vector(7 downto 0)  := (others => '0');
    signal TbCfgBitClr     : std_logic_vector(7 downto 0)  := (others => '0');
    signal TbCfgWrapEn     : std_logic                     := '1';
    signal TbCfgTimeEn     : std_logic                     := '1';
    signal TbCfgFrameEn    : std_logic                     := '1';
    signal TbCfgHealthEn   : std_logic                     := '1';
    signal TbCfgHealthSet  : std_logic_vector(15 downto 0) := (others => '0');
    signal TbCfgAddrCheck  : std_logic                     := '0';
    signal TbEccDed        : std_logic                     := '0';
    signal TbMemInitDone   : std_logic                     := '0';
    signal TbRtAddr        : std_logic_vector(4 downto 0)  := "00101";
    signal TbRtAddrPar     : std_logic                     := '1';

    -- Configuration of the codec and the fail-safe state seen by the RT (ORed with that of the codec)
    signal TbCfgBusEn   : std_logic_vector(1 downto 0) := "11";
    signal TbCfgMonEn   : std_logic                    := '0';
    signal TbForceFs    : std_logic_vector(1 downto 0) := "00";
    -- Fault of the partner: the RT sees "ended after an underrun" as the result of the transmissions
    signal TbForceTxErr : std_logic := '0';

    -- State outputs of the RT and of the codec, driven through the harness
    signal TbStatAddr        : std_logic_vector(4 downto 0);
    signal TbStatAddrValid   : std_logic;
    signal TbStatAddrErr     : std_logic_vector(1 downto 0);
    signal TbStatStatusWord  : std_logic_vector(15 downto 0);
    signal TbStatLastCmd     : std_logic_vector(15 downto 0);
    signal TbStatBit         : std_logic_vector(15 downto 0);
    signal TbStatTfInhibit   : std_logic;
    signal TbStatHealth      : std_logic_vector(15 downto 0);
    signal TbStatFrame       : std_logic_vector(7 downto 0);
    signal TbStatTxInUse     : std_logic;
    signal TbStatTxInUseSa   : std_logic_vector(4 downto 0);
    signal TbStatTxInUseBuf  : std_logic;
    signal TbStatTxInUsePend : std_logic;
    signal TbStatMsgActive   : std_logic;
    signal TbStatShutdown    : std_logic_vector(1 downto 0);

    -- Event log pointer (the host advances it at every Log_Push) and time base in microseconds (harness)
    signal TbLogWrIdx : std_logic_vector(7 downto 0)  := (others => '0');
    signal TbTimeTag  : std_logic_vector(31 downto 0) := (others => '0');

    -- Request pattern of the RT on the memory port while the memory model inserts no wait cycle (harness): the
    -- longest run of requests in consecutive cycles and the most requests in any 64 consecutive cycles
    signal TbMemRunMax : natural := 0;
    signal TbMemWinMax : natural := 0;

    -- Memory map (architecture section 4.1)
    function tbDescAddr (
        tr   : std_logic;
        sa   : natural;
        word : natural) return natural;

    function tbTableAddr (
        tr   : std_logic;
        sa   : natural;
        word : natural) return natural;

    function tbBufAddr (
        tr   : std_logic;
        sa   : natural;
        buf  : natural;
        word : natural) return natural;

    function tbLogAddr (
        idx  : natural;
        word : natural) return natural;

    -- Fill pattern of the memory model: different for every address and seed
    function tbPattern (
        addr : natural;
        seed : natural) return std_logic_vector;

    -- Error injection of the memory model
    type TbMemErr_t is (TbMemOk, TbMemSingle, TbMemDouble);

    -- Bits that a double error flips in the data returned with it: the default, and a set of patterns that together
    -- flip every bit of a word (in a receive status word: buffer, word count, broadcast flag and the bits '0')
    constant TbDedDefault_c : std_logic_vector(15 downto 0) := x"8001";

    type TbDedPatterns_t is array (0 to 7) of std_logic_vector(15 downto 0);

    constant TbDedPatterns_c : TbDedPatterns_t := (x"0003", x"000C", x"0030", x"00C0", x"0300", x"0C00", x"3000",
                                                   x"C000");

    -- Wait cycles of the memory port: none, 0 or 1 at random, 1 for every request
    type TbMemWait_t is (TbWaitNone, TbWaitRandom, TbWaitAlways);

    constant TbMemWords_c : positive := 8192;
    constant TbMemLog_c   : positive := 8192;

    type TbMemArr_t is array (0 to TbMemWords_c - 1) of std_logic_vector(15 downto 0);

    type TbErrArr_t is array (0 to TbMemWords_c - 1) of TbMemErr_t;

    type TbNatLog_t is array (0 to TbMemLog_c - 1) of natural;

    type TbDataLog_t is array (0 to TbMemLog_c - 1) of std_logic_vector(15 downto 0);

    type TbTimeLog_t is array (0 to TbMemLog_c - 1) of time;

    type TbBoolArr64_t is array (0 to 63) of boolean;

    type TbMem_t is protected

        -- Fills every word with the pattern of seed, then sets the descriptors to 0 (control words: transmit
        -- buffer 0, no record, no interrupt; nothing published) and every table entry to "all legal"; clears the
        -- errors, the wait mode and the access logs
        procedure clear (seed : natural);

        -- Host accesses (no ownership check, no wait)
        procedure hostWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0));

        impure function hostRead (addr : natural) return std_logic_vector;

        procedure setErr (
            addr : natural;
            err  : TbMemErr_t);

        -- The bits that every double error flips from now on (TbDedDefault_c after clear)
        procedure setDedPattern (pattern : std_logic_vector(15 downto 0));

        procedure setWait (mode : TbMemWait_t);

        impure function getWait return TbMemWait_t;

        -- Accesses of the RT: a read returns the data and the error flags (a double error returns corrupted
        -- data); a write is checked against the ownership rules of D9, a message count write also against the order
        -- of D9 (the status word of its descriptor written before it), and clears an injected error of its word
        procedure rtRead (
            addr : natural;
            t    : time;
            data : out std_logic_vector(15 downto 0);
            sec  : out std_logic;
            ded  : out std_logic);

        procedure rtWrite (
            addr   : natural;
            data   : std_logic_vector(15 downto 0);
            t      : time;
            logIdx : natural;
            ok     : out boolean);

        -- Logs of the RT accesses
        impure function wrCount return natural;
        impure function wrAddr (i : natural) return natural;
        impure function wrData (i : natural) return std_logic_vector;
        impure function wrTime (i : natural) return time;
        impure function rdCount return natural;
        impure function rdAddr (i : natural) return natural;
        impure function rdTime (i : natural) return time;

    end protected;

    -- Events of the RT outputs; T is the clock edge at which the output register was set
    type TbEvKind_t is (
        TbEvLogPush,                                             -- Data: record index (7:0), interrupt (8)
        TbEvTimeSync, TbEvFrameSync, TbEvResetReq, TbEvSelfTest, -- FrameSync: Data = Rt_SyncData
        TbEvSdSet, TbEvSdClr, TbEvFsClr,                         -- B: bus
        -- InUseOn: Data = pending (6), buffer (5), subaddress (4:0); InUseKnown (buffer no longer pending): buffer,
        -- subaddress
        TbEvTxAbort, TbEvInUseOn, TbEvInUseOff, TbEvInUseKnown
    );

    type TbEv_t is record
        Kind : TbEvKind_t;
        T    : time;
        B    : natural;
        Data : std_logic_vector(15 downto 0);
    end record;

    constant TbEvMax_c : positive := 4096;

    type TbEvArr_t is array (0 to TbEvMax_c - 1) of TbEv_t;

    type TbRtEv_t is protected

        procedure push (ev : TbEv_t);

        impure function count (kind : TbEvKind_t) return natural;

        -- Event i (from 0) of a kind
        impure function get (
            kind : TbEvKind_t;
            i    : natural) return TbEv_t;

        procedure clear;

    end protected;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_rt_tb_pkg is

    function trNum (tr : std_logic) return natural is
    begin
        if tr = '1' then
            return 1;
        end if;
        return 0;
    end function;

    function tbDescAddr (
        tr   : std_logic;
        sa   : natural;
        word : natural) return natural is
    begin
        return 16#0000# + trNum(tr) * 128 + sa * 4 + word;
    end function;

    function tbTableAddr (
        tr   : std_logic;
        sa   : natural;
        word : natural) return natural is
    begin
        return 16#0100# + trNum(tr) * 128 + sa * 4 + word;
    end function;

    function tbBufAddr (
        tr   : std_logic;
        sa   : natural;
        buf  : natural;
        word : natural) return natural is
    begin
        return 16#1000# + trNum(tr) * 2048 + sa * 64 + buf * 32 + word;
    end function;

    function tbLogAddr (
        idx  : natural;
        word : natural) return natural is
    begin
        return 16#0800# + idx * 8 + word;
    end function;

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
        variable Wait_v   : TbMemWait_t := TbWaitNone;
        variable WrCnt_v  : natural     := 0;
        variable WrAddr_v : TbNatLog_t;
        variable WrData_v : TbDataLog_t;
        variable WrTime_v : TbTimeLog_t;
        variable RdCnt_v  : natural     := 0;
        variable RdAddr_v : TbNatLog_t;
        variable RdTime_v : TbTimeLog_t;
        -- Status word of a descriptor written since its last count write (index T/R x 32 + subaddress)
        variable StWr_v   : TbBoolArr64_t;
        variable DedPat_v : std_logic_vector(15 downto 0) := TbDedDefault_c;

        procedure clear (seed : natural) is
        begin

            for a in 0 to TbMemWords_c - 1 loop
                Mem_v(a) := tbPattern(a, seed);
                Err_v(a) := TbMemOk;
            end loop;

            for a in 16#0000# to 16#00FF# loop
                Mem_v(a) := x"0000";
            end loop;

            for a in 16#0100# to 16#01FF# loop
                Mem_v(a) := x"FFFF";
            end loop;

            Wait_v   := TbWaitNone;
            StWr_v   := (others => false);
            DedPat_v := TbDedDefault_c;
            WrCnt_v  := 0;
            RdCnt_v  := 0;
        end procedure;

        procedure hostWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0)) is
        begin
            Mem_v(addr) := data;
        end procedure;

        impure function hostRead (addr : natural) return std_logic_vector is
        begin
            return Mem_v(addr);
        end function;

        procedure setErr (
            addr : natural;
            err  : TbMemErr_t) is
        begin
            Err_v(addr) := err;
        end procedure;

        procedure setDedPattern (pattern : std_logic_vector(15 downto 0)) is
        begin
            DedPat_v := pattern;
        end procedure;

        procedure setWait (mode : TbMemWait_t) is
        begin
            Wait_v := mode;
        end procedure;

        impure function getWait return TbMemWait_t is
        begin
            return Wait_v;
        end function;

        procedure rtRead (
            addr : natural;
            t    : time;
            data : out std_logic_vector(15 downto 0);
            sec  : out std_logic;
            ded  : out std_logic) is
        begin
            data := Mem_v(addr);
            sec  := '0';
            ded  := '0';
            if Err_v(addr) = TbMemSingle then
                -- The decoder corrects the word
                sec := '1';
            elsif Err_v(addr) = TbMemDouble then
                data := Mem_v(addr) xor DedPat_v;
                ded  := '1';
            end if;
            if RdCnt_v < TbMemLog_c then
                RdAddr_v(RdCnt_v) := addr;
                RdTime_v(RdCnt_v) := t;
                RdCnt_v           := RdCnt_v + 1;
            end if;
        end procedure;

        procedure rtWrite (
            addr   : natural;
            data   : std_logic_vector(15 downto 0);
            t      : time;
            logIdx : natural;
            ok     : out boolean) is
            variable Sa_v  : natural;
            variable Buf_v : natural;
            variable Pub_v : natural;
        begin
            ok := false;
            if addr < 16#0100# then
                -- Descriptor: only the status word and the message count of a subaddress 1 to 30; the count after the
                -- status word of the same publication
                Sa_v             := (addr mod 128) / 4;
                ok               := (addr mod 4 = 1 or (addr mod 4 = 2 and StWr_v(addr / 4))) and Sa_v >= 1 and Sa_v <= 30;
                StWr_v(addr / 4) := addr mod 4 = 1;
            elsif addr >= 16#0800# and addr < 16#1000# then
                -- Event log: only the record at the index of the event log
                ok := (addr - 16#0800#) / 8 = logIdx;
            elsif addr >= 16#1000# and addr < 16#1800# then
                -- Receive buffer of a subaddress 1 to 30 that is not published
                Sa_v  := (addr - 16#1000#) / 64;
                Buf_v := ((addr - 16#1000#) / 32) mod 2;
                Pub_v := 1 when Mem_v(tbDescAddr('0', Sa_v, 1))(0) = '1' else 0;
                ok    := Sa_v >= 1 and Sa_v <= 30 and Buf_v /= Pub_v;
            end if;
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

    type TbRtEv_t is protected body

        variable Ev_v  : TbEvArr_t;
        variable Cnt_v : natural := 0;

        procedure push (ev : TbEv_t) is
        begin
            assert Cnt_v < TbEvMax_c
                report "o1553_rt_tb: event log full"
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

            for j in 0 to Cnt_v - 1 loop
                if Ev_v(j).Kind = kind then
                    if N_v = i then
                        return Ev_v(j);
                    end if;
                    N_v := N_v + 1;
                end if;
            end loop;

            report "o1553_rt_tb: event " & integer'image(i) & " of kind " & TbEvKind_t'image(kind) &
                   " not logged"
                severity failure;
            return Ev_v(0);
        end function;

        procedure clear is
        begin
            Cnt_v := 0;
        end procedure;

    end protected body;

end package body;
