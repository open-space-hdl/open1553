---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Top level of the synthesis check (lint/synth_check.py): o1553_bm with the clock frequency as an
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
entity o1553_bm_synth is
    generic (
        ClkFreqHz_g  : positive := 100_000_000;
        SyncStages_g : positive := 2;
        MemLatency_g : positive := 3
    );
    port (
        Clk              : in    std_logic;
        Rst              : in    std_logic;
        -- Codec
        Rx_Valid         : in    std_logic_vector(1 downto 0);
        Rx_Sync          : in    std_logic_vector(1 downto 0);
        Rx_Data          : in    std_logic_vector(31 downto 0);
        Rx_Error         : in    std_logic_vector(5 downto 0);
        Rx_Contig        : in    std_logic_vector(1 downto 0);
        Rx_Gap           : in    std_logic_vector(31 downto 0);
        Rx_Own           : in    std_logic_vector(1 downto 0);
        Rx_NoWord        : in    std_logic_vector(1 downto 0);
        Rx_NoWordLen     : in    std_logic_vector(31 downto 0);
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
        -- Time base and the BC
        Time_Tag         : in    std_logic_vector(31 downto 0);
        Stat_BcActive    : in    std_logic;
        -- Configuration (architecture section 3.1)
        Cfg_BmEn         : in    std_logic;
        Cfg_BmFilter     : in    std_logic;
        Cfg_BmOutside    : in    std_logic;
        Cfg_BmActivity   : in    std_logic;
        Cfg_BmTimeout    : in    std_logic_vector(15 downto 0);
        Cfg_BmRingBase   : in    std_logic_vector(12 downto 0);
        Cfg_BmRingSize   : in    std_logic_vector(13 downto 0);
        Cfg_BmFilterBase : in    std_logic_vector(12 downto 0);
        Cfg_BmRdIdx      : in    std_logic_vector(12 downto 0);
        Cfg_BmIrqLevel   : in    std_logic_vector(12 downto 0);
        Cmd_BmLostClr    : in    std_logic;
        -- State and events (architecture section 3.2)
        Stat_BmActive    : out   std_logic;
        Stat_BmWrIdx     : out   std_logic_vector(12 downto 0);
        Stat_BmLost      : out   std_logic_vector(15 downto 0);
        Stat_BmSeq       : out   std_logic_vector(15 downto 0);
        Ev_BmRecord      : out   std_logic;
        Ev_BmOverflow    : out   std_logic;
        Ev_BmLevel       : out   std_logic;
        -- Error injection
        ErrInj_BitFlip   : in    std_logic_vector(43 downto 0);
        ErrInj_Valid     : in    std_logic_vector(1 downto 0)
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture struct of o1553_bm_synth is

begin

    i_bm : entity open1553.o1553_bm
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
            Rx_NoWord        => Rx_NoWord,
            Rx_NoWordLen     => Rx_NoWordLen,
            Mem_Req_Valid    => Mem_Req_Valid,
            Mem_Req_Ready    => Mem_Req_Ready,
            Mem_Req_Addr     => Mem_Req_Addr,
            Mem_Req_Write    => Mem_Req_Write,
            Mem_Req_WrData   => Mem_Req_WrData,
            Mem_Rsp_Valid    => Mem_Rsp_Valid,
            Mem_Rsp_Data     => Mem_Rsp_Data,
            Mem_Rsp_Ded      => Mem_Rsp_Ded,
            Mem_InitDone     => Mem_InitDone,
            Time_Tag         => Time_Tag,
            Stat_BcActive    => Stat_BcActive,
            Cfg_BmEn         => Cfg_BmEn,
            Cfg_BmFilter     => Cfg_BmFilter,
            Cfg_BmOutside    => Cfg_BmOutside,
            Cfg_BmActivity   => Cfg_BmActivity,
            Cfg_BmTimeout    => Cfg_BmTimeout,
            Cfg_BmRingBase   => Cfg_BmRingBase,
            Cfg_BmRingSize   => Cfg_BmRingSize,
            Cfg_BmFilterBase => Cfg_BmFilterBase,
            Cfg_BmRdIdx      => Cfg_BmRdIdx,
            Cfg_BmIrqLevel   => Cfg_BmIrqLevel,
            Cmd_BmLostClr    => Cmd_BmLostClr,
            Stat_BmActive    => Stat_BmActive,
            Stat_BmWrIdx     => Stat_BmWrIdx,
            Stat_BmLost      => Stat_BmLost,
            Stat_BmSeq       => Stat_BmSeq,
            Ev_BmRecord      => Ev_BmRecord,
            Ev_BmOverflow    => Ev_BmOverflow,
            Ev_BmLevel       => Ev_BmLevel,
            ErrInj_BitFlip   => ErrInj_BitFlip,
            ErrInj_Valid     => ErrInj_Valid
        );

end architecture;
