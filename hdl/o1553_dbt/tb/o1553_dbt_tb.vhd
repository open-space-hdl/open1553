---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Test sequence of the data block transfer engine of the RT (DB-1): the test cases TC-DB-01 to
-- TC-DB-14 of the verification plan. The BC side of the protocol is the protocol model of tb/; the
-- records in the ring are checked against the block record of the architecture (section 4.2).
--
-- Documentation: hdl/o1553_dbt/docs/verification_plan.md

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
    use work.o1553_tb_pkg.all;
    use work.o1553_tb_bus_pkg.all;
    use work.o1553_tb_bus_var_pkg.all;
    use work.o1553_tb_msg_pkg.all;
    use work.o1553_tb_dbt_pkg.all;
    use work.o1553_dbt_tb_pkg.all;
    use work.o1553_dbt_tb_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_dbt_tb is
    generic (
        runner_cfg   : string;
        ClkFreqHz_g  : positive := 100_000_000;
        SyncStages_g : positive := 2;
        MemLatency_g : positive := 3;
        -- Load of the DB-1 port: 0 random holds, 1 the ports of higher priority at their limits without the BM,
        -- 2 with the BM (architecture section 7)
        Load_g       : natural  := 0
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_dbt_tb is

    constant Period_c   : time     := 1 sec / ClkFreqHz_g;
    constant Mhz_c      : positive := ClkFreqHz_g / 1_000_000;
    -- A word time of 20 us in clock cycles (40 H)
    constant WordT_c    : positive := 20 * Mhz_c;
    -- The RT under test, bus A, the shortest intermessage gap (MIL 4.3.3.7)
    constant Rt_c       : natural := 5;
    constant B_c        : natural := 0;
    constant Gap_c      : time    := 4 us;
    -- A frame that holds a block of 1024 bytes and its DTD (ECSS 8.6.1.1m): 16 receive messages of 32 words at the
    -- shortest gap take at most 16 x 696 us, the DTD and the frame synchronization message 140 us more
    constant StdFrame_c : time := 12 ms;
    -- The words of a message are taken before the next message to its subaddress can be published: at the shortest
    -- gap, the gap, the command, one data word, the response time and the status word (DB-TM-02, DB-TM-04)
    constant Publish_c  : time := 68 us;

    -- T_min of the timing configurations (architecture section 7): the earliest start of the first message of a
    -- frame to a data block subaddress after the end of the frame synchronization message; the shortest gap without
    -- the BM, and beside the BM at 20 MHz the values of the table of the architecture for the latencies 3 and 8
    function tMin (
        load : natural;
        lat  : positive) return time is
    begin
        if load = 2 and lat = 8 then
            return 52 us;
        elsif load = 2 then
            return 32 us;
        end if;
        return 4 us;
    end function;

    constant TMin_c : time := tMin(Load_g, MemLatency_g);

    -- Regions of the bench: ring and acquisition buffer in the region the RT leaves (its event log is not used)
    constant Ring0_c : natural := 16#0200#;
    constant Acq0_c  : natural := 16#0C00#;

    -- Results and states (architecture section 3.3)
    constant DiDelivered_c : std_logic_vector(2 downto 0) := "001";
    constant DiIncompl_c   : std_logic_vector(2 downto 0) := "010";
    constant DiLength_c    : std_logic_vector(2 downto 0) := "011";
    constant DiRingFull_c  : std_logic_vector(2 downto 0) := "100";
    constant DiNoNew_c     : std_logic_vector(2 downto 0) := "101";
    constant DiUnsupp_c    : std_logic_vector(2 downto 0) := "110";
    constant DiReset_c     : std_logic_vector(2 downto 0) := "111";
    constant AqResetOut_c  : std_logic_vector(1 downto 0) := "00";
    constant AqIdle_c      : std_logic_vector(1 downto 0) := "01";
    constant AqPrepare_c   : std_logic_vector(1 downto 0) := "10";
    constant AqOutst_c     : std_logic_vector(1 downto 0) := "11";
    constant ArCompleted_c : std_logic_vector(2 downto 0) := "001";
    constant ArSuccess_c   : std_logic_vector(2 downto 0) := "010";
    constant ArFail_c      : std_logic_vector(2 downto 0) := "011";
    constant ArReset_c     : std_logic_vector(2 downto 0) := "100";
    constant ArDed_c       : std_logic_vector(2 downto 0) := "101";

    type NatArr_t is array (natural range <>) of natural;

    -- Mode 1 subaddresses outside 11 to 26; block sizes (TC-DB-01 to TC-DB-03, TC-DB-06, TC-DB-07)
    constant M1Bad_c  : NatArr_t(0 to 3) := (2, 10, 27, 28);
    constant Sizes0_c : NatArr_t(0 to 6) := (1, 63, 64, 65, 127, 1023, 1024);
    constant Sizes1_c : NatArr_t(0 to 6) := (1, 63, 64, 65, 1024, 2048, 4096);
    constant SizesA_c : NatArr_t(0 to 4) := (1, 63, 64, 65, 1024);
    constant SizesM_c : NatArr_t(0 to 6) := (1, 63, 64, 65, 1024, 2048, 4096);

begin

    i_th : entity work.o1553_dbt_th
        generic map (
            ClkFreqHz_g  => ClkFreqHz_g,
            SyncStages_g => SyncStages_g,
            MemLatency_g => MemLatency_g
        );

    test_runner_watchdog(runner, 2000 ms);

    p_seq : process is
        variable Seed_v    : natural := 17 + Mhz_c + 100 * MemLatency_g + 1000 * Load_g;
        variable Blk_v     : TbDataArr_t(0 to 2047);
        variable Got_v     : TbDataArr_t(0 to 2047);
        variable Frame_v   : natural := 0;
        -- Ring of the test: base, size, the read position of the host, the next sequence number
        variable RBase_v   : natural;
        variable RSize_v   : natural;
        variable RdPos_v   : natural;
        variable Seq_v     : natural;
        variable AqBase_v  : natural;
        variable Ok_v      : boolean;
        variable Pw_v      : TbPw_t;
        variable Dtd_v     : TbPw_t;
        variable Atr_v     : TbPw_t;
        variable Atc_v     : TbPw_t;
        variable Dbc_v     : natural := 0;
        variable Abc_v     : natural := 0;
        variable N_v       : natural;
        variable K_v       : natural;
        variable W_v       : std_logic_vector(15 downto 0);
        variable T_v       : time;
        variable C_v       : natural;
        variable N0_v      : natural;
        variable N1_v      : natural;
        variable P_v       : natural;
        variable Pub_v     : natural;
        variable St_v      : std_logic_vector(15 downto 0);
        -- The last block delivered and the frame of its evaluation
        variable LastDtd_v : TbPw_t;
        variable LastFrm_v : natural := 0;
        variable Dtd2_v    : TbPw_t;
        -- Log index of the status word of a transmit command queued by txCommand
        variable RxIdx_v   : natural;

        procedure clk (n : natural := 1) is
        begin

            for i in 1 to n loop
                wait until rising_edge(TbClk);
            end loop;

        end procedure;

        -- Log message at a whole nanosecond: UVVM shows one decimal of the time
        procedure seqNote (msg : string) is
        begin
            if now mod 1 ns /= 0 ns then
                wait for 1 ns - now mod 1 ns;
            end if;
            log(ID_SEQUENCER, msg);
        end procedure;

        -- Words of a block: they depend on every bit of their index and on the seed
        procedure fillBlock (
            n    : natural;
            seed : natural) is
        begin

            for i in 0 to n - 1 loop
                Blk_v(i) := std_logic_vector(to_unsigned((i * 40503 + seed * 7919 + 4321) mod 65536, 16));
            end loop;

        end procedure;

        function sl (b : boolean) return std_logic is
        begin
            if b then
                return '1';
            end if;
            return '0';
        end function;

        -- Load of the DB-1 port: as the configuration sets it (busy < 0), or a window of a word time whose first busy
        -- cycles serve the ports of higher priority (busy = a word time: the port held)
        procedure setLoad (busy : integer := -1) is
        begin
            if busy >= 0 then
                TbLoad     <= TbLoadWindow;
                TbLoadWin  <= WordT_c;
                TbLoadBusy <= busy;
            else

                case Load_g is

                    when 1 =>
                        TbLoad     <= TbLoadWindow;
                        TbLoadWin  <= WordT_c;
                        TbLoadBusy <= 20;

                    when 2 =>
                        TbLoad     <= TbLoadWindow;
                        TbLoadWin  <= WordT_c;
                        TbLoadBusy <= 260;

                    when others =>
                        TbLoad <= TbLoadRandom;

                end case;

            end if;
            wait until rising_edge(TbClk);
        end procedure;

        -- Waits until the memory takes a read of DB-1 from word addr
        procedure waitDbRead (
            addr : natural;
            tag  : string) is
        begin
            wait until TbDbRdNum'event and TbDbRdAddr = addr for 5 ms;
            check_value(TbDbRdAddr, addr, ERROR, tag & ": read of DB-1 from the word");
        end procedure;

        -- A transmit command of the BC to subaddress sa with n words, queued and sent; the test sequence acts while
        -- the RT answers (RxIdx_v: the log index of its status word)
        procedure txCommand (
            sa : natural;
            n  : natural) is
        begin
            if tbSentCount(B_c) > TbLog_c - 200 or tbRxCount(B_c) > TbLog_c - 200 then
                TbBus_v.clear;
            end if;
            RxIdx_v := tbRxCount(B_c);
            tbSendCmd(B_c, tbCmd(Rt_c, '1', sa, n), Gap_c);
            tbWaitSent(B_c, 1 ms);
        end procedure;

        -- The answer to the command of txCommand: the status word and n data words, the first of them equal to the
        -- words of expd
        procedure txAnswer (
            expd : TbDataArr_t;
            n    : natural;
            tag  : string) is
            variable D_v : std_logic_vector(15 downto 0);
        begin
            tbWaitRx(B_c, RxIdx_v, n + 1, 1 ms, Ok_v);
            check_value(Ok_v, ERROR, tag & ": answered");
            wait for 2 us;

            for i in 0 to minimum(n, expd'length) - 1 loop
                D_v := tbRxWord(B_c, RxIdx_v + 1 + i).Data;
                if D_v /= expd(expd'low + i) then
                    check_value(D_v, expd(expd'low + i), ERROR, tag & ": data word " & to_string(i));
                end if;
            end loop;

        end procedure;

        -- Reset of the bench and of DB-1; DB-1 is enabled with the given ring, acquisition buffer and mode 1
        -- configuration; the activation reads the counts and writes the DTC and the ATR of the RT reset
        procedure doReset (
            ringBase : natural   := Ring0_c;
            ringSize : natural   := 1024;
            acqBase  : natural   := Acq0_c;
            acqWords : natural   := 1024;
            m1En     : std_logic := '0';
            m1Sa     : natural   := 11;
            enable   : boolean   := true) is
        begin
            TbRst          <= '1';
            TbCfgEn        <= '0';
            TbMemInitDone  <= '0';
            TbBcActive     <= '0';
            TbCfgRtEn      <= '1';
            TbCfgRespTime  <= std_logic_vector(to_unsigned(6 * Mhz_c, 16));
            TbCfgM1En      <= m1En;
            TbCfgM1Sa      <= std_logic_vector(to_unsigned(m1Sa, 5));
            TbCfgRingBase  <= std_logic_vector(to_unsigned(ringBase, 13));
            TbCfgRingSize  <= std_logic_vector(to_unsigned(ringSize, 14));
            TbCfgRdIdx     <= (others => '0');
            TbCfgAcqBase   <= std_logic_vector(to_unsigned(acqBase, 13));
            TbCmdAcqSubmit <= '0';
            TbCmdAcqReset  <= '0';
            TbCmdClr       <= '0';
            TbRtWait       <= Load_g = 0;
            setLoad;
            clk(5);
            Seed_v         := Seed_v + 1;
            TbMem_v.clear(Seed_v mod 1000);
            TbMem_v.setRegions(ringBase, minimum(8192, maximum(64, ringSize)), acqBase, acqWords);
            TbBus_v.clear;
            TbRst          <= '0';
            clk(SyncStages_g + 8);
            TbMemInitDone  <= '1';
            RBase_v        := ringBase;
            RSize_v        := minimum(8192, maximum(64, ringSize));
            RdPos_v        := 0;
            Seq_v          := 0;
            AqBase_v       := acqBase;
            Dbc_v          := 0;
            Abc_v          := 0;
            -- The address of the RT is validated in the first cycles after the reset
            clk(20);
            if enable then
                TbCfgEn <= '1';
                o1553WaitHigh(TbStatActive, 10 us, "DB-1 active");
                -- The round of the activation and the writes of the DTC and the ATR
                wait for 300 us;
            end if;
        end procedure;

        procedure pulse (signal s : out std_logic) is
        begin
            wait until rising_edge(TbClk);
            s <= '1';
            wait until rising_edge(TbClk);
            s <= '0';
            clk(2);
        end procedure;

        -- Frame synchronization message of the BC (8.3)
        procedure frame is
        begin
            Frame_v := (Frame_v + 1) mod 256;
            tbBcFrameSync(B_c, Frame_v, Gap_c);
        end procedure;

        -- The frame synchronization message queued; the test sequence acts while it is sent
        procedure frameQueued is
            variable D_v : TbDataArr_t(0 to 0);
        begin
            if tbSentCount(B_c) > TbLog_c - 200 or tbRxCount(B_c) > TbLog_c - 200 then
                TbBus_v.clear;
            end if;
            Frame_v := (Frame_v + 1) mod 256;
            D_v(0)  := tbFrameData(Frame_v);
            tbSendCmd(B_c, tbCmd(31, '0', 0, 17), Gap_c);
            tbSendData(B_c, D_v, 1);
        end procedure;

        -- A frame synchronization message and then the segments of a block of Blk_v and its DTD, the first segment
        -- starting t after the end of the frame synchronization message (architecture section 7), the others and
        -- the DTD at the shortest gap
        procedure distributeAt (
            dtd : TbPw_t;
            t   : time;
            tag : string) is
            variable Bytes_v : natural;
            variable Sa_v    : natural;
            variable G_v     : time;
            variable D_v     : TbDataArr_t(0 to 0);
        begin
            -- Room in the logs of the bus model before the words are queued: a later clear would drop them
            if tbSentCount(B_c) > TbLog_c - 200 or tbRxCount(B_c) > TbLog_c - 200 then
                TbBus_v.clear;
            end if;
            Frame_v := (Frame_v + 1) mod 256;
            D_v(0)  := tbFrameData(Frame_v);
            tbSendCmd(B_c, tbCmd(31, '0', 0, 17), Gap_c);
            tbSendData(B_c, D_v, 1);
            Bytes_v := tbBytes(dtd.Size);
            G_v     := t;

            for k in 0 to tbSegments(Bytes_v) - 1 loop
                Sa_v := TbSaData0_c + k;
                if dtd.Mode = '1' then
                    Sa_v := dtd.Sa;
                end if;
                tbBcReceive(B_c, Rt_c, Sa_v, Blk_v(32 * k to 32 * k + 31), tbSegWords(Bytes_v, k), G_v, Ok_v, St_v);
                check_value(Ok_v, ERROR, tag & ": segment " & to_string(k) & " answered");
                G_v := Gap_c;
            end loop;

            tbSendDtd(B_c, Rt_c, dtd, Gap_c, Ok_v);
            check_value(Ok_v, ERROR, tag & ": DTD answered");
        end procedure;

        function pwEq (
            a : TbPw_t;
            b : TbPw_t) return boolean is
        begin
            return a.Size = b.Size and a.Flag = b.Flag and a.Reset = b.Reset and a.Mode = b.Mode and a.Sa = b.Sa and
                   a.Count = b.Count;
        end function;

        procedure checkPw (
            got : TbPw_t;
            exp : TbPw_t;
            tag : string) is
        begin
            check_value(pwEq(got, exp), ERROR, tag & ": " & tbPwString(got) & " (expected " & tbPwString(exp) & ")");
        end procedure;

        procedure expectDtc (
            exp : TbPw_t;
            tag : string) is
            variable D_v : TbPw_t;
        begin
            tbReadDtc(B_c, Rt_c, Gap_c, Ok_v, D_v);
            check_value(Ok_v, ERROR, tag & ": DTC read");
            checkPw(D_v, exp, tag & ": DTC");
        end procedure;

        procedure expectAtr (
            exp : TbPw_t;
            tag : string) is
            variable A_v : TbPw_t;
        begin
            tbPollAtr(B_c, Rt_c, Gap_c, Ok_v, A_v);
            check_value(Ok_v, ERROR, tag & ": ATR read");
            checkPw(A_v, exp, tag & ": ATR");
            Atr_v := A_v;
        end procedure;

        -- DTD of a block
        function dtdOf (
            bytes : natural;
            qos   : std_logic;
            mode  : std_logic;
            sa    : natural;
            count : natural) return TbPw_t is
            variable P_v : TbPw_t;
        begin
            P_v       := TbPwZero_c;
            P_v.Size  := bytes mod 4096;
            P_v.Flag  := qos;
            P_v.Mode  := mode;
            P_v.Sa    := sa;
            P_v.Count := count;
            return P_v;
        end function;

        -- Ring word i from the read position
        impure function ring (i : natural) return std_logic_vector is
        begin
            return TbMem_v.hostRead((RBase_v + (RdPos_v + i) mod RSize_v) mod 8192);
        end function;

        -- The next record of the ring: its header (architecture section 4.2) and, unless incompl, its words against
        -- Blk_v; the host then frees it
        procedure checkRecord (
            dtd     : TbPw_t;
            incompl : std_logic;
            ded     : std_logic;
            frm     : natural;
            tag     : string;
            data    : boolean := true;
            -- A word read with a double error (written as read: the model returns it with bits 1 and 0 inverted)
            badIdx  : integer := -1;
            -- Words from this index zero (a mode 1 block with fewer words than SIZE)
            zeroAt  : natural := 4096;
            last    : boolean := true) is
            variable Bytes_v : natural;
            variable Wn_v    : natural;
            variable E_v     : std_logic_vector(15 downto 0);
        begin
            Bytes_v := tbBytes(dtd.Size);
            Wn_v    := (Bytes_v + 1) / 2;
            if last then
                check_value(to_integer(unsigned(TbStatWrIdx)), (RdPos_v + 4 + Wn_v) mod RSize_v, ERROR,
                            tag & ": write index after the record");
            end if;
            E_v     := "0000" & std_logic_vector(to_unsigned(dtd.Size, 12));
            E_v(12) := dtd.Mode;
            E_v(13) := dtd.Flag;
            E_v(14) := incompl;
            E_v(15) := ded;
            check_value(ring(0), E_v, ERROR, tag & ": record word 0");
            E_v     := "000" & std_logic_vector(to_unsigned(dtd.Sa, 5)) & std_logic_vector(to_unsigned(dtd.Count, 8));
            check_value(ring(1), E_v, ERROR, tag & ": record word 1");
            check_value(ring(2), std_logic_vector(to_unsigned(Seq_v mod 65536, 16)), ERROR,
                        tag & ": record word 2, sequence number");
            check_value(ring(3), std_logic_vector(to_unsigned(frm, 16)), ERROR, tag & ": record word 3, frame");
            if data then

                for i in 0 to Wn_v - 1 loop
                    E_v := Blk_v(i);
                    if i = badIdx then
                        E_v := E_v xor x"0003";
                    end if;
                    if i >= zeroAt then
                        E_v := x"0000";
                    end if;
                    if i = Wn_v - 1 and Bytes_v mod 2 = 1 then
                        E_v(7 downto 0) := x"00";
                    end if;
                    if ring(4 + i) /= E_v then
                        check_value(ring(4 + i), E_v, ERROR, tag & ": block word " & to_string(i));
                    end if;
                end loop;

            end if;
            RdPos_v    := (RdPos_v + 4 + Wn_v) mod RSize_v;
            Seq_v      := Seq_v + 1;
            TbCfgRdIdx <= std_logic_vector(to_unsigned(RdPos_v, 13));
            clk(2);
        end procedure;

        procedure expectNoRecord (tag : string) is
        begin
            check_value(to_integer(unsigned(TbStatWrIdx)), RdPos_v, ERROR, tag & ": no record");
        end procedure;

        -- One distribution as the BC runs it: frame f with the segments and the DTD, the evaluation at the frame
        -- synchronization of frame f + 1, the DTC read in frame f + 2 (8.6.1.1m, n)
        procedure distribute (
            bytes  : natural;
            qos    : std_logic;
            mode   : std_logic;
            sa     : natural;
            tag    : string;
            expRes : std_logic_vector(2 downto 0) := DiDelivered_c;
            -- The host reads the record (false: it stays in the ring)
            read   : boolean                      := true) is
            variable F_v : natural;
        begin
            Dbc_v := tbNextCount(Dbc_v);
            Dtd_v := dtdOf(bytes, qos, mode, sa, Dbc_v);
            frame;
            tbDistribute(B_c, Rt_c, Blk_v, Dtd_v, Gap_c, Ok_v);
            check_value(Ok_v, ERROR, tag & ": every message answered");
            -- The DTD read within the time to the next publication on SA 27, already done or still to come
            if TbStatDtdPending = '0' then
                o1553WaitHigh(TbStatDtdPending, Publish_c, tag & ": DTD pending until the frame synchronization");
            end if;
            frame;
            F_v := Frame_v;
            wait for 2 ms;
            check_value(TbStatDtdPending, '0', ERROR, tag & ": DTD evaluated");
            check_value(TbStatDistResult, expRes, ERROR, tag & ": result of the evaluation");
            frame;
            if expRes = DiDelivered_c or expRes = DiIncompl_c then
                expectDtc(tbDtcOf(Dtd_v, '0', '0'), tag);
                LastDtd_v := Dtd_v;
                LastFrm_v := F_v;
                if read then
                    checkRecord(Dtd_v, sl(expRes = DiIncompl_c), '0', F_v, tag, expRes = DiDelivered_c);
                end if;
            end if;
        end procedure;

        -- The acquisition protocol reset at the start: the BC sees the reset request in the ATR and grants it with an
        -- ATC with the Reset flag (8.6.2.1h); after the frame synchronization the ATR shows the reset flag '0' with
        -- block count 0 (I28)
        procedure acqStart (tag : string) is
            variable Exp_v : TbPw_t;
            variable N0_v  : natural;
        begin
            Exp_v       := TbPwZero_c;
            Exp_v.Reset := '1';
            Exp_v.Sa    := TbSaData0_c;
            frame;
            expectAtr(Exp_v, tag & ": reset request");
            Atc_v       := Exp_v;
            tbSendAtc(B_c, Rt_c, Atc_v, Gap_c, Ok_v);
            check_value(Ok_v, ERROR, tag & ": ATC with the reset flag");
            N0_v        := TbNumReset;
            frame;
            wait for 100 us;
            check_value(TbNumReset, N0_v + 1, ERROR, tag & ": event reset at the granted reset");
            check_value(TbStatAcqState, AqIdle_c, ERROR, tag & ": acquisition idle");
            frame;
            Exp_v.Reset := '0';
            expectAtr(Exp_v, tag & ": ATR after the granted reset");
            Abc_v       := 0;
        end procedure;

        -- Submit of Blk_v (n words) for an acquisition
        procedure submit (
            bytes : natural;
            qos   : std_logic;
            mode  : std_logic) is
        begin

            for i in 0 to (bytes + 1) / 2 - 1 loop
                TbMem_v.hostWrite(AqBase_v + i, Blk_v(i));
            end loop;

            TbCfgAcqSize <= std_logic_vector(to_unsigned(bytes mod 4096, 12));
            TbCfgAcqQos  <= qos;
            TbCfgAcqMode <= mode;
            pulse(TbCmdAcqSubmit);
        end procedure;

        -- One acquisition as the BC runs it: poll of the ATR, the block, the ATC, the check at the next frame
        -- synchronization (8.6.2.1e to k, 8.6.2.2m)
        procedure acquire (
            bytes  : natural;
            qos    : std_logic;
            mode   : std_logic;
            sa     : natural;
            tag    : string;
            err    : std_logic                    := '0';
            gap    : time                         := Gap_c;
            expRes : std_logic_vector(2 downto 0) := "000";
            -- A word of the acquisition buffer with a double error, injected after the submit (written as read)
            dedAt  : integer                      := -1;
            -- True: the procedure ends with the ATC sent, before the frame synchronization that checks it
            atcEnd : boolean                      := false;
            -- False: the transfer has been submitted before
            doSub  : boolean                      := true) is
            variable Exp_v : TbPw_t;
            variable N0_v  : natural;
            variable Wn_v  : natural;
            variable R_v   : std_logic_vector(2 downto 0);
            variable E_v   : std_logic_vector(15 downto 0);
        begin
            if doSub then
                submit(bytes, qos, mode);
            end if;
            if dedAt >= 0 then
                TbMem_v.setErr(AqBase_v + dedAt, TbMemDouble);
            end if;
            if TbStatAcqState /= AqOutst_c then
                wait until TbStatAcqState = AqOutst_c for 5 ms;
            end if;
            check_value(TbStatAcqState, AqOutst_c, ERROR, tag & ": transfer outstanding");
            Abc_v := tbNextCount(Abc_v);
            Exp_v := dtdOf(bytes, qos, mode, sa, Abc_v);
            frame;
            expectAtr(Exp_v, tag & ": ATR");
            tbAcquire(B_c, Rt_c, Atr_v, gap, Ok_v, Got_v);
            check_value(Ok_v, ERROR, tag & ": every segment answered");
            Wn_v  := (bytes + 1) / 2;

            for i in 0 to Wn_v - 1 loop
                E_v := Blk_v(i);
                if i = dedAt then
                    E_v := E_v xor x"0003";
                end if;
                if Got_v(i) /= E_v then
                    check_value(Got_v(i), E_v, ERROR, tag & ": acquired word " & to_string(i));
                end if;
            end loop;

            Atc_v      := Atr_v;
            Atc_v.Flag := err;
            tbSendAtc(B_c, Rt_c, Atc_v, Gap_c, Ok_v);
            check_value(Ok_v, ERROR, tag & ": ATC");
            if atcEnd then
                return;
            end if;
            N0_v := TbNumAcqDone;
            frame;
            wait for 100 us;
            check_value(TbNumAcqDone, N0_v + 1, ERROR, tag & ": event acquisition done");
            check_value(TbStatAcqState, AqIdle_c, ERROR, tag & ": acquisition idle");
            if expRes /= "000" then
                R_v := expRes;
            elsif qos = '0' then
                R_v := ArCompleted_c;
            elsif err = '0' then
                R_v := ArSuccess_c;
            else
                R_v := ArFail_c;
            end if;
            check_value(TbStatAcqResult(2 downto 0), R_v, ERROR, tag & ": result");
        end procedure;

        -- One receive message of the BC to subaddress sa with n words of Blk_v from off (rt 31: broadcast, no answer)
        procedure sendSeg (
            sa  : natural;
            n   : natural;
            off : natural;
            gap : time    := Gap_c;
            rt  : natural := Rt_c) is
        begin
            tbBcReceive(B_c, rt, sa, Blk_v(off to off + 31), n, gap, Ok_v, St_v);
            if rt /= 31 then
                check_value(Ok_v, ERROR, "message to SA " & to_string(sa) & " answered");
            end if;
        end procedure;

        -- Published buffer of a receive subaddress (status word of its descriptor, bit 0)
        impure function pubOf (sa : natural) return natural is
        begin
            if TbMem_v.hostRead(tbDescAddr('0', sa, 1))(0) = '1' then
                return 1;
            end if;
            return 0;
        end function;

        -- Frame synchronization that ends the frame of a DTD; the result of its evaluation 2 ms later
        procedure evaluate (
            expRes : std_logic_vector(2 downto 0);
            tag    : string) is
        begin
            frame;
            C_v := Frame_v;
            wait for 2 ms;
            check_value(TbStatDistResult, expRes, ERROR, tag & ": result of the evaluation");
        end procedure;

        -- The reset request of the ATR (DB-RS-02)
        function resetRequest return TbPw_t is
            variable P_v : TbPw_t;
        begin
            P_v       := TbPwZero_c;
            P_v.Reset := '1';
            P_v.Sa    := TbSaData0_c;
            return P_v;
        end function;

        -- With the port of DB-1 held and the reset of the acquisition protocol requested, before its ATR is written: an
        -- ATC with the reset flag and a frame synchronization; the frame not counted (DB-AQ-06), the ATC not read at
        -- it. The port free again: the ATR shows the reset request, and the ATC is read at the next frame
        -- synchronization (DB-RS-03)
        procedure resetBeforeAtr (tag : string) is
            variable N0_v : natural;
            variable K_v  : natural;
        begin
            check_value(TbStatAcqState, AqResetOut_c, ERROR, tag & ": reset outstanding");
            tbSendAtc(B_c, Rt_c, resetRequest, Gap_c, Ok_v);
            check_value(Ok_v, ERROR, tag & ": ATC with the reset flag");
            K_v   := TbNumFrame;
            frameQueued;
            wait until TbNumFrame /= K_v for 1 ms;
            clk(2);
            check_value(TbStatFrames, x"00", ERROR, tag & ": frame before the reset ATR not counted");
            tbWaitSent(B_c, 1 ms);
            N0_v  := TbNumReset;
            setLoad;
            wait for 200 us;
            check_value(TbStatAcqState, AqResetOut_c, ERROR, tag & ": the ATC not read before the reset ATR");
            check_value(TbNumReset, N0_v, ERROR, tag & ": no event reset before the reset ATR");
            expectAtr(resetRequest, tag & ": the reset request");
            frame;
            wait for 100 us;
            check_value(TbStatAcqState, AqIdle_c, ERROR, tag & ": the ATC read at the next frame synchronization");
            check_value(TbNumReset, N0_v + 1, ERROR, tag & ": event reset");
            Abc_v := 0;
        end procedure;

        -- The acquired block Got_v against Blk_v
        procedure checkAcquired (
            words : natural;
            tag   : string) is
        begin

            for i in 0 to words - 1 loop
                if Got_v(i) /= Blk_v(i) then
                    check_value(Got_v(i), Blk_v(i), ERROR, tag & ": acquired word " & to_string(i));
                end if;
            end loop;

        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        test_runner_setup(runner, runner_cfg);
        disable_log_msg(ID_POS_ACK);

        while test_suite loop

            if run("test_reset_state") then
                -- TC-DB-01
                doReset(enable => false);
                check_value(TbStatActive, '0', ERROR, "inactive after the reset");
                check_value(TbMem_v.dbtRdCount + TbMem_v.dbtWrCount, 0, ERROR, "no memory request while inactive");
                check_value(TbStatAcqResult, "0000", ERROR, "no acquisition result");
                -- Enabled while the BC is active, and before the memory initialisation
                TbBcActive    <= '1';
                TbCfgEn       <= '1';
                wait for 50 us;
                check_value(TbStatActive, '0', ERROR, "inactive while the BC is active");
                TbBcActive    <= '0';
                TbMemInitDone <= '0';
                wait for 10 us;
                check_value(TbStatActive, '0', ERROR, "inactive before the memory initialisation");
                check_value(TbMem_v.dbtRdCount + TbMem_v.dbtWrCount, 0, ERROR, "no memory request");
                TbMemInitDone <= '1';
                o1553WaitHigh(TbStatActive, 10 us, "active");
                wait for 300 us;
                -- The RT reset of the activation: the DTC and the ATR (8.6.1.2c, 8.6.2.2a)
                frame;
                expectDtc(tbDtcAfterRtReset, "activation");
                Pw_v       := TbPwZero_c;
                Pw_v.Reset := '1';
                Pw_v.Sa    := TbSaData0_c;
                expectAtr(Pw_v, "activation");
                check_value(TbStatAcqState, AqResetOut_c, ERROR, "acquisition reset outstanding");

                -- Configuration taken at the activation only: a mode 1 subaddress outside 11 to 26 leaves mode 1 off
                for i in 0 to 3 loop
                    K_v := M1Bad_c(i);
                    doReset(m1En => '1', m1Sa => K_v);
                    fillBlock(32, i);
                    distribute(64, '0', '1', K_v, "mode 1 on SA " & to_string(K_v), DiUnsupp_c);
                    expectDtc(tbDtcAfterRtReset, "mode 1 on SA " & to_string(K_v) & " unsupported");
                end loop;

                -- Ring sizes below 64 and above 8192 are bounded
                doReset(ringSize => 16);
                fillBlock(32, 7);
                distribute(64, '1', '0', 0, "ring of 64 words");
                check_value(TbMem_v.dbtWrCount > 0, ERROR, "writes in the bounded ring");

            elsif run("test_distribution_mode0") then
                -- TC-DB-02
                doReset;

                for i in 0 to 6 loop
                    N_v := Sizes0_c(i);
                    fillBlock(512, 100 + i);
                    distribute(N_v, sl(i mod 2 = 1), '0', TbSaData0_c, "mode 0, " & to_string(N_v) & " bytes");
                end loop;

                -- Without a frame synchronization the DTD stays pending
                fillBlock(32, 200);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(64, '1', '0', TbSaData0_c, Dbc_v);
                frame;
                tbDistribute(B_c, Rt_c, Blk_v, Dtd_v, Gap_c, Ok_v);
                wait for 3 ms;
                check_value(TbStatDtdPending, '1', ERROR, "no frame synchronization: DTD pending");
                expectNoRecord("no frame synchronization");
                -- The frame synchronization comes late: the block of the frame of the DTD is evaluated then
                frame;
                C_v := Frame_v;
                wait for 2 ms;
                check_value(TbStatDistResult, DiDelivered_c, ERROR, "late frame synchronization: delivered");
                frame;
                expectDtc(tbDtcOf(Dtd_v, '0', '0'), "late frame synchronization");
                checkRecord(Dtd_v, '0', '0', C_v, "late frame synchronization");

            elsif run("test_distribution_mode1") then
                -- TC-DB-03: mode 1 on SA 11, then 18 and 26
                doReset(ringSize => 3072, acqBase => 16#0E00#, acqWords => 512, m1En => '1', m1Sa => 11);

                for i in Sizes1_c'range loop
                    N_v := Sizes1_c(i);
                    fillBlock(2048, 300 + i);
                    distribute(N_v, sl(i mod 2 = 0), '1', 11, "mode 1 on SA 11, " & to_string(N_v) & " bytes");
                end loop;

                -- A mode 1 DTD for another SA: a mode the RT does not support, DTC kept (DB-DI-03)
                fillBlock(32, 310);
                distribute(64, '1', '1', 12, "mode 1 on SA 12", DiUnsupp_c);
                expectDtc(tbDtcOf(LastDtd_v, '0', '0'), "mode 1 on SA 12: DTC kept");

                -- The mode 1 subaddress carries mode 0 segments as well: each message counts for one block only, in the
                -- mode of its DTD (DB-DI-10)
                for i in 0 to 3 loop
                    fillBlock(512, 320 + i);
                    distribute(130, '1', sl(i mod 2 = 1), 11, "SA 11 in mode " & to_string(i mod 2));
                end loop;

                doReset(ringSize => 3072, acqBase => 16#0E00#, acqWords => 512, m1En => '1', m1Sa => 18);
                fillBlock(64, 330);
                distribute(65, '1', '1', 18, "mode 1 on SA 18, 65 bytes");
                doReset(ringSize => 3072, acqBase => 16#0E00#, acqWords => 512, m1En => '1', m1Sa => 26);
                fillBlock(2048, 331);
                distribute(2048, '0', '1', 26, "mode 1 on SA 26, 2048 bytes");
                -- Mode 1 off (the reset value): unsupported
                doReset;
                fillBlock(32, 332);
                distribute(64, '1', '1', 11, "mode 1 off", DiUnsupp_c);
                expectDtc(tbDtcAfterRtReset, "mode 1 off: DTC kept");

            elsif run("test_distribution_cases") then
                -- TC-DB-04
                doReset(m1En => '1', m1Sa => 11);
                fillBlock(64, 400);
                distribute(64, '1', '0', 11, "first block");

                -- The same block count again, with QoS 1 and with QoS 0: no new data, DTC kept (DB-DI-04)
                for q in 0 to 1 loop
                    Dtd_v.Flag := sl(q = 0);
                    frame;
                    tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                    evaluate(DiNoNew_c, "same block count, QoS " & to_string(1 - q));
                end loop;

                frame;
                expectDtc(tbDtcOf(LastDtd_v, '0', '0'), "same block count: DTC kept");
                expectNoRecord("same block count");

                -- QoS 1 with a missing segment, a segment one word short, the last segment one word long: length error,
                -- DTC with the error flag, no record (DB-DI-06)
                for c in 0 to 2 loop
                    fillBlock(96, 401 + c);
                    Dbc_v := tbNextCount(Dbc_v);
                    Dtd_v := dtdOf(130, '1', '0', 11, Dbc_v);
                    N0_v  := TbNumLength;
                    frame;
                    if c = 1 then
                        sendSeg(11, 31, 0);
                    else
                        sendSeg(11, 32, 0);
                    end if;
                    if c /= 0 then
                        sendSeg(12, 32, 32);
                    end if;
                    if c = 2 then
                        sendSeg(13, 2, 64);
                    else
                        sendSeg(13, 1, 64);
                    end if;
                    tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                    evaluate(DiLength_c, "QoS 1, case " & to_string(c));
                    check_value(TbNumLength, N0_v + 1, ERROR, "QoS 1, case " & to_string(c) & ": event length error");
                    frame;
                    expectDtc(tbDtcOf(Dtd_v, '1', '0'), "QoS 1, case " & to_string(c));
                    expectNoRecord("QoS 1, case " & to_string(c));
                end loop;

                -- A mode 1 block one message short with QoS 1: length error; with QoS 0: delivered incomplete, the missing
                -- words zero (DB-DI-07)
                for q in 0 to 1 loop
                    fillBlock(96, 410 + q);
                    Dbc_v := tbNextCount(Dbc_v);
                    Dtd_v := dtdOf(130, sl(q = 0), '1', 11, Dbc_v);
                    frame;
                    sendSeg(11, 32, 0);
                    sendSeg(11, 32, 32);
                    tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                    if q = 0 then
                        evaluate(DiLength_c, "mode 1 one message short, QoS 1");
                        frame;
                        expectDtc(tbDtcOf(Dtd_v, '1', '0'), "mode 1 one message short, QoS 1");
                        expectNoRecord("mode 1 one message short, QoS 1");
                    else
                        evaluate(DiIncompl_c, "mode 1 one message short, QoS 0");
                        frame;
                        expectDtc(tbDtcOf(Dtd_v, '0', '0'), "mode 1 one message short, QoS 0");
                        checkRecord(Dtd_v, '1', '0', C_v, "mode 1 one message short, QoS 0", zeroAt => 64);
                        LastDtd_v := Dtd_v;
                    end if;
                end loop;

                -- A mode 0 block with a missing segment and QoS 0: delivered incomplete
                fillBlock(96, 412);
                Dbc_v     := tbNextCount(Dbc_v);
                Dtd_v     := dtdOf(130, '0', '0', 11, Dbc_v);
                frame;
                sendSeg(11, 32, 0);
                sendSeg(13, 1, 64);
                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                evaluate(DiIncompl_c, "mode 0 missing segment, QoS 0");
                frame;
                expectDtc(tbDtcOf(Dtd_v, '0', '0'), "mode 0 missing segment, QoS 0");
                checkRecord(Dtd_v, '1', '0', C_v, "mode 0 missing segment, QoS 0", data => false);
                LastDtd_v := Dtd_v;

                -- Mode 0 with 1025 bytes and with SIZE 0 (4096 bytes): unsupported (DB-DI-03, I27)
                for s in 0 to 1 loop
                    Dbc_v := tbNextCount(Dbc_v);
                    if s = 0 then
                        N_v := 1025;
                    else
                        N_v := 4096;
                    end if;
                    Dtd_v := dtdOf(N_v, sl(s = 0), '0', 11, Dbc_v);
                    frame;
                    tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                    evaluate(DiUnsupp_c, "mode 0 above 1024 bytes, case " & to_string(s));
                end loop;

                frame;
                expectDtc(tbDtcOf(LastDtd_v, '0', '0'), "mode 0 above 1024 bytes: DTC kept");
                -- Two DTDs in one frame: the second is evaluated
                fillBlock(32, 420);
                Dbc_v     := tbNextCount(Dbc_v);
                Dtd2_v    := dtdOf(64, '1', '0', 11, Dbc_v);
                frame;
                tbDistribute(B_c, Rt_c, Blk_v, Dtd2_v, Gap_c, Ok_v);
                fillBlock(32, 421);
                Dbc_v     := tbNextCount(Dbc_v);
                Dtd_v     := dtdOf(64, '1', '0', 11, Dbc_v);
                tbDistribute(B_c, Rt_c, Blk_v, Dtd_v, Gap_c, Ok_v);
                evaluate(DiDelivered_c, "two DTDs in one frame");
                frame;
                expectDtc(tbDtcOf(Dtd_v, '0', '0'), "two DTDs in one frame");
                checkRecord(Dtd_v, '0', '0', C_v, "two DTDs in one frame");
                LastDtd_v := Dtd_v;
                -- A segment in broadcast: not taken (I29), length error; a DTD in broadcast: not taken, no evaluation
                fillBlock(32, 422);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(64, '1', '0', 11, Dbc_v);
                frame;
                sendSeg(11, 32, 0, rt => 31);
                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                evaluate(DiLength_c, "segment in broadcast");
                frame;
                expectDtc(tbDtcOf(Dtd_v, '1', '0'), "segment in broadcast");
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(64, '1', '0', 11, Dbc_v);
                frame;
                sendSeg(11, 32, 0);
                tbSendDtd(B_c, 31, Dtd_v, Gap_c, Ok_v);
                wait for 50 us;
                check_value(TbStatDtdPending, '0', ERROR, "DTD in broadcast: not taken");
                evaluate(DiLength_c, "DTD in broadcast: no evaluation");
                -- The reset flag after a collected mode 1 block: DTC with the reset flag, the collection discarded; the
                -- block count starts again at 1 (DB-DI-02)
                fillBlock(64, 430);
                N0_v        := TbNumReset;
                frame;
                sendSeg(11, 32, 0);
                sendSeg(11, 32, 32);
                Dtd_v       := TbPwZero_c;
                Dtd_v.Reset := '1';
                Dtd_v.Sa    := 11;
                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                evaluate(DiReset_c, "DTD with the reset flag");
                check_value(TbNumReset, N0_v + 1, ERROR, "DTD with the reset flag: event reset");
                frame;
                expectDtc(tbDtcOf(Dtd_v, '0', '1'), "DTD with the reset flag");
                Dbc_v       := 0;
                fillBlock(32, 431);
                distribute(64, '1', '1', 11, "mode 1 after the reset");

                -- The segments of a transfer without its DTD in one frame; in the next frame a block that leaves one of
                -- their subaddresses out: that segment does not count (DB-WA-05)
                for q in 0 to 1 loop
                    fillBlock(96, 440 + q);
                    frame;
                    sendSeg(11, 32, 0);
                    sendSeg(12, 32, 32);
                    sendSeg(13, 1, 64);
                    Dbc_v := tbNextCount(Dbc_v);
                    Dtd_v := dtdOf(130, sl(q = 0), '0', 11, Dbc_v);
                    frame;
                    sendSeg(11, 32, 0);
                    sendSeg(13, 1, 64);
                    tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                    if q = 0 then
                        evaluate(DiLength_c, "segment of the frame before, QoS 1");
                    else
                        evaluate(DiIncompl_c, "segment of the frame before, QoS 0");
                        frame;
                        checkRecord(Dtd_v, '1', '0', C_v, "segment of the frame before, QoS 0", data => false);
                    end if;
                end loop;

                -- Mode 1 messages of the frame before are not collected
                fillBlock(96, 450);
                frame;
                sendSeg(11, 32, 0);
                sendSeg(11, 32, 32);
                fillBlock(32, 451);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(64, '1', '1', 11, Dbc_v);
                frame;
                sendSeg(11, 32, 0);
                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                evaluate(DiDelivered_c, "mode 1 messages of the frame before");
                frame;
                checkRecord(Dtd_v, '0', '0', C_v, "mode 1 messages of the frame before");

                -- A DTD superseded twice while its sequence-locked read waits (the port held after the read of its
                -- status word): a second DTD into the other buffer, then a message of one word to SA 27 into the buffer
                -- that the status word names. The second count differs from the first: nothing taken; the last message
                -- has one word: no DTD (DB-WA-02, DB-WA-03)
                fillBlock(32, 460);
                Dbc_v  := tbNextCount(Dbc_v);
                Dtd_v  := dtdOf(64, '1', '0', 11, Dbc_v);
                frame;
                N0_v   := to_integer(unsigned(TbStatWrIdx));
                setLoad(WordT_c);
                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                setLoad;
                waitDbRead(tbDescAddr('0', 27, 1), "DTD superseded during its read");
                setLoad(WordT_c);
                Dtd2_v := dtdOf(64, '1', '0', 11, tbNextCount(Dbc_v));
                tbSendDtd(B_c, Rt_c, Dtd2_v, Gap_c, Ok_v);
                sendSeg(27, 1, 0);
                setLoad;
                wait for 200 us;
                check_value(TbStatDtdPending, '0', ERROR, "DTD superseded during its read: no DTD");
                frame;
                wait for 2 ms;
                check_value(to_integer(unsigned(TbStatWrIdx)), N0_v, ERROR, "DTD superseded during its read: no record");
                -- Mode 1 on SA 11 with QoS '0': two messages published while the port is held, the first missed (the
                -- count advanced by two) and the second copied, W words collected (64 bytes): delivered with the flag
                -- incomplete, the words of the second message (DB-DI-07, DB-TM-04)
                fillBlock(64, 461);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(64, '0', '1', 11, Dbc_v);
                N0_v  := TbNumOvf;
                frame;
                setLoad(WordT_c);
                sendSeg(11, 32, 32);
                sendSeg(11, 32, 0);
                setLoad;
                wait for 200 us;
                check_value(TbStatLate, '1', ERROR, "W words with a missed message: deadline missed");
                check_value(TbNumOvf, N0_v + 1, ERROR, "W words with a missed message: event overflow");
                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                evaluate(DiIncompl_c, "W words with a missed message");
                frame;
                expectDtc(tbDtcOf(Dtd_v, '0', '0'), "W words with a missed message");
                checkRecord(Dtd_v, '1', '0', C_v, "W words with a missed message");
                pulse(TbCmdClr);
                -- Mode 1 with QoS '0', an odd SIZE (65 bytes, 33 words) and one message of 32 words: delivered
                -- incomplete, word 32 zero (DB-DI-07, DB-RG-01)
                fillBlock(64, 462);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(65, '0', '1', 11, Dbc_v);
                frame;
                sendSeg(11, 32, 0);
                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                evaluate(DiIncompl_c, "mode 1, odd SIZE, one message short");
                frame;
                expectDtc(tbDtcOf(Dtd_v, '0', '0'), "mode 1, odd SIZE, one message short");
                checkRecord(Dtd_v, '1', '0', C_v, "mode 1, odd SIZE, one message short", zeroAt => 32);
                -- The DTD of the next frame read before the header of the block of the frame before (DB-DI-01): the port
                -- held during the last chunk of the copy of the block while the DTD is published; the watch round that
                -- follows counts it, and DB-1 reads it after the second count of the sequence lock, before the header.
                -- The port held from that read until the next frame synchronization: its frame round finds the
                -- evaluation of the frame before still running and the DTD read; that DTD not evaluated, Stat_DbtLate
                -- and one event "overflow"; the block of the frame before delivered
                doReset(ringSize => 1536);
                fillBlock(32, 463);
                Dbc_v  := tbNextCount(Dbc_v);
                Dtd_v  := dtdOf(64, '1', '0', 11, Dbc_v);
                frame;
                tbDistribute(B_c, Rt_c, Blk_v, Dtd_v, Gap_c, Ok_v);
                frameQueued;
                C_v    := Frame_v;
                waitDbRead(tbBufAddr('0', 11, pubOf(11), 24), "DTD read before the header: last chunk");
                setLoad(WordT_c);
                Dbc_v  := tbNextCount(Dbc_v);
                Dtd2_v := dtdOf(64, '1', '0', 11, Dbc_v);
                tbSendDtd(B_c, Rt_c, Dtd2_v, Gap_c, Ok_v);
                N0_v   := TbNumOvf;
                N1_v   := to_integer(unsigned(TbStatWrIdx));
                setLoad;
                waitDbRead(tbDescAddr('0', 27, 1), "DTD read before the header");
                setLoad(WordT_c);
                check_value(to_integer(unsigned(TbStatWrIdx)), N1_v, ERROR, "DTD read before the header: header to come");
                K_v    := TbNumFrame;
                frameQueued;
                wait until TbNumFrame /= K_v for 1 ms;
                check_value(TbNumFrame /= K_v, ERROR, "DTD read before the header: frame synchronization");
                tbWaitSent(B_c, 1 ms);
                setLoad;
                wait for 200 us;
                check_value(TbStatLate, '1', ERROR, "DTD read before the header: deadline missed");
                check_value(TbNumOvf, N0_v + 1, ERROR, "DTD read before the header: one event overflow");
                check_value(TbStatDtdPending, '0', ERROR, "DTD read before the header: not evaluated");
                check_value(TbStatDistResult, DiDelivered_c, ERROR, "DTD read before the header: block before");
                frame;
                wait for 2 ms;
                check_value(TbStatDistResult, DiDelivered_c, ERROR, "DTD read before the header: no evaluation");
                expectDtc(tbDtcOf(Dtd_v, '0', '0'), "DTD read before the header: DTC of the block before");
                fillBlock(32, 463);
                checkRecord(Dtd_v, '0', '0', C_v, "DTD read before the header: block before");
                pulse(TbCmdClr);
                -- A frame synchronization while the evaluation of a mode 0 block of 320 bytes reads the status words of
                -- its segments (the port held after the first of them): the block delivered, no deadline missed; the
                -- mode 1 block of the next frame (SA 20) delivered behind it (DB-DI-01, DB-WA-05)
                doReset(ringSize => 1536, m1En => '1', m1Sa => 20);
                fillBlock(160, 464);
                Dbc_v  := tbNextCount(Dbc_v);
                Dtd_v  := dtdOf(320, '1', '0', 11, Dbc_v);
                frame;
                tbDistribute(B_c, Rt_c, Blk_v, Dtd_v, Gap_c, Ok_v);
                frameQueued;
                N1_v   := Frame_v;
                waitDbRead(tbDescAddr('0', 11, 1), "frame during the status words");
                setLoad(WordT_c);
                tbWaitSent(B_c, 1 ms);
                K_v    := TbNumFrame;
                frameQueued;
                wait until TbNumFrame /= K_v for 1 ms;
                check_value(TbNumFrame /= K_v, ERROR, "frame during the status words: frame synchronization");
                tbWaitSent(B_c, 1 ms);
                setLoad;
                wait for 1 ms;
                check_value(TbStatDistResult, DiDelivered_c, ERROR, "frame during the status words: result");
                check_value(TbStatLate, '0', ERROR, "frame during the status words: no deadline missed");
                fillBlock(64, 465);
                Dbc_v  := tbNextCount(Dbc_v);
                Dtd2_v := dtdOf(128, '1', '1', 20, Dbc_v);
                sendSeg(20, 32, 0);
                sendSeg(20, 32, 32);
                tbSendDtd(B_c, Rt_c, Dtd2_v, Gap_c, Ok_v);
                evaluate(DiDelivered_c, "frame during the status words: mode 1 block of the next frame");
                frame;
                expectDtc(tbDtcOf(Dtd2_v, '0', '0'), "frame during the status words");
                fillBlock(160, 464);
                checkRecord(Dtd_v, '0', '0', N1_v, "frame during the status words: mode 0 block", last => false);
                fillBlock(64, 465);
                checkRecord(Dtd2_v, '0', '0', C_v, "frame during the status words: mode 1 block");

            elsif run("test_ring") then
                -- TC-DB-05: records across the end of a ring of 100 words (blocks of 36 words)
                doReset(ringSize => 100);

                for i in 0 to 4 loop
                    fillBlock(32, 500 + i);
                    distribute(64, '1', '0', 11, "ring end, block " & to_string(i));
                end loop;

                -- A ring across memory word 8191: the transmit buffers of SA 31 and the descriptor of SA 0, unused
                doReset(ringBase => 16#1FC0#, ringSize => 68);

                for i in 0 to 2 loop
                    fillBlock(32, 505 + i);
                    distribute(64, '1', '0', 11, "ring across word 8191, block " & to_string(i));
                end loop;

                -- A ring that holds the second record exactly: S - 1 words of records (DB-RG-02)
                doReset(ringSize => 73);
                fillBlock(32, 512);
                distribute(64, '1', '0', 11, "exact fit, first block", read => false);
                Dtd2_v := LastDtd_v;
                N1_v   := LastFrm_v;
                fillBlock(32, 513);
                distribute(64, '1', '0', 11, "exact fit, second block", read => false);
                fillBlock(32, 512);
                checkRecord(Dtd2_v, '0', '0', N1_v, "exact fit, the first record", last => false);
                fillBlock(32, 513);
                checkRecord(LastDtd_v, '0', '0', LastFrm_v, "exact fit, the second record");
                -- A full ring, one word short of the record: the block refused, DTC kept, lost count, event overflow;
                -- the BC retries with a new block count once the host has read (DB-DI-08)
                doReset(ringSize => 72);
                fillBlock(32, 510);
                distribute(64, '1', '0', 11, "ring full, first block", read => false);
                N0_v   := TbNumOvf;
                fillBlock(32, 511);
                distribute(64, '1', '0', 11, "ring full", DiRingFull_c);
                check_value(TbNumOvf, N0_v + 1, ERROR, "ring full: event overflow");
                check_value(TbStatLost, x"0001", ERROR, "ring full: lost count");
                expectDtc(tbDtcOf(LastDtd_v, '0', '0'), "ring full: DTC kept");
                Dtd2_v := Dtd_v;
                fillBlock(32, 510);
                checkRecord(LastDtd_v, '0', '0', LastFrm_v, "ring full, the first record read", last => false);
                fillBlock(32, 511);
                distribute(64, '1', '0', 11, "retry after the host read");
                -- A mode 1 collection that reaches the read index: refused at its evaluation (the smallest ring)
                doReset(ringSize => 64, m1En => '1', m1Sa => 11);
                fillBlock(32, 520);
                distribute(64, '1', '0', 11, "mode 0 block left in the ring", read => false);
                fillBlock(32, 521);
                distribute(64, '0', '1', 11, "mode 1 collection without space, QoS 0", DiRingFull_c);
                check_value(TbStatLost, x"0001", ERROR, "collection without space: lost count");
                -- The lost count cleared by the host
                pulse(TbCmdClr);
                check_value(TbStatLost, x"0000", ERROR, "lost count cleared");

                -- A mode 1 collection of one word whose record (64 bytes: 36 words) does not fit into the free part of
                -- the ring (27 words, the mode 0 record still unread): refused, counted (DB-DI-08)
                fillBlock(32, 522);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(64, '0', '1', 11, Dbc_v);
                N0_v  := TbNumOvf;
                frame;
                sendSeg(11, 1, 0);
                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                evaluate(DiRingFull_c, "collection that fits, record without space");
                check_value(TbStatLost, x"0001", ERROR, "collection that fits, record without space: lost count");
                check_value(TbNumOvf, N0_v + 1, ERROR, "collection that fits, record without space: event overflow");
                check_value(to_integer(unsigned(TbStatWrIdx)), 36, ERROR,
                            "collection that fits, record without space: write index");
                -- A ring of the largest size
                doReset(ringSize => 8192);
                fillBlock(32, 530);
                distribute(64, '1', '0', 11, "ring of 8192 words");

            elsif run("test_acquisition_mode0") then
                -- TC-DB-06
                doReset;
                acqStart("start");

                for i in 0 to 4 loop
                    N_v := SizesA_c(i);
                    fillBlock(512, 600 + i);
                    acquire(N_v, sl(i mod 2 = 1), '0', 11, "mode 0, " & to_string(N_v) & " bytes", err => sl(i = 3));
                end loop;

                -- An ATC with another block count is ignored
                fillBlock(32, 610);
                submit(64, '1', '0');
                wait until TbStatAcqState = AqOutst_c for 5 ms;
                Abc_v       := tbNextCount(Abc_v);
                frame;
                expectAtr(dtdOf(64, '1', '0', 11, Abc_v), "ATC with another count: ATR");
                tbAcquire(B_c, Rt_c, Atr_v, Gap_c, Ok_v, Got_v);
                Atc_v       := Atr_v;
                Atc_v.Flag  := '0';
                Atc_v.Count := (Atr_v.Count + 1) mod 256;
                N0_v        := TbNumAcqDone;
                tbSendAtc(B_c, Rt_c, Atc_v, Gap_c, Ok_v);
                frame;
                wait for 100 us;
                check_value(TbStatAcqState, AqOutst_c, ERROR, "ATC with another count: still outstanding");
                check_value(TbNumAcqDone, N0_v, ERROR, "ATC with another count: no event");
                -- A submit while a transfer is outstanding is refused
                pulse(TbCmdAcqSubmit);
                check_value(TbStatRefused, '1', ERROR, "submit while outstanding: refused");
                Atc_v      := Atr_v;
                Atc_v.Flag := '0';
                tbSendAtc(B_c, Rt_c, Atc_v, Gap_c, Ok_v);
                frame;
                wait for 100 us;
                check_value(TbStatAcqState, AqIdle_c, ERROR, "the right ATC: idle");
                check_value(TbStatAcqResult(2 downto 0), ArSuccess_c, ERROR, "the right ATC: successful");
                -- A submit of mode 1 with mode 1 off, and of mode 0 above 1024 bytes: refused
                pulse(TbCmdClr);
                TbCfgAcqMode <= '1';
                pulse(TbCmdAcqSubmit);
                check_value(TbStatRefused, '1', ERROR, "submit of mode 1 with mode 1 off: refused");
                check_value(TbStatAcqState, AqIdle_c, ERROR, "refused submit: idle");
                pulse(TbCmdClr);
                TbCfgAcqMode <= '0';
                TbCfgAcqSize <= std_logic_vector(to_unsigned(1025, 12));
                pulse(TbCmdAcqSubmit);
                check_value(TbStatRefused, '1', ERROR, "submit of mode 0 above 1024 bytes: refused");
                pulse(TbCmdClr);
                -- Frames counted from the ATR (DB-AQ-06)
                fillBlock(32, 611);
                submit(2, '0', '0');
                wait until TbStatAcqState = AqOutst_c for 5 ms;

                for f in 1 to 3 loop
                    frame;
                    wait for 10 us;
                    check_value(to_integer(unsigned(TbStatFrames)), f, ERROR, "frames since the ATR");
                end loop;

                Abc_v := tbNextCount(Abc_v);
                expectAtr(dtdOf(2, '0', '0', 11, Abc_v), "frames: ATR");
                tbAcquire(B_c, Rt_c, Atr_v, Gap_c, Ok_v, Got_v);
                tbSendAtc(B_c, Rt_c, Atr_v, Gap_c, Ok_v);
                frame;
                wait for 100 us;
                check_value(TbStatAcqState, AqIdle_c, ERROR, "frames: done");
                -- 256 transfers: the block counts run up to 255 and start again at 1 (DB-AQ-04)
                if ClkFreqHz_g = 100_000_000 and MemLatency_g = 3 then

                    for i in 1 to 256 loop
                        fillBlock(1, 700 + i);
                        acquire(2, '0', '0', 11, "transfer " & to_string(i));
                    end loop;

                end if;

            elsif run("test_acquisition_mode1") then
                -- TC-DB-07
                doReset(ringBase => 16#0200#, ringSize => 1536, acqBase => 16#0800#, acqWords => 2048, m1En => '1',
                            m1Sa => 11);
                acqStart("start");

                for i in SizesM_c'range loop
                    N_v := SizesM_c(i);
                    fillBlock(2048, 800 + i);
                    acquire(N_v, '1', '1', 11, "mode 1, " & to_string(N_v) & " bytes, gap 4 us");
                end loop;

                fillBlock(2048, 810);
                acquire(2048, '0', '1', 11, "mode 1, 2048 bytes, gap 50 us", gap => 50 us);

            elsif run("test_resets") then
                -- TC-DB-08
                doReset;
                acqStart("start");
                fillBlock(32, 900);
                distribute(64, '1', '0', 11, "block before mode code 8");
                -- Mode code 8: DTC with the reset flag, the acquisition reset requested (DB-RS-01, I28)
                tbBcResetRt(B_c, Rt_c, Gap_c, Ok_v);
                check_value(Ok_v, ERROR, "mode code 8 answered");
                wait for 200 us;
                frame;
                expectDtc(tbDtcAfterRtReset, "mode code 8");
                check_value(TbStatAcqState, AqResetOut_c, ERROR, "mode code 8: acquisition reset outstanding");
                acqStart("after mode code 8");

                -- The reset services command and the host command while idle, while preparing, while outstanding
                for src in 0 to 1 loop

                    for ph in 0 to 2 loop
                        if ph > 0 then
                            fillBlock(512, 910 + ph);
                            submit(1024, '0', '0');
                            if ph = 2 then
                                wait until TbStatAcqState = AqOutst_c for 5 ms;
                            end if;
                        end if;
                        if src = 0 then
                            tbSendResetServices(B_c, Rt_c, Gap_c, Ok_v);
                            check_value(Ok_v, ERROR, "reset services command answered");
                        else
                            pulse(TbCmdAcqReset);
                        end if;
                        wait for 200 us;
                        check_value(TbStatAcqState, AqResetOut_c, ERROR,
                                    "reset " & to_string(src) & " in phase " & to_string(ph) & ": reset outstanding");
                        acqStart("reset " & to_string(src) & " in phase " & to_string(ph));
                    end loop;

                end loop;

                -- An ATC with the reset flag while a transfer is outstanding: result reset (DB-RS-03)
                fillBlock(32, 920);
                submit(64, '0', '0');
                wait until TbStatAcqState = AqOutst_c for 5 ms;
                Abc_v       := tbNextCount(Abc_v);
                frame;
                expectAtr(dtdOf(64, '0', '0', 11, Abc_v), "ATC with the reset flag while outstanding: ATR");
                Atc_v       := Atr_v;
                Atc_v.Reset := '1';
                N0_v        := TbNumAcqDone;
                N1_v        := TbNumReset;
                tbSendAtc(B_c, Rt_c, Atc_v, Gap_c, Ok_v);
                frame;
                wait for 100 us;
                check_value(TbStatAcqResult(2 downto 0), ArReset_c, ERROR, "ATC with the reset flag: result reset");
                check_value(TbNumAcqDone, N0_v + 1, ERROR, "ATC with the reset flag: event acquisition done");
                check_value(TbNumReset, N1_v + 1, ERROR, "ATC with the reset flag: event reset");
                check_value(TbStatAcqState, AqIdle_c, ERROR, "ATC with the reset flag: idle");
                -- Word 1 with bit 0 '0', and a message of one word: no reset (DB-WA-04)
                Blk_v(0) := x"0000";
                Blk_v(1) := x"FFFE";
                sendSeg(1, 2, 0);
                Blk_v(0) := x"0001";
                sendSeg(1, 1, 0);
                wait for 200 us;
                check_value(TbStatAcqState, AqIdle_c, ERROR, "no reset services command: idle");
                -- The reset services command in broadcast: not taken (I29)
                Blk_v(0) := x"0000";
                Blk_v(1) := x"0001";
                sendSeg(1, 2, 0, rt => 31);
                wait for 200 us;
                check_value(TbStatAcqState, AqIdle_c, ERROR, "reset services command in broadcast: idle");
                -- Mode code 8 after a mode 1 message of the frame has been copied: the collection discarded and that
                -- message not taken again; the block of the messages after the reset delivered (DB-RS-01)
                doReset(m1En => '1', m1Sa => 11);
                fillBlock(32, 930);
                frame;
                sendSeg(11, 32, 0);
                wait for 100 us;
                tbBcResetRt(B_c, Rt_c, Gap_c, Ok_v);
                check_value(Ok_v, ERROR, "mode code 8 after a copied message answered");
                wait for 200 us;
                fillBlock(64, 931);
                Dbc_v := tbNextCount(0);
                Dtd_v := dtdOf(128, '1', '1', 11, Dbc_v);
                sendSeg(11, 32, 0);
                sendSeg(11, 32, 32);
                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                evaluate(DiDelivered_c, "mode code 8 after a copied message");
                frame;
                expectDtc(tbDtcOf(Dtd_v, '0', '0'), "mode code 8 after a copied message");
                checkRecord(Dtd_v, '0', '0', C_v, "mode code 8 after a copied message");

            elsif run("test_deadlines") then
                -- TC-DB-09 at the load of the budget (configurations c16, c20_bm, c16_l8, c20_bm_l8)
                doReset(ringBase => 16#0200#, ringSize => 1536, acqBase => 16#0800#, acqWords => 2048, m1En => '1',
                            m1Sa => 11);
                acqStart("start");
                fillBlock(2048, 1000);
                acquire(4096, '1', '1', 11, "mode 1 acquisition, 4096 bytes, gap 4 us");
                check_value(TbStatLate, '0', ERROR, "mode 1 acquisition: no deadline missed");
                doReset(ringBase => 16#0200#, ringSize => 3072, acqBase => 16#0E00#, acqWords => 512, m1En => '1',
                            m1Sa => 11);
                fillBlock(2048, 1001);
                distribute(4034, '1', '1', 11, "mode 1 distribution, last message of one word, gap 4 us");
                check_value(TbStatLate, '0', ERROR, "mode 1 distribution: no deadline missed");
                -- At the rates of the standard (ECSS 8.6.1.1n, p and 8.6.1.2b; described in 4.5.5.4): one block per RT
                -- every second frame with QoS '0' and every fourth frame with QoS '1', in frames of equal length
                -- (8.3.2.1a) that hold a block of 1024 bytes with its DTD (8.6.1.1m); the segments of each block from the
                -- first gap after its frame synchronization, mode 0 and mode 1 on SA 26 in turn: every block delivered,
                -- no deadline missed
                doReset(ringSize => 3072, m1En => '1', m1Sa => 26);

                for b in 0 to 5 loop
                    fillBlock(512, 1050 + b);
                    Dbc_v := tbNextCount(Dbc_v);
                    P_v   := 2;
                    if b >= 3 then
                        P_v := 4;
                    end if;
                    if b mod 2 = 0 then
                        Dtd_v := dtdOf(1024, sl(b >= 3), '0', 11, Dbc_v);
                    else
                        Dtd_v := dtdOf(1024, sl(b >= 3), '1', 26, Dbc_v);
                    end if;
                    T_v := now;
                    frame;
                    tbDistribute(B_c, Rt_c, Blk_v, Dtd_v, Gap_c, Ok_v);
                    check_value(Ok_v, ERROR, "standard rate, block " & to_string(b) & ": every message answered");

                    -- The frames without a block for the RT; with QoS '1' the DTC read in the second frame after the DTD
                    for f in 1 to P_v - 1 loop
                        wait for T_v + f * StdFrame_c - now;
                        frame;
                        if f = 1 then
                            C_v := Frame_v;
                        elsif f = 2 then
                            expectDtc(tbDtcOf(Dtd_v, '0', '0'), "standard rate, block " & to_string(b));
                        end if;
                    end loop;

                    wait for T_v + P_v * StdFrame_c - now;
                    checkRecord(Dtd_v, '0', '0', C_v, "standard rate, block " & to_string(b));
                    check_value(TbStatLate, '0', ERROR, "standard rate, block " & to_string(b) & ": no deadline missed");
                end loop;

                -- A 1024-byte mode 0 block still copied while the first messages of the next frame come at the
                -- shortest gap: a mode 1 block on SA 26, one of its segments (case 0), and a mode 0 block of 1024
                -- bytes (case 1); the earliest publications on the first two segments copied: a one-word mode 1 block
                -- on SA 26 (case 2) and a one-word mode 0 block on SA 11 (case 3), starting T_min after the end of
                -- the frame synchronization message (DB-TM-03, architecture sections 5.1 and 7). Where the shortest
                -- gap lies below T_min at every phase of the load (c20_bm_l8), the one-word mode 0 block at the
                -- shortest gap (case 4): the old block misses the sequence lock of segment 0 and is refused for its
                -- length, the miss shows (DB-TM-04), the block of the next frame is delivered at the write index
                for c in 0 to 4 loop
                    next when c = 4 and not (Load_g = 2 and MemLatency_g = 8);
                    doReset(ringSize => 1536, m1En => '1', m1Sa => 26);
                    fillBlock(512, 1010 + c);
                    Dbc_v     := tbNextCount(Dbc_v);
                    Dtd_v     := dtdOf(1024, '1', '0', 11, Dbc_v);
                    frame;
                    tbDistribute(B_c, Rt_c, Blk_v, Dtd_v, Gap_c, Ok_v);
                    LastDtd_v := Dtd_v;
                    -- In the first of these evaluations: the request log of DB-1 (the measurement of the timing
                    -- budget, verification report) and the reads of DB-WA-01 up to its decision
                    TbMemLog <= c = 0;
                    TbWaArm  <= c = 0;
                    N0_v     := TbNumBlock + TbNumLength;
                    N1_v     := TbNumOvf;
                    K_v      := TbNumLength;
                    fillBlock(512, 1020 + c);
                    Dbc_v    := tbNextCount(Dbc_v);
                    T_v      := Gap_c;
                    if c = 0 then
                        Dtd2_v := dtdOf(512, '1', '1', 26, Dbc_v);
                    elsif c = 1 then
                        Dtd2_v := dtdOf(1024, '1', '0', 11, Dbc_v);
                    elsif c = 2 then
                        Dtd2_v := dtdOf(2, '1', '1', 26, Dbc_v);
                        T_v    := TMin_c;
                    elsif c = 3 then
                        Dtd2_v := dtdOf(2, '1', '0', 11, Dbc_v);
                        T_v    := TMin_c;
                    else
                        Dtd2_v := dtdOf(2, '1', '0', 11, Dbc_v);
                    end if;
                    distributeAt(Dtd2_v, T_v, "overlap case " & to_string(c));
                    LastFrm_v := Frame_v;
                    -- The frame lasts longer than the evaluation of the block before (specification section 4.1)
                    if TbNumBlock + TbNumLength = N0_v then
                        wait until TbNumBlock + TbNumLength /= N0_v for 5 ms;
                    end if;
                    TbMemLog <= false;
                    TbWaArm  <= false;
                    if c = 0 then
                        -- From the frame synchronization to the decision the frame round alone reads the counts of
                        -- SA 27, 28 and 1 receive: no watch round on the path of the decision (DB-WA-01, DB-WA-05)
                        check_value(TbWaDone, ERROR, "overlap case 0: the status words of the evaluation read");
                        check_value(TbWaN27, 1, ERROR, "overlap case 0: reads of the count of SA 27 to the decision");
                        check_value(TbWaN28, 1, ERROR, "overlap case 0: reads of the count of SA 28 to the decision");
                        check_value(TbWaN1, 1, ERROR, "overlap case 0: reads of the count of SA 1 to the decision");
                    end if;
                    if c = 4 then
                        check_value(TbNumLength, K_v + 1, ERROR, "shortest gap below T_min: old block refused");
                        check_value(TbStatDistResult, DiLength_c, ERROR,
                                    "shortest gap below T_min: old block, length error");
                        check_value(TbStatLate, '1', ERROR, "shortest gap below T_min: deadline missed");
                        check_value(TbNumOvf > N1_v, ERROR, "shortest gap below T_min: event overflow");
                    end if;
                    evaluate(DiDelivered_c, "overlap case " & to_string(c) & ", second block");
                    frame;
                    expectDtc(tbDtcOf(Dtd2_v, '0', '0'), "overlap case " & to_string(c));
                    if c < 4 then
                        fillBlock(512, 1010 + c);
                        checkRecord(LastDtd_v, '0', '0', LastFrm_v, "overlap case " & to_string(c) & ", first block",
                                    last => false);
                        fillBlock(512, 1020 + c);
                        checkRecord(Dtd2_v, '0', '0', C_v, "overlap case " & to_string(c) & ", second block");
                        check_value(TbStatLate, '0', ERROR, "overlap case " & to_string(c) & ": no deadline missed");
                    else
                        fillBlock(512, 1020 + c);
                        checkRecord(Dtd2_v, '0', '0', C_v, "shortest gap below T_min: second block at the write index");
                    end if;
                end loop;

                -- The cascade: the old block misses its sequence lock; the mode 1 block of the next frame is refused and
                -- counted, the DTC unchanged, the ring contiguous (DB-TM-04, architecture section 5.1)
                doReset(ringSize => 1536, m1En => '1', m1Sa => 20);
                fillBlock(512, 1030);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(1024, '1', '0', 11, Dbc_v);
                frame;
                tbDistribute(B_c, Rt_c, Blk_v, Dtd_v, Gap_c, Ok_v);
                -- DB-1 slowed down: 24 requests per word time, of which the watch rounds take up to 8
                setLoad(WordT_c - 48);
                frame;
                -- A message of the next frame to SA 26 at the shortest gap: the segment that the evaluation copies last
                sendSeg(26, 32, 0, gap => 4 us);
                fillBlock(64, 1031);
                sendSeg(20, 32, 0, gap => 600 us);
                sendSeg(20, 32, 32, gap => 600 us);
                Dbc_v  := tbNextCount(Dbc_v);
                Dtd2_v := dtdOf(128, '1', '1', 20, Dbc_v);
                tbSendDtd(B_c, Rt_c, Dtd2_v, Gap_c, Ok_v);
                wait for 20 ms;
                setLoad;
                check_value(TbStatLate, '1', ERROR, "cascade: deadline missed");
                check_value(TbStatDistResult, DiLength_c, ERROR, "cascade: old block, length error");
                N0_v   := TbNumOvf;
                evaluate(DiRingFull_c, "cascade: the mode 1 block of the next frame refused");
                check_value(TbStatLost, x"0001", ERROR, "cascade: lost count");
                frame;
                expectDtc(tbDtcOf(Dtd_v, '1', '0'), "cascade: DTC unchanged since the old block");
                expectNoRecord("cascade");
                fillBlock(32, 1032);
                distribute(64, '1', '0', 11, "cascade: the next block parses at the write index");
                -- A frame synchronization while the evaluation of the frame before still runs: the DTD of that frame is
                -- not evaluated, the deadline missed shows; the block of the frame before is delivered (DB-DI-01)
                doReset(ringSize => 1536);
                fillBlock(512, 1035);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(1024, '0', '0', 11, Dbc_v);
                frame;
                tbDistribute(B_c, Rt_c, Blk_v, Dtd_v, Gap_c, Ok_v);
                -- From the frame synchronization on 24 requests per word time: the evaluation outlasts the next frame
                frame;
                setLoad(WordT_c - 48);
                C_v    := Frame_v;
                Dbc_v  := tbNextCount(Dbc_v);
                Dtd2_v := dtdOf(64, '1', '0', 11, Dbc_v);
                tbSendDtd(B_c, Rt_c, Dtd2_v, Gap_c, Ok_v);
                wait for 200 us;
                pulse(TbCmdClr);
                N0_v   := TbNumOvf;
                frame;
                wait for 1 ms;
                check_value(TbStatLate, '1', ERROR, "frame during an evaluation: deadline missed");
                check_value(TbNumOvf, N0_v + 1, ERROR, "frame during an evaluation: event overflow");
                check_value(TbStatDtdPending, '0', ERROR, "frame during an evaluation: DTD not evaluated");
                setLoad;
                wait for 5 ms;
                check_value(TbStatDistResult, DiDelivered_c, ERROR, "frame during an evaluation: block before delivered");
                frame;
                expectDtc(tbDtcOf(Dtd_v, '0', '0'), "frame during an evaluation: DTC of the block before");
                checkRecord(Dtd_v, '0', '0', C_v, "frame during an evaluation: block before");
                -- The next DTD is evaluated normally
                fillBlock(32, 1036);
                distribute(64, '1', '0', 11, "frame during an evaluation: the next DTD");
                -- A segment that the running evaluation has not taken, superseded before the frame round of the next
                -- frame: the frame round marks it and its copy is refused (DB-TM-04). 24 requests per word time from
                -- the frame synchronization of the evaluation on; a message to SA 26 (segment 15, copied last) and the
                -- next frame synchronization come before its copy
                doReset(ringSize => 1536);
                fillBlock(512, 1038);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(1024, '1', '0', 11, Dbc_v);
                frame;
                tbDistribute(B_c, Rt_c, Blk_v, Dtd_v, Gap_c, Ok_v);
                frame;
                setLoad(WordT_c - 48);
                N0_v  := TbNumOvf;
                sendSeg(26, 1, 0);
                frame;
                setLoad;
                wait for 2 ms;
                check_value(TbStatDistResult, DiLength_c, ERROR, "superseded segment: length error");
                check_value(TbStatLate, '1', ERROR, "superseded segment: deadline missed");
                check_value(TbNumOvf > N0_v, ERROR, "superseded segment: event overflow");
                expectNoRecord("superseded segment");
                -- Negative: a load beyond the budget: a mode 1 message missed, visible (DB-TM-04). One request per word
                -- time during the first message, one per two word times from its end to the end of the second: the copy
                -- of the first message reads its words, then its second count shows the second message (DB-WA-02, the
                -- buffer of the first one open to the third); the copies after it at the load of the configuration
                doReset(ringSize => 1536, m1En => '1', m1Sa => 11);
                fillBlock(128, 1040);
                N0_v  := TbNumOvf;
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(256, '1', '1', 11, Dbc_v);
                frame;
                setLoad(WordT_c - 2);

                for i in 0 to 3 loop
                    sendSeg(11, 32, 32 * i);
                    if i = 0 then
                        TbLoadWin  <= 2 * WordT_c;
                        TbLoadBusy <= 2 * WordT_c - 2;
                    elsif i = 1 then
                        setLoad;
                    end if;
                end loop;

                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                evaluate(DiLength_c, "load beyond the budget");
                check_value(TbStatLate, '1', ERROR, "load beyond the budget: deadline missed");
                check_value(TbNumOvf > N0_v, ERROR, "load beyond the budget: event overflow");
                -- Negative: a count that advances by two between two watch rounds (DB-TM-04). The port held while two
                -- mode 1 messages are published: the first one missed, Stat_DbtLate and one event "overflow", the
                -- block of QoS '0' delivered incomplete
                doReset(ringSize => 1536, m1En => '1', m1Sa => 11);
                fillBlock(64, 1060);
                N0_v  := TbNumOvf;
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(128, '0', '1', 11, Dbc_v);
                frame;
                setLoad(WordT_c);
                sendSeg(11, 32, 0);
                sendSeg(11, 32, 32);
                setLoad;
                wait for 500 us;
                check_value(TbStatLate, '1', ERROR, "count advanced by two: deadline missed");
                check_value(TbNumOvf, N0_v + 1, ERROR, "count advanced by two: event overflow");
                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                evaluate(DiIncompl_c, "count advanced by two");
                frame;
                expectDtc(tbDtcOf(Dtd_v, '0', '0'), "count advanced by two");
                checkRecord(Dtd_v, '1', '0', C_v, "count advanced by two", data => false);
                -- Negative: the RT takes a transmit buffer whose next segment is not yet selected (DB-TM-04). A mode 1
                -- acquisition of three segments with the port held from the first read of the BC on: the second read
                -- sends segment 0 again (a deadline missed); the port free during it, the refill of that buffer is
                -- abandoned while the RT sends it (missed again, the buffer sent unchanged); the third read sends
                -- segment 1
                doReset(ringBase => 16#0200#, ringSize => 1536, acqBase => 16#0800#, acqWords => 2048, m1En => '1',
                            m1Sa => 11);
                acqStart("buffer taken before its selection");
                fillBlock(96, 1061);
                submit(192, '0', '1');
                wait until TbStatAcqState = AqOutst_c for 5 ms;
                Abc_v := tbNextCount(Abc_v);
                frame;
                expectAtr(dtdOf(192, '0', '1', 11, Abc_v), "buffer taken before its selection: ATR");
                N0_v  := TbNumOvf;
                setLoad(WordT_c);
                txCommand(11, 32);
                txAnswer(Blk_v(0 to 31), 32, "buffer taken before its selection, first read");
                txCommand(11, 32);
                wait for 30 us;
                setLoad;
                txAnswer(Blk_v(0 to 31), 32, "buffer taken before its selection, second read");
                wait for 50 us;
                check_value(TbStatLate, '1', ERROR, "buffer taken before its selection: deadline missed");
                check_value(TbNumOvf, N0_v + 2, ERROR, "buffer taken before its selection: two events overflow");
                txCommand(11, 32);
                txAnswer(Blk_v(32 to 63), 32, "buffer taken before its selection, third read");

                -- The last mode 1 message of a frame published while the port is held until after the next frame
                -- synchronization: the frame round counts it, and it is copied before the decision (architecture
                -- section 5.1); with the DTD after it (case 0) and with the DTD read before it (case 1), the block
                -- delivered, no deadline missed
                for c in 0 to 1 loop
                    doReset(ringSize => 1536, m1En => '1', m1Sa => 11);
                    fillBlock(64, 1062 + c);
                    Dbc_v := tbNextCount(Dbc_v);
                    Dtd_v := dtdOf(128, '1', '1', 11, Dbc_v);
                    frame;
                    sendSeg(11, 32, 0);
                    -- The first message copied before the port is held
                    wait for 200 us;
                    if c = 1 then
                        tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                        if TbStatDtdPending = '0' then
                            o1553WaitHigh(TbStatDtdPending, Publish_c, "last message, case 1: DTD read");
                        end if;
                    end if;
                    setLoad(WordT_c);
                    sendSeg(11, 32, 32);
                    if c = 0 then
                        tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                    end if;
                    frame;
                    C_v := Frame_v;
                    setLoad;
                    wait for 2 ms;
                    check_value(TbStatDistResult, DiDelivered_c, ERROR,
                                "last message, case " & to_string(c) & ": result of the evaluation");
                    check_value(TbStatLate, '0', ERROR, "last message, case " & to_string(c) & ": no deadline missed");
                    frame;
                    expectDtc(tbDtcOf(Dtd_v, '0', '0'), "last message, case " & to_string(c));
                    checkRecord(Dtd_v, '0', '0', C_v, "last message, case " & to_string(c));
                end loop;

                -- Negative: a frame round held until after the next frame synchronization (DB-DI-01, DB-TM-04). The DTD
                -- of a mode 1 block published while the port is held, so that the frame round finds it still to be
                -- read; the port held again before the last job of that round, while a mode 1 message of the next
                -- frame is published and the next frame synchronization comes. The next frame round finds the
                -- evaluation undecided: the DTD not evaluated, Stat_DbtLate and one event "overflow", no record, the
                -- DTC that of the RT reset; the message counted by that round copied before the decision and dropped
                -- with the collection. DB-1 goes on: the block of the following frame delivered
                doReset(ringSize => 1536, m1En => '1', m1Sa => 11);
                fillBlock(32, 1064);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(64, '0', '1', 11, Dbc_v);
                frame;
                sendSeg(11, 32, 0);
                wait for 200 us;
                N0_v  := TbNumOvf;
                setLoad(WordT_c);
                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                -- The port released once DB-1 has the frame synchronization, so that the frame round comes before the
                -- read of the DTD
                K_v := TbNumFrame;
                frameQueued;
                wait until TbNumFrame /= K_v for 1 ms;
                check_value(TbNumFrame /= K_v, ERROR, "held frame round: first frame synchronization");
                setLoad;
                -- The fourth job of the frame round (the counts of SA 23 to 26): the port held before its last job
                waitDbRead(tbDescAddr('0', 23, 2), "held frame round");
                setLoad(WordT_c);
                sendSeg(11, 32, 0);
                K_v   := TbNumFrame;
                frameQueued;
                wait until TbNumFrame /= K_v for 1 ms;
                check_value(TbNumFrame /= K_v, ERROR, "held frame round: second frame synchronization");
                setLoad;
                wait for 2 ms;
                check_value(TbStatLate, '1', ERROR, "held frame round: deadline missed");
                check_value(TbNumOvf, N0_v + 1, ERROR, "held frame round: one event overflow");
                expectNoRecord("held frame round");
                expectDtc(tbDtcAfterRtReset, "held frame round: DTC of the RT reset");
                fillBlock(32, 1065);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(64, '0', '1', 11, Dbc_v);
                sendSeg(11, 32, 0);
                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                evaluate(DiDelivered_c, "after the held frame round");
                frame;
                expectDtc(tbDtcOf(Dtd_v, '0', '0'), "after the held frame round");
                checkRecord(Dtd_v, '0', '0', C_v, "after the held frame round");

            elsif run("test_double_errors") then
                -- TC-DB-10
                doReset(m1En => '1', m1Sa => 11);

                -- Word 1 of the DTD, the message count, the status word of SA 27 and word 0 of the DTD: not acted on
                -- (DB-FT-03)
                for e in 0 to 3 loop
                    fillBlock(32, 1100 + e);
                    Dbc_v := tbNextCount(Dbc_v);
                    Dtd_v := dtdOf(64, '1', '0', 11, Dbc_v);
                    frame;
                    sendSeg(11, 32, 0);
                    setLoad(WordT_c);
                    tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                    if e = 0 then
                        TbMem_v.setErr(tbBufAddr('0', 27, pubOf(27), 1), TbMemDouble);
                    elsif e = 1 then
                        TbMem_v.setErr(tbDescAddr('0', 27, 2), TbMemDouble);
                    elsif e = 2 then
                        TbMem_v.setErr(tbDescAddr('0', 27, 1), TbMemDouble);
                    else
                        TbMem_v.setErr(tbBufAddr('0', 27, pubOf(27), 0), TbMemDouble);
                    end if;
                    setLoad;
                    wait for 100 us;
                    check_value(TbStatDed, '1', ERROR, "double error " & to_string(e) & " of SA 27: flag");
                    check_value(TbStatDtdPending, '0', ERROR, "double error " & to_string(e) & " of SA 27: no DTD");
                    pulse(TbCmdClr);
                    -- The host repairs the word: a repaired count shows the DTD as new, which is then evaluated; the
                    -- DTD whose word or status word was read with the double error stays taken
                    if e = 0 then
                        TbMem_v.hostWrite(tbBufAddr('0', 27, pubOf(27), 1),
                                          TbMem_v.hostRead(tbBufAddr('0', 27, pubOf(27), 1)));
                    elsif e = 1 then
                        TbMem_v.hostWrite(tbDescAddr('0', 27, 2), TbMem_v.hostRead(tbDescAddr('0', 27, 2)));
                    elsif e = 2 then
                        TbMem_v.hostWrite(tbDescAddr('0', 27, 1), TbMem_v.hostRead(tbDescAddr('0', 27, 1)));
                    else
                        TbMem_v.hostWrite(tbBufAddr('0', 27, pubOf(27), 0),
                                          TbMem_v.hostRead(tbBufAddr('0', 27, pubOf(27), 0)));
                    end if;
                    if e = 1 then
                        evaluate(DiDelivered_c, "repaired message count");
                        frame;
                        expectDtc(tbDtcOf(Dtd_v, '0', '0'), "repaired message count");
                        checkRecord(Dtd_v, '0', '0', C_v, "repaired message count");
                    else
                        frame;
                        wait for 2 ms;
                        expectNoRecord("double error " & to_string(e) & " of SA 27");
                    end if;
                end loop;

                -- The second count of the sequence-locked read of a DTD read with a double error in two check bits, the
                -- count itself unchanged (the error injected after the status word of the read and repaired after the
                -- count): not acted on, the flag (DB-FT-03)
                fillBlock(32, 1104);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(64, '1', '0', 11, Dbc_v);
                frame;
                sendSeg(11, 32, 0);
                setLoad(WordT_c);
                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                setLoad;
                waitDbRead(tbDescAddr('0', 27, 1), "second count of the DTD read");
                TbMem_v.setErr(tbDescAddr('0', 27, 2), TbMemDoubleCheck);
                waitDbRead(tbDescAddr('0', 27, 2), "second count of the DTD read");
                TbMem_v.hostWrite(tbDescAddr('0', 27, 2), TbMem_v.hostRead(tbDescAddr('0', 27, 2)));
                wait for 100 us;
                check_value(TbStatDed, '1', ERROR, "second count of the DTD read with a double error: flag");
                check_value(TbStatDtdPending, '0', ERROR, "second count of the DTD read with a double error: no DTD");
                pulse(TbCmdClr);
                frame;
                wait for 2 ms;
                expectNoRecord("second count of the DTD read with a double error");

                -- A word of a mode 0 segment and of a mode 1 message: written as read, the record marked
                for m in 0 to 1 loop
                    fillBlock(64, 1110 + m);
                    Dbc_v := tbNextCount(Dbc_v);
                    Dtd_v := dtdOf(128, '1', sl(m = 1), 11, Dbc_v);
                    frame;
                    sendSeg(11, 32, 0);
                    -- Mode 1: the copy of message 1 ends before DB-1 is held, else message 2 supersedes it
                    wait for 100 us;
                    setLoad(WordT_c);
                    if m = 0 then
                        sendSeg(12, 32, 32);
                        TbMem_v.setErr(tbBufAddr('0', 12, pubOf(12), 5), TbMemDouble);
                        setLoad;
                    else
                        sendSeg(11, 32, 32);
                        TbMem_v.setErr(tbBufAddr('0', 11, pubOf(11), 5), TbMemDouble);
                        setLoad;
                    end if;
                    tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                    evaluate(DiDelivered_c, "double error in a block word, mode " & to_string(m));
                    frame;
                    checkRecord(Dtd_v, '0', '1', C_v, "double error in a block word, mode " & to_string(m),
                                badIdx => 37);
                end loop;

                pulse(TbCmdClr);
                -- A word of the acquisition buffer before the ATR: no ATR, result double error (DB-FT-04)
                acqStart("start");
                fillBlock(32, 1120);
                TbMem_v.setErr(AqBase_v + 3, TbMemDouble);
                N0_v         := TbNumAcqDone;
                TbCfgAcqSize <= std_logic_vector(to_unsigned(64, 12));
                TbCfgAcqQos  <= '1';
                TbCfgAcqMode <= '0';
                pulse(TbCmdAcqSubmit);
                wait for 200 us;
                check_value(TbStatAcqResult(2 downto 0), ArDed_c, ERROR, "acquisition buffer: result double error");
                check_value(TbNumAcqDone, N0_v + 1, ERROR, "acquisition buffer: event acquisition done");
                check_value(TbStatAcqState, AqIdle_c, ERROR, "acquisition buffer: idle");
                frame;
                expectAtr(dtdOf(0, '0', '0', 11, 0), "acquisition buffer: no ATR");
                TbMem_v.hostWrite(AqBase_v + 3, Blk_v(3));
                -- A later mode 1 segment: written as read, the result marked (bit 3)
                doReset(ringBase => 16#0200#, ringSize => 1536, acqBase => 16#0800#, acqWords => 2048, m1En => '1',
                            m1Sa => 11);
                acqStart("start, mode 1");
                fillBlock(96, 1121);
                acquire(160, '1', '1', 11, "mode 1 segment 2 with a double error", dedAt => 66);
                check_value(TbStatAcqResult(3), '1', ERROR, "mode 1 segment 2: result marked");
                -- The control word of SA 28T: written with the selection and the other bits '0' (DB-FT-05)
                W_v        := TbMem_v.hostRead(tbDescAddr('1', 28, 0)) or x"0006";
                TbMem_v.hostWrite(tbDescAddr('1', 28, 0), W_v);
                TbMem_v.setErr(tbDescAddr('1', 28, 0), TbMemDouble);
                pulse(TbCmdClr);
                pulse(TbCmdAcqReset);
                wait for 200 us;
                check_value(TbStatDed, '1', ERROR, "control word: flag");
                W_v        := TbMem_v.hostRead(tbDescAddr('1', 28, 0));
                check_value(W_v(15 downto 1), "000000000000000", ERROR, "control word: bits 15 to 1 zero");
                frame;
                Pw_v       := TbPwZero_c;
                Pw_v.Reset := '1';
                Pw_v.Sa    := TbSaData0_c;
                expectAtr(Pw_v, "control word repaired: the reset request sent");
                -- The control word of SA 12T read with a double error by the preparation of a mode 0 acquisition: the
                -- segment into buffer 0, the control word written with the selection and the other bits '0', the flag;
                -- the block acquired intact (DB-FT-03, DB-FT-05)
                acqStart("start, control words");
                pulse(TbCmdClr);
                W_v := TbMem_v.hostRead(tbDescAddr('1', 12, 0)) or x"0006";
                TbMem_v.hostWrite(tbDescAddr('1', 12, 0), W_v);
                TbMem_v.setErr(tbDescAddr('1', 12, 0), TbMemDouble);
                fillBlock(64, 1150);
                acquire(128, '1', '0', 11, "control word of SA 12T with a double error");
                check_value(TbStatDed, '1', ERROR, "control word of SA 12T: flag");
                W_v := TbMem_v.hostRead(tbDescAddr('1', 12, 0));
                check_value(W_v(15 downto 1), "000000000000000", ERROR, "control word of SA 12T: bits 15 to 1 zero");
                -- The control word of the mode 1 subaddress read with a double error by the switch to the next segment
                -- (the port held from before the first read of the BC until the RT has read the control word): the
                -- flag; each segment sent once and in order (DB-FT-03, DB-AQ-03)
                pulse(TbCmdClr);
                fillBlock(64, 1151);
                submit(128, '1', '1');
                wait until TbStatAcqState = AqOutst_c for 5 ms;
                Abc_v      := tbNextCount(Abc_v);
                frame;
                expectAtr(dtdOf(128, '1', '1', 11, Abc_v), "switch with a double error: ATR");
                setLoad(WordT_c);
                txCommand(11, 32);
                wait for 4 us;
                TbMem_v.setErr(tbDescAddr('1', 11, 0), TbMemDouble);
                setLoad;
                txAnswer(Blk_v(0 to 31), 32, "switch with a double error, segment 0");
                txCommand(11, 32);
                txAnswer(Blk_v(32 to 63), 32, "switch with a double error, segment 1");
                check_value(TbStatDed, '1', ERROR, "switch with a double error: flag");
                Atc_v      := Atr_v;
                Atc_v.Flag := '0';
                tbSendAtc(B_c, Rt_c, Atc_v, Gap_c, Ok_v);
                frame;
                wait for 100 us;
                check_value(TbStatAcqResult(2 downto 0), ArSuccess_c, ERROR, "switch with a double error: successful");

                -- Word 1 of an ATC read with a double error at the frame synchronization: not acted on, the flag, the
                -- transfer still outstanding; the ATC sent again ends it (DB-FT-03, DB-AQ-05)
                pulse(TbCmdClr);
                fillBlock(32, 1152);
                acquire(64, '1', '0', 11, "ATC with a double error", atcEnd => true);
                TbMem_v.setErr(tbBufAddr('0', 28, pubOf(28), 1), TbMemDouble);
                frame;
                wait for 100 us;
                check_value(TbStatDed, '1', ERROR, "ATC with a double error: flag");
                check_value(TbStatAcqState, AqOutst_c, ERROR, "ATC with a double error: still outstanding");
                tbSendAtc(B_c, Rt_c, Atc_v, Gap_c, Ok_v);
                frame;
                wait for 100 us;
                check_value(TbStatAcqState, AqIdle_c, ERROR, "ATC sent again: idle");
                check_value(TbStatAcqResult(2 downto 0), ArSuccess_c, ERROR, "ATC sent again: successful");
                -- Word 1 of the reset services command read with a double error (the port held while it is published
                -- and the word corrupted): no reset, the flag (DB-FT-03, DB-WA-04)
                pulse(TbCmdClr);
                setLoad(WordT_c);
                tbSendResetServices(B_c, Rt_c, Gap_c, Ok_v);
                TbMem_v.setErr(tbBufAddr('0', 1, pubOf(1), 1), TbMemDouble);
                setLoad;
                wait for 100 us;
                check_value(TbStatDed, '1', ERROR, "reset services command with a double error: flag");
                check_value(TbStatAcqState, AqIdle_c, ERROR, "reset services command with a double error: no reset");
                TbMem_v.hostWrite(tbBufAddr('0', 1, pubOf(1), 1), TbMem_v.hostRead(tbBufAddr('0', 1, pubOf(1), 1)));
                -- The receive status word of SA 1 read with a double error after a reset services command of 32 words
                -- (its word count read as 33; the port held while it is published and the word corrupted): no reset,
                -- the flag (DB-FT-03)
                pulse(TbCmdClr);
                fillBlock(32, 1153);
                Blk_v(1)(0) := '1';
                setLoad(WordT_c);
                sendSeg(1, 32, 0);
                TbMem_v.setErr(tbDescAddr('0', 1, 1), TbMemDouble);
                setLoad;
                wait for 100 us;
                check_value(TbStatDed, '1', ERROR, "status word of SA 1 with a double error: flag");
                check_value(TbStatAcqState, AqIdle_c, ERROR, "status word of SA 1 with a double error: no reset");
                TbMem_v.hostWrite(tbDescAddr('0', 1, 1), TbMem_v.hostRead(tbDescAddr('0', 1, 1)));

                -- The message counts of SA 28 and SA 1 receive read with a double error by the watch rounds: not taken,
                -- the flag (DB-FT-03)
                for s in 0 to 1 loop
                    pulse(TbCmdClr);
                    K_v := 28 - 27 * s;
                    TbMem_v.setErr(tbDescAddr('0', K_v, 2), TbMemDouble);
                    wait for 50 us;
                    check_value(TbStatDed, '1', ERROR, "message count of SA " & to_string(K_v) & ": flag");
                    TbMem_v.hostWrite(tbDescAddr('0', K_v, 2), TbMem_v.hostRead(tbDescAddr('0', K_v, 2)));
                end loop;

                -- Mode 0 blocks of 130 bytes with QoS '0' (DB-FT-03): the message count of SA 12 read with a double
                -- error by the frame round (case 0: the segment not new in the frame, no sequence lock for it); the
                -- receive status word of SA 12 read with a double error (case 1: the segment not taken); the second
                -- count of the sequence lock of SA 12 read with a double error (case 2: the segment missed,
                -- Stat_DbtLate and the event "overflow"). Each delivered incomplete with the flag
                doReset;

                for e in 0 to 2 loop
                    pulse(TbCmdClr);
                    fillBlock(96, 1130 + e);
                    Dbc_v := tbNextCount(Dbc_v);
                    Dtd_v := dtdOf(130, '0', '0', 11, Dbc_v);
                    N0_v  := TbNumOvf;
                    frame;
                    sendSeg(11, 32, 0);
                    sendSeg(12, 32, 32);
                    sendSeg(13, 1, 64);
                    if e < 2 then
                        TbMem_v.setErr(tbDescAddr('0', 12, 2 - e), TbMemDouble);
                    end if;
                    tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                    if e = 2 then
                        -- At the status words of the evaluation: the counts of the frame round taken
                        frameQueued;
                        waitDbRead(tbDescAddr('0', 12, 1), "double error 2 of SA 12");
                        TbMem_v.setErr(tbDescAddr('0', 12, 2), TbMemDouble);
                        tbWaitSent(B_c, 1 ms);
                    else
                        frame;
                    end if;
                    C_v := Frame_v;
                    wait for 2 ms;
                    check_value(TbStatDistResult, DiIncompl_c, ERROR, "double error " & to_string(e) & " of SA 12: result");
                    check_value(TbStatDed, '1', ERROR, "double error " & to_string(e) & " of SA 12: flag");
                    check_value(TbStatLate, sl(e = 2), ERROR, "double error " & to_string(e) & " of SA 12: deadline");
                    check_value(TbNumOvf - N0_v, e / 2, ERROR, "double error " & to_string(e) & " of SA 12: overflow");
                    TbMem_v.hostWrite(tbDescAddr('0', 12, 1), TbMem_v.hostRead(tbDescAddr('0', 12, 1)));
                    TbMem_v.hostWrite(tbDescAddr('0', 12, 2), TbMem_v.hostRead(tbDescAddr('0', 12, 2)));
                    frame;
                    expectDtc(tbDtcOf(Dtd_v, '0', '0'), "double error " & to_string(e) & " of SA 12");
                    -- With the status word corrupted the copy takes the other buffer of SA 12
                    checkRecord(Dtd_v, '1', '0', C_v, "double error " & to_string(e) & " of SA 12", data => e /= 1);
                end loop;

                -- Mode 1 on SA 11 (DB-FT-03): the message count read with a double error by a watch round (case 0: not
                -- taken, the flag; once the host has repaired the count the message is copied, the block delivered);
                -- the receive status word read with a double error by the copy (case 1: the message not taken, the
                -- block of QoS '0' incomplete with zeros); the count read with a double error by the frame round after
                -- the message has been copied (case 2: the end of the collection unknown, the message counts as missed,
                -- Stat_DbtLate and the event "overflow", the block of QoS '1' refused for its length). In cases 0 and 1
                -- the port is held while the message is published and the word corrupted
                doReset(m1En => '1', m1Sa => 11);

                for e in 0 to 2 loop
                    pulse(TbCmdClr);
                    fillBlock(32, 1140 + e);
                    Dbc_v := tbNextCount(Dbc_v);
                    Dtd_v := dtdOf(64, sl(e = 2), '1', 11, Dbc_v);
                    N0_v  := TbNumOvf;
                    frame;
                    if e < 2 then
                        setLoad(WordT_c);
                        sendSeg(11, 32, 0);
                        TbMem_v.setErr(tbDescAddr('0', 11, 2 - e), TbMemDouble);
                        setLoad;
                        wait for 100 us;
                        check_value(TbStatDed, '1', ERROR, "mode 1, double error " & to_string(e) & ": flag");
                        TbMem_v.hostWrite(tbDescAddr('0', 11, 2 - e), TbMem_v.hostRead(tbDescAddr('0', 11, 2 - e)));
                        wait for 100 us;
                        tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                    else
                        sendSeg(11, 32, 0);
                        wait for 100 us;
                        tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                        TbMem_v.setErr(tbDescAddr('0', 11, 2), TbMemDouble);
                    end if;
                    frame;
                    C_v := Frame_v;
                    wait for 2 ms;
                    if e = 0 then
                        check_value(TbStatDistResult, DiDelivered_c, ERROR, "mode 1, double error 0: result");
                    elsif e = 1 then
                        check_value(TbStatDistResult, DiIncompl_c, ERROR, "mode 1, double error 1: result");
                    else
                        check_value(TbStatDistResult, DiLength_c, ERROR, "mode 1, double error 2: result");
                        check_value(TbStatDed, '1', ERROR, "mode 1, double error 2: flag");
                    end if;
                    check_value(TbStatLate, sl(e = 2), ERROR, "mode 1, double error " & to_string(e) & ": deadline");
                    check_value(TbNumOvf - N0_v, e / 2, ERROR, "mode 1, double error " & to_string(e) & ": overflow");
                    TbMem_v.hostWrite(tbDescAddr('0', 11, 2), TbMem_v.hostRead(tbDescAddr('0', 11, 2)));
                    frame;
                    if e = 2 then
                        expectDtc(tbDtcOf(Dtd_v, '1', '0'), "mode 1, double error 2");
                        expectNoRecord("mode 1, double error 2");
                    else
                        expectDtc(tbDtcOf(Dtd_v, '0', '0'), "mode 1, double error " & to_string(e));
                        checkRecord(Dtd_v, sl(e = 1), '0', C_v, "mode 1, double error " & to_string(e),
                                    zeroAt => 4096 * (1 - e));
                    end if;
                end loop;

                -- The second count of the copy of a mode 1 message read with a double error in two check bits, the
                -- count itself unchanged (the port held while the message is published, the error injected after the
                -- status word of the copy and repaired after the count): the message missed, the flag, Stat_DbtLate
                -- and the event "overflow", the block of QoS '0' incomplete with zeros (DB-FT-03)
                pulse(TbCmdClr);
                fillBlock(64, 1143);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(128, '0', '1', 11, Dbc_v);
                N0_v  := TbNumOvf;
                frame;
                sendSeg(11, 32, 0);
                wait for 100 us;
                setLoad(WordT_c);
                sendSeg(11, 32, 32);
                setLoad;
                waitDbRead(tbDescAddr('0', 11, 1), "mode 1, second count with a double error");
                TbMem_v.setErr(tbDescAddr('0', 11, 2), TbMemDoubleCheck);
                waitDbRead(tbDescAddr('0', 11, 2), "mode 1, second count with a double error");
                TbMem_v.hostWrite(tbDescAddr('0', 11, 2), TbMem_v.hostRead(tbDescAddr('0', 11, 2)));
                wait for 50 us;
                check_value(TbStatDed, '1', ERROR, "mode 1, second count with a double error: flag");
                check_value(TbStatLate, '1', ERROR, "mode 1, second count with a double error: deadline");
                check_value(TbNumOvf - N0_v, 1, ERROR, "mode 1, second count with a double error: overflow");
                tbSendDtd(B_c, Rt_c, Dtd_v, Gap_c, Ok_v);
                evaluate(DiIncompl_c, "mode 1, second count with a double error");
                frame;
                expectDtc(tbDtcOf(Dtd_v, '0', '0'), "mode 1, second count with a double error");
                checkRecord(Dtd_v, '1', '0', C_v, "mode 1, second count with a double error", zeroAt => 32);

            elsif run("test_disable") then

                -- TC-DB-11: Cfg_DbtEn falls during the evaluation of a mode 0 block of 130 bytes, swept across the frame
                -- round, the status reads and the copy; once the BC becoming active instead
                for d in 0 to 36 loop
                    doReset;
                    fillBlock(96, 1200 + d);
                    Dbc_v := tbNextCount(Dbc_v);
                    Dtd_v := dtdOf(130, '1', '0', 11, Dbc_v);
                    frame;
                    tbDistribute(B_c, Rt_c, Blk_v, Dtd_v, Gap_c, Ok_v);
                    -- The frame synchronization message queued; the deactivation d x 11 cycles after the pulse of the RT
                    N0_v     := TbNumFrame;
                    Frame_v  := (Frame_v + 1) mod 256;
                    Got_v(0) := tbFrameData(Frame_v);
                    tbSendCmd(B_c, tbCmd(31, '0', 0, 17), Gap_c);
                    tbSendData(B_c, Got_v, 1);
                    wait until TbNumFrame /= N0_v for 1 ms;
                    clk(11 * d);
                    if d = 36 then
                        TbBcActive <= '1';
                    else
                        TbCfgEn <= '0';
                    end if;
                    wait until rising_edge(TbClk) and TbStatActive = '0';
                    N0_v := TbMem_v.dbtRdCount + TbMem_v.dbtWrCount;
                    wait for 50 us;
                    check_value(TbMem_v.dbtRdCount + TbMem_v.dbtWrCount, N0_v, ERROR,
                                "deactivation " & to_string(d) & ": no request after it");
                    C_v  := to_integer(unsigned(TbStatWrIdx));
                    check_value(C_v = 0 or C_v = 4 + 65, ERROR,
                                "deactivation " & to_string(d) & ": the write index not over a part of a record");
                    if C_v = 4 + 65 then
                        checkRecord(Dtd_v, '0', '0', Frame_v, "deactivation " & to_string(d) & ": whole record");
                    end if;
                    -- Active again: the RT reset of the activation, write index and sequence number from 0
                    TbBcActive <= '0';
                    TbCfgEn    <= '1';
                    o1553WaitHigh(TbStatActive, 10 us, "active again");
                    wait for 300 us;
                    check_value(to_integer(unsigned(TbStatWrIdx)), 0, ERROR, "active again: write index 0");
                    RdPos_v    := 0;
                    Seq_v      := 0;
                    TbCfgRdIdx <= (others => '0');
                    frame;
                    expectDtc(tbDtcAfterRtReset, "active again: DTC of the RT reset");
                    fillBlock(32, 1300 + d);
                    distribute(64, '1', '0', 11, "active again: next block");
                end loop;

                -- During the preparation of an acquisition: no request after the deactivation, the ATR of the activation
                -- consistent
                for d in 0 to 4 loop
                    doReset;
                    acqStart("start");
                    fillBlock(512, 1400 + d);

                    for i in 0 to 511 loop
                        TbMem_v.hostWrite(AqBase_v + i, Blk_v(i));
                    end loop;

                    TbCfgAcqSize   <= std_logic_vector(to_unsigned(1024, 12));
                    TbCfgAcqQos    <= '1';
                    TbCfgAcqMode   <= '0';
                    wait until rising_edge(TbClk);
                    TbCmdAcqSubmit <= '1';
                    wait until rising_edge(TbClk);
                    TbCmdAcqSubmit <= '0';
                    clk(2 ** (d + 2));
                    TbCfgEn        <= '0';
                    wait until rising_edge(TbClk) and TbStatActive = '0';
                    N0_v           := TbMem_v.dbtRdCount + TbMem_v.dbtWrCount;
                    wait for 50 us;
                    check_value(TbMem_v.dbtRdCount + TbMem_v.dbtWrCount, N0_v, ERROR,
                                "deactivation in the preparation " & to_string(d) & ": no request after it");
                    TbCfgEn        <= '1';
                    o1553WaitHigh(TbStatActive, 10 us, "active again");
                    wait for 300 us;
                    acqStart("preparation " & to_string(d) & ", active again");
                end loop;

            elsif run("test_ownership") then
                -- TC-DB-12: the event and interrupt enables of the control words, set by the host before the activation,
                -- kept by every selection of DB-1
                doReset(enable => false);

                for sa in 11 to 28 loop
                    TbMem_v.hostWrite(tbDescAddr('1', sa, 0), x"0006");
                end loop;

                TbCfgEn <= '1';
                o1553WaitHigh(TbStatActive, 10 us, "DB-1 active");
                wait for 300 us;
                acqStart("start");
                fillBlock(512, 1500);
                acquire(1024, '1', '0', 11, "mode 0, 1024 bytes");

                for sa in 11 to 28 loop
                    W_v := TbMem_v.hostRead(tbDescAddr('1', sa, 0));
                    check_value(W_v(2 downto 1), "11", ERROR, "control word of SA " & to_string(sa) & "T: enables kept");
                end loop;

                -- The host writes the ATR buffers and the control word of SA 28T while DB-1 is active: the next write of
                -- DB-1 replaces them, and the BC reads the ATR of DB-1 as a consistent pair (D32)
                for b in 0 to 1 loop
                    TbMem_v.hostWrite(tbBufAddr('1', 28, b, 0), x"0FFF");
                    TbMem_v.hostWrite(tbBufAddr('1', 28, b, 1), x"E5AA");
                end loop;

                W_v := TbMem_v.hostRead(tbDescAddr('1', 28, 0));
                TbMem_v.hostWrite(tbDescAddr('1', 28, 0), W_v xor x"0001");
                fillBlock(32, 1501);
                acquire(64, '0', '0', 11, "after the host write of SA 28T");
                -- The host resets the acquisition protocol twice while the RT sends the ATR of a transfer for a transmit
                -- command of 32 words: the first reset ATR goes into the other buffer, the second waits until the RT
                -- has read the last word of the buffer it sends (D9); the BC reads the ATR of the transfer as a
                -- consistent pair, then the reset request (DB-RS-02)
                fillBlock(32, 1502);
                submit(64, '0', '0');
                wait until TbStatAcqState = AqOutst_c for 5 ms;
                Abc_v      := tbNextCount(Abc_v);
                Pw_v       := dtdOf(64, '0', '0', 11, Abc_v);
                txCommand(28, 32);
                wait for 1 us;
                pulse(TbCmdAcqReset);
                wait for 500 ns;
                pulse(TbCmdAcqReset);
                txAnswer(tbPwWords(Pw_v), 32, "ATR in use");
                Pw_v       := TbPwZero_c;
                Pw_v.Reset := '1';
                Pw_v.Sa    := TbSaData0_c;
                frame;
                expectAtr(Pw_v, "ATR in use: the reset request after it");
                -- A mode 1 submit while the BC reads 32 words of the selected buffer of the mode 1 subaddress: segment 0
                -- goes into the other buffer, segment 1 into the buffer the RT sends once the RT has read its last
                -- word (D9); the BC reads that buffer as it was, then acquires the block
                doReset(m1En => '1', m1Sa => 11);
                acqStart("mode 1, buffer in use");
                P_v := 0;
                if TbMem_v.hostRead(tbDescAddr('1', 11, 0))(0) = '1' then
                    P_v := 1;
                end if;

                for i in 0 to 31 loop
                    Got_v(i) := TbMem_v.hostRead(tbBufAddr('1', 11, P_v, i));
                end loop;

                fillBlock(64, 1503);

                for i in 0 to 63 loop
                    TbMem_v.hostWrite(AqBase_v + i, Blk_v(i));
                end loop;

                txCommand(11, 32);
                wait for 10 us;
                TbCfgAcqSize <= std_logic_vector(to_unsigned(128, 12));
                TbCfgAcqQos  <= '1';
                TbCfgAcqMode <= '1';
                pulse(TbCmdAcqSubmit);
                txAnswer(Got_v(0 to 31), 32, "mode 1 buffer in use");
                wait until TbStatAcqState = AqOutst_c for 5 ms;
                check_value(TbStatAcqState, AqOutst_c, ERROR, "mode 1 buffer in use: transfer outstanding");
                Abc_v        := tbNextCount(Abc_v);
                frame;
                expectAtr(dtdOf(128, '1', '1', 11, Abc_v), "mode 1 buffer in use: ATR");
                tbAcquire(B_c, Rt_c, Atr_v, Gap_c, Ok_v, Got_v);
                check_value(Ok_v, ERROR, "mode 1 buffer in use: every segment answered");

                for i in 0 to 63 loop
                    if Got_v(i) /= Blk_v(i) then
                        check_value(Got_v(i), Blk_v(i), ERROR, "mode 1 buffer in use: acquired word " & to_string(i));
                    end if;
                end loop;

            elsif run("test_acquisition_cases") then
                -- TC-DB-14. While DB-1 is inactive a submit and a reset of the acquisition protocol have no effect
                -- (DB-AQ-01, DB-EN-02)
                doReset(enable => false);
                TbCfgAcqSize <= std_logic_vector(to_unsigned(64, 12));
                TbCfgAcqQos  <= '1';
                TbCfgAcqMode <= '0';
                pulse(TbCmdAcqSubmit);
                pulse(TbCmdAcqReset);
                check_value(TbStatRefused, '0', ERROR, "inactive after the reset: submit not refused");
                check_value(TbStatAcqState, AqResetOut_c, ERROR, "inactive after the reset: acquisition state");
                check_value(TbMem_v.dbtRdCount + TbMem_v.dbtWrCount, 0, ERROR, "inactive after the reset: no request");
                TbCfgEn      <= '1';
                o1553WaitHigh(TbStatActive, 10 us, "DB-1 active");
                wait for 300 us;
                -- A submit at the grant of the reset, the ATC sent in the frame of a block: at the next frame
                -- synchronization the evaluation of the block, then the ATC, then the DTC write, then the ATR with the
                -- reset flag '0'. The port of DB-1 held from the grant on, so that the DTC is being written and that ATR
                -- is still to come: the submit accepted, and a second submit while the transfer is prepared refused
                -- (DB-AQ-01); the preparation follows the write of that ATR
                frame;
                expectAtr(resetRequest, "submit at the grant: reset request");
                tbSendAtc(B_c, Rt_c, resetRequest, Gap_c, Ok_v);
                check_value(Ok_v, ERROR, "submit at the grant: ATC with the reset flag");
                fillBlock(32, 1699);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(64, '1', '0', 11, Dbc_v);
                tbDistribute(B_c, Rt_c, Blk_v, Dtd_v, Gap_c, Ok_v);
                check_value(Ok_v, ERROR, "submit at the grant: block distributed");
                fillBlock(32, 1700);

                for i in 0 to 31 loop
                    TbMem_v.hostWrite(AqBase_v + i, Blk_v(i));
                end loop;

                frameQueued;
                C_v  := Frame_v;
                wait until TbStatAcqState = AqIdle_c for 1 ms;
                check_value(TbStatAcqState, AqIdle_c, ERROR, "submit at the grant: reset granted");
                setLoad(WordT_c);
                N0_v := TbMem_v.dbtWrCount;
                pulse(TbCmdAcqSubmit);
                check_value(TbStatRefused, '0', ERROR, "submit at the grant: accepted");
                check_value(TbStatAcqState, AqPrepare_c, ERROR, "submit at the grant: preparing");
                pulse(TbCmdAcqSubmit);
                check_value(TbStatRefused, '1', ERROR, "second submit while the transfer is prepared: refused");
                pulse(TbCmdClr);
                tbWaitSent(B_c, 1 ms);
                setLoad;
                wait until TbStatAcqState = AqOutst_c for 5 ms;
                check_value(TbStatAcqState, AqOutst_c, ERROR, "submit at the grant: transfer outstanding");
                -- The writes of DB-1 from the submit on: the control word of SA 28T (the end of the ATR write) before the
                -- first word of the segment in SA 11T
                N1_v := 0;
                K_v  := 0;

                for i in N0_v to TbMem_v.dbtWrCount - 1 loop
                    P_v := TbMem_v.dbtWrAddr(i);
                    if N1_v = 0 and P_v = tbDescAddr('1', 28, 0) then
                        N1_v := i + 1;
                    end if;
                    if K_v = 0 and P_v >= tbBufAddr('1', 11, 0, 0) and P_v < tbBufAddr('1', 12, 0, 0) then
                        K_v := i + 1;
                    end if;
                end loop;

                check_value(N1_v > 0 and K_v > N1_v, ERROR,
                            "submit at the grant: the ATR written before the segment (writes " & to_string(N1_v) &
                            " and " & to_string(K_v) & ")");
                acquire(64, '1', '0', 11, "submit at the grant", doSub => false);
                expectDtc(tbDtcOf(Dtd_v, '0', '0'), "submit at the grant");
                fillBlock(32, 1699);
                checkRecord(Dtd_v, '0', '0', C_v, "submit at the grant");
                -- A submit while DB-1 writes the DTC after the evaluation of a block, the port held at the read of the
                -- control word of SA 27T: accepted (DB-AQ-01)
                fillBlock(32, 1701);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(64, '1', '0', 11, Dbc_v);
                frame;
                tbDistribute(B_c, Rt_c, Blk_v, Dtd_v, Gap_c, Ok_v);
                check_value(Ok_v, ERROR, "submit while the DTC is written: block distributed");
                fillBlock(32, 1702);

                for i in 0 to 31 loop
                    TbMem_v.hostWrite(AqBase_v + i, Blk_v(i));
                end loop;

                frameQueued;
                C_v := Frame_v;
                waitDbRead(tbDescAddr('1', 27, 0), "submit while the DTC is written");
                setLoad(WordT_c);
                pulse(TbCmdAcqSubmit);
                check_value(TbStatRefused, '0', ERROR, "submit while the DTC is written: accepted");
                check_value(TbStatAcqState, AqPrepare_c, ERROR, "submit while the DTC is written: preparing");
                tbWaitSent(B_c, 1 ms);
                setLoad;
                wait until TbStatAcqState = AqOutst_c for 5 ms;
                check_value(TbStatAcqState, AqOutst_c, ERROR, "submit while the DTC is written: transfer outstanding");
                -- With that transfer outstanding, the next block distributed and its ATC sent after the frame
                -- synchronization of its evaluation; the next frame synchronization while DB-1 writes the DTC of that
                -- evaluation (the port held as before): the frame counted (DB-AQ-06), the ATC read at it (DB-AQ-05)
                Abc_v      := tbNextCount(Abc_v);
                frame;
                expectAtr(dtdOf(64, '1', '0', 11, Abc_v), "frame while the DTC is written: ATR");
                tbAcquire(B_c, Rt_c, Atr_v, Gap_c, Ok_v, Got_v);
                check_value(Ok_v, ERROR, "frame while the DTC is written: every segment answered");
                checkAcquired(32, "frame while the DTC is written");
                fillBlock(32, 1703);
                Dbc_v      := tbNextCount(Dbc_v);
                Dtd2_v     := dtdOf(64, '1', '0', 11, Dbc_v);
                tbDistribute(B_c, Rt_c, Blk_v, Dtd2_v, Gap_c, Ok_v);
                check_value(Ok_v, ERROR, "frame while the DTC is written: block distributed");
                frameQueued;
                N1_v       := Frame_v;
                waitDbRead(tbDescAddr('1', 27, 0), "frame while the DTC is written");
                setLoad(WordT_c);
                tbWaitSent(B_c, 1 ms);
                Atc_v      := Atr_v;
                Atc_v.Flag := '0';
                tbSendAtc(B_c, Rt_c, Atc_v, Gap_c, Ok_v);
                check_value(Ok_v, ERROR, "frame while the DTC is written: ATC");
                N0_v       := to_integer(unsigned(TbStatFrames));
                P_v        := TbNumAcqDone;
                K_v        := TbNumFrame;
                frameQueued;
                wait until TbNumFrame /= K_v for 1 ms;
                clk(2);
                check_value(to_integer(unsigned(TbStatFrames)), N0_v + 1, ERROR, "frame while the DTC is written: counted");
                tbWaitSent(B_c, 1 ms);
                setLoad;
                wait for 100 us;
                check_value(TbNumAcqDone, P_v + 1, ERROR, "frame while the DTC is written: ATC read at it");
                check_value(TbStatAcqState, AqIdle_c, ERROR, "frame while the DTC is written: acquisition idle");
                check_value(TbStatAcqResult(2 downto 0), ArSuccess_c, ERROR, "frame while the DTC is written: result");
                frame;
                expectDtc(tbDtcOf(Dtd2_v, '0', '0'), "frame while the DTC is written");
                fillBlock(32, 1701);
                checkRecord(Dtd_v, '0', '0', C_v, "submit while the DTC is written", last => false);
                fillBlock(32, 1703);
                checkRecord(Dtd2_v, '0', '0', N1_v, "frame while the DTC is written");
                -- A reset of the acquisition protocol while DB-1 writes the DTC (the port held at the read of the
                -- control word of SA 27T): the reset ATR waits for that write (DB-RS-02, DB-AQ-06, DB-RS-03)
                fillBlock(32, 1704);
                Dbc_v := tbNextCount(Dbc_v);
                Dtd_v := dtdOf(64, '1', '0', 11, Dbc_v);
                frame;
                tbDistribute(B_c, Rt_c, Blk_v, Dtd_v, Gap_c, Ok_v);
                check_value(Ok_v, ERROR, "reset while the DTC is written: block distributed");
                frameQueued;
                C_v   := Frame_v;
                waitDbRead(tbDescAddr('1', 27, 0), "reset while the DTC is written");
                setLoad(WordT_c);
                pulse(TbCmdAcqReset);
                tbWaitSent(B_c, 1 ms);
                resetBeforeAtr("reset while the DTC is written");
                frame;
                expectDtc(tbDtcOf(Dtd_v, '0', '0'), "reset while the DTC is written");
                checkRecord(Dtd_v, '0', '0', C_v, "reset while the DTC is written");
                -- The same while DB-1 writes the reset ATR (the port held at the read of the control word of SA 28T)
                setLoad(WordT_c);
                pulse(TbCmdAcqReset);
                setLoad;
                waitDbRead(tbDescAddr('1', 28, 0), "reset while its ATR is written");
                setLoad(WordT_c);
                resetBeforeAtr("reset while its ATR is written");
                -- A reset of the acquisition protocol while DB-1 writes the ATR of a transfer (the port held at the read
                -- of the control word of SA 28T): the end of that write leaves the reset outstanding (DB-RS-02)
                fillBlock(32, 1705);
                submit(64, '0', '0');
                waitDbRead(tbDescAddr('1', 28, 0), "reset while the ATR of a transfer is written");
                setLoad(WordT_c);
                pulse(TbCmdAcqReset);
                resetBeforeAtr("reset while the ATR of a transfer is written");
                -- An ATC with the reset flag '0' and block count 0 while the reset is outstanding: ignored (DB-RS-03)
                pulse(TbCmdAcqReset);
                wait for 200 us;
                Atc_v    := TbPwZero_c;
                Atc_v.Sa := TbSaData0_c;
                N0_v     := TbNumAcqDone;
                N1_v     := TbNumReset;
                tbSendAtc(B_c, Rt_c, Atc_v, Gap_c, Ok_v);
                check_value(Ok_v, ERROR, "ATC without the reset flag while the reset is outstanding: answered");
                frame;
                wait for 100 us;
                check_value(TbStatAcqState, AqResetOut_c, ERROR,
                            "ATC without the reset flag while the reset is outstanding: reset outstanding");
                check_value(TbNumAcqDone, N0_v, ERROR, "ATC without the reset flag: no event acquisition done");
                check_value(TbNumReset, N1_v, ERROR, "ATC without the reset flag: no event reset");
                acqStart("after the ATC without the reset flag");
                -- Stat_DbtFrames saturates at 255 (DB-AQ-06): a transfer outstanding over 256 frame synchronizations
                fillBlock(1, 1707);
                submit(2, '0', '0');
                wait until TbStatAcqState = AqOutst_c for 5 ms;

                for f in 1 to 256 loop
                    frame;
                    if f >= 254 then
                        check_value(to_integer(unsigned(TbStatFrames)), minimum(f, 255), ERROR,
                                    "frames since the ATR after " & to_string(f) & " frame synchronizations");
                    end if;
                end loop;

                acquire(2, '0', '0', 11, "after 256 frame synchronizations", doSub => false);
                -- DB-1 inactive with the acquisition idle: a submit and a reset of the acquisition protocol have no
                -- effect (DB-AQ-01, DB-EN-02)
                TbCfgEn <= '0';
                wait for 50 us;
                check_value(TbStatActive, '0', ERROR, "inactive: DB-1 inactive");
                N0_v    := TbMem_v.dbtRdCount + TbMem_v.dbtWrCount;
                pulse(TbCmdAcqSubmit);
                pulse(TbCmdAcqReset);
                wait for 50 us;
                check_value(TbStatRefused, '0', ERROR, "inactive: submit not refused");
                check_value(TbStatAcqState, AqIdle_c, ERROR, "inactive: acquisition state");
                check_value(TbMem_v.dbtRdCount + TbMem_v.dbtWrCount, N0_v, ERROR, "inactive: no request");

            elsif run("test_bench_checks") then
                -- TC-DB-13: each check of the bench fires, as an expected alert
                doReset;
                -- The memory model: the record writes outside a ring that the model takes as 8 words
                TbMem_v.setRegions(Ring0_c, 8, Acq0_c, 1024);
                increment_expected_alerts_and_stop_limit(ERROR, 28);
                fillBlock(32, 1600);
                distribute(64, '1', '0', 11, "ring of 8 words in the model");
                TbMem_v.setRegions(Ring0_c, 1024, Acq0_c, 1024);
                -- The protocol model: a DTC against a changed expectation
                increment_expected_alerts_and_stop_limit(ERROR, 1);
                expectDtc(tbDtcOf(Dtd_v, '1', '0'), "changed expectation of the DTC");
                -- The record checker: a changed word, a record that never comes, a record where none is expected
                fillBlock(32, 1601);
                distribute(64, '1', '0', 11, "record", read => false);
                Blk_v(5) := Blk_v(5) xor x"0100";
                increment_expected_alerts_and_stop_limit(ERROR, 1);
                checkRecord(Dtd_v, '0', '0', LastFrm_v, "changed word");
                increment_expected_alerts_and_stop_limit(ERROR, 1);
                check_value(to_integer(unsigned(TbStatWrIdx)), (RdPos_v + 36) mod RSize_v, ERROR,
                            "a record that never comes");
                fillBlock(32, 1602);
                distribute(64, '1', '0', 11, "a further record", read => false);
                increment_expected_alerts_and_stop_limit(ERROR, 1);
                expectNoRecord("a record where none is expected");

            end if;

        end loop;

        o1553TestEnd(runner);
        wait;
    end process;

end architecture;
