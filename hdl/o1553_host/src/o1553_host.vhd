---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Host interface of Open1553: one AXI4-Lite slave port to the registers (0x0000 to 0x7FFF) and to the
-- buffer memory window (0x8000 to 0xFFFF, one 16-bit word per 32-bit location), the SECDED buffer
-- memory shared with the protocol engine, the event log pointers, the interrupt flags, the error
-- counters, the reset synchroniser and the microsecond time base.
--
-- Documentation: hdl/o1553_host/docs/architecture.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library olo;
    use olo.olo_ft_pkg_ecc.all;

library work;
    use work.o1553_codec_pkg.all;
    use work.o1553_host_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_host is
    generic (
        ClkFreq_g          : real;
        RamRdLatency_g     : positive range 1 to 4 := 1;
        EccPipeline_g      : natural range 0 to 2  := 1;
        ScrubPeriod_g      : real                  := 0.0;
        IncludeBc_g        : boolean               := false;
        AllowOpenProfile_g : boolean               := false;
        IncludeBm_g        : boolean               := false;
        IncludeDbt_g       : boolean               := false
    );
    port (
        Clk               : in    std_logic;
        RstIn             : in    std_logic;
        Rst               : out   std_logic;
        -- AXI4-Lite slave port of the host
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
        -- Error injection into the buffer memory
        ErrInj_BitFlip    : in    std_logic_vector(eccCodewordWidth(16) - 1 downto 0) := (others => '0');
        ErrInj_Valid      : in    std_logic                                           := '0';
        -- Memory port of the RT
        Mem_Req_Valid     : in    std_logic;
        Mem_Req_Ready     : out   std_logic;
        Mem_Req_Addr      : in    std_logic_vector(12 downto 0);
        Mem_Req_Write     : in    std_logic;
        Mem_Req_WrData    : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Valid     : out   std_logic;
        Mem_Rsp_Data      : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Ded       : out   std_logic;
        Mem_InitDone      : out   std_logic;
        -- Memory port of the BC
        BcMem_Req_Valid   : in    std_logic                                           := '0';
        BcMem_Req_Ready   : out   std_logic;
        BcMem_Req_Addr    : in    std_logic_vector(12 downto 0)                       := (others => '0');
        BcMem_Req_Write   : in    std_logic                                           := '0';
        BcMem_Req_WrData  : in    std_logic_vector(15 downto 0)                       := (others => '0');
        BcMem_Rsp_Valid   : out   std_logic;
        BcMem_Rsp_Data    : out   std_logic_vector(15 downto 0);
        BcMem_Rsp_Ded     : out   std_logic;
        -- Memory port of the BM
        BmMem_Req_Valid   : in    std_logic                                           := '0';
        BmMem_Req_Ready   : out   std_logic;
        BmMem_Req_Addr    : in    std_logic_vector(12 downto 0)                       := (others => '0');
        BmMem_Req_Write   : in    std_logic                                           := '0';
        BmMem_Req_WrData  : in    std_logic_vector(15 downto 0)                       := (others => '0');
        BmMem_Rsp_Valid   : out   std_logic;
        BmMem_Rsp_Data    : out   std_logic_vector(15 downto 0);
        BmMem_Rsp_Ded     : out   std_logic;
        -- Memory port of DB-1
        DbtMem_Req_Valid  : in    std_logic                                           := '0';
        DbtMem_Req_Ready  : out   std_logic;
        DbtMem_Req_Addr   : in    std_logic_vector(12 downto 0)                       := (others => '0');
        DbtMem_Req_Write  : in    std_logic                                           := '0';
        DbtMem_Req_WrData : in    std_logic_vector(15 downto 0)                       := (others => '0');
        DbtMem_Rsp_Valid  : out   std_logic;
        DbtMem_Rsp_Data   : out   std_logic_vector(15 downto 0);
        DbtMem_Rsp_Ded    : out   std_logic;
        -- Event log, time base and double errors
        Log_WrIdx         : out   std_logic_vector(7 downto 0);
        Log_Push          : in    std_logic;
        Log_Irq           : in    std_logic;
        Time_Tag          : out   std_logic_vector(31 downto 0);
        Ecc_DedEvent      : out   std_logic;
        -- Indications of the RT
        Rt_TimeSync       : in    std_logic;
        Rt_FrameSync      : in    std_logic;
        Rt_SyncData       : in    std_logic_vector(15 downto 0);
        Rt_ResetReq       : in    std_logic;
        Rt_SelfTestReq    : in    std_logic;
        -- Configuration of the RT
        Cfg_RtEn          : out   std_logic;
        Cfg_BcstEn        : out   std_logic;
        Cfg_IllegalEn     : out   std_logic;
        Cfg_LogErrors     : out   std_logic;
        Cfg_RespTime      : out   std_logic_vector(15 downto 0);
        Cfg_ServiceReq    : out   std_logic;
        Cfg_Busy          : out   std_logic;
        Cfg_SubsysFlag    : out   std_logic;
        Cfg_TermFlag      : out   std_logic;
        Cfg_Vector        : out   std_logic_vector(15 downto 0);
        Cfg_BitHost       : out   std_logic_vector(7 downto 0);
        Cfg_BitClr        : out   std_logic_vector(7 downto 0);
        Cfg_WrapEn        : out   std_logic;
        Cfg_TimeEn        : out   std_logic;
        Cfg_FrameEn       : out   std_logic;
        Cfg_HealthEn      : out   std_logic;
        Cfg_HealthSet     : out   std_logic_vector(15 downto 0);
        Cfg_AddrCheck     : out   std_logic;
        -- State of the RT
        Stat_Addr         : in    std_logic_vector(4 downto 0);
        Stat_AddrValid    : in    std_logic;
        Stat_AddrErr      : in    std_logic_vector(1 downto 0);
        Stat_StatusWord   : in    std_logic_vector(15 downto 0);
        Stat_LastCmd      : in    std_logic_vector(15 downto 0);
        Stat_Bit          : in    std_logic_vector(15 downto 0);
        Stat_TfInhibit    : in    std_logic;
        Stat_Health       : in    std_logic_vector(15 downto 0);
        Stat_Frame        : in    std_logic_vector(7 downto 0);
        Stat_TxInUse      : in    std_logic;
        Stat_TxInUseSa    : in    std_logic_vector(4 downto 0);
        Stat_TxInUseBuf   : in    std_logic;
        Stat_TxInUsePend  : in    std_logic;
        Stat_MsgActive    : in    std_logic;
        -- Configuration and state of the codec
        Cfg_BusEn         : out   std_logic_vector(1 downto 0);
        Cfg_MonEn         : out   std_logic;
        Stat_TxEn         : in    std_logic_vector(1 downto 0);
        Stat_Shutdown     : in    std_logic_vector(1 downto 0);
        Stat_FailSafe     : in    std_logic_vector(1 downto 0);
        -- Configuration and commands of the BC
        Cfg_BcProfile     : out   std_logic_vector(1 downto 0);
        Cfg_BcTimeSync    : out   std_logic;
        Cfg_BcTickSrc     : out   std_logic;
        Cfg_BcFrames      : out   std_logic_vector(8 downto 0);
        Cfg_BcFrameTime   : out   std_logic_vector(19 downto 0);
        Cfg_BcTickTimeout : out   std_logic_vector(23 downto 0);
        Cfg_BcTsDelay     : out   std_logic_vector(15 downto 0);
        Cfg_BcLatchTime   : out   std_logic_vector(9 downto 0);
        Cfg_BcTimeout     : out   std_logic_vector(15 downto 0);
        Cfg_BcGap         : out   std_logic_vector(15 downto 0);
        Cfg_BcFrameTable  : out   std_logic_vector(12 downto 0);
        Cfg_BcStatusTable : out   std_logic_vector(7 downto 0);
        Cfg_BcRtBus       : out   std_logic_vector(31 downto 0);
        Cfg_BcFrameRsvd   : out   std_logic_vector(7 downto 0);
        Cmd_BcStart       : out   std_logic;
        Cmd_BcStop        : out   std_logic;
        Cmd_BcTick        : out   std_logic;
        Cmd_BcFsClr       : out   std_logic_vector(1 downto 0);
        -- State and events of the BC; '0' without the BC (HI-CF-04)
        Stat_BcActive     : in    std_logic                                           := '0';
        Stat_BcState      : in    std_logic_vector(1 downto 0)                        := (others => '0');
        Stat_BcFrameNum   : in    std_logic_vector(7 downto 0)                        := (others => '0');
        Stat_BcFrameCount : in    std_logic_vector(15 downto 0)                       := (others => '0');
        Ev_BcFrame        : in    std_logic                                           := '0';
        Ev_BcBusy         : in    std_logic                                           := '0';
        Ev_BcNotSent      : in    std_logic                                           := '0';
        Ev_BcLate         : in    std_logic                                           := '0';
        Ev_BcTickMissing  : in    std_logic                                           := '0';
        Ev_BcTickEarly    : in    std_logic                                           := '0';
        Ev_BcListEnd      : in    std_logic                                           := '0';
        Ev_BcStopped      : in    std_logic                                           := '0';
        Ev_BcStartRefused : in    std_logic                                           := '0';
        Ev_BcRoleErr      : in    std_logic                                           := '0';
        -- Configuration and command of the BM
        Cfg_BmEn          : out   std_logic;
        Cfg_BmFilter      : out   std_logic;
        Cfg_BmOutside     : out   std_logic;
        Cfg_BmActivity    : out   std_logic;
        Cfg_BmTimeout     : out   std_logic_vector(15 downto 0);
        Cfg_BmRingBase    : out   std_logic_vector(12 downto 0);
        Cfg_BmRingSize    : out   std_logic_vector(13 downto 0);
        Cfg_BmFilterBase  : out   std_logic_vector(12 downto 0);
        Cfg_BmRdIdx       : out   std_logic_vector(12 downto 0);
        Cfg_BmIrqLevel    : out   std_logic_vector(12 downto 0);
        Cmd_BmLostClr     : out   std_logic;
        -- State and events of the BM; '0' without the BM (HI-CF-05)
        Stat_BmActive     : in    std_logic                                           := '0';
        Stat_BmWrIdx      : in    std_logic_vector(12 downto 0)                       := (others => '0');
        Stat_BmLost       : in    std_logic_vector(15 downto 0)                       := (others => '0');
        Stat_BmSeq        : in    std_logic_vector(15 downto 0)                       := (others => '0');
        Ev_BmRecord       : in    std_logic                                           := '0';
        Ev_BmOverflow     : in    std_logic                                           := '0';
        Ev_BmLevel        : in    std_logic                                           := '0';
        -- Configuration and commands of DB-1
        Cfg_DbtEn         : out   std_logic;
        Cfg_DbtM1En       : out   std_logic;
        Cfg_DbtM1Sa       : out   std_logic_vector(4 downto 0);
        Cfg_DbtRingBase   : out   std_logic_vector(12 downto 0);
        Cfg_DbtRingSize   : out   std_logic_vector(13 downto 0);
        Cfg_DbtRdIdx      : out   std_logic_vector(12 downto 0);
        Cfg_DbtAcqBase    : out   std_logic_vector(12 downto 0);
        Cfg_DbtAcqSize    : out   std_logic_vector(11 downto 0);
        Cfg_DbtAcqQos     : out   std_logic;
        Cfg_DbtAcqMode    : out   std_logic;
        Cmd_DbtAcqSubmit  : out   std_logic;
        Cmd_DbtAcqReset   : out   std_logic;
        Cmd_DbtClr        : out   std_logic;
        -- State and events of DB-1; '0' without DB-1 (HI-CF-06)
        Stat_DbtActive    : in    std_logic                                           := '0';
        Stat_DbtDtdPend   : in    std_logic                                           := '0';
        Stat_DbtDistRes   : in    std_logic_vector(2 downto 0)                        := (others => '0');
        Stat_DbtAcqState  : in    std_logic_vector(1 downto 0)                        := (others => '0');
        Stat_DbtAcqResult : in    std_logic_vector(3 downto 0)                        := (others => '0');
        Stat_DbtLate      : in    std_logic                                           := '0';
        Stat_DbtDed       : in    std_logic                                           := '0';
        Stat_DbtRefused   : in    std_logic                                           := '0';
        Stat_DbtDtcCount  : in    std_logic_vector(7 downto 0)                        := (others => '0');
        Stat_DbtAbc       : in    std_logic_vector(7 downto 0)                        := (others => '0');
        Stat_DbtFrames    : in    std_logic_vector(7 downto 0)                        := (others => '0');
        Stat_DbtWrIdx     : in    std_logic_vector(12 downto 0)                       := (others => '0');
        Stat_DbtLost      : in    std_logic_vector(15 downto 0)                       := (others => '0');
        Ev_DbtBlock       : in    std_logic                                           := '0';
        Ev_DbtLengthError : in    std_logic                                           := '0';
        Ev_DbtAcqDone     : in    std_logic                                           := '0';
        Ev_DbtReset       : in    std_logic                                           := '0';
        Ev_DbtOverflow    : in    std_logic                                           := '0'
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture struct of o1553_host is

    -- The clock frequency of the codec and of the RT (HI-CF-01)
    constant ClkOk_c : boolean := checkClkFreq(ClkFreq_g);

    signal RstI         : std_logic;
    signal RbAddr       : std_logic_vector(15 downto 0);
    signal RbWr         : std_logic;
    signal RbByteEna    : std_logic_vector(3 downto 0);
    signal RbWrData     : std_logic_vector(31 downto 0);
    signal RbRd         : std_logic;
    signal RbRdData     : std_logic_vector(31 downto 0);
    signal RbRdValid    : std_logic;
    signal RegWr        : std_logic;
    signal RegRd        : std_logic;
    signal RegRdData    : std_logic_vector(31 downto 0);
    signal RegRdValid   : std_logic;
    signal HstWr        : std_logic;
    signal HstRd        : std_logic;
    signal HstRdValid   : std_logic;
    signal HstRdData    : std_logic_vector(15 downto 0);
    signal InitDone     : std_logic;
    signal ScrubEnable  : std_logic;
    signal ScrubPass    : std_logic;
    signal ScrubOverrun : std_logic;
    signal EccSec       : std_logic_vector(2 downto 0);
    signal EccDed       : std_logic_vector(2 downto 0);
    signal Tick         : std_logic;
    signal TimeCnt      : unsigned(31 downto 0);
    signal TimeTag      : std_logic_vector(31 downto 0);

begin

    assert ScrubPeriod_g = 0.0 or ScrubPeriod_g >= 1.0e-3
        report "o1553_host: ScrubPeriod_g must be 0.0 or at least 1.0e-3 s"
        severity failure;

    -- Reset synchroniser (HI-TB-01)
    i_rst : entity olo.olo_base_reset_gen
        generic map (
            AsyncResetOutput_g => false,
            SyncTmr_g          => true
        )
        port map (
            Clk    => Clk,
            RstOut => RstI,
            RstIn  => RstIn
        );

    Rst <= RstI;

    -- Host port (HI-1); a read with a double error is answered by the read time-out (HI-HP-05)
    i_axi : entity olo.olo_axi_lite_slave
        generic map (
            AxiAddrWidth_g    => 16,
            AxiDataWidth_g    => 32,
            ReadTimeoutClks_g => HostReadTimeout_c
        )
        port map (
            Clk               => Clk,
            Rst               => RstI,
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
            Rb_Addr           => RbAddr,
            Rb_Wr             => RbWr,
            Rb_ByteEna        => RbByteEna,
            Rb_WrData         => RbWrData,
            Rb_Rd             => RbRd,
            Rb_RdData         => RbRdData,
            Rb_RdValid        => RbRdValid
        );

    -- Address decode: bit 15 selects the memory window; a memory write needs both byte enables of bits
    -- 15 to 0 (HI-HP-03)
    RegWr <= RbWr and not RbAddr(15);
    RegRd <= RbRd and not RbAddr(15);
    HstWr <= RbWr and RbAddr(15) and RbByteEna(1) and RbByteEna(0);
    HstRd <= RbRd and RbAddr(15);

    RbRdValid <= RegRdValid or HstRdValid;
    RbRdData  <= x"0000" & HstRdData when HstRdValid = '1' else RegRdData;

    -- Buffer memory (HI-3)
    i_mem : entity work.o1553_host_mem
        generic map (
            ClkFreq_g      => ClkFreq_g,
            RamRdLatency_g => RamRdLatency_g,
            EccPipeline_g  => EccPipeline_g,
            ScrubPeriod_g  => ScrubPeriod_g
        )
        port map (
            Clk               => Clk,
            Rst               => RstI,
            Mem_Req_Valid     => Mem_Req_Valid,
            Mem_Req_Ready     => Mem_Req_Ready,
            Mem_Req_Addr      => Mem_Req_Addr,
            Mem_Req_Write     => Mem_Req_Write,
            Mem_Req_WrData    => Mem_Req_WrData,
            Mem_Rsp_Valid     => Mem_Rsp_Valid,
            Mem_Rsp_Data      => Mem_Rsp_Data,
            Mem_Rsp_Ded       => Mem_Rsp_Ded,
            Mem_InitDone      => InitDone,
            BcMem_Req_Valid   => BcMem_Req_Valid,
            BcMem_Req_Ready   => BcMem_Req_Ready,
            BcMem_Req_Addr    => BcMem_Req_Addr,
            BcMem_Req_Write   => BcMem_Req_Write,
            BcMem_Req_WrData  => BcMem_Req_WrData,
            BcMem_Rsp_Valid   => BcMem_Rsp_Valid,
            BcMem_Rsp_Data    => BcMem_Rsp_Data,
            BcMem_Rsp_Ded     => BcMem_Rsp_Ded,
            BmMem_Req_Valid   => BmMem_Req_Valid,
            BmMem_Req_Ready   => BmMem_Req_Ready,
            BmMem_Req_Addr    => BmMem_Req_Addr,
            BmMem_Req_Write   => BmMem_Req_Write,
            BmMem_Req_WrData  => BmMem_Req_WrData,
            BmMem_Rsp_Valid   => BmMem_Rsp_Valid,
            BmMem_Rsp_Data    => BmMem_Rsp_Data,
            BmMem_Rsp_Ded     => BmMem_Rsp_Ded,
            DbtMem_Req_Valid  => DbtMem_Req_Valid,
            DbtMem_Req_Ready  => DbtMem_Req_Ready,
            DbtMem_Req_Addr   => DbtMem_Req_Addr,
            DbtMem_Req_Write  => DbtMem_Req_Write,
            DbtMem_Req_WrData => DbtMem_Req_WrData,
            DbtMem_Rsp_Valid  => DbtMem_Rsp_Valid,
            DbtMem_Rsp_Data   => DbtMem_Rsp_Data,
            DbtMem_Rsp_Ded    => DbtMem_Rsp_Ded,
            Hst_Wr            => HstWr,
            Hst_Rd            => HstRd,
            Hst_Addr          => RbAddr(14 downto 2),
            Hst_WrData        => RbWrData(15 downto 0),
            Hst_RdValid       => HstRdValid,
            Hst_RdData        => HstRdData,
            ErrInj_BitFlip    => ErrInj_BitFlip,
            ErrInj_Valid      => ErrInj_Valid,
            Scrub_Enable      => ScrubEnable,
            Scrub_PassDone    => ScrubPass,
            Scrub_Overrun     => ScrubOverrun,
            Ecc_Sec           => EccSec,
            Ecc_Ded           => EccDed
        );

    Mem_InitDone <= InitDone;

    -- Register file, event log, interrupts and EDAC monitor (HI-2, HI-4, HI-5)
    i_regs : entity work.o1553_host_regs
        generic map (
            ClkFreq_g          => ClkFreq_g,
            IncludeBc_g        => IncludeBc_g,
            AllowOpenProfile_g => AllowOpenProfile_g,
            IncludeBm_g        => IncludeBm_g,
            IncludeDbt_g       => IncludeDbt_g
        )
        port map (
            Clk               => Clk,
            Rst               => RstI,
            Reg_Addr          => RbAddr(14 downto 0),
            Reg_Wr            => RegWr,
            Reg_ByteEna       => RbByteEna,
            Reg_WrData        => RbWrData,
            Reg_Rd            => RegRd,
            Reg_RdData        => RegRdData,
            Reg_RdValid       => RegRdValid,
            Irq               => Irq,
            Mem_InitDone      => InitDone,
            Scrub_Enable      => ScrubEnable,
            Scrub_PassDone    => ScrubPass,
            Scrub_Overrun     => ScrubOverrun,
            Ecc_Sec           => EccSec,
            Ecc_Ded           => EccDed,
            Ecc_DedEvent      => Ecc_DedEvent,
            Log_WrIdx         => Log_WrIdx,
            Log_Push          => Log_Push,
            Log_Irq           => Log_Irq,
            Time_Tag          => TimeTag,
            Rt_TimeSync       => Rt_TimeSync,
            Rt_FrameSync      => Rt_FrameSync,
            Rt_SyncData       => Rt_SyncData,
            Rt_ResetReq       => Rt_ResetReq,
            Rt_SelfTestReq    => Rt_SelfTestReq,
            Cfg_RtEn          => Cfg_RtEn,
            Cfg_BcstEn        => Cfg_BcstEn,
            Cfg_IllegalEn     => Cfg_IllegalEn,
            Cfg_LogErrors     => Cfg_LogErrors,
            Cfg_RespTime      => Cfg_RespTime,
            Cfg_ServiceReq    => Cfg_ServiceReq,
            Cfg_Busy          => Cfg_Busy,
            Cfg_SubsysFlag    => Cfg_SubsysFlag,
            Cfg_TermFlag      => Cfg_TermFlag,
            Cfg_Vector        => Cfg_Vector,
            Cfg_BitHost       => Cfg_BitHost,
            Cfg_BitClr        => Cfg_BitClr,
            Cfg_WrapEn        => Cfg_WrapEn,
            Cfg_TimeEn        => Cfg_TimeEn,
            Cfg_FrameEn       => Cfg_FrameEn,
            Cfg_HealthEn      => Cfg_HealthEn,
            Cfg_HealthSet     => Cfg_HealthSet,
            Cfg_AddrCheck     => Cfg_AddrCheck,
            Stat_Addr         => Stat_Addr,
            Stat_AddrValid    => Stat_AddrValid,
            Stat_AddrErr      => Stat_AddrErr,
            Stat_StatusWord   => Stat_StatusWord,
            Stat_LastCmd      => Stat_LastCmd,
            Stat_Bit          => Stat_Bit,
            Stat_TfInhibit    => Stat_TfInhibit,
            Stat_Health       => Stat_Health,
            Stat_Frame        => Stat_Frame,
            Stat_TxInUse      => Stat_TxInUse,
            Stat_TxInUseSa    => Stat_TxInUseSa,
            Stat_TxInUseBuf   => Stat_TxInUseBuf,
            Stat_TxInUsePend  => Stat_TxInUsePend,
            Stat_MsgActive    => Stat_MsgActive,
            Cfg_BusEn         => Cfg_BusEn,
            Cfg_MonEn         => Cfg_MonEn,
            Stat_TxEn         => Stat_TxEn,
            Stat_Shutdown     => Stat_Shutdown,
            Stat_FailSafe     => Stat_FailSafe,
            Cfg_BcProfile     => Cfg_BcProfile,
            Cfg_BcTimeSync    => Cfg_BcTimeSync,
            Cfg_BcTickSrc     => Cfg_BcTickSrc,
            Cfg_BcFrames      => Cfg_BcFrames,
            Cfg_BcFrameTime   => Cfg_BcFrameTime,
            Cfg_BcTickTimeout => Cfg_BcTickTimeout,
            Cfg_BcTsDelay     => Cfg_BcTsDelay,
            Cfg_BcLatchTime   => Cfg_BcLatchTime,
            Cfg_BcTimeout     => Cfg_BcTimeout,
            Cfg_BcGap         => Cfg_BcGap,
            Cfg_BcFrameTable  => Cfg_BcFrameTable,
            Cfg_BcStatusTable => Cfg_BcStatusTable,
            Cfg_BcRtBus       => Cfg_BcRtBus,
            Cfg_BcFrameRsvd   => Cfg_BcFrameRsvd,
            Cmd_BcStart       => Cmd_BcStart,
            Cmd_BcStop        => Cmd_BcStop,
            Cmd_BcTick        => Cmd_BcTick,
            Cmd_BcFsClr       => Cmd_BcFsClr,
            Stat_BcActive     => Stat_BcActive,
            Stat_BcState      => Stat_BcState,
            Stat_BcFrameNum   => Stat_BcFrameNum,
            Stat_BcFrameCount => Stat_BcFrameCount,
            Ev_BcFrame        => Ev_BcFrame,
            Ev_BcBusy         => Ev_BcBusy,
            Ev_BcNotSent      => Ev_BcNotSent,
            Ev_BcLate         => Ev_BcLate,
            Ev_BcTickMissing  => Ev_BcTickMissing,
            Ev_BcTickEarly    => Ev_BcTickEarly,
            Ev_BcListEnd      => Ev_BcListEnd,
            Ev_BcStopped      => Ev_BcStopped,
            Ev_BcStartRefused => Ev_BcStartRefused,
            Ev_BcRoleErr      => Ev_BcRoleErr,
            Cfg_BmEn          => Cfg_BmEn,
            Cfg_BmFilter      => Cfg_BmFilter,
            Cfg_BmOutside     => Cfg_BmOutside,
            Cfg_BmActivity    => Cfg_BmActivity,
            Cfg_BmTimeout     => Cfg_BmTimeout,
            Cfg_BmRingBase    => Cfg_BmRingBase,
            Cfg_BmRingSize    => Cfg_BmRingSize,
            Cfg_BmFilterBase  => Cfg_BmFilterBase,
            Cfg_BmRdIdx       => Cfg_BmRdIdx,
            Cfg_BmIrqLevel    => Cfg_BmIrqLevel,
            Cmd_BmLostClr     => Cmd_BmLostClr,
            Stat_BmActive     => Stat_BmActive,
            Stat_BmWrIdx      => Stat_BmWrIdx,
            Stat_BmLost       => Stat_BmLost,
            Stat_BmSeq        => Stat_BmSeq,
            Ev_BmRecord       => Ev_BmRecord,
            Ev_BmOverflow     => Ev_BmOverflow,
            Ev_BmLevel        => Ev_BmLevel,
            Cfg_DbtEn         => Cfg_DbtEn,
            Cfg_DbtM1En       => Cfg_DbtM1En,
            Cfg_DbtM1Sa       => Cfg_DbtM1Sa,
            Cfg_DbtRingBase   => Cfg_DbtRingBase,
            Cfg_DbtRingSize   => Cfg_DbtRingSize,
            Cfg_DbtRdIdx      => Cfg_DbtRdIdx,
            Cfg_DbtAcqBase    => Cfg_DbtAcqBase,
            Cfg_DbtAcqSize    => Cfg_DbtAcqSize,
            Cfg_DbtAcqQos     => Cfg_DbtAcqQos,
            Cfg_DbtAcqMode    => Cfg_DbtAcqMode,
            Cmd_DbtAcqSubmit  => Cmd_DbtAcqSubmit,
            Cmd_DbtAcqReset   => Cmd_DbtAcqReset,
            Cmd_DbtClr        => Cmd_DbtClr,
            Stat_DbtActive    => Stat_DbtActive,
            Stat_DbtDtdPend   => Stat_DbtDtdPend,
            Stat_DbtDistRes   => Stat_DbtDistRes,
            Stat_DbtAcqState  => Stat_DbtAcqState,
            Stat_DbtAcqResult => Stat_DbtAcqResult,
            Stat_DbtLate      => Stat_DbtLate,
            Stat_DbtDed       => Stat_DbtDed,
            Stat_DbtRefused   => Stat_DbtRefused,
            Stat_DbtDtcCount  => Stat_DbtDtcCount,
            Stat_DbtAbc       => Stat_DbtAbc,
            Stat_DbtFrames    => Stat_DbtFrames,
            Stat_DbtWrIdx     => Stat_DbtWrIdx,
            Stat_DbtLost      => Stat_DbtLost,
            Ev_DbtBlock       => Ev_DbtBlock,
            Ev_DbtLengthError => Ev_DbtLengthError,
            Ev_DbtAcqDone     => Ev_DbtAcqDone,
            Ev_DbtReset       => Ev_DbtReset,
            Ev_DbtOverflow    => Ev_DbtOverflow
        );

    -- Time base (HI-TB-02): one tick per microsecond, exact at an integer multiple of 2 MHz
    i_tick : entity olo.olo_base_strobe_gen
        generic map (
            FreqClkHz_g    => ClkFreq_g,
            FreqStrobeHz_g => 1.0e6
        )
        port map (
            Clk       => Clk,
            Rst       => RstI,
            Out_Valid => Tick
        );

    p_time : process (Clk) is
    begin
        if rising_edge(Clk) then
            if Tick = '1' then
                TimeCnt <= TimeCnt + 1;
            end if;
            if RstI = '1' then
                TimeCnt <= (others => '0');
            end if;
        end if;
    end process;

    TimeTag  <= std_logic_vector(TimeCnt);
    Time_Tag <= TimeTag;

end architecture;
