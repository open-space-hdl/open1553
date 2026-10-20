---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Mode code handler of the Open1553 remote terminal (RT-3): executes a mode code when the sequencer
-- releases it: transmitter shutdown and override of the other bus, selected shutdown, terminal flag
-- inhibit, reset of the remote terminal, frame number and the indications of the synchronisation, reset
-- and self test mode codes (MIL-STD-1553B 4.3.3.5.1.7).
--
-- Documentation: hdl/o1553_rt/docs/architecture.md (section 7)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_rt_mode is
    port (
        Clk            : in    std_logic;
        Rst            : in    std_logic;
        -- Released legal mode code with its data word and the bus of the command
        Exec           : in    std_logic;
        Exec_Mc        : in    std_logic_vector(4 downto 0);
        Exec_Data      : in    std_logic_vector(15 downto 0);
        Exec_Bus       : in    std_logic;
        -- Transmitter commands to the codec
        Sd_Set         : out   std_logic_vector(1 downto 0);
        Sd_Clr         : out   std_logic_vector(1 downto 0);
        -- Status registers and ECSS services
        TfInhSet       : out   std_logic;
        TfInhClr       : out   std_logic;
        RtReset        : out   std_logic;
        FrameSet       : out   std_logic;
        -- Indications
        Rt_TimeSync    : out   std_logic;
        Rt_FrameSync   : out   std_logic;
        Rt_SyncData    : out   std_logic_vector(15 downto 0);
        Rt_ResetReq    : out   std_logic;
        Rt_SelfTestReq : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_rt_mode is

    type TwoProcess_r is record
        SdSet    : std_logic_vector(1 downto 0);
        SdClr    : std_logic_vector(1 downto 0);
        TfInhSet : std_logic;
        TfInhClr : std_logic;
        RtReset  : std_logic;
        FrameSet : std_logic;
        SyncData : std_logic_vector(15 downto 0);
    end record;

    signal r, r_next : TwoProcess_r;

begin

    p_comb : process (all) is
        variable v       : TwoProcess_r;
        variable Other_v : natural range 0 to 1;
        variable Sel_v   : natural range 0 to 1;
        variable SelOk_v : boolean;
    begin
        v          := r;
        v.SdSet    := "00";
        v.SdClr    := "00";
        v.TfInhSet := '0';
        v.TfInhClr := '0';
        v.RtReset  := '0';
        v.FrameSet := '0';

        Other_v := 0 when Exec_Bus = '1' else 1;
        -- Selected transmitter (I5): data word 0 = bus A, 1 = bus B, never the bus of the command
        Sel_v   := 1 when Exec_Data(0) = '1' else 0;
        SelOk_v := Exec_Data(15 downto 1) = (15 downto 1 => '0') and Sel_v = Other_v;

        if Exec = '1' then

            case to_integer(unsigned(Exec_Mc)) is

                when 4 =>
                    v.SdSet(Other_v) := '1';
                when 5 =>
                    v.SdClr(Other_v) := '1';
                when 6 =>
                    v.TfInhSet := '1';
                when 7 =>
                    v.TfInhClr := '1';
                when 8 =>
                    v.RtReset := '1';
                    v.SdClr   := "11";
                when 17 =>
                    v.FrameSet := '1';
                    v.SyncData := Exec_Data;
                when 20 =>
                    if SelOk_v then
                        v.SdSet(Sel_v) := '1';
                    end if;
                when 21 =>
                    if SelOk_v then
                        v.SdClr(Sel_v) := '1';
                    end if;
                when others =>
                    null;

            end case;

        end if;

        r_next <= v;
    end process;

    Sd_Set   <= r.SdSet;
    Sd_Clr   <= r.SdClr;
    TfInhSet <= r.TfInhSet;
    TfInhClr <= r.TfInhClr;
    RtReset  <= r.RtReset;
    FrameSet <= r.FrameSet;

    -- Indications in the cycle of the release (RT-TM-04): decoded from the registered release of the sequencer
    Rt_TimeSync    <= Exec when unsigned(Exec_Mc) = 1 else '0';
    Rt_SelfTestReq <= Exec when unsigned(Exec_Mc) = 3 else '0';
    Rt_ResetReq    <= Exec when unsigned(Exec_Mc) = 8 else '0';
    Rt_FrameSync   <= Exec when unsigned(Exec_Mc) = 17 else '0';
    Rt_SyncData    <= Exec_Data when Exec = '1' and unsigned(Exec_Mc) = 17 else r.SyncData;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.SdSet    <= "00";
                r.SdClr    <= "00";
                r.TfInhSet <= '0';
                r.TfInhClr <= '0';
                r.RtReset  <= '0';
                r.FrameSet <= '0';
                r.SyncData <= (others => '0');
            end if;
        end if;
    end process;

end architecture;
