---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Top level of Open1553: a MIL-STD-1553B remote terminal and, with IncludeBc_g, a bus controller, with
-- IncludeBm_g, a bus monitor and, with IncludeDbt_g, the data block transfer engine of the RT on a
-- dual-redundant bus, programmed through one AXI4-Lite port. Connects the bus interface (o1553_codec), the
-- remote terminal (o1553_rt), the bus controller (o1553_bc), the bus monitor (o1553_bm), the data block transfer
-- engine (o1553_dbt), the role (o1553_core_role) and the host interface (o1553_host) in one clock domain; no
-- logic of its own.
--
-- Documentation: hdl/o1553_core/docs/architecture.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;

library olo;
    use olo.olo_ft_pkg_ecc.all;

library work;
    use work.o1553_host_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_core is
    generic (
        ClkFreq_g          : real;
        ScrubPeriod_g      : real                  := 0.0;
        SyncStages_g       : positive range 2 to 4 := 2;
        RamRdLatency_g     : positive range 1 to 4 := 1;
        EccPipeline_g      : natural range 0 to 2  := 1;
        IncludeBc_g        : boolean               := false;
        AllowOpenProfile_g : boolean               := false;
        IncludeBm_g        : boolean               := false;
        IncludeDbt_g       : boolean               := false
    );
    port (
        Clk               : in    std_logic;
        Rst               : in    std_logic;
        -- AXI4-Lite slave port of the host
        S_AxiLite_ArAddr  : in    std_logic_vector(15 downto 0);
        S_AxiLite_ArValid : in    std_logic;
        S_AxiLite_ArReady : out   std_logic;
        S_AxiLite_AwAddr  : in    std_logic_vector(15 downto 0);
        S_AxiLite_AwValid : in    std_logic;
        S_AxiLite_AwReady : out   std_logic;
        S_AxiLite_WData   : in    std_logic_vector(31 downto 0);
        S_AxiLite_WStrb   : in    std_logic_vector(3 downto 0);
        S_AxiLite_WValid  : in    std_logic;
        S_AxiLite_WReady  : out   std_logic;
        S_AxiLite_BResp   : out   std_logic_vector(1 downto 0);
        S_AxiLite_BValid  : out   std_logic;
        S_AxiLite_BReady  : in    std_logic;
        S_AxiLite_RData   : out   std_logic_vector(31 downto 0);
        S_AxiLite_RResp   : out   std_logic_vector(1 downto 0);
        S_AxiLite_RValid  : out   std_logic;
        S_AxiLite_RReady  : in    std_logic;
        Irq               : out   std_logic;
        -- Transceivers (index 0 bus A, 1 bus B)
        Bus_TxP           : out   std_logic_vector(1 downto 0);
        Bus_TxN           : out   std_logic_vector(1 downto 0);
        Bus_TxInh         : out   std_logic_vector(1 downto 0);
        Bus_RxEn          : out   std_logic_vector(1 downto 0);
        Bus_RxP           : in    std_logic_vector(1 downto 0);
        Bus_RxN           : in    std_logic_vector(1 downto 0);
        -- Address straps
        Rt_Addr           : in    std_logic_vector(4 downto 0);
        Rt_AddrParity     : in    std_logic;
        -- Indications
        Rt_TimeSync       : out   std_logic;
        Rt_FrameSync      : out   std_logic;
        Rt_SyncData       : out   std_logic_vector(15 downto 0);
        Rt_ResetReq       : out   std_logic;
        Rt_SelfTestReq    : out   std_logic;
        -- Error injection into the buffer memory
        ErrInj_BitFlip    : in    std_logic_vector(eccCodewordWidth(16) - 1 downto 0) := (others => '0');
        ErrInj_Valid      : in    std_logic                                           := '0';
        -- Bus controller: tick, frame start, role injection (phase b)
        Bc_TimeTick       : in    std_logic                                           := '0';
        Bc_FrameSync      : out   std_logic;
        Bc_FrameNum       : out   std_logic_vector(7 downto 0);
        ErrInj_RoleFlip   : in    std_logic                                           := '0';
        -- Error injection into the message buffers of the BM, bus b in bits 22b + 21 to 22b and bit b (phase c)
        ErrInj_BmBitFlip  : in    std_logic_vector(43 downto 0)                       := (others => '0');
        ErrInj_BmValid    : in    std_logic_vector(1 downto 0)                        := (others => '0')
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture struct of o1553_core is

    -- Memory latency of the buffer memory, the MemLatency_g of the RT, the BC, the BM and DB-1 (CORE-ST-02,
    -- CORE-ST-04, CORE-ST-05, CORE-ST-06)
    constant MemLatency_c : positive := memLatency(RamRdLatency_g, EccPipeline_g);

    -- With the BM and DB-1 the clock frequency is at least 20 MHz (user guide, section 9, integration constraints;
    -- o1553_dbt DB-TM-02): below it, a warning at the elaboration (CORE-DB-07)
    function dbtClkCheck (
        clkFreq : real;
        bm      : boolean;
        dbt     : boolean) return boolean is
    begin
        if bm and dbt and clkFreq < 20.0e6 then
            report "o1553_core: with IncludeBm_g and IncludeDbt_g the clock frequency is at least 20 MHz (user guide, " &
                   "section 9, integration constraints): the receive deadlines of DB-1 beside the BM are not met below"
                severity warning;
            return false;
        end if;
        return true;
    end function;

    constant DbtClkOk_c : boolean := dbtClkCheck(ClkFreq_g, IncludeBm_g, IncludeDbt_g);

    -- Reset of all modules
    signal RstI : std_logic;

    -- Bus interface to the protocol engines
    signal RxValid  : std_logic_vector(1 downto 0);
    signal RxSync   : std_logic_vector(1 downto 0);
    signal RxData   : std_logic_vector(31 downto 0);
    signal RxError  : std_logic_vector(5 downto 0);
    signal RxContig : std_logic_vector(1 downto 0);
    signal RxGap    : std_logic_vector(31 downto 0);
    signal RxOwn    : std_logic_vector(1 downto 0);
    signal RxActive : std_logic_vector(1 downto 0);
    signal RxNoWord : std_logic_vector(1 downto 0);
    signal RxNoLen  : std_logic_vector(31 downto 0);
    signal SdSet    : std_logic_vector(1 downto 0);
    signal SdClr    : std_logic_vector(1 downto 0);
    signal FailSafe : std_logic_vector(1 downto 0);
    signal MonError : std_logic_vector(1 downto 0);
    signal TxEn     : std_logic_vector(1 downto 0);
    signal Shutdown : std_logic_vector(1 downto 0);

    -- Encoder of the codec, through the role
    signal TxValid      : std_logic;
    signal TxReady      : std_logic;
    signal TxSync       : std_logic;
    signal TxData       : std_logic_vector(15 downto 0);
    signal TxLast       : std_logic;
    signal TxBus        : std_logic;
    signal TxAbort      : std_logic;
    signal TxBusy       : std_logic;
    signal TxDone       : std_logic;
    signal TxResult     : std_logic_vector(1 downto 0);
    signal TxSuppressed : std_logic;
    signal FsClr        : std_logic_vector(1 downto 0);

    -- Transmit stream, fail-safe release and record events of the RT
    signal RtTxValid      : std_logic;
    signal RtTxReady      : std_logic;
    signal RtTxSync       : std_logic;
    signal RtTxData       : std_logic_vector(15 downto 0);
    signal RtTxLast       : std_logic;
    signal RtTxBus        : std_logic;
    signal RtTxAbort      : std_logic;
    signal RtTxDone       : std_logic;
    signal RtTxResult     : std_logic_vector(1 downto 0);
    signal RtTxSuppressed : std_logic;
    signal RtFsClr        : std_logic_vector(1 downto 0);
    signal RtLogPush      : std_logic;
    signal RtLogIrq       : std_logic;
    signal RtCfgRtEn      : std_logic;

    -- Transmit stream, fail-safe release and record events of the BC
    signal BcTxValid      : std_logic;
    signal BcTxReady      : std_logic;
    signal BcTxSync       : std_logic;
    signal BcTxData       : std_logic_vector(15 downto 0);
    signal BcTxLast       : std_logic;
    signal BcTxBus        : std_logic;
    signal BcTxAbort      : std_logic;
    signal BcTxDone       : std_logic;
    signal BcTxResult     : std_logic_vector(1 downto 0);
    signal BcTxSuppressed : std_logic;
    signal BcFsClr        : std_logic_vector(1 downto 0);
    signal BcLogPush      : std_logic;
    signal BcLogIrq       : std_logic;

    -- Host interface and bus interface
    signal BusEn : std_logic_vector(1 downto 0);
    signal MonEn : std_logic;

    -- Memory ports, event log and time base
    signal MemReqValid    : std_logic;
    signal MemReqReady    : std_logic;
    signal MemReqAddr     : std_logic_vector(12 downto 0);
    signal MemReqWrite    : std_logic;
    signal MemReqWrData   : std_logic_vector(15 downto 0);
    signal MemRspValid    : std_logic;
    signal MemRspData     : std_logic_vector(15 downto 0);
    signal MemRspDed      : std_logic;
    signal BcMemReqValid  : std_logic;
    signal BcMemReqReady  : std_logic;
    signal BcMemReqAddr   : std_logic_vector(12 downto 0);
    signal BcMemReqWrite  : std_logic;
    signal BcMemReqWrData : std_logic_vector(15 downto 0);
    signal BcMemRspValid  : std_logic;
    signal BcMemRspData   : std_logic_vector(15 downto 0);
    signal BcMemRspDed    : std_logic;
    signal MemInitDone    : std_logic;
    signal LogWrIdx       : std_logic_vector(7 downto 0);
    signal LogPush        : std_logic;
    signal LogIrq         : std_logic;
    signal TimeTag        : std_logic_vector(31 downto 0);
    signal EccDedEvent    : std_logic;

    -- RT and host interface
    signal TimeSync     : std_logic;
    signal FrameSync    : std_logic;
    signal SyncData     : std_logic_vector(15 downto 0);
    signal ResetReq     : std_logic;
    signal SelfTestReq  : std_logic;
    signal CfgRtEn      : std_logic;
    signal CfgBcstEn    : std_logic;
    signal CfgIllegalEn : std_logic;
    signal CfgLogErrors : std_logic;
    signal CfgRespTime  : std_logic_vector(15 downto 0);
    signal CfgSrvReq    : std_logic;
    signal CfgBusy      : std_logic;
    signal CfgSubsys    : std_logic;
    signal CfgTermFlag  : std_logic;
    signal CfgVector    : std_logic_vector(15 downto 0);
    signal CfgBitHost   : std_logic_vector(7 downto 0);
    signal CfgBitClr    : std_logic_vector(7 downto 0);
    signal CfgWrapEn    : std_logic;
    signal CfgTimeEn    : std_logic;
    signal CfgFrameEn   : std_logic;
    signal CfgHealthEn  : std_logic;
    signal CfgHealthSet : std_logic_vector(15 downto 0);
    signal CfgAddrCheck : std_logic;
    signal StAddr       : std_logic_vector(4 downto 0);
    signal StAddrValid  : std_logic;
    signal StAddrErr    : std_logic_vector(1 downto 0);
    signal StStatus     : std_logic_vector(15 downto 0);
    signal StLastCmd    : std_logic_vector(15 downto 0);
    signal StBit        : std_logic_vector(15 downto 0);
    signal StTfInhibit  : std_logic;
    signal StHealth     : std_logic_vector(15 downto 0);
    signal StFrame      : std_logic_vector(7 downto 0);
    signal StInUse      : std_logic;
    signal StInUseSa    : std_logic_vector(4 downto 0);
    signal StInUseBuf   : std_logic;
    signal StInUsePend  : std_logic;
    signal StMsgActive  : std_logic;

    -- BC and host interface
    signal CfgBcProfile     : std_logic_vector(1 downto 0);
    signal CfgBcTimeSync    : std_logic;
    signal CfgBcTickSrc     : std_logic;
    signal CfgBcFrames      : std_logic_vector(8 downto 0);
    signal CfgBcFrameTime   : std_logic_vector(19 downto 0);
    signal CfgBcTickTimeout : std_logic_vector(23 downto 0);
    signal CfgBcTsDelay     : std_logic_vector(15 downto 0);
    signal CfgBcLatchTime   : std_logic_vector(9 downto 0);
    signal CfgBcTimeout     : std_logic_vector(15 downto 0);
    signal CfgBcGap         : std_logic_vector(15 downto 0);
    signal CfgBcFrameTable  : std_logic_vector(12 downto 0);
    signal CfgBcStatusTable : std_logic_vector(7 downto 0);
    signal CfgBcRtBus       : std_logic_vector(31 downto 0);
    signal CfgBcFrameRsvd   : std_logic_vector(7 downto 0);
    signal CmdBcStart       : std_logic;
    signal CmdBcStop        : std_logic;
    signal CmdBcTick        : std_logic;
    signal CmdBcFsClr       : std_logic_vector(1 downto 0);
    signal StBcActive       : std_logic;
    signal StBcState        : std_logic_vector(1 downto 0);
    signal StBcFrameNum     : std_logic_vector(7 downto 0);
    signal StBcFrameCount   : std_logic_vector(15 downto 0);
    signal EvBcFrame        : std_logic;
    signal EvBcBusy         : std_logic;
    signal EvBcNotSent      : std_logic;
    signal EvBcLate         : std_logic;
    signal EvBcTickMissing  : std_logic;
    signal EvBcTickEarly    : std_logic;
    signal EvBcListEnd      : std_logic;
    signal EvBcStopped      : std_logic;
    signal EvBcStartRefused : std_logic;
    signal EvBcRoleErr      : std_logic;

    -- BM and host interface
    signal BmMemReqValid  : std_logic;
    signal BmMemReqReady  : std_logic;
    signal BmMemReqAddr   : std_logic_vector(12 downto 0);
    signal BmMemReqWrite  : std_logic;
    signal BmMemReqWrData : std_logic_vector(15 downto 0);
    signal BmMemRspValid  : std_logic;
    signal BmMemRspData   : std_logic_vector(15 downto 0);
    signal BmMemRspDed    : std_logic;
    signal CfgBmEn        : std_logic;
    signal CfgBmFilter    : std_logic;
    signal CfgBmOutside   : std_logic;
    signal CfgBmActivity  : std_logic;
    signal CfgBmTimeout   : std_logic_vector(15 downto 0);
    signal CfgBmRingBase  : std_logic_vector(12 downto 0);
    signal CfgBmRingSize  : std_logic_vector(13 downto 0);
    signal CfgBmFiltBase  : std_logic_vector(12 downto 0);
    signal CfgBmRdIdx     : std_logic_vector(12 downto 0);
    signal CfgBmIrqLevel  : std_logic_vector(12 downto 0);
    signal CmdBmLostClr   : std_logic;
    signal StBmActive     : std_logic;
    signal StBmWrIdx      : std_logic_vector(12 downto 0);
    signal StBmLost       : std_logic_vector(15 downto 0);
    signal StBmSeq        : std_logic_vector(15 downto 0);
    signal EvBmRecord     : std_logic;
    signal EvBmOverflow   : std_logic;
    signal EvBmLevel      : std_logic;

    -- DB-1 and host interface
    signal DbtMemReqValid  : std_logic;
    signal DbtMemReqReady  : std_logic;
    signal DbtMemReqAddr   : std_logic_vector(12 downto 0);
    signal DbtMemReqWrite  : std_logic;
    signal DbtMemReqWrData : std_logic_vector(15 downto 0);
    signal DbtMemRspValid  : std_logic;
    signal DbtMemRspData   : std_logic_vector(15 downto 0);
    signal DbtMemRspDed    : std_logic;
    signal CfgDbtEn        : std_logic;
    signal CfgDbtM1En      : std_logic;
    signal CfgDbtM1Sa      : std_logic_vector(4 downto 0);
    signal CfgDbtRingBase  : std_logic_vector(12 downto 0);
    signal CfgDbtRingSize  : std_logic_vector(13 downto 0);
    signal CfgDbtRdIdx     : std_logic_vector(12 downto 0);
    signal CfgDbtAcqBase   : std_logic_vector(12 downto 0);
    signal CfgDbtAcqSize   : std_logic_vector(11 downto 0);
    signal CfgDbtAcqQos    : std_logic;
    signal CfgDbtAcqMode   : std_logic;
    signal CmdDbtAcqSubmit : std_logic;
    signal CmdDbtAcqReset  : std_logic;
    signal CmdDbtClr       : std_logic;
    signal StDbtActive     : std_logic;
    signal StDbtDtdPend    : std_logic;
    signal StDbtDistRes    : std_logic_vector(2 downto 0);
    signal StDbtAcqState   : std_logic_vector(1 downto 0);
    signal StDbtAcqResult  : std_logic_vector(3 downto 0);
    signal StDbtLate       : std_logic;
    signal StDbtDed        : std_logic;
    signal StDbtRefused    : std_logic;
    signal StDbtDtcCount   : std_logic_vector(7 downto 0);
    signal StDbtAbc        : std_logic_vector(7 downto 0);
    signal StDbtFrames     : std_logic_vector(7 downto 0);
    signal StDbtWrIdx      : std_logic_vector(12 downto 0);
    signal StDbtLost       : std_logic_vector(15 downto 0);
    signal EvDbtBlock      : std_logic;
    signal EvDbtLength     : std_logic;
    signal EvDbtAcqDone    : std_logic;
    signal EvDbtReset      : std_logic;
    signal EvDbtOverflow   : std_logic;

    -- Start condition of the BC (D27): the enable of the BM reaches the role only with the BM
    signal RoleBmEn     : std_logic;
    signal BcStartBlock : std_logic;

begin

    -- Host interface (HI-1 to HI-6): host port, registers, buffer memory, reset, time base
    i_host : entity work.o1553_host
        generic map (
            ClkFreq_g          => ClkFreq_g,
            RamRdLatency_g     => RamRdLatency_g,
            EccPipeline_g      => EccPipeline_g,
            ScrubPeriod_g      => ScrubPeriod_g,
            IncludeBc_g        => IncludeBc_g,
            AllowOpenProfile_g => AllowOpenProfile_g,
            IncludeBm_g        => IncludeBm_g,
            IncludeDbt_g       => IncludeDbt_g
        )
        port map (
            Clk               => Clk,
            RstIn             => Rst,
            Rst               => RstI,
            S_AxiLite_ArAddr  => S_AxiLite_ArAddr,
            S_AxiLite_ArValid => S_AxiLite_ArValid,
            S_AxiLite_ArReady => S_AxiLite_ArReady,
            S_AxiLite_AwAddr  => S_AxiLite_AwAddr,
            S_AxiLite_AwValid => S_AxiLite_AwValid,
            S_AxiLite_AwReady => S_AxiLite_AwReady,
            S_AxiLite_WData   => S_AxiLite_WData,
            S_AxiLite_WStrb   => S_AxiLite_WStrb,
            S_AxiLite_WValid  => S_AxiLite_WValid,
            S_AxiLite_WReady  => S_AxiLite_WReady,
            S_AxiLite_BResp   => S_AxiLite_BResp,
            S_AxiLite_BValid  => S_AxiLite_BValid,
            S_AxiLite_BReady  => S_AxiLite_BReady,
            S_AxiLite_RData   => S_AxiLite_RData,
            S_AxiLite_RResp   => S_AxiLite_RResp,
            S_AxiLite_RValid  => S_AxiLite_RValid,
            S_AxiLite_RReady  => S_AxiLite_RReady,
            Irq               => Irq,
            ErrInj_BitFlip    => ErrInj_BitFlip,
            ErrInj_Valid      => ErrInj_Valid,
            Mem_Req_Valid     => MemReqValid,
            Mem_Req_Ready     => MemReqReady,
            Mem_Req_Addr      => MemReqAddr,
            Mem_Req_Write     => MemReqWrite,
            Mem_Req_WrData    => MemReqWrData,
            Mem_Rsp_Valid     => MemRspValid,
            Mem_Rsp_Data      => MemRspData,
            Mem_Rsp_Ded       => MemRspDed,
            Mem_InitDone      => MemInitDone,
            BcMem_Req_Valid   => BcMemReqValid,
            BcMem_Req_Ready   => BcMemReqReady,
            BcMem_Req_Addr    => BcMemReqAddr,
            BcMem_Req_Write   => BcMemReqWrite,
            BcMem_Req_WrData  => BcMemReqWrData,
            BcMem_Rsp_Valid   => BcMemRspValid,
            BcMem_Rsp_Data    => BcMemRspData,
            BcMem_Rsp_Ded     => BcMemRspDed,
            BmMem_Req_Valid   => BmMemReqValid,
            BmMem_Req_Ready   => BmMemReqReady,
            BmMem_Req_Addr    => BmMemReqAddr,
            BmMem_Req_Write   => BmMemReqWrite,
            BmMem_Req_WrData  => BmMemReqWrData,
            BmMem_Rsp_Valid   => BmMemRspValid,
            BmMem_Rsp_Data    => BmMemRspData,
            BmMem_Rsp_Ded     => BmMemRspDed,
            DbtMem_Req_Valid  => DbtMemReqValid,
            DbtMem_Req_Ready  => DbtMemReqReady,
            DbtMem_Req_Addr   => DbtMemReqAddr,
            DbtMem_Req_Write  => DbtMemReqWrite,
            DbtMem_Req_WrData => DbtMemReqWrData,
            DbtMem_Rsp_Valid  => DbtMemRspValid,
            DbtMem_Rsp_Data   => DbtMemRspData,
            DbtMem_Rsp_Ded    => DbtMemRspDed,
            Log_WrIdx         => LogWrIdx,
            Log_Push          => LogPush,
            Log_Irq           => LogIrq,
            Time_Tag          => TimeTag,
            Ecc_DedEvent      => EccDedEvent,
            Rt_TimeSync       => TimeSync,
            Rt_FrameSync      => FrameSync,
            Rt_SyncData       => SyncData,
            Rt_ResetReq       => ResetReq,
            Rt_SelfTestReq    => SelfTestReq,
            Cfg_RtEn          => CfgRtEn,
            Cfg_BcstEn        => CfgBcstEn,
            Cfg_IllegalEn     => CfgIllegalEn,
            Cfg_LogErrors     => CfgLogErrors,
            Cfg_RespTime      => CfgRespTime,
            Cfg_ServiceReq    => CfgSrvReq,
            Cfg_Busy          => CfgBusy,
            Cfg_SubsysFlag    => CfgSubsys,
            Cfg_TermFlag      => CfgTermFlag,
            Cfg_Vector        => CfgVector,
            Cfg_BitHost       => CfgBitHost,
            Cfg_BitClr        => CfgBitClr,
            Cfg_WrapEn        => CfgWrapEn,
            Cfg_TimeEn        => CfgTimeEn,
            Cfg_FrameEn       => CfgFrameEn,
            Cfg_HealthEn      => CfgHealthEn,
            Cfg_HealthSet     => CfgHealthSet,
            Cfg_AddrCheck     => CfgAddrCheck,
            Stat_Addr         => StAddr,
            Stat_AddrValid    => StAddrValid,
            Stat_AddrErr      => StAddrErr,
            Stat_StatusWord   => StStatus,
            Stat_LastCmd      => StLastCmd,
            Stat_Bit          => StBit,
            Stat_TfInhibit    => StTfInhibit,
            Stat_Health       => StHealth,
            Stat_Frame        => StFrame,
            Stat_TxInUse      => StInUse,
            Stat_TxInUseSa    => StInUseSa,
            Stat_TxInUseBuf   => StInUseBuf,
            Stat_TxInUsePend  => StInUsePend,
            Stat_MsgActive    => StMsgActive,
            Cfg_BusEn         => BusEn,
            Cfg_MonEn         => MonEn,
            Stat_TxEn         => TxEn,
            Stat_Shutdown     => Shutdown,
            Stat_FailSafe     => FailSafe,
            Cfg_BcProfile     => CfgBcProfile,
            Cfg_BcTimeSync    => CfgBcTimeSync,
            Cfg_BcTickSrc     => CfgBcTickSrc,
            Cfg_BcFrames      => CfgBcFrames,
            Cfg_BcFrameTime   => CfgBcFrameTime,
            Cfg_BcTickTimeout => CfgBcTickTimeout,
            Cfg_BcTsDelay     => CfgBcTsDelay,
            Cfg_BcLatchTime   => CfgBcLatchTime,
            Cfg_BcTimeout     => CfgBcTimeout,
            Cfg_BcGap         => CfgBcGap,
            Cfg_BcFrameTable  => CfgBcFrameTable,
            Cfg_BcStatusTable => CfgBcStatusTable,
            Cfg_BcRtBus       => CfgBcRtBus,
            Cfg_BcFrameRsvd   => CfgBcFrameRsvd,
            Cmd_BcStart       => CmdBcStart,
            Cmd_BcStop        => CmdBcStop,
            Cmd_BcTick        => CmdBcTick,
            Cmd_BcFsClr       => CmdBcFsClr,
            Stat_BcActive     => StBcActive,
            Stat_BcState      => StBcState,
            Stat_BcFrameNum   => StBcFrameNum,
            Stat_BcFrameCount => StBcFrameCount,
            Ev_BcFrame        => EvBcFrame,
            Ev_BcBusy         => EvBcBusy,
            Ev_BcNotSent      => EvBcNotSent,
            Ev_BcLate         => EvBcLate,
            Ev_BcTickMissing  => EvBcTickMissing,
            Ev_BcTickEarly    => EvBcTickEarly,
            Ev_BcListEnd      => EvBcListEnd,
            Ev_BcStopped      => EvBcStopped,
            Ev_BcStartRefused => EvBcStartRefused,
            Ev_BcRoleErr      => EvBcRoleErr,
            Cfg_BmEn          => CfgBmEn,
            Cfg_BmFilter      => CfgBmFilter,
            Cfg_BmOutside     => CfgBmOutside,
            Cfg_BmActivity    => CfgBmActivity,
            Cfg_BmTimeout     => CfgBmTimeout,
            Cfg_BmRingBase    => CfgBmRingBase,
            Cfg_BmRingSize    => CfgBmRingSize,
            Cfg_BmFilterBase  => CfgBmFiltBase,
            Cfg_BmRdIdx       => CfgBmRdIdx,
            Cfg_BmIrqLevel    => CfgBmIrqLevel,
            Cmd_BmLostClr     => CmdBmLostClr,
            Stat_BmActive     => StBmActive,
            Stat_BmWrIdx      => StBmWrIdx,
            Stat_BmLost       => StBmLost,
            Stat_BmSeq        => StBmSeq,
            Ev_BmRecord       => EvBmRecord,
            Ev_BmOverflow     => EvBmOverflow,
            Ev_BmLevel        => EvBmLevel,
            Cfg_DbtEn         => CfgDbtEn,
            Cfg_DbtM1En       => CfgDbtM1En,
            Cfg_DbtM1Sa       => CfgDbtM1Sa,
            Cfg_DbtRingBase   => CfgDbtRingBase,
            Cfg_DbtRingSize   => CfgDbtRingSize,
            Cfg_DbtRdIdx      => CfgDbtRdIdx,
            Cfg_DbtAcqBase    => CfgDbtAcqBase,
            Cfg_DbtAcqSize    => CfgDbtAcqSize,
            Cfg_DbtAcqQos     => CfgDbtAcqQos,
            Cfg_DbtAcqMode    => CfgDbtAcqMode,
            Cmd_DbtAcqSubmit  => CmdDbtAcqSubmit,
            Cmd_DbtAcqReset   => CmdDbtAcqReset,
            Cmd_DbtClr        => CmdDbtClr,
            Stat_DbtActive    => StDbtActive,
            Stat_DbtDtdPend   => StDbtDtdPend,
            Stat_DbtDistRes   => StDbtDistRes,
            Stat_DbtAcqState  => StDbtAcqState,
            Stat_DbtAcqResult => StDbtAcqResult,
            Stat_DbtLate      => StDbtLate,
            Stat_DbtDed       => StDbtDed,
            Stat_DbtRefused   => StDbtRefused,
            Stat_DbtDtcCount  => StDbtDtcCount,
            Stat_DbtAbc       => StDbtAbc,
            Stat_DbtFrames    => StDbtFrames,
            Stat_DbtWrIdx     => StDbtWrIdx,
            Stat_DbtLost      => StDbtLost,
            Ev_DbtBlock       => EvDbtBlock,
            Ev_DbtLengthError => EvDbtLength,
            Ev_DbtAcqDone     => EvDbtAcqDone,
            Ev_DbtReset       => EvDbtReset,
            Ev_DbtOverflow    => EvDbtOverflow
        );

    -- Remote terminal (RT-1 to RT-6)
    i_rt : entity work.o1553_rt
        generic map (
            ClkFreq_g    => ClkFreq_g,
            SyncStages_g => SyncStages_g,
            MemLatency_g => MemLatency_c
        )
        port map (
            Clk              => Clk,
            Rst              => RstI,
            Rx_Valid         => RxValid,
            Rx_Sync          => RxSync,
            Rx_Data          => RxData,
            Rx_Error         => RxError,
            Rx_Contig        => RxContig,
            Rx_Gap           => RxGap,
            Rx_Own           => RxOwn,
            Rx_Active        => RxActive,
            Tx_Valid         => RtTxValid,
            Tx_Ready         => RtTxReady,
            Tx_Sync          => RtTxSync,
            Tx_Data          => RtTxData,
            Tx_Last          => RtTxLast,
            Tx_Bus           => RtTxBus,
            Tx_Abort         => RtTxAbort,
            Tx_Done          => RtTxDone,
            Tx_Result        => RtTxResult,
            Tx_Suppressed    => RtTxSuppressed,
            Sd_Set           => SdSet,
            Sd_Clr           => SdClr,
            Fs_Clr           => RtFsClr,
            Stat_FailSafe    => FailSafe,
            Mon_Error        => MonError,
            Mem_Req_Valid    => MemReqValid,
            Mem_Req_Ready    => MemReqReady,
            Mem_Req_Addr     => MemReqAddr,
            Mem_Req_Write    => MemReqWrite,
            Mem_Req_WrData   => MemReqWrData,
            Mem_Rsp_Valid    => MemRspValid,
            Mem_Rsp_Data     => MemRspData,
            Mem_Rsp_Ded      => MemRspDed,
            Mem_InitDone     => MemInitDone,
            Log_WrIdx        => LogWrIdx,
            Log_Push         => RtLogPush,
            Log_Irq          => RtLogIrq,
            Time_Tag         => TimeTag,
            Rt_Addr          => Rt_Addr,
            Rt_AddrParity    => Rt_AddrParity,
            Rt_TimeSync      => TimeSync,
            Rt_FrameSync     => FrameSync,
            Rt_SyncData      => SyncData,
            Rt_ResetReq      => ResetReq,
            Rt_SelfTestReq   => SelfTestReq,
            Cfg_RtEn         => RtCfgRtEn,
            Cfg_BcstEn       => CfgBcstEn,
            Cfg_IllegalEn    => CfgIllegalEn,
            Cfg_LogErrors    => CfgLogErrors,
            Cfg_RespTime     => CfgRespTime,
            Cfg_ServiceReq   => CfgSrvReq,
            Cfg_Busy         => CfgBusy,
            Cfg_SubsysFlag   => CfgSubsys,
            Cfg_TermFlag     => CfgTermFlag,
            Cfg_Vector       => CfgVector,
            Cfg_BitHost      => CfgBitHost,
            Cfg_BitClr       => CfgBitClr,
            Cfg_WrapEn       => CfgWrapEn,
            Cfg_TimeEn       => CfgTimeEn,
            Cfg_FrameEn      => CfgFrameEn,
            Cfg_HealthEn     => CfgHealthEn,
            Cfg_HealthSet    => CfgHealthSet,
            Cfg_AddrCheck    => CfgAddrCheck,
            Ecc_DedEvent     => EccDedEvent,
            Stat_Addr        => StAddr,
            Stat_AddrValid   => StAddrValid,
            Stat_AddrErr     => StAddrErr,
            Stat_StatusWord  => StStatus,
            Stat_LastCmd     => StLastCmd,
            Stat_Bit         => StBit,
            Stat_TfInhibit   => StTfInhibit,
            Stat_Health      => StHealth,
            Stat_Frame       => StFrame,
            Stat_TxInUse     => StInUse,
            Stat_TxInUseSa   => StInUseSa,
            Stat_TxInUseBuf  => StInUseBuf,
            Stat_TxInUsePend => StInUsePend,
            Stat_MsgActive   => StMsgActive
        );

    -- Bus controller (BC-1 to BC-3), with IncludeBc_g (D20)
    g_bc : if IncludeBc_g generate

        i_bc : entity work.o1553_bc
            generic map (
                ClkFreq_g          => ClkFreq_g,
                SyncStages_g       => SyncStages_g,
                MemLatency_g       => MemLatency_c,
                AllowOpenProfile_g => AllowOpenProfile_g
            )
            port map (
                Clk               => Clk,
                Rst               => RstI,
                Rx_Valid          => RxValid,
                Rx_Sync           => RxSync,
                Rx_Data           => RxData,
                Rx_Error          => RxError,
                Rx_Contig         => RxContig,
                Rx_Gap            => RxGap,
                Rx_Own            => RxOwn,
                Rx_Active         => RxActive,
                Tx_Valid          => BcTxValid,
                Tx_Ready          => BcTxReady,
                Tx_Sync           => BcTxSync,
                Tx_Data           => BcTxData,
                Tx_Last           => BcTxLast,
                Tx_Bus            => BcTxBus,
                Tx_Abort          => BcTxAbort,
                Tx_Done           => BcTxDone,
                Tx_Result         => BcTxResult,
                Tx_Suppressed     => BcTxSuppressed,
                Fs_Clr            => BcFsClr,
                Stat_TxEn         => TxEn,
                Mem_Req_Valid     => BcMemReqValid,
                Mem_Req_Ready     => BcMemReqReady,
                Mem_Req_Addr      => BcMemReqAddr,
                Mem_Req_Write     => BcMemReqWrite,
                Mem_Req_WrData    => BcMemReqWrData,
                Mem_Rsp_Valid     => BcMemRspValid,
                Mem_Rsp_Data      => BcMemRspData,
                Mem_Rsp_Ded       => BcMemRspDed,
                Mem_InitDone      => MemInitDone,
                Log_WrIdx         => LogWrIdx,
                Log_Push          => BcLogPush,
                Log_Irq           => BcLogIrq,
                Time_Tag          => TimeTag,
                Bc_TimeTick       => Bc_TimeTick,
                Bc_FrameSync      => Bc_FrameSync,
                Bc_FrameNum       => Bc_FrameNum,
                ErrInj_RoleFlip   => ErrInj_RoleFlip,
                Rt_MsgActive      => BcStartBlock,
                Cfg_RtEn          => CfgRtEn,
                Cfg_LogErrors     => CfgLogErrors,
                Cfg_BcProfile     => CfgBcProfile,
                Cfg_BcTimeSync    => CfgBcTimeSync,
                Cfg_BcTickSrc     => CfgBcTickSrc,
                Cfg_BcFrames      => CfgBcFrames,
                Cfg_BcFrameTime   => CfgBcFrameTime,
                Cfg_BcTickTimeout => CfgBcTickTimeout,
                Cfg_BcTsDelay     => CfgBcTsDelay,
                Cfg_BcLatchTime   => CfgBcLatchTime,
                Cfg_BcTimeout     => CfgBcTimeout,
                Cfg_BcGap         => CfgBcGap,
                Cfg_BcFrameTable  => CfgBcFrameTable,
                Cfg_BcStatusTable => CfgBcStatusTable,
                Cfg_BcRtBus       => CfgBcRtBus,
                Cfg_BcFrameRsvd   => CfgBcFrameRsvd,
                Cmd_BcStart       => CmdBcStart,
                Cmd_BcStop        => CmdBcStop,
                Cmd_BcTick        => CmdBcTick,
                Cmd_BcFsClr       => CmdBcFsClr,
                Stat_BcActive     => StBcActive,
                Stat_BcState      => StBcState,
                Stat_BcFrameNum   => StBcFrameNum,
                Stat_BcFrameCount => StBcFrameCount,
                Ev_BcFrame        => EvBcFrame,
                Ev_BcBusy         => EvBcBusy,
                Ev_BcNotSent      => EvBcNotSent,
                Ev_BcLate         => EvBcLate,
                Ev_BcTickMissing  => EvBcTickMissing,
                Ev_BcTickEarly    => EvBcTickEarly,
                Ev_BcListEnd      => EvBcListEnd,
                Ev_BcStopped      => EvBcStopped,
                Ev_BcStartRefused => EvBcStartRefused,
                Ev_BcRoleErr      => EvBcRoleErr
            );

    end generate;

    -- Without the BC its outputs into the core are inactive, and the role passes the RT through (CORE-RL-06)
    g_no_bc : if not IncludeBc_g generate
        BcTxValid        <= '0';
        BcTxSync         <= '0';
        BcTxData         <= (others => '0');
        BcTxLast         <= '0';
        BcTxBus          <= '0';
        BcTxAbort        <= '0';
        BcFsClr          <= (others => '0');
        BcMemReqValid    <= '0';
        BcMemReqAddr     <= (others => '0');
        BcMemReqWrite    <= '0';
        BcMemReqWrData   <= (others => '0');
        BcLogPush        <= '0';
        BcLogIrq         <= '0';
        Bc_FrameSync     <= '0';
        Bc_FrameNum      <= (others => '0');
        StBcActive       <= '0';
        StBcState        <= (others => '0');
        StBcFrameNum     <= (others => '0');
        StBcFrameCount   <= (others => '0');
        EvBcFrame        <= '0';
        EvBcBusy         <= '0';
        EvBcNotSent      <= '0';
        EvBcLate         <= '0';
        EvBcTickMissing  <= '0';
        EvBcTickEarly    <= '0';
        EvBcListEnd      <= '0';
        EvBcStopped      <= '0';
        EvBcStartRefused <= '0';
        EvBcRoleErr      <= '0';
    end generate;

    -- Bus monitor (BM-1), with IncludeBm_g (D27 to D30); it never transmits and takes the BC state itself
    g_bm : if IncludeBm_g generate

        i_bm : entity work.o1553_bm
            generic map (
                ClkFreq_g    => ClkFreq_g,
                SyncStages_g => SyncStages_g,
                MemLatency_g => MemLatency_c
            )
            port map (
                Clk              => Clk,
                Rst              => RstI,
                Rx_Valid         => RxValid,
                Rx_Sync          => RxSync,
                Rx_Data          => RxData,
                Rx_Error         => RxError,
                Rx_Contig        => RxContig,
                Rx_Gap           => RxGap,
                Rx_Own           => RxOwn,
                Rx_NoWord        => RxNoWord,
                Rx_NoWordLen     => RxNoLen,
                Mem_Req_Valid    => BmMemReqValid,
                Mem_Req_Ready    => BmMemReqReady,
                Mem_Req_Addr     => BmMemReqAddr,
                Mem_Req_Write    => BmMemReqWrite,
                Mem_Req_WrData   => BmMemReqWrData,
                Mem_Rsp_Valid    => BmMemRspValid,
                Mem_Rsp_Data     => BmMemRspData,
                Mem_Rsp_Ded      => BmMemRspDed,
                Mem_InitDone     => MemInitDone,
                Time_Tag         => TimeTag,
                Stat_BcActive    => StBcActive,
                Cfg_BmEn         => CfgBmEn,
                Cfg_BmFilter     => CfgBmFilter,
                Cfg_BmOutside    => CfgBmOutside,
                Cfg_BmActivity   => CfgBmActivity,
                Cfg_BmTimeout    => CfgBmTimeout,
                Cfg_BmRingBase   => CfgBmRingBase,
                Cfg_BmRingSize   => CfgBmRingSize,
                Cfg_BmFilterBase => CfgBmFiltBase,
                Cfg_BmRdIdx      => CfgBmRdIdx,
                Cfg_BmIrqLevel   => CfgBmIrqLevel,
                Cmd_BmLostClr    => CmdBmLostClr,
                Stat_BmActive    => StBmActive,
                Stat_BmWrIdx     => StBmWrIdx,
                Stat_BmLost      => StBmLost,
                Stat_BmSeq       => StBmSeq,
                Ev_BmRecord      => EvBmRecord,
                Ev_BmOverflow    => EvBmOverflow,
                Ev_BmLevel       => EvBmLevel,
                ErrInj_BitFlip   => ErrInj_BmBitFlip,
                ErrInj_Valid     => ErrInj_BmValid
            );

        RoleBmEn <= CfgBmEn;

    end generate;

    -- Without the BM its outputs into the core are inactive, and BM_CONTROL.EN refuses no start of the BC
    -- (CORE-BM-07)
    g_no_bm : if not IncludeBm_g generate
        BmMemReqValid  <= '0';
        BmMemReqAddr   <= (others => '0');
        BmMemReqWrite  <= '0';
        BmMemReqWrData <= (others => '0');
        StBmActive     <= '0';
        StBmWrIdx      <= (others => '0');
        StBmLost       <= (others => '0');
        StBmSeq        <= (others => '0');
        EvBmRecord     <= '0';
        EvBmOverflow   <= '0';
        EvBmLevel      <= '0';
        RoleBmEn       <= '0';
    end generate;

    -- Data block transfer engine of the RT (DB-1), with IncludeDbt_g (D31 to D35): it takes the frame
    -- synchronization, the reset request and the transmit buffer in use of the RT and the BC state, and has no
    -- output to the RT, the codec or another engine
    g_dbt : if IncludeDbt_g generate

        i_dbt : entity work.o1553_dbt
            generic map (
                ClkFreq_g    => ClkFreq_g,
                MemLatency_g => MemLatency_c
            )
            port map (
                Clk                => Clk,
                Rst                => RstI,
                Rt_FrameSync       => FrameSync,
                Rt_SyncData        => SyncData,
                Rt_ResetReq        => ResetReq,
                Stat_TxInUse       => StInUse,
                Stat_TxInUseSa     => StInUseSa,
                Stat_TxInUsePend   => StInUsePend,
                Stat_TxInUseBuf    => StInUseBuf,
                Stat_BcActive      => StBcActive,
                Mem_Req_Valid      => DbtMemReqValid,
                Mem_Req_Ready      => DbtMemReqReady,
                Mem_Req_Addr       => DbtMemReqAddr,
                Mem_Req_Write      => DbtMemReqWrite,
                Mem_Req_WrData     => DbtMemReqWrData,
                Mem_Rsp_Valid      => DbtMemRspValid,
                Mem_Rsp_Data       => DbtMemRspData,
                Mem_Rsp_Ded        => DbtMemRspDed,
                Mem_InitDone       => MemInitDone,
                Cfg_DbtEn          => CfgDbtEn,
                Cfg_DbtM1En        => CfgDbtM1En,
                Cfg_DbtM1Sa        => CfgDbtM1Sa,
                Cfg_DbtRingBase    => CfgDbtRingBase,
                Cfg_DbtRingSize    => CfgDbtRingSize,
                Cfg_DbtRdIdx       => CfgDbtRdIdx,
                Cfg_DbtAcqBase     => CfgDbtAcqBase,
                Cfg_DbtAcqSize     => CfgDbtAcqSize,
                Cfg_DbtAcqQos      => CfgDbtAcqQos,
                Cfg_DbtAcqMode     => CfgDbtAcqMode,
                Cmd_DbtAcqSubmit   => CmdDbtAcqSubmit,
                Cmd_DbtAcqReset    => CmdDbtAcqReset,
                Cmd_DbtClr         => CmdDbtClr,
                Stat_DbtActive     => StDbtActive,
                Stat_DbtDtdPending => StDbtDtdPend,
                Stat_DbtDistResult => StDbtDistRes,
                Stat_DbtAcqState   => StDbtAcqState,
                Stat_DbtAcqResult  => StDbtAcqResult,
                Stat_DbtLate       => StDbtLate,
                Stat_DbtDed        => StDbtDed,
                Stat_DbtRefused    => StDbtRefused,
                Stat_DbtDtcCount   => StDbtDtcCount,
                Stat_DbtAbc        => StDbtAbc,
                Stat_DbtFrames     => StDbtFrames,
                Stat_DbtWrIdx      => StDbtWrIdx,
                Stat_DbtLost       => StDbtLost,
                Ev_DbtBlock        => EvDbtBlock,
                Ev_DbtLengthError  => EvDbtLength,
                Ev_DbtAcqDone      => EvDbtAcqDone,
                Ev_DbtReset        => EvDbtReset,
                Ev_DbtOverflow     => EvDbtOverflow
            );

    end generate;

    -- Without DB-1 its outputs into the core are inactive (CORE-DB-06)
    g_no_dbt : if not IncludeDbt_g generate
        DbtMemReqValid  <= '0';
        DbtMemReqAddr   <= (others => '0');
        DbtMemReqWrite  <= '0';
        DbtMemReqWrData <= (others => '0');
        StDbtActive     <= '0';
        StDbtDtdPend    <= '0';
        StDbtDistRes    <= (others => '0');
        StDbtAcqState   <= (others => '0');
        StDbtAcqResult  <= (others => '0');
        StDbtLate       <= '0';
        StDbtDed        <= '0';
        StDbtRefused    <= '0';
        StDbtDtcCount   <= (others => '0');
        StDbtAbc        <= (others => '0');
        StDbtFrames     <= (others => '0');
        StDbtWrIdx      <= (others => '0');
        StDbtLost       <= (others => '0');
        EvDbtBlock      <= '0';
        EvDbtLength     <= '0';
        EvDbtAcqDone    <= '0';
        EvDbtReset      <= '0';
        EvDbtOverflow   <= '0';
    end generate;

    -- Role (D20): encoder stream and fail-safe release of the active engine, result to the owner of the
    -- transmission, abort and record events of both engines, the RT held disabled in the BC role, the start
    -- condition of the BC with the BM (D27)
    i_role : entity work.o1553_core_role
        port map (
            Clk             => Clk,
            Rst             => RstI,
            Bc_Active       => StBcActive,
            Cfg_RtEnIn      => CfgRtEn,
            Rt_CfgRtEn      => RtCfgRtEn,
            Rt_MsgActive    => StMsgActive,
            Bm_En           => RoleBmEn,
            Bm_Active       => StBmActive,
            Bc_StartBlock   => BcStartBlock,
            Rt_TxValid      => RtTxValid,
            Rt_TxReady      => RtTxReady,
            Rt_TxSync       => RtTxSync,
            Rt_TxData       => RtTxData,
            Rt_TxLast       => RtTxLast,
            Rt_TxBus        => RtTxBus,
            Rt_TxAbort      => RtTxAbort,
            Rt_TxDone       => RtTxDone,
            Rt_TxResult     => RtTxResult,
            Rt_TxSuppressed => RtTxSuppressed,
            Rt_FsClr        => RtFsClr,
            Rt_LogPush      => RtLogPush,
            Rt_LogIrq       => RtLogIrq,
            Bc_TxValid      => BcTxValid,
            Bc_TxReady      => BcTxReady,
            Bc_TxSync       => BcTxSync,
            Bc_TxData       => BcTxData,
            Bc_TxLast       => BcTxLast,
            Bc_TxBus        => BcTxBus,
            Bc_TxAbort      => BcTxAbort,
            Bc_TxDone       => BcTxDone,
            Bc_TxResult     => BcTxResult,
            Bc_TxSuppressed => BcTxSuppressed,
            Bc_FsClr        => BcFsClr,
            Bc_LogPush      => BcLogPush,
            Bc_LogIrq       => BcLogIrq,
            Tx_Valid        => TxValid,
            Tx_Ready        => TxReady,
            Tx_Sync         => TxSync,
            Tx_Data         => TxData,
            Tx_Last         => TxLast,
            Tx_Bus          => TxBus,
            Tx_Abort        => TxAbort,
            Tx_Busy         => TxBusy,
            Tx_Done         => TxDone,
            Tx_Result       => TxResult,
            Tx_Suppressed   => TxSuppressed,
            Fs_Clr          => FsClr,
            Log_Push        => LogPush,
            Log_Irq         => LogIrq
        );

    -- Bus interface (CD-1 to CD-6)
    i_codec : entity work.o1553_codec
        generic map (
            ClkFreq_g    => ClkFreq_g,
            SyncStages_g => SyncStages_g
        )
        port map (
            Clk           => Clk,
            Rst           => RstI,
            Bus_TxP       => Bus_TxP,
            Bus_TxN       => Bus_TxN,
            Bus_TxInh     => Bus_TxInh,
            Bus_RxEn      => Bus_RxEn,
            Bus_RxP       => Bus_RxP,
            Bus_RxN       => Bus_RxN,
            Cfg_BusEn     => BusEn,
            Cfg_MonEn     => MonEn,
            Tx_Valid      => TxValid,
            Tx_Ready      => TxReady,
            Tx_Sync       => TxSync,
            Tx_Data       => TxData,
            Tx_Last       => TxLast,
            Tx_Bus        => TxBus,
            Tx_Abort      => TxAbort,
            Tx_Busy       => TxBusy,
            Tx_Done       => TxDone,
            Tx_Result     => TxResult,
            Tx_Suppressed => TxSuppressed,
            Rx_Valid      => RxValid,
            Rx_Sync       => RxSync,
            Rx_Data       => RxData,
            Rx_Error      => RxError,
            Rx_Contig     => RxContig,
            Rx_Gap        => RxGap,
            Rx_Own        => RxOwn,
            Rx_Active     => RxActive,
            Rx_NoWord     => RxNoWord,
            Rx_NoWordLen  => RxNoLen,
            Sd_Set        => SdSet,
            Sd_Clr        => SdClr,
            Fs_Clr        => FsClr,
            Stat_TxEn     => TxEn,
            Stat_Shutdown => Shutdown,
            Stat_FailSafe => FailSafe,
            Mon_Error     => MonError
        );

    -- Indications at the ports (D19)
    Rt_TimeSync    <= TimeSync;
    Rt_FrameSync   <= FrameSync;
    Rt_SyncData    <= SyncData;
    Rt_ResetReq    <= ResetReq;
    Rt_SelfTestReq <= SelfTestReq;

end architecture;
