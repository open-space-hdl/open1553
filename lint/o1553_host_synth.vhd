---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Top level of the synthesis check (lint/synth_check.py): o1553_host with the clock frequency as an
-- integer generic in Hz and the scrub period in microseconds (0: free-running). GHDL cannot set a
-- real generic from the command line.

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;

library olo;
    use olo.olo_ft_pkg_ecc.all;

library open1553;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_host_synth is
    generic (
        ClkFreqHz_g     : positive := 100_000_000;
        RamRdLatency_g  : positive := 1;
        EccPipeline_g   : natural  := 1;
        ScrubPeriodUs_g : natural  := 0
    );
    port (
        Clk               : in    std_logic;
        RstIn             : in    std_logic;
        Rst               : out   std_logic;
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
        ErrInj_BitFlip    : in    std_logic_vector(eccCodewordWidth(16) - 1 downto 0) := (others => '0');
        ErrInj_Valid      : in    std_logic                                           := '0';
        Mem_Req_Valid     : in    std_logic;
        Mem_Req_Ready     : out   std_logic;
        Mem_Req_Addr      : in    std_logic_vector(12 downto 0);
        Mem_Req_Write     : in    std_logic;
        Mem_Req_WrData    : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Valid     : out   std_logic;
        Mem_Rsp_Data      : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Ded       : out   std_logic;
        Mem_InitDone      : out   std_logic;
        Log_WrIdx         : out   std_logic_vector(7 downto 0);
        Log_Push          : in    std_logic;
        Log_Irq           : in    std_logic;
        Time_Tag          : out   std_logic_vector(31 downto 0);
        Ecc_DedEvent      : out   std_logic;
        Rt_TimeSync       : in    std_logic;
        Rt_FrameSync      : in    std_logic;
        Rt_SyncData       : in    std_logic_vector(15 downto 0);
        Rt_ResetReq       : in    std_logic;
        Rt_SelfTestReq    : in    std_logic;
        Cfg_RtEn          : out   std_logic;
        Cfg_BcstEn        : out   std_logic;
        Cfg_IllegalEn     : out   std_logic;
        Cfg_LogErrors     : out   std_logic;
        Cfg_RespTime      : out   std_logic_vector(15 downto 0);
        Cfg_ServiceReq    : out   std_logic;
        Cfg_Busy          : out   std_logic;
        Cfg_SubsysFlag    : out   std_logic;
        Cfg_TermFlag      : out   std_logic;
        Cfg_Vector        : out   std_logic_vector(15 downto 0);
        Cfg_BitHost       : out   std_logic_vector(7 downto 0);
        Cfg_BitClr        : out   std_logic_vector(7 downto 0);
        Cfg_WrapEn        : out   std_logic;
        Cfg_TimeEn        : out   std_logic;
        Cfg_FrameEn       : out   std_logic;
        Cfg_HealthEn      : out   std_logic;
        Cfg_HealthSet     : out   std_logic_vector(15 downto 0);
        Cfg_AddrCheck     : out   std_logic;
        Stat_Addr         : in    std_logic_vector(4 downto 0);
        Stat_AddrValid    : in    std_logic;
        Stat_AddrErr      : in    std_logic_vector(1 downto 0);
        Stat_StatusWord   : in    std_logic_vector(15 downto 0);
        Stat_LastCmd      : in    std_logic_vector(15 downto 0);
        Stat_Bit          : in    std_logic_vector(15 downto 0);
        Stat_TfInhibit    : in    std_logic;
        Stat_Health       : in    std_logic_vector(15 downto 0);
        Stat_Frame        : in    std_logic_vector(7 downto 0);
        Stat_TxInUse      : in    std_logic;
        Stat_TxInUseSa    : in    std_logic_vector(4 downto 0);
        Stat_TxInUseBuf   : in    std_logic;
        Stat_TxInUsePend  : in    std_logic;
        Stat_MsgActive    : in    std_logic;
        Cfg_BusEn         : out   std_logic_vector(1 downto 0);
        Cfg_MonEn         : out   std_logic;
        Stat_TxEn         : in    std_logic_vector(1 downto 0);
        Stat_Shutdown     : in    std_logic_vector(1 downto 0);
        Stat_FailSafe     : in    std_logic_vector(1 downto 0)
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture struct of o1553_host_synth is

begin

    i_host : entity open1553.o1553_host
        generic map (
            ClkFreq_g      => real(ClkFreqHz_g),
            RamRdLatency_g => RamRdLatency_g,
            EccPipeline_g  => EccPipeline_g,
            ScrubPeriod_g  => real(ScrubPeriodUs_g) / 1.0e6
        )
        port map (
            Clk               => Clk,
            RstIn             => RstIn,
            Rst               => Rst,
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
            Mem_Req_Valid     => Mem_Req_Valid,
            Mem_Req_Ready     => Mem_Req_Ready,
            Mem_Req_Addr      => Mem_Req_Addr,
            Mem_Req_Write     => Mem_Req_Write,
            Mem_Req_WrData    => Mem_Req_WrData,
            Mem_Rsp_Valid     => Mem_Rsp_Valid,
            Mem_Rsp_Data      => Mem_Rsp_Data,
            Mem_Rsp_Ded       => Mem_Rsp_Ded,
            Mem_InitDone      => Mem_InitDone,
            Log_WrIdx         => Log_WrIdx,
            Log_Push          => Log_Push,
            Log_Irq           => Log_Irq,
            Time_Tag          => Time_Tag,
            Ecc_DedEvent      => Ecc_DedEvent,
            Rt_TimeSync       => Rt_TimeSync,
            Rt_FrameSync      => Rt_FrameSync,
            Rt_SyncData       => Rt_SyncData,
            Rt_ResetReq       => Rt_ResetReq,
            Rt_SelfTestReq    => Rt_SelfTestReq,
            Cfg_RtEn          => Cfg_RtEn,
            Cfg_BcstEn        => Cfg_BcstEn,
            Cfg_IllegalEn     => Cfg_IllegalEn,
            Cfg_LogErrors     => Cfg_LogErrors,
            Cfg_RespTime      => Cfg_RespTime,
            Cfg_ServiceReq    => Cfg_ServiceReq,
            Cfg_Busy          => Cfg_Busy,
            Cfg_SubsysFlag    => Cfg_SubsysFlag,
            Cfg_TermFlag      => Cfg_TermFlag,
            Cfg_Vector        => Cfg_Vector,
            Cfg_BitHost       => Cfg_BitHost,
            Cfg_BitClr        => Cfg_BitClr,
            Cfg_WrapEn        => Cfg_WrapEn,
            Cfg_TimeEn        => Cfg_TimeEn,
            Cfg_FrameEn       => Cfg_FrameEn,
            Cfg_HealthEn      => Cfg_HealthEn,
            Cfg_HealthSet     => Cfg_HealthSet,
            Cfg_AddrCheck     => Cfg_AddrCheck,
            Stat_Addr         => Stat_Addr,
            Stat_AddrValid    => Stat_AddrValid,
            Stat_AddrErr      => Stat_AddrErr,
            Stat_StatusWord   => Stat_StatusWord,
            Stat_LastCmd      => Stat_LastCmd,
            Stat_Bit          => Stat_Bit,
            Stat_TfInhibit    => Stat_TfInhibit,
            Stat_Health       => Stat_Health,
            Stat_Frame        => Stat_Frame,
            Stat_TxInUse      => Stat_TxInUse,
            Stat_TxInUseSa    => Stat_TxInUseSa,
            Stat_TxInUseBuf   => Stat_TxInUseBuf,
            Stat_TxInUsePend  => Stat_TxInUsePend,
            Stat_MsgActive    => Stat_MsgActive,
            Cfg_BusEn         => Cfg_BusEn,
            Cfg_MonEn         => Cfg_MonEn,
            Stat_TxEn         => Stat_TxEn,
            Stat_Shutdown     => Stat_Shutdown,
            Stat_FailSafe     => Stat_FailSafe
        );

end architecture;
