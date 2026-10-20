---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Remote terminal of Open1553 (RT-1 to RT-6): message sequencer, status registers, mode code handler,
-- buffer access, address input and the remote terminal functions of the ECSS-E-ST-50-13C services, between
-- the word events and transmit stream of o1553_codec and the buffer memory and registers of o1553_host.
--
-- Documentation: hdl/o1553_rt/docs/architecture.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_rt_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_rt is
    generic (
        ClkFreq_g    : real;
        SyncStages_g : positive range 2 to 4 := 2;
        MemLatency_g : positive range 1 to 8 := 3
    );
    port (
        Clk              : in    std_logic;
        Rst              : in    std_logic;
        -- Word events and line activity of the codec
        Rx_Valid         : in    std_logic_vector(1 downto 0);
        Rx_Sync          : in    std_logic_vector(1 downto 0);
        Rx_Data          : in    std_logic_vector(31 downto 0);
        Rx_Error         : in    std_logic_vector(5 downto 0);
        Rx_Contig        : in    std_logic_vector(1 downto 0);
        Rx_Gap           : in    std_logic_vector(31 downto 0);
        Rx_Own           : in    std_logic_vector(1 downto 0);
        Rx_Active        : in    std_logic_vector(1 downto 0);
        -- Transmit stream of the codec
        Tx_Valid         : out   std_logic;
        Tx_Ready         : in    std_logic;
        Tx_Sync          : out   std_logic;
        Tx_Data          : out   std_logic_vector(15 downto 0);
        Tx_Last          : out   std_logic;
        Tx_Bus           : out   std_logic;
        Tx_Abort         : out   std_logic;
        Tx_Done          : in    std_logic;
        Tx_Result        : in    std_logic_vector(1 downto 0);
        Tx_Suppressed    : in    std_logic;
        -- Transmitter commands and state of the codec
        Sd_Set           : out   std_logic_vector(1 downto 0);
        Sd_Clr           : out   std_logic_vector(1 downto 0);
        Fs_Clr           : out   std_logic_vector(1 downto 0);
        Stat_FailSafe    : in    std_logic_vector(1 downto 0);
        Mon_Error        : in    std_logic_vector(1 downto 0);
        -- Memory port
        Mem_Req_Valid    : out   std_logic;
        Mem_Req_Ready    : in    std_logic;
        Mem_Req_Addr     : out   std_logic_vector(12 downto 0);
        Mem_Req_Write    : out   std_logic;
        Mem_Req_WrData   : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Valid    : in    std_logic;
        Mem_Rsp_Data     : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Ded      : in    std_logic;
        Mem_InitDone     : in    std_logic;
        -- Event log and time base
        Log_WrIdx        : in    std_logic_vector(7 downto 0);
        Log_Push         : out   std_logic;
        Log_Irq          : out   std_logic;
        Time_Tag         : in    std_logic_vector(31 downto 0);
        -- Address straps
        Rt_Addr          : in    std_logic_vector(4 downto 0);
        Rt_AddrParity    : in    std_logic;
        -- Indications
        Rt_TimeSync      : out   std_logic;
        Rt_FrameSync     : out   std_logic;
        Rt_SyncData      : out   std_logic_vector(15 downto 0);
        Rt_ResetReq      : out   std_logic;
        Rt_SelfTestReq   : out   std_logic;
        -- Configuration
        Cfg_RtEn         : in    std_logic;
        Cfg_BcstEn       : in    std_logic;
        Cfg_IllegalEn    : in    std_logic;
        Cfg_LogErrors    : in    std_logic;
        Cfg_RespTime     : in    std_logic_vector(15 downto 0);
        Cfg_ServiceReq   : in    std_logic;
        Cfg_Busy         : in    std_logic;
        Cfg_SubsysFlag   : in    std_logic;
        Cfg_TermFlag     : in    std_logic;
        Cfg_Vector       : in    std_logic_vector(15 downto 0);
        Cfg_BitHost      : in    std_logic_vector(7 downto 0);
        Cfg_BitClr       : in    std_logic_vector(7 downto 0);
        Cfg_WrapEn       : in    std_logic;
        Cfg_TimeEn       : in    std_logic;
        Cfg_FrameEn      : in    std_logic;
        Cfg_HealthEn     : in    std_logic;
        Cfg_HealthSet    : in    std_logic_vector(15 downto 0);
        Cfg_AddrCheck    : in    std_logic;
        Ecc_DedEvent     : in    std_logic;
        -- State
        Stat_Addr        : out   std_logic_vector(4 downto 0);
        Stat_AddrValid   : out   std_logic;
        Stat_AddrErr     : out   std_logic_vector(1 downto 0);
        Stat_StatusWord  : out   std_logic_vector(15 downto 0);
        Stat_LastCmd     : out   std_logic_vector(15 downto 0);
        Stat_Bit         : out   std_logic_vector(15 downto 0);
        Stat_TfInhibit   : out   std_logic;
        Stat_Health      : out   std_logic_vector(15 downto 0);
        Stat_Frame       : out   std_logic_vector(7 downto 0);
        Stat_TxInUse     : out   std_logic;
        Stat_TxInUseSa   : out   std_logic_vector(4 downto 0);
        Stat_TxInUseBuf  : out   std_logic;
        Stat_TxInUsePend : out   std_logic;
        Stat_MsgActive   : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture struct of o1553_rt is

    signal Addr       : std_logic_vector(4 downto 0);
    signal AddrValid  : std_logic;
    signal CheckFail  : std_logic;
    signal StatusWord : std_logic_vector(15 downto 0);
    signal LastCmd    : std_logic_vector(15 downto 0);
    signal BitWord    : std_logic_vector(15 downto 0);
    signal CmdValid   : std_logic;
    signal CmdWord    : std_logic_vector(15 downto 0);
    signal KeepStatus : std_logic;
    signal KeepLast   : std_logic;
    signal SetMe      : std_logic;
    signal SetBcr     : std_logic;
    signal BitMemSeq  : std_logic;
    signal BitMem     : std_logic;
    signal BitTx      : std_logic;
    signal Exec       : std_logic;
    signal ExecMc     : std_logic_vector(4 downto 0);
    signal ExecData   : std_logic_vector(15 downto 0);
    signal ExecBus    : std_logic;
    signal TfInhSet   : std_logic;
    signal TfInhClr   : std_logic;
    signal RtReset    : std_logic;
    signal FrameSet   : std_logic;
    signal SyncData   : std_logic_vector(15 downto 0);
    signal HealthClr  : std_logic;
    signal HealthMask : std_logic_vector(15 downto 0);
    signal Frame      : std_logic_vector(7 downto 0);
    signal Health     : std_logic_vector(15 downto 0);
    signal LkStart    : std_logic;
    signal LkTr       : std_logic;
    signal LkSa       : std_logic_vector(4 downto 0);
    signal LkWc       : std_logic_vector(4 downto 0);
    signal LkBcst     : std_logic;
    signal LkDone     : std_logic;
    signal LkLegal    : std_logic;
    signal LkDed      : std_logic;
    signal LkCtrl     : std_logic_vector(15 downto 0);
    signal DwStart    : std_logic;
    signal DwWrite    : std_logic;
    signal DwK        : std_logic_vector(4 downto 0);
    signal DwData     : std_logic_vector(15 downto 0);
    signal DwDone     : std_logic;
    signal DwRdData   : std_logic_vector(15 downto 0);
    signal DwDed      : std_logic;
    signal DwBuf      : std_logic;
    signal PbStart    : std_logic;
    signal PbTr       : std_logic;
    signal PbSa       : std_logic_vector(4 downto 0);
    signal PbBuf      : std_logic;
    signal PbWords    : std_logic_vector(5 downto 0);
    signal PbBcst     : std_logic;
    signal PbFail     : std_logic;
    signal RcCond     : std_logic;
    signal RcStart    : std_logic;
    signal RcData     : std_logic_vector(16 * RecordWords_c - 1 downto 0);
    signal RcIrq      : std_logic;

begin

    -- RT-5 Address input
    i_addr : entity work.o1553_rt_addr
        generic map (
            SyncStages_g => SyncStages_g
        )
        port map (
            Clk           => Clk,
            Rst           => Rst,
            Rt_Addr       => Rt_Addr,
            Rt_AddrParity => Rt_AddrParity,
            Check         => Cfg_AddrCheck,
            Addr          => Addr,
            AddrValid     => AddrValid,
            AddrErr       => Stat_AddrErr,
            CheckFail     => CheckFail
        );

    -- RT-1 Message sequencer
    i_seq : entity work.o1553_rt_seq
        generic map (
            ClkFreq_g    => ClkFreq_g,
            SyncStages_g => SyncStages_g,
            MemLatency_g => MemLatency_g
        )
        port map (
            Clk              => Clk,
            Rst              => Rst,
            Rx_Valid         => Rx_Valid,
            Rx_Sync          => Rx_Sync,
            Rx_Data          => Rx_Data,
            Rx_Error         => Rx_Error,
            Rx_Contig        => Rx_Contig,
            Rx_Gap           => Rx_Gap,
            Rx_Own           => Rx_Own,
            Rx_Active        => Rx_Active,
            Tx_Valid         => Tx_Valid,
            Tx_Ready         => Tx_Ready,
            Tx_Sync          => Tx_Sync,
            Tx_Data          => Tx_Data,
            Tx_Last          => Tx_Last,
            Tx_Bus           => Tx_Bus,
            Tx_Abort         => Tx_Abort,
            Tx_Done          => Tx_Done,
            Tx_Result        => Tx_Result,
            Tx_Suppressed    => Tx_Suppressed,
            Fs_Clr           => Fs_Clr,
            Addr             => Addr,
            AddrValid        => AddrValid,
            Cfg_RtEn         => Cfg_RtEn,
            Cfg_BcstEn       => Cfg_BcstEn,
            Cfg_LogErrors    => Cfg_LogErrors,
            Cfg_RespTime     => Cfg_RespTime,
            Cfg_Busy         => Cfg_Busy,
            Cfg_Vector       => Cfg_Vector,
            Cfg_HealthEn     => Cfg_HealthEn,
            Mem_InitDone     => Mem_InitDone,
            Time_Tag         => Time_Tag,
            StatusWord       => StatusWord,
            LastCmd          => LastCmd,
            BitWord          => BitWord,
            Cmd_Valid        => CmdValid,
            Cmd_Word         => CmdWord,
            Cmd_KeepStatus   => KeepStatus,
            Cmd_KeepLast     => KeepLast,
            Msg_SetMe        => SetMe,
            Msg_SetBcr       => SetBcr,
            BitMem           => BitMemSeq,
            BitTx            => BitTx,
            Exec             => Exec,
            Exec_Mc          => ExecMc,
            Exec_Data        => ExecData,
            Exec_Bus         => ExecBus,
            HealthClr        => HealthClr,
            HealthMask       => HealthMask,
            Lk_Start         => LkStart,
            Lk_Tr            => LkTr,
            Lk_Sa            => LkSa,
            Lk_Wc            => LkWc,
            Lk_Bcst          => LkBcst,
            Lk_Done          => LkDone,
            Lk_Legal         => LkLegal,
            Lk_Ded           => LkDed,
            Lk_Ctrl          => LkCtrl,
            Dw_Start         => DwStart,
            Dw_Write         => DwWrite,
            Dw_K             => DwK,
            Dw_Data          => DwData,
            Dw_Done          => DwDone,
            Dw_RdData        => DwRdData,
            Dw_Ded           => DwDed,
            Dw_Buf           => DwBuf,
            Pb_Start         => PbStart,
            Pb_Tr            => PbTr,
            Pb_Sa            => PbSa,
            Pb_Buf           => PbBuf,
            Pb_Words         => PbWords,
            Pb_Bcst          => PbBcst,
            Pb_Fail          => PbFail,
            Rc_Start         => RcStart,
            Rc_Cond          => RcCond,
            Rc_Data          => RcData,
            Rc_Irq           => RcIrq,
            Stat_TxInUse     => Stat_TxInUse,
            Stat_TxInUseSa   => Stat_TxInUseSa,
            Stat_TxInUseBuf  => Stat_TxInUseBuf,
            Stat_TxInUsePend => Stat_TxInUsePend,
            Stat_MsgActive   => Stat_MsgActive
        );

    -- RT-2 Status registers; double errors of the RT and of the EDAC monitor set the memory bit (D14)
    BitMem <= BitMemSeq or Ecc_DedEvent;

    i_status : entity work.o1553_rt_status
        port map (
            Clk            => Clk,
            Rst            => Rst,
            Addr           => Addr,
            Cfg_ServiceReq => Cfg_ServiceReq,
            Cfg_Busy       => Cfg_Busy,
            Cfg_SubsysFlag => Cfg_SubsysFlag,
            Cfg_TermFlag   => Cfg_TermFlag,
            Cfg_BitHost    => Cfg_BitHost,
            Cfg_BitClr     => Cfg_BitClr,
            Cmd_Valid      => CmdValid,
            Cmd_Word       => CmdWord,
            Cmd_KeepStatus => KeepStatus,
            Cmd_KeepLast   => KeepLast,
            Msg_SetMe      => SetMe,
            Msg_SetBcr     => SetBcr,
            TfInhSet       => TfInhSet,
            TfInhClr       => TfInhClr,
            RtReset        => RtReset,
            Mon_Error      => Mon_Error,
            FailSafe       => Stat_FailSafe,
            BitMem         => BitMem,
            BitTx          => BitTx,
            BitAddr        => CheckFail,
            StatusWord     => StatusWord,
            LastCmd        => LastCmd,
            BitWord        => BitWord,
            TfInhibit      => Stat_TfInhibit
        );

    -- RT-3 Mode code handler
    i_mode : entity work.o1553_rt_mode
        port map (
            Clk            => Clk,
            Rst            => Rst,
            Exec           => Exec,
            Exec_Mc        => ExecMc,
            Exec_Data      => ExecData,
            Exec_Bus       => ExecBus,
            Sd_Set         => Sd_Set,
            Sd_Clr         => Sd_Clr,
            TfInhSet       => TfInhSet,
            TfInhClr       => TfInhClr,
            RtReset        => RtReset,
            FrameSet       => FrameSet,
            Rt_TimeSync    => Rt_TimeSync,
            Rt_FrameSync   => Rt_FrameSync,
            Rt_SyncData    => SyncData,
            Rt_ResetReq    => Rt_ResetReq,
            Rt_SelfTestReq => Rt_SelfTestReq
        );

    Rt_SyncData <= SyncData;

    -- RT-4 Buffer access
    i_mem : entity work.o1553_rt_mem
        port map (
            Clk            => Clk,
            Rst            => Rst,
            Mem_Req_Valid  => Mem_Req_Valid,
            Mem_Req_Ready  => Mem_Req_Ready,
            Mem_Req_Addr   => Mem_Req_Addr,
            Mem_Req_Write  => Mem_Req_Write,
            Mem_Req_WrData => Mem_Req_WrData,
            Mem_Rsp_Valid  => Mem_Rsp_Valid,
            Mem_Rsp_Data   => Mem_Rsp_Data,
            Mem_Rsp_Ded    => Mem_Rsp_Ded,
            Cfg_IllegalEn  => Cfg_IllegalEn,
            Cfg_WrapEn     => Cfg_WrapEn,
            Cfg_TimeEn     => Cfg_TimeEn,
            Cfg_FrameEn    => Cfg_FrameEn,
            Cfg_HealthEn   => Cfg_HealthEn,
            Health         => Health,
            Frame          => Frame,
            Lk_Start       => LkStart,
            Lk_Tr          => LkTr,
            Lk_Sa          => LkSa,
            Lk_Wc          => LkWc,
            Lk_Bcst        => LkBcst,
            Lk_Done        => LkDone,
            Lk_Legal       => LkLegal,
            Lk_Ded         => LkDed,
            Lk_Ctrl        => LkCtrl,
            Dw_Start       => DwStart,
            Dw_Write       => DwWrite,
            Dw_K           => DwK,
            Dw_Data        => DwData,
            Dw_Done        => DwDone,
            Dw_RdData      => DwRdData,
            Dw_Ded         => DwDed,
            Dw_Buf         => DwBuf,
            Pb_Start       => PbStart,
            Pb_Tr          => PbTr,
            Pb_Sa          => PbSa,
            Pb_Buf         => PbBuf,
            Pb_Words       => PbWords,
            Pb_Bcst        => PbBcst,
            Pb_Fail        => PbFail,
            Rc_Start       => RcStart,
            Rc_Cond        => RcCond,
            Rc_Data        => RcData,
            Rc_Irq         => RcIrq,
            Log_WrIdx      => Log_WrIdx,
            Log_Push       => Log_Push,
            Log_Irq        => Log_Irq
        );

    -- RT-6 ECSS services
    i_svc : entity work.o1553_rt_svc
        port map (
            Clk           => Clk,
            Rst           => Rst,
            FrameSet      => FrameSet,
            FrameData     => SyncData(7 downto 0),
            RtReset       => RtReset,
            Cfg_HealthSet => Cfg_HealthSet,
            HealthClr     => HealthClr,
            HealthMask    => HealthMask,
            Frame         => Frame,
            Health        => Health
        );

    Stat_Addr       <= Addr;
    Stat_AddrValid  <= AddrValid;
    Stat_StatusWord <= StatusWord;
    Stat_LastCmd    <= LastCmd;
    Stat_Bit        <= BitWord;
    Stat_Health     <= Health;
    Stat_Frame      <= Frame;

end architecture;
