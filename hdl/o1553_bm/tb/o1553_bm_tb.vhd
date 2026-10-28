---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Testbench of o1553_bm: the test cases TC-BM-01 to TC-BM-16 of the verification plan. The bus model
-- of tb/ sends the words; the expected records come from the words sent and the record formats of the
-- architecture, not from the RTL.
--
-- Documentation: hdl/o1553_bm/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library uvvm_util;
    context uvvm_util.uvvm_util_context;

library vunit_lib;
    context vunit_lib.vunit_context;

library work;
    use work.o1553_codec_pkg.all;
    use work.o1553_tb_pkg.all;
    use work.o1553_tb_bus_pkg.all;
    use work.o1553_tb_bus_var_pkg.all;
    use work.o1553_bm_tb_pkg.all;
    use work.o1553_bm_tb_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_bm_tb is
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
architecture sim of o1553_bm_tb is

    constant Period_c : time     := 1 sec / ClkFreqHz_g;
    -- Latencies of the codec architecture, computed from the generics: half bit H, glitch filter F,
    -- rxLatency = S + F + 3H + 1
    constant H_c      : positive := ClkFreqHz_g / 2_000_000;
    constant F_c      : positive := (50 * (ClkFreqHz_g / 1_000_000) + 999) / 1000 + 1;
    constant RxLat_c  : positive := SyncStages_g + F_c + 3 * H_c + 1;
    constant Mhz_c    : positive := ClkFreqHz_g / 1_000_000;
    -- Response window of 18.0 us in clock cycles (the reset value of BC_TIMEOUT)
    constant Tout18_c : positive := 36 * H_c;

    -- Expected record (architecture section 4)
    type DataArr_t is array (natural range <>) of std_logic_vector(15 downto 0);

    type ExpRec_t is record
        Kind    : natural;                        -- 0 message, 1 word, 2 activity
        BusIdx  : natural;
        Flags   : std_logic_vector(15 downto 0);
        ErrCls  : std_logic_vector(2 downto 0);
        ErrPos  : natural;
        Cw1     : std_logic_vector(15 downto 0);
        Cw2     : std_logic_vector(15 downto 0);
        St1     : std_logic_vector(15 downto 0);
        St2     : std_logic_vector(15 downto 0);
        N       : natural;
        Data    : DataArr_t(0 to 31);
        TtIdx   : integer;                        -- sent-log index of the word of the time tag, -1: not checked
        Rt1Idx  : integer;                        -- sent-log indexes of status 1 and the word before it, -1: none
        Rt1Prev : integer;
        Rt2Idx  : integer;
        Rt2Prev : integer;
        Info    : std_logic_vector(15 downto 0);  -- word 0 of a word or activity record
        Word    : std_logic_vector(15 downto 0);  -- the word of a word record
        GapPrev : integer;                        -- word record: sent-log index of the valid word before, -1: none
        DurMin  : natural;                        -- activity record: duration bounds in cycles
        DurMax  : natural;
    end record;

    constant ExpInit_c : ExpRec_t := (Kind => 0, BusIdx => 0, Flags => x"0000", ErrCls => "000", ErrPos => 0,
                                      Cw1 => x"0000", Cw2 => x"0000", St1 => x"0000", St2 => x"0000", N => 0,
                                      Data => (others => x"0000"), TtIdx => -1, Rt1Idx => -1, Rt1Prev => -1,
                                      Rt2Idx => -1, Rt2Prev => -1, Info => x"0000", Word => x"0000",
                                      GapPrev => -1, DurMin => 0, DurMax => 0);

    -- Flag positions (architecture section 4.6)
    constant FlBcst_c       : natural := 0;
    constant FlRtRt_c       : natural := 1;
    constant FlNoResp1_c    : natural := 2;
    constant FlNoResp2_c    : natural := 3;
    constant FlStAddr1_c    : natural := 4;
    constant FlStAddr2_c    : natural := 5;
    constant FlCntLow_c     : natural := 6;
    constant FlCntHigh_c    : natural := 7;
    constant FlInvalid_c    : natural := 8;
    constant FlSync_c       : natural := 9;
    constant FlGap_c        : natural := 10;
    constant FlSuperseded_c : natural := 11;
    constant FlOwn_c        : natural := 12;
    constant FlFilterErr_c  : natural := 13;
    constant FlBufErr_c     : natural := 14;

    -- Command word: RT address, T/R bit, subaddress, word count or mode code
    function cmd (
        rt : natural;
        tr : natural;
        sa : natural;
        wc : natural) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(rt, 5)) & std_logic_vector(to_unsigned(tr, 1)) &
               std_logic_vector(to_unsigned(sa, 5)) & std_logic_vector(to_unsigned(wc mod 32, 5));
    end function;

    -- Status word of an RT with chosen bits 10 to 0
    function stat (
        rt   : natural;
        bits : std_logic_vector(10 downto 0) := (others => '0')) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(rt, 5)) & bits;
    end function;

begin

    i_th : entity work.o1553_bm_th
        generic map (
            ClkFreqHz_g  => ClkFreqHz_g,
            SyncStages_g => SyncStages_g,
            MemLatency_g => MemLatency_g
        );

    -- Every test ends within 100 ms of simulated time
    test_runner_watchdog(runner, 100 ms);

    p_main : process is

        type ExpArr_t is array (0 to 7) of ExpRec_t;

        type NatArr_t is array (natural range <>) of natural;

        constant Counts_c : NatArr_t(0 to 3) := (1, 2, 31, 32);

        variable Ea_v       : ExpArr_t;
        variable RingBase_v : natural := 16#0300#;
        variable RingSize_v : natural := 1280;
        variable FiltBase_v : natural := 16#0200#;
        variable RdPos_v    : natural := 0;
        variable SeqExp_v   : natural := 0;
        variable DataCnt_v  : natural := 0;
        variable E_v        : ExpRec_t;
        variable E2_v       : ExpRec_t;
        variable K_v        : natural;
        variable N_v        : natural;
        variable T_v        : time;

        procedure clk (n : natural) is
        begin
            for i in 1 to n loop
                wait until rising_edge(TbClk);
            end loop;
        end procedure;

        -- Until the bus model of bus b has sent every word of its queue
        procedure waitModel (b : natural) is
            variable T_v : time;
        begin
            T_v := now;

            while (TbBus_v.txCount(b) > 0 or not TbBus_v.isIdle(b)) and now - T_v < 20 ms loop
                wait for 1 us;
            end loop;

            check_value(TbBus_v.txCount(b) = 0 and TbBus_v.isIdle(b), ERROR, "bus model " & to_string(b) & " idle");
        end procedure;

        procedure doReset is
        begin
            TbRst         <= '1';
            TbCfgEn       <= '0';
            TbCfgFilter   <= '0';
            TbCfgOutside  <= '1';
            TbCfgActivity <= '1';
            TbCfgTimeout  <= std_logic_vector(to_unsigned(Tout18_c, 16));
            TbCfgRdIdx    <= (others => '0');
            TbCfgIrqLevel <= (others => '1');
            TbCmdLostClr  <= '0';
            TbBcActive    <= '0';
            TbMemInitDone <= '1';
            TbErrFlip     <= (others => '0');
            TbErrValid    <= "00";
            TbCfgBusEn    <= "11";
            TbTxValid     <= '0';
            clk(5);
            TbBus_v.clear;
            TbEv_v.clear;
            TbMem_v.clear(ClkFreqHz_g / 1_000_000 + SyncStages_g);
            -- Every method of the protected types is called once (GHDL 6.0.0 elaboration order fault otherwise)
            TbMem_v.setWait(TbWaitRandom);
            TbMem_v.setErr(0, TbMemOk);
            TbMem_v.hostWrite(0, TbMem_v.hostRead(0));
            T_v           := TbEv_v.get(TbEvRecord, 0);
            TbRst         <= '0';
            clk(5);
        end procedure;

        -- Activation with a ring and a filter table; the bench reads the ring from its start
        procedure enable (
            base : natural;
            size : natural;
            filt : natural) is
        begin
            RingBase_v    := base;
            RingSize_v    := size;
            FiltBase_v    := filt;
            RdPos_v       := 0;
            SeqExp_v      := 0;
            TbMem_v.setRegions(base, size, filt);
            TbCfgRingBase <= std_logic_vector(to_unsigned(base, 13));
            TbCfgRingSize <= std_logic_vector(to_unsigned(size, 14));
            TbCfgFiltBase <= std_logic_vector(to_unsigned(filt, 13));
            TbCfgRdIdx    <= (others => '0');
            TbCfgEn       <= '1';
            clk(3);
            check_value(TbStatActive, '1', ERROR, "BM active");
        end procedure;

        -- Word of the bus model; gap from the end of the word before (0: contiguous)
        procedure word (
            b    : natural;
            sync : std_logic;
            data : std_logic_vector(15 downto 0);
            gap  : time) is
        begin
            TbBus_v.txPush(b, tbWord(sync, data, gap));
        end procedure;

        -- Data word of the n-th data word of the test: depends on the bus, the message and the position
        impure function nextData (b : natural) return std_logic_vector is
        begin
            DataCnt_v := DataCnt_v + 1;
            return std_logic_vector(to_unsigned((b * 32768 + DataCnt_v * 613 + 77) mod 65536, 16));
        end function;

        -- A message of any format on bus b, as MIL 4.3.3.6 defines it: command word 1, command word 2 (cw2 /= 0),
        -- nBc data words of the BC, status word 1 after rt1 (0 ns: none), nRt data words of the RT, status word 2
        -- after rt2 (0 ns: none). gap: before command word 1. The expected record of a correct message
        procedure message (
            b      : natural;
            gap    : time;
            cw1    : std_logic_vector(15 downto 0);
            cw2    : std_logic_vector(15 downto 0);
            nBc    : natural;
            rt1    : time;
            st1    : std_logic_vector(15 downto 0);
            nRt    : natural;
            rt2    : time;
            st2    : std_logic_vector(15 downto 0);
            variable e : out ExpRec_t) is
            variable I_v : natural;
            variable D_v : std_logic_vector(15 downto 0);
        begin
            e                := ExpInit_c;
            e.BusIdx            := b;
            e.Cw1            := cw1;
            e.Cw2            := cw2;
            e.Flags(FlBcst_c) := '1' when cw1(15 downto 11) = "11111" else '0';
            e.Flags(FlRtRt_c) := '1' when cw2 /= x"0000" else '0';
            I_v              := TbBus_v.sentCount(b) + TbBus_v.txCount(b);
            e.TtIdx          := I_v;
            word(b, '1', cw1, gap);
            I_v              := I_v + 1;
            if cw2 /= x"0000" then
                word(b, '1', cw2, 0 ns);
                I_v := I_v + 1;
            end if;

            for k in 1 to nBc loop
                D_v          := nextData(b);
                e.Data(e.N)  := D_v;
                e.N          := e.N + 1;
                word(b, '0', D_v, 0 ns);
                I_v          := I_v + 1;
            end loop;

            if rt1 > 0 ns then
                word(b, '1', st1, rt1 - 2 us);
                e.St1     := st1;
                e.Rt1Prev := I_v - 1;
                e.Rt1Idx  := I_v;
                I_v       := I_v + 1;

                for k in 1 to nRt loop
                    D_v         := nextData(b);
                    e.Data(e.N) := D_v;
                    e.N         := e.N + 1;
                    word(b, '0', D_v, 0 ns);
                    I_v         := I_v + 1;
                end loop;

                if rt2 > 0 ns then
                    word(b, '1', st2, rt2 - 2 us);
                    e.St2     := st2;
                    e.Rt2Prev := I_v - 1;
                    e.Rt2Idx  := I_v;
                end if;
            end if;
        end procedure;

        -- Response time of a status word from the words sent, in cycles
        impure function respCycles (
            b    : natural;
            idx  : natural;
            prev : natural) return integer is
        begin
            return (TbBus_v.sentGet(b, idx).TMidSync - TbBus_v.sentGet(b, prev).TRef) / Period_c;
        end function;

        -- The next record of the ring, checked word by word against e
        procedure checkRecord (
            e   : ExpRec_t;
            msg : string) is
            variable W_v     : DataArr_t(0 to 43);
            variable L_v     : natural;
            variable Unread_v : natural;
            variable T_v     : time;
            variable Ev_v    : time;
            variable Lo_v    : integer;
            variable Hi_v    : integer;
            variable Tt_v    : integer;
            variable Rt_v    : integer;
            variable Exp_v   : integer;
        begin
            -- The record is in the ring: the write index has passed it
            T_v := now;
            loop
                Unread_v := (to_integer(unsigned(TbStatWrIdx)) - RdPos_v) mod RingSize_v;
                exit when Unread_v > 0 or now - T_v > 2 ms;
                wait until rising_edge(TbClk);
            end loop;
            check_value(Unread_v > 0, ERROR, msg & ": record in the ring");
            if Unread_v = 0 then
                return;
            end if;

            W_v(0) := TbMem_v.hostRead(RingBase_v + RdPos_v);
            if W_v(0)(15 downto 14) = "00" then
                L_v := 12 + to_integer(unsigned(W_v(0)(12 downto 7)));
            else
                L_v := 6;
            end if;
            check_value(Unread_v >= L_v, ERROR, msg & ": whole record in the ring");

            for k in 0 to L_v - 1 loop
                W_v(k) := TbMem_v.hostRead(RingBase_v + (RdPos_v + k) mod RingSize_v);
            end loop;

            check_value(to_integer(unsigned(W_v(1))), SeqExp_v mod 65536, ERROR, msg & ": sequence number");
            SeqExp_v := SeqExp_v + 1;
            if e.Kind = 0 then
                check_value(W_v(0), "00" & std_logic_vector(to_unsigned(e.BusIdx, 1)) &
                                    std_logic_vector(to_unsigned(e.N, 6)) & "0000000", ERROR,
                            msg & ": word 0 (type, bus, data words)");
                check_value(W_v(2), e.Flags, ERROR, msg & ": flags");
                if e.Flags(FlInvalid_c) = '1' then
                    check_value(W_v(3), e.ErrCls & "0000000" & std_logic_vector(to_unsigned(e.ErrPos, 6)), ERROR,
                                msg & ": error class and position");
                else
                    check_value(W_v(3), x"0000", ERROR, msg & ": no invalid word");
                end if;
                check_value(W_v(4), e.Cw1, ERROR, msg & ": command word 1");
                check_value(W_v(5), e.Cw2, ERROR, msg & ": command word 2");
                check_value(W_v(6), e.St1, ERROR, msg & ": status word 1");
                check_value(W_v(7), e.St2, ERROR, msg & ": status word 2");
                for s in 0 to 1 loop
                    Rt_v := to_integer(unsigned(W_v(8 + s)));
                    if (s = 0 and e.Rt1Idx >= 0) or (s = 1 and e.Rt2Idx >= 0) then
                        if s = 0 then
                            Exp_v := respCycles(e.BusIdx, e.Rt1Idx, e.Rt1Prev);
                        else
                            Exp_v := respCycles(e.BusIdx, e.Rt2Idx, e.Rt2Prev);
                        end if;
                        check_value(Rt_v >= Exp_v - 2 and Rt_v <= Exp_v + 2, ERROR,
                                    msg & ": response time " & to_string(s + 1) & " " & to_string(Rt_v) &
                                    " cycles, expected " & to_string(Exp_v));
                    else
                        check_value(Rt_v, 0, ERROR, msg & ": no response time " & to_string(s + 1));
                    end if;
                end loop;
                for k in 0 to e.N - 1 loop
                    check_value(W_v(12 + k), e.Data(k), ERROR, msg & ": data word " & to_string(k));
                end loop;
                Tt_v := to_integer(unsigned(std_logic_vector'(W_v(11)(14 downto 0) & W_v(10))));
            else
                check_value(W_v(0), e.Info, ERROR, msg & ": word 0 of the record");
                if e.Kind = 1 then
                    check_value(W_v(2), e.Word, ERROR, msg & ": the word");
                    if e.GapPrev >= 0 and e.TtIdx >= 0 then
                        Exp_v := (TbBus_v.sentGet(e.BusIdx, e.TtIdx).TMidSync - TbBus_v.sentGet(e.BusIdx, e.GapPrev).TRef) /
                                 Period_c;
                        Rt_v  := to_integer(unsigned(W_v(3)));
                        check_value(Rt_v >= Exp_v - 2 and Rt_v <= Exp_v + 2, ERROR,
                                    msg & ": gap " & to_string(Rt_v) & " cycles, expected " & to_string(Exp_v));
                    elsif e.GapPrev < 0 and e.TtIdx >= 0 then
                        check_value(W_v(3), x"FFFF", ERROR, msg & ": gap unknown");
                    end if;
                else
                    Rt_v := to_integer(unsigned(W_v(2)));
                    check_value(Rt_v >= e.DurMin and Rt_v <= e.DurMax, ERROR,
                                msg & ": duration " & to_string(Rt_v) & " cycles, expected " & to_string(e.DurMin) &
                                " to " & to_string(e.DurMax));
                    check_value(W_v(3), x"0000", ERROR, msg & ": word 3 zero");
                end if;
                Tt_v := to_integer(unsigned(std_logic_vector'(W_v(5)(14 downto 0) & W_v(4))));
            end if;

            -- Time tag: microseconds of the time base at the word event (rxLatency after the reference crossing)
            if e.TtIdx >= 0 then
                Ev_v := TbBus_v.sentGet(e.BusIdx, e.TtIdx).TRef + RxLat_c * Period_c;
                Lo_v := ((Ev_v - 3 * Period_c - TbT0) / Period_c) / Mhz_c;
                Hi_v := ((Ev_v + 3 * Period_c - TbT0) / Period_c) / Mhz_c;
                check_value(Tt_v >= Lo_v and Tt_v <= Hi_v, ERROR,
                            msg & ": time tag " & to_string(Tt_v) & " us, expected " & to_string(Lo_v) & " to " &
                            to_string(Hi_v));
            end if;

            RdPos_v    := (RdPos_v + L_v) mod RingSize_v;
            TbCfgRdIdx <= std_logic_vector(to_unsigned(RdPos_v, 13));
        end procedure;

        -- No further record in the ring within the time t
        procedure checkNoRecord (
            t   : time;
            msg : string) is
        begin
            wait for t;
            check_value(to_integer(unsigned(TbStatWrIdx)), RdPos_v, ERROR, msg & ": no further record");
        end procedure;

    begin
        test_runner_setup(runner, runner_cfg);
        disable_log_msg(ID_POS_ACK);

        while test_suite loop

            if run("test_reset_state") then
                log(ID_LOG_HDR, "TC-BM-01 reset state, activation, configuration");
                doReset;
                check_value(TbStatActive, '0', ERROR, "inactive after the reset");
                check_value(TbStatWrIdx, "0000000000000", ERROR, "write index 0");
                check_value(TbStatLost, x"0000", ERROR, "lost count 0");
                check_value(TbStatSeq, x"0000", ERROR, "sequence number 0");
                -- Messages while inactive: no memory access, no record
                message(0, 10 us, cmd(5, 1, 1, 2), x"0000", 0, 8 us, stat(5), 2, 0 ns, x"0000", E_v);
                waitModel(0);
                wait for 50 us;
                check_value(TbMem_v.wrCount + TbMem_v.rdCount, 0, ERROR, "no memory access while inactive");
                -- Enabled with the BC active, and before the memory is initialised: inactive
                TbBcActive    <= '1';
                TbCfgEn       <= '1';
                clk(5);
                check_value(TbStatActive, '0', ERROR, "inactive while the BC is active");
                TbBcActive    <= '0';
                TbMemInitDone <= '0';
                clk(5);
                check_value(TbStatActive, '0', ERROR, "inactive before the memory is initialised");
                TbMemInitDone <= '1';
                TbCfgEn       <= '0';
                clk(5);
                -- A time-out below 14 us is taken as 14 us: a status word at 16 us is taken
                TbCfgTimeout  <= std_logic_vector(to_unsigned(10 * H_c, 16));
                enable(16#0300#, 1280, 16#0200#);
                message(0, 10 us, cmd(5, 1, 1, 2), x"0000", 0, 13 us, stat(5), 2, 0 ns, x"0000", E_v);
                waitModel(0);
                checkRecord(E_v, "status at 13 us with the time-out bounded to 14 us");
                -- Configuration taken at the activation: a ring base written while active has no effect
                TbCfgRingBase <= std_logic_vector(to_unsigned(16#1000#, 13));
                message(1, 10 us, cmd(6, 1, 2, 1), x"0000", 0, 8 us, stat(6), 1, 0 ns, x"0000", E_v);
                waitModel(1);
                checkRecord(E_v, "ring base kept while active");
                -- Ring size below 64 bounded to 64 at the next activation
                TbCfgEn       <= '0';
                clk(5);
                TbCfgRingBase <= std_logic_vector(to_unsigned(16#0300#, 13));
                TbCfgTimeout  <= std_logic_vector(to_unsigned(Tout18_c, 16));
                RingBase_v    := 16#0300#;
                RingSize_v    := 64;
                RdPos_v       := 0;
                SeqExp_v      := 0;
                TbMem_v.setRegions(16#0300#, 64, 16#0200#);
                TbCfgRingSize <= std_logic_vector(to_unsigned(10, 14));
                TbCfgRdIdx    <= (others => '0');
                TbCfgEn       <= '1';
                clk(3);
                check_value(TbStatWrIdx, "0000000000000", ERROR, "write index from 0 at the activation");
                for i in 0 to 5 loop
                    message(0, 10 us, cmd(7, 0, 3, 2), x"0000", 2, 8 us, stat(7), 0, 0 ns, x"0000", E_v);
                    waitModel(0);
                    checkRecord(E_v, "ring of 64 words, record " & to_string(i));
                end loop;

            elsif run("test_formats") then
                log(ID_LOG_HDR, "TC-BM-02 every format on both buses");
                doReset;
                enable(16#0300#, 1280, 16#0200#);

                for b in 0 to 1 loop
                    -- BC to RT with 1, 2, 31 and 32 data words
                    for n in 0 to 3 loop
                        N_v := Counts_c(n);
                        message(b, 10 us, cmd(5, 0, 1, N_v), x"0000", N_v, 8 us, stat(5), 0, 0 ns, x"0000", E_v);
                        waitModel(b);
                        checkRecord(E_v, "bus " & to_string(b) & ", BC to RT, " & to_string(N_v) & " words");
                    end loop;
                    -- RT to BC with 1, 2, 31 and 32 data words
                    for n in 0 to 3 loop
                        N_v := Counts_c(n);
                        message(b, 10 us, cmd(6, 1, 2, N_v), x"0000", 0, 8 us, stat(6), N_v, 0 ns, x"0000", E_v);
                        waitModel(b);
                        checkRecord(E_v, "bus " & to_string(b) & ", RT to BC, " & to_string(N_v) & " words");
                    end loop;
                    -- RT to RT
                    message(b, 10 us, cmd(7, 0, 3, 4), cmd(8, 1, 3, 4), 0, 6 us, stat(8), 4, 7 us, stat(7), E_v);
                    waitModel(b);
                    checkRecord(E_v, "bus " & to_string(b) & ", RT to RT");
                    -- Mode commands: without data word, with a received and with a transmitted data word
                    message(b, 10 us, cmd(9, 1, 31, 2), x"0000", 0, 5 us, stat(9), 0, 0 ns, x"0000", E_v);
                    waitModel(b);
                    checkRecord(E_v, "bus " & to_string(b) & ", mode command without data word");
                    message(b, 10 us, cmd(10, 0, 31, 17), x"0000", 1, 9 us, stat(10), 0, 0 ns, x"0000", E_v);
                    waitModel(b);
                    checkRecord(E_v, "bus " & to_string(b) & ", mode command with a received data word");
                    message(b, 10 us, cmd(11, 1, 0, 18), x"0000", 0, 12 us, stat(11), 1, 0 ns, x"0000", E_v);
                    waitModel(b);
                    checkRecord(E_v, "bus " & to_string(b) & ", mode command with a transmitted data word");
                    -- Broadcast: BC to RTs, RT to RTs, mode commands without and with a data word
                    message(b, 10 us, cmd(31, 0, 4, 3), x"0000", 3, 0 ns, x"0000", 0, 0 ns, x"0000", E_v);
                    waitModel(b);
                    checkRecord(E_v, "bus " & to_string(b) & ", broadcast BC to RTs");
                    message(b, 10 us, cmd(31, 0, 5, 2), cmd(12, 1, 5, 2), 0, 4 us, stat(12), 2, 0 ns, x"0000", E_v);
                    waitModel(b);
                    checkRecord(E_v, "bus " & to_string(b) & ", broadcast RT to RTs");
                    message(b, 10 us, cmd(31, 1, 31, 1), x"0000", 0, 0 ns, x"0000", 0, 0 ns, x"0000", E_v);
                    waitModel(b);
                    checkRecord(E_v, "bus " & to_string(b) & ", broadcast mode command without data word");
                    message(b, 10 us, cmd(31, 0, 31, 17), x"0000", 1, 0 ns, x"0000", 0, 0 ns, x"0000", E_v);
                    waitModel(b);
                    checkRecord(E_v, "bus " & to_string(b) & ", broadcast mode command with a data word");
                end loop;
                checkNoRecord(100 us, "after the formats");

            elsif run("test_ring") then
                log(ID_LOG_HDR, "TC-BM-12 ring, read index, level, overflow");
                doReset;
                -- A ring of 64 words across memory word 8191: records across the end of the ring
                TbCfgIrqLevel <= std_logic_vector(to_unsigned(40, 13));
                enable(8192 - 30, 64, 16#0200#);
                K_v := TbEv_v.count(TbEvLevel);
                for i in 0 to 7 loop
                    message(i mod 2, 10 us, cmd(3, 0, 1, 3), x"0000", 3, 8 us, stat(3), 0, 0 ns, x"0000", E_v);
                    waitModel(i mod 2);
                    checkRecord(E_v, "record " & to_string(i) & " in a ring of 64 words across word 8191");
                end loop;
                check_value(TbEv_v.count(TbEvLevel), K_v, ERROR, "no level event while the host keeps up");
                -- The host stops reading: level event when 40 words are unread, then the ring is full
                K_v := TbEv_v.count(TbEvOverflow);
                N_v := TbEv_v.count(TbEvLevel);
                for i in 0 to 5 loop
                    message(0, 10 us, cmd(3, 0, 1, 3), x"0000", 3, 8 us, stat(3), 0, 0 ns, x"0000", Ea_v(i));
                    waitModel(0);
                    wait for 30 us;
                end loop;
                -- 15 words per record: 4 records fit into 63 free words, the 5th and 6th are lost
                check_value(to_integer(unsigned(TbStatLost)), 2, ERROR, "two records lost");
                check_value(TbEv_v.count(TbEvOverflow) - K_v, 2, ERROR, "two overflow events");
                check_value(TbEv_v.count(TbEvLevel) - N_v, 2, ERROR, "level events for the records at 45 and 60 words");
                for i in 0 to 3 loop
                    checkRecord(Ea_v(i), "record " & to_string(i) & " of the full ring");
                end loop;
                -- The lost records took their sequence numbers
                SeqExp_v := SeqExp_v + 2;
                message(1, 10 us, cmd(4, 1, 2, 1), x"0000", 0, 8 us, stat(4), 1, 0 ns, x"0000", E_v);
                waitModel(1);
                checkRecord(E_v, "record after the host freed the ring");
                -- Lost count cleared by the host
                TbCmdLostClr <= '1';
                clk(1);
                TbCmdLostClr <= '0';
                clk(1);
                check_value(TbStatLost, x"0000", ERROR, "lost count cleared");

            end if;
        end loop;

        o1553TestEnd(runner);
        wait;
    end process;

end architecture;
