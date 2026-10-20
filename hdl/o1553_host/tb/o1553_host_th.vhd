---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Harness of the o1553_host testbench: clock, the host interface, the UVVM AXI4-Lite VVC as the host,
-- the requester model of the memory port (access shapes of o1553_rt, every request checked for its
-- acceptance in its cycle, every response checked for its cycle, data and double error flag against
-- the reference model), the monitor of the host port reads, the counters of the pulse outputs and the
-- events aligned with the write cycle of the register file.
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

library work;
    use work.o1553_host_tb_pkg.all;
    use work.o1553_host_tb_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_host_th is
    generic (
        ClkFreqHz_g     : positive;
        RamRdLatency_g  : positive;
        EccPipeline_g   : natural;
        ScrubPeriodUs_g : natural
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_host_th is

    -- The clock period follows from the frequency generic of the testbench
    constant Period_c : time := 1 sec / ClkFreqHz_g;
    -- MemLatency = RamRdLatency_g + EccPipeline_g + 1 (HI-MEM-03), from the specification
    constant MemLat_c : positive := RamRdLatency_g + EccPipeline_g + 1;
    -- Instance of the AXI4-Lite VVC
    constant Axi_c    : natural := 1;

    -- Host port
    signal ArAddr  : std_logic_vector(15 downto 0);
    signal ArValid : std_logic;
    signal ArReady : std_logic;
    signal AwAddr  : std_logic_vector(15 downto 0);
    signal AwValid : std_logic;
    signal AwReady : std_logic;
    signal WData   : std_logic_vector(31 downto 0);
    signal WStrb   : std_logic_vector(3 downto 0);
    signal WValid  : std_logic;
    signal WReady  : std_logic;
    signal BResp   : std_logic_vector(1 downto 0);
    signal BValid  : std_logic;
    signal BReady  : std_logic;
    signal RData   : std_logic_vector(31 downto 0);
    signal RResp   : std_logic_vector(1 downto 0);
    signal RValid  : std_logic;
    signal RReady  : std_logic;

    -- Memory port
    signal MemValid    : std_logic                     := '0';
    signal MemReady    : std_logic;
    signal MemAddr     : std_logic_vector(12 downto 0) := (others => '0');
    signal MemWrite    : std_logic                     := '0';
    signal MemWrData   : std_logic_vector(15 downto 0) := (others => '0');
    signal MemRspValid : std_logic;
    signal MemRspData  : std_logic_vector(15 downto 0);
    signal MemRspDed   : std_logic;

    -- Events of the harness aligned with the write cycle, ORed with those of the test sequence
    signal EvLogPush   : std_logic := '0';
    signal EvTimeSync  : std_logic := '0';
    signal EvFrameSync : std_logic := '0';
    signal EvResetReq  : std_logic := '0';
    signal EvSelfTest  : std_logic := '0';
    signal LogPush     : std_logic;
    signal LogIrq      : std_logic;
    signal TimeSync    : std_logic;
    signal FrameSync   : std_logic;
    signal ResetReq    : std_logic;
    signal SelfTest    : std_logic;
    signal EvBit       : std_logic := '0';
    signal StatBit     : std_logic_vector(15 downto 0);

    -- A host read of the memory window between its address and its data handshake
    signal HostRdBusy : boolean := false;

begin

    i_ti_uvvm_engine : entity uvvm_vvc_framework.ti_uvvm_engine;

    p_clk : process is
    begin
        TbClk <= '0';
        wait for Period_c / 2;
        TbClk <= '1';
        wait for Period_c - Period_c / 2;
    end process;

    LogPush   <= TbLogPush or EvLogPush;
    LogIrq    <= TbLogIrq or EvLogPush;
    TimeSync  <= TbRtTimeSync or EvTimeSync;
    FrameSync <= TbRtFrameSync or EvFrameSync;
    ResetReq  <= TbRtResetReq or EvResetReq;
    SelfTest  <= TbRtSelfTest or EvSelfTest;
    StatBit   <= TbStatBit(15 downto 1) & (TbStatBit(0) or EvBit);

    i_dut : entity work.o1553_host
        generic map (
            ClkFreq_g      => real(ClkFreqHz_g),
            RamRdLatency_g => RamRdLatency_g,
            EccPipeline_g  => EccPipeline_g,
            ScrubPeriod_g  => real(ScrubPeriodUs_g) / 1.0e6
        )
        port map (
            Clk               => TbClk,
            RstIn             => TbRstIn,
            Rst               => TbRst,
            S_AxiLite_ArAddr  => ArAddr,
            S_AxiLite_ArValid => ArValid,
            S_AxiLite_ArReady => ArReady,
            S_AxiLite_AwAddr  => AwAddr,
            S_AxiLite_AwValid => AwValid,
            S_AxiLite_AwReady => AwReady,
            S_AxiLite_WData   => WData,
            S_AxiLite_WStrb   => WStrb,
            S_AxiLite_WValid  => WValid,
            S_AxiLite_WReady  => WReady,
            S_AxiLite_BResp   => BResp,
            S_AxiLite_BValid  => BValid,
            S_AxiLite_BReady  => BReady,
            S_AxiLite_RData   => RData,
            S_AxiLite_RResp   => RResp,
            S_AxiLite_RValid  => RValid,
            S_AxiLite_RReady  => RReady,
            Irq               => TbIrq,
            ErrInj_BitFlip    => TbErrInjFlip,
            ErrInj_Valid      => TbErrInjValid,
            Mem_Req_Valid     => MemValid,
            Mem_Req_Ready     => MemReady,
            Mem_Req_Addr      => MemAddr,
            Mem_Req_Write     => MemWrite,
            Mem_Req_WrData    => MemWrData,
            Mem_Rsp_Valid     => MemRspValid,
            Mem_Rsp_Data      => MemRspData,
            Mem_Rsp_Ded       => MemRspDed,
            Mem_InitDone      => TbInitDone,
            Log_WrIdx         => TbLogWrIdx,
            Log_Push          => LogPush,
            Log_Irq           => LogIrq,
            Time_Tag          => TbTimeTag,
            Ecc_DedEvent      => TbEccDedEvent,
            Rt_TimeSync       => TimeSync,
            Rt_FrameSync      => FrameSync,
            Rt_SyncData       => TbRtSyncData,
            Rt_ResetReq       => ResetReq,
            Rt_SelfTestReq    => SelfTest,
            Cfg_RtEn          => TbCfgRtEn,
            Cfg_BcstEn        => TbCfgBcstEn,
            Cfg_IllegalEn     => TbCfgIllegalEn,
            Cfg_LogErrors     => TbCfgLogErrors,
            Cfg_RespTime      => TbCfgRespTime,
            Cfg_ServiceReq    => TbCfgServiceReq,
            Cfg_Busy          => TbCfgBusy,
            Cfg_SubsysFlag    => TbCfgSubsysFlag,
            Cfg_TermFlag      => TbCfgTermFlag,
            Cfg_Vector        => TbCfgVector,
            Cfg_BitHost       => TbCfgBitHost,
            Cfg_BitClr        => TbCfgBitClr,
            Cfg_WrapEn        => TbCfgWrapEn,
            Cfg_TimeEn        => TbCfgTimeEn,
            Cfg_FrameEn       => TbCfgFrameEn,
            Cfg_HealthEn      => TbCfgHealthEn,
            Cfg_HealthSet     => TbCfgHealthSet,
            Cfg_AddrCheck     => TbCfgAddrCheck,
            Stat_Addr         => TbStatAddr,
            Stat_AddrValid    => TbStatAddrValid,
            Stat_AddrErr      => TbStatAddrErr,
            Stat_StatusWord   => TbStatStatusWord,
            Stat_LastCmd      => TbStatLastCmd,
            Stat_Bit          => StatBit,
            Stat_TfInhibit    => TbStatTfInhibit,
            Stat_Health       => TbStatHealth,
            Stat_Frame        => TbStatFrame,
            Stat_TxInUse      => TbStatTxInUse,
            Stat_TxInUseSa    => TbStatTxInUseSa,
            Stat_TxInUseBuf   => TbStatTxInUseBuf,
            Stat_TxInUsePend  => TbStatTxInUsePend,
            Stat_MsgActive    => TbStatMsgActive,
            Cfg_BusEn         => TbCfgBusEn,
            Cfg_MonEn         => TbCfgMonEn,
            Stat_TxEn         => TbStatTxEn,
            Stat_Shutdown     => TbStatShutdown,
            Stat_FailSafe     => TbStatFailSafe
        );

    i_axi : entity work.o1553_tb_axilite_master
        generic map (
            InstanceIdx_g => Axi_c,
            AddrWidth_g   => 16
        )
        port map (
            Clk     => TbClk,
            ArAddr  => ArAddr,
            ArValid => ArValid,
            ArReady => ArReady,
            AwAddr  => AwAddr,
            AwValid => AwValid,
            AwReady => AwReady,
            WData   => WData,
            WStrb   => WStrb,
            WValid  => WValid,
            WReady  => WReady,
            BResp   => BResp,
            BValid  => BValid,
            BReady  => BReady,
            RData   => RData,
            RResp   => RResp,
            RValid  => RValid,
            RReady  => RReady
        );

    -- Requester model of the memory port: holds each request until it is accepted, as the RT does, and fails on a
    -- request that waits more than one cycle (HI-MEM-02), applies writes to the reference model and expects every
    -- read response MemLat_c cycles after the acceptance
    p_req : process is
        constant Plan_c : positive := 160;
        constant Exp_c  : positive := 32;

        type NatArr_t is array (natural range <>) of natural;

        type DataArr_t is array (natural range <>) of std_logic_vector(15 downto 0);

        type BoolArr_t is array (natural range <>) of boolean;

        type ErrArr_t is array (natural range <>) of TbMemErr_t;

        -- Planned cycles: a request or a free cycle
        variable PlanReq_v   : BoolArr_t(0 to Plan_c - 1);
        variable PlanAddr_v  : NatArr_t(0 to Plan_c - 1);
        variable PlanWrite_v : std_logic_vector(0 to Plan_c - 1);
        variable PlanData_v  : DataArr_t(0 to Plan_c - 1);
        variable PlanLen_v   : natural := 0;
        variable PlanIdx_v   : natural := 0;
        -- Expected responses
        variable ExpAddr_v   : NatArr_t(0 to Exp_c - 1);
        variable ExpData_v   : DataArr_t(0 to Exp_c - 1);
        variable ExpErr_v    : ErrArr_t(0 to Exp_c - 1);
        variable ExpDue_v    : NatArr_t(0 to Exp_c - 1);
        variable ExpChk_v    : BoolArr_t(0 to Exp_c - 1);
        variable ExpDir_v    : BoolArr_t(0 to Exp_c - 1);
        variable ExpCnt_v    : natural := 0;
        -- State
        variable Cycle_v     : natural     := 0;
        variable Seed1_v     : positive    := 7;
        variable Seed2_v     : positive    := 13;
        variable Sweep_v     : natural     := 0;
        variable Mode_v      : TbReqMode_t := TbReqOff;
        variable DirSeen_v   : boolean     := false;
        variable DirReq_v    : boolean     := false;
        variable DirPres_v   : boolean     := false;
        variable IsDir_v     : boolean;
        variable Acc_v       : natural     := 0;
        variable Rsp_v       : natural     := 0;
        variable Data_v      : natural     := 0;
        variable Pres_v      : boolean;
        variable Held_v      : boolean;
        variable Wait_v      : natural     := 0;
        variable WaitMax_v   : natural     := 0;
        variable Waits_v     : natural     := 0;
        variable PAddr_v     : natural;
        variable PWrite_v    : std_logic;
        variable PData_v     : std_logic_vector(15 downto 0);
        variable Base_v      : natural;
        variable Kind_v      : natural;
        variable Gap_v       : natural;

        procedure rnd (
            lo     : natural;
            hi     : natural;
            result : out natural) is
            variable Rnd_v : real;
        begin
            uniform(Seed1_v, Seed2_v, Rnd_v);
            result := lo + integer(floor(Rnd_v * real(hi - lo + 1)));
            if result > hi then
                result := hi;
            end if;
        end procedure;

        -- Appends a request (write data from a running pattern) or free cycles to the plan
        procedure planReq (
            addr  : natural;
            write : std_logic) is
        begin
            PlanReq_v(PlanLen_v)  := true;
            PlanAddr_v(PlanLen_v) := addr;
            if write = '1' and TbReqWrites then
                PlanWrite_v(PlanLen_v) := '1';
            else
                PlanWrite_v(PlanLen_v) := '0';
            end if;
            PlanData_v(PlanLen_v) := tbPattern(addr, 1000 + Data_v);
            Data_v                := (Data_v + 1) mod 30000;
            PlanLen_v             := PlanLen_v + 1;
        end procedure;

        procedure planFree (n : natural) is
        begin

            for i in 1 to n loop
                PlanReq_v(PlanLen_v) := false;
                PlanLen_v            := PlanLen_v + 1;
            end loop;

        end procedure;

        procedure randAddr (result : out natural) is
        begin
            rnd(TbReqLo, TbReqHi, result);
        end procedure;

        -- Next operation of the generated traffic
        procedure planOp is
            variable A_v : natural;
        begin
            PlanLen_v := 0;
            PlanIdx_v := 0;

            case TbReqMode is

                when TbReqRt =>
                    rnd(0, 6, Kind_v);

                    case Kind_v is

                        when 0 =>
                            -- Lookup: two reads in consecutive cycles
                            randAddr(A_v);
                            planReq(A_v, '0');
                            randAddr(A_v);
                            planReq(A_v, '0');

                        when 1 =>
                            randAddr(A_v);
                            planReq(A_v, '0');

                        when 2 =>
                            randAddr(A_v);
                            planReq(A_v, '1');

                        when 3 =>
                            -- Publication: read the count, wait for it, write the status word and the count
                            randAddr(A_v);
                            planReq(A_v, '0');
                            planFree(MemLat_c + 1);
                            randAddr(A_v);
                            planReq(A_v, '1');
                            randAddr(A_v);
                            planReq(A_v, '1');

                        when others =>
                            -- Record, after a lookup for kind 5; kind 6, the end of a message: publication, the
                            -- lookup of the next command and the record (13 requests)
                            if Kind_v = 6 then
                                randAddr(A_v);
                                planReq(A_v, '0');
                                planFree(MemLat_c + 1);
                                randAddr(A_v);
                                planReq(A_v, '1');
                                randAddr(A_v);
                                planReq(A_v, '1');
                                planFree(1);
                            end if;
                            if Kind_v >= 5 then
                                randAddr(A_v);
                                planReq(A_v, '0');
                                randAddr(A_v);
                                planReq(A_v, '0');
                            end if;
                            rnd(TbReqLo, TbReqHi - 7, Base_v);

                            for i in 0 to 7 loop
                                planReq(Base_v + i, '1');
                            end loop;

                    end case;

                    -- The RT is quiet for microseconds between these operations; 64 free cycles keep every window
                    -- of 64 cycles at 13 requests or less
                    rnd(64, 100, Gap_v);
                    planFree(Gap_v);

                when TbReqBurst =>

                    for i in 1 to 16 loop
                        randAddr(A_v);
                        rnd(0, 1, Kind_v);
                        if Kind_v = 1 then
                            planReq(A_v, '1');
                        else
                            planReq(A_v, '0');
                        end if;
                    end loop;

                    -- 16 requests in every window of 64 cycles
                    rnd(48, 60, Gap_v);
                    planFree(Gap_v);

                when TbReqSweep =>
                    if Sweep_v <= TbReqHi then
                        planReq(Sweep_v, '0');
                        Sweep_v := Sweep_v + 1;
                    end if;

                when TbReqHog =>
                    randAddr(A_v);
                    planReq(A_v, '0');

                when others =>
                    null;

            end case;

        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        wait until rising_edge(TbClk);
        Cycle_v := Cycle_v + 1;

        if TbRst = '1' then
            -- Reset: no requests, responses lost
            MemValid  <= '0';
            ExpCnt_v  := 0;
            PlanLen_v := 0;
            PlanIdx_v := 0;
            DirReq_v  := false;
            DirPres_v := false;
            Wait_v    := 0;
            Held_v    := false;
        else

            -- A request not accepted is held, as the RT does; it may wait one cycle behind a host access
            Held_v := MemValid = '1' and MemReady = '0';
            if Held_v then
                Wait_v  := Wait_v + 1;
                Waits_v := Waits_v + 1;
                if Wait_v > WaitMax_v then
                    WaitMax_v := Wait_v;
                end if;
                if Wait_v = 2 then
                    alert(ERROR, "request of the protocol engine waits more than one cycle");
                end if;
            end if;

            -- Acceptance of the request presented in the last cycle
            if MemValid = '1' and MemReady = '1' then
                Wait_v    := 0;
                Acc_v     := Acc_v + 1;
                IsDir_v   := DirPres_v;
                DirPres_v := false;
                if TbInitDone = '0' then
                    TbCovProtInit <= true;
                end if;
                if HostRdBusy then
                    TbCovProtHost <= true;
                    if TbInitDone = '0' then
                        TbCovProtHostInit <= true;
                    end if;
                end if;
                if MemWrite = '1' then
                    TbRef_v.write(to_integer(unsigned(MemAddr)), MemWrData);
                    if IsDir_v then
                        DirReq_v := false;
                        TbDirAck <= not TbDirAck;
                    end if;
                elsif ExpCnt_v < Exp_c then
                    ExpAddr_v(ExpCnt_v) := to_integer(unsigned(MemAddr));
                    ExpData_v(ExpCnt_v) := TbRef_v.read(to_integer(unsigned(MemAddr)));
                    ExpErr_v(ExpCnt_v)  := TbRef_v.err(to_integer(unsigned(MemAddr)));
                    ExpDue_v(ExpCnt_v)  := Cycle_v + MemLat_c;
                    ExpChk_v(ExpCnt_v)  := TbReqCheck and TbInitDone = '1';
                    ExpDir_v(ExpCnt_v)  := IsDir_v;
                    ExpCnt_v            := ExpCnt_v + 1;
                else
                    alert(ERROR, "requester model: too many reads in flight");
                end if;
            end if;

            -- Read response
            if MemRspValid = '1' then
                if ExpCnt_v = 0 then
                    alert(ERROR, "response without a read");
                else
                    check_value(Cycle_v, ExpDue_v(0), ERROR,
                                "response cycle of the read of 0x" & to_hstring(to_unsigned(ExpAddr_v(0), 16)) &
                                " (MemLatency " & to_string(MemLat_c) & ")");
                    check_value(MemRspDed = '1', ExpErr_v(0) = TbMemDouble, ERROR,
                                "double error flag of the read of 0x" & to_hstring(to_unsigned(ExpAddr_v(0), 16)));
                    if ExpChk_v(0) and ExpErr_v(0) /= TbMemDouble then
                        check_value(MemRspData, ExpData_v(0), ERROR,
                                    "data of the read of 0x" & to_hstring(to_unsigned(ExpAddr_v(0), 16)));
                    end if;
                    if ExpDir_v(0) then
                        TbDirRspData <= MemRspData;
                        TbDirRspDed  <= MemRspDed;
                        TbDirAck     <= not TbDirAck;
                        DirReq_v     := false;
                    end if;
                    Rsp_v := Rsp_v + 1;

                    for i in 0 to Exp_c - 2 loop
                        ExpAddr_v(i) := ExpAddr_v(i + 1);
                        ExpData_v(i) := ExpData_v(i + 1);
                        ExpErr_v(i)  := ExpErr_v(i + 1);
                        ExpDue_v(i)  := ExpDue_v(i + 1);
                        ExpChk_v(i)  := ExpChk_v(i + 1);
                        ExpDir_v(i)  := ExpDir_v(i + 1);
                    end loop;

                    ExpCnt_v := ExpCnt_v - 1;
                end if;
            elsif ExpCnt_v > 0 and ExpDue_v(0) < Cycle_v + 1 then
                alert(ERROR, "no response to the read of 0x" & to_hstring(to_unsigned(ExpAddr_v(0), 16)) &
                             " " & to_string(MemLat_c) & " cycles after its acceptance");

                for i in 0 to Exp_c - 2 loop
                    ExpAddr_v(i) := ExpAddr_v(i + 1);
                    ExpData_v(i) := ExpData_v(i + 1);
                    ExpErr_v(i)  := ExpErr_v(i + 1);
                    ExpDue_v(i)  := ExpDue_v(i + 1);
                    ExpChk_v(i)  := ExpChk_v(i + 1);
                    ExpDir_v(i)  := ExpDir_v(i + 1);
                end loop;

                ExpCnt_v := ExpCnt_v - 1;
            end if;

            -- Next request: a directed request of the test sequence, else the plan of the generated traffic
            if TbReqMode /= Mode_v then
                Mode_v    := TbReqMode;
                Sweep_v   := TbReqLo;
                PlanLen_v := 0;
                PlanIdx_v := 0;
            end if;
            Pres_v := false;
            if Held_v then
                Pres_v := true;
            elsif TbDirReq /= DirSeen_v and not DirReq_v then
                DirSeen_v := TbDirReq;
                DirReq_v  := true;
                DirPres_v := true;
                Pres_v    := true;
                PAddr_v   := TbDirAddr;
                PWrite_v  := TbDirWrite;
                PData_v   := TbDirData;
            else
                if PlanIdx_v >= PlanLen_v then
                    planOp;
                end if;
                if PlanIdx_v < PlanLen_v then
                    if PlanReq_v(PlanIdx_v) then
                        Pres_v   := true;
                        PAddr_v  := PlanAddr_v(PlanIdx_v);
                        PWrite_v := PlanWrite_v(PlanIdx_v);
                        PData_v  := PlanData_v(PlanIdx_v);
                    end if;
                    PlanIdx_v := PlanIdx_v + 1;
                end if;
            end if;
            if Held_v then
                null;
            elsif Pres_v then
                MemValid  <= '1';
                MemAddr   <= std_logic_vector(to_unsigned(PAddr_v, 13));
                MemWrite  <= PWrite_v;
                MemWrData <= PData_v;
            else
                MemValid <= '0';
            end if;
        end if;

        TbReqAcc     <= Acc_v;
        TbReqWaitMax <= WaitMax_v;
        TbReqWaits   <= Waits_v;
        TbReqRsp     <= Rsp_v;
        TbReqOut     <= ExpCnt_v;
        TbReqIdle    <= not Pres_v and PlanIdx_v >= PlanLen_v and not DirReq_v;
    end process;

    -- Host port monitor: cycles from the read address handshake to the read data handshake, per read; a read of the
    -- memory window in flight (conflict coverage)
    p_rdmon : process is
        variable Start_v   : natural := 0;
        variable Cycle_v   : natural := 0;
        variable Busy_v    : boolean := false;
        variable Max_v     : natural := 0;
        variable Cnt_v     : natural := 0;
        variable ClrSeen_v : boolean := false;
    begin
        wait until rising_edge(TbClk);
        Cycle_v := Cycle_v + 1;
        if TbRdLatClr /= ClrSeen_v then
            ClrSeen_v := TbRdLatClr;
            Max_v     := 0;
        end if;
        if ArValid = '1' and ArReady = '1' then
            Start_v := Cycle_v;
            Busy_v  := true;
            if ArAddr(15) = '1' then
                HostRdBusy <= true;
                if TbInitDone = '0' then
                    TbCovHostInit <= true;
                end if;
            end if;
        end if;
        if RValid = '1' and RReady = '1' and Busy_v then
            Busy_v       := false;
            HostRdBusy   <= false;
            Cnt_v        := Cnt_v + 1;
            TbRdLatLast  <= Cycle_v - Start_v;
            TbRdRespLast <= RResp;
            if RResp = "00" and Cycle_v - Start_v > Max_v then
                Max_v := Cycle_v - Start_v;
            end if;
        end if;
        if TbRst = '1' then
            Busy_v     := false;
            HostRdBusy <= false;
        end if;
        TbRdLatMax <= Max_v;
        TbRdCount  <= Cnt_v;
    end process;

    -- Pulse outputs: cycles active, rising edges of the activity, OR of the values
    p_pulse : process is
        variable AddrCheck_v : std_logic := '0';
        variable BitClr_v    : boolean   := false;
        variable Health_v    : boolean   := false;
        variable Ded_v       : std_logic := '0';
    begin
        -- The outputs are defined from the first reset cycle on
        wait until rising_edge(TbClk) and TbRst = '0';
        if TbCfgAddrCheck = '1' then
            TbAddrCheckCyc <= TbAddrCheckCyc + 1;
            if AddrCheck_v = '0' then
                TbAddrCheckPls <= TbAddrCheckPls + 1;
            end if;
        end if;
        AddrCheck_v := TbCfgAddrCheck;
        if TbCfgBitClr /= x"00" then
            TbBitClrCyc <= TbBitClrCyc + 1;
            TbBitClrOr  <= TbBitClrOr or TbCfgBitClr;
            if not BitClr_v then
                TbBitClrPls <= TbBitClrPls + 1;
            end if;
        end if;
        BitClr_v := TbCfgBitClr /= x"00";
        if TbCfgHealthSet /= x"0000" then
            TbHealthSetCyc <= TbHealthSetCyc + 1;
            TbHealthSetOr  <= TbHealthSetOr or TbCfgHealthSet;
            if not Health_v then
                TbHealthSetPls <= TbHealthSetPls + 1;
            end if;
        end if;
        Health_v := TbCfgHealthSet /= x"0000";
        if TbEccDedEvent = '1' then
            TbDedEvtCyc <= TbDedEvtCyc + 1;
            if Ded_v = '0' then
                TbDedEvtPls <= TbDedEvtPls + 1;
            end if;
        end if;
        Ded_v := TbEccDedEvent;
    end process;

    -- Event in the cycle in which the register file takes a write (TbEvAtWrOfs = 0), one cycle before or after:
    -- olo_axi_lite_slave takes the write data 1 cycle after the address and presents the write in the next cycle.
    -- The BIT event raises bit 0 of the BIT word until the test sequence ends the selection.
    p_evwr : process is
    begin
        wait until rising_edge(TbClk);
        if TbEvAtWr < 0 then
            EvBit <= '0';
        end if;
        if AwValid = '1' and AwReady = '1' and TbEvAtWr >= 0 then

            for i in 0 to TbEvAtWrOfs loop
                wait until rising_edge(TbClk);
                if i = 0 then
                    check_value(WValid = '1' and WReady = '1', ERROR,
                                "write data handshake 1 cycle after the address handshake");
                end if;
            end loop;

            case TbEvAtWr is

                when 0 =>
                    EvLogPush <= '1';

                when 2 =>
                    EvTimeSync <= '1';

                when 3 =>
                    EvFrameSync <= '1';

                when 4 =>
                    EvResetReq <= '1';

                when 5 =>
                    EvSelfTest <= '1';

                when 6 =>
                    EvBit <= '1';

                when others =>
                    null;

            end case;

            wait until rising_edge(TbClk);
            EvLogPush   <= '0';
            EvTimeSync  <= '0';
            EvFrameSync <= '0';
            EvResetReq  <= '0';
            EvSelfTest  <= '0';
            if TbEvAtWrOfs = -1 then
                check_value(WValid = '1' and WReady = '1', ERROR,
                            "write data handshake 1 cycle after the address handshake");
            end if;
        end if;
    end process;

end architecture;
