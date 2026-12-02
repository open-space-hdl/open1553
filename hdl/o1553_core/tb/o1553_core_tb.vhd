---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Testbench of o1553_core: the test cases of the verification plan run at the core ports (TC-CORE-01 to
-- TC-CORE-35 without the synthesis checks and the tests of o1553_core_role). The host is the UVVM AXI4-Lite VVC,
-- the bus controller and the other terminals are the bus model of tb/, the remote terminals of the BC role the RT
-- model; the host sequence tests and the load of the BM run a bus controller process (p_bc) beside the host
-- sequence of p_main.
--
-- Documentation: hdl/o1553_core/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;
    use ieee.math_real.all;

library uvvm_util;
    context uvvm_util.uvvm_util_context;

library uvvm_vvc_framework;
    use uvvm_vvc_framework.ti_vvc_framework_support_pkg.all;

library bitvis_vip_axilite;
    context bitvis_vip_axilite.vvc_context;

library vunit_lib;
    context vunit_lib.vunit_run_context;

library work;
    use work.o1553_tb_pkg.all;
    use work.o1553_tb_bus_pkg.all;
    use work.o1553_tb_bus_var_pkg.all;
    use work.o1553_tb_msg_pkg.all;
    use work.o1553_tb_rt_pkg.all;
    use work.o1553_tb_rt_var_pkg.all;
    use work.o1553_tb_dbt_pkg.all;
    use work.o1553_regs_pkg.all;
    use work.o1553_core_tb_pkg.all;
    use work.o1553_core_tb_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_core_tb is
    generic (
        runner_cfg         : string;
        ClkFreqHz_g        : positive := 100_000_000;
        SyncStages_g       : positive := 2;
        RamRdLatency_g     : positive := 1;
        EccPipeline_g      : natural  := 1;
        IncludeBc_g        : boolean  := false;
        AllowOpenProfile_g : boolean  := false;
        IncludeBm_g        : boolean  := false;
        IncludeDbt_g       : boolean  := false
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_core_tb is

    function toBit (b : boolean) return std_logic is
    begin
        if b then
            return '1';
        end if;
        return '0';
    end function;

    constant Period_c  : time := 1 sec / ClkFreqHz_g;
    -- Latencies of the architectures (o1553_codec sections 4.1 and 7.6, o1553_rt section 8, o1553_host 5.1),
    -- computed here from the generics: half bit H, glitch filter F = ceil(50 ns x f) + 1, rxLatency = S + F + 3H + 1,
    -- txLatency = 2, MemLatency = RamRdLatency + EccPipeline + 1, rtDecision = MemLatency + 9, rtRespMin =
    -- max(8H, rxLatency + 3H + txLatency + rtDecision + 1), largest response time 24H
    constant H_c       : positive := ClkFreqHz_g / 2_000_000;
    constant F_c       : positive := (50 * (ClkFreqHz_g / 1_000_000) + 999) / 1000 + 1;
    constant RxLat_c   : positive := SyncStages_g + F_c + 3 * H_c + 1;
    constant TxLat_c   : positive := 2;
    constant MemLat_c  : positive := RamRdLatency_g + EccPipeline_g + 1;
    constant RtDec_c   : positive := MemLat_c + 9;
    constant RespMin_c : positive := maximum(8 * H_c, RxLat_c + 3 * H_c + TxLat_c + RtDec_c + 1);
    constant RespMax_c : positive := 24 * H_c;
    constant Resp6_c   : positive := 12 * H_c;
    -- Address of the RT, of the other terminal of RT to RT transfers, the window of the memory
    constant Addr_c    : natural := 5;
    constant Other_c   : natural := 7;
    constant Win_c     : natural := 16#8000#;
    constant Axi_c     : natural := 1;
    constant Word_c    : time    := 20 us;

    -- BC role. Bus profile (o1553_bc architecture section 4) in the regions that the BC role leaves free: the frame
    -- table and the status table at the reset values of BC_TABLES, the message list of frame index f (0 to 7) at
    -- List_c + 64 x f, descriptors 0x60 to 0x6F (words 0x0600 to 0x06FF), their data buffers of 64 words from 0x1400
    constant FrameTab_c   : natural := 16#0200#;
    constant StTab_c      : natural := 16#0300#;
    constant List_c       : natural := 16#0400#;
    constant Desc0_c      : natural := 16#60#;
    constant Buf0_c       : natural := 16#1400#;
    -- Command words of the synchronization messages; result word before the BC writes it (code 15, never written)
    constant CmdFs_c      : std_logic_vector(15 downto 0) := x"FBF1";
    constant CmdTsm_c     : std_logic_vector(15 downto 0) := x"FFE1";
    constant ResInit_c    : std_logic_vector(15 downto 0) := x"000F";
    -- Cycles per microsecond; cycles from the first clock edge with Bc_TimeTick = '1' to Bc_FrameSync of frame 0 with
    -- Cfg_BcTsDelay = 0 (o1553_bc architecture section 5.3)
    constant Pre_c        : positive := ClkFreqHz_g / 1_000_000;
    constant TickLat_c    : positive := SyncStages_g + 5;
    -- CONTROL with RT_EN = '0' (reset value otherwise)
    constant CtrlNoRt_c   : std_logic_vector(31 downto 0) := x"000F033E";
    -- IRQ bits of the BC flags
    constant FBcFrame_c   : natural := 10;
    constant FBcBusy_c    : natural := 11;
    constant FBcNotSent_c : natural := 12;
    constant FBcLate_c    : natural := 13;
    constant FBcMissing_c : natural := 14;
    constant FBcEarly_c   : natural := 15;
    constant FBcListEnd_c : natural := 16;
    constant FBcStopped_c : natural := 17;
    constant FBcRefused_c : natural := 18;
    constant FBcRoleErr_c : natural := 19;

    -- BM (phase c): the latencies of the codec for the activity records, the response window, the echo of the
    -- transceivers in the bus model (doReset), the reset placement of the ring and the filter table, the IRQ bits of the
    -- BM flags, the flags of a message record (o1553_bm architecture section 4.6)
    constant ActRise_c      : positive := SyncStages_g + F_c + 1;
    constant ActFall_c      : positive := SyncStages_g + (8 * H_c + 9) / 10 + 2;
    constant Tout18_c       : positive := 36 * H_c;
    constant Echo_c         : time     := 400 ns;
    constant Ring0_c        : natural  := 16#0300#;
    constant Size0_c        : natural  := 1280;
    constant Filt0_c        : natural  := 16#0200#;
    constant FBmRecord_c    : natural  := 20;
    constant FBmOverflow_c  : natural  := 21;
    constant FBmLevel_c     : natural  := 22;
    constant FlBcst_c       : natural  := 0;
    constant FlRtRt_c       : natural  := 1;
    constant FlNoResp1_c    : natural  := 2;
    constant FlSuperseded_c : natural  := 11;
    constant FlOwn_c        : natural  := 12;
    constant FlFilterErr_c  : natural  := 13;
    constant FlBufErr_c     : natural  := 14;

    -- DB-1 (phase d): the reset placement of the ring and the acquisition buffer, the shortest intermessage gap, the
    -- time to the next publication on a subaddress at that gap (o1553_dbt DB-TM-02), the IRQ bits of the DBT flags
    constant DbRing0_c      : natural := 16#0200#;
    constant DbSize0_c      : natural := 1024;
    constant DbAcq0_c       : natural := 16#0600#;
    constant DbGap_c        : time    := 4 us;
    constant DbPublish_c    : time    := 68 us;
    constant FDbtBlock_c    : natural := 23;
    constant FDbtLength_c   : natural := 24;
    constant FDbtAcqDone_c  : natural := 25;
    constant FDbtReset_c    : natural := 26;
    constant FDbtOverflow_c : natural := 27;

    -- Expected record of the BM (o1553_bm architecture section 4)
    type BmData_t is array (0 to 31) of std_logic_vector(15 downto 0);

    type BmExp_t is record
        Kind    : natural;                       -- 0 message, 1 word, 2 activity
        BusIdx  : natural;
        Flags   : std_logic_vector(15 downto 0);
        Cw1     : std_logic_vector(15 downto 0);
        Cw2     : std_logic_vector(15 downto 0);
        St1     : std_logic_vector(15 downto 0);
        St2     : std_logic_vector(15 downto 0);
        N       : natural;
        Data    : BmData_t;
        Rt1Idx  : integer;                       -- sent-log indexes of status word 1 (of the word of a word record)
        Rt1Prev : integer;                       -- and of the word before it: -1 no response (0), -2 not checked
        Rt2Idx  : integer;
        Rt2Prev : integer;
        Rt1Cyc  : integer;                       -- response times of the status words of the core in cycles (-1: from
        Rt2Cyc  : integer;                       -- the sent log)
        Info    : std_logic_vector(15 downto 0); -- word 0 of a word or activity record
        Word    : std_logic_vector(15 downto 0); -- the word of a word record
        DurMin  : natural;                       -- activity record: duration bounds in cycles
        DurMax  : natural;
        TtLo    : natural;                       -- time tag bounds in us from TIME_TAG (TtHi = 0: not checked)
        TtHi    : natural;
    end record;

    constant BmInit_c : BmExp_t := (Kind => 0, BusIdx => 0, Flags => x"0000", Cw1 => x"0000", Cw2 => x"0000",
                                    St1 => x"0000", St2 => x"0000", N => 0, Data => (others => x"0000"), Rt1Idx => -1,
                                    Rt1Prev => -1, Rt2Idx => -1, Rt2Prev => -1, Rt1Cyc => -1, Rt2Cyc => -1,
                                    Info => x"0000", Word => x"0000", DurMin => 0, DurMax => 0, TtLo => 0, TtHi => 0);

begin

    test_runner_watchdog(runner, 1000 ms);

    i_th : entity work.o1553_core_th
        generic map (
            ClkFreqHz_g        => ClkFreqHz_g,
            SyncStages_g       => SyncStages_g,
            RamRdLatency_g     => RamRdLatency_g,
            EccPipeline_g      => EccPipeline_g,
            IncludeBc_g        => IncludeBc_g,
            AllowOpenProfile_g => AllowOpenProfile_g,
            IncludeBm_g        => IncludeBm_g,
            IncludeDbt_g       => IncludeDbt_g
        );

    p_main : process is
        variable Seed1_v : positive             := 17;
        variable Seed2_v : positive             := 41;
        variable Data_v  : TbDataArr_t(0 to 31) := (others => x"0000");
        variable Rd_v    : std_logic_vector(31 downto 0);
        variable Rd2_v   : std_logic_vector(31 downto 0);
        variable D2_v    : std_logic_vector(15 downto 0);
        variable D16_v   : std_logic_vector(15 downto 0);
        variable N_v     : natural;
        variable K_v     : natural;
        variable Ok_v    : boolean;
        variable T_v     : time;
        variable L_v     : TbLog_t;
        variable Wd_v    : TbWord_t;
        variable Idx_v   : natural;
        -- Message in progress of the bus controller
        variable MsgB_v  : natural;
        variable MsgS0_v : natural;
        variable MsgR0_v : natural;
        variable MsgRo_v : natural;
        variable MsgT0_v : natural;
        variable MsgN_v  : natural;
        -- Host sequence tests
        variable C1_v    : natural;
        variable C2_v    : natural;
        variable M_v     : natural;
        variable Last_v  : natural;
        variable Reads_v : natural;
        variable Again_v : natural;
        variable Wait_v  : natural;
        variable Ver_v   : natural;
        variable Pend_v  : natural;
        variable Use_v   : natural;
        -- Double error read by a superseded message: read or not, flag of the next status word
        variable Seen_v  : std_logic_vector(1 downto 0);
        variable Ded_v   : boolean;
        variable Tf_v    : std_logic;
        -- BC role
        type     TbTimeArr_t is array (integer range <>) of time;

        type TbBoolArr_t is array (integer range <>) of boolean;

        variable Dly_v    : TbTimeArr_t(-20 to 40);
        variable Comp_v   : TbBoolArr_t(-20 to 40);
        variable T2_v     : time;
        variable T3_v     : time;
        variable I_v      : integer;
        variable Fs0_v    : natural;
        variable W_v      : std_logic_vector(15 downto 0);
        variable Cnt0_v   : natural;
        variable Rec0_v   : natural;
        variable Rec_v    : natural;
        variable Buf_v    : natural;
        variable Wc_v     : natural;
        variable Full_v   : natural;
        variable Abort_v  : natural;
        variable Behind_v : natural;
        variable Open_v   : boolean;
        variable Snap_v   : TbDataArr_t(0 to 63);
        variable Snap2_v  : TbDataArr_t(0 to 63);
        -- BM: the ring that the host reads (base, size, read index), the next sequence number, the count of the data
        -- words of the bus model, expected and read records, a time tag
        variable BmBase_v : natural := Ring0_c;
        variable BmSize_v : natural := Size0_c;
        variable BmRd_v   : natural := 0;
        variable BmSeq_v  : natural := 0;
        variable BmCnt_v  : natural := 0;
        variable Be_v     : BmExp_t;
        variable Be2_v    : BmExp_t;
        variable Bw_v     : TbDataArr_t(0 to 43);
        variable Bl_v     : natural;
        variable Tt_v     : natural;
        variable T0_v     : time;
        -- DB-1 (phase d): the ring that the host reads (base, size, read index), the next sequence number, the block
        -- of the protocol model and the words it acquired, the frame number, the block counts of distribution and
        -- acquisition, protocol words
        variable DbBase_v : natural := DbRing0_c;
        variable DbSize_v : natural := DbSize0_c;
        variable DbRd_v   : natural := 0;
        variable DbSeq_v  : natural := 0;
        variable DbAcq_v  : natural := DbAcq0_c;
        variable DbBlk_v  : TbDataArr_t(0 to 2047);
        variable DbGot_v  : TbDataArr_t(0 to 2047);
        variable DbFrm_v  : natural := 0;
        variable DbDbc_v  : natural := 0;
        variable DbAbc_v  : natural := 0;
        variable DbDtd_v  : TbPw_t;
        variable DbPw_v   : TbPw_t;
        variable DbSt_v   : std_logic_vector(15 downto 0);

        procedure clk (n : natural := 1) is
        begin

            for i in 1 to n loop
                wait until rising_edge(TbClk);
            end loop;

        end procedure;

        procedure seqNote (msg : string) is
        begin
            if now mod 1 ns /= 0 ns then
                wait for 1 ns - now mod 1 ns;
            end if;
            log(ID_SEQUENCER, msg);
        end procedure;

        procedure rnd (
            lo     : natural;
            hi     : natural;
            result : out natural) is
            variable R_v : real;
        begin
            uniform(Seed1_v, Seed2_v, R_v);
            result := lo + integer(floor(R_v * real(hi - lo + 1)));
            if result > hi then
                result := hi;
            end if;
        end procedure;

        procedure rndData (n : natural) is
            variable N_v : natural;
        begin

            for i in 0 to n - 1 loop
                rnd(0, 65535, N_v);
                Data_v(i) := std_logic_vector(to_unsigned(N_v, 16));
            end loop;

        end procedure;

        function cyc (n : integer) return std_logic_vector is
        begin
            return std_logic_vector(to_unsigned(n, 32));
        end function;

        -------------------------------------------------------------------------------------------
        -- Host port
        -------------------------------------------------------------------------------------------
        procedure regWrite (
            addr : natural;
            data : std_logic_vector(31 downto 0)) is
        begin
            axilite_write(AXILITE_VVCT, Axi_c, to_unsigned(addr, 16), data, "write");
            await_completion(AXILITE_VVCT, Axi_c, 10 ms);
            clk(2);
        end procedure;

        procedure regRead (
            addr : natural;
            data : out std_logic_vector(31 downto 0)) is
            variable Cmd_v : natural;
            variable Res_v : bitvis_vip_axilite.vvc_cmd_pkg.t_vvc_result;
        begin
            axilite_read(AXILITE_VVCT, Axi_c, to_unsigned(addr, 16), "read");
            Cmd_v := get_last_received_cmd_idx(AXILITE_VVCT, Axi_c);
            await_completion(AXILITE_VVCT, Axi_c, 10 ms);
            fetch_result(AXILITE_VVCT, Axi_c, Cmd_v, Res_v, "fetch");
            data  := Res_v(31 downto 0);
            clk(1);
        end procedure;

        procedure regCheck (
            addr : natural;
            data : std_logic_vector(31 downto 0);
            msg  : string) is
        begin
            axilite_check(AXILITE_VVCT, Axi_c, to_unsigned(addr, 16), data, msg);
            await_completion(AXILITE_VVCT, Axi_c, 10 ms);
            clk(1);
        end procedure;

        procedure memWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0)) is
        begin
            regWrite(Win_c + 4 * addr, x"0000" & data);
        end procedure;

        procedure memRead (
            addr : natural;
            data : out std_logic_vector(15 downto 0)) is
            variable D_v : std_logic_vector(31 downto 0);
        begin
            regRead(Win_c + 4 * addr, D_v);
            data := D_v(15 downto 0);
        end procedure;

        procedure memCheck (
            addr : natural;
            data : std_logic_vector(15 downto 0);
            msg  : string) is
        begin
            regCheck(Win_c + 4 * addr, x"0000" & data, msg & " (word 0x" & to_hstring(to_unsigned(addr, 16)) & ")");
        end procedure;

        -- Control word of a subaddress: transmit buffer, record and interrupt enables (o1553_rt architecture 4.2)
        procedure setCtrl (
            tr  : std_logic;
            sa  : natural;
            buf : natural   := 0;
            rec : std_logic := '0';
            irq : std_logic := '0') is
            variable B_v : std_logic;
        begin
            B_v := '1' when buf = 1 else '0';
            memWrite(tbDesc(tr, sa, 0), x"000" & '0' & irq & rec & B_v);
        end procedure;

        -- Host read of a word with a double error: SLVERR by the read time-out
        procedure memReadDed (
            addr : natural;
            msg  : string) is
        begin
            shared_axilite_vvc_config(Axi_c).bfm_config.expected_response := SLVERR;
            axilite_read(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * addr, 16), msg);
            await_completion(AXILITE_VVCT, Axi_c, 1 ms);
            shared_axilite_vvc_config(Axi_c).bfm_config.expected_response := OKAY;
            clk(1);
            check_value(TbRdRespLast, "10", ERROR, msg & ": SLVERR");
        end procedure;

        -- Error pattern for the next write of the buffer memory: codeword positions p1 and p2 (p2 = p1: one)
        procedure injArm (
            p1 : natural;
            p2 : natural) is
        begin
            wait until rising_edge(TbClk);
            TbErrInjFlip     <= (others => '0');
            TbErrInjFlip(p1) <= '1';
            TbErrInjFlip(p2) <= '1';
            TbErrInjValid    <= '1';
            wait until rising_edge(TbClk);
            TbErrInjValid    <= '0';
            TbErrInjFlip     <= (others => '0');
        end procedure;

        -- Write of a word of the buffer memory with an injected error (scrubber held by the test); data bits 0 and
        -- 1 sit at the codeword positions 3 and 5
        procedure memWriteErr (
            addr   : natural;
            data   : std_logic_vector(15 downto 0);
            double : boolean) is
        begin
            if double then
                injArm(3, 5);
            else
                injArm(3, 3);
            end if;
            memWrite(addr, data);
        end procedure;

        -- Address straps with odd parity, or with even parity
        procedure setAddr (
            a        : natural;
            parityOk : boolean := true) is
            variable A_v : std_logic_vector(4 downto 0);
        begin
            A_v      := std_logic_vector(to_unsigned(a, 5));
            TbRtAddr <= A_v;
            if parityOk then
                TbRtAddrPar <= not (xor A_v);
            else
                TbRtAddrPar <= xor A_v;
            end if;
        end procedure;

        -- Polls CORE_STATUS until the buffer memory is initialised
        procedure waitInit is
            variable D_v  : std_logic_vector(31 downto 0);
            variable T0_v : time;
        begin
            T0_v := now;

            loop
                regRead(RegCoreStatus_c, D_v);
                exit when D_v(0) = '1' or now - T0_v > 20000 * Period_c;
                wait for 10 us;
            end loop;

            check_value(D_v(0), '1', ERROR, "CORE_STATUS.INIT_DONE after the reset");
        end procedure;

        -- Reset of the core; returns when the buffer memory is initialised; the bus model echoes the transmissions of
        -- the core on both buses (transceiver loopback, the monitor of the codec is enabled by default)
        procedure doReset (
            addr     : natural := Addr_c;
            parityOk : boolean := true) is
        begin
            setAddr(addr, parityOk);
            wait until rising_edge(TbClk);
            TbRst <= '1';
            clk(5);
            TbBus_v.clear;
            TbBus_v.setEcho(0, true, 400 ns);
            TbBus_v.setEcho(1, true, 400 ns);
            TbRst <= '0';
            waitInit;
        end procedure;

        -------------------------------------------------------------------------------------------
        -- Messages of the bus controller
        -------------------------------------------------------------------------------------------
        impure function st (
            me   : std_logic := '0';
            bcr  : std_logic := '0';
            sr   : std_logic := '0';
            busy : std_logic := '0';
            ssf  : std_logic := '0';
            tf   : std_logic := '0') return std_logic_vector is
        begin
            return tbStatus(Addr_c, me => me, sr => sr, bcr => bcr, busy => busy, ssf => ssf, tf => tf);
        end function;

        procedure msgStart (b : natural) is
        begin
            MsgB_v  := b;
            MsgS0_v := tbSentCount(b);
            MsgR0_v := tbRxCount(b);
            MsgRo_v := tbRxCount(1 - b);
            MsgT0_v := TbBus_v.txnCount(b);
            MsgN_v  := 0;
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

        -- Receive command with the data words Data_v(0 to n - 1)
        procedure rxMsg (
            b    : natural;
            sa   : natural;
            n    : natural;
            addr : natural := Addr_c) is
        begin
            msgStart(b);
            sendWord('1', tbCmd(addr, '0', sa, n), 4 us);
            sendData(n);
        end procedure;

        procedure txMsg (
            b    : natural;
            sa   : natural;
            n    : natural;
            addr : natural := Addr_c) is
        begin
            msgStart(b);
            sendWord('1', tbCmd(addr, '1', sa, n), 4 us);
        end procedure;

        -- Mode command; with T/R = '0' and a mode code 16 to 31 its data word follows
        procedure mcMsg (
            b    : natural;
            mc   : natural;
            tr   : std_logic                     := '1';
            data : std_logic_vector(15 downto 0) := x"0000";
            addr : natural                       := Addr_c) is
        begin
            msgStart(b);
            sendWord('1', tbCmd(addr, tr, 31, mc), 4 us);
            if tr = '0' and mc >= 16 then
                sendWord('0', data);
            end if;
        end procedure;

        -- Waits for the response of the core on the bus of the message: n words, one transmission, nothing on the
        -- other bus; resp > 0: response time in cycles at the ports, within one cycle (CORE-RT-02)
        procedure expectReply (
            n      : natural;
            status : std_logic_vector(15 downto 0);
            resp   : natural;
            tag    : string) is
            variable St_v   : TbLog_t;
            variable Last_v : TbLog_t;
            variable Dt_v   : time;
            variable Ok_v   : boolean;
        begin
            tbWaitSent(MsgB_v, MsgN_v * 25 us + 1 ms);
            tbWaitRx(MsgB_v, MsgR0_v, n, 40 us + n * Word_c, Ok_v);
            check_value(Ok_v, ERROR, tag & ": " & to_string(n) & " words of the core");
            wait for 2 us;
            if Ok_v then
                St_v := tbRxWord(MsgB_v, MsgR0_v);
                check_value(St_v.Sync = '1' and St_v.Valid, ERROR, tag & ": status word with command sync, valid");
                check_value(St_v.Data, status, ERROR, tag & ": status word");

                for i in 1 to n - 1 loop
                    check_value(tbRxWord(MsgB_v, MsgR0_v + i).Sync = '0' and tbRxWord(MsgB_v, MsgR0_v + i).Valid,
                                ERROR, tag & ": data word " & to_string(i - 1) & " with data sync, valid");
                end loop;

                if resp > 0 then
                    Last_v := tbSentWord(MsgB_v, MsgS0_v + MsgN_v - 1);
                    Dt_v   := St_v.TMidSync - Last_v.TRef;
                    check_value(Dt_v >= (resp - 1) * Period_c and Dt_v <= (resp + 1) * Period_c, ERROR,
                                tag & ": response time " & to_string(Dt_v) & " for " & to_string(resp) &
                                " cycles (+/- 1)");
                end if;
                check_value(TbBus_v.txnCount(MsgB_v), MsgT0_v + 1, ERROR, tag & ": one transmission");
            end if;
            check_value(tbRxCount(MsgB_v), MsgR0_v + n, ERROR, tag & ": no further word of the core");
            check_value(tbRxCount(1 - MsgB_v), MsgRo_v, ERROR, tag & ": nothing on the other bus");
        end procedure;

        -- Data word i of the response
        impure function replyData (i : natural) return std_logic_vector is
        begin
            return tbRxWord(MsgB_v, MsgR0_v + 1 + i).Data;
        end function;

        -- No word of the core on either bus until after the latest response time of the message
        procedure expectNoReply (tag : string) is
        begin
            tbWaitSent(MsgB_v, MsgN_v * 25 us + 1 ms);
            wait for 40 us;
            check_value(tbRxCount(MsgB_v), MsgR0_v, ERROR, tag & ": no word of the core");
            check_value(tbRxCount(1 - MsgB_v), MsgRo_v, ERROR, tag & ": no word of the core on the other bus");
        end procedure;

        -- Mode code 2 (transmit status word)
        procedure checkStatus (
            b      : natural;
            status : std_logic_vector(15 downto 0);
            tag    : string) is
        begin
            mcMsg(b, 2);
            expectReply(1, status, 0, tag & ", mode code 2");
        end procedure;

        -- Published buffer and word count of a receive subaddress (descriptor status word), message count
        procedure readRx (
            sa    : natural;
            buf   : out natural;
            wc    : out natural;
            count : out natural) is
            variable D_v : std_logic_vector(15 downto 0);
        begin
            memRead(tbDesc('0', sa, 1), D_v);
            buf   := to_integer(unsigned(D_v(0 downto 0)));
            wc    := to_integer(unsigned(D_v(6 downto 1)));
            memRead(tbDesc('0', sa, 2), D_v);
            count := to_integer(unsigned(D_v));
        end procedure;

        -- The message Data_v(0 to n - 1) is published in receive subaddress sa, the message count is cnt
        procedure checkReceived (
            sa  : natural;
            n   : natural;
            cnt : natural;
            tag : string) is
            variable B_v : natural;
            variable W_v : natural;
            variable C_v : natural;
        begin
            readRx(sa, B_v, W_v, C_v);
            check_value(W_v, n, ERROR, tag & ": word count of the receive status word");
            check_value(C_v, cnt, ERROR, tag & ": message count");

            for i in 0 to n - 1 loop
                memCheck(tbBuf('0', sa, B_v, i), Data_v(i), tag & ": data word " & to_string(i));
            end loop;

        end procedure;

        -- Number of records written (write index)
        procedure recIndex (idx : out natural) is
            variable D_v : std_logic_vector(31 downto 0);
        begin
            regRead(RegLogWrIdx_c, D_v);
            idx := to_integer(unsigned(D_v(7 downto 0)));
        end procedure;

        -- Error code of record idx (word 2, bits 3 to 0)
        procedure recCode (
            idx  : natural;
            code : out natural) is
            variable D_v : std_logic_vector(15 downto 0);
        begin
            memRead(tbLog(idx, 2), D_v);
            code := to_integer(unsigned(D_v(3 downto 0)));
        end procedure;

        -- Illegal command table entry of a subaddress: masks of the own and of the broadcast commands
        procedure setTable (
            tr   : std_logic;
            sa   : natural;
            own  : std_logic_vector(15 downto 0);
            bcst : std_logic_vector(15 downto 0)) is
        begin
            memWrite(tbTable(tr, sa, 0), own);
            memWrite(tbTable(tr, sa, 1), own);
            memWrite(tbTable(tr, sa, 2), bcst);
            memWrite(tbTable(tr, sa, 3), bcst);
        end procedure;

        -- Repair of the status word and the message count of a descriptor of an illegal subaddress (CORE-FT-04,
        -- user guide section 7): no message in progress, the publication bound of MemLatency + 18 cycles, both
        -- words written with their initialisation values
        procedure repairDesc (
            tr : std_logic;
            sa : natural) is
            variable D_v  : std_logic_vector(31 downto 0);
            variable T0_v : time;
        begin
            T0_v := now;

            loop
                regRead(RegRtStatus_c, D_v);
                exit when D_v(17) = '0' or now - T0_v > 1 ms;
            end loop;

            check_value(D_v(17), '0', ERROR, "RT_STATUS.MSG_ACTIVE before the repair");
            clk(MemLat_c + 18);
            memWrite(tbDesc(tr, sa, 1), x"0000");
            memWrite(tbDesc(tr, sa, 2), x"0000");
        end procedure;

        -------------------------------------------------------------------------------------------
        -- BC role
        -------------------------------------------------------------------------------------------
        -- Descriptor number k of the profile, and its data buffers
        function dsc (k : natural) return natural is
        begin
            return Desc0_c + k;
        end function;

        function bufOf (d : natural) return natural is
        begin
            return Buf0_c + 64 * (d - Desc0_c);
        end function;

        -- Bus model with the echo of the transceivers, logs cleared
        procedure busClear is
        begin
            TbBus_v.clear;
            TbBus_v.setEcho(0, true, 400 ns);
            TbBus_v.setEcho(1, true, 400 ns);
        end procedure;

        -- Words of descriptor d that the BC writes: the result word at code 15, which the BC never writes, the status
        -- words 0
        procedure resInit (d : natural) is
        begin
            memWrite(16 * d + 8, ResInit_c);
            memWrite(16 * d + 9, x"0000");
            memWrite(16 * d + 10, x"0000");
        end procedure;

        -- Descriptor d: the host words 0 to 3
        procedure descSet (
            d    : natural;
            ctrl : std_logic_vector(15 downto 0);
            cw1  : std_logic_vector(15 downto 0);
            cw2  : std_logic_vector(15 downto 0) := x"0000") is
        begin
            memWrite(16 * d, ctrl);
            memWrite(16 * d + 1, cw1);
            memWrite(16 * d + 2, cw2);
            memWrite(16 * d + 3, std_logic_vector(to_unsigned(bufOf(d), 16)));
            resInit(d);
        end procedure;

        -- Transmit buffer b of descriptor d: n words tbMsgWord(m, k)
        procedure bufSet (
            d : natural;
            b : natural;
            n : natural;
            m : natural) is
        begin

            for k in 0 to n - 1 loop
                memWrite(bufOf(d) + b * n + k, tbMsgWord(m, k));
            end loop;

        end procedure;

        -- Slot i of the list of frame index f
        procedure slotSet (
            f     : natural;
            i     : natural;
            d     : natural;
            last  : boolean;
            timed : boolean := false;
            t     : natural := 0) is
            variable W0_v : std_logic_vector(15 downto 0);
        begin
            W0_v              := (others => '0');
            W0_v(8 downto 0)  := std_logic_vector(to_unsigned(d, 9));
            W0_v(12 downto 9) := std_logic_vector(to_unsigned(t / 65536, 4));
            if timed then
                W0_v(14) := '1';
            end if;
            if last then
                W0_v(15) := '1';
            end if;
            memWrite(List_c + 64 * f + 2 * i, W0_v);
            memWrite(List_c + 64 * f + 2 * i + 1, std_logic_vector(to_unsigned(t mod 65536, 16)));
        end procedure;

        -- Entry of frame index f in the frame table at tab: the message list at address a, or no messages (a < 0)
        procedure frameAt (
            f   : natural;
            a   : integer;
            tab : natural := FrameTab_c) is
        begin
            if a < 0 then
                memWrite(tab + f, x"0000");
            else
                memWrite(tab + f, "100" & std_logic_vector(to_unsigned(a, 13)));
            end if;
        end procedure;

        -- Entry of frame index f: the list of index l, or no messages (l < 0)
        procedure frameSet (
            f   : natural;
            l   : integer;
            tab : natural := FrameTab_c) is
        begin
            if l < 0 then
                frameAt(f, -1, tab);
            else
                frameAt(f, List_c + 64 * l, tab);
            end if;
        end procedure;

        -- BC registers of a run: number of frames, frame time in us, gap and time-out in us, bus per RT address, reserved
        -- byte of the frame synchronization
        procedure bcConfig (
            n       : natural;
            frameUs : natural;
            gapUs   : natural;
            toUs    : natural;
            rtBus   : std_logic_vector(31 downto 0);
            rsvd    : std_logic_vector(7 downto 0)) is
        begin
            regWrite(RegBcFrames_c, cyc(n));
            regWrite(RegBcFrameTime_c, cyc(frameUs));
            regWrite(RegBcGap_c, cyc(gapUs * Pre_c));
            regWrite(RegBcTimeout_c, cyc(toUs * Pre_c));
            regWrite(RegBcRtBus_c, rtBus);
            regWrite(RegBcFrameRsvd_c, x"000000" & rsvd);
        end procedure;

        -- Start as the user guide describes it: CONTROL with RT_EN = '0', then BC_COMMAND.START; the BC active
        procedure bcStart (
            msg  : string;
            ctrl : std_logic_vector(31 downto 0) := CtrlNoRt_c) is
            variable D_v : std_logic_vector(31 downto 0);
        begin
            regWrite(RegControl_c, ctrl);
            regWrite(RegBcCommand_c, x"00000001");
            regRead(RegBcStatus_c, D_v);
            check_value(D_v(0), '1', ERROR, msg & ": BC_STATUS.ACTIVE after the start");
        end procedure;

        -- Stop: the BC ends after the message in progress
        procedure bcStop (
            msg    : string;
            waitUs : positive := 1000) is
            variable D_v : std_logic_vector(31 downto 0);
        begin
            regWrite(RegBcCommand_c, x"00000002");
            wait for waitUs * 1 us;
            regRead(RegBcStatus_c, D_v);
            check_value(D_v(2 downto 0), "000", ERROR, msg & ": BC inactive after the stop");
        end procedure;

        -- Waits for n further frame starts, then for the synchronization message of the last one
        procedure waitFrames (
            n   : natural;
            msg : string) is
            variable N_v : natural;
        begin
            N_v := TbFsCnt;
            wait until TbFsCnt >= N_v + n for n * 6 ms + 10 ms;
            check_value(TbFsCnt >= N_v + n, ERROR, msg & ": " & to_string(n) & " frame starts");
            wait for 50 us;
        end procedure;

        -- Start time and frame number of entry k of the log of Bc_FrameSync
        impure function fsTime (k : natural) return time is
        begin
            return TbFsTime(k mod 256);
        end function;

        impure function fsNum (k : natural) return TbRtWord_t is
        begin
            return x"00" & TbFsNum(k mod 256);
        end function;

        -- Result word of descriptor d: code, data words transferred and (b >= 0) the bus used
        procedure bcResult (
            d     : natural;
            code  : natural;
            words : natural;
            b     : integer;
            msg   : string) is
            variable D_v : std_logic_vector(15 downto 0);
        begin
            memRead(16 * d + 8, D_v);
            check_value(to_integer(unsigned(D_v(3 downto 0))), code, ERROR,
                        msg & ": result code of descriptor 0x" & to_hstring(to_unsigned(d, 12)));
            check_value(to_integer(unsigned(D_v(12 downto 7))), words, ERROR,
                        msg & ": data words of descriptor 0x" & to_hstring(to_unsigned(d, 12)));
            if b >= 0 then
                check_value(D_v(4) = '1', b = 1, ERROR, msg & ": bus of descriptor 0x" & to_hstring(to_unsigned(d, 12)));
            end if;
        end procedure;

        -- Log index on bus b of word number n (from 0) of the core with the command sync and data w, or -1
        impure function findTx (
            b : natural;
            w : std_logic_vector(15 downto 0);
            n : natural) return integer is
            variable K_v : natural := 0;
        begin

            for i in 0 to TbBus_v.rxCount(b) - 1 loop
                if TbBus_v.rxGet(b, i).Data = w and TbBus_v.rxGet(b, i).Sync = '1' then
                    if K_v = n then
                        return i;
                    end if;
                    K_v := K_v + 1;
                end if;
            end loop;

            return -1;
        end function;

        -- Word k after occurrence n of command word w of the core on bus b; an error when it is not in the log
        impure function rxWord (
            b : natural;
            w : std_logic_vector(15 downto 0);
            n : natural;
            k : natural := 0) return TbLog_t is
            variable K_v : integer;
        begin
            K_v := findTx(b, w, n);
            check_value(K_v >= 0 and K_v + k < TbBus_v.rxCount(b), ERROR,
                        "word " & to_string(k) & " after command word 0x" & to_hstring(w) & " number " & to_string(n) &
                        " on bus " & to_string(b));
            if K_v < 0 or K_v + k >= TbBus_v.rxCount(b) then
                return TbLogInit_c;
            end if;
            return TbBus_v.rxGet(b, K_v + k);
        end function;

        -- Command word w of the core on bus b only
        procedure checkBus (
            w   : std_logic_vector(15 downto 0);
            b   : natural;
            msg : string) is
        begin
            check_value(findTx(b, w, 0) >= 0, ERROR, msg & ": command word 0x" & to_hstring(w) & " on bus " &
                        to_string(b));
            check_value(findTx(1 - b, w, 0), -1, ERROR, msg & ": command word 0x" & to_hstring(w) & " not on bus " &
                        to_string(1 - b));
        end procedure;

        -- Reference crossing of the last word that the models sent on either bus and that started before t
        impure function lastSentRef (t : time) return time is
            variable T_v : time := 0 ns;
        begin

            for b in 0 to 1 loop

                for i in 0 to TbBus_v.sentCount(b) - 1 loop
                    if TbBus_v.sentGet(b, i).TStart < t and TbBus_v.sentGet(b, i).TRef > T_v then
                        T_v := TbBus_v.sentGet(b, i).TRef;
                    end if;
                end loop;

            end loop;

            return T_v;
        end function;

        -- Last status word that RT rt sent in the log of the RT model, 0 without one
        impure function lastStatus (rt : natural) return TbRtWord_t is
            variable S_v : TbRtWord_t := x"0000";
            variable M_v : TbRtMsg_t;
        begin

            for i in 0 to TbRt_v.msgCount - 1 loop
                M_v := TbRt_v.msgGet(i);
                if M_v.RtToRt then
                    if M_v.Resp and to_integer(unsigned(M_v.Cmd2(15 downto 11))) = rt then
                        S_v := M_v.Status;
                    end if;
                    if M_v.Resp2 and to_integer(unsigned(M_v.Cmd1(15 downto 11))) = rt then
                        S_v := M_v.Status2;
                    end if;
                elsif M_v.Resp and to_integer(unsigned(M_v.Cmd1(15 downto 11))) = rt then
                    S_v := M_v.Status;
                end if;
            end loop;

            return S_v;
        end function;

        -- Data word of the last mode command with command word 1 cw that the RT model received or sent
        impure function rtModeData (cw : std_logic_vector(15 downto 0)) return TbRtWord_t is
            variable D_v : TbRtWord_t := x"DEAD";
            variable M_v : TbRtMsg_t;
        begin

            for i in 0 to TbRt_v.msgCount - 1 loop
                M_v := TbRt_v.msgGet(i);
                if M_v.Cmd1 = cw then
                    D_v := M_v.ModeData;
                end if;
            end loop;

            return D_v;
        end function;

        -- A BC flag set by its event: Irq with its enable alone, cleared by a written '1'
        procedure bcFlag (
            f   : natural;
            msg : string) is
            variable D_v : std_logic_vector(31 downto 0);
            variable M_v : std_logic_vector(31 downto 0);
        begin
            M_v    := (others => '0');
            M_v(f) := '1';
            regRead(RegIrqFlags_c, D_v);
            check_value(D_v(f), '1', ERROR, msg & ": IRQ_FLAGS bit " & to_string(f) & " set by its event");
            check_value(TbIrq, '0', ERROR, msg & ": no Irq without the enable");
            regWrite(RegIrqEnable_c, M_v);
            check_value(TbIrq, '1', ERROR, msg & ": Irq with the enable of bit " & to_string(f));
            regWrite(RegIrqEnable_c, x"00000000");
            regWrite(RegIrqFlags_c, M_v);
            regRead(RegIrqFlags_c, D_v);
            check_value(D_v(f), '0', ERROR, msg & ": IRQ_FLAGS bit " & to_string(f) & " cleared by a written 1");
        end procedure;

        -- Event record idx of the BC: command word 1, result code, data words, interrupt requested, frame number
        procedure checkRecord (
            idx   : natural;
            cw    : std_logic_vector(15 downto 0);
            code  : natural;
            words : natural;
            irq   : std_logic;
            frame : natural;
            msg   : string) is
            variable D_v : std_logic_vector(15 downto 0);
        begin
            memCheck(tbLog(idx, 0), cw, msg & ": record " & to_string(idx) & ", command word");
            memRead(tbLog(idx, 2), D_v);
            check_value(to_integer(unsigned(D_v(3 downto 0))), code, ERROR, msg & ": record " & to_string(idx) &
                        ", result code");
            check_value(to_integer(unsigned(D_v(14 downto 9))), words, ERROR, msg & ": record " & to_string(idx) &
                        ", data words");
            check_value(D_v(15), irq, ERROR, msg & ": record " & to_string(idx) & ", interrupt requested");
            memRead(tbLog(idx, 7), D_v);
            check_value(D_v(15), '1', ERROR, msg & ": record " & to_string(idx) & " of the BC");
            check_value(to_integer(unsigned(D_v(7 downto 0))), frame, ERROR, msg & ": record " & to_string(idx) &
                        ", frame number");
        end procedure;

        -- The words that the BC writes in the profile of TC-CORE-17 apart from the latch words (words 8 to 12 and 14
        -- of descriptors 0, 1 and 11, the status table) and LOG_WR_IDX
        procedure bcSnap (snap : out TbDataArr_t) is
            variable D_v : std_logic_vector(31 downto 0);
            variable N_v : natural := 0;
            variable K_v : natural;
        begin
            snap := (snap'range => x"0000");

            for k in 0 to 2 loop
                K_v := k;
                if k = 2 then
                    K_v := 11;
                end if;

                for w in 8 to 14 loop
                    if w /= 13 then
                        memRead(16 * dsc(K_v) + w, snap(N_v));
                        N_v := N_v + 1;
                    end if;
                end loop;

            end loop;

            for r in 0 to 31 loop
                memRead(StTab_c + r, snap(N_v));
                N_v := N_v + 1;
            end loop;

            regRead(RegLogWrIdx_c, D_v);
            snap(N_v) := D_v(15 downto 0);
        end procedure;

        -------------------------------------------------------------------------------------------
        -- BM
        -------------------------------------------------------------------------------------------
        -- TIME_TAG in microseconds
        procedure timeTag (tt : out natural) is
            variable D_v : std_logic_vector(31 downto 0);
        begin
            regRead(RegTimeTag_c, D_v);
            tt := to_integer(unsigned(D_v(30 downto 0)));
        end procedure;

        -- Command word of a terminal: RT address, T/R bit, subaddress, word count or mode code; status word of a
        -- terminal without status bits
        function cmd (
            rt : natural;
            tr : natural;
            sa : natural;
            wc : natural) return std_logic_vector is
        begin
            return std_logic_vector(to_unsigned(rt, 5)) & std_logic_vector(to_unsigned(tr, 1)) &
                   std_logic_vector(to_unsigned(sa, 5)) & std_logic_vector(to_unsigned(wc mod 32, 5));
        end function;

        function stat (rt : natural) return std_logic_vector is
        begin
            return std_logic_vector(to_unsigned(rt, 5)) & "00000000000";
        end function;

        -- The BM with its ring and filter table and the control bits ACTIVITY, OUTSIDE and FILTER (BM_CONTROL bits 3 to
        -- 1); the host reads the ring from its start
        procedure bmEnable (
            base : natural                      := Ring0_c;
            size : natural                      := Size0_c;
            filt : natural                      := Filt0_c;
            ctrl : std_logic_vector(3 downto 1) := "110") is
            variable D_v : std_logic_vector(31 downto 0);
        begin
            BmBase_v := base;
            BmSize_v := size;
            BmRd_v   := 0;
            BmSeq_v  := 0;
            regWrite(RegBmRingBase_c, cyc(base));
            regWrite(RegBmRingSize_c, cyc(size));
            regWrite(RegBmFilterBase_c, cyc(filt));
            regWrite(RegBmReadIndex_c, cyc(0));
            regWrite(RegBmControl_c, x"0000000" & ctrl & '1');
            regRead(RegBmStatus_c, D_v);
            check_value(D_v(0), '1', ERROR, "BM_STATUS.ACTIVE after the enable");
            check_value(D_v(31 downto 16), x"0000", ERROR, "BM_STATUS.SEQ 0 at the activation");
            regCheck(RegBmWriteIndex_c, x"00000000", "BM_WRITE_INDEX 0 at the activation");
        end procedure;

        -- Word of the bus model on bus b: gap from the end of its word before, or (at > 0 ns) an absolute start
        procedure bmWord (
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

        -- Line activity without a sync on bus b: a positive level of length len, after gap
        procedure bmPulse (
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

        -- Sent-log index of the next word of bus b
        impure function bmIdx (b : natural) return natural is
        begin
            return TbBus_v.sentCount(b) + TbBus_v.txCount(b);
        end function;

        -- Until the bus model of bus b has sent its queue
        procedure bmIdle (b : natural) is
            variable T0_v : time;
        begin
            T0_v := now;

            while (TbBus_v.txCount(b) > 0 or not TbBus_v.isIdle(b)) and now - T0_v < 20 ms loop
                wait for 1 us;
            end loop;

            check_value(TbBus_v.txCount(b) = 0 and TbBus_v.isIdle(b), ERROR, "bus model " & to_string(b) & " idle");
        end procedure;

        -- Data word of the bus model: depends on the bus and a running count
        impure function bmData (b : natural) return std_logic_vector is
        begin
            BmCnt_v := BmCnt_v + 1;
            return std_logic_vector(to_unsigned((b * 32768 + BmCnt_v * 613 + 77) mod 65536, 16));
        end function;

        -- Response time in cycles of the word idx of bus b sent by the bus model after its word prev
        impure function respSent (
            b    : natural;
            idx  : natural;
            prev : natural) return integer is
        begin
            return (TbBus_v.sentGet(b, idx).TMidSync - TbBus_v.sentGet(b, prev).TRef) / Period_c;
        end function;

        -- A message of the bus model on bus b as MIL 4.3.3.6 defines its formats: command word 1, command word 2
        -- (cw2 /= 0), nBc data words of the BC, status word 1 after rt1 (0 ns: none), nRt data words of the RT, status
        -- word 2 after rt2 (0 ns: none); 40 us after the word before, or at an absolute start. The expected record
        procedure bmMsg (
            b          : natural;
            cw1        : std_logic_vector(15 downto 0);
            cw2        : std_logic_vector(15 downto 0);
            nBc        : natural;
            rt1        : time;
            st1        : std_logic_vector(15 downto 0);
            nRt        : natural;
            rt2        : time;
            st2        : std_logic_vector(15 downto 0);
            variable e : out BmExp_t;
            at         : time := 0 ns) is
            variable D_v : std_logic_vector(15 downto 0);
            variable I_v : natural;
        begin
            e        := BmInit_c;
            e.BusIdx := b;
            e.Cw1    := cw1;
            e.Cw2    := cw2;
            if cw1(15 downto 11) = "11111" then
                e.Flags(FlBcst_c) := '1';
            end if;
            if cw2 /= x"0000" then
                e.Flags(FlRtRt_c) := '1';
            end if;
            bmWord(b, '1', cw1, 40 us, at);
            if cw2 /= x"0000" then
                bmWord(b, '1', cw2, 0 ns);
            end if;

            for k in 1 to nBc loop
                D_v         := bmData(b);
                e.Data(e.N) := D_v;
                e.N         := e.N + 1;
                bmWord(b, '0', D_v, 0 ns);
            end loop;

            if rt1 > 0 ns then
                I_v       := bmIdx(b);
                bmWord(b, '1', st1, rt1 - 2 us);
                e.St1     := st1;
                e.Rt1Idx  := I_v;
                e.Rt1Prev := I_v - 1;

                for k in 1 to nRt loop
                    D_v         := bmData(b);
                    e.Data(e.N) := D_v;
                    e.N         := e.N + 1;
                    bmWord(b, '0', D_v, 0 ns);
                end loop;

                if rt2 > 0 ns then
                    I_v       := bmIdx(b);
                    bmWord(b, '1', st2, rt2 - 2 us);
                    e.St2     := st2;
                    e.Rt2Idx  := I_v;
                    e.Rt2Prev := I_v - 1;
                end if;
            end if;
        end procedure;

        -- Status word s (1 or 2) of e sent by the core: word r of the decoded log of the bus of e. Its response time at
        -- the ports, from the reference crossing ref of the word before it, within one cycle of resp (CORE-RT-02); the
        -- BM measures it on the echo of the transceivers, Echo_c later; the flag "own"
        procedure bmOwnStatus (
            variable e : inout BmExp_t;
            s          : natural;
            r          : natural;
            ref        : time;
            resp       : natural;
            msg        : string) is
            variable L_v  : TbLog_t;
            variable Dt_v : time;
        begin
            L_v  := TbBus_v.rxGet(e.BusIdx, r);
            Dt_v := L_v.TMidSync - ref;
            check_value(Dt_v >= (resp - 1) * Period_c and Dt_v <= (resp + 1) * Period_c, ERROR,
                        msg & ": response time of the core " & to_string(Dt_v) & " for " & to_string(resp) &
                        " cycles (+/- 1)");
            if s = 1 then
                e.St1    := L_v.Data;
                e.Rt1Idx := -2;
                e.Rt1Cyc := (Dt_v + Echo_c) / Period_c;
            else
                e.St2    := L_v.Data;
                e.Rt2Idx := -2;
                e.Rt2Cyc := (Dt_v + Echo_c) / Period_c;
            end if;
            e.Flags(FlOwn_c) := '1';
        end procedure;

        -- Waits until a record is in the ring after the read index of the host; reads it through the memory window
        procedure bmRead (
            variable w : out TbDataArr_t(0 to 43);
            variable l : out natural;
            msg        : string) is
            variable D_v      : std_logic_vector(31 downto 0);
            variable Unread_v : natural;
            variable T0_v     : time;
            variable L_v      : natural;
        begin
            l    := 0;
            T0_v := now;

            loop
                regRead(RegBmWriteIndex_c, D_v);
                Unread_v := (to_integer(unsigned(D_v(12 downto 0))) - BmRd_v) mod BmSize_v;
                exit when Unread_v > 0 or now - T0_v > 2 ms;
                wait for 5 us;
            end loop;

            check_value(Unread_v > 0, ERROR, msg & ": record in the ring");
            if Unread_v = 0 then
                return;
            end if;
            memRead((BmBase_v + BmRd_v) mod 8192, w(0));
            L_v := 6;
            if w(0)(15 downto 14) = "00" then
                L_v := 12 + to_integer(unsigned(w(0)(12 downto 7)));
            end if;
            check_value(Unread_v >= L_v, ERROR, msg & ": whole record in the ring");

            for k in 1 to L_v - 1 loop
                memRead((BmBase_v + (BmRd_v + k) mod BmSize_v) mod 8192, w(k));
            end loop;

            l := L_v;
        end procedure;

        -- The host has read a record of l words: BM_READ_INDEX
        procedure bmConsume (l : natural) is
        begin
            BmRd_v := (BmRd_v + l) mod BmSize_v;
            regWrite(RegBmReadIndex_c, cyc(BmRd_v));
        end procedure;

        -- A record read from the ring checked word by word against e
        procedure bmMatch (
            w   : TbDataArr_t;
            e   : BmExp_t;
            msg : string) is
            variable Tt_v  : natural;
            variable Got_v : integer;
            variable Exp_v : integer;
            variable Idx_v : integer;
            variable Prv_v : integer;
            variable Own_v : integer;
        begin
            check_value(to_integer(unsigned(w(1))), BmSeq_v mod 65536, ERROR, msg & ": sequence number");
            BmSeq_v := BmSeq_v + 1;
            if e.Kind = 0 then
                check_value(w(0), "00" & std_logic_vector(to_unsigned(e.BusIdx, 1)) &
                                  std_logic_vector(to_unsigned(e.N, 6)) & "0000000", ERROR,
                            msg & ": word 0 (type, bus, data words)");
                check_value(w(2), e.Flags, ERROR, msg & ": flags");
                check_value(w(3), x"0000", ERROR, msg & ": no invalid word");
                check_value(w(4), e.Cw1, ERROR, msg & ": command word 1");
                check_value(w(5), e.Cw2, ERROR, msg & ": command word 2");
                check_value(w(6), e.St1, ERROR, msg & ": status word 1");
                check_value(w(7), e.St2, ERROR, msg & ": status word 2");

                for s in 0 to 1 loop
                    if s = 0 then
                        Idx_v := e.Rt1Idx;
                        Prv_v := e.Rt1Prev;
                        Own_v := e.Rt1Cyc;
                    else
                        Idx_v := e.Rt2Idx;
                        Prv_v := e.Rt2Prev;
                        Own_v := e.Rt2Cyc;
                    end if;
                    Got_v := to_integer(unsigned(w(8 + s)));
                    if Own_v >= 0 then
                        check_value(Got_v >= Own_v - 3 and Got_v <= Own_v + 3, ERROR,
                                    msg & ": response time " & to_string(s + 1) & " " & to_string(Got_v) &
                                    " cycles, expected " & to_string(Own_v));
                    elsif Idx_v >= 0 then
                        Exp_v := respSent(e.BusIdx, Idx_v, Prv_v);
                        check_value(Got_v >= Exp_v - 2 and Got_v <= Exp_v + 2, ERROR,
                                    msg & ": response time " & to_string(s + 1) & " " & to_string(Got_v) &
                                    " cycles, expected " & to_string(Exp_v));
                    elsif Idx_v = -1 then
                        check_value(Got_v, 0, ERROR, msg & ": no response time " & to_string(s + 1));
                    end if;
                end loop;

                for k in 0 to e.N - 1 loop
                    check_value(w(12 + k), e.Data(k), ERROR, msg & ": data word " & to_string(k));
                end loop;

                Tt_v := to_integer(unsigned(std_logic_vector'(w(11)(14 downto 0) & w(10))));
            else
                check_value(w(0), e.Info, ERROR, msg & ": word 0 of the record");
                if e.Kind = 1 then
                    check_value(w(2), e.Word, ERROR, msg & ": the word");
                    if e.Rt1Idx >= 0 then
                        Exp_v := respSent(e.BusIdx, e.Rt1Idx, e.Rt1Prev);
                        Got_v := to_integer(unsigned(w(3)));
                        check_value(Got_v >= Exp_v - 2 and Got_v <= Exp_v + 2, ERROR,
                                    msg & ": gap " & to_string(Got_v) & " cycles, expected " & to_string(Exp_v));
                    end if;
                else
                    Got_v := to_integer(unsigned(w(2)));
                    check_value(Got_v >= e.DurMin and Got_v <= e.DurMax, ERROR,
                                msg & ": duration " & to_string(Got_v) & " cycles, expected " & to_string(e.DurMin) &
                                " to " & to_string(e.DurMax));
                    check_value(w(3), x"0000", ERROR, msg & ": word 3 zero");
                end if;
                Tt_v := to_integer(unsigned(std_logic_vector'(w(5)(14 downto 0) & w(4))));
            end if;
            if e.TtHi > 0 then
                check_value(Tt_v >= e.TtLo and Tt_v <= e.TtHi, ERROR,
                            msg & ": time tag " & to_string(Tt_v) & " us, TIME_TAG " & to_string(e.TtLo) & " to " &
                            to_string(e.TtHi));
            end if;
        end procedure;

        -- The next record of the ring, checked against e; the host consumes it
        procedure bmCheck (
            e   : BmExp_t;
            msg : string) is
            variable W_v : TbDataArr_t(0 to 43);
            variable L_v : natural;
        begin
            bmRead(W_v, L_v, msg);
            if L_v > 0 then
                bmMatch(W_v, e, msg);
                bmConsume(L_v);
            end if;
        end procedure;

        -- The next two records in either order, each checked against the expectation of its bus
        procedure bmPair (
            e1  : BmExp_t;
            e2  : BmExp_t;
            msg : string) is
            variable W_v : TbDataArr_t(0 to 43);
            variable L_v : natural;
        begin

            for i in 0 to 1 loop
                bmRead(W_v, L_v, msg);
                exit when L_v = 0;
                if (W_v(0)(13) = '1') = (e1.BusIdx = 1) then
                    bmMatch(W_v, e1, msg & " (bus " & to_string(e1.BusIdx) & ")");
                else
                    bmMatch(W_v, e2, msg & " (bus " & to_string(e2.BusIdx) & ")");
                end if;
                bmConsume(L_v);
            end loop;

        end procedure;

        -- No further record in the ring within the time t
        procedure bmNoRecord (
            t   : time;
            msg : string) is
        begin
            wait for t;
            regCheck(RegBmWriteIndex_c, cyc(BmRd_v), msg & ": no further record");
        end procedure;

        -- A message of the bus model alone, its record checked with the time tag between the TIME_TAG values before and
        -- after it; flags: further flags of the record
        procedure bmOne (
            b     : natural;
            cw1   : std_logic_vector(15 downto 0);
            cw2   : std_logic_vector(15 downto 0);
            nBc   : natural;
            rt1   : time;
            st1   : std_logic_vector(15 downto 0);
            nRt   : natural;
            rt2   : time;
            st2   : std_logic_vector(15 downto 0);
            msg   : string;
            flags : std_logic_vector(15 downto 0) := x"0000") is
            variable E_v : BmExp_t;
        begin
            timeTag(Tt_v);
            bmMsg(b, cw1, cw2, nBc, rt1, st1, nRt, rt2, st2, E_v);
            E_v.Flags := E_v.Flags or flags;
            E_v.TtLo  := Tt_v;
            bmIdle(b);
            wait for 40 us;
            timeTag(Tt_v);
            E_v.TtHi  := Tt_v;
            bmCheck(E_v, msg);
        end procedure;

        -- A word of the bus model outside a message on bus b (data sync, 40 us after the word before); its expected
        -- word record with the gap from that word
        procedure bmOutside (
            b          : natural;
            variable e : out BmExp_t) is
            variable I_v : natural;
            variable D_v : std_logic_vector(15 downto 0);
        begin
            I_v       := bmIdx(b);
            D_v       := bmData(b);
            bmWord(b, '0', D_v, 40 us);
            e         := BmInit_c;
            e.Kind    := 1;
            e.BusIdx  := b;
            e.Info    := "01" & std_logic_vector(to_unsigned(b, 1)) & "0000000000000";
            e.Word    := D_v;
            e.Rt1Idx  := I_v;
            e.Rt1Prev := I_v - 1;
        end procedure;

        -- Line activity without a word of length len on bus b and its expected activity record: the cycles of
        -- Rx_Active = '1' (+/- 1)
        procedure bmActivity (
            b          : natural;
            len        : time;
            variable e : out BmExp_t) is
            variable C_v : natural;
        begin
            bmPulse(b, 40 us, len);
            e        := BmInit_c;
            e.Kind   := 2;
            e.BusIdx := b;
            e.Info   := "10" & std_logic_vector(to_unsigned(b, 1)) & "0000000000000";
            C_v      := len / Period_c + ActFall_c - ActRise_c;
            e.DurMin := C_v - 1;
            e.DurMax := C_v + 1;
        end procedure;

        -- Error pattern for the next write into the message buffer of bus b: codeword positions p1 and p2 (p2 = p1:
        -- one); codeword bit 3 is data bit 0, bit 5 data bit 1
        procedure bmInj (
            b  : natural;
            p1 : natural;
            p2 : natural) is
        begin
            wait until rising_edge(TbClk);
            TbBmErrFlip              <= (others => '0');
            TbBmErrFlip(22 * b + p1) <= '1';
            TbBmErrFlip(22 * b + p2) <= '1';
            TbBmErrValid(b)          <= '1';
            wait until rising_edge(TbClk);
            TbBmErrValid             <= "00";
            TbBmErrFlip              <= (others => '0');
        end procedure;

        -- A record of the load of TC-CORE-24 (p_bc, message k): in turn a receive and a transmit message of 32 data
        -- words to the core and an RT to RT transfer of 32 data words from RT 7 to RT 6; the response times are not
        -- checked (the response time of the core is checked at the ports)
        procedure bmLoadMatch (
            w   : TbDataArr_t;
            k   : natural;
            msg : string) is
            variable E_v : BmExp_t;
        begin
            E_v        := BmInit_c;
            E_v.BusIdx := k mod 2;
            E_v.N      := 32;
            E_v.Rt1Idx := -2;
            E_v.Rt2Idx := -2;

            for i in 0 to 31 loop
                E_v.Data(i) := tbMsgWord(k, i);
            end loop;

            case k mod 3 is

                when 0 =>
                    E_v.Cw1            := tbCmd(Addr_c, '0', 2, 32);
                    E_v.St1            := st;
                    E_v.Flags(FlOwn_c) := '1';

                when 1 =>
                    E_v.Cw1            := tbCmd(Addr_c, '1', 2, 32);
                    E_v.St1            := st;
                    E_v.Flags(FlOwn_c) := '1';

                    for i in 0 to 31 loop
                        E_v.Data(i) := tbMsgWord(1500, i);
                    end loop;

                when others =>
                    E_v.Cw1             := cmd(6, 0, 3, 32);
                    E_v.Cw2             := cmd(7, 1, 3, 32);
                    E_v.St1             := stat(7);
                    E_v.St2             := stat(6);
                    E_v.Flags(FlRtRt_c) := '1';

            end case;

            bmMatch(w, E_v, msg & ", message " & to_string(k));
        end procedure;

        -------------------------------------------------------------------------------------------
        -- Data block transfer engine of the RT (DB-1); the BC side is the protocol model of tb/ on bus A
        -------------------------------------------------------------------------------------------
        -- Words of a block: they depend on every bit of their index and on the seed
        procedure dbtFill (seed : natural) is
        begin

            for i in DbBlk_v'range loop
                DbBlk_v(i) := std_logic_vector(to_unsigned((i * 40503 + seed * 7919 + 4321) mod 65536, 16));
            end loop;

        end procedure;

        -- Frame synchronization message of the BC (ECSS 8.3)
        procedure dbtFrame is
        begin
            DbFrm_v := (DbFrm_v + 1) mod 256;
            -- The signal TbBcFrameSync of the bench hides the procedure of the protocol model
            work.o1553_tb_dbt_pkg.tbBcFrameSync(0, DbFrm_v, DbGap_c);
        end procedure;

        -- A protocol word pair (DTD, ATR)
        function dbtPw (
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

        procedure dbtCheckPw (
            got : TbPw_t;
            exp : TbPw_t;
            tag : string) is
        begin
            check_value(got = exp, ERROR, tag & ": " & tbPwString(got) & " (expected " & tbPwString(exp) & ")");
        end procedure;

        -- DB-1 enabled with mode 1 on SA sa, the ring and the acquisition buffer at base, size and acq; the
        -- activation reads the message counts and writes the DTC and the ATR of the RT reset
        procedure dbtEnable (
            sa   : natural := 26;
            base : natural := DbRing0_c;
            size : natural := DbSize0_c;
            acq  : natural := DbAcq0_c) is
            variable D_v : std_logic_vector(31 downto 0);
        begin
            regWrite(RegDbtRingBase_c, cyc(base));
            regWrite(RegDbtRingSize_c, cyc(size));
            regWrite(RegDbtReadIndex_c, cyc(0));
            regWrite(RegDbtAcqBase_c, cyc(acq));
            regWrite(RegDbtControl_c, x"0000" & "000" & std_logic_vector(to_unsigned(sa, 5)) & x"03");
            regRead(RegDbtStatus_c, D_v);
            check_value(D_v(0), '1', ERROR, "DBT_STATUS.ACTIVE after the enable");
            wait for 300 us;
            regCheck(RegDbtWriteIndex_c, x"00000000", "DBT_WRITE_INDEX 0 at the activation");
            DbBase_v := base;
            DbSize_v := size;
            DbRd_v   := 0;
            DbSeq_v  := 0;
            DbAcq_v  := acq;
            DbDbc_v  := 0;
            DbAbc_v  := 0;
        end procedure;

        -- The records of the BM written while DB-1 took a block, read by the host up to the write index: each with
        -- its sequence number, the record of each receive message to the core on a data block subaddress word by word
        -- against the segment of the block that it carries (the segments go out in their order)
        procedure dbtBmDrain (
            bytes : natural;
            tag   : string) is
            variable W_v   : TbDataArr_t(0 to 43);
            variable L_v   : natural;
            variable D_v   : std_logic_vector(31 downto 0);
            variable Seg_v : natural := 0;
            variable Sa_v  : natural;
            variable N_v   : natural;
            variable Bad_v : natural := 0;
        begin

            loop
                regRead(RegBmWriteIndex_c, D_v);
                exit when to_integer(unsigned(D_v(12 downto 0))) = BmRd_v;
                bmRead(W_v, L_v, tag);
                exit when L_v = 0;
                check_value(to_integer(unsigned(W_v(1))), BmSeq_v mod 65536, ERROR, tag & ": sequence number");
                BmSeq_v := BmSeq_v + 1;
                if W_v(0)(15 downto 14) = "00" then
                    N_v  := to_integer(unsigned(W_v(0)(12 downto 7)));
                    Sa_v := to_integer(unsigned(W_v(4)(9 downto 5)));
                    if to_integer(unsigned(W_v(4)(15 downto 11))) = Addr_c and W_v(4)(10) = '0' and Sa_v >= 11 and
                       Sa_v <= 26 then

                        for k in 0 to N_v - 1 loop
                            if 32 * Seg_v + k > 2047 then
                                Bad_v := Bad_v + 1;
                            elsif W_v(12 + k) /= DbBlk_v(32 * Seg_v + k) then
                                Bad_v := Bad_v + 1;
                            end if;
                        end loop;

                        Seg_v := Seg_v + 1;
                    end if;
                end if;
                bmConsume(L_v);
            end loop;

            check_value(Seg_v, (bytes + 63) / 64, ERROR, tag & ": records of the segments");
            check_value(Bad_v, 0, ERROR, tag & ": data words of the segment records equal to the block");
        end procedure;

        -- Memory word of ring word i from the read index of the host
        impure function dbtRing (i : natural) return natural is
        begin
            return (DbBase_v + (DbRd_v + i) mod DbSize_v) mod 8192;
        end function;

        -- The next record of the ring through the memory window: the header (o1553_dbt architecture section 4.2)
        -- and, unless incompl, the words against DbBlk_v; the host then writes its read index
        procedure dbtRecord (
            dtd     : TbPw_t;
            incompl : std_logic;
            frm     : natural;
            tag     : string) is
            variable Bytes_v : natural;
            variable Wn_v    : natural;
            variable E_v     : std_logic_vector(15 downto 0);
            variable G_v     : std_logic_vector(15 downto 0);
            variable Bad_v   : natural := 0;
            variable First_v : integer := -1;
        begin
            Bytes_v := tbBytes(dtd.Size);
            Wn_v    := (Bytes_v + 1) / 2;
            regCheck(RegDbtWriteIndex_c, cyc((DbRd_v + 4 + Wn_v) mod DbSize_v), tag & ": DBT_WRITE_INDEX after the record");
            E_v     := "0000" & std_logic_vector(to_unsigned(dtd.Size, 12));
            E_v(12) := dtd.Mode;
            E_v(13) := dtd.Flag;
            E_v(14) := incompl;
            memCheck(dbtRing(0), E_v, tag & ": record word 0");
            E_v     := "000" & std_logic_vector(to_unsigned(dtd.Sa, 5)) & std_logic_vector(to_unsigned(dtd.Count, 8));
            memCheck(dbtRing(1), E_v, tag & ": record word 1");
            memCheck(dbtRing(2), std_logic_vector(to_unsigned(DbSeq_v mod 65536, 16)), tag & ": record word 2");
            memCheck(dbtRing(3), std_logic_vector(to_unsigned(frm, 16)), tag & ": record word 3");
            if incompl = '0' then

                for i in 0 to Wn_v - 1 loop
                    memRead(dbtRing(4 + i), G_v);
                    E_v := DbBlk_v(i);
                    if i = Wn_v - 1 and Bytes_v mod 2 = 1 then
                        E_v(7 downto 0) := x"00";
                    end if;
                    if G_v /= E_v then
                        Bad_v := Bad_v + 1;
                        if First_v < 0 then
                            First_v := i;
                        end if;
                    end if;
                end loop;

                check_value(Bad_v, 0, ERROR, tag & ": words of the record (first mismatch at " & to_string(First_v) &
                            ")");
            end if;
            DbRd_v  := (DbRd_v + 4 + Wn_v) mod DbSize_v;
            DbSeq_v := DbSeq_v + 1;
            regWrite(RegDbtReadIndex_c, cyc(DbRd_v));
        end procedure;

        -- One distribution as the BC runs it: frame f with the segments and the DTD, the evaluation at the frame
        -- synchronization of frame f + 1, the DTC read in frame f + 2 (ECSS 8.6.1.1m, n); the host reads the record
        -- (expRes: the result code of DBT_STATUS.DIST_RESULT)
        procedure dbtDistribute (
            bytes  : natural;
            qos    : std_logic;
            mode   : std_logic;
            sa     : natural;
            tag    : string;
            expRes : natural := 1;
            read   : boolean := true) is
            variable D_v : std_logic_vector(31 downto 0);
            variable F_v : natural;
            variable P_v : TbPw_t;
        begin
            DbDbc_v := tbNextCount(DbDbc_v);
            DbDtd_v := dbtPw(bytes, qos, mode, sa, DbDbc_v);
            busClear;
            dbtFrame;
            tbDistribute(0, Addr_c, DbBlk_v, DbDtd_v, DbGap_c, Ok_v);
            check_value(Ok_v, ERROR, tag & ": every message answered");
            wait for DbPublish_c;
            regRead(RegDbtStatus_c, D_v);
            check_value(D_v(1), '1', ERROR, tag & ": DBT_STATUS.DTD_PENDING until the frame synchronization");
            dbtFrame;
            F_v     := DbFrm_v;
            wait for 2 ms;
            regRead(RegDbtStatus_c, D_v);
            check_value(D_v(1), '0', ERROR, tag & ": the DTD evaluated");
            check_value(to_integer(unsigned(D_v(4 downto 2))), expRes, ERROR, tag & ": DBT_STATUS.DIST_RESULT");
            dbtFrame;
            tbReadDtc(0, Addr_c, DbGap_c, Ok_v, P_v);
            check_value(Ok_v, ERROR, tag & ": DTC read");
            if expRes = 1 or expRes = 2 then
                dbtCheckPw(P_v, tbDtcOf(DbDtd_v, '0', '0'), tag & ": DTC");
                regRead(RegDbtCounts_c, D_v);
                check_value(to_integer(unsigned(D_v(7 downto 0))), DbDbc_v, ERROR, tag & ": DBT_COUNTS.DTC_COUNT");
                if read then
                    dbtRecord(DbDtd_v, toBit(expRes = 2), F_v, tag);
                end if;
            end if;
        end procedure;

        -- The acquisition protocol reset at the start of the BC: the reset services command, the reset request in
        -- the ATR granted with an ATC with the reset flag, then the ATR with the reset flag '0' and block count 0
        procedure dbtAcqStart (tag : string) is
            variable Exp_v : TbPw_t;
            variable D_v   : std_logic_vector(31 downto 0);
        begin
            busClear;
            tbSendResetServices(0, Addr_c, DbGap_c, Ok_v);
            check_value(Ok_v, ERROR, tag & ": reset services command answered");
            wait for 100 us;
            Exp_v       := TbPwZero_c;
            Exp_v.Reset := '1';
            Exp_v.Sa    := TbSaData0_c;
            dbtFrame;
            tbPollAtr(0, Addr_c, DbGap_c, Ok_v, DbPw_v);
            check_value(Ok_v, ERROR, tag & ": ATR read");
            dbtCheckPw(DbPw_v, Exp_v, tag & ": ATR with the reset request");
            tbSendAtc(0, Addr_c, Exp_v, DbGap_c, Ok_v);
            check_value(Ok_v, ERROR, tag & ": ATC with the reset flag answered");
            regWrite(RegIrqFlags_c, x"0F800000");
            dbtFrame;
            wait for 100 us;
            regRead(RegIrqFlags_c, D_v);
            check_value(D_v(FDbtReset_c), '1', ERROR, tag & ": DBT_RESET at the granted reset");
            regRead(RegDbtStatus_c, D_v);
            check_value(D_v(6 downto 5), "01", ERROR, tag & ": DBT_STATUS.ACQ_STATE idle");
            dbtFrame;
            Exp_v.Reset := '0';
            tbPollAtr(0, Addr_c, DbGap_c, Ok_v, DbPw_v);
            dbtCheckPw(DbPw_v, Exp_v, tag & ": ATR after the granted reset");
            DbAbc_v     := 0;
        end procedure;

        -- One acquisition: the host writes the block into the acquisition buffer through the memory window and
        -- submits it; the BC polls the ATR, acquires the segments and sends the ATC (ECSS 8.6.2.1e to k); the result
        -- in DBT_STATUS at the next frame synchronization
        procedure dbtAcquire (
            bytes : natural;
            qos   : std_logic;
            mode  : std_logic;
            sa    : natural;
            tag   : string) is
            variable D_v   : std_logic_vector(31 downto 0);
            variable Wn_v  : natural;
            variable Bad_v : natural := 0;
            variable Atc_v : TbPw_t;
        begin
            Wn_v := (bytes + 1) / 2;

            for i in 0 to Wn_v - 1 loop
                memWrite(DbAcq_v + i, DbBlk_v(i));
            end loop;

            regWrite(RegDbtAcqSubmit_c, x"0000" & "00" & mode & qos & std_logic_vector(to_unsigned(bytes mod 4096, 12)));
            wait for 2 ms;
            regRead(RegDbtStatus_c, D_v);
            check_value(D_v(6 downto 5), "11", ERROR, tag & ": transfer outstanding");
            DbAbc_v := tbNextCount(DbAbc_v);
            busClear;
            dbtFrame;
            tbPollAtr(0, Addr_c, DbGap_c, Ok_v, DbPw_v);
            check_value(Ok_v, ERROR, tag & ": ATR read");
            dbtCheckPw(DbPw_v, dbtPw(bytes, qos, mode, sa, DbAbc_v), tag & ": ATR");
            tbAcquire(0, Addr_c, DbPw_v, DbGap_c, Ok_v, DbGot_v);
            check_value(Ok_v, ERROR, tag & ": every segment answered");

            for i in 0 to Wn_v - 1 loop
                if DbGot_v(i) /= DbBlk_v(i) then
                    Bad_v := Bad_v + 1;
                end if;
            end loop;

            check_value(Bad_v, 0, ERROR, tag & ": words acquired equal to the block submitted");
            -- The ATC: the fields of the ATR, whose QoS flag is the error flag of the ATC, with the error flag '0'
            Atc_v      := DbPw_v;
            Atc_v.Flag := '0';
            tbSendAtc(0, Addr_c, Atc_v, DbGap_c, Ok_v);
            check_value(Ok_v, ERROR, tag & ": ATC answered");
            regWrite(RegIrqFlags_c, x"0F800000");
            dbtFrame;
            wait for 100 us;
            regRead(RegDbtStatus_c, D_v);
            check_value(D_v(6 downto 5), "01", ERROR, tag & ": acquisition idle");
            if qos = '1' then
                check_value(D_v(11 downto 8), "0010", ERROR, tag & ": DBT_STATUS.ACQ_RESULT successful");
            else
                check_value(D_v(11 downto 8), "0001", ERROR, tag & ": DBT_STATUS.ACQ_RESULT completed");
            end if;
            regRead(RegIrqFlags_c, D_v);
            check_value(D_v(FDbtAcqDone_c), '1', ERROR, tag & ": DBT_ACQ_DONE");
            check_value(TbIrq, '1', ERROR, tag & ": Irq");
            regRead(RegDbtCounts_c, D_v);
            check_value(to_integer(unsigned(D_v(15 downto 8))), DbAbc_v, ERROR, tag & ": DBT_COUNTS.ABC");
            regWrite(RegIrqFlags_c, x"0F800000");
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        test_runner_setup(runner, runner_cfg);
        -- Only the aligned notes of the sequence: a log at a fraction of a nanosecond raises a TB_WARNING
        disable_log_msg(ALL_MESSAGES);
        enable_log_msg(ID_SEQUENCER);
        set_alert_stop_limit(ERROR, 0);
        await_uvvm_initialization(VOID);
        disable_log_msg(AXILITE_VVCT, Axi_c, ALL_MESSAGES);
        seqNote("o1553_core_tb: " & to_string(ClkFreqHz_g / 1_000_000) & " MHz, SyncStages " &
                to_string(SyncStages_g) & ", MemLatency " & to_string(MemLat_c) & ", rtRespMin " &
                to_string(RespMin_c) & " cycles");

        while test_suite loop

            if run("test_start_up") then

                -- TC-CORE-01: no answer during the initialisation, reset values, first answer at 6.0 us, default
                -- illegal command tables on the bus
                setAddr(Addr_c);
                wait until rising_edge(TbClk);
                TbRst <= '1';
                clk(5);
                TbBus_v.clear;
                TbBus_v.setEcho(0, true, 400 ns);
                TbBus_v.setEcho(1, true, 400 ns);
                TbRst <= '0';
                -- A command during the initialisation (8192 cycles, 82 us)
                txMsg(0, 3, 2);
                expectNoReply("transmit command during the initialisation");
                waitInit;
                regCheck(RegId_c, x"15530004", "ID: register map 0.4");
                regCheck(RegCoreStatus_c, x"000000" & "000" & toBit(IncludeDbt_g) & toBit(IncludeBm_g) &
                         toBit(AllowOpenProfile_g) & toBit(IncludeBc_g) & '1',
                         "CORE_STATUS: INIT_DONE and the generics");
                regCheck(RegControl_c, x"000F033F", "CONTROL reset value");
                regCheck(RegRespTime_c, cyc(Resp6_c), "RESP_TIME reset value: 6.0 us");
                regCheck(RegRtAddress_c, x"00000105", "RT_ADDRESS: address 5, valid");
                -- First answer: status word and the initialised buffer at 6.0 us
                txMsg(1, 3, 2);
                expectReply(3, st, Resp6_c, "first transmit command");
                -- (one word per check: QuestaSim gave word 1 for both operands of replyData(0) & replyData(1))
                check_value(replyData(0), x"0000", ERROR, "initialised transmit buffer, word 0");
                check_value(replyData(1), x"0000", ERROR, "initialised transmit buffer, word 1");
                -- Default tables: subaddress 8 illegal, mode code 17 with T/R = '1' reserved (message error), mode
                -- code 2 legal
                rndData(1);
                rxMsg(0, 8, 1);
                expectReply(1, st(me => '1'), Resp6_c, "receive command to subaddress 8: illegal");
                mcMsg(0, 17, '1');
                expectReply(1, st(me => '1'), 0, "mode code 17 with T/R = '1': illegal by the default table");
                mcMsg(1, 2);
                expectReply(1, st(me => '1'), 0, "mode code 2: status word of the last command");
                mcMsg(1, 1);
                expectReply(1, st, Resp6_c, "mode code 1");

            elsif run("test_messages") then

                -- TC-CORE-02: receive, transmit, broadcast and mode messages on both buses through the buffer memory
                doReset;
                setCtrl('0', 5, 0, '1', '1');
                regWrite(RegIrqEnable_c, x"00000001");
                K_v := 0;

                for b in 0 to 1 loop

                    for k in 0 to 2 loop
                        N_v := 1 when k = 0 else 2 when k = 1 else 32;
                        -- Receive: published buffer, word count, message count, record and interrupt
                        rndData(N_v);
                        recIndex(Idx_v);
                        regRead(RegTimeTag_c, Rd_v);
                        rxMsg(b, 5, N_v);
                        expectReply(1, st, Resp6_c, "receive " & to_string(N_v) & " words, bus " & to_string(b));
                        regRead(RegTimeTag_c, Rd2_v);
                        -- Time tag of the command event in the record (words 5 and 6) between the two reads
                        memRead(tbLog(Idx_v, 5), D16_v);
                        memRead(tbLog(Idx_v, 6), D2_v);
                        check_value(unsigned(std_logic_vector'(D2_v & D16_v)) >= unsigned(Rd_v) and
                                    unsigned(std_logic_vector'(D2_v & D16_v)) <= unsigned(Rd2_v), ERROR,
                                    "record: time tag of the command event");
                        K_v := K_v + 1;
                        checkReceived(5, N_v, K_v, "receive message");
                        regCheck(RegLogWrIdx_c, cyc((Idx_v + 1) mod 256), "one record per receive message");
                        memCheck(tbLog(Idx_v, 0), tbCmd(Addr_c, '0', 5, N_v), "record: command word");
                        check_value(TbIrq, '1', ERROR, "Irq for the record with interrupt");
                        regWrite(RegIrqFlags_c, x"00000001");
                        -- Transmit: buffer selected by the control word, written by the host
                        rndData(N_v);
                        setCtrl('1', 6, k mod 2);

                        for i in 0 to N_v - 1 loop
                            memWrite(tbBuf('1', 6, k mod 2, i), Data_v(i));
                        end loop;

                        txMsg(b, 6, N_v);
                        expectReply(N_v + 1, st, Resp6_c, "transmit " & to_string(N_v) & " words, bus " &
                                    to_string(b));

                        for i in 0 to N_v - 1 loop
                            check_value(replyData(i), Data_v(i), ERROR, "transmitted word " & to_string(i));
                        end loop;

                    end loop;

                    -- Word count too high and a data word that is not contiguous: message errors, nothing published
                    rndData(3);
                    msgStart(b);
                    sendWord('1', tbCmd(Addr_c, '0', 5, 2), 4 us);
                    sendData(3);
                    expectNoReply("word count too high, bus " & to_string(b));
                    -- A gap of 0.6 us: not contiguous, within the word timer (data word 0, then data word 1)
                    msgStart(b);
                    sendWord('1', tbCmd(Addr_c, '0', 5, 3), 4 us);
                    sendWord('0', Data_v(0), 0.6 us);
                    sendWord('0', Data_v(1));
                    sendWord('0', Data_v(2));
                    expectNoReply("data word 0 not contiguous, bus " & to_string(b));
                    msgStart(b);
                    sendWord('1', tbCmd(Addr_c, '0', 5, 3), 4 us);
                    sendWord('0', Data_v(0));
                    sendWord('0', Data_v(1), 0.6 us);
                    sendWord('0', Data_v(2));
                    expectNoReply("data word 1 not contiguous, bus " & to_string(b));
                    readRx(5, N_v, Idx_v, C1_v);
                    check_value(C1_v, K_v, ERROR, "message errors not published");
                    -- Broadcast receive: no status word, published, broadcast command received bit
                    rndData(4);
                    rxMsg(b, 5, 4, 31);
                    expectNoReply("broadcast receive");
                    K_v := K_v + 1;
                    checkReceived(5, 4, K_v, "broadcast receive");
                    checkStatus(b, st(bcr => '1'), "after the broadcast");
                    -- Mode code 16: the vector word of the host
                    regWrite(RegVector_c, x"0000" & std_logic_vector(to_unsigned(16#1234# + b, 16)));
                    mcMsg(b, 16);
                    expectReply(2, st, Resp6_c, "mode code 16");
                    check_value(replyData(0), std_logic_vector(to_unsigned(16#1234# + b, 16)), ERROR, "vector word");
                    -- Broadcast mode command (mode code 1): no status word, the indication, the broadcast bit
                    Idx_v := TbIndCnt(0);
                    mcMsg(b, 1, '1', x"0000", 31);
                    expectNoReply("broadcast mode code 1, bus " & to_string(b));
                    check_value(TbIndCnt(0), Idx_v + 1, ERROR, "indication of the broadcast mode code 1");
                    checkStatus(b, st(bcr => '1'), "after the broadcast mode code");
                end loop;

            elsif run("test_rt_to_rt") then

                -- TC-CORE-03: RT to RT transfers with the bus model as the other terminal
                doReset;

                for b in 0 to 1 loop
                    -- The core receives from terminal 7: receive command, transmit command, status word and data of 7
                    rndData(6);
                    msgStart(b);
                    sendWord('1', tbCmd(Addr_c, '0', 9, 6), 4 us);
                    sendWord('1', tbCmd(Other_c, '1', 9, 6));
                    sendWord('1', tbStatus(Other_c), 6 us);
                    sendData(6);
                    expectReply(1, st, Resp6_c, "RT to RT, receiving, bus " & to_string(b));
                    checkReceived(9, 6, b + 1, "RT to RT, receiving");
                    -- The core transmits to terminal 7
                    rndData(5);

                    for i in 0 to 4 loop
                        memWrite(tbBuf('1', 9, 0, i), Data_v(i));
                    end loop;

                    msgStart(b);
                    sendWord('1', tbCmd(Other_c, '0', 9, 5), 4 us);
                    sendWord('1', tbCmd(Addr_c, '1', 9, 5));
                    expectReply(6, st, Resp6_c, "RT to RT, transmitting, bus " & to_string(b));

                    for i in 0 to 4 loop
                        check_value(replyData(i), Data_v(i), ERROR, "RT to RT, transmitted word " & to_string(i));
                    end loop;

                end loop;

            elsif run("test_response_time") then

                -- TC-CORE-04: response time at the ports for the values of RESP_TIME, also under host traffic
                doReset;
                rndData(3);

                for i in 0 to 2 loop
                    memWrite(tbBuf('1', 3, 0, i), Data_v(i));
                end loop;

                -- Illegal by the table: receive with 4 words and transmit with 3 words to subaddress 2
                memWrite(tbTable('0', 2, 0), x"FFEF");
                memWrite(tbTable('1', 2, 0), x"FFF7");

                for k in 0 to 5 loop
                    -- Programmed value and the effective one (bounded to rtRespMin .. 24H)
                    if k = 0 then
                        N_v := 10;
                        K_v := RespMin_c;
                    elsif k = 1 then
                        N_v := RespMin_c;
                        K_v := RespMin_c;
                    elsif k = 2 then
                        N_v := Resp6_c;
                        K_v := Resp6_c;
                    elsif k = 3 then
                        N_v := RespMax_c;
                        K_v := RespMax_c;
                    elsif k = 4 then
                        N_v := RespMax_c + 100;
                        K_v := RespMax_c;
                    else
                        -- rtRespMin with the host reading and writing the memory window back to back
                        N_v := RespMin_c;
                        K_v := RespMin_c;
                    end if;
                    regWrite(RegRespTime_c, cyc(N_v));
                    if k = 5 then

                        -- Host reads back to back beside the messages (the VVC keeps reads and writes on separate
                        -- channels, and olo_axi_lite_slave serves a waiting read first: a stream of reads would hold
                        -- the writes back beyond the time-out of the VVC)
                        for i in 0 to 399 loop
                            axilite_read(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * (16#1F00# + i mod 64), 16),
                                         "host traffic");
                        end loop;

                    end if;
                    rndData(4);
                    rxMsg(k mod 2, 4, 4);
                    expectReply(1, st, K_v, "receive, RESP_TIME " & to_string(N_v));
                    txMsg(k mod 2, 3, 3);
                    expectReply(4, st, K_v, "transmit, RESP_TIME " & to_string(N_v));
                    mcMsg(1 - k mod 2, 17, '0', x"00A5");
                    expectReply(1, st, K_v, "mode code 17, RESP_TIME " & to_string(N_v));
                    if k = 1 or k = 5 then
                        -- The decision of the lookup in time at rtRespMin, also with wait cycles behind the host
                        rndData(4);
                        rxMsg(k mod 2, 2, 4);
                        expectReply(1, st(me => '1'), K_v, "illegal receive at rtRespMin");
                        txMsg(1 - k mod 2, 2, 3);
                        expectReply(1, st(me => '1'), K_v, "illegal transmit at rtRespMin");
                    end if;
                    if k = 5 then
                        await_completion(AXILITE_VVCT, Axi_c, 100 ms);
                        seqNote("host reads beside the messages at rtRespMin: longest " & to_string(TbRdLatMax) &
                                " cycles");
                        check_value(TbRdLatMax <= 64, ERROR, "host reads answered within 64 cycles");
                    end if;
                end loop;

            elsif run("test_configuration") then

                -- TC-CORE-05: the configuration registers act on the bus
                doReset;
                -- RT_EN
                regWrite(RegControl_c, x"000F033E");
                txMsg(0, 3, 1);
                expectNoReply("RT disabled");
                regWrite(RegControl_c, x"000F033F");
                -- BCST_EN: a broadcast receive is ignored
                regWrite(RegControl_c, x"000F033D");
                rndData(2);
                rxMsg(0, 6, 2, 31);
                expectNoReply("broadcast with BCST_EN = 0");
                readRx(6, N_v, K_v, Idx_v);
                check_value(Idx_v, 0, ERROR, "broadcast with BCST_EN = 0 not published");
                regWrite(RegControl_c, x"000F033F");
                -- ILLEGAL_EN with a table entry changed through the window: receive with 2 words to SA 3 illegal
                memWrite(tbTable('0', 3, 0), x"FFFB");
                rndData(2);
                rxMsg(1, 3, 2);
                expectReply(1, st(me => '1'), 0, "receive with an illegal word count");
                regWrite(RegControl_c, x"000F033B");
                rxMsg(1, 3, 2);
                expectReply(1, st, 0, "the same command with ILLEGAL_EN = 0");
                regWrite(RegControl_c, x"000F033F");
                -- Status conditions of the host
                regWrite(RegTermCond_c, x"00000001");
                mcMsg(0, 1);
                expectReply(1, st(sr => '1'), 0, "TERM_COND.SERVICE_REQ");
                regWrite(RegTermCond_c, x"00000002");
                mcMsg(0, 1);
                expectReply(1, st(busy => '1'), 0, "TERM_COND.BUSY");
                regWrite(RegTermCond_c, x"00000004");
                mcMsg(0, 1);
                expectReply(1, st(ssf => '1'), 0, "TERM_COND.SUBSYS_FLAG");
                regWrite(RegTermCond_c, x"00000008");
                mcMsg(0, 1);
                expectReply(1, st(tf => '1'), 0, "TERM_COND.TERM_FLAG");
                regWrite(RegTermCond_c, x"00000000");
                mcMsg(0, 1);
                expectReply(1, st, 0, "TERM_COND cleared");
                -- LOG_ERRORS: a record for a message error of a subaddress without record enable
                rndData(2);

                for e in 0 to 1 loop
                    if e = 0 then
                        regWrite(RegControl_c, x"000F0337");
                    else
                        regWrite(RegControl_c, x"000F033F");
                    end if;
                    recIndex(Idx_v);
                    msgStart(0);
                    sendWord('1', tbCmd(Addr_c, '0', 21, 3), 4 us);
                    sendData(2);
                    expectNoReply("word count too low, LOG_ERRORS = " & to_string(e));
                    wait for 20 us;
                    recIndex(N_v);
                    check_value(N_v, (Idx_v + e) mod 256, ERROR, "records of errors, LOG_ERRORS = " & to_string(e));
                end loop;

                -- BIT word with host bits (mode code 19)
                regWrite(RegBit_c, x"00005A00");
                mcMsg(1, 19);
                expectReply(2, st, 0, "mode code 19");
                check_value(replyData(0)(15 downto 8), x"5A", ERROR, "host BIT bits in the BIT word");
                -- BUS_EN: only bus B enabled
                regWrite(RegControl_c, x"000F023F");
                txMsg(0, 3, 1);
                expectNoReply("bus A disabled");
                txMsg(1, 3, 1);
                expectReply(2, st, 0, "bus B enabled");
                regWrite(RegControl_c, x"000F033F");
                -- MON_EN: a corrupted echo is a loopback error (BIT bit 0) with the monitor only
                regWrite(RegControl_c, x"000F032F");
                TbBus_v.setEchoFault(0, TbEchoFlipBit, 0, 3);
                txMsg(0, 3, 1);
                expectReply(2, st, 0, "loopback error without the monitor");
                regCheck(RegBit_c, x"00005A00", "no loopback error without the monitor");
                regWrite(RegControl_c, x"000F033F");
                TbBus_v.setEchoFault(0, TbEchoFlipBit, 0, 3);
                txMsg(0, 3, 1);
                expectReply(2, st, 0, "loopback error with the monitor");
                regCheck(RegBit_c, x"00005A01", "loopback error of bus A");
                mcMsg(0, 1);
                expectReply(1, st(tf => '1'), 0, "terminal flag of the loopback error");

            elsif run("test_status_indications") then

                -- TC-CORE-06: status registers and indications at the ports
                doReset;
                rndData(3);
                rxMsg(0, 4, 3);
                expectReply(1, st, Resp6_c, "receive");
                regCheck(RegRtLastCmd_c, x"0000" & tbCmd(Addr_c, '0', 4, 3), "RT_LAST_CMD");
                regCheck(RegRtStatus_c, x"0000" & st, "RT_STATUS");

                -- Indications: mode codes 1, 3 and 17 at Cfg_RespTime - 3H - 2 cycles after the reference crossing
                for k in 0 to 2 loop
                    N_v   := 0 when k = 0 else 3 when k = 1 else 1;
                    Idx_v := TbIndCnt(N_v);
                    if k = 2 then
                        mcMsg(1, 17, '0', x"C35A");
                    elsif k = 1 then
                        mcMsg(1, 3);
                    else
                        mcMsg(1, 1);
                    end if;
                    expectReply(1, st, Resp6_c, "indication mode command " & to_string(k));
                    check_value(TbIndCnt(N_v), Idx_v + 1, ERROR, "one indication " & to_string(N_v));
                    L_v := tbSentWord(MsgB_v, MsgS0_v + MsgN_v - 1);
                    T_v := TbIndTime(N_v) - Period_c - L_v.TRef;
                    check_value(T_v >= (Resp6_c - 3 * H_c - 3) * Period_c and
                                T_v <= (Resp6_c - 3 * H_c - 1) * Period_c, ERROR,
                                "indication " & to_string(N_v) & " " & to_string(T_v / Period_c) &
                                " cycles after the reference crossing");
                end loop;

                check_value(TbIndSyncData, x"C35A", ERROR, "Rt_SyncData with the frame synchronisation");
                regCheck(RegSyncData_c, x"0000C35A", "SYNC_DATA");
                regCheck(RegRtFrame_c, x"0000005A", "RT_FRAME: bits 7 to 0 of the data word");
                regCheck(RegIrqFlags_c, x"0000002C", "IRQ_FLAGS: TIME_SYNC, FRAME_SYNC, SELF_TEST");
                -- TX_IN_USE during a transmit message of 32 words
                rndData(32);
                setCtrl('1', 6, 1);
                txMsg(0, 6, 32);
                wait for 200 us;
                regRead(RegTxInUse_c, Rd_v);
                check_value(Rd_v(7 downto 0), "10100110", ERROR, "TX_IN_USE: subaddress 6, buffer 1, in use");
                expectReply(33, st, Resp6_c, "transmit 32 words");
                regRead(RegTxInUse_c, Rd_v);
                check_value(Rd_v(7), '0', ERROR, "TX_IN_USE.IN_USE after the message");
                -- Transmitter shutdown of the other bus and its override (mode codes 4, 5)
                mcMsg(0, 4);
                expectReply(1, st, Resp6_c, "mode code 4 on bus A");
                regCheck(RegBusStatus_c, x"00000009", "BUS_STATUS: bus B shut down");
                -- A message on the shut-down bus: received, its status word suppressed (record word 2 bit 6)
                setCtrl('0', 22, 0, '1');
                recIndex(Idx_v);
                rndData(1);
                rxMsg(1, 22, 1);
                expectNoReply("receive on the shut-down bus B");
                wait for 20 us;
                regRead(RegLogWrIdx_c, Rd_v);
                check_value(to_integer(unsigned(Rd_v(7 downto 0))), (Idx_v + 1) mod 256, ERROR,
                            "record of the message on the shut-down bus");
                memCheck(tbLog(Idx_v, 0), tbCmd(Addr_c, '0', 22, 1), "record of the message on the shut-down bus");
                memRead(tbLog(Idx_v, 2), D16_v);
                seqNote("record word 2 of the message on the shut-down bus: 0x" & to_hstring(D16_v));
                check_value(D16_v(6), '0', ERROR, "record: status word not sent on the shut-down bus");
                mcMsg(0, 5);
                expectReply(1, st, Resp6_c, "mode code 5 on bus A");
                regCheck(RegBusStatus_c, x"00000003", "BUS_STATUS: both transmitters enabled");
                recIndex(Idx_v);
                rxMsg(1, 22, 1);
                expectReply(1, st, Resp6_c, "receive on bus B enabled again");
                wait for 20 us;
                memRead(tbLog(Idx_v, 2), D16_v);
                check_value(D16_v(6), '1', ERROR, "record: status word sent");
                -- Selected transmitter shutdown (mode codes 20, 21): data word 0 = bus A
                mcMsg(1, 20, '0', x"0000");
                expectReply(1, st, Resp6_c, "mode code 20, bus A");
                regCheck(RegBusStatus_c, x"00000006", "BUS_STATUS: bus A shut down");
                mcMsg(1, 21, '0', x"0000");
                expectReply(1, st, Resp6_c, "mode code 21, bus A");
                regCheck(RegBusStatus_c, x"00000003", "BUS_STATUS: both transmitters enabled");

            elsif run("test_address") then

                -- TC-CORE-07: invalid straps, new address by ADDR_CHECK
                doReset(Addr_c, false);
                regCheck(RegRtAddress_c, x"00000205", "RT_ADDRESS: parity error, not valid");
                txMsg(0, 3, 1);
                expectNoReply("wrong parity, bus A");
                txMsg(1, 3, 1);
                expectNoReply("wrong parity, bus B");
                regRead(RegBit_c, Rd_v);
                check_value(Rd_v(6), '1', ERROR, "BIT word bit 6: address validation failed");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(6), '1', ERROR, "BIT interrupt flag");
                doReset(31);
                regCheck(RegRtAddress_c, x"0000041F", "RT_ADDRESS: address 31, not valid");
                mcMsg(0, 2, '1', x"0000", 31);
                expectNoReply("address 31");
                setAddr(9);
                clk(20);
                regWrite(RegCommand_c, x"00000001");
                clk(20);
                regCheck(RegRtAddress_c, x"00000109", "RT_ADDRESS: address 9 after ADDR_CHECK");
                mcMsg(1, 2, '1', x"0000", 9);
                tbWaitSent(1, 1 ms);
                tbWaitRx(1, MsgR0_v, 1, 40 us, Ok_v);
                check_value(Ok_v, ERROR, "address 9 answered");

            elsif run("test_receive_lock") then

                -- TC-CORE-08: the receive sequence of D9 against back-to-back messages of the bus controller
                doReset;
                TbMsgLog_v.clear;
                TbBcSa     <= 10;
                TbBcMsgs   <= 60;
                TbBcMode   <= TbBcReceive;
                Last_v     := 0;
                Reads_v    := 0;
                Again_v    := 0;
                TbRdLatClr <= not TbRdLatClr;

                while not TbBcDone loop
                    -- Message count, status word, data words, message count again (architecture 6)
                    memRead(tbDesc('0', 10, 2), D16_v);
                    C1_v  := to_integer(unsigned(D16_v));
                    rnd(0, 30, N_v);
                    wait for N_v * 1 us;
                    memRead(tbDesc('0', 10, 1), D16_v);
                    K_v   := to_integer(unsigned(D16_v(6 downto 1)));
                    Idx_v := to_integer(unsigned(D16_v(0 downto 0)));
                    rnd(0, 30, N_v);
                    wait for N_v * 1 us;

                    for i in 0 to K_v - 1 loop
                        memRead(tbBuf('0', 10, Idx_v, i), Data_v(i));
                        if i mod 8 = 7 then
                            rnd(0, 20, N_v);
                            wait for N_v * 1 us;
                        end if;
                    end loop;

                    memRead(tbDesc('0', 10, 2), D16_v);
                    C2_v := to_integer(unsigned(D16_v));
                    if C1_v /= C2_v then
                        Again_v := Again_v + 1;
                    elsif C1_v > 0 then
                        -- One valid message, complete, with the word count of its status word, not older than the
                        -- message of the read before
                        Reads_v := Reads_v + 1;
                        M_v     := to_integer(unsigned(Data_v(0)(15 downto 5)));
                        check_value(TbMsgLog_v.getWc(M_v), K_v, ERROR, "read " & to_string(Reads_v) &
                                    ": word count of message " & to_string(M_v));
                        check_value(M_v >= Last_v, ERROR, "read " & to_string(Reads_v) & ": message " &
                                    to_string(M_v) & " not older than message " & to_string(Last_v));
                        Last_v  := M_v;

                        for i in 0 to K_v - 1 loop
                            check_value(Data_v(i), tbMsgWord(M_v, i), ERROR, "read " & to_string(Reads_v) &
                                        ": word " & to_string(i) & " of message " & to_string(M_v));
                        end loop;

                    end if;
                end loop;

                TbBcMode <= TbBcOff;
                seqNote("receive sequence: " & to_string(Reads_v) & " complete reads, " & to_string(Again_v) &
                        " repeated after a publication, last message " & to_string(Last_v) & " of " &
                        to_string(TbBcLast) & "; longest host read " & to_string(TbRdLatMax) & " cycles");
                check_value(Again_v > 0, ERROR, "coverage: a read repeated after a publication");
                check_value(Reads_v > 10, ERROR, "complete reads");
                check_value(TbRdLatMax <= 64, ERROR, "host reads answered within 64 cycles");

            elsif run("test_transmit_switch") then

                -- TC-CORE-09: the transmit sequence of D9 against back-to-back transmit commands
                doReset;
                setCtrl('1', 11, 0);

                for b in 0 to 1 loop

                    for i in 0 to 7 loop
                        memWrite(tbBuf('1', 11, b, i), tbMsgWord(0, i));
                    end loop;

                end loop;

                TbBcSa     <= 11;
                TbBcMsgs   <= 50;
                TbBcMode   <= TbBcTransmit;
                Ver_v      := 0;
                Wait_v     := 0;
                Pend_v     := 0;
                Use_v      := 0;
                TbRdLatClr <= not TbRdLatClr;

                while not TbBcDone loop
                    -- Control word and TX_IN_USE; wait while the free buffer may be in use
                    memRead(tbDesc('1', 11, 0), D16_v);
                    K_v := 1 - to_integer(unsigned(D16_v(0 downto 0)));
                    regRead(RegTxInUse_c, Rd_v);
                    if Rd_v(7) = '1' and unsigned(Rd_v(4 downto 0)) = 11 and
                       (Rd_v(6) = '1' or to_integer(unsigned(Rd_v(5 downto 5))) = K_v) then
                        Wait_v := Wait_v + 1;
                        if Rd_v(6) = '1' then
                            Pend_v := Pend_v + 1;
                        else
                            Use_v := Use_v + 1;
                        end if;
                        rnd(0, 10, N_v);
                        wait for N_v * 1 us;
                    else
                        Ver_v := Ver_v + 1;

                        for i in 0 to 7 loop
                            memWrite(tbBuf('1', 11, K_v, i), tbMsgWord(Ver_v, i));
                            if i = 3 then
                                rnd(0, 30, N_v);
                                wait for N_v * 1 us;
                            end if;
                        end loop;

                        setCtrl('1', 11, K_v);
                        rnd(0, 30, N_v);
                        wait for N_v * 1 us;
                    end if;
                end loop;

                TbBcMode <= TbBcOff;
                seqNote("transmit sequence: " & to_string(Ver_v) & " versions, " & to_string(Wait_v) &
                        " waits for TX_IN_USE (" & to_string(Pend_v) & " pending, " & to_string(Use_v) &
                        " buffer in use); longest host read " & to_string(TbRdLatMax) & " cycles");
                check_value(Wait_v > 0, ERROR, "coverage: the host waited for TX_IN_USE");
                check_value(Ver_v > 10, ERROR, "versions written");

            elsif run("test_memory_errors") then

                -- TC-CORE-10: a double error in each region of the buffer memory at the core ports
                doReset;
                regWrite(RegControl_c, x"000F031F");
                clk(50);
                -- (a) Receive control word: status word only, nothing stored
                memWriteErr(tbDesc('0', 12, 0), x"0000", true);
                rndData(3);
                rxMsg(0, 12, 3);
                expectReply(1, st(me => '1'), 0, "double error in a receive control word");
                readRx(12, N_v, K_v, Idx_v);
                check_value(Idx_v, 0, ERROR, "nothing published");
                mcMsg(0, 1);
                expectReply(1, st(tf => '1'), 0, "terminal flag after the double error");
                regRead(RegBit_c, Rd_v);
                check_value(Rd_v(4), '1', ERROR, "BIT word bit 4");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(8), '1', ERROR, "ECC_DED flag");
                regCheck(RegEccProtocol_c, x"00010000", "ECC_PROTOCOL: one double error");
                regWrite(RegBit_c, x"000000FF");
                regWrite(RegIrqFlags_c, x"000003FF");
                mcMsg(0, 1);
                expectReply(1, st, 0, "terminal flag cleared with the BIT bit");
                -- (b) Transmit control word: status word only, no data word
                memWriteErr(tbDesc('1', 12, 0), x"0000", true);
                txMsg(1, 12, 4);
                expectReply(1, st(me => '1'), 0, "double error in a transmit control word");
                regWrite(RegBit_c, x"000000FF");
                -- (c) Illegal command table entry: status word only
                memWriteErr(tbTable('0', 13, 0), x"FFFF", true);
                rndData(2);
                rxMsg(0, 13, 2);
                expectReply(1, st(me => '1'), 0, "double error in a table entry");
                readRx(13, N_v, K_v, Idx_v);
                check_value(Idx_v, 0, ERROR, "nothing published after the table entry");
                regWrite(RegBit_c, x"000000FF");
                -- (d) Receive status word: no data word stored, message error, record code 10
                memWriteErr(tbDesc('0', 14, 1), x"0000", true);
                rndData(4);
                recIndex(Idx_v);
                rxMsg(1, 14, 4);
                expectReply(1, st(me => '1'), 0, "double error in a receive status word");

                for i in 0 to 3 loop
                    memCheck(tbBuf('0', 14, 1, i), x"0000", "no data word stored, buffer 1");
                    memCheck(tbBuf('0', 14, 0, i), x"0000", "no data word stored, buffer 0");
                end loop;

                -- The double error stays: the next message ends with code 10 too, with the terminal flag (CORE-FT-04)
                recIndex(Idx_v);
                rxMsg(1, 14, 4);
                expectReply(1, st(me => '1', tf => '1'), 0, "receive status word with a double error, next message");
                wait for 20 us;
                recCode(Idx_v, N_v);
                check_value(N_v, 10, ERROR, "record with error code 10, next message");
                regCheck(RegEccProtocol_c, x"00040000", "ECC_PROTOCOL: the double errors of (b), (c) and (d)");
                -- Repair: an illegal command does not access the descriptor (code 8, no double error read)
                setTable('0', 14, x"0000", x"0000");
                recIndex(Idx_v);
                rxMsg(1, 14, 4);
                expectReply(1, st(me => '1', tf => '1'), 0, "illegal command during the repair");
                wait for 20 us;
                recCode(Idx_v, N_v);
                check_value(N_v, 8, ERROR, "record with error code 8 during the repair");
                regCheck(RegEccProtocol_c, x"00000000", "ECC_PROTOCOL: no double error read by an illegal command");
                repairDesc('0', 14);
                setTable('0', 14, x"FFFF", x"FFFF");
                regWrite(RegBit_c, x"00000010");
                rndData(4);
                rxMsg(1, 14, 4);
                expectReply(1, st, 0, "receive after the repair of the status word");
                checkReceived(14, 4, 1, "receive after the repair of the status word");
                regWrite(RegBit_c, x"000000FF");
                -- (e) Message count: no publication, record with error code 14
                setCtrl('0', 15, 0, '1');
                memWriteErr(tbDesc('0', 15, 2), x"0000", true);
                rndData(2);
                recIndex(Idx_v);
                rxMsg(0, 15, 2);
                expectReply(1, st, 0, "double error in a message count");
                wait for 20 us;
                memRead(tbDesc('0', 15, 1), D16_v);
                check_value(D16_v, x"0000", ERROR, "no publication after the double error in the count");
                recCode(Idx_v, N_v);
                check_value(N_v, 14, ERROR, "record with error code 14");
                -- The double error stays: the next message is not published either, with the terminal flag
                -- (CORE-FT-04)
                rndData(2);
                recIndex(Idx_v);
                rxMsg(0, 15, 2);
                expectReply(1, st(tf => '1'), 0, "message count with a double error, next message");
                wait for 20 us;
                recCode(Idx_v, N_v);
                check_value(N_v, 14, ERROR, "record with error code 14, next message");
                regCheck(RegEccProtocol_c, x"00020000", "ECC_PROTOCOL: the double errors of (e)");
                -- Repair: an illegal command does not access the descriptor (code 8, no double error read)
                setTable('0', 15, x"0000", x"0000");
                recIndex(Idx_v);
                rxMsg(0, 15, 2);
                expectReply(1, st(me => '1', tf => '1'), 0, "illegal command during the repair");
                wait for 20 us;
                recCode(Idx_v, N_v);
                check_value(N_v, 8, ERROR, "record with error code 8 during the repair");
                regCheck(RegEccProtocol_c, x"00000000", "ECC_PROTOCOL: no double error read by an illegal command");
                repairDesc('0', 15);
                setTable('0', 15, x"FFFF", x"FFFF");
                regWrite(RegBit_c, x"00000010");
                rndData(2);
                rxMsg(0, 15, 2);
                expectReply(1, st, 0, "receive after the repair of the message count");
                checkReceived(15, 2, 1, "receive after the repair of the message count");
                regWrite(RegBit_c, x"000000FF");
                -- (f) Transmit data word: the transmission ends before that word
                rndData(6);

                for i in 0 to 5 loop
                    memWrite(tbBuf('1', 16, 0, i), Data_v(i));
                end loop;

                memWriteErr(tbBuf('1', 16, 0, 3), Data_v(3), true);
                txMsg(0, 16, 6);
                expectReply(4, st, 0, "double error in transmit data word 3: status word and words 0 to 2");

                for i in 0 to 2 loop
                    check_value(replyData(i), Data_v(i), ERROR, "transmitted word " & to_string(i));
                end loop;

                regWrite(RegBit_c, x"000000FF");
                -- (g) Event record word: SLVERR for the host
                setCtrl('1', 17, 0, '1');
                recIndex(Idx_v);
                txMsg(1, 17, 1);
                expectReply(2, st, 0, "message with a record");
                memRead(tbLog(Idx_v, 0), D16_v);
                check_value(D16_v, tbCmd(Addr_c, '1', 17, 1), ERROR, "record word 0");
                memWriteErr(tbLog(Idx_v, 0), D16_v, true);
                memReadDed(tbLog(Idx_v, 0), "host read of a record word with a double error");
                mcMsg(0, 1);
                expectReply(1, st(tf => '1'), 0, "terminal flag after the double error of a host read");
                regWrite(RegBit_c, x"000000FF");
                -- (h) Receive data word: SLVERR for the host
                rndData(2);
                rxMsg(0, 18, 2);
                expectReply(1, st, 0, "receive for the data word error");
                readRx(18, N_v, K_v, Idx_v);
                memWriteErr(tbBuf('0', 18, N_v, 1), Data_v(1), true);
                memReadDed(tbBuf('0', 18, N_v, 1), "host read of a receive data word with a double error");
                regWrite(RegBit_c, x"000000FF");
                regRead(RegEccHost_c, Rd_v);
                check_value(Rd_v(31 downto 16), x"0002", ERROR, "ECC_HOST: two double errors");
                regRead(RegEccProtocol_c, Rd_v);
                check_value(Rd_v(31 downto 16), x"0001", ERROR, "ECC_PROTOCOL: the double error of (f)");
                -- Single errors: corrected on the bus and for the host, counted, written back by the scrubber
                rndData(4);

                for i in 0 to 3 loop
                    memWrite(tbBuf('1', 19, 0, i), Data_v(i));
                end loop;

                memWriteErr(tbBuf('1', 19, 0, 2), Data_v(2), false);
                memWriteErr(tbDesc('1', 19, 0), x"0000", false);
                txMsg(1, 19, 4);
                expectReply(5, st, 0, "single errors in a control word and a transmit data word");

                for i in 0 to 3 loop
                    check_value(replyData(i), Data_v(i), ERROR, "corrected transmitted word " & to_string(i));
                end loop;

                regCheck(RegEccProtocol_c, x"00000002", "ECC_PROTOCOL: two single errors");
                memCheck(tbBuf('1', 19, 0, 2), Data_v(2), "corrected host read");
                regCheck(RegEccHost_c, x"00000001", "ECC_HOST: one single error");
                regRead(RegScrubPasses_c, Rd_v);
                N_v := to_integer(unsigned(Rd_v(15 downto 0)));
                regWrite(RegControl_c, x"000F033F");
                T_v := now;

                loop
                    wait for 50 us;
                    regRead(RegScrubPasses_c, Rd_v);
                    exit when (to_integer(unsigned(Rd_v(15 downto 0))) - N_v) mod 65536 >= 2 or now - T_v > 50 ms;
                end loop;

                regWrite(RegControl_c, x"000F031F");
                memCheck(tbBuf('1', 19, 0, 2), Data_v(2), "after the scrubber");
                regCheck(RegEccHost_c, x"00000000", "single error written back by the scrubber");

                -- A double error read by the data job of a superseded message: a receive message to subaddress 20 on
                -- bus A (its receive status word with a double error), a receive command to subaddress 21 on bus B
                -- with its start 0 to MemLatency + 12 cycles after that of data word 0 on bus A. The new message is
                -- published without the message error. The double error, whenever the protocol port read it
                -- (ECC_PROTOCOL), sets ECC_DED, BIT word bit 4 and the terminal flag of the next status word, also when
                -- it marks neither message (CORE-FT-02); both cases occur
                memWriteErr(tbDesc('0', 20, 1), x"0000", true);
                regRead(RegEccProtocol_c, Rd_v);
                regWrite(RegIrqFlags_c, x"000003FF");
                regWrite(RegBit_c, x"000000FF");
                Seen_v := "00";

                for off in 0 to MemLat_c + 12 loop
                    readRx(21, N_v, K_v, C1_v);
                    T_v          := now + 10 us;
                    msgStart(0);
                    rndData(2);
                    Wd_v         := tbWord('1', tbCmd(Addr_c, '0', 20, 2));
                    Wd_v.StartAt := T_v;
                    TbBus_v.txPush(0, Wd_v);
                    MsgN_v       := 1;
                    sendData(2);
                    msgStart(1);
                    rndData(2);
                    Wd_v         := tbWord('1', tbCmd(Addr_c, '0', 21, 2));
                    Wd_v.StartAt := T_v + 20 us + off * Period_c;
                    TbBus_v.txPush(1, Wd_v);
                    MsgN_v       := 1;
                    sendData(2);
                    tbWaitSent(1, 1 ms);
                    tbWaitRx(1, MsgR0_v, 1, 100 us, Ok_v);
                    check_value(Ok_v, ERROR, "superseded double error, offset " & to_string(off) & ": status word");
                    if Ok_v then
                        D16_v := tbRxWord(1, MsgR0_v).Data;
                        check_value(D16_v = st or D16_v = st(tf => '1'), ERROR,
                                    "superseded double error, offset " & to_string(off) &
                                    ": status word without the message error");
                    end if;
                    wait for 20 us;
                    checkReceived(21, 2, C1_v + 1, "superseded double error, offset " & to_string(off));
                    regRead(RegEccProtocol_c, Rd_v);
                    check_value(to_integer(unsigned(Rd_v(31 downto 16))) <= 1, ERROR,
                                "superseded double error, offset " & to_string(off) & ": at most one double error");
                    Ded_v := Rd_v(31 downto 16) /= x"0000";
                    regRead(RegIrqFlags_c, Rd_v);
                    check_value(Rd_v(8) = '1', Ded_v, ERROR,
                                "superseded double error, offset " & to_string(off) & ": ECC_DED when counted");
                    regRead(RegBit_c, Rd_v);
                    check_value(Rd_v(4) = '1', Ded_v, ERROR,
                                "superseded double error, offset " & to_string(off) & ": BIT bit 4 when counted");
                    Tf_v  := '1' when Ded_v else '0';
                    txMsg(0, 3, 1);
                    expectReply(2, st(tf => Tf_v), 0,
                                "superseded double error, offset " & to_string(off) & ": next status word");
                    if Ded_v then
                        Seen_v(1) := '1';
                    else
                        Seen_v(0) := '1';
                    end if;
                    regWrite(RegBit_c, x"000000FF");
                    regWrite(RegIrqFlags_c, x"000003FF");
                end loop;

                check_value(Seen_v, "11", ERROR, "superseded double error: read and not read");

            elsif run("test_ecss_services") then

                -- TC-CORE-11: time message, frame number, health word, data wrap-around, each with its enable
                doReset;
                -- Time message: subaddress 29 receive to 29 transmit, words beyond the word count 0
                rndData(3);
                rxMsg(0, 29, 3);
                expectReply(1, st, 0, "time message");
                txMsg(0, 29, 5);
                expectReply(6, st, 0, "transmit subaddress 29");

                for i in 0 to 4 loop
                    D16_v := x"0000";
                    if i < 3 then
                        D16_v := Data_v(i);
                    end if;
                    check_value(replyData(i), D16_v, ERROR, "time word " & to_string(i));
                end loop;

                regWrite(RegControl_c, x"000D033F");
                memWrite(tbBuf('1', 29, 0, 0), x"7777");
                txMsg(0, 29, 1);
                expectReply(2, st, 0, "transmit subaddress 29 without the time service");
                check_value(replyData(0), x"7777", ERROR, "transmit buffer without the time service");
                regWrite(RegControl_c, x"000F033F");
                -- Frame number: mode code 17 to subaddress 1 transmit word 1
                mcMsg(1, 17, '0', x"12AB");
                expectReply(1, st, 0, "mode code 17");
                regWrite(RegHealth_c, x"00008001");
                txMsg(1, 1, 2);
                expectReply(3, st, 0, "transmit subaddress 1");
                check_value(replyData(0), x"8001", ERROR, "health word");
                check_value(replyData(1), x"00AB", ERROR, "frame number");
                memWrite(tbBuf('1', 1, 0, 0), x"1111");
                memWrite(tbBuf('1', 1, 0, 1), x"2222");
                regWrite(RegControl_c, x"000B033F");
                txMsg(1, 1, 2);
                expectReply(3, st, 0, "transmit subaddress 1 without the frame service");
                check_value(replyData(0), x"8001", ERROR, "health word without the frame service");
                check_value(replyData(1), x"2222", ERROR, "buffer word 1 without the frame service");
                regWrite(RegControl_c, x"0007033F");
                txMsg(1, 1, 2);
                expectReply(3, st, 0, "transmit subaddress 1 without the health service");
                check_value(replyData(0), x"1111", ERROR, "buffer word 0 without the health service");
                check_value(replyData(1), x"00AB", ERROR, "frame number without the health service");
                regWrite(RegControl_c, x"000F033F");
                -- Health reset: subaddress 1 receive word 0 clears the bits written
                Data_v(0) := x"8000";
                Data_v(1) := x"0000";
                rxMsg(0, 1, 2);
                expectReply(1, st, 0, "health reset");
                regCheck(RegHealth_c, x"00000001", "health word after the reset command");
                -- Data wrap-around
                rndData(4);
                rxMsg(0, 30, 4);
                expectReply(1, st, 0, "receive subaddress 30");
                txMsg(1, 30, 4);
                expectReply(5, st, 0, "transmit subaddress 30");

                for i in 0 to 3 loop
                    check_value(replyData(i), Data_v(i), ERROR, "wrapped word " & to_string(i));
                end loop;

                regWrite(RegControl_c, x"000E033F");
                memWrite(tbBuf('1', 30, 0, 0), x"3333");
                txMsg(1, 30, 1);
                expectReply(2, st, 0, "transmit subaddress 30 without the wrap-around");
                check_value(replyData(0), x"3333", ERROR, "transmit buffer without the wrap-around");

            elsif run("test_dual_bus") then

                -- TC-CORE-12: superseding command on the other bus, BUS_EN
                doReset;
                -- A receive message on bus A is superseded by a transmit command on bus B after 3 data words
                rndData(10);
                msgStart(0);
                sendWord('1', tbCmd(Addr_c, '0', 20, 10), 4 us);
                sendData(10);
                T_v          := now + 4 us + 4 * Word_c;
                msgStart(1);
                Wd_v         := tbWord('1', tbCmd(Addr_c, '1', 3, 1), 0 ns);
                Wd_v.StartAt := T_v;
                TbBus_v.txPush(1, Wd_v);
                MsgN_v       := 1;
                tbWaitSent(0, 2 ms);
                tbWaitRx(1, MsgR0_v, 2, 100 us, Ok_v);
                check_value(Ok_v, ERROR, "superseding transmit command on bus B answered");
                readRx(20, N_v, K_v, Idx_v);
                check_value(Idx_v, 0, ERROR, "superseded receive message not published");
                -- A transmission of 32 data words on bus A is aborted by a command on bus B
                rndData(32);

                for i in 0 to 31 loop
                    memWrite(tbBuf('1', 6, 0, i), Data_v(i));
                end loop;

                msgStart(0);
                sendWord('1', tbCmd(Addr_c, '1', 6, 32), 4 us);
                K_v          := MsgR0_v;
                T_v          := now + 4 us + Word_c + 200 us;
                msgStart(1);
                Wd_v         := tbWord('1', tbCmd(Addr_c, '1', 3, 1), 0 ns);
                Wd_v.StartAt := T_v;
                TbBus_v.txPush(1, Wd_v);
                MsgN_v       := 1;
                tbWaitRx(1, MsgR0_v, 2, 400 us, Ok_v);
                check_value(Ok_v, ERROR, "command on bus B during the transmission on bus A answered");
                wait for 100 us;
                check_value(tbRxCount(0) - K_v < 33, ERROR, "transmission on bus A aborted after " &
                            to_string(tbRxCount(0) - K_v) & " words");
                -- BUS_EN: bus B disabled
                regWrite(RegControl_c, x"000F013F");
                txMsg(1, 3, 1);
                expectNoReply("bus B disabled");
                txMsg(0, 3, 1);
                expectReply(2, st, 0, "bus A enabled");
                regCheck(RegBusStatus_c, x"00000001", "BUS_STATUS: only bus A enabled");

            elsif run("test_reset_mode") then

                -- TC-CORE-13: mode code 8 keeps the buffer memory, Rst initialises it again
                doReset;
                memWrite(tbBuf('1', 3, 0, 0), x"ABCD");
                mcMsg(0, 4);
                expectReply(1, st, 0, "mode code 4 before the reset");
                regCheck(RegBusStatus_c, x"00000009", "BUS_STATUS: bus B shut down");
                Idx_v := TbIndCnt(2);
                mcMsg(0, 8);
                expectReply(1, st, 0, "mode code 8");
                wait for 50 us;
                check_value(TbIndCnt(2), Idx_v + 1, ERROR, "Rt_ResetReq");
                regCheck(RegBusStatus_c, x"00000003", "BUS_STATUS: shutdown cleared by mode code 8");
                txMsg(1, 3, 1);
                expectReply(2, st, 0, "bus B answers after mode code 8");
                memCheck(tbBuf('1', 3, 0, 0), x"ABCD", "buffer memory kept by mode code 8");
                doReset;
                memCheck(tbBuf('1', 3, 0, 0), x"0000", "buffer memory initialised by Rst");
                regCheck(RegControl_c, x"000F033F", "CONTROL at its reset value");

            elsif run("test_bc_frames") then

                -- TC-CORE-15: the BC role at the ports and through the host port. Run A: a profile of three frames in
                -- the MIL profile; runs B and C: every field of the run changed; run D: the profile check; run E: time
                -- synchronization; then the remaining BC flags. RT 3 and RT 6 are present, RT 9 is absent.
                doReset;
                W_v := x"000" & toBit(IncludeBm_g) & toBit(AllowOpenProfile_g) & "11";
                regCheck(RegCoreStatus_c, x"0000" & W_v, "CORE_STATUS: BC_INCLUDED, OPEN_PROFILE, BM_INCLUDED");
                TbRt_v.clear;
                TbRt_v.setPresent(3, true);
                TbRt_v.setPresent(6, true);
                TbRt_v.setVector(6, x"0B16");
                -- GHDL 6.0.0 stops the elaboration of the RT model with "bad elaboration order of objects" unless the
                -- sequence calls setStatusBits, setVector and setBitWord of TbRt_v
                TbRt_v.setBitWord(6, x"0B19");

                for k in 0 to 31 loop
                    TbRt_v.setWord(3, '1', 2, k, tbMsgWord(300, k));
                    TbRt_v.setWord(6, '1', 5, k, tbMsgWord(600, k));
                end loop;

                -- Frame index 0: BC to RT (bus A, record and interrupt), RT to BC (bus B), mode code 2 (bus of
                -- BC_RT_BUS); index 1: RT to RT (bus A), mode code 17 with its data word (bus B), mode code 16 receiving
                -- its data word (bus of BC_RT_BUS); index 2: broadcast mode code 17 on subaddress 0 with its data word,
                -- mode code 2 to the absent RT 9, broadcast mode code 1
                descSet(dsc(0), x"0030", tbCmd(3, '0', 1, 4));
                bufSet(dsc(0), 0, 4, 80);
                descSet(dsc(1), x"0001", tbCmd(3, '1', 2, 3));
                descSet(dsc(2), x"0002", tbCmd(3, '1', 31, 2));
                descSet(dsc(3), x"0004", tbCmd(3, '0', 4, 2), tbCmd(6, '1', 5, 2));
                descSet(dsc(4), x"0001", tbCmd(6, '0', 31, 17), x"1234");
                descSet(dsc(5), x"0003", tbCmd(6, '1', 31, 16));
                descSet(dsc(6), x"0000", tbCmd(31, '0', 0, 17), x"5678");
                descSet(dsc(7), x"0000", tbCmd(9, '1', 31, 2));
                descSet(dsc(8), x"0002", tbCmd(31, '1', 31, 1));

                for l in 0 to 2 loop

                    for i in 0 to 2 loop
                        slotSet(l, i, dsc(3 * l + i), i = 2);
                    end loop;

                    frameSet(l, l);
                end loop;

                -- Run A: N = 3, D = 2000 us, gap 6 us, time-out 16 us, RT 3 on bus B, broadcast on bus A, reserved
                -- byte 0xA5
                regWrite(RegBcControl_c, x"00000001");
                bcConfig(3, 2000, 6, 16, x"00000008", x"A5");
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                busClear;
                Fs0_v := TbFsCnt;
                bcStart("run A");
                waitFrames(2, "run A");
                regRead(RegBcStatus_c, Rd_v);
                check_value(Rd_v(2 downto 0), "101", ERROR, "run A: BC_STATUS active and running");
                check_value(Rd_v(15 downto 8), x"01", ERROR, "run A: BC_STATUS.FRAME_NUM in frame 1");
                regRead(RegBcFrameCount_c, Rd2_v);
                waitFrames(1, "run A");
                regRead(RegBcFrameCount_c, Rd_v);
                check_value(to_integer(unsigned(Rd_v(15 downto 0))) - to_integer(unsigned(Rd2_v(15 downto 0))), 1, ERROR,
                            "run A: BC_FRAME_COUNT counts the frames");
                waitFrames(1, "run A");
                wait for 1 ms;
                bcStop("run A");
                check_value(TbFsCnt - Fs0_v, 4, ERROR, "run A: four frame starts");
                regRead(RegBcFrameCount_c, Rd_v);
                memCheck(16 * dsc(0) + 12, Rd_v(15 downto 0), "run A: frame count of the last execution");

                -- Frames every D with the frame synchronization message on bus A (BC_RT_BUS bit 31), its data word,
                -- Bc_FrameSync txLatency cycles before its sync with Bc_FrameNum
                for i in 0 to 3 loop
                    I_v := findTx(0, CmdFs_c, i);
                    check_value(I_v >= 0, ERROR, "run A: frame synchronization message " & to_string(i));
                    if I_v >= 0 then
                        W_v := x"A5" & std_logic_vector(to_unsigned(i mod 3, 8));
                        L_v := TbBus_v.rxGet(0, I_v + 1);
                        check_value(L_v.Sync = '0' and L_v.Data = W_v, ERROR,
                                    "run A: frame data word " & to_string(i) & ": reserved byte, frame number");
                        check_value(TbBus_v.rxGet(0, I_v).TStart - fsTime(Fs0_v + i), TxLat_c * Period_c, ERROR,
                                    "run A: Bc_FrameSync txLatency cycles before the sync, frame " & to_string(i));
                        check_value(fsNum(Fs0_v + i), x"00" & W_v(7 downto 0), ERROR,
                                    "run A: Bc_FrameNum of frame " & to_string(i));
                        if i > 0 then
                            check_value(TbBus_v.rxGet(0, I_v).TMidSync - rxWord(0, CmdFs_c, i - 1).TMidSync, 2000 us,
                                        ERROR, "run A: frame " & to_string(i) & " D after the frame before");
                        end if;
                    end if;
                end loop;

                check_value(findTx(1, CmdFs_c, 0), -1, ERROR, "run A: no frame synchronization on bus B");
                -- The bus of each message
                checkBus(tbCmd(3, '0', 1, 4), 0, "run A, BC to RT");
                checkBus(tbCmd(3, '1', 2, 3), 1, "run A, RT to BC");
                checkBus(tbCmd(3, '1', 31, 2), 1, "run A, mode code 2 to RT 3, BC_RT_BUS bit 3");
                checkBus(tbCmd(3, '0', 4, 2), 0, "run A, RT to RT");
                checkBus(tbCmd(6, '0', 31, 17), 1, "run A, mode code 17");
                checkBus(tbCmd(6, '1', 31, 16), 0, "run A, mode code 16 to RT 6, BC_RT_BUS bit 6");
                checkBus(tbCmd(31, '0', 0, 17), 0, "run A, broadcast mode code 17, bus A of its control word");
                checkBus(tbCmd(9, '1', 31, 2), 0, "run A, mode code 2 to RT 9");
                checkBus(tbCmd(31, '1', 31, 1), 0, "run A, broadcast mode code 1");
                -- Gap after a word of the BC (the first command of frame 0 after the frame data word): exact; after a
                -- received word: up to 2 cycles longer (o1553_bc specification section 3)
                T_v := rxWord(0, tbCmd(3, '0', 1, 4), 0).TMidSync - rxWord(0, CmdFs_c, 0, 1).TRef;
                check_value(T_v, 6 us, ERROR, "run A: BC_GAP after a word of the BC");
                L_v := rxWord(1, tbCmd(3, '1', 2, 3), 0);
                T_v := L_v.TMidSync - lastSentRef(L_v.TStart);
                check_value(T_v >= 6 us and T_v <= 6 us + 2 * Period_c, ERROR,
                            "run A: BC_GAP after a received word: " & to_string(T_v));
                -- No response of RT 9 without line activity: decided BC_TIMEOUT + SyncStages_g + F + 2 cycles after the
                -- reference crossing of its command, the next command presented 4 cycles later, its sync txLatency after
                -- that
                T_v := rxWord(0, tbCmd(31, '1', 31, 1), 0).TStart - rxWord(0, tbCmd(9, '1', 31, 2), 0).TRef;
                check_value(T_v, (16 * Pre_c + SyncStages_g + F_c + 2 + 4 + TxLat_c) * Period_c, ERROR,
                            "run A: no response decided at BC_TIMEOUT: " & to_string(T_v));

                -- Data of the profile at the RT models and in the buffers of the BC
                for k in 0 to 3 loop
                    check_value(TbRt_v.getWord(3, '0', 1, k), tbMsgWord(80, k), ERROR,
                                "run A: data word " & to_string(k) & " received by RT 3");
                end loop;

                memRead(16 * dsc(1) + 8, D16_v);
                Buf_v := 3 * to_integer(unsigned(D16_v(6 downto 6)));

                for k in 0 to 2 loop
                    memCheck(bufOf(dsc(1)) + Buf_v + k, tbMsgWord(300, k),
                             "run A: data word " & to_string(k) & " of RT 3 in the published buffer");
                end loop;

                for k in 0 to 1 loop
                    check_value(TbRt_v.getWord(3, '0', 4, k), tbMsgWord(600, k), ERROR,
                                "run A: RT to RT, data word " & to_string(k) & " of RT 6 received by RT 3");
                end loop;

                check_value(rtModeData(tbCmd(6, '0', 31, 17)), x"1234", ERROR, "run A: data word of mode code 17");
                memRead(16 * dsc(5) + 8, D16_v);
                memCheck(bufOf(dsc(5)) + to_integer(unsigned(D16_v(6 downto 6))), x"0B16", "run A: vector word of RT 6");
                check_value(rtModeData(tbCmd(31, '0', 0, 17)), x"5678", ERROR,
                            "run A: data word of the broadcast mode code 17");
                -- Results, status words, status table
                bcResult(dsc(0), 0, 4, 0, "run A");
                bcResult(dsc(1), 0, 3, 1, "run A");
                bcResult(dsc(2), 0, 0, 1, "run A");
                bcResult(dsc(3), 0, 2, 0, "run A");
                bcResult(dsc(4), 0, 0, 1, "run A");
                bcResult(dsc(5), 0, 1, 0, "run A");
                bcResult(dsc(6), 0, 0, 0, "run A");
                bcResult(dsc(7), 1, 0, 0, "run A: no response of RT 9");
                bcResult(dsc(8), 0, 0, 0, "run A");

                for k in 0 to 8 loop
                    memRead(16 * dsc(k) + 9, D16_v);

                    case k is

                        when 0 to 2 =>
                            check_value(D16_v(15 downto 11), "00011", ERROR, "run A: status word of RT 3, " &
                                        to_string(k));

                        when 3 to 5 =>
                            check_value(D16_v(15 downto 11), "00110", ERROR, "run A: status word of RT 6, " &
                                        to_string(k));

                        when others =>
                            check_value(D16_v, x"0000", ERROR, "run A: no status word, " & to_string(k));

                    end case;

                end loop;

                memRead(16 * dsc(3) + 10, D16_v);
                check_value(D16_v(15 downto 11), "00011", ERROR, "run A: RT to RT, status word of the receiving RT 3");
                memCheck(StTab_c + 3, lastStatus(3), "run A: status table, RT 3");
                memCheck(StTab_c + 6, lastStatus(6), "run A: status table, RT 6");
                memCheck(StTab_c + 9, x"0000", "run A: status table, RT 9 without a response");
                -- Event records: descriptor 0 in both executions of frame 0, the error of RT 9 (CONTROL.LOG_ERRORS)
                recIndex(N_v);
                check_value(N_v, 3, ERROR, "run A: three records");
                checkRecord(0, tbCmd(3, '0', 1, 4), 0, 4, '1', 0, "run A");
                checkRecord(1, tbCmd(9, '1', 31, 2), 1, 0, '0', 2, "run A");
                checkRecord(2, tbCmd(3, '0', 1, 4), 0, 4, '1', 0, "run A");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(0), '1', ERROR, "run A: RECORD for the interrupt request of descriptor 0");
                bcFlag(FBcFrame_c, "run A: BC_FRAME");
                bcFlag(FBcStopped_c, "run A: BC_STOPPED");

                -- Run B: the frame table at 0x0220 (frame 0 the list of index 2, frame 1 that of index 3) and the
                -- status table at 0x0320, N = 2, D = 2500 us, gap 10 us, time-out 14 us with RT 3 answering 3 cycles
                -- before it and RT 9 3 cycles after it, RT 3 on bus A and broadcast on bus B, reserved byte 0x3C; list 3
                -- ends with a slot at 2200 us (mode code 2 to RT 6), before the latch window of 200 us
                for k in 0 to 8 loop
                    resInit(dsc(k));
                end loop;

                descSet(dsc(9), x"0000", tbCmd(6, '1', 31, 2));
                -- BC to RT on bus B and RT to BC on bus A in this run, so that each format runs on both buses
                memWrite(16 * dsc(0), x"0031");
                memWrite(16 * dsc(1), x"0000");
                slotSet(3, 0, dsc(0), false);
                slotSet(3, 1, dsc(1), false);
                slotSet(3, 2, dsc(2), false);
                slotSet(3, 3, dsc(9), true, true, 2200);
                frameSet(0, 2, 16#0220#);
                frameSet(1, 3, 16#0220#);
                regWrite(RegBcTables_c, x"00190220");
                bcConfig(2, 2500, 10, 14, x"80000000", x"3C");
                TbRt_v.setPresent(9, true);
                TbRt_v.setRespTime(3, 14 us - 3 * Period_c);
                TbRt_v.setRespTime(9, 14 us + 3 * Period_c);
                memRead(StTab_c + 3, D2_v);
                busClear;
                Fs0_v := TbFsCnt;
                bcStart("run B");
                waitFrames(3, "run B");
                wait for 1 ms;
                bcStop("run B");

                for i in 0 to 2 loop
                    I_v := findTx(1, CmdFs_c, i);
                    check_value(I_v >= 0, ERROR, "run B: frame synchronization message " & to_string(i) & " on bus B");
                    if I_v >= 0 then
                        W_v := x"3C" & std_logic_vector(to_unsigned(i mod 2, 8));
                        check_value(TbBus_v.rxGet(1, I_v + 1).Data, W_v, ERROR,
                                    "run B: frame data word " & to_string(i));
                        check_value(TbBus_v.rxGet(1, I_v).TStart - fsTime(Fs0_v + i), TxLat_c * Period_c, ERROR,
                                    "run B: Bc_FrameSync txLatency cycles before the sync, frame " & to_string(i));
                        check_value(fsNum(Fs0_v + i), x"00" & W_v(7 downto 0), ERROR, "run B: Bc_FrameNum");
                        if i > 0 then
                            check_value(TbBus_v.rxGet(1, I_v).TMidSync - rxWord(1, CmdFs_c, i - 1).TMidSync, 2500 us,
                                        ERROR, "run B: frame " & to_string(i) & " D after the frame before");
                        end if;
                    end if;
                end loop;

                check_value(findTx(0, CmdFs_c, 0), -1, ERROR, "run B: no frame synchronization on bus A");
                T_v  := rxWord(1, CmdFs_c, 0).TStart;
                T2_v := rxWord(1, CmdFs_c, 1).TStart;
                T3_v := rxWord(1, CmdFs_c, 2).TStart;
                -- The broadcast mode code 17 selects bus A in its control word, the broadcast mode code 1 the bus of
                -- BC_RT_BUS (bit 31): bus A and bus B (BC-MF-08)
                L_v := rxWord(0, tbCmd(31, '0', 0, 17), 0);
                check_value(L_v.TStart > T_v and L_v.TStart < T2_v, ERROR, "run B: frame 0 with the list of index 2");
                check_value(rxWord(1, tbCmd(3, '0', 1, 4), 0).TStart > T2_v and
                            rxWord(1, tbCmd(3, '0', 1, 4), 0).TStart < T3_v, ERROR,
                            "run B: frame 1 with the list of index 3");
                checkBus(tbCmd(3, '0', 1, 4), 1, "run B, BC to RT on bus B");
                checkBus(tbCmd(3, '1', 2, 3), 0, "run B, RT to BC on bus A");
                checkBus(tbCmd(3, '1', 31, 2), 0, "run B, mode code 2 to RT 3, BC_RT_BUS bit 3");
                checkBus(tbCmd(31, '0', 0, 17), 0, "run B, broadcast mode code 17, bus A of the control word");
                checkBus(tbCmd(31, '1', 31, 1), 1, "run B, broadcast mode code 1, BC_RT_BUS bit 31");
                T_v := L_v.TMidSync - rxWord(1, CmdFs_c, 0, 1).TRef;
                check_value(T_v, 10 us, ERROR, "run B: BC_GAP after a word of the BC");
                L_v := rxWord(0, tbCmd(3, '1', 2, 3), 0);
                T_v := L_v.TMidSync - lastSentRef(L_v.TStart);
                check_value(T_v >= 10 us and T_v <= 10 us + 2 * Period_c, ERROR,
                            "run B: BC_GAP after a received word: " & to_string(T_v));
                bcResult(dsc(0), 0, 4, 1, "run B: RT 3 3 cycles before BC_TIMEOUT");
                bcResult(dsc(1), 0, 3, 0, "run B: RT 3 3 cycles before BC_TIMEOUT");
                bcResult(dsc(2), 0, 0, 0, "run B: RT 3 3 cycles before BC_TIMEOUT");
                bcResult(dsc(7), 1, 0, 0, "run B: RT 9 3 cycles after BC_TIMEOUT: no response");
                bcResult(dsc(6), 0, 0, 0, "run B: broadcast on bus A of its control word");
                bcResult(dsc(8), 0, 0, 1, "run B: broadcast on bus B of BC_RT_BUS bit 31");
                bcResult(dsc(9), 0, 0, 0, "run B: slot at 2200 us before the latch window");
                checkBus(tbCmd(6, '1', 31, 2), 0, "run B, slot at 2200 us");
                memCheck(16#0320# + 3, lastStatus(3), "run B: status table at 0x0320, RT 3");
                memCheck(16#0320# + 9, x"0000", "run B: status table at 0x0320, RT 9 late");
                memCheck(StTab_c + 3, D2_v, "run B: status table at 0x0300 unchanged");

                -- Run C: BC_LATCH_TIME 400 us, the latch window from 2100 us: the slot at 2200 us not sent (frame
                -- guard)
                resInit(dsc(9));
                regWrite(RegBcLatchTime_c, cyc(400));
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                busClear;
                bcStart("run C");
                waitFrames(3, "run C");
                wait for 1 ms;
                bcStop("run C");
                memRead(16 * dsc(9) + 8, D16_v);
                check_value(D16_v(3 downto 0), x"A", ERROR, "run C: slot at 2200 us not sent, frame guard");
                check_value(D16_v(14), '1', ERROR, "run C: slot at 2200 us, not sent bit");
                check_value(findTx(0, tbCmd(6, '1', 31, 2), 0) + findTx(1, tbCmd(6, '1', 31, 2), 0), -2, ERROR,
                            "run C: slot at 2200 us not on the bus");
                bcFlag(FBcNotSent_c, "run C: BC_NOT_SENT");
                regWrite(RegBcLatchTime_c, cyc(200));
                TbRt_v.setRespTime(3, 8 us);
                TbRt_v.setPresent(9, false);

                -- Run D: the profile check. List of index 4: RT to RT (refused by the ECSS profile), a broadcast data
                -- message to subaddress 7 (refused by the ECSS and the MIL profile, sent by the open profile), mode code
                -- 2 (sent by every profile). BC_CONTROL.PROFILE "00", "01" and "10": the open profile with
                -- AllowOpenProfile_g, otherwise the ECSS profile
                descSet(dsc(10), x"0000", tbCmd(31, '0', 7, 2));
                bufSet(dsc(10), 0, 2, 90);
                slotSet(4, 0, dsc(3), false);
                slotSet(4, 1, dsc(10), false);
                slotSet(4, 2, dsc(2), true);
                frameSet(0, 4);
                regWrite(RegBcTables_c, x"00180200");
                bcConfig(1, 2000, 6, 16, x"00000000", x"00");
                -- RT to RT on bus B in this run (on bus A in run A)
                memWrite(16 * dsc(3), x"0005");

                for p in 0 to 2 loop
                    resInit(dsc(2));
                    resInit(dsc(3));
                    resInit(dsc(10));
                    regWrite(RegBcControl_c, std_logic_vector(to_unsigned(p, 32)));
                    regWrite(RegIrqFlags_c, x"FFFFFFFF");
                    busClear;
                    bcStart("run D, profile " & to_string(p));
                    waitFrames(1, "run D");
                    wait for 1 ms;
                    bcStop("run D");
                    Open_v := p = 2 and AllowOpenProfile_g;
                    if p = 1 or Open_v then
                        bcResult(dsc(3), 0, 2, 1, "run D, profile " & to_string(p) & ": RT to RT sent");
                        checkBus(tbCmd(3, '0', 4, 2), 1, "run D, profile " & to_string(p) & ": RT to RT");
                    else
                        bcResult(dsc(3), 11, 0, -1, "run D, profile " & to_string(p) & ": RT to RT refused");
                        check_value(findTx(0, tbCmd(3, '0', 4, 2), 0) + findTx(1, tbCmd(3, '0', 4, 2), 0), -2, ERROR,
                                    "run D, profile " & to_string(p) & ": RT to RT not on the bus");
                    end if;
                    if Open_v then
                        bcResult(dsc(10), 0, 2, 0, "run D, open profile: broadcast data message sent");
                        checkBus(tbCmd(31, '0', 7, 2), 0, "run D, open profile: broadcast data message");

                        for k in 0 to 1 loop
                            check_value(TbRt_v.getWord(3, '0', 7, k), tbMsgWord(90, k), ERROR,
                                        "run D, open profile: broadcast data word " & to_string(k) & " at RT 3");
                        end loop;

                    else
                        bcResult(dsc(10), 11, 0, -1, "run D, profile " & to_string(p) & ": broadcast data refused");
                        check_value(findTx(0, tbCmd(31, '0', 7, 2), 0), -1, ERROR,
                                    "run D, profile " & to_string(p) & ": broadcast data message not on the bus");
                    end if;
                    bcResult(dsc(2), 0, 0, 0, "run D, profile " & to_string(p) & ": mode code 2 sent");
                    regRead(RegIrqFlags_c, Rd_v);
                    check_value(Rd_v(FBcNotSent_c) = '1', not Open_v, ERROR,
                                "run D, profile " & to_string(p) & ": BC_NOT_SENT for a refusal");
                end loop;

                -- Run E: time synchronization (MIL profile, frames without messages, N = 2, D = 2000 us). The tick at
                -- the port: frames from number 1 until the first tick, frame 0 BC_TS_DELAY after the tick with the time
                -- synchronization message, frame 1 D after it; without a further tick the last frame ends
                -- BC_TICK_TIMEOUT after the tick (BC_TICK_MISSING); a tick in frame 0 is early (BC_TICK_EARLY)
                frameSet(0, -1);
                frameSet(1, -1);
                regWrite(RegBcControl_c, x"00000005");
                bcConfig(2, 2000, 6, 16, x"00000000", x"00");
                regWrite(RegBcTsDelay_c, cyc(300));
                regWrite(RegBcTickTimeout_c, cyc(5000));
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                busClear;
                Fs0_v    := TbFsCnt;
                bcStart("run E");
                waitFrames(1, "run E, before the first tick");
                check_value(fsNum(Fs0_v), x"0001", ERROR, "run E: frame number 1 before the first tick");
                wait until rising_edge(TbClk);
                TbBcTick <= '1';
                T_v      := now;
                clk(2);
                TbBcTick <= '0';
                N_v      := TbFsCnt;
                waitFrames(2, "run E, after the tick");
                check_value(fsTime(N_v) - T_v, 300 us + TickLat_c * Period_c, ERROR,
                            "run E: frame 0 BC_TS_DELAY after the tick at Bc_TimeTick");
                check_value(fsNum(N_v), x"0000", ERROR, "run E: frame 0");
                check_value(rxWord(0, CmdTsm_c, 0, 1).Sync, '1', ERROR,
                            "run E: time synchronization message without a data word");
                check_value(fsTime(N_v + 1) - fsTime(N_v), 2000 us, ERROR, "run E: frame 1 D after frame 0");
                check_value(fsNum(N_v + 1), x"0001", ERROR, "run E: frame 1");
                waitFrames(1, "run E, missing tick");
                T2_v     := fsTime(N_v + 2) - T_v;
                check_value(T2_v >= 5000 us and T2_v <= 5010 us, ERROR,
                            "run E: the last frame ends BC_TICK_TIMEOUT after the tick: " & to_string(T2_v));
                check_value(fsNum(N_v + 2), x"0002", ERROR, "run E: numbering continues after the missing tick");
                bcFlag(FBcMissing_c, "run E: BC_TICK_MISSING");
                -- The next tick after the missing one: frame 0, not early
                wait until rising_edge(TbClk);
                TbBcTick <= '1';
                T_v      := now;
                clk(2);
                TbBcTick <= '0';
                N_v      := TbFsCnt;
                waitFrames(1, "run E, tick after the missing one");
                check_value(fsTime(N_v) - T_v, 300 us + TickLat_c * Period_c, ERROR,
                            "run E: frame 0 BC_TS_DELAY after the next tick");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(FBcEarly_c), '0', ERROR, "run E: a tick after the missing one is not early");
                -- A tick 500 us into frame 0: early, frame 0 BC_TS_DELAY after it
                wait for 450 us;
                wait until rising_edge(TbClk);
                TbBcTick <= '1';
                T_v      := now;
                clk(2);
                TbBcTick <= '0';
                N_v      := TbFsCnt;
                waitFrames(1, "run E, early tick");
                check_value(fsTime(N_v) - T_v, 300 us + TickLat_c * Period_c, ERROR,
                            "run E: frame 0 BC_TS_DELAY after the early tick");
                check_value(fsNum(N_v), x"0000", ERROR, "run E: frame 0 after the early tick");
                bcFlag(FBcEarly_c, "run E: BC_TICK_EARLY");
                bcStop("run E", 100);
                -- BC_TS_DELAY 0: frame 0 waits for its latch walk (BC_LATE)
                regWrite(RegBcTsDelay_c, cyc(0));
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                bcStart("run E, delay 0");
                waitFrames(1, "run E, delay 0");
                wait until rising_edge(TbClk);
                TbBcTick <= '1';
                clk(2);
                TbBcTick <= '0';
                waitFrames(1, "run E, delay 0, frame 0");
                bcFlag(FBcLate_c, "run E: BC_LATE with BC_TS_DELAY 0");
                bcStop("run E, delay 0", 100);
                -- BC_CONTROL.TICK_SRC = '1': the tick at the port ignored, frame 0 BC_TS_DELAY after BC_COMMAND.TICK
                regWrite(RegBcControl_c, x"0000000D");
                regWrite(RegBcTsDelay_c, cyc(300));
                busClear;
                bcStart("run E, command tick");
                waitFrames(1, "run E, command tick");
                N_v      := TbFsCnt;
                wait until rising_edge(TbClk);
                TbBcTick <= '1';
                clk(2);
                TbBcTick <= '0';
                wait for 400 us;
                check_value(TbFsCnt, N_v, ERROR, "run E: the tick at the port ignored with TICK_SRC = '1'");
                T_v      := now;
                regWrite(RegBcCommand_c, x"00000004");
                waitFrames(1, "run E, BC_COMMAND.TICK");
                T2_v     := fsTime(N_v) - T_v;
                check_value(T2_v >= 300 us and T2_v <= 300 us + 40 * Period_c, ERROR,
                            "run E: frame 0 BC_TS_DELAY after BC_COMMAND.TICK: " & to_string(T2_v));
                check_value(fsNum(N_v), x"0000", ERROR, "run E: frame 0 after BC_COMMAND.TICK");
                check_value(findTx(0, CmdTsm_c, 0) >= 0, ERROR, "run E: time synchronization message after the command");
                bcStop("run E, command tick", 100);

                -- BC_BUSY: mode code 2 to RT 3 with the busy bit (list of index 5)
                regWrite(RegBcControl_c, x"00000001");
                bcConfig(1, 2000, 6, 16, x"00000000", x"00");
                TbRt_v.setStatusBits(3, x"0008");
                slotSet(5, 0, dsc(2), true);
                frameSet(0, 5);
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                bcStart("busy");
                waitFrames(1, "busy");
                wait for 500 us;
                bcStop("busy", 100);
                TbRt_v.setStatusBits(3, x"0000");
                bcFlag(FBcBusy_c, "BC_BUSY from a status word with the busy bit");
                -- BC_LIST_END: a list of 256 slots without a last flag at 0x1800, slots 0 to 254 on demand without a
                -- request (skipped), slot 255 the broadcast mode code 1, which is executed
                descSet(dsc(11), x"0080", tbCmd(3, '1', 31, 2));

                for i in 0 to 255 loop
                    if i = 255 then
                        memWrite(16#1800# + 2 * i, std_logic_vector(to_unsigned(dsc(8), 16)));
                    else
                        memWrite(16#1800# + 2 * i, std_logic_vector(to_unsigned(dsc(11), 16)));
                    end if;
                    memWrite(16#1800# + 2 * i + 1, x"0000");
                end loop;

                frameAt(0, 16#1800#);
                resInit(dsc(8));
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                bcStart("list end");
                waitFrames(1, "list end");
                wait for 500 us;
                bcStop("list end", 100);
                bcResult(dsc(8), 0, 0, -1, "list end: slot 256 executed");
                bcFlag(FBcListEnd_c, "BC_LIST_END");
                -- BC_START_REFUSED: START with RT_EN = '1'
                regWrite(RegControl_c, x"000F033F");
                regWrite(RegBcCommand_c, x"00000001");
                regRead(RegBcStatus_c, Rd_v);
                check_value(Rd_v(0), '0', ERROR, "start with RT_EN = '1' refused");
                bcFlag(FBcRefused_c, "BC_START_REFUSED");
                -- BC_ROLE_ERR: ErrInj_RoleFlip while the BC is active
                frameSet(0, 5);
                bcStart("role error");
                waitFrames(1, "role error");
                wait until rising_edge(TbClk);
                TbRoleFlip <= '1';
                wait until rising_edge(TbClk);
                TbRoleFlip <= '0';
                wait for 100 us;
                regRead(RegBcStatus_c, Rd_v);
                check_value(Rd_v(0), '0', ERROR, "role error: BC inactive");
                bcFlag(FBcRoleErr_c, "BC_ROLE_ERR");

            elsif run("test_bc_start") then

                -- TC-CORE-16: start conditions and the change of the role. Profile: one frame of 2000 us, a list of 256
                -- slots at 0x1800, slots 0 to 254 on demand without a request (skipped), slot 255 the mode code 2 to RT 3
                -- on bus A with a record and the last flag. Its latch walk (at least 768 cycles) is longer than the gap
                -- after the status word of an RT message, so the first frame start comes at the end of the walk and shows
                -- every cycle a request of the BC waited behind a request of the RT
                doReset;
                TbRt_v.clear;
                TbRt_v.setPresent(3, true);
                descSet(dsc(2), x"0010", tbCmd(3, '1', 31, 2));
                descSet(dsc(11), x"0080", tbCmd(3, '1', 31, 2));

                for i in 0 to 255 loop
                    if i = 255 then
                        memWrite(16#1800# + 2 * i, x"8000" or std_logic_vector(to_unsigned(dsc(2), 16)));
                    else
                        memWrite(16#1800# + 2 * i, std_logic_vector(to_unsigned(dsc(11), 16)));
                    end if;
                    memWrite(16#1800# + 2 * i + 1, x"0000");
                end loop;

                frameAt(0, 16#1800#);
                regWrite(RegBcControl_c, x"00000001");
                bcConfig(1, 2000, 4, 18, x"00000000", x"00");
                -- Start with RT_EN = '1': refused, BC_START_REFUSED, the RT answers on. A start refused for an RT
                -- message in progress cannot be produced at the ports (verification plan, TC-BC-01)
                regWrite(RegBcCommand_c, x"00000001");
                regRead(RegBcStatus_c, Rd_v);
                check_value(Rd_v(0), '0', ERROR, "start with RT_EN = '1' refused");
                bcFlag(FBcRefused_c, "start with RT_EN = '1'");
                txMsg(0, 3, 2);
                expectReply(3, st, Resp6_c, "the RT after the refused start");

                -- A start right after a message of the RT: the RT receives 2 data words on subaddress 1 with a record;
                -- CONTROL (RT_EN = '0') and BC_COMMAND.START are issued back to back at offsets of one cycle from 20
                -- cycles before the end of the status word of the RT to 40 cycles after it. Every start is accepted, the
                -- first frame correct; the RT message is either complete (published, counted, recorded before the record
                -- of the BC) or ended by RT_EN = '0' (nothing published, RT-FT-04). Both outcomes occur, and at some
                -- offsets with the message complete the first frame start is later than the earliest of the sweep: the
                -- BC waited behind the last jobs of the RT, at most the cycles of these jobs
                setCtrl('0', 1, rec => '1');
                Full_v   := 0;
                Abort_v  := 0;
                Behind_v := 0;

                for k in Dly_v'range loop
                    regWrite(RegControl_c, x"000F033F");
                    readRx(1, Buf_v, Wc_v, Cnt0_v);
                    recIndex(Rec0_v);
                    resInit(dsc(2));
                    regWrite(RegIrqFlags_c, x"FFFFFFFF");
                    busClear;
                    Fs0_v := TbFsCnt;
                    rndData(2);
                    rxMsg(0, 1, 2);
                    tbWaitSent(0, 1 ms);
                    -- End of the status word: the reference crossing of the last data word, the response time, 18.5 us
                    -- from the mid-sync crossing to the end of the word
                    T_v       := tbSentWord(0, MsgS0_v + MsgN_v - 1).TRef + Resp6_c * Period_c + 18.5 us + k * Period_c;
                    wait for T_v - now - Period_c / 2;
                    wait until rising_edge(TbClk);
                    T2_v      := now;
                    axilite_write(AXILITE_VVCT, Axi_c, to_unsigned(RegControl_c, 16), CtrlNoRt_c, "RT_EN = '0'");
                    axilite_write(AXILITE_VVCT, Axi_c, to_unsigned(RegBcCommand_c, 16), x"00000001", "START");
                    await_completion(AXILITE_VVCT, Axi_c, 10 ms);
                    clk(2);
                    regRead(RegBcStatus_c, Rd_v);
                    check_value(Rd_v(0), '1', ERROR, "offset " & to_string(k) & ": start accepted");
                    waitFrames(1, "offset " & to_string(k));
                    Dly_v(k)  := fsTime(Fs0_v) - T2_v;
                    wait for 200 us;
                    bcStop("offset " & to_string(k), 100);
                    check_value(findTx(0, CmdFs_c, 0) >= 0 and findTx(0, tbCmd(3, '1', 31, 2), 0) >= 0, ERROR,
                                "offset " & to_string(k) & ": first frame of the BC on the bus");
                    bcResult(dsc(2), 0, 0, 0, "offset " & to_string(k) & ": first frame of the BC");
                    readRx(1, Buf_v, Wc_v, N_v);
                    recIndex(Rec_v);
                    Comp_v(k) := N_v = (Cnt0_v + 1) mod 65536;
                    if Comp_v(k) then
                        Full_v := Full_v + 1;
                        checkReceived(1, 2, N_v, "offset " & to_string(k) & ": RT message complete");
                        check_value((Rec_v - Rec0_v) mod 256, 2, ERROR,
                                    "offset " & to_string(k) & ": record of the RT and of the BC");
                        memCheck(tbLog(Rec0_v, 0), tbCmd(Addr_c, '0', 1, 2),
                                 "offset " & to_string(k) & ": record of the RT, command word");
                        memRead(tbLog(Rec0_v, 7), D16_v);
                        check_value(D16_v(15), '0', ERROR, "offset " & to_string(k) & ": record of the RT first");
                    else
                        Abort_v := Abort_v + 1;
                        check_value(N_v, Cnt0_v, ERROR, "offset " & to_string(k) & ": message ended, nothing published");
                    end if;
                    memCheck(tbLog((Rec_v + 255) mod 256, 0), tbCmd(3, '1', 31, 2),
                             "offset " & to_string(k) & ": last record that of the BC");
                end loop;

                -- The earliest first frame start of the sweep, after the start, has no wait behind the RT
                T3_v := Dly_v(Dly_v'low);

                for k in Dly_v'range loop
                    if Dly_v(k) < T3_v then
                        T3_v := Dly_v(k);
                    end if;
                end loop;

                for k in Dly_v'range loop
                    if Comp_v(k) and Dly_v(k) > T3_v then
                        Behind_v := Behind_v + 1;
                    end if;
                    check_value(Dly_v(k) - T3_v <= (MemLat_c + 26) * Period_c, ERROR,
                                "offset " & to_string(k) & ": the BC waits at most for the last jobs of the RT, " &
                                to_string((Dly_v(k) - T3_v) / Period_c) & " cycles");
                end loop;

                seqNote("start sweep: " & to_string(Full_v) & " offsets with the RT message complete, " &
                        to_string(Abort_v) & " ended by RT_EN = '0', " & to_string(Behind_v) &
                        " with the first frame start delayed behind the RT");
                check_value(Full_v > 0 and Abort_v > 0, ERROR, "start sweep: both outcomes");
                check_value(Behind_v > 0, ERROR, "start sweep: a request of the BC behind the last jobs of the RT");

                -- In the BC role a command to the RT address of the core gets no status word, also with RT_EN = '1'
                -- (bus B, which the profile does not use)
                regWrite(RegControl_c, x"000F033F");
                busClear;
                bcStart("BC role");
                waitFrames(1, "BC role");
                wait for 150 us;
                txMsg(1, 3, 2);
                expectNoReply("BC role: command to the RT address of the core");
                regWrite(RegControl_c, x"000F033F");
                txMsg(1, 3, 2);
                expectNoReply("BC role with RT_EN = '1'");
                regRead(RegBcStatus_c, Rd_v);
                check_value(Rd_v(0), '1', ERROR, "BC role: still active after RT_EN = '1'");
                -- Stop with RT_EN = '0': the RT silent until RT_EN = '1', then it answers; its record follows those of
                -- the BC
                regWrite(RegControl_c, CtrlNoRt_c);
                bcStop("stop");
                recIndex(Rec0_v);
                memRead(tbLog((Rec0_v + 255) mod 256, 7), D16_v);
                check_value(D16_v(15), '1', ERROR, "stop: the last record that of the BC");
                busClear;
                txMsg(1, 3, 2);
                expectNoReply("after the stop with RT_EN = '0'");
                regWrite(RegControl_c, x"000F033F");
                rndData(2);
                rxMsg(1, 1, 2);
                expectReply(1, st, Resp6_c, "after the stop with RT_EN = '1'");
                wait for 50 us;
                recIndex(Rec_v);
                check_value((Rec_v - Rec0_v) mod 256, 1, ERROR, "after the stop: one record of the RT");
                memCheck(tbLog(Rec0_v, 0), tbCmd(Addr_c, '0', 1, 2), "after the stop: record of the RT");
                memRead(tbLog(Rec0_v, 7), D16_v);
                check_value(D16_v(15), '0', ERROR, "after the stop: record of the RT after those of the BC");

            elsif run("test_bc_role_error") then

                -- TC-CORE-17: ErrInj_RoleFlip at the core port during a BC to RT message of 32 data words, during the
                -- latch walk of a list of 256 slots and during the fetch of slot 0; then the RT works unaffected
                doReset;
                TbRt_v.clear;
                TbRt_v.setPresent(3, true);
                descSet(dsc(0), x"0000", tbCmd(3, '0', 1, 0));
                bufSet(dsc(0), 0, 32, 70);
                descSet(dsc(1), x"0010", tbCmd(3, '1', 31, 2));
                descSet(dsc(11), x"0080", tbCmd(3, '1', 31, 2));
                slotSet(0, 0, dsc(0), true);
                slotSet(1, 0, dsc(1), true);
                frameSet(0, 0);
                regWrite(RegBcControl_c, x"00000001");
                bcConfig(1, 2000, 4, 18, x"00000000", x"00");
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                -- During the transmission: the flip 200 us after the frame start, in data word 6 or 7; the transmission
                -- ends within 20 us + txLatency + 2 cycles, nothing on either bus for 2 ms, no result written
                busClear;
                bcStart("transmission");
                waitFrames(1, "transmission");
                wait for 150 us;
                wait until rising_edge(TbClk);
                TbRoleFlip <= '1';
                T_v        := now;
                wait until rising_edge(TbClk);
                TbRoleFlip <= '0';
                wait for 2 ms;
                N_v        := TbBus_v.txnCount(0);
                check_value(N_v >= 2, ERROR, "transmission: the frame synchronization and the message");
                if N_v >= 2 then
                    check_value(TbBus_v.txnGet(0, N_v - 1).TStart < T_v, ERROR,
                                "transmission: no transmission after the role error");
                    T2_v := TbBus_v.txnGet(0, N_v - 1).TEnd - T_v;
                    check_value(T2_v <= 20 us + (TxLat_c + 2) * Period_c, ERROR,
                                "transmission: ends within 20 us + txLatency + 2 cycles of the error: " &
                                to_string(T2_v));
                end if;
                check_value(TbBus_v.txnCount(1), 0, ERROR, "transmission: nothing on bus B");
                regRead(RegBcStatus_c, Rd_v);
                check_value(Rd_v(0), '0', ERROR, "transmission: BC_STATUS.ACTIVE = '0'");
                memCheck(16 * dsc(0) + 8, ResInit_c, "transmission: no result of the aborted message");
                bcFlag(FBcRoleErr_c, "transmission: BC_ROLE_ERR");

                -- During the latch walk of a list of 256 slots without a last flag at 0x1800 (on demand without a
                -- request; at least 768 cycles): the flip 300 cycles after the start; no frame start, no BC event but the
                -- role error (no BC_LIST_END), no write of the BC
                for i in 0 to 255 loop
                    memWrite(16#1800# + 2 * i, std_logic_vector(to_unsigned(dsc(11), 16)));
                    memWrite(16#1800# + 2 * i + 1, x"0000");
                end loop;

                frameAt(0, 16#1800#);
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                bcSnap(Snap_v);
                Fs0_v      := TbFsCnt;
                regWrite(RegControl_c, CtrlNoRt_c);
                axilite_write(AXILITE_VVCT, Axi_c, to_unsigned(RegBcCommand_c, 16), x"00000001", "START");
                await_completion(AXILITE_VVCT, Axi_c, 10 ms);
                clk(300);
                TbRoleFlip <= '1';
                wait until rising_edge(TbClk);
                TbRoleFlip <= '0';
                wait for 2 ms;
                check_value(TbFsCnt, Fs0_v, ERROR, "latch walk: no frame start");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(19 downto 10), "1000000000", ERROR, "latch walk: no BC event but the role error");
                bcSnap(Snap2_v);
                check_value(Snap2_v = Snap_v, ERROR, "latch walk: no write of the BC");
                regWrite(RegIrqFlags_c, x"FFFFFFFF");

                -- During the fetch of slot 0 (reads in flight): the flip at every cycle from 8 cycles before the end of
                -- the frame synchronization message (its sync txLatency cycles after the frame start, two words of 40 H
                -- cycles; the fetch starts at its end) to 40 cycles after it; no word of the slot, no write of the BC,
                -- no BC event but the frame start and the role error
                frameSet(0, 1);

                for k in -8 to 40 loop
                    busClear;
                    Fs0_v := TbFsCnt;
                    bcStart("fetch, offset " & to_string(k));
                    -- The first frame may start before the start command has been read back
                    if TbFsCnt = Fs0_v then
                        wait until TbFsCnt > Fs0_v for 1 ms;
                    end if;
                    check_value(TbFsCnt > Fs0_v, ERROR, "fetch, offset " & to_string(k) & ": frame start");
                    T_v := fsTime(Fs0_v) + (TxLat_c + 80 * H_c + k) * Period_c;
                    check_value(T_v > now + Period_c, ERROR, "fetch, offset " & to_string(k) &
                                ": the end of the frame synchronization message still ahead");
                    if T_v > now + Period_c then
                        wait for T_v - now - Period_c / 2;
                    end if;
                    wait until rising_edge(TbClk);
                    TbRoleFlip <= '1';
                    wait until rising_edge(TbClk);
                    TbRoleFlip <= '0';
                    wait for 200 us;
                    regRead(RegBcStatus_c, Rd_v);
                    check_value(Rd_v(0), '0', ERROR, "fetch, offset " & to_string(k) & ": BC inactive");
                    check_value(TbFsCnt, Fs0_v + 1, ERROR, "fetch, offset " & to_string(k) & ": one frame start");
                    check_value(findTx(0, tbCmd(3, '1', 31, 2), 0), -1, ERROR,
                                "fetch, offset " & to_string(k) & ": no word of the slot");
                    regRead(RegIrqFlags_c, Rd_v);
                    check_value(Rd_v(19 downto 10), "1000000001", ERROR,
                                "fetch, offset " & to_string(k) & ": no BC event but the frame start and the role error");
                    regWrite(RegIrqFlags_c, x"FFFFFFFF");
                    bcSnap(Snap2_v);
                    check_value(Snap2_v = Snap_v, ERROR, "fetch, offset " & to_string(k) & ": no write of the BC");
                end loop;

                -- Afterwards RT_EN = '1': the RT answers and publishes
                regWrite(RegControl_c, x"000F033F");
                rndData(4);
                rxMsg(0, 1, 4);
                expectReply(1, st, Resp6_c, "the RT after the role errors");
                checkReceived(1, 4, 1, "the RT after the role errors");
                txMsg(1, 3, 2);
                expectReply(3, st, Resp6_c, "the RT after the role errors, transmit command");

            elsif run("test_bc_memory_errors") then

                -- TC-CORE-18: double errors through ErrInj_BitFlip in the bus profile, one at a time, the scrubber held:
                -- frame table entry, slot word 0, the host words 0 to 3 of a descriptor, transmit data words 0 and 2
                doReset;
                TbRt_v.clear;
                TbRt_v.setPresent(3, true);

                for k in 0 to 31 loop
                    TbRt_v.setWord(3, '1', 2, k, tbMsgWord(320, k));
                end loop;

                descSet(dsc(0), x"0000", tbCmd(3, '1', 31, 2));
                descSet(dsc(1), x"0000", tbCmd(3, '0', 1, 4));
                bufSet(dsc(1), 0, 4, 71);
                descSet(dsc(2), x"0000", tbCmd(3, '1', 2, 2));
                slotSet(0, 0, dsc(0), false);
                slotSet(0, 1, dsc(1), false);
                slotSet(0, 2, dsc(2), true);
                frameSet(0, 0);
                regWrite(RegBcControl_c, x"00000001");
                bcConfig(1, 2000, 4, 18, x"00000000", x"00");
                regWrite(RegControl_c, CtrlNoRt_c and not x"00000020");

                for c in 0 to 7 loop

                    -- c = 0 frame table entry, 1 slot word 0 of slot 1, 2 to 5 host word c - 2 of descriptor 0, 6 and 7
                    -- transmit data word 0 and 2 of descriptor 1
                    for k in 0 to 2 loop
                        resInit(dsc(k));
                    end loop;

                    case c is

                        when 0 =>
                            injArm(3, 5);
                            frameSet(0, 0);

                        when 1 =>
                            injArm(3, 5);
                            slotSet(0, 1, dsc(1), false);

                        when 2 to 5 =>
                            memRead(16 * dsc(0) + c - 2, W_v);
                            memWriteErr(16 * dsc(0) + c - 2, W_v, true);

                        when others =>
                            memWriteErr(bufOf(dsc(1)) + 2 * (c - 6), tbMsgWord(71, 2 * (c - 6)), true);

                    end case;

                    regRead(RegEccProtocol_c, Rd_v);
                    regWrite(RegIrqFlags_c, x"FFFFFFFF");
                    busClear;
                    bcStart("double error " & to_string(c), CtrlNoRt_c and not x"00000020");
                    waitFrames(1, "double error " & to_string(c));
                    wait for 700 us;
                    bcStop("double error " & to_string(c), 100);

                    case c is

                        when 0 =>
                            -- Frame without messages: nothing after the frame synchronization message
                            check_value(TbBus_v.rxCount(0), 2, ERROR, "frame table entry: frame without messages");

                            for k in 0 to 2 loop
                                memCheck(16 * dsc(k) + 8, ResInit_c, "frame table entry: no result " & to_string(k));
                            end loop;

                            frameSet(0, 0);

                        when 1 =>
                            -- Slot 1: its descriptor unknown, not written, no further slot of the frame
                            bcResult(dsc(0), 0, 0, 0, "slot 1: slot 0 executed");
                            memCheck(16 * dsc(1) + 8, ResInit_c, "slot 1: its descriptor not written");
                            memCheck(16 * dsc(2) + 8, ResInit_c, "slot 1: no further slot");
                            check_value(findTx(0, tbCmd(3, '0', 1, 4), 0), -1, ERROR, "slot 1: not on the bus");
                            slotSet(0, 1, dsc(1), false);

                        when 2 to 5 =>
                            -- Not sent, code 9
                            bcResult(dsc(0), 9, 0, -1, "descriptor word " & to_string(c - 2));
                            memRead(16 * dsc(0) + 8, D16_v);
                            check_value(D16_v(14), '1', ERROR, "descriptor word " & to_string(c - 2) & ": not sent");
                            check_value(findTx(0, tbCmd(3, '1', 31, 2), 0), -1, ERROR,
                                        "descriptor word " & to_string(c - 2) & ": not on the bus");
                            memWrite(16 * dsc(0) + c - 2, W_v);
                            bcResult(dsc(1), 0, 4, 0, "descriptor word " & to_string(c - 2) & ": next slot sent");

                        when others =>
                            -- Data word k of 4: k data words on the bus, code 9
                            N_v := 2 * (c - 6);
                            bcResult(dsc(1), 9, N_v, 0, "transmit data word " & to_string(N_v));
                            I_v := findTx(0, tbCmd(3, '0', 1, 4), 0);
                            K_v := 0;
                            if I_v >= 0 then

                                for i in I_v + 1 to TbBus_v.rxCount(0) - 1 loop
                                    exit when TbBus_v.rxGet(0, i).Sync = '1';
                                    K_v := K_v + 1;
                                end loop;

                            end if;
                            check_value(K_v, N_v, ERROR, "transmit data word " & to_string(N_v) &
                                        ": the transmission ends before the word");
                            memWrite(bufOf(dsc(1)) + N_v, tbMsgWord(71, N_v));

                    end case;

                    if c /= 0 then
                        regRead(RegIrqFlags_c, Rd_v);
                        Tf_v := '0';
                        if c <= 5 then
                            Tf_v := '1';
                        end if;
                        check_value(Rd_v(FBcNotSent_c), Tf_v, ERROR,
                                    "double error " & to_string(c) & ": BC_NOT_SENT");
                    end if;
                    -- Reads of the word: the latch walk and the fetch for the slot word and the control word, the
                    -- latch walk for the frame table entry, the fetch or the data read for the others
                    regRead(RegEccProtocol_c, Rd_v);
                    N_v := 1;
                    if c = 1 or c = 2 then
                        N_v := 2;
                    end if;
                    check_value(to_integer(unsigned(Rd_v(31 downto 16))), N_v, ERROR,
                                "double error " & to_string(c) & ": ECC_PROTOCOL double error count");
                    check_value(Rd_v(15 downto 0), x"0000", ERROR,
                                "double error " & to_string(c) & ": ECC_PROTOCOL no single error");
                    regRead(RegIrqFlags_c, Rd_v);
                    check_value(Rd_v(8), '1', ERROR, "double error " & to_string(c) & ": ECC_DED");
                end loop;

            elsif run("test_no_bc") then

                -- TC-CORE-19 (IncludeBc_g = false): the BC registers without effect, the RT answers on
                doReset;
                regCheck(RegCoreStatus_c, x"00000001", "CORE_STATUS.BC_INCLUDED = '0'");
                regWrite(RegBcControl_c, x"0000000F");
                bcConfig(4, 2000, 6, 16, x"FFFFFFFF", x"5A");
                regWrite(RegBcTickTimeout_c, cyc(5000));
                regWrite(RegBcTsDelay_c, cyc(100));
                regWrite(RegBcLatchTime_c, cyc(100));
                regWrite(RegBcTables_c, x"00190220");
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                busClear;
                Fs0_v := TbFsCnt;
                N_v   := TbFsNumOther;
                regWrite(RegControl_c, CtrlNoRt_c);
                regWrite(RegBcCommand_c, x"00000037");

                -- Bc_TimeTick and ErrInj_RoleFlip toggled for 5 ms
                for i in 0 to 249 loop
                    TbBcTick   <= not TbBcTick;
                    TbRoleFlip <= not TbRoleFlip;
                    wait for 20 us;
                    if i = 100 then
                        regWrite(RegBcCommand_c, x"00000004");
                    end if;
                end loop;

                TbBcTick   <= '0';
                TbRoleFlip <= '0';
                check_value(TbBus_v.rxCount(0) + TbBus_v.rxCount(1), 0, ERROR, "no word of a BC on the bus");
                check_value(TbFsCnt, Fs0_v, ERROR, "Bc_FrameSync '0'");
                check_value(TbFsNumOther, N_v, ERROR, "Bc_FrameNum '0'");
                regCheck(RegBcStatus_c, x"00000000", "BC_STATUS reads 0");
                regCheck(RegBcFrameCount_c, x"00000000", "BC_FRAME_COUNT reads 0");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(19 downto 10), "0000000000", ERROR, "no BC flag");
                -- The RT answers on
                regWrite(RegControl_c, x"000F033F");
                regWrite(RegBcCommand_c, x"00000001");
                txMsg(0, 3, 2);
                expectReply(3, st, Resp6_c, "the RT in a core without the BC");
                rndData(3);
                rxMsg(1, 1, 3);
                expectReply(1, st, Resp6_c, "the RT in a core without the BC, bus B");
                checkReceived(1, 3, 1, "the RT in a core without the BC");

            elsif run("test_bm_alone") then

                -- TC-CORE-22: the BM alone (RT_EN = '0'). The bus model plays the BC and the other terminals: every
                -- format on both buses, a message without a response, a word outside a message, line activity without a
                -- word; each record read through the memory window and checked against the words on the bus, its time
                -- tag between TIME_TAG before and after it. The filter table with its interrupt bit, the event "level",
                -- a ring across the end of the memory; the core transmits no word
                doReset;
                regWrite(RegControl_c, CtrlNoRt_c);
                regRead(RegCoreStatus_c, Rd_v);
                check_value(Rd_v(3), '1', ERROR, "CORE_STATUS.BM_INCLUDED");
                bmEnable;

                for b in 0 to 1 loop

                    -- BC to RT and RT to BC with 1, 2 and 32 data words
                    for n in 0 to 2 loop
                        N_v := 1;
                        if n = 1 then
                            N_v := 2;
                        elsif n = 2 then
                            N_v := 32;
                        end if;
                        bmOne(b, cmd(3, 0, 1, N_v), x"0000", N_v, 6 us, stat(3), 0, 0 ns, x"0000",
                              "bus " & to_string(b) & ", BC to RT, " & to_string(N_v) & " words");
                        bmOne(b, cmd(4, 1, 2, N_v), x"0000", 0, 5 us, stat(4), N_v, 0 ns, x"0000",
                              "bus " & to_string(b) & ", RT to BC, " & to_string(N_v) & " words");
                    end loop;

                    bmOne(b, cmd(6, 0, 3, 4), cmd(8, 1, 3, 4), 0, 6 us, stat(8), 4, 12 us, stat(6),
                          "bus " & to_string(b) & ", RT to RT");
                    bmOne(b, cmd(9, 1, 31, 2), x"0000", 0, 5 us, stat(9), 0, 0 ns, x"0000",
                          "bus " & to_string(b) & ", mode command without data word");
                    bmOne(b, cmd(10, 0, 31, 17), x"0000", 1, 9 us, stat(10), 0, 0 ns, x"0000",
                          "bus " & to_string(b) & ", mode command with a received data word");
                    bmOne(b, cmd(11, 1, 0, 18), x"0000", 0, 12 us, stat(11), 1, 0 ns, x"0000",
                          "bus " & to_string(b) & ", mode command with a transmitted data word");
                    bmOne(b, cmd(31, 0, 4, 3), x"0000", 3, 0 ns, x"0000", 0, 0 ns, x"0000",
                          "bus " & to_string(b) & ", broadcast BC to RTs");
                    bmOne(b, cmd(31, 0, 5, 2), cmd(12, 1, 5, 2), 0, 4 us, stat(12), 2, 0 ns, x"0000",
                          "bus " & to_string(b) & ", broadcast RT to RTs");
                    bmOne(b, cmd(31, 1, 31, 1), x"0000", 0, 0 ns, x"0000", 0, 0 ns, x"0000",
                          "bus " & to_string(b) & ", broadcast mode command without data word");
                    bmOne(b, cmd(31, 0, 31, 17), x"0000", 1, 0 ns, x"0000", 0, 0 ns, x"0000",
                          "bus " & to_string(b) & ", broadcast mode command with a data word");
                    bmOne(b, cmd(13, 0, 1, 1), x"0000", 1, 0 ns, x"0000", 0, 0 ns, x"0000",
                          "bus " & to_string(b) & ", no response", (FlNoResp1_c => '1', others => '0'));
                    -- A word outside a message
                    timeTag(Tt_v);
                    bmOutside(b, Be_v);
                    Be_v.TtLo := Tt_v;
                    bmIdle(b);
                    wait for 20 us;
                    timeTag(Be_v.TtHi);
                    bmCheck(Be_v, "bus " & to_string(b) & ", word outside a message");
                    -- Line activity without a word
                    timeTag(Tt_v);
                    bmActivity(b, 3 us, Be_v);
                    Be_v.TtLo := Tt_v;
                    bmIdle(b);
                    wait for 20 us;
                    timeTag(Be_v.TtHi);
                    bmCheck(Be_v, "bus " & to_string(b) & ", line activity without a word");
                end loop;

                -- Filter table: the record and the interrupt bit of RT 3, receive, subaddress 1 (words 12 and 140, bit
                -- 1); BM_RECORD with Irq; subaddress 2 without its record bit: no record
                regWrite(RegBmControl_c, x"00000000");
                memWrite(Filt0_c + 12, x"0002");
                memWrite(Filt0_c + 140, x"0002");
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                regWrite(RegIrqEnable_c, x"00100000");
                bmEnable(ctrl => "111");
                bmOne(0, cmd(3, 0, 1, 2), x"0000", 2, 6 us, stat(3), 0, 0 ns, x"0000", "filter: record and interrupt bit");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(FBmRecord_c), '1', ERROR, "BM_RECORD for the interrupt bit");
                check_value(TbIrq, '1', ERROR, "Irq with the enable of BM_RECORD");
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                bmMsg(1, cmd(3, 0, 2, 2), x"0000", 2, 6 us, stat(3), 0, 0 ns, x"0000", Be_v);
                bmIdle(1);
                bmNoRecord(60 us, "filter: no record bit");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(FBmRecord_c), '0', ERROR, "no BM_RECORD without a record");
                check_value(TbIrq, '0', ERROR, "no Irq without a record");
                regWrite(RegIrqEnable_c, x"00000000");

                -- Event "level" at 50 unread words: a record of 44 words, then a record of 6
                regWrite(RegBmControl_c, x"00000000");
                regWrite(RegBmIrqLevel_c, cyc(50));
                bmEnable;
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                timeTag(Tt_v);
                bmMsg(1, cmd(3, 0, 1, 32), x"0000", 32, 6 us, stat(3), 0, 0 ns, x"0000", Be_v);
                Be_v.TtLo  := Tt_v;
                bmIdle(1);
                wait for 40 us;
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(FBmLevel_c), '0', ERROR, "no BM_LEVEL at 44 unread words");
                bmOutside(1, Be2_v);
                Be2_v.TtLo := Tt_v;
                bmIdle(1);
                wait for 20 us;
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(FBmLevel_c), '1', ERROR, "BM_LEVEL at 50 unread words");
                timeTag(Be_v.TtHi);
                Be2_v.TtHi := Be_v.TtHi;
                bmCheck(Be_v, "level: record of 44 words");
                bmCheck(Be2_v, "level: record of 6 words");
                regWrite(RegIrqFlags_c, x"FFFFFFFF");

                -- A ring of 128 words from 0x1FC0: the second record crosses the end of the memory, the third the end of
                -- the ring
                regWrite(RegBmControl_c, x"00000000");
                bmEnable(16#1FC0#, 128, Filt0_c);

                for i in 0 to 3 loop
                    bmOne(i mod 2, cmd(3, 0, 1, 32), x"0000", 32, 6 us, stat(3), 0, 0 ns, x"0000",
                          "ring across the end of the memory, record " & to_string(i));
                end loop;

                regCheck(RegBmLost_c, x"00000000", "BM_LOST");
                check_value(TbBus_v.rxCount(0) + TbBus_v.rxCount(1), 0, ERROR, "no word of the core on either bus");

            elsif run("test_bm_beside_rt") then

                -- TC-CORE-23: the BM beside the RT. Messages to the core and to other terminals (the bus model) on both
                -- buses, the core at RESP_TIME = rtRespMin on bus A and 12.0 us on bus B: the core answers only its own
                -- address with its response time at the ports; the BM records every message, those of the core with the
                -- flag "own" and its response time; the RT publishes and writes its event records
                doReset;
                setCtrl('0', 1, rec => '1');

                for k in 0 to 2 loop
                    memWrite(tbBuf('1', 2, 0, k), tbMsgWord(700, k));
                    memWrite(tbBuf('1', 4, 0, k), tbMsgWord(800, k));
                end loop;

                bmEnable;

                for b in 0 to 1 loop
                    if b = 0 then
                        K_v := RespMin_c;
                    else
                        K_v := RespMax_c;
                    end if;
                    regWrite(RegRespTime_c, cyc(K_v));

                    -- Receive message to the core: published, recorded by the RT and by the BM
                    recIndex(Rec0_v);
                    timeTag(Tt_v);
                    I_v       := tbRxCount(b);
                    bmMsg(b, tbCmd(Addr_c, '0', 1, 2), x"0000", 2, 0 ns, x"0000", 0, 0 ns, x"0000", Be_v);
                    Be_v.TtLo := Tt_v;
                    bmIdle(b);
                    tbWaitRx(b, I_v, 1, 40 us, Ok_v);
                    check_value(Ok_v, ERROR, "bus " & to_string(b) & ": status word of the core");
                    bmOwnStatus(Be_v, 1, I_v, TbBus_v.sentGet(b, bmIdx(b) - 1).TRef, K_v,
                                "bus " & to_string(b) & ", receive to the core");
                    check_value(Be_v.St1, st, ERROR, "bus " & to_string(b) & ": status word of the core");
                    wait for 30 us;
                    timeTag(Be_v.TtHi);
                    bmCheck(Be_v, "bus " & to_string(b) & ", receive to the core");
                    readRx(1, Buf_v, Wc_v, N_v);
                    check_value(Wc_v, 2, ERROR, "bus " & to_string(b) & ": word count published");

                    for i in 0 to 1 loop
                        memCheck(tbBuf('0', 1, Buf_v, i), Be_v.Data(i), "bus " & to_string(b) & ": published data");
                    end loop;

                    recIndex(Rec_v);
                    check_value((Rec_v - Rec0_v) mod 256, 1, ERROR, "bus " & to_string(b) & ": event record of the RT");

                    -- Transmit message of the core: its data words in the record
                    timeTag(Tt_v);
                    I_v       := tbRxCount(b);
                    bmMsg(b, tbCmd(Addr_c, '1', 2, 3), x"0000", 0, 0 ns, x"0000", 0, 0 ns, x"0000", Be_v);
                    Be_v.TtLo := Tt_v;
                    bmIdle(b);
                    tbWaitRx(b, I_v, 4, 120 us, Ok_v);
                    check_value(Ok_v, ERROR, "bus " & to_string(b) & ": status and data words of the core");
                    bmOwnStatus(Be_v, 1, I_v, TbBus_v.sentGet(b, bmIdx(b) - 1).TRef, K_v,
                                "bus " & to_string(b) & ", transmit of the core");

                    for i in 0 to 2 loop
                        Be_v.Data(i) := TbBus_v.rxGet(b, I_v + 1 + i).Data;
                        check_value(Be_v.Data(i), tbMsgWord(700, i), ERROR,
                                    "bus " & to_string(b) & ": transmitted word " & to_string(i));
                    end loop;

                    Be_v.N := 3;
                    wait for 30 us;
                    timeTag(Be_v.TtHi);
                    bmCheck(Be_v, "bus " & to_string(b) & ", transmit of the core");

                    -- RT to RT, the core receiving from RT 8 (the bus model)
                    timeTag(Tt_v);
                    I_v       := tbRxCount(b);
                    bmMsg(b, tbCmd(Addr_c, '0', 3, 2), cmd(8, 1, 3, 2), 0, 6 us, stat(8), 2, 0 ns, x"0000", Be_v);
                    Be_v.TtLo := Tt_v;
                    bmIdle(b);
                    tbWaitRx(b, I_v, 1, 40 us, Ok_v);
                    check_value(Ok_v, ERROR, "bus " & to_string(b) & ": status word of the receiving core");
                    bmOwnStatus(Be_v, 2, I_v, TbBus_v.sentGet(b, bmIdx(b) - 1).TRef, K_v,
                                "bus " & to_string(b) & ", RT to RT to the core");
                    wait for 30 us;
                    timeTag(Be_v.TtHi);
                    bmCheck(Be_v, "bus " & to_string(b) & ", RT to RT to the core");

                    -- RT to RT, the core transmitting to RT 8, whose status word follows 6 us after the last data word
                    timeTag(Tt_v);
                    I_v       := tbRxCount(b);
                    bmMsg(b, cmd(8, 0, 4, 2), tbCmd(Addr_c, '1', 4, 2), 0, 0 ns, x"0000", 0, 0 ns, x"0000", Be_v);
                    Be_v.TtLo := Tt_v;
                    bmIdle(b);
                    tbWaitRx(b, I_v, 3, 80 us, Ok_v);
                    check_value(Ok_v, ERROR, "bus " & to_string(b) & ": status and data words of the transmitting core");
                    bmOwnStatus(Be_v, 1, I_v, TbBus_v.sentGet(b, bmIdx(b) - 1).TRef, K_v,
                                "bus " & to_string(b) & ", RT to RT from the core");

                    for i in 0 to 1 loop
                        Be_v.Data(i) := TbBus_v.rxGet(b, I_v + 1 + i).Data;
                    end loop;

                    Be_v.N      := 2;
                    T_v         := TbBus_v.rxGet(b, I_v + 2).TRef + Echo_c;
                    K_v         := bmIdx(b);
                    bmWord(b, '1', stat(8), 0 ns, T_v + 6 us - 1.5 us);
                    bmIdle(b);
                    Be_v.St2    := stat(8);
                    Be_v.Rt2Idx := -2;
                    Be_v.Rt2Cyc := (TbBus_v.sentGet(b,
                                                    K_v).TMidSync - T_v) / Period_c;
                    wait for 30 us;
                    timeTag(Be_v.TtHi);
                    bmCheck(Be_v, "bus " & to_string(b) & ", RT to RT from the core");
                    if b = 0 then
                        K_v := RespMin_c;
                    else
                        K_v := RespMax_c;
                    end if;

                    -- Mode code 2 to the core
                    timeTag(Tt_v);
                    I_v       := tbRxCount(b);
                    bmMsg(b, tbCmd(Addr_c, '1', 31, 2), x"0000", 0, 0 ns, x"0000", 0, 0 ns, x"0000", Be_v);
                    Be_v.TtLo := Tt_v;
                    bmIdle(b);
                    tbWaitRx(b, I_v, 1, 40 us, Ok_v);
                    check_value(Ok_v, ERROR, "bus " & to_string(b) & ": status word of the core to mode code 2");
                    bmOwnStatus(Be_v, 1, I_v, TbBus_v.sentGet(b, bmIdx(b) - 1).TRef, K_v,
                                "bus " & to_string(b) & ", mode code 2 to the core");
                    wait for 30 us;
                    timeTag(Be_v.TtHi);
                    bmCheck(Be_v, "bus " & to_string(b) & ", mode code 2 to the core");

                    -- Broadcast receive and a message to RT 6: the core silent, the BM records them
                    I_v := tbRxCount(b);
                    bmOne(b, cmd(31, 0, 1, 2), x"0000", 2, 0 ns, x"0000", 0, 0 ns, x"0000",
                          "bus " & to_string(b) & ", broadcast receive");
                    bmOne(b, cmd(6, 0, 1, 1), x"0000", 1, 6 us, stat(6), 0, 0 ns, x"0000",
                          "bus " & to_string(b) & ", message to RT 6");
                    check_value(tbRxCount(b), I_v, ERROR, "bus " & to_string(b) & ": the core silent");

                    -- A command to the core on the other bus in the response window of a message to RT 6: the message
                    -- superseded; the core answers on the other bus
                    T0_v                       := now + 30 us;
                    bmMsg(b, cmd(6, 1, 1, 2), x"0000", 0, 10 us, stat(6), 2, 0 ns, x"0000", Be_v, T0_v);
                    Be_v.Flags(FlSuperseded_c) := '1';
                    I_v                        := tbRxCount(1 - b);
                    K_v                        := bmIdx(1 - b);
                    bmMsg(1 - b, tbCmd(Addr_c, '1', 31, 2), x"0000", 0, 0 ns, x"0000", 0, 0 ns, x"0000", Be2_v,
                          T0_v + 22 us);
                    bmIdle(b);
                    bmIdle(1 - b);
                    tbWaitRx(1 - b, I_v, 1, 40 us, Ok_v);
                    check_value(Ok_v, ERROR, "bus " & to_string(1 - b) & ": status word of the superseding message");
                    if b = 0 then
                        N_v := RespMin_c;
                    else
                        N_v := RespMax_c;
                    end if;
                    bmOwnStatus(Be2_v, 1, I_v, TbBus_v.sentGet(1 - b, K_v).TRef, N_v,
                                "bus " & to_string(1 - b) & ", superseding command to the core");
                    wait for 60 us;
                    bmPair(Be_v, Be2_v, "superseded on bus " & to_string(b));
                end loop;

            elsif run("test_bm_load") then

                -- TC-CORE-24: messages back to back on both buses in turn (p_bc), while the host reads the ring and runs
                -- the receive sequence of TC-CORE-08 with pauses: every message recorded, the sequence numbers without a
                -- gap, BM_LOST 0, the response time of the core at rtRespMin. Then the host stops reading: the records
                -- that do not fit are lost, counted and show as a gap of the sequence numbers; LOST_CLR
                doReset;
                regWrite(RegRespTime_c, cyc(RespMin_c));

                for k in 0 to 31 loop
                    memWrite(tbBuf('1', 2, 0, k), tbMsgWord(1500, k));
                end loop;

                -- Only message records: no records of words outside a message or of line activity
                bmEnable(ctrl => "000");
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                TbBcSa   <= 2;
                TbBcMsgs <= 24;
                TbBcMode <= TbBcLoad;
                K_v      := 0;
                Reads_v  := 0;
                Again_v  := 0;
                T0_v     := now;

                while K_v < 24 and now - T0_v < 40 ms loop
                    -- A record when there is one
                    regRead(RegBmWriteIndex_c, Rd_v);
                    if (to_integer(unsigned(Rd_v(12 downto 0))) - BmRd_v) mod BmSize_v > 0 then
                        bmRead(Bw_v, Bl_v, "load");
                        if Bl_v > 0 then
                            bmLoadMatch(Bw_v, K_v + 1, "load");
                            bmConsume(Bl_v);
                        end if;
                        K_v := K_v + 1;
                    end if;
                    -- The receive sequence of TC-CORE-08 on subaddress 2, with a pause
                    memRead(tbDesc('0', 2, 2), D16_v);
                    C1_v  := to_integer(unsigned(D16_v));
                    memRead(tbDesc('0', 2, 1), D16_v);
                    Buf_v := to_integer(unsigned(D16_v(0 downto 0)));
                    Wc_v  := to_integer(unsigned(D16_v(6 downto 1)));

                    for i in 0 to Wc_v - 1 loop
                        memRead(tbBuf('0', 2, Buf_v, i), Data_v(i));
                    end loop;

                    memRead(tbDesc('0', 2, 2), D16_v);
                    C2_v := to_integer(unsigned(D16_v));
                    if C1_v = C2_v and C1_v > 0 then
                        Reads_v := Reads_v + 1;
                        M_v     := to_integer(unsigned(Data_v(0)(15 downto 5)));

                        for i in 0 to Wc_v - 1 loop
                            check_value(Data_v(i), tbMsgWord(M_v, i), ERROR, "receive sequence: word " & to_string(i));
                        end loop;

                    elsif C1_v /= C2_v then
                        Again_v := Again_v + 1;
                    end if;
                    rnd(0, 30, N_v);
                    wait for N_v * 1 us;
                end loop;

                check_value(K_v, 24, ERROR, "load: a record of every message");
                wait until TbBcDone for 10 ms;
                TbBcMode <= TbBcOff;
                seqNote("load: " & to_string(Reads_v) & " complete receive sequences, " & to_string(Again_v) &
                        " repeated");
                check_value(Reads_v > 0, ERROR, "load: complete receive sequences");
                regCheck(RegBmLost_c, x"00000000", "load: BM_LOST 0");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(FBmOverflow_c), '0', ERROR, "load: no BM_OVERFLOW");

                -- The response time of the core at the ports: every status word of the core from the word before it
                for b in 0 to 1 loop

                    for i in 0 to TbBus_v.rxCount(b) - 1 loop
                        L_v := TbBus_v.rxGet(b, i);
                        if L_v.Sync = '1' then
                            T_v := L_v.TMidSync - lastSentRef(L_v.TStart);
                            check_value(T_v >= (RespMin_c - 1) * Period_c and T_v <= (RespMin_c + 1) * Period_c, ERROR,
                                        "load: response time of the core " & to_string(T_v) & " on bus " &
                                        to_string(b));
                        end if;
                    end loop;

                end loop;

                -- The host stops reading: 36 messages, 29 records of 44 words fit, 7 are lost
                wait until TbBcDone = false for 1 ms;
                busClear;
                regWrite(RegIrqEnable_c, x"00200000");
                TbBcMsgs <= 36;
                TbBcMode <= TbBcLoad;
                wait until TbBcDone for 60 ms;
                check_value(TbBcDone, ERROR, "overflow: messages sent");
                TbBcMode <= TbBcOff;
                wait for 100 us;
                regCheck(RegBmLost_c, x"00000007", "overflow: BM_LOST counts the 7 records that did not fit");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(FBmOverflow_c), '1', ERROR, "overflow: BM_OVERFLOW");
                check_value(TbIrq, '1', ERROR, "overflow: Irq with the enable of BM_OVERFLOW");

                for j in 0 to 28 loop
                    bmRead(Bw_v, Bl_v, "overflow");
                    if Bl_v > 0 then
                        bmLoadMatch(Bw_v, j + 1, "overflow");
                        bmConsume(Bl_v);
                    end if;
                end loop;

                bmNoRecord(10 us, "overflow: 29 records");
                -- The lost records took their sequence numbers: the next record shows the gap of 7
                BmSeq_v  := BmSeq_v + 7;
                wait until TbBcDone = false for 1 ms;
                busClear;
                TbBcMsgs <= 1;
                TbBcMode <= TbBcLoad;
                wait until TbBcDone for 5 ms;
                TbBcMode <= TbBcOff;
                bmRead(Bw_v, Bl_v, "after the overflow");
                if Bl_v > 0 then
                    bmLoadMatch(Bw_v, 1, "after the overflow (sequence number with the gap of 7)");
                    bmConsume(Bl_v);
                end if;
                regWrite(RegBmCommand_c, x"00000001");
                regCheck(RegBmLost_c, x"00000000", "BM_COMMAND.LOST_CLR clears BM_LOST");
                regWrite(RegIrqEnable_c, x"00000000");

            elsif run("test_bm_bc_exclusion") then

                -- TC-CORE-25: the BM and the BC in one core, RT_EN = '0'. With the BM active the start of the BC is
                -- refused; the core as a backup BC; BM_CONTROL.EN set while the BC runs leaves the BM inactive; after a
                -- stop and after a role error the BM becomes active and records
                doReset;
                TbRt_v.clear;
                TbRt_v.setPresent(3, true);
                -- Profile: one frame of 2000 us with the mode code 2 to RT 3; the ring beside it
                descSet(dsc(2), x"0010", tbCmd(3, '1', 31, 2));
                slotSet(0, 0, dsc(2), true);
                frameSet(0, 0);
                regWrite(RegBcControl_c, x"00000001");
                bcConfig(1, 2000, 4, 18, x"00000000", x"00");
                regWrite(RegControl_c, CtrlNoRt_c);
                bmEnable(16#1C00#, 1024, 16#1B00#);
                regWrite(RegIrqFlags_c, x"FFFFFFFF");

                -- Start with the BM active: refused, no word of a BC, the BM active
                regWrite(RegBcCommand_c, x"00000001");
                regRead(RegBcStatus_c, Rd_v);
                check_value(Rd_v(0), '0', ERROR, "start with the BM active refused");
                bcFlag(FBcRefused_c, "start with the BM active");
                regRead(RegBmStatus_c, Rd_v);
                check_value(Rd_v(0), '1', ERROR, "the BM active after the refused start");
                wait for 100 us;
                check_value(TbBus_v.rxCount(0) + TbBus_v.rxCount(1), 0, ERROR, "no word of a BC on the bus");

                -- The core as a backup BC: the BM records the bus model as the BC
                bmOne(0, cmd(3, 1, 31, 2), x"0000", 0, 6 us, stat(3), 0, 0 ns, x"0000", "the BM records the BC");
                -- Take-over: BM_CONTROL.EN cleared, the BC starts and sends its profile
                regWrite(RegBmControl_c, x"0000000C");
                regRead(RegBmStatus_c, Rd_v);
                check_value(Rd_v(0), '0', ERROR, "the BM inactive after BM_CONTROL.EN cleared");
                busClear;
                bcStart("the backup BC");
                waitFrames(2, "the backup BC");
                check_value(findTx(0, tbCmd(3, '1', 31, 2), 0) >= 0, ERROR, "the backup BC sends its profile");

                -- BM_CONTROL.EN set while the BC runs: the BM stays inactive, no write into the ring, no BM flag
                for k in 0 to 63 loop
                    memRead(16#1C00# + k, Snap_v(k));
                end loop;

                regRead(RegBmWriteIndex_c, Rd2_v);
                regWrite(RegBmReadIndex_c, cyc(0));
                regWrite(RegBmControl_c, x"0000000D");
                waitFrames(2, "the BC with BM_CONTROL.EN set");
                regRead(RegBmStatus_c, Rd_v);
                check_value(Rd_v(0), '0', ERROR, "the BM inactive while the BC is active");
                regCheck(RegBmWriteIndex_c, Rd2_v, "BM_WRITE_INDEX unchanged while the BC is active");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(22 downto 20), "000", ERROR, "no BM flag while the BC is active");

                for k in 0 to 63 loop
                    memCheck(16#1C00# + k, Snap_v(k), "ring unchanged while the BC is active");
                end loop;

                -- Stop: the BM active with the write index and the sequence number at 0, and recording
                bcStop("stop with BM_CONTROL.EN set");
                regRead(RegBmStatus_c, Rd_v);
                check_value(Rd_v(0), '1', ERROR, "the BM active after the stop of the BC");
                check_value(Rd_v(31 downto 16), x"0000", ERROR, "BM_STATUS.SEQ 0 after the stop of the BC");
                regCheck(RegBmWriteIndex_c, x"00000000", "BM_WRITE_INDEX 0 after the stop of the BC");
                BmRd_v  := 0;
                BmSeq_v := 0;
                bmOne(1, cmd(4, 0, 1, 2), x"0000", 2, 6 us, stat(4), 0, 0 ns, x"0000", "the BM after the stop of the BC");

                -- The same after a role error
                regWrite(RegBmControl_c, x"0000000C");
                bcStart("the BC before the role error");
                regWrite(RegBmReadIndex_c, cyc(0));
                regWrite(RegBmControl_c, x"0000000D");
                waitFrames(1, "the BC before the role error");
                wait until rising_edge(TbClk);
                TbRoleFlip <= '1';
                wait until rising_edge(TbClk);
                TbRoleFlip <= '0';
                wait for 100 us;
                regRead(RegBcStatus_c, Rd_v);
                check_value(Rd_v(0), '0', ERROR, "the BC inactive after the role error");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(FBcRoleErr_c), '1', ERROR, "BC_ROLE_ERR");
                regRead(RegBmStatus_c, Rd_v);
                check_value(Rd_v(0), '1', ERROR, "the BM active after the role error");
                -- The BM is active from the cycle of the role error and records what remains of the aborted
                -- transmission of the BC; the host takes up the ring from the write index
                BmSeq_v := to_integer(unsigned(Rd_v(31 downto 16)));
                regRead(RegBmWriteIndex_c, Rd_v);
                BmRd_v  := to_integer(unsigned(Rd_v(12 downto 0)));
                regWrite(RegBmReadIndex_c, cyc(BmRd_v));
                bmOne(0, cmd(4, 0, 1, 2), x"0000", 2, 6 us, stat(4), 0, 0 ns, x"0000", "the BM after the role error");

            elsif run("test_bm_memory_errors") then

                -- TC-CORE-26: errors in the words that the BM reads and in its message buffers. The scrubber held, so
                -- that the injected errors stay
                doReset;
                regWrite(RegControl_c, x"000F031F");
                -- Filter table: RT 6 and RT 7, receive, subaddress 1 (words 24 and 28, bit 1), the first with a double,
                -- the second with a single error
                memWriteErr(Filt0_c + 24, x"0002", true);
                memWriteErr(Filt0_c + 28, x"0002", false);
                bmEnable(ctrl => "111");
                regRead(RegEccProtocol_c, Rd_v);
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                regWrite(RegBit_c, x"000000FF");

                -- Double error: the bit taken as '1', the record with the flag "filter error", counted, ECC_DED, BIT word
                -- bit 4 and the terminal flag of the next status word of the core
                bmOne(0, cmd(6, 0, 1, 2), x"0000", 2, 6 us, stat(6), 0, 0 ns, x"0000", "filter word with a double error",
                      (FlFilterErr_c => '1', others => '0'));
                regCheck(RegEccProtocol_c, x"00010000", "ECC_PROTOCOL: the double error of the filter read");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(8), '1', ERROR, "ECC_DED of the filter read");
                regRead(RegBit_c, Rd_v);
                check_value(Rd_v(4), '1', ERROR, "BIT word bit 4 after the double error of the filter read");
                -- (mode code 1: a new status word; mode code 2 would send the status word of the message before)
                mcMsg(0, 1);
                expectReply(1, st(tf => '1'), 0, "terminal flag after the double error of the filter read");

                -- Single error: corrected, the record without a flag of its own, counted
                regRead(RegEccProtocol_c, Rd_v);
                bmOne(1, cmd(7, 0, 1, 2), x"0000", 2, 6 us, stat(7), 0, 0 ns, x"0000", "filter word with a single error");
                regCheck(RegEccProtocol_c, x"00000001", "ECC_PROTOCOL: the single error of the filter read");

                -- Message buffers: a single error in data bit 0 of the first word written into the buffer (data word 0
                -- of the RT): the record correct; a double error in data bits 0 and 1: the word as read and the flag
                -- "buffer error"; a double error in a word record: bit 6 of its word 0
                regWrite(RegBmControl_c, x"00000000");
                bmEnable;

                for b in 0 to 1 loop

                    for e in 1 to 2 loop
                        timeTag(Tt_v);
                        bmMsg(b, cmd(6, 1, 2, 3), x"0000", 0, 8 us, stat(6), 3, 0 ns, x"0000", Be_v);
                        Be_v.TtLo := Tt_v;
                        T0_v      := now;

                        while TbBus_v.sentCount(b) <= Be_v.Rt1Idx and now - T0_v < 1 ms loop
                            wait until rising_edge(TbClk);
                        end loop;

                        if e = 1 then
                            bmInj(b, 3, 3);
                        else
                            bmInj(b, 3, 5);
                            Be_v.Data(0)           := Be_v.Data(0) xor x"0003";
                            Be_v.Flags(FlBufErr_c) := '1';
                        end if;
                        bmIdle(b);
                        wait for 40 us;
                        timeTag(Be_v.TtHi);
                        bmCheck(Be_v, "bus " & to_string(b) & ", " & to_string(e) & " bit error in the message buffer");
                    end loop;

                    -- Double error in a word record
                    I_v  := bmIdx(b);
                    bmOutside(b, Be_v);
                    T0_v := now;

                    while TbBus_v.sentCount(b) <= I_v and now - T0_v < 1 ms loop
                        wait until rising_edge(TbClk);
                    end loop;

                    bmInj(b, 3, 5);
                    bmIdle(b);
                    bmRead(Bw_v, Bl_v, "bus " & to_string(b) & ", double error in a word record");
                    if Bl_v > 0 then
                        check_value(Bw_v(0)(15 downto 14), "01", ERROR, "bus " & to_string(b) & ": a word record");
                        check_value(Bw_v(0)(6), '1', ERROR, "bus " & to_string(b) & ": buffer error in word 0, bit 6");
                        BmSeq_v := BmSeq_v + 1;
                        bmConsume(Bl_v);
                    end if;
                end loop;

            elsif run("test_no_bm") then

                -- TC-CORE-27 (IncludeBm_g = false): the BM registers without effect; with the BC, BM_CONTROL.EN refuses
                -- no start
                doReset;
                regRead(RegCoreStatus_c, Rd_v);
                check_value(Rd_v(3), '0', ERROR, "CORE_STATUS.BM_INCLUDED = '0'");

                for k in 0 to 63 loop
                    memRead(Ring0_c + k, Snap_v(k));
                    memRead(Filt0_c + k, Snap2_v(k));
                end loop;

                regWrite(RegBmRingBase_c, cyc(Ring0_c));
                regWrite(RegBmRingSize_c, cyc(64));
                regWrite(RegBmFilterBase_c, cyc(Filt0_c));
                regWrite(RegBmTimeout_c, cyc(Tout18_c));
                regWrite(RegBmReadIndex_c, cyc(0));
                regWrite(RegBmIrqLevel_c, cyc(1));
                regWrite(RegBmControl_c, x"0000000F");
                regWrite(RegBmCommand_c, x"00000001");
                regWrite(RegIrqFlags_c, x"FFFFFFFF");

                for b in 0 to 1 loop
                    TbBmErrFlip  <= (others => '1');
                    TbBmErrValid <= "11";
                    bmMsg(b, cmd(3, 0, 1, 2), x"0000", 2, 6 us, stat(3), 0, 0 ns, x"0000", Be_v);
                    bmOutside(b, Be_v);
                    bmPulse(b, 40 us, 3 us);
                    bmIdle(b);
                    TbBmErrValid <= "00";
                    TbBmErrFlip  <= (others => '0');
                    rndData(2);
                    rxMsg(b, 1, 2);
                    expectReply(1, st, Resp6_c, "bus " & to_string(b) & ": the RT in a core without the BM");
                end loop;

                wait for 50 us;
                regCheck(RegBmStatus_c, x"00000000", "BM_STATUS reads 0");
                regCheck(RegBmWriteIndex_c, x"00000000", "BM_WRITE_INDEX reads 0");
                regCheck(RegBmLost_c, x"00000000", "BM_LOST reads 0");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(22 downto 20), "000", ERROR, "no BM flag");

                for k in 0 to 63 loop
                    memCheck(Ring0_c + k, Snap_v(k), "ring region unchanged");
                    memCheck(Filt0_c + k, Snap2_v(k), "filter table region unchanged");
                end loop;

                if IncludeBc_g then
                    TbRt_v.clear;
                    TbRt_v.setPresent(3, true);
                    descSet(dsc(2), x"0010", tbCmd(3, '1', 31, 2));
                    slotSet(0, 0, dsc(2), true);
                    frameSet(0, 0);
                    regWrite(RegBcControl_c, x"00000001");
                    bcConfig(1, 2000, 4, 18, x"00000000", x"00");
                    busClear;
                    bcStart("start with BM_CONTROL.EN = '1' in a core without the BM");
                    waitFrames(1, "the BC in a core without the BM");
                    wait for 200 us;
                    check_value(findTx(0, tbCmd(3, '1', 31, 2), 0) >= 0, ERROR, "the BC sends its profile");
                    bcStop("the BC in a core without the BM");
                end if;

            elsif run("test_dbt_distribution") then

                -- TC-CORE-30: DB-1 in the RT role at its reset placement, the protocol model as the BC
                doReset;
                regRead(RegCoreStatus_c, Rd_v);
                check_value(Rd_v(4), '1', ERROR, "CORE_STATUS.DBT_INCLUDED = '1'");
                regWrite(RegIrqEnable_c, x"0F800000");
                dbtEnable;

                -- Mode 0 blocks of 2, 65 and 1024 bytes with QoS 1, mode 1 blocks of 65 bytes with QoS 0 and of 2048
                -- bytes with QoS 1, each delivered into the ring with the event DBT_BLOCK and Irq
                for c in 0 to 4 loop
                    dbtFill(3000 + c);

                    case c is

                        when 0 =>
                            dbtDistribute(2, '1', '0', TbSaData0_c, "mode 0, 2 bytes");

                        when 1 =>
                            dbtDistribute(65, '1', '0', TbSaData0_c, "mode 0, 65 bytes");

                        when 2 =>
                            dbtDistribute(1024, '1', '0', TbSaData0_c, "mode 0, 1024 bytes");

                        when 3 =>
                            dbtDistribute(65, '0', '1', 26, "mode 1, 65 bytes");

                        when others =>
                            -- A record of 1028 words: the ring of the whole reserved region (1536 words at 0x0200),
                            -- placed with DB-1 inactive
                            regWrite(RegDbtControl_c, x"00001A00");
                            wait for 10 us;
                            dbtEnable(26, DbRing0_c, 1536);
                            dbtDistribute(2048, '1', '1', 26, "mode 1, 2048 bytes");

                    end case;

                    regRead(RegIrqFlags_c, Rd_v);
                    check_value(Rd_v(FDbtBlock_c), '1', ERROR, "block " & to_string(c) & ": DBT_BLOCK");
                    check_value(TbIrq, '1', ERROR, "block " & to_string(c) & ": Irq");
                    regWrite(RegIrqFlags_c, x"0F800000");
                    check_value(TbIrq, '0', ERROR, "block " & to_string(c) & ": Irq after the clear");
                end loop;

                -- A block of QoS 1 with a missing segment: length error, the DTC with the error flag
                dbtFill(3010);
                DbDbc_v := tbNextCount(DbDbc_v);
                DbDtd_v := dbtPw(130, '1', '0', TbSaData0_c, DbDbc_v);
                busClear;
                dbtFrame;
                tbBcReceive(0, Addr_c, TbSaData0_c, DbBlk_v(0 to 31), 32, DbGap_c, Ok_v, DbSt_v);
                tbBcReceive(0, Addr_c, TbSaData0_c + 2, DbBlk_v(64 to 95), 1, DbGap_c, Ok_v, DbSt_v);
                tbSendDtd(0, Addr_c, DbDtd_v, DbGap_c, Ok_v);
                dbtFrame;
                wait for 2 ms;
                regRead(RegDbtStatus_c, Rd_v);
                check_value(Rd_v(4 downto 2), "011", ERROR, "missing segment: DBT_STATUS.DIST_RESULT length error");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(FDbtLength_c), '1', ERROR, "missing segment: DBT_LENGTH_ERROR");
                dbtFrame;
                tbReadDtc(0, Addr_c, DbGap_c, Ok_v, DbPw_v);
                dbtCheckPw(DbPw_v, tbDtcOf(DbDtd_v, '1', '0'), "missing segment: DTC");
                regCheck(RegDbtWriteIndex_c, cyc(DbRd_v), "missing segment: no record");
                -- A DTD with the reset flag: DTC with the reset flag, DBT_RESET
                DbDtd_v       := TbPwZero_c;
                DbDtd_v.Reset := '1';
                DbDtd_v.Sa    := TbSaData0_c;
                busClear;
                dbtFrame;
                tbSendDtd(0, Addr_c, DbDtd_v, DbGap_c, Ok_v);
                dbtFrame;
                wait for 1 ms;
                regRead(RegDbtStatus_c, Rd_v);
                check_value(Rd_v(4 downto 2), "111", ERROR, "reset flag: DBT_STATUS.DIST_RESULT reset");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(FDbtReset_c), '1', ERROR, "reset flag: DBT_RESET");
                dbtFrame;
                tbReadDtc(0, Addr_c, DbGap_c, Ok_v, DbPw_v);
                dbtCheckPw(DbPw_v, tbDtcOf(DbDtd_v, '0', '1'), "reset flag: DTC");
                DbDbc_v       := 0;
                regWrite(RegIrqFlags_c, x"0F800000");

                -- A ring of 68 words across the end of the memory (the transmit buffers of SA 31 and the descriptor of
                -- SA 0, unused): records across the end of the memory and of the ring; a record that does not fit:
                -- refused, DBT_OVERFLOW, DBT_LOST, cleared by DBT_COMMAND.CLR
                regWrite(RegDbtControl_c, x"00001A00");
                wait for 10 us;
                dbtEnable(26, 16#1FC0#, 68);

                for c in 0 to 2 loop
                    dbtFill(3020 + c);
                    dbtDistribute(65, '1', '0', TbSaData0_c, "ring across the end of the memory, block " & to_string(c));
                end loop;

                dbtFill(3023);
                dbtDistribute(65, '1', '0', TbSaData0_c, "ring of 68 words, a record left unread", read => false);
                regWrite(RegIrqFlags_c, x"0F800000");
                dbtFill(3024);
                dbtDistribute(65, '1', '0', TbSaData0_c, "ring of 68 words full", expRes => 4);
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(FDbtOverflow_c), '1', ERROR, "ring full: DBT_OVERFLOW");
                regCheck(RegDbtLost_c, x"00000001", "ring full: DBT_LOST");
                regWrite(RegDbtCommand_c, x"00000002");
                regCheck(RegDbtLost_c, x"00000000", "DBT_LOST cleared by DBT_COMMAND.CLR");

            elsif run("test_dbt_acquisition") then

                -- TC-CORE-31: blocks submitted by the host and acquired by the protocol model
                doReset;
                regWrite(RegIrqEnable_c, x"0F800000");
                dbtEnable;
                dbtAcqStart("start");
                dbtFill(3100);
                dbtAcquire(65, '0', '0', TbSaData0_c, "mode 0, 65 bytes, QoS 0");
                dbtFill(3101);
                dbtAcquire(1024, '1', '0', TbSaData0_c, "mode 0, 1024 bytes, QoS 1");
                dbtFill(3102);
                dbtAcquire(2048, '1', '1', 26, "mode 1, 2048 bytes, QoS 1");
                -- A submit while a transfer is outstanding: refused
                dbtFill(3103);

                for i in 0 to 31 loop
                    memWrite(DbAcq_v + i, DbBlk_v(i));
                end loop;

                regWrite(RegDbtAcqSubmit_c, cyc(64));
                wait for 1 ms;
                regWrite(RegDbtAcqSubmit_c, cyc(64));
                regRead(RegDbtStatus_c, Rd_v);
                check_value(Rd_v(14), '1', ERROR, "submit while outstanding: DBT_STATUS.REFUSED");
                regWrite(RegDbtCommand_c, x"00000002");
                regRead(RegDbtStatus_c, Rd_v);
                check_value(Rd_v(14), '0', ERROR, "DBT_STATUS.REFUSED cleared by DBT_COMMAND.CLR");
                -- DBT_COMMAND.ACQ_RESET: the transfer ended, the reset request in the ATR, granted again
                regWrite(RegDbtCommand_c, x"00000001");
                wait for 200 us;
                regRead(RegDbtStatus_c, Rd_v);
                check_value(Rd_v(6 downto 5), "00", ERROR, "DBT_COMMAND.ACQ_RESET: reset outstanding");
                dbtAcqStart("after DBT_COMMAND.ACQ_RESET");
                -- Mode code 8: the RT reset of DB-1, the DTC with the reset flag
                busClear;
                tbBcResetRt(0, Addr_c, DbGap_c, Ok_v);
                check_value(Ok_v, ERROR, "mode code 8 answered");
                wait for 200 us;
                regRead(RegDbtStatus_c, Rd_v);
                check_value(Rd_v(6 downto 5), "00", ERROR, "mode code 8: reset outstanding");
                dbtFrame;
                tbReadDtc(0, Addr_c, DbGap_c, Ok_v, DbPw_v);
                dbtCheckPw(DbPw_v, tbDtcAfterRtReset, "mode code 8: DTC");
                dbtAcqStart("after mode code 8");

            elsif run("test_dbt_beside_bm") then

                -- TC-CORE-32: the BM and DB-1 active at 20 MHz; the ring of DB-1 in the transmit buffers of SA 0 to 10
                doReset;
                bmEnable(ctrl => "000");
                dbtEnable(26, 16#1800#, 704);
                regRead(RegBmStatus_c, Rd_v);
                Cnt0_v := to_integer(unsigned(Rd_v(31 downto 16)));
                dbtFill(3200);
                dbtDistribute(1024, '1', '1', 26, "mode 1 beside the BM");
                dbtBmDrain(1024, "mode 1 beside the BM: records of the BM");
                dbtFill(3201);
                dbtDistribute(1024, '1', '0', TbSaData0_c, "mode 0 beside the BM");
                dbtBmDrain(1024, "mode 0 beside the BM: records of the BM");
                regRead(RegDbtStatus_c, Rd_v);
                check_value(Rd_v(12), '0', ERROR, "beside the BM: no deadline missed");
                -- Every message recorded by the BM: 6 frame synchronization messages, 16 + 16 segments, 2 DTD, 2 DTC
                -- reads
                regRead(RegBmStatus_c, Rd_v);
                check_value(to_integer(unsigned(Rd_v(31 downto 16))) - Cnt0_v, 6 + 32 + 2 + 2, ERROR,
                            "beside the BM: the records of the BM");
                regCheck(RegBmLost_c, x"00000000", "beside the BM: BM_LOST");

            elsif run("test_dbt_bc_role") then

                -- TC-CORE-33: DB-1 and the BC in one core; the ring of DB-1 beside the bus profile of the BC
                doReset;
                dbtEnable(26, 16#1800#, 704);
                dbtFill(3300);
                dbtDistribute(65, '1', '0', TbSaData0_c, "block before the BC");

                for k in 0 to 63 loop
                    memRead(16#1800# + k, Snap_v(k));
                end loop;

                TbRt_v.clear;
                TbRt_v.setPresent(3, true);
                descSet(dsc(2), x"0010", tbCmd(3, '1', 31, 2));
                slotSet(0, 0, dsc(2), true);
                frameSet(0, 0);
                regWrite(RegBcControl_c, x"00000001");
                bcConfig(1, 2000, 4, 18, x"00000000", x"00");
                busClear;
                bcStart("start with DBT_CONTROL.EN = '1'");
                regRead(RegDbtStatus_c, Rd_v);
                check_value(Rd_v(0), '0', ERROR, "BC active: DBT_STATUS.ACTIVE = '0'");
                -- The read index for the activation after the BC, written while DB-1 is inactive (user guide 6.19)
                regWrite(RegDbtReadIndex_c, cyc(0));
                waitFrames(2, "the BC beside DB-1");
                check_value(findTx(0, tbCmd(3, '1', 31, 2), 0) >= 0, ERROR, "the BC sends its profile");
                regRead(RegDbtStatus_c, Rd_v);
                check_value(Rd_v(0), '0', ERROR, "BC active: DBT_STATUS.ACTIVE still '0'");
                bcStop("the BC beside DB-1");
                regWrite(RegControl_c, RegControlReset_c);
                regRead(RegDbtStatus_c, Rd_v);
                check_value(Rd_v(0), '1', ERROR, "BC stopped: DBT_STATUS.ACTIVE again");

                for k in 0 to 63 loop
                    memCheck(16#1800# + k, Snap_v(k), "ring of DB-1 unchanged while the BC was active");
                end loop;

                -- The activation after the BC: the RT reset of DB-1
                wait for 300 us;
                regCheck(RegDbtWriteIndex_c, x"00000000", "BC stopped: DBT_WRITE_INDEX 0 again");
                busClear;
                dbtFrame;
                tbReadDtc(0, Addr_c, DbGap_c, Ok_v, DbPw_v);
                check_value(Ok_v, ERROR, "BC stopped: DTC read");
                dbtCheckPw(DbPw_v, tbDtcAfterRtReset, "BC stopped: the DTC of the RT reset");
                DbRd_v  := 0;
                DbSeq_v := 0;
                DbDbc_v := 0;
                dbtFill(3301);
                dbtDistribute(65, '1', '0', TbSaData0_c, "block after the BC");

            elsif run("test_dbt_memory_errors") then

                -- TC-CORE-34: errors in the message count of SA 27 receive, which every watch round of DB-1 reads; the
                -- scrubber held
                doReset;
                regWrite(RegControl_c, x"000F031F");
                dbtEnable;
                regRead(RegEccProtocol_c, Rd_v);
                regWrite(RegIrqFlags_c, x"FFFFFFFF");
                memRead(tbDesc('0', 27, 2), D16_v);
                memWriteErr(tbDesc('0', 27, 2), D16_v, true);
                wait for 50 us;
                regRead(RegDbtStatus_c, Rd_v);
                check_value(Rd_v(13), '1', ERROR, "double error of the count of SA 27: DBT_STATUS.DED");
                regRead(RegEccProtocol_c, Rd_v);
                check_value(to_integer(unsigned(Rd_v(31 downto 16))) > 0, ERROR,
                            "double error of the count of SA 27: ECC_PROTOCOL double errors");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(8), '1', ERROR, "double error of the count of SA 27: ECC_DED");
                regRead(RegBit_c, Rd_v);
                check_value(Rd_v(4), '1', ERROR, "double error of the count of SA 27: BIT word bit 4");
                -- The terminal flag in the next status word of the core
                dbtFill(3399);
                busClear;
                tbBcReceive(0, Addr_c, 2, DbBlk_v(0 to 31), 1, DbGap_c, Ok_v, DbSt_v);
                check_value(Ok_v, ERROR, "message after the double error answered");
                check_value(DbSt_v(0), '1', ERROR, "terminal flag in the status word after the double error");
                -- The host repairs the count; the BIT bit and the flags cleared; a single error then: corrected, counted,
                -- the block delivered
                memWrite(tbDesc('0', 27, 2), D16_v);
                regWrite(RegBit_c, x"00000010");
                regWrite(RegDbtCommand_c, x"00000002");
                regRead(RegEccProtocol_c, Rd_v);
                memWriteErr(tbDesc('0', 27, 2), D16_v, false);
                wait for 50 us;
                regRead(RegEccProtocol_c, Rd_v);
                check_value(to_integer(unsigned(Rd_v(15 downto 0))) > 0, ERROR,
                            "single error of the count of SA 27: ECC_PROTOCOL single errors");
                check_value(to_integer(unsigned(Rd_v(31 downto 16))), 0, ERROR,
                            "single error of the count of SA 27: no double error");
                dbtFill(3400);
                dbtDistribute(65, '1', '0', TbSaData0_c, "block after the single error");
                regRead(RegDbtStatus_c, Rd_v);
                check_value(Rd_v(13), '0', ERROR, "single error: DBT_STATUS.DED stays '0'");

            elsif run("test_no_dbt") then

                -- TC-CORE-35 (IncludeDbt_g = false): the registers of DB-1 without effect
                doReset;
                regRead(RegCoreStatus_c, Rd_v);
                check_value(Rd_v(4), '0', ERROR, "CORE_STATUS.DBT_INCLUDED = '0'");

                for k in 0 to 63 loop
                    memRead(DbRing0_c + k, Snap_v(k));
                end loop;

                for k in 0 to 3 loop
                    memRead(tbBuf('1', 27, k / 2, k mod 2), Snap2_v(k));
                    memRead(tbBuf('1', 28, k / 2, k mod 2), Snap2_v(4 + k));
                end loop;

                regWrite(RegDbtRingBase_c, cyc(DbRing0_c));
                regWrite(RegDbtRingSize_c, cyc(64));
                regWrite(RegDbtReadIndex_c, cyc(0));
                regWrite(RegDbtAcqBase_c, cyc(DbAcq0_c));
                regWrite(RegDbtControl_c, x"00001A03");
                regWrite(RegDbtAcqSubmit_c, cyc(64));
                regWrite(RegDbtCommand_c, x"00000003");
                regWrite(RegIrqEnable_c, x"0F800000");
                dbtFill(3500);
                DbDtd_v := dbtPw(64, '1', '0', TbSaData0_c, 1);
                busClear;
                dbtFrame;
                tbDistribute(0, Addr_c, DbBlk_v, DbDtd_v, DbGap_c, Ok_v);
                check_value(Ok_v, ERROR, "distribution to a core without DB-1: the RT answers");
                dbtFrame;
                tbSendResetServices(0, Addr_c, DbGap_c, Ok_v);
                dbtFrame;
                wait for 200 us;
                regCheck(RegDbtStatus_c, x"00000000", "DBT_STATUS reads 0");
                regCheck(RegDbtCounts_c, x"00000000", "DBT_COUNTS reads 0");
                regCheck(RegDbtWriteIndex_c, x"00000000", "DBT_WRITE_INDEX reads 0");
                regCheck(RegDbtLost_c, x"00000000", "DBT_LOST reads 0");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(27 downto 23), "00000", ERROR, "no DBT flag");
                check_value(TbIrq, '0', ERROR, "no Irq");

                for k in 0 to 63 loop
                    memCheck(DbRing0_c + k, Snap_v(k), "ring region unchanged");
                end loop;

                for k in 0 to 3 loop
                    memCheck(tbBuf('1', 27, k / 2, k mod 2), Snap2_v(k), "transmit buffers of SA 27 unchanged");
                    memCheck(tbBuf('1', 28, k / 2, k mod 2), Snap2_v(4 + k), "transmit buffers of SA 28 unchanged");
                end loop;

                if IncludeBc_g then
                    TbRt_v.clear;
                    TbRt_v.setPresent(3, true);
                    descSet(dsc(2), x"0010", tbCmd(3, '1', 31, 2));
                    slotSet(0, 0, dsc(2), true);
                    frameSet(0, 0);
                    regWrite(RegBcControl_c, x"00000001");
                    bcConfig(1, 2000, 4, 18, x"00000000", x"00");
                    busClear;
                    bcStart("start with DBT_CONTROL.EN = '1' in a core without DB-1");
                    waitFrames(1, "the BC in a core without DB-1");
                    wait for 200 us;
                    check_value(findTx(0, tbCmd(3, '1', 31, 2), 0) >= 0, ERROR, "the BC sends its profile");
                    bcStop("the BC in a core without DB-1");
                end if;
            end if;

        end loop;

        seqNote("end of the test sequence");
        o1553TestEnd(runner);
        wait;
    end process;

    -- Bus controller of the host sequence tests: back-to-back messages to one subaddress on both buses
    p_bc : process is
        variable Seed1_v : positive := 3;
        variable Seed2_v : positive := 77;
        variable R0_v    : natural;
        variable R1_v    : natural;
        variable Wc_v    : natural;
        variable Wc2_v   : natural;
        variable M_v     : natural;
        variable B_v     : natural;
        variable Ok_v    : boolean;
        variable W_v     : TbWord_t;
        variable L_v     : TbLog_t;
        variable V_v     : natural;
        variable LastV_v : natural;
        variable R_v     : real;

        procedure rnd (
            lo     : natural;
            hi     : natural;
            result : out natural) is
        begin
            uniform(Seed1_v, Seed2_v, R_v);
            result := lo + integer(floor(R_v * real(hi - lo + 1)));
            if result > hi then
                result := hi;
            end if;
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        TbBcDone <= false;
        wait until TbBcMode /= TbBcOff;
        M_v      := 0;
        LastV_v  := 0;

        while M_v < TbBcMsgs loop
            M_v  := M_v + 1;
            B_v  := M_v mod 2;
            R0_v := tbRxCount(B_v);
            if TbBcMode = TbBcLoad then

                -- Load of the BM (TC-CORE-24): in turn a receive and a transmit message of 32 data words to the core,
                -- and an RT to RT transfer of 32 data words from RT 7 to RT 6, both played by the bus model
                case M_v mod 3 is

                    when 0 =>
                        TbBus_v.txPush(B_v, tbWord('1', tbCmd(5, '0', TbBcSa, 32), 0 ns));

                        for i in 0 to 31 loop
                            TbBus_v.txPush(B_v, tbWord('0', tbMsgWord(M_v, i), 0 ns));
                        end loop;

                        tbWaitSent(B_v, 2 ms);
                        tbWaitRx(B_v, R0_v, 1, 40 us, Ok_v);
                        check_value(Ok_v, ERROR, "p_bc: status word of load message " & to_string(M_v));

                    when 1 =>
                        TbBus_v.txPush(B_v, tbWord('1', tbCmd(5, '1', TbBcSa, 32), 0 ns));
                        tbWaitSent(B_v, 2 ms);
                        tbWaitRx(B_v, R0_v, 33, 800 us, Ok_v);
                        check_value(Ok_v, ERROR, "p_bc: status and data words of load message " & to_string(M_v));

                    when others =>
                        TbBus_v.txPush(B_v, tbWord('1', tbCmd(6, '0', 3, 32), 0 ns));
                        TbBus_v.txPush(B_v, tbWord('1', tbCmd(7, '1', 3, 32), 0 ns));
                        TbBus_v.txPush(B_v, tbWord('1', tbStatus(7), 4 us));

                        for i in 0 to 31 loop
                            TbBus_v.txPush(B_v, tbWord('0', tbMsgWord(M_v, i), 0 ns));
                        end loop;

                        TbBus_v.txPush(B_v, tbWord('1', tbStatus(6), 4 us));
                        tbWaitSent(B_v, 2 ms);

                end case;

            elsif TbBcMode = TbBcReceive then
                rnd(1, 32, Wc_v);
                if M_v mod 11 = 7 then
                    -- Superseded: the message on bus B_v ends by a valid message on the other bus after 3 words
                    R1_v := tbRxCount(1 - B_v);
                    TbBus_v.txPush(B_v, tbWord('1', tbCmd(5, '0', TbBcSa, 20), 0 ns));

                    for i in 0 to 19 loop
                        TbBus_v.txPush(B_v, tbWord('0', tbMsgWord(M_v, i), 0 ns));
                    end loop;

                    TbMsgLog_v.setWc(M_v + 1, Wc_v);
                    W_v         := tbWord('1', tbCmd(5, '0', TbBcSa, Wc_v), 0 ns);
                    W_v.StartAt := now + 4 * Word_c;
                    TbBus_v.txPush(1 - B_v, W_v);

                    for i in 0 to Wc_v - 1 loop
                        TbBus_v.txPush(1 - B_v, tbWord('0', tbMsgWord(M_v + 1, i), 0 ns));
                    end loop;

                    tbWaitSent(B_v, 2 ms);
                    tbWaitSent(1 - B_v, 2 ms);
                    tbWaitRx(1 - B_v, R1_v, 1, 40 us, Ok_v);
                    check_value(Ok_v, ERROR, "p_bc: status word of the superseding message " & to_string(M_v + 1));
                    M_v := M_v + 1;
                elsif M_v mod 7 = 3 then
                    -- Word count too low: one data word less than the command says
                    Wc_v := maximum(Wc_v, 2);
                    TbBus_v.txPush(B_v, tbWord('1', tbCmd(5, '0', TbBcSa, Wc_v), 0 ns));

                    for i in 0 to Wc_v - 2 loop
                        TbBus_v.txPush(B_v, tbWord('0', tbMsgWord(M_v, i), 0 ns));
                    end loop;

                    tbWaitSent(B_v, 2 ms);
                    wait for 40 us;
                    check_value(tbRxCount(B_v), R0_v, ERROR, "p_bc: no status word for message " & to_string(M_v));
                elsif M_v mod 7 = 5 then
                    -- A data word with even parity
                    TbBus_v.txPush(B_v, tbWord('1', tbCmd(5, '0', TbBcSa, Wc_v), 0 ns));

                    for i in 0 to Wc_v - 1 loop
                        W_v := tbWord('0', tbMsgWord(M_v, i), 0 ns);
                        if i = Wc_v / 2 then
                            W_v.Fault := TbFaultParity;
                        end if;
                        TbBus_v.txPush(B_v, W_v);
                    end loop;

                    tbWaitSent(B_v, 2 ms);
                    wait for 40 us;
                    check_value(tbRxCount(B_v), R0_v, ERROR, "p_bc: no status word for message " & to_string(M_v));
                else
                    TbMsgLog_v.setWc(M_v, Wc_v);
                    TbBus_v.txPush(B_v, tbWord('1', tbCmd(5, '0', TbBcSa, Wc_v), 0 ns));

                    for i in 0 to Wc_v - 1 loop
                        TbBus_v.txPush(B_v, tbWord('0', tbMsgWord(M_v, i), 0 ns));
                    end loop;

                    tbWaitSent(B_v, 2 ms);
                    tbWaitRx(B_v, R0_v, 1, 40 us, Ok_v);
                    check_value(Ok_v, ERROR, "p_bc: status word of message " & to_string(M_v));
                end if;
            else
                -- Transmit: 8 data words, all of one version, versions in order
                TbBus_v.txPush(B_v, tbWord('1', tbCmd(5, '1', TbBcSa, 8), 0 ns));
                tbWaitSent(B_v, 2 ms);
                tbWaitRx(B_v, R0_v, 9, 300 us, Ok_v);
                check_value(Ok_v, ERROR, "p_bc: status word and 8 data words of message " & to_string(M_v));
                if Ok_v then
                    V_v     := to_integer(unsigned(tbRxWord(B_v, R0_v + 1).Data(15 downto 5)));
                    check_value(V_v >= LastV_v, ERROR, "p_bc: version " & to_string(V_v) & " not older than " &
                                to_string(LastV_v));
                    LastV_v := V_v;

                    for i in 0 to 7 loop
                        check_value(tbRxWord(B_v, R0_v + 1 + i).Data, tbMsgWord(V_v, i), ERROR,
                                    "p_bc: message " & to_string(M_v) & ", word " & to_string(i) & " of version " &
                                    to_string(V_v));
                    end loop;

                end if;
            end if;
            TbBcLast <= M_v;
            wait for 4 us;
        end loop;

        TbBcDone <= true;
        wait until TbBcMode = TbBcOff;
        TbBcDone <= false;
    end process;

end architecture;
