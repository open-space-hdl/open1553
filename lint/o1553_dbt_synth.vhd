---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Top level of the synthesis check (lint/synth_check.py): o1553_dbt with the clock frequency as an
-- integer generic in Hz. GHDL cannot set a real generic from the command line.

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;

library open1553;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_dbt_synth is
    generic (
        ClkFreqHz_g  : positive := 100_000_000;
        MemLatency_g : positive := 3
    );
    port (
        Clk                : in    std_logic;
        Rst                : in    std_logic;
        -- RT state
        Rt_FrameSync       : in    std_logic;
        Rt_SyncData        : in    std_logic_vector(15 downto 0);
        Rt_ResetReq        : in    std_logic;
        Stat_TxInUse       : in    std_logic;
        Stat_TxInUseSa     : in    std_logic_vector(4 downto 0);
        Stat_TxInUsePend   : in    std_logic;
        Stat_TxInUseBuf    : in    std_logic;
        Stat_BcActive      : in    std_logic;
        -- Memory port
        Mem_Req_Valid      : out   std_logic;
        Mem_Req_Ready      : in    std_logic;
        Mem_Req_Addr       : out   std_logic_vector(12 downto 0);
        Mem_Req_Write      : out   std_logic;
        Mem_Req_WrData     : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Valid      : in    std_logic;
        Mem_Rsp_Data       : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Ded        : in    std_logic;
        Mem_InitDone       : in    std_logic;
        -- Configuration and commands (architecture section 3.1)
        Cfg_DbtEn          : in    std_logic;
        Cfg_DbtM1En        : in    std_logic;
        Cfg_DbtM1Sa        : in    std_logic_vector(4 downto 0);
        Cfg_DbtRingBase    : in    std_logic_vector(12 downto 0);
        Cfg_DbtRingSize    : in    std_logic_vector(13 downto 0);
        Cfg_DbtRdIdx       : in    std_logic_vector(12 downto 0);
        Cfg_DbtAcqBase     : in    std_logic_vector(12 downto 0);
        Cfg_DbtAcqSize     : in    std_logic_vector(11 downto 0);
        Cfg_DbtAcqQos      : in    std_logic;
        Cfg_DbtAcqMode     : in    std_logic;
        Cmd_DbtAcqSubmit   : in    std_logic;
        Cmd_DbtAcqReset    : in    std_logic;
        Cmd_DbtClr         : in    std_logic;
        -- State and events (architecture section 3.2)
        Stat_DbtActive     : out   std_logic;
        Stat_DbtDtdPending : out   std_logic;
        Stat_DbtDistResult : out   std_logic_vector(2 downto 0);
        Stat_DbtAcqState   : out   std_logic_vector(1 downto 0);
        Stat_DbtAcqResult  : out   std_logic_vector(3 downto 0);
        Stat_DbtLate       : out   std_logic;
        Stat_DbtDed        : out   std_logic;
        Stat_DbtRefused    : out   std_logic;
        Stat_DbtDtcCount   : out   std_logic_vector(7 downto 0);
        Stat_DbtAbc        : out   std_logic_vector(7 downto 0);
        Stat_DbtFrames     : out   std_logic_vector(7 downto 0);
        Stat_DbtWrIdx      : out   std_logic_vector(12 downto 0);
        Stat_DbtLost       : out   std_logic_vector(15 downto 0);
        Ev_DbtBlock        : out   std_logic;
        Ev_DbtLengthError  : out   std_logic;
        Ev_DbtAcqDone      : out   std_logic;
        Ev_DbtReset        : out   std_logic;
        Ev_DbtOverflow     : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture struct of o1553_dbt_synth is

begin

    i_dbt : entity open1553.o1553_dbt
        generic map (
            ClkFreq_g    => real(ClkFreqHz_g),
            MemLatency_g => MemLatency_g
        )
        port map (
            Clk                => Clk,
            Rst                => Rst,
            Rt_FrameSync       => Rt_FrameSync,
            Rt_SyncData        => Rt_SyncData,
            Rt_ResetReq        => Rt_ResetReq,
            Stat_TxInUse       => Stat_TxInUse,
            Stat_TxInUseSa     => Stat_TxInUseSa,
            Stat_TxInUsePend   => Stat_TxInUsePend,
            Stat_TxInUseBuf    => Stat_TxInUseBuf,
            Stat_BcActive      => Stat_BcActive,
            Mem_Req_Valid      => Mem_Req_Valid,
            Mem_Req_Ready      => Mem_Req_Ready,
            Mem_Req_Addr       => Mem_Req_Addr,
            Mem_Req_Write      => Mem_Req_Write,
            Mem_Req_WrData     => Mem_Req_WrData,
            Mem_Rsp_Valid      => Mem_Rsp_Valid,
            Mem_Rsp_Data       => Mem_Rsp_Data,
            Mem_Rsp_Ded        => Mem_Rsp_Ded,
            Mem_InitDone       => Mem_InitDone,
            Cfg_DbtEn          => Cfg_DbtEn,
            Cfg_DbtM1En        => Cfg_DbtM1En,
            Cfg_DbtM1Sa        => Cfg_DbtM1Sa,
            Cfg_DbtRingBase    => Cfg_DbtRingBase,
            Cfg_DbtRingSize    => Cfg_DbtRingSize,
            Cfg_DbtRdIdx       => Cfg_DbtRdIdx,
            Cfg_DbtAcqBase     => Cfg_DbtAcqBase,
            Cfg_DbtAcqSize     => Cfg_DbtAcqSize,
            Cfg_DbtAcqQos      => Cfg_DbtAcqQos,
            Cfg_DbtAcqMode     => Cfg_DbtAcqMode,
            Cmd_DbtAcqSubmit   => Cmd_DbtAcqSubmit,
            Cmd_DbtAcqReset    => Cmd_DbtAcqReset,
            Cmd_DbtClr         => Cmd_DbtClr,
            Stat_DbtActive     => Stat_DbtActive,
            Stat_DbtDtdPending => Stat_DbtDtdPending,
            Stat_DbtDistResult => Stat_DbtDistResult,
            Stat_DbtAcqState   => Stat_DbtAcqState,
            Stat_DbtAcqResult  => Stat_DbtAcqResult,
            Stat_DbtLate       => Stat_DbtLate,
            Stat_DbtDed        => Stat_DbtDed,
            Stat_DbtRefused    => Stat_DbtRefused,
            Stat_DbtDtcCount   => Stat_DbtDtcCount,
            Stat_DbtAbc        => Stat_DbtAbc,
            Stat_DbtFrames     => Stat_DbtFrames,
            Stat_DbtWrIdx      => Stat_DbtWrIdx,
            Stat_DbtLost       => Stat_DbtLost,
            Ev_DbtBlock        => Ev_DbtBlock,
            Ev_DbtLengthError  => Ev_DbtLengthError,
            Ev_DbtAcqDone      => Ev_DbtAcqDone,
            Ev_DbtReset        => Ev_DbtReset,
            Ev_DbtOverflow     => Ev_DbtOverflow
        );

end architecture;
