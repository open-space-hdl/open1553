---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Testbench of o1553_bm: the test cases TC-BM-01 to TC-BM-17 of the verification plan. The bus model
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

    constant Period_c  : time := 1 sec / ClkFreqHz_g;
    -- Latencies of the codec architecture, computed from the generics: half bit H, glitch filter F,
    -- rxLatency = S + F + 3H + 1, Rx_Active from the start (S + F + 1) and the end (S + ceil(0.8H) + 2) of activity
    constant H_c       : positive := ClkFreqHz_g / 2_000_000;
    constant F_c       : positive := (50 * (ClkFreqHz_g / 1_000_000) + 999) / 1000 + 1;
    constant RxLat_c   : positive := SyncStages_g + F_c + 3 * H_c + 1;
    constant ActRise_c : positive := SyncStages_g + F_c + 1;
    constant ActFall_c : positive := SyncStages_g + (8 * H_c + 9) / 10 + 2;
    constant Mhz_c     : positive := ClkFreqHz_g / 1_000_000;
    -- Response windows of 14.0, 18.0 and 30.0 us in clock cycles
    constant Tout14_c  : positive := 28 * H_c;
    constant Tout18_c  : positive := 36 * H_c;
    constant Tout30_c  : positive := 60 * H_c;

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
        Rt1Idx  : integer;                        -- sent-log indexes of status 1 and the word before it,
        Rt1Prev : integer;                        -- -1: no response time (0), -2: not checked
        Rt2Idx  : integer;
        Rt2Prev : integer;
        Info    : std_logic_vector(15 downto 0);  -- word 0 of a word or activity record
        Word    : std_logic_vector(15 downto 0);  -- the word of a word record
        ChkWord : boolean;                        -- the word of a word record is checked (not for invalid words)
        GapPrev : integer;                        -- word record: index of the valid word before, -1: none, -2: unchecked
        DurMin  : natural;                        -- activity record: duration bounds in cycles
        DurMax  : natural;
    end record;

    constant ExpInit_c : ExpRec_t := (Kind => 0, BusIdx => 0, Flags => x"0000", ErrCls => "000", ErrPos => 0,
                                      Cw1 => x"0000", Cw2 => x"0000", St1 => x"0000", St2 => x"0000", N => 0,
                                      Data => (others => x"0000"), TtIdx => -1, Rt1Idx => -1, Rt1Prev => -1,
                                      Rt2Idx => -1, Rt2Prev => -1, Info => x"0000", Word => x"0000",
                                      ChkWord => true, GapPrev => -2, DurMin => 0, DurMax => 0);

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

    -- Status word of an RT with chosen bits 10 to 0 (bit 10 message error, bit 3 busy)
    function stat (
        rt   : natural;
        bits : std_logic_vector(10 downto 0) := (others => '0')) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(rt, 5)) & bits;
    end function;

    constant StME_c   : std_logic_vector(10 downto 0) := "10000000000";
    constant StBusy_c : std_logic_vector(10 downto 0) := "00000001000";

begin

    i_th : entity work.o1553_bm_th
        generic map (
            ClkFreqHz_g  => ClkFreqHz_g,
            SyncStages_g => SyncStages_g,
            MemLatency_g => MemLatency_g
        );

    -- Every test ends within 200 ms of simulated time
    test_runner_watchdog(runner, 200 ms);

    p_main : process is
        type ExpArr_t is array (0 to 15) of ExpRec_t;

        type NatArr_t is array (natural range <>) of natural;

        type TimeArr_t is array (natural range <>) of time;

        type FaultArr_t is array (natural range <>) of TbFault_t;

        type ErrArr_t is array (natural range <>) of std_logic_vector(2 downto 0);

        constant Counts_c : NatArr_t(0 to 3)  := (1, 2, 31, 32);
        constant Pulses_c : TimeArr_t(0 to 2) := (0.5 us, 3 us, 30 us);
        -- Faults of the invalid words and their error classes (o1553_codec Rx_Error)
        constant Faults_c : FaultArr_t(0 to 3) := (TbFaultSyncHalf, TbFaultMissMid, TbFaultShort, TbFaultParity);
        constant FBits_c  : NatArr_t(0 to 3)   := (0, 7, 8, 0);
        constant FTimes_c : TimeArr_t(0 to 3)  := (0.5 us, 0 ns, 0 ns, 0 ns);
        constant Errs_c   : ErrArr_t(0 to 3)   := ("001", "010", "011", "100");

        variable Ea_v       : ExpArr_t;
        variable RingBase_v : natural := 16#0300#;
        variable RingSize_v : natural := 1280;
        variable FiltBase_v : natural := 16#0200#;
        variable RdPos_v    : natural := 0;
        variable SeqExp_v   : natural := 0;
        variable DataCnt_v  : natural := 0;
        variable E_v        : ExpRec_t;
        variable E2_v       : ExpRec_t;
        variable E3_v       : ExpRec_t;
        variable I0_v       : natural;
        variable K_v        : natural;
        variable N_v        : natural;
        variable M_v        : natural;
        variable Q_v        : integer;
        variable T_v        : time;
        variable T0_v       : time;
        variable R_v        : time;
        variable D_v        : std_logic_vector(15 downto 0);
        variable W_v        : TbWord_t;
        variable Taken_v    : boolean;
        variable Late_v     : boolean;
        variable Rw_v       : DataArr_t(0 to 43);
        variable Sb_v       : std_logic;
        variable Cb_v       : std_logic;
        variable Gp_v       : time;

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
            T_v   := TbEv_v.get(TbEvRecord, 0);
            T_v   := TbMem_v.wrTime(0);
            TbRst <= '0';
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

        procedure disable is
        begin
            TbCfgEn <= '0';
            clk(3);
        end procedure;

        -- Sent-log index of the next word pushed to bus b
        impure function nextIdx (b : natural) return natural is
        begin
            return TbBus_v.sentCount(b) + TbBus_v.txCount(b);
        end function;

        -- Until the bus model of bus b has begun to send word n (its group is in the log)
        procedure waitSent (
            b : natural;
            n : natural) is
            variable T_v : time;
        begin
            T_v := now;

            while TbBus_v.sentCount(b) <= n and now - T_v < 5 ms loop
                wait until rising_edge(TbClk);
            end loop;

            check_value(TbBus_v.sentCount(b) > n, ERROR, "word " & to_string(n) & " of bus " & to_string(b) & " sent");
        end procedure;

        -- Until the BM has made more than n writes
        procedure waitWrites (n : natural) is
            variable T_v : time;
        begin
            T_v := now;

            while TbMem_v.wrCount <= n and now - T_v < 2 ms loop
                wait until rising_edge(TbClk);
            end loop;

        end procedure;

        -- Word of the bus model; gap from the end of the word before (0: contiguous), or an absolute start
        procedure word (
            b    : natural;
            sync : std_logic;
            data : std_logic_vector(15 downto 0);
            gap  : time;
            at   : time := 0 ns) is
            variable W_v : TbWord_t;
        begin
            W_v         := tbWord(sync, data, gap);
            W_v.StartAt := at;
            TbBus_v.txPush(b, W_v);
        end procedure;

        -- Faulty word (invalid: class c of Faults_c)
        procedure badWord (
            b    : natural;
            sync : std_logic;
            data : std_logic_vector(15 downto 0);
            gap  : time;
            c    : natural) is
            variable W_v : TbWord_t;
        begin
            W_v           := tbWord(sync, data, gap);
            W_v.Fault     := Faults_c(c);
            W_v.FaultBit  := FBits_c(c);
            W_v.FaultTime := FTimes_c(c);
            TbBus_v.txPush(b, W_v);
        end procedure;

        -- Line activity without a sync: a positive level of length len, after gap
        procedure pulse (
            b   : natural;
            gap : time;
            len : time) is
            variable W_v : TbWord_t;
        begin
            W_v             := tbWord('0', x"0000", gap);
            W_v.Fault       := TbFaultNoWord;
            W_v.FaultTime   := len + 3 us;
            W_v.GlitchAt    := 1 us;
            W_v.GlitchLen   := len;
            W_v.GlitchLevel := 1;
            TbBus_v.txPush(b, W_v);
        end procedure;

        -- The same with a level of 1 us from 1 us after the absolute time t (the bus model logs no word for it)
        procedure pulseAt (
            b : natural;
            t : time) is
            variable W_v : TbWord_t;
        begin
            W_v             := tbWord('0', x"0000", 0 ns);
            W_v.StartAt     := t;
            W_v.Fault       := TbFaultNoWord;
            W_v.FaultTime   := 4 us;
            W_v.GlitchAt    := 1 us;
            W_v.GlitchLen   := 1 us;
            W_v.GlitchLevel := 1;
            TbBus_v.txPush(b, W_v);
        end procedure;

        -- Data word of the test: depends on the bus and a running count
        impure function nextData (b : natural) return std_logic_vector is
        begin
            DataCnt_v := DataCnt_v + 1;
            return std_logic_vector(to_unsigned((b * 32768 + DataCnt_v * 613 + 77) mod 65536, 16));
        end function;

        -- A message on bus b as MIL 4.3.3.6 defines its formats: command word 1, command word 2 (cw2 /= 0), nBc data
        -- words of the BC, status word 1 after rt1 (0 ns: none), nRt data words of the RT, status word 2 after rt2
        -- (0 ns: none). gap: before command word 1, or at: its absolute start. The expected record of a correct message
        procedure message (
            b          : natural;
            gap        : time;
            cw1        : std_logic_vector(15 downto 0);
            cw2        : std_logic_vector(15 downto 0);
            nBc        : natural;
            rt1        : time;
            st1        : std_logic_vector(15 downto 0);
            nRt        : natural;
            rt2        : time;
            st2        : std_logic_vector(15 downto 0);
            variable e : out ExpRec_t;
            at         : time := 0 ns) is
            variable I_v : natural;
            variable D_v : std_logic_vector(15 downto 0);

            procedure dataWord is
            begin
                D_v := nextData(b);
                if e.N < 32 then
                    e.Data(e.N) := D_v;
                    e.N         := e.N + 1;
                end if;
                word(b, '0', D_v, 0 ns);
                I_v := I_v + 1;
            end procedure;

        -- Comment for the style checker: subprograms above, statements below
        begin
            e                 := ExpInit_c;
            e.BusIdx          := b;
            e.Cw1             := cw1;
            e.Cw2             := cw2;
            e.Flags(FlBcst_c) := '1' when cw1(15 downto 11) = "11111" else '0';
            e.Flags(FlRtRt_c) := '1' when cw2 /= x"0000" else '0';
            I_v               := nextIdx(b);
            e.TtIdx           := I_v;
            word(b, '1', cw1, gap, at);
            I_v               := I_v + 1;
            if cw2 /= x"0000" then
                word(b, '1', cw2, 0 ns);
                I_v := I_v + 1;
            end if;

            for k in 1 to nBc loop
                dataWord;
            end loop;

            if rt1 > 0 ns then
                word(b, '1', st1, rt1 - 2 us);
                e.St1     := st1;
                e.Rt1Prev := I_v - 1;
                e.Rt1Idx  := I_v;
                I_v       := I_v + 1;

                for k in 1 to nRt loop
                    dataWord;
                end loop;

                if rt2 > 0 ns then
                    word(b, '1', st2, rt2 - 2 us);
                    e.St2     := st2;
                    e.Rt2Prev := I_v - 1;
                    e.Rt2Idx  := I_v;
                end if;
            end if;
        end procedure;

        -- Expected word record of the word with sent-log index idx; prev: the valid word before (-1 none, -2 unchecked)
        function expWord (
            b      : natural;
            idx    : integer;
            prev   : integer;
            sync   : std_logic;
            contig : std_logic;
            err    : std_logic_vector(2 downto 0);
            data   : std_logic_vector(15 downto 0);
            own    : std_logic := '0') return ExpRec_t is
            variable E_v : ExpRec_t;
        begin
            E_v         := ExpInit_c;
            E_v.Kind    := 1;
            E_v.BusIdx  := b;
            E_v.Info    := "01" & std_logic_vector(to_unsigned(b, 1)) & sync & own & contig & err & "0000000";
            E_v.Word    := data;
            E_v.ChkWord := err = "000";
            E_v.TtIdx   := idx when err = "000" else -1;
            E_v.GapPrev := prev when err = "000" else -2;
            return E_v;
        end function;

        -- Expected activity record of a level of length len: the cycles of Rx_Active = '1' (+/- 1)
        function expAct (
            b   : natural;
            len : time) return ExpRec_t is
            variable E_v : ExpRec_t;
            variable C_v : natural;
        begin
            E_v        := ExpInit_c;
            E_v.Kind   := 2;
            E_v.BusIdx := b;
            E_v.Info   := "10" & std_logic_vector(to_unsigned(b, 1)) & "0000000000000";
            C_v        := len / Period_c + ActFall_c - ActRise_c;
            E_v.DurMin := minimum(65535, C_v - 1);
            E_v.DurMax := minimum(65535, C_v + 1);
            return E_v;
        end function;

        -- Response time of a status word from the words sent, in cycles
        impure function respCycles (
            b    : natural;
            idx  : natural;
            prev : natural) return integer is
        begin
            return (TbBus_v.sentGet(b, idx).TMidSync - TbBus_v.sentGet(b, prev).TRef) / Period_c;
        end function;

        -- Waits until a record is in the ring after the read position; returns its words and length
        procedure readRecord (
            variable w : out DataArr_t(0 to 43);
            variable l : out natural;
            msg        : string) is
            variable Unread_v : natural;
            variable T_v      : time;
            variable L_v      : natural;
        begin
            l   := 0;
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
            w(0) := TbMem_v.hostRead(RingBase_v + RdPos_v);
            if w(0)(15 downto 14) = "00" then
                L_v := 12 + to_integer(unsigned(w(0)(12 downto 7)));
            else
                L_v := 6;
            end if;
            check_value(Unread_v >= L_v, ERROR, msg & ": whole record in the ring");

            for k in 0 to L_v - 1 loop
                w(k) := TbMem_v.hostRead(RingBase_v + (RdPos_v + k) mod RingSize_v);
            end loop;

            l := L_v;
        end procedure;

        -- Advances the read position over a record of l words (the host has read it)
        procedure consume (l : natural) is
        begin
            RdPos_v    := (RdPos_v + l) mod RingSize_v;
            TbCfgRdIdx <= std_logic_vector(to_unsigned(RdPos_v, 13));
        end procedure;

        -- A record read from the ring checked word by word against e
        procedure matchRecord (
            w   : DataArr_t(0 to 43);
            e   : ExpRec_t;
            msg : string) is
            variable Ev_v  : time;
            variable Lo_v  : integer;
            variable Hi_v  : integer;
            variable Tt_v  : integer;
            variable Rt_v  : integer;
            variable Exp_v : integer;
        begin
            check_value(to_integer(unsigned(w(1))), SeqExp_v mod 65536, ERROR, msg & ": sequence number");
            SeqExp_v := SeqExp_v + 1;
            if e.Kind = 0 then
                check_value(w(0), "00" & std_logic_vector(to_unsigned(e.BusIdx, 1)) &
                                  std_logic_vector(to_unsigned(e.N, 6)) & "0000000", ERROR,
                            msg & ": word 0 (type, bus, data words)");
                check_value(w(2), e.Flags, ERROR, msg & ": flags");
                if e.Flags(FlInvalid_c) = '1' then
                    check_value(w(3), e.ErrCls & "0000000" & std_logic_vector(to_unsigned(e.ErrPos, 6)), ERROR,
                                msg & ": error class and position");
                else
                    check_value(w(3), x"0000", ERROR, msg & ": no invalid word");
                end if;
                check_value(w(4), e.Cw1, ERROR, msg & ": command word 1");
                check_value(w(5), e.Cw2, ERROR, msg & ": command word 2");
                check_value(w(6), e.St1, ERROR, msg & ": status word 1");
                check_value(w(7), e.St2, ERROR, msg & ": status word 2");

                for s in 0 to 1 loop
                    Rt_v := to_integer(unsigned(w(8 + s)));
                    if (s = 0 and e.Rt1Idx >= 0) or (s = 1 and e.Rt2Idx >= 0) then
                        if s = 0 then
                            Exp_v := respCycles(e.BusIdx, e.Rt1Idx, e.Rt1Prev);
                        else
                            Exp_v := respCycles(e.BusIdx, e.Rt2Idx, e.Rt2Prev);
                        end if;
                        check_value(Rt_v >= Exp_v - 2 and Rt_v <= Exp_v + 2, ERROR,
                                    msg & ": response time " & to_string(s + 1) & " " & to_string(Rt_v) &
                                    " cycles, expected " & to_string(Exp_v));
                    elsif (s = 0 and e.Rt1Idx = -1) or (s = 1 and e.Rt2Idx = -1) then
                        check_value(Rt_v, 0, ERROR, msg & ": no response time " & to_string(s + 1));
                    end if;
                end loop;

                for k in 0 to e.N - 1 loop
                    check_value(w(12 + k), e.Data(k), ERROR, msg & ": data word " & to_string(k));
                end loop;

                Tt_v := to_integer(unsigned(std_logic_vector'(w(11)(14 downto 0) & w(10))));
            else
                check_value(w(0), e.Info, ERROR, msg & ": word 0 of the record");
                if e.Kind = 1 then
                    if e.ChkWord then
                        check_value(w(2), e.Word, ERROR, msg & ": the word");
                    end if;
                    if e.GapPrev >= 0 and e.TtIdx >= 0 then
                        Exp_v := (TbBus_v.sentGet(e.BusIdx,
                                                  e.TtIdx).TMidSync -
                                  TbBus_v.sentGet(e.BusIdx,
                                                     e.GapPrev).TRef) / Period_c;
                        Rt_v  := to_integer(unsigned(w(3)));
                        check_value(Rt_v >= Exp_v - 2 and Rt_v <= Exp_v + 2, ERROR,
                                    msg & ": gap " & to_string(Rt_v) & " cycles, expected " & to_string(Exp_v));
                    elsif e.GapPrev = -1 then
                        check_value(w(3), x"FFFF", ERROR, msg & ": gap unknown");
                    end if;
                else
                    Rt_v := to_integer(unsigned(w(2)));
                    check_value(Rt_v >= e.DurMin and Rt_v <= e.DurMax, ERROR,
                                msg & ": duration " & to_string(Rt_v) & " cycles, expected " & to_string(e.DurMin) &
                                " to " & to_string(e.DurMax));
                    check_value(w(3), x"0000", ERROR, msg & ": word 3 zero");
                end if;
                Tt_v := to_integer(unsigned(std_logic_vector'(w(5)(14 downto 0) & w(4))));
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
        end procedure;

        -- The next record of the ring, checked against e
        procedure checkRecord (
            e   : ExpRec_t;
            msg : string) is
            variable W_v : DataArr_t(0 to 43);
            variable L_v : natural;
        begin
            readRecord(W_v, L_v, msg);
            if L_v > 0 then
                matchRecord(W_v, e, msg);
                consume(L_v);
            end if;
        end procedure;

        -- The next two records in either order, each checked against the expectation of its bus and kind
        procedure checkPair (
            e1  : ExpRec_t;
            e2  : ExpRec_t;
            msg : string) is
            variable W_v : DataArr_t(0 to 43);
            variable L_v : natural;
            variable B_v : natural;
            variable F_v : boolean;
        begin
            F_v := false;

            for i in 0 to 1 loop
                readRecord(W_v, L_v, msg);
                exit when L_v = 0;
                B_v := 1 when W_v(0)(13) = '1' else 0;
                if not F_v and B_v = e1.BusIdx and ((W_v(0)(15 downto 14) = "00") = (e1.Kind = 0)) then
                    matchRecord(W_v, e1, msg & " (first)");
                    F_v := true;
                else
                    matchRecord(W_v, e2, msg & " (second)");
                end if;
                consume(L_v);
            end loop;

        end procedure;

        -- No further record in the ring within the time t
        procedure checkNoRecord (
            t   : time;
            msg : string) is
        begin
            wait for t;
            check_value(to_integer(unsigned(TbStatWrIdx)), RdPos_v, ERROR, msg & ": no further record");
        end procedure;

        -- Words presented to the encoder of the codec on bus b (the core transmits: own words)
        procedure txSend (
            words : DataArr_t;
            syncs : std_logic_vector;
            b     : natural) is
        begin
            wait until rising_edge(TbClk);
            TbTxBus <= '1' when b = 1 else '0';

            for i in words'range loop
                TbTxValid <= '1';
                TbTxSync  <= syncs(syncs'low + i - words'low);
                TbTxData  <= words(i);
                TbTxLast  <= '1' when i = words'high else '0';
                wait until rising_edge(TbClk) and TbTxReady = '1' for 50 us;
                check_value(TbTxReady = '1', ERROR, "own word " & to_string(i) & " accepted");
            end loop;

            TbTxValid <= '0';
            TbTxLast  <= '0';
        end procedure;

        -- Deactivation at the time t: from the clock edge at which Stat_BmActive falls, no overflow event and no
        -- change of the lost count (BM-EN-02, BM-EN-03). counted: the lost count had risen above lost0 by that edge
        procedure fallAt (
            t                : time;
            lost0            : natural;
            variable counted : out boolean;
            msg              : string) is
            variable Ta_v : time;
            variable L_v  : natural;
            variable E_v  : natural;
        begin
            if t > now then
                wait for t - now;
            end if;
            TbCfgEn <= '0';
            wait until TbStatActive = '0' for 10 * Period_c;
            check_value(TbStatActive, '0', ERROR, msg & ": inactive");
            Ta_v    := now;
            wait for Period_c / 4;
            L_v     := to_integer(unsigned(TbStatLost));
            E_v     := TbEv_v.count(TbEvOverflow);
            clk(5);
            check_value(to_integer(unsigned(TbStatLost)), L_v, ERROR, msg & ": lost count unchanged once inactive");

            -- An event logged with a time after the edge was set while inactive
            for i in E_v to TbEv_v.count(TbEvOverflow) - 1 loop
                check_value(TbEv_v.get(TbEvOverflow, i) <= Ta_v, ERROR, msg & ": no overflow event once inactive");
            end loop;

            counted := L_v > lost0;
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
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
                disable;
                -- A time-out below 14 us is taken as 14 us: a status word at 13 us is taken
                TbCfgTimeout <= std_logic_vector(to_unsigned(10 * H_c, 16));
                enable(16#0300#, 1280, 16#0200#);
                message(0, 10 us, cmd(5, 1, 1, 2), x"0000", 0, 13 us, stat(5), 2, 0 ns, x"0000", E_v);
                waitModel(0);
                checkRecord(E_v, "status at 13 us with the time-out bounded to 14 us");
                -- The configuration is taken at the activation: a ring base written while active has no effect
                TbCfgRingBase <= std_logic_vector(to_unsigned(16#1000#, 13));
                message(1, 10 us, cmd(6, 1, 2, 1), x"0000", 0, 8 us, stat(6), 1, 0 ns, x"0000", E_v);
                waitModel(1);
                checkRecord(E_v, "ring base kept while active");
                -- A ring size below 64 is taken as 64; write index and sequence number from 0 at the activation
                disable;
                TbCfgTimeout  <= std_logic_vector(to_unsigned(Tout18_c, 16));
                enable(16#0300#, 64, 16#0200#);
                TbCfgRingSize <= std_logic_vector(to_unsigned(10, 14));
                disable;
                TbCfgEn       <= '1';
                clk(3);
                check_value(TbStatWrIdx, "0000000000000", ERROR, "write index from 0 at the activation");
                check_value(TbStatSeq, x"0000", ERROR, "sequence number from 0 at the activation");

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

                    -- BC to RT and RT to BC with 1, 2, 31 and 32 data words
                    for n in 0 to 3 loop
                        N_v := Counts_c(n);
                        message(b, 10 us, cmd(5, 0, 1, N_v), x"0000", N_v, 8 us, stat(5), 0, 0 ns, x"0000", E_v);
                        waitModel(b);
                        checkRecord(E_v, "bus " & to_string(b) & ", BC to RT, " & to_string(N_v) & " words");
                        message(b, 10 us, cmd(6, 1, 2, N_v), x"0000", 0, 4 us, stat(6), N_v, 0 ns, x"0000", E_v);
                        waitModel(b);
                        checkRecord(E_v, "bus " & to_string(b) & ", RT to BC, " & to_string(N_v) & " words");
                    end loop;

                    -- RT to RT
                    message(b, 10 us, cmd(7, 0, 3, 4), cmd(8, 1, 3, 4), 0, 6 us, stat(8), 4, 12 us, stat(7), E_v);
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

            elsif run("test_response_window") then
                log(ID_LOG_HDR, "TC-BM-03 response window and no response");
                doReset;

                for t in 0 to 2 loop
                    N_v          := Tout14_c when t = 0 else Tout18_c when t = 1 else Tout30_c;
                    disable;
                    TbCfgTimeout <= std_logic_vector(to_unsigned(N_v, 16));
                    enable(16#0300#, 1280, 16#0200#);

                    -- Offsets in quarter cycles around the window: every quarter for 18 us, the outer ones otherwise;
                    -- taken up to 2 cycles before the window, not taken from 2 cycles after it, one change between
                    for s in 1 to 2 loop
                        Late_v := false;

                        for qi in -8 to 8 loop
                            next when t /= 1 and qi /= -8 and qi /= -4 and qi /= 4 and qi /= 8;
                            R_v := N_v * Period_c + qi * Period_c / 4;
                            if s = 1 then
                                -- Status 1: transmit status word
                                message(0, 60 us, cmd(9, 1, 31, 2), x"0000", 0, R_v, stat(9), 0, 0 ns, x"0000", E_v);
                            else
                                -- Status 2: RT to RT with one data word
                                message(1, 60 us, cmd(7, 0, 3, 1), cmd(8, 1, 3, 1), 0, 6 us, stat(8), 1, R_v, stat(7),
                                        E_v);
                            end if;
                            waitModel(s - 1);
                            wait for 60 us;
                            readRecord(Rw_v, K_v, "window");
                            Taken_v := Rw_v(2)(FlNoResp1_c + s - 1) = '0';
                            check_value(Taken_v or qi > -8, ERROR,
                                        "status " & to_string(s) & " at " & to_string(qi) &
                                        " quarter cycles from the window: taken");
                            check_value(not Taken_v or qi < 8, ERROR,
                                        "status " & to_string(s) & " at " & to_string(qi) &
                                        " quarter cycles from the window: no response");
                            check_value(not (Taken_v and Late_v), ERROR,
                                        "status " & to_string(s) & " at " & to_string(qi) &
                                        " quarter cycles: taken after a later offset was not");
                            Late_v  := Late_v or not Taken_v;
                            E2_v    := E_v;
                            if not Taken_v then
                                if s = 1 then
                                    E2_v.St1                := x"0000";
                                    E2_v.Rt1Idx             := -1;
                                    E2_v.Flags(FlNoResp1_c) := '1';
                                else
                                    E2_v.St2                := x"0000";
                                    E2_v.Rt2Idx             := -1;
                                    E2_v.Flags(FlNoResp2_c) := '1';
                                end if;
                            end if;
                            matchRecord(Rw_v, E2_v, "status " & to_string(s) & " at " & to_string(qi) &
                                                            " quarter cycles from a window of " & to_string(N_v) &
                                                            " cycles");
                            consume(K_v);
                            if not Taken_v then
                                -- The late status word begins a message of its own, which has no response
                                E3_v                    := ExpInit_c;
                                E3_v.BusIdx             := s - 1;
                                E3_v.Cw1                := E_v.St1 when s = 1 else E_v.St2;
                                E3_v.TtIdx              := E_v.Rt1Idx when s = 1 else E_v.Rt2Idx;
                                E3_v.Flags(FlNoResp1_c) := '1';
                                checkRecord(E3_v, "late status word as a message");
                            end if;
                        end loop;

                    end loop;

                end loop;

                -- No word at all: the message ends at Cfg_BmTimeout + 36H + rxLatency + 2 cycles after the word event
                K_v                    := TbMem_v.wrCount;
                message(0, 60 us, cmd(5, 1, 1, 1), x"0000", 0, 0 ns, x"0000", 0, 0 ns, x"0000", E_v);
                E_v.Flags(FlNoResp1_c) := '1';
                waitModel(0);
                checkRecord(E_v, "no response at all");
                T_v                    := TbMem_v.wrTime(K_v) - (TbBus_v.sentGet(0, E_v.TtIdx).TRef + RxLat_c * Period_c);
                N_v                    := Tout30_c + 36 * H_c + RxLat_c + 2;
                check_value(T_v >= N_v * Period_c and T_v <= (N_v + 60) * Period_c, ERROR,
                            "first write of the record " & to_string(T_v / Period_c) & " cycles after the command, " &
                            "the window ends after " & to_string(N_v));
                -- Response times of 4 and 12 us recorded
                message(1, 60 us, cmd(6, 1, 2, 1), x"0000", 0, 4 us, stat(6), 1, 0 ns, x"0000", E_v);
                waitModel(1);
                checkRecord(E_v, "response time 4 us");
                message(1, 60 us, cmd(6, 1, 2, 1), x"0000", 0, 12 us, stat(6), 1, 0 ns, x"0000", E_v);
                waitModel(1);
                checkRecord(E_v, "response time 12 us");
                -- RT to RT without status word 2 and no word after the data word of the RT: "no response 2" when the
                -- window of status word 2 ends
                message(0, 60 us, cmd(7, 0, 3, 1), cmd(8, 1, 3, 1), 0, 6 us, stat(8), 1, 0 ns, x"0000", E_v);
                E_v.Flags(FlNoResp2_c) := '1';
                waitModel(0);
                checkRecord(E_v, "RT to RT, no status word 2 and no further word");

            elsif run("test_status_errors") then
                log(ID_LOG_HDR, "TC-BM-04 status address and sync");
                doReset;
                enable(16#0300#, 1280, 16#0200#);
                -- Status word of another address: RT to BC, and both status words of an RT to RT transfer
                message(0, 30 us, cmd(5, 1, 1, 2), x"0000", 0, 8 us, stat(6), 2, 0 ns, x"0000", E_v);
                E_v.Flags(FlStAddr1_c) := '1';
                waitModel(0);
                checkRecord(E_v, "RT to BC, status of another address");
                message(1, 30 us, cmd(7, 0, 3, 1), cmd(8, 1, 3, 1), 0, 6 us, stat(9), 1, 7 us, stat(10), E_v);
                E_v.Flags(FlStAddr1_c) := '1';
                E_v.Flags(FlStAddr2_c) := '1';
                waitModel(1);
                checkRecord(E_v, "RT to RT, both status words of another address");
                message(1, 30 us, cmd(7, 0, 3, 1), cmd(8, 1, 3, 1), 0, 6 us, stat(8), 1, 7 us, stat(10), E_v);
                E_v.Flags(FlStAddr2_c) := '1';
                waitModel(1);
                checkRecord(E_v, "RT to RT, status 2 of another address");
                -- A data word in place of the status word: sync, then a word outside the message
                I0_v                := nextIdx(0);
                D_v                 := nextData(0);
                word(0, '1', cmd(5, 1, 1, 1), 30 us);
                word(0, '0', D_v, 6 us);
                E_v                 := ExpInit_c;
                E_v.Cw1             := cmd(5, 1, 1, 1);
                E_v.TtIdx           := I0_v;
                E_v.Flags(FlSync_c) := '1';
                waitModel(0);
                checkRecord(E_v, "data word in place of the status word");
                checkRecord(expWord(0, I0_v + 1, I0_v, '0', '0', "000", D_v), "the data word outside the message");

            elsif run("test_word_count") then
                log(ID_LOG_HDR, "TC-BM-05 word count low and high, status alone");
                doReset;
                enable(16#0300#, 1280, 16#0200#);
                -- One data word too few of the BC (no response) and of the RT
                message(0, 30 us, cmd(5, 0, 1, 3), x"0000", 2, 0 ns, x"0000", 0, 0 ns, x"0000", E_v);
                E_v.Flags(FlCntLow_c) := '1';
                waitModel(0);
                checkRecord(E_v, "one data word of the BC too few");
                message(0, 30 us, cmd(6, 1, 2, 3), x"0000", 0, 8 us, stat(6), 2, 0 ns, x"0000", E_v);
                E_v.Flags(FlCntLow_c) := '1';
                waitModel(0);
                checkRecord(E_v, "one data word of the RT too few");
                -- A receive command and no word after it: "word count low" when the wait for a contiguous word ends
                message(0, 30 us, cmd(5, 0, 1, 3), x"0000", 0, 0 ns, x"0000", 0, 0 ns, x"0000", E_v);
                E_v.Flags(FlCntLow_c) := '1';
                waitModel(0);
                checkRecord(E_v, "receive command without data words");
                -- A status word without message error or busy and no data word of the RT: "word count low"
                message(0, 30 us, cmd(6, 1, 2, 3), x"0000", 0, 8 us, stat(6), 0, 0 ns, x"0000", E_v);
                E_v.Flags(FlCntLow_c) := '1';
                waitModel(0);
                checkRecord(E_v, "status word without its data words");
                -- One and two data words too many after the RT and after a broadcast of the BC
                message(1, 30 us, cmd(6, 1, 2, 2), x"0000", 0, 8 us, stat(6), 3, 0 ns, x"0000", E_v);
                E_v.Flags(FlCntHigh_c) := '1';
                waitModel(1);
                checkRecord(E_v, "one data word of the RT too many");
                message(1, 30 us, cmd(6, 1, 2, 2), x"0000", 0, 8 us, stat(6), 4, 0 ns, x"0000", E_v);
                E_v.Flags(FlCntHigh_c) := '1';
                waitModel(1);
                checkRecord(E_v, "two data words of the RT too many");
                message(1, 30 us, cmd(31, 0, 4, 2), x"0000", 3, 0 ns, x"0000", 0, 0 ns, x"0000", E_v);
                E_v.Flags(FlCntHigh_c) := '1';
                waitModel(1);
                checkRecord(E_v, "one data word of a broadcast too many");
                -- Words beyond 32: at most 32 stored
                message(0, 30 us, cmd(6, 1, 2, 32), x"0000", 0, 8 us, stat(6), 34, 0 ns, x"0000", E_v);
                E_v.Flags(FlCntHigh_c) := '1';
                waitModel(0);
                checkRecord(E_v, "34 data words for 32: 32 stored");
                -- A data word of the BC too many arrives where the status word is expected: sync, the word outside,
                -- the status word then begins a message of its own
                message(0, 30 us, cmd(5, 0, 1, 2), x"0000", 3, 8 us, stat(5), 0, 0 ns, x"0000", E_v);
                I0_v                    := E_v.Rt1Idx;
                E2_v                    := expWord(0, I0_v - 1, I0_v - 2, '0', '1', "000", E_v.Data(2));
                E3_v                    := ExpInit_c;
                E3_v.Cw1                := stat(5);
                E3_v.TtIdx              := I0_v;
                E3_v.Flags(FlNoResp1_c) := '1';
                E_v.N                   := 2;
                E_v.St1                 := x"0000";
                E_v.Rt1Idx              := -1;
                E_v.Flags(FlSync_c)     := '1';
                waitModel(0);
                checkRecord(E_v, "data word of the BC too many");
                checkRecord(E2_v, "the extra word outside the message");
                checkRecord(E3_v, "the status word as a message");

                -- A status word with message error, with busy and with both, without data words: no flag
                for i in 0 to 2 loop
                    D_v(10 downto 0) := StME_c when i = 0 else StBusy_c when i = 1 else StME_c or StBusy_c;
                    message(1, 30 us, cmd(6, 1, 2, 3), x"0000", 0, 8 us, stat(6, D_v(10 downto 0)), 0, 0 ns, x"0000",
                            E_v);
                    waitModel(1);
                    checkRecord(E_v, "status word alone, case " & to_string(i));
                end loop;

                -- Message error with the data words: recorded with them
                message(1, 30 us, cmd(6, 1, 2, 3), x"0000", 0, 8 us, stat(6, StME_c), 3, 0 ns, x"0000", E_v);
                waitModel(1);
                checkRecord(E_v, "message error with the data words");
                -- A status word with busy alone and a data word 1 us after it: the message ends without a flag, the
                -- data word is a word outside it
                message(0, 30 us, cmd(6, 1, 2, 3), x"0000", 0, 8 us, stat(6, StBusy_c), 0, 0 ns, x"0000", E_v);
                D_v  := nextData(0);
                word(0, '0', D_v, 1 us);
                E2_v := expWord(0, E_v.Rt1Idx + 1, E_v.Rt1Idx, '0', '0', "000", D_v);
                waitModel(0);
                checkRecord(E_v, "busy status word alone, a data word 1 us later");
                checkRecord(E2_v, "the data word outside the message");

            elsif run("test_invalid_words") then
                log(ID_LOG_HDR, "TC-BM-06 invalid words in every position");
                doReset;
                enable(16#0300#, 1280, 16#0200#);

                for c in 0 to 3 loop

                    for p in 0 to 5 loop
                        E_v       := ExpInit_c;
                        I0_v      := nextIdx(0);
                        E_v.TtIdx := I0_v;

                        case p is
                            when 0 =>
                                -- Command word 2 of an RT to RT transfer
                                E_v.Cw1               := cmd(7, 0, 3, 2);
                                word(0, '1', E_v.Cw1, 40 us);
                                badWord(0, '1', cmd(8, 1, 3, 2), 0 ns, c);
                                E_v.ErrPos            := 1;
                                E_v.Flags(FlCntLow_c) := '1';
                            when 1 =>
                                -- Data word 2 of 3 of the BC
                                E_v.Cw1               := cmd(5, 0, 1, 3);
                                word(0, '1', E_v.Cw1, 40 us);
                                D_v                   := nextData(0);
                                word(0, '0', D_v, 0 ns);
                                badWord(0, '0', nextData(0), 0 ns, c);
                                E_v.Data(0)           := D_v;
                                E_v.N                 := 1;
                                E_v.ErrPos            := 2;
                                E_v.Flags(FlCntLow_c) := '1';
                            when 2 =>
                                -- Status word 1
                                E_v.Cw1    := cmd(6, 1, 2, 2);
                                word(0, '1', E_v.Cw1, 40 us);
                                badWord(0, '1', stat(6), 6 us, c);
                                E_v.ErrPos := 1;
                            when 3 =>
                                -- Data word 2 of 3 of the RT
                                E_v.Cw1               := cmd(6, 1, 2, 3);
                                word(0, '1', E_v.Cw1, 40 us);
                                word(0, '1', stat(6), 6 us);
                                D_v                   := nextData(0);
                                word(0, '0', D_v, 0 ns);
                                badWord(0, '0', nextData(0), 0 ns, c);
                                E_v.St1               := stat(6);
                                E_v.Rt1Idx            := I0_v + 1;
                                E_v.Rt1Prev           := I0_v;
                                E_v.Data(0)           := D_v;
                                E_v.N                 := 1;
                                E_v.ErrPos            := 3;
                                E_v.Flags(FlCntLow_c) := '1';
                            when 4 =>
                                -- Status word 2 of an RT to RT transfer
                                E_v.Cw1             := cmd(7, 0, 3, 1);
                                E_v.Cw2             := cmd(8, 1, 3, 1);
                                word(0, '1', E_v.Cw1, 40 us);
                                word(0, '1', E_v.Cw2, 0 ns);
                                word(0, '1', stat(8), 6 us);
                                D_v                 := nextData(0);
                                word(0, '0', D_v, 0 ns);
                                badWord(0, '1', stat(7), 6 us, c);
                                E_v.St1             := stat(8);
                                E_v.Rt1Idx          := I0_v + 2;
                                E_v.Rt1Prev         := I0_v + 1;
                                E_v.Data(0)         := D_v;
                                E_v.N               := 1;
                                E_v.ErrPos          := 4;
                                E_v.Flags(FlRtRt_c) := '1';
                            when others =>
                                -- After the last word of the message: a word outside it, the message complete
                                E_v.Cw1     := cmd(6, 1, 2, 1);
                                word(0, '1', E_v.Cw1, 40 us);
                                word(0, '1', stat(6), 6 us);
                                D_v         := nextData(0);
                                word(0, '0', D_v, 0 ns);
                                badWord(0, '0', nextData(0), 0 ns, c);
                                E_v.St1     := stat(6);
                                E_v.Rt1Idx  := I0_v + 1;
                                E_v.Rt1Prev := I0_v;
                                E_v.Data(0) := D_v;
                                E_v.N       := 1;
                        end case;

                        if p /= 5 then
                            E_v.Flags(FlInvalid_c) := '1';
                            E_v.ErrCls             := Errs_c(c);
                        end if;
                        waitModel(0);
                        checkRecord(E_v, "error class " & to_string(c) & " at position " & to_string(p));
                        -- The invalid word as a word outside the message, with the sync type and contiguity it was sent
                        -- with (command sync at positions 0, 2 and 4; contiguous except the status words)
                        Sb_v := '1' when p = 0 or p = 2 or p = 4 else '0';
                        Cb_v := '0' when p = 2 or p = 4 else '1';
                        E2_v := expWord(0, -1, -2, Sb_v, Cb_v, Errs_c(c), x"0000");
                        checkRecord(E2_v, "error class " & to_string(c) & " at position " & to_string(p) &
                                          ": the invalid word");
                    end loop;

                end loop;

            elsif run("test_gap") then
                log(ID_LOG_HDR, "TC-BM-07 data words with a gap, wrong sync");
                doReset;
                enable(16#0300#, 1280, 16#0200#);

                for g in 0 to 1 loop
                    -- A data word of the BC with a gap of 1 us and 10 us, then a contiguous one
                    R_v         := 1 us when g = 0 else 10 us;
                    I0_v        := nextIdx(0);
                    word(0, '1', cmd(5, 0, 1, 3), 40 us);
                    D_v         := nextData(0);
                    word(0, '0', D_v, 0 ns);
                    E_v         := ExpInit_c;
                    E_v.Cw1     := cmd(5, 0, 1, 3);
                    E_v.TtIdx   := I0_v;
                    E_v.Data(0) := D_v;
                    E_v.N       := 1;
                    -- A gap of 10 us lets the wait for the contiguous word end first: word count low only
                    E_v.Flags(FlGap_c)    := '1' when g = 0 else '0';
                    E_v.Flags(FlCntLow_c) := '1';
                    D_v                   := nextData(0);
                    word(0, '0', D_v, R_v);
                    E2_v                  := expWord(0, I0_v + 2, I0_v + 1, '0', '0', "000", D_v);
                    D_v                   := nextData(0);
                    word(0, '0', D_v, 0 ns);
                    E3_v                  := expWord(0, I0_v + 3, I0_v + 2, '0', '1', "000", D_v);
                    waitModel(0);
                    checkRecord(E_v, "BC data word after a gap of " & to_string(R_v));
                    checkRecord(E2_v, "the word after the gap outside the message");
                    checkRecord(E3_v, "the contiguous word after it outside the message");
                end loop;

                -- A data word of the RT with a gap of 1 us
                message(1, 40 us, cmd(6, 1, 2, 2), x"0000", 0, 8 us, stat(6), 1, 0 ns, x"0000", E_v);
                D_v                   := nextData(1);
                word(1, '0', D_v, 1 us);
                E_v.Flags(FlGap_c)    := '1';
                E_v.Flags(FlCntLow_c) := '1';
                E2_v                  := expWord(1, E_v.Rt1Idx + 2, E_v.Rt1Idx + 1, '0', '0', "000", D_v);
                waitModel(1);
                checkRecord(E_v, "RT data word after a gap of 1 us");
                checkRecord(E2_v, "the word after the gap outside the message");
                -- A word with command sync in place of a data word: sync, the word begins a message of its own
                I0_v                    := nextIdx(0);
                word(0, '1', cmd(5, 0, 1, 3), 40 us);
                D_v                     := nextData(0);
                word(0, '0', D_v, 0 ns);
                word(0, '1', cmd(9, 1, 1, 1), 0 ns);
                E_v                     := ExpInit_c;
                E_v.Cw1                 := cmd(5, 0, 1, 3);
                E_v.TtIdx               := I0_v;
                E_v.Data(0)             := D_v;
                E_v.N                   := 1;
                E_v.Flags(FlSync_c)     := '1';
                E_v.Flags(FlCntLow_c)   := '1';
                E2_v                    := ExpInit_c;
                E2_v.Cw1                := cmd(9, 1, 1, 1);
                E2_v.TtIdx              := I0_v + 2;
                E2_v.Flags(FlNoResp1_c) := '1';
                waitModel(0);
                checkRecord(E_v, "command sync in place of a data word");
                checkRecord(E2_v, "the word as a message of its own");

                -- Where command word 2 or the first data word of the BC is expected: a word with command sync after a
                -- gap of 1 us, and a contiguous receive command: sync and word count low, the word a message of its own
                for c in 0 to 1 loop
                    I0_v                  := nextIdx(0);
                    word(0, '1', cmd(5, 0, 1, 3), 40 us);
                    E_v                   := ExpInit_c;
                    E_v.Cw1               := cmd(5, 0, 1, 3);
                    E_v.TtIdx             := I0_v;
                    E_v.Flags(FlSync_c)   := '1';
                    E_v.Flags(FlCntLow_c) := '1';
                    E2_v                  := ExpInit_c;
                    E2_v.TtIdx            := I0_v + 1;
                    if c = 0 then
                        word(0, '1', cmd(9, 1, 1, 1), 1 us);
                        E2_v.Cw1                := cmd(9, 1, 1, 1);
                        E2_v.Flags(FlNoResp1_c) := '1';
                    else
                        -- A receive command: no data word follows, word count low when the wait ends
                        word(0, '1', cmd(8, 0, 3, 1), 0 ns);
                        E2_v.Cw1               := cmd(8, 0, 3, 1);
                        E2_v.Flags(FlCntLow_c) := '1';
                    end if;
                    waitModel(0);
                    checkRecord(E_v, "case " & to_string(c) & ": command sync where command word 2 is expected");
                    checkRecord(E2_v, "case " & to_string(c) & ": the word as a message of its own");
                end loop;

                -- The first data word of the BC with a gap of 1 us: gap and word count low, the word outside
                I0_v                  := nextIdx(0);
                word(0, '1', cmd(5, 0, 1, 3), 40 us);
                D_v                   := nextData(0);
                word(0, '0', D_v, 1 us);
                E_v                   := ExpInit_c;
                E_v.Cw1               := cmd(5, 0, 1, 3);
                E_v.TtIdx             := I0_v;
                E_v.Flags(FlGap_c)    := '1';
                E_v.Flags(FlCntLow_c) := '1';
                E2_v                  := expWord(0, I0_v + 1, I0_v, '0', '0', "000", D_v);
                waitModel(0);
                checkRecord(E_v, "first BC data word after a gap of 1 us");
                checkRecord(E2_v, "the word after the gap outside the message");

                -- Command sync where the first data word of the RT is expected (a status word without message error or
                -- busy): sync and word count low, the word a message of its own
                message(1, 40 us, cmd(6, 1, 2, 2), x"0000", 0, 8 us, stat(6), 0, 0 ns, x"0000", E_v);
                word(1, '1', cmd(9, 1, 1, 1), 0 ns);
                E_v.Flags(FlSync_c)     := '1';
                E_v.Flags(FlCntLow_c)   := '1';
                E2_v                    := ExpInit_c;
                E2_v.BusIdx             := 1;
                E2_v.Cw1                := cmd(9, 1, 1, 1);
                E2_v.TtIdx              := E_v.Rt1Idx + 1;
                E2_v.Flags(FlNoResp1_c) := '1';
                waitModel(1);
                checkRecord(E_v, "command sync where a data word of the RT is expected");
                checkRecord(E2_v, "the word as a message of its own");

                -- After the last word of a message: a contiguous command word, and a data word after a gap of 1 us, end
                -- the message without a flag and are handled with no message in progress
                message(1, 40 us, cmd(6, 1, 2, 1), x"0000", 0, 8 us, stat(6), 1, 0 ns, x"0000", E_v);
                word(1, '1', cmd(9, 1, 1, 1), 0 ns);
                E2_v                    := ExpInit_c;
                E2_v.BusIdx             := 1;
                E2_v.Cw1                := cmd(9, 1, 1, 1);
                E2_v.TtIdx              := E_v.Rt1Idx + 2;
                E2_v.Flags(FlNoResp1_c) := '1';
                waitModel(1);
                checkRecord(E_v, "message followed by a contiguous command word");
                checkRecord(E2_v, "the command word as a message of its own");
                message(1, 40 us, cmd(6, 1, 2, 1), x"0000", 0, 8 us, stat(6), 1, 0 ns, x"0000", E_v);
                D_v                     := nextData(1);
                word(1, '0', D_v, 1 us);
                E2_v                    := expWord(1, E_v.Rt1Idx + 2, E_v.Rt1Idx + 1, '0', '0', "000", D_v);
                waitModel(1);
                checkRecord(E_v, "message followed by a data word after a gap of 1 us");
                checkRecord(E2_v, "the data word outside the message");

            elsif run("test_superseded") then
                log(ID_LOG_HDR, "TC-BM-08 command on the other bus during a message");
                doReset;
                enable(16#0300#, 1280, 16#0200#);

                for dir in 0 to 1 loop

                    for st in 0 to 5 loop
                        -- Message on bus A (dir 0) or B; command of the other bus at the chosen point
                        K_v  := dir;
                        M_v  := 1 - dir;
                        T0_v := now + 20 us;

                        case st is
                            when 0 =>
                                -- In the response window
                                message(K_v, 0 ns, cmd(5, 1, 1, 2), x"0000", 0, 10 us, stat(5), 2, 0 ns, x"0000", E_v,
                                        T0_v);
                                R_v := 22 us;
                            when 1 =>
                                -- Among the data words of the BC
                                message(K_v, 0 ns, cmd(5, 0, 1, 4), x"0000", 4, 8 us, stat(5), 0, 0 ns, x"0000", E_v,
                                        T0_v);
                                R_v := 50 us;
                            when 2 =>
                                -- After command word 1 of an RT to RT transfer, before its status word
                                message(K_v, 0 ns, cmd(7, 0, 3, 1), cmd(8, 1, 3, 1), 0, 8 us, stat(8), 1, 8 us,
                                        stat(7), E_v, T0_v);
                                R_v := 42 us;
                            when 3 =>
                                -- Among the data words of the RT
                                message(K_v, 0 ns, cmd(6, 1, 2, 4), x"0000", 0, 8 us, stat(6), 4, 0 ns, x"0000", E_v,
                                        T0_v);
                                R_v := 80 us;
                            when 4 =>
                                -- Before status word 2
                                message(K_v, 0 ns, cmd(7, 0, 3, 1), cmd(8, 1, 3, 1), 0, 6 us, stat(8), 1, 10 us,
                                        stat(7), E_v, T0_v);
                                R_v := 88 us;
                            when others =>
                                -- The RT stops after two of four data words
                                message(K_v, 0 ns, cmd(6, 1, 2, 4), x"0000", 0, 8 us, stat(6), 2, 0 ns, x"0000", E_v,
                                        T0_v);
                                E_v.Flags(FlCntLow_c) := '1';
                                R_v                   := 60 us;
                        end case;

                        E_v.Flags(FlSuperseded_c) := '1';
                        message(M_v, 0 ns, cmd(3, 0, 9, 1), x"0000", 1, 8 us, stat(3), 0, 0 ns, x"0000", E2_v, T0_v + R_v);
                        waitModel(K_v);
                        waitModel(M_v);
                        checkPair(E_v, E2_v, "direction " & to_string(dir) & ", point " & to_string(st));
                    end loop;

                end loop;

                -- A command on bus B swept cycle by cycle across the end of a message on bus A (decided when the wait
                -- for a further data word ends, 40H + rxLatency + 2 cycles after the word event of its last word, and
                -- followed by the 12 cycles of its header): "superseded" while the message is in progress, never after
                -- its end; one change over the sweep
                Late_v := false;

                for d in -12 to 20 loop
                    message(0, 30 us, cmd(6, 1, 2, 1), x"0000", 0, 8 us, stat(6), 1, 0 ns, x"0000", E_v);
                    waitSent(0, E_v.Rt1Idx + 1);
                    -- Word event of the command of bus B at the end of the message plus d cycles; that event comes
                    -- rxLatency after its reference crossing, 19.5 us after the start of its sync
                    T_v := TbBus_v.sentGet(0, E_v.Rt1Idx + 1).TRef + (2 * RxLat_c + 40 * H_c + 3 + d) * Period_c;
                    message(1, 0 ns, cmd(3, 0, 9, 1), x"0000", 1, 8 us, stat(3), 0, 0 ns, x"0000", E2_v,
                            T_v - 19.5 us - RxLat_c * Period_c);
                    waitModel(0);
                    waitModel(1);
                    readRecord(Rw_v, K_v, "end sweep " & to_string(d));
                    if K_v > 0 then
                        Taken_v                   := Rw_v(2)(FlSuperseded_c) = '1';
                        E_v.Flags(FlSuperseded_c) := Rw_v(2)(FlSuperseded_c);
                        matchRecord(Rw_v, E_v, "end sweep " & to_string(d) & ": the message of bus A");
                        consume(K_v);
                        check_value(Taken_v or d > -12, ERROR, "end sweep: superseded well before the end");
                        check_value(not Taken_v or d < 20, ERROR, "end sweep: not superseded well after the end");
                        check_value(not (Taken_v and Late_v), ERROR,
                                    "end sweep " & to_string(d) & ": superseded after an earlier command was not");
                        Late_v                    := Late_v or not Taken_v;
                    end if;
                    checkRecord(E2_v, "end sweep " & to_string(d) & ": the message of bus B");
                end loop;

            elsif run("test_outside_words") then
                log(ID_LOG_HDR, "TC-BM-09 words outside a message");
                doReset;
                enable(16#0300#, 1280, 16#0200#);

                for b in 0 to 1 loop
                    -- A data word alone, the first word of the bus: gap unknown
                    I0_v := nextIdx(b);
                    D_v  := nextData(b);
                    word(b, '0', D_v, 20 us);
                    waitModel(b);
                    checkRecord(expWord(b, I0_v, -1, '0', '0', "000", D_v), "bus " & to_string(b) & ", data word alone");

                    -- Three contiguous data words
                    for k in 0 to 2 loop
                        Cb_v    := '1' when k > 0 else '0';
                        Gp_v    := 40 us when k = 0 else 0 ns;
                        D_v     := nextData(b);
                        Ea_v(k) := expWord(b, I0_v + 1 + k, I0_v + k, '0', Cb_v, "000", D_v);
                        word(b, '0', D_v, Gp_v);
                    end loop;

                    waitModel(b);

                    for k in 0 to 2 loop
                        checkRecord(Ea_v(k), "bus " & to_string(b) & ", contiguous word " & to_string(k));
                    end loop;

                    -- An invalid word alone
                    badWord(b, '0', nextData(b), 40 us, 3);
                    waitModel(b);
                    checkRecord(expWord(b, -1, -2, '0', '0', "100", x"0000"), "bus " & to_string(b) & ", invalid word");
                    -- A word with command sync alone (a status word without its command) begins a message
                    message(b, 40 us, stat(4), x"0000", 0, 0 ns, x"0000", 0, 0 ns, x"0000", E_v);
                    E_v.Flags(FlNoResp1_c) := '1';
                    waitModel(b);
                    checkRecord(E_v, "bus " & to_string(b) & ", status word alone as a message");
                end loop;

                -- Not recorded with Cfg_BmOutside = '0'
                disable;
                TbCfgOutside <= '0';
                enable(16#0300#, 1280, 16#0200#);
                word(0, '0', nextData(0), 40 us);
                badWord(1, '0', nextData(1), 40 us, 3);
                waitModel(0);
                waitModel(1);
                checkNoRecord(50 us, "words outside a message with Cfg_BmOutside = '0'");

            elsif run("test_activity") then
                log(ID_LOG_HDR, "TC-BM-10 line activity without a word");
                doReset;
                enable(16#0300#, 1280, 16#0200#);

                for b in 0 to 1 loop

                    for p in 0 to 3 loop
                        R_v := Pulses_c(p) when p < 3 else (2 ** 16 + 1000) * Period_c;
                        pulse(b, 20 us, R_v);
                        waitModel(b);
                        wait for 5 us;
                        checkRecord(expAct(b, R_v), "bus " & to_string(b) & ", activity of " & to_string(R_v));
                    end loop;

                end loop;

                -- Two activities 0.65 us apart swept cycle by cycle across the end of a message (decided 40H + rxLatency
                -- + 2 cycles after the word event of its last word), whose header takes 12 cycles: an activity that
                -- comes while the one before it waits is lost and counted, without a sequence number (BM-RG-05). The
                -- events come 0.65 us apart, closer than the 12 cycles only at 16 MHz. Every activity is either
                -- recorded or counted as lost
                M_v := 0;

                for d in -16 to 16 loop
                    N_v := to_integer(unsigned(TbStatLost));
                    message(0, 30 us, cmd(6, 1, 2, 1), x"0000", 0, 8 us, stat(6), 1, 0 ns, x"0000", E_v);
                    waitSent(0, E_v.Rt1Idx + 1);
                    -- The event of an activity comes ActFall cycles after the end of its level
                    T_v := TbBus_v.sentGet(0, E_v.Rt1Idx + 1).TRef + (2 * RxLat_c + 40 * H_c + 3 + d) * Period_c;

                    for p in 0 to 1 loop
                        W_v             := tbWord('0', x"0000", 0 ns);
                        W_v.Fault       := TbFaultNoWord;
                        W_v.FaultTime   := 0.65 us;
                        W_v.GlitchAt    := 0 ns;
                        W_v.GlitchLen   := 0.2 us;
                        W_v.GlitchLevel := 1;
                        if p = 0 then
                            W_v.StartAt := T_v - 0.2 us - ActFall_c * Period_c;
                        end if;
                        TbBus_v.txPush(0, W_v);
                    end loop;

                    waitModel(0);
                    wait for 30 us;
                    K_v := to_integer(unsigned(TbStatLost)) - N_v;
                    check_value(K_v <= 1, ERROR, "header sweep " & to_string(d) & ": at most the second activity lost");
                    M_v := M_v + K_v;

                    -- The message record and the activity records in the order of their completion: an activity
                    -- before the end of the message is recorded before it
                    for p in 0 to 2 - K_v loop
                        readRecord(Rw_v, Q_v, "header sweep " & to_string(d));
                        exit when Q_v = 0;
                        if Rw_v(0)(15 downto 14) = "00" then
                            matchRecord(Rw_v, E_v, "header sweep " & to_string(d) & ": the message");
                        else
                            matchRecord(Rw_v, expAct(0, 0.2 us), "header sweep " & to_string(d) & ": an activity");
                        end if;
                        consume(Q_v);
                    end loop;

                end loop;

                if ClkFreqHz_g <= 16_000_000 then
                    check_value(M_v > 0, ERROR, "an activity lost while the one before it waited for the header");
                else
                    check_value(M_v, 0, ERROR, "no activity lost above 16 MHz");
                end if;

                -- A word with a sync error: a word record, no activity record
                badWord(0, '1', x"0000", 20 us, 0);
                waitModel(0);
                checkRecord(expWord(0, -1, -2, '1', '0', "001", x"0000"), "word with a sync error");
                checkNoRecord(50 us, "no activity record for a recognised sync half");
                -- Not recorded with Cfg_BmActivity = '0'
                disable;
                TbCfgActivity <= '0';
                enable(16#0300#, 1280, 16#0200#);
                pulse(0, 20 us, 3 us);
                pulse(1, 20 us, 3 us);
                waitModel(0);
                waitModel(1);
                checkNoRecord(50 us, "activity with Cfg_BmActivity = '0'");

            elsif run("test_filter") then
                log(ID_LOG_HDR, "TC-BM-11 filter table");
                doReset;

                -- Record bits: (5,0,1), (6,1,2), broadcast (31,0,4), mode commands of RT 9 (1,31), transmitter (8,1,3);
                -- interrupt bits: (6,1,2), (8,1,3); a double error in the word of (2,0,1)
                for k in 0 to 255 loop
                    TbMem_v.hostWrite(16#0200# + k, x"0000");
                end loop;

                TbMem_v.hostWrite(16#0200# + 5 * 4 + 0 + 0, x"0002");
                TbMem_v.hostWrite(16#0200# + 6 * 4 + 2 + 0, x"0004");
                TbMem_v.hostWrite(16#0200# + 31 * 4 + 0 + 0, x"0010");
                TbMem_v.hostWrite(16#0200# + 9 * 4 + 2 + 1, x"8000");
                TbMem_v.hostWrite(16#0200# + 8 * 4 + 2 + 0, x"0008");
                TbMem_v.hostWrite(16#0200# + 128 + 6 * 4 + 2 + 0, x"0004");
                TbMem_v.hostWrite(16#0200# + 128 + 8 * 4 + 2 + 0, x"0008");
                TbMem_v.setErr(16#0200# + 2 * 4 + 0 + 0, TbMemDouble);
                TbMem_v.setErr(16#0200# + 128 + 2 * 4 + 0 + 0, TbMemDouble);
                TbCfgFilter <= '1';
                enable(16#0300#, 1280, 16#0200#);
                K_v         := TbEv_v.count(TbEvRecord);
                message(0, 30 us, cmd(5, 0, 1, 1), x"0000", 1, 8 us, stat(5), 0, 0 ns, x"0000", E_v);
                message(0, 30 us, cmd(5, 0, 2, 1), x"0000", 1, 8 us, stat(5), 0, 0 ns, x"0000", E2_v);
                waitModel(0);
                checkRecord(E_v, "selected subaddress recorded");
                checkNoRecord(50 us, "another subaddress of the same RT not recorded");
                message(1, 30 us, cmd(6, 1, 2, 1), x"0000", 0, 8 us, stat(6), 1, 0 ns, x"0000", E_v);
                waitModel(1);
                checkRecord(E_v, "transmit command with its interrupt bit");
                clk(3);
                check_value(TbEv_v.count(TbEvRecord) - K_v, 1, ERROR, "one record event");
                message(0, 30 us, cmd(31, 0, 4, 2), x"0000", 2, 0 ns, x"0000", 0, 0 ns, x"0000", E_v);
                waitModel(0);
                checkRecord(E_v, "selected broadcast");
                message(0, 30 us, cmd(9, 1, 31, 2), x"0000", 0, 8 us, stat(9), 0, 0 ns, x"0000", E_v);
                message(0, 30 us, cmd(9, 1, 0, 2), x"0000", 0, 8 us, stat(9), 0, 0 ns, x"0000", E2_v);
                waitModel(0);
                checkRecord(E_v, "mode command on subaddress 31 selected");
                checkNoRecord(50 us, "mode command on subaddress 0 not selected");
                -- RT to RT selected by command word 2 (with its interrupt bit) and by command word 1
                message(1, 30 us, cmd(7, 0, 3, 1), cmd(8, 1, 3, 1), 0, 6 us, stat(8), 1, 8 us, stat(7), E_v);
                waitModel(1);
                checkRecord(E_v, "RT to RT selected by command word 2");
                clk(3);
                check_value(TbEv_v.count(TbEvRecord) - K_v, 2, ERROR, "record event of command word 2");
                message(1, 30 us, cmd(5, 0, 1, 1), cmd(4, 1, 1, 1), 0, 6 us, stat(4), 1, 8 us, stat(5), E_v);
                message(1, 30 us, cmd(4, 0, 9, 1), cmd(3, 1, 9, 1), 0, 6 us, stat(3), 1, 8 us, stat(4), E2_v);
                waitModel(1);
                checkRecord(E_v, "RT to RT selected by command word 1");
                checkNoRecord(50 us, "RT to RT not selected");
                -- Double error in a filter word: recorded with the flag, interrupt bit taken as set
                message(0, 30 us, cmd(2, 0, 1, 1), x"0000", 1, 8 us, stat(2), 0, 0 ns, x"0000", E_v);
                E_v.Flags(FlFilterErr_c) := '1';
                waitModel(0);
                checkRecord(E_v, "double error in the filter word");
                clk(3);
                check_value(TbEv_v.count(TbEvRecord) - K_v, 3, ERROR, "record event of the filter error");
                -- Words outside a message and activity: not filtered
                I0_v := nextIdx(0);
                D_v  := nextData(0);
                word(0, '0', D_v, 40 us);
                waitModel(0);
                checkRecord(expWord(0, I0_v, I0_v - 1, '0', '0', "000", D_v), "word outside a message not filtered");
                pulse(1, 30 us, 3 us);
                waitModel(1);
                wait for 5 us;
                checkRecord(expAct(1, 3 us), "activity not filtered");
                -- Filter off: every message recorded, no record events
                disable;
                TbCfgFilter <= '0';
                enable(16#0300#, 1280, 16#0200#);
                K_v         := TbEv_v.count(TbEvRecord);
                message(0, 30 us, cmd(5, 0, 2, 1), x"0000", 1, 8 us, stat(5), 0, 0 ns, x"0000", E_v);
                waitModel(0);
                checkRecord(E_v, "filter off: recorded");
                message(1, 30 us, cmd(6, 1, 2, 1), x"0000", 0, 8 us, stat(6), 1, 0 ns, x"0000", E_v);
                waitModel(1);
                checkRecord(E_v, "filter off: recorded without a record event");
                clk(3);
                check_value(TbEv_v.count(TbEvRecord), K_v, ERROR, "no record event with the filter off");

            elsif run("test_ring") then
                log(ID_LOG_HDR, "TC-BM-12 ring, read index, level, overflow");
                doReset;
                -- A ring of 64 words across memory word 8191: records across the end of the ring
                TbCfgIrqLevel <= std_logic_vector(to_unsigned(40, 13));
                enable(8192 - 30, 64, 16#0200#);
                K_v           := TbEv_v.count(TbEvLevel);

                for i in 0 to 7 loop
                    message(i mod 2, 10 us, cmd(3, 0, 1, 3), x"0000", 3, 8 us, stat(3), 0, 0 ns, x"0000", E_v);
                    waitModel(i mod 2);
                    checkRecord(E_v, "record " & to_string(i) & " in a ring of 64 words across word 8191");
                end loop;

                check_value(TbEv_v.count(TbEvLevel), K_v, ERROR, "no level event while the host keeps up");
                -- The host stops reading: level events at 45 and 60 unread words, then the ring is full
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
                check_value(TbEv_v.count(TbEvLevel) - N_v, 2, ERROR, "level events at 45 and 60 unread words");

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
                -- A ring of the whole memory
                disable;
                TbCfgIrqLevel <= (others => '1');
                enable(0, 8192, 0);
                message(0, 10 us, cmd(4, 1, 2, 2), x"0000", 0, 8 us, stat(4), 2, 0 ns, x"0000", E_v);
                waitModel(0);
                checkRecord(E_v, "ring of 8192 words");
                -- Records of 16 words in a ring of 64: three fit (63 free words), the fourth is one word too long
                disable;
                enable(16#0300#, 64, 16#0200#);
                N_v := to_integer(unsigned(TbStatLost));

                for i in 0 to 3 loop
                    message(1, 10 us, cmd(3, 0, 1, 4), x"0000", 4, 8 us, stat(3), 0, 0 ns, x"0000", Ea_v(i));
                    waitModel(1);
                    wait for 30 us;
                end loop;

                check_value(to_integer(unsigned(TbStatLost)) - N_v, 1, ERROR, "the fourth record of 16 words lost");
                check_value(to_integer(unsigned(TbStatWrIdx)), 48, ERROR, "three records in the ring");

                for i in 0 to 2 loop
                    checkRecord(Ea_v(i), "record " & to_string(i) & " of 16 words");
                end loop;

                -- Saturation of the lost count: a ring of 64 words that the host does not read takes ten activity
                -- records; the next 65590 activities of both buses are lost: the count stays at 0xFFFF, also for further
                -- losses, until the host clears it (BM-RG-03)
                disable;
                TbCmdLostClr <= '1';
                clk(1);
                TbCmdLostClr <= '0';
                enable(16#0300#, 64, 16#0200#);
                N_v          := 0;

                for blk in 0 to 163 loop

                    for b in 0 to 1 loop

                        for p in 0 to 199 loop
                            W_v             := tbWord('0', x"0000", 0 ns);
                            W_v.Fault       := TbFaultNoWord;
                            W_v.FaultTime   := 0.65 us;
                            W_v.GlitchAt    := 0 ns;
                            W_v.GlitchLen   := 0.2 us;
                            W_v.GlitchLevel := 1;
                            TbBus_v.txPush(b, W_v);
                        end loop;

                    end loop;

                    waitModel(0);
                    waitModel(1);
                    wait for 5 us;
                    N_v := N_v + 400;
                    if blk = 10 then
                        check_value(to_integer(unsigned(TbStatLost)), N_v - 10, ERROR,
                                    "every activity after the first ten lost");
                    end if;
                    -- The bus model logs at most 2048 words per bus: its logs restart while it is idle
                    if blk mod 4 = 3 then
                        TbBus_v.clear;
                    end if;
                end loop;

                check_value(TbStatLost, x"FFFF", ERROR, "lost count saturated after " & to_string(N_v - 10) & " losses");
                pulse(0, 5 us, 1 us);
                pulse(1, 5 us, 1 us);
                waitModel(0);
                waitModel(1);
                wait for 5 us;
                check_value(TbStatLost, x"FFFF", ERROR, "lost count stays saturated");
                clk(1);
                TbCmdLostClr <= '1';
                clk(1);
                TbCmdLostClr <= '0';
                clk(1);
                check_value(TbStatLost, x"0000", ERROR, "saturated lost count cleared");

            elsif run("test_own") then
                log(ID_LOG_HDR, "TC-BM-13 own words");
                doReset;
                TbBus_v.setEcho(0, true, 400 ns);
                enable(16#0300#, 1280, 16#0200#);
                -- A command of the model, the status word and two data words sent by the codec
                I0_v                 := nextIdx(0);
                word(0, '1', cmd(5, 1, 1, 2), 20 us);
                waitModel(0);
                wait for 6 us;
                Ea_v(0).Data(0 to 2) := (stat(5),
                                         nextData(0),
                                         nextData(0));
                txSend(Ea_v(0).Data(0 to 2), "100", 0);
                E_v                  := ExpInit_c;
                E_v.Cw1              := cmd(5, 1, 1, 2);
                E_v.TtIdx            := I0_v;
                E_v.St1              := stat(5);
                E_v.Rt1Idx           := -2;
                E_v.Data(0 to 1)     := Ea_v(0).Data(1 to 2);
                E_v.N                := 2;
                E_v.Flags(FlOwn_c)   := '1';
                checkRecord(E_v, "message with own words");
                -- An own data word outside a message
                wait for 40 us;
                Ea_v(0).Data(0) := nextData(0);
                txSend(Ea_v(0).Data(0 to 0), "0", 0);
                E_v             := expWord(0, -1, -2, '0', '0', "000", Ea_v(0).Data(0), '1');
                checkRecord(E_v, "own word outside a message");
                -- A mode command answered by an own status word alone
                I0_v               := nextIdx(0);
                word(0, '1', cmd(5, 1, 31, 2), 40 us);
                waitModel(0);
                wait for 6 us;
                Ea_v(0).Data(0)    := stat(5);
                txSend(Ea_v(0).Data(0 to 0), "1", 0);
                E_v                := ExpInit_c;
                E_v.Cw1            := cmd(5, 1, 31, 2);
                E_v.TtIdx          := I0_v;
                E_v.St1            := stat(5);
                E_v.Rt1Idx         := -2;
                E_v.Flags(FlOwn_c) := '1';
                checkRecord(E_v, "mode command with an own status word alone");

            elsif run("test_buffer_errors") then
                log(ID_LOG_HDR, "TC-BM-14 errors in the message buffer");
                doReset;
                enable(16#0300#, 1280, 16#0200#);

                for b in 0 to 1 loop

                    for e in 1 to 2 loop
                        -- Codeword bit 3 is data bit 0, bit 5 data bit 1 (olo_ft_pkg_ecc): the injection goes into the
                        -- next write of the buffer, the first data word of the message
                        message(b, 30 us, cmd(6, 1, 2, 3), x"0000", 0, 8 us, stat(6), 3, 0 ns, x"0000", E_v);
                        waitSent(b, E_v.Rt1Idx);
                        TbErrFlip             <= (others => '0');
                        TbErrFlip(22 * b + 3) <= '1';
                        TbErrFlip(22 * b + 5) <= '1' when e = 2 else '0';
                        TbErrValid(b)         <= '1';
                        clk(1);
                        TbErrValid(b)         <= '0';
                        if e = 2 then
                            E_v.Data(0)           := E_v.Data(0) xor x"0003";
                            E_v.Flags(FlBufErr_c) := '1';
                        end if;
                        waitModel(b);
                        checkRecord(E_v, "bus " & to_string(b) & ", " & to_string(e) & " bit error in data word 0");
                    end loop;

                end loop;

                -- A double error in a word of a word record other than word 0: the writer copies word 0 last, so bit 6 of
                -- word 0 marks the record although word 0 itself is read without an error (BM-FT-03). The six words of
                -- the record go into the buffer in the cycles after the word event; the injection is latched after the
                -- first of them
                for b in 0 to 1 loop
                    I0_v                  := nextIdx(b);
                    D_v                   := nextData(b);
                    word(b, '0', D_v, 40 us);
                    waitSent(b, I0_v);
                    T_v                   := TbBus_v.sentGet(b, I0_v).TRef + (RxLat_c + 4) * Period_c;
                    wait for T_v - now;
                    wait until rising_edge(TbClk);
                    TbErrFlip             <= (others => '0');
                    TbErrFlip(22 * b + 3) <= '1';
                    TbErrFlip(22 * b + 5) <= '1';
                    TbErrValid(b)         <= '1';
                    clk(1);
                    TbErrValid(b)         <= '0';
                    waitModel(b);
                    readRecord(Rw_v, K_v, "bus " & to_string(b) & ", double error in a word record");
                    if K_v > 0 then
                        check_value(Rw_v(0), "01" & std_logic_vector(to_unsigned(b, 1)) & "000000" & "1" & "000000", ERROR,
                                    "bus " & to_string(b) & ": word 0 of the word record with the buffer error");
                        check_value(to_integer(unsigned(Rw_v(1))), SeqExp_v mod 65536, ERROR,
                                    "bus " & to_string(b) & ": sequence number");
                        SeqExp_v := SeqExp_v + 1;
                        check_value(Rw_v(2) = D_v or Rw_v(2) = (D_v xor x"0003"), ERROR,
                                    "bus " & to_string(b) & ": the word as read");
                        consume(K_v);
                    end if;
                end loop;

            elsif run("test_throughput") then
                log(ID_LOG_HDR, "TC-BM-15 throughput");
                doReset;
                TbMem_v.setWait(TbWaitWorst);
                enable(16#0100#, 8000, 16#0000#);
                -- Per bus and word time a message record or a word record, and an activity record: alternately a
                -- broadcast mode command and a data word outside a message, each after a gap of 4 us with a pulse
                N_v := 0;

                for i in 0 to 39 loop

                    for b in 0 to 1 loop
                        if i mod 2 = 0 then
                            word(b, '1', cmd(31, 1, 31, 1), 1 us);
                        else
                            word(b, '0', nextData(b), 1 us);
                        end if;
                        pulse(b, 0.5 us, 1 us);
                    end loop;

                    N_v := N_v + 4;
                end loop;

                waitModel(0);
                waitModel(1);
                wait for 100 us;
                check_value(TbStatLost, x"0000", ERROR, "no record lost");
                check_value(to_integer(unsigned(TbStatSeq)), N_v, ERROR, "every record written");

                -- Walk the ring: record types and consecutive sequence numbers
                for i in 0 to N_v - 1 loop
                    readRecord(Rw_v, K_v, "throughput record " & to_string(i));
                    exit when K_v = 0;
                    check_value(to_integer(unsigned(Rw_v(1))), i, ERROR, "sequence number " & to_string(i));
                    consume(K_v);
                end loop;

                -- A burst of activity, levels of 0.2 us every 0.65 us: at 16 MHz faster than the writer copies their
                -- records, so records are lost for want of a slot, without a sequence number (BM-RG-05)
                M_v := to_integer(unsigned(TbStatSeq));
                K_v := TbEv_v.count(TbEvOverflow);

                for i in 0 to 59 loop
                    W_v             := tbWord('0', x"0000", 0 ns);
                    W_v.Fault       := TbFaultNoWord;
                    W_v.FaultTime   := 0.65 us;
                    W_v.GlitchAt    := 0 ns;
                    W_v.GlitchLen   := 0.2 us;
                    W_v.GlitchLevel := 1;
                    TbBus_v.txPush(0, W_v);
                end loop;

                waitModel(0);
                wait for 100 us;
                if ClkFreqHz_g <= 16_000_000 then
                    check_value(to_integer(unsigned(TbStatLost)) > 0, ERROR, "records of the burst lost");
                    check_value(TbEv_v.count(TbEvOverflow) > K_v, ERROR, "overflow event for the burst");
                else
                    check_value(TbStatLost, x"0000", ERROR, "no record of the burst lost");
                end if;
                check_value(to_integer(unsigned(TbStatSeq)) - M_v + to_integer(unsigned(TbStatLost)), 60, ERROR,
                            "every activity either written with a sequence number or counted as lost");

                for i in 0 to to_integer(unsigned(TbStatSeq)) - M_v - 1 loop
                    readRecord(Rw_v, K_v, "burst record " & to_string(i));
                    exit when K_v = 0;
                    check_value(to_integer(unsigned(Rw_v(1))), M_v + i, ERROR,
                                "consecutive sequence numbers in the burst");
                    consume(K_v);
                end loop;

                -- A partner that holds the memory port for longer than a word time: three activity records and then a
                -- message with a data word take the four slots of bus A while the writer waits on its first write; a
                -- message with a data word and a word outside a message on bus A are then lost, counted, without a
                -- sequence number (BM-RG-05), and the lost data word leaves the slot of the waiting message unchanged.
                -- When the port serves again, the four records are written and the next record has the next number
                disable;
                TbMem_v.setWait(TbWaitNone);
                enable(16#0100#, 8000, 16#0000#);
                TbMem_v.setWait(TbWaitStop);
                N_v := to_integer(unsigned(TbStatLost));
                K_v := TbEv_v.count(TbEvOverflow);

                for i in 0 to 2 loop
                    pulse(0, 10 us, 1 us);
                end loop;

                waitModel(0);
                message(0, 30 us, cmd(5, 1, 2, 1), x"0000", 0, 8 us, stat(5), 1, 0 ns, x"0000", E2_v);
                message(0, 30 us, cmd(6, 1, 2, 1), x"0000", 0, 8 us, stat(6), 1, 0 ns, x"0000", E_v);
                word(0, '0', nextData(0), 40 us);
                waitModel(0);
                wait for 50 us;
                check_value(to_integer(unsigned(TbStatLost)) - N_v, 2, ERROR, "the message and the word lost");
                check_value(TbEv_v.count(TbEvOverflow) - K_v, 2, ERROR, "two overflow events");
                check_value(TbStatWrIdx, "0000000000000", ERROR, "nothing written while the port is held");
                TbMem_v.setWait(TbWaitNone);

                for i in 0 to 2 loop
                    checkRecord(expAct(0, 1 us), "activity record " & to_string(i) & " held while the port was held");
                end loop;

                checkRecord(E2_v, "message record held while the port was held, with its own data word");

                message(1, 30 us, cmd(4, 1, 2, 1), x"0000", 0, 8 us, stat(4), 1, 0 ns, x"0000", E_v);
                waitModel(1);
                checkRecord(E_v, "next record after the losses: the next sequence number");

            elsif run("test_disable") then
                log(ID_LOG_HDR, "TC-BM-16 deactivation during a message and during the record writing");
                doReset;
                enable(16#0300#, 1280, 16#0200#);
                -- During a message: no record
                message(0, 30 us, cmd(6, 1, 2, 3), x"0000", 0, 8 us, stat(6), 3, 0 ns, x"0000", E_v);
                waitSent(0, E_v.Rt1Idx);
                disable;
                waitModel(0);
                wait for 50 us;
                check_value(TbStatWrIdx, "0000000000000", ERROR, "no record of a message ended by the deactivation");

                -- Deactivated after the status word and active again during the data words: the message in progress
                -- is discarded (no words outside a message recorded here)
                disable;
                TbCfgOutside <= '0';
                enable(16#0300#, 1280, 16#0200#);
                message(0, 30 us, cmd(6, 1, 2, 3), x"0000", 0, 8 us, stat(6), 3, 0 ns, x"0000", E_v);
                waitSent(0, E_v.Rt1Idx);
                wait for 25 us;
                disable;
                TbCfgEn      <= '1';
                clk(3);
                waitModel(0);
                checkNoRecord(50 us, "message in progress at a re-activation");
                disable;
                TbCfgOutside <= '1';

                -- During the record writing, at every cycle of the copy of a record of 15 words
                for k in 0 to 24 loop
                    enable(16#0300#, 1280, 16#0200#);
                    N_v     := TbMem_v.wrCount;
                    message(0, 30 us, cmd(5, 0, 1, 3), x"0000", 3, 8 us, stat(5), 0, 0 ns, x"0000", E_v);
                    waitModel(0);
                    waitWrites(N_v);
                    clk(k);
                    TbCfgEn <= '0';
                    clk(30);
                    M_v     := to_integer(unsigned(TbStatWrIdx));
                    check_value(M_v = 0 or M_v = 15, ERROR,
                                "write index " & to_string(M_v) & " after a deactivation " & to_string(k) &
                                " cycles into the copy: 0 or 15");
                    wait for 20 us;
                    check_value(to_integer(unsigned(TbStatWrIdx)), M_v, ERROR, "write index kept while inactive");
                end loop;

                -- The BC becoming active: the same
                enable(16#0300#, 1280, 16#0200#);
                message(1, 30 us, cmd(6, 1, 2, 3), x"0000", 0, 8 us, stat(6), 3, 0 ns, x"0000", E_v);
                waitSent(1, E_v.Rt1Idx);
                TbBcActive <= '1';
                clk(3);
                check_value(TbStatActive, '0', ERROR, "inactive while the BC is active");
                waitModel(1);
                wait for 50 us;
                check_value(TbStatWrIdx, "0000000000000", ERROR, "no record while the BC is active");
                TbBcActive <= '0';
                clk(3);
                check_value(TbStatActive, '1', ERROR, "active again");
                RdPos_v    := 0;
                SeqExp_v   := 0;
                message(1, 30 us, cmd(6, 1, 2, 1), x"0000", 0, 8 us, stat(6), 1, 0 ns, x"0000", E_v);
                waitModel(1);
                checkRecord(E_v, "first record after the activation, at index 0 with number 0");

                -- The deactivation swept cycle by cycle across the completion of a record, in the cycles before its first
                -- write (memory without waits; the first write measured on a record of the same timing): the record is
                -- written whole or not at all
                disable;
                TbMem_v.setWait(TbWaitNone);
                enable(16#0300#, 1280, 16#0200#);
                N_v := TbMem_v.wrCount;
                message(0, 30 us, cmd(5, 0, 1, 3), x"0000", 3, 8 us, stat(5), 0, 0 ns, x"0000", E_v);
                waitModel(0);
                waitWrites(N_v);
                R_v := TbMem_v.wrTime(N_v) - TbBus_v.sentGet(0, E_v.Rt1Idx).TRef;
                checkRecord(E_v, "record of the measurement");

                for k in 1 to 24 loop
                    disable;
                    enable(16#0300#, 1280, 16#0200#);
                    message(0, 30 us, cmd(5, 0, 1, 3), x"0000", 3, 8 us, stat(5), 0, 0 ns, x"0000", E_v);
                    waitSent(0, E_v.Rt1Idx);
                    wait for TbBus_v.sentGet(0, E_v.Rt1Idx).TRef + R_v - k * Period_c - Period_c / 2 - now;
                    TbCfgEn <= '0';
                    clk(30);
                    M_v     := to_integer(unsigned(TbStatWrIdx));
                    check_value(M_v = 0 or M_v = 15, ERROR,
                                "write index " & to_string(M_v) & " after a deactivation " & to_string(k) &
                                " cycles before the first write: 0 or 15");
                end loop;

                -- The deactivation swept across the filter reads of a record, the BM active again two cycles later: the
                -- responses of the reads in flight are dropped, and the next records are filtered by their own reads.
                -- Filter table: only (5, 0, 1) recorded
                for k in 0 to 255 loop
                    TbMem_v.hostWrite(16#0200# + k, x"0000");
                end loop;

                TbMem_v.hostWrite(16#0200# + 5 * 4, x"0002");
                disable;
                TbCfgFilter <= '1';
                enable(16#0300#, 1280, 16#0200#);
                N_v         := TbMem_v.rdCount;
                message(0, 30 us, cmd(5, 0, 1, 3), x"0000", 3, 8 us, stat(5), 0, 0 ns, x"0000", E_v);
                T0_v        := now;

                while TbMem_v.rdCount = N_v and now - T0_v < 2 ms loop
                    wait until rising_edge(TbClk);
                end loop;

                R_v := now - TbBus_v.sentGet(0, E_v.Rt1Idx).TRef;
                checkRecord(E_v, "selected record of the measurement");

                for k in -2 to 6 loop
                    disable;
                    enable(16#0300#, 1280, 16#0200#);
                    message(0, 30 us, cmd(5, 0, 1, 3), x"0000", 3, 8 us, stat(5), 0, 0 ns, x"0000", E_v);
                    waitSent(0, E_v.Rt1Idx);
                    wait for TbBus_v.sentGet(0, E_v.Rt1Idx).TRef + R_v + k * Period_c - Period_c / 2 - now;
                    TbCfgEn <= '0';
                    clk(2);
                    TbCfgEn <= '1';
                    clk(3);
                    message(0, 30 us, cmd(6, 0, 1, 1), x"0000", 1, 8 us, stat(6), 0, 0 ns, x"0000", E2_v);
                    message(0, 30 us, cmd(5, 0, 1, 1), x"0000", 1, 8 us, stat(5), 0, 0 ns, x"0000", E3_v);
                    waitModel(0);
                    checkRecord(E3_v, "filter reads " & to_string(k) & " cycles from the first: the next selected " &
                                      "record, the one before it not selected");
                end loop;

                disable;
                TbCfgFilter <= '0';

                -- The deactivation swept across the loss of an activity for want of a slot (the memory port held, four
                -- activity records in the slots of bus A): the loss counted only when it comes before the deactivation
                enable(16#0300#, 1280, 16#0200#);
                TbMem_v.setWait(TbWaitStop);
                N_v := to_integer(unsigned(TbStatLost));

                for i in 0 to 3 loop
                    pulse(0, 10 us, 1 us);
                end loop;

                waitModel(0);
                wait for 5 us;
                check_value(to_integer(unsigned(TbStatLost)), N_v, ERROR, "four activity records in the four slots");
                T0_v := now + 20 us;
                pulseAt(0, T0_v);

                while to_integer(unsigned(TbStatLost)) = N_v and now - T0_v < 1 ms loop
                    wait until rising_edge(TbClk);
                end loop;

                check_value(to_integer(unsigned(TbStatLost)), N_v + 1, ERROR, "the fifth activity lost");
                R_v    := now - T0_v;
                TbMem_v.setWait(TbWaitNone);
                Late_v := false;

                for k in -4 to 4 loop
                    disable;
                    enable(16#0300#, 1280, 16#0200#);
                    TbMem_v.setWait(TbWaitStop);

                    for i in 0 to 3 loop
                        pulse(0, 10 us, 1 us);
                    end loop;

                    waitModel(0);
                    wait for 5 us;
                    N_v  := to_integer(unsigned(TbStatLost));
                    T0_v := now + 20 us;
                    pulseAt(0, T0_v);
                    -- k = 0: Stat_BmActive falls at the edge after which the loss is decided
                    fallAt(T0_v + R_v + (k - 1) * Period_c - Period_c / 2, N_v, Taken_v,
                           "slot loss, deactivation at " & to_string(k));
                    check_value(not Taken_v or k > -4, ERROR, "slot loss: not counted well before the loss");
                    check_value(Taken_v or k < 4, ERROR, "slot loss: counted well after the loss");
                    check_value(Taken_v or not Late_v, ERROR, "slot loss: not counted after a later deactivation was");
                    Late_v := Late_v or Taken_v;
                    TbMem_v.setWait(TbWaitNone);
                end loop;

                -- The same across the cycle in which a record that does not fit into the ring is lost (a ring of 64
                -- words with four records of 15 words; the fifth does not fit)
                disable;
                enable(16#0300#, 64, 16#0200#);

                for i in 0 to 3 loop
                    message(0, 30 us, cmd(5, 0, 1, 3), x"0000", 3, 8 us, stat(5), 0, 0 ns, x"0000", Ea_v(i));
                end loop;

                waitModel(0);
                wait for 30 us;
                N_v  := to_integer(unsigned(TbStatLost));
                message(0, 30 us, cmd(5, 0, 1, 3), x"0000", 3, 8 us, stat(5), 0, 0 ns, x"0000", E_v);
                waitSent(0, E_v.Rt1Idx);
                T0_v := now;

                while to_integer(unsigned(TbStatLost)) = N_v and now - T0_v < 1 ms loop
                    wait until rising_edge(TbClk);
                end loop;

                R_v    := now - TbBus_v.sentGet(0, E_v.Rt1Idx).TRef;
                Late_v := false;

                for k in -4 to 4 loop
                    disable;
                    enable(16#0300#, 64, 16#0200#);

                    for i in 0 to 3 loop
                        message(0, 30 us, cmd(5, 0, 1, 3), x"0000", 3, 8 us, stat(5), 0, 0 ns, x"0000", Ea_v(i));
                    end loop;

                    waitModel(0);
                    wait for 30 us;
                    N_v    := to_integer(unsigned(TbStatLost));
                    message(0, 30 us, cmd(5, 0, 1, 3), x"0000", 3, 8 us, stat(5), 0, 0 ns, x"0000", E_v);
                    waitSent(0, E_v.Rt1Idx);
                    fallAt(TbBus_v.sentGet(0, E_v.Rt1Idx).TRef + R_v + (k - 1) * Period_c - Period_c / 2, N_v, Taken_v,
                           "ring full, deactivation at " & to_string(k));
                    check_value(not Taken_v or k > -4, ERROR, "ring full: not counted well before the loss");
                    check_value(Taken_v or k < 4, ERROR, "ring full: counted well after the loss");
                    check_value(Taken_v or not Late_v, ERROR, "ring full: not counted after a later deactivation was");
                    Late_v := Late_v or Taken_v;
                end loop;

            elsif run("test_bench_checks") then
                log(ID_LOG_HDR, "TC-BM-17 checks of the testbench: each check fires");
                doReset;
                -- The memory model flags a write outside the ring: its ring is one word shorter than the record
                enable(16#0300#, 1280, 16#0200#);
                TbMem_v.setRegions(16#0300#, 12, 16#0200#);
                increment_expected_alerts_and_stop_limit(ERROR, 1);
                message(0, 30 us, cmd(5, 0, 1, 1), x"0000", 1, 8 us, stat(5), 0, 0 ns, x"0000", E_v);
                waitModel(0);
                checkRecord(E_v, "record of 13 words, the model's ring of 12 words");
                -- The memory model flags a read outside the filter table: its table is elsewhere
                disable;
                TbCfgFilter <= '1';
                enable(16#0300#, 1280, 16#0200#);
                TbMem_v.setRegions(16#0300#, 1280, 16#0400#);
                increment_expected_alerts_and_stop_limit(ERROR, 2);
                message(0, 30 us, cmd(5, 0, 1, 1), x"0000", 1, 8 us, stat(5), 0, 0 ns, x"0000", E_v);
                waitModel(0);
                wait for 50 us;
                disable;
                TbCfgFilter <= '0';
                -- The record checker flags a wrong word, a missing record and an extra record
                enable(16#0300#, 1280, 16#0200#);
                message(1, 30 us, cmd(6, 1, 2, 2), x"0000", 0, 8 us, stat(6), 2, 0 ns, x"0000", E_v);
                E_v.Data(1) := not E_v.Data(1);
                waitModel(1);
                increment_expected_alerts_and_stop_limit(ERROR, 1);
                checkRecord(E_v, "record with one data word changed in the expectation");
                increment_expected_alerts_and_stop_limit(ERROR, 1);
                checkRecord(E_v, "record that never comes");
                message(1, 30 us, cmd(6, 1, 2, 1), x"0000", 0, 8 us, stat(6), 1, 0 ns, x"0000", E_v);
                waitModel(1);
                increment_expected_alerts_and_stop_limit(ERROR, 1);
                checkNoRecord(50 us, "a record that comes where none is expected");

            end if;
        end loop;

        o1553TestEnd(runner);
        wait;
    end process;

end architecture;
