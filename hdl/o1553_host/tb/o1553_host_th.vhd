---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Harness of the o1553_host testbench: clock, the host interface, the UVVM AXI4-Lite VVC as the host,
-- the requester models of the memory ports of the RT, the BC and the BM (access shapes of o1553_rt,
-- o1553_bc and o1553_bm, every request checked for its acceptance, every response checked for its port,
-- cycle, data and double error flag against the reference model), the monitor of the host port reads, the
-- coverage of the engines, the counters of the pulse outputs and the events aligned with the write
-- cycle of the register file.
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
        ClkFreqHz_g        : positive;
        RamRdLatency_g     : positive;
        EccPipeline_g      : natural;
        ScrubPeriodUs_g    : natural;
        IncludeBc_g        : boolean;
        AllowOpenProfile_g : boolean;
        IncludeBm_g        : boolean;
        IncludeDbt_g       : boolean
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

    -- Memory port of the BC
    signal BcValid    : std_logic                     := '0';
    signal BcReady    : std_logic;
    signal BcAddr     : std_logic_vector(12 downto 0) := (others => '0');
    signal BcWrite    : std_logic                     := '0';
    signal BcWrData   : std_logic_vector(15 downto 0) := (others => '0');
    signal BcRspValid : std_logic;
    signal BcRspData  : std_logic_vector(15 downto 0);
    signal BcRspDed   : std_logic;

    -- Memory port of the BM
    signal BmValid    : std_logic                     := '0';
    signal BmReady    : std_logic;
    signal BmAddr     : std_logic_vector(12 downto 0) := (others => '0');
    signal BmWrite    : std_logic                     := '0';
    signal BmWrData   : std_logic_vector(15 downto 0) := (others => '0');
    signal BmRspValid : std_logic;
    signal BmRspData  : std_logic_vector(15 downto 0);
    signal BmRspDed   : std_logic;

    -- Memory port of DB-1
    signal DbtValid    : std_logic                     := '0';
    signal DbtReady    : std_logic;
    signal DbtAddr     : std_logic_vector(12 downto 0) := (others => '0');
    signal DbtWrite    : std_logic                     := '0';
    signal DbtWrData   : std_logic_vector(15 downto 0) := (others => '0');
    signal DbtRspValid : std_logic;
    signal DbtRspData  : std_logic_vector(15 downto 0);
    signal DbtRspDed   : std_logic;

    -- Events of the harness aligned with the write cycle, ORed with those of the test sequence
    signal EvLogPush   : std_logic                    := '0';
    signal EvTimeSync  : std_logic                    := '0';
    signal EvFrameSync : std_logic                    := '0';
    signal EvResetReq  : std_logic                    := '0';
    signal EvSelfTest  : std_logic                    := '0';
    signal LogPush     : std_logic;
    signal LogIrq      : std_logic;
    signal TimeSync    : std_logic;
    signal FrameSync   : std_logic;
    signal ResetReq    : std_logic;
    signal SelfTest    : std_logic;
    signal EvBit       : std_logic                    := '0';
    signal StatBit     : std_logic_vector(15 downto 0);
    signal EvBcWr      : std_logic_vector(9 downto 0) := (others => '0');
    signal EvBc        : std_logic_vector(9 downto 0);
    signal EvBmWr      : std_logic_vector(2 downto 0) := (others => '0');
    signal EvBm        : std_logic_vector(2 downto 0);
    signal EvDbtWr     : std_logic_vector(4 downto 0) := (others => '0');
    signal EvDbt       : std_logic_vector(4 downto 0);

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
    EvBc      <= TbEvBc or EvBcWr;
    EvBm      <= TbEvBm or EvBmWr;
    EvDbt     <= TbEvDbt or EvDbtWr;

    i_dut : entity work.o1553_host
        generic map (
            ClkFreq_g          => real(ClkFreqHz_g),
            RamRdLatency_g     => RamRdLatency_g,
            EccPipeline_g      => EccPipeline_g,
            ScrubPeriod_g      => real(ScrubPeriodUs_g) / 1.0e6,
            IncludeBc_g        => IncludeBc_g,
            AllowOpenProfile_g => AllowOpenProfile_g,
            IncludeBm_g        => IncludeBm_g,
            IncludeDbt_g       => IncludeDbt_g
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
            BcMem_Req_Valid   => BcValid,
            BcMem_Req_Ready   => BcReady,
            BcMem_Req_Addr    => BcAddr,
            BcMem_Req_Write   => BcWrite,
            BcMem_Req_WrData  => BcWrData,
            BcMem_Rsp_Valid   => BcRspValid,
            BcMem_Rsp_Data    => BcRspData,
            BcMem_Rsp_Ded     => BcRspDed,
            BmMem_Req_Valid   => BmValid,
            BmMem_Req_Ready   => BmReady,
            BmMem_Req_Addr    => BmAddr,
            BmMem_Req_Write   => BmWrite,
            BmMem_Req_WrData  => BmWrData,
            BmMem_Rsp_Valid   => BmRspValid,
            BmMem_Rsp_Data    => BmRspData,
            BmMem_Rsp_Ded     => BmRspDed,
            DbtMem_Req_Valid  => DbtValid,
            DbtMem_Req_Ready  => DbtReady,
            DbtMem_Req_Addr   => DbtAddr,
            DbtMem_Req_Write  => DbtWrite,
            DbtMem_Req_WrData => DbtWrData,
            DbtMem_Rsp_Valid  => DbtRspValid,
            DbtMem_Rsp_Data   => DbtRspData,
            DbtMem_Rsp_Ded    => DbtRspDed,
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
            Stat_FailSafe     => TbStatFailSafe,
            Cfg_BcProfile     => TbCfgBcProfile,
            Cfg_BcTimeSync    => TbCfgBcTimeSync,
            Cfg_BcTickSrc     => TbCfgBcTickSrc,
            Cfg_BcFrames      => TbCfgBcFrames,
            Cfg_BcFrameTime   => TbCfgBcFrameTime,
            Cfg_BcTickTimeout => TbCfgBcTickTimeout,
            Cfg_BcTsDelay     => TbCfgBcTsDelay,
            Cfg_BcLatchTime   => TbCfgBcLatchTime,
            Cfg_BcTimeout     => TbCfgBcTimeout,
            Cfg_BcGap         => TbCfgBcGap,
            Cfg_BcFrameTable  => TbCfgBcFrameTable,
            Cfg_BcStatusTable => TbCfgBcStatusTable,
            Cfg_BcRtBus       => TbCfgBcRtBus,
            Cfg_BcFrameRsvd   => TbCfgBcFrameRsvd,
            Cmd_BcStart       => TbCmdBc(0),
            Cmd_BcStop        => TbCmdBc(1),
            Cmd_BcTick        => TbCmdBc(2),
            Cmd_BcFsClr       => TbCmdBc(4 downto 3),
            Stat_BcActive     => TbStatBcActive,
            Stat_BcState      => TbStatBcState,
            Stat_BcFrameNum   => TbStatBcFrameNum,
            Stat_BcFrameCount => TbStatBcFrameCount,
            Ev_BcFrame        => EvBc(0),
            Ev_BcBusy         => EvBc(1),
            Ev_BcNotSent      => EvBc(2),
            Ev_BcLate         => EvBc(3),
            Ev_BcTickMissing  => EvBc(4),
            Ev_BcTickEarly    => EvBc(5),
            Ev_BcListEnd      => EvBc(6),
            Ev_BcStopped      => EvBc(7),
            Ev_BcStartRefused => EvBc(8),
            Ev_BcRoleErr      => EvBc(9),
            Cfg_BmEn          => TbCfgBmEn,
            Cfg_BmFilter      => TbCfgBmFilter,
            Cfg_BmOutside     => TbCfgBmOutside,
            Cfg_BmActivity    => TbCfgBmActivity,
            Cfg_BmTimeout     => TbCfgBmTimeout,
            Cfg_BmRingBase    => TbCfgBmRingBase,
            Cfg_BmRingSize    => TbCfgBmRingSize,
            Cfg_BmFilterBase  => TbCfgBmFilterBase,
            Cfg_BmRdIdx       => TbCfgBmRdIdx,
            Cfg_BmIrqLevel    => TbCfgBmIrqLevel,
            Cmd_BmLostClr     => TbCmdBmLostClr,
            Stat_BmActive     => TbStatBmActive,
            Stat_BmWrIdx      => TbStatBmWrIdx,
            Stat_BmLost       => TbStatBmLost,
            Stat_BmSeq        => TbStatBmSeq,
            Ev_BmRecord       => EvBm(0),
            Ev_BmOverflow     => EvBm(1),
            Ev_BmLevel        => EvBm(2),
            Cfg_DbtEn         => TbCfgDbtEn,
            Cfg_DbtM1En       => TbCfgDbtM1En,
            Cfg_DbtM1Sa       => TbCfgDbtM1Sa,
            Cfg_DbtRingBase   => TbCfgDbtRingBase,
            Cfg_DbtRingSize   => TbCfgDbtRingSize,
            Cfg_DbtRdIdx      => TbCfgDbtRdIdx,
            Cfg_DbtAcqBase    => TbCfgDbtAcqBase,
            Cfg_DbtAcqSize    => TbCfgDbtAcqSize,
            Cfg_DbtAcqQos     => TbCfgDbtAcqQos,
            Cfg_DbtAcqMode    => TbCfgDbtAcqMode,
            Cmd_DbtAcqSubmit  => TbCmdDbt(0),
            Cmd_DbtAcqReset   => TbCmdDbt(1),
            Cmd_DbtClr        => TbCmdDbt(2),
            Stat_DbtActive    => TbStatDbtActive,
            Stat_DbtDtdPend   => TbStatDbtDtdPend,
            Stat_DbtDistRes   => TbStatDbtDistRes,
            Stat_DbtAcqState  => TbStatDbtAcqState,
            Stat_DbtAcqResult => TbStatDbtAcqResult,
            Stat_DbtLate      => TbStatDbtLate,
            Stat_DbtDed       => TbStatDbtDed,
            Stat_DbtRefused   => TbStatDbtRefused,
            Stat_DbtDtcCount  => TbStatDbtDtcCount,
            Stat_DbtAbc       => TbStatDbtAbc,
            Stat_DbtFrames    => TbStatDbtFrames,
            Stat_DbtWrIdx     => TbStatDbtWrIdx,
            Stat_DbtLost      => TbStatDbtLost,
            Ev_DbtBlock       => EvDbt(0),
            Ev_DbtLengthError => EvDbt(1),
            Ev_DbtAcqDone     => EvDbt(2),
            Ev_DbtReset       => EvDbt(3),
            Ev_DbtOverflow    => EvDbt(4)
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
        variable DedCnt_v    : natural     := 0;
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
                    if MemRspDed = '1' then
                        DedCnt_v := DedCnt_v + 1;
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
        TbReqDed     <= DedCnt_v;
        TbReqOut     <= ExpCnt_v;
        TbReqIdle    <= not Pres_v and PlanIdx_v >= PlanLen_v and not DirReq_v;
    end process;

    -- Requester model of the memory port of the BC: the jobs of o1553_bc (architecture of o1553_bc, section 8.1); a
    -- request is held until it is accepted or, with TbBcWithdraw, withdrawn as the BC does when it becomes inactive
    -- (BC-RO-02). Fails on a request that waits two cycles in which the RT makes no request (HI-MEM-06), applies
    -- writes to the reference model and expects every read response MemLat_c cycles after the acceptance, on this
    -- port only (HI-MEM-05)
    p_bcreq : process is
        constant Plan_c : positive := 96;
        constant Exp_c  : positive := 32;

        type DataArr_t is array (natural range <>) of std_logic_vector(15 downto 0);

        type BoolArr_t is array (natural range <>) of boolean;

        type ErrArr_t is array (natural range <>) of TbMemErr_t;

        -- Planned cycles: a request or a free cycle
        variable PlanReq_v   : BoolArr_t(0 to Plan_c - 1);
        variable PlanAddr_v  : TbNatArr_t(0 to Plan_c - 1);
        variable PlanWrite_v : std_logic_vector(0 to Plan_c - 1);
        variable PlanData_v  : DataArr_t(0 to Plan_c - 1);
        variable PlanLen_v   : natural := 0;
        variable PlanIdx_v   : natural := 0;
        -- Expected responses
        variable ExpAddr_v   : TbNatArr_t(0 to Exp_c - 1);
        variable ExpData_v   : DataArr_t(0 to Exp_c - 1);
        variable ExpErr_v    : ErrArr_t(0 to Exp_c - 1);
        variable ExpDue_v    : TbNatArr_t(0 to Exp_c - 1);
        variable ExpChk_v    : BoolArr_t(0 to Exp_c - 1);
        variable ExpDir_v    : BoolArr_t(0 to Exp_c - 1);
        variable ExpCnt_v    : natural := 0;
        -- State
        variable Cycle_v     : natural    := 0;
        variable Seed1_v     : positive   := 17;
        variable Seed2_v     : positive   := 23;
        variable Mode_v      : TbBcMode_t := TbBcOff;
        variable DirSeen_v   : boolean    := false;
        variable DirReq_v    : boolean    := false;
        variable DirPres_v   : boolean    := false;
        variable IsDir_v     : boolean;
        variable Acc_v       : natural    := 0;
        variable Rsp_v       : natural    := 0;
        variable Wdr_v       : natural    := 0;
        variable DedCnt_v    : natural    := 0;
        variable Data_v      : natural    := 0;
        variable Pres_v      : boolean    := false;
        variable Held_v      : boolean;
        -- Cycles the request waited without a request of the RT; cycles without a request after a withdrawal
        variable Wait_v      : natural := 0;
        variable Quiet_v     : natural := 0;
        -- Reads accepted without a write or a cycle without a request between them; reads in flight
        variable Run_v       : natural := 0;
        variable RunMax_v    : natural := 0;
        variable OutMax_v    : natural := 0;
        variable PAddr_v     : natural;
        variable PWrite_v    : std_logic;
        variable PData_v     : std_logic_vector(15 downto 0);
        variable Base_v      : natural;
        variable Kind_v      : natural;
        variable N_v         : natural;
        variable Gap_v       : natural;
        variable Latch_v     : natural := 0;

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
            PlanReq_v(PlanLen_v)   := true;
            PlanAddr_v(PlanLen_v)  := addr;
            PlanWrite_v(PlanLen_v) := write;
            PlanData_v(PlanLen_v)  := tbPattern(addr, 40000 + Data_v);
            Data_v                 := (Data_v + 1) mod 20000;
            PlanLen_v              := PlanLen_v + 1;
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
            rnd(TbBcLo, TbBcHi, result);
        end procedure;

        -- Shift of the expected responses after a response or a missing one
        procedure popExp is
        begin

            for i in 0 to Exp_c - 2 loop
                ExpAddr_v(i) := ExpAddr_v(i + 1);
                ExpData_v(i) := ExpData_v(i + 1);
                ExpErr_v(i)  := ExpErr_v(i + 1);
                ExpDue_v(i)  := ExpDue_v(i + 1);
                ExpChk_v(i)  := ExpChk_v(i + 1);
                ExpDir_v(i)  := ExpDir_v(i + 1);
            end loop;

            ExpCnt_v := ExpCnt_v - 1;
        end procedure;

        -- Next job of the generated traffic
        procedure planOp is
            variable A_v : natural;
        begin
            PlanLen_v := 0;
            PlanIdx_v := 0;

            case TbBcMode is

                when TbBcShapes =>
                    rnd(0, 7, Kind_v);

                    case Kind_v is

                        when 0 =>

                            -- Fetch: the slot (2 words) and the descriptor words 0 to 3, 11, 13, 14
                            for i in 1 to 9 loop
                                randAddr(A_v);
                                planReq(A_v, '0');
                            end loop;

                        when 1 =>
                            -- Data word read
                            randAddr(A_v);
                            planReq(A_v, '0');

                        when 2 | 4 =>
                            -- Data word write, status table entry
                            randAddr(A_v);
                            planReq(A_v, '1');

                        when 3 =>

                            -- Publication and results: six writes
                            for i in 1 to 6 loop
                                randAddr(A_v);
                                planReq(A_v, '1');
                            end loop;

                        when 5 =>
                            -- Event record: 8 words
                            rnd(TbBcLo, TbBcHi - 7, Base_v);

                            for i in 0 to 7 loop
                                planReq(Base_v + i, '1');
                            end loop;

                        when 6 =>
                            -- Latch walk: 15 words read ahead in every second walk, 8 to 14 in the others, then latch
                            -- words between the reads of the next slots
                            Latch_v := Latch_v + 1;
                            if Latch_v mod 2 = 1 then
                                N_v := 15;
                            else
                                rnd(8, 14, N_v);
                            end if;

                            for i in 1 to N_v loop
                                randAddr(A_v);
                                planReq(A_v, '0');
                            end loop;

                            for i in 1 to N_v / 3 loop
                                randAddr(A_v);
                                planReq(A_v, '1');
                                randAddr(A_v);
                                planReq(A_v, '0');
                                randAddr(A_v);
                                planReq(A_v, '0');
                            end loop;

                        when others =>
                            -- Message count: read, wait for the response, write
                            randAddr(A_v);
                            planReq(A_v, '0');
                            planFree(MemLat_c + 1);
                            planReq(A_v, '1');

                    end case;

                    rnd(1, 20, Gap_v);
                    planFree(Gap_v);

                when TbBcHog =>
                    randAddr(A_v);
                    rnd(0, 1, Kind_v);
                    if Kind_v = 1 then
                        planReq(A_v, '1');
                    else
                        planReq(A_v, '0');
                    end if;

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
            BcValid   <= '0';
            ExpCnt_v  := 0;
            PlanLen_v := 0;
            PlanIdx_v := 0;
            DirReq_v  := false;
            DirPres_v := false;
            Wait_v    := 0;
            Quiet_v   := 0;
            Run_v     := 0;
            Held_v    := false;
            Pres_v    := false;
        else

            -- A request not accepted is held; it may wait one cycle in which the RT makes no request
            Held_v := BcValid = '1' and BcReady = '0';
            if Held_v and MemValid = '0' then
                Wait_v := Wait_v + 1;
                if Wait_v = 2 then
                    alert(ERROR, "BC port: request waits two cycles in which the RT makes no request");
                end if;
            end if;

            -- Acceptance of the request presented in the last cycle
            if BcValid = '1' and BcReady = '1' then
                Wait_v    := 0;
                Acc_v     := Acc_v + 1;
                IsDir_v   := DirPres_v;
                DirPres_v := false;
                if BcWrite = '1' then
                    Run_v := 0;
                    TbRef_v.write(to_integer(unsigned(BcAddr)), BcWrData);
                    if IsDir_v then
                        DirReq_v   := false;
                        TbBcDirAck <= not TbBcDirAck;
                    end if;
                elsif ExpCnt_v < Exp_c then
                    Run_v               := Run_v + 1;
                    ExpAddr_v(ExpCnt_v) := to_integer(unsigned(BcAddr));
                    ExpData_v(ExpCnt_v) := TbRef_v.read(to_integer(unsigned(BcAddr)));
                    ExpErr_v(ExpCnt_v)  := TbRef_v.err(to_integer(unsigned(BcAddr)));
                    ExpDue_v(ExpCnt_v)  := Cycle_v + MemLat_c;
                    ExpChk_v(ExpCnt_v)  := TbInitDone = '1';
                    ExpDir_v(ExpCnt_v)  := IsDir_v;
                    ExpCnt_v            := ExpCnt_v + 1;
                else
                    alert(ERROR, "requester model of the BC: too many reads in flight");
                end if;
                if Run_v > RunMax_v then
                    RunMax_v := Run_v;
                end if;
            elsif BcValid = '0' then
                Run_v := 0;
            end if;

            -- Read response
            if BcRspValid = '1' then
                if Quiet_v > 0 then
                    TbCovEngTail <= true;
                end if;
                if ExpCnt_v = 0 then
                    alert(ERROR, "BC port: response without a read");
                else
                    check_value(Cycle_v, ExpDue_v(0), ERROR,
                                "BC port: response cycle of the read of 0x" &
                                to_hstring(to_unsigned(ExpAddr_v(0), 16)) & " (MemLatency " & to_string(MemLat_c) &
                                ")");
                    check_value(BcRspDed = '1', ExpErr_v(0) = TbMemDouble, ERROR,
                                "BC port: double error flag of the read of 0x" &
                                to_hstring(to_unsigned(ExpAddr_v(0), 16)));
                    if ExpChk_v(0) and ExpErr_v(0) /= TbMemDouble then
                        check_value(BcRspData, ExpData_v(0), ERROR,
                                    "BC port: data of the read of 0x" & to_hstring(to_unsigned(ExpAddr_v(0), 16)));
                    end if;
                    if ExpDir_v(0) then
                        TbBcDirRspData <= BcRspData;
                        TbBcDirRspDed  <= BcRspDed;
                        TbBcDirAck     <= not TbBcDirAck;
                        DirReq_v       := false;
                    end if;
                    if BcRspDed = '1' then
                        DedCnt_v := DedCnt_v + 1;
                    end if;
                    Rsp_v := Rsp_v + 1;
                    popExp;
                end if;
            elsif ExpCnt_v > 0 and ExpDue_v(0) < Cycle_v + 1 then
                alert(ERROR, "BC port: no response to the read of 0x" & to_hstring(to_unsigned(ExpAddr_v(0), 16)) &
                             " " & to_string(MemLat_c) & " cycles after its acceptance");
                popExp;
            end if;
            if ExpCnt_v > OutMax_v then
                OutMax_v := ExpCnt_v;
            end if;

            -- Next request: the held one, unless the BC withdraws it; a directed request of the test sequence, else
            -- the plan of the generated traffic
            if TbBcMode /= Mode_v then
                Mode_v    := TbBcMode;
                PlanLen_v := 0;
                PlanIdx_v := 0;
                Run_v     := 0;
            end if;
            if Held_v and TbBcWithdraw and not DirPres_v then
                rnd(0, 3, Kind_v);
                if Kind_v = 0 then
                    -- The BC becomes inactive: no request for MemLatency + 4 cycles, its reads in flight return
                    Held_v      := false;
                    Wait_v      := 0;
                    Wdr_v       := Wdr_v + 1;
                    PlanLen_v   := 0;
                    PlanIdx_v   := 0;
                    Quiet_v     := MemLat_c + 4;
                    TbCovEngWdr <= true;
                end if;
            end if;
            Pres_v := false;
            if Held_v then
                Pres_v := true;
            elsif Quiet_v > 0 then
                Quiet_v := Quiet_v - 1;
            elsif TbBcDirReq /= DirSeen_v and not DirReq_v then
                DirSeen_v := TbBcDirReq;
                DirReq_v  := true;
                DirPres_v := true;
                Pres_v    := true;
                PAddr_v   := TbBcDirAddr;
                PWrite_v  := TbBcDirWrite;
                PData_v   := TbBcDirData;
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
                BcValid  <= '1';
                BcAddr   <= std_logic_vector(to_unsigned(PAddr_v, 13));
                BcWrite  <= PWrite_v;
                BcWrData <= PData_v;
            else
                BcValid <= '0';
            end if;
        end if;

        TbBcAcc    <= Acc_v;
        TbBcRsp    <= Rsp_v;
        TbBcOut    <= ExpCnt_v;
        TbBcWdr    <= Wdr_v;
        TbBcDed    <= DedCnt_v;
        TbBcRunMax <= RunMax_v;
        TbBcOutMax <= OutMax_v;
        TbBcIdle   <= not Pres_v and PlanIdx_v >= PlanLen_v and not DirReq_v and Quiet_v = 0;
    end process;

    -- Requester model of the memory port of the BM: the jobs of o1553_bm (architecture of o1553_bm, sections 6 and 7);
    -- a request is held until it is accepted or, with TbBmWithdraw, withdrawn as the BM does when it becomes inactive
    -- (BM-EN-03). Fails on a request that waits two consecutive cycles in which neither the RT nor the BC makes a
    -- request (the host access takes at most one of two consecutive cycles, HI-MEM-07), on a grant in a cycle with a
    -- request of the RT or the BC (priority), applies writes to the reference model and expects every read response
    -- MemLat_c cycles after the acceptance, on this port only (HI-MEM-05)
    p_bmreq : process is
        constant Plan_c : positive := 96;
        constant Exp_c  : positive := 32;

        type DataArr_t is array (natural range <>) of std_logic_vector(15 downto 0);

        type BoolArr_t is array (natural range <>) of boolean;

        type ErrArr_t is array (natural range <>) of TbMemErr_t;

        -- Planned cycles: a request or a free cycle
        variable PlanReq_v   : BoolArr_t(0 to Plan_c - 1);
        variable PlanAddr_v  : TbNatArr_t(0 to Plan_c - 1);
        variable PlanWrite_v : std_logic_vector(0 to Plan_c - 1);
        variable PlanData_v  : DataArr_t(0 to Plan_c - 1);
        variable PlanLen_v   : natural := 0;
        variable PlanIdx_v   : natural := 0;
        -- Expected responses
        variable ExpAddr_v   : TbNatArr_t(0 to Exp_c - 1);
        variable ExpData_v   : DataArr_t(0 to Exp_c - 1);
        variable ExpErr_v    : ErrArr_t(0 to Exp_c - 1);
        variable ExpDue_v    : TbNatArr_t(0 to Exp_c - 1);
        variable ExpChk_v    : BoolArr_t(0 to Exp_c - 1);
        variable ExpDir_v    : BoolArr_t(0 to Exp_c - 1);
        variable ExpCnt_v    : natural := 0;
        -- State
        variable Cycle_v     : natural    := 0;
        variable Seed1_v     : positive   := 31;
        variable Seed2_v     : positive   := 37;
        variable Mode_v      : TbBmMode_t := TbBmOff;
        variable DirSeen_v   : boolean    := false;
        variable DirReq_v    : boolean    := false;
        variable DirPres_v   : boolean    := false;
        variable IsDir_v     : boolean;
        variable Acc_v       : natural    := 0;
        variable Rsp_v       : natural    := 0;
        variable Wdr_v       : natural    := 0;
        variable DedCnt_v    : natural    := 0;
        variable Data_v      : natural    := 0;
        variable Pres_v      : boolean    := false;
        variable Held_v      : boolean;
        -- Consecutive cycles the request waited without a request of the RT or the BC; cycles without a request after
        -- a withdrawal
        variable Wait_v      : natural := 0;
        variable Quiet_v     : natural := 0;
        -- Reads and writes accepted while the request stayed valid; reads in flight
        variable Run_v       : natural := 0;
        variable RunMax_v    : natural := 0;
        variable WrRun_v     : natural := 0;
        variable WrRunMax_v  : natural := 0;
        variable OutMax_v    : natural := 0;
        variable PAddr_v     : natural;
        variable PWrite_v    : std_logic;
        variable PData_v     : std_logic_vector(15 downto 0);
        variable Base_v      : natural;
        variable Kind_v      : natural;
        variable N_v         : natural;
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
            PlanReq_v(PlanLen_v)   := true;
            PlanAddr_v(PlanLen_v)  := addr;
            PlanWrite_v(PlanLen_v) := write;
            PlanData_v(PlanLen_v)  := tbPattern(addr, 50000 + Data_v);
            Data_v                 := (Data_v + 1) mod 10000;
            PlanLen_v              := PlanLen_v + 1;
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
            rnd(TbBmLo, TbBmHi, result);
        end procedure;

        -- Reads of the filter table: 2 or 4 in consecutive cycles
        procedure planFilter is
            variable A_v : natural;
        begin
            rnd(0, 1, N_v);

            for i in 1 to 2 + 2 * N_v loop
                randAddr(A_v);
                planReq(A_v, '0');
            end loop;

        end procedure;

        -- Writes of a record of n words to consecutive words of the range, wrapping in it
        procedure planRecord (n : natural) is
        begin
            randAddr(Base_v);

            for i in 0 to n - 1 loop
                planReq(TbBmLo + (Base_v - TbBmLo + i) mod (TbBmHi - TbBmLo + 1), '1');
            end loop;

        end procedure;

        -- Shift of the expected responses after a response or a missing one
        procedure popExp is
        begin

            for i in 0 to Exp_c - 2 loop
                ExpAddr_v(i) := ExpAddr_v(i + 1);
                ExpData_v(i) := ExpData_v(i + 1);
                ExpErr_v(i)  := ExpErr_v(i + 1);
                ExpDue_v(i)  := ExpDue_v(i + 1);
                ExpChk_v(i)  := ExpChk_v(i + 1);
                ExpDir_v(i)  := ExpDir_v(i + 1);
            end loop;

            ExpCnt_v := ExpCnt_v - 1;
        end procedure;

        -- Next job of the generated traffic
        procedure planOp is
            variable A_v : natural;
        begin
            PlanLen_v := 0;
            PlanIdx_v := 0;

            case TbBmMode is

                when TbBmShapes =>
                    rnd(0, 3, Kind_v);

                    case Kind_v is

                        when 0 =>
                            planFilter;

                        when 1 =>
                            -- Message record: 12 header words and 0 to 32 data words; every eighth one of 44
                            rnd(12, 44, N_v);
                            rnd(0, 7, Gap_v);
                            if Gap_v = 0 then
                                N_v := 44;
                            end if;
                            planRecord(N_v);

                        when 2 =>
                            -- Word or activity record
                            planRecord(6);

                        when others =>
                            -- Filter reads directly followed by the record
                            planFilter;
                            rnd(12, 44, N_v);
                            planRecord(N_v);

                    end case;

                    rnd(0, 20, Gap_v);
                    planFree(Gap_v);

                when TbBmHog =>
                    randAddr(A_v);
                    rnd(0, 1, Kind_v);
                    if Kind_v = 1 then
                        planReq(A_v, '1');
                    else
                        planReq(A_v, '0');
                    end if;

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
            BmValid   <= '0';
            ExpCnt_v  := 0;
            PlanLen_v := 0;
            PlanIdx_v := 0;
            DirReq_v  := false;
            DirPres_v := false;
            Wait_v    := 0;
            Quiet_v   := 0;
            Run_v     := 0;
            WrRun_v   := 0;
            Held_v    := false;
            Pres_v    := false;
        else

            -- Priority: no grant in a cycle with a request of the RT or the BC
            if BmReady = '1' and (MemValid = '1' or BcValid = '1') then
                alert(ERROR, "BM port: grant in a cycle with a request of the RT or the BC");
            end if;

            -- A request not accepted is held; it may wait one of two consecutive cycles without a request of the RT
            -- or the BC (a host access)
            Held_v := BmValid = '1' and BmReady = '0';
            if Held_v and MemValid = '0' and BcValid = '0' then
                Wait_v := Wait_v + 1;
                if Wait_v = 2 then
                    alert(ERROR, "BM port: request waits two consecutive cycles without a request of the RT or the BC");
                end if;
            else
                Wait_v := 0;
            end if;

            -- Acceptance of the request presented in the last cycle
            if BmValid = '1' and BmReady = '1' then
                Acc_v     := Acc_v + 1;
                IsDir_v   := DirPres_v;
                DirPres_v := false;
                if BmWrite = '1' then
                    Run_v   := 0;
                    WrRun_v := WrRun_v + 1;
                    TbRef_v.write(to_integer(unsigned(BmAddr)), BmWrData);
                    if IsDir_v then
                        DirReq_v   := false;
                        TbBmDirAck <= not TbBmDirAck;
                    end if;
                elsif ExpCnt_v < Exp_c then
                    WrRun_v             := 0;
                    Run_v               := Run_v + 1;
                    ExpAddr_v(ExpCnt_v) := to_integer(unsigned(BmAddr));
                    ExpData_v(ExpCnt_v) := TbRef_v.read(to_integer(unsigned(BmAddr)));
                    ExpErr_v(ExpCnt_v)  := TbRef_v.err(to_integer(unsigned(BmAddr)));
                    ExpDue_v(ExpCnt_v)  := Cycle_v + MemLat_c;
                    ExpChk_v(ExpCnt_v)  := TbInitDone = '1';
                    ExpDir_v(ExpCnt_v)  := IsDir_v;
                    ExpCnt_v            := ExpCnt_v + 1;
                else
                    alert(ERROR, "requester model of the BM: too many reads in flight");
                end if;
                if Run_v > RunMax_v then
                    RunMax_v := Run_v;
                end if;
                if WrRun_v > WrRunMax_v then
                    WrRunMax_v := WrRun_v;
                end if;
            elsif BmValid = '0' then
                Run_v   := 0;
                WrRun_v := 0;
            end if;

            -- Read response
            if BmRspValid = '1' then
                if Quiet_v > 0 then
                    TbCovEngBmTail <= true;
                end if;
                if ExpCnt_v = 0 then
                    alert(ERROR, "BM port: response without a read");
                else
                    check_value(Cycle_v, ExpDue_v(0), ERROR,
                                "BM port: response cycle of the read of 0x" &
                                to_hstring(to_unsigned(ExpAddr_v(0), 16)) & " (MemLatency " & to_string(MemLat_c) &
                                ")");
                    check_value(BmRspDed = '1', ExpErr_v(0) = TbMemDouble, ERROR,
                                "BM port: double error flag of the read of 0x" &
                                to_hstring(to_unsigned(ExpAddr_v(0), 16)));
                    if ExpChk_v(0) and ExpErr_v(0) /= TbMemDouble then
                        check_value(BmRspData, ExpData_v(0), ERROR,
                                    "BM port: data of the read of 0x" & to_hstring(to_unsigned(ExpAddr_v(0), 16)));
                    end if;
                    if ExpDir_v(0) then
                        TbBmDirRspData <= BmRspData;
                        TbBmDirRspDed  <= BmRspDed;
                        TbBmDirAck     <= not TbBmDirAck;
                        DirReq_v       := false;
                    end if;
                    if BmRspDed = '1' then
                        DedCnt_v := DedCnt_v + 1;
                    end if;
                    Rsp_v := Rsp_v + 1;
                    popExp;
                end if;
            elsif ExpCnt_v > 0 and ExpDue_v(0) < Cycle_v + 1 then
                alert(ERROR, "BM port: no response to the read of 0x" & to_hstring(to_unsigned(ExpAddr_v(0), 16)) &
                             " " & to_string(MemLat_c) & " cycles after its acceptance");
                popExp;
            end if;
            if ExpCnt_v > OutMax_v then
                OutMax_v := ExpCnt_v;
            end if;

            -- Next request: the held one, unless the BM withdraws it; a directed request of the test sequence, else
            -- the plan of the generated traffic
            if TbBmMode /= Mode_v then
                Mode_v    := TbBmMode;
                PlanLen_v := 0;
                PlanIdx_v := 0;
                Run_v     := 0;
                WrRun_v   := 0;
            end if;
            if Held_v and TbBmWithdraw and not DirPres_v then
                rnd(0, 3, Kind_v);
                if Kind_v = 0 then
                    -- The BM becomes inactive: no request for MemLatency + 4 cycles, its reads in flight return
                    Held_v        := false;
                    Wait_v        := 0;
                    Wdr_v         := Wdr_v + 1;
                    PlanLen_v     := 0;
                    PlanIdx_v     := 0;
                    Quiet_v       := MemLat_c + 4;
                    TbCovEngBmWdr <= true;
                end if;
            end if;
            Pres_v := false;
            if Held_v then
                Pres_v := true;
            elsif Quiet_v > 0 then
                Quiet_v := Quiet_v - 1;
            elsif TbBmDirReq /= DirSeen_v and not DirReq_v then
                DirSeen_v := TbBmDirReq;
                DirReq_v  := true;
                DirPres_v := true;
                Pres_v    := true;
                PAddr_v   := TbBmDirAddr;
                PWrite_v  := TbBmDirWrite;
                PData_v   := TbBmDirData;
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
                BmValid  <= '1';
                BmAddr   <= std_logic_vector(to_unsigned(PAddr_v, 13));
                BmWrite  <= PWrite_v;
                BmWrData <= PData_v;
            else
                BmValid <= '0';
            end if;
        end if;

        TbBmAcc      <= Acc_v;
        TbBmRsp      <= Rsp_v;
        TbBmOut      <= ExpCnt_v;
        TbBmWdr      <= Wdr_v;
        TbBmDed      <= DedCnt_v;
        TbBmRunMax   <= RunMax_v;
        TbBmWrRunMax <= WrRunMax_v;
        TbBmOutMax   <= OutMax_v;
        TbBmIdle     <= not Pres_v and PlanIdx_v >= PlanLen_v and not DirReq_v and Quiet_v = 0;
    end process;

    -- Requester model of the memory port of DB-1: the jobs of o1553_dbt (its architecture, section 6); a request is
    -- held until it is accepted or, with TbDbtWithdraw, withdrawn as DB-1 does when it becomes inactive (DB-EN-03).
    -- Fails on a request that waits two consecutive cycles in which neither the RT, the BC nor the BM makes a request
    -- (the host access takes at most one of two consecutive cycles, HI-MEM-08), on a grant in a cycle with a request
    -- of the RT, the BC or the BM (priority), applies writes to the reference model and expects every read response
    -- MemLat_c cycles after the acceptance, on this port only (HI-MEM-05)
    p_dbtreq : process is
        constant Plan_c : positive := 96;
        constant Exp_c  : positive := 32;

        type DataArr_t is array (natural range <>) of std_logic_vector(15 downto 0);

        type BoolArr_t is array (natural range <>) of boolean;

        type ErrArr_t is array (natural range <>) of TbMemErr_t;

        -- Planned cycles: a request or a free cycle
        variable PlanReq_v   : BoolArr_t(0 to Plan_c - 1);
        variable PlanAddr_v  : TbNatArr_t(0 to Plan_c - 1);
        variable PlanWrite_v : std_logic_vector(0 to Plan_c - 1);
        variable PlanData_v  : DataArr_t(0 to Plan_c - 1);
        variable PlanLen_v   : natural := 0;
        variable PlanIdx_v   : natural := 0;
        -- Expected responses
        variable ExpAddr_v   : TbNatArr_t(0 to Exp_c - 1);
        variable ExpData_v   : DataArr_t(0 to Exp_c - 1);
        variable ExpErr_v    : ErrArr_t(0 to Exp_c - 1);
        variable ExpDue_v    : TbNatArr_t(0 to Exp_c - 1);
        variable ExpChk_v    : BoolArr_t(0 to Exp_c - 1);
        variable ExpDir_v    : BoolArr_t(0 to Exp_c - 1);
        variable ExpCnt_v    : natural := 0;
        -- State
        variable Cycle_v     : natural     := 0;
        variable Seed1_v     : positive    := 43;
        variable Seed2_v     : positive    := 47;
        variable Mode_v      : TbDbtMode_t := TbDbtOff;
        variable DirSeen_v   : boolean     := false;
        variable DirReq_v    : boolean     := false;
        variable DirPres_v   : boolean     := false;
        variable IsDir_v     : boolean;
        variable Acc_v       : natural     := 0;
        variable Rsp_v       : natural     := 0;
        variable Wdr_v       : natural     := 0;
        variable DedCnt_v    : natural     := 0;
        variable Data_v      : natural     := 0;
        variable Pres_v      : boolean     := false;
        variable Held_v      : boolean;
        -- Consecutive cycles the request waited without a request of the RT, the BC or the BM; cycles without a request after
        -- a withdrawal
        variable Wait_v      : natural := 0;
        variable Quiet_v     : natural := 0;
        -- Reads and writes accepted while the request stayed valid; reads in flight
        variable Run_v       : natural := 0;
        variable RunMax_v    : natural := 0;
        variable WrRun_v     : natural := 0;
        variable WrRunMax_v  : natural := 0;
        variable OutMax_v    : natural := 0;
        variable PAddr_v     : natural;
        variable PWrite_v    : std_logic;
        variable PData_v     : std_logic_vector(15 downto 0);
        variable Base_v      : natural;
        variable Kind_v      : natural;
        variable N_v         : natural;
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
            PlanReq_v(PlanLen_v)   := true;
            PlanAddr_v(PlanLen_v)  := addr;
            PlanWrite_v(PlanLen_v) := write;
            PlanData_v(PlanLen_v)  := tbPattern(addr, 50000 + Data_v);
            Data_v                 := (Data_v + 1) mod 10000;
            PlanLen_v              := PlanLen_v + 1;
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
            rnd(TbDbtLo, TbDbtHi, result);
        end procedure;

        -- A listed read: 1 to 4 reads in consecutive cycles from consecutive words
        procedure planList is
            variable A_v : natural;
        begin
            rnd(1, 4, N_v);
            randAddr(A_v);

            for i in 0 to N_v - 1 loop
                planReq(TbDbtLo + (A_v - TbDbtLo + i) mod (TbDbtHi - TbDbtLo + 1), '0');
            end loop;

        end procedure;

        -- The copy of 8 words: 4 reads, then a write and a read in turn, then the last 4 writes
        procedure planCopy is
            variable S_v : natural;
            variable D_v : natural;
        begin
            randAddr(S_v);
            randAddr(D_v);

            for i in 0 to 3 loop
                planReq(TbDbtLo + (S_v - TbDbtLo + i) mod (TbDbtHi - TbDbtLo + 1), '0');
            end loop;

            for i in 0 to 3 loop
                planReq(TbDbtLo + (D_v - TbDbtLo + i) mod (TbDbtHi - TbDbtLo + 1), '1');
                planReq(TbDbtLo + (S_v - TbDbtLo + 4 + i) mod (TbDbtHi - TbDbtLo + 1), '0');
            end loop;

            for i in 4 to 7 loop
                planReq(TbDbtLo + (D_v - TbDbtLo + i) mod (TbDbtHi - TbDbtLo + 1), '1');
            end loop;

        end procedure;

        -- Writes of 2 to 8 words to consecutive words of the range, wrapping in it
        procedure planWrites is
        begin
            randAddr(Base_v);
            rnd(2, 8, N_v);

            for i in 0 to N_v - 1 loop
                planReq(TbDbtLo + (Base_v - TbDbtLo + i) mod (TbDbtHi - TbDbtLo + 1), '1');
            end loop;

        end procedure;

        -- Shift of the expected responses after a response or a missing one
        procedure popExp is
        begin

            for i in 0 to Exp_c - 2 loop
                ExpAddr_v(i) := ExpAddr_v(i + 1);
                ExpData_v(i) := ExpData_v(i + 1);
                ExpErr_v(i)  := ExpErr_v(i + 1);
                ExpDue_v(i)  := ExpDue_v(i + 1);
                ExpChk_v(i)  := ExpChk_v(i + 1);
                ExpDir_v(i)  := ExpDir_v(i + 1);
            end loop;

            ExpCnt_v := ExpCnt_v - 1;
        end procedure;

        -- Next job of the generated traffic
        procedure planOp is
            variable A_v : natural;
        begin
            PlanLen_v := 0;
            PlanIdx_v := 0;

            case TbDbtMode is

                when TbDbtShapes =>
                    rnd(0, 3, Kind_v);

                    case Kind_v is

                        when 0 =>
                            planList;

                        when 1 =>
                            planCopy;

                        when 2 =>
                            planWrites;

                        when others =>
                            -- A control word: read, then written
                            randAddr(A_v);
                            planReq(A_v, '0');
                            planReq(A_v, '1');

                    end case;

                    rnd(0, 12, Gap_v);
                    planFree(Gap_v);

                when TbDbtHog =>
                    randAddr(A_v);
                    rnd(0, 1, Kind_v);
                    if Kind_v = 1 then
                        planReq(A_v, '1');
                    else
                        planReq(A_v, '0');
                    end if;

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
            DbtValid  <= '0';
            ExpCnt_v  := 0;
            PlanLen_v := 0;
            PlanIdx_v := 0;
            DirReq_v  := false;
            DirPres_v := false;
            Wait_v    := 0;
            Quiet_v   := 0;
            Run_v     := 0;
            WrRun_v   := 0;
            Held_v    := false;
            Pres_v    := false;
        else

            -- Priority: no grant in a cycle with a request of the RT, the BC or the BM
            if DbtReady = '1' and (MemValid = '1' or BcValid = '1' or BmValid = '1') then
                alert(ERROR, "DB-1 port: grant in a cycle with a request of the RT, the BC or the BM");
            end if;

            -- A request not accepted is held; it may wait one of two consecutive cycles without a request of the RT,
            -- the BC or the BM (a host access)
            Held_v := DbtValid = '1' and DbtReady = '0';
            if Held_v and MemValid = '0' and BcValid = '0' and BmValid = '0' then
                Wait_v := Wait_v + 1;
                if Wait_v = 2 then
                    alert(ERROR, "DB-1 port: request waits two consecutive cycles without a request of the RT, the BC " &
                                 "or the BM");
                end if;
            else
                Wait_v := 0;
            end if;

            -- Acceptance of the request presented in the last cycle
            if DbtValid = '1' and DbtReady = '1' then
                Acc_v     := Acc_v + 1;
                IsDir_v   := DirPres_v;
                DirPres_v := false;
                if DbtWrite = '1' then
                    Run_v   := 0;
                    WrRun_v := WrRun_v + 1;
                    TbRef_v.write(to_integer(unsigned(DbtAddr)), DbtWrData);
                    if IsDir_v then
                        DirReq_v    := false;
                        TbDbtDirAck <= not TbDbtDirAck;
                    end if;
                elsif ExpCnt_v < Exp_c then
                    WrRun_v             := 0;
                    Run_v               := Run_v + 1;
                    ExpAddr_v(ExpCnt_v) := to_integer(unsigned(DbtAddr));
                    ExpData_v(ExpCnt_v) := TbRef_v.read(to_integer(unsigned(DbtAddr)));
                    ExpErr_v(ExpCnt_v)  := TbRef_v.err(to_integer(unsigned(DbtAddr)));
                    ExpDue_v(ExpCnt_v)  := Cycle_v + MemLat_c;
                    ExpChk_v(ExpCnt_v)  := TbInitDone = '1';
                    ExpDir_v(ExpCnt_v)  := IsDir_v;
                    ExpCnt_v            := ExpCnt_v + 1;
                else
                    alert(ERROR, "requester model of DB-1: too many reads in flight");
                end if;
                if Run_v > RunMax_v then
                    RunMax_v := Run_v;
                end if;
                if WrRun_v > WrRunMax_v then
                    WrRunMax_v := WrRun_v;
                end if;
            elsif DbtValid = '0' then
                Run_v   := 0;
                WrRun_v := 0;
            end if;

            -- Read response
            if DbtRspValid = '1' then
                if Quiet_v > 0 then
                    TbCovEngDbtTail <= true;
                end if;
                if ExpCnt_v = 0 then
                    alert(ERROR, "DB-1 port: response without a read");
                else
                    check_value(Cycle_v, ExpDue_v(0), ERROR,
                                "DB-1 port: response cycle of the read of 0x" &
                                to_hstring(to_unsigned(ExpAddr_v(0), 16)) & " (MemLatency " & to_string(MemLat_c) &
                                ")");
                    check_value(DbtRspDed = '1', ExpErr_v(0) = TbMemDouble, ERROR,
                                "DB-1 port: double error flag of the read of 0x" &
                                to_hstring(to_unsigned(ExpAddr_v(0), 16)));
                    if ExpChk_v(0) and ExpErr_v(0) /= TbMemDouble then
                        check_value(DbtRspData, ExpData_v(0), ERROR,
                                    "DB-1 port: data of the read of 0x" & to_hstring(to_unsigned(ExpAddr_v(0), 16)));
                    end if;
                    if ExpDir_v(0) then
                        TbDbtDirRspData <= DbtRspData;
                        TbDbtDirRspDed  <= DbtRspDed;
                        TbDbtDirAck     <= not TbDbtDirAck;
                        DirReq_v        := false;
                    end if;
                    if DbtRspDed = '1' then
                        DedCnt_v := DedCnt_v + 1;
                    end if;
                    Rsp_v := Rsp_v + 1;
                    popExp;
                end if;
            elsif ExpCnt_v > 0 and ExpDue_v(0) < Cycle_v + 1 then
                alert(ERROR, "DB-1 port: no response to the read of 0x" & to_hstring(to_unsigned(ExpAddr_v(0), 16)) &
                             " " & to_string(MemLat_c) & " cycles after its acceptance");
                popExp;
            end if;
            if ExpCnt_v > OutMax_v then
                OutMax_v := ExpCnt_v;
            end if;

            -- Next request: the held one, unless the BM withdraws it; a directed request of the test sequence, else
            -- the plan of the generated traffic
            if TbDbtMode /= Mode_v then
                Mode_v    := TbDbtMode;
                PlanLen_v := 0;
                PlanIdx_v := 0;
                Run_v     := 0;
                WrRun_v   := 0;
            end if;
            if Held_v and TbDbtWithdraw and not DirPres_v then
                rnd(0, 3, Kind_v);
                if Kind_v = 0 then
                    -- The BM becomes inactive: no request for MemLatency + 4 cycles, its reads in flight return
                    Held_v         := false;
                    Wait_v         := 0;
                    Wdr_v          := Wdr_v + 1;
                    PlanLen_v      := 0;
                    PlanIdx_v      := 0;
                    Quiet_v        := MemLat_c + 4;
                    TbCovEngDbtWdr <= true;
                end if;
            end if;
            Pres_v := false;
            if Held_v then
                Pres_v := true;
            elsif Quiet_v > 0 then
                Quiet_v := Quiet_v - 1;
            elsif TbDbtDirReq /= DirSeen_v and not DirReq_v then
                DirSeen_v := TbDbtDirReq;
                DirReq_v  := true;
                DirPres_v := true;
                Pres_v    := true;
                PAddr_v   := TbDbtDirAddr;
                PWrite_v  := TbDbtDirWrite;
                PData_v   := TbDbtDirData;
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
                DbtValid  <= '1';
                DbtAddr   <= std_logic_vector(to_unsigned(PAddr_v, 13));
                DbtWrite  <= PWrite_v;
                DbtWrData <= PData_v;
            else
                DbtValid <= '0';
            end if;
        end if;

        TbDbtAcc      <= Acc_v;
        TbDbtRsp      <= Rsp_v;
        TbDbtOut      <= ExpCnt_v;
        TbDbtWdr      <= Wdr_v;
        TbDbtDed      <= DedCnt_v;
        TbDbtRunMax   <= RunMax_v;
        TbDbtWrRunMax <= WrRunMax_v;
        TbDbtOutMax   <= OutMax_v;
        TbDbtIdle     <= not Pres_v and PlanIdx_v >= PlanLen_v and not DirReq_v and Quiet_v = 0;
    end process;

    -- Coverpoint ENGINES: requests of both ports in one cycle, the BC waiting behind the host access (no request of
    -- the RT) and behind the RT, responses of both ports in consecutive cycles with a host read of the memory window
    -- in flight
    p_engines : process is
        variable RtRsp_v : boolean := false;
        variable BcRsp_v : boolean := false;
        variable BmRsp_v : boolean := false;
        variable DbRsp_v : boolean := false;
    begin
        wait until rising_edge(TbClk);
        if TbRst = '0' and TbInitDone = '1' then
            if MemValid = '1' and BcValid = '1' then
                TbCovEngBoth <= true;
            end if;
            if BcValid = '1' and BcReady = '0' then
                if MemValid = '0' then
                    TbCovEngBcHost <= true;
                elsif MemReady = '1' then
                    TbCovEngBcRt <= true;
                end if;
            end if;
            if HostRdBusy and ((MemRspValid = '1' and BcRsp_v) or (BcRspValid = '1' and RtRsp_v)) then
                TbCovEngRsp <= true;
            end if;
            -- The BM behind the host access (no request of the RT or the BC), the RT and the BC
            if BmValid = '1' and BmReady = '0' then
                if MemValid = '0' and BcValid = '0' then
                    TbCovEngBmHost <= true;
                elsif MemValid = '1' then
                    TbCovEngBmRt <= true;
                else
                    TbCovEngBmBc <= true;
                end if;
            end if;
            if (MemRspValid = '1' and BmRsp_v) or (BmRspValid = '1' and RtRsp_v) then
                TbCovEngBmRsp <= true;
            end if;
            -- DB-1 behind the host access (no request of the RT, the BC or the BM), the RT and the BM
            if DbtValid = '1' and DbtReady = '0' then
                if MemValid = '0' and BcValid = '0' and BmValid = '0' then
                    TbCovEngDbtHost <= true;
                elsif MemValid = '1' then
                    TbCovEngDbtRt <= true;
                elsif BmValid = '1' then
                    TbCovEngDbtBm <= true;
                end if;
            end if;
            if (MemRspValid = '1' and DbRsp_v) or (DbtRspValid = '1' and RtRsp_v) then
                TbCovEngDbtRsp <= true;
            end if;
        end if;
        RtRsp_v := MemRspValid = '1';
        BcRsp_v := BcRspValid = '1';
        BmRsp_v := BmRspValid = '1';
        DbRsp_v := DbtRspValid = '1';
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
        variable AddrCheck_v : std_logic                    := '0';
        variable BitClr_v    : boolean                      := false;
        variable Health_v    : boolean                      := false;
        variable Ded_v       : std_logic                    := '0';
        variable CmdBc_v     : std_logic_vector(4 downto 0) := (others => '0');
        variable CmdBm_v     : std_logic                    := '0';
        variable CmdDbt_v    : std_logic_vector(2 downto 0) := (others => '0');
    begin
        -- The outputs are defined from the first reset cycle on
        wait until rising_edge(TbClk) and TbRst = '0';

        for i in 0 to 4 loop
            if TbCmdBc(i) = '1' then
                TbCmdBcCyc(i) <= TbCmdBcCyc(i) + 1;
                if CmdBc_v(i) = '0' then
                    TbCmdBcPls(i) <= TbCmdBcPls(i) + 1;
                end if;
            end if;
        end loop;

        if TbCmdBc = "11111" then
            TbCmdBcAll <= TbCmdBcAll + 1;
        end if;
        CmdBc_v := TbCmdBc;
        if TbCmdBmLostClr = '1' then
            TbCmdBmCyc <= TbCmdBmCyc + 1;
            if CmdBm_v = '0' then
                TbCmdBmPls <= TbCmdBmPls + 1;
            end if;
        end if;
        CmdBm_v := TbCmdBmLostClr;

        for i in 0 to 2 loop
            if TbCmdDbt(i) = '1' then
                TbCmdDbtCyc(i) <= TbCmdDbtCyc(i) + 1;
                if CmdDbt_v(i) = '0' then
                    TbCmdDbtPls(i) <= TbCmdDbtPls(i) + 1;
                end if;
            end if;
        end loop;

        if TbCmdDbt(0) = '1' then
            TbDbtSubmitted <= TbCfgDbtAcqMode & TbCfgDbtAcqQos & TbCfgDbtAcqSize;
        end if;
        CmdDbt_v := TbCmdDbt;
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
    -- The BIT event raises bit 0 of the BIT word until the test sequence ends the selection; 10 to 19 pulse the event
    -- of the BC flag at that IRQ bit, 20 to 22 the event of the BM flag, 23 to 27 the event of the flag of DB-1.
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

                when 10 to 19 =>
                    EvBcWr(TbEvAtWr - 10) <= '1';

                when 20 to 22 =>
                    EvBmWr(TbEvAtWr - 20) <= '1';

                when 23 to 27 =>
                    EvDbtWr(TbEvAtWr - 23) <= '1';

                when others =>
                    null;

            end case;

            wait until rising_edge(TbClk);
            EvLogPush   <= '0';
            EvTimeSync  <= '0';
            EvFrameSync <= '0';
            EvResetReq  <= '0';
            EvSelfTest  <= '0';
            EvBcWr      <= (others => '0');
            EvBmWr      <= (others => '0');
            EvDbtWr     <= (others => '0');
            if TbEvAtWrOfs = -1 then
                check_value(WValid = '1' and WReady = '1', ERROR,
                            "write data handshake 1 cycle after the address handshake");
            end if;
        end if;
    end process;

end architecture;
