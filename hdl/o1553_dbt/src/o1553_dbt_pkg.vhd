---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Package of the data block transfer engine: the layout of the protocol words (DTD, DTC, ATR, ATC)
-- in the numbering of Open1553, the block record, the result codes, the segment arithmetic and the
-- operations of the memory job unit.
--
-- Documentation: hdl/o1553_dbt/docs/architecture.md (sections 3, 4 and 6)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_dbt_pkg is

    -- Subaddresses of the protocol (ECSS Table 6-1)
    constant SaCfg_c   : natural := 1;
    constant SaData0_c : natural := 11;
    constant SaDataN_c : natural := 26;
    constant SaDist_c  : natural := 27;
    constant SaAcq_c   : natural := 28;
    constant Segs_c    : positive := SaDataN_c - SaData0_c + 1;

    -- Word 1 of a protocol word pair (architecture section 4.1, I3)
    constant PwQos_c   : natural := 15;
    constant PwReset_c : natural := 14;
    constant PwMode_c  : natural := 13;

    -- Receive status word of a subaddress descriptor (o1553_rt architecture section 4.2)
    constant StBuf_c   : natural := 0;
    constant StBcst_c  : natural := 7;

    -- Block record: header words (architecture section 4.2)
    constant HdrWords_c   : positive := 4;
    constant HdrIncompl_c : natural  := 14;
    constant HdrDed_c     : natural  := 15;

    -- Largest block: 4096 bytes, 2048 words; largest mode 0 block: 1024 bytes
    constant MaxWords_c  : positive := 2048;
    constant MaxBytes0_c : positive := 1024;

    -- Chunk of a long job (architecture section 6.1)
    constant Chunk_c : positive := 8;

    -- Results of a distribution (Stat_DbtDistResult)
    subtype DistRes_t is std_logic_vector(2 downto 0);

    constant DiNone_c      : DistRes_t := "000";
    constant DiDelivered_c : DistRes_t := "001";
    constant DiIncompl_c   : DistRes_t := "010";
    constant DiLength_c    : DistRes_t := "011";
    constant DiRingFull_c  : DistRes_t := "100";
    constant DiNoNew_c     : DistRes_t := "101";
    constant DiUnsupp_c    : DistRes_t := "110";
    constant DiReset_c     : DistRes_t := "111";

    -- States of the acquisition (Stat_DbtAcqState)
    subtype AcqState_t is std_logic_vector(1 downto 0);

    constant AqResetOut_c : AcqState_t := "00";
    constant AqIdle_c     : AcqState_t := "01";
    constant AqPrepare_c  : AcqState_t := "10";
    constant AqOutst_c    : AcqState_t := "11";

    -- Results of an acquisition, bits 2 to 0 of Stat_DbtAcqResult; bit 3 marks a double error after the ATR
    subtype AcqRes_t is std_logic_vector(2 downto 0);

    constant ArNone_c      : AcqRes_t := "000";
    constant ArCompleted_c : AcqRes_t := "001";
    constant ArSuccess_c   : AcqRes_t := "010";
    constant ArFail_c      : AcqRes_t := "011";
    constant ArReset_c     : AcqRes_t := "100";
    constant ArDed_c       : AcqRes_t := "101";

    -- Operations of the memory job unit
    subtype Op_t is std_logic_vector(1 downto 0);

    constant OpRead_c  : Op_t := "00";      -- one word
    constant OpCopy_c  : Op_t := "01";      -- up to Chunk_c words from a linear source
    constant OpWrite_c : Op_t := "10";      -- up to Chunk_c words of Op_Data or zeros
    constant OpCtrl_c  : Op_t := "11";      -- read a control word, write it with a new bit 0

    type Slv16Arr4_t is array (0 to 3) of std_logic_vector(15 downto 0);

    type CntArr_t is array (0 to Segs_c - 1) of std_logic_vector(15 downto 0);

    -- Number of bytes of a SIZE field (0 = 4096)
    function sizeBytes (size : std_logic_vector(11 downto 0)) return natural;

    -- Number of words of a block of n bytes
    function blockWords (bytes : natural) return natural;

    -- Number of segments of a block of n bytes (64 bytes each)
    function segments (bytes : natural) return natural;

    -- Words of segment k of a block of n bytes
    function segWords (
        bytes : natural;
        k     : natural) return natural;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_dbt_pkg is

    function sizeBytes (size : std_logic_vector(11 downto 0)) return natural is
    begin
        if unsigned(size) = 0 then
            return 4096;
        end if;
        return to_integer(unsigned(size));
    end function;

    function blockWords (bytes : natural) return natural is
    begin
        return (bytes + 1) / 2;
    end function;

    function segments (bytes : natural) return natural is
    begin
        return (bytes + 63) / 64;
    end function;

    function segWords (
        bytes : natural;
        k     : natural) return natural is
        variable Rest_v : integer;
    begin
        Rest_v := bytes - 64 * k;
        if Rest_v >= 64 then
            return 32;
        elsif Rest_v <= 0 then
            return 0;
        end if;
        return (Rest_v + 1) / 2;
    end function;

end package body;
