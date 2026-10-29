---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Bus interface of Open1553 (CD-1 to CD-6): transceiver interface with the input synchronisers, the
-- Manchester II encoder, one decoder per bus, the fail-safe timers, the transmission monitor and the
-- bus selector of the dual standby redundant bus (MIL-STD-1553B 4.3.3, 4.4.1, 4.6.3).
--
-- Documentation: hdl/o1553_codec/docs/architecture.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library olo;

library work;
    use work.o1553_codec_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_codec is
    generic (
        ClkFreq_g    : real;
        SyncStages_g : positive range 2 to 4 := 2
    );
    port (
        Clk           : in    std_logic;
        Rst           : in    std_logic;
        -- Transceivers (index 0 bus A, 1 bus B)
        Bus_TxP       : out   std_logic_vector(1 downto 0);
        Bus_TxN       : out   std_logic_vector(1 downto 0);
        Bus_TxInh     : out   std_logic_vector(1 downto 0);
        Bus_RxEn      : out   std_logic_vector(1 downto 0);
        Bus_RxP       : in    std_logic_vector(1 downto 0);
        Bus_RxN       : in    std_logic_vector(1 downto 0);
        -- Configuration
        Cfg_BusEn     : in    std_logic_vector(1 downto 0);
        Cfg_MonEn     : in    std_logic;
        -- Transmit word stream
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
        -- Word events per bus
        Rx_Valid      : out   std_logic_vector(1 downto 0);
        Rx_Sync       : out   std_logic_vector(1 downto 0);
        Rx_Data       : out   std_logic_vector(31 downto 0);
        Rx_Error      : out   std_logic_vector(5 downto 0);
        Rx_Contig     : out   std_logic_vector(1 downto 0);
        Rx_Gap        : out   std_logic_vector(31 downto 0);
        Rx_Own        : out   std_logic_vector(1 downto 0);
        -- Line activity per bus
        Rx_Active     : out   std_logic_vector(1 downto 0);
        -- Line activity without a word per bus: event and its cycles, bus b in bits 16b+15 to 16b (CD-DE-14)
        Rx_NoWord     : out   std_logic_vector(1 downto 0);
        Rx_NoWordLen  : out   std_logic_vector(31 downto 0);
        -- Transmitter shutdown and fail-safe release
        Sd_Set        : in    std_logic_vector(1 downto 0);
        Sd_Clr        : in    std_logic_vector(1 downto 0);
        Fs_Clr        : in    std_logic_vector(1 downto 0);
        -- Status
        Stat_TxEn     : out   std_logic_vector(1 downto 0);
        Stat_Shutdown : out   std_logic_vector(1 downto 0);
        Stat_FailSafe : out   std_logic_vector(1 downto 0);
        Mon_Error     : out   std_logic_vector(1 downto 0)
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_codec is

    -- Elaboration check of the clock frequency (CD-CF-01)
    constant ClkOk_c : boolean := checkClkFreq(ClkFreq_g);

    signal RxAsync      : std_logic_vector(3 downto 0);
    signal RxSync       : std_logic_vector(3 downto 0);
    signal Line         : std_logic_vector(3 downto 0);
    signal RxEn         : std_logic_vector(1 downto 0) := "00";
    signal Enc_Active   : std_logic;
    signal Enc_Sym      : std_logic;
    signal Enc_Bus      : std_logic;
    signal Enc_TxOff    : std_logic;
    signal Word_Done    : std_logic;
    signal Word_Sync    : std_logic;
    signal Word_Data    : std_logic_vector(15 downto 0);
    signal Word_Bus     : std_logic;
    signal Word_Off     : std_logic;
    signal Sel_TxP      : std_logic_vector(1 downto 0);
    signal Sel_TxN      : std_logic_vector(1 downto 0);
    signal Sel_TxInh    : std_logic_vector(1 downto 0);
    signal Sel_TxActive : std_logic_vector(1 downto 0);
    signal FailSafe     : std_logic_vector(1 downto 0);
    signal Rx_ValidI    : std_logic_vector(1 downto 0);
    signal Rx_SyncI     : std_logic_vector(1 downto 0);
    signal Rx_DataI     : std_logic_vector(31 downto 0);
    signal Rx_ErrorI    : std_logic_vector(5 downto 0);
    signal Rx_OwnI      : std_logic_vector(1 downto 0);

begin

    -----------------------------------------------------------------------------------------------
    -- CD-1 Transceiver interface
    -----------------------------------------------------------------------------------------------
    RxAsync <= Bus_RxP(1) & Bus_RxN(1) & Bus_RxP(0) & Bus_RxN(0);

    i_sync : entity olo.olo_intf_sync
        generic map (
            Width_g      => 4,
            RstLevel_g   => '0',
            SyncStages_g => SyncStages_g,
            SyncTmr_g    => true
        )
        port map (
            Clk       => Clk,
            Rst       => Rst,
            DataAsync => RxAsync,
            DataSync  => RxSync
        );

    p_rxen : process (Clk) is
    begin
        if rising_edge(Clk) then
            RxEn <= Cfg_BusEn;
            if Rst = '1' then
                RxEn <= "00";
            end if;
        end if;
    end process;

    Bus_RxEn <= RxEn;

    -- Line state per bus: (RxP, RxN); both '1' is treated as zero (architecture section 3)
    p_line : process (all) is
    begin

        for b in 0 to 1 loop
            if RxSync(2 * b + 1 downto 2 * b) = "11" then
                Line(2 * b + 1 downto 2 * b) <= LineZero_c;
            else
                Line(2 * b + 1 downto 2 * b) <= RxSync(2 * b + 1 downto 2 * b);
            end if;
        end loop;

    end process;

    -----------------------------------------------------------------------------------------------
    -- CD-2 Encoder
    -----------------------------------------------------------------------------------------------
    i_encoder : entity work.o1553_codec_encoder
        generic map (
            ClkFreq_g => ClkFreq_g
        )
        port map (
            Clk           => Clk,
            Rst           => Rst,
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
            Enc_Active    => Enc_Active,
            Enc_Sym       => Enc_Sym,
            Enc_Bus       => Enc_Bus,
            Enc_TxOff     => Enc_TxOff,
            Word_Done     => Word_Done,
            Word_Sync     => Word_Sync,
            Word_Data     => Word_Data,
            Word_Bus      => Word_Bus,
            Word_Off      => Word_Off
        );

    -----------------------------------------------------------------------------------------------
    -- CD-6 Bus selector
    -----------------------------------------------------------------------------------------------
    i_selector : entity work.o1553_codec_bus_selector
        port map (
            Clk           => Clk,
            Rst           => Rst,
            Enc_Active    => Enc_Active,
            Enc_Sym       => Enc_Sym,
            Enc_Bus       => Enc_Bus,
            Enc_TxOff     => Enc_TxOff,
            Cfg_BusEn     => Cfg_BusEn,
            Sd_Set        => Sd_Set,
            Sd_Clr        => Sd_Clr,
            FailSafe      => FailSafe,
            Sel_TxP       => Sel_TxP,
            Sel_TxN       => Sel_TxN,
            Sel_TxInh     => Sel_TxInh,
            Sel_TxActive  => Sel_TxActive,
            Stat_TxEn     => Stat_TxEn,
            Stat_Shutdown => Stat_Shutdown
        );

    -----------------------------------------------------------------------------------------------
    -- CD-4 Fail-safe timers and output registers, CD-3 decoders (one per bus)
    -----------------------------------------------------------------------------------------------
    g_bus : for b in 0 to 1 generate

        i_fail_safe : entity work.o1553_codec_fail_safe
            generic map (
                ClkFreq_g => ClkFreq_g
            )
            port map (
                Clk       => Clk,
                Rst       => Rst,
                In_TxP    => Sel_TxP(b),
                In_TxN    => Sel_TxN(b),
                In_TxInh  => Sel_TxInh(b),
                Fs_Clr    => Fs_Clr(b),
                Bus_TxP   => Bus_TxP(b),
                Bus_TxN   => Bus_TxN(b),
                Bus_TxInh => Bus_TxInh(b),
                FailSafe  => FailSafe(b)
            );

        i_decoder : entity work.o1553_codec_decoder
            generic map (
                ClkFreq_g    => ClkFreq_g,
                SyncStages_g => SyncStages_g
            )
            port map (
                Clk          => Clk,
                Rst          => Rst,
                Enable       => RxEn(b),
                Line         => Line(2 * b + 1 downto 2 * b),
                TxActive     => Sel_TxActive(b),
                Rx_Valid     => Rx_ValidI(b),
                Rx_Sync      => Rx_SyncI(b),
                Rx_Data      => Rx_DataI(16 * b + 15 downto 16 * b),
                Rx_Error     => Rx_ErrorI(3 * b + 2 downto 3 * b),
                Rx_Contig    => Rx_Contig(b),
                Rx_Gap       => Rx_Gap(16 * b + 15 downto 16 * b),
                Rx_Own       => Rx_OwnI(b),
                Rx_Active    => Rx_Active(b),
                Rx_NoWord    => Rx_NoWord(b),
                Rx_NoWordLen => Rx_NoWordLen(16 * b + 15 downto 16 * b)
            );

    end generate;

    Stat_FailSafe <= FailSafe;
    Rx_Valid      <= Rx_ValidI;
    Rx_Sync       <= Rx_SyncI;
    Rx_Data       <= Rx_DataI;
    Rx_Error      <= Rx_ErrorI;
    Rx_Own        <= Rx_OwnI;

    -----------------------------------------------------------------------------------------------
    -- CD-5 Transmission monitor
    -----------------------------------------------------------------------------------------------
    i_monitor : entity work.o1553_codec_monitor
        generic map (
            ClkFreq_g => ClkFreq_g
        )
        port map (
            Clk       => Clk,
            Rst       => Rst,
            Cfg_MonEn => Cfg_MonEn,
            Word_Done => Word_Done,
            Word_Sync => Word_Sync,
            Word_Data => Word_Data,
            Word_Bus  => Word_Bus,
            Word_Off  => Word_Off,
            Rx_Valid  => Rx_ValidI,
            Rx_Sync   => Rx_SyncI,
            Rx_Data   => Rx_DataI,
            Rx_Error  => Rx_ErrorI,
            Rx_Own    => Rx_OwnI,
            Mon_Error => Mon_Error
        );

end architecture;
