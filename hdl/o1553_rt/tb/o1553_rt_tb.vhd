---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Testbench of o1553_rt: the test cases TC-RT-01 to TC-RT-21 of the verification plan, with the RT
-- connected to o1553_codec, the bus model of tb/ as bus controller and other terminal, and the memory
-- model of the harness as buffer memory.
--
-- Documentation: hdl/o1553_rt/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;
    use ieee.math_real.all;

library uvvm_util;
    context uvvm_util.uvvm_util_context;

library vunit_lib;
    context vunit_lib.vunit_context;

library work;
    use work.o1553_tb_pkg.all;
    use work.o1553_tb_bus_pkg.all;
    use work.o1553_tb_bus_var_pkg.all;
    use work.o1553_tb_msg_pkg.all;
    use work.o1553_rt_tb_pkg.all;
    use work.o1553_rt_tb_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_rt_tb is
    generic (
        runner_cfg   : string;
        ClkFreqHz_g  : positive := 100_000_000;
        SyncStages_g : positive := 2;
        MemLatency_g : positive := 3
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_rt_tb is

    constant Period_c  : time := 1 sec / ClkFreqHz_g;
    -- Latencies of the architectures (o1553_codec sections 4.1 and 7.6, o1553_rt section 8), computed here from
    -- the generics, not taken from the RTL: half bit H, glitch filter F = ceil(50 ns x f) + 1, rxLatency =
    -- S + F + 3H + 1, txLatency = 2, rtDecision = MemLatency_g + 9, rtRespMin = max(8H, rxLatency + 3H +
    -- txLatency + rtDecision + 1), largest response time 24H
    constant H_c       : positive := ClkFreqHz_g / 2_000_000;
    constant F_c       : positive := (50 * (ClkFreqHz_g / 1_000_000) + 999) / 1000 + 1;
    constant RxLat_c   : positive := SyncStages_g + F_c + 3 * H_c + 1;
    constant TxLat_c   : positive := 2;
    constant RtDec_c   : positive := MemLatency_g + 9;
    constant RespMin_c : positive := maximum(8 * H_c, RxLat_c + 3 * H_c + TxLat_c + RtDec_c + 1);
    constant RespMax_c : positive := 24 * H_c;
    constant Resp6_c   : positive := 12 * H_c;
    -- Fixed part of the response time (o1553_rt architecture section 5.4): the presentation cycle comes
    -- Cfg_RespTime - RespFix_c cycles after the cycle of the word event
    constant RespFix_c : positive := 3 * H_c + TxLat_c + 1 + RxLat_c;
    -- Address of the RT and of the other terminal of RT to RT transfers
    constant Addr_c    : natural := 5;
    constant Other_c   : natural := 7;
    constant Word_c    : time    := 20 us;

begin

    i_th : entity work.o1553_rt_th
        generic map (
            ClkFreqHz_g  => ClkFreqHz_g,
            SyncStages_g => SyncStages_g,
            MemLatency_g => MemLatency_g
        );

    -- Every test ends within 100 ms of simulated time
    test_runner_watchdog(runner, 100 ms);

    p_main : process is
        type NatArr_t is array (natural range <>) of natural;

        type TimeArr_t is array (natural range <>) of time;

        -- Expected event record (architecture section 4.4); Buf < 0: not checked
        type ExpRec_t is record
            Cmd    : std_logic_vector(15 downto 0);
            Status : std_logic_vector(15 downto 0);
            Err    : natural;
            B      : natural;
            Bcst   : std_logic;
            Sent   : std_logic;
            RtRt   : std_logic;
            Buf    : integer;
            Words  : natural;
            Irq    : std_logic;
            MdData : std_logic_vector(15 downto 0);
            Cmd2   : std_logic_vector(15 downto 0);
        end record;

        constant Sizes_c    : NatArr_t(0 to 3) := (1, 2, 31, 32);
        constant Addrs_c    : NatArr_t(0 to 4) := (0, 1, 15, 21, 30);
        constant RepSa_c    : NatArr_t(0 to 2) := (1, 16, 30);
        -- Values of Cfg_RespTime and their effective values (RT-TM-01)
        constant RespSet_c  : NatArr_t(0 to 6) := (RespMin_c, Resp6_c, RespMax_c, 1, RespMin_c - 1, RespMax_c + 1,
                                                  65535);
        constant RespEff_c  : NatArr_t(0 to 6) := (RespMin_c, Resp6_c, RespMax_c, RespMin_c, RespMin_c, RespMax_c,
                                                  RespMax_c);
        -- Gaps before the status word of the other terminal: response times 4.0, 8.0 and 12.0 us (MIL 4.3.3.8)
        constant RtGap_c    : TimeArr_t(0 to 2) := (2 us, 6 us, 10 us);
        -- Gaps that put the first data word 56.5 us and 57.5 us after the reference crossing of the receive command
        constant RtLate_c   : TimeArr_t(0 to 1) := (14.5 us, 15.5 us);
        constant WrapN_c    : NatArr_t(0 to 2)  := (1, 17, 32);
        -- Gaps that put the mid-sync crossing of a new command 4.0 us and 2.6 us after the reference crossing of the
        -- last data word (the word ends 0.5 us after it, its mid-sync crossing is 1.5 us after its start)
        constant ShortGap_c : TimeArr_t(0 to 2) := (2.0 us, 0.6 us, 0.6 us);

        -- Random data differ between the configurations
        variable Seed1_v   : positive := 11 + ClkFreqHz_g / 1_000_000 + 1000 * SyncStages_g + 100 * MemLatency_g;
        variable Seed2_v   : positive := 2027;
        variable Data_v    : TbDataArr_t(0 to 31);
        variable Ref_v     : TbDataArr_t(0 to 31);
        -- Both receive buffers of a subaddress (TC-RT-17)
        variable Snap_v    : TbDataArr_t(0 to 63);
        -- Message in progress: bus, log indices of the model and of the RT at its start, words of the model
        variable MsgB_v    : natural;
        variable MsgS0_v   : natural;
        variable MsgR0_v   : natural;
        variable MsgRo_v   : natural;
        variable MsgT0_v   : natural;
        variable MsgN_v    : natural;
        -- Records written before the message
        variable MsgRc_v   : natural := 0;
        -- Validated address of the RT, time of the end of the reset (time base 0)
        variable Addr_v    : natural;
        variable TRst_v    : time;
        variable MemSeed_v : natural;
        variable N_v       : natural;
        variable K_v       : natural;
        variable B_v       : natural;
        variable Buf_v     : natural;
        variable Ok_v      : boolean;
        variable W_v       : std_logic_vector(15 downto 0);
        variable L_v       : TbLog_t;
        variable Ev_v      : TbEv_t;
        variable T_v       : time;
        variable T2_v      : time;
        variable DtRef_v   : time;
        variable Rec_v     : ExpRec_t;
        -- Log indices of bus A while a command on bus B is checked
        variable AR0_v     : natural;
        variable AT0_v     : natural;
        -- Sweeps of TC-RT-11: index of the memory read log, offsets with a stale response, message error bits
        variable R0_v      : natural;
        variable Hit_v     : natural;
        variable Me_v      : std_logic;
        variable Seen_v    : std_logic_vector(1 downto 0);
        variable Ded_v     : boolean;
        variable Stale_v   : boolean;

        procedure clk (n : natural := 1) is
        begin

            for i in 1 to n loop
                wait until rising_edge(TbClk);
            end loop;

        end procedure;

        -- Log message at a whole nanosecond: UVVM shows one decimal of the time and warns when it has to cut more
        -- (clock edges at 16 MHz and 400 MHz)
        procedure seqNote (msg : string) is
        begin
            if now mod 1 ns /= 0 ns then
                wait for 1 ns - now mod 1 ns;
            end if;
            log(ID_SEQUENCER, msg);
        end procedure;

        procedure rnd16 (variable d : out std_logic_vector(15 downto 0)) is
            variable R_v : real;
        begin
            uniform(Seed1_v, Seed2_v, R_v);
            d := std_logic_vector(to_unsigned(integer(trunc(R_v * 65536.0)) mod 65536, 16));
        end procedure;

        -- Random data words 0 to n - 1
        procedure rndData (n : natural) is
        begin

            for i in 0 to n - 1 loop
                rnd16(Data_v(i));
            end loop;

        end procedure;

        function cyc (n : integer) return std_logic_vector is
        begin
            return std_logic_vector(to_unsigned(n, 16));
        end function;

        -- Address straps with odd parity (RT-AD-02), or with even parity
        procedure setAddr (
            a        : natural;
            parityOk : boolean := true) is
            variable A_v : std_logic_vector(4 downto 0);
        begin
            A_v      := std_logic_vector(to_unsigned(a, 5));
            TbRtAddr <= A_v;
            TbRtAddrPar <= not (xor A_v) when parityOk else (xor A_v);
        end procedure;

        procedure doReset (initDone : std_logic := '1') is
        begin
            TbRst           <= '1';
            TbCfgRtEn       <= '1';
            TbCfgBcstEn     <= '1';
            TbCfgIllegalEn  <= '1';
            TbCfgLogErrors  <= '1';
            TbCfgRespTime   <= cyc(Resp6_c);
            TbCfgServiceReq <= '0';
            TbCfgBusy       <= '0';
            TbCfgSubsysFlag <= '0';
            TbCfgTermFlag   <= '0';
            TbCfgVector     <= x"0000";
            TbCfgBitHost    <= x"00";
            TbCfgBitClr     <= x"00";
            TbCfgWrapEn     <= '1';
            TbCfgTimeEn     <= '1';
            TbCfgFrameEn    <= '1';
            TbCfgHealthEn   <= '1';
            TbCfgHealthSet  <= x"0000";
            TbCfgAddrCheck  <= '0';
            TbEccDed        <= '0';
            TbCfgBusEn      <= "11";
            TbCfgMonEn      <= '0';
            TbForceFs       <= "00";
            TbForceTxErr    <= '0';
            TbMemInitDone   <= initDone;
            setAddr(Addr_c);
            Addr_v          := Addr_c;
            clk(5);
            MemSeed_v       := Seed1_v mod 1000;
            TbMem_v.clear(MemSeed_v);
            TbBus_v.clear;
            TbEv_v.clear;
            TbRst           <= '0';
            TRst_v          := now;
            clk(SyncStages_g + 8);
        end procedure;

        -- One-cycle configuration commands
        procedure pulseBitClr (bits : std_logic_vector(7 downto 0)) is
        begin
            wait until rising_edge(TbClk);
            TbCfgBitClr <= bits;
            wait until rising_edge(TbClk);
            TbCfgBitClr <= x"00";
            clk(2);
        end procedure;

        -- After a change of the straps: the synchroniser first
        procedure pulseAddrCheck is
        begin
            clk(SyncStages_g + 3);
            TbCfgAddrCheck <= '1';
            wait until rising_edge(TbClk);
            TbCfgAddrCheck <= '0';
            clk(SyncStages_g + 4);
        end procedure;

        -- Status word of the RT at its validated address
        impure function st (
            me   : std_logic := '0';
            bcr  : std_logic := '0';
            sr   : std_logic := '0';
            busy : std_logic := '0';
            ssf  : std_logic := '0';
            tf   : std_logic := '0') return std_logic_vector is
        begin
            return tbStatus(Addr_v, me => me, sr => sr, bcr => bcr, busy => busy, ssf => ssf, tf => tf);
        end function;

        -------------------------------------------------------------------------------------------
        -- Messages of the bus controller
        -------------------------------------------------------------------------------------------
        procedure msgStart (b : natural) is
        begin
            MsgB_v  := b;
            MsgS0_v := tbSentCount(b);
            MsgR0_v := tbRxCount(b);
            MsgRo_v := tbRxCount(1 - b);
            MsgT0_v := TbBus_v.txnCount(b);
            MsgN_v  := 0;
            MsgRc_v := TbEv_v.count(TbEvLogPush);
        end procedure;

        procedure sendWord (
            sync : std_logic;
            word : std_logic_vector(15 downto 0);
            gap  : time := 0 ns) is
        begin
            TbBus_v.txPush(MsgB_v, tbWord(sync, word, gap));
            MsgN_v := MsgN_v + 1;
        end procedure;

        procedure sendData (n : natural) is
        begin
            tbSendData(MsgB_v, Data_v, n);
            MsgN_v := MsgN_v + n;
        end procedure;

        -- Receive command with n random data words (Data_v)
        procedure rxMsg (
            b    : natural;
            sa   : natural;
            n    : natural;
            addr : natural := 99;
            gap  : time    := 4 us) is
            variable A_v : natural;
        begin
            A_v := Addr_v when addr = 99 else addr;
            msgStart(b);
            rndData(n);
            sendWord('1', tbCmd(A_v, '0', sa, n), gap);
            sendData(n);
        end procedure;

        procedure txMsg (
            b    : natural;
            sa   : natural;
            n    : natural;
            addr : natural := 99;
            gap  : time    := 4 us) is
            variable A_v : natural;
        begin
            A_v := Addr_v when addr = 99 else addr;
            msgStart(b);
            sendWord('1', tbCmd(A_v, '1', sa, n), gap);
        end procedure;

        -- Mode command; with T/R = '0' and a mode code 16 to 31 its data word follows
        procedure mcMsg (
            b    : natural;
            mc   : natural;
            tr   : std_logic                     := '1';
            data : std_logic_vector(15 downto 0) := x"0000";
            sa   : natural                       := 31;
            addr : natural                       := 99;
            gap  : time                          := 4 us) is
            variable A_v : natural;
        begin
            A_v := Addr_v when addr = 99 else addr;
            msgStart(b);
            sendWord('1', tbCmd(A_v, tr, sa, mc), gap);
            if tr = '0' and mc >= 16 then
                sendWord('0', data);
            end if;
        end procedure;

        -- Word of the model with a fault of the bus model
        procedure sendFault (
            sync  : std_logic;
            word  : std_logic_vector(15 downto 0);
            fault : TbFault_t;
            fbit  : natural := 0;
            ftime : time    := 0 ns;
            gap   : time    := 0 ns) is
            variable W_v : TbWord_t;
        begin
            W_v           := tbWord(sync, word, gap);
            W_v.Fault     := fault;
            W_v.FaultBit  := fbit;
            W_v.FaultTime := ftime;
            TbBus_v.txPush(MsgB_v, W_v);
            MsgN_v        := MsgN_v + 1;
        end procedure;

        -- Word of the model that starts at an absolute time (its reference crossing 19.5 us later)
        procedure sendAt (
            sync : std_logic;
            word : std_logic_vector(15 downto 0);
            t    : time) is
            variable W_v : TbWord_t;
        begin
            W_v         := tbWord(sync, word);
            W_v.StartAt := t;
            TbBus_v.txPush(MsgB_v, W_v);
            MsgN_v      := MsgN_v + 1;
        end procedure;

        -- Waits for the response of the RT on the bus of the message: n words (status word and data words), one
        -- transmission, nothing on the other bus; resp > 0: response time in cycles (RT-TM-01)
        procedure expectReply (
            n      : natural;
            status : std_logic_vector(15 downto 0);
            resp   : natural;
            tag    : string;
            other  : boolean := true) is
            variable St_v   : TbLog_t;
            variable Last_v : TbLog_t;
            variable Dt_v   : time;
        begin
            tbWaitSent(MsgB_v, MsgN_v * 25 us + 1 ms);
            tbWaitRx(MsgB_v, MsgR0_v, n, 40 us + n * Word_c, Ok_v);
            check_value(Ok_v, ERROR, tag & ": " & to_string(n) & " words of the RT");
            -- The transmission ends a quarter bit after its last sample
            wait for 2 us;
            if Ok_v then
                St_v := tbRxWord(MsgB_v, MsgR0_v);
                check_value(St_v.Sync = '1' and St_v.Valid, ERROR, tag & ": status word with command sync, valid");
                check_value(St_v.Data, status, ERROR, tag & ": status word");

                for i in 1 to n - 1 loop
                    L_v := tbRxWord(MsgB_v, MsgR0_v + i);
                    check_value(L_v.Sync = '0' and L_v.Valid, ERROR,
                                tag & ": data word " & to_string(i - 1) & " with data sync, valid");
                end loop;

                if resp > 0 then
                    Last_v := tbSentWord(MsgB_v, MsgS0_v + MsgN_v - 1);
                    Dt_v   := St_v.TMidSync - Last_v.TRef;
                    check_value(Dt_v >= (resp - 1) * Period_c and Dt_v <= (resp + 1) * Period_c, ERROR,
                                tag & ": response time " & to_string(Dt_v) & " for " & to_string(resp) &
                                " cycles (+/- 1)");
                end if;
                -- Status word and data words contiguous in one transmission (RT-TM-02)
                check_value(TbBus_v.txnCount(MsgB_v), MsgT0_v + 1, ERROR, tag & ": one transmission");
                if TbBus_v.txnCount(MsgB_v) = MsgT0_v + 1 then
                    check_value(TbBus_v.txnGet(MsgB_v, MsgT0_v).Words, n, ERROR, tag & ": words of the transmission");
                end if;
            end if;
            check_value(tbRxCount(MsgB_v), MsgR0_v + n, ERROR, tag & ": no further word of the RT");
            -- Only on the bus of the command (RT-SU-04)
            if other then
                check_value(tbRxCount(1 - MsgB_v), MsgRo_v, ERROR, tag & ": nothing on the other bus");
            end if;
        end procedure;

        -- Data word i of the response
        impure function replyData (i : natural) return std_logic_vector is
        begin
            return tbRxWord(MsgB_v, MsgR0_v + 1 + i).Data;
        end function;

        -- No word of the RT on either bus until after the latest response time of the message
        procedure expectNoReply (tag : string) is
        begin
            tbWaitSent(MsgB_v, MsgN_v * 25 us + 1 ms);
            wait for 40 us;
            check_value(tbRxCount(MsgB_v), MsgR0_v, ERROR, tag & ": no word of the RT");
            check_value(tbRxCount(1 - MsgB_v), MsgRo_v, ERROR, tag & ": no word of the RT on the other bus");
        end procedure;

        -- Mode code 2 (transmit status word) and its answer
        procedure checkStatus (
            b      : natural;
            status : std_logic_vector(15 downto 0);
            tag    : string) is
        begin
            mcMsg(b, 2);
            expectReply(1, status, 0, tag & ", mode code 2");
        end procedure;

        -------------------------------------------------------------------------------------------
        -- Memory and records
        -------------------------------------------------------------------------------------------
        impure function mem (addr : natural) return std_logic_vector is
        begin
            return TbMem_v.hostRead(addr);
        end function;

        -- Receive (T/R 0) or transmit (T/R 1) status word of a subaddress: buffer, word count, broadcast
        function descStatus (
            buf  : natural;
            n    : natural;
            bcst : std_logic := '0') return std_logic_vector is
            variable W_v : std_logic_vector(15 downto 0);
        begin
            W_v             := (others => '0');
            W_v(0)          := '1' when buf = 1 else '0';
            W_v(6 downto 1) := std_logic_vector(to_unsigned(n, 6));
            W_v(7)          := bcst;
            return W_v;
        end function;

        -- Control word: transmit buffer, record, interrupt
        procedure setCtrl (
            tr  : std_logic;
            sa  : natural;
            buf : natural;
            rec : std_logic := '0';
            irq : std_logic := '0') is
            variable W_v : std_logic_vector(15 downto 0);
        begin
            W_v    := (others => '0');
            W_v(0) := '1' when buf = 1 else '0';
            W_v(1) := rec;
            W_v(2) := irq;
            TbMem_v.hostWrite(tbDescAddr(tr, sa, 0), W_v);
        end procedure;

        -- Published receive buffer of a subaddress
        impure function pubBuf (sa : natural) return natural is
        begin
            if mem(tbDescAddr('0', sa, 1))(0) = '1' then
                return 1;
            end if;
            return 0;
        end function;

        -- Checks the published receive buffer, word count, message count and the n words of a receive message
        procedure checkReceived (
            sa    : natural;
            n     : natural;
            buf   : natural;
            count : natural;
            bcst  : std_logic;
            tag   : string) is
        begin
            check_value(mem(tbDescAddr('0', sa, 1)), descStatus(buf, n, bcst), ERROR, tag & ": receive status word");
            check_value(to_integer(unsigned(mem(tbDescAddr('0', sa, 2)))), count, ERROR, tag & ": message count");

            for k in 0 to n - 1 loop
                check_value(mem(tbBufAddr('0', sa, buf, k)), Data_v(k), ERROR, tag & ": data word " & to_string(k));
            end loop;

        end procedure;

        -- Words of a receive buffer unchanged (the fill pattern of the memory model)
        procedure checkUntouched (
            tr  : std_logic;
            sa  : natural;
            buf : natural;
            tag : string) is
        begin

            for k in 0 to 31 loop
                check_value(mem(tbBufAddr(tr, sa, buf, k)), tbPattern(tbBufAddr(tr, sa, buf, k), MemSeed_v),
                            ERROR, tag & ": buffer word " & to_string(k) & " not written");
            end loop;

        end procedure;

        -- Number of records so far; record i (from 0) against the expectation
        impure function recCount return natural is
        begin
            return TbEv_v.count(TbEvLogPush);
        end function;

        procedure checkRecord (
            i   : natural;
            exp : ExpRec_t;
            tag : string) is
            variable Idx_v  : natural;
            variable Info_v : std_logic_vector(15 downto 0);
        begin
            check_value(recCount > i, ERROR, tag & ": record " & to_string(i) & " written");
            if recCount > i then
                Ev_v   := TbEv_v.get(TbEvLogPush, i);
                Idx_v  := to_integer(unsigned(Ev_v.Data(7 downto 0)));
                Info_v := mem(tbLogAddr(Idx_v, 2));
                check_value(mem(tbLogAddr(Idx_v, 0)), exp.Cmd, ERROR, tag & ": record command word");
                check_value(mem(tbLogAddr(Idx_v, 1)), exp.Status, ERROR, tag & ": record status word");
                check_value(to_integer(unsigned(Info_v(3 downto 0))), exp.Err, ERROR, tag & ": record error code");
                check_value(Info_v(4) = '1', exp.B = 1, ERROR, tag & ": record bus");
                check_value(Info_v(5), exp.Bcst, ERROR, tag & ": record broadcast");
                check_value(Info_v(6), exp.Sent, ERROR, tag & ": record status word sent");
                check_value(Info_v(7), exp.RtRt, ERROR, tag & ": record RT to RT");
                if exp.Buf >= 0 then
                    check_value(Info_v(8) = '1', exp.Buf = 1, ERROR, tag & ": record buffer");
                end if;
                check_value(to_integer(unsigned(Info_v(14 downto 9))), exp.Words, ERROR, tag & ": record data words");
                check_value(Info_v(15), exp.Irq, ERROR, tag & ": record interrupt flag");
                check_value(Ev_v.Data(8), exp.Irq, ERROR, tag & ": Log_Irq");
                check_value(mem(tbLogAddr(Idx_v, 3)), exp.MdData, ERROR, tag & ": record mode data word");
                check_value(mem(tbLogAddr(Idx_v, 4)), exp.Cmd2, ERROR, tag & ": record transmit command");
                check_value(mem(tbLogAddr(Idx_v, 7)), x"0000", ERROR, tag & ": record word 7");
            end if;
        end procedure;

        -- Expected record with the defaults of a valid message on bus b
        impure function expRec (
            cmd    : std_logic_vector(15 downto 0);
            status : std_logic_vector(15 downto 0);
            err    : natural   := 0;
            b      : natural   := 0;
            sent   : std_logic := '1';
            words  : natural   := 0) return ExpRec_t is
            variable R_v : ExpRec_t;
        begin
            R_v := (Cmd => cmd,
                    Status => status,
                    Err => err,
                    B => b,
                    Bcst => '0',
                    Sent => sent,
                    RtRt => '0',
                    Buf => -1,
                    Words => words,
                    Irq => '0',
                    MdData => x"0000",
                    Cmd2 => x"0000");
            -- A message that ends with an error requests an interrupt (RT-EV-03)
            if err /= 0 then
                R_v.Irq := '1';
            end if;
            return R_v;
        end function;

        -- Error code of the last record
        procedure checkLastErr (
            err : natural;
            tag : string) is
            variable Idx_v : natural;
        begin
            -- A record of the message, not one of a message before
            check_value(recCount > MsgRc_v, ERROR, tag & ": record written");
            if recCount > MsgRc_v then
                Ev_v  := TbEv_v.get(TbEvLogPush, recCount - 1);
                Idx_v := to_integer(unsigned(Ev_v.Data(7 downto 0)));
                check_value(to_integer(unsigned(mem(tbLogAddr(Idx_v, 2))(3 downto 0))), err, ERROR,
                            tag & ": error code of the record");
            end if;
        end procedure;

        -- Time of the cycle of an indication relative to the reference crossing of a word of the model: the
        -- presentation cycle, Cfg_RespTime - 3H - txLatency (+/- 1) after it (RT-TM-04)
        procedure checkIndication (
            kind : TbEvKind_t;
            idx  : natural;
            tref : time;
            resp : natural;
            tag  : string) is
            variable Dt_v : time;
        begin
            check_value(TbEv_v.count(kind) > idx, ERROR, tag & ": indication " & TbEvKind_t'image(kind));
            if TbEv_v.count(kind) > idx then
                Dt_v := TbEv_v.get(kind, idx).T - tref;
                check_value(Dt_v >= (resp - 3 * H_c - TxLat_c - 1) * Period_c and
                            Dt_v <= (resp - 3 * H_c - TxLat_c + 1) * Period_c, ERROR,
                            tag & ": indication " & to_string(Dt_v) & " after the reference crossing, expected " &
                            to_string(resp - 3 * H_c - TxLat_c) & " cycles (+/- 1)");
            end if;
        end procedure;

        -- Stale response at the memory port: the first read of the table entry addr from index r0 of the read log is
        -- the first read of a new lookup; a read accepted less than MemLatency_g + 2 cycles before it is answered
        -- after the cycle in which that lookup started (one cycle for the request register, one for the acceptance)
        impure function staleRead (
            r0   : natural;
            addr : natural) return boolean is
            variable J_v : integer := -1;
            variable T_v : time;
        begin

            for i in r0 to TbMem_v.rdCount - 1 loop
                if TbMem_v.rdAddr(i) = addr then
                    J_v := i;
                    exit;
                end if;
            end loop;

            if J_v < 0 then
                return false;
            end if;
            T_v := TbMem_v.rdTime(J_v);

            for i in r0 to J_v - 1 loop
                if TbMem_v.rdTime(i) > T_v - (MemLatency_g + 2) * Period_c then
                    return true;
                end if;
            end loop;

            return false;
        end function;

        -- A read of the word addr in the memory read log from index r0
        impure function readLogged (
            r0   : natural;
            addr : natural) return boolean is
        begin

            for i in r0 to TbMem_v.rdCount - 1 loop
                if TbMem_v.rdAddr(i) = addr then
                    return true;
                end if;
            end loop;

            return false;
        end function;

        -- Bit 6 of word 2 of the last record (status word sent)
        impure function lastSent return std_logic is
            variable Idx_v : natural;
        begin
            Idx_v := to_integer(unsigned(TbEv_v.get(TbEvLogPush, TbEv_v.count(TbEvLogPush) - 1).Data(7 downto 0)));
            return mem(tbLogAddr(Idx_v, 2))(6);
        end function;

        -- Reference crossing of the last word the model sent for the message
        impure function lastRef return time is
        begin
            return tbSentWord(MsgB_v, MsgS0_v + MsgN_v - 1).TRef;
        end function;

    -- Comment for the style checker: subprograms above, statements below
    begin
        test_runner_setup(runner, runner_cfg);
        disable_log_msg(ID_POS_ACK);
        set_alert_stop_limit(ERROR, 0);

        while test_suite loop

            doReset;

            -------------------------------------------------------------------------------------------
            if run("test_reset_state") then
                -- TC-RT-01: state after the reset (RT-FT-03, RT-ST-09, RT-CV-01)
                doReset('0');
                check_value(TbStatAddrValid, '1', ERROR, "address validated after the reset");
                check_value(TbStatStatusWord, st, ERROR, "status word after the reset: address, all bits '0'");
                check_value(TbStatLastCmd, x"0000", ERROR, "last command word after the reset");
                check_value(TbStatBit, x"0000", ERROR, "BIT word after the reset");
                check_value(TbStatTfInhibit, '0', ERROR, "terminal flag not inhibited after the reset");
                check_value(TbStatHealth, x"0000", ERROR, "health word after the reset");
                check_value(TbStatFrame, x"00", ERROR, "frame number after the reset");
                check_value(TbStatTxInUse, '0', ERROR, "no transmit buffer in use after the reset");
                check_value(TbStatMsgActive, '0', ERROR, "no message after the reset");
                -- No response before the buffer memory is initialised
                mcMsg(0, 2);
                expectNoReply("memory not initialised");
                check_value(TbEv_v.count(TbEvFsClr), 0, ERROR, "no valid command before Mem_InitDone");
                TbMemInitDone <= '1';
                mcMsg(0, 2);
                expectReply(1, st, Resp6_c, "after Mem_InitDone");
                mcMsg(1, 2);
                expectReply(1, st, Resp6_c, "after Mem_InitDone, bus B");

                -- Every register back to its reset value: terminal flag inhibit, frame number, health word,
                -- BIT bits, last command word, status bits, shutdown of bus B
                TbCfgServiceReq <= '1';
                mcMsg(0, 6);
                expectReply(1, st(sr => '1'), 0, "inhibit terminal flag");
                mcMsg(0, 17, '0', x"00C3");
                expectReply(1, st(sr => '1'), 0, "synchronize with data word");
                mcMsg(0, 4);
                expectReply(1, st(sr => '1'), 0, "transmitter shutdown");
                wait until rising_edge(TbClk);
                TbCfgHealthSet  <= x"8001";
                TbEccDed        <= '1';
                wait until rising_edge(TbClk);
                TbCfgHealthSet  <= x"0000";
                TbEccDed        <= '0';
                clk(3);
                check_value(TbStatTfInhibit, '1', ERROR, "terminal flag inhibited before the reset");
                check_value(TbStatFrame, x"C3", ERROR, "frame number before the reset");
                check_value(TbStatHealth, x"8001", ERROR, "health word before the reset");
                check_value(TbStatBit(4), '1', ERROR, "BIT bit 4 before the reset");
                check_value(TbStatShutdown, "10", ERROR, "bus B shut down before the reset");
                check_value(TbStatLastCmd, tbCmd(Addr_c, '1', 31, 4), ERROR, "last command word before the reset");
                doReset;
                check_value(TbStatStatusWord, st, ERROR, "status word after the second reset");
                check_value(TbStatLastCmd, x"0000", ERROR, "last command word after the second reset");
                check_value(TbStatBit, x"0000", ERROR, "BIT word after the second reset");
                check_value(TbStatTfInhibit, '0', ERROR, "terminal flag inhibit after the second reset");
                check_value(TbStatHealth, x"0000", ERROR, "health word after the second reset");
                check_value(TbStatFrame, x"00", ERROR, "frame number after the second reset");
                check_value(TbStatShutdown, "00", ERROR, "no shutdown after the second reset");
                mcMsg(1, 2);
                expectReply(1, st, Resp6_c, "after the second reset, bus B");

            -------------------------------------------------------------------------------------------
            elsif run("test_address") then

                -- TC-RT-02: address straps (RT-AD-01 to RT-AD-03, RT-IF-08)
                for i in 0 to 4 loop
                    N_v    := Addrs_c(i);
                    setAddr(N_v);
                    pulseAddrCheck;
                    Addr_v := N_v;
                    check_value(TbStatAddrValid, '1', ERROR, "address " & to_string(N_v) & " valid");
                    check_value(to_integer(unsigned(TbStatAddr)), N_v, ERROR, "address " & to_string(N_v));
                    check_value(TbStatAddrErr, "00", ERROR, "address " & to_string(N_v) & " without error");
                    mcMsg(i mod 2, 2);
                    expectReply(1, st, Resp6_c, "address " & to_string(N_v));
                end loop;

                -- An address check requested in each cycle of the settling time after a reset: one validation at its
                -- end with the synchronised straps, no failed check (BIT bit 6) before it
                for k in 0 to SyncStages_g + 2 loop
                    wait until rising_edge(TbClk);
                    TbRst          <= '1';
                    clk(3);
                    TbRst          <= '0';
                    clk(k);
                    TbCfgAddrCheck <= '1';
                    wait until rising_edge(TbClk);
                    TbCfgAddrCheck <= '0';
                    clk(SyncStages_g + 6);
                    check_value(TbStatAddrValid, '1', ERROR, "check in settling cycle " & to_string(k) & ": valid");
                    check_value(to_integer(unsigned(TbStatAddr)), Addr_v, ERROR,
                                "check in settling cycle " & to_string(k) & ": address");
                    check_value(TbStatAddrErr, "00", ERROR, "check in settling cycle " & to_string(k) & ": no error");
                    check_value(TbStatBit(6), '0', ERROR, "check in settling cycle " & to_string(k) & ": no BIT bit 6");
                end loop;

                mcMsg(0, 2);
                expectReply(1, st, Resp6_c, "after the checks in the settling time");

                -- The straps change: the validated address stays until the next validation
                setAddr(12);
                clk(20);
                mcMsg(0, 2, addr => 12);
                expectNoReply("straps changed, not validated");
                mcMsg(0, 2);
                expectReply(1, st, Resp6_c, "validated address after a change of the straps");
                pulseAddrCheck;
                Addr_v := 12;
                mcMsg(1, 2);
                expectReply(1, st, Resp6_c, "address 12 after the validation");

                -- Parity error: no response, BIT bit 6
                setAddr(9, false);
                pulseAddrCheck;
                check_value(TbStatAddrValid, '0', ERROR, "address with a parity error not valid");
                check_value(TbStatAddrErr, "01", ERROR, "parity error reported");
                check_value(TbStatBit(6), '1', ERROR, "BIT bit 6 after the parity error");
                mcMsg(0, 2, addr => 9);
                expectNoReply("parity error, address 9");
                mcMsg(1, 2, addr => 12);
                expectNoReply("parity error, previous address 12");
                mcMsg(0, 1, addr => 31);
                expectNoReply("parity error, broadcast");
                check_value(TbEv_v.count(TbEvTimeSync), 0, ERROR, "no broadcast mode code with an invalid address");

                -- Address 31 with correct parity
                setAddr(31);
                pulseAddrCheck;
                check_value(TbStatAddrValid, '0', ERROR, "address 31 not valid");
                check_value(TbStatAddrErr, "10", ERROR, "address 31 reported");
                mcMsg(0, 2, addr => 31);
                expectNoReply("address 31");

                -- Valid again: the BIT bit stays until it is cleared
                setAddr(21);
                pulseAddrCheck;
                Addr_v := 21;
                mcMsg(0, 1);
                expectReply(1, st(tf => '1'), Resp6_c, "address 21 with BIT bit 6 set");
                pulseBitClr(x"40");
                check_value(TbStatBit, x"0000", ERROR, "BIT bit 6 cleared");
                mcMsg(1, 2);
                expectReply(1, st(tf => '1'), Resp6_c, "mode code 2 does not change the status word");
                mcMsg(1, 1);
                expectReply(1, st, Resp6_c, "terminal flag after the BIT bit is cleared");

            -------------------------------------------------------------------------------------------
            elsif run("test_receive") then

                -- TC-RT-03: receive commands to every subaddress (RT-MF-01, RT-BF-01, RT-CV-02, RT-TM-02)
                for sa in 1 to 30 loop
                    N_v := Sizes_c(sa mod 4);
                    B_v := sa mod 2;
                    rxMsg(B_v, sa, N_v);
                    expectReply(1, st, Resp6_c, "receive SA " & to_string(sa) & ", " & to_string(N_v) & " words");
                    checkReceived(sa, N_v, 1, 1, '0', "receive SA " & to_string(sa));
                    checkUntouched('0', sa, 0, "receive SA " & to_string(sa) & ", buffer 0");
                    if N_v < 32 then
                        check_value(mem(tbBufAddr('0', sa, 1, N_v)),
                                    tbPattern(tbBufAddr('0', sa, 1, N_v), MemSeed_v), ERROR,
                                    "receive SA " & to_string(sa) & ": word after the message not written");
                    end if;
                end loop;

                -- Successive messages alternate the buffers
                for m in 2 to 4 loop

                    for i in 0 to 2 loop
                        K_v := RepSa_c(i);
                        N_v := Sizes_c((m + i) mod 4);
                        rxMsg((m + i) mod 2, K_v, N_v);
                        expectReply(1, st, Resp6_c, "receive SA " & to_string(K_v) & ", message " & to_string(m));
                        checkReceived(K_v, N_v, m mod 2, m, '0',
                                      "receive SA " & to_string(K_v) & ", message " & to_string(m));
                    end loop;

                end loop;

            -------------------------------------------------------------------------------------------
            elsif run("test_transmit") then
                -- TC-RT-04: transmit commands (RT-MF-02, RT-MF-04, RT-BF-02, RT-TM-02, RT-SU-05); the ECSS
                -- substitutions of subaddresses 1, 29 and 30 are off
                TbCfgWrapEn   <= '0';
                TbCfgTimeEn   <= '0';
                TbCfgFrameEn  <= '0';
                TbCfgHealthEn <= '0';

                for sa in 1 to 30 loop
                    N_v   := Sizes_c(sa mod 4);
                    B_v   := (sa / 2) mod 2;
                    Buf_v := sa mod 2;
                    setCtrl('1', sa, Buf_v);
                    -- With the echo of the own transmission: the own status word is no command
                    TbBus_v.setEcho(B_v, sa mod 3 = 0, 400 ns);
                    K_v := TbMem_v.rdCount;
                    txMsg(B_v, sa, N_v);
                    expectReply(N_v + 1, st, Resp6_c, "transmit SA " & to_string(sa) & ", " & to_string(N_v) &
                                " words");

                    for k in 0 to N_v - 1 loop
                        check_value(replyData(k), mem(tbBufAddr('1', sa, Buf_v, k)), ERROR,
                                    "transmit SA " & to_string(sa) & ": data word " & to_string(k));
                    end loop;

                    check_value(mem(tbDescAddr('1', sa, 1)), descStatus(Buf_v, N_v), ERROR,
                                "transmit SA " & to_string(sa) & ": transmit status word");
                    check_value(mem(tbDescAddr('1', sa, 2)), x"0001", ERROR,
                                "transmit SA " & to_string(sa) & ": message count");
                    -- Subaddress in use from the start of the lookup, before the control word is read, the buffer
                    -- pending until then; the buffer in use until the read of the last word (D9)
                    check_value(TbEv_v.count(TbEvInUseOn), sa, ERROR, "transmit SA " & to_string(sa) & ": in use");
                    check_value(TbEv_v.count(TbEvInUseKnown), sa, ERROR,
                                "transmit SA " & to_string(sa) & ": buffer known");
                    check_value(TbEv_v.count(TbEvInUseOff), sa, ERROR, "transmit SA " & to_string(sa) & ": released");
                    Ev_v := TbEv_v.get(TbEvInUseOn, sa - 1);
                    check_value(Ev_v.Data(6), '1', ERROR, "transmit SA " & to_string(sa) & ": buffer pending");
                    check_value(to_integer(unsigned(Ev_v.Data(4 downto 0))), sa, ERROR,
                                "transmit SA " & to_string(sa) & ": subaddress in use");
                    T2_v := TbEv_v.get(TbEvInUseKnown, sa - 1).T;
                    check_value(TbEv_v.get(TbEvInUseKnown, sa - 1).Data(5 downto 0),
                                std_logic_vector(to_unsigned(Buf_v * 32 + sa, 6)), ERROR,
                                "transmit SA " & to_string(sa) & ": subaddress and buffer in use");
                    T_v  := TbEv_v.get(TbEvInUseOff, sa - 1).T;

                    -- Reads: the control word after the start of the in-use window, the first word of the buffer after
                    -- the buffer is known, the last word before the end of the window
                    for i in K_v to TbMem_v.rdCount - 1 loop
                        if TbMem_v.rdAddr(i) = tbDescAddr('1', sa, 0) then
                            check_value(TbMem_v.rdTime(i) > Ev_v.T, ERROR,
                                        "transmit SA " & to_string(sa) & ": control word read while in use");
                        end if;
                        if TbMem_v.rdAddr(i) = tbBufAddr('1', sa, Buf_v, 0) then
                            check_value(TbMem_v.rdTime(i) >= T2_v, ERROR,
                                        "transmit SA " & to_string(sa) & ": word 0 read while the buffer is known");
                        end if;
                        if TbMem_v.rdAddr(i) = tbBufAddr('1', sa, Buf_v, N_v - 1) then
                            check_value(TbMem_v.rdTime(i) <= T_v, ERROR,
                                        "transmit SA " & to_string(sa) & ": last word read while in use");
                        end if;
                    end loop;

                    check_value(T_v < tbRxWord(B_v, MsgR0_v + N_v).TStart, ERROR,
                                "transmit SA " & to_string(sa) & ": released before the last word is sent");
                end loop;

                TbBus_v.setEcho(0, false, 400 ns);
                TbBus_v.setEcho(1, false, 400 ns);
                -- A second message from the other buffer
                setCtrl('1', 7, 0);
                txMsg(0, 7, 31);
                expectReply(32, st, Resp6_c, "transmit SA 7, second message");

                for k in 0 to 30 loop
                    check_value(replyData(k), mem(tbBufAddr('1', 7, 0, k)), ERROR,
                                "transmit SA 7, second message: data word " & to_string(k));
                end loop;

                check_value(mem(tbDescAddr('1', 7, 1)), descStatus(0, 31), ERROR, "transmit SA 7: second status word");
                check_value(mem(tbDescAddr('1', 7, 2)), x"0002", ERROR, "transmit SA 7: second message count");

            -------------------------------------------------------------------------------------------
            elsif run("test_response_time") then

                -- TC-RT-05: response time (RT-TM-01)
                for i in 0 to 6 loop
                    -- Set value and effective value
                    N_v           := RespSet_c(i);
                    K_v           := RespEff_c(i);
                    TbCfgRespTime <= cyc(N_v);
                    rxMsg(i mod 2, 3, 2);
                    expectReply(1, st, K_v, "receive, Cfg_RespTime " & to_string(N_v));
                    txMsg(i mod 2, 4, 2);
                    expectReply(3, st, K_v, "transmit, Cfg_RespTime " & to_string(N_v));
                    mcMsg(i mod 2, 1);
                    expectReply(1, st, K_v, "mode code 1, Cfg_RespTime " & to_string(N_v));
                    mcMsg(i mod 2, 17, '0', x"0001");
                    expectReply(1, st, K_v, "mode code 17, Cfg_RespTime " & to_string(N_v));
                end loop;

                -- At rtRespMin with a wait cycle on every memory request
                TbMem_v.setWait(TbWaitAlways);
                TbCfgRespTime <= cyc(RespMin_c);

                for b in 0 to 1 loop
                    rxMsg(b, 5, 1);
                    expectReply(1, st, RespMin_c, "receive at rtRespMin with memory wait cycles");
                    txMsg(b, 6, 1);
                    expectReply(2, st, RespMin_c, "transmit at rtRespMin with memory wait cycles");
                    mcMsg(b, 19);
                    expectReply(2, st, RespMin_c, "mode code 19 at rtRespMin with memory wait cycles");
                end loop;

                -- The lookup while the publication and the record of the message before are written, a wait cycle on
                -- every request: a command on bus B with its event from 2 cycles before to 8 cycles after the end of the
                -- status word on bus A has exactly the response time of the same command without other jobs (all words
                -- start on a clock edge, so their events have the same phase)
                setCtrl('0', 5, 0, rec => '1');
                T_v     := now + 10 us;
                T_v     := T_v - T_v mod Period_c;
                msgStart(1);
                sendAt('1', tbCmd(Addr_c, '1', 31, 19), T_v);
                expectReply(2, st, RespMin_c, "reference command without other jobs");
                DtRef_v := tbRxWord(1, MsgR0_v).TMidSync - lastRef;

                for off in -2 to 8 loop
                    K_v  := TbEv_v.count(TbEvLogPush);
                    T_v  := now + 10 us;
                    T_v  := T_v - T_v mod Period_c;
                    msgStart(0);
                    rndData(1);
                    sendAt('1', tbCmd(Addr_c, '0', 5, 1), T_v);
                    sendData(1);
                    T2_v := T_v + 39.5 us + RespMin_c * Period_c + 18.5 us;
                    msgStart(1);
                    sendAt('1', tbCmd(Addr_c, '1', 31, 19), T2_v + (off - RxLat_c) * Period_c - 19.5 us);
                    expectReply(2, st, RespMin_c, "lookup during a publication and a record, offset " & to_string(off),
                                other => false);
                    T2_v := tbRxWord(1, MsgR0_v).TMidSync - lastRef;
                    check_value(T2_v = DtRef_v, ERROR,
                                "lookup during a publication and a record, offset " & to_string(off) & ": response time " &
                                to_string(T2_v) & ", without other jobs " & to_string(DtRef_v));
                    check_value(TbEv_v.count(TbEvLogPush), K_v + 1, ERROR,
                                "record of the message before, offset " & to_string(off));
                end loop;

                -- The message error bit of an illegal command and of a double error in the control word at rtRespMin
                -- with a wait cycle on every request (RT-IL-03, RT-FT-01)
                TbMem_v.hostWrite(tbTableAddr('1', 4, 0), x"FFFB");
                txMsg(0, 4, 2);
                expectReply(1, st(me => '1'), RespMin_c, "illegal transmit at rtRespMin with memory wait cycles");
                TbMem_v.setErr(tbDescAddr('1', 6, 0), TbMemDouble);
                txMsg(1, 6, 1);
                expectReply(1, st(me => '1'), RespMin_c, "double error in the control word at rtRespMin");
                TbMem_v.setErr(tbDescAddr('1', 6, 0), TbMemOk);
                pulseBitClr(x"10");

            -------------------------------------------------------------------------------------------
            elsif run("test_mode_codes") then
                -- TC-RT-06: mode codes 0 to 21 with their T/R bit (RT-MF-05 to RT-MF-07, RT-MC-01 to RT-MC-13)
                TbCfgVector <= x"5AC3";

                for sa in 0 to 1 loop
                    K_v := 31 * sa;
                    -- 0 dynamic bus control: DBCA '0'
                    mcMsg(0, 0, sa => K_v);
                    expectReply(1, st, Resp6_c, "mode code 0, SA " & to_string(K_v));
                    -- 1 synchronize, 3 initiate self test: indications in the presentation cycle
                    mcMsg(1, 1, sa => K_v);
                    expectReply(1, st, Resp6_c, "mode code 1, SA " & to_string(K_v));
                    checkIndication(TbEvTimeSync, sa, lastRef, Resp6_c, "mode code 1, SA " & to_string(K_v));
                    mcMsg(0, 3, sa => K_v);
                    expectReply(1, st, Resp6_c, "mode code 3, SA " & to_string(K_v));
                    checkIndication(TbEvSelfTest, sa, lastRef, Resp6_c, "mode code 3, SA " & to_string(K_v));
                    -- 16 transmit vector word
                    mcMsg(1, 16, sa => K_v);
                    expectReply(2, st, Resp6_c, "mode code 16, SA " & to_string(K_v));
                    check_value(replyData(0), x"5AC3", ERROR, "mode code 16: vector word");
                    -- 17 synchronize with data word: frame number, indication with the data word
                    W_v := std_logic_vector(to_unsigned(16#1200# + 16#11# * (sa + 1), 16));
                    mcMsg(0, 17, '0', W_v, sa => K_v);
                    expectReply(1, st, Resp6_c, "mode code 17, SA " & to_string(K_v));
                    checkIndication(TbEvFrameSync, sa, lastRef, Resp6_c, "mode code 17, SA " & to_string(K_v));
                    check_value(TbEv_v.get(TbEvFrameSync, sa).Data, W_v, ERROR, "mode code 17: Rt_SyncData");
                    check_value(TbStatFrame, W_v(7 downto 0), ERROR, "mode code 17: frame number");
                    -- 18 transmit last command word: the command before it; the last command word stays
                    mcMsg(1, 18, sa => K_v);
                    expectReply(2, st, Resp6_c, "mode code 18, SA " & to_string(K_v));
                    check_value(replyData(0), tbCmd(Addr_c, '0', K_v, 17), ERROR, "mode code 18: last command word");
                    check_value(TbStatLastCmd, tbCmd(Addr_c, '0', K_v, 17), ERROR,
                                "mode code 18 does not update the last command word");
                    -- 19 transmit BIT word
                    TbCfgBitHost <= x"A5";
                    mcMsg(0, 19, sa => K_v);
                    expectReply(2, st, Resp6_c, "mode code 19, SA " & to_string(K_v));
                    check_value(replyData(0), x"A500", ERROR, "mode code 19: BIT word");
                    TbCfgBitHost <= x"00";

                    -- Reserved mode codes 9 to 15 (legal in the table): status word; the even ones on subaddress 0,
                    -- the odd ones on subaddress 31
                    for mc in 9 to 15 loop
                        if mc mod 2 = sa then
                            mcMsg(mc mod 2, mc, sa => K_v);
                            expectReply(1, st, Resp6_c, "reserved mode code " & to_string(mc) & ", SA " &
                                        to_string(K_v));
                        end if;
                    end loop;

                end loop;

                -- 2 transmit status word, 18: the status word of the command before, unchanged
                TbCfgServiceReq <= '1';
                mcMsg(0, 1);
                expectReply(1, st(sr => '1'), Resp6_c, "service request");
                TbCfgServiceReq <= '0';
                mcMsg(0, 2);
                expectReply(1, st(sr => '1'), Resp6_c, "mode code 2: status word unchanged");
                mcMsg(1, 18, sa => 0);
                expectReply(2, st(sr => '1'), Resp6_c, "mode code 18: status word unchanged");
                check_value(replyData(0), tbCmd(Addr_c, '1', 31, 2), ERROR, "mode code 18 after mode code 2");
                mcMsg(1, 0);
                expectReply(1, st, Resp6_c, "status word updated by mode code 0");

                -- 4 and 5: shutdown and override of the other bus, never of the bus of the command
                for b in 0 to 1 loop
                    N_v := TbEv_v.count(TbEvSdSet);
                    mcMsg(b, 4);
                    expectReply(1, st, Resp6_c, "mode code 4 on bus " & to_string(b));
                    clk(4);
                    check_value(TbEv_v.count(TbEvSdSet), N_v + 1, ERROR, "mode code 4: one shutdown");
                    check_value(TbEv_v.get(TbEvSdSet, N_v).B, 1 - b, ERROR, "mode code 4: the other bus");
                    check_value(TbStatShutdown(1 - b), '1', ERROR, "mode code 4: other bus shut down");
                    check_value(TbStatShutdown(b), '0', ERROR, "mode code 4: bus of the command not shut down");
                    -- The shut-down bus does not respond; its record shows the status word as not sent
                    setCtrl('1', 31, 0, rec => '1');
                    mcMsg(1 - b, 2);
                    expectNoReply("command on the shut-down bus");
                    checkRecord(recCount - 1, expRec(tbCmd(Addr_c, '1', 31, 2), st, 0, 1 - b, '0', 0),
                                "command on the shut-down bus");
                    setCtrl('1', 31, 0);
                    mcMsg(b, 5);
                    expectReply(1, st, Resp6_c, "mode code 5 on bus " & to_string(b));
                    clk(4);
                    check_value(TbEv_v.get(TbEvSdClr, TbEv_v.count(TbEvSdClr) - 1).B, 1 - b, ERROR,
                                "mode code 5: the other bus");
                    check_value(TbStatShutdown, "00", ERROR, "mode code 5: shutdown overridden");
                    mcMsg(1 - b, 2);
                    expectReply(1, st, Resp6_c, "command on the released bus");
                end loop;

                -- 6 and 7: terminal flag inhibit and its override
                TbCfgTermFlag <= '1';
                mcMsg(0, 1);
                expectReply(1, st(tf => '1'), Resp6_c, "terminal flag");
                mcMsg(0, 6);
                expectReply(1, st(tf => '1'), Resp6_c, "mode code 6");
                clk(4);
                check_value(TbStatTfInhibit, '1', ERROR, "mode code 6: terminal flag inhibited");
                mcMsg(1, 1);
                expectReply(1, st, Resp6_c, "terminal flag inhibited");
                mcMsg(1, 7);
                expectReply(1, st, Resp6_c, "mode code 7");
                clk(4);
                check_value(TbStatTfInhibit, '0', ERROR, "mode code 7: inhibit overridden");
                mcMsg(1, 1);
                expectReply(1, st(tf => '1'), Resp6_c, "terminal flag after mode code 7");
                TbCfgTermFlag <= '0';

                -- 20 and 21: selected transmitter shutdown and override; data words 0, 1, 2 and the bus of the
                -- command
                for b in 0 to 1 loop
                    N_v := TbEv_v.count(TbEvSdSet);
                    K_v := TbEv_v.count(TbEvSdClr);
                    mcMsg(b, 20, '0', cyc(b));
                    expectReply(1, st, Resp6_c, "mode code 20 for the bus of the command");
                    mcMsg(b, 20, '0', x"0002");
                    expectReply(1, st, Resp6_c, "mode code 20 with data word 2");
                    mcMsg(b, 21, '0', x"0002");
                    expectReply(1, st, Resp6_c, "mode code 21 with data word 2");
                    clk(4);
                    check_value(TbEv_v.count(TbEvSdSet), N_v, ERROR, "mode code 20: no shutdown");
                    check_value(TbEv_v.count(TbEvSdClr), K_v, ERROR, "mode code 21: no override");
                    mcMsg(b, 20, '0', cyc(1 - b));
                    expectReply(1, st, Resp6_c, "mode code 20 for the other bus");
                    clk(4);
                    check_value(TbEv_v.count(TbEvSdSet), N_v + 1, ERROR, "mode code 20: shutdown");
                    check_value(TbEv_v.get(TbEvSdSet, N_v).B, 1 - b, ERROR, "mode code 20: selected bus");
                    check_value(TbStatShutdown(1 - b), '1', ERROR, "mode code 20: selected bus shut down");
                    mcMsg(b, 21, '0', cyc(1 - b));
                    expectReply(1, st, Resp6_c, "mode code 21 for the other bus");
                    clk(4);
                    check_value(TbEv_v.get(TbEvSdClr, K_v).B, 1 - b, ERROR, "mode code 21: selected bus");
                    check_value(TbStatShutdown, "00", ERROR, "mode code 21: shutdown overridden");
                end loop;

                -- 8 reset remote terminal: status word, then the reset indication (details in TC-RT-07)
                mcMsg(0, 8);
                expectReply(1, st, Resp6_c, "mode code 8");
                check_value(TbEv_v.count(TbEvResetReq), 1, ERROR, "mode code 8: reset indication");
                mcMsg(0, 2);
                expectReply(1, st, Resp6_c, "after mode code 8");

            -------------------------------------------------------------------------------------------
            elsif run("test_mode_reset") then

                -- TC-RT-07: reset remote terminal, own and broadcast (RT-MC-08, RT-TM-04)
                for pass in 0 to 1 loop
                    -- State that the reset clears: terminal flag inhibit, shutdown of bus B, frame number; BIT bit 4 is
                    -- kept
                    mcMsg(0, 6);
                    expectReply(1, st, 0, "inhibit terminal flag");
                    mcMsg(0, 4);
                    expectReply(1, st, 0, "shutdown of bus B");
                    mcMsg(0, 17, '0', x"00A5");
                    expectReply(1, st, 0, "frame number");
                    wait until rising_edge(TbClk);
                    TbEccDed <= '1';
                    wait until rising_edge(TbClk);
                    TbEccDed <= '0';
                    clk(3);
                    check_value(TbStatTfInhibit, '1', ERROR, "terminal flag inhibited before the reset");
                    check_value(TbStatShutdown, "10", ERROR, "bus B shut down before the reset");
                    check_value(TbStatFrame, x"A5", ERROR, "frame number before the reset");
                    N_v      := TbEv_v.count(TbEvResetReq);
                    if pass = 0 then
                        -- Status word first, then the reset indication one cycle after its end
                        mcMsg(0, 8);
                        expectReply(1, st, Resp6_c, "mode code 8");
                        check_value(TbEv_v.count(TbEvResetReq), N_v + 1, ERROR, "mode code 8: one reset indication");
                        L_v := tbRxWord(0, MsgR0_v);
                        T_v := TbEv_v.get(TbEvResetReq, N_v).T;
                        seqNote("mode code 8: reset indication " & to_string((T_v - L_v.TEnd) / Period_c) &
                            " cycles after the end of the status word");
                        check_value(T_v >= L_v.TEnd and T_v <= L_v.TEnd + Period_c, ERROR,
                                    "mode code 8: indication after the end of the status word");
                        -- A command on bus B during the reset gets no response: a second mode code 8 at a known time,
                        -- the command on bus B with its event 3 cycles after the indication
                        T2_v  := T_v - lastRef;
                        T_v   := now + 10 us;
                        msgStart(0);
                        sendAt('1', tbCmd(Addr_c, '1', 31, 8), T_v);
                        AR0_v := MsgR0_v;
                        T_v   := T_v + 19.5 us + T2_v;
                        msgStart(1);
                        sendAt('1', tbCmd(Addr_c, '1', 31, 2), T_v + (3 - RxLat_c) * Period_c - 19.5 us);
                        tbWaitRx(0, AR0_v, 1, 100 us, Ok_v);
                        check_value(Ok_v, ERROR, "second mode code 8: status word");
                        check_value(tbRxWord(0, AR0_v).Data, st(tf => '1'), ERROR,
                                    "second mode code 8: status word with the terminal flag of BIT bit 4");
                        wait for 40 us;
                        check_value(TbEv_v.count(TbEvResetReq), N_v + 2, ERROR, "second mode code 8: indication");
                        T2_v  := TbEv_v.get(TbEvResetReq, N_v + 1).T;
                        check_value(T2_v >= T_v - Period_c and T2_v <= T_v + Period_c, ERROR,
                                    "second mode code 8: indication at the same offset");
                        check_value(tbRxCount(1), MsgR0_v, ERROR, "no response to a command during the reset");
                    else
                        -- Broadcast: no status word, the indication in the presentation cycle
                        mcMsg(0, 8, addr => 31);
                        expectNoReply("broadcast mode code 8");
                        checkIndication(TbEvResetReq, N_v, lastRef, Resp6_c, "broadcast mode code 8");
                    end if;
                    clk(20);
                    -- Protocol state at its reset values, BIT word and address kept
                    check_value(TbStatStatusWord, st, ERROR, "status word after the reset");
                    check_value(TbStatLastCmd, x"0000", ERROR, "last command word after the reset");
                    check_value(TbStatTfInhibit, '0', ERROR, "terminal flag inhibit after the reset");
                    check_value(TbStatShutdown, "00", ERROR, "shutdowns after the reset");
                    check_value(TbStatFrame, x"00", ERROR, "frame number after the reset");
                    check_value(TbStatBit(4), '1', ERROR, "BIT word kept by the reset");
                    check_value(to_integer(unsigned(TbStatAddr)), Addr_c, ERROR, "address kept by the reset");
                    mcMsg(1, 2);
                    expectReply(1, st, Resp6_c, "after the reset, bus B");
                    pulseBitClr(x"FF");
                end loop;

                -- Mode code 8 illegal in the table and with a double error in its table entry, addressed and
                -- broadcast: no reset (no indication, the frame number kept), error codes 8 and 10
                mcMsg(0, 17, '0', x"005A");
                expectReply(1, st, 0, "frame number before mode code 8 without a reset");

                for c in 0 to 3 loop
                    -- Table word of mode codes 0 to 15 with T/R = '1': addressed (word 0) or broadcast (word 2)
                    K_v := tbTableAddr('1', 31, 0) when c mod 2 = 0 else tbTableAddr('1', 31, 2);
                    if c < 2 then
                        TbMem_v.hostWrite(K_v, x"FEFF");
                    else
                        TbMem_v.setErr(K_v, TbMemDouble);
                    end if;
                    N_v := TbEv_v.count(TbEvResetReq);
                    -- Mode code 2 on bus B with its event 3 cycles after the end of the status word (addressed) or
                    -- after the presentation cycle (broadcast), inside the cycles of a reset: answered
                    T_v := now + 10 us;
                    msgStart(0);
                    if c mod 2 = 0 then
                        sendAt('1', tbCmd(Addr_c, '1', 31, 8), T_v);
                        T2_v := T_v + 19.5 us + Resp6_c * Period_c + 18.5 us;
                    else
                        sendAt('1', tbCmd(31, '1', 31, 8), T_v);
                        T2_v := T_v + 19.5 us + (Resp6_c - 3 * H_c - TxLat_c - 1) * Period_c;
                    end if;
                    AR0_v := MsgR0_v;
                    msgStart(1);
                    sendAt('1', tbCmd(Addr_c, '1', 31, 2), T2_v + (3 - RxLat_c) * Period_c - 19.5 us);
                    if c mod 2 = 0 then
                        expectReply(1, st(me => '1'), Resp6_c, "mode code 2 after mode code 8, case " & to_string(c),
                                    other => false);
                        check_value(tbRxCount(0), AR0_v + 1, ERROR, "mode code 8, case " & to_string(c) & ": status word");
                        check_value(tbRxWord(0, AR0_v).Data, st(me => '1'), ERROR,
                                    "mode code 8, case " & to_string(c) & ": status word with the message error");
                    else
                        expectReply(1, st(me => '1', bcr => '1'), Resp6_c,
                                    "mode code 2 after a broadcast mode code 8, case " & to_string(c));
                    end if;
                    clk(20);
                    check_value(TbEv_v.count(TbEvResetReq), N_v, ERROR, "mode code 8, case " & to_string(c) & ": no reset");
                    check_value(TbStatFrame, x"5A", ERROR, "mode code 8, case " & to_string(c) & ": frame number kept");
                    checkLastErr(8 + 2 * (c / 2), "mode code 8 without a reset, case " & to_string(c));
                    TbMem_v.hostWrite(K_v, x"FFFF");
                    TbMem_v.setErr(K_v, TbMemOk);
                    pulseBitClr(x"FF");
                end loop;

            -------------------------------------------------------------------------------------------
            elsif run("test_broadcast") then
                -- TC-RT-08: broadcast commands (RT-MF-08 to RT-MF-10, RT-ST-04)
                rxMsg(0, 3, 4, addr => 31);
                expectNoReply("broadcast receive");
                checkReceived(3, 4, 1, 1, '1', "broadcast receive");
                checkStatus(0, st(bcr => '1'), "after a broadcast receive");

                -- Broadcast mode codes, executed without status word
                mcMsg(1, 1, addr => 31);
                expectNoReply("broadcast mode code 1");
                checkIndication(TbEvTimeSync, 0, lastRef, Resp6_c, "broadcast mode code 1");
                mcMsg(0, 3, addr => 31);
                expectNoReply("broadcast mode code 3");
                checkIndication(TbEvSelfTest, 0, lastRef, Resp6_c, "broadcast mode code 3");
                mcMsg(0, 4, addr => 31);
                expectNoReply("broadcast mode code 4");
                check_value(TbStatShutdown, "10", ERROR, "broadcast mode code 4: bus B shut down");
                mcMsg(0, 5, addr => 31);
                expectNoReply("broadcast mode code 5");
                check_value(TbStatShutdown, "00", ERROR, "broadcast mode code 5: override");
                mcMsg(1, 6, addr => 31);
                expectNoReply("broadcast mode code 6");
                check_value(TbStatTfInhibit, '1', ERROR, "broadcast mode code 6: terminal flag inhibited");
                mcMsg(1, 7, addr => 31);
                expectNoReply("broadcast mode code 7");
                check_value(TbStatTfInhibit, '0', ERROR, "broadcast mode code 7: override");
                mcMsg(0, 17, '0', x"4321", addr => 31);
                expectNoReply("broadcast mode code 17");
                checkIndication(TbEvFrameSync, 0, lastRef, Resp6_c, "broadcast mode code 17");
                check_value(TbStatFrame, x"21", ERROR, "broadcast mode code 17: frame number");
                mcMsg(0, 20, '0', x"0001", addr => 31);
                expectNoReply("broadcast mode code 20");
                check_value(TbStatShutdown, "10", ERROR, "broadcast mode code 20: bus B shut down");
                mcMsg(0, 21, '0', x"0001", addr => 31);
                expectNoReply("broadcast mode code 21");
                check_value(TbStatShutdown, "00", ERROR, "broadcast mode code 21: override");
                mcMsg(1, 8, addr => 31);
                expectNoReply("broadcast mode code 8");
                checkIndication(TbEvResetReq, 0, lastRef, Resp6_c, "broadcast mode code 8");
                mcMsg(1, 1, addr => 31);
                expectNoReply("broadcast mode code 1 after the reset");
                checkStatus(1, st(bcr => '1'), "after a broadcast mode code");

                -- Broadcast disabled: broadcast commands ignored
                TbCfgBcstEn <= '0';
                N_v         := TbEv_v.count(TbEvTimeSync);
                rxMsg(0, 3, 2, addr => 31);
                expectNoReply("broadcast receive, broadcast disabled");
                check_value(mem(tbDescAddr('0', 3, 2)), x"0001", ERROR, "broadcast disabled: not published");
                mcMsg(0, 1, addr => 31);
                expectNoReply("broadcast mode code 1, broadcast disabled");
                check_value(TbEv_v.count(TbEvTimeSync), N_v, ERROR, "broadcast disabled: mode code 1 not executed");
                TbCfgBcstEn <= '1';

                -- Broadcast RT to RT: the RT receives without status word
                msgStart(1);
                rndData(3);
                sendWord('1', tbCmd(31, '0', 5, 3), 4 us);
                sendWord('1', tbCmd(Other_c, '1', 2, 3));
                sendWord('1', tbStatus(Other_c), RtGap_c(0));
                sendData(3);
                expectNoReply("broadcast RT to RT");
                checkReceived(5, 3, 1, 1, '1', "broadcast RT to RT");

                -- The transmit command after the broadcast receive command addresses the RT: it transmits and does
                -- not receive
                setCtrl('1', 6, 0);
                msgStart(0);
                sendWord('1', tbCmd(31, '0', 5, 3), 4 us);
                sendWord('1', tbCmd(Addr_c, '1', 6, 3));
                expectReply(4, st, Resp6_c, "broadcast receive, then a transmit command to the RT");

                for k in 0 to 2 loop
                    check_value(replyData(k), mem(tbBufAddr('1', 6, 0, k)), ERROR,
                                "transmit after a broadcast receive: data word " & to_string(k));
                end loop;

                check_value(mem(tbDescAddr('0', 5, 2)), x"0001", ERROR, "transmitting terminal: nothing received");

            -------------------------------------------------------------------------------------------
            elsif run("test_rt_to_rt") then
                -- TC-RT-09: the RT as the receiving terminal of RT to RT transfers (RT-MF-03, RT-MF-04, RT-DV-04,
                -- RT-DV-05, RT-SU-02)
                setCtrl('0', 4, 0, rec => '1');

                for i in 0 to 2 loop
                    msgStart(i mod 2);
                    rndData(3);
                    W_v        := tbCmd(Other_c, '1', 2, 3);
                    sendWord('1', tbCmd(Addr_c, '0', 4, 3), 4 us);
                    sendWord('1', W_v);
                    sendWord('1', tbStatus(Other_c), RtGap_c(i));
                    sendData(3);
                    expectReply(1, st, Resp6_c, "RT to RT, other terminal after " & to_string(RtGap_c(i) + 2 us));
                    checkReceived(4, 3, (i + 1) mod 2, i + 1, '0', "RT to RT " & to_string(i));
                    Rec_v      := expRec(tbCmd(Addr_c, '0', 4, 3), st, 0, i mod 2, '1', 3);
                    Rec_v.RtRt := '1';
                    Rec_v.Cmd2 := W_v;
                    Rec_v.Buf  := (i + 1) mod 2;
                    checkRecord(recCount - 1, Rec_v, "RT to RT " & to_string(i));
                end loop;

                -- First data word 56.5 us after the reference crossing of the receive command: valid; 57.5 us: time-out
                for i in 0 to 1 loop
                    msgStart(0);
                    rndData(2);
                    sendWord('1', tbCmd(Addr_c, '0', 4, 2), 4 us);
                    sendWord('1', tbCmd(Other_c, '1', 2, 2));
                    sendWord('1', tbStatus(Other_c), RtLate_c(i));
                    sendData(2);
                    if i = 0 then
                        expectReply(1, st, Resp6_c, "RT to RT, first data word after 56.5 us");
                        checkReceived(4, 2, 0, 4, '0', "RT to RT, first data word after 56.5 us");
                    else
                        expectNoReply("RT to RT, first data word after 57.5 us");
                        check_value(mem(tbDescAddr('0', 4, 2)), x"0004", ERROR, "RT to RT time-out: not published");
                        checkLastErr(6, "RT to RT, first data word after 57.5 us");
                    end if;
                end loop;

                -- First data word 58.0 us after the reference crossing of the receive command, contiguous to a late
                -- status word: the timer of 76 us ends the message before the event of that word
                msgStart(0);
                rndData(2);
                sendWord('1', tbCmd(Addr_c, '0', 4, 2), 4 us);
                sendWord('1', tbCmd(Other_c, '1', 2, 2));
                sendWord('1', tbStatus(Other_c), RtLate_c(1) + 0.5 us);
                sendData(2);
                expectNoReply("RT to RT, first data word after 58.0 us");
                check_value(mem(tbDescAddr('0', 4, 2)), x"0004", ERROR, "RT to RT, 58.0 us: not published");
                checkLastErr(6, "RT to RT, first data word after 58.0 us");

                -- No status word of the other terminal: time-out 76 us after the event of the receive command
                msgStart(1);
                sendWord('1', tbCmd(Addr_c, '0', 4, 2), 4 us);
                sendWord('1', tbCmd(Other_c, '1', 2, 2));
                expectNoReply("RT to RT without status word");
                wait for 40 us;
                checkLastErr(6, "RT to RT without status word");
                T_v := TbEv_v.get(TbEvLogPush, recCount - 1).T - tbSentWord(1, MsgS0_v).TRef;
                check_value(T_v >= 76 us + (RxLat_c - 1) * Period_c and T_v <= 76 us + (RxLat_c + 40) * Period_c, ERROR,
                            "RT to RT without status word: time-out " & to_string(T_v) & " after the receive command");

                -- Status word of the other terminal without data words: time-out (code 6)
                msgStart(0);
                sendWord('1', tbCmd(Addr_c, '0', 4, 2), 4 us);
                sendWord('1', tbCmd(Other_c, '1', 2, 2));
                sendWord('1', tbStatus(Other_c), RtGap_c(0));
                expectNoReply("RT to RT without data words");
                checkLastErr(6, "RT to RT without data words");

                -- Status word with another address than that of the transmit command
                msgStart(0);
                rndData(2);
                sendWord('1', tbCmd(Addr_c, '0', 4, 2), 4 us);
                sendWord('1', tbCmd(Other_c, '1', 2, 2));
                sendWord('1', tbStatus(Other_c + 1), RtGap_c(0));
                sendData(2);
                expectNoReply("RT to RT, status word with another address");
                checkLastErr(7, "RT to RT, status word with another address");

                -- Second command with T/R = '0', to address 31 (broadcast disabled), to subaddress 31: format error
                TbCfgBcstEn <= '0';

                for i in 0 to 3 loop
                    N_v := recCount;
                    msgStart(i mod 2);
                    sendWord('1', tbCmd(Addr_c, '0', 4, 2), 4 us);
                    if i = 0 then
                        sendWord('1', tbCmd(Other_c, '0', 2, 2));
                    elsif i = 1 then
                        sendWord('1', tbCmd(31, '1', 2, 2));
                    elsif i = 2 then
                        sendWord('1', tbCmd(Other_c, '1', 31, 2));
                    else
                        sendWord('1', tbCmd(Other_c, '1', 0, 2));
                    end if;
                    expectNoReply("RT to RT, wrong transmit command " & to_string(i));
                    check_value(recCount, N_v + 1, ERROR, "RT to RT, wrong transmit command " & to_string(i) &
                                                          ": one record at once");
                    checkLastErr(7, "RT to RT, wrong transmit command " & to_string(i));
                end loop;

                TbCfgBcstEn <= '1';

                -- In place of the status word of the other terminal: a data word, an invalid word (format error), a
                -- valid command to the RT (it supersedes the transfer)
                for i in 0 to 1 loop
                    msgStart(i);
                    rndData(2);
                    sendWord('1', tbCmd(Addr_c, '0', 4, 2), 4 us);
                    sendWord('1', tbCmd(Other_c, '1', 2, 2));
                    if i = 0 then
                        sendWord('0', tbStatus(Other_c), RtGap_c(0));
                    else
                        sendFault('1', tbStatus(Other_c), TbFaultParity, gap => RtGap_c(0));
                    end if;
                    sendData(2);
                    expectNoReply("RT to RT, word " & to_string(i) & " in place of the status word");
                    checkLastErr(7, "RT to RT, word " & to_string(i) & " in place of the status word");
                end loop;

                setCtrl('1', 6, 1);
                msgStart(0);
                sendWord('1', tbCmd(Addr_c, '0', 4, 2), 4 us);
                sendWord('1', tbCmd(Other_c, '1', 2, 2));
                sendWord('1', tbCmd(Addr_c, '1', 6, 2), RtGap_c(0));
                expectReply(3, st, Resp6_c, "transmit command to the RT in place of the status word");

                for k in 0 to 1 loop
                    check_value(replyData(k), mem(tbBufAddr('1', 6, 1, k)), ERROR,
                                "transmit command in place of the status word: data word " & to_string(k));
                end loop;

                checkLastErr(9, "RT to RT superseded in place of the status word");
                check_value(mem(tbDescAddr('0', 4, 2)), x"0004", ERROR, "RT to RT superseded: not published");

                -- Transmit command to the RT itself: it supersedes the receive command
                setCtrl('1', 6, 1);
                msgStart(1);
                sendWord('1', tbCmd(Addr_c, '0', 4, 2), 4 us);
                sendWord('1', tbCmd(Addr_c, '1', 6, 2));
                expectReply(3, st, Resp6_c, "transmit command to the RT after its receive command");

                for k in 0 to 1 loop
                    check_value(replyData(k), mem(tbBufAddr('1', 6, 1, k)), ERROR,
                                "transmit command to the RT after its receive command: data word " & to_string(k));
                end loop;

                checkLastErr(9, "receive command superseded by the transmit command");

                -- Data word with a parity error
                msgStart(0);
                rndData(3);
                sendWord('1', tbCmd(Addr_c, '0', 4, 3), 4 us);
                sendWord('1', tbCmd(Other_c, '1', 2, 3));
                sendWord('1', tbStatus(Other_c), RtGap_c(0));
                sendWord('0', Data_v(0));
                sendFault('0', Data_v(1), TbFaultParity);
                sendWord('0', Data_v(2));
                expectNoReply("RT to RT, data word with a parity error");
                checkLastErr(1, "RT to RT, data word with a parity error");
                check_value(mem(tbDescAddr('0', 4, 2)), x"0004", ERROR, "RT to RT errors: not published");

            -------------------------------------------------------------------------------------------
            elsif run("test_data_errors") then

                -- TC-RT-10: data word and message validation (RT-DV-01 to RT-DV-03, RT-DV-06, RT-ST-03)
                for i in 0 to 7 loop
                    B_v := i mod 2;
                    K_v := to_integer(unsigned(mem(tbDescAddr('0', 7, 2))));
                    W_v := mem(tbDescAddr('0', 7, 1));
                    msgStart(B_v);
                    rndData(4);
                    sendWord('1', tbCmd(Addr_c, '0', 7, 3), 4 us);
                    if i = 7 then
                        -- First data word not contiguous to the command
                        sendWord('0', Data_v(0), 0.6 us);
                    else
                        sendWord('0', Data_v(0));
                    end if;

                    case i is

                        when 0 =>
                            -- Invalid words: parity, Manchester code, sync
                            sendFault('0', Data_v(1), TbFaultParity);
                            sendWord('0', Data_v(2));
                            N_v := 1;
                        when 1 =>
                            sendFault('0', Data_v(1), TbFaultMissMid, 7);
                            sendWord('0', Data_v(2));
                            N_v := 1;
                        when 2 =>
                            sendFault('0', Data_v(1), TbFaultSyncHalf, 0, 1.0 us);
                            sendWord('0', Data_v(2));
                            N_v := 1;
                        when 3 =>
                            -- Data word with the command sync
                            sendWord('1', Data_v(1));
                            sendWord('0', Data_v(2));
                            N_v := 2;
                        when 4 =>
                            -- Data word not contiguous
                            sendWord('0', Data_v(1), 0.6 us);
                            sendWord('0', Data_v(2));
                            N_v := 3;
                        when 5 =>
                            -- One data word too few: detected 21.0 us after the event of the last word
                            sendWord('0', Data_v(1));
                            N_v := 4;
                        when 6 =>
                            -- One data word too many
                            sendWord('0', Data_v(1));
                            sendWord('0', Data_v(2));
                            sendWord('0', Data_v(3));
                            N_v := 5;
                        when others =>
                            sendWord('0', Data_v(1));
                            sendWord('0', Data_v(2));
                            N_v := 3;

                    end case;

                    expectNoReply("data error " & to_string(N_v));
                    check_value(to_integer(unsigned(mem(tbDescAddr('0', 7, 2)))), K_v, ERROR,
                                "data error " & to_string(N_v) & ": message count unchanged");
                    check_value(mem(tbDescAddr('0', 7, 1)), W_v, ERROR,
                                "data error " & to_string(N_v) & ": receive status word unchanged");
                    checkLastErr(N_v, "data error " & to_string(N_v));
                    if N_v = 4 then
                        T_v := TbEv_v.get(TbEvLogPush, recCount - 1).T - lastRef;
                        -- The event comes rxLatency after the reference crossing, the word timer runs 42H from it
                        check_value(T_v >= 21 us + (RxLat_c - 1) * Period_c and T_v <= 21 us + (RxLat_c + 40) * Period_c,
                                    ERROR,
                                    "word count too low: detected " & to_string(T_v) & " after the last word");
                    end if;
                    checkStatus(B_v, st(me => '1'), "after data error " & to_string(N_v));
                    -- The next command is answered normally
                    rxMsg(1 - B_v, 7, 3);
                    expectReply(1, st, Resp6_c, "receive after data error " & to_string(N_v));
                    checkReceived(7, 3, (K_v + 1) mod 2, K_v + 1, '0', "receive after data error " & to_string(N_v));
                end loop;

            -------------------------------------------------------------------------------------------
            elsif run("test_superseding") then
                -- TC-RT-11: superseding commands (RT-SU-01 to RT-SU-04, RT-TM-03)
                setCtrl('1', 9, 0);
                setCtrl('1', 10, 0);

                for i in 0 to 4 loop
                    if i = 1 then
                        TbCfgRespTime <= cyc(RespMax_c);
                        N_v           := RespMax_c;
                    else
                        TbCfgRespTime <= cyc(Resp6_c);
                        N_v           := Resp6_c;
                    end if;
                    K_v := TbEv_v.count(TbEvTxAbort);
                    T_v := now + 10 us;
                    -- Message on bus A, and the start of the new command on bus B
                    msgStart(0);
                    rndData(10);

                    case i is

                        when 0 =>
                            -- Receiving data words: the new command during data word 4
                            sendAt('1', tbCmd(Addr_c, '0', 8, 10), T_v);
                            sendData(10);
                            T2_v := T_v + 85 us;
                        when 1 =>
                            -- Waiting for the response time: the event of the new command 5 us after the reference
                            -- crossing of the last data word
                            sendAt('1', tbCmd(Addr_c, '0', 8, 2), T_v);
                            sendData(2);
                            T2_v := T_v + 45 us;
                        when 2 =>
                            -- Sending the status word
                            sendAt('1', tbCmd(Addr_c, '0', 8, 1), T_v);
                            sendData(1);
                            T2_v := T_v + 34 us;
                        when 3 =>
                            -- Sending data words
                            sendAt('1', tbCmd(Addr_c, '1', 10, 32), T_v);
                            T2_v := T_v + 200 us;
                        when others =>
                            -- RT to RT, waiting for the status word of the other terminal
                            sendAt('1', tbCmd(Addr_c, '0', 8, 3), T_v);
                            sendWord('1', tbCmd(Other_c, '1', 2, 3));
                            T2_v := T_v + 35 us;

                    end case;

                    AR0_v := MsgR0_v;
                    AT0_v := MsgT0_v;
                    msgStart(1);
                    sendAt('1', tbCmd(Addr_c, '1', 9, 2), T2_v);
                    expectReply(3, st, N_v, "new command on bus B, case " & to_string(i), other => false);

                    for k in 0 to 1 loop
                        check_value(replyData(k), mem(tbBufAddr('1', 9, 0, k)), ERROR,
                                    "new command on bus B, case " & to_string(i) & ": data word " & to_string(k));
                    end loop;

                    tbWaitSent(0, 1 ms);
                    wait for 40 us;
                    -- The old message: no word after the new command, not published, record "superseded"
                    if i = 2 or i = 3 then
                        check_value(TbEv_v.count(TbEvTxAbort), K_v + 1, ERROR, "case " & to_string(i) & ": Tx_Abort");
                        check_value(TbBus_v.txnCount(0), AT0_v + 1, ERROR,
                                    "case " & to_string(i) & ": one transmission on bus A");
                        check_value(TbBus_v.txnGet(0, AT0_v).TEnd <= tbSentWord(1, MsgS0_v).TRef +
                                    (RxLat_c + 10) * Period_c, ERROR,
                                    "case " & to_string(i) & ": transmission on bus A ended at once");
                    else
                        check_value(tbRxCount(0), AR0_v, ERROR, "case " & to_string(i) & ": no word on bus A");
                        check_value(TbEv_v.count(TbEvTxAbort), K_v, ERROR, "case " & to_string(i) & ": no Tx_Abort");
                    end if;
                    check_value(mem(tbDescAddr('0', 8, 2)), x"0000", ERROR,
                                "case " & to_string(i) & ": receive message not published");
                    check_value(mem(tbDescAddr('1', 10, 2)), x"0000", ERROR,
                                "case " & to_string(i) & ": transmit message not published");
                    check_value(TbStatTxInUse, '0', ERROR, "case " & to_string(i) & ": no buffer in use");
                    checkLastErr(9, "case " & to_string(i));
                    checkStatus(1, st, "case " & to_string(i) & ": no message error");
                end loop;

                -- A command on the same bus right after a message (RT-TM-03): 1 us after the end of the status word
                TbCfgRespTime <= cyc(Resp6_c);
                T_v           := now + 10 us;
                msgStart(0);
                rndData(1);
                sendAt('1', tbCmd(Addr_c, '0', 8, 1), T_v);
                sendData(1);
                T2_v          := T_v + 39.5 us + Resp6_c * Period_c + 18.5 us + 1 us;
                sendAt('1', tbCmd(Addr_c, '1', 9, 2), T2_v);
                tbWaitRx(0, MsgR0_v, 4, 300 us, Ok_v);
                check_value(Ok_v, ERROR, "command right after a message: both answered");
                check_value(tbRxWord(0, MsgR0_v).Data, st, ERROR, "command right after a message: first status word");
                check_value(tbRxWord(0, MsgR0_v + 1).Data, st, ERROR, "command right after a message: second status word");
                T_v           := tbRxWord(0, MsgR0_v + 1).TMidSync - (T2_v + 19.5 us);
                check_value(T_v >= (Resp6_c - 1) * Period_c and T_v <= (Resp6_c + 1) * Period_c, ERROR,
                            "command right after a message: response time " & to_string(T_v));
                wait for 40 us;

                -- A command on bus B with its event from 2 cycles before to 1 cycle after the cycle of Tx_Done of a
                -- receive message on bus A (the end of its status word): the message on bus A is published to its own
                -- subaddress
                for off in -2 to 1 loop
                    K_v  := to_integer(unsigned(mem(tbDescAddr('0', 12, 2))));
                    T_v  := now + 10 us;
                    msgStart(0);
                    rndData(1);
                    sendAt('1', tbCmd(Addr_c, '0', 12, 1), T_v);
                    sendData(1);
                    T2_v := T_v + 39.5 us + Resp6_c * Period_c + 18.5 us;
                    msgStart(1);
                    sendAt('1', tbCmd(Addr_c, '1', 9, 2), T2_v + (off - 1 - RxLat_c) * Period_c - 19.5 us);
                    expectReply(3, st, Resp6_c, "command at Tx_Done of a message, offset " & to_string(off),
                                other => false);
                    -- (an event before the cycle of Tx_Done supersedes the message: not published)
                    N_v := to_integer(unsigned(mem(tbDescAddr('0', 12, 2))));
                    check_value(N_v = K_v + 1 or (off < 1 and N_v = K_v), ERROR,
                                "command at Tx_Done, offset " & to_string(off) & ": message published or superseded");
                    check_value(mem(tbDescAddr('0', 9, 2)), x"0000", ERROR,
                                "command at Tx_Done, offset " & to_string(off) & ": not published to the new subaddress");
                end loop;

                -- A command on bus B with its event around the presentation cycle of a broadcast mode code 4 on bus A:
                -- the transmitter of bus B is shut down (the other bus than that of the broadcast command), never that
                -- of bus A
                for off in -2 to 1 loop
                    N_v := TbEv_v.count(TbEvSdSet);
                    T_v := now + 10 us;
                    msgStart(0);
                    sendAt('1', tbCmd(31, '1', 31, 4), T_v);
                    -- Presentation cycle: one cycle before the indication of RT-TM-04
                    T2_v := T_v + 19.5 us + (Resp6_c - 3 * H_c - TxLat_c - 1) * Period_c;
                    msgStart(1);
                    sendAt('1', tbCmd(Addr_c, '1', 31, 2), T2_v + (off - RxLat_c) * Period_c - 19.5 us);
                    tbWaitSent(1, 1 ms);
                    wait for 40 us;

                    for i in N_v to TbEv_v.count(TbEvSdSet) - 1 loop
                        check_value(TbEv_v.get(TbEvSdSet, i).B, 1, ERROR,
                                    "broadcast mode code 4 at a new command, offset " & to_string(off) & ": bus B");
                    end loop;

                    if off >= 1 then
                        check_value(TbEv_v.count(TbEvSdSet), N_v + 1, ERROR,
                                    "broadcast mode code 4 at a new command, offset " & to_string(off) & ": executed");
                    end if;
                    -- Both transmitters released
                    mcMsg(0, 5, addr => 31);
                    expectNoReply("broadcast mode code 5");
                    mcMsg(1, 5, addr => 31);
                    expectNoReply("broadcast mode code 5 on bus B");
                end loop;

                -- Record bit 6 (status word sent): the transmitter of bus B shut down (mode code 4 on bus A), a
                -- transmit command on bus B: '0' when the suppressed transmission ends, '0' when a command on bus A
                -- supersedes it; with bus B released, superseded: '1'
                setCtrl('1', 14, 0, rec => '1');
                mcMsg(0, 4);
                expectReply(1, st, Resp6_c, "shutdown of bus B");

                for c in 0 to 2 loop
                    if c = 2 then
                        mcMsg(0, 5);
                        expectReply(1, st, Resp6_c, "override of the shutdown of bus B");
                    end if;
                    K_v := TbBus_v.txnCount(1);
                    N_v := recCount;
                    T_v := now + 10 us;
                    msgStart(1);
                    sendAt('1', tbCmd(Addr_c, '1', 14, 32), T_v);
                    if c = 0 then
                        tbWaitSent(1, 1 ms);
                        wait for 750 us;
                        check_value(recCount, N_v + 1, ERROR, "suppressed transmission: record");
                        checkLastErr(0, "suppressed transmission");
                    else
                        msgStart(0);
                        sendAt('1', tbCmd(Addr_c, '1', 9, 2), T_v + 200 us);
                        expectReply(3, st, Resp6_c, "command superseding a transmission on bus B, case " & to_string(c),
                                    other => false);
                        tbWaitSent(1, 1 ms);
                        wait for 40 us;
                        checkLastErr(9, "transmission on bus B superseded, case " & to_string(c));
                    end if;
                    Me_v := '1' when c = 2 else '0';
                    check_value(lastSent, Me_v, ERROR, "record bit 6 (status word sent), case " & to_string(c));
                    if c < 2 then
                        check_value(TbBus_v.txnCount(1), K_v, ERROR, "no transmission on the shut-down bus B");
                    end if;
                end loop;

                setCtrl('1', 14, 0);

                -- (a) to (c): a valid command on bus B with its event swept cycle by cycle while reads of a message on
                -- bus A are in flight (architecture section 6.2). The new command is answered from its own buffer, the
                -- message on bus A ends with "superseded"; the memory read log shows the stale responses (staleRead).
                -- (b2) and (c2): (b) and (c) with a double error in the read in flight and a receive command on bus B:
                -- the double error of the old message never reaches the new one (no message error, published)
                setCtrl('1', 9, 0);
                setCtrl('1', 11, 1);
                TbMem_v.hostWrite(tbTableAddr('1', 11, 0), x"0000");

                for part in 0 to 4 loop
                    Hit_v := 0;
                    if part = 3 then
                        TbMem_v.setErr(tbBufAddr('1', 10, 0, 2), TbMemDouble);
                    elsif part = 4 then
                        TbMem_v.setErr(tbBufAddr('1', 10, 0, 2), TbMemOk);
                        TbMem_v.setErr(tbDescAddr('0', 12, 1), TbMemDouble);
                    end if;

                    for off in 0 to MemLatency_g + 10 loop
                        R0_v := TbMem_v.rdCount;
                        K_v  := TbEv_v.count(TbEvTxAbort);
                        T_v  := now + 10 us;
                        msgStart(0);
                        rndData(2);

                        case part is

                            when 0 =>
                                -- (a) Lookup of a transmit command to subaddress 11 (illegal, buffer 1): the event on bus
                                -- B 1 to MemLatency_g + 11 cycles after it
                                sendAt('1', tbCmd(Addr_c, '1', 11, 2), T_v);
                                T2_v := T_v + (off + 1) * Period_c;
                            when 1 | 3 =>
                                -- (b) Fetch of data word 2 of a transmission of subaddress 10: around the cycle in which
                                -- the encoder takes data word 0 (the start of the parity bit of the status word)
                                sendAt('1', tbCmd(Addr_c, '1', 10, 32), T_v);
                                T2_v := T_v + 17.5 us + (Resp6_c - TxLat_c + off - 2 - RxLat_c) * Period_c;
                            when others =>
                                -- (c) Data job of data word 0 of a receive message to subaddress 12 (the read of its
                                -- receive status word): the event on bus B 0 to MemLatency_g + 10 cycles after that of
                                -- data word 0
                                sendAt('1', tbCmd(Addr_c, '0', 12, 2), T_v);
                                sendData(2);
                                T2_v := T_v + 20 us + off * Period_c;

                        end case;

                        AR0_v := MsgR0_v;
                        AT0_v := MsgT0_v;
                        N_v   := to_integer(unsigned(mem(tbDescAddr('0', 12, 2))));
                        B_v   := to_integer(unsigned(mem(tbDescAddr('0', 13, 2))));
                        msgStart(1);
                        if part <= 2 then
                            sendAt('1', tbCmd(Addr_c, '1', 9, 2), T2_v);
                            expectReply(3, st, Resp6_c, "sweep " & to_string(part) & ", offset " & to_string(off),
                                        other => false);

                            for k in 0 to 1 loop
                                check_value(replyData(k), mem(tbBufAddr('1', 9, 0, k)), ERROR,
                                            "sweep " & to_string(part) & ", offset " & to_string(off) &
                                            ": data word " & to_string(k));
                            end loop;

                        else
                            -- (the double error, when read for the old message before the new command, sets BIT bit 4
                            -- and with it the terminal flag of the new status word)
                            rndData(2);
                            sendAt('1', tbCmd(Addr_c, '0', 13, 2), T2_v);
                            sendData(2);
                            tbWaitRx(1, MsgR0_v, 1, 200 us, Ok_v);
                            check_value(Ok_v, ERROR, "sweep " & to_string(part) & ", offset " & to_string(off) &
                                                     ": status word of the new command");
                            if Ok_v then
                                W_v := tbRxWord(1, MsgR0_v).Data;
                                check_value(W_v = st or W_v = st(tf => '1'), ERROR,
                                            "sweep " & to_string(part) & ", offset " & to_string(off) &
                                            ": status word of the new command without the message error");
                            end if;
                        end if;

                        tbWaitSent(0, 1 ms);
                        tbWaitSent(1, 1 ms);
                        wait for 40 us;
                        if part = 1 or part = 3 then
                            check_value(TbEv_v.count(TbEvTxAbort), K_v + 1, ERROR,
                                        "sweep " & to_string(part) & ", offset " & to_string(off) &
                                        ": transmission on bus A aborted");
                            check_value(mem(tbDescAddr('1', 10, 2)), x"0000", ERROR,
                                        "sweep " & to_string(part) & ", offset " & to_string(off) & ": not published");
                        else
                            check_value(tbRxCount(0), AR0_v, ERROR,
                                        "sweep " & to_string(part) & ", offset " & to_string(off) & ": no word on bus A");
                        end if;
                        check_value(to_integer(unsigned(mem(tbDescAddr('0', 12, 2)))), N_v, ERROR,
                                    "sweep " & to_string(part) & ", offset " & to_string(off) & ": SA 12 not published");
                        if part <= 2 then
                            checkUntouched('0', 9, 0, "sweep " & to_string(part) & ", offset " & to_string(off));
                            checkUntouched('0', 9, 1, "sweep " & to_string(part) & ", offset " & to_string(off));
                            checkLastErr(9, "sweep " & to_string(part) & ", offset " & to_string(off));
                            Stale_v := staleRead(R0_v, tbTableAddr('1', 9, 0));
                        else
                            checkReceived(13, 2, pubBuf(13), B_v + 1, '0',
                                          "sweep " & to_string(part) & ", offset " & to_string(off) & ": SA 13");
                            Stale_v := staleRead(R0_v, tbTableAddr('0', 13, 0));
                            -- The double error of the old message, when it was read, is still reported: BIT bit 4 (the
                            -- double error event of the EDAC monitor) and the terminal flag of the next status word
                            if part = 3 then
                                Ded_v := readLogged(R0_v, tbBufAddr('1', 10, 0, 2));
                            else
                                Ded_v := readLogged(R0_v, tbDescAddr('0', 12, 1));
                            end if;
                            check_value(TbStatBit(4) = '1', Ded_v, ERROR,
                                        "sweep " & to_string(part) & ", offset " & to_string(off) &
                                        ": BIT bit 4 exactly when the double error was read");
                            Me_v := '1' when Ded_v else '0';
                            txMsg(0, 9, 1);
                            expectReply(2, st(tf => Me_v), Resp6_c,
                                        "sweep " & to_string(part) & ", offset " & to_string(off) & ": next status word");
                            pulseBitClr(x"FF");
                        end if;
                        if Stale_v then
                            Hit_v := Hit_v + 1;
                        end if;
                    end loop;

                    seqNote("sweep " & to_string(part) & ": " & to_string(Hit_v) & " offsets with a stale response");
                    check_value(Hit_v > 0, ERROR, "sweep " & to_string(part) & ": a response of the message on bus A " &
                                                  "after the start of the lookup of the new command");
                end loop;

                TbMem_v.setErr(tbDescAddr('0', 12, 1), TbMemOk);
                TbMem_v.hostWrite(tbTableAddr('1', 11, 0), x"FFFF");

                -- (d) A command on bus B with its event 2 to MemLatency_g + 22 cycles after the cycle of Tx_Done of a
                -- receive message on bus A: during the publication. Without an error: published, the new command
                -- answered. With a double error in the message count (subaddress 13): no publication, error code 14;
                -- mode code 2 on bus B reports the message error only when the failed publication came before it
                -- (sequence over the offsets: '0' up to a cycle, '1' from it, both seen)
                for pass in 0 to 1 loop
                    Seen_v := "00";
                    Me_v   := '0';
                    if pass = 1 then
                        TbMem_v.setErr(tbDescAddr('0', 13, 2), TbMemDouble);
                    end if;

                    for off in 2 to MemLatency_g + 22 loop
                        B_v  := 12 + pass;
                        K_v  := to_integer(unsigned(mem(tbDescAddr('0', B_v, 2))));
                        T_v  := now + 10 us;
                        msgStart(0);
                        rndData(1);
                        sendAt('1', tbCmd(Addr_c, '0', B_v, 1), T_v);
                        sendData(1);
                        T2_v := T_v + 39.5 us + Resp6_c * Period_c + 18.5 us;
                        msgStart(1);
                        if pass = 0 then
                            sendAt('1', tbCmd(Addr_c, '1', 9, 2), T2_v + (off - 1 - RxLat_c) * Period_c - 19.5 us);
                            expectReply(3, st, Resp6_c, "publication, offset " & to_string(off), other => false);
                            check_value(to_integer(unsigned(mem(tbDescAddr('0', 12, 2)))), K_v + 1, ERROR,
                                        "publication, offset " & to_string(off) & ": published");
                        else
                            sendAt('1', tbCmd(Addr_c, '1', 31, 2), T2_v + (off - 1 - RxLat_c) * Period_c - 19.5 us);
                            tbWaitRx(1, MsgR0_v, 1, 200 us, Ok_v);
                            check_value(Ok_v, ERROR, "failed publication, offset " & to_string(off) & ": mode code 2");
                            if Ok_v then
                                W_v                                          := tbRxWord(1, MsgR0_v).Data;
                                check_value(W_v = st or W_v = st(me => '1'), ERROR,
                                            "failed publication, offset " & to_string(off) & ": status word");
                                check_value(Me_v = '0' or W_v(10) = '1', ERROR,
                                            "failed publication, offset " & to_string(off) &
                                            ": message error bit after it at a smaller offset");
                                Me_v                                         := W_v(10);
                                Seen_v(to_integer(unsigned'('0' & W_v(10)))) := '1';
                            end if;
                            wait for 40 us;
                            check_value(to_integer(unsigned(mem(tbDescAddr('0', 13, 2)))), K_v, ERROR,
                                        "failed publication, offset " & to_string(off) & ": count kept");
                            checkLastErr(14, "failed publication, offset " & to_string(off));
                            pulseBitClr(x"10");
                        end if;
                    end loop;

                    if pass = 1 then
                        check_value(Seen_v, "11", ERROR, "failed publication: both orders with the new command");
                        TbMem_v.setErr(tbDescAddr('0', 13, 2), TbMemOk);
                    end if;
                end loop;

                -- A command on bus B with its event in the cycle before, in and after the presentation cycle of a mode
                -- code 1 on bus A (both words at the same phase of the clock, so their events differ by whole cycles):
                -- up to the presentation cycle the mode code is superseded and not executed, after it executed
                for off in -1 to 1 loop
                    N_v := TbEv_v.count(TbEvTimeSync);
                    T_v := now + 10 us;
                    msgStart(0);
                    sendAt('1', tbCmd(Addr_c, '1', 31, 1), T_v);
                    msgStart(1);
                    sendAt('1', tbCmd(Addr_c, '1', 9, 2), T_v + (Resp6_c - RespFix_c + off) * Period_c);
                    expectReply(3, st, Resp6_c, "command at the presentation of a mode code, offset " & to_string(off),
                                other => false);
                    if off <= 0 then
                        check_value(TbEv_v.count(TbEvTimeSync), N_v, ERROR,
                                    "mode code 1 superseded at offset " & to_string(off) & ": not executed");
                    else
                        check_value(TbEv_v.count(TbEvTimeSync), N_v + 1, ERROR,
                                    "mode code 1 presented before the command at offset " & to_string(off) &
                                    ": executed");
                    end if;
                end loop;

                -- Valid commands on both buses in the same cycle: bus A answered (RT-SU-03)
                N_v := TbEv_v.count(TbEvTimeSync);
                T_v := now + 10 us;
                msgStart(1);
                sendAt('1', tbCmd(Addr_c, '1', 31, 1), T_v);
                msgStart(0);
                sendAt('1', tbCmd(Addr_c, '1', 31, 1), T_v);
                expectReply(1, st, Resp6_c, "commands on both buses in the same cycle");
                check_value(TbEv_v.count(TbEvTimeSync), N_v + 1, ERROR, "both buses in the same cycle: one command");

            -------------------------------------------------------------------------------------------
            elsif run("test_illegal") then
                -- TC-RT-12: illegal commands (RT-IL-01 to RT-IL-03, RT-MC-14, RT-CV-04)
                -- Table: word count 4 of receive subaddress 3, word count 20 of transmit subaddress 3, broadcast
                -- word count 5 of receive subaddress 3, mode codes 3 and 9 with T/R = '1'
                TbMem_v.hostWrite(tbTableAddr('0', 3, 0), x"FFEF");
                TbMem_v.hostWrite(tbTableAddr('1', 3, 1), x"FFEF");
                TbMem_v.hostWrite(tbTableAddr('0', 3, 2), x"FFDF");
                TbMem_v.hostWrite(tbTableAddr('1', 31, 0), x"FDF7");

                rxMsg(0, 3, 4);
                expectReply(1, st(me => '1'), Resp6_c, "illegal receive");
                check_value(mem(tbDescAddr('0', 3, 2)), x"0000", ERROR, "illegal receive: not published");
                checkUntouched('0', 3, 1, "illegal receive");
                checkLastErr(8, "illegal receive");
                txMsg(1, 3, 20);
                expectReply(1, st(me => '1'), Resp6_c, "illegal transmit: status word only");
                check_value(mem(tbDescAddr('1', 3, 2)), x"0000", ERROR, "illegal transmit: not published");
                rxMsg(0, 3, 5, addr => 31);
                expectNoReply("illegal broadcast receive");
                check_value(mem(tbDescAddr('0', 3, 2)), x"0000", ERROR, "illegal broadcast receive: not published");
                checkStatus(0, st(me => '1', bcr => '1'), "after an illegal broadcast receive");
                -- Legal neighbours
                rxMsg(1, 3, 3);
                expectReply(1, st, Resp6_c, "legal receive, word count 3");
                txMsg(0, 3, 21);
                expectReply(22, st, Resp6_c, "legal transmit, word count 21");

                -- Mode codes: subaddress 0 uses the entry of subaddress 31
                N_v := TbEv_v.count(TbEvSelfTest);

                for sa in 0 to 1 loop
                    mcMsg(sa, 3, sa => 31 * sa);
                    expectReply(1, st(me => '1'), Resp6_c, "illegal mode code 3, SA " & to_string(31 * sa));
                    mcMsg(sa, 9, sa => 31 * sa);
                    expectReply(1, st(me => '1'), Resp6_c, "illegal mode code 9, SA " & to_string(31 * sa));
                end loop;

                check_value(TbEv_v.count(TbEvSelfTest), N_v, ERROR, "illegal mode code 3 not executed");

                -- Mode code 17 with T/R = '1' (no defined format): a reserved mode code, legal in the table, then
                -- illegal
                N_v := TbEv_v.count(TbEvFrameSync);
                mcMsg(0, 17, '1');
                expectReply(2, st, Resp6_c, "mode code 17 with T/R = '1'");
                check_value(replyData(0), x"0000", ERROR, "mode code 17 with T/R = '1': data word 0x0000");
                check_value(TbEv_v.count(TbEvFrameSync), N_v, ERROR, "mode code 17 with T/R = '1' not executed");

                -- Mode codes 20 and 21 with T/R = '1': reserved, legal in the table: the data word 0x0000, no shutdown
                -- or release (from bus B, where an execution with the data word 0x0000 would select bus A)
                for mc in 20 to 21 loop
                    N_v := TbEv_v.count(TbEvSdSet) + TbEv_v.count(TbEvSdClr);
                    mcMsg(1, mc, '1');
                    expectReply(2, st, Resp6_c, "mode code " & to_string(mc) & " with T/R = '1'");
                    check_value(replyData(0), x"0000", ERROR, "mode code " & to_string(mc) & " with T/R = '1': 0x0000");
                    check_value(TbEv_v.count(TbEvSdSet) + TbEv_v.count(TbEvSdClr), N_v, ERROR,
                                "mode code " & to_string(mc) & " with T/R = '1' not executed");
                end loop;

                TbMem_v.hostWrite(tbTableAddr('1', 31, 1), x"FFFD");
                mcMsg(1, 17, '1');
                expectReply(1, st(me => '1'), Resp6_c, "illegal mode code 17 with T/R = '1'");

                -- Fixed rules with the table disabled and enabled: broadcast transmit to a subaddress, broadcast
                -- transmit mode code 16 to 31, mode code 0 to 15 with T/R = '0'
                for pass in 0 to 1 loop
                    TbCfgIllegalEn <= '1' when pass = 0 else '0';
                    txMsg(0, 2, 3, addr => 31);
                    expectNoReply("broadcast transmit");
                    checkStatus(0, st(me => '1', bcr => '1'), "after a broadcast transmit");
                    mcMsg(1, 19, addr => 31);
                    expectNoReply("broadcast mode code 19");
                    checkStatus(1, st(me => '1', bcr => '1'), "after a broadcast mode code 19");
                    N_v            := TbEv_v.count(TbEvTimeSync);
                    mcMsg(0, 1, '0');
                    expectReply(1, st(me => '1'), Resp6_c, "mode code 1 with T/R = '0'");
                    check_value(TbEv_v.count(TbEvTimeSync), N_v, ERROR, "mode code 1 with T/R = '0' not executed");
                end loop;

                -- Table disabled: the entries of the table are not used
                rxMsg(1, 3, 4);
                expectReply(1, st, Resp6_c, "receive word count 4, table disabled");
                checkReceived(3, 4, 0, 2, '0', "receive word count 4, table disabled");
                mcMsg(0, 3);
                expectReply(1, st, Resp6_c, "mode code 3, table disabled");
                TbCfgIllegalEn <= '1';

                -- Reserved mode codes made legal: 22 with T/R = '1' sends 0x0000, 25 with T/R = '0' stores its data
                -- word only in the record
                setCtrl('0', 31, 0, rec => '1');
                mcMsg(1, 22);
                expectReply(2, st, Resp6_c, "reserved mode code 22");
                check_value(replyData(0), x"0000", ERROR, "reserved mode code 22: data word 0x0000");
                mcMsg(0, 25, '0', x"BEEF");
                expectReply(1, st, Resp6_c, "reserved mode code 25");
                Rec_v        := expRec(tbCmd(Addr_c, '0', 31, 25), st, 0, 0, '1', 1);
                Rec_v.MdData := x"BEEF";
                checkRecord(recCount - 1, Rec_v, "reserved mode code 25");

            -------------------------------------------------------------------------------------------
            elsif run("test_status_bits") then
                -- TC-RT-13: status word bits and BIT word (RT-ST-01 to RT-ST-08, RT-MC-04, RT-MC-11, RT-MC-12)
                -- Service request, busy, subsystem flag: from the configuration at every valid command
                TbCfgServiceReq <= '1';
                mcMsg(0, 1);
                expectReply(1, st(sr => '1'), Resp6_c, "service request");
                mcMsg(1, 1);
                expectReply(1, st(sr => '1'), Resp6_c, "service request still present");
                TbCfgServiceReq <= '0';
                TbCfgSubsysFlag <= '1';
                mcMsg(0, 1);
                expectReply(1, st(ssf => '1'), Resp6_c, "subsystem flag");
                TbCfgSubsysFlag <= '0';
                mcMsg(0, 1);
                expectReply(1, st, Resp6_c, "status bits cleared");

                -- Busy: transmit answered with the status word only, receive not published, mode commands executed
                TbCfgBusy <= '1';
                txMsg(1, 4, 3);
                expectReply(1, st(busy => '1'), Resp6_c, "busy: transmit");
                rxMsg(0, 5, 3);
                expectReply(1, st(busy => '1'), Resp6_c, "busy: receive");
                check_value(mem(tbDescAddr('0', 5, 2)), x"0000", ERROR, "busy: receive not published");
                checkUntouched('0', 5, 1, "busy: receive");
                checkLastErr(11, "busy: record of the receive message");
                mcMsg(0, 17, '0', x"0077");
                expectReply(1, st(busy => '1'), Resp6_c, "busy: mode code 17");
                check_value(TbStatFrame, x"77", ERROR, "busy: mode code 17 executed");
                TbCfgBusy <= '0';

                -- Terminal flag from Cfg_TermFlag and from every BIT bit 0 to 6
                TbCfgTermFlag <= '1';
                mcMsg(0, 1);
                expectReply(1, st(tf => '1'), Resp6_c, "terminal flag from Cfg_TermFlag");
                TbCfgTermFlag <= '0';

                for k in 0 to 6 loop

                    case k is

                        when 0 | 1 =>
                            -- Loopback error: the echo of word 0 of the next transmission on bus k with a wrong bit
                            TbBus_v.setEcho(0, true, 400 ns);
                            TbBus_v.setEcho(1, true, 400 ns);
                            TbCfgMonEn <= '1';
                            TbBus_v.setEchoFault(k, TbEchoFlipBit, 0, 3);
                            mcMsg(k, 1);
                            expectReply(1, st, Resp6_c, "transmission with a loopback error on bus " & to_string(k));
                            TbCfgMonEn <= '0';
                            TbBus_v.setEcho(0, false, 400 ns);
                            TbBus_v.setEcho(1, false, 400 ns);
                        when 2 | 3 =>
                            -- Fail-safe state of bus k - 2: the bit is set by its start and stays cleared after
                            -- Cfg_BitClr while the state lasts
                            TbForceFs(k - 2) <= '1';
                            clk(4);
                        when 4 =>
                            -- Double error of the EDAC monitor
                            wait until rising_edge(TbClk);
                            TbEccDed <= '1';
                            wait until rising_edge(TbClk);
                            TbEccDed <= '0';
                            clk(4);
                        when 5 =>
                            -- Transmission not completed
                            TbForceTxErr <= '1';
                            mcMsg(0, 1);
                            expectReply(1, st, Resp6_c, "transmission not completed");
                            TbForceTxErr <= '0';
                            checkLastErr(12, "transmission not completed");
                        when others =>
                            -- Address validation failed
                            setAddr(Addr_c, false);
                            pulseAddrCheck;
                            setAddr(Addr_c);
                            pulseAddrCheck;

                    end case;

                    W_v    := x"0000";
                    W_v(k) := '1';
                    check_value(TbStatBit, W_v, ERROR, "BIT bit " & to_string(k));
                    -- Kept by mode codes 2 and 18
                    mcMsg(1, 2);
                    expectReply(1, st, Resp6_c, "mode code 2 with BIT bit " & to_string(k));
                    mcMsg(1, 18);
                    expectReply(2, st, Resp6_c, "mode code 18 with BIT bit " & to_string(k));
                    check_value(TbStatBit, W_v, ERROR, "BIT bit " & to_string(k) & " kept by mode codes 2 and 18");
                    mcMsg(0, 1);
                    expectReply(1, st(tf => '1'), Resp6_c, "terminal flag from BIT bit " & to_string(k));
                    -- Inhibited by mode code 6, released by mode code 7
                    if k = 0 then
                        mcMsg(0, 6);
                        expectReply(1, st(tf => '1'), Resp6_c, "mode code 6");
                        mcMsg(0, 1);
                        expectReply(1, st, Resp6_c, "terminal flag inhibited");
                        mcMsg(0, 7);
                        expectReply(1, st, Resp6_c, "mode code 7");
                        mcMsg(0, 1);
                        expectReply(1, st(tf => '1'), Resp6_c, "terminal flag released");
                    end if;
                    pulseBitClr(W_v(7 downto 0));
                    check_value(TbStatBit, x"0000", ERROR, "BIT bit " & to_string(k) & " cleared by Cfg_BitClr");
                    mcMsg(0, 1);
                    expectReply(1, st, Resp6_c, "no terminal flag after BIT bit " & to_string(k) & " is cleared");
                    TbForceFs <= "00";
                end loop;

            -------------------------------------------------------------------------------------------
            elsif run("test_wrap_around") then

                -- TC-RT-14: data wrap-around of subaddress 30 (RT-BF-03)
                for i in 0 to 2 loop
                    N_v   := WrapN_c(i);
                    rxMsg(i mod 2, 30, N_v);
                    expectReply(1, st, Resp6_c, "wrap-around: receive " & to_string(N_v) & " words");
                    Ref_v := Data_v;
                    txMsg(1 - i mod 2, 30, N_v);
                    expectReply(N_v + 1, st, Resp6_c, "wrap-around: transmit " & to_string(N_v) & " words");

                    for k in 0 to N_v - 1 loop
                        check_value(replyData(k), Ref_v(k), ERROR, "wrap-around: data word " & to_string(k));
                    end loop;

                end loop;

                -- Wrap-around disabled: the transmit buffer of subaddress 30
                TbCfgWrapEn <= '0';
                setCtrl('1', 30, 1);
                txMsg(0, 30, 5);
                expectReply(6, st, Resp6_c, "wrap-around disabled");

                for k in 0 to 4 loop
                    check_value(replyData(k), mem(tbBufAddr('1', 30, 1, k)), ERROR,
                                "wrap-around disabled: data word " & to_string(k));
                end loop;

            -------------------------------------------------------------------------------------------
            elsif run("test_ecss_services") then
                -- TC-RT-15: ECSS services (RT-SV-01 to RT-SV-06)
                -- Time messages of 3, 4 and 5 words to subaddress 29, the last broadcast: record with interrupt;
                -- transmit subaddress 29: words 0 to 4 from the time message, 0x0000 beyond its word count, words 5 to
                -- 9 from the transmit buffer
                setCtrl('0', 29, 0, rec => '1', irq => '1');
                setCtrl('1', 29, 0);

                for i in 0 to 2 loop
                    N_v := 3 + i;
                    if i = 2 then
                        rxMsg(0, 29, N_v, addr => 31);
                        expectNoReply("broadcast time message");
                    else
                        rxMsg(i, 29, N_v);
                        expectReply(1, st, Resp6_c, "time message of " & to_string(N_v) & " words");
                    end if;
                    Ref_v      := Data_v;
                    K_v        := 31 when i = 2 else Addr_c;
                    Rec_v      := expRec(tbCmd(K_v, '0', 29, N_v), st, 0, i mod 2, '1', N_v);
                    Rec_v.Irq  := '1';
                    Rec_v.Bcst := '1' when i = 2 else '0';
                    Rec_v.Sent := '0' when i = 2 else '1';
                    checkRecord(recCount - 1, Rec_v, "time message of " & to_string(N_v) & " words");
                    txMsg(1, 29, 10);
                    expectReply(11, st, Resp6_c, "transmit SA 29 after " & to_string(N_v) & " words");

                    for k in 0 to 9 loop
                        if k < N_v then
                            W_v := Ref_v(k);
                        elsif k < 5 then
                            W_v := x"0000";
                        else
                            W_v := mem(tbBufAddr('1', 29, 0, k));
                        end if;
                        check_value(replyData(k), W_v, ERROR, "transmit SA 29: data word " & to_string(k));
                    end loop;

                end loop;

                -- Mode codes 1 and 17: indication and record with interrupt
                setCtrl('1', 31, 0, rec => '1', irq => '1');
                setCtrl('0', 31, 0, rec => '1', irq => '1');
                mcMsg(0, 1);
                expectReply(1, st, Resp6_c, "time synchronisation");
                Rec_v        := expRec(tbCmd(Addr_c, '1', 31, 1), st, 0, 0, '1', 0);
                Rec_v.Irq    := '1';
                checkRecord(recCount - 1, Rec_v, "time synchronisation");
                check_value(TbEv_v.count(TbEvTimeSync), 1, ERROR, "time synchronisation: indication");
                mcMsg(1, 17, '0', x"1234");
                expectReply(1, st, Resp6_c, "frame synchronisation");
                Rec_v        := expRec(tbCmd(Addr_c, '0', 31, 17), st, 0, 1, '1', 1);
                Rec_v.Irq    := '1';
                Rec_v.MdData := x"1234";
                checkRecord(recCount - 1, Rec_v, "frame synchronisation");
                check_value(TbEv_v.get(TbEvFrameSync, 0).Data, x"1234", ERROR, "frame synchronisation: indication");
                check_value(TbStatFrame, x"34", ERROR, "frame number");

                -- Health word: set by the host, sent as word 0 of subaddress 1; frame number as word 1
                wait until rising_edge(TbClk);
                TbCfgHealthSet <= x"0005";
                wait until rising_edge(TbClk);
                TbCfgHealthSet <= x"0000";
                clk(2);
                check_value(TbStatHealth, x"0005", ERROR, "health word set by the host");
                txMsg(0, 1, 4);
                expectReply(5, st, Resp6_c, "transmit SA 1");
                check_value(replyData(0), x"0005", ERROR, "transmit SA 1: health word");
                check_value(replyData(1), x"0034", ERROR, "transmit SA 1: frame number");
                check_value(replyData(2), mem(tbBufAddr('1', 1, 0, 2)), ERROR, "transmit SA 1: data word 2");
                check_value(replyData(3), mem(tbBufAddr('1', 1, 0, 3)), ERROR, "transmit SA 1: data word 3");

                -- Reset RT_Health: a valid receive message to subaddress 1 clears the bits of its word 0; word 1 (reset
                -- services) reaches the host through the buffer and the record
                setCtrl('0', 1, 0, rec => '1');
                msgStart(1);
                rndData(2);
                Data_v(0) := x"0004";
                sendWord('1', tbCmd(Addr_c, '0', 1, 2), 4 us);
                sendData(2);
                expectReply(1, st, Resp6_c, "reset RT health");
                check_value(TbStatHealth, x"0001", ERROR, "health word bit 2 cleared");
                checkReceived(1, 2, 1, 1, '0', "reset RT health");
                Rec_v     := expRec(tbCmd(Addr_c, '0', 1, 2), st, 0, 1, '1', 2);
                checkRecord(recCount - 1, Rec_v, "reset RT health");
                -- Broadcast to subaddress 1: clears the bits as well; not with the health service disabled
                wait until rising_edge(TbClk);
                TbCfgHealthSet <= x"0050";
                wait until rising_edge(TbClk);
                TbCfgHealthSet <= x"0000";
                clk(2);

                for pass in 0 to 1 loop
                    TbCfgHealthEn <= '1' when pass = 0 else '0';
                    msgStart(pass);
                    rndData(1);
                    Data_v(0)     := x"0010" when pass = 0 else x"0040";
                    sendWord('1', tbCmd(31, '0', 1, 1), 4 us);
                    sendData(1);
                    expectNoReply("broadcast reset RT health, pass " & to_string(pass));
                    check_value(TbStatHealth, x"0041", ERROR, "broadcast reset RT health, pass " & to_string(pass));
                end loop;

                TbCfgHealthEn <= '1';
                msgStart(0);
                Data_v(0)     := x"0040";
                sendWord('1', tbCmd(Addr_c, '0', 1, 1), 4 us);
                sendData(1);
                expectReply(1, st, Resp6_c, "reset RT health bit 6");
                check_value(TbStatHealth, x"0001", ERROR, "health word bit 6 cleared");

                -- No other message clears a bit: subaddress 2, busy
                msgStart(0);
                Data_v(0) := x"0001";
                sendWord('1', tbCmd(Addr_c, '0', 2, 1), 4 us);
                sendData(1);
                expectReply(1, st, Resp6_c, "receive SA 2");
                TbCfgBusy <= '1';
                msgStart(0);
                sendWord('1', tbCmd(Addr_c, '0', 1, 1), 4 us);
                sendData(1);
                expectReply(1, st(busy => '1'), Resp6_c, "receive SA 1 while busy");
                TbCfgBusy <= '0';
                check_value(TbStatHealth, x"0001", ERROR, "health word not cleared by SA 2 or a busy message");
                msgStart(0);
                sendWord('1', tbCmd(Addr_c, '0', 1, 1), 4 us);
                sendData(1);
                expectReply(1, st, Resp6_c, "reset RT health bit 0");
                check_value(TbStatHealth, x"0000", ERROR, "health word bit 0 cleared");

                -- Services disabled: the transmit buffers are sent, the health word is not cleared
                TbCfgTimeEn    <= '0';
                TbCfgFrameEn   <= '0';
                TbCfgHealthEn  <= '0';
                wait until rising_edge(TbClk);
                TbCfgHealthSet <= x"0002";
                wait until rising_edge(TbClk);
                TbCfgHealthSet <= x"0000";
                txMsg(1, 1, 2);
                expectReply(3, st, Resp6_c, "transmit SA 1, services disabled");
                txMsg(0, 29, 6);
                expectReply(7, st, Resp6_c, "transmit SA 29, services disabled");

                for k in 0 to 5 loop
                    check_value(replyData(k), mem(tbBufAddr('1', 29, 0, k)), ERROR,
                                "transmit SA 29, services disabled: data word " & to_string(k));
                end loop;

                msgStart(1);
                Data_v(0) := x"0002";
                sendWord('1', tbCmd(Addr_c, '0', 1, 1), 4 us);
                sendData(1);
                expectReply(1, st, Resp6_c, "receive SA 1, health service disabled");
                check_value(TbStatHealth, x"0002", ERROR, "health service disabled: health word kept");

            -------------------------------------------------------------------------------------------
            elsif run("test_event_log") then
                -- TC-RT-16: event records (RT-EV-01 to RT-EV-03, RT-IF-06, RT-IF-09)
                setCtrl('0', 10, 0, rec => '1');
                setCtrl('1', 11, 1, rec => '1', irq => '1');
                -- Not enabled: no record
                rxMsg(0, 12, 2);
                expectReply(1, st, Resp6_c, "receive SA 12");
                check_value(recCount, 0, ERROR, "no record for a subaddress without logging");
                rxMsg(1, 10, 5);
                expectReply(1, st, Resp6_c, "receive SA 10");
                Rec_v     := expRec(tbCmd(Addr_c, '0', 10, 5), st, 0, 1, '1', 5);
                Rec_v.Buf := 1;
                checkRecord(0, Rec_v, "receive SA 10");
                -- Time tag of the command event (microseconds since the reset)
                T_v       := tbSentWord(MsgB_v, MsgS0_v).TRef + RxLat_c * Period_c - TRst_v;
                N_v       := to_integer(unsigned(mem(tbLogAddr(0, 6)))) * 65536 + to_integer(unsigned(mem(tbLogAddr(0, 5))));
                check_value(N_v >= T_v / 1 us - 1 and N_v <= T_v / 1 us + 1, ERROR,
                            "time tag " & to_string(N_v) & " us, command event " & to_string(T_v));
                txMsg(0, 11, 3);
                expectReply(4, st, Resp6_c, "transmit SA 11");
                Rec_v     := expRec(tbCmd(Addr_c, '1', 11, 3), st, 0, 0, '1', 3);
                Rec_v.Buf := 1;
                Rec_v.Irq := '1';
                checkRecord(1, Rec_v, "transmit SA 11");
                mcMsg(0, 1);
                expectReply(1, st, Resp6_c, "mode code 1 without logging");
                check_value(recCount, 2, ERROR, "no record for mode codes without logging");

                -- Errors: recorded with Cfg_LogErrors, with interrupt; without it only for enabled subaddresses
                for pass in 0 to 1 loop
                    TbCfgLogErrors <= '1' when pass = 0 else '0';
                    N_v            := recCount;

                    for sa in 0 to 1 loop
                        msgStart(sa);
                        rndData(2);
                        sendWord('1', tbCmd(Addr_c, '0', 12 - 2 * sa, 3), 4 us);
                        sendData(2);
                        expectNoReply("one word too few, SA " & to_string(12 - 2 * sa));
                    end loop;

                    if pass = 0 then
                        check_value(recCount, N_v + 2, ERROR, "Cfg_LogErrors = '1': both errors recorded");
                        checkRecord(N_v, expRec(tbCmd(Addr_c, '0', 12, 3), st(me => '1'), 4, 0, '0', 2), "error SA 12");
                    else
                        check_value(recCount, N_v + 1, ERROR, "Cfg_LogErrors = '0': error of SA 10 only");
                    end if;
                    checkRecord(recCount - 1, expRec(tbCmd(Addr_c, '0', 10, 3), st(me => '1'), 4, 1, '0', 2), "error SA 10");
                    if pass = 1 then
                        -- A failed publication (double error in the message count) of a subaddress without records:
                        -- no record with Cfg_LogErrors = '0'
                        N_v := recCount;
                        K_v := to_integer(unsigned(mem(tbDescAddr('0', 12, 2))));
                        TbMem_v.setErr(tbDescAddr('0', 12, 2), TbMemDouble);
                        rxMsg(0, 12, 2);
                        expectReply(1, st, Resp6_c, "count double error with Cfg_LogErrors = '0'");
                        wait for 10 us;
                        check_value(recCount, N_v, ERROR, "Cfg_LogErrors = '0': no record of the failed publication");
                        check_value(TbStatBit(4), '1', ERROR, "Cfg_LogErrors = '0': failed publication, BIT bit 4");
                        check_value(to_integer(unsigned(mem(tbDescAddr('0', 12, 2)))), K_v, ERROR,
                                    "Cfg_LogErrors = '0': not published");
                        TbMem_v.setErr(tbDescAddr('0', 12, 2), TbMemOk);
                        pulseBitClr(x"10");
                    end if;
                end loop;

                TbCfgLogErrors <= '1';

                -- A command on bus B whose event comes 2 cycles after the end of a status word on bus A that ends a
                -- message with a record: answered at its response time while the record is written
                TbMem_v.setWait(TbWaitAlways);
                T_v   := now + 10 us;
                msgStart(0);
                rndData(1);
                sendAt('1', tbCmd(Addr_c, '0', 10, 1), T_v);
                sendData(1);
                AR0_v := MsgR0_v;
                T2_v  := T_v + 39.5 us + Resp6_c * Period_c + 18.5 us;
                N_v   := recCount;
                msgStart(1);
                sendAt('1', tbCmd(Addr_c, '1', 11, 2), T2_v + (2 - RxLat_c) * Period_c - 19.5 us);
                expectReply(3, st, Resp6_c, "command during a record write", other => false);
                check_value(tbRxCount(0), AR0_v + 1, ERROR, "status word of the message with the record");
                check_value(recCount, N_v + 2, ERROR, "records of both messages");
                Rec_v := expRec(tbCmd(Addr_c, '0', 10, 1), st, 0, 0, '1', 1);
                checkRecord(N_v, Rec_v, "record written while a command came");

                -- Every record at its index of the event log, all its words written before Log_Push (the last two
                -- records with a wait cycle on every write)
                for i in 0 to recCount - 1 loop
                    Ev_v := TbEv_v.get(TbEvLogPush, i);
                    check_value(to_integer(unsigned(Ev_v.Data(7 downto 0))), i, ERROR,
                                "record " & to_string(i) & " at index " & to_string(i));

                    for j in 0 to TbMem_v.wrCount - 1 loop
                        if TbMem_v.wrAddr(j) >= tbLogAddr(i, 0) and TbMem_v.wrAddr(j) <= tbLogAddr(i, 7) then
                            check_value(TbMem_v.wrTime(j) <= Ev_v.T, ERROR,
                                        "record " & to_string(i) & ": word written before Log_Push");
                        end if;
                    end loop;

                end loop;

            -------------------------------------------------------------------------------------------
            elsif run("test_memory_errors") then
                -- TC-RT-17: memory errors (RT-FT-01, RT-FT-02)
                -- Double error in the control word of a receive command
                TbMem_v.setErr(tbDescAddr('0', 3, 0), TbMemDouble);
                rxMsg(0, 3, 2);
                expectReply(1, st(me => '1'), Resp6_c, "double error in the control word");
                check_value(mem(tbDescAddr('0', 3, 2)), x"0000", ERROR, "double error in the control word: not published");
                checkUntouched('0', 3, 1, "double error in the control word");
                checkLastErr(10, "double error in the control word");
                check_value(TbStatBit(4), '1', ERROR, "double error in the control word: BIT bit 4");
                pulseBitClr(x"10");
                TbMem_v.setErr(tbDescAddr('0', 3, 0), TbMemOk);
                -- Double error in the table entry of a transmit command
                TbMem_v.setErr(tbTableAddr('1', 4, 0), TbMemDouble);
                txMsg(1, 4, 3);
                expectReply(1, st(me => '1'), Resp6_c, "double error in the table entry");
                check_value(mem(tbDescAddr('1', 4, 2)), x"0000", ERROR, "double error in the table entry: not published");
                checkLastErr(10, "double error in the table entry");
                check_value(TbStatBit(4), '1', ERROR, "double error in the table entry: BIT bit 4");
                pulseBitClr(x"10");
                TbMem_v.setErr(tbTableAddr('1', 4, 0), TbMemOk);

                -- Double error in the table entry of mode code 4 (the corrupted entry keeps it legal): not executed
                N_v := TbEv_v.count(TbEvSdSet);
                TbMem_v.setErr(tbTableAddr('1', 31, 0), TbMemDouble);
                mcMsg(0, 4);
                expectReply(1, st(me => '1'), Resp6_c, "double error in the table entry of mode code 4");
                check_value(TbEv_v.count(TbEvSdSet), N_v, ERROR, "mode code 4 with a double error: not executed");
                check_value(TbStatShutdown, "00", ERROR, "mode code 4 with a double error: no shutdown");
                checkLastErr(10, "double error in the table entry of mode code 4");
                check_value(TbStatBit(4), '1', ERROR, "double error in the table entry of mode code 4: BIT bit 4");
                pulseBitClr(x"10");
                TbMem_v.setErr(tbTableAddr('1', 31, 0), TbMemOk);

                -- Transmit of subaddress 29 and 30 with their services after a double error in the receive status
                -- word of the subaddress (the buffer read is unknown): the status word only, error code 10
                for sa in 29 to 30 loop
                    TbMem_v.setErr(tbDescAddr('0', sa, 1), TbMemDouble);
                    txMsg(sa mod 2, sa, 4);
                    tbWaitRx(sa mod 2, MsgR0_v, 1, 100 us, Ok_v);
                    check_value(Ok_v, ERROR, "SA " & to_string(sa) & " after a receive status double error: status word");
                    wait for 60 us;
                    check_value(tbRxCount(sa mod 2), MsgR0_v + 1, ERROR,
                                "SA " & to_string(sa) & " after a receive status double error: no data word");
                    check_value(tbRxWord(sa mod 2, MsgR0_v).Data, st, ERROR,
                                "SA " & to_string(sa) & " after a receive status double error: status word");
                    checkLastErr(10, "SA " & to_string(sa) & " after a receive status double error");
                    check_value(TbStatBit(4), '1', ERROR, "SA " & to_string(sa) & " after a receive status double error: BIT bit 4");
                    check_value(mem(tbDescAddr('1', sa, 2)), x"0000", ERROR,
                                "SA " & to_string(sa) & " after a receive status double error: not published");
                    TbMem_v.setErr(tbDescAddr('0', sa, 1), TbMemOk);
                    pulseBitClr(x"10");
                end loop;

                -- Double error in transmit data word 3: the status word and data words 0 to 2 on the bus
                TbMem_v.setErr(tbBufAddr('1', 6, 0, 3), TbMemDouble);
                txMsg(0, 6, 8);
                tbWaitRx(0, MsgR0_v, 4, 200 us, Ok_v);
                check_value(Ok_v, ERROR, "double error in data word 3: four words");
                wait for 40 us;
                check_value(tbRxCount(0), MsgR0_v + 4, ERROR, "double error in data word 3: transmission ended");

                for k in 0 to 2 loop
                    check_value(replyData(k), mem(tbBufAddr('1', 6, 0, k)), ERROR,
                                "double error in data word 3: data word " & to_string(k));
                end loop;

                checkLastErr(10, "double error in data word 3");
                check_value(TbStatBit(4), '1', ERROR, "double error in data word 3: BIT bit 4");
                check_value(mem(tbDescAddr('1', 6, 2)), x"0000", ERROR, "double error in data word 3: not published");
                pulseBitClr(x"10");

                -- Single errors: the corrected data are used
                TbMem_v.setErr(tbBufAddr('1', 6, 0, 3), TbMemSingle);
                TbMem_v.setErr(tbDescAddr('1', 6, 0), TbMemSingle);
                TbMem_v.setErr(tbTableAddr('1', 6, 0), TbMemSingle);
                txMsg(1, 6, 8);
                expectReply(9, st, Resp6_c, "single errors");

                for k in 0 to 7 loop
                    check_value(replyData(k), mem(tbBufAddr('1', 6, 0, k)), ERROR,
                                "single errors: data word " & to_string(k));
                end loop;

                check_value(TbStatBit, x"0000", ERROR, "single errors: no BIT bit");
                -- Double error event of the EDAC monitor
                wait until rising_edge(TbClk);
                TbEccDed <= '1';
                wait until rising_edge(TbClk);
                TbEccDed <= '0';
                clk(3);
                check_value(TbStatBit, x"0010", ERROR, "Ecc_DedEvent: BIT bit 4");
                pulseBitClr(x"10");

                -- Double error in the receive status word read at data word 0: the buffers are unknown, nothing is
                -- written, nothing published
                TbMem_v.setErr(tbDescAddr('0', 8, 1), TbMemDouble);
                rxMsg(1, 8, 3);
                expectReply(1, st(me => '1'), Resp6_c, "double error in the receive status word");
                checkUntouched('0', 8, 0, "double error in the receive status word, buffer 0");
                checkUntouched('0', 8, 1, "double error in the receive status word, buffer 1");
                check_value(mem(tbDescAddr('0', 8, 1)), x"0000", ERROR, "double error in the receive status word: kept");
                check_value(mem(tbDescAddr('0', 8, 2)), x"0000", ERROR, "double error in the receive status word: count");
                checkLastErr(10, "double error in the receive status word");
                check_value(TbStatBit(4), '1', ERROR, "double error in the receive status word: BIT bit 4");
                TbMem_v.setErr(tbDescAddr('0', 8, 1), TbMemOk);
                pulseBitClr(x"10");

                -- The same after a published message of 32 and of 1 words, with each double error pattern of
                -- TbDedPatterns_c, which together flip every bit of the status word: the buffer bit, the broadcast flag,
                -- the bits '0' and the word count (32 read as 33, 38, 56 and 0; 1 read as 0, 7, 25 and 33). Nothing
                -- written, nothing published, error code 10; the next message received normally
                for p in TbDedPatterns_c'range loop

                    for m in 0 to 1 loop
                        N_v   := 32 - 31 * m;
                        Buf_v := 1 - pubBuf(10);
                        K_v   := to_integer(unsigned(mem(tbDescAddr('0', 10, 2)))) + 1;
                        rxMsg(0, 10, N_v);
                        expectReply(1, st, Resp6_c, "pattern " & to_hstring(TbDedPatterns_c(p)) & ": receive SA 10");
                        checkReceived(10, N_v, Buf_v, K_v, '0',
                                      "pattern " & to_hstring(TbDedPatterns_c(p)) & ": receive SA 10");

                        for k in 0 to 63 loop
                            Snap_v(k) := mem(tbBufAddr('0', 10, k / 32, k mod 32));
                        end loop;

                        W_v := mem(tbDescAddr('0', 10, 1));
                        TbMem_v.setDedPattern(TbDedPatterns_c(p));
                        TbMem_v.setErr(tbDescAddr('0', 10, 1), TbMemDouble);
                        rxMsg(1, 10, 3);
                        expectReply(1, st(me => '1'), Resp6_c,
                                    "pattern " & to_hstring(TbDedPatterns_c(p)) & ", " & to_string(N_v) & " words");

                        for k in 0 to 63 loop
                            check_value(mem(tbBufAddr('0', 10, k / 32, k mod 32)), Snap_v(k), ERROR,
                                        "pattern " & to_hstring(TbDedPatterns_c(p)) & ", " & to_string(N_v) &
                                        " words: buffer " & to_string(k / 32) & " word " & to_string(k mod 32) &
                                        " not written");
                        end loop;

                        check_value(mem(tbDescAddr('0', 10, 1)), W_v, ERROR,
                                    "pattern " & to_hstring(TbDedPatterns_c(p)) & ", " & to_string(N_v) &
                                    " words: status word kept");
                        check_value(to_integer(unsigned(mem(tbDescAddr('0', 10, 2)))), K_v, ERROR,
                                    "pattern " & to_hstring(TbDedPatterns_c(p)) & ", " & to_string(N_v) &
                                    " words: count kept");
                        checkLastErr(10, "pattern " & to_hstring(TbDedPatterns_c(p)) & ", " & to_string(N_v) & " words");
                        check_value(TbStatBit(4), '1', ERROR,
                                    "pattern " & to_hstring(TbDedPatterns_c(p)) & ", " & to_string(N_v) &
                                    " words: BIT bit 4");
                        TbMem_v.setErr(tbDescAddr('0', 10, 1), TbMemOk);
                        TbMem_v.setDedPattern(TbDedDefault_c);
                        pulseBitClr(x"10");
                    end loop;

                end loop;

                -- Double error in the message count read of a publication: no publication, the message is dropped;
                -- the published buffer, its status word and its count stay those of the message before (D9)
                rxMsg(0, 9, 4);
                expectReply(1, st, Resp6_c, "receive SA 9");
                checkReceived(9, 4, 1, 1, '0', "receive SA 9");
                Ref_v := Data_v;
                TbMem_v.setErr(tbDescAddr('0', 9, 2), TbMemDouble);
                rxMsg(1, 9, 4);
                expectReply(1, st, Resp6_c, "receive SA 9 with a double error in the message count");
                check_value(mem(tbDescAddr('0', 9, 1)), descStatus(1, 4), ERROR, "failed publication: status word kept");
                check_value(mem(tbDescAddr('0', 9, 2)), x"0001", ERROR, "failed publication: count kept");

                for k in 0 to 3 loop
                    check_value(mem(tbBufAddr('0', 9, 1, k)), Ref_v(k), ERROR,
                                "failed publication: published word " & to_string(k) & " of the message before");
                end loop;

                checkLastErr(14, "failed publication");
                check_value(TbStatBit(4), '1', ERROR, "failed publication: BIT bit 4");
                checkStatus(0, st(me => '1'), "after a failed publication");
                -- The host rewrites the count: the next message is published
                TbMem_v.setErr(tbDescAddr('0', 9, 2), TbMemOk);
                pulseBitClr(x"10");
                rxMsg(1, 9, 2);
                expectReply(1, st, Resp6_c, "receive SA 9 after the count is rewritten");
                checkReceived(9, 2, 0, 2, '0', "receive SA 9 after the count is rewritten");

            -------------------------------------------------------------------------------------------
            elsif run("test_disable") then
                -- TC-RT-18: RT disabled, address invalid (RT-FT-04, RT-CV-01)
                TbCfgRtEn <= '0';
                mcMsg(0, 2);
                expectNoReply("RT disabled");
                check_value(TbEv_v.count(TbEvFsClr), 0, ERROR, "RT disabled: no valid command");
                TbCfgRtEn <= '1';

                for i in 0 to 2 loop
                    T_v := now + 10 us;
                    msgStart(i mod 2);
                    rndData(10);
                    if i = 1 then
                        -- During a transmission
                        sendAt('1', tbCmd(Addr_c, '1', 4, 32), T_v);
                    else
                        -- During a receive message
                        sendAt('1', tbCmd(Addr_c, '0', 3, 10), T_v);
                        sendData(10);
                    end if;
                    K_v := TbEv_v.count(TbEvTxAbort);
                    wait for T_v + 150 us - now;
                    if i = 2 then
                        -- Address validation failing
                        setAddr(Addr_c, false);
                        pulseAddrCheck;
                    else
                        TbCfgRtEn <= '0';
                    end if;
                    clk(5);
                    check_value(TbStatMsgActive, '0', ERROR, "case " & to_string(i) & ": message ended at once");
                    TbCfgRtEn <= '1';
                    setAddr(Addr_c);
                    pulseAddrCheck;
                    tbWaitSent(i mod 2, 1 ms);
                    wait for 700 us;
                    if i = 1 then
                        check_value(TbEv_v.count(TbEvTxAbort), K_v + 1, ERROR, "disabled during a transmission: Tx_Abort");
                        check_value(TbBus_v.txnGet(1, MsgT0_v).TEnd < T_v + 155 us, ERROR,
                                    "disabled during a transmission: ended at once");
                        check_value(mem(tbDescAddr('1', 4, 2)), x"0000", ERROR, "transmission not published");
                    else
                        check_value(tbRxCount(i mod 2), MsgR0_v, ERROR, "case " & to_string(i) & ": no status word");
                        check_value(mem(tbDescAddr('0', 3, 2)), x"0000", ERROR, "case " & to_string(i) & ": not published");
                    end if;
                    checkLastErr(13, "case " & to_string(i));
                end loop;

                pulseBitClr(x"40");
                checkStatus(0, st, "answered again");

                -- RT_EN = '0' in each cycle of the lookup of a transmit command, and of the data job of data word 0 of a
                -- receive message with a double error in its receive status word: the message ends with error code 13,
                -- no response, nothing written or published
                for part in 0 to 1 loop
                    if part = 1 then
                        TbMem_v.setErr(tbDescAddr('0', 8, 1), TbMemDouble);
                    end if;

                    for off in 2 to MemLatency_g + 12 loop
                        N_v := recCount;
                        T_v := now + 10 us;
                        msgStart(0);
                        rndData(2);
                        if part = 0 then
                            sendAt('1', tbCmd(Addr_c, '1', 4, 2), T_v);
                            T2_v := T_v + 19.5 us + (RxLat_c + off) * Period_c;
                        else
                            sendAt('1', tbCmd(Addr_c, '0', 8, 2), T_v);
                            sendData(2);
                            T2_v := T_v + 39.5 us + (RxLat_c + off - 2) * Period_c;
                        end if;
                        wait until rising_edge(TbClk) and now >= T2_v;
                        TbCfgRtEn <= '0';
                        clk(5);
                        TbCfgRtEn <= '1';
                        expectNoReply("RT disabled, part " & to_string(part) & ", offset " & to_string(off));
                        check_value(recCount, N_v + 1, ERROR, "RT disabled, part " & to_string(part) & ", offset " &
                                                              to_string(off) & ": one record");
                        checkLastErr(13, "RT disabled, part " & to_string(part) & ", offset " & to_string(off));
                        if part = 0 then
                            check_value(mem(tbDescAddr('1', 4, 2)), x"0000", ERROR,
                                        "RT disabled in the lookup, offset " & to_string(off) & ": not published");
                        else
                            checkUntouched('0', 8, 0, "RT disabled in the data job, offset " & to_string(off));
                            checkUntouched('0', 8, 1, "RT disabled in the data job, offset " & to_string(off));
                            check_value(mem(tbDescAddr('0', 8, 2)), x"0000", ERROR,
                                        "RT disabled in the data job, offset " & to_string(off) & ": not published");
                        end if;
                    end loop;

                    TbMem_v.setErr(tbDescAddr('0', 8, 1), TbMemOk);
                    pulseBitClr(x"FF");
                end loop;

            -------------------------------------------------------------------------------------------
            elsif run("test_buffer_ownership") then
                -- TC-RT-19: ownership of the buffers (RT-BF-01, RT-BF-02, RT-BF-04)
                -- The host switches the transmit buffer during a transmission: the transmission keeps its buffer
                setCtrl('1', 7, 0);
                T_v := now + 10 us;
                msgStart(0);
                sendAt('1', tbCmd(Addr_c, '1', 7, 32), T_v);
                wait for T_v + 200 us - now;
                setCtrl('1', 7, 1);
                expectReply(33, st, Resp6_c, "transmission during the switch of the buffer");

                for k in 0 to 31 loop
                    check_value(replyData(k), mem(tbBufAddr('1', 7, 0, k)), ERROR,
                                "transmission during the switch: data word " & to_string(k) & " from buffer 0");
                end loop;

                check_value(mem(tbDescAddr('1', 7, 1)), descStatus(0, 32), ERROR, "transmit status word: buffer 0");
                txMsg(1, 7, 32);
                expectReply(33, st, Resp6_c, "transmission after the switch");

                for k in 0 to 31 loop
                    check_value(replyData(k), mem(tbBufAddr('1', 7, 1, k)), ERROR,
                                "transmission after the switch: data word " & to_string(k) & " from buffer 1");
                end loop;

                check_value(mem(tbDescAddr('1', 7, 1)), descStatus(1, 32), ERROR, "transmit status word: buffer 1");

                -- Seven receive messages of 32 words to subaddress 9 back to back (each command 6 us after the status
                -- word); word k of message m is m * 1000 + 7 * k + 1. The host reads the published buffer with the
                -- sequence lock (status word and count before, count after) at full speed and slowed down
                msgStart(0);

                for m in 0 to 6 loop
                    T_v := 4 us when m = 0 else 30 us;
                    sendWord('1', tbCmd(Addr_c, '0', 9, 32), T_v);

                    for k in 0 to 31 loop
                        sendWord('0', std_logic_vector(to_unsigned(m * 1000 + 7 * k + 1, 16)));
                    end loop;

                end loop;

                N_v  := 0;
                K_v  := 0;
                T2_v := now + 10 ms;

                while to_integer(unsigned(mem(tbDescAddr('0', 9, 2)))) < 7 and now < T2_v loop
                    B_v := to_integer(unsigned(mem(tbDescAddr('0', 9, 2))));
                    W_v := mem(tbDescAddr('0', 9, 1));
                    if B_v > 0 then
                        Buf_v := 1 when W_v(0) = '1' else 0;
                        -- Every other read slowed down to 25 us per word
                        T_v := 1 us when N_v mod 2 = 0 else 25 us;

                        for k in 0 to 31 loop
                            Ref_v(k) := mem(tbBufAddr('0', 9, Buf_v, k));
                            wait for T_v;
                        end loop;

                        if to_integer(unsigned(mem(tbDescAddr('0', 9, 2)))) = B_v and
                           mem(tbDescAddr('0', 9, 1)) = W_v then
                            -- Consistent: all words of message B_v - 1
                            K_v := K_v + 1;

                            for k in 0 to 31 loop
                                check_value(Ref_v(k), std_logic_vector(to_unsigned((B_v - 1) * 1000 + 7 * k + 1, 16)),
                                            ERROR, "sequence lock: word " & to_string(k) & " of message " &
                                            to_string(B_v - 1));
                            end loop;

                        end if;
                        N_v := N_v + 1;
                    else
                        wait for 10 us;
                    end if;
                end loop;

                seqNote("sequence lock: " & to_string(K_v) & " consistent reads of " & to_string(N_v));
                check_value(to_integer(unsigned(mem(tbDescAddr('0', 9, 2)))), 7, ERROR, "seven messages published");
                check_value(K_v > 0 and K_v < N_v, ERROR, "sequence lock: consistent reads and retries");
                tbWaitSent(0, 1 ms);
                wait for 40 us;
                check_value(tbRxCount(0), MsgR0_v + 7, ERROR, "seven status words");

            -------------------------------------------------------------------------------------------
            elsif run("test_fail_safe_release") then
                -- TC-RT-20: valid commands release the fail-safe state of their bus (RT-CV-03)
                TbMem_v.hostWrite(tbTableAddr('1', 31, 0), x"FFF7");

                for b in 0 to 1 loop
                    N_v := TbEv_v.count(TbEvFsClr);
                    mcMsg(b, 1);
                    expectReply(1, st, Resp6_c, "mode code 1");
                    mcMsg(b, 3);
                    expectReply(1, st(me => '1'), Resp6_c, "illegal mode code 3");
                    mcMsg(b, 1, addr => 31);
                    expectNoReply("broadcast mode code 1");
                    check_value(TbEv_v.count(TbEvFsClr), N_v + 3, ERROR, "valid commands on bus " & to_string(b));

                    for i in 0 to 2 loop
                        check_value(TbEv_v.get(TbEvFsClr, N_v + i).B, b, ERROR, "Fs_Clr of bus " & to_string(b));
                    end loop;

                    -- No valid command: another address, an invalid word, a word with data sync
                    mcMsg(b, 2, addr => 9);
                    expectNoReply("other address");
                    msgStart(b);
                    sendFault('1', tbCmd(Addr_c, '1', 31, 2), TbFaultParity, gap => 4 us);
                    expectNoReply("invalid command word");
                    msgStart(b);
                    sendWord('0', tbCmd(Addr_c, '1', 31, 2), 4 us);
                    expectNoReply("command word with data sync");
                    check_value(TbEv_v.count(TbEvFsClr), N_v + 3, ERROR, "no Fs_Clr without a valid command");
                end loop;

            -------------------------------------------------------------------------------------------
            elsif run("test_short_message") then

                -- TC-RT-21: messages ended early (RT-DV-01, RT-DV-02, RT-DV-06, RT-SU-01, RT-SU-02, RT-TM-03)
                -- 2 of 4 data words, then a new valid command on the same bus 4.0 us and 2.6 us after the reference
                -- crossing of the last data word: mode code 2 reports the message error; another command does not
                for i in 0 to 2 loop
                    msgStart(i mod 2);
                    rndData(2);
                    sendWord('1', tbCmd(Addr_c, '0', 11, 4), 4 us);
                    sendData(2);
                    if i < 2 then
                        sendWord('1', tbCmd(Addr_c, '1', 31, 2), ShortGap_c(i));
                        expectReply(1, st(me => '1'), Resp6_c, "short message, new command " & to_string(i));
                    else
                        sendWord('1', tbCmd(Addr_c, '1', 31, 1), ShortGap_c(i));
                        expectReply(1, st, Resp6_c, "short message, new mode code 1");
                    end if;
                    check_value(mem(tbDescAddr('0', 11, 2)), x"0000", ERROR, "short message: not published");
                    checkLastErr(4, "short message " & to_string(i));
                end loop;

                -- A receive command without any data word: a valid command after a gap is evaluated as a command,
                -- an idle bus ends the message at the word timer
                -- (the new command 0.6 us after the receive command: the line idle for less than 1.0 us, the skip
                -- mark of the message error cleared for that word)
                for i in 0 to 1 loop
                    N_v := recCount;
                    msgStart(i);
                    sendWord('1', tbCmd(Addr_c, '0', 11, 4), 4 us);
                    if i = 0 then
                        sendWord('1', tbCmd(Addr_c, '1', 31, 2), ShortGap_c(1));
                        expectReply(1, st(me => '1'), Resp6_c, "receive command alone, then a new command");
                    else
                        expectNoReply("receive command alone, idle bus");
                    end if;
                    check_value(recCount, N_v + 1, ERROR, "receive command alone, case " & to_string(i) & ": one record");
                    checkLastErr(4, "receive command alone, case " & to_string(i));
                    if i = 1 then
                        checkStatus(0, st(me => '1'), "receive command alone, idle bus");
                    end if;
                    check_value(mem(tbDescAddr('0', 11, 2)), x"0000", ERROR, "receive command alone: not published");
                end loop;

                -- The command after the gap a broadcast mode code 1 (no response), mode code 2 0.6 us after it (the
                -- line never idle for 1.0 us): the skip mark of the message error does not outlast the command after
                -- the gap, mode code 2 is answered (RT-TM-03)
                N_v := TbEv_v.count(TbEvTimeSync);
                msgStart(1);
                sendWord('1', tbCmd(Addr_c, '0', 11, 4), 4 us);
                sendWord('1', tbCmd(31, '1', 31, 1), ShortGap_c(1));
                sendWord('1', tbCmd(Addr_c, '1', 31, 2), ShortGap_c(1));
                expectReply(1, st(bcr => '1'), Resp6_c, "mode code 2 0.6 us after a broadcast mode code 1 after the gap");
                check_value(TbEv_v.count(TbEvTimeSync), N_v + 1, ERROR, "broadcast mode code 1 after the gap executed");

                -- The new command on the other bus during the short message supersedes it: no message error
                T_v := now + 10 us;
                msgStart(0);
                rndData(2);
                sendAt('1', tbCmd(Addr_c, '0', 11, 4), T_v);
                sendData(2);
                msgStart(1);
                sendAt('1', tbCmd(Addr_c, '1', 31, 2), T_v + 45 us);
                expectReply(1, st, Resp6_c, "new command on the other bus during a short message");
                checkLastErr(9, "short message superseded");

                -- A valid command contiguous at the position of data word 3: message error, no response to it or to
                -- the command candidates contiguous after it; the next command after a gap is answered
                for b in 0 to 1 loop
                    N_v := TbEv_v.count(TbEvTimeSync);
                    msgStart(b);
                    rndData(4);
                    sendWord('1', tbCmd(Addr_c, '0', 11, 4), 4 us);
                    sendData(3);
                    sendWord('1', tbCmd(Addr_c, '1', 31, 1));
                    sendWord('0', Data_v(3));
                    sendWord('1', tbCmd(Addr_c, '1', 31, 1));
                    sendWord('1', tbCmd(Addr_c, '1', 31, 2), 4 us);
                    expectReply(1, st(me => '1'), Resp6_c, "command after a gap, bus " & to_string(b));
                    check_value(TbEv_v.count(TbEvTimeSync), N_v, ERROR,
                                "contiguous command candidates not executed, bus " & to_string(b));
                    checkLastErr(2, "command at the position of data word 3, bus " & to_string(b));
                end loop;

                -- A Manchester error in bit 7 of data word 1 (reported before the end of the word), a valid command
                -- contiguous two words later: not executed; the next command after a gap is answered
                N_v := TbEv_v.count(TbEvTimeSync);
                msgStart(1);
                rndData(4);
                sendWord('1', tbCmd(Addr_c, '0', 11, 4), 4 us);
                sendWord('0', Data_v(0));
                sendFault('0', Data_v(1), TbFaultMissMid, 7);
                sendWord('0', Data_v(2));
                sendWord('1', tbCmd(Addr_c, '1', 31, 1));
                sendWord('1', tbCmd(Addr_c, '1', 31, 2), 4 us);
                expectReply(1, st(me => '1'), Resp6_c, "command after a gap after a Manchester error");
                check_value(TbEv_v.count(TbEvTimeSync), N_v, ERROR, "command candidate after a Manchester error skipped");
                checkLastErr(1, "Manchester error in data word 1");

                -- RT to RT: a valid command not contiguous to the status word of the other terminal
                msgStart(1);
                sendWord('1', tbCmd(Addr_c, '0', 11, 3), 4 us);
                sendWord('1', tbCmd(Other_c, '1', 2, 3));
                sendWord('1', tbStatus(Other_c), RtGap_c(0));
                sendWord('1', tbCmd(Addr_c, '1', 31, 2), ShortGap_c(1));
                expectReply(1, st(me => '1'), Resp6_c, "command after the status word of the other terminal");
                checkLastErr(4, "RT to RT ended by a command");
                check_value(mem(tbDescAddr('0', 11, 2)), x"0000", ERROR, "short messages: nothing published");

            end if;

            seqNote("memory requests of the RT without wait cycles: longest run " & to_string(TbMemRunMax) &
                    ", most in 64 cycles " & to_string(TbMemWinMax));
            seqNote("end of the test sequence");
            o1553TestEnd(runner);
        end loop;

        wait;
    end process;

end architecture;
