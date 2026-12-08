---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Data block transfer engine of Open1553 (ECSS-E-ST-50-13C 7.5, 8.6): in phase d the engine of the
-- RT (DB-1). It works on the buffer memory as a host in hardware: it evaluates the distribution
-- transfer descriptors, delivers the blocks into a ring, maintains the DTC and the ATR and places the
-- blocks that the host submits for acquisition into the transmit subaddresses.
--
-- Documentation: hdl/o1553_dbt/docs/architecture.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_codec_pkg.checkClkFreq;
    use work.o1553_dbt_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_dbt is
    generic (
        ClkFreq_g    : real;
        MemLatency_g : positive range 1 to 8 := 3
    );
    port (
        Clk                 : in    std_logic;
        Rst                 : in    std_logic;
        -- State of o1553_rt (DB-IF-02)
        Rt_FrameSync        : in    std_logic;
        Rt_SyncData         : in    std_logic_vector(15 downto 0);
        Rt_ResetReq         : in    std_logic;
        Stat_TxInUse        : in    std_logic;
        Stat_TxInUseSa      : in    std_logic_vector(4 downto 0);
        Stat_TxInUsePend    : in    std_logic;
        Stat_TxInUseBuf     : in    std_logic;
        Stat_BcActive       : in    std_logic;
        -- Memory port (DB-IF-01)
        Mem_Req_Valid       : out   std_logic;
        Mem_Req_Ready       : in    std_logic;
        Mem_Req_Addr        : out   std_logic_vector(12 downto 0);
        Mem_Req_Write       : out   std_logic;
        Mem_Req_WrData      : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Valid       : in    std_logic;
        Mem_Rsp_Data        : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Ded         : in    std_logic;
        Mem_InitDone        : in    std_logic;
        -- Configuration (architecture section 3.1)
        Cfg_DbtEn           : in    std_logic;
        Cfg_DbtM1En         : in    std_logic;
        Cfg_DbtM1Sa         : in    std_logic_vector(4 downto 0);
        Cfg_DbtRingBase     : in    std_logic_vector(12 downto 0);
        Cfg_DbtRingSize     : in    std_logic_vector(13 downto 0);
        Cfg_DbtRdIdx        : in    std_logic_vector(12 downto 0);
        Cfg_DbtAcqBase      : in    std_logic_vector(12 downto 0);
        Cfg_DbtAcqSize      : in    std_logic_vector(11 downto 0);
        Cfg_DbtAcqQos       : in    std_logic;
        Cfg_DbtAcqMode      : in    std_logic;
        -- Commands (architecture section 3.2)
        Cmd_DbtAcqSubmit    : in    std_logic;
        Cmd_DbtAcqReset     : in    std_logic;
        Cmd_DbtClr          : in    std_logic;
        -- State and events (architecture section 3.3)
        Stat_DbtActive      : out   std_logic;
        Stat_DbtDtdPending  : out   std_logic;
        Stat_DbtDistResult  : out   std_logic_vector(2 downto 0);
        Stat_DbtAcqState    : out   std_logic_vector(1 downto 0);
        Stat_DbtAcqResult   : out   std_logic_vector(3 downto 0);
        Stat_DbtLate        : out   std_logic;
        Stat_DbtDed         : out   std_logic;
        Stat_DbtRefused     : out   std_logic;
        Stat_DbtDtcCount    : out   std_logic_vector(7 downto 0);
        Stat_DbtAbc         : out   std_logic_vector(7 downto 0);
        Stat_DbtFrames      : out   std_logic_vector(7 downto 0);
        Stat_DbtWrIdx       : out   std_logic_vector(12 downto 0);
        Stat_DbtLost        : out   std_logic_vector(15 downto 0);
        Ev_DbtBlock         : out   std_logic;
        Ev_DbtLengthError   : out   std_logic;
        Ev_DbtAcqDone       : out   std_logic;
        Ev_DbtReset         : out   std_logic;
        Ev_DbtOverflow      : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_dbt is

    -- Stops the elaboration for a clock frequency that the codec does not accept (DB-CF-01)
    constant ClkOk_c : boolean := checkClkFreq(ClkFreq_g);

    type TwoProcess_r is record
        Active   : std_logic;
        RingBase : std_logic_vector(12 downto 0);
        RingSize : std_logic_vector(13 downto 0);
        AcqBase  : std_logic_vector(12 downto 0);
        M1En     : std_logic;
        M1Sa     : std_logic_vector(4 downto 0);
    end record;

    signal r, r_next : TwoProcess_r;

    -- Between the protocol control and the memory job unit
    signal OpValid   : std_logic;
    signal OpReady   : std_logic;
    signal OpCode    : Op_t;
    signal OpSrc     : std_logic_vector(12 downto 0);
    signal OpDst     : std_logic_vector(12 downto 0);
    signal OpDstRing : std_logic;
    signal OpN       : std_logic_vector(3 downto 0);
    signal OpData    : Slv16Arr4_t;
    signal OpDep     : std_logic_vector(3 downto 0);
    signal OpZero    : std_logic;
    signal OpFiller  : std_logic;
    signal OpSel     : std_logic;
    signal OpDone    : std_logic;
    signal OpRdData  : Slv16Arr4_t;
    signal OpDed     : std_logic_vector(3 downto 0);

begin

    p_comb : process (all) is
        variable v      : TwoProcess_r;
        variable Size_v : natural;
        variable Sa_v   : natural range 0 to 31;
    begin
        v := r;

        -- Active while enabled, the BC not active and the memory initialised (DB-EN-01); the configuration is
        -- taken at the activation and kept while active
        v.Active := Cfg_DbtEn and not Stat_BcActive and Mem_InitDone;
        if v.Active = '1' and r.Active = '0' then
            Size_v     := minimum(8192, maximum(64, to_integer(unsigned(Cfg_DbtRingSize))));
            v.RingSize := std_logic_vector(to_unsigned(Size_v, 14));
            v.RingBase := Cfg_DbtRingBase;
            v.AcqBase  := Cfg_DbtAcqBase;
            v.M1Sa     := Cfg_DbtM1Sa;
            -- Mode 1 only on a data block subaddress, 11 to 26 (DB-CF-03)
            Sa_v   := to_integer(unsigned(Cfg_DbtM1Sa));
            v.M1En := '0';
            if Cfg_DbtM1En = '1' and Sa_v >= SaData0_c and Sa_v <= SaDataN_c then
                v.M1En := '1';
            end if;
        end if;

        r_next <= v;
    end process;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.Active <= '0';
                r.M1En   <= '0';
            end if;
        end if;
    end process;

    Stat_DbtActive <= r.Active;

    -- Protocol control (architecture section 5)
    i_rt : entity work.o1553_dbt_rt
        generic map (
            ClkFreq_g => ClkFreq_g
        )
        port map (
            Clk              => Clk,
            Rst              => Rst,
            Active           => r.Active,
            Cfg_RingBase     => r.RingBase,
            Cfg_RingSize     => r.RingSize,
            Cfg_AcqBase      => r.AcqBase,
            Cfg_M1En         => r.M1En,
            Cfg_M1Sa         => r.M1Sa,
            Cfg_RdIdx        => Cfg_DbtRdIdx,
            Cfg_AcqSize      => Cfg_DbtAcqSize,
            Cfg_AcqQos       => Cfg_DbtAcqQos,
            Cfg_AcqMode      => Cfg_DbtAcqMode,
            Cmd_AcqSubmit    => Cmd_DbtAcqSubmit,
            Cmd_AcqReset     => Cmd_DbtAcqReset,
            Cmd_Clr          => Cmd_DbtClr,
            Rt_FrameSync     => Rt_FrameSync,
            Rt_SyncData      => Rt_SyncData,
            Rt_ResetReq      => Rt_ResetReq,
            Stat_TxInUse     => Stat_TxInUse,
            Stat_TxInUseSa   => Stat_TxInUseSa,
            Stat_TxInUsePend => Stat_TxInUsePend,
            Stat_TxInUseBuf  => Stat_TxInUseBuf,
            Op_Valid         => OpValid,
            Op_Ready         => OpReady,
            Op_Code          => OpCode,
            Op_Src           => OpSrc,
            Op_Dst           => OpDst,
            Op_DstRing       => OpDstRing,
            Op_N             => OpN,
            Op_Data          => OpData,
            Op_Dep           => OpDep,
            Op_Zero          => OpZero,
            Op_Filler        => OpFiller,
            Op_Sel           => OpSel,
            Op_Done          => OpDone,
            Op_RdData        => OpRdData,
            Op_Ded           => OpDed,
            Stat_DtdPending  => Stat_DbtDtdPending,
            Stat_DistResult  => Stat_DbtDistResult,
            Stat_AcqState    => Stat_DbtAcqState,
            Stat_AcqResult   => Stat_DbtAcqResult,
            Stat_Late        => Stat_DbtLate,
            Stat_Ded         => Stat_DbtDed,
            Stat_Refused     => Stat_DbtRefused,
            Stat_DtcCount    => Stat_DbtDtcCount,
            Stat_Abc         => Stat_DbtAbc,
            Stat_Frames      => Stat_DbtFrames,
            Stat_WrIdx       => Stat_DbtWrIdx,
            Stat_Lost        => Stat_DbtLost,
            Ev_Block         => Ev_DbtBlock,
            Ev_LengthError   => Ev_DbtLengthError,
            Ev_AcqDone       => Ev_DbtAcqDone,
            Ev_Reset         => Ev_DbtReset,
            Ev_Overflow      => Ev_DbtOverflow
        );

    -- Memory job unit (architecture section 6)
    i_mem : entity work.o1553_dbt_mem
        port map (
            Clk           => Clk,
            Rst           => Rst,
            Active        => r.Active,
            Cfg_RingBase  => r.RingBase,
            Cfg_RingSize  => r.RingSize,
            Op_Valid      => OpValid,
            Op_Ready      => OpReady,
            Op_Code       => OpCode,
            Op_Src        => OpSrc,
            Op_Dst        => OpDst,
            Op_DstRing    => OpDstRing,
            Op_N          => OpN,
            Op_Data       => OpData,
            Op_Dep        => OpDep,
            Op_Zero       => OpZero,
            Op_Filler     => OpFiller,
            Op_Sel        => OpSel,
            Op_Done       => OpDone,
            Op_RdData     => OpRdData,
            Op_Ded        => OpDed,
            Mem_Req_Valid => Mem_Req_Valid,
            Mem_Req_Ready => Mem_Req_Ready,
            Mem_Req_Addr  => Mem_Req_Addr,
            Mem_Req_Write => Mem_Req_Write,
            Mem_Req_Data  => Mem_Req_WrData,
            Mem_Rsp_Valid => Mem_Rsp_Valid,
            Mem_Rsp_Data  => Mem_Rsp_Data,
            Mem_Rsp_Ded   => Mem_Rsp_Ded
        );

end architecture;
