---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Top level of Open1553 (phase a): a MIL-STD-1553B remote terminal on a dual-redundant bus, programmed
-- through one AXI4-Lite port. Connects the bus interface (o1553_codec), the remote terminal (o1553_rt)
-- and the host interface (o1553_host) in one clock domain; no logic of its own.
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
        ClkFreq_g      : real;
        ScrubPeriod_g  : real                  := 0.0;
        SyncStages_g   : positive range 2 to 4 := 2;
        RamRdLatency_g : positive range 1 to 4 := 1;
        EccPipeline_g  : natural range 0 to 2  := 1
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
        ErrInj_Valid      : in    std_logic                                           := '0'
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture struct of o1553_core is

    -- Memory latency of the buffer memory, the MemLatency_g of the RT (CORE-ST-02)
    constant MemLatency_c : positive := memLatency(RamRdLatency_g, EccPipeline_g);

    -- Reset of all modules
    signal RstI : std_logic;

    -- Bus interface and RT
    signal RxValid      : std_logic_vector(1 downto 0);
    signal RxSync       : std_logic_vector(1 downto 0);
    signal RxData       : std_logic_vector(31 downto 0);
    signal RxError      : std_logic_vector(5 downto 0);
    signal RxContig     : std_logic_vector(1 downto 0);
    signal RxGap        : std_logic_vector(31 downto 0);
    signal RxOwn        : std_logic_vector(1 downto 0);
    signal RxActive     : std_logic_vector(1 downto 0);
    signal TxValid      : std_logic;
    signal TxReady      : std_logic;
    signal TxSync       : std_logic;
    signal TxData       : std_logic_vector(15 downto 0);
    signal TxLast       : std_logic;
    signal TxBus        : std_logic;
    signal TxAbort      : std_logic;
    signal TxDone       : std_logic;
    signal TxResult     : std_logic_vector(1 downto 0);
    signal TxSuppressed : std_logic;
    signal SdSet        : std_logic_vector(1 downto 0);
    signal SdClr        : std_logic_vector(1 downto 0);
    signal FsClr        : std_logic_vector(1 downto 0);
    signal FailSafe     : std_logic_vector(1 downto 0);
    signal MonError     : std_logic_vector(1 downto 0);
    signal TxEn         : std_logic_vector(1 downto 0);
    signal Shutdown     : std_logic_vector(1 downto 0);

    -- Host interface and bus interface
    signal BusEn : std_logic_vector(1 downto 0);
    signal MonEn : std_logic;

    -- RT and host interface
    signal MemReqValid  : std_logic;
    signal MemReqReady  : std_logic;
    signal MemReqAddr   : std_logic_vector(12 downto 0);
    signal MemReqWrite  : std_logic;
    signal MemReqWrData : std_logic_vector(15 downto 0);
    signal MemRspValid  : std_logic;
    signal MemRspData   : std_logic_vector(15 downto 0);
    signal MemRspDed    : std_logic;
    signal MemInitDone  : std_logic;
    signal LogWrIdx     : std_logic_vector(7 downto 0);
    signal LogPush      : std_logic;
    signal LogIrq       : std_logic;
    signal TimeTag      : std_logic_vector(31 downto 0);
    signal EccDedEvent  : std_logic;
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

begin

    -- Host interface (HI-1 to HI-6): host port, registers, buffer memory, reset, time base
    i_host : entity work.o1553_host
        generic map (
            ClkFreq_g      => ClkFreq_g,
            RamRdLatency_g => RamRdLatency_g,
            EccPipeline_g  => EccPipeline_g,
            ScrubPeriod_g  => ScrubPeriod_g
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
            Stat_FailSafe     => FailSafe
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
            Tx_Valid         => TxValid,
            Tx_Ready         => TxReady,
            Tx_Sync          => TxSync,
            Tx_Data          => TxData,
            Tx_Last          => TxLast,
            Tx_Bus           => TxBus,
            Tx_Abort         => TxAbort,
            Tx_Done          => TxDone,
            Tx_Result        => TxResult,
            Tx_Suppressed    => TxSuppressed,
            Sd_Set           => SdSet,
            Sd_Clr           => SdClr,
            Fs_Clr           => FsClr,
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
            Log_Push         => LogPush,
            Log_Irq          => LogIrq,
            Time_Tag         => TimeTag,
            Rt_Addr          => Rt_Addr,
            Rt_AddrParity    => Rt_AddrParity,
            Rt_TimeSync      => TimeSync,
            Rt_FrameSync     => FrameSync,
            Rt_SyncData      => SyncData,
            Rt_ResetReq      => ResetReq,
            Rt_SelfTestReq   => SelfTestReq,
            Cfg_RtEn         => CfgRtEn,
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

    -- Bus interface (CD-1 to CD-6); Tx_Busy has no user in phase a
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
            Tx_Busy       => open,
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
