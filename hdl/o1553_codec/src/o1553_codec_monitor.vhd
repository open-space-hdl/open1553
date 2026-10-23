---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Transmission monitor of the Open1553 bus interface (CD-5): compares every word sent on a bus with
-- the own word decoded on that bus and reports a loopback error for a different, invalid or missing
-- own word (built-in test).
--
-- Documentation: hdl/o1553_codec/docs/architecture.md (section 8)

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
entity o1553_codec_monitor is
    generic (
        ClkFreq_g : real
    );
    port (
        Clk       : in    std_logic;
        Rst       : in    std_logic;
        Cfg_MonEn : in    std_logic;
        -- Word sent by the encoder
        Word_Done : in    std_logic;
        Word_Sync : in    std_logic;
        Word_Data : in    std_logic_vector(15 downto 0);
        Word_Bus  : in    std_logic;
        Word_Off  : in    std_logic;
        -- Words decoded on both buses
        Rx_Valid  : in    std_logic_vector(1 downto 0);
        Rx_Sync   : in    std_logic_vector(1 downto 0);
        Rx_Data   : in    std_logic_vector(31 downto 0);
        Rx_Error  : in    std_logic_vector(5 downto 0);
        Rx_Own    : in    std_logic_vector(1 downto 0);
        -- Loopback error per bus
        Mon_Error : out   std_logic_vector(1 downto 0)
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_codec_monitor is

    -- Deadline of the own word after the end of the word sent: 4 us
    constant Deadline_c : positive := 8 * halfBitCycles(ClkFreq_g);

    type TwoProcess_r is record
        Pending : std_logic;
        Sync    : std_logic;
        Data    : std_logic_vector(15 downto 0);
        BusIdx  : natural range 0 to 1;
        Timer   : natural range 0 to Deadline_c;
        Err     : std_logic_vector(1 downto 0);
    end record;

    signal r, r_next : TwoProcess_r;

begin

    p_comb : process (all) is
        variable v   : TwoProcess_r;
        variable B_v : natural range 0 to 1;
    begin
        v     := r;
        v.Err := "00";
        B_v   := r.BusIdx;

        if r.Pending = '1' then
            if Rx_Valid(B_v) = '1' and Rx_Own(B_v) = '1' then
                -- Own word of the expected bus: match or loopback error
                if Rx_Error(3 * B_v + 2 downto 3 * B_v) /= RxErrNone_c or Rx_Sync(B_v) /= r.Sync or
                   Rx_Data(16 * B_v + 15 downto 16 * B_v) /= r.Data then
                    v.Err(B_v) := '1';
                end if;
                v.Pending := '0';
            elsif r.Timer = 0 then
                -- No own word within the deadline
                v.Err(B_v) := '1';
                v.Pending  := '0';
            else
                v.Timer := r.Timer - 1;
            end if;
        end if;

        -- Word sent with enabled outputs: expected own word. The expectation of the word before has always
        -- ended: its timer register holds less than 8 us of cycles, also after an upset, and a word lasts 20 us
        if Word_Done = '1' and Word_Off = '0' then
            v.Pending := '1';
            v.Sync    := Word_Sync;
            v.Data    := Word_Data;
            v.BusIdx  := 1 when Word_Bus = '1' else 0;
            v.Timer   := Deadline_c;
        end if;

        -- Monitor disabled (CD-MO-02)
        if Cfg_MonEn = '0' then
            v.Pending := '0';
            v.Err     := "00";
        end if;

        r_next <= v;
    end process;

    Mon_Error <= r.Err;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.Pending <= '0';
                r.BusIdx  <= 0;
                r.Timer   <= 0;
                r.Err     <= "00";
            end if;
        end if;
    end process;

end architecture;
