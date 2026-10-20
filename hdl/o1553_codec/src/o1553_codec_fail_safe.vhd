---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Fail-safe timer and output registers of one bus of the Open1553 bus interface (CD-4): measures how
-- long the registered transmitter inhibit is low and forces the transmitter off after 700 us, until a
-- valid command on the bus or the reset (MIL-STD-1553B 4.4.1.3).
--
-- Documentation: hdl/o1553_codec/docs/architecture.md (section 6)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_codec_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_codec_fail_safe is
    generic (
        ClkFreq_g : real
    );
    port (
        Clk       : in    std_logic;
        Rst       : in    std_logic;
        -- Transmit signals of the bus selector
        In_TxP    : in    std_logic;
        In_TxN    : in    std_logic;
        In_TxInh  : in    std_logic;
        -- Valid command on this bus: release the fail-safe state
        Fs_Clr    : in    std_logic;
        -- Registered outputs to the transceiver
        Bus_TxP   : out   std_logic;
        Bus_TxN   : out   std_logic;
        Bus_TxInh : out   std_logic;
        -- Fail-safe state
        FailSafe  : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_codec_fail_safe is

    constant Limit_c : positive := failSafeCycles(ClkFreq_g);
    -- Inhibit time that ends a transmission for the timer: 2 us (4 half bits). The transmissions of one
    -- terminal are at least 4 us apart; transmissions with a shorter pause count as one
    constant Pause_c : positive := 4 * halfBitCycles(ClkFreq_g);

    type TwoProcess_r is record
        TxP   : std_logic;
        TxN   : std_logic;
        TxInh : std_logic;
        Cnt   : natural range 0 to Limit_c;
        Inh   : natural range 0 to Pause_c;
        Fs    : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;

begin

    p_comb : process (all) is
        variable v : TwoProcess_r;
    begin
        v := r;

        -- Time for which the transmitter is enabled at the outputs (MIL 4.4.1.3), restarted only after an
        -- inhibit of at least Pause_c cycles
        if r.TxInh = '0' then
            v.Inh := 0;
            if r.Cnt = Limit_c then
                v.Fs := '1';
            else
                v.Cnt := r.Cnt + 1;
            end if;
        elsif r.Inh = Pause_c then
            v.Cnt := 0;
        else
            v.Inh := r.Inh + 1;
        end if;
        if Fs_Clr = '1' then
            v.Fs := '0';
        end if;

        -- Output registers: forced off while the fail-safe state is set
        if v.Fs = '1' then
            v.TxP   := '0';
            v.TxN   := '0';
            v.TxInh := '1';
        else
            v.TxP   := In_TxP;
            v.TxN   := In_TxN;
            v.TxInh := In_TxInh;
        end if;

        r_next <= v;
    end process;

    Bus_TxP   <= r.TxP;
    Bus_TxN   <= r.TxN;
    Bus_TxInh <= r.TxInh;
    FailSafe  <= r.Fs;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.TxP   <= '0';
                r.TxN   <= '0';
                r.TxInh <= '1';
                r.Cnt   <= 0;
                r.Inh   <= Pause_c;
                r.Fs    <= '0';
            end if;
        end if;
    end process;

end architecture;
