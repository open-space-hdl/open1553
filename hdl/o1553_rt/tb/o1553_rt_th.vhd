---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Harness of the o1553_rt testbench: clock, the RT with the verified o1553_codec, the bus model of tb/
-- on both buses, the memory model on the memory port (latency MemLatency_g, wait cycles, error
-- injection, ownership check of every write), the host roles of the event log pointer and the time
-- base, and the log of the RT outputs.
--
-- Documentation: hdl/o1553_rt/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;
    use ieee.math_real.all;

library uvvm_util;
    context uvvm_util.uvvm_util_context;

library uvvm_vvc_framework;

library work;
    use work.o1553_codec_pkg.all;
    use work.o1553_rt_tb_pkg.all;
    use work.o1553_rt_tb_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_rt_th is
    generic (
        ClkFreqHz_g  : positive;
        SyncStages_g : positive;
        MemLatency_g : positive
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_rt_th is

    -- The clock period follows from the frequency generic of the testbench
    constant Period_c : time := 1 sec / ClkFreqHz_g;

    -- RT and codec
    signal RxValid    : std_logic_vector(1 downto 0);
    signal RxSync     : std_logic_vector(1 downto 0);
    signal RxData     : std_logic_vector(31 downto 0);
    signal RxError    : std_logic_vector(5 downto 0);
    signal RxContig   : std_logic_vector(1 downto 0);
    signal RxGap      : std_logic_vector(31 downto 0);
    signal RxOwn      : std_logic_vector(1 downto 0);
    signal RxActive   : std_logic_vector(1 downto 0);
    signal TxValid    : std_logic;
    signal TxReady    : std_logic;
    signal TxSync     : std_logic;
    signal TxData     : std_logic_vector(15 downto 0);
    signal TxLast     : std_logic;
    signal TxBus      : std_logic;
    signal TxAbort    : std_logic;
    signal TxBusy     : std_logic;
    signal TxDone     : std_logic;
    signal TxResult   : std_logic_vector(1 downto 0);
    signal RtTxResult : std_logic_vector(1 downto 0);
    signal TxSupp     : std_logic;
    signal SdSet      : std_logic_vector(1 downto 0);
    signal SdClr      : std_logic_vector(1 downto 0);
    signal FsClr      : std_logic_vector(1 downto 0);
    signal StatTxEn   : std_logic_vector(1 downto 0);
    signal CodecFs    : std_logic_vector(1 downto 0);
    signal RtFs       : std_logic_vector(1 downto 0);
    signal MonError   : std_logic_vector(1 downto 0);
    -- Bus
    signal BusTxP     : std_logic_vector(1 downto 0);
    signal BusTxN     : std_logic_vector(1 downto 0);
    signal BusTxInh   : std_logic_vector(1 downto 0);
    signal BusRxEn    : std_logic_vector(1 downto 0);
    signal BusRxP     : std_logic_vector(1 downto 0);
    signal BusRxN     : std_logic_vector(1 downto 0);
    -- Memory port
    signal MemValid   : std_logic;
    signal MemReady   : std_logic                     := '1';
    signal MemAddr    : std_logic_vector(12 downto 0);
    signal MemWrite   : std_logic;
    signal MemWrData  : std_logic_vector(15 downto 0);
    signal MemRspVal  : std_logic                     := '0';
    signal MemRspData : std_logic_vector(15 downto 0) := (others => '0');
    signal MemRspDed  : std_logic                     := '0';
    -- Double error event as the EDAC monitor of the core gives it: every read answered with a double error,
    -- also of a superseded message, and the event of the test sequence
    signal EccDedEvt  : std_logic;
    signal MemDedEvt  : std_logic := '0';
    -- Event log, indications
    signal LogPush    : std_logic;
    signal LogIrq     : std_logic;
    signal TimeSync   : std_logic;
    signal FrameSync  : std_logic;
    signal SyncData   : std_logic_vector(15 downto 0);
    signal ResetReq   : std_logic;
    signal SelfTest   : std_logic;

begin

    i_ti_uvvm_engine : entity uvvm_vvc_framework.ti_uvvm_engine;

    p_clk : process is
    begin
        TbClk <= '0';
        wait for Period_c / 2;
        TbClk <= '1';
        wait for Period_c - Period_c / 2;
    end process;

    EccDedEvt <= TbEccDed or MemDedEvt;

    i_dut : entity work.o1553_rt
        generic map (
            ClkFreq_g    => real(ClkFreqHz_g),
            SyncStages_g => SyncStages_g,
            MemLatency_g => MemLatency_g
        )
        port map (
            Clk              => TbClk,
            Rst              => TbRst,
            Rx_Valid         => RxValid,
            Rx_Sync          => RxSync,
            Rx_Data          => RxData,
            Rx_Error         => RxError,
            Rx_Contig        => RxContig,
            Rx_Gap           => RxGap,
            Rx_Own           => RxOwn,
            Rx_Active        => RxActive,
            Tx_Valid         => TxValid,
            Tx_Ready         => TxReady,
            Tx_Sync          => TxSync,
            Tx_Data          => TxData,
            Tx_Last          => TxLast,
            Tx_Bus           => TxBus,
            Tx_Abort         => TxAbort,
            Tx_Done          => TxDone,
            Tx_Result        => RtTxResult,
            Tx_Suppressed    => TxSupp,
            Sd_Set           => SdSet,
            Sd_Clr           => SdClr,
            Fs_Clr           => FsClr,
            Stat_FailSafe    => RtFs,
            Mon_Error        => MonError,
            Mem_Req_Valid    => MemValid,
            Mem_Req_Ready    => MemReady,
            Mem_Req_Addr     => MemAddr,
            Mem_Req_Write    => MemWrite,
            Mem_Req_WrData   => MemWrData,
            Mem_Rsp_Valid    => MemRspVal,
            Mem_Rsp_Data     => MemRspData,
            Mem_Rsp_Ded      => MemRspDed,
            Mem_InitDone     => TbMemInitDone,
            Log_WrIdx        => TbLogWrIdx,
            Log_Push         => LogPush,
            Log_Irq          => LogIrq,
            Time_Tag         => TbTimeTag,
            Rt_Addr          => TbRtAddr,
            Rt_AddrParity    => TbRtAddrPar,
            Rt_TimeSync      => TimeSync,
            Rt_FrameSync     => FrameSync,
            Rt_SyncData      => SyncData,
            Rt_ResetReq      => ResetReq,
            Rt_SelfTestReq   => SelfTest,
            Cfg_RtEn         => TbCfgRtEn,
            Cfg_BcstEn       => TbCfgBcstEn,
            Cfg_IllegalEn    => TbCfgIllegalEn,
            Cfg_LogErrors    => TbCfgLogErrors,
            Cfg_RespTime     => TbCfgRespTime,
            Cfg_ServiceReq   => TbCfgServiceReq,
            Cfg_Busy         => TbCfgBusy,
            Cfg_SubsysFlag   => TbCfgSubsysFlag,
            Cfg_TermFlag     => TbCfgTermFlag,
            Cfg_Vector       => TbCfgVector,
            Cfg_BitHost      => TbCfgBitHost,
            Cfg_BitClr       => TbCfgBitClr,
            Cfg_WrapEn       => TbCfgWrapEn,
            Cfg_TimeEn       => TbCfgTimeEn,
            Cfg_FrameEn      => TbCfgFrameEn,
            Cfg_HealthEn     => TbCfgHealthEn,
            Cfg_HealthSet    => TbCfgHealthSet,
            Cfg_AddrCheck    => TbCfgAddrCheck,
            Ecc_DedEvent     => EccDedEvt,
            Stat_Addr        => TbStatAddr,
            Stat_AddrValid   => TbStatAddrValid,
            Stat_AddrErr     => TbStatAddrErr,
            Stat_StatusWord  => TbStatStatusWord,
            Stat_LastCmd     => TbStatLastCmd,
            Stat_Bit         => TbStatBit,
            Stat_TfInhibit   => TbStatTfInhibit,
            Stat_Health      => TbStatHealth,
            Stat_Frame       => TbStatFrame,
            Stat_TxInUse     => TbStatTxInUse,
            Stat_TxInUseSa   => TbStatTxInUseSa,
            Stat_TxInUseBuf  => TbStatTxInUseBuf,
            Stat_TxInUsePend => TbStatTxInUsePend,
            Stat_MsgActive   => TbStatMsgActive
        );

    -- The fail-safe state of the codec cannot be reached by the RT (its longest transmission is 660 us); the test
    -- sequence can force the input of the RT
    RtFs <= CodecFs or TbForceFs;

    -- A transmission of the RT cannot end with an underrun through the codec (the RT fetches every data word a word
    -- time ahead); the test sequence can make the RT see that result
    RtTxResult <= TxResultUnderrun_c when TbForceTxErr = '1' else TxResult;

    i_codec : entity work.o1553_codec
        generic map (
            ClkFreq_g    => real(ClkFreqHz_g),
            SyncStages_g => SyncStages_g
        )
        port map (
            Clk           => TbClk,
            Rst           => TbRst,
            Bus_TxP       => BusTxP,
            Bus_TxN       => BusTxN,
            Bus_TxInh     => BusTxInh,
            Bus_RxEn      => BusRxEn,
            Bus_RxP       => BusRxP,
            Bus_RxN       => BusRxN,
            Cfg_BusEn     => TbCfgBusEn,
            Cfg_MonEn     => TbCfgMonEn,
            Tx_Valid      => TxValid,
            Tx_Ready      => TxReady,
            Tx_Sync       => TxSync,
            Tx_Data       => TxData,
            Tx_Last       => TxLast,
            Tx_Bus        => TxBus,
            Tx_Abort      => TxAbort,
            Tx_Busy       => TxBusy,
            Tx_Done       => TxDone,
            Tx_Result     => TxResult,
            Tx_Suppressed => TxSupp,
            Rx_Valid      => RxValid,
            Rx_Sync       => RxSync,
            Rx_Data       => RxData,
            Rx_Error      => RxError,
            Rx_Contig     => RxContig,
            Rx_Gap        => RxGap,
            Rx_Own        => RxOwn,
            Rx_Active     => RxActive,
            Sd_Set        => SdSet,
            Sd_Clr        => SdClr,
            Fs_Clr        => FsClr,
            Stat_TxEn     => StatTxEn,
            Stat_Shutdown => TbStatShutdown,
            Stat_FailSafe => CodecFs,
            Mon_Error     => MonError
        );

    i_bus : entity work.o1553_tb_bus
        port map (
            Bus_TxP   => BusTxP,
            Bus_TxN   => BusTxN,
            Bus_TxInh => BusTxInh,
            Bus_RxEn  => BusRxEn,
            Bus_RxP   => BusRxP,
            Bus_RxN   => BusRxN
        );

    -- Memory model: a read accepted at a clock edge is answered MemLatency_g edges later (the response is
    -- sampled by the RT at that edge); every write is checked against the ownership rules
    p_mem : process (TbClk) is
        type Rsp_t is record
            Valid : std_logic;
            Data  : std_logic_vector(15 downto 0);
            Sec   : std_logic;
            Ded   : std_logic;
        end record;

        type Pipe_t is array (0 to 8) of Rsp_t;

        constant Empty_c : Rsp_t := (Valid => '0', Data => x"0000", Sec => '0', Ded => '0');

        variable Pipe_v : Pipe_t                    := (others => Empty_c);
        variable Addr_v : natural;
        variable Ok_v   : boolean;
        variable D_v    : std_logic_vector(15 downto 0);
        variable Sec_v  : std_logic;
        variable Ded_v  : std_logic;
        variable S1_v   : positive                  := 271;
        variable S2_v   : positive                  := 828;
        variable R_v    : real;
        variable Run_v  : natural                   := 0;
        variable RunM_v : natural                   := 0;
        variable Win_v  : std_logic_vector(0 to 63) := (others => '0');
        variable WinC_v : natural                   := 0;
        variable WinM_v : natural                   := 0;
    begin
        if rising_edge(TbClk) then

            for i in 0 to 7 loop
                Pipe_v(i) := Pipe_v(i + 1);
            end loop;

            Pipe_v(8) := Empty_c;
            if TbRst = '1' then
                Pipe_v := (others => Empty_c);
            elsif MemValid = '1' and MemReady = '1' then
                Addr_v := to_integer(unsigned(MemAddr));
                if MemWrite = '1' then
                    TbMem_v.rtWrite(Addr_v, MemWrData, now, to_integer(unsigned(TbLogWrIdx)), Ok_v);
                    if not Ok_v then
                        alert(ERROR, "o1553_rt_th: write of the RT to address 0x" &
                                     to_hstring(to_unsigned(Addr_v, 16)) & " violates the ownership rules (D9)");
                    end if;
                else
                    TbMem_v.rtRead(Addr_v, now, D_v, Sec_v, Ded_v);
                    Pipe_v(MemLatency_g - 1) := (Valid => '1',
                                                 Data => D_v,
                                                 Sec => Sec_v,
                                                 Ded => Ded_v);
                end if;
            end if;
            MemRspVal  <= Pipe_v(0).Valid;
            MemRspData <= Pipe_v(0).Data;
            MemRspDed  <= Pipe_v(0).Ded;
            MemDedEvt  <= Pipe_v(0).Valid and Pipe_v(0).Ded;

            -- Request pattern without wait cycles: every request is accepted in its cycle
            if TbMem_v.getWait = TbWaitNone and TbRst = '0' then
                if MemValid = '1' then
                    Run_v := Run_v + 1;
                else
                    Run_v := 0;
                end if;
                if Win_v(63) = '1' then
                    WinC_v := WinC_v - 1;
                end if;
                if MemValid = '1' then
                    WinC_v := WinC_v + 1;
                end if;
                Win_v  := MemValid & Win_v(0 to 62);
                RunM_v := maximum(RunM_v, Run_v);
                WinM_v := maximum(WinM_v, WinC_v);
            else
                Run_v  := 0;
                Win_v  := (others => '0');
                WinC_v := 0;
            end if;
            TbMemRunMax <= RunM_v;
            TbMemWinMax <= WinM_v;

            -- Wait cycles: at most one per request (D8)
            case TbMem_v.getWait is
                when TbWaitAlways =>
                    MemReady <= '1' when MemValid = '1' and MemReady = '0' else '0';
                when TbWaitRandom =>
                    uniform(S1_v, S2_v, R_v);
                    MemReady <= '1' when (MemValid = '1' and MemReady = '0') or R_v >= 0.5 else '0';
                when others =>
                    MemReady <= '1';
            end case;

        end if;
    end process;

    -- Host roles: the event log pointer advances at every record, the time base counts microseconds
    p_host : process (TbClk) is
        constant UsCycles_c : positive := ClkFreqHz_g / 1_000_000;
        variable Cnt_v      : natural  := 0;
    begin
        if rising_edge(TbClk) then
            if LogPush = '1' then
                TbLogWrIdx <= std_logic_vector(unsigned(TbLogWrIdx) + 1);
            end if;
            if Cnt_v = UsCycles_c - 1 then
                Cnt_v     := 0;
                TbTimeTag <= std_logic_vector(unsigned(TbTimeTag) + 1);
            else
                Cnt_v := Cnt_v + 1;
            end if;
            if TbRst = '1' then
                TbLogWrIdx <= (others => '0');
                TbTimeTag  <= (others => '0');
                Cnt_v      := 0;
            end if;
        end if;
    end process;

    -- Log of the RT outputs: an output seen at a rising edge was set at the edge before
    p_log : process (TbClk) is
        variable T_v       : time;
        variable PrevUse_v : std_logic := '0';
        variable PrevPnd_v : std_logic := '0';

        procedure logEv (
            kind : TbEvKind_t;
            b    : natural;
            data : std_logic_vector(15 downto 0)) is
        begin
            TbEv_v.push((Kind => kind, T => T_v, B => b, Data => data));
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        if rising_edge(TbClk) and TbRst = '0' then
            T_v := now - Period_c;
            if LogPush = '1' then
                logEv(TbEvLogPush, 0, "0000000" & LogIrq & TbLogWrIdx);
            end if;
            if TimeSync = '1' then
                logEv(TbEvTimeSync, 0, x"0000");
            end if;
            if FrameSync = '1' then
                logEv(TbEvFrameSync, 0, SyncData);
            end if;
            if ResetReq = '1' then
                logEv(TbEvResetReq, 0, x"0000");
            end if;
            if SelfTest = '1' then
                logEv(TbEvSelfTest, 0, x"0000");
            end if;

            for b in 0 to 1 loop
                if SdSet(b) = '1' then
                    logEv(TbEvSdSet, b, x"0000");
                end if;
                if SdClr(b) = '1' then
                    logEv(TbEvSdClr, b, x"0000");
                end if;
                if FsClr(b) = '1' then
                    logEv(TbEvFsClr, b, x"0000");
                end if;
            end loop;

            if TxAbort = '1' then
                logEv(TbEvTxAbort, 0, x"0000");
            end if;
            if TbStatTxInUse = '1' and PrevUse_v = '0' then
                logEv(TbEvInUseOn, 0, "000000000" & TbStatTxInUsePend & TbStatTxInUseBuf & TbStatTxInUseSa);
            elsif TbStatTxInUse = '0' and PrevUse_v = '1' then
                logEv(TbEvInUseOff, 0, x"0000");
            end if;
            if TbStatTxInUse = '1' and TbStatTxInUsePend = '0' and PrevPnd_v = '1' then
                logEv(TbEvInUseKnown, 0, "0000000000" & TbStatTxInUseBuf & TbStatTxInUseSa);
            end if;
        end if;
        if rising_edge(TbClk) then
            PrevUse_v := TbStatTxInUse;
            PrevPnd_v := TbStatTxInUsePend;
        end if;
    end process;

end architecture;
