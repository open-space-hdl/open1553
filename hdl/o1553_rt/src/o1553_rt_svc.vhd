---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- ECSS services of the Open1553 remote terminal (RT-6): the communication frame number of the last frame
-- synchronisation and the RT health word (ECSS-E-ST-50-13C 8.3.1.2b, 8.3.2.2b, 8.7.1 to 8.7.3).
--
-- Documentation: hdl/o1553_rt/docs/architecture.md (section 10)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_rt_svc is
    port (
        Clk           : in    std_logic;
        Rst           : in    std_logic;
        -- Frame number from a valid mode code 17 (bits 7 to 0 of its data word)
        FrameSet      : in    std_logic;
        FrameData     : in    std_logic_vector(7 downto 0);
        -- Reset remote terminal (mode code 8)
        RtReset       : in    std_logic;
        -- Health word: bits set by the host, bits cleared by word 0 of a valid receive message to SA 1
        Cfg_HealthSet : in    std_logic_vector(15 downto 0);
        HealthClr     : in    std_logic;
        HealthMask    : in    std_logic_vector(15 downto 0);
        -- State
        Frame         : out   std_logic_vector(7 downto 0);
        Health        : out   std_logic_vector(15 downto 0)
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_rt_svc is

    signal FrameR  : std_logic_vector(7 downto 0);
    signal HealthR : std_logic_vector(15 downto 0);

begin

    p_seq : process (Clk) is
        variable Health_v : std_logic_vector(15 downto 0);
    begin
        if rising_edge(Clk) then
            if FrameSet = '1' then
                FrameR <= FrameData;
            end if;
            if RtReset = '1' then
                FrameR <= (others => '0');
            end if;

            -- A bit set by the host stays set until the Reset RT_Health command clears it (ECSS 8.7.2c, 8.7.3g)
            Health_v := HealthR;
            if HealthClr = '1' then
                Health_v := Health_v and not HealthMask;
            end if;
            HealthR <= Health_v or Cfg_HealthSet;

            if Rst = '1' then
                FrameR  <= (others => '0');
                HealthR <= (others => '0');
            end if;
        end if;
    end process;

    Frame  <= FrameR;
    Health <= HealthR;

end architecture;
