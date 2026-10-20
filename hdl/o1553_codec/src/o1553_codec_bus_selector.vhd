---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Bus selector of the Open1553 bus interface (CD-6): routes the symbols of the encoder to the bus of
-- the transmission, keeps the other bus idle and gates the transmitter of each bus with its enable
-- (host enable, transmitter shutdown, fail-safe state) for the dual standby redundant bus
-- (MIL-STD-1553B 4.6.3, 4.3.3.5.1.7.5, 4.3.3.5.1.7.6).
--
-- Documentation: hdl/o1553_codec/docs/architecture.md (section 5)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_codec_bus_selector is
    port (
        Clk           : in    std_logic;
        Rst           : in    std_logic;
        -- Symbols of the encoder
        Enc_Active    : in    std_logic;
        Enc_Sym       : in    std_logic;
        Enc_Bus       : in    std_logic;
        Enc_TxOff     : out   std_logic;
        -- Control
        Cfg_BusEn     : in    std_logic_vector(1 downto 0);
        Sd_Set        : in    std_logic_vector(1 downto 0);
        Sd_Clr        : in    std_logic_vector(1 downto 0);
        FailSafe      : in    std_logic_vector(1 downto 0);
        -- Transmit signals to the fail-safe timers and output registers
        Sel_TxP       : out   std_logic_vector(1 downto 0);
        Sel_TxN       : out   std_logic_vector(1 downto 0);
        Sel_TxInh     : out   std_logic_vector(1 downto 0);
        -- Bus driven by the encoder (own-transmission window of the decoders)
        Sel_TxActive  : out   std_logic_vector(1 downto 0);
        -- Status
        Stat_TxEn     : out   std_logic_vector(1 downto 0);
        Stat_Shutdown : out   std_logic_vector(1 downto 0)
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_codec_bus_selector is

    signal Shutdown : std_logic_vector(1 downto 0);
    signal TxEn     : std_logic_vector(1 downto 0);
    signal Sel      : natural range 0 to 1;
    -- The outputs of the current transmission went idle: they stay idle until it ends (CD-BS-02)
    signal Cut      : std_logic;

begin

    TxEn <= Cfg_BusEn and not Shutdown and not FailSafe;
    Sel  <= 1 when Enc_Bus = '1' else 0;

    -- Transmitter shutdown and its override (CD-BS-03), latch of a cut transmission
    p_shutdown : process (Clk) is
    begin
        if rising_edge(Clk) then

            for b in 0 to 1 loop
                if Sd_Set(b) = '1' then
                    Shutdown(b) <= '1';
                elsif Sd_Clr(b) = '1' then
                    Shutdown(b) <= '0';
                end if;
            end loop;

            Cut <= Enc_Active and (Cut or not TxEn(Sel));

            if Rst = '1' then
                Shutdown <= "00";
                Cut      <= '0';
            end if;
        end if;
    end process;

    -- Routing and gating (CD-BS-01, CD-BS-02)
    p_route : process (all) is
    begin
        Sel_TxP      <= "00";
        Sel_TxN      <= "00";
        Sel_TxInh    <= "11";
        Sel_TxActive <= "00";
        Enc_TxOff    <= '0';
        if Enc_Active = '1' then
            if TxEn(Sel) = '1' and Cut = '0' then
                Sel_TxP(Sel)      <= Enc_Sym;
                Sel_TxN(Sel)      <= not Enc_Sym;
                Sel_TxInh(Sel)    <= '0';
                Sel_TxActive(Sel) <= '1';
            else
                Enc_TxOff <= '1';
            end if;
        end if;
    end process;

    Stat_TxEn <= TxEn;

    Stat_Shutdown <= Shutdown;

end architecture;
