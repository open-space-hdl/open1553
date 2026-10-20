---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Top level of the synthesis check (lint/synth_check.py): o1553_codec with the clock frequency as an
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
entity o1553_codec_synth is
    generic (
        ClkFreqHz_g  : positive := 100_000_000;
        SyncStages_g : positive := 2
    );
    port (
        Clk           : in    std_logic;
        Rst           : in    std_logic;
        Bus_TxP       : out   std_logic_vector(1 downto 0);
        Bus_TxN       : out   std_logic_vector(1 downto 0);
        Bus_TxInh     : out   std_logic_vector(1 downto 0);
        Bus_RxEn      : out   std_logic_vector(1 downto 0);
        Bus_RxP       : in    std_logic_vector(1 downto 0);
        Bus_RxN       : in    std_logic_vector(1 downto 0);
        Cfg_BusEn     : in    std_logic_vector(1 downto 0);
        Cfg_MonEn     : in    std_logic;
        Tx_Valid      : in    std_logic;
        Tx_Ready      : out   std_logic;
        Tx_Sync       : in    std_logic;
        Tx_Data       : in    std_logic_vector(15 downto 0);
        Tx_Last       : in    std_logic;
        Tx_Bus        : in    std_logic;
        Tx_Abort      : in    std_logic;
        Tx_Busy       : out   std_logic;
        Tx_Done       : out   std_logic;
        Tx_Result     : out   std_logic_vector(1 downto 0);
        Tx_Suppressed : out   std_logic;
        Rx_Valid      : out   std_logic_vector(1 downto 0);
        Rx_Sync       : out   std_logic_vector(1 downto 0);
        Rx_Data       : out   std_logic_vector(31 downto 0);
        Rx_Error      : out   std_logic_vector(5 downto 0);
        Rx_Contig     : out   std_logic_vector(1 downto 0);
        Rx_Gap        : out   std_logic_vector(31 downto 0);
        Rx_Own        : out   std_logic_vector(1 downto 0);
        Rx_Active     : out   std_logic_vector(1 downto 0);
        Sd_Set        : in    std_logic_vector(1 downto 0);
        Sd_Clr        : in    std_logic_vector(1 downto 0);
        Fs_Clr        : in    std_logic_vector(1 downto 0);
        Stat_TxEn     : out   std_logic_vector(1 downto 0);
        Stat_Shutdown : out   std_logic_vector(1 downto 0);
        Stat_FailSafe : out   std_logic_vector(1 downto 0);
        Mon_Error     : out   std_logic_vector(1 downto 0)
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture struct of o1553_codec_synth is

begin

    i_codec : entity open1553.o1553_codec
        generic map (
            ClkFreq_g    => real(ClkFreqHz_g),
            SyncStages_g => SyncStages_g
        )
        port map (
            Clk           => Clk,
            Rst           => Rst,
            Bus_TxP       => Bus_TxP,
            Bus_TxN       => Bus_TxN,
            Bus_TxInh     => Bus_TxInh,
            Bus_RxEn      => Bus_RxEn,
            Bus_RxP       => Bus_RxP,
            Bus_RxN       => Bus_RxN,
            Cfg_BusEn     => Cfg_BusEn,
            Cfg_MonEn     => Cfg_MonEn,
            Tx_Valid      => Tx_Valid,
            Tx_Ready      => Tx_Ready,
            Tx_Sync       => Tx_Sync,
            Tx_Data       => Tx_Data,
            Tx_Last       => Tx_Last,
            Tx_Bus        => Tx_Bus,
            Tx_Abort      => Tx_Abort,
            Tx_Busy       => Tx_Busy,
            Tx_Done       => Tx_Done,
            Tx_Result     => Tx_Result,
            Tx_Suppressed => Tx_Suppressed,
            Rx_Valid      => Rx_Valid,
            Rx_Sync       => Rx_Sync,
            Rx_Data       => Rx_Data,
            Rx_Error      => Rx_Error,
            Rx_Contig     => Rx_Contig,
            Rx_Gap        => Rx_Gap,
            Rx_Own        => Rx_Own,
            Rx_Active     => Rx_Active,
            Sd_Set        => Sd_Set,
            Sd_Clr        => Sd_Clr,
            Fs_Clr        => Fs_Clr,
            Stat_TxEn     => Stat_TxEn,
            Stat_Shutdown => Stat_Shutdown,
            Stat_FailSafe => Stat_FailSafe,
            Mon_Error     => Mon_Error
        );

end architecture;
