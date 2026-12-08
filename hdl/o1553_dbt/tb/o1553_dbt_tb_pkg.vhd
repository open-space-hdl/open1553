---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Signals between the test sequence and the harness of the o1553_dbt testbench, the addresses of the
-- memory map (o1553_rt architecture section 4.1, written here from the document), the protected type
-- of the memory model with a port for the RT and a port for DB-1 (content, error injection, the check
-- of every access of DB-1 against its regions, DB-RG-03) and the load of the DB-1 port.
--
-- Documentation: hdl/o1553_dbt/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_dbt_tb_pkg is

    -- Clock (harness) and reset (test sequence)
    signal TbClk : std_logic := '0';
    signal TbRst : std_logic := '1';

    -- RT: address and the configuration the bench keeps (the register file role)
    signal TbRtAddr      : std_logic_vector(4 downto 0)  := "00101";
    signal TbRtAddrPar   : std_logic                     := '1';
    signal TbCfgRtEn     : std_logic                     := '1';
    signal TbCfgRespTime : std_logic_vector(15 downto 0) := (others => '0');
    signal TbMemInitDone : std_logic                     := '0';
    signal TbBcActive    : std_logic                     := '0';

    -- Configuration and commands of DB-1 (architecture section 3)
    signal TbCfgEn        : std_logic                     := '0';
    signal TbCfgM1En      : std_logic                     := '0';
    signal TbCfgM1Sa      : std_logic_vector(4 downto 0)  := "01011";
    signal TbCfgRingBase  : std_logic_vector(12 downto 0) := (others => '0');
    signal TbCfgRingSize  : std_logic_vector(13 downto 0) := (others => '0');
    signal TbCfgRdIdx     : std_logic_vector(12 downto 0) := (others => '0');
    signal TbCfgAcqBase   : std_logic_vector(12 downto 0) := (others => '0');
    signal TbCfgAcqSize   : std_logic_vector(11 downto 0) := (others => '0');
    signal TbCfgAcqQos    : std_logic                     := '0';
    signal TbCfgAcqMode   : std_logic                     := '0';
    signal TbCmdAcqSubmit : std_logic                     := '0';
    signal TbCmdAcqReset  : std_logic                     := '0';
    signal TbCmdClr       : std_logic                     := '0';

    -- State outputs of DB-1, driven through the harness
    signal TbStatActive     : std_logic;
    signal TbStatDtdPending : std_logic;
    signal TbStatDistResult : std_logic_vector(2 downto 0);
    signal TbStatAcqState   : std_logic_vector(1 downto 0);
    signal TbStatAcqResult  : std_logic_vector(3 downto 0);
    signal TbStatLate       : std_logic;
    signal TbStatDed        : std_logic;
    signal TbStatRefused    : std_logic;
    signal TbStatDtcCount   : std_logic_vector(7 downto 0);
    signal TbStatAbc        : std_logic_vector(7 downto 0);
    signal TbStatFrames     : std_logic_vector(7 downto 0);
    signal TbStatWrIdx      : std_logic_vector(12 downto 0);
    signal TbStatLost       : std_logic_vector(15 downto 0);

    -- Events of DB-1 counted by the harness, and the frame synchronizations of the RT
    signal TbNumBlock   : natural := 0;
    signal TbNumLength  : natural := 0;
    signal TbNumAcqDone : natural := 0;
    signal TbNumReset   : natural := 0;
    signal TbNumOvf     : natural := 0;
    signal TbNumFrame   : natural := 0;

    -- Load of the DB-1 port of the memory model: none, ready at random, or a window of Win cycles whose first
    -- Busy cycles serve the ports of higher priority and whose other cycles accept one request of DB-1 every
    -- second cycle (one host access before each, D8)
    type TbLoad_t is (TbLoadNone, TbLoadRandom, TbLoadWindow);

    signal TbLoad     : TbLoad_t := TbLoadNone;
    signal TbLoadWin  : positive := 320;
    signal TbLoadBusy : natural  := 0;
    -- Log of every request of DB-1 the memory takes (the measurement of the timing budget, verification report)
    signal TbMemLog   : boolean := false;
    -- Random wait cycles on the RT port (at most one per request, D8)
    signal TbRtWait   : boolean := false;
    -- The reads of DB-WA-01 on the path of a decision (TC-DB-09): armed by the test sequence, the harness counts
    -- from the first read of the frame round after the next frame synchronization (the count of SA 11; a job in
    -- progress at the frame synchronization ends before it) to the read of the receive status word of SA 26 (the
    -- last status word of a mode 0 block of 1024 bytes, before its decision) the reads of the message counts of SA 27
    -- (outside the sequence-locked read of a DTD), 28 and 1 receive
    signal TbWaArm    : boolean := false;
    signal TbWaDone   : boolean := false;
    signal TbWaN27    : natural := 0;
    signal TbWaN28    : natural := 0;
    signal TbWaN1     : natural := 0;
    -- Every read of DB-1 the memory takes: its address and the number of reads (the test sequence waits for the read
    -- of a chosen word)
    signal TbDbRdAddr : natural := 0;
    signal TbDbRdNum  : natural := 0;

    -- Memory map (o1553_rt architecture section 4.1)
    function tbDescAddr (
        tr   : std_logic;
        sa   : natural;
        word : natural) return natural;

    function tbBufAddr (
        tr   : std_logic;
        sa   : natural;
        buf  : natural;
        word : natural) return natural;

    -- Fill pattern of the memory model: different for every address and seed
    function tbPattern (
        addr : natural;
        seed : natural) return std_logic_vector;

    -- Error injection of the memory model: a double error returns the word with bits 1 and 0 inverted, a double
    -- error in two check bits the word unchanged, both with the double error flag
    type TbMemErr_t is (TbMemOk, TbMemSingle, TbMemDouble, TbMemDoubleCheck);

    constant TbMemWords_c : positive := 8192;
    constant TbMemLog_c   : positive := 16384;

    type TbMemArr_t is array (0 to TbMemWords_c - 1) of std_logic_vector(15 downto 0);

    type TbErrArr_t is array (0 to TbMemWords_c - 1) of TbMemErr_t;

    type TbNatLog_t is array (0 to TbMemLog_c - 1) of natural;

    type TbTimeLog_t is array (0 to TbMemLog_c - 1) of time;

    type TbMem_t is protected

        -- Fills every word with the pattern of seed, then sets the descriptors to 0 (transmit buffer 0, no
        -- record, no interrupt, nothing published) and every entry of the illegal command tables to "all legal";
        -- clears the errors, the regions of DB-1 and the logs
        procedure clear (seed : natural);

        -- Host accesses (no check)
        procedure hostWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0));

        impure function hostRead (addr : natural) return std_logic_vector;

        procedure setErr (
            addr : natural;
            err  : TbMemErr_t);

        -- Regions of DB-1 (DB-RG-03): the ring and the acquisition buffer
        procedure setRegions (
            ringBase : natural;
            ringSize : natural;
            acqBase  : natural;
            acqWords : natural);

        -- Accesses of the RT: a read returns the data and the double error flag (a double error returns corrupted
        -- data); a write clears an injected error of its word
        procedure rtRead (
            addr : natural;
            data : out std_logic_vector(15 downto 0);
            ded  : out std_logic);

        procedure rtWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0));

        -- Accesses of DB-1, checked against DB-RG-03; ok is false for an access outside the regions
        procedure dbtRead (
            addr : natural;
            t    : time;
            data : out std_logic_vector(15 downto 0);
            ded  : out std_logic;
            ok   : out boolean);

        procedure dbtWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0);
            t    : time;
            ok   : out boolean);

        -- Logs of the accesses of DB-1
        impure function dbtWrCount return natural;
        impure function dbtWrAddr (i : natural) return natural;
        impure function dbtWrTime (i : natural) return time;
        impure function dbtRdCount return natural;
        impure function dbtRdAddr (i : natural) return natural;

    end protected;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_dbt_tb_pkg is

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

    function tbBufAddr (
        tr   : std_logic;
        sa   : natural;
        buf  : natural;
        word : natural) return natural is
    begin
        return 16#1000# + trNum(tr) * 2048 + sa * 64 + buf * 32 + word;
    end function;

    function tbPattern (
        addr : natural;
        seed : natural) return std_logic_vector is
    begin
        -- An odd factor maps the 13 address bits to distinct values; the seed shifts the whole pattern
        return std_logic_vector(to_unsigned((addr * 40503 + seed * 7919 + 4660) mod 65536, 16));
    end function;

    -- Word a lies in the region of s words from base, modulo the memory
    function inRegion (
        a    : natural;
        base : natural;
        s    : natural) return boolean is
    begin
        return s > 0 and (a - base) mod TbMemWords_c < s;
    end function;

    type TbMem_t is protected body

        variable Mem_v    : TbMemArr_t;
        variable Err_v    : TbErrArr_t;
        variable RingB_v  : natural := 0;
        variable RingS_v  : natural := 0;
        variable AcqB_v   : natural := 0;
        variable AcqS_v   : natural := 0;
        variable WrCnt_v  : natural := 0;
        variable WrAddr_v : TbNatLog_t;
        variable WrTime_v : TbTimeLog_t;
        variable RdCnt_v  : natural := 0;
        variable RdAddr_v : TbNatLog_t;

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

            RingB_v := 0;
            RingS_v := 0;
            AcqB_v  := 0;
            AcqS_v  := 0;
            WrCnt_v := 0;
            RdCnt_v := 0;
        end procedure;

        procedure hostWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0)) is
        begin
            Mem_v(addr mod TbMemWords_c) := data;
            Err_v(addr mod TbMemWords_c) := TbMemOk;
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

        procedure setRegions (
            ringBase : natural;
            ringSize : natural;
            acqBase  : natural;
            acqWords : natural) is
        begin
            RingB_v := ringBase;
            RingS_v := ringSize;
            AcqB_v  := acqBase;
            AcqS_v  := acqWords;
        end procedure;

        procedure readWord (
            addr : natural;
            data : out std_logic_vector(15 downto 0);
            ded  : out std_logic) is
        begin
            data := Mem_v(addr);
            ded  := '0';
            if Err_v(addr) = TbMemDouble then
                data := Mem_v(addr) xor x"0003";
                ded  := '1';
            elsif Err_v(addr) = TbMemDoubleCheck then
                ded := '1';
            end if;
        end procedure;

        procedure rtRead (
            addr : natural;
            data : out std_logic_vector(15 downto 0);
            ded  : out std_logic) is
        begin
            readWord(addr, data, ded);
        end procedure;

        procedure rtWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0)) is
        begin
            Mem_v(addr) := data;
            Err_v(addr) := TbMemOk;
        end procedure;

        procedure dbtRead (
            addr : natural;
            t    : time;
            data : out std_logic_vector(15 downto 0);
            ded  : out std_logic;
            ok   : out boolean) is
            variable Sa_v : natural;
            variable Ok_v : boolean;
        begin
            readWord(addr, data, ded);
            Ok_v := false;
            -- Receive descriptors (status word, message count) and receive buffers of SA 1 and 11 to 28
            if addr < 16#0080# then
                Sa_v := addr / 4;
                Ok_v := (Sa_v = 1 or (Sa_v >= 11 and Sa_v <= 28)) and (addr mod 4 = 1 or addr mod 4 = 2);
            elsif addr < 16#0100# then
                -- Control words of the transmit subaddresses 11 to 28
                Sa_v := (addr - 16#0080#) / 4;
                Ok_v := Sa_v >= 11 and Sa_v <= 28 and addr mod 4 = 0;
            elsif addr >= 16#1000# and addr < 16#1800# then
                Sa_v := (addr - 16#1000#) / 64;
                Ok_v := Sa_v = 1 or (Sa_v >= 11 and Sa_v <= 28);
            end if;
            Ok_v := Ok_v or inRegion(addr, AcqB_v, AcqS_v) or inRegion(addr, RingB_v, RingS_v);
            ok   := Ok_v;
            if RdCnt_v < TbMemLog_c then
                RdAddr_v(RdCnt_v) := addr;
                RdCnt_v           := RdCnt_v + 1;
            end if;
        end procedure;

        procedure dbtWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0);
            t    : time;
            ok   : out boolean) is
            variable Sa_v : natural;
            variable Ok_v : boolean;
        begin
            Ok_v := false;
            if addr >= 16#0080# and addr < 16#0100# then
                Sa_v := (addr - 16#0080#) / 4;
                Ok_v := Sa_v >= 11 and Sa_v <= 28 and addr mod 4 = 0;
            elsif addr >= 16#1800# then
                Sa_v := (addr - 16#1800#) / 64;
                Ok_v := Sa_v >= 11 and Sa_v <= 28;
            end if;
            Ok_v        := Ok_v or inRegion(addr, RingB_v, RingS_v);
            ok          := Ok_v;
            Mem_v(addr) := data;
            Err_v(addr) := TbMemOk;
            if WrCnt_v < TbMemLog_c then
                WrAddr_v(WrCnt_v) := addr;
                WrTime_v(WrCnt_v) := t;
                WrCnt_v           := WrCnt_v + 1;
            end if;
        end procedure;

        impure function dbtWrCount return natural is
        begin
            return WrCnt_v;
        end function;

        impure function dbtWrAddr (i : natural) return natural is
        begin
            return WrAddr_v(i);
        end function;

        impure function dbtWrTime (i : natural) return time is
        begin
            return WrTime_v(i);
        end function;

        impure function dbtRdCount return natural is
        begin
            return RdCnt_v;
        end function;

        impure function dbtRdAddr (i : natural) return natural is
        begin
            return RdAddr_v(i);
        end function;

    end protected body;

end package body;
