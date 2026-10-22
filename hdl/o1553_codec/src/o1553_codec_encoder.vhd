---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Encoder of the Open1553 bus interface (CD-2): turns the words of a transmission into half-bit
-- symbols of the Manchester II bi-phase code at 1 Mb/s, with the command/status or data sync, the
-- data bits most significant bit first and odd parity, contiguous words (MIL-STD-1553B 4.3.2,
-- 4.3.3.1 to 4.3.3.5, 4.3.3.6).
--
-- Documentation: hdl/o1553_codec/docs/architecture.md (section 4)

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
entity o1553_codec_encoder is
    generic (
        ClkFreq_g : real
    );
    port (
        Clk           : in    std_logic;
        Rst           : in    std_logic;
        -- Word stream
        Tx_Valid      : in    std_logic;
        Tx_Ready      : out   std_logic;
        Tx_Sync       : in    std_logic;
        Tx_Data       : in    std_logic_vector(15 downto 0);
        Tx_Last       : in    std_logic;
        Tx_Bus        : in    std_logic;
        Tx_Abort      : in    std_logic;
        -- Transmission state and result
        Tx_Busy       : out   std_logic;
        Tx_Done       : out   std_logic;
        Tx_Result     : out   std_logic_vector(1 downto 0);
        Tx_Suppressed : out   std_logic;
        -- Symbols to the bus selector
        Enc_Active    : out   std_logic;
        Enc_Sym       : out   std_logic;
        Enc_Bus       : out   std_logic;
        Enc_TxOff     : in    std_logic;
        -- Completed word to the transmission monitor
        Word_Done     : out   std_logic;
        Word_Sync     : out   std_logic;
        Word_Data     : out   std_logic_vector(15 downto 0);
        Word_Bus      : out   std_logic;
        Word_Off      : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_codec_encoder is

    constant H_c : positive := halfBitCycles(ClkFreq_g);

    type State_t is (Idle_s, Send_s);

    type TwoProcess_r is record
        State      : State_t;
        Cnt        : natural range 0 to H_c - 1;
        Half       : natural range 0 to 39;
        Sync       : std_logic;
        Data       : std_logic_vector(15 downto 0);
        Bits       : std_logic_vector(16 downto 0);
        Last       : std_logic;
        TxBus      : std_logic;
        NxtValid   : std_logic;
        NxtSync    : std_logic;
        NxtData    : std_logic_vector(15 downto 0);
        NxtLast    : std_logic;
        Underrun   : std_logic;
        Suppressed : std_logic;
        WordOff    : std_logic;
        Done       : std_logic;
        Result     : std_logic_vector(1 downto 0);
        WDone      : std_logic;
        WSync      : std_logic;
        WData      : std_logic_vector(15 downto 0);
        WBus       : std_logic;
        WOff       : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;

begin

    p_comb : process (all) is
        variable v     : TwoProcess_r;
        variable Rdy_v : std_logic;
    begin
        v       := r;
        v.Done  := '0';
        v.WDone := '0';
        Rdy_v   := '0';

        case r.State is

            when Idle_s =>
                Rdy_v := '1';
                if Tx_Valid = '1' then
                    -- First word: half bit 0 starts in the next cycle (CD-EN-06)
                    v.State      := Send_s;
                    v.Cnt        := 0;
                    v.Half       := 0;
                    v.Sync       := Tx_Sync;
                    v.Data       := Tx_Data;
                    v.Bits       := Tx_Data & oddParity(Tx_Data);
                    v.Last       := Tx_Last;
                    v.TxBus      := Tx_Bus;
                    v.NxtValid   := '0';
                    v.Underrun   := '0';
                    v.Suppressed := '0';
                    v.WordOff    := '0';
                end if;

            when Send_s =>
                -- Outputs of the bus were idle in this cycle (transmitter disabled, CD-BS-02)
                if Enc_TxOff = '1' then
                    v.Suppressed := '1';
                    v.WordOff    := '1';
                end if;
                -- Further word in the first cycle of the parity bit (CD-EN-06, CD-EN-07)
                if r.Half = 38 and r.Cnt = 0 and r.Last = '0' then
                    Rdy_v := '1';
                    if Tx_Valid = '1' then
                        v.NxtValid := '1';
                        v.NxtSync  := Tx_Sync;
                        v.NxtData  := Tx_Data;
                        v.NxtLast  := Tx_Last;
                    else
                        v.Underrun := '1';
                    end if;
                end if;
                if r.Cnt = H_c - 1 then
                    v.Cnt := 0;
                    if r.Half mod 2 = 1 and r.Half >= 7 then
                        -- Next data bit after the second half of a bit
                        v.Bits := r.Bits(15 downto 0) & '0';
                    end if;
                    if r.Half = 39 then
                        -- Word complete: to the transmission monitor
                        v.WDone := '1';
                        v.WSync := r.Sync;
                        v.WData := r.Data;
                        v.WBus  := r.TxBus;
                        v.WOff  := v.WordOff;
                        if r.NxtValid = '1' then
                            -- Contiguous next word (CD-EN-05)
                            v.Half     := 0;
                            v.Sync     := r.NxtSync;
                            v.Data     := r.NxtData;
                            v.Bits     := r.NxtData & oddParity(r.NxtData);
                            v.Last     := r.NxtLast;
                            v.NxtValid := '0';
                            v.WordOff  := '0';
                        else
                            v.State := Idle_s;
                            v.Done  := '1';
                            if r.Underrun = '1' then
                                v.Result := TxResultUnderrun_c;
                            else
                                v.Result := TxResultComplete_c;
                            end if;
                        end if;
                    else
                        v.Half := r.Half + 1;
                    end if;
                else
                    v.Cnt := r.Cnt + 1;
                end if;
                -- Abort (CD-EN-08): idle in the next cycle, an accepted word is discarded
                if Tx_Abort = '1' then
                    v.State    := Idle_s;
                    v.NxtValid := '0';
                    v.Done     := '1';
                    v.WDone    := '0';
                    v.Result   := TxResultAborted_c;
                    Rdy_v      := '0';
                end if;

            -- coverage off
            when others =>
                v.State := Idle_s;
            -- coverage on

        end case;

        Tx_Ready <= Rdy_v;
        r_next   <= v;
    end process;

    -- Symbol of the current half bit (architecture section 4.1)
    p_sym : process (all) is
    begin
        if r.Half < 3 then
            Enc_Sym <= r.Sync;
        elsif r.Half < 6 then
            Enc_Sym <= not r.Sync;
        elsif r.Half mod 2 = 0 then
            Enc_Sym <= r.Bits(16);
        else
            Enc_Sym <= not r.Bits(16);
        end if;
    end process;

    Enc_Active <= '1' when r.State = Send_s else '0';
    Enc_Bus    <= r.TxBus;
    Tx_Busy    <= '1' when r.State = Send_s else '0';
    Tx_Done    <= r.Done;
    Tx_Result  <= r.Result;
    -- Suppression as a level (CD-IF-03): during a transmission the outputs of its bus idle in a cycle so far, this
    -- cycle included; with Tx_Done the same for the whole transmission; '1' otherwise (no transmission on the bus)
    Tx_Suppressed <= r.Suppressed or Enc_TxOff when r.State = Send_s else
                     r.Suppressed when r.Done = '1' else
                     '1';
    Word_Done     <= r.WDone;
    Word_Sync     <= r.WSync;
    Word_Data     <= r.WData;
    Word_Bus      <= r.WBus;
    Word_Off      <= r.WOff;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.State      <= Idle_s;
                r.Cnt        <= 0;
                r.Half       <= 0;
                r.NxtValid   <= '0';
                r.Underrun   <= '0';
                r.Done       <= '0';
                r.Result     <= TxResultComplete_c;
                r.WDone      <= '0';
                r.Sync       <= '0';
                r.Bits       <= (others => '0');
                r.TxBus      <= '0';
                r.Last       <= '0';
                r.Suppressed <= '0';
                r.WordOff    <= '0';
                r.WSync      <= '0';
                r.WBus       <= '0';
                r.WOff       <= '0';
            end if;
        end if;
    end process;

end architecture;
