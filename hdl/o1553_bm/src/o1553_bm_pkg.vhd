---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Package of the bus monitor: record formats, flag positions, slots of the message buffers, the
-- filter table address of a command word and the order in which the record writer copies a record.
--
-- Documentation: hdl/o1553_bm/docs/architecture.md (sections 4 and 6)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_bm_pkg is

    -- Record types, bits 15 to 14 of word 0 (architecture section 4.1)
    constant RecMsg_c  : std_logic_vector(1 downto 0) := "00";
    constant RecWord_c : std_logic_vector(1 downto 0) := "01";
    constant RecAct_c  : std_logic_vector(1 downto 0) := "10";

    -- Sizes
    constant HdrWords_c   : positive := 12;
    constant ShortWords_c : positive := 6;
    constant MaxData_c    : positive := 32;
    constant SlotWords_c  : positive := 64;
    constant Slots_c      : positive := 4;
    constant BufWords_c   : positive := Slots_c * SlotWords_c;

    -- Words of the header of a message record (section 4.2)
    constant HdrInfo_c  : natural := 0;
    constant HdrSeq_c   : natural := 1;
    constant HdrFlags_c : natural := 2;
    constant HdrErr_c   : natural := 3;
    constant HdrCw1_c   : natural := 4;
    constant HdrCw2_c   : natural := 5;
    constant HdrSt1_c   : natural := 6;
    constant HdrSt2_c   : natural := 7;
    constant HdrRt1_c   : natural := 8;
    constant HdrRt2_c   : natural := 9;
    constant HdrTtLo_c  : natural := 10;
    constant HdrTtHi_c  : natural := 11;

    -- Words of a word or activity record (sections 4.3, 4.4)
    constant ShInfo_c   : natural := 0;
    constant ShSeq_c    : natural := 1;
    constant ShData_c   : natural := 2;
    constant ShGap_c    : natural := 3;
    constant ShTtLo_c   : natural := 4;
    constant ShTtHi_c   : natural := 5;
    -- Bit of word 0 of a word or activity record: a double error in the message buffer
    constant ShBufErr_c : natural := 6;

    -- Flags of a message record (section 4.6)
    constant FlBcst_c       : natural := 0;
    constant FlRtRt_c       : natural := 1;
    constant FlNoResp1_c    : natural := 2;
    constant FlNoResp2_c    : natural := 3;
    constant FlStAddr1_c    : natural := 4;
    constant FlStAddr2_c    : natural := 5;
    constant FlCntLow_c     : natural := 6;
    constant FlCntHigh_c    : natural := 7;
    constant FlInvalid_c    : natural := 8;
    constant FlSync_c       : natural := 9;
    constant FlGap_c        : natural := 10;
    constant FlSuperseded_c : natural := 11;
    constant FlOwn_c        : natural := 12;
    constant FlFilterErr_c  : natural := 13;
    constant FlBufErr_c     : natural := 14;

    -- Arrays of the two buses
    type Slv2Arr_t is array (0 to 1) of std_logic_vector(1 downto 0);

    type Slv6Arr_t is array (0 to 1) of std_logic_vector(5 downto 0);

    type Slv8Arr_t is array (0 to 1) of std_logic_vector(7 downto 0);

    type Slv16Arr_t is array (0 to 1) of std_logic_vector(15 downto 0);

    type Slv22Arr_t is array (0 to 1) of std_logic_vector(21 downto 0);

    -- Word of the filter table that holds the bits of a command word: RT address x 4 + T/R x 2 + subaddress / 16
    -- (section 4.5); the interrupt bits are 128 words further
    function filterWord (cw : std_logic_vector(15 downto 0)) return std_logic_vector;

    -- Bit of that word: subaddress mod 16
    function filterBit (cw : std_logic_vector(15 downto 0)) return natural;

    -- Index of the k-th word that the record writer copies (section 6.2): the data words first, then the header
    -- with the flags word last; for a word or activity record word 0 last
    function copyIndex (
        k   : natural;
        msg : boolean;
        len : natural) return natural;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_bm_pkg is

    function filterWord (cw : std_logic_vector(15 downto 0)) return std_logic_vector is
    begin
        return cw(15 downto 11) & cw(10) & cw(9);
    end function;

    function filterBit (cw : std_logic_vector(15 downto 0)) return natural is
    begin
        return to_integer(unsigned(cw(8 downto 5)));
    end function;

    function copyIndex (
        k   : natural;
        msg : boolean;
        len : natural) return natural is
        type Order_t is array (natural range <>) of natural;

        constant HdrOrder_c   : Order_t(0 to HdrWords_c - 1)   := (0, 1, 3, 4, 5, 6, 7, 8, 9, 10, 11, 2);
        constant ShortOrder_c : Order_t(0 to ShortWords_c - 1) := (1, 2, 3, 4, 5, 0);
    begin
        if not msg then
            return ShortOrder_c(k mod ShortWords_c);
        elsif k < len - HdrWords_c then
            return HdrWords_c + k;
        end if;
        return HdrOrder_c((k - (len - HdrWords_c)) mod HdrWords_c);
    end function;

end package body;
