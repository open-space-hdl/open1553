---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Signals between the test sequence and the harness of the testbench of the remote terminal model
-- (o1553_tb_rt_tb): clock, reset, the transmit stream of the codec that acts as the bus controller and
-- the log of the words the codec decodes on both buses.
--
-- Documentation: hdl/o1553_bc/docs/verification_plan.md (section 8)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_tb_rt_tb_pkg is

    -- Word event of the codec
    type TbRtmEv_t is record
        T      : time;
        Sync   : std_logic;
        Data   : std_logic_vector(15 downto 0);
        Err    : std_logic_vector(2 downto 0);
        Contig : std_logic;
    end record;

    type TbRtmEvArr_t is array (0 to 255) of TbRtmEv_t;

    type TbRtmEvLog_t is array (0 to 1) of TbRtmEvArr_t;

    type TbRtmCnt_t is array (0 to 1) of natural;

    signal TbClk : std_logic := '0';
    signal TbRst : std_logic := '1';

    -- Transmit stream of the codec
    signal TbTxValid : std_logic                     := '0';
    signal TbTxReady : std_logic;
    signal TbTxSync  : std_logic                     := '0';
    signal TbTxData  : std_logic_vector(15 downto 0) := (others => '0');
    signal TbTxLast  : std_logic                     := '0';
    signal TbTxBus   : std_logic                     := '0';
    signal TbTxDone  : std_logic;

    -- Words decoded by the codec: count and log per bus (the log keeps the first 256 words)
    signal TbEvCnt : TbRtmCnt_t := (0, 0);
    signal TbEvLog : TbRtmEvLog_t;

end package;
