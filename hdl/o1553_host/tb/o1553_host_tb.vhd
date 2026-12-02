---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Testbench of o1553_host: the test cases TC-HI-01 to TC-HI-17 of the verification plan. The host is
-- the UVVM AXI4-Lite VVC, the protocol engines the requester models of the RT, the BC and the BM in the
-- harness; expected register values come from the register description and the architecture, the
-- memory content from the reference model of the testbench package.
--
-- Documentation: hdl/o1553_host/docs/verification_plan.md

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
    use work.o1553_regs_pkg.all;
    use work.o1553_host_tb_pkg.all;
    use work.o1553_host_tb_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_host_tb is
    generic (
        runner_cfg         : string;
        ClkFreqHz_g        : positive := 100_000_000;
        RamRdLatency_g     : positive := 1;
        EccPipeline_g      : natural  := 1;
        ScrubPeriodUs_g    : natural  := 0;
        IncludeBc_g        : boolean  := false;
        AllowOpenProfile_g : boolean  := false;
        IncludeBm_g        : boolean  := false;
        IncludeDbt_g       : boolean  := false
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_host_tb is

    function toBit (b : boolean) return std_logic is
    begin
        if b then
            return '1';
        end if;
        return '0';
    end function;

    constant Period_c     : time := 1 sec / ClkFreqHz_g;
    -- From the specification and the architecture, computed from the generics
    constant MemLat_c     : positive := RamRdLatency_g + EccPipeline_g + 1;
    constant Tick_c       : positive := ClkFreqHz_g / 1_000_000;
    constant Resp6_c      : natural  := 6 * (ClkFreqHz_g / 1_000_000);
    constant Timeout_c    : positive := 128;
    constant Axi_c        : natural  := 1;
    constant Win_c        : natural  := 16#8000#;
    -- Reset values (architecture section 3.3); BC_TIMEOUT and BM_TIMEOUT 18.0 us and BC_GAP 4.0 us in cycles
    constant IdValue_c    : std_logic_vector(31 downto 0) := x"15530004";
    constant CtrlRst_c    : std_logic_vector(31 downto 0) := x"000F033F";
    constant Bc18_c       : positive                      := 18 * Tick_c;
    constant Bc4_c        : positive                      := 4 * Tick_c;
    -- CORE_STATUS after the initialisation: INIT_DONE, BC_INCLUDED, OPEN_PROFILE, BM_INCLUDED and DBT_INCLUDED as the
    -- generics
    constant CoreStatus_c : std_logic_vector(31 downto 0) := (0 => '1', 1 => toBit(IncludeBc_g),
                                                              2 => toBit(AllowOpenProfile_g),
                                                              3 => toBit(IncludeBm_g), 4 => toBit(IncludeDbt_g),
                                                              others => '0');
    -- Enables of all interrupt flags (register map 0.4)
    constant FlagsAll_c   : std_logic_vector(31 downto 0) := x"0FFFFFFF";
    -- Writable bits of the RW registers
    constant CtrlMsk_c    : std_logic_vector(31 downto 0) := x"000F033F";
    -- Interrupt flags (architecture section 3.3)
    constant FRecord_c    : natural := 0;
    constant FLogOvf_c    : natural := 1;
    constant FEccSec_c    : natural := 7;
    constant FEccDed_c    : natural := 8;
    constant FScrub_c     : natural := 9;

begin

    test_runner_watchdog(runner, 400 ms);

    i_th : entity work.o1553_host_th
        generic map (
            ClkFreqHz_g        => ClkFreqHz_g,
            RamRdLatency_g     => RamRdLatency_g,
            EccPipeline_g      => EccPipeline_g,
            ScrubPeriodUs_g    => ScrubPeriodUs_g,
            IncludeBc_g        => IncludeBc_g,
            AllowOpenProfile_g => AllowOpenProfile_g,
            IncludeBm_g        => IncludeBm_g,
            IncludeDbt_g       => IncludeDbt_g
        );

    p_main : process is
        variable Seed1_v : positive := 11;
        variable Seed2_v : positive := 29;
        variable Rd_v    : std_logic_vector(31 downto 0);
        variable Rd2_v   : std_logic_vector(31 downto 0);
        variable Exp_v   : std_logic_vector(31 downto 0);
        variable Cnt_v   : natural;
        variable Cnt2_v  : natural;
        variable Cnt3_v  : natural;
        variable N_v     : natural;
        variable T_v     : time;
        variable T2_v    : time;
        variable D16_v   : std_logic_vector(15 downto 0);
        variable E16_v   : std_logic_vector(15 downto 0);
        variable Ded_v   : std_logic;
        variable Cyc_v   : TbNatArr_t(0 to 4);
        variable Pls_v   : TbNatArr_t(0 to 4);

        -- Cycles of the clock
        procedure clk (n : natural) is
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

        procedure rnd16 (d : out std_logic_vector(15 downto 0)) is
            variable N_v : natural;
        begin
            rnd(0, 65535, N_v);
            d := std_logic_vector(to_unsigned(N_v, 16));
        end procedure;

        -- Host port: an access completes before the procedure returns
        procedure regWrite (
            addr : natural;
            data : std_logic_vector(31 downto 0);
            strb : std_logic_vector(3 downto 0) := "1111") is
        begin
            axilite_write(AXILITE_VVCT, Axi_c, to_unsigned(addr, 16), data, strb,
                          "write 0x" & to_hstring(to_unsigned(addr, 16)));
            await_completion(AXILITE_VVCT, Axi_c, 10 ms);
            -- The register file takes the write in the cycle after the response
            clk(2);
        end procedure;

        procedure regRead (
            addr : natural;
            data : out std_logic_vector(31 downto 0)) is
            variable Cmd_v : natural;
            variable Res_v : bitvis_vip_axilite.vvc_cmd_pkg.t_vvc_result;
        begin
            axilite_read(AXILITE_VVCT, Axi_c, to_unsigned(addr, 16), "read 0x" & to_hstring(to_unsigned(addr, 16)));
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
            -- The monitor of the host port has taken the response
            clk(1);
        end procedure;

        -- Memory window, applied to the reference model
        procedure memWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0)) is
        begin
            regWrite(Win_c + 4 * addr, x"0000" & data);
            TbRef_v.write(addr, data);
        end procedure;

        procedure memCheck (
            addr : natural;
            msg  : string) is
        begin
            regCheck(Win_c + 4 * addr, x"0000" & TbRef_v.read(addr), msg & ", word 0x" &
                     to_hstring(to_unsigned(addr, 16)));
        end procedure;

        -- Read of the protocol engine through the requester model (checked there against the reference model)
        procedure dirRead (
            addr : natural;
            data : out std_logic_vector(15 downto 0);
            ded  : out std_logic) is
            variable Ack_v : boolean;
        begin
            Ack_v      := TbDirAck;
            TbDirAddr  <= addr;
            TbDirWrite <= '0';
            TbDirReq   <= not TbDirReq;
            wait until TbDirAck /= Ack_v for 100 * Period_c;
            check_value(TbDirAck /= Ack_v, ERROR, "response of the directed read");
            data       := TbDirRspData;
            ded        := TbDirRspDed;
            -- The error events of the read reach the EDAC monitor and its outputs
            clk(3);
        end procedure;

        -- Read of the BC through its requester model (checked there against the reference model)
        procedure bcDirRead (
            addr : natural;
            data : out std_logic_vector(15 downto 0);
            ded  : out std_logic) is
            variable Ack_v : boolean;
        begin
            Ack_v        := TbBcDirAck;
            TbBcDirAddr  <= addr;
            TbBcDirWrite <= '0';
            TbBcDirReq   <= not TbBcDirReq;
            wait until TbBcDirAck /= Ack_v for 100 * Period_c;
            check_value(TbBcDirAck /= Ack_v, ERROR, "response of the directed read of the BC");
            data         := TbBcDirRspData;
            ded          := TbBcDirRspDed;
            clk(3);
        end procedure;

        -- Generated traffic of the requester model of the BC; Off waits until its requests are answered
        procedure bcMode (
            mode : TbBcMode_t;
            lo   : natural := 0;
            hi   : natural := TbMemWords_c - 1) is
        begin
            TbBcLo   <= lo;
            TbBcHi   <= hi;
            TbBcMode <= mode;
            clk(2);
            if mode = TbBcOff then
                wait until TbBcIdle and TbBcOut = 0 for 1000 * Period_c;
                check_value(TbBcIdle and TbBcOut = 0, ERROR, "requester model of the BC idle");
            end if;
        end procedure;

        -- Read of the BM through its requester model (checked there against the reference model)
        procedure bmDirRead (
            addr : natural;
            data : out std_logic_vector(15 downto 0);
            ded  : out std_logic) is
            variable Ack_v : boolean;
        begin
            Ack_v        := TbBmDirAck;
            TbBmDirAddr  <= addr;
            TbBmDirWrite <= '0';
            TbBmDirReq   <= not TbBmDirReq;
            wait until TbBmDirAck /= Ack_v for 100 * Period_c;
            check_value(TbBmDirAck /= Ack_v, ERROR, "response of the directed read of the BM");
            data         := TbBmDirRspData;
            ded          := TbBmDirRspDed;
            clk(3);
        end procedure;

        procedure dbtDirRead (
            addr : natural;
            data : out std_logic_vector(15 downto 0);
            ded  : out std_logic) is
            variable Ack_v : boolean;
        begin
            Ack_v         := TbDbtDirAck;
            TbDbtDirAddr  <= addr;
            TbDbtDirWrite <= '0';
            TbDbtDirReq   <= not TbDbtDirReq;
            wait until TbDbtDirAck /= Ack_v for 100 * Period_c;
            check_value(TbDbtDirAck /= Ack_v, ERROR, "response of the directed read of DB-1");
            data          := TbDbtDirRspData;
            ded           := TbDbtDirRspDed;
            clk(3);
        end procedure;

        -- Generated traffic of the requester model of DB-1; Off waits until its requests are answered
        procedure dbtMode (
            mode : TbDbtMode_t;
            lo   : natural := 0;
            hi   : natural := TbMemWords_c - 1) is
        begin
            TbDbtLo   <= lo;
            TbDbtHi   <= hi;
            TbDbtMode <= mode;
            clk(2);
            if mode = TbDbtOff then
                wait until TbDbtIdle and TbDbtOut = 0 for 1000 * Period_c;
                check_value(TbDbtIdle and TbDbtOut = 0, ERROR, "requester model of DB-1 idle");
            end if;
        end procedure;

        -- Generated traffic of the requester model of the BM; Off waits until its requests are answered
        procedure bmMode (
            mode : TbBmMode_t;
            lo   : natural := 0;
            hi   : natural := TbMemWords_c - 1) is
        begin
            TbBmLo   <= lo;
            TbBmHi   <= hi;
            TbBmMode <= mode;
            clk(2);
            if mode = TbBmOff then
                wait until TbBmIdle and TbBmOut = 0 for 1000 * Period_c;
                check_value(TbBmIdle and TbBmOut = 0, ERROR, "requester model of the BM idle");
            end if;
        end procedure;

        -- Generated traffic of the requester model; Off waits until the requests are answered
        procedure reqMode (
            mode : TbReqMode_t;
            lo   : natural := 0;
            hi   : natural := TbMemWords_c - 1) is
        begin
            TbReqLo   <= lo;
            TbReqHi   <= hi;
            TbReqMode <= mode;
            clk(2);
            if mode = TbReqOff then
                wait until TbReqIdle and TbReqOut = 0 for 1000 * Period_c;
                check_value(TbReqIdle and TbReqOut = 0, ERROR, "requester model idle");
            end if;
        end procedure;

        -- The protocol engine reads every word from lo to hi; the model compares with the reference model
        procedure sweep (
            lo  : natural;
            hi  : natural;
            msg : string) is
            variable Rsp_v : natural;
        begin
            Rsp_v := TbReqRsp;
            reqMode(TbReqSweep, lo, hi);
            wait until TbReqIdle and TbReqOut = 0 for (hi - lo + 1000) * Period_c;
            check_value(TbReqRsp - Rsp_v, hi - lo + 1, ERROR, msg & ": responses of the protocol sweep");
            reqMode(TbReqOff);
        end procedure;

        -- Reset input for n cycles; returns when the initialisation is done; the reference model follows
        procedure dutReset (n : natural := 5) is
            variable T0_v : time;
        begin
            wait until rising_edge(TbClk);
            TbRstIn <= '1';
            clk(n);
            TbRstIn <= '0';
            wait until TbRst = '0' for 50 * Period_c;
            check_value(TbRst, '0', ERROR, "reset released");
            T0_v    := now;
            wait until TbInitDone = '1' for 9000 * Period_c;
            check_value(TbInitDone, '1', ERROR, "initialisation done within 9000 cycles");
            seqNote("initialisation: " & to_string((now - T0_v) / Period_c) & " cycles after the reset");
            TbRef_v.init;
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

        -- One-cycle pulse of a record event
        procedure push (irq : std_logic) is
        begin
            wait until rising_edge(TbClk);
            TbLogPush <= '1';
            TbLogIrq  <= irq;
            wait until rising_edge(TbClk);
            TbLogPush <= '0';
            TbLogIrq  <= '0';
            clk(2);
        end procedure;

        -- Configuration outputs against the register images
        procedure checkCfg (
            ctrl : std_logic_vector(31 downto 0);
            resp : std_logic_vector(15 downto 0);
            term : std_logic_vector(3 downto 0);
            vec  : std_logic_vector(15 downto 0);
            bith : std_logic_vector(7 downto 0);
            msg  : string) is
        begin
            check_value(TbCfgRtEn, ctrl(0), ERROR, msg & ": Cfg_RtEn");
            check_value(TbCfgBcstEn, ctrl(1), ERROR, msg & ": Cfg_BcstEn");
            check_value(TbCfgIllegalEn, ctrl(2), ERROR, msg & ": Cfg_IllegalEn");
            check_value(TbCfgLogErrors, ctrl(3), ERROR, msg & ": Cfg_LogErrors");
            check_value(TbCfgMonEn, ctrl(4), ERROR, msg & ": Cfg_MonEn");
            check_value(TbCfgBusEn, ctrl(9 downto 8), ERROR, msg & ": Cfg_BusEn");
            check_value(TbCfgWrapEn, ctrl(16), ERROR, msg & ": Cfg_WrapEn");
            check_value(TbCfgTimeEn, ctrl(17), ERROR, msg & ": Cfg_TimeEn");
            check_value(TbCfgFrameEn, ctrl(18), ERROR, msg & ": Cfg_FrameEn");
            check_value(TbCfgHealthEn, ctrl(19), ERROR, msg & ": Cfg_HealthEn");
            check_value(TbCfgRespTime, resp, ERROR, msg & ": Cfg_RespTime");
            check_value(TbCfgServiceReq, term(0), ERROR, msg & ": Cfg_ServiceReq");
            check_value(TbCfgBusy, term(1), ERROR, msg & ": Cfg_Busy");
            check_value(TbCfgSubsysFlag, term(2), ERROR, msg & ": Cfg_SubsysFlag");
            check_value(TbCfgTermFlag, term(3), ERROR, msg & ": Cfg_TermFlag");
            check_value(TbCfgVector, vec, ERROR, msg & ": Cfg_Vector");
            check_value(TbCfgBitHost, bith, ERROR, msg & ": Cfg_BitHost");
            check_value(TbCfgBitClr, x"00", ERROR, msg & ": Cfg_BitClr idle");
            check_value(TbCfgHealthSet, x"0000", ERROR, msg & ": Cfg_HealthSet idle");
            check_value(TbCfgAddrCheck, '0', ERROR, msg & ": Cfg_AddrCheck idle");
        end procedure;

        -- Reset values of the registers (architecture section 3.3); the state inputs are 0
        procedure checkResetRegs (msg : string) is
        begin
            regCheck(RegId_c, IdValue_c, msg & ": ID");
            regCheck(RegControl_c, CtrlRst_c, msg & ": CONTROL");
            regCheck(RegCommand_c, x"00000000", msg & ": COMMAND");
            regCheck(RegRespTime_c, std_logic_vector(to_unsigned(Resp6_c, 32)), msg & ": RESP_TIME 6.0 us");
            regCheck(RegTermCond_c, x"00000000", msg & ": TERM_COND");
            regCheck(RegVector_c, x"00000000", msg & ": VECTOR");
            regCheck(RegBit_c, x"00000000", msg & ": BIT");
            regCheck(RegHealth_c, x"00000000", msg & ": HEALTH");
            regCheck(RegLogWrIdx_c, x"00000000", msg & ": LOG_WR_IDX");
            regCheck(RegLogRdIdx_c, x"00000000", msg & ": LOG_RD_IDX");
            regCheck(RegIrqFlags_c, x"00000000", msg & ": IRQ_FLAGS");
            regCheck(RegIrqEnable_c, x"00000000", msg & ": IRQ_ENABLE");
            regCheck(RegSyncData_c, x"00000000", msg & ": SYNC_DATA");
            regCheck(RegEccProtocol_c, x"00000000", msg & ": ECC_PROTOCOL");
            regCheck(RegEccHost_c, x"00000000", msg & ": ECC_HOST");
            regCheck(RegEccScrub_c, x"00000000", msg & ": ECC_SCRUB");
            regCheck(RegCoreStatus_c, CoreStatus_c, msg & ": CORE_STATUS");
            checkCfg(CtrlRst_c, std_logic_vector(to_unsigned(Resp6_c, 16)), "0000", x"0000", x"00", msg);
            -- BC (register map 0.2)
            regCheck(RegBcControl_c, x"00000000", msg & ": BC_CONTROL");
            regCheck(RegBcFrames_c, x"00000008", msg & ": BC_FRAMES");
            regCheck(RegBcFrameTime_c, std_logic_vector(to_unsigned(125000, 32)), msg & ": BC_FRAME_TIME");
            regCheck(RegBcTickTimeout_c, std_logic_vector(to_unsigned(1010000, 32)), msg & ": BC_TICK_TIMEOUT");
            regCheck(RegBcTsDelay_c, std_logic_vector(to_unsigned(1000, 32)), msg & ": BC_TS_DELAY");
            regCheck(RegBcLatchTime_c, std_logic_vector(to_unsigned(200, 32)), msg & ": BC_LATCH_TIME");
            regCheck(RegBcTimeout_c, std_logic_vector(to_unsigned(Bc18_c, 32)), msg & ": BC_TIMEOUT 18.0 us");
            regCheck(RegBcGap_c, std_logic_vector(to_unsigned(Bc4_c, 32)), msg & ": BC_GAP 4.0 us");
            regCheck(RegBcTables_c, x"00180200", msg & ": BC_TABLES");
            regCheck(RegBcRtBus_c, x"00000000", msg & ": BC_RT_BUS");
            regCheck(RegBcFrameRsvd_c, x"00000000", msg & ": BC_FRAME_RSVD");
            regCheck(RegBcCommand_c, x"00000000", msg & ": BC_COMMAND");
            regCheck(RegBcStatus_c, x"00000000", msg & ": BC_STATUS");
            regCheck(RegBcFrameCount_c, x"00000000", msg & ": BC_FRAME_COUNT");
            -- BM (register map 0.3)
            regCheck(RegBmControl_c, x"0000000C", msg & ": BM_CONTROL");
            regCheck(RegBmCommand_c, x"00000000", msg & ": BM_COMMAND");
            regCheck(RegBmTimeout_c, std_logic_vector(to_unsigned(Bc18_c, 32)), msg & ": BM_TIMEOUT 18.0 us");
            regCheck(RegBmRingBase_c, x"00000300", msg & ": BM_RING_BASE");
            regCheck(RegBmRingSize_c, std_logic_vector(to_unsigned(1280, 32)), msg & ": BM_RING_SIZE");
            regCheck(RegBmFilterBase_c, x"00000200", msg & ": BM_FILTER_BASE");
            regCheck(RegBmReadIndex_c, x"00000000", msg & ": BM_READ_INDEX");
            regCheck(RegBmIrqLevel_c, std_logic_vector(to_unsigned(640, 32)), msg & ": BM_IRQ_LEVEL");
            regCheck(RegBmStatus_c, x"00000000", msg & ": BM_STATUS");
            regCheck(RegBmWriteIndex_c, x"00000000", msg & ": BM_WRITE_INDEX");
            regCheck(RegBmLost_c, x"00000000", msg & ": BM_LOST");
            -- DB-1 (register map 0.4)
            regCheck(RegDbtControl_c, x"00000B00", msg & ": DBT_CONTROL");
            regCheck(RegDbtCommand_c, x"00000000", msg & ": DBT_COMMAND");
            regCheck(RegDbtRingBase_c, x"00000200", msg & ": DBT_RING_BASE");
            regCheck(RegDbtRingSize_c, x"00000400", msg & ": DBT_RING_SIZE");
            regCheck(RegDbtReadIndex_c, x"00000000", msg & ": DBT_READ_INDEX");
            regCheck(RegDbtAcqBase_c, x"00000600", msg & ": DBT_ACQ_BASE");
            regCheck(RegDbtAcqSubmit_c, x"00000000", msg & ": DBT_ACQ_SUBMIT");
            regCheck(RegDbtStatus_c, x"00000000", msg & ": DBT_STATUS");
            regCheck(RegDbtCounts_c, x"00000000", msg & ": DBT_COUNTS");
            regCheck(RegDbtWriteIndex_c, x"00000000", msg & ": DBT_WRITE_INDEX");
            regCheck(RegDbtLost_c, x"00000000", msg & ": DBT_LOST");
        end procedure;

        -- Interrupt flags against an expected set
        procedure checkFlags (
            flags : std_logic_vector(9 downto 0);
            msg   : string) is
        begin
            regCheck(RegIrqFlags_c, (31 downto 10 => '0') & flags, msg & ": IRQ_FLAGS");
        end procedure;

        -- Reads SCRUB_PASSES
        procedure passes (result : out natural) is
            variable D_v : std_logic_vector(31 downto 0);
        begin
            regRead(RegScrubPasses_c, D_v);
            result := to_integer(unsigned(D_v(15 downto 0)));
        end procedure;

        -- Waits until SCRUB_PASSES has advanced by n, polling every 20 us
        procedure waitPasses (
            n   : natural;
            msg : string) is
            variable P0_v : natural;
            variable P_v  : natural;
            variable T0_v : time;
        begin
            passes(P0_v);
            T0_v := now;
            P_v  := P0_v;

            while (P_v - P0_v) mod 65536 < n and now - T0_v < 50 ms loop
                wait for 20 us;
                passes(P_v);
            end loop;

            check_value((P_v - P0_v) mod 65536 >= n, ERROR, msg & ": " & to_string(n) & " scrub passes");
        end procedure;

        -- Host read with a double error: SLVERR by the read time-out of the host port (HI-HP-05)
        procedure readDed (
            addr : natural;
            msg  : string) is
        begin
            shared_axilite_vvc_config(Axi_c).bfm_config.expected_response := SLVERR;
            axilite_read(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * addr, 16), msg);
            await_completion(AXILITE_VVCT, Axi_c, 1 ms);
            shared_axilite_vvc_config(Axi_c).bfm_config.expected_response := OKAY;
            clk(1);
            check_value(TbRdRespLast, "10", ERROR, msg & ": SLVERR");
            check_value(TbRdLatLast >= Timeout_c and TbRdLatLast <= Timeout_c + 8, ERROR,
                        msg & ": answered " & to_string(TbRdLatLast) & " cycles after the read, within " &
                        "ReadTimeoutClks_g (" & to_string(Timeout_c) & ") + 8");
            seqNote(msg & ": SLVERR " & to_string(TbRdLatLast) & " cycles after the read address handshake");
        end procedure;

        -- Register image read with the RW registers of TC-HI-02
        type RegList_t is array (natural range <>) of natural;

        type MaskList_t is array (natural range <>) of std_logic_vector(31 downto 0);

        constant RwRegs_c : RegList_t  := (RegControl_c, RegRespTime_c, RegTermCond_c, RegVector_c, RegBit_c,
                                           RegLogRdIdx_c, RegIrqEnable_c, RegBcControl_c, RegBcFrames_c,
                                           RegBcFrameTime_c, RegBcTickTimeout_c, RegBcTsDelay_c, RegBcLatchTime_c,
                                           RegBcTimeout_c, RegBcGap_c, RegBcTables_c, RegBcRtBus_c, RegBcFrameRsvd_c,
                                           RegBmControl_c, RegBmTimeout_c, RegBmRingBase_c, RegBmRingSize_c,
                                           RegBmFilterBase_c, RegBmReadIndex_c, RegBmIrqLevel_c, RegDbtControl_c,
                                           RegDbtRingBase_c, RegDbtRingSize_c, RegDbtReadIndex_c, RegDbtAcqBase_c,
                                           RegDbtAcqSubmit_c);
        constant RwMask_c : MaskList_t := (CtrlMsk_c, x"0000FFFF", x"0000000F", x"0000FFFF", x"0000FF00",
                                           x"000000FF", FlagsAll_c, x"0000000F", x"000001FF", x"000FFFFF",
                                           x"00FFFFFF", x"0000FFFF", x"000003FF", x"0000FFFF", x"0000FFFF",
                                           x"00FF1FFF", x"FFFFFFFF", x"000000FF", x"0000000F", x"0000FFFF",
                                           x"00001FFF", x"00003FFF", x"00001F00", x"00001FFF", x"00001FFF",
                                           x"00001F03", x"00001FFF", x"00003FFF", x"00001FFF", x"00001FFF",
                                           x"00003FFF");
        constant RoRegs_c : RegList_t  := (RegId_c, RegRtAddress_c, RegRtStatus_c, RegRtLastCmd_c, RegRtFrame_c,
                                           RegTxInUse_c, RegBusStatus_c, RegCoreStatus_c, RegLogWrIdx_c,
                                           RegSyncData_c, RegEccProtocol_c, RegEccHost_c, RegEccScrub_c,
                                           RegBcStatus_c, RegBcFrameCount_c, RegBmStatus_c, RegBmWriteIndex_c,
                                           RegBmLost_c, RegDbtStatus_c, RegDbtCounts_c, RegDbtWriteIndex_c,
                                           RegDbtLost_c);
        constant NoRegs_c : RegList_t  := (16#00F4#, 16#00F8#, 16#00FC#, 16#0100#, 16#1000#, 16#4000#, 16#7FFC#);

        -- BC configuration registers (TC-HI-15): writable bits and reset values
        constant BcRegs_c  : RegList_t  := (RegBcControl_c, RegBcFrames_c, RegBcFrameTime_c, RegBcTickTimeout_c,
                                            RegBcTsDelay_c, RegBcLatchTime_c, RegBcTimeout_c, RegBcGap_c,
                                            RegBcTables_c, RegBcRtBus_c, RegBcFrameRsvd_c);
        constant BcMask_c  : MaskList_t := (x"0000000F", x"000001FF", x"000FFFFF", x"00FFFFFF", x"0000FFFF",
                                            x"000003FF", x"0000FFFF", x"0000FFFF", x"00FF1FFF", x"FFFFFFFF",
                                            x"000000FF");
        constant BcReset_c : MaskList_t := (x"00000000", x"00000008", std_logic_vector(to_unsigned(125000, 32)),
                                            std_logic_vector(to_unsigned(1010000, 32)),
                                            std_logic_vector(to_unsigned(1000, 32)),
                                            std_logic_vector(to_unsigned(200, 32)),
                                            std_logic_vector(to_unsigned(Bc18_c, 32)),
                                            std_logic_vector(to_unsigned(Bc4_c, 32)), x"00180200", x"00000000",
                                            x"00000000");
        -- Bits of BC_COMMAND in the order of TbCmdBc: start, stop, tick, fail-safe release of bus A and B
        constant BcCmd_c   : RegList_t := (0, 1, 2, 4, 5);

        -- BM configuration registers (TC-HI-17): writable bits and reset values
        constant BmRegs_c  : RegList_t  := (RegBmControl_c, RegBmTimeout_c, RegBmRingBase_c, RegBmRingSize_c,
                                            RegBmFilterBase_c, RegBmReadIndex_c, RegBmIrqLevel_c);
        constant BmMask_c  : MaskList_t := (x"0000000F", x"0000FFFF", x"00001FFF", x"00003FFF", x"00001F00",
                                            x"00001FFF", x"00001FFF");
        constant BmReset_c : MaskList_t := (x"0000000C", std_logic_vector(to_unsigned(Bc18_c, 32)), x"00000300",
                                            std_logic_vector(to_unsigned(1280, 32)), x"00000200", x"00000000",
                                            std_logic_vector(to_unsigned(640, 32)));

        -- Configuration registers of DB-1 (TC-HI-19): writable bits and reset values
        constant DbtRegs_c  : RegList_t  := (RegDbtControl_c, RegDbtRingBase_c, RegDbtRingSize_c, RegDbtReadIndex_c,
                                             RegDbtAcqBase_c, RegDbtAcqSubmit_c);
        constant DbtMask_c  : MaskList_t := (x"00001F03", x"00001FFF", x"00003FFF", x"00001FFF", x"00001FFF",
                                             x"00003FFF");
        constant DbtReset_c : MaskList_t := (x"00000B00", x"00000200", x"00000400", x"00000000", x"00000600",
                                             x"00000000");

        variable Snap_v   : MaskList_t(RwRegs_c'range);
        variable DbtImg_v : MaskList_t(DbtRegs_c'range);
        variable Img_v    : MaskList_t(BcRegs_c'range);
        variable BmImg_v  : MaskList_t(BmRegs_c'range);

        -- Configuration inputs of the BC against the images of BcRegs_c
        procedure checkBcCfg (msg : string) is
        begin
            check_value(TbCfgBcProfile, Img_v(0)(1 downto 0), ERROR, msg & ": Cfg_BcProfile");
            check_value(TbCfgBcTimeSync, Img_v(0)(2), ERROR, msg & ": Cfg_BcTimeSync");
            check_value(TbCfgBcTickSrc, Img_v(0)(3), ERROR, msg & ": Cfg_BcTickSrc");
            check_value(TbCfgBcFrames, Img_v(1)(8 downto 0), ERROR, msg & ": Cfg_BcFrames");
            check_value(TbCfgBcFrameTime, Img_v(2)(19 downto 0), ERROR, msg & ": Cfg_BcFrameTime");
            check_value(TbCfgBcTickTimeout, Img_v(3)(23 downto 0), ERROR, msg & ": Cfg_BcTickTimeout");
            check_value(TbCfgBcTsDelay, Img_v(4)(15 downto 0), ERROR, msg & ": Cfg_BcTsDelay");
            check_value(TbCfgBcLatchTime, Img_v(5)(9 downto 0), ERROR, msg & ": Cfg_BcLatchTime");
            check_value(TbCfgBcTimeout, Img_v(6)(15 downto 0), ERROR, msg & ": Cfg_BcTimeout");
            check_value(TbCfgBcGap, Img_v(7)(15 downto 0), ERROR, msg & ": Cfg_BcGap");
            check_value(TbCfgBcFrameTable, Img_v(8)(12 downto 0), ERROR, msg & ": Cfg_BcFrameTable");
            check_value(TbCfgBcStatusTable, Img_v(8)(23 downto 16), ERROR, msg & ": Cfg_BcStatusTable");
            check_value(TbCfgBcRtBus, Img_v(9), ERROR, msg & ": Cfg_BcRtBus");
            check_value(TbCfgBcFrameRsvd, Img_v(10)(7 downto 0), ERROR, msg & ": Cfg_BcFrameRsvd");
            check_value(TbCmdBc, "00000", ERROR, msg & ": BC commands idle");
        end procedure;

        -- Configuration inputs of DB-1 against the images of DbtRegs_c
        procedure checkDbtCfg (msg : string) is
        begin
            check_value(TbCfgDbtEn, DbtImg_v(0)(0), ERROR, msg & ": Cfg_DbtEn");
            check_value(TbCfgDbtM1En, DbtImg_v(0)(1), ERROR, msg & ": Cfg_DbtM1En");
            check_value(TbCfgDbtM1Sa, DbtImg_v(0)(12 downto 8), ERROR, msg & ": Cfg_DbtM1Sa");
            check_value(TbCfgDbtRingBase, DbtImg_v(1)(12 downto 0), ERROR, msg & ": Cfg_DbtRingBase");
            check_value(TbCfgDbtRingSize, DbtImg_v(2)(13 downto 0), ERROR, msg & ": Cfg_DbtRingSize");
            check_value(TbCfgDbtRdIdx, DbtImg_v(3)(12 downto 0), ERROR, msg & ": Cfg_DbtRdIdx");
            check_value(TbCfgDbtAcqBase, DbtImg_v(4)(12 downto 0), ERROR, msg & ": Cfg_DbtAcqBase");
            check_value(TbCfgDbtAcqSize, DbtImg_v(5)(11 downto 0), ERROR, msg & ": Cfg_DbtAcqSize");
            check_value(TbCfgDbtAcqQos, DbtImg_v(5)(12), ERROR, msg & ": Cfg_DbtAcqQos");
            check_value(TbCfgDbtAcqMode, DbtImg_v(5)(13), ERROR, msg & ": Cfg_DbtAcqMode");
            check_value(TbCmdDbt(2 downto 1), "00", ERROR, msg & ": commands of DB-1 idle");
        end procedure;

        -- Configuration inputs of the BM against the images of BmRegs_c
        procedure checkBmCfg (msg : string) is
        begin
            check_value(TbCfgBmEn, BmImg_v(0)(0), ERROR, msg & ": Cfg_BmEn");
            check_value(TbCfgBmFilter, BmImg_v(0)(1), ERROR, msg & ": Cfg_BmFilter");
            check_value(TbCfgBmOutside, BmImg_v(0)(2), ERROR, msg & ": Cfg_BmOutside");
            check_value(TbCfgBmActivity, BmImg_v(0)(3), ERROR, msg & ": Cfg_BmActivity");
            check_value(TbCfgBmTimeout, BmImg_v(1)(15 downto 0), ERROR, msg & ": Cfg_BmTimeout");
            check_value(TbCfgBmRingBase, BmImg_v(2)(12 downto 0), ERROR, msg & ": Cfg_BmRingBase");
            check_value(TbCfgBmRingSize, BmImg_v(3)(13 downto 0), ERROR, msg & ": Cfg_BmRingSize");
            check_value(TbCfgBmFilterBase, BmImg_v(4)(12 downto 0), ERROR, msg & ": Cfg_BmFilterBase");
            check_value(TbCfgBmRdIdx, BmImg_v(5)(12 downto 0), ERROR, msg & ": Cfg_BmRdIdx");
            check_value(TbCfgBmIrqLevel, BmImg_v(6)(12 downto 0), ERROR, msg & ": Cfg_BmIrqLevel");
            check_value(TbCmdBmLostClr, '0', ERROR, msg & ": BM command idle");
        end procedure;

        -- A write of BC_COMMAND: one pulse of one cycle on each command of the written bits, none on the others
        procedure bcCommand (
            data : std_logic_vector(31 downto 0);
            msg  : string) is
        begin
            Cyc_v := TbCmdBcCyc;
            Pls_v := TbCmdBcPls;
            regWrite(RegBcCommand_c, data);

            for k in BcCmd_c'range loop
                if data(BcCmd_c(k)) = '1' then
                    check_value(TbCmdBcCyc(k) - Cyc_v(k), 1, ERROR, msg & ": command " & to_string(k) & " one cycle");
                    check_value(TbCmdBcPls(k) - Pls_v(k), 1, ERROR, msg & ": command " & to_string(k) & " one pulse");
                else
                    check_value(TbCmdBcCyc(k) - Cyc_v(k), 0, ERROR, msg & ": no command " & to_string(k));
                end if;
            end loop;

            regCheck(RegBcCommand_c, x"00000000", msg & ": BC_COMMAND reads 0");
        end procedure;

        procedure snapshot is
        begin

            for i in RwRegs_c'range loop
                regRead(RwRegs_c(i), Snap_v(i));
            end loop;

        end procedure;

        procedure checkSnapshot (msg : string) is
        begin

            for i in RwRegs_c'range loop
                regCheck(RwRegs_c(i), Snap_v(i), msg & ": register 0x" & to_hstring(to_unsigned(RwRegs_c(i), 16)));
            end loop;

        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        test_runner_setup(runner, runner_cfg);
        -- Only the aligned notes of the sequence: a log at a fraction of a nanosecond (16 MHz, 400 MHz) raises a
        -- TB_WARNING
        disable_log_msg(ALL_MESSAGES);
        enable_log_msg(ID_SEQUENCER);
        set_alert_stop_limit(ERROR, 0);
        await_uvvm_initialization(VOID);
        disable_log_msg(AXILITE_VVCT, Axi_c, ALL_MESSAGES);
        seqNote("o1553_host_tb: " & to_string(ClkFreqHz_g / 1_000_000) & " MHz, MemLatency " &
                to_string(MemLat_c) & ", scrub period " & to_string(ScrubPeriodUs_g) & " us");

        while test_suite loop

            if run("test_reset_init") then

                -- TC-HI-01: accesses during the initialisation, reset values, initial memory content
                wait until rising_edge(TbClk);
                TbRstIn <= '1';
                clk(5);
                TbRstIn <= '0';
                wait until TbRst = '0' for 50 * Period_c;
                check_value(TbInitDone, '0', ERROR, "Mem_InitDone '0' after the reset");
                -- The protocol engine reads (unchecked) while the memory is initialised
                TbReqWrites <= false;
                TbReqCheck  <= false;
                reqMode(TbReqRt);
                regCheck(RegCoreStatus_c, CoreStatus_c and not x"00000001",
                         "CORE_STATUS.INIT_DONE during the initialisation");

                -- Host accesses during the initialisation are answered; the write of the last word is overwritten by
                -- the initialisation, which reaches that word last
                for i in 0 to 19 loop
                    regRead(Win_c + 4 * (i * 397), Rd_v);
                end loop;

                regWrite(Win_c + 4 * (TbMemWords_c - 1), x"0000ABCD");
                check_value(TbInitDone, '0', ERROR, "host accesses issued during the initialisation");
                wait until TbInitDone = '1' for 3 * TbMemWords_c * Period_c;
                check_value(TbInitDone, '1', ERROR, "initialisation done");
                reqMode(TbReqOff);
                TbReqWrites <= true;
                TbReqCheck  <= true;
                check_value(TbCovProtInit, ERROR, "coverage: protocol request during the initialisation");
                check_value(TbCovHostInit, ERROR, "coverage: host access during the initialisation");
                check_value(TbCovProtHostInit, ERROR, "coverage: protocol request, host access and initialisation");
                TbRef_v.init;
                checkResetRegs("after the reset");

                -- Initial content: default tables of the specification (section 6), 0 elsewhere, through the window
                -- and through the protocol port
                for blk in 0 to TbMemWords_c / 256 - 1 loop

                    for i in blk * 256 to blk * 256 + 255 loop
                        axilite_check(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * i, 16), x"0000" & tbInitWord(i),
                                      "initial content of word 0x" & to_hstring(to_unsigned(i, 16)));
                    end loop;

                    await_completion(AXILITE_VVCT, Axi_c, 10 ms);
                end loop;

                sweep(0, TbMemWords_c - 1, "initial content");

            elsif run("test_registers") then

                -- TC-HI-02: RW fields with walking ones and zeros and byte enables, RO fields, W1 fields, addresses
                -- without a register
                dutReset;

                for r in RwRegs_c'range loop

                    for b in 0 to 31 loop
                        if RwMask_c(r)(b) = '1' then
                            Exp_v    := (others => '0');
                            Exp_v(b) := '1';
                            regWrite(RwRegs_c(r), Exp_v);
                            regCheck(RwRegs_c(r), Exp_v, "walking one, bit " & to_string(b));
                            regWrite(RwRegs_c(r), not Exp_v);
                            regCheck(RwRegs_c(r), RwMask_c(r) and not Exp_v, "walking zero, bit " & to_string(b));
                        end if;
                    end loop;

                    -- Byte enables: only the enabled byte changes
                    for k in 0 to 3 loop
                        regWrite(RwRegs_c(r), x"00000000");
                        Exp_v                         := (others => '0');
                        Exp_v(8 * k + 7 downto 8 * k) := x"FF";
                        regWrite(RwRegs_c(r), x"FFFFFFFF", std_logic_vector(to_unsigned(2 ** k, 4)));
                        regCheck(RwRegs_c(r), RwMask_c(r) and Exp_v, "byte enable " & to_string(k));
                        regWrite(RwRegs_c(r), x"00000000", std_logic_vector(to_unsigned(2 ** k, 4)));
                        regCheck(RwRegs_c(r), x"00000000", "byte enable " & to_string(k) & " cleared");
                    end loop;

                end loop;

                -- RO fields: a write changes nothing (state inputs at fixed values)
                dutReset;
                TbStatAddr       <= "10101";
                TbStatAddrValid  <= '1';
                TbStatStatusWord <= x"A5C3";
                TbStatLastCmd    <= x"3C5A";
                TbStatFrame      <= x"96";
                TbStatTxInUse    <= '1';
                TbStatTxInUseSa  <= "01101";
                TbStatTxEn       <= "10";
                clk(2);

                for r in RoRegs_c'range loop
                    regRead(RoRegs_c(r), Rd_v);
                    regWrite(RoRegs_c(r), x"FFFFFFFF");
                    regCheck(RoRegs_c(r), Rd_v, "read only register 0x" & to_hstring(to_unsigned(RoRegs_c(r), 16)));
                end loop;

                regRead(RegTimeTag_c, Rd_v);
                regWrite(RegTimeTag_c, x"FFFFFFFF");
                regRead(RegTimeTag_c, Rd2_v);
                check_value(unsigned(Rd2_v) >= unsigned(Rd_v) and unsigned(Rd2_v) - unsigned(Rd_v) < 100, ERROR,
                            "TIME_TAG not written");
                passes(Cnt_v);
                regWrite(RegScrubPasses_c, x"FFFFFFFF");
                passes(Cnt2_v);
                check_value((Cnt2_v - Cnt_v) mod 65536 < 10, ERROR, "SCRUB_PASSES not written");
                -- W1: reads 0, one pulse of one cycle per written one
                Cnt_v := TbAddrCheckCyc;
                regWrite(RegCommand_c, x"FFFFFFFF");
                regCheck(RegCommand_c, x"00000000", "COMMAND reads 0");
                check_value(TbAddrCheckCyc - Cnt_v, 1, ERROR, "COMMAND.ADDR_CHECK: one pulse of one cycle");
                -- Addresses without a register: read 0, writes without effect, no pulse
                snapshot;
                Cnt_v  := TbAddrCheckCyc;
                Cnt2_v := TbBitClrCyc + TbHealthSetCyc;

                for r in NoRegs_c'range loop
                    regWrite(NoRegs_c(r), x"FFFFFFFF");
                    regCheck(NoRegs_c(r), x"00000000", "no register at 0x" & to_hstring(to_unsigned(NoRegs_c(r), 16)));
                end loop;

                checkSnapshot("writes to addresses without a register");
                check_value(TbAddrCheckCyc - Cnt_v + TbBitClrCyc + TbHealthSetCyc - Cnt2_v, 0, ERROR,
                            "no command pulse from addresses without a register");
                -- Register accesses leave the buffer memory unchanged
                sweep(0, TbMemWords_c - 1, "memory after the register accesses");

            elsif run("test_configuration") then

                -- TC-HI-03: every configuration field drives its output and only that output
                dutReset;
                checkCfg(CtrlRst_c, std_logic_vector(to_unsigned(Resp6_c, 16)), "0000", x"0000", x"00", "reset");

                for b in 0 to 31 loop
                    if CtrlMsk_c(b) = '1' then
                        Exp_v    := CtrlRst_c;
                        Exp_v(b) := not Exp_v(b);
                        regWrite(RegControl_c, Exp_v);
                        checkCfg(Exp_v, std_logic_vector(to_unsigned(Resp6_c, 16)), "0000", x"0000", x"00",
                                 "CONTROL bit " & to_string(b));
                    end if;
                end loop;

                regWrite(RegControl_c, CtrlRst_c);
                regWrite(RegRespTime_c, x"FFFF5A3C");
                checkCfg(CtrlRst_c, x"5A3C", "0000", x"0000", x"00", "RESP_TIME");
                regWrite(RegRespTime_c, std_logic_vector(to_unsigned(Resp6_c, 32)));

                for b in 0 to 3 loop
                    Exp_v    := (others => '0');
                    Exp_v(b) := '1';
                    regWrite(RegTermCond_c, Exp_v);
                    checkCfg(CtrlRst_c, std_logic_vector(to_unsigned(Resp6_c, 16)), Exp_v(3 downto 0), x"0000",
                             x"00", "TERM_COND bit " & to_string(b));
                end loop;

                regWrite(RegTermCond_c, x"00000000");
                regWrite(RegVector_c, x"0000C35A");
                checkCfg(CtrlRst_c, std_logic_vector(to_unsigned(Resp6_c, 16)), "0000", x"C35A", x"00", "VECTOR");
                regWrite(RegVector_c, x"00000000");

                for b in 8 to 15 loop
                    Exp_v    := (others => '0');
                    Exp_v(b) := '1';
                    regWrite(RegBit_c, Exp_v);
                    checkCfg(CtrlRst_c, std_logic_vector(to_unsigned(Resp6_c, 16)), "0000", x"0000",
                             Exp_v(15 downto 8), "BIT.HOST bit " & to_string(b));
                end loop;

            elsif run("test_status") then

                -- TC-HI-04: every status field shows its input
                dutReset;

                for n in 0 to 19 loop
                    if n = 0 then
                        D16_v := x"0000";
                    elsif n = 1 then
                        D16_v := x"FFFF";
                    else
                        rnd16(D16_v);
                    end if;
                    TbStatAddr         <= D16_v(4 downto 0);
                    TbStatAddrValid    <= D16_v(5);
                    TbStatAddrErr      <= D16_v(7 downto 6);
                    TbStatTfInhibit    <= D16_v(8);
                    TbStatMsgActive    <= D16_v(9);
                    TbStatTxInUse      <= D16_v(10);
                    TbStatTxInUseBuf   <= D16_v(11);
                    TbStatTxInUsePend  <= D16_v(12);
                    TbStatTxInUseSa    <= D16_v(15 downto 11);
                    TbStatTxEn         <= D16_v(1 downto 0);
                    TbStatShutdown     <= D16_v(3 downto 2);
                    TbStatFailSafe     <= D16_v(14 downto 13);
                    TbStatFrame        <= D16_v(12 downto 5);
                    TbStatStatusWord   <= D16_v;
                    TbStatLastCmd      <= not D16_v;
                    TbStatHealth       <= D16_v(7 downto 0) & D16_v(15 downto 8);
                    TbStatBit          <= D16_v(3 downto 0) & D16_v(15 downto 4);
                    clk(2);
                    regCheck(RegRtAddress_c, x"00000" & '0' & TbStatAddrErr(1) & TbStatAddrErr(0) & TbStatAddrValid &
                             "000" & TbStatAddr, "RT_ADDRESS");
                    Exp_v              := (others => '0');
                    Exp_v(15 downto 0) := TbStatStatusWord;
                    Exp_v(16)          := TbStatTfInhibit;
                    Exp_v(17)          := TbStatMsgActive;
                    regCheck(RegRtStatus_c, Exp_v, "RT_STATUS");
                    regCheck(RegRtLastCmd_c, x"0000" & TbStatLastCmd, "RT_LAST_CMD");
                    regCheck(RegRtFrame_c, x"000000" & TbStatFrame, "RT_FRAME");
                    regCheck(RegTxInUse_c, x"000000" & TbStatTxInUse & TbStatTxInUsePend & TbStatTxInUseBuf &
                             TbStatTxInUseSa, "TX_IN_USE");
                    regCheck(RegBusStatus_c, x"000000" & "00" & TbStatFailSafe & TbStatShutdown & TbStatTxEn,
                             "BUS_STATUS");
                    regCheck(RegBit_c, x"000000" & TbStatBit(7 downto 0), "BIT.FAULTS");
                    regCheck(RegHealth_c, x"0000" & TbStatHealth, "HEALTH");
                end loop;

            elsif run("test_commands") then

                -- TC-HI-05: command pulses of COMMAND, BIT and HEALTH
                dutReset;
                Cnt_v := TbAddrCheckPls;
                N_v   := TbAddrCheckCyc;
                regWrite(RegCommand_c, x"00000001");
                -- A pulse held beyond one cycle shows in the count of the cycles
                clk(5);
                check_value(TbAddrCheckPls - Cnt_v, 1, ERROR, "ADDR_CHECK: one pulse");
                check_value(TbAddrCheckCyc - N_v, 1, ERROR, "ADDR_CHECK: of one cycle");
                regWrite(RegCommand_c, x"00000000");
                regWrite(RegCommand_c, x"00000001", "1110");
                regWrite(RegCommand_c, x"00000002");
                check_value(TbAddrCheckPls - Cnt_v, 1, ERROR, "ADDR_CHECK: no pulse for 0, a disabled byte, ECC_CLR");
                -- BIT: W1C of FAULTS through Cfg_BitClr, RW of HOST
                TbStatBit <= x"00FF";
                clk(2);
                regCheck(RegBit_c, x"000000FF", "BIT.FAULTS from the BIT word");
                Cnt_v     := TbBitClrPls;
                N_v       := TbBitClrCyc;
                regWrite(RegBit_c, x"0000A5A5");
                -- A pulse held beyond one cycle shows in the count of the cycles
                clk(5);
                check_value(TbBitClrPls - Cnt_v, 1, ERROR, "BIT: one Cfg_BitClr pulse");
                check_value(TbBitClrCyc - N_v, 1, ERROR, "BIT: of one cycle");
                check_value(TbBitClrOr, x"A5", ERROR, "BIT: the written ones on Cfg_BitClr");
                check_value(TbCfgBitHost, x"A5", ERROR, "BIT.HOST on Cfg_BitHost");
                regWrite(RegBit_c, x"00003CFF", "0010");
                check_value(TbBitClrPls - Cnt_v, 1, ERROR, "BIT: no pulse with byte 0 disabled");
                check_value(TbCfgBitHost, x"3C", ERROR, "BIT.HOST with byte 1 enabled");
                regCheck(RegBit_c, x"00003CFF", "BIT read");
                -- HEALTH: W1S through Cfg_HealthSet, reads the health word
                TbStatHealth <= x"BEEF";
                clk(2);
                regCheck(RegHealth_c, x"0000BEEF", "HEALTH reads the health word");
                Cnt_v        := TbHealthSetPls;
                N_v          := TbHealthSetCyc;
                regWrite(RegHealth_c, x"FFFF1234");
                -- A pulse held beyond one cycle shows in the count of the cycles
                clk(5);
                check_value(TbHealthSetPls - Cnt_v, 1, ERROR, "HEALTH: one Cfg_HealthSet pulse");
                check_value(TbHealthSetCyc - N_v, 1, ERROR, "HEALTH: of one cycle");
                check_value(TbHealthSetOr, x"1234", ERROR, "HEALTH: the written ones");
                regWrite(RegHealth_c, x"00008001", "0010");
                check_value(TbHealthSetPls - Cnt_v, 2, ERROR, "HEALTH: pulse with byte 1 enabled");
                check_value(TbHealthSetOr, x"9234", ERROR, "HEALTH: only the enabled byte");
                regWrite(RegHealth_c, x"00000000");
                check_value(TbHealthSetPls - Cnt_v, 2, ERROR, "HEALTH: no pulse for 0");

            elsif run("test_memory_window") then

                -- TC-HI-06: every word through the window, upper bits, byte enables, back to back, read after write
                dutReset;
                snapshot;

                -- Pre-fill with a different pattern through the protocol port
                for blk in 0 to TbMemWords_c / 256 - 1 loop

                    for i in blk * 256 to blk * 256 + 255 loop
                        TbDirAddr  <= i;
                        TbDirWrite <= '1';
                        TbDirData  <= tbPattern(i, 1);
                        TbDirReq   <= not TbDirReq;
                        wait until TbDirAck'event for 100 * Period_c;
                    end loop;

                end loop;

                sweep(0, TbMemWords_c - 1, "pre-fill");

                -- Writes of every word back to back, bits 31 to 16 set
                for blk in 0 to TbMemWords_c / 256 - 1 loop

                    for i in blk * 256 to blk * 256 + 255 loop
                        axilite_write(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * i, 16),
                                      tbPattern(i, 3) & tbPattern(i, 2), "write");
                        TbRef_v.write(i, tbPattern(i, 2));
                    end loop;

                    await_completion(AXILITE_VVCT, Axi_c, 10 ms);
                end loop;

                -- Reads of every word back to back: bits 31 to 16 are 0
                for blk in 0 to TbMemWords_c / 256 - 1 loop

                    for i in blk * 256 to blk * 256 + 255 loop
                        axilite_check(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * i, 16), x"0000" & tbPattern(i, 2),
                                      "word 0x" & to_hstring(to_unsigned(i, 16)));
                    end loop;

                    await_completion(AXILITE_VVCT, Axi_c, 10 ms);
                end loop;

                sweep(0, TbMemWords_c - 1, "after the host writes");
                -- Window accesses leave the registers unchanged
                checkSnapshot("registers after the window accesses");
                check_value(TbAddrCheckCyc + TbBitClrCyc + TbHealthSetCyc, 0, ERROR,
                            "no command pulse from window accesses");

                -- Byte enables: a write needs bytes 1 and 0
                for k in 0 to 15 loop
                    N_v   := 16#1000# + 37 * k;
                    D16_v := tbPattern(N_v, 4);
                    regWrite(Win_c + 4 * N_v, x"FFFF" & D16_v, std_logic_vector(to_unsigned(k, 4)));
                    if k mod 4 = 3 then
                        TbRef_v.write(N_v, D16_v);
                    end if;
                    memCheck(N_v, "byte enables " & to_hstring(to_unsigned(k, 4)));
                end loop;

                -- Read right after a write of the same word
                for k in 0 to 31 loop
                    N_v := 16#0800# + 131 * k;
                    memWrite(N_v, tbPattern(N_v, 5));
                    memCheck(N_v, "read after write");
                end loop;

            elsif run("test_arbitration") then

                -- TC-HI-07: the protocol engine in 0x0000 to 0x0FFF with the RT shapes, then runs of 16 requests
                -- in 64 cycles, then a request in every cycle; the host back to back in 0x1000 to 0x1FFF (writes
                -- into one half while reading the other, every fourth round only writes); every request of the
                -- protocol engine accepted within one cycle (requester model), every host write in the memory
                dutReset;
                reqMode(TbReqRt, 0, 16#0FFF#);
                TbRdLatClr <= not TbRdLatClr;

                for round in 0 to 23 loop

                    if round = 8 then
                        reqMode(TbReqBurst, 0, 16#0FFF#);
                    elsif round = 16 then
                        -- Denser than any protocol engine: the host access still takes its cycle
                        reqMode(TbReqHog, 0, 16#0FFF#);
                    end if;

                    for k in 0 to 63 loop
                        rnd(0, 16#07FF#, N_v);
                        N_v := 16#1000# + (round mod 2) * 16#0800# + N_v;
                        axilite_write(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * N_v, 16),
                                      x"0000" & tbPattern(N_v, 10 + round), "host write");
                        TbRef_v.write(N_v, tbPattern(N_v, 10 + round));
                        if round > 0 and round mod 4 /= 3 then
                            rnd(0, 16#07FF#, N_v);
                            N_v := 16#1000# + ((round + 1) mod 2) * 16#0800# + N_v;
                            axilite_check(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * N_v, 16),
                                          x"0000" & TbRef_v.read(N_v), "host read of word 0x" &
                                          to_hstring(to_unsigned(N_v, 16)));
                        end if;
                    end loop;

                    await_completion(AXILITE_VVCT, Axi_c, 10 ms);
                end loop;

                reqMode(TbReqOff);
                seqNote("host reads: longest " & to_string(TbRdLatMax) & " cycles; protocol requests " &
                        to_string(TbReqAcc) & ", " & to_string(TbReqWaits) & " of them waited, longest wait " &
                        to_string(TbReqWaitMax) & " cycle");
                check_value(TbRdLatMax <= 64, ERROR, "every host read answered within 64 cycles (" &
                            to_string(TbRdLatMax) & ")");
                check_value(TbReqWaitMax, 1, ERROR, "a protocol request waits at most one cycle, and some waited");
                check_value(TbCovProtHost, ERROR, "coverage: protocol request with a host access in progress");
                sweep(0, TbMemWords_c - 1, "content after the traffic");

            elsif run("test_errors") then

                -- TC-HI-08: single and double errors of the host and the protocol reads, scrubber, counters
                dutReset;
                regWrite(RegControl_c, CtrlRst_c and not x"00000020");
                clk(50);
                -- Single error in a data bit and in a parity bit, double error in data bits and in parity bits
                injArm(tbDataPos(0), tbDataPos(0));
                memWrite(16#1100#, x"1234");
                TbRef_v.setErr(16#1100#, TbMemSingle);
                injArm(1, 1);
                memWrite(16#1101#, x"5678");
                TbRef_v.setErr(16#1101#, TbMemSingle);
                injArm(tbDataPos(0), tbDataPos(1));
                memWrite(16#1102#, x"9ABC");
                TbRef_v.setErr(16#1102#, TbMemDouble);
                injArm(2, 4);
                memWrite(16#1103#, x"DEF0");
                TbRef_v.setErr(16#1103#, TbMemDouble);
                memWrite(16#1105#, x"2468");
                -- Single errors: corrected data, OKAY, counted per source
                memCheck(16#1100#, "host read, single error in a data bit");
                memCheck(16#1101#, "host read, single error in a parity bit");
                regCheck(RegEccHost_c, x"00000002", "ECC_HOST: 2 single errors");
                regCheck(RegEccHost_c, x"00000000", "ECC_HOST cleared by its read");
                checkFlags("0010000000", "ECC_SEC");
                regWrite(RegIrqFlags_c, x"00000080");
                checkFlags("0000000000", "ECC_SEC cleared");
                dirRead(16#1100#, D16_v, Ded_v);
                dirRead(16#1101#, D16_v, Ded_v);
                regCheck(RegEccProtocol_c, x"00000002", "ECC_PROTOCOL: 2 single errors");
                regCheck(RegEccProtocol_c, x"00000000", "ECC_PROTOCOL cleared by its read");
                checkFlags("0010000000", "ECC_SEC of the protocol reads");
                regWrite(RegIrqFlags_c, x"00000080");
                -- Double errors of host reads: SLVERR by the read time-out; the protocol engine keeps running
                Cnt_v  := TbDedEvtPls;
                N_v    := TbDedEvtCyc;
                reqMode(TbReqRt, 0, 16#0FFF#);
                Cnt2_v := TbReqAcc;
                readDed(16#1102#, "host read, double error in data bits");
                check_value(TbReqAcc > Cnt2_v + 4, ERROR, "protocol requests served during the read time-out");
                memCheck(16#1105#, "host read after the time-out");
                check_value(TbRdLatLast <= 64, ERROR, "next host read answered normally");
                readDed(16#1103#, "host read, double error in parity bits");
                reqMode(TbReqOff);
                check_value(TbDedEvtPls - Cnt_v, 2, ERROR, "Ecc_DedEvent: one pulse per double error");
                check_value(TbDedEvtCyc - N_v, 2, ERROR, "Ecc_DedEvent: one cycle each");
                regCheck(RegEccHost_c, x"00020000", "ECC_HOST: 2 double errors");
                checkFlags("0100000000", "ECC_DED");
                regWrite(RegIrqFlags_c, x"00000100");
                -- Double errors of protocol reads: flagged on Mem_Rsp_Ded (checked by the requester model)
                dirRead(16#1102#, D16_v, Ded_v);
                check_value(Ded_v, '1', ERROR, "Mem_Rsp_Ded, double error in data bits");
                dirRead(16#1103#, D16_v, Ded_v);
                check_value(Ded_v, '1', ERROR, "Mem_Rsp_Ded, double error in parity bits");
                check_value(TbDedEvtPls - Cnt_v, 4, ERROR, "Ecc_DedEvent of the protocol reads");
                regCheck(RegEccProtocol_c, x"00020000", "ECC_PROTOCOL: 2 double errors");
                checkFlags("0100000000", "ECC_DED of the protocol reads");
                regWrite(RegIrqFlags_c, x"00000100");
                -- Scrubber: writes the single errors back, counts the double errors without writing them
                regWrite(RegControl_c, CtrlRst_c);
                waitPasses(2, "scrubber enabled");
                regWrite(RegControl_c, CtrlRst_c and not x"00000020");
                clk(50);
                regRead(RegEccScrub_c, Rd_v);
                check_value(Rd_v(15 downto 0), x"0002", ERROR, "ECC_SCRUB: the 2 single errors");
                check_value(unsigned(Rd_v(31 downto 16)) >= 2, ERROR, "ECC_SCRUB: the double errors at least once");
                TbRef_v.setErr(16#1100#, TbMemOk);
                TbRef_v.setErr(16#1101#, TbMemOk);
                memCheck(16#1100#, "after the scrubber");
                memCheck(16#1101#, "after the scrubber");
                regCheck(RegEccHost_c, x"00000000", "single errors written back by the scrubber");
                dirRead(16#1102#, D16_v, Ded_v);
                check_value(Ded_v, '1', ERROR, "double error not written back by the scrubber");
                checkFlags("0110000000", "ECC_SEC and ECC_DED of the scrubber and the protocol read");
                regWrite(RegIrqFlags_c, x"00000180");
                -- SCRUB_EN = '0' stops the scrubber
                passes(Cnt_v);
                wait for 3 ms;
                passes(Cnt2_v);
                check_value(Cnt2_v, Cnt_v, ERROR, "no scrub pass with SCRUB_EN = '0'");
                -- ECC_CLR clears every counter
                dirRead(16#1102#, D16_v, Ded_v);
                injArm(tbDataPos(15), tbDataPos(15));
                memWrite(16#1104#, x"0F0F");
                TbRef_v.setErr(16#1104#, TbMemSingle);
                memCheck(16#1104#, "single error for ECC_CLR");
                regWrite(RegControl_c, CtrlRst_c);
                waitPasses(1, "scrub pass for ECC_CLR");
                regWrite(RegControl_c, CtrlRst_c and not x"00000020");
                clk(50);
                regWrite(RegCommand_c, x"00000002");
                regCheck(RegEccProtocol_c, x"00000000", "ECC_PROTOCOL cleared by ECC_CLR");
                regCheck(RegEccHost_c, x"00000000", "ECC_HOST cleared by ECC_CLR");
                regCheck(RegEccScrub_c, x"00000000", "ECC_SCRUB cleared by ECC_CLR");

            elsif run("test_event_log") then

                -- TC-HI-09: write index, read index, overflow, RECORD
                dutReset;
                check_value(TbLogWrIdx, x"00", ERROR, "Log_WrIdx after the reset");

                for i in 1 to 254 loop
                    push('0');
                    check_value(to_integer(unsigned(TbLogWrIdx)), i, ERROR, "Log_WrIdx after push " & to_string(i));
                end loop;

                regCheck(RegLogWrIdx_c, x"000000FE", "LOG_WR_IDX");
                -- Push with 254 unread records: no overflow
                push('0');
                checkFlags("0000000000", "no LOG_OVF with 254 unread records");
                -- Push with 255 unread records: overflow, index wraps
                push('0');
                checkFlags("0000000010", "LOG_OVF with 255 unread records");
                check_value(TbLogWrIdx, x"00", ERROR, "Log_WrIdx wraps at 256");
                regCheck(RegLogWrIdx_c, x"00000000", "LOG_WR_IDX wraps at 256");
                -- Read index of the host
                regWrite(RegLogRdIdx_c, x"FFFFFF10");
                regCheck(RegLogRdIdx_c, x"00000010", "LOG_RD_IDX");
                regWrite(RegIrqFlags_c, x"00000002");

                for i in 1 to 14 loop
                    push('0');
                end loop;

                push('0');
                checkFlags("0000000000", "no LOG_OVF with 254 unread records after the read index");
                push('0');
                checkFlags("0000000010", "LOG_OVF with 255 unread records after the read index");
                regWrite(RegIrqFlags_c, x"00000002");
                -- RECORD only for a push with Log_Irq
                regWrite(RegLogRdIdx_c, x"00000000");
                push('1');
                checkFlags("0000000001", "RECORD for a push with Log_Irq");
                regWrite(RegIrqFlags_c, x"00000001");
                push('0');
                checkFlags("0000000000", "no RECORD for a push without Log_Irq");

            elsif run("test_interrupts") then

                -- TC-HI-10: flags set by their events, cleared by a written one, set again in the cycle of the clear;
                -- Irq with the enables; BIT on rising bits 7 to 0; SYNC_DATA
                dutReset;

                for f in 0 to 6 loop
                    if f /= 1 then
                        -- Set by the event
                        wait until rising_edge(TbClk);

                        case f is
                            when 0 =>
                                TbLogPush <= '1';
                                TbLogIrq  <= '1';
                            when 2 =>
                                TbRtTimeSync <= '1';
                            when 3 =>
                                TbRtFrameSync <= '1';
                            when 4 =>
                                TbRtResetReq <= '1';
                            when 5 =>
                                TbRtSelfTest <= '1';
                            when others =>
                                TbStatBit(5) <= '1';
                        end case;

                        wait until rising_edge(TbClk);
                        TbLogPush     <= '0';
                        TbLogIrq      <= '0';
                        TbRtTimeSync  <= '0';
                        TbRtFrameSync <= '0';
                        TbRtResetReq  <= '0';
                        TbRtSelfTest  <= '0';
                        clk(2);
                        Exp_v         := (others => '0');
                        Exp_v(f)      := '1';
                        checkFlags(Exp_v(9 downto 0), "flag " & to_string(f) & " set");
                        check_value(TbIrq, '0', ERROR, "flag " & to_string(f) & ": no Irq without its enable");
                        regWrite(RegIrqEnable_c, FlagsAll_c and not Exp_v);
                        check_value(TbIrq, '0', ERROR, "flag " & to_string(f) & ": no Irq with the other enables");
                        regWrite(RegIrqEnable_c, Exp_v);
                        check_value(TbIrq, '1', ERROR, "flag " & to_string(f) & ": Irq with its enable");
                        clk(20);
                        check_value(TbIrq, '1', ERROR, "flag " & to_string(f) & ": Irq is a level");
                        regWrite(RegIrqFlags_c, x"FFFFFFFF" and not Exp_v);
                        checkFlags(Exp_v(9 downto 0), "flag " & to_string(f) & " kept by a written 0");
                        regWrite(RegIrqFlags_c, Exp_v);
                        checkFlags("0000000000", "flag " & to_string(f) & " cleared by a written 1");
                        check_value(TbIrq, '0', ERROR, "flag " & to_string(f) & ": Irq after the clear");
                        TbStatBit     <= x"0000";
                        clk(2);

                        -- Event one cycle before, in and one cycle after the cycle of the clear
                        for ofs in -1 to 1 loop
                            if f = 0 then
                                -- The push also overflows the log: LOG_OVF in the same cycle
                                regRead(RegLogWrIdx_c, Rd_v);
                                regWrite(RegLogRdIdx_c, std_logic_vector(unsigned(Rd_v) + 1));
                                Exp_v(FLogOvf_c) := '1';
                            end if;
                            TbEvAtWrOfs <= ofs;
                            TbEvAtWr    <= f;
                            regWrite(RegIrqFlags_c, Exp_v);
                            TbEvAtWr    <= -1;
                            if ofs = -1 then
                                checkFlags("0000000000", "flag " & to_string(f) & ": event before the clear");
                            else
                                checkFlags(Exp_v(9 downto 0), "flag " & to_string(f) & ": event at offset " &
                                           to_string(ofs) & " of the clear");
                                regWrite(RegIrqFlags_c, Exp_v);
                            end if;
                            clk(2);
                        end loop;

                        regWrite(RegIrqEnable_c, x"00000000");
                    end if;
                end loop;

                -- BIT: only a rising bit 7 to 0
                TbStatBit <= x"0008";
                clk(2);
                checkFlags("0001000000", "BIT for a rising bit 3");
                regWrite(RegIrqFlags_c, x"00000040");
                TbStatBit <= x"0000";
                clk(2);
                TbStatBit <= x"1000";
                clk(2);
                checkFlags("0000000000", "no BIT for a falling bit 3 or a rising bit 12");
                TbStatBit <= x"1080";
                clk(2);
                checkFlags("0001000000", "BIT for a rising bit 7");
                regWrite(RegIrqFlags_c, x"00000040");
                -- SYNC_DATA: the data word of the frame synchronisation
                wait until rising_edge(TbClk);
                TbRtSyncData  <= x"A5C3";
                TbRtFrameSync <= '1';
                wait until rising_edge(TbClk);
                TbRtFrameSync <= '0';
                TbRtSyncData  <= x"1111";
                clk(2);
                regCheck(RegSyncData_c, x"0000A5C3", "SYNC_DATA of the frame synchronisation");
                -- Several flags: Irq while any enabled flag is set
                regWrite(RegIrqFlags_c, x"000003FF");
                push('1');
                wait until rising_edge(TbClk);
                TbRtTimeSync <= '1';
                wait until rising_edge(TbClk);
                TbRtTimeSync <= '0';
                clk(2);
                regWrite(RegIrqEnable_c, x"00000005");
                check_value(TbIrq, '1', ERROR, "Irq with two enabled flags");
                regWrite(RegIrqFlags_c, x"00000001");
                check_value(TbIrq, '1', ERROR, "Irq with one enabled flag left");
                regWrite(RegIrqFlags_c, x"00000004");
                check_value(TbIrq, '0', ERROR, "no Irq without a flag");

            elsif run("test_time_base") then

                -- TC-HI-11: one tick per microsecond, time tag from 0 after the reset
                wait until rising_edge(TbClk);
                TbRstIn <= '1';
                clk(5);
                TbRstIn <= '0';
                wait until TbRst = '0' for 50 * Period_c;
                check_value(TbTimeTag, x"00000000", ERROR, "Time_Tag 0 after the reset");
                wait until TbTimeTag'event for 2 us;
                check_value(TbTimeTag, x"00000001", ERROR, "first microsecond");

                -- Both changes come the same delta cycles after their clock edge: the time between them is exact
                for i in 2 to 6 loop
                    T_v := now;
                    wait until TbTimeTag'event for 2 * Tick_c * Period_c;
                    check_value(TbTimeTag, std_logic_vector(to_unsigned(i, 32)), ERROR, "Time_Tag advances by 1");
                    check_value((now - T_v) / Period_c, Tick_c, ERROR, "one tick every " & to_string(Tick_c) &
                                " cycles");
                end loop;

                -- Microseconds over 50 us, and TIME_TAG shows Time_Tag
                wait until TbInitDone = '1' for 9000 * Period_c;
                Rd2_v := TbTimeTag;
                wait for 50 us;
                Cnt_v :=to_integer(unsigned(TbTimeTag)) - to_integer(unsigned(Rd2_v));
                check_value(Cnt_v >= 49 and Cnt_v <= 51, ERROR, "50 us counted as " & to_string(Cnt_v));
                Rd2_v := TbTimeTag;
                regRead(RegTimeTag_c, Rd_v);
                check_value(unsigned(Rd_v) >= unsigned(Rd2_v) and unsigned(Rd_v) <= unsigned(Rd2_v) + 1, ERROR,
                            "TIME_TAG shows Time_Tag");

            elsif run("test_reset_input") then

                -- TC-HI-12: reset pulses of one cycle, shorter than a cycle and long
                for kind in 0 to 2 loop
                    if kind = 0 then
                        dutReset;
                    end if;
                    -- State that differs from the reset values
                    regWrite(RegControl_c, x"00000000");
                    regWrite(RegRespTime_c, x"00001234");
                    regWrite(RegTermCond_c, x"0000000F");
                    regWrite(RegVector_c, x"00005555");
                    regWrite(RegBit_c, x"0000AA00");
                    regWrite(RegLogRdIdx_c, x"00000033");
                    regWrite(RegIrqEnable_c, FlagsAll_c);
                    regWrite(RegBcControl_c, x"0000000F");
                    regWrite(RegBcFrames_c, x"00000101");
                    regWrite(RegBcFrameTime_c, x"000ABCDE");
                    regWrite(RegBcTimeout_c, x"00001234");
                    regWrite(RegBcGap_c, x"00004321");
                    regWrite(RegBcTables_c, x"00AA0123");
                    regWrite(RegBcRtBus_c, x"5A5AA5A5");
                    regWrite(RegBcFrameRsvd_c, x"00000077");
                    push('1');
                    push('1');
                    wait until rising_edge(TbClk);
                    TbRtSyncData  <= x"7777";
                    TbRtFrameSync <= '1';
                    wait until rising_edge(TbClk);
                    TbRtFrameSync <= '0';
                    memWrite(16#0104#, x"1234");
                    memWrite(16#1234#, x"4321");
                    wait for 20 us;
                    check_value(TbIrq, '1', ERROR, "Irq before the reset");
                    -- Reset pulse
                    wait until rising_edge(TbClk);
                    T_v := now;
                    if kind = 0 then
                        TbRstIn <= '1';
                        wait until rising_edge(TbClk);
                        TbRstIn <= '0';
                    elsif kind = 1 then
                        wait for Period_c / 4;
                        TbRstIn <= '1';
                        wait for Period_c / 4;
                        TbRstIn <= '0';
                    else
                        TbRstIn <= '1';
                        clk(50);
                        check_value(TbRst, '1', ERROR, "Rst while RstIn is asserted");
                        TbRstIn <= '0';
                    end if;
                    T2_v := now;
                    if TbRst /= '1' then
                        wait until TbRst = '1' for 10 * Period_c;
                    end if;
                    check_value(TbRst, '1', ERROR, "Rst asserted, pulse kind " & to_string(kind));
                    wait until TbRst = '0' for 20 * Period_c;
                    check_value(TbRst, '0', ERROR, "Rst released, pulse kind " & to_string(kind));
                    check_value((now - T2_v) / Period_c >= 3 and (now - T2_v) / Period_c <= 10, ERROR,
                                "Rst released " & to_string((now - T2_v) / Period_c) &
                                " cycles after RstIn, after the synchroniser");
                    check_value(TbInitDone, '0', ERROR, "initialisation restarted");
                    check_value(TbLogWrIdx, x"00", ERROR, "Log_WrIdx after the reset");
                    check_value(TbIrq, '0', ERROR, "Irq after the reset");
                    check_value(unsigned(TbTimeTag) <= 1, ERROR, "Time_Tag after the reset");
                    wait until TbInitDone = '1' for 9000 * Period_c;
                    TbRef_v.init;
                    checkResetRegs("after reset pulse kind " & to_string(kind));
                    memCheck(16#0104#, "table word initialised again");
                    memCheck(16#1234#, "buffer word initialised again");
                end loop;

            elsif run("test_scrub_pacer") then

                -- TC-HI-13 (configuration p1): one scrub pass per period; an overrun sets SCRUB_OVR
                dutReset;
                passes(Cnt_v);

                while true loop
                    wait for 10 us;
                    passes(Cnt2_v);
                    exit when Cnt2_v /= Cnt_v or now > 10 ms;
                end loop;

                T_v := now;

                for i in 1 to 3 loop
                    Cnt_v := Cnt2_v;

                    while true loop
                        wait for 10 us;
                        passes(Cnt2_v);
                        exit when Cnt2_v /= Cnt_v or now > 20 ms;
                    end loop;

                    check_value(Cnt2_v, (Cnt_v + 1) mod 65536, ERROR, "one pass per period");
                    T2_v := now - T_v;
                    check_value(T2_v >= 0.95 ms and T2_v <= 1.05 ms, ERROR,
                                "pass period " & to_string(T2_v / 1 us) & " us, ScrubPeriod_g 1 ms");
                    seqNote("scrub pass period " & to_string(T2_v / 1 us) & " us (polled every 10 us)");
                    T_v  := now;
                end loop;

                checkFlags("0000000000", "no SCRUB_OVR");
                -- The protocol engine takes every cycle: the pass cannot complete within its period
                reqMode(TbReqHog);
                wait for 2.5 ms;
                reqMode(TbReqOff);
                checkFlags("1000000000", "SCRUB_OVR after a pass held back beyond its period");

            elsif run("test_two_engines") then

                -- TC-HI-14: the requester models of the RT and the BC with the host accesses of TC-HI-07 (host in
                -- 0x1000 to 0x1FFF). Rounds 0 to 5: the shapes of both in separate ranges; 6 to 11: on the same
                -- words; 12 to 17: the BC in every cycle; 18 to 23: runs of 16 requests of the RT and the BC in every
                -- cycle on the same words. From round 3 the BC withdraws waiting requests. Every request of the RT
                -- accepted within one cycle, of the BC within one cycle without a request of the RT, every response
                -- on the port of its read (requester models)
                dutReset;
                TbRdLatClr <= not TbRdLatClr;

                for round in 0 to 23 loop

                    case round is

                        when 0 =>
                            reqMode(TbReqRt, 0, 16#07FF#);
                            bcMode(TbBcShapes, 16#0800#, 16#0FFF#);

                        when 3 =>
                            TbBcWithdraw <= true;

                        when 6 =>
                            reqMode(TbReqRt, 0, 16#00FF#);
                            bcMode(TbBcShapes, 0, 16#00FF#);

                        when 12 =>
                            reqMode(TbReqRt, 0, 16#07FF#);
                            bcMode(TbBcHog, 16#0800#, 16#0FFF#);

                        when 18 =>
                            reqMode(TbReqBurst, 0, 16#00FF#);
                            bcMode(TbBcHog, 0, 16#00FF#);

                        when others =>
                            null;

                    end case;

                    for k in 0 to 63 loop
                        rnd(0, 16#07FF#, N_v);
                        N_v := 16#1000# + (round mod 2) * 16#0800# + N_v;
                        axilite_write(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * N_v, 16),
                                      x"0000" & tbPattern(N_v, 10 + round), "host write");
                        TbRef_v.write(N_v, tbPattern(N_v, 10 + round));
                        if round > 0 and round mod 4 /= 3 then
                            rnd(0, 16#07FF#, N_v);
                            N_v := 16#1000# + ((round + 1) mod 2) * 16#0800# + N_v;
                            axilite_check(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * N_v, 16),
                                          x"0000" & TbRef_v.read(N_v), "host read of word 0x" &
                                          to_hstring(to_unsigned(N_v, 16)));
                        end if;
                    end loop;

                    await_completion(AXILITE_VVCT, Axi_c, 10 ms);
                end loop;

                TbBcWithdraw <= false;
                bcMode(TbBcOff);
                reqMode(TbReqOff);
                seqNote("host reads: longest " & to_string(TbRdLatMax) & " cycles; RT requests " &
                        to_string(TbReqAcc) & ", longest wait " & to_string(TbReqWaitMax) & " cycle; BC requests " &
                        to_string(TbBcAcc) & ", " & to_string(TbBcWdr) & " withdrawn, longest read run " &
                        to_string(TbBcRunMax) & ", most reads in flight " & to_string(TbBcOutMax));
                check_value(TbRdLatMax <= 64, ERROR, "every host read answered within 64 cycles (" &
                            to_string(TbRdLatMax) & ")");
                check_value(TbReqWaitMax, 1, ERROR, "a request of the RT waits at most one cycle, and some waited");
                check_value(TbBcRunMax >= 15, ERROR, "runs of 15 reads of the BC in consecutive cycles");
                check_value(TbBcOutMax, MemLat_c, ERROR, "reads of the BC in flight: MemLatency");
                check_value(TbBcWdr > 0, ERROR, "requests of the BC withdrawn");
                check_value(TbCovEngBoth, ERROR, "coverage: RT and BC request in one cycle");
                check_value(TbCovEngBcHost, ERROR, "coverage: BC behind the host access");
                check_value(TbCovEngBcRt, ERROR, "coverage: BC behind the RT");
                check_value(TbCovEngRsp, ERROR, "coverage: responses of the RT and the BC in consecutive cycles " &
                            "with a host read in flight");
                check_value(TbCovEngWdr, ERROR, "coverage: BC request withdrawn");
                check_value(TbCovEngTail, ERROR, "coverage: BC reads in flight after its withdrawn request");
                -- No access of a withdrawn request and no lost write: every word against the reference model
                sweep(0, TbMemWords_c - 1, "content after the traffic of both engines");

                -- Double errors into reads of each engine reach only that engine and count as protocol reads
                regWrite(RegControl_c, CtrlRst_c and not x"00000020");
                clk(50);
                regRead(RegEccProtocol_c, Rd_v);
                injArm(tbDataPos(3), tbDataPos(9));
                memWrite(16#1200#, x"1357");
                TbRef_v.setErr(16#1200#, TbMemDouble);
                injArm(tbDataPos(4), tbDataPos(4));
                memWrite(16#1201#, x"2468");
                TbRef_v.setErr(16#1201#, TbMemSingle);
                injArm(2, 8);
                memWrite(16#1202#, x"9BDF");
                TbRef_v.setErr(16#1202#, TbMemDouble);
                injArm(tbDataPos(11), tbDataPos(11));
                memWrite(16#1203#, x"ACE0");
                TbRef_v.setErr(16#1203#, TbMemSingle);
                Cnt_v  := TbDedEvtPls;
                Cnt2_v := TbReqDed;
                N_v    := TbBcDed;
                -- Reads of the RT while the BC requests in every cycle elsewhere
                bcMode(TbBcHog, 0, 16#0FFF#);
                dirRead(16#1200#, D16_v, Ded_v);
                check_value(Ded_v, '1', ERROR, "double error of a read of the RT on the port of the RT");
                dirRead(16#1201#, D16_v, Ded_v);
                check_value(Ded_v, '0', ERROR, "single error of a read of the RT: no double error flag");
                check_value(D16_v, x"2468", ERROR, "single error of a read of the RT corrected");
                bcMode(TbBcOff);
                check_value(TbBcDed, N_v, ERROR, "no double error flag on the port of the BC");
                -- Reads of the BC while the RT runs its shapes elsewhere
                reqMode(TbReqRt, 0, 16#0FFF#);
                bcDirRead(16#1202#, D16_v, Ded_v);
                check_value(Ded_v, '1', ERROR, "double error of a read of the BC on the port of the BC");
                bcDirRead(16#1203#, E16_v, Ded_v);
                check_value(Ded_v, '0', ERROR, "single error of a read of the BC: no double error flag");
                check_value(E16_v, x"ACE0", ERROR, "single error of a read of the BC corrected");
                reqMode(TbReqOff);
                check_value(TbReqDed - Cnt2_v, 1, ERROR, "one double error flag on the port of the RT");
                check_value(TbBcDed - N_v, 1, ERROR, "one double error flag on the port of the BC");
                check_value(TbDedEvtPls - Cnt_v, 2, ERROR, "Ecc_DedEvent: one pulse per double error");
                regCheck(RegEccProtocol_c, x"00020002", "ECC_PROTOCOL: the errors of the reads of both engines");
                -- SCRUB_OVR (bit 9) may be set in p1, where the traffic holds the scrubber back
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(8 downto 0), "110000000", ERROR, "ECC_SEC and ECC_DED of the reads of both engines");
                regWrite(RegIrqFlags_c, x"00000380");

            elsif run("test_bc_registers") then

                -- TC-HI-15: the BC configuration, state, commands and interrupt flags
                dutReset;
                checkResetRegs("after the reset");
                regCheck(RegCoreStatus_c, CoreStatus_c, "CORE_STATUS.BC_INCLUDED and OPEN_PROFILE as the generics");
                Img_v := BcReset_c;
                checkBcCfg("reset");

                -- Every BC configuration field drives its input of the BC and only that input: walking ones and
                -- zeros, then random values; the configuration of the RT and the codec does not change
                for r in BcRegs_c'range loop

                    for b in 0 to 31 loop
                        if BcMask_c(r)(b) = '1' then
                            Exp_v    := (others => '0');
                            Exp_v(b) := '1';
                            regWrite(BcRegs_c(r), Exp_v);
                            Img_v(r) := Exp_v;
                            checkBcCfg("walking one, register 0x" & to_hstring(to_unsigned(BcRegs_c(r), 16)) &
                                       ", bit " & to_string(b));
                            regWrite(BcRegs_c(r), not Exp_v);
                            Img_v(r) := BcMask_c(r) and not Exp_v;
                            checkBcCfg("walking zero, register 0x" & to_hstring(to_unsigned(BcRegs_c(r), 16)) &
                                       ", bit " & to_string(b));
                        end if;
                    end loop;

                    regWrite(BcRegs_c(r), BcReset_c(r));
                    Img_v(r) := BcReset_c(r);
                end loop;

                checkCfg(CtrlRst_c, std_logic_vector(to_unsigned(Resp6_c, 16)), "0000", x"0000", x"00",
                         "RT and codec after the BC writes");

                for k in 1 to 8 loop

                    for r in BcRegs_c'range loop
                        rnd16(D16_v);
                        rnd16(E16_v);
                        regWrite(BcRegs_c(r), D16_v & E16_v);
                        Img_v(r) := BcMask_c(r) and (D16_v & E16_v);
                        regCheck(BcRegs_c(r), Img_v(r), "random value, register 0x" &
                                 to_hstring(to_unsigned(BcRegs_c(r), 16)));
                    end loop;

                    checkBcCfg("random values, round " & to_string(k));
                end loop;

                -- CONTROL.RT_EN and LOG_ERRORS: Cfg_RtEn and Cfg_LogErrors, which drive the RT and the BC; the BC
                -- inputs do not change
                regWrite(RegControl_c, CtrlRst_c and not x"00000009");
                checkCfg(CtrlRst_c and not x"00000009", std_logic_vector(to_unsigned(Resp6_c, 16)), "0000",
                         x"0000", x"00", "RT_EN and LOG_ERRORS cleared");
                checkBcCfg("RT_EN and LOG_ERRORS cleared");
                regWrite(RegControl_c, CtrlRst_c);
                checkCfg(CtrlRst_c, std_logic_vector(to_unsigned(Resp6_c, 16)), "0000", x"0000", x"00",
                         "RT_EN and LOG_ERRORS set");

                -- BC_STATUS and BC_FRAME_COUNT show the state inputs of the BC
                for k in 1 to 16 loop
                    rnd16(D16_v);
                    rnd16(E16_v);
                    wait until rising_edge(TbClk);
                    TbStatBcActive     <= D16_v(0);
                    TbStatBcState      <= D16_v(2 downto 1);
                    TbStatBcFrameNum   <= D16_v(15 downto 8);
                    TbStatBcFrameCount <= E16_v;
                    clk(2);
                    regCheck(RegBcStatus_c, x"0000" & D16_v(15 downto 8) & "00000" & D16_v(2 downto 0),
                             "BC_STATUS, value " & to_string(k));
                    regCheck(RegBcFrameCount_c, x"0000" & E16_v, "BC_FRAME_COUNT, value " & to_string(k));
                end loop;

                TbStatBcActive     <= '0';
                TbStatBcState      <= "00";
                TbStatBcFrameNum   <= x"00";
                TbStatBcFrameCount <= x"0000";

                -- BC_COMMAND: every field alone, all together, the bits without a field
                for k in BcCmd_c'range loop
                    Exp_v             := (others => '0');
                    Exp_v(BcCmd_c(k)) := '1';
                    bcCommand(Exp_v, "BC_COMMAND bit " & to_string(BcCmd_c(k)));
                end loop;

                N_v := TbCmdBcAll;
                bcCommand(x"00000037", "BC_COMMAND all fields");
                check_value(TbCmdBcAll - N_v, 1, ERROR, "BC_COMMAND all fields: the five pulses in one cycle");
                bcCommand(x"FFFFFFC8", "BC_COMMAND bits without a field");

                -- Each BC flag set by its event, kept by a written '0', cleared by a written '1', set by an event in
                -- or one cycle after the cycle of the clear; Irq with its enable
                for f in 10 to 19 loop
                    Exp_v          := (others => '0');
                    Exp_v(f)       := '1';
                    wait until rising_edge(TbClk);
                    TbEvBc(f - 10) <= '1';
                    wait until rising_edge(TbClk);
                    TbEvBc         <= (others => '0');
                    clk(2);
                    regCheck(RegIrqFlags_c, Exp_v, "BC flag " & to_string(f) & " set by its event");
                    check_value(TbIrq, '0', ERROR, "BC flag " & to_string(f) & ": no Irq without its enable");
                    regWrite(RegIrqEnable_c, FlagsAll_c and not Exp_v);
                    check_value(TbIrq, '0', ERROR, "BC flag " & to_string(f) & ": no Irq with the other enables");
                    regWrite(RegIrqEnable_c, Exp_v);
                    check_value(TbIrq, '1', ERROR, "BC flag " & to_string(f) & ": Irq with its enable");
                    regWrite(RegIrqFlags_c, x"FFFFFFFF" and not Exp_v);
                    regCheck(RegIrqFlags_c, Exp_v, "BC flag " & to_string(f) & " kept by a written 0");
                    regWrite(RegIrqFlags_c, Exp_v);
                    regCheck(RegIrqFlags_c, x"00000000", "BC flag " & to_string(f) & " cleared by a written 1");
                    check_value(TbIrq, '0', ERROR, "BC flag " & to_string(f) & ": Irq after the clear");

                    for ofs in -1 to 1 loop
                        TbEvAtWrOfs <= ofs;
                        TbEvAtWr    <= f;
                        regWrite(RegIrqFlags_c, Exp_v);
                        TbEvAtWr    <= -1;
                        if ofs = -1 then
                            regCheck(RegIrqFlags_c, x"00000000", "BC flag " & to_string(f) &
                                     ": event before the clear");
                        else
                            regCheck(RegIrqFlags_c, Exp_v, "BC flag " & to_string(f) & ": event at offset " &
                                     to_string(ofs) & " of the clear");
                            regWrite(RegIrqFlags_c, Exp_v);
                        end if;
                        clk(2);
                    end loop;

                    regWrite(RegIrqEnable_c, x"00000000");
                end loop;

                checkBcCfg("after the flags");

            elsif run("test_bm_port") then

                -- TC-HI-16: the requester models of the RT and the BM with the host accesses of TC-HI-07 (host in
                -- 0x1000 to 0x1FFF). Rounds 0 to 5: the shapes of both in separate ranges; 6 to 11: on the same
                -- words; 12 to 17: the BM in every cycle; 18 to 23: runs of 16 requests of the RT and the BM in every
                -- cycle on the same words; 24 to 27: the BC and the BM in their shapes, the RT off (the arbiter alone:
                -- in the core the BC and the BM are never active together). From round 3 the BM withdraws waiting
                -- requests. Every request of the RT accepted within one cycle, of the BM in the first cycle without
                -- a request of the RT, the BC or the host access, every response on the port of its read (requester
                -- models)
                dutReset;
                TbRdLatClr <= not TbRdLatClr;

                for round in 0 to 27 loop

                    case round is

                        when 0 =>
                            reqMode(TbReqRt, 0, 16#07FF#);
                            bmMode(TbBmShapes, 16#0800#, 16#0FFF#);

                        when 3 =>
                            TbBmWithdraw <= true;

                        when 6 =>
                            reqMode(TbReqRt, 0, 16#00FF#);
                            bmMode(TbBmShapes, 0, 16#00FF#);

                        when 12 =>
                            reqMode(TbReqRt, 0, 16#07FF#);
                            bmMode(TbBmHog, 16#0800#, 16#0FFF#);

                        when 18 =>
                            reqMode(TbReqBurst, 0, 16#00FF#);
                            bmMode(TbBmHog, 0, 16#00FF#);

                        when 24 =>
                            reqMode(TbReqOff);
                            bmMode(TbBmShapes, 16#0800#, 16#0FFF#);
                            bcMode(TbBcShapes, 0, 16#07FF#);

                        when others =>
                            null;

                    end case;

                    for k in 0 to 63 loop
                        rnd(0, 16#07FF#, N_v);
                        N_v := 16#1000# + (round mod 2) * 16#0800# + N_v;
                        axilite_write(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * N_v, 16),
                                      x"0000" & tbPattern(N_v, 30 + round), "host write");
                        TbRef_v.write(N_v, tbPattern(N_v, 30 + round));
                        if round > 0 and round mod 4 /= 3 then
                            rnd(0, 16#07FF#, N_v);
                            N_v := 16#1000# + ((round + 1) mod 2) * 16#0800# + N_v;
                            axilite_check(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * N_v, 16),
                                          x"0000" & TbRef_v.read(N_v), "host read of word 0x" &
                                          to_hstring(to_unsigned(N_v, 16)));
                        end if;
                    end loop;

                    await_completion(AXILITE_VVCT, Axi_c, 10 ms);
                end loop;

                TbBmWithdraw <= false;
                bmMode(TbBmOff);
                bcMode(TbBcOff);
                seqNote("host reads: longest " & to_string(TbRdLatMax) & " cycles; RT requests " &
                        to_string(TbReqAcc) & ", longest wait " & to_string(TbReqWaitMax) & " cycle; BM requests " &
                        to_string(TbBmAcc) & ", " & to_string(TbBmWdr) & " withdrawn, longest read run " &
                        to_string(TbBmRunMax) & ", longest write run " & to_string(TbBmWrRunMax));
                check_value(TbRdLatMax <= 64, ERROR, "every host read answered within 64 cycles (" &
                            to_string(TbRdLatMax) & ")");
                check_value(TbReqWaitMax, 1, ERROR, "a request of the RT waits at most one cycle, and some waited");
                check_value(TbBmRunMax >= 4, ERROR, "runs of 4 reads of the BM in consecutive requests");
                check_value(TbBmWrRunMax >= 44, ERROR, "records of 44 writes of the BM in consecutive requests");
                check_value(TbBmWdr > 0, ERROR, "requests of the BM withdrawn");
                check_value(TbCovEngBmHost, ERROR, "coverage: BM behind the host access");
                check_value(TbCovEngBmRt, ERROR, "coverage: BM behind the RT");
                check_value(TbCovEngBmBc, ERROR, "coverage: BM behind the BC");
                check_value(TbCovEngBmRsp, ERROR, "coverage: responses of the RT and the BM in consecutive cycles");
                check_value(TbCovEngBmWdr, ERROR, "coverage: BM request withdrawn");
                check_value(TbCovEngBmTail, ERROR, "coverage: BM reads in flight after its withdrawn request");
                -- No access of a withdrawn request and no lost write: every word against the reference model
                sweep(0, TbMemWords_c - 1, "content after the traffic of the RT, the BC and the BM");

                -- Double and single errors into reads of the BM reach only the BM and count as protocol reads
                regWrite(RegControl_c, CtrlRst_c and not x"00000020");
                clk(50);
                regRead(RegEccProtocol_c, Rd_v);
                injArm(tbDataPos(5), tbDataPos(12));
                memWrite(16#1210#, x"5A5A");
                TbRef_v.setErr(16#1210#, TbMemDouble);
                injArm(tbDataPos(6), tbDataPos(6));
                memWrite(16#1211#, x"A5C3");
                TbRef_v.setErr(16#1211#, TbMemSingle);
                Cnt_v  := TbDedEvtPls;
                Cnt2_v := TbReqDed;
                N_v    := TbBcDed;
                Cnt3_v := TbBmDed;
                -- Reads of the BM while the RT runs its shapes elsewhere
                reqMode(TbReqRt, 0, 16#0FFF#);
                bmDirRead(16#1210#, D16_v, Ded_v);
                check_value(Ded_v, '1', ERROR, "double error of a read of the BM on the port of the BM");
                bmDirRead(16#1211#, E16_v, Ded_v);
                check_value(Ded_v, '0', ERROR, "single error of a read of the BM: no double error flag");
                check_value(E16_v, x"A5C3", ERROR, "single error of a read of the BM corrected");
                reqMode(TbReqOff);
                check_value(TbBmDed - Cnt3_v, 1, ERROR, "one double error flag on the port of the BM");
                check_value(TbReqDed, Cnt2_v, ERROR, "no double error flag on the port of the RT");
                check_value(TbBcDed, N_v, ERROR, "no double error flag on the port of the BC");
                check_value(TbDedEvtPls - Cnt_v, 1, ERROR, "Ecc_DedEvent: one pulse for the double error");
                regCheck(RegEccProtocol_c, x"00010001", "ECC_PROTOCOL: the errors of the reads of the BM");
                -- SCRUB_OVR (bit 9) may be set in p1, where the traffic holds the scrubber back
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(8 downto 0), "110000000", ERROR, "ECC_SEC and ECC_DED of the reads of the BM");
                regWrite(RegIrqFlags_c, x"00000380");

            elsif run("test_bm_registers") then

                -- TC-HI-17: the BM configuration, state, command and interrupt flags
                dutReset;
                regCheck(RegId_c, IdValue_c, "ID: register map 0.4");
                checkResetRegs("after the reset");
                regCheck(RegCoreStatus_c, CoreStatus_c, "CORE_STATUS.BM_INCLUDED as the generic");
                BmImg_v := BmReset_c;
                Img_v   := BcReset_c;
                checkBmCfg("reset");

                -- Every BM configuration field drives its input of the BM and only that input: walking ones and
                -- zeros, then random values; the configuration of the RT, the codec and the BC does not change.
                -- BM_FILTER_BASE takes bits 12 to 8 only: bits 7 to 0 read 0 and drive '0'
                for r in BmRegs_c'range loop

                    for b in 0 to 31 loop
                        if BmMask_c(r)(b) = '1' then
                            Exp_v      := (others => '0');
                            Exp_v(b)   := '1';
                            regWrite(BmRegs_c(r), Exp_v);
                            BmImg_v(r) := Exp_v;
                            checkBmCfg("walking one, register 0x" & to_hstring(to_unsigned(BmRegs_c(r), 16)) &
                                       ", bit " & to_string(b));
                            regWrite(BmRegs_c(r), not Exp_v);
                            BmImg_v(r) := BmMask_c(r) and not Exp_v;
                            checkBmCfg("walking zero, register 0x" & to_hstring(to_unsigned(BmRegs_c(r), 16)) &
                                       ", bit " & to_string(b));
                        end if;
                    end loop;

                    regWrite(BmRegs_c(r), BmReset_c(r));
                    BmImg_v(r) := BmReset_c(r);
                end loop;

                checkCfg(CtrlRst_c, std_logic_vector(to_unsigned(Resp6_c, 16)), "0000", x"0000", x"00",
                         "RT and codec after the BM writes");
                checkBcCfg("BC after the BM writes");

                for k in 1 to 8 loop

                    for r in BmRegs_c'range loop
                        rnd16(D16_v);
                        rnd16(E16_v);
                        regWrite(BmRegs_c(r), D16_v & E16_v);
                        BmImg_v(r) := BmMask_c(r) and (D16_v & E16_v);
                        regCheck(BmRegs_c(r), BmImg_v(r), "random value, register 0x" &
                                 to_hstring(to_unsigned(BmRegs_c(r), 16)));
                    end loop;

                    checkBmCfg("random values, round " & to_string(k));
                end loop;

                -- BM_STATUS, BM_WRITE_INDEX and BM_LOST show the state inputs of the BM
                for k in 1 to 16 loop
                    rnd16(D16_v);
                    rnd16(E16_v);
                    wait until rising_edge(TbClk);
                    TbStatBmActive <= D16_v(0);
                    TbStatBmSeq    <= E16_v;
                    TbStatBmWrIdx  <= D16_v(15 downto 3);
                    TbStatBmLost   <= E16_v(7 downto 0) & D16_v(15 downto 8);
                    clk(2);
                    regCheck(RegBmStatus_c, E16_v & x"000" & "000" & D16_v(0), "BM_STATUS, value " & to_string(k));
                    regCheck(RegBmWriteIndex_c, x"0000" & "000" & D16_v(15 downto 3),
                             "BM_WRITE_INDEX, value " & to_string(k));
                    regCheck(RegBmLost_c, x"0000" & E16_v(7 downto 0) & D16_v(15 downto 8),
                             "BM_LOST, value " & to_string(k));
                end loop;

                TbStatBmActive <= '0';
                TbStatBmSeq    <= x"0000";
                TbStatBmWrIdx  <= (others => '0');
                TbStatBmLost   <= x"0000";

                -- BM_COMMAND: LOST_CLR gives one pulse of one cycle and reads 0; the other bits give none
                Cnt_v := TbCmdBmCyc;
                N_v   := TbCmdBmPls;
                regWrite(RegBmCommand_c, x"00000001");
                -- A pulse held beyond one cycle shows in the count of the cycles
                clk(5);
                check_value(TbCmdBmCyc - Cnt_v, 1, ERROR, "BM_COMMAND.LOST_CLR: one cycle");
                check_value(TbCmdBmPls - N_v, 1, ERROR, "BM_COMMAND.LOST_CLR: one pulse");
                regCheck(RegBmCommand_c, x"00000000", "BM_COMMAND reads 0");
                regWrite(RegBmCommand_c, x"FFFFFFFE");
                regWrite(RegBmCommand_c, x"00000001", "1110");
                clk(5);
                check_value(TbCmdBmCyc - Cnt_v, 1, ERROR, "BM_COMMAND: no pulse for the other bits, a disabled byte");

                -- Each BM flag set by its event, kept by a written '0', cleared by a written '1', set by an event in
                -- or one cycle after the cycle of the clear; Irq with its enable
                for f in 20 to 22 loop
                    Exp_v          := (others => '0');
                    Exp_v(f)       := '1';
                    wait until rising_edge(TbClk);
                    TbEvBm(f - 20) <= '1';
                    wait until rising_edge(TbClk);
                    TbEvBm         <= (others => '0');
                    clk(2);
                    regCheck(RegIrqFlags_c, Exp_v, "BM flag " & to_string(f) & " set by its event");
                    check_value(TbIrq, '0', ERROR, "BM flag " & to_string(f) & ": no Irq without its enable");
                    regWrite(RegIrqEnable_c, FlagsAll_c and not Exp_v);
                    check_value(TbIrq, '0', ERROR, "BM flag " & to_string(f) & ": no Irq with the other enables");
                    regWrite(RegIrqEnable_c, Exp_v);
                    check_value(TbIrq, '1', ERROR, "BM flag " & to_string(f) & ": Irq with its enable");
                    regWrite(RegIrqFlags_c, x"FFFFFFFF" and not Exp_v);
                    regCheck(RegIrqFlags_c, Exp_v, "BM flag " & to_string(f) & " kept by a written 0");
                    regWrite(RegIrqFlags_c, Exp_v);
                    regCheck(RegIrqFlags_c, x"00000000", "BM flag " & to_string(f) & " cleared by a written 1");
                    check_value(TbIrq, '0', ERROR, "BM flag " & to_string(f) & ": Irq after the clear");

                    for ofs in -1 to 1 loop
                        TbEvAtWrOfs <= ofs;
                        TbEvAtWr    <= f;
                        regWrite(RegIrqFlags_c, Exp_v);
                        TbEvAtWr    <= -1;
                        if ofs = -1 then
                            regCheck(RegIrqFlags_c, x"00000000", "BM flag " & to_string(f) &
                                     ": event before the clear");
                        else
                            regCheck(RegIrqFlags_c, Exp_v, "BM flag " & to_string(f) & ": event at offset " &
                                     to_string(ofs) & " of the clear");
                            regWrite(RegIrqFlags_c, Exp_v);
                        end if;
                        clk(2);
                    end loop;

                    regWrite(RegIrqEnable_c, x"00000000");
                end loop;

                checkBmCfg("after the flags");

            elsif run("test_dbt_port") then

                -- TC-HI-18: the requester models of the RT, the BM and DB-1 with the host accesses of TC-HI-07 (host in
                -- 0x1000 to 0x1FFF). Rounds 0 to 5: the shapes of the RT and DB-1 in separate ranges; 6 to 11: on the
                -- same words; 12 to 17: DB-1 in every cycle; 18 to 23: the BM and DB-1 in their shapes beside the RT
                -- (in the core both are active in the RT role); 24 to 27: runs of 16 requests of the RT, the BM in its
                -- shapes and DB-1 in every cycle on the same words. From round 3 DB-1 withdraws waiting requests.
                -- Every request of the RT accepted within one cycle, of DB-1 in the first cycle without a request of
                -- the RT, the BC, the BM or the host access, every response on the port of its read (requester models)
                dutReset;
                TbRdLatClr <= not TbRdLatClr;

                for round in 0 to 27 loop

                    case round is

                        when 0 =>
                            reqMode(TbReqRt, 0, 16#07FF#);
                            dbtMode(TbDbtShapes, 16#0800#, 16#0FFF#);

                        when 3 =>
                            TbDbtWithdraw <= true;

                        when 6 =>
                            reqMode(TbReqRt, 0, 16#00FF#);
                            dbtMode(TbDbtShapes, 0, 16#00FF#);

                        when 12 =>
                            reqMode(TbReqRt, 0, 16#07FF#);
                            dbtMode(TbDbtHog, 16#0800#, 16#0FFF#);

                        when 18 =>
                            bmMode(TbBmShapes, 16#0400#, 16#07FF#);
                            dbtMode(TbDbtShapes, 16#0400#, 16#0FFF#);

                        when 24 =>
                            reqMode(TbReqBurst, 0, 16#00FF#);
                            bmMode(TbBmShapes, 0, 16#00FF#);
                            dbtMode(TbDbtHog, 0, 16#00FF#);

                        when others =>
                            null;

                    end case;

                    for k in 0 to 63 loop
                        rnd(0, 16#07FF#, N_v);
                        N_v := 16#1000# + (round mod 2) * 16#0800# + N_v;
                        axilite_write(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * N_v, 16),
                                      x"0000" & tbPattern(N_v, 70 + round), "host write");
                        TbRef_v.write(N_v, tbPattern(N_v, 70 + round));
                        if round > 0 and round mod 4 /= 3 then
                            rnd(0, 16#07FF#, N_v);
                            N_v := 16#1000# + ((round + 1) mod 2) * 16#0800# + N_v;
                            axilite_check(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * N_v, 16),
                                          x"0000" & TbRef_v.read(N_v), "host read of word 0x" &
                                          to_hstring(to_unsigned(N_v, 16)));
                        end if;
                    end loop;

                    await_completion(AXILITE_VVCT, Axi_c, 10 ms);
                end loop;

                TbDbtWithdraw <= false;
                dbtMode(TbDbtOff);
                bmMode(TbBmOff);
                reqMode(TbReqOff);
                seqNote("host reads: longest " & to_string(TbRdLatMax) & " cycles; RT requests " &
                        to_string(TbReqAcc) & ", longest wait " & to_string(TbReqWaitMax) & " cycle; DB-1 requests " &
                        to_string(TbDbtAcc) & ", " & to_string(TbDbtWdr) & " withdrawn, longest read run " &
                        to_string(TbDbtRunMax) & ", longest write run " & to_string(TbDbtWrRunMax));
                check_value(TbRdLatMax <= 64, ERROR, "every host read answered within 64 cycles (" &
                            to_string(TbRdLatMax) & ")");
                check_value(TbReqWaitMax, 1, ERROR, "a request of the RT waits at most one cycle, and some waited");
                check_value(TbDbtRunMax >= 4, ERROR, "runs of 4 reads of DB-1 in consecutive requests");
                check_value(TbDbtWrRunMax >= 8, ERROR, "runs of 8 writes of DB-1 in consecutive requests");
                check_value(TbDbtWdr > 0, ERROR, "requests of DB-1 withdrawn");
                check_value(TbCovEngDbtHost, ERROR, "coverage: DB-1 behind the host access");
                check_value(TbCovEngDbtRt, ERROR, "coverage: DB-1 behind the RT");
                check_value(TbCovEngDbtBm, ERROR, "coverage: DB-1 behind the BM");
                check_value(TbCovEngDbtRsp, ERROR, "coverage: responses of the RT and DB-1 in consecutive cycles");
                check_value(TbCovEngDbtWdr, ERROR, "coverage: request of DB-1 withdrawn");
                check_value(TbCovEngDbtTail, ERROR, "coverage: reads of DB-1 in flight after its withdrawn request");
                -- No access of a withdrawn request and no lost write: every word against the reference model
                sweep(0, TbMemWords_c - 1, "content after the traffic of the RT, the BM and DB-1");

                -- Double and single errors into reads of DB-1 reach only DB-1 and count as protocol reads
                regWrite(RegControl_c, CtrlRst_c and not x"00000020");
                clk(50);
                regRead(RegEccProtocol_c, Rd_v);
                injArm(tbDataPos(5), tbDataPos(12));
                memWrite(16#1220#, x"5A5A");
                TbRef_v.setErr(16#1220#, TbMemDouble);
                injArm(tbDataPos(6), tbDataPos(6));
                memWrite(16#1221#, x"A5C3");
                TbRef_v.setErr(16#1221#, TbMemSingle);
                Cnt_v  := TbDedEvtPls;
                Cnt2_v := TbReqDed;
                N_v    := TbBmDed;
                Cnt3_v := TbDbtDed;
                -- Reads of DB-1 while the RT runs its shapes elsewhere
                reqMode(TbReqRt, 0, 16#0FFF#);
                dbtDirRead(16#1220#, D16_v, Ded_v);
                check_value(Ded_v, '1', ERROR, "double error of a read of DB-1 on the port of DB-1");
                dbtDirRead(16#1221#, E16_v, Ded_v);
                check_value(Ded_v, '0', ERROR, "single error of a read of DB-1: no double error flag");
                check_value(E16_v, x"A5C3", ERROR, "single error of a read of DB-1 corrected");
                reqMode(TbReqOff);
                check_value(TbDbtDed - Cnt3_v, 1, ERROR, "one double error flag on the port of DB-1");
                check_value(TbReqDed, Cnt2_v, ERROR, "no double error flag on the port of the RT");
                check_value(TbBmDed, N_v, ERROR, "no double error flag on the port of the BM");
                check_value(TbDedEvtPls - Cnt_v, 1, ERROR, "Ecc_DedEvent: one pulse for the double error");
                regCheck(RegEccProtocol_c, x"00010001", "ECC_PROTOCOL: the errors of the reads of DB-1");
                -- SCRUB_OVR (bit 9) may be set in p1, where the traffic holds the scrubber back
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(8 downto 0), "110000000", ERROR, "ECC_SEC and ECC_DED of the reads of DB-1");
                regWrite(RegIrqFlags_c, x"00000380");

            elsif run("test_dbt_registers") then

                -- TC-HI-19: register map 0.4, the configuration, commands, state and interrupt flags of DB-1
                dutReset;
                regCheck(RegId_c, IdValue_c, "ID: register map 0.4");
                checkResetRegs("after the reset");
                regCheck(RegCoreStatus_c, CoreStatus_c, "CORE_STATUS.DBT_INCLUDED as the generic");
                DbtImg_v := DbtReset_c;
                BmImg_v  := BmReset_c;
                Img_v    := BcReset_c;
                checkDbtCfg("reset");

                -- Every configuration field of DB-1 drives its input and only that input: walking ones and zeros, then
                -- random values; the configuration of the RT, the codec, the BC and the BM does not change
                for r in DbtRegs_c'range loop

                    for b in 0 to 31 loop
                        if DbtMask_c(r)(b) = '1' then
                            Exp_v       := (others => '0');
                            Exp_v(b)    := '1';
                            regWrite(DbtRegs_c(r), Exp_v);
                            DbtImg_v(r) := Exp_v;
                            checkDbtCfg("walking one, register 0x" & to_hstring(to_unsigned(DbtRegs_c(r), 16)) &
                                        ", bit " & to_string(b));
                            regWrite(DbtRegs_c(r), not Exp_v);
                            DbtImg_v(r) := DbtMask_c(r) and not Exp_v;
                            checkDbtCfg("walking zero, register 0x" & to_hstring(to_unsigned(DbtRegs_c(r), 16)) &
                                        ", bit " & to_string(b));
                        end if;
                    end loop;

                    regWrite(DbtRegs_c(r), DbtReset_c(r));
                    DbtImg_v(r) := DbtReset_c(r);
                end loop;

                checkCfg(CtrlRst_c, std_logic_vector(to_unsigned(Resp6_c, 16)), "0000", x"0000", x"00",
                         "RT and codec after the writes of DB-1");
                checkBcCfg("BC after the writes of DB-1");
                checkBmCfg("BM after the writes of DB-1");

                for k in 1 to 8 loop

                    for r in DbtRegs_c'range loop
                        rnd16(D16_v);
                        rnd16(E16_v);
                        regWrite(DbtRegs_c(r), D16_v & E16_v);
                        DbtImg_v(r) := DbtMask_c(r) and (D16_v & E16_v);
                        regCheck(DbtRegs_c(r), DbtImg_v(r), "random value, register 0x" &
                                 to_hstring(to_unsigned(DbtRegs_c(r), 16)));
                    end loop;

                    checkDbtCfg("random values, round " & to_string(k));
                end loop;

                -- Every write of DBT_ACQ_SUBMIT gives one pulse of one cycle on Cmd_DbtAcqSubmit, with the written
                -- fields on the configuration outputs in that cycle; the written value reads back
                for k in 1 to 8 loop
                    Cnt_v       := TbCmdDbtCyc(0);
                    N_v         := TbCmdDbtPls(0);
                    rnd16(D16_v);
                    regWrite(RegDbtAcqSubmit_c, x"0000" & D16_v);
                    DbtImg_v(5) := x"0000" & "00" & D16_v(13 downto 0);
                    clk(5);
                    check_value(TbCmdDbtCyc(0) - Cnt_v, 1, ERROR, "DBT_ACQ_SUBMIT " & to_string(k) & ": one cycle");
                    check_value(TbCmdDbtPls(0) - N_v, 1, ERROR, "DBT_ACQ_SUBMIT " & to_string(k) & ": one pulse");
                    check_value(TbDbtSubmitted, D16_v(13 downto 0), ERROR,
                                "DBT_ACQ_SUBMIT " & to_string(k) & ": the fields written with the pulse");
                    regCheck(RegDbtAcqSubmit_c, x"0000" & "00" & D16_v(13 downto 0),
                             "DBT_ACQ_SUBMIT " & to_string(k) & " reads back");
                end loop;

                -- DBT_COMMAND: each field gives one pulse of one cycle and reads 0; the other bits give none
                for c in 0 to 1 loop
                    Cnt_v    := TbCmdDbtCyc(c + 1);
                    N_v      := TbCmdDbtPls(c + 1);
                    Cnt2_v   := TbCmdDbtCyc(2 - c);
                    Exp_v    := (others => '0');
                    Exp_v(c) := '1';
                    regWrite(RegDbtCommand_c, Exp_v);
                    clk(5);
                    check_value(TbCmdDbtCyc(c + 1) - Cnt_v, 1, ERROR, "DBT_COMMAND bit " & to_string(c) & ": one cycle");
                    check_value(TbCmdDbtPls(c + 1) - N_v, 1, ERROR, "DBT_COMMAND bit " & to_string(c) & ": one pulse");
                    check_value(TbCmdDbtCyc(2 - c), Cnt2_v, ERROR,
                                "DBT_COMMAND bit " & to_string(c) & ": no pulse of the other command");
                end loop;

                regCheck(RegDbtCommand_c, x"00000000", "DBT_COMMAND reads 0");
                Cnt_v := TbCmdDbtCyc(1) + TbCmdDbtCyc(2);
                regWrite(RegDbtCommand_c, x"FFFFFFFC");
                regWrite(RegDbtCommand_c, x"00000003", "1110");
                clk(5);
                check_value(TbCmdDbtCyc(1) + TbCmdDbtCyc(2), Cnt_v, ERROR,
                            "DBT_COMMAND: no pulse for the other bits, a disabled byte");

                -- DBT_STATUS, DBT_COUNTS, DBT_WRITE_INDEX and DBT_LOST show the state inputs of DB-1
                for k in 1 to 16 loop
                    rnd16(D16_v);
                    rnd16(E16_v);
                    wait until rising_edge(TbClk);
                    TbStatDbtActive    <= D16_v(0);
                    TbStatDbtDtdPend   <= D16_v(1);
                    TbStatDbtDistRes   <= D16_v(4 downto 2);
                    TbStatDbtAcqState  <= D16_v(6 downto 5);
                    TbStatDbtAcqResult <= D16_v(11 downto 8);
                    TbStatDbtLate      <= D16_v(12);
                    TbStatDbtDed       <= D16_v(13);
                    TbStatDbtRefused   <= D16_v(14);
                    TbStatDbtDtcCount  <= E16_v(7 downto 0);
                    TbStatDbtAbc       <= E16_v(15 downto 8);
                    TbStatDbtFrames    <= D16_v(15 downto 8);
                    TbStatDbtWrIdx     <= E16_v(12 downto 0);
                    TbStatDbtLost      <= E16_v(7 downto 0) & D16_v(15 downto 8);
                    clk(2);
                    regCheck(RegDbtStatus_c, x"0000" & '0' & D16_v(14 downto 8) & '0' & D16_v(6 downto 0),
                             "DBT_STATUS, value " & to_string(k));
                    regCheck(RegDbtCounts_c, x"00" & D16_v(15 downto 8) & E16_v, "DBT_COUNTS, value " & to_string(k));
                    regCheck(RegDbtWriteIndex_c, x"0000" & "000" & E16_v(12 downto 0),
                             "DBT_WRITE_INDEX, value " & to_string(k));
                    regCheck(RegDbtLost_c, x"0000" & E16_v(7 downto 0) & D16_v(15 downto 8),
                             "DBT_LOST, value " & to_string(k));
                end loop;

                TbStatDbtActive    <= '0';
                TbStatDbtDtdPend   <= '0';
                TbStatDbtDistRes   <= "000";
                TbStatDbtAcqState  <= "00";
                TbStatDbtAcqResult <= "0000";
                TbStatDbtLate      <= '0';
                TbStatDbtDed       <= '0';
                TbStatDbtRefused   <= '0';
                TbStatDbtDtcCount  <= x"00";
                TbStatDbtAbc       <= x"00";
                TbStatDbtFrames    <= x"00";
                TbStatDbtWrIdx     <= (others => '0');
                TbStatDbtLost      <= x"0000";

                -- Each flag of DB-1 set by its event, kept by a written '0', cleared by a written '1', set by an event
                -- in or one cycle after the cycle of the clear; Irq with its enable
                for f in 23 to 27 loop
                    Exp_v           := (others => '0');
                    Exp_v(f)        := '1';
                    wait until rising_edge(TbClk);
                    TbEvDbt(f - 23) <= '1';
                    wait until rising_edge(TbClk);
                    TbEvDbt         <= (others => '0');
                    clk(2);
                    regCheck(RegIrqFlags_c, Exp_v, "flag " & to_string(f) & " of DB-1 set by its event");
                    check_value(TbIrq, '0', ERROR, "flag " & to_string(f) & ": no Irq without its enable");
                    regWrite(RegIrqEnable_c, FlagsAll_c and not Exp_v);
                    check_value(TbIrq, '0', ERROR, "flag " & to_string(f) & ": no Irq with the other enables");
                    regWrite(RegIrqEnable_c, Exp_v);
                    check_value(TbIrq, '1', ERROR, "flag " & to_string(f) & ": Irq with its enable");
                    regWrite(RegIrqFlags_c, x"FFFFFFFF" and not Exp_v);
                    regCheck(RegIrqFlags_c, Exp_v, "flag " & to_string(f) & " kept by a written 0");
                    regWrite(RegIrqFlags_c, Exp_v);
                    regCheck(RegIrqFlags_c, x"00000000", "flag " & to_string(f) & " cleared by a written 1");
                    check_value(TbIrq, '0', ERROR, "flag " & to_string(f) & ": Irq after the clear");

                    for ofs in -1 to 1 loop
                        TbEvAtWrOfs <= ofs;
                        TbEvAtWr    <= f;
                        regWrite(RegIrqFlags_c, Exp_v);
                        TbEvAtWr    <= -1;
                        if ofs = -1 then
                            regCheck(RegIrqFlags_c, x"00000000", "flag " & to_string(f) & ": event before the clear");
                        else
                            regCheck(RegIrqFlags_c, Exp_v, "flag " & to_string(f) & ": event at offset " &
                                     to_string(ofs) & " of the clear");
                            regWrite(RegIrqFlags_c, Exp_v);
                        end if;
                        clk(2);
                    end loop;

                    regWrite(RegIrqEnable_c, x"00000000");
                end loop;

                checkDbtCfg("after the flags");

            end if;

        end loop;

        seqNote("end of the test sequence");
        o1553TestEnd(runner);
        wait;
    end process;

end architecture;
