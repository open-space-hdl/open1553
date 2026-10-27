---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Package of the Open1553 host interface: read latency of the buffer memory, read time-out of the
-- host port, reset value of the response time and the default words of the illegal command tables.
--
-- Documentation: hdl/o1553_host/docs/architecture.md (sections 4 and 5), specification section 6

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;
    use ieee.math_real.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_host_pkg is

    -- Read time-out of the host port (HI-HP-05), above the bound of 64 cycles of a regular read (HI-HP-04)
    constant HostReadTimeout_c : positive := 128;

    -- Words of the buffer memory
    constant MemWords_c : positive := 8192;

    -- Clock cycles from the acceptance of a read to its response (HI-MEM-03): the read latency of
    -- olo_ft_ram_sp_scrub and the output register
    function memLatency (
        ramRdLatency : positive;
        eccPipeline  : natural) return positive;

    -- Reset value of RESP_TIME: 6.0 us in clock cycles (HI-RF-03)
    function respTimeReset (clkFreq : real) return std_logic_vector;

    -- Reset values of BC_TIMEOUT and BC_GAP: 18.0 us and 4.0 us in clock cycles (HI-RF-06)
    function bcTimeoutReset (clkFreq : real) return std_logic_vector;

    function bcGapReset (clkFreq : real) return std_logic_vector;

    -- Default word of the illegal command tables (specification section 6) at word address
    -- 0x0100 + idx, idx = T/R x 128 + subaddress x 4 + word
    function tableDefault (idx : natural range 0 to 255) return std_logic_vector;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_host_pkg is

    function memLatency (
        ramRdLatency : positive;
        eccPipeline  : natural) return positive is
    begin
        return ramRdLatency + eccPipeline + 1;
    end function;

    function respTimeReset (clkFreq : real) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(integer(round(6.0e-6 * clkFreq)), 16));
    end function;

    function bcTimeoutReset (clkFreq : real) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(integer(round(18.0e-6 * clkFreq)), 16));
    end function;

    function bcGapReset (clkFreq : real) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(integer(round(4.0e-6 * clkFreq)), 16));
    end function;

    function tableDefault (idx : natural range 0 to 255) return std_logic_vector is
        constant Tr_c   : natural := idx / 128;
        constant Sa_c   : natural := (idx / 4) mod 32;
        constant Word_c : natural := idx mod 4;
    begin
        if Sa_c = 31 then
            -- Mode codes (MIL Table I): T/R = '1' own 0 to 8, 16, 18, 19; broadcast 1, 3 to 8.
            -- T/R = '0' own and broadcast 17, 20, 21.
            if Tr_c = 1 then

                case Word_c is
                    when 0 => return x"01FF";
                    when 1 => return x"000D";
                    when 2 => return x"01FA";
                    when others => return x"0000";
                end case;

            elsif Word_c = 1 or Word_c = 3 then
                return x"0032";
            else
                return x"0000";
            end if;
        elsif Sa_c = 0 or Sa_c = 8 then
            -- Subaddress 0: its mode codes use subaddress 31; subaddress 8 is not used (ECSS 6.4d)
            return x"0000";
        elsif Tr_c = 1 and Word_c >= 2 then
            -- Broadcast transmit commands are illegal
            return x"0000";
        else
            return x"FFFF";
        end if;
    end function;

end package body;
