---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Address input of the Open1553 remote terminal (RT-5): the address straps and their parity bit through
-- a triplicated synchroniser, validated at the end of the reset and on request: odd parity over the six
-- signals and an address other than 31 (MIL-STD-1553B 30.3, ECSS-E-ST-50-13C 5.5.2).
--
-- Documentation: hdl/o1553_rt/docs/architecture.md (section 9)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library olo;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_rt_addr is
    generic (
        SyncStages_g : positive range 2 to 4 := 2
    );
    port (
        Clk           : in    std_logic;
        Rst           : in    std_logic;
        -- Straps, asynchronous
        Rt_Addr       : in    std_logic_vector(4 downto 0);
        Rt_AddrParity : in    std_logic;
        -- Validation request
        Check         : in    std_logic;
        -- Validated address
        Addr          : out   std_logic_vector(4 downto 0);
        AddrValid     : out   std_logic;
        -- Bit 0: parity error, bit 1: address 31
        AddrErr       : out   std_logic_vector(1 downto 0);
        -- One-cycle event: a validation failed
        CheckFail     : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_rt_addr is

    -- Cycles after the reset until the synchroniser output is valid
    constant Settle_c : positive := SyncStages_g + 2;

    type TwoProcess_r is record
        Settle    : natural range 0 to Settle_c;
        Pending   : std_logic;
        Addr      : std_logic_vector(4 downto 0);
        Valid     : std_logic;
        Err       : std_logic_vector(1 downto 0);
        CheckFail : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;
    signal StrapsA   : std_logic_vector(5 downto 0);
    signal Straps    : std_logic_vector(5 downto 0);

begin

    StrapsA <= Rt_AddrParity & Rt_Addr;

    i_sync : entity olo.olo_intf_sync
        generic map (
            Width_g      => 6,
            RstLevel_g   => '0',
            SyncStages_g => SyncStages_g,
            SyncTmr_g    => true
        )
        port map (
            Clk       => Clk,
            Rst       => Rst,
            DataAsync => StrapsA,
            DataSync  => Straps
        );

    p_comb : process (all) is
        variable v     : TwoProcess_r;
        variable Par_v : std_logic;
    begin
        v           := r;
        v.CheckFail := '0';

        -- Validation at the end of the settling time after the reset, and on request
        if r.Settle > 0 then
            v.Settle := r.Settle - 1;
            if r.Settle = 1 then
                v.Pending := '1';
            end if;
        end if;
        if Check = '1' then
            v.Pending := '1';
        end if;

        if r.Pending = '1' and r.Settle = 0 then
            v.Pending := '0';
            -- Odd number of ones over the six signals: an odd number of straps (ECSS 5.5.2c)
            Par_v       := xor Straps;
            v.Addr      := Straps(4 downto 0);
            v.Err(0)    := not Par_v;
            v.Err(1)    := '1' when Straps(4 downto 0) = "11111" else '0';
            v.Valid     := Par_v and not v.Err(1);
            v.CheckFail := not v.Valid;
        end if;

        r_next <= v;
    end process;

    Addr      <= r.Addr;
    AddrValid <= r.Valid;
    AddrErr   <= r.Err;
    CheckFail <= r.CheckFail;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.Settle    <= Settle_c;
                r.Pending   <= '0';
                r.Addr      <= (others => '0');
                r.Valid     <= '0';
                r.Err       <= "00";
                r.CheckFail <= '0';
            end if;
        end if;
    end process;

end architecture;
