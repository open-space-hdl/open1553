---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Top level of the synthesis check (lint/synth_check.py): o1553_bc with the clock frequency as an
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
entity o1553_bc_synth is
    generic (
        ClkFreqHz_g        : positive := 100_000_000;
        SyncStages_g       : positive := 2;
        MemLatency_g       : positive := 3;
        AllowOpenProfile_g : boolean  := false
    );
    port (
        Clk                 : in    std_logic;
        Rst                 : in    std_logic;
        -- Codec
        Rx_Valid            : in    std_logic_vector(1 downto 0);
        Rx_Sync             : in    std_logic_vector(1 downto 0);
        Rx_Data             : in    std_logic_vector(31 downto 0);
        Rx_Error            : in    std_logic_vector(5 downto 0);
        Rx_Contig           : in    std_logic_vector(1 downto 0);
        Rx_Gap              : in    std_logic_vector(31 downto 0);
        Rx_Own              : in    std_logic_vector(1 downto 0);
        Rx_Active           : in    std_logic_vector(1 downto 0);
        Tx_Valid            : out   std_logic;
        Tx_Ready            : in    std_logic;
        Tx_Sync             : out   std_logic;
        Tx_Data             : out   std_logic_vector(15 downto 0);
        Tx_Last             : out   std_logic;
        Tx_Bus              : out   std_logic;
        Tx_Abort            : out   std_logic;
        Tx_Done             : in    std_logic;
        Tx_Result           : in    std_logic_vector(1 downto 0);
        Tx_Suppressed       : in    std_logic;
        Fs_Clr              : out   std_logic_vector(1 downto 0);
        Stat_TxEn           : in    std_logic_vector(1 downto 0);
        -- Memory port
        Mem_Req_Valid       : out   std_logic;
        Mem_Req_Ready       : in    std_logic;
        Mem_Req_Addr        : out   std_logic_vector(12 downto 0);
        Mem_Req_Write       : out   std_logic;
        Mem_Req_WrData      : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Valid       : in    std_logic;
        Mem_Rsp_Data        : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Ded         : in    std_logic;
        Mem_InitDone        : in    std_logic;
        -- Event log and time tag
        Log_WrIdx           : in    std_logic_vector(7 downto 0);
        Log_Push            : out   std_logic;
        Log_Irq             : out   std_logic;
        Time_Tag            : in    std_logic_vector(31 downto 0);
        -- Tick, frame start, test input, RT state
        Bc_TimeTick         : in    std_logic;
        Bc_FrameSync        : out   std_logic;
        Bc_FrameNum         : out   std_logic_vector(7 downto 0);
        ErrInj_RoleFlip     : in    std_logic := '0';
        Rt_MsgActive        : in    std_logic;
        -- Configuration (architecture section 3.1)
        Cfg_RtEn            : in    std_logic;
        Cfg_LogErrors       : in    std_logic;
        Cfg_BcProfile       : in    std_logic_vector(1 downto 0);
        Cfg_BcTimeSync      : in    std_logic;
        Cfg_BcTickSrc       : in    std_logic;
        Cfg_BcFrames        : in    std_logic_vector(8 downto 0);
        Cfg_BcFrameTime     : in    std_logic_vector(19 downto 0);
        Cfg_BcTickTimeout   : in    std_logic_vector(23 downto 0);
        Cfg_BcTsDelay       : in    std_logic_vector(15 downto 0);
        Cfg_BcLatchTime     : in    std_logic_vector(9 downto 0);
        Cfg_BcTimeout       : in    std_logic_vector(15 downto 0);
        Cfg_BcGap           : in    std_logic_vector(15 downto 0);
        Cfg_BcFrameTable    : in    std_logic_vector(12 downto 0);
        Cfg_BcStatusTable   : in    std_logic_vector(7 downto 0);
        Cfg_BcRtBus         : in    std_logic_vector(31 downto 0);
        Cfg_BcFrameRsvd     : in    std_logic_vector(7 downto 0);
        -- Commands (architecture section 3.2)
        Cmd_BcStart         : in    std_logic;
        Cmd_BcStop          : in    std_logic;
        Cmd_BcTick          : in    std_logic;
        Cmd_BcFsClr         : in    std_logic_vector(1 downto 0);
        -- State and events (architecture section 3.3)
        Stat_BcActive       : out   std_logic;
        Stat_BcState        : out   std_logic_vector(1 downto 0);
        Stat_BcFrameNum     : out   std_logic_vector(7 downto 0);
        Stat_BcFrameCount   : out   std_logic_vector(15 downto 0);
        Ev_BcFrame          : out   std_logic;
        Ev_BcBusy           : out   std_logic;
        Ev_BcNotSent        : out   std_logic;
        Ev_BcLate           : out   std_logic;
        Ev_BcTickMissing    : out   std_logic;
        Ev_BcTickEarly      : out   std_logic;
        Ev_BcListEnd        : out   std_logic;
        Ev_BcStopped        : out   std_logic;
        Ev_BcStartRefused   : out   std_logic;
        Ev_BcRoleErr        : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture struct of o1553_bc_synth is

begin

    i_bc : entity open1553.o1553_bc
        generic map (
            ClkFreq_g          => real(ClkFreqHz_g),
            SyncStages_g       => SyncStages_g,
            MemLatency_g       => MemLatency_g,
            AllowOpenProfile_g => AllowOpenProfile_g
        )
        port map (
            Clk               => Clk,
            Rst               => Rst,
            Rx_Valid          => Rx_Valid,
            Rx_Sync           => Rx_Sync,
            Rx_Data           => Rx_Data,
            Rx_Error          => Rx_Error,
            Rx_Contig         => Rx_Contig,
            Rx_Gap            => Rx_Gap,
            Rx_Own            => Rx_Own,
            Rx_Active         => Rx_Active,
            Tx_Valid          => Tx_Valid,
            Tx_Ready          => Tx_Ready,
            Tx_Sync           => Tx_Sync,
            Tx_Data           => Tx_Data,
            Tx_Last           => Tx_Last,
            Tx_Bus            => Tx_Bus,
            Tx_Abort          => Tx_Abort,
            Tx_Done           => Tx_Done,
            Tx_Result         => Tx_Result,
            Tx_Suppressed     => Tx_Suppressed,
            Fs_Clr            => Fs_Clr,
            Stat_TxEn         => Stat_TxEn,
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
            Bc_TimeTick       => Bc_TimeTick,
            Bc_FrameSync      => Bc_FrameSync,
            Bc_FrameNum       => Bc_FrameNum,
            ErrInj_RoleFlip   => ErrInj_RoleFlip,
            Rt_MsgActive      => Rt_MsgActive,
            Cfg_RtEn          => Cfg_RtEn,
            Cfg_LogErrors     => Cfg_LogErrors,
            Cfg_BcProfile     => Cfg_BcProfile,
            Cfg_BcTimeSync    => Cfg_BcTimeSync,
            Cfg_BcTickSrc     => Cfg_BcTickSrc,
            Cfg_BcFrames      => Cfg_BcFrames,
            Cfg_BcFrameTime   => Cfg_BcFrameTime,
            Cfg_BcTickTimeout => Cfg_BcTickTimeout,
            Cfg_BcTsDelay     => Cfg_BcTsDelay,
            Cfg_BcLatchTime   => Cfg_BcLatchTime,
            Cfg_BcTimeout     => Cfg_BcTimeout,
            Cfg_BcGap         => Cfg_BcGap,
            Cfg_BcFrameTable  => Cfg_BcFrameTable,
            Cfg_BcStatusTable => Cfg_BcStatusTable,
            Cfg_BcRtBus       => Cfg_BcRtBus,
            Cfg_BcFrameRsvd   => Cfg_BcFrameRsvd,
            Cmd_BcStart       => Cmd_BcStart,
            Cmd_BcStop        => Cmd_BcStop,
            Cmd_BcTick        => Cmd_BcTick,
            Cmd_BcFsClr       => Cmd_BcFsClr,
            Stat_BcActive     => Stat_BcActive,
            Stat_BcState      => Stat_BcState,
            Stat_BcFrameNum   => Stat_BcFrameNum,
            Stat_BcFrameCount => Stat_BcFrameCount,
            Ev_BcFrame        => Ev_BcFrame,
            Ev_BcBusy         => Ev_BcBusy,
            Ev_BcNotSent      => Ev_BcNotSent,
            Ev_BcLate         => Ev_BcLate,
            Ev_BcTickMissing  => Ev_BcTickMissing,
            Ev_BcTickEarly    => Ev_BcTickEarly,
            Ev_BcListEnd      => Ev_BcListEnd,
            Ev_BcStopped      => Ev_BcStopped,
            Ev_BcStartRefused => Ev_BcStartRefused,
            Ev_BcRoleErr      => Ev_BcRoleErr
        );

end architecture;
