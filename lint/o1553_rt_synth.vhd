---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Top level of the synthesis check (lint/synth_check.py): o1553_rt with the clock frequency as an
-- integer generic in Hz. GHDL cannot set a real generic from the command line.

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;

library open1553;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_rt_synth is
    generic (
        ClkFreqHz_g  : positive := 100_000_000;
        SyncStages_g : positive := 2;
        MemLatency_g : positive := 3
    );
    port (
        Clk              : in    std_logic;
        Rst              : in    std_logic;
        -- Word events and line activity of the codec
        Rx_Valid         : in    std_logic_vector(1 downto 0);
        Rx_Sync          : in    std_logic_vector(1 downto 0);
        Rx_Data          : in    std_logic_vector(31 downto 0);
        Rx_Error         : in    std_logic_vector(5 downto 0);
        Rx_Contig        : in    std_logic_vector(1 downto 0);
        Rx_Gap           : in    std_logic_vector(31 downto 0);
        Rx_Own           : in    std_logic_vector(1 downto 0);
        Rx_Active        : in    std_logic_vector(1 downto 0);
        -- Transmit stream of the codec
        Tx_Valid         : out   std_logic;
        Tx_Ready         : in    std_logic;
        Tx_Sync          : out   std_logic;
        Tx_Data          : out   std_logic_vector(15 downto 0);
        Tx_Last          : out   std_logic;
        Tx_Bus           : out   std_logic;
        Tx_Abort         : out   std_logic;
        Tx_Done          : in    std_logic;
        Tx_Result        : in    std_logic_vector(1 downto 0);
        Tx_Suppressed    : in    std_logic;
        -- Transmitter commands and state of the codec
        Sd_Set           : out   std_logic_vector(1 downto 0);
        Sd_Clr           : out   std_logic_vector(1 downto 0);
        Fs_Clr           : out   std_logic_vector(1 downto 0);
        Stat_FailSafe    : in    std_logic_vector(1 downto 0);
        Mon_Error        : in    std_logic_vector(1 downto 0);
        -- Memory port
        Mem_Req_Valid    : out   std_logic;
        Mem_Req_Ready    : in    std_logic;
        Mem_Req_Addr     : out   std_logic_vector(12 downto 0);
        Mem_Req_Write    : out   std_logic;
        Mem_Req_WrData   : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Valid    : in    std_logic;
        Mem_Rsp_Data     : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Ded      : in    std_logic;
        Mem_InitDone     : in    std_logic;
        -- Event log and time base
        Log_WrIdx        : in    std_logic_vector(7 downto 0);
        Log_Push         : out   std_logic;
        Log_Irq          : out   std_logic;
        Time_Tag         : in    std_logic_vector(31 downto 0);
        -- Address straps
        Rt_Addr          : in    std_logic_vector(4 downto 0);
        Rt_AddrParity    : in    std_logic;
        -- Indications
        Rt_TimeSync      : out   std_logic;
        Rt_FrameSync     : out   std_logic;
        Rt_SyncData      : out   std_logic_vector(15 downto 0);
        Rt_ResetReq      : out   std_logic;
        Rt_SelfTestReq   : out   std_logic;
        -- Configuration
        Cfg_RtEn         : in    std_logic;
        Cfg_BcstEn       : in    std_logic;
        Cfg_IllegalEn    : in    std_logic;
        Cfg_LogErrors    : in    std_logic;
        Cfg_RespTime     : in    std_logic_vector(15 downto 0);
        Cfg_ServiceReq   : in    std_logic;
        Cfg_Busy         : in    std_logic;
        Cfg_SubsysFlag   : in    std_logic;
        Cfg_TermFlag     : in    std_logic;
        Cfg_Vector       : in    std_logic_vector(15 downto 0);
        Cfg_BitHost      : in    std_logic_vector(7 downto 0);
        Cfg_BitClr       : in    std_logic_vector(7 downto 0);
        Cfg_WrapEn       : in    std_logic;
        Cfg_TimeEn       : in    std_logic;
        Cfg_FrameEn      : in    std_logic;
        Cfg_HealthEn     : in    std_logic;
        Cfg_HealthSet    : in    std_logic_vector(15 downto 0);
        Cfg_AddrCheck    : in    std_logic;
        Ecc_DedEvent     : in    std_logic;
        -- State
        Stat_Addr        : out   std_logic_vector(4 downto 0);
        Stat_AddrValid   : out   std_logic;
        Stat_AddrErr     : out   std_logic_vector(1 downto 0);
        Stat_StatusWord  : out   std_logic_vector(15 downto 0);
        Stat_LastCmd     : out   std_logic_vector(15 downto 0);
        Stat_Bit         : out   std_logic_vector(15 downto 0);
        Stat_TfInhibit   : out   std_logic;
        Stat_Health      : out   std_logic_vector(15 downto 0);
        Stat_Frame       : out   std_logic_vector(7 downto 0);
        Stat_TxInUse     : out   std_logic;
        Stat_TxInUseSa   : out   std_logic_vector(4 downto 0);
        Stat_TxInUseBuf  : out   std_logic;
        Stat_TxInUsePend : out   std_logic;
        Stat_MsgActive   : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture struct of o1553_rt_synth is

begin

    i_rt : entity open1553.o1553_rt
        generic map (
            ClkFreq_g    => real(ClkFreqHz_g),
            SyncStages_g => SyncStages_g,
            MemLatency_g => MemLatency_g
        )
        port map (
            Clk              => Clk,
            Rst              => Rst,
            Rx_Valid         => Rx_Valid,
            Rx_Sync          => Rx_Sync,
            Rx_Data          => Rx_Data,
            Rx_Error         => Rx_Error,
            Rx_Contig        => Rx_Contig,
            Rx_Gap           => Rx_Gap,
            Rx_Own           => Rx_Own,
            Rx_Active        => Rx_Active,
            Tx_Valid         => Tx_Valid,
            Tx_Ready         => Tx_Ready,
            Tx_Sync          => Tx_Sync,
            Tx_Data          => Tx_Data,
            Tx_Last          => Tx_Last,
            Tx_Bus           => Tx_Bus,
            Tx_Abort         => Tx_Abort,
            Tx_Done          => Tx_Done,
            Tx_Result        => Tx_Result,
            Tx_Suppressed    => Tx_Suppressed,
            Sd_Set           => Sd_Set,
            Sd_Clr           => Sd_Clr,
            Fs_Clr           => Fs_Clr,
            Stat_FailSafe    => Stat_FailSafe,
            Mon_Error        => Mon_Error,
            Mem_Req_Valid    => Mem_Req_Valid,
            Mem_Req_Ready    => Mem_Req_Ready,
            Mem_Req_Addr     => Mem_Req_Addr,
            Mem_Req_Write    => Mem_Req_Write,
            Mem_Req_WrData   => Mem_Req_WrData,
            Mem_Rsp_Valid    => Mem_Rsp_Valid,
            Mem_Rsp_Data     => Mem_Rsp_Data,
            Mem_Rsp_Ded      => Mem_Rsp_Ded,
            Mem_InitDone     => Mem_InitDone,
            Log_WrIdx        => Log_WrIdx,
            Log_Push         => Log_Push,
            Log_Irq          => Log_Irq,
            Time_Tag         => Time_Tag,
            Rt_Addr          => Rt_Addr,
            Rt_AddrParity    => Rt_AddrParity,
            Rt_TimeSync      => Rt_TimeSync,
            Rt_FrameSync     => Rt_FrameSync,
            Rt_SyncData      => Rt_SyncData,
            Rt_ResetReq      => Rt_ResetReq,
            Rt_SelfTestReq   => Rt_SelfTestReq,
            Cfg_RtEn         => Cfg_RtEn,
            Cfg_BcstEn       => Cfg_BcstEn,
            Cfg_IllegalEn    => Cfg_IllegalEn,
            Cfg_LogErrors    => Cfg_LogErrors,
            Cfg_RespTime     => Cfg_RespTime,
            Cfg_ServiceReq   => Cfg_ServiceReq,
            Cfg_Busy         => Cfg_Busy,
            Cfg_SubsysFlag   => Cfg_SubsysFlag,
            Cfg_TermFlag     => Cfg_TermFlag,
            Cfg_Vector       => Cfg_Vector,
            Cfg_BitHost      => Cfg_BitHost,
            Cfg_BitClr       => Cfg_BitClr,
            Cfg_WrapEn       => Cfg_WrapEn,
            Cfg_TimeEn       => Cfg_TimeEn,
            Cfg_FrameEn      => Cfg_FrameEn,
            Cfg_HealthEn     => Cfg_HealthEn,
            Cfg_HealthSet    => Cfg_HealthSet,
            Cfg_AddrCheck    => Cfg_AddrCheck,
            Ecc_DedEvent     => Ecc_DedEvent,
            Stat_Addr        => Stat_Addr,
            Stat_AddrValid   => Stat_AddrValid,
            Stat_AddrErr     => Stat_AddrErr,
            Stat_StatusWord  => Stat_StatusWord,
            Stat_LastCmd     => Stat_LastCmd,
            Stat_Bit         => Stat_Bit,
            Stat_TfInhibit   => Stat_TfInhibit,
            Stat_Health      => Stat_Health,
            Stat_Frame       => Stat_Frame,
            Stat_TxInUse     => Stat_TxInUse,
            Stat_TxInUseSa   => Stat_TxInUseSa,
            Stat_TxInUseBuf  => Stat_TxInUseBuf,
            Stat_TxInUsePend => Stat_TxInUsePend,
            Stat_MsgActive   => Stat_MsgActive
        );

end architecture;
