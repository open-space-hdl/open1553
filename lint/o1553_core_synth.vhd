---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Top level of the synthesis check (lint/synth_check.py): o1553_core with the clock frequency as an
-- integer generic in Hz and the scrub period in microseconds (0: free-running). GHDL cannot set a
-- real generic from the command line.

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;

library olo;
    use olo.olo_ft_pkg_ecc.all;

library open1553;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_core_synth is
    generic (
        ClkFreqHz_g        : positive := 100_000_000;
        ScrubPeriodUs_g    : natural  := 0;
        SyncStages_g       : positive := 2;
        RamRdLatency_g     : positive := 1;
        EccPipeline_g      : natural  := 1;
        IncludeBc_g        : boolean  := false;
        AllowOpenProfile_g : boolean  := false;
        IncludeBm_g        : boolean  := false;
        IncludeDbt_g       : boolean  := false
    );
    port (
        Clk               : in    std_logic;
        Rst               : in    std_logic;
        S_AxiLite_ArAddr  : in    std_logic_vector(15 downto 0);
        S_AxiLite_ArValid : in    std_logic;
        S_AxiLite_ArReady : out   std_logic;
        S_AxiLite_AwAddr  : in    std_logic_vector(15 downto 0);
        S_AxiLite_AwValid : in    std_logic;
        S_AxiLite_AwReady : out   std_logic;
        S_AxiLite_WData   : in    std_logic_vector(31 downto 0);
        S_AxiLite_WStrb   : in    std_logic_vector(3 downto 0);
        S_AxiLite_WValid  : in    std_logic;
        S_AxiLite_WReady  : out   std_logic;
        S_AxiLite_BResp   : out   std_logic_vector(1 downto 0);
        S_AxiLite_BValid  : out   std_logic;
        S_AxiLite_BReady  : in    std_logic;
        S_AxiLite_RData   : out   std_logic_vector(31 downto 0);
        S_AxiLite_RResp   : out   std_logic_vector(1 downto 0);
        S_AxiLite_RValid  : out   std_logic;
        S_AxiLite_RReady  : in    std_logic;
        Irq               : out   std_logic;
        Bus_TxP           : out   std_logic_vector(1 downto 0);
        Bus_TxN           : out   std_logic_vector(1 downto 0);
        Bus_TxInh         : out   std_logic_vector(1 downto 0);
        Bus_RxEn          : out   std_logic_vector(1 downto 0);
        Bus_RxP           : in    std_logic_vector(1 downto 0);
        Bus_RxN           : in    std_logic_vector(1 downto 0);
        Rt_Addr           : in    std_logic_vector(4 downto 0);
        Rt_AddrParity     : in    std_logic;
        Rt_TimeSync       : out   std_logic;
        Rt_FrameSync      : out   std_logic;
        Rt_SyncData       : out   std_logic_vector(15 downto 0);
        Rt_ResetReq       : out   std_logic;
        Rt_SelfTestReq    : out   std_logic;
        ErrInj_BitFlip    : in    std_logic_vector(eccCodewordWidth(16) - 1 downto 0) := (others => '0');
        ErrInj_Valid      : in    std_logic                                           := '0';
        Bc_TimeTick       : in    std_logic                                           := '0';
        Bc_FrameSync      : out   std_logic;
        Bc_FrameNum       : out   std_logic_vector(7 downto 0);
        ErrInj_RoleFlip   : in    std_logic                                           := '0';
        ErrInj_BmBitFlip  : in    std_logic_vector(43 downto 0)                       := (others => '0');
        ErrInj_BmValid    : in    std_logic_vector(1 downto 0)                        := (others => '0')
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture struct of o1553_core_synth is

begin

    i_core : entity open1553.o1553_core
        generic map (
            ClkFreq_g          => real(ClkFreqHz_g),
            ScrubPeriod_g      => real(ScrubPeriodUs_g) / 1.0e6,
            SyncStages_g       => SyncStages_g,
            RamRdLatency_g     => RamRdLatency_g,
            EccPipeline_g      => EccPipeline_g,
            IncludeBc_g        => IncludeBc_g,
            AllowOpenProfile_g => AllowOpenProfile_g,
            IncludeBm_g        => IncludeBm_g,
            IncludeDbt_g       => IncludeDbt_g
        )
        port map (
            Clk               => Clk,
            Rst               => Rst,
            S_AxiLite_ArAddr  => S_AxiLite_ArAddr,
            S_AxiLite_ArValid => S_AxiLite_ArValid,
            S_AxiLite_ArReady => S_AxiLite_ArReady,
            S_AxiLite_AwAddr  => S_AxiLite_AwAddr,
            S_AxiLite_AwValid => S_AxiLite_AwValid,
            S_AxiLite_AwReady => S_AxiLite_AwReady,
            S_AxiLite_WData   => S_AxiLite_WData,
            S_AxiLite_WStrb   => S_AxiLite_WStrb,
            S_AxiLite_WValid  => S_AxiLite_WValid,
            S_AxiLite_WReady  => S_AxiLite_WReady,
            S_AxiLite_BResp   => S_AxiLite_BResp,
            S_AxiLite_BValid  => S_AxiLite_BValid,
            S_AxiLite_BReady  => S_AxiLite_BReady,
            S_AxiLite_RData   => S_AxiLite_RData,
            S_AxiLite_RResp   => S_AxiLite_RResp,
            S_AxiLite_RValid  => S_AxiLite_RValid,
            S_AxiLite_RReady  => S_AxiLite_RReady,
            Irq               => Irq,
            Bus_TxP           => Bus_TxP,
            Bus_TxN           => Bus_TxN,
            Bus_TxInh         => Bus_TxInh,
            Bus_RxEn          => Bus_RxEn,
            Bus_RxP           => Bus_RxP,
            Bus_RxN           => Bus_RxN,
            Rt_Addr           => Rt_Addr,
            Rt_AddrParity     => Rt_AddrParity,
            Rt_TimeSync       => Rt_TimeSync,
            Rt_FrameSync      => Rt_FrameSync,
            Rt_SyncData       => Rt_SyncData,
            Rt_ResetReq       => Rt_ResetReq,
            Rt_SelfTestReq    => Rt_SelfTestReq,
            ErrInj_BitFlip    => ErrInj_BitFlip,
            ErrInj_Valid      => ErrInj_Valid,
            Bc_TimeTick       => Bc_TimeTick,
            Bc_FrameSync      => Bc_FrameSync,
            Bc_FrameNum       => Bc_FrameNum,
            ErrInj_RoleFlip   => ErrInj_RoleFlip,
            ErrInj_BmBitFlip  => ErrInj_BmBitFlip,
            ErrInj_BmValid    => ErrInj_BmValid
        );

end architecture;
