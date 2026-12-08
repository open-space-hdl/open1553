---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Register file of the Open1553 host interface (HI-2, HI-4) with the EDAC monitor (HI-5): configuration
-- of the RT, the BC, the BM and the codec, commands, status, the indices of the event log, the interrupt flags and
-- the error counters of the buffer memory. The addresses and fields come from the generated o1553_regs_pkg.
--
-- Documentation: hdl/o1553_host/docs/architecture.md (sections 3, 6 and 7), docs/register_map.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library olo;

library work;
    use work.o1553_host_pkg.all;
    use work.o1553_regs_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_host_regs is
    generic (
        ClkFreq_g          : real;
        IncludeBc_g        : boolean := false;
        AllowOpenProfile_g : boolean := false;
        IncludeBm_g        : boolean := false;
        IncludeDbt_g       : boolean := false
    );
    port (
        Clk               : in    std_logic;
        Rst               : in    std_logic;
        -- Register accesses of the host port (address bits 14 to 0)
        Reg_Addr          : in    std_logic_vector(14 downto 0);
        Reg_Wr            : in    std_logic;
        Reg_ByteEna       : in    std_logic_vector(3 downto 0);
        Reg_WrData        : in    std_logic_vector(31 downto 0);
        Reg_Rd            : in    std_logic;
        Reg_RdData        : out   std_logic_vector(31 downto 0);
        Reg_RdValid       : out   std_logic;
        Irq               : out   std_logic;
        -- Buffer memory
        Mem_InitDone      : in    std_logic;
        Scrub_Enable      : out   std_logic;
        Scrub_PassDone    : in    std_logic;
        Scrub_Overrun     : in    std_logic;
        Ecc_Sec           : in    std_logic_vector(2 downto 0);
        Ecc_Ded           : in    std_logic_vector(2 downto 0);
        Ecc_DedEvent      : out   std_logic;
        -- Event log and time base
        Log_WrIdx         : out   std_logic_vector(7 downto 0);
        Log_Push          : in    std_logic;
        Log_Irq           : in    std_logic;
        Time_Tag          : in    std_logic_vector(31 downto 0);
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
        -- Configuration and commands of the BC (o1553_bc architecture sections 3.1 and 3.2)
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
        -- State and events of the BC (o1553_bc architecture section 3.3)
        Stat_BcActive     : in    std_logic;
        Stat_BcState      : in    std_logic_vector(1 downto 0);
        Stat_BcFrameNum   : in    std_logic_vector(7 downto 0);
        Stat_BcFrameCount : in    std_logic_vector(15 downto 0);
        Ev_BcFrame        : in    std_logic;
        Ev_BcBusy         : in    std_logic;
        Ev_BcNotSent      : in    std_logic;
        Ev_BcLate         : in    std_logic;
        Ev_BcTickMissing  : in    std_logic;
        Ev_BcTickEarly    : in    std_logic;
        Ev_BcListEnd      : in    std_logic;
        Ev_BcStopped      : in    std_logic;
        Ev_BcStartRefused : in    std_logic;
        Ev_BcRoleErr      : in    std_logic;
        -- Configuration and command of the BM (o1553_bm architecture section 3.1)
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
        -- State and events of the BM (o1553_bm architecture section 3.2)
        Stat_BmActive     : in    std_logic;
        Stat_BmWrIdx      : in    std_logic_vector(12 downto 0);
        Stat_BmLost       : in    std_logic_vector(15 downto 0);
        Stat_BmSeq        : in    std_logic_vector(15 downto 0);
        Ev_BmRecord       : in    std_logic;
        Ev_BmOverflow     : in    std_logic;
        Ev_BmLevel        : in    std_logic;
        -- Configuration and commands of DB-1 (o1553_dbt architecture sections 3.1 and 3.2)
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
        -- State and events of DB-1 (o1553_dbt architecture section 3.3)
        Stat_DbtActive    : in    std_logic;
        Stat_DbtDtdPend   : in    std_logic;
        Stat_DbtDistRes   : in    std_logic_vector(2 downto 0);
        Stat_DbtAcqState  : in    std_logic_vector(1 downto 0);
        Stat_DbtAcqResult : in    std_logic_vector(3 downto 0);
        Stat_DbtLate      : in    std_logic;
        Stat_DbtDed       : in    std_logic;
        Stat_DbtRefused   : in    std_logic;
        Stat_DbtDtcCount  : in    std_logic_vector(7 downto 0);
        Stat_DbtAbc       : in    std_logic_vector(7 downto 0);
        Stat_DbtFrames    : in    std_logic_vector(7 downto 0);
        Stat_DbtWrIdx     : in    std_logic_vector(12 downto 0);
        Stat_DbtLost      : in    std_logic_vector(15 downto 0);
        Ev_DbtBlock       : in    std_logic;
        Ev_DbtLengthError : in    std_logic;
        Ev_DbtAcqDone     : in    std_logic;
        Ev_DbtReset       : in    std_logic;
        Ev_DbtOverflow    : in    std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_host_regs is

    -- Writable bits of CONTROL and DBT_CONTROL
    constant ControlMask_c    : std_logic_vector(31 downto 0) := x"000F033F";
    constant DbtControlMask_c : std_logic_vector(12 downto 0) := "1111100000011";

    -- Interrupt flags
    constant Flags_c : positive := IrqFlagsDbtOverflow_c + 1;

    type TwoProcess_r is record
        -- Configuration
        Control       : std_logic_vector(31 downto 0);
        RespTime      : std_logic_vector(15 downto 0);
        TermCond      : std_logic_vector(3 downto 0);
        Vector        : std_logic_vector(15 downto 0);
        BitHost       : std_logic_vector(7 downto 0);
        -- Command pulses
        AddrCheck     : std_logic;
        EccClr        : std_logic;
        BitClr        : std_logic_vector(7 downto 0);
        HealthSet     : std_logic_vector(15 downto 0);
        -- Configuration and command pulses of the BC
        BcControl     : std_logic_vector(3 downto 0);
        BcFrames      : std_logic_vector(8 downto 0);
        BcFrameTime   : std_logic_vector(19 downto 0);
        BcTickTimeout : std_logic_vector(23 downto 0);
        BcTsDelay     : std_logic_vector(15 downto 0);
        BcLatchTime   : std_logic_vector(9 downto 0);
        BcTimeout     : std_logic_vector(15 downto 0);
        BcGap         : std_logic_vector(15 downto 0);
        BcFrameTable  : std_logic_vector(12 downto 0);
        BcStatusTable : std_logic_vector(7 downto 0);
        BcRtBus       : std_logic_vector(31 downto 0);
        BcFrameRsvd   : std_logic_vector(7 downto 0);
        BcStart       : std_logic;
        BcStop        : std_logic;
        BcTick        : std_logic;
        BcFsClr       : std_logic_vector(1 downto 0);
        -- Configuration and command pulse of the BM
        BmControl     : std_logic_vector(3 downto 0);
        BmTimeout     : std_logic_vector(15 downto 0);
        BmRingBase    : std_logic_vector(12 downto 0);
        BmRingSize    : std_logic_vector(13 downto 0);
        BmFilterBase  : std_logic_vector(12 downto 8);
        BmRdIdx       : std_logic_vector(12 downto 0);
        BmIrqLevel    : std_logic_vector(12 downto 0);
        BmLostClr     : std_logic;
        -- Configuration and command pulses of DB-1
        DbtControl    : std_logic_vector(12 downto 0);
        DbtRingBase   : std_logic_vector(12 downto 0);
        DbtRingSize   : std_logic_vector(13 downto 0);
        DbtRdIdx      : std_logic_vector(12 downto 0);
        DbtAcqBase    : std_logic_vector(12 downto 0);
        DbtAcqSubmit  : std_logic_vector(13 downto 0);
        DbtSubmit     : std_logic;
        DbtAcqReset   : std_logic;
        DbtClr        : std_logic;
        -- Event log and interrupts
        WrIdx         : unsigned(7 downto 0);
        RdIdx         : std_logic_vector(7 downto 0);
        Flags         : std_logic_vector(Flags_c - 1 downto 0);
        Enable        : std_logic_vector(Flags_c - 1 downto 0);
        BitLast       : std_logic_vector(7 downto 0);
        SyncData      : std_logic_vector(15 downto 0);
        Passes        : unsigned(15 downto 0);
        Irq           : std_logic;
        -- Read response
        RdData        : std_logic_vector(31 downto 0);
        RdValid       : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;

    signal EccRdEna   : std_logic;
    signal EccRdChan  : std_logic_vector(1 downto 0);
    signal EccRdSec   : std_logic_vector(15 downto 0);
    signal EccRdDed   : std_logic_vector(15 downto 0);
    signal EccRdValid : std_logic;
    signal EccEvtSec  : std_logic;
    signal EccEvtDed  : std_logic;

    function toSl (b : boolean) return std_logic is
    begin
        if b then
            return '1';
        else
            return '0';
        end if;
    end function;

    -- Bit mask of the enabled bytes
    function byteMask (be : std_logic_vector(3 downto 0)) return std_logic_vector is
        variable Mask_v : std_logic_vector(31 downto 0);
    begin

        for i in 0 to 3 loop
            Mask_v(8 * i + 7 downto 8 * i) := (others => be(i));
        end loop;

        return Mask_v;
    end function;

begin

    p_comb : process (all) is
        variable v       : TwoProcess_r;
        variable Addr_v  : natural range 0 to 2 ** 15 - 1;
        variable Mask_v  : std_logic_vector(31 downto 0);
        variable Ones_v  : std_logic_vector(31 downto 0);
        variable Img_v   : std_logic_vector(31 downto 0);
        variable Rd_v    : std_logic_vector(31 downto 0);
        variable Set_v   : std_logic_vector(Flags_c - 1 downto 0);
        variable Clear_v : std_logic_vector(Flags_c - 1 downto 0);
    begin
        v             := r;
        v.AddrCheck   := '0';
        v.EccClr      := '0';
        v.BitClr      := (others => '0');
        v.HealthSet   := (others => '0');
        v.BcStart     := '0';
        v.BcStop      := '0';
        v.BcTick      := '0';
        v.BcFsClr     := (others => '0');
        v.BmLostClr   := '0';
        v.DbtSubmit   := '0';
        v.DbtAcqReset := '0';
        v.DbtClr      := '0';
        v.RdValid     := '0';

        Addr_v  := to_integer(unsigned(Reg_Addr(14 downto 2) & "00"));
        Mask_v  := byteMask(Reg_ByteEna);
        Ones_v  := Reg_WrData and Mask_v;
        Clear_v := (others => '0');

        -- Writes: RW with byte enables, W1, W1C and W1S with the written ones (HI-RF-01, HI-RF-04)
        if Reg_Wr = '1' then

            case Addr_v is

                when RegControl_c =>
                    v.Control := ((r.Control and not Mask_v) or Ones_v) and ControlMask_c;

                when RegCommand_c =>
                    v.AddrCheck := Ones_v(CommandAddrCheck_c);
                    v.EccClr    := Ones_v(CommandEccClr_c);

                when RegRespTime_c =>
                    Img_v      := x"0000" & r.RespTime;
                    Img_v      := (Img_v and not Mask_v) or Ones_v;
                    v.RespTime := Img_v(RespTimeRespTimeHi_c downto RespTimeRespTimeLo_c);

                when RegTermCond_c =>
                    Img_v      := x"0000000" & r.TermCond;
                    Img_v      := (Img_v and not Mask_v) or Ones_v;
                    v.TermCond := Img_v(TermCondTermFlag_c downto TermCondServiceReq_c);

                when RegVector_c =>
                    Img_v    := x"0000" & r.Vector;
                    Img_v    := (Img_v and not Mask_v) or Ones_v;
                    v.Vector := Img_v(VectorVectorHi_c downto VectorVectorLo_c);

                when RegBit_c =>
                    v.BitClr  := Ones_v(BitFaultsHi_c downto BitFaultsLo_c);
                    Img_v     := x"0000" & r.BitHost & x"00";
                    Img_v     := (Img_v and not Mask_v) or Ones_v;
                    v.BitHost := Img_v(BitHostHi_c downto BitHostLo_c);

                when RegHealth_c =>
                    v.HealthSet := Ones_v(HealthHealthHi_c downto HealthHealthLo_c);

                when RegLogRdIdx_c =>
                    Img_v   := x"000000" & r.RdIdx;
                    Img_v   := (Img_v and not Mask_v) or Ones_v;
                    v.RdIdx := Img_v(LogRdIdxRdIdxHi_c downto LogRdIdxRdIdxLo_c);

                when RegIrqFlags_c =>
                    Clear_v := Ones_v(Flags_c - 1 downto 0);

                when RegIrqEnable_c =>
                    Img_v    := (31 downto Flags_c => '0') & r.Enable;
                    Img_v    := (Img_v and not Mask_v) or Ones_v;
                    v.Enable := Img_v(Flags_c - 1 downto 0);

                -- BC (HI-RF-06, HI-RF-07)
                when RegBcControl_c =>
                    Img_v       := x"0000000" & r.BcControl;
                    Img_v       := (Img_v and not Mask_v) or Ones_v;
                    v.BcControl := Img_v(BcControlTickSrc_c downto BcControlProfileLo_c);

                when RegBcFrames_c =>
                    Img_v      := (31 downto 9 => '0') & r.BcFrames;
                    Img_v      := (Img_v and not Mask_v) or Ones_v;
                    v.BcFrames := Img_v(BcFramesNHi_c downto BcFramesNLo_c);

                when RegBcFrameTime_c =>
                    Img_v         := x"000" & r.BcFrameTime;
                    Img_v         := (Img_v and not Mask_v) or Ones_v;
                    v.BcFrameTime := Img_v(BcFrameTimeDHi_c downto BcFrameTimeDLo_c);

                when RegBcTickTimeout_c =>
                    Img_v           := x"00" & r.BcTickTimeout;
                    Img_v           := (Img_v and not Mask_v) or Ones_v;
                    v.BcTickTimeout := Img_v(BcTickTimeoutTimeoutHi_c downto BcTickTimeoutTimeoutLo_c);

                when RegBcTsDelay_c =>
                    Img_v       := x"0000" & r.BcTsDelay;
                    Img_v       := (Img_v and not Mask_v) or Ones_v;
                    v.BcTsDelay := Img_v(BcTsDelayDelayHi_c downto BcTsDelayDelayLo_c);

                when RegBcLatchTime_c =>
                    Img_v         := (31 downto 10 => '0') & r.BcLatchTime;
                    Img_v         := (Img_v and not Mask_v) or Ones_v;
                    v.BcLatchTime := Img_v(BcLatchTimeLatchTimeHi_c downto BcLatchTimeLatchTimeLo_c);

                when RegBcTimeout_c =>
                    Img_v       := x"0000" & r.BcTimeout;
                    Img_v       := (Img_v and not Mask_v) or Ones_v;
                    v.BcTimeout := Img_v(BcTimeoutTimeoutHi_c downto BcTimeoutTimeoutLo_c);

                when RegBcGap_c =>
                    Img_v   := x"0000" & r.BcGap;
                    Img_v   := (Img_v and not Mask_v) or Ones_v;
                    v.BcGap := Img_v(BcGapGapHi_c downto BcGapGapLo_c);

                when RegBcTables_c =>
                    Img_v           := x"00" & r.BcStatusTable & "000" & r.BcFrameTable;
                    Img_v           := (Img_v and not Mask_v) or Ones_v;
                    v.BcFrameTable  := Img_v(BcTablesFrameTableHi_c downto BcTablesFrameTableLo_c);
                    v.BcStatusTable := Img_v(BcTablesStatusTableHi_c downto BcTablesStatusTableLo_c);

                when RegBcRtBus_c =>
                    v.BcRtBus := (r.BcRtBus and not Mask_v) or Ones_v;

                when RegBcFrameRsvd_c =>
                    Img_v         := x"000000" & r.BcFrameRsvd;
                    Img_v         := (Img_v and not Mask_v) or Ones_v;
                    v.BcFrameRsvd := Img_v(BcFrameRsvdRsvdHi_c downto BcFrameRsvdRsvdLo_c);

                when RegBcCommand_c =>
                    v.BcStart := Ones_v(BcCommandStart_c);
                    v.BcStop  := Ones_v(BcCommandStop_c);
                    v.BcTick  := Ones_v(BcCommandTick_c);
                    v.BcFsClr := Ones_v(BcCommandFsClrHi_c downto BcCommandFsClrLo_c);

                -- BM (HI-RF-09, HI-RF-10)
                when RegBmControl_c =>
                    Img_v       := x"0000000" & r.BmControl;
                    Img_v       := (Img_v and not Mask_v) or Ones_v;
                    v.BmControl := Img_v(BmControlActivity_c downto BmControlEn_c);

                when RegBmCommand_c =>
                    v.BmLostClr := Ones_v(BmCommandLostClr_c);

                when RegBmTimeout_c =>
                    Img_v       := x"0000" & r.BmTimeout;
                    Img_v       := (Img_v and not Mask_v) or Ones_v;
                    v.BmTimeout := Img_v(BmTimeoutTimeoutHi_c downto BmTimeoutTimeoutLo_c);

                when RegBmRingBase_c =>
                    Img_v        := (31 downto 13 => '0') & r.BmRingBase;
                    Img_v        := (Img_v and not Mask_v) or Ones_v;
                    v.BmRingBase := Img_v(BmRingBaseBaseHi_c downto BmRingBaseBaseLo_c);

                when RegBmRingSize_c =>
                    Img_v        := (31 downto 14 => '0') & r.BmRingSize;
                    Img_v        := (Img_v and not Mask_v) or Ones_v;
                    v.BmRingSize := Img_v(BmRingSizeSizeHi_c downto BmRingSizeSizeLo_c);

                when RegBmFilterBase_c =>
                    Img_v          := (31 downto 13 => '0') & r.BmFilterBase & x"00";
                    Img_v          := (Img_v and not Mask_v) or Ones_v;
                    v.BmFilterBase := Img_v(BmFilterBaseBaseHi_c downto BmFilterBaseBaseLo_c);

                when RegBmReadIndex_c =>
                    Img_v     := (31 downto 13 => '0') & r.BmRdIdx;
                    Img_v     := (Img_v and not Mask_v) or Ones_v;
                    v.BmRdIdx := Img_v(BmReadIndexRdIdxHi_c downto BmReadIndexRdIdxLo_c);

                when RegBmIrqLevel_c =>
                    Img_v        := (31 downto 13 => '0') & r.BmIrqLevel;
                    Img_v        := (Img_v and not Mask_v) or Ones_v;
                    v.BmIrqLevel := Img_v(BmIrqLevelLevelHi_c downto BmIrqLevelLevelLo_c);

                -- DB-1 (HI-RF-12, HI-RF-13)
                when RegDbtControl_c =>
                    Img_v        := (31 downto 13 => '0') & r.DbtControl;
                    Img_v        := (Img_v and not Mask_v) or Ones_v;
                    v.DbtControl := Img_v(12 downto 0) and DbtControlMask_c;

                when RegDbtCommand_c =>
                    v.DbtAcqReset := Ones_v(DbtCommandAcqReset_c);
                    v.DbtClr      := Ones_v(DbtCommandClr_c);

                when RegDbtRingBase_c =>
                    Img_v         := (31 downto 13 => '0') & r.DbtRingBase;
                    Img_v         := (Img_v and not Mask_v) or Ones_v;
                    v.DbtRingBase := Img_v(DbtRingBaseBaseHi_c downto DbtRingBaseBaseLo_c);

                when RegDbtRingSize_c =>
                    Img_v         := (31 downto 14 => '0') & r.DbtRingSize;
                    Img_v         := (Img_v and not Mask_v) or Ones_v;
                    v.DbtRingSize := Img_v(DbtRingSizeSizeHi_c downto DbtRingSizeSizeLo_c);

                when RegDbtReadIndex_c =>
                    Img_v      := (31 downto 13 => '0') & r.DbtRdIdx;
                    Img_v      := (Img_v and not Mask_v) or Ones_v;
                    v.DbtRdIdx := Img_v(DbtReadIndexRdIdxHi_c downto DbtReadIndexRdIdxLo_c);

                when RegDbtAcqBase_c =>
                    Img_v        := (31 downto 13 => '0') & r.DbtAcqBase;
                    Img_v        := (Img_v and not Mask_v) or Ones_v;
                    v.DbtAcqBase := Img_v(DbtAcqBaseBaseHi_c downto DbtAcqBaseBaseLo_c);

                when RegDbtAcqSubmit_c =>
                    -- The write submits the transfer with the fields as written (HI-RF-13)
                    Img_v          := (31 downto 14 => '0') & r.DbtAcqSubmit;
                    Img_v          := (Img_v and not Mask_v) or Ones_v;
                    v.DbtAcqSubmit := Img_v(DbtAcqSubmitMode_c downto DbtAcqSubmitSizeLo_c);
                    v.DbtSubmit    := '1';

                when others =>
                    null;

            end case;

        end if;

        -- Event log (HI-EV-01, HI-EV-02)
        Set_v := (others => '0');
        if Log_Push = '1' then
            v.WrIdx := r.WrIdx + 1;
            if std_logic_vector(r.WrIdx + 1) = r.RdIdx then
                Set_v(IrqFlagsLogOvf_c) := '1';
            end if;
            Set_v(IrqFlagsRecord_c) := Log_Irq;
        end if;

        -- Interrupt flags: the event wins over a clear in the same cycle (HI-EV-03)
        Set_v(IrqFlagsTimeSync_c)  := Rt_TimeSync;
        Set_v(IrqFlagsFrameSync_c) := Rt_FrameSync;
        Set_v(IrqFlagsResetReq_c)  := Rt_ResetReq;
        Set_v(IrqFlagsSelfTest_c)  := Rt_SelfTestReq;
        Set_v(IrqFlagsBit_c)       := toSl((Stat_Bit(7 downto 0) and not r.BitLast) /= x"00");
        Set_v(IrqFlagsEccSec_c)    := EccEvtSec;
        Set_v(IrqFlagsEccDed_c)    := EccEvtDed;
        Set_v(IrqFlagsScrubOvr_c)  := Scrub_Overrun;
        -- Events of the BC (HI-EV-06)
        Set_v(IrqFlagsBcFrame_c)        := Ev_BcFrame;
        Set_v(IrqFlagsBcBusy_c)         := Ev_BcBusy;
        Set_v(IrqFlagsBcNotSent_c)      := Ev_BcNotSent;
        Set_v(IrqFlagsBcLate_c)         := Ev_BcLate;
        Set_v(IrqFlagsBcTickMissing_c)  := Ev_BcTickMissing;
        Set_v(IrqFlagsBcTickEarly_c)    := Ev_BcTickEarly;
        Set_v(IrqFlagsBcListEnd_c)      := Ev_BcListEnd;
        Set_v(IrqFlagsBcStopped_c)      := Ev_BcStopped;
        Set_v(IrqFlagsBcStartRefused_c) := Ev_BcStartRefused;
        Set_v(IrqFlagsBcRoleErr_c)      := Ev_BcRoleErr;
        -- Events of the BM (HI-EV-07)
        Set_v(IrqFlagsBmRecord_c)   := Ev_BmRecord;
        Set_v(IrqFlagsBmOverflow_c) := Ev_BmOverflow;
        Set_v(IrqFlagsBmLevel_c)    := Ev_BmLevel;
        -- Events of DB-1 (HI-EV-08)
        Set_v(IrqFlagsDbtBlock_c)       := Ev_DbtBlock;
        Set_v(IrqFlagsDbtLengthError_c) := Ev_DbtLengthError;
        Set_v(IrqFlagsDbtAcqDone_c)     := Ev_DbtAcqDone;
        Set_v(IrqFlagsDbtReset_c)       := Ev_DbtReset;
        Set_v(IrqFlagsDbtOverflow_c)    := Ev_DbtOverflow;
        v.Flags                         := (r.Flags and not Clear_v) or Set_v;
        v.BitLast                       := Stat_Bit(7 downto 0);

        -- Interrupt output (HI-EV-04)
        v.Irq := toSl((v.Flags and v.Enable) /= (Flags_c - 1 downto 0 => '0'));

        -- Data word of the frame synchronisation (HI-EV-05), scrub passes
        if Rt_FrameSync = '1' then
            v.SyncData := Rt_SyncData;
        end if;
        if Scrub_PassDone = '1' then
            v.Passes := r.Passes + 1;
        end if;

        -- Reads, answered in the next cycle; the error counters through the read port of the EDAC monitor one
        -- cycle later (HI-RF-05, HI-ECC-01)
        Rd_v      := (others => '0');
        EccRdEna  <= '0';
        EccRdChan <= "00";

        case Addr_v is

            when RegId_c =>
                Rd_v := RegMapId_c;

            when RegControl_c =>
                Rd_v := r.Control;

            when RegRespTime_c =>
                Rd_v(RespTimeRespTimeHi_c downto RespTimeRespTimeLo_c) := r.RespTime;

            when RegTermCond_c =>
                Rd_v(TermCondTermFlag_c downto TermCondServiceReq_c) := r.TermCond;

            when RegVector_c =>
                Rd_v(VectorVectorHi_c downto VectorVectorLo_c) := r.Vector;

            when RegBit_c =>
                Rd_v(BitFaultsHi_c downto BitFaultsLo_c) := Stat_Bit(7 downto 0);
                Rd_v(BitHostHi_c downto BitHostLo_c)     := r.BitHost;

            when RegHealth_c =>
                Rd_v(HealthHealthHi_c downto HealthHealthLo_c) := Stat_Health;

            when RegRtAddress_c =>
                Rd_v(RtAddressAddrHi_c downto RtAddressAddrLo_c) := Stat_Addr;
                Rd_v(RtAddressValid_c)                           := Stat_AddrValid;
                Rd_v(RtAddressParityErr_c)                       := Stat_AddrErr(0);
                Rd_v(RtAddressAddr31_c)                          := Stat_AddrErr(1);

            when RegRtStatus_c =>
                Rd_v(RtStatusStatusWordHi_c downto RtStatusStatusWordLo_c) := Stat_StatusWord;
                Rd_v(RtStatusTfInhibit_c)                                  := Stat_TfInhibit;
                Rd_v(RtStatusMsgActive_c)                                  := Stat_MsgActive;

            when RegRtLastCmd_c =>
                Rd_v(RtLastCmdLastCmdHi_c downto RtLastCmdLastCmdLo_c) := Stat_LastCmd;

            when RegRtFrame_c =>
                Rd_v(RtFrameFrameHi_c downto RtFrameFrameLo_c) := Stat_Frame;

            when RegTxInUse_c =>
                Rd_v(TxInUseSaHi_c downto TxInUseSaLo_c) := Stat_TxInUseSa;
                Rd_v(TxInUseBuf_c)                       := Stat_TxInUseBuf;
                Rd_v(TxInUsePending_c)                   := Stat_TxInUsePend;
                Rd_v(TxInUseInUse_c)                     := Stat_TxInUse;

            when RegBusStatus_c =>
                Rd_v(BusStatusTxEnHi_c downto BusStatusTxEnLo_c)         := Stat_TxEn;
                Rd_v(BusStatusShutdownHi_c downto BusStatusShutdownLo_c) := Stat_Shutdown;
                Rd_v(BusStatusFailSafeHi_c downto BusStatusFailSafeLo_c) := Stat_FailSafe;

            when RegCoreStatus_c =>
                Rd_v(CoreStatusInitDone_c)    := Mem_InitDone;
                Rd_v(CoreStatusBcIncluded_c)  := toSl(IncludeBc_g);
                Rd_v(CoreStatusOpenProfile_c) := toSl(AllowOpenProfile_g);
                Rd_v(CoreStatusBmIncluded_c)  := toSl(IncludeBm_g);
                Rd_v(CoreStatusDbtIncluded_c) := toSl(IncludeDbt_g);

            when RegTimeTag_c =>
                Rd_v := Time_Tag;

            when RegLogWrIdx_c =>
                Rd_v(LogWrIdxWrIdxHi_c downto LogWrIdxWrIdxLo_c) := std_logic_vector(r.WrIdx);

            when RegLogRdIdx_c =>
                Rd_v(LogRdIdxRdIdxHi_c downto LogRdIdxRdIdxLo_c) := r.RdIdx;

            when RegIrqFlags_c =>
                Rd_v(Flags_c - 1 downto 0) := r.Flags;

            when RegIrqEnable_c =>
                Rd_v(Flags_c - 1 downto 0) := r.Enable;

            when RegSyncData_c =>
                Rd_v(SyncDataSyncDataHi_c downto SyncDataSyncDataLo_c) := r.SyncData;

            when RegEccProtocol_c =>
                EccRdEna  <= Reg_Rd;
                EccRdChan <= "00";

            when RegEccHost_c =>
                EccRdEna  <= Reg_Rd;
                EccRdChan <= "01";

            when RegEccScrub_c =>
                EccRdEna  <= Reg_Rd;
                EccRdChan <= "10";

            when RegScrubPasses_c =>
                Rd_v(ScrubPassesPassesHi_c downto ScrubPassesPassesLo_c) := std_logic_vector(r.Passes);

            when RegBcControl_c =>
                Rd_v(BcControlTickSrc_c downto BcControlProfileLo_c) := r.BcControl;

            when RegBcFrames_c =>
                Rd_v(BcFramesNHi_c downto BcFramesNLo_c) := r.BcFrames;

            when RegBcFrameTime_c =>
                Rd_v(BcFrameTimeDHi_c downto BcFrameTimeDLo_c) := r.BcFrameTime;

            when RegBcTickTimeout_c =>
                Rd_v(BcTickTimeoutTimeoutHi_c downto BcTickTimeoutTimeoutLo_c) := r.BcTickTimeout;

            when RegBcTsDelay_c =>
                Rd_v(BcTsDelayDelayHi_c downto BcTsDelayDelayLo_c) := r.BcTsDelay;

            when RegBcLatchTime_c =>
                Rd_v(BcLatchTimeLatchTimeHi_c downto BcLatchTimeLatchTimeLo_c) := r.BcLatchTime;

            when RegBcTimeout_c =>
                Rd_v(BcTimeoutTimeoutHi_c downto BcTimeoutTimeoutLo_c) := r.BcTimeout;

            when RegBcGap_c =>
                Rd_v(BcGapGapHi_c downto BcGapGapLo_c) := r.BcGap;

            when RegBcTables_c =>
                Rd_v(BcTablesFrameTableHi_c downto BcTablesFrameTableLo_c)   := r.BcFrameTable;
                Rd_v(BcTablesStatusTableHi_c downto BcTablesStatusTableLo_c) := r.BcStatusTable;

            when RegBcRtBus_c =>
                Rd_v := r.BcRtBus;

            when RegBcFrameRsvd_c =>
                Rd_v(BcFrameRsvdRsvdHi_c downto BcFrameRsvdRsvdLo_c) := r.BcFrameRsvd;

            when RegBcStatus_c =>
                Rd_v(BcStatusActive_c)                                 := Stat_BcActive;
                Rd_v(BcStatusStateHi_c downto BcStatusStateLo_c)       := Stat_BcState;
                Rd_v(BcStatusFrameNumHi_c downto BcStatusFrameNumLo_c) := Stat_BcFrameNum;

            when RegBcFrameCount_c =>
                Rd_v(BcFrameCountCountHi_c downto BcFrameCountCountLo_c) := Stat_BcFrameCount;

            when RegBmControl_c =>
                Rd_v(BmControlActivity_c downto BmControlEn_c) := r.BmControl;

            when RegBmTimeout_c =>
                Rd_v(BmTimeoutTimeoutHi_c downto BmTimeoutTimeoutLo_c) := r.BmTimeout;

            when RegBmRingBase_c =>
                Rd_v(BmRingBaseBaseHi_c downto BmRingBaseBaseLo_c) := r.BmRingBase;

            when RegBmRingSize_c =>
                Rd_v(BmRingSizeSizeHi_c downto BmRingSizeSizeLo_c) := r.BmRingSize;

            when RegBmFilterBase_c =>
                Rd_v(BmFilterBaseBaseHi_c downto BmFilterBaseBaseLo_c) := r.BmFilterBase;

            when RegBmReadIndex_c =>
                Rd_v(BmReadIndexRdIdxHi_c downto BmReadIndexRdIdxLo_c) := r.BmRdIdx;

            when RegBmIrqLevel_c =>
                Rd_v(BmIrqLevelLevelHi_c downto BmIrqLevelLevelLo_c) := r.BmIrqLevel;

            -- State of the BM (HI-RF-11)
            when RegBmStatus_c =>
                Rd_v(BmStatusActive_c)                       := Stat_BmActive;
                Rd_v(BmStatusSeqHi_c downto BmStatusSeqLo_c) := Stat_BmSeq;

            when RegBmWriteIndex_c =>
                Rd_v(BmWriteIndexWrIdxHi_c downto BmWriteIndexWrIdxLo_c) := Stat_BmWrIdx;

            when RegBmLost_c =>
                Rd_v(BmLostLostHi_c downto BmLostLostLo_c) := Stat_BmLost;

            when RegDbtControl_c =>
                Rd_v(12 downto 0) := r.DbtControl;

            when RegDbtRingBase_c =>
                Rd_v(DbtRingBaseBaseHi_c downto DbtRingBaseBaseLo_c) := r.DbtRingBase;

            when RegDbtRingSize_c =>
                Rd_v(DbtRingSizeSizeHi_c downto DbtRingSizeSizeLo_c) := r.DbtRingSize;

            when RegDbtReadIndex_c =>
                Rd_v(DbtReadIndexRdIdxHi_c downto DbtReadIndexRdIdxLo_c) := r.DbtRdIdx;

            when RegDbtAcqBase_c =>
                Rd_v(DbtAcqBaseBaseHi_c downto DbtAcqBaseBaseLo_c) := r.DbtAcqBase;

            when RegDbtAcqSubmit_c =>
                Rd_v(DbtAcqSubmitMode_c downto DbtAcqSubmitSizeLo_c) := r.DbtAcqSubmit;

            -- State of DB-1 (HI-RF-14)
            when RegDbtStatus_c =>
                Rd_v(DbtStatusActive_c)                                      := Stat_DbtActive;
                Rd_v(DbtStatusDtdPending_c)                                  := Stat_DbtDtdPend;
                Rd_v(DbtStatusDistResultHi_c downto DbtStatusDistResultLo_c) := Stat_DbtDistRes;
                Rd_v(DbtStatusAcqStateHi_c downto DbtStatusAcqStateLo_c)     := Stat_DbtAcqState;
                Rd_v(DbtStatusAcqResultHi_c downto DbtStatusAcqResultLo_c)   := Stat_DbtAcqResult;
                Rd_v(DbtStatusLate_c)                                        := Stat_DbtLate;
                Rd_v(DbtStatusDed_c)                                         := Stat_DbtDed;
                Rd_v(DbtStatusRefused_c)                                     := Stat_DbtRefused;

            when RegDbtCounts_c =>
                Rd_v(DbtCountsDtcCountHi_c downto DbtCountsDtcCountLo_c) := Stat_DbtDtcCount;
                Rd_v(DbtCountsAbcHi_c downto DbtCountsAbcLo_c)           := Stat_DbtAbc;
                Rd_v(DbtCountsFramesHi_c downto DbtCountsFramesLo_c)     := Stat_DbtFrames;

            when RegDbtWriteIndex_c =>
                Rd_v(DbtWriteIndexWrIdxHi_c downto DbtWriteIndexWrIdxLo_c) := Stat_DbtWrIdx;

            when RegDbtLost_c =>
                Rd_v(DbtLostLostHi_c downto DbtLostLostLo_c) := Stat_DbtLost;

            when others =>
                null;

        end case;

        if Reg_Rd = '1' and not (Addr_v = RegEccProtocol_c or Addr_v = RegEccHost_c or Addr_v = RegEccScrub_c) then
            v.RdValid := '1';
            v.RdData  := Rd_v;
        end if;
        if EccRdValid = '1' then
            v.RdValid := '1';
            v.RdData  := EccRdDed & EccRdSec;
        end if;

        r_next <= v;
    end process;

    -- Outputs
    Reg_RdData     <= r.RdData;
    Reg_RdValid    <= r.RdValid;
    Irq            <= r.Irq;
    Scrub_Enable   <= r.Control(ControlScrubEn_c);
    Ecc_DedEvent   <= EccEvtDed;
    Log_WrIdx      <= std_logic_vector(r.WrIdx);
    Cfg_RtEn       <= r.Control(ControlRtEn_c);
    Cfg_BcstEn     <= r.Control(ControlBcstEn_c);
    Cfg_IllegalEn  <= r.Control(ControlIllegalEn_c);
    Cfg_LogErrors  <= r.Control(ControlLogErrors_c);
    Cfg_RespTime   <= r.RespTime;
    Cfg_ServiceReq <= r.TermCond(TermCondServiceReq_c);
    Cfg_Busy       <= r.TermCond(TermCondBusy_c);
    Cfg_SubsysFlag <= r.TermCond(TermCondSubsysFlag_c);
    Cfg_TermFlag   <= r.TermCond(TermCondTermFlag_c);
    Cfg_Vector     <= r.Vector;
    Cfg_BitHost    <= r.BitHost;
    Cfg_BitClr     <= r.BitClr;
    Cfg_WrapEn     <= r.Control(ControlWrapEn_c);
    Cfg_TimeEn     <= r.Control(ControlTimeEn_c);
    Cfg_FrameEn    <= r.Control(ControlFrameEn_c);
    Cfg_HealthEn   <= r.Control(ControlHealthEn_c);
    Cfg_HealthSet  <= r.HealthSet;
    Cfg_AddrCheck  <= r.AddrCheck;
    Cfg_BusEn      <= r.Control(ControlBusEnHi_c downto ControlBusEnLo_c);
    Cfg_MonEn      <= r.Control(ControlMonEn_c);
    -- BC
    Cfg_BcProfile     <= r.BcControl(BcControlProfileHi_c downto BcControlProfileLo_c);
    Cfg_BcTimeSync    <= r.BcControl(BcControlTimeSync_c);
    Cfg_BcTickSrc     <= r.BcControl(BcControlTickSrc_c);
    Cfg_BcFrames      <= r.BcFrames;
    Cfg_BcFrameTime   <= r.BcFrameTime;
    Cfg_BcTickTimeout <= r.BcTickTimeout;
    Cfg_BcTsDelay     <= r.BcTsDelay;
    Cfg_BcLatchTime   <= r.BcLatchTime;
    Cfg_BcTimeout     <= r.BcTimeout;
    Cfg_BcGap         <= r.BcGap;
    Cfg_BcFrameTable  <= r.BcFrameTable;
    Cfg_BcStatusTable <= r.BcStatusTable;
    Cfg_BcRtBus       <= r.BcRtBus;
    Cfg_BcFrameRsvd   <= r.BcFrameRsvd;
    Cmd_BcStart       <= r.BcStart;
    Cmd_BcStop        <= r.BcStop;
    Cmd_BcTick        <= r.BcTick;
    Cmd_BcFsClr       <= r.BcFsClr;
    -- BM; the filter table is a multiple of 256 words
    Cfg_BmEn         <= r.BmControl(BmControlEn_c);
    Cfg_BmFilter     <= r.BmControl(BmControlFilter_c);
    Cfg_BmOutside    <= r.BmControl(BmControlOutside_c);
    Cfg_BmActivity   <= r.BmControl(BmControlActivity_c);
    Cfg_BmTimeout    <= r.BmTimeout;
    Cfg_BmRingBase   <= r.BmRingBase;
    Cfg_BmRingSize   <= r.BmRingSize;
    Cfg_BmFilterBase <= r.BmFilterBase & x"00";
    Cfg_BmRdIdx      <= r.BmRdIdx;
    Cfg_BmIrqLevel   <= r.BmIrqLevel;
    Cmd_BmLostClr    <= r.BmLostClr;
    -- DB-1
    Cfg_DbtEn        <= r.DbtControl(DbtControlEn_c);
    Cfg_DbtM1En      <= r.DbtControl(DbtControlM1En_c);
    Cfg_DbtM1Sa      <= r.DbtControl(DbtControlM1SaHi_c downto DbtControlM1SaLo_c);
    Cfg_DbtRingBase  <= r.DbtRingBase;
    Cfg_DbtRingSize  <= r.DbtRingSize;
    Cfg_DbtRdIdx     <= r.DbtRdIdx;
    Cfg_DbtAcqBase   <= r.DbtAcqBase;
    Cfg_DbtAcqSize   <= r.DbtAcqSubmit(DbtAcqSubmitSizeHi_c downto DbtAcqSubmitSizeLo_c);
    Cfg_DbtAcqQos    <= r.DbtAcqSubmit(DbtAcqSubmitQos_c);
    Cfg_DbtAcqMode   <= r.DbtAcqSubmit(DbtAcqSubmitMode_c);
    Cmd_DbtAcqSubmit <= r.DbtSubmit;
    Cmd_DbtAcqReset  <= r.DbtAcqReset;
    Cmd_DbtClr       <= r.DbtClr;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.Control       <= RegControlReset_c;
                r.RespTime      <= respTimeReset(ClkFreq_g);
                r.TermCond      <= (others => '0');
                r.Vector        <= (others => '0');
                r.BitHost       <= (others => '0');
                r.AddrCheck     <= '0';
                r.EccClr        <= '0';
                r.BitClr        <= (others => '0');
                r.HealthSet     <= (others => '0');
                r.BcControl     <= RegBcControlReset_c(BcControlTickSrc_c downto BcControlProfileLo_c);
                r.BcFrames      <= RegBcFramesReset_c(BcFramesNHi_c downto BcFramesNLo_c);
                r.BcFrameTime   <= RegBcFrameTimeReset_c(BcFrameTimeDHi_c downto BcFrameTimeDLo_c);
                r.BcTickTimeout <= RegBcTickTimeoutReset_c(BcTickTimeoutTimeoutHi_c downto BcTickTimeoutTimeoutLo_c);
                r.BcTsDelay     <= RegBcTsDelayReset_c(BcTsDelayDelayHi_c downto BcTsDelayDelayLo_c);
                r.BcLatchTime   <= RegBcLatchTimeReset_c(BcLatchTimeLatchTimeHi_c downto BcLatchTimeLatchTimeLo_c);
                r.BcTimeout     <= bcTimeoutReset(ClkFreq_g);
                r.BcGap         <= bcGapReset(ClkFreq_g);
                r.BcFrameTable  <= RegBcTablesReset_c(BcTablesFrameTableHi_c downto BcTablesFrameTableLo_c);
                r.BcStatusTable <= RegBcTablesReset_c(BcTablesStatusTableHi_c downto BcTablesStatusTableLo_c);
                r.BcRtBus       <= RegBcRtBusReset_c;
                r.BcFrameRsvd   <= RegBcFrameRsvdReset_c(BcFrameRsvdRsvdHi_c downto BcFrameRsvdRsvdLo_c);
                r.BcStart       <= '0';
                r.BcStop        <= '0';
                r.BcTick        <= '0';
                r.BcFsClr       <= (others => '0');
                r.BmControl     <= RegBmControlReset_c(BmControlActivity_c downto BmControlEn_c);
                r.BmTimeout     <= bcTimeoutReset(ClkFreq_g);
                r.BmRingBase    <= RegBmRingBaseReset_c(BmRingBaseBaseHi_c downto BmRingBaseBaseLo_c);
                r.BmRingSize    <= RegBmRingSizeReset_c(BmRingSizeSizeHi_c downto BmRingSizeSizeLo_c);
                r.BmFilterBase  <= RegBmFilterBaseReset_c(BmFilterBaseBaseHi_c downto BmFilterBaseBaseLo_c);
                r.BmRdIdx       <= RegBmReadIndexReset_c(BmReadIndexRdIdxHi_c downto BmReadIndexRdIdxLo_c);
                r.BmIrqLevel    <= RegBmIrqLevelReset_c(BmIrqLevelLevelHi_c downto BmIrqLevelLevelLo_c);
                r.BmLostClr     <= '0';
                r.DbtControl    <= RegDbtControlReset_c(12 downto 0);
                r.DbtRingBase   <= RegDbtRingBaseReset_c(DbtRingBaseBaseHi_c downto DbtRingBaseBaseLo_c);
                r.DbtRingSize   <= RegDbtRingSizeReset_c(DbtRingSizeSizeHi_c downto DbtRingSizeSizeLo_c);
                r.DbtRdIdx      <= RegDbtReadIndexReset_c(DbtReadIndexRdIdxHi_c downto DbtReadIndexRdIdxLo_c);
                r.DbtAcqBase    <= RegDbtAcqBaseReset_c(DbtAcqBaseBaseHi_c downto DbtAcqBaseBaseLo_c);
                r.DbtAcqSubmit  <= RegDbtAcqSubmitReset_c(DbtAcqSubmitMode_c downto DbtAcqSubmitSizeLo_c);
                r.DbtSubmit     <= '0';
                r.DbtAcqReset   <= '0';
                r.DbtClr        <= '0';
                r.WrIdx         <= (others => '0');
                r.RdIdx         <= (others => '0');
                r.Flags         <= (others => '0');
                r.Enable        <= (others => '0');
                r.BitLast       <= (others => '0');
                r.SyncData      <= (others => '0');
                r.Passes        <= (others => '0');
                r.Irq           <= '0';
                r.RdData        <= (others => '0');
                r.RdValid       <= '0';
            end if;
        end if;
    end process;

    -- EDAC monitor (HI-5): channel 0 protocol reads, 1 host reads, 2 scrubber; a read of a counter
    -- register clears its channel
    i_ecc : entity olo.olo_ft_ecc_monitor
        generic map (
            Channels_g     => 3,
            CounterWidth_g => 16
        )
        port map (
            Clk        => Clk,
            Rst        => Rst,
            Clr        => r.EccClr,
            In_EccSec  => Ecc_Sec,
            In_EccDed  => Ecc_Ded,
            DedSticky  => open,
            Evt_Sec    => EccEvtSec,
            Evt_Ded    => EccEvtDed,
            Rd_Channel => EccRdChan,
            Rd_Ena     => EccRdEna,
            Rd_Clr     => '1',
            Rd_SecCnt  => EccRdSec,
            Rd_DedCnt  => EccRdDed,
            Rd_Valid   => EccRdValid
        );

end architecture;
