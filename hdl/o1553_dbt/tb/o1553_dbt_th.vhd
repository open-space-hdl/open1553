---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Harness of the o1553_dbt testbench: clock, DB-1 with the verified o1553_rt and o1553_codec, the bus
-- model of tb/ on both buses, the memory model with a port for the RT and a port for DB-1 (latency
-- MemLatency_g, the load of the DB-1 port, the check of every access of DB-1 against DB-RG-03), the
-- time base of the RT and the counters of the events of DB-1.
--
-- Documentation: hdl/o1553_dbt/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;
    use ieee.math_real.all;

library std;
    use std.textio.all;

library uvvm_util;
    context uvvm_util.uvvm_util_context;

library uvvm_vvc_framework;

library work;
    use work.o1553_dbt_tb_pkg.all;
    use work.o1553_dbt_tb_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_dbt_th is
    generic (
        ClkFreqHz_g  : positive;
        SyncStages_g : positive;
        MemLatency_g : positive
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_dbt_th is

    -- The clock period follows from the frequency generic of the testbench
    constant Period_c : time := 1 sec / ClkFreqHz_g;

    -- RT and codec
    signal RxValid   : std_logic_vector(1 downto 0);
    signal RxSync    : std_logic_vector(1 downto 0);
    signal RxData    : std_logic_vector(31 downto 0);
    signal RxError   : std_logic_vector(5 downto 0);
    signal RxContig  : std_logic_vector(1 downto 0);
    signal RxGap     : std_logic_vector(31 downto 0);
    signal RxOwn     : std_logic_vector(1 downto 0);
    signal RxActive  : std_logic_vector(1 downto 0);
    signal TxValid   : std_logic;
    signal TxReady   : std_logic;
    signal TxSync    : std_logic;
    signal TxData    : std_logic_vector(15 downto 0);
    signal TxLast    : std_logic;
    signal TxBus     : std_logic;
    signal TxAbort   : std_logic;
    signal TxBusy    : std_logic;
    signal TxDone    : std_logic;
    signal TxResult  : std_logic_vector(1 downto 0);
    signal TxSupp    : std_logic;
    signal SdSet     : std_logic_vector(1 downto 0);
    signal SdClr     : std_logic_vector(1 downto 0);
    signal FsClr     : std_logic_vector(1 downto 0);
    signal StatTxEn  : std_logic_vector(1 downto 0);
    signal CodecFs   : std_logic_vector(1 downto 0);
    signal MonError  : std_logic_vector(1 downto 0);
    signal Shutdown  : std_logic_vector(1 downto 0);
    -- Bus
    signal BusTxP    : std_logic_vector(1 downto 0);
    signal BusTxN    : std_logic_vector(1 downto 0);
    signal BusTxInh  : std_logic_vector(1 downto 0);
    signal BusRxEn   : std_logic_vector(1 downto 0);
    signal BusRxP    : std_logic_vector(1 downto 0);
    signal BusRxN    : std_logic_vector(1 downto 0);
    -- Configuration of the RT and the codec that the tests keep constant
    signal BusEn     : std_logic_vector(1 downto 0)  := "11";
    signal Zero8     : std_logic_vector(7 downto 0)  := (others => '0');
    signal Zero16    : std_logic_vector(15 downto 0) := (others => '0');
    signal LogWrIdx  : std_logic_vector(7 downto 0)  := (others => '0');
    signal TimeTag   : std_logic_vector(31 downto 0) := (others => '0');
    -- Memory port of the RT
    signal RtValid   : std_logic;
    signal RtReady   : std_logic                     := '1';
    signal RtAddr    : std_logic_vector(12 downto 0);
    signal RtWrite   : std_logic;
    signal RtWrData  : std_logic_vector(15 downto 0);
    signal RtRspVal  : std_logic                     := '0';
    signal RtRspData : std_logic_vector(15 downto 0) := (others => '0');
    signal RtRspDed  : std_logic                     := '0';
    -- Memory port of DB-1
    signal DbValid   : std_logic;
    signal DbReady   : std_logic                     := '1';
    signal DbAddr    : std_logic_vector(12 downto 0);
    signal DbWrite   : std_logic;
    signal DbWrData  : std_logic_vector(15 downto 0);
    signal DbRspVal  : std_logic                     := '0';
    signal DbRspData : std_logic_vector(15 downto 0) := (others => '0');
    signal DbRspDed  : std_logic                     := '0';
    -- RT outputs to DB-1
    signal LogPush   : std_logic;
    signal LogIrq    : std_logic;
    signal TimeSync  : std_logic;
    signal FrameSync : std_logic;
    signal SyncData  : std_logic_vector(15 downto 0);
    signal ResetReq  : std_logic;
    signal SelfTest  : std_logic;
    signal InUse     : std_logic;
    signal InUseSa   : std_logic_vector(4 downto 0);
    signal InUseBuf  : std_logic;
    signal InUsePend : std_logic;
    -- Events of DB-1
    signal EvBlock   : std_logic;
    signal EvLength  : std_logic;
    signal EvAcqDone : std_logic;
    signal EvReset   : std_logic;
    signal EvOvf     : std_logic;

begin

    i_ti_uvvm_engine : entity uvvm_vvc_framework.ti_uvvm_engine;

    p_clk : process is
    begin
        TbClk <= '0';
        wait for Period_c / 2;
        TbClk <= '1';
        wait for Period_c - Period_c / 2;
    end process;

    i_dut : entity work.o1553_dbt
        generic map (
            ClkFreq_g    => real(ClkFreqHz_g),
            MemLatency_g => MemLatency_g
        )
        port map (
            Clk                => TbClk,
            Rst                => TbRst,
            Rt_FrameSync       => FrameSync,
            Rt_SyncData        => SyncData,
            Rt_ResetReq        => ResetReq,
            Stat_TxInUse       => InUse,
            Stat_TxInUseSa     => InUseSa,
            Stat_TxInUsePend   => InUsePend,
            Stat_TxInUseBuf    => InUseBuf,
            Stat_BcActive      => TbBcActive,
            Mem_Req_Valid      => DbValid,
            Mem_Req_Ready      => DbReady,
            Mem_Req_Addr       => DbAddr,
            Mem_Req_Write      => DbWrite,
            Mem_Req_WrData     => DbWrData,
            Mem_Rsp_Valid      => DbRspVal,
            Mem_Rsp_Data       => DbRspData,
            Mem_Rsp_Ded        => DbRspDed,
            Mem_InitDone       => TbMemInitDone,
            Cfg_DbtEn          => TbCfgEn,
            Cfg_DbtM1En        => TbCfgM1En,
            Cfg_DbtM1Sa        => TbCfgM1Sa,
            Cfg_DbtRingBase    => TbCfgRingBase,
            Cfg_DbtRingSize    => TbCfgRingSize,
            Cfg_DbtRdIdx       => TbCfgRdIdx,
            Cfg_DbtAcqBase     => TbCfgAcqBase,
            Cfg_DbtAcqSize     => TbCfgAcqSize,
            Cfg_DbtAcqQos      => TbCfgAcqQos,
            Cfg_DbtAcqMode     => TbCfgAcqMode,
            Cmd_DbtAcqSubmit   => TbCmdAcqSubmit,
            Cmd_DbtAcqReset    => TbCmdAcqReset,
            Cmd_DbtClr         => TbCmdClr,
            Stat_DbtActive     => TbStatActive,
            Stat_DbtDtdPending => TbStatDtdPending,
            Stat_DbtDistResult => TbStatDistResult,
            Stat_DbtAcqState   => TbStatAcqState,
            Stat_DbtAcqResult  => TbStatAcqResult,
            Stat_DbtLate       => TbStatLate,
            Stat_DbtDed        => TbStatDed,
            Stat_DbtRefused    => TbStatRefused,
            Stat_DbtDtcCount   => TbStatDtcCount,
            Stat_DbtAbc        => TbStatAbc,
            Stat_DbtFrames     => TbStatFrames,
            Stat_DbtWrIdx      => TbStatWrIdx,
            Stat_DbtLost       => TbStatLost,
            Ev_DbtBlock        => EvBlock,
            Ev_DbtLengthError  => EvLength,
            Ev_DbtAcqDone      => EvAcqDone,
            Ev_DbtReset        => EvReset,
            Ev_DbtOverflow     => EvOvf
        );

    i_rt : entity work.o1553_rt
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
            Tx_Result        => TxResult,
            Tx_Suppressed    => TxSupp,
            Sd_Set           => SdSet,
            Sd_Clr           => SdClr,
            Fs_Clr           => FsClr,
            Stat_FailSafe    => CodecFs,
            Mon_Error        => MonError,
            Mem_Req_Valid    => RtValid,
            Mem_Req_Ready    => RtReady,
            Mem_Req_Addr     => RtAddr,
            Mem_Req_Write    => RtWrite,
            Mem_Req_WrData   => RtWrData,
            Mem_Rsp_Valid    => RtRspVal,
            Mem_Rsp_Data     => RtRspData,
            Mem_Rsp_Ded      => RtRspDed,
            Mem_InitDone     => TbMemInitDone,
            Log_WrIdx        => LogWrIdx,
            Log_Push         => LogPush,
            Log_Irq          => LogIrq,
            Time_Tag         => TimeTag,
            Rt_Addr          => TbRtAddr,
            Rt_AddrParity    => TbRtAddrPar,
            Rt_TimeSync      => TimeSync,
            Rt_FrameSync     => FrameSync,
            Rt_SyncData      => SyncData,
            Rt_ResetReq      => ResetReq,
            Rt_SelfTestReq   => SelfTest,
            Cfg_RtEn         => TbCfgRtEn,
            Cfg_BcstEn       => '1',
            Cfg_IllegalEn    => '1',
            Cfg_LogErrors    => '0',
            Cfg_RespTime     => TbCfgRespTime,
            Cfg_ServiceReq   => '0',
            Cfg_Busy         => '0',
            Cfg_SubsysFlag   => '0',
            Cfg_TermFlag     => '0',
            Cfg_Vector       => Zero16,
            Cfg_BitHost      => Zero8,
            Cfg_BitClr       => Zero8,
            Cfg_WrapEn       => '1',
            Cfg_TimeEn       => '1',
            Cfg_FrameEn      => '1',
            Cfg_HealthEn     => '1',
            Cfg_HealthSet    => Zero16,
            Cfg_AddrCheck    => '0',
            Ecc_DedEvent     => '0',
            Stat_Addr        => open,
            Stat_AddrValid   => open,
            Stat_AddrErr     => open,
            Stat_StatusWord  => open,
            Stat_LastCmd     => open,
            Stat_Bit         => open,
            Stat_TfInhibit   => open,
            Stat_Health      => open,
            Stat_Frame       => open,
            Stat_TxInUse     => InUse,
            Stat_TxInUseSa   => InUseSa,
            Stat_TxInUseBuf  => InUseBuf,
            Stat_TxInUsePend => InUsePend,
            Stat_MsgActive   => open
        );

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
            Cfg_BusEn     => BusEn,
            Cfg_MonEn     => '0',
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
            Stat_Shutdown => Shutdown,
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

    -- Memory model: a read accepted at a clock edge is answered MemLatency_g edges later on its port
    p_mem : process (TbClk) is
        type Rsp_t is record
            Valid : std_logic;
            Data  : std_logic_vector(15 downto 0);
            Ded   : std_logic;
        end record;

        type Pipe_t is array (0 to 8) of Rsp_t;

        constant Empty_c : Rsp_t := (Valid => '0', Data => x"0000", Ded => '0');

        variable RtPipe_v : Pipe_t   := (others => Empty_c);
        variable DbPipe_v : Pipe_t   := (others => Empty_c);
        variable Addr_v   : natural;
        variable Ok_v     : boolean;
        variable D_v      : std_logic_vector(15 downto 0);
        variable Ded_v    : std_logic;
        variable S1_v     : positive := 1271;
        variable S2_v     : positive := 3828;
        variable R_v      : real;
        variable Win_v    : natural  := 0;
        -- Check of DB-WA-01: the window from the first read of the frame round after a frame synchronization (the
        -- count of SA 11) to the status word of SA 26; the counts
        variable WaPend_v : boolean := false;
        variable WaOpen_v : boolean := false;
        variable WaDtd_v  : boolean := false;
        variable WaN27_v  : natural := 0;
        variable WaN28_v  : natural := 0;
        variable WaN1_v   : natural := 0;
    begin
        if rising_edge(TbClk) then

            for i in 0 to 7 loop
                RtPipe_v(i) := RtPipe_v(i + 1);
                DbPipe_v(i) := DbPipe_v(i + 1);
            end loop;

            RtPipe_v(8) := Empty_c;
            DbPipe_v(8) := Empty_c;
            if TbRst = '1' then
                RtPipe_v := (others => Empty_c);
                DbPipe_v := (others => Empty_c);
            else
                if RtValid = '1' and RtReady = '1' then
                    Addr_v := to_integer(unsigned(RtAddr));
                    if RtWrite = '1' then
                        TbMem_v.rtWrite(Addr_v, RtWrData);
                    else
                        TbMem_v.rtRead(Addr_v, D_v, Ded_v);
                        RtPipe_v(MemLatency_g - 1) := (Valid => '1',
                                                       Data => D_v,
                                                       Ded => Ded_v);
                    end if;
                end if;
                if DbValid = '1' and DbReady = '1' then
                    Addr_v := to_integer(unsigned(DbAddr));
                    if DbWrite = '1' then
                        TbMem_v.dbtWrite(Addr_v, DbWrData, now, Ok_v);
                        if not Ok_v then
                            alert(ERROR, "o1553_dbt_th: write of DB-1 to address 0x" &
                                         to_hstring(to_unsigned(Addr_v, 16)) & " outside its regions (DB-RG-03)");
                        end if;
                    else
                        TbMem_v.dbtRead(Addr_v, now, D_v, Ded_v, Ok_v);
                        TbDbRdAddr <= Addr_v;
                        TbDbRdNum  <= TbDbRdNum + 1;
                        if not Ok_v then
                            alert(ERROR, "o1553_dbt_th: read of DB-1 from address 0x" &
                                         to_hstring(to_unsigned(Addr_v, 16)) & " outside its regions (DB-RG-03)");
                        end if;
                        -- DB-WA-01: the window opens at the first read of the frame round (a job in progress at the
                        -- frame synchronization ends before it); the count of SA 27 that follows its status word
                        -- belongs to the read of a DTD
                        if WaPend_v and Addr_v = tbDescAddr('0', 11, 2) then
                            WaPend_v := false;
                            WaOpen_v := true;
                            WaDtd_v  := false;
                            WaN27_v  := 0;
                            WaN28_v  := 0;
                            WaN1_v   := 0;
                        elsif WaOpen_v then
                            if Addr_v = tbDescAddr('0', 27, 1) then
                                WaDtd_v := true;
                            elsif Addr_v = tbDescAddr('0', 27, 2) then
                                if not WaDtd_v then
                                    WaN27_v := WaN27_v + 1;
                                end if;
                                WaDtd_v := false;
                            elsif Addr_v = tbDescAddr('0', 28, 2) then
                                WaN28_v := WaN28_v + 1;
                            elsif Addr_v = tbDescAddr('0', 1, 2) then
                                WaN1_v := WaN1_v + 1;
                            elsif Addr_v = tbDescAddr('0', 26, 1) then
                                WaOpen_v := false;
                                TbWaN27  <= WaN27_v;
                                TbWaN28  <= WaN28_v;
                                TbWaN1   <= WaN1_v;
                                TbWaDone <= true;
                            end if;
                        end if;
                        DbPipe_v(MemLatency_g - 1) := (Valid => '1',
                                                       Data => D_v,
                                                       Ded => Ded_v);
                    end if;
                end if;
            end if;
            -- DB-WA-01: armed at the frame synchronization after the arming of the test sequence
            if FrameSync = '1' and TbWaArm and not WaOpen_v then
                WaPend_v := true;
                TbWaDone <= false;
            end if;
            RtRspVal  <= RtPipe_v(0).Valid;
            RtRspData <= RtPipe_v(0).Data;
            RtRspDed  <= RtPipe_v(0).Ded;
            DbRspVal  <= DbPipe_v(0).Valid;
            DbRspData <= DbPipe_v(0).Data;
            DbRspDed  <= DbPipe_v(0).Ded;

            -- Wait cycles of the RT port: at most one per request (D8)
            if TbRtWait then
                uniform(S1_v, S2_v, R_v);
                RtReady <= '1' when (RtValid = '1' and RtReady = '0') or R_v >= 0.5 else '0';
            else
                RtReady <= '1';
            end if;

            -- Load of the DB-1 port
            Win_v := (Win_v + 1) mod TbLoadWin;

            case TbLoad is
                when TbLoadRandom =>
                    uniform(S1_v, S2_v, R_v);
                    DbReady <= '1' when R_v >= 0.5 else '0';
                when TbLoadWindow =>
                    DbReady <= '1' when Win_v >= TbLoadBusy and (Win_v - TbLoadBusy) mod 2 = 1 else '0';
                when others =>
                    DbReady <= '1';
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
                LogWrIdx <= std_logic_vector(unsigned(LogWrIdx) + 1);
            end if;
            if Cnt_v = UsCycles_c - 1 then
                Cnt_v   := 0;
                TimeTag <= std_logic_vector(unsigned(TimeTag) + 1);
            else
                Cnt_v := Cnt_v + 1;
            end if;
            if TbRst = '1' then
                LogWrIdx <= (others => '0');
                TimeTag  <= (others => '0');
                Cnt_v    := 0;
            end if;
        end if;
    end process;

    -- Counters of the events of DB-1 and of the frame synchronizations of the RT; the log of the events and of the
    -- changes of the state outputs with their clock cycle. The log waits for the next whole nanosecond: UVVM shows one
    -- decimal of the time and warns when a time has more (the clock edges of 16 and 400 MHz have two)
    p_ev : process is
        variable Cycle_v  : natural                      := 0;
        variable Pend_v   : std_logic                    := '0';
        variable Dist_v   : std_logic_vector(2 downto 0) := (others => '0');
        variable AcqSt_v  : std_logic_vector(1 downto 0) := (others => '0');
        variable AcqRes_v : std_logic_vector(3 downto 0) := (others => '0');
        variable Late_v   : std_logic                    := '0';
        variable Msg_v    : line;

        procedure addMsg (
            msg : string) is
        begin
            if Msg_v /= null then
                write(Msg_v, string'("; "));
            end if;
            write(Msg_v, msg);
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        wait until rising_edge(TbClk);
        Cycle_v := Cycle_v + 1;
        if EvBlock = '1' then
            TbNumBlock <= TbNumBlock + 1;
            addMsg("event block");
        end if;
        if EvLength = '1' then
            TbNumLength <= TbNumLength + 1;
            addMsg("event length error");
        end if;
        if EvAcqDone = '1' then
            TbNumAcqDone <= TbNumAcqDone + 1;
            addMsg("event acquisition done");
        end if;
        if EvReset = '1' then
            TbNumReset <= TbNumReset + 1;
            addMsg("event reset");
        end if;
        if EvOvf = '1' then
            TbNumOvf <= TbNumOvf + 1;
            addMsg("event overflow");
        end if;
        if FrameSync = '1' then
            TbNumFrame <= TbNumFrame + 1;
            addMsg("frame synchronization");
        end if;
        if TbRst = '0' and (TbStatDtdPending /= Pend_v or TbStatDistResult /= Dist_v or TbStatAcqState /= AcqSt_v or
                            TbStatAcqResult /= AcqRes_v or TbStatLate /= Late_v) then
            addMsg("DTD pending " & to_string(TbStatDtdPending) & ", distribution result " &
                   to_string(TbStatDistResult) & ", acquisition state " & to_string(TbStatAcqState) & ", result " &
                   to_string(TbStatAcqResult) & ", late " & to_string(TbStatLate));
        end if;
        Pend_v   := TbStatDtdPending;
        Dist_v   := TbStatDistResult;
        AcqSt_v  := TbStatAcqState;
        AcqRes_v := TbStatAcqResult;
        Late_v   := TbStatLate;
        if Msg_v /= null then
            if now mod 1 ns /= 0 ns then
                wait for 1 ns - now mod 1 ns;
            end if;
            log(ID_MONITOR, "cycle " & to_string(Cycle_v) & ": " & Msg_v.all, "DB-1");
            deallocate(Msg_v);
        end if;
    end process;

    -- Log of every request of DB-1 the memory takes while TbMemLog is set, at the next whole nanosecond (p_ev)
    p_memlog : process is
        variable Addr_v : natural;
        variable Wr_v   : std_logic;
    begin
        wait until rising_edge(TbClk);
        if TbMemLog and DbValid = '1' and DbReady = '1' then
            Addr_v := to_integer(unsigned(DbAddr));
            Wr_v   := DbWrite;
            if now mod 1 ns /= 0 ns then
                wait for 1 ns - now mod 1 ns;
            end if;
            if Wr_v = '1' then
                log(ID_MONITOR, "DB-1 write 0x" & to_hstring(to_unsigned(Addr_v, 16)), "memory");
            else
                log(ID_MONITOR, "DB-1 read 0x" & to_hstring(to_unsigned(Addr_v, 16)), "memory");
            end if;
        end if;
    end process;

end architecture;
