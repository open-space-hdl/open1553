---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Testbench of o1553_codec: the test cases TC-CD-01 to TC-CD-21 of the verification plan against the
-- bus model of tb/.
--
-- Documentation: hdl/o1553_codec/docs/verification_plan.md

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
    use work.o1553_codec_pkg.all;
    use work.o1553_tb_pkg.all;
    use work.o1553_tb_bus_pkg.all;
    use work.o1553_tb_bus_var_pkg.all;
    use work.o1553_codec_tb_pkg.all;
    use work.o1553_codec_tb_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_codec_tb is
    generic (
        runner_cfg   : string;
        ClkFreqHz_g  : positive := 100_000_000;
        SyncStages_g : positive := 2
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_codec_tb is

    constant Period_c  : time := 1 sec / ClkFreqHz_g;
    -- Latencies of the architecture (sections 4.1 and 7.6), computed here from the generics, not taken from the RTL:
    -- half bit H, glitch filter F = ceil(50 ns x f) + 1, rxLatency = S + F + 3H + 1, txLatency = 2
    constant H_c       : positive := ClkFreqHz_g / 2_000_000;
    constant F_c       : positive := (50 * (ClkFreqHz_g / 1_000_000) + 999) / 1000 + 1;
    constant RxLat_c   : positive := SyncStages_g + F_c + 3 * H_c + 1;
    constant TxLat_c   : positive := 2;
    -- Idle threshold ceil(0.8H) of the architecture (section 7.3); latencies of Rx_Active from the start and from
    -- the end of the line activity at the ports
    constant Idle_c    : positive := (8 * H_c + 9) / 10;
    constant ActRise_c : positive := SyncStages_g + F_c + 1;
    constant ActFall_c : positive := SyncStages_g + Idle_c + 2;
    constant Word_c    : time     := 20 us;

begin

    i_th : entity work.o1553_codec_th
        generic map (
            ClkFreqHz_g  => ClkFreqHz_g,
            SyncStages_g => SyncStages_g
        );

    -- Every test ends within 20 ms of simulated time (the longest takes about 3 ms)
    test_runner_watchdog(runner, 20 ms);

    p_main : process is
        type DataArr_t is array (natural range <>) of std_logic_vector(15 downto 0);

        type NatArr_t is array (natural range <>) of natural;

        type TimeArr_t is array (natural range <>) of time;

        type FaultArr_t is array (natural range <>) of TbFault_t;

        type JitArr_t is array (natural range <>) of TbJitter_t;

        type ErrArr_t is array (natural range <>) of std_logic_vector(2 downto 0);

        type EchoArr_t is array (natural range <>) of TbEchoFault_t;

        constant Patterns_c : DataArr_t(0 to 6) := (x"0000", x"FFFF", x"5555", x"AAAA", x"8000", x"7FFF", x"0001");
        constant Lengths_c  : NatArr_t(0 to 4)  := (1, 2, 3, 32, 33);
        -- Abort in the sync, in a data bit, in the parity bit after the next word was accepted
        constant AbortAt_c  : TimeArr_t(0 to 2) := (1 us, 7 us, 19.25 us);
        -- Bit rates 0.99, 0.995, 1.0, 1.005, 1.01 Mb/s as half bits
        constant Rates_c    : TimeArr_t(0 to 4) := (500 ns / 0.99, 500 ns / 0.995, 500 ns, 500 ns / 1.005,
                                                    500 ns / 1.01);
        constant Jitters_c  : JitArr_t(0 to 3)  := (TbJitRandom, TbJitAlternate, TbJitStretchSync, TbJitShrinkSync);
        constant Windows_c  : TimeArr_t(0 to 3) := (0 ns, 50 ns, 100 ns, 200 ns);
        constant Glitch_c   : TimeArr_t(0 to 2) := (20 ns, 40 ns, 49 ns);
        -- Faults of TC-CD-10 with their data, bit, time and expected validation result. 0xA5A5 has the parity
        -- bit '1', so its extra bits (starting with '1') give two half-bit intervals after the reference crossing;
        -- 0xA5A4 has the parity bit '0', so the first half of its extra bit merges with the second half of the
        -- parity bit (a full-bit interval)
        constant ErrFault_c : FaultArr_t(0 to 12) := (TbFaultSyncHalf, TbFaultSyncHalf, TbFaultMissMid, TbFaultMissMid,
                                                      TbFaultMissMid, TbFaultShiftMid, TbFaultShort, TbFaultShort,
                                                      TbFaultShort, TbFaultExtra, TbFaultExtra, TbFaultParity,
                                                      TbFaultExtra);
        constant ErrData_c  : DataArr_t(0 to 12)  := (12 => x"A5A4", others => x"A5A5");
        constant ErrBit_c   : NatArr_t(0 to 12)   := (0, 0, 0, 7, 16, 7, 1, 8, 16, 1, 2, 0, 1);
        constant ErrTime_c  : TimeArr_t(0 to 12)  := (1.0 us, 2.5 us, 0 ns, 0 ns, 0 ns, 300 ns, 0 ns, 0 ns, 0 ns, 0 ns,
                                                      0 ns, 0 ns, 0 ns);
        constant ErrKind_c  : ErrArr_t(0 to 12)   := (RxErrSync_c, RxErrSync_c, RxErrManchester_c, RxErrManchester_c,
                                                      RxErrBitCount_c, RxErrManchester_c, RxErrBitCount_c,
                                                      RxErrBitCount_c, RxErrBitCount_c, RxErrBitCount_c,
                                                      RxErrBitCount_c, RxErrParity_c, RxErrBitCount_c);
        -- Pauses between two transmissions of 33 words (TC-CD-16); 0 ns: back to back, one idle cycle
        constant Pause_c    : TimeArr_t(0 to 2) := (0 ns, 1.5 us, 4.0 us);
        -- First sync halves merged with the parity bit before: 1.4 us and 1.65 us after the reference crossing
        constant Merge_c    : TimeArr_t(0 to 1) := (0.9 us, 1.15 us);
        -- First sync halves after an idle line (TC-CD-19): accepted from 0.75 us
        constant First_c    : TimeArr_t(0 to 2) := (0.85 us, 1.0 us, 1.2 us);
        constant Echo_c     : TimeArr_t(0 to 1) := (400 ns, 1 us);
        -- Echo faults of TC-CD-18 and the word of the transmission they affect
        constant EchoFlt_c  : EchoArr_t(0 to 4) := (TbEchoFlipBit, TbEchoFlipTwoBits, TbEchoParity, TbEchoSync,
                                                    TbEchoDrop);
        constant EchoWord_c : NatArr_t(0 to 4)  := (5, 4, 2, 6, 7);
        -- Mid-sync crossings of model words after the end of a transmission: inside and outside the own window
        constant OwnOff_c   : TimeArr_t(0 to 1) := (0.6 us, 1.4 us);

        -- Random data differ between the configurations
        variable Seed1_v : positive := 3 + ClkFreqHz_g / 1_000_000 + 1000 * SyncStages_g;
        variable Seed2_v : positive := 1999;
        variable Words_v : TxWordArr_t(0 to 39);
        variable TV_v    : time;
        variable E1_v    : time;
        variable TS_v    : time;
        variable N_v     : natural;
        variable M_v     : natural;
        variable K_v     : natural;
        variable R_v     : natural;
        variable X_v     : natural;
        variable Busy_v  : natural;
        variable D_v     : std_logic_vector(15 downto 0);
        variable D2_v    : std_logic_vector(15 downto 0);
        variable S_v     : std_logic;
        variable P_v     : std_logic;
        variable W_v     : TbWord_t;
        variable Ev_v    : RxEv_t;
        variable Ev2_v   : RxEv_t;
        variable L1_v    : TbLog_t;
        variable L2_v    : TbLog_t;
        variable Txn_v   : TbTxn_t;
        variable Bit0_v  : std_logic_vector(15 downto 0);
        variable Bit1_v  : std_logic_vector(15 downto 0);
        variable Exp_v   : integer;
        variable Dt_v    : time;

        procedure clk (n : natural := 1) is
        begin

            for i in 1 to n loop
                wait until rising_edge(TbClk);
            end loop;

        end procedure;

        procedure rnd16 (variable d : out std_logic_vector(15 downto 0)) is
            variable R_v : real;
        begin
            uniform(Seed1_v, Seed2_v, R_v);
            d := std_logic_vector(to_unsigned(integer(trunc(R_v * 65536.0)) mod 65536, 16));
        end procedure;

        procedure doReset is
        begin
            TbRst      <= '1';
            TbTxValid  <= '0';
            TbTxAbort  <= '0';
            TbSdSet    <= "00";
            TbSdClr    <= "00";
            TbFsClr    <= "00";
            TbCfgBusEn <= "11";
            TbCfgMonEn <= '0';
            clk(5);
            TbBus_v.clear;
            TbEv_v.clear;
            TbRst      <= '0';
            clk(5);
        end procedure;

        -- Presents a transmission to the codec; tVal is the clock edge at which the first word was presented, e1
        -- the edge that accepted it
        procedure txSend (
            words         : TxWordArr_t;
            b             : natural;
            variable tVal : out time;
            variable e1   : out time) is
        begin
            wait until rising_edge(TbClk);
            TbTxBus <= '1' when b = 1 else '0';

            for i in words'range loop
                TbTxValid <= '1';
                TbTxSync  <= words(i).Sync;
                TbTxData  <= words(i).Data;
                TbTxLast  <= '1' when i = words'high else '0';
                if i = words'low then
                    tVal := now;
                end if;
                wait until rising_edge(TbClk) and TbTxReady = '1' for 50 us;
                check_value(TbTxReady = '1', ERROR, "word " & to_string(i) & " of the transmission accepted");
                if i = words'low then
                    e1 := now;
                end if;
            end loop;

            TbTxValid <= '0';
        end procedure;

        -- Words of a transmission: sync type and data from the index
        procedure makeWords (
            n    : natural;
            seed : natural) is
        begin

            for i in 0 to n - 1 loop
                Words_v(i).Sync := '1' when i mod 3 = 0 else '0';
                Words_v(i).Data := std_logic_vector(to_unsigned((i * 40503 + seed * 131 + 7) mod 65536, 16));
            end loop;

        end procedure;

        procedure waitTxDone (
            n       : natural;
            timeout : time) is
            variable T_v : time;
        begin
            T_v := now;

            while TbEv_v.txCount < n and now - T_v < timeout loop
                wait for 100 ns;
            end loop;

            check_value(TbEv_v.txCount >= n, ERROR, "transmission " & to_string(n) & " ended");
        end procedure;

        procedure waitRx (
            b       : natural;
            n       : natural;
            timeout : time) is
            variable T_v : time;
        begin
            T_v := now;

            while TbEv_v.rxCount(b) < n and now - T_v < timeout loop
                wait for 100 ns;
            end loop;

            check_value(TbEv_v.rxCount(b) >= n, ERROR, to_string(n) & " word events on bus " & to_string(b));
        end procedure;

        -- Waits until the model has sent its queue and the codec had time to report the last word
        procedure waitModel (b : natural) is
        begin

            while not TbBus_v.isIdle(b) loop
                wait for 100 ns;
            end loop;

            wait for 5 us;
        end procedure;

        procedure checkRx (
            b    : natural;
            i    : natural;
            sync : std_logic;
            data : std_logic_vector(15 downto 0);
            err  : std_logic_vector(2 downto 0);
            msg  : string) is
            variable E_v : RxEv_t;
        begin
            check_value(TbEv_v.rxCount(b) > i, ERROR, msg & ": event " & to_string(i) & " on bus " & to_string(b));
            if TbEv_v.rxCount(b) > i then
                E_v := TbEv_v.rxGet(b, i);
                check_value(E_v.Err, err, ERROR, msg & ": validation result");
                if err = RxErrNone_c then
                    check_value(E_v.Sync, sync, ERROR, msg & ": sync type");
                    check_value(E_v.Data, data, ERROR, msg & ": data");
                end if;
            end if;
        end procedure;

        procedure checkCount (
            b   : natural;
            n   : natural;
            msg : string) is
        begin
            check_value(TbEv_v.rxCount(b), n, ERROR, msg & ": word events on bus " & to_string(b));
        end procedure;

        -- Every event of a bus against the words sent by the model, in order
        procedure checkAllSent (
            b   : natural;
            msg : string) is
            variable L_v : TbLog_t;
        begin
            check_value(TbEv_v.rxCount(b), TbBus_v.sentCount(b), ERROR, msg & ": one event per word sent");

            for i in 0 to minimum(TbEv_v.rxCount(b), TbBus_v.sentCount(b)) - 1 loop
                L_v := TbBus_v.sentGet(b, i);
                checkRx(b, i, L_v.Sync, L_v.Data, RxErrNone_c, msg & ", word " & to_string(i));
            end loop;

        end procedure;

        -- UVVM warns when the time stamp of a log message has more decimals than it prints: log on whole
        -- microseconds
        procedure logAligned (msg : string) is
        begin
            wait for 1 us - (now mod 1 us);
            log(ID_LOG_HDR, msg);
        end procedure;

        -- Events of a bus from index i0 and the words sent from index s0, for the diagnosis of a failure
        procedure dumpRx (
            b  : natural;
            i0 : natural;
            s0 : natural) is
            variable E_v : RxEv_t;
            variable L_v : TbLog_t;
        begin

            for i in i0 to TbEv_v.rxCount(b) - 1 loop
                E_v := TbEv_v.rxGet(b, i);
                logAligned("event " & to_string(i) & " at " & to_string(E_v.T) & ": sync " & to_string(E_v.Sync) &
                           ", data " & to_hstring(E_v.Data) & ", error " & to_string(E_v.Err));
            end loop;

            for i in s0 to TbBus_v.sentCount(b) - 1 loop
                L_v := TbBus_v.sentGet(b, i);
                logAligned("sent " & to_string(i) & ": sync " & to_string(L_v.Sync) & ", data " &
                           to_hstring(L_v.Data) & ", start " & to_string(L_v.TStart) & ", reference crossing " &
                           to_string(L_v.TRef));
            end loop;

        end procedure;

        -- One period of line activity of bus b: edges k (rise) and k + 1 (fall) of Rx_Active against the start and
        -- the end of the activity at the ports
        procedure checkAct (
            b    : natural;
            k    : natural;
            tOn  : time;
            tOff : time;
            msg  : string) is
            variable R_v : time;
            variable F_v : time;
        begin
            check_value(TbEv_v.actCount(b) >= k + 2, ERROR, msg & ": a period of activity");
            if TbEv_v.actCount(b) >= k + 2 then
                R_v := TbEv_v.actGet(b, k) - tOn;
                F_v := TbEv_v.actGet(b, k + 1) - tOff;
                logAligned(msg & ": Rx_Active rises " & to_string(R_v / (Period_c / 100)) & " and falls " &
                           to_string(F_v / (Period_c / 100)) & " hundredths of a cycle after the line");
                check_value(R_v >= (ActRise_c - 1) * Period_c and R_v <= ActRise_c * Period_c, ERROR,
                            msg & ": Rx_Active rises " & to_string(R_v) & " after the start of the activity");
                check_value(F_v >= (ActFall_c - 1) * Period_c and F_v <= ActFall_c * Period_c, ERROR,
                            msg & ": Rx_Active falls " & to_string(F_v) & " after the end of the activity");
            end if;
        end procedure;

        -- Event n of line activity without a word of bus b (CD-DE-14) for the period of activity with the edges k
        -- and k + 1 of Rx_Active: in the cycle in which Rx_Active falls, with the cycles of Rx_Active = '1' (all
        -- ones when more)
        procedure checkNoWord (
            b   : natural;
            k   : natural;
            n   : natural;
            msg : string) is
            variable Ev_v  : NoWordEv_t;
            variable Len_v : natural;
        begin
            check_value(TbEv_v.noWordCount(b), n + 1, ERROR, msg & ": one event of activity without a word");
            if TbEv_v.noWordCount(b) = n + 1 and TbEv_v.actCount(b) >= k + 2 then
                Ev_v  := TbEv_v.noWordGet(b, n);
                Len_v := minimum(2 ** 16 - 1, (TbEv_v.actGet(b, k + 1) - TbEv_v.actGet(b, k)) / Period_c);
                check_value(Ev_v.T = TbEv_v.actGet(b, k + 1), ERROR,
                            msg & ": event at " & to_string(Ev_v.T) & ", Rx_Active falls at " &
                            to_string(TbEv_v.actGet(b, k + 1)));
                check_value(Ev_v.Len, Len_v, ERROR, msg & ": cycles of the activity");
            end if;
        end procedure;

        -- Single-word transmission checked at the outputs (TC-CD-02)
        procedure sendCheck (
            sync : std_logic;
            data : std_logic_vector(15 downto 0);
            b    : natural) is
            variable Tv_v  : time;
            variable E_v   : time;
            variable Nr_v  : natural;
            variable Ntx_v : natural;
            variable Oth_v : natural;
            variable L_v   : TbLog_t;
            variable T_v   : TbTxn_t;
        begin
            Nr_v       := TbBus_v.rxCount(b);
            Ntx_v      := TbEv_v.txCount;
            Oth_v      := TbBus_v.txnCount(1 - b);
            Words_v(0) := (Sync => sync,
                           Data => data);
            txSend(Words_v(0 to 0), b, Tv_v, E_v);
            waitTxDone(Ntx_v + 1, 40 us);
            wait for 1 us;
            check_value(TbEv_v.txGet(Ntx_v).Result, TxResultComplete_c, ERROR, "result complete");
            check_value(TbBus_v.rxCount(b), Nr_v + 1, ERROR, "one word on the bus");
            L_v        := TbBus_v.rxGet(b, Nr_v);
            check_value(L_v.Valid, ERROR, "valid word at the outputs (sync, Manchester code, parity)");
            check_value(L_v.Sync, sync, ERROR, "sync type at the outputs");
            check_value(L_v.Data, data, ERROR, "data at the outputs");
            T_v        := TbBus_v.txnGet(b, TbBus_v.txnCount(b) - 1);
            check_value(T_v.TEnd - T_v.TStart, Word_c, ERROR, "Bus_TxInh low for 20 bit times");
            check_value(T_v.TStart - Tv_v, TxLat_c * Period_c, ERROR, "sync starts txLatency cycles later");
            check_value(TbBus_v.txnCount(1 - b), Oth_v, ERROR, "other bus idle");
            Bit1_v     := Bit1_v or data;
            Bit0_v     := Bit0_v or not data;
        end procedure;

        -- Tx_Suppressed at every clock edge until tEnd (CD-IF-03)
        procedure checkSupp (
            tEnd : time;
            exp  : std_logic;
            msg  : string) is
            variable Bad_v : natural := 0;
        begin

            while now < tEnd loop
                wait until rising_edge(TbClk);
                if TbTxSupp /= exp then
                    Bad_v := Bad_v + 1;
                end if;
            end loop;

            check_value(Bad_v, 0, ERROR, msg & ": clock edges with Tx_Suppressed /= " & to_string(exp));
        end procedure;

        -- Model word with a fault
        impure function faultWord (
            sync  : std_logic;
            data  : std_logic_vector(15 downto 0);
            gap   : time;
            fault : TbFault_t;
            fbit  : natural;
            ftime : time) return TbWord_t is
            variable R_v : TbWord_t;
        begin
            R_v           := tbWord(sync, data, gap);
            R_v.Fault     := fault;
            R_v.FaultBit  := fbit;
            R_v.FaultTime := ftime;
            return R_v;
        end function;

        -- Command word 0xAAAA with a glitch: 4.0 us after its start lies the middle of a negative level of 1.0 us
        impure function glitchWord (
            at    : time;
            len   : time;
            level : integer) return TbWord_t is
            variable R_v : TbWord_t;
        begin
            R_v             := tbWord('1', x"AAAA", 10 us);
            R_v.GlitchAt    := at;
            R_v.GlitchLen   := len;
            R_v.GlitchLevel := level;
            return R_v;
        end function;

        procedure pulse (
            signal s : out std_logic_vector(1 downto 0);
            v        : std_logic_vector(1 downto 0)) is
        begin
            wait until rising_edge(TbClk);
            s <= v;
            wait until rising_edge(TbClk);
            s <= "00";
        end procedure;

        procedure abortAt (t : time) is
            variable Ea_v : time;
        begin
            wait until rising_edge(TbClk) and now >= t;
            TbTxAbort <= '1';
            TbTxValid <= '0';
            wait until rising_edge(TbClk);
            Ea_v      := now;
            TbTxAbort <= '0';
            wait until rising_edge(TbClk);
            wait for Period_c / 4;
            check_value(TbBusTxInh, "11", ERROR, "transmitter off one cycle after the abort");
            check_value(TbBusTxP or TbBusTxN, "00", ERROR, "transmit signals idle after the abort");
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        test_runner_setup(runner, runner_cfg);
        TbBus_v.setSeed(Seed1_v + 17);
        disable_log_msg(ALL_MESSAGES);
        enable_log_msg(ID_LOG_HDR);
        enable_log_msg(ID_SEQUENCER);
        wait for 20 * Period_c;

        while test_suite loop

            if run("test_reset_idle") then
                log(ID_LOG_HDR, "TC-CD-01 reset and idle buses");
                doReset;
                check_value(TbBusTxP, "00", ERROR, "Bus_TxP idle");
                check_value(TbBusTxN, "00", ERROR, "Bus_TxN idle");
                check_value(TbBusTxInh, "11", ERROR, "Bus_TxInh set");
                check_value(TbStatShut, "00", ERROR, "no shutdown");
                check_value(TbStatFs, "00", ERROR, "no fail-safe state");
                check_value(TbStatTxEn, "11", ERROR, "transmitters enabled");
                check_value(TbTxBusy, '0', ERROR, "no transmission");
                wait for 50 us;
                checkCount(0, 0, "idle bus A");
                checkCount(1, 0, "idle bus B");

                for en in 0 to 3 loop
                    TbCfgBusEn <= std_logic_vector(to_unsigned(en, 2));
                    clk(3);
                    check_value(TbBusRxEn, std_logic_vector(to_unsigned(en, 2)), ERROR,
                                "Bus_RxEn follows Cfg_BusEn");
                end loop;

                TbCfgBusEn <= "11";
                -- A word at once after a reset
                TbRst <= '1';
                clk(3);
                TbRst <= '0';
                TbEv_v.clear;
                TbBus_v.txPush(0, tbWord('1', x"1234"));
                waitRx(0, 1, 40 us);
                checkRx(0, 0, '1', x"1234", RxErrNone_c, "word after the reset");

            elsif run("test_encode_words") then
                log(ID_LOG_HDR, "TC-CD-02 words at the transmit outputs");
                doReset;
                Bit0_v := (others => '0');
                Bit1_v := (others => '0');
                N_v    := 0;

                for s in 0 to 1 loop
                    S_v := '1' when s = 0 else '0';

                    for p in Patterns_c'range loop
                        sendCheck(S_v, Patterns_c(p), N_v mod 2);
                        N_v := N_v + 1;
                    end loop;

                end loop;

                for i in 1 to 100 loop
                    rnd16(D_v);
                    sendCheck(D_v(0), D_v, N_v mod 2);
                    N_v := N_v + 1;
                end loop;

                check_value(Bit0_v, x"FFFF", ERROR, "DATA_BITS: every bit position sent as '0'");
                check_value(Bit1_v, x"FFFF", ERROR, "DATA_BITS: every bit position sent as '1'");

            elsif run("test_encode_transmissions") then
                log(ID_LOG_HDR, "TC-CD-03 transmissions of 1 to 33 contiguous words");
                doReset;

                for l in 0 to 4 loop
                    N_v    := Lengths_c(l);
                    makeWords(N_v, l);
                    R_v    := TbEv_v.readyCount;
                    M_v    := TbBus_v.rxCount(0);
                    K_v    := TbBus_v.txnCount(0);
                    X_v    := TbEv_v.txCount;
                    Busy_v := TbEv_v.busyCount;
                    txSend(Words_v(0 to N_v - 1), 0, TV_v, E1_v);
                    waitTxDone(X_v + 1, N_v * Word_c + 10 us);
                    wait for 1 us;
                    check_value(TbEv_v.txGet(X_v).Result, TxResultComplete_c, ERROR, "result complete");
                    Txn_v  := TbBus_v.txnGet(0, K_v);
                    -- Tx_Busy from the acceptance of the first word to the end of the last half bit at the encoder,
                    -- Tx_Done in the cycle after it; the output registers return to idle one cycle later
                    check_value(TbEv_v.busyCount - Busy_v, 2, ERROR, "Tx_Busy rises and falls once");
                    check_value(TbEv_v.busyGet(Busy_v), E1_v, ERROR, "Tx_Busy from the acceptance of the first word");
                    check_value(TbEv_v.busyGet(Busy_v + 1), Txn_v.TEnd - Period_c, ERROR,
                                "Tx_Busy until the last half bit");
                    check_value(TbEv_v.txGet(X_v).T, Txn_v.TEnd - Period_c, ERROR,
                                "Tx_Done in the cycle after the last half bit");
                    check_value(Txn_v.Words, N_v, ERROR, "words in the transmission");
                    check_value(Txn_v.TEnd - Txn_v.TStart, N_v * Word_c, ERROR, "contiguous words (TxInh low)");
                    check_value(Txn_v.TStart - TV_v, TxLat_c * Period_c, ERROR, "first sync after txLatency");

                    for i in 0 to N_v - 1 loop
                        L1_v := TbBus_v.rxGet(0, M_v + i);
                        check_value(L1_v.Valid, ERROR, "valid word " & to_string(i));
                        check_value(L1_v.Sync, Words_v(i).Sync, ERROR, "sync type of word " & to_string(i));
                        check_value(L1_v.Data, Words_v(i).Data, ERROR, "data of word " & to_string(i));
                    end loop;

                    check_value(TbEv_v.readyCount - R_v, N_v - 1, ERROR, "one acceptance cycle per further word");

                    for k in 0 to N_v - 2 loop
                        check_value(TbEv_v.readyGet(R_v + k), Txn_v.TStart + k * Word_c + 19 us, ERROR,
                                    "further word accepted when the parity bit begins");
                    end loop;

                    wait for 10 us;
                end loop;

            elsif run("test_encode_underrun") then
                log(ID_LOG_HDR, "TC-CD-04 underrun and the latest acceptance cycle");
                doReset;
                -- The next word one cycle late: the transmission ends after the first word
                X_v       := TbEv_v.txCount;
                K_v       := TbBus_v.txnCount(0);
                wait until rising_edge(TbClk);
                TbTxBus   <= '0';
                TbTxValid <= '1';
                TbTxSync  <= '1';
                TbTxData  <= x"1111";
                TbTxLast  <= '0';
                o1553WaitHighAtEdge(TbClk, TbTxReady, 40 us, "word accepted");
                E1_v      := now;
                TbTxValid <= '0';
                wait until rising_edge(TbClk) and now >= E1_v + 19 us + Period_c;
                TbTxValid <= '1';
                TbTxSync  <= '0';
                TbTxData  <= x"2222";
                TbTxLast  <= '1';
                o1553WaitHighAtEdge(TbClk, TbTxReady, 40 us, "late word accepted");
                TbTxValid <= '0';
                waitTxDone(X_v + 2, 60 us);
                wait for 1 us;
                check_value(TbEv_v.txGet(X_v).Result, TxResultUnderrun_c, ERROR, "first transmission: underrun");
                check_value(TbEv_v.txGet(X_v + 1).Result, TxResultComplete_c, ERROR, "second transmission complete");
                check_value(TbBus_v.txnCount(0) - K_v, 2, ERROR, "two transmissions");
                check_value(TbBus_v.txnGet(0, K_v).Words, 1, ERROR, "first transmission: one word");
                check_value(TbBus_v.txnGet(0, K_v + 1).Words, 1, ERROR, "second transmission: one word");
                -- The next word in the first cycle of the parity bit: one transmission of two words
                X_v       := TbEv_v.txCount;
                K_v       := TbBus_v.txnCount(0);
                wait until rising_edge(TbClk);
                TbTxValid <= '1';
                TbTxSync  <= '1';
                TbTxData  <= x"3333";
                TbTxLast  <= '0';
                o1553WaitHighAtEdge(TbClk, TbTxReady, 40 us, "word accepted");
                E1_v      := now;
                TbTxValid <= '0';
                wait until rising_edge(TbClk) and now >= E1_v + 19 us;
                TbTxValid <= '1';
                TbTxSync  <= '0';
                TbTxData  <= x"4444";
                TbTxLast  <= '1';
                o1553WaitHighAtEdge(TbClk, TbTxReady, 40 us, "late word accepted");
                TbTxValid <= '0';
                waitTxDone(X_v + 1, 60 us);
                wait for 1 us;
                check_value(TbEv_v.txGet(X_v).Result, TxResultComplete_c, ERROR, "transmission complete");
                check_value(TbBus_v.txnCount(0) - K_v, 1, ERROR, "one transmission");
                check_value(TbBus_v.txnGet(0, K_v).Words, 2, ERROR, "two contiguous words");

            elsif run("test_encode_abort") then
                log(ID_LOG_HDR, "TC-CD-05 abort");
                doReset;

                for c in 0 to 2 loop
                    X_v       := TbEv_v.txCount;
                    K_v       := TbBus_v.txnCount(0);
                    makeWords(2, c);
                    wait until rising_edge(TbClk);
                    TbTxBus   <= '0';
                    TbTxValid <= '1';
                    TbTxSync  <= Words_v(0).Sync;
                    TbTxData  <= Words_v(0).Data;
                    TbTxLast  <= '0';
                    o1553WaitHighAtEdge(TbClk, TbTxReady, 40 us, "word accepted");
                    TS_v      := now + Period_c;
                    -- Second word presented (accepted at the start of the parity bit)
                    TbTxSync  <= Words_v(1).Sync;
                    TbTxData  <= Words_v(1).Data;
                    TbTxLast  <= '1';
                    abortAt(TS_v + AbortAt_c(c));
                    TbTxValid <= '0';
                    waitTxDone(X_v + 1, 10 us);
                    check_value(TbEv_v.txGet(X_v).Result, TxResultAborted_c, ERROR, "result aborted");
                    wait for 40 us;
                    check_value(TbEv_v.txCount, X_v + 1, ERROR, "no further transmission");
                    check_value(TbBus_v.txnCount(0) - K_v, 1, ERROR, "one cut transmission on the bus");
                    check_value(TbBus_v.txnGet(0, K_v).Words, 0, ERROR, "no complete word sent");
                end loop;

                -- Abort while idle: no effect
                X_v       := TbEv_v.txCount;
                wait until rising_edge(TbClk);
                TbTxAbort <= '1';
                wait until rising_edge(TbClk);
                TbTxAbort <= '0';
                wait for 5 us;
                check_value(TbEv_v.txCount, X_v, ERROR, "no result for an abort while idle");

            elsif run("test_decode_words") then
                log(ID_LOG_HDR, "TC-CD-06 decoding of both syncs, merged and not merged with the bits around them");
                doReset;

                -- SYNC_MERGE: the loops enumerate the eight bins, each pair is checked
                for s in 0 to 1 loop
                    S_v := '1' when s = 0 else '0';

                    for mb in 0 to 1 loop

                        for ma in 0 to 1 loop
                            -- Word A: its parity bit p has the second half (not p); it merges with the first sync half
                            -- of word B (level S) when p = not S. 0x0000 has p = '1', 0x0001 p = '0'
                            P_v  := (not S_v) when mb = 1 else S_v;
                            D2_v := x"0000" when P_v = '1' else x"0001";
                            -- Word B: the second sync half (not S) merges with the first half of bit 15 when it equals
                            -- not S
                            rnd16(D_v);
                            D_v(15) := (not S_v) when ma = 1 else S_v;
                            TbBus_v.txPush(0, tbWord('0', D2_v, 6 us));
                            TbBus_v.txPush(0, tbWord(S_v, D_v));
                            waitModel(0);
                            M_v     := TbEv_v.rxCount(0);
                            checkRx(0, M_v - 2, '0', D2_v, RxErrNone_c, "SYNC_MERGE word A");
                            checkRx(0, M_v - 1, S_v, D_v, RxErrNone_c, "SYNC_MERGE word B");
                            check_value(TbEv_v.rxGet(0, M_v - 1).Contig, '1', ERROR, "word B contiguous");
                        end loop;

                    end loop;

                end loop;

                for i in 1 to 40 loop
                    rnd16(D_v);
                    TbBus_v.txPush(i mod 2, tbWord(D_v(3), D_v, 6 us));
                end loop;

                waitModel(0);
                waitModel(1);
                checkAllSent(0, "bus A");
                checkAllSent(1, "bus B");
                -- Every bit position decoded as '0' and as '1'
                Bit0_v := (others => '0');
                Bit1_v := (others => '0');

                for b in 0 to 1 loop

                    for i in 0 to TbEv_v.rxCount(b) - 1 loop
                        Bit1_v := Bit1_v or TbEv_v.rxGet(b, i).Data;
                        Bit0_v := Bit0_v or not TbEv_v.rxGet(b, i).Data;
                    end loop;

                end loop;

                check_value(Bit0_v, x"FFFF", ERROR, "DATA_BITS: every bit position decoded as '0'");
                check_value(Bit1_v, x"FFFF", ERROR, "DATA_BITS: every bit position decoded as '1'");

            elsif run("test_decode_latency") then
                log(ID_LOG_HDR, "TC-CD-07 word event at rxLatency after the reference crossing");
                doReset;
                TbBus_v.setJitter(0, TbJitRandom, 150 ns);
                TbBus_v.setZeroWindow(0, 100 ns);

                for i in 1 to 50 loop
                    rnd16(D_v);
                    TbBus_v.txPush(0, tbWord(D_v(0), D_v, 6 us));
                end loop;

                waitModel(0);
                checkAllSent(0, "latency words");
                TS_v := 1 ms;
                TV_v := 0 ns;

                for i in 0 to TbEv_v.rxCount(0) - 1 loop
                    Dt_v := TbEv_v.rxGet(0, i).T - TbBus_v.sentGet(0, i).TRef;
                    TS_v := minimum(TS_v, Dt_v);
                    TV_v := maximum(TV_v, Dt_v);
                    -- Architecture section 7.6: half a cycle before to one cycle after rxLatency (CD-DE-08: +/- 1)
                    check_value(Dt_v >= RxLat_c * Period_c - Period_c / 2 and Dt_v <= (RxLat_c + 1) * Period_c,
                                ERROR, "event " & to_string(Dt_v) & " after the reference crossing, rxLatency = " &
                                to_string(RxLat_c) & " cycles");
                end loop;

                logAligned("word event " & to_string(TS_v) & " to " & to_string(TV_v) &
                           " after the reference crossing, rxLatency " & to_string(RxLat_c) & " cycles of " &
                           to_string(Period_c));

            elsif run("test_decode_tolerance") then
                log(ID_LOG_HDR, "TC-CD-08 bit rate, zero-crossing deviation and zero windows");
                doReset;

                -- BIT_RATE x CROSSING_DEVIATION x ZERO_WINDOW: the loops enumerate the bins, each pair is checked
                for r in Rates_c'range loop

                    for j in Jitters_c'range loop

                        for z in Windows_c'range loop
                            TbBus_v.setHalfBit(0, Rates_c(r));
                            TbBus_v.setJitter(0, Jitters_c(j), 150 ns);
                            TbBus_v.setZeroWindow(0, Windows_c(z));
                            rnd16(D_v);
                            rnd16(D2_v);
                            M_v := TbEv_v.rxCount(0);
                            K_v := TbBus_v.sentCount(0);
                            TbBus_v.txPush(0, tbWord(D_v(0), D_v, 6 us));
                            TbBus_v.txPush(0, tbWord(D2_v(0), D2_v));
                            waitModel(0);
                            if TbEv_v.rxCount(0) - M_v /= 2 then
                                dumpRx(0, M_v, K_v);
                            end if;
                            check_value(TbEv_v.rxCount(0) - M_v, 2, ERROR,
                                        "rate " & to_string(r) & ", deviation " & to_string(j) & ", zero window " &
                                        to_string(z) & ": two word events");
                        end loop;

                    end loop;

                    TbBus_v.setJitter(0, TbJitNone, 0 ns);
                    TbBus_v.setZeroWindow(0, 300 ns);
                    rnd16(D_v);
                    rnd16(D2_v);
                    M_v := TbEv_v.rxCount(0);
                    TbBus_v.txPush(0, tbWord(D_v(0), D_v, 6 us));
                    TbBus_v.txPush(0, tbWord(D2_v(0), D2_v));
                    waitModel(0);
                    check_value(TbEv_v.rxCount(0) - M_v, 2, ERROR,
                                "rate " & to_string(r) & ", zero window 300 ns: two word events");
                end loop;

                checkAllSent(0, "tolerance words");

            elsif run("test_decode_glitches") then
                log(ID_LOG_HDR, "TC-CD-09 glitch filter");
                doReset;

                for l in Glitch_c'range loop
                    TbBus_v.txPush(0, glitchWord(4 us, Glitch_c(l), 1));
                    TbBus_v.txPush(0, glitchWord(4 us, Glitch_c(l), 0));
                end loop;

                TbBus_v.txPush(0, glitchWord(0.75 us, 49 ns, -1));
                W_v             := faultWord('0', x"0000", 10 us, TbFaultNoWord, 0, 5 us);
                W_v.GlitchAt    := 2 us;
                W_v.GlitchLen   := 49 ns;
                W_v.GlitchLevel := 1;
                TbBus_v.txPush(0, W_v);
                waitModel(0);
                checkCount(0, 7, "short glitches add no event");

                for i in 0 to 6 loop
                    checkRx(0, i, '1', x"AAAA", RxErrNone_c, "word with a short glitch");
                end loop;

                -- A glitch of the opposite polarity of 50 ns plus two clock periods is a crossing; a zero dip is not
                TbBus_v.txPush(0, glitchWord(4 us, 50 ns + 2 * Period_c, 1));
                TbBus_v.txPush(0, tbWord('1', x"5A5A", 10 us));
                TbBus_v.txPush(0, glitchWord(4 us, 50 ns + 2 * Period_c, 0));
                waitModel(0);
                checkCount(0, 10, "long glitches");
                checkRx(0, 7, '1', x"AAAA", RxErrManchester_c, "long glitch of the opposite polarity");
                checkRx(0, 8, '1', x"5A5A", RxErrNone_c, "word after the long glitch");
                checkRx(0, 9, '1', x"AAAA", RxErrNone_c, "long zero dip");

            elsif run("test_decode_errors") then
                log(ID_LOG_HDR, "TC-CD-10 word validation errors and recovery");
                doReset;

                for f in ErrFault_c'range loop
                    TbBus_v.txPush(0, faultWord('1', ErrData_c(f), 10 us, ErrFault_c(f), ErrBit_c(f), ErrTime_c(f)));
                    TbBus_v.txPush(0, tbWord('0', std_logic_vector(to_unsigned(16#0F00# + f, 16)), 10 us));
                end loop;

                waitModel(0);
                checkCount(0, 2 * ErrFault_c'length, "one event per faulty and per valid word");

                for f in ErrFault_c'range loop
                    checkRx(0, 2 * f, '1', ErrData_c(f), ErrKind_c(f), "ERROR_KIND fault " & to_string(f));
                    checkRx(0, 2 * f + 1, '0', std_logic_vector(to_unsigned(16#0F00# + f, 16)), RxErrNone_c,
                            "valid word after fault " & to_string(f));
                end loop;

                check_value(TbEv_v.rxGet(0, 14).Data, x"A500", ERROR, "data bits decoded before the early end");

                -- A sync followed by an idle line, of both types: error "sync"
                for s in 0 to 1 loop
                    S_v := '1' when s = 1 else '0';
                    M_v := TbEv_v.rxCount(0);
                    TbBus_v.txPush(0, faultWord(S_v, x"A5A5", 10 us, TbFaultShort, 0, 0 ns));
                    TbBus_v.txPush(0, tbWord('0', x"0F20", 10 us));
                    waitModel(0);
                    checkCount(0, M_v + 2, "sync of type " & to_string(S_v) & " followed by an idle line");
                    checkRx(0, M_v, S_v, x"A5A5", RxErrSync_c, "sync followed by an idle line");
                    checkRx(0, M_v + 1, '0', x"0F20", RxErrNone_c, "valid word after the sync alone");
                end loop;

                -- Check time (CD-DE-08): the boundary crossing behind the parity bit '1' of 0xA5A5, then a crossing
                -- of class Q2 before the check time (the first half of the next command sync shortened to 0.9 us,
                -- 1.4 us after the reference crossing): the word ends valid at the check time
                M_v  := TbEv_v.rxCount(0);
                TbBus_v.txPush(0, tbWord('1', x"A5A5", 10 us));
                TbBus_v.txPush(0, faultWord('1', x"3C3C", 0 ns, TbFaultSyncFirst, 0, 0.9 us));
                TbBus_v.txPush(0, tbWord('0', x"0F21", 10 us));
                waitModel(0);
                N_v  := TbEv_v.rxCount(0);
                L1_v := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 3);
                checkRx(0, M_v, '1', x"A5A5", RxErrNone_c, "word with a Q2 crossing after its boundary crossing");
                Dt_v := TbEv_v.rxGet(0, M_v).T - L1_v.TRef;
                check_value(Dt_v >= RxLat_c * Period_c - Period_c / 2 and Dt_v <= (RxLat_c + 1) * Period_c, ERROR,
                            "event at the check time: " & to_string(Dt_v) & " after the reference crossing");
                check_value(N_v - M_v, 3, ERROR, "the word, one error for the shortened sync, the next word");
                if N_v - M_v = 3 then
                    check_value(TbEv_v.rxGet(0, M_v + 1).Err /= RxErrNone_c, ERROR, "shortened sync: an error");
                end if;
                checkRx(0, N_v - 1, '0', x"0F21", RxErrNone_c, "valid word after the shortened sync");

                -- A parity error ended by the sync of the next word before the check time (the first half of the
                -- command sync merged with the second half of the parity bit '0', mid-sync crossing 1.4 us after the
                -- reference crossing): error "parity", the next word decoded
                M_v  := TbEv_v.rxCount(0);
                TbBus_v.txPush(0, faultWord('1', x"A5A5", 10 us, TbFaultParity, 0, 0 ns));
                TbBus_v.txPush(0, faultWord('1', x"6B6B", 0 ns, TbFaultSyncFirst, 0, 0.9 us));
                waitModel(0);
                L1_v := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 2);
                L2_v := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 1);
                check_value(abs (L2_v.TMidSync - L1_v.TRef - 1.4 us) <= 1 ps, ERROR, "stimulus of the early sync");
                checkCount(0, M_v + 2, "parity error ended by an early sync");
                checkRx(0, M_v, '1', x"A5A5", RxErrParity_c, "parity error ended by an early sync");
                checkRx(0, M_v + 1, '1', x"6B6B", RxErrNone_c, "word after the early sync");

            elsif run("test_decode_no_sync") then
                log(ID_LOG_HDR, "TC-CD-11 Manchester bits without a sync");
                doReset;
                rnd16(D_v);
                TbBus_v.txPush(0, faultWord('1', D_v, 10 us, TbFaultNoSync, 0, 0 ns));

                -- Three words of bits without a sync, contiguous: 51 random Manchester bits
                for i in 0 to 2 loop
                    rnd16(D_v);
                    Dt_v := 10 us when i = 0 else 0 ns;
                    TbBus_v.txPush(0, faultWord('1', D_v, Dt_v, TbFaultNoSync, 0, 0 ns));
                end loop;

                TbBus_v.txPush(0, tbWord('0', x"9876", 10 us));
                waitModel(0);
                checkCount(0, 1, "no event without a sync");
                checkRx(0, 0, '0', x"9876", RxErrNone_c, "valid word after the bits");

            elsif run("test_decode_first_sync") then
                log(ID_LOG_HDR, "TC-CD-19 first sync half after an idle line");
                doReset;

                -- Accepted from 0.75 us: first halves of 0.85, 1.0 and 1.2 us, normal second half
                for i in First_c'range loop
                    rnd16(D_v);
                    TbBus_v.txPush(0, faultWord('1', D_v, 10 us, TbFaultSyncFirst, 0, First_c(i)));
                    waitModel(0);
                    checkRx(0, i, '1', D_v, RxErrNone_c, "first sync half of " & to_string(First_c(i)));
                end loop;

                checkCount(0, 3, "words with a short first sync half");
                -- A first half of 0.65 us is no sync half; the second half (merged with the first half of bit 15 of
                -- 0x0000) then looks like a first half, and the half bit after it is no second half: sync error
                TbBus_v.txPush(0, faultWord('1', x"0000", 10 us, TbFaultSyncFirst, 0, 0.65 us));
                waitModel(0);
                checkCount(0, 4, "one event for a first sync half of 0.65 us");
                checkRx(0, 3, '1', x"0000", RxErrSync_c, "first sync half of 0.65 us");
                -- Only the first half is widened: a first half of 1.0 us and a second half of 1.0 us
                W_v            := faultWord('1', x"8000", 10 us, TbFaultSyncBoth, 0, 1.0 us);
                W_v.FaultTime2 := 1.0 us;
                TbBus_v.txPush(0, W_v);
                waitModel(0);
                checkCount(0, 5, "one event for a second sync half of 1.0 us");
                checkRx(0, 4, '1', x"8000", RxErrSync_c, "second sync half of 1.0 us after a first half of 1.0 us");
                -- A valid word follows
                TbBus_v.txPush(0, tbWord('0', x"1357", 10 us));
                waitModel(0);
                checkCount(0, 6, "valid word after the faults");
                checkRx(0, 5, '0', x"1357", RxErrNone_c, "valid word after the faults");

            elsif run("test_decode_gap") then
                log(ID_LOG_HDR, "TC-CD-12 gap and contiguity");
                doReset;
                TbBus_v.txPush(0, tbWord('1', x"1111", 10 us));
                waitModel(0);
                check_value(TbEv_v.rxGet(0, 0).Gap, 65535, ERROR, "first word after the reset: gap all ones");
                check_value(TbEv_v.rxGet(0, 0).Contig, '0', ERROR, "first word after the reset: not contiguous");

                -- Mid-sync crossings 1.8, 2.0, 2.35, 2.45, 2.5 us after the reference crossing: first sync half
                -- shortened or stretched after a parity bit whose second half differs from it
                for g in 0 to 6 loop
                    rnd16(D_v);
                    TbBus_v.txPush(0, tbWord('0', x"0000", 10 us));

                    case g is
                        when 0 => W_v := faultWord('1', D_v, 0 ns, TbFaultSyncFirst, 0, 1.3 us);
                        when 1 => W_v := tbWord('1', D_v);
                        when 2 => W_v := faultWord('1', D_v, 0 ns, TbFaultSyncFirst, 0, 1.85 us);
                        when 3 => W_v := faultWord('1', D_v, 0 ns, TbFaultSyncFirst, 0, 1.95 us);
                        when 4 => W_v := faultWord('1', D_v, 0 ns, TbFaultSyncFirst, 0, 2.0 us);
                        when 5 => W_v := tbWord('1', D_v, 2 us);
                        when others => W_v := tbWord('1', D_v, 70000 * Period_c - 2 us);
                    end case;

                    TbBus_v.txPush(0, W_v);
                    waitModel(0);
                    M_v   := TbEv_v.rxCount(0);
                    Ev_v  := TbEv_v.rxGet(0, M_v - 1);
                    L1_v  := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 2);
                    L2_v  := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 1);
                    Exp_v := (L2_v.TMidSync - L1_v.TRef + Period_c / 2) / Period_c;
                    checkRx(0, M_v - 1, '1', D_v, RxErrNone_c, "second word of pair " & to_string(g));
                    if g = 6 then
                        check_value(Ev_v.Gap, 65535, ERROR, "gap saturated");
                    else
                        check_value(abs (Ev_v.Gap - Exp_v) <= 1, ERROR,
                                    "gap " & to_string(Ev_v.Gap) & " cycles, stimulus " & to_string(Exp_v));
                    end if;
                    S_v := '1' when g <= 2 else '0';
                    check_value(Ev_v.Contig, S_v, ERROR, "contiguous flag of pair " & to_string(g));
                end loop;

                -- Lower end: the first sync half merged with the second half of the parity bit (a data sync after
                -- the parity bit '1' of 0x0000), mid-sync crossings 1.4 us and 1.65 us after the reference crossing
                for g in Merge_c'range loop
                    rnd16(D_v);
                    TbBus_v.txPush(0, tbWord('0', x"0000", 10 us));
                    TbBus_v.txPush(0, faultWord('0', D_v, 0 ns, TbFaultSyncFirst, 0, Merge_c(g)));
                    waitModel(0);
                    M_v   := TbEv_v.rxCount(0);
                    Ev_v  := TbEv_v.rxGet(0, M_v - 1);
                    L1_v  := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 2);
                    L2_v  := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 1);
                    check_value(abs (L2_v.TMidSync - L1_v.TRef - 0.5 us - Merge_c(g)) <= 1 ps, ERROR,
                                "stimulus of the merged pair");
                    Exp_v := (L2_v.TMidSync - L1_v.TRef + Period_c / 2) / Period_c;
                    checkRx(0, M_v - 1, '0', D_v, RxErrNone_c, "second word of merged pair " & to_string(g));
                    check_value(abs (Ev_v.Gap - Exp_v) <= 1, ERROR,
                                "gap " & to_string(Ev_v.Gap) & " cycles, stimulus " & to_string(Exp_v));
                    S_v   := '1' when g = 1 else '0';
                    check_value(Ev_v.Contig, S_v, ERROR, "contiguous flag of merged pair " & to_string(g));
                end loop;

                -- An invalid word after a long idle does not restart the gap
                TbBus_v.txPush(0, faultWord('1', x"2222", 70000 * Period_c, TbFaultParity, 0, 0 ns));
                TbBus_v.txPush(0, tbWord('1', x"3333", 10 us));
                waitModel(0);
                M_v := TbEv_v.rxCount(0);
                checkRx(0, M_v - 2, '1', x"2222", RxErrParity_c, "invalid word after a long idle");
                checkRx(0, M_v - 1, '1', x"3333", RxErrNone_c, "valid word after it");
                check_value(TbEv_v.rxGet(0, M_v - 1).Gap, 65535, ERROR, "gap from the last valid word: all ones");
                -- A zero gap of 0.5 us, above the idle threshold of 0.4 us, with the same polarity on both sides (the
                -- parity bit '1' of 0x0000 ends negative, the data sync begins negative): the second word is decoded
                TbBus_v.txPush(0, tbWord('0', x"0000", 10 us));
                TbBus_v.txPush(0, tbWord('0', x"4567", 0.5 us));
                waitModel(0);
                M_v   := TbEv_v.rxCount(0);
                L1_v  := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 2);
                L2_v  := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 1);
                check_value(L2_v.TStart - L1_v.TEnd, 0.5 us, ERROR, "stimulus: zero gap of 0.5 us");
                checkRx(0, M_v - 1, '0', x"4567", RxErrNone_c, "word after a zero gap of 0.5 us");
                Ev_v  := TbEv_v.rxGet(0, M_v - 1);
                Exp_v := (L2_v.TMidSync - L1_v.TRef + Period_c / 2) / Period_c;
                check_value(abs (Ev_v.Gap - Exp_v) <= 1, ERROR,
                            "gap " & to_string(Ev_v.Gap) & " cycles after a zero gap, stimulus " & to_string(Exp_v));
                check_value(Ev_v.Contig, '0', ERROR, "word after a zero gap of 0.5 us: not contiguous");

            elsif run("test_both_buses") then
                log(ID_LOG_HDR, "TC-CD-13 both buses independent");
                doReset;
                TS_v        := now + 10 us;
                W_v         := tbWord('1', x"1234");
                W_v.StartAt := TS_v;
                TbBus_v.txPush(0, W_v);
                W_v.Data    := x"5678";
                TbBus_v.txPush(1, W_v);
                TS_v        := TS_v + 40 us;
                W_v.StartAt := TS_v;
                W_v.Data    := x"9ABC";
                TbBus_v.txPush(0, W_v);
                W_v.StartAt := TS_v + 3 * Period_c;
                W_v.Data    := x"DEF0";
                TbBus_v.txPush(1, W_v);
                waitModel(0);
                waitModel(1);
                checkAllSent(0, "bus A");
                checkAllSent(1, "bus B");
                check_value(TbEv_v.rxGet(1, 0).T, TbEv_v.rxGet(0, 0).T, ERROR, "events of both buses in the same cycle");
                Dt_v        := TbEv_v.rxGet(1, 1).T - TbEv_v.rxGet(0, 1).T;
                check_value(Dt_v >= 2 * Period_c and Dt_v <= 4 * Period_c, ERROR, "events offset by three cycles");
                -- A command on bus B while the codec transmits 32 words on bus A
                W_v         := tbWord('1', x"BEEF");
                W_v.StartAt := now + 100 us;
                TbBus_v.txPush(1, W_v);
                makeWords(32, 5);
                X_v         := TbEv_v.txCount;
                txSend(Words_v(0 to 31), 0, TV_v, E1_v);
                waitTxDone(X_v + 1, 700 us);
                waitModel(1);
                checkRx(1, 2, '1', x"BEEF", RxErrNone_c, "command on bus B during a transmission on bus A");
                check_value(TbEv_v.rxGet(1, 2).Own, '0', ERROR, "not an own word");

            elsif run("test_bus_disable") then
                log(ID_LOG_HDR, "TC-CD-14 bus enables");
                doReset;
                TbCfgBusEn <= "01";
                clk(3);
                check_value(TbBusRxEn, "01", ERROR, "receiver of bus B disabled");
                TbBus_v.txPush(1, tbWord('1', x"1111", 10 us));
                waitModel(1);
                checkCount(1, 0, "no events of the disabled bus");
                X_v        := TbEv_v.txCount;
                K_v        := TbBus_v.txnCount(1);
                Words_v(0) := (Sync => '1',
                               Data => x"2222");
                txSend(Words_v(0 to 0), 1, TV_v, E1_v);
                waitTxDone(X_v + 1, 40 us);
                check_value(TbEv_v.txGet(X_v).Supp, '1', ERROR, "transmission on the disabled bus suppressed");
                check_value(TbBus_v.txnCount(1), K_v, ERROR, "no transmission on the disabled bus");
                TbBus_v.txPush(0, tbWord('1', x"3333", 10 us));
                waitModel(0);
                checkRx(0, 0, '1', x"3333", RxErrNone_c, "bus A works");
                -- Bus A disabled during a word: no event; enabled again: the next word is decoded
                TbCfgBusEn  <= "11";
                TS_v        := now + 2 us;
                W_v         := tbWord('1', x"7777");
                W_v.StartAt := TS_v;
                TbBus_v.txPush(0, W_v);
                wait for TS_v + 13 us - now;
                TbCfgBusEn  <= "10";
                wait for 20 us;
                TbCfgBusEn  <= "11";
                TbBus_v.txPush(0, tbWord('1', x"8888", 10 us));
                waitModel(0);
                checkCount(0, 2, "no event for the interrupted word");
                checkRx(0, 1, '1', x"8888", RxErrNone_c, "word after enabling the bus again");
                -- Bus B disabled and enabled again during the third word of a transmission: its outputs stay idle
                -- from the disable to the end of the transmission, no partial word follows
                X_v        := TbEv_v.txCount;
                K_v        := TbBus_v.txnCount(1);
                makeWords(3, 11);
                txSend(Words_v(0 to 2), 1, TV_v, E1_v);
                TS_v       := TV_v + TxLat_c * Period_c;
                wait for TS_v + 41 us - now;
                TbCfgBusEn <= "01";
                wait for 5 us;
                TbCfgBusEn <= "11";
                waitTxDone(X_v + 1, 40 us);
                wait for 1 us;
                check_value(TbBus_v.txnCount(1) - K_v, 1, ERROR, "no transmission after enabling the bus again");
                check_value(TbBus_v.txnGet(1, K_v).Words, 2, ERROR, "two words before the disable");
                check_value(TbEv_v.txGet(X_v).Supp, '1', ERROR, "transmission cut by the disable: suppressed");

            elsif run("test_shutdown") then
                log(ID_LOG_HDR, "TC-CD-15 transmitter shutdown");
                doReset;
                pulse(TbSdSet, "01");
                clk(2);
                check_value(TbStatShut, "01", ERROR, "bus A shut down");
                check_value(TbStatTxEn, "10", ERROR, "transmitter of bus A disabled");
                X_v        := TbEv_v.txCount;
                K_v        := TbBus_v.txnCount(0);
                Words_v(0) := (Sync => '1',
                               Data => x"1111");
                txSend(Words_v(0 to 0), 0, TV_v, E1_v);
                waitTxDone(X_v + 1, 40 us);
                check_value(TbEv_v.txGet(X_v).Supp, '1', ERROR, "transmission on the shut-down bus suppressed");
                check_value(TbBus_v.txnCount(0), K_v, ERROR, "nothing sent on bus A");
                -- A word of the model on bus A during a suppressed transmission on bus A is no own word
                X_v         := TbEv_v.txCount;
                M_v         := TbEv_v.rxCount(0);
                W_v         := tbWord('1', x"5A5A");
                W_v.StartAt := now + 10 us;
                TbBus_v.txPush(0, W_v);
                makeWords(3, 13);
                txSend(Words_v(0 to 2), 0, TV_v, E1_v);
                waitModel(0);
                waitTxDone(X_v + 1, 40 us);
                check_value(TbEv_v.txGet(X_v).Supp, '1', ERROR, "suppressed transmission of three words");
                checkRx(0, M_v, '1', x"5A5A", RxErrNone_c, "word during a suppressed transmission");
                check_value(TbEv_v.rxGet(0, M_v).Own, '0', ERROR, "word during a suppressed transmission: not own");
                Words_v(0)  := (Sync => '1',
                                Data => x"1111");
                X_v         := TbEv_v.txCount - 1;
                M_v         := TbBus_v.rxCount(1);
                txSend(Words_v(0 to 0), 1, TV_v, E1_v);
                waitTxDone(X_v + 2, 40 us);
                wait for 1 us;
                check_value(TbEv_v.txGet(X_v + 1).Supp, '0', ERROR, "bus B transmits");
                check_value(TbBus_v.rxCount(1), M_v + 1, ERROR, "word on bus B");
                -- Shutdown during a transmission: the bus goes idle at once; the override during the rest of the
                -- transmission does not resume it. Tx_Suppressed as a level (CD-IF-03): '1' without a transmission,
                -- '0' while bus B is driven, '1' from the cycle of the shutdown to the end, Tx_Done included
                X_v     := TbEv_v.txCount;
                K_v     := TbBus_v.txnCount(1);
                clk(1);
                check_value(TbTxSupp, '1', ERROR, "no transmission: Tx_Suppressed '1'");
                txSend(Words_v(0 to 0), 1, TV_v, E1_v);
                checkSupp(E1_v + 5 us, '0', "bus B driven");
                wait until rising_edge(TbClk) and now >= E1_v + 5 us;
                TbSdSet <= "10";
                wait until rising_edge(TbClk);
                TbSdSet <= "00";
                wait until rising_edge(TbClk);
                check_value(TbTxSupp, '1', ERROR, "Tx_Suppressed in the cycle after the shutdown");
                wait for Period_c / 4;
                check_value(TbBusTxInh(1), '1', ERROR, "bus B off after the shutdown");
                pulse(TbSdClr, "10");
                N_v     := 0;

                loop
                    wait until rising_edge(TbClk);
                    if TbTxSupp /= '1' then
                        N_v := N_v + 1;
                    end if;
                    exit when TbTxDone = '1' or now > E1_v + 40 us;
                end loop;

                check_value(N_v, 0, ERROR, "clock edges with Tx_Suppressed '0' from the shutdown to Tx_Done");
                checkSupp(now + 2 us, '1', "after the cut transmission");
                waitTxDone(X_v + 1, 40 us);
                wait for 1 us;
                check_value(TbEv_v.txGet(X_v).Supp, '1', ERROR, "transmission cut by the shutdown");
                check_value(TbBus_v.txnCount(1) - K_v, 1, ERROR, "no transmission after the override");
                pulse(TbSdClr, "11");
                clk(2);
                check_value(TbStatShut, "00", ERROR, "override of both shutdowns");
                M_v := TbBus_v.rxCount(0);
                txSend(Words_v(0 to 0), 0, TV_v, E1_v);
                wait for 25 us;
                check_value(TbBus_v.rxCount(0), M_v + 1, ERROR, "bus A transmits again");
                -- The reset clears the shutdowns
                pulse(TbSdSet, "11");
                clk(2);
                check_value(TbStatShut, "11", ERROR, "both shut down");
                TbRst <= '1';
                clk(3);
                TbRst <= '0';
                clk(2);
                check_value(TbStatShut, "00", ERROR, "reset clears the shutdowns");

            elsif run("test_fail_safe") then
                log(ID_LOG_HDR, "TC-CD-16 fail-safe timer");
                doReset;
                makeWords(33, 1);
                X_v := TbEv_v.txCount;
                K_v := TbBus_v.txnCount(0);
                txSend(Words_v(0 to 32), 0, TV_v, E1_v);
                waitTxDone(X_v + 1, 100 us);
                wait for 1 us;
                check_value(TbEv_v.txGet(X_v).Supp, '0', ERROR, "33 words not cut");
                check_value(TbBus_v.txnGet(0, K_v).Words, 33, ERROR, "33 words sent");
                check_value(TbStatFs, "00", ERROR, "no fail-safe state after 660 us");

                -- Two transmissions of 33 words with a pause between them: one idle cycle (back to back) and 1.5 us
                -- count as one transmission, cut after 700 us of transmission; after 4.0 us (the transmissions of a
                -- terminal are at least 4 us apart) the timer restarts. Before each pair a pause of 10 us
                for p in Pause_c'range loop
                    wait for 10 us;
                    makeWords(33, 4 + p);
                    X_v  := TbEv_v.txCount;
                    K_v  := TbBus_v.txnCount(0);
                    txSend(Words_v(0 to 32), 0, TV_v, E1_v);
                    TS_v := TV_v + TxLat_c * Period_c;
                    if Pause_c(p) > 0 ns then
                        -- The next txSend presents the word at the edge at which its sync starts Pause_c(p) after the
                        -- end of the first transmission
                        wait for TS_v + 33 * Word_c + Pause_c(p) - TxLat_c * Period_c - Period_c / 2 - now;
                    end if;
                    txSend(Words_v(0 to 32), 0, TV_v, E1_v);
                    waitTxDone(X_v + 2, 700 us);
                    wait for 1 us;
                    check_value(TbBus_v.txnCount(0) - K_v, 2, ERROR, "two transmissions, pause " & to_string(p));
                    Dt_v  := TbBus_v.txnGet(0, K_v + 1).TStart - TbBus_v.txnGet(0, K_v).TEnd;
                    check_value(Dt_v = Pause_c(p) or (Pause_c(p) = 0 ns and Dt_v <= 2 * Period_c), ERROR,
                                "stimulus: pause " & to_string(Dt_v));
                    Txn_v := TbBus_v.txnGet(0, K_v + 1);
                    check_value(TbEv_v.txGet(X_v).Supp, '0', ERROR, "first transmission not cut");
                    if Pause_c(p) < 2 us then
                        check_value(Txn_v.TEnd - TS_v - Dt_v >= 700 us and
                                    Txn_v.TEnd - TS_v - Dt_v <= 700 us + 2 * Period_c, ERROR,
                                    "cut after 700 us of transmission: " & to_string(Txn_v.TEnd - TS_v - Dt_v));
                        check_value(TbStatFs, "01", ERROR, "fail-safe state of bus A, pause " & to_string(Dt_v));
                        check_value(TbEv_v.txGet(X_v + 1).Supp, '1', ERROR, "second transmission cut");
                        pulse(TbFsClr, "01");
                        clk(2);
                        check_value(TbStatFs, "00", ERROR, "bus A released");
                    else
                        check_value(TbStatFs, "00", ERROR, "no fail-safe state, pause " & to_string(Dt_v));
                        check_value(TbEv_v.txGet(X_v + 1).Supp, '0', ERROR, "second transmission not cut");
                        check_value(Txn_v.Words, 33, ERROR, "second transmission complete");
                    end if;
                end loop;

                -- 40 words on bus B: cut 700 us after the start
                makeWords(40, 2);
                X_v   := TbEv_v.txCount;
                K_v   := TbBus_v.txnCount(1);
                txSend(Words_v(0 to 39), 1, TV_v, E1_v);
                waitTxDone(X_v + 1, 100 us);
                Txn_v := TbBus_v.txnGet(1, K_v);
                check_value(Txn_v.TEnd - Txn_v.TStart >= 700 us and Txn_v.TEnd - Txn_v.TStart <= 700 us + 2 * Period_c,
                            ERROR, "transmission cut 700 us after its start: " & to_string(Txn_v.TEnd - Txn_v.TStart));
                check_value(TbStatFs, "10", ERROR, "fail-safe state of bus B");
                check_value(TbEv_v.txGet(X_v).Supp, '1', ERROR, "outputs idle after the cut");
                -- Bus A unaffected, bus B suppressed
                M_v        := TbBus_v.rxCount(0);
                Words_v(0) := (Sync => '1',
                               Data => x"4444");
                txSend(Words_v(0 to 0), 0, TV_v, E1_v);
                wait for 25 us;
                check_value(TbBus_v.rxCount(0), M_v + 1, ERROR, "bus A transmits");
                X_v        := TbEv_v.txCount;
                K_v        := TbBus_v.txnCount(1);
                txSend(Words_v(0 to 0), 1, TV_v, E1_v);
                waitTxDone(X_v + 1, 40 us);
                check_value(TbEv_v.txGet(X_v).Supp, '1', ERROR, "bus B suppressed");
                check_value(TbBus_v.txnCount(1), K_v, ERROR, "nothing sent on bus B");
                pulse(TbFsClr, "01");
                clk(2);
                check_value(TbStatFs, "10", ERROR, "release of bus A does not release bus B");
                pulse(TbFsClr, "10");
                clk(2);
                check_value(TbStatFs, "00", ERROR, "valid command on bus B releases it");
                M_v        := TbBus_v.rxCount(1);
                txSend(Words_v(0 to 0), 1, TV_v, E1_v);
                wait for 25 us;
                check_value(TbBus_v.rxCount(1), M_v + 1, ERROR, "bus B transmits again");
                -- A release during the rest of a cut transmission does not resume it
                makeWords(40, 5);
                X_v := TbEv_v.txCount;
                K_v := TbBus_v.txnCount(1);
                txSend(Words_v(0 to 39), 1, TV_v, E1_v);
                check_value(TbStatFs, "10", ERROR, "fail-safe state of bus B in its last word");
                pulse(TbFsClr, "10");
                waitTxDone(X_v + 1, 40 us);
                wait for 1 us;
                check_value(TbBus_v.txnCount(1) - K_v, 1, ERROR, "no transmission after the release");
                check_value(TbEv_v.txGet(X_v).Supp, '1', ERROR, "cut transmission suppressed");
                -- The reset clears the fail-safe state
                makeWords(40, 3);
                txSend(Words_v(0 to 39), 0, TV_v, E1_v);
                wait for 40 us;
                check_value(TbStatFs, "01", ERROR, "fail-safe state of bus A");
                TbRst <= '1';
                clk(3);
                TbRst <= '0';
                clk(2);
                check_value(TbStatFs, "00", ERROR, "reset clears the fail-safe state");

            elsif run("test_own_words") then
                log(ID_LOG_HDR, "TC-CD-17 own words and the minimum gap");
                doReset;

                for d in 0 to 1 loop
                    TbBus_v.setEcho(0, true, Echo_c(d));
                    M_v := TbEv_v.rxCount(0);
                    makeWords(3, 4 + d);
                    X_v := TbEv_v.txCount;
                    txSend(Words_v(0 to 2), 0, TV_v, E1_v);
                    waitTxDone(X_v + 1, 80 us);
                    wait for 5 us;
                    check_value(TbEv_v.rxCount(0) - M_v, 3, ERROR, "three echoed words");

                    for i in 0 to 2 loop
                        checkRx(0, M_v + i, Words_v(i).Sync, Words_v(i).Data, RxErrNone_c, "echo");
                        check_value(TbEv_v.rxGet(0, M_v + i).Own, '1', ERROR, "echo is an own word");
                    end loop;

                end loop;

                -- A command at the minimum gap after the own transmission is no own word
                M_v         := TbEv_v.rxCount(0);
                makeWords(2, 6);
                txSend(Words_v(0 to 1), 0, TV_v, E1_v);
                TS_v        := TV_v + TxLat_c * Period_c;
                W_v         := tbWord('1', x"C0DE");
                W_v.StartAt := TS_v + Word_c + 19.5 us + 4.0 us - 1.5 us;
                TbBus_v.txPush(0, W_v);
                waitModel(0);
                check_value(TbEv_v.rxCount(0) - M_v, 3, ERROR, "two echoed words and the command");
                checkRx(0, M_v + 2, '1', x"C0DE", RxErrNone_c, "command at the minimum gap");
                check_value(TbEv_v.rxGet(0, M_v + 2).Own, '0', ERROR, "command at the minimum gap: not an own word");
                Dt_v        := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 1).TMidSync - (TS_v + Word_c + 19.5 us);
                check_value(Dt_v, 4.0 us, ERROR, "stimulus at the minimum gap");
                -- A word on bus B during a transmission on bus A
                W_v         := tbWord('0', x"0B0B");
                W_v.StartAt := now + 10 us;
                TbBus_v.txPush(1, W_v);
                makeWords(3, 7);
                txSend(Words_v(0 to 2), 0, TV_v, E1_v);
                waitModel(1);
                checkRx(1, 0, '0', x"0B0B", RxErrNone_c, "word on bus B");
                check_value(TbEv_v.rxGet(1, 0).Own, '0', ERROR, "word on the other bus: not an own word");
                TbBus_v.setEcho(0, false, 400 ns);
                wait for 50 us;

                -- End of the window, with the echo off: a model word whose mid-sync crossing lies 0.6 us after the end
                -- of the transmission is an own word (loopDelayMax 1.0 us), one 1.4 us after it is not
                for k in OwnOff_c'range loop
                    M_v         := TbEv_v.rxCount(0);
                    makeWords(1, 8 + k);
                    txSend(Words_v(0 to 0), 0, TV_v, E1_v);
                    TS_v        := TV_v + TxLat_c * Period_c + Word_c;
                    W_v         := tbWord('1', x"0E0E");
                    W_v.StartAt := TS_v + OwnOff_c(k) - 1.5 us;
                    TbBus_v.txPush(0, W_v);
                    waitModel(0);
                    check_value(TbEv_v.rxCount(0) - M_v, 1, ERROR, "one word after the transmission");
                    checkRx(0, M_v, '1', x"0E0E", RxErrNone_c, "word after the transmission");
                    S_v         := '1' when k = 0 else '0';
                    check_value(TbEv_v.rxGet(0, M_v).Own, S_v, ERROR,
                                "own flag of a word " & to_string(OwnOff_c(k)) & " after the transmission");
                    Dt_v        := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 1).TMidSync -
                                   TbBus_v.txnGet(0, TbBus_v.txnCount(0) - 1).TEnd;
                    check_value(Dt_v, OwnOff_c(k), ERROR, "stimulus after the end of the transmission");
                end loop;

            elsif run("test_monitor") then
                log(ID_LOG_HDR, "TC-CD-18 transmission monitor");
                doReset;
                TbCfgMonEn <= '1';
                TbBus_v.setEcho(0, true, 400 ns);
                makeWords(33, 8);
                X_v        := TbEv_v.txCount;
                txSend(Words_v(0 to 32), 0, TV_v, E1_v);
                waitTxDone(X_v + 1, 100 us);
                wait for 10 us;
                check_value(TbEv_v.monCount(0), 0, ERROR, "no loopback error with a correct echo");

                for m in 0 to 1 loop
                    TbCfgMonEn <= '1' when m = 0 else '0';

                    for f in EchoFlt_c'range loop
                        TbBus_v.setEchoFault(0, EchoFlt_c(f), EchoWord_c(f), 3);
                        M_v := TbEv_v.monCount(0);
                        makeWords(10, 9 + f);
                        X_v := TbEv_v.txCount;
                        txSend(Words_v(0 to 9), 0, TV_v, E1_v);
                        waitTxDone(X_v + 1, 100 us);
                        wait for 10 us;
                        if m = 0 then
                            check_value(TbEv_v.monCount(0) - M_v, 1, ERROR, "one loopback error for fault " &
                                                                          to_string(f));
                            if EchoFlt_c(f) = TbEchoDrop then
                                TS_v := TV_v + TxLat_c * Period_c + 8 * Word_c + 4 us;
                                Dt_v := TbEv_v.monGet(0, M_v) - TS_v;
                                check_value(Dt_v >= -2 * Period_c and Dt_v <= 3 * Period_c, ERROR,
                                            "missing echo reported 4 us after the end of the word");
                            end if;
                        else
                            check_value(TbEv_v.monCount(0), M_v, ERROR, "no loopback error while disabled");
                        end if;
                    end loop;

                end loop;

                TbCfgMonEn <= '1';
                -- A word of another source while the monitor waits for the own word (the echo off): no own word, the
                -- loopback error at the deadline. The other word starts 0.2 us after the transmission, its mid-sync
                -- crossing lies outside the own-transmission window, its sync error is reported within the deadline
                TbBus_v.setEcho(0, false, 400 ns);
                M_v         := TbEv_v.monCount(0);
                N_v         := TbEv_v.rxCount(0);
                X_v         := TbEv_v.txCount;
                Words_v(0)  := (Sync => '1',
                                Data => x"4B4B");
                txSend(Words_v(0 to 0), 0, TV_v, E1_v);
                TS_v        := TV_v + TxLat_c * Period_c + Word_c;
                W_v         := faultWord('1', x"0000", 0 ns, TbFaultSyncHalf, 0, 0.5 us);
                W_v.StartAt := TS_v + 0.2 us;
                TbBus_v.txPush(0, W_v);
                waitTxDone(X_v + 1, 40 us);
                waitModel(0);
                wait for 10 us;
                check_value(TbEv_v.rxCount(0) - N_v, 1, ERROR, "one word event of the other source");
                if TbEv_v.rxCount(0) > N_v then
                    Ev_v := TbEv_v.rxGet(0, N_v);
                    check_value(Ev_v.Err, RxErrSync_c, ERROR, "word of the other source: sync error");
                    check_value(Ev_v.Own, '0', ERROR, "word of the other source: not own");
                    check_value(Ev_v.T < TS_v + 4 us, ERROR, "word of the other source within the deadline");
                end if;
                check_value(TbEv_v.monCount(0) - M_v, 1, ERROR, "one loopback error with the other word");
                if TbEv_v.monCount(0) > M_v then
                    Dt_v := TbEv_v.monGet(0, M_v) - (TS_v + 4 us);
                    check_value(Dt_v >= -2 * Period_c and Dt_v <= 3 * Period_c, ERROR,
                                "missing own word reported at the deadline, not at the other word");
                end if;
                TbBus_v.setEcho(0, true, 400 ns);
                -- Suppressed words and a cut word give no loopback error
                M_v        := TbEv_v.monCount(0);
                pulse(TbSdSet, "01");
                Words_v(0) := (Sync => '1',
                               Data => x"5555");
                txSend(Words_v(0 to 0), 0, TV_v, E1_v);
                wait for 30 us;
                pulse(TbSdClr, "01");
                makeWords(3, 12);
                wait until rising_edge(TbClk);
                TbTxBus    <= '0';
                TbTxValid  <= '1';
                TbTxSync   <= Words_v(0).Sync;
                TbTxData   <= Words_v(0).Data;
                TbTxLast   <= '1';
                o1553WaitHighAtEdge(TbClk, TbTxReady, 40 us, "word accepted");
                TbTxValid  <= '0';
                abortAt(now + 7 us);
                wait for 30 us;
                check_value(TbEv_v.monCount(0), M_v, ERROR, "no loopback error for suppressed and cut words");
                TbBus_v.setEcho(0, false, 400 ns);

            elsif run("test_line_activity") then
                log(ID_LOG_HDR, "TC-CD-20 line activity");
                doReset;
                check_value(TbRxActive, "00", ERROR, "no activity after the reset");
                -- A single word: activity from its start to its end
                K_v         := TbEv_v.actCount(0);
                W_v         := tbWord('1', x"1234");
                W_v.StartAt := now + 5 us;
                TbBus_v.txPush(0, W_v);
                waitModel(0);
                L1_v        := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 1);
                checkAct(0, K_v, L1_v.TStart, L1_v.TEnd, "single word");
                check_value(TbEv_v.actCount(0) - K_v, 2, ERROR, "edges of Rx_Active");
                -- Two contiguous words with zero windows of 200 ns: one period of activity (the threshold delays the
                -- start and advances the end by half a window)
                TbBus_v.setZeroWindow(0, 200 ns);
                K_v  := TbEv_v.actCount(0);
                TbBus_v.txPush(0, tbWord('0', x"5555", 10 us));
                TbBus_v.txPush(0, tbWord('1', x"AAAA"));
                waitModel(0);
                L1_v := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 2);
                L2_v := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 1);
                checkAct(0, K_v, L1_v.TStart + 100 ns, L2_v.TEnd - 100 ns, "contiguous words with zero windows");
                check_value(TbEv_v.actCount(0) - K_v, 2, ERROR, "edges of Rx_Active");
                TbBus_v.setZeroWindow(0, 0 ns);
                -- A zero gap of 0.3 us keeps the line active; one of 0.5 us ends the activity
                K_v  := TbEv_v.actCount(0);
                TbBus_v.txPush(0, tbWord('1', x"1111", 10 us));
                TbBus_v.txPush(0, tbWord('1', x"2222", 0.3 us));
                waitModel(0);
                L1_v := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 2);
                L2_v := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 1);
                checkAct(0, K_v, L1_v.TStart, L2_v.TEnd, "zero gap of 0.3 us");
                check_value(TbEv_v.actCount(0) - K_v, 2, ERROR, "edges of Rx_Active");
                K_v  := TbEv_v.actCount(0);
                TbBus_v.txPush(0, tbWord('1', x"3333", 10 us));
                TbBus_v.txPush(0, tbWord('1', x"4444", 0.5 us));
                waitModel(0);
                L1_v := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 2);
                L2_v := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 1);
                checkAct(0, K_v, L1_v.TStart, L1_v.TEnd, "first word before a zero gap of 0.5 us");
                checkAct(0, K_v + 2, L2_v.TStart, L2_v.TEnd, "second word after a zero gap of 0.5 us");
                check_value(TbEv_v.actCount(0) - K_v, 4, ERROR, "edges of Rx_Active");
                -- Manchester bits without a sync are activity without a word
                K_v  := TbEv_v.actCount(0);
                M_v  := TbEv_v.rxCount(0);
                TbBus_v.txPush(0, faultWord('1', x"0F0F", 10 us, TbFaultNoSync, 0, 0 ns));
                waitModel(0);
                L1_v := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 1);
                checkAct(0, K_v, L1_v.TStart, L1_v.TEnd, "bits without a sync");
                check_value(TbEv_v.actCount(0) - K_v, 2, ERROR, "edges of Rx_Active");
                check_value(TbEv_v.rxCount(0), M_v, ERROR, "no word event for bits without a sync");
                -- A pulse of 49 ns on the idle line is no activity; one of 50 ns plus two clock periods is
                K_v             := TbEv_v.actCount(0);
                W_v             := faultWord('0', x"0000", 0 ns, TbFaultNoWord, 0, 5 us);
                W_v.StartAt     := now + 5 us;
                W_v.GlitchAt    := 1 us;
                W_v.GlitchLen   := 49 ns;
                W_v.GlitchLevel := 1;
                TbBus_v.txPush(0, W_v);
                waitModel(0);
                check_value(TbEv_v.actCount(0), K_v, ERROR, "no activity for a pulse of 49 ns");
                TS_v            := now + 5 us;
                W_v.StartAt     := TS_v;
                W_v.GlitchLen   := 50 ns + 2 * Period_c;
                TbBus_v.txPush(0, W_v);
                waitModel(0);
                checkAct(0, K_v, TS_v + 1 us, TS_v + 1 us + 50 ns + 2 * Period_c, "pulse of 50 ns plus two periods");
                check_value(TbEv_v.actCount(0) - K_v, 2, ERROR, "edges of Rx_Active");
                -- Both receiver outputs '1' (CD-DE-01): the zero state, no activity and no word; a word between two
                -- such periods is decoded as on an idle line
                K_v         := TbEv_v.actCount(0);
                M_v         := TbEv_v.rxCount(0);
                TbRxBoth    <= "01";
                wait for 5 us;
                TbRxBoth    <= "00";
                wait for 2 us;
                check_value(TbEv_v.actCount(0), K_v, ERROR, "no activity while both receiver outputs are '1'");
                check_value(TbEv_v.rxCount(0), M_v, ERROR, "no word event while both receiver outputs are '1'");
                TS_v        := now + 6 us;
                W_v         := tbWord('1', x"9C3A");
                W_v.StartAt := TS_v;
                TbBus_v.txPush(0, W_v);
                TbRxBoth    <= "01";
                wait for TS_v - 1 us - now;
                TbRxBoth    <= "00";
                wait for Word_c + 1.5 us;
                TbRxBoth    <= "01";
                wait for 5 us;
                TbRxBoth    <= "00";
                waitModel(0);
                L1_v        := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 1);
                checkAct(0, K_v, L1_v.TStart, L1_v.TEnd, "word between periods with both outputs '1'");
                check_value(TbEv_v.actCount(0) - K_v, 2, ERROR, "edges of Rx_Active");
                checkCount(0, M_v + 1, "word between periods with both outputs '1'");
                checkRx(0, M_v, '1', x"9C3A", RxErrNone_c, "word between periods with both outputs '1'");
                -- Bus B disabled during a word: no activity from then on, and none while it is disabled
                K_v         := TbEv_v.actCount(1);
                TS_v        := now + 5 us;
                W_v         := tbWord('1', x"6666");
                W_v.StartAt := TS_v;
                TbBus_v.txPush(1, W_v);
                wait for TS_v + 8 us - now;
                TbCfgBusEn  <= "01";
                TV_v        := now;
                TbBus_v.txPush(1, tbWord('1', x"7777", 30 us));
                waitModel(1);
                check_value(TbEv_v.actCount(1) - K_v, 2, ERROR, "one period of activity on the disabled bus");
                if TbEv_v.actCount(1) - K_v = 2 then
                    Dt_v := TbEv_v.actGet(1, K_v + 1) - TV_v;
                    check_value(Dt_v >= 0 ns and Dt_v <= 3 * Period_c, ERROR,
                                "activity ends when the bus is disabled: " & to_string(Dt_v));
                end if;
                TbCfgBusEn <= "11";

            elsif run("test_activity_without_word") then
                log(ID_LOG_HDR, "TC-CD-21 line activity without a word");
                doReset;
                -- Manchester bits without a sync: one event when Rx_Active falls, no word event
                K_v  := TbEv_v.actCount(0);
                N_v  := TbEv_v.noWordCount(0);
                M_v  := TbEv_v.rxCount(0);
                TbBus_v.txPush(0, faultWord('1', x"0F0F", 10 us, TbFaultNoSync, 0, 0 ns));
                waitModel(0);
                wait for 2 us;
                L1_v := TbBus_v.sentGet(0, TbBus_v.sentCount(0) - 1);
                checkAct(0, K_v, L1_v.TStart, L1_v.TEnd, "bits without a sync");
                checkNoWord(0, K_v, N_v, "bits without a sync");
                check_value(TbEv_v.rxCount(0), M_v, ERROR, "no word event for bits without a sync");

                -- Pulses of 0.5 us, 3 us, 30 us and of more than 2^16 cycles on the idle line of each bus
                for b in 0 to 1 loop

                    for p in 0 to 3 loop

                        case p is
                            when 0 => E1_v := 0.5 us;
                            when 1 => E1_v := 3 us;
                            when 2 => E1_v := 30 us;
                            when others => E1_v := (2 ** 16 + 1000) * Period_c;
                        end case;

                        K_v             := TbEv_v.actCount(b);
                        N_v             := TbEv_v.noWordCount(b);
                        TS_v            := now + 5 us;
                        W_v             := faultWord('0', x"0000", 0 ns, TbFaultNoWord, 0, E1_v + 5 us);
                        W_v.StartAt     := TS_v;
                        W_v.GlitchAt    := 1 us;
                        W_v.GlitchLen   := E1_v;
                        W_v.GlitchLevel := 1;
                        TbBus_v.txPush(b, W_v);
                        waitModel(b);
                        checkAct(b, K_v, TS_v + 1 us, TS_v + 1 us + E1_v,
                                 "bus " & to_string(b) & ", pulse of " & to_string(E1_v));
                        checkNoWord(b, K_v, N_v, "bus " & to_string(b) & ", pulse of " & to_string(E1_v));
                    end loop;

                end loop;

                N_v := TbEv_v.noWordCount(0);
                check_value(TbEv_v.noWordGet(0, N_v - 1).Len, 2 ** 16 - 1, ERROR, "count saturated at all ones");

                -- A valid word, a word with a sync error and a word with a parity error: word events, no such event
                N_v := TbEv_v.noWordCount(0);
                M_v := TbEv_v.rxCount(0);
                TbBus_v.txPush(0, tbWord('1', x"1234", 10 us));
                TbBus_v.txPush(0, faultWord('1', x"3C3C", 10 us, TbFaultSyncHalf, 0, 0.5 us));
                TbBus_v.txPush(0, faultWord('0', x"A5A5", 10 us, TbFaultParity, 0, 0 ns));
                waitModel(0);
                wait for 5 us;
                check_value(TbEv_v.rxCount(0), M_v + 3, ERROR, "three word events");
                check_value(TbEv_v.noWordCount(0), N_v, ERROR,
                            "no event for a valid word, a sync error and a parity error");

                -- A pulse of 49 ns: no activity, no event
                K_v             := TbEv_v.actCount(0);
                W_v             := faultWord('0', x"0000", 0 ns, TbFaultNoWord, 0, 5 us);
                W_v.StartAt     := now + 5 us;
                W_v.GlitchAt    := 1 us;
                W_v.GlitchLen   := 49 ns;
                W_v.GlitchLevel := 1;
                TbBus_v.txPush(0, W_v);
                waitModel(0);
                check_value(TbEv_v.actCount(0), K_v, ERROR, "no activity for a pulse of 49 ns");
                check_value(TbEv_v.noWordCount(0), N_v, ERROR, "no event for a pulse of 49 ns");

                -- Bus B disabled during a pulse of 30 us and enabled after it: no event
                X_v             := TbEv_v.noWordCount(1);
                TS_v            := now + 5 us;
                W_v             := faultWord('0', x"0000", 0 ns, TbFaultNoWord, 0, 35 us);
                W_v.StartAt     := TS_v;
                W_v.GlitchAt    := 1 us;
                W_v.GlitchLen   := 30 us;
                W_v.GlitchLevel := 1;
                TbBus_v.txPush(1, W_v);
                wait for TS_v + 10 us - now;
                TbCfgBusEn      <= "01";
                waitModel(1);
                wait for 5 us;
                TbCfgBusEn      <= "11";
                wait for 5 us;
                check_value(TbEv_v.noWordCount(1), X_v, ERROR, "no event when the bus is disabled during the activity");

                -- Pulses on both buses at once: one event per bus
                K_v             := TbEv_v.actCount(0);
                R_v             := TbEv_v.actCount(1);
                N_v             := TbEv_v.noWordCount(0);
                X_v             := TbEv_v.noWordCount(1);
                TS_v            := now + 5 us;
                W_v             := faultWord('0', x"0000", 0 ns, TbFaultNoWord, 0, 8 us);
                W_v.StartAt     := TS_v;
                W_v.GlitchAt    := 1 us;
                W_v.GlitchLen   := 3 us;
                W_v.GlitchLevel := 1;
                TbBus_v.txPush(0, W_v);
                TbBus_v.txPush(1, W_v);
                waitModel(0);
                waitModel(1);
                checkNoWord(0, K_v, N_v, "bus 0, pulses on both buses");
                checkNoWord(1, R_v, X_v, "bus 1, pulses on both buses");

            end if;
        end loop;

        o1553TestEnd(runner);
        wait;
    end process;

end architecture;
