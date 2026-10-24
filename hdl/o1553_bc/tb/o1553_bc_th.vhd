---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Harness of the o1553_bc testbench: clock, the BC with o1553_codec, the bus model and the remote
-- terminal model of tb/ on both buses, the memory model on the memory port, the host roles of the event
-- log index and the time tag, and the log of the BC outputs.
--
-- Documentation: hdl/o1553_bc/docs/verification_plan.md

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
    use work.o1553_rt_pkg.RecordWords_c;
    use work.o1553_bc_tb_pkg.all;
    use work.o1553_bc_tb_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_bc_th is
    generic (
        ClkFreqHz_g        : positive;
        SyncStages_g       : positive;
        MemLatency_g       : positive;
        AllowOpenProfile_g : boolean
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_bc_th is

    -- The clock period follows from the frequency generic of the testbench
    constant Period_c : time := 1 sec / ClkFreqHz_g;

    signal BusTxP     : std_logic_vector(1 downto 0);
    signal BusTxN     : std_logic_vector(1 downto 0);
    signal BusTxInh   : std_logic_vector(1 downto 0);
    signal BusRxEn    : std_logic_vector(1 downto 0);
    signal BusRxP     : std_logic_vector(1 downto 0);
    signal BusRxN     : std_logic_vector(1 downto 0);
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
    signal TxDone     : std_logic;
    signal TxResult   : std_logic_vector(1 downto 0);
    signal TxResultBc : std_logic_vector(1 downto 0);
    signal TxSupp     : std_logic;
    signal FsClr      : std_logic_vector(1 downto 0);
    signal StatTxEn   : std_logic_vector(1 downto 0);
    signal TxEnBc     : std_logic_vector(1 downto 0);
    signal MemValid   : std_logic;
    signal MemReady   : std_logic;
    signal MemAddr    : std_logic_vector(12 downto 0);
    signal MemWrite   : std_logic;
    signal MemWrData  : std_logic_vector(15 downto 0);
    signal MemRspVal  : std_logic;
    signal MemRspData : std_logic_vector(15 downto 0);
    signal MemRspDed  : std_logic;
    signal LogPush    : std_logic;
    signal LogIrq     : std_logic;
    signal EvFrame    : std_logic;
    signal EvBusy     : std_logic;
    signal EvNotSent  : std_logic;
    signal EvLate     : std_logic;
    signal EvMissing  : std_logic;
    signal EvEarly    : std_logic;
    signal EvListEnd  : std_logic;
    signal EvStopped  : std_logic;
    signal EvRefused  : std_logic;
    signal EvRoleErr  : std_logic;

    -- Event of the log: an output seen at a rising edge was set in the cycle before
    procedure logEv (
        kind : TbEvKind_t;
        data : std_logic_vector(15 downto 0)) is
    begin
        TbEv_v.push((Kind => kind, T => now - Period_c, Data => data, Info => x"00"));
    end procedure;

begin

    i_ti_uvvm_engine : entity uvvm_vvc_framework.ti_uvvm_engine;

    p_clk : process is
    begin
        TbClk <= '0';
        wait for Period_c / 2;
        TbClk <= '1';
        wait for Period_c - Period_c / 2;
    end process;

    i_dut : entity work.o1553_bc
        generic map (
            ClkFreq_g          => real(ClkFreqHz_g),
            SyncStages_g       => SyncStages_g,
            MemLatency_g       => MemLatency_g,
            AllowOpenProfile_g => AllowOpenProfile_g
        )
        port map (
            Clk               => TbClk,
            Rst               => TbRst,
            Rx_Valid          => RxValid,
            Rx_Sync           => RxSync,
            Rx_Data           => RxData,
            Rx_Error          => RxError,
            Rx_Contig         => RxContig,
            Rx_Gap            => RxGap,
            Rx_Own            => RxOwn,
            Rx_Active         => RxActive,
            Tx_Valid          => TxValid,
            Tx_Ready          => TxReady,
            Tx_Sync           => TxSync,
            Tx_Data           => TxData,
            Tx_Last           => TxLast,
            Tx_Bus            => TxBus,
            Tx_Abort          => TxAbort,
            Tx_Done           => TxDone,
            Tx_Result         => TxResultBc,
            Tx_Suppressed     => TxSupp,
            Fs_Clr            => FsClr,
            Stat_TxEn         => TxEnBc,
            Mem_Req_Valid     => MemValid,
            Mem_Req_Ready     => MemReady,
            Mem_Req_Addr      => MemAddr,
            Mem_Req_Write     => MemWrite,
            Mem_Req_WrData    => MemWrData,
            Mem_Rsp_Valid     => MemRspVal,
            Mem_Rsp_Data      => MemRspData,
            Mem_Rsp_Ded       => MemRspDed,
            Mem_InitDone      => TbMemInitDone,
            Log_WrIdx         => TbLogWrIdx,
            Log_Push          => LogPush,
            Log_Irq           => LogIrq,
            Time_Tag          => TbTimeTag,
            Bc_TimeTick       => TbTick,
            Bc_FrameSync      => TbFrameSync,
            Bc_FrameNum       => TbFrameNum,
            ErrInj_RoleFlip   => TbRoleFlip,
            Rt_MsgActive      => TbRtMsgActive,
            Cfg_RtEn          => TbCfgRtEn,
            Cfg_LogErrors     => TbCfgLogErrors,
            Cfg_BcProfile     => TbCfgProfile,
            Cfg_BcTimeSync    => TbCfgTimeSync,
            Cfg_BcTickSrc     => TbCfgTickSrc,
            Cfg_BcFrames      => TbCfgFrames,
            Cfg_BcFrameTime   => TbCfgFrameTime,
            Cfg_BcTickTimeout => TbCfgTickTimeout,
            Cfg_BcTsDelay     => TbCfgTsDelay,
            Cfg_BcLatchTime   => TbCfgLatchTime,
            Cfg_BcTimeout     => TbCfgTimeout,
            Cfg_BcGap         => TbCfgGap,
            Cfg_BcFrameTable  => TbCfgFrameTable,
            Cfg_BcStatusTable => TbCfgStatusTable,
            Cfg_BcRtBus       => TbCfgRtBus,
            Cfg_BcFrameRsvd   => TbCfgFrameRsvd,
            Cmd_BcStart       => TbCmdStart,
            Cmd_BcStop        => TbCmdStop,
            Cmd_BcTick        => TbCmdTick,
            Cmd_BcFsClr       => TbCmdFsClr,
            Stat_BcActive     => TbStatActive,
            Stat_BcState      => TbStatState,
            Stat_BcFrameNum   => TbStatFrameNum,
            Stat_BcFrameCount => TbStatFrameCount,
            Ev_BcFrame        => EvFrame,
            Ev_BcBusy         => EvBusy,
            Ev_BcNotSent      => EvNotSent,
            Ev_BcLate         => EvLate,
            Ev_BcTickMissing  => EvMissing,
            Ev_BcTickEarly    => EvEarly,
            Ev_BcListEnd      => EvListEnd,
            Ev_BcStopped      => EvStopped,
            Ev_BcStartRefused => EvRefused,
            Ev_BcRoleErr      => EvRoleErr
        );

    -- Transmitter state of the codec, forced off as by the fail-safe timer; transmission result forced
    TxEnBc     <= StatTxEn and not TbForceTxOff;
    TxResultBc <= TbForceTxResult when TbForceTxResult /= "00" else TxResult;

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
            Cfg_MonEn     => '0',
            Tx_Valid      => TxValid,
            Tx_Ready      => TxReady,
            Tx_Sync       => TxSync,
            Tx_Data       => TxData,
            Tx_Last       => TxLast,
            Tx_Bus        => TxBus,
            Tx_Abort      => TxAbort,
            Tx_Busy       => open,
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
            Sd_Set        => TbSdSet,
            Sd_Clr        => TbSdClr,
            Fs_Clr        => FsClr,
            Stat_TxEn     => StatTxEn,
            Stat_Shutdown => open,
            Stat_FailSafe => open,
            Mon_Error     => open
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

    i_rt : entity work.o1553_tb_rt;

    -- Memory model: a read accepted at a clock edge is answered MemLatency_g edges later; every write is checked
    -- against the owners of the words
    p_mem : process (TbClk) is
        type Rsp_t is record
            Valid : std_logic;
            Data  : std_logic_vector(15 downto 0);
            Ded   : std_logic;
        end record;

        type Pipe_t is array (0 to 8) of Rsp_t;

        constant Empty_c : Rsp_t := (Valid => '0', Data => x"0000", Ded => '0');

        variable Pipe_v : Pipe_t    := (others => Empty_c);
        variable Addr_v : natural;
        variable Ok_v   : boolean;
        variable D_v    : std_logic_vector(15 downto 0);
        variable Ded_v  : std_logic;
        variable S1_v   : positive  := 271;
        variable S2_v   : positive  := 828;
        variable R_v    : real;
        variable Held_v : std_logic := '0';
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
                    TbMem_v.bcWrite(Addr_v, MemWrData, now, to_integer(unsigned(TbLogWrIdx)), Ok_v);
                    if not Ok_v then
                        alert(ERROR, "o1553_bc_th: write of the BC to address 0x" & to_hstring(to_unsigned(Addr_v, 16)) &
                                     " violates the ownership or the publication order");
                    end if;
                else
                    TbMem_v.bcRead(Addr_v, now, D_v, Ded_v);
                    Pipe_v(MemLatency_g - 1) := (Valid => '1',
                                                 Data => D_v,
                                                 Ded => Ded_v);
                end if;
            end if;
            MemRspVal  <= Pipe_v(0).Valid;
            MemRspData <= Pipe_v(0).Data;
            MemRspDed  <= Pipe_v(0).Ded;

            -- Wait cycles: every request, or a request at random, is held back for one cycle (a host access, D8)
            uniform(S1_v, S2_v, R_v);
            Held_v := MemValid and not MemReady;

            case TbMem_v.getWait is

                when TbWaitNone =>
                    MemReady <= '1';

                when TbWaitAlways =>
                    MemReady <= Held_v;

                when TbWaitRandom =>
                    MemReady <= '1' when R_v < 0.5 or Held_v = '1' else '0';

            end case;

        end if;
    end process;

    -- Host roles: time tag in microseconds; event log index advanced by every record
    p_host : process (TbClk) is
        variable Cyc_v : natural := 0;
    begin
        if rising_edge(TbClk) then
            if TbRst = '1' then
                Cyc_v      := 0;
                TbTimeTag  <= (others => '0');
                TbLogWrIdx <= (others => '0');
            else
                if Cyc_v = ClkFreqHz_g / 1_000_000 - 1 then
                    Cyc_v     := 0;
                    TbTimeTag <= std_logic_vector(unsigned(TbTimeTag) + 1);
                else
                    Cyc_v := Cyc_v + 1;
                end if;
                if LogPush = '1' then
                    TbLogWrIdx <= std_logic_vector(unsigned(TbLogWrIdx) + 1);
                end if;
            end if;
        end if;
    end process;

    -- Log of the outputs: an output seen at a rising edge was set at the edge before
    p_log : process (TbClk) is
    begin
        if rising_edge(TbClk) and TbRst = '0' then
            if EvFrame = '1' then
                logEv(TbEvFrame, x"00" & TbStatFrameNum);
            end if;
            if TbFrameSync = '1' then
                -- Combinational output: set in the cycle that ends at this edge
                TbEv_v.push((Kind => TbEvFrameSync, T => now - Period_c, Data => x"00" & TbFrameNum, Info => x"00"));
            end if;
            if EvBusy = '1' then
                logEv(TbEvBusy, x"0000");
            end if;
            if EvNotSent = '1' then
                logEv(TbEvNotSent, x"0000");
            end if;
            if EvLate = '1' then
                logEv(TbEvLate, x"0000");
            end if;
            if EvMissing = '1' then
                logEv(TbEvTickMissing, x"0000");
            end if;
            if EvEarly = '1' then
                logEv(TbEvTickEarly, x"0000");
            end if;
            if EvListEnd = '1' then
                logEv(TbEvListEnd, x"0000");
            end if;
            if EvStopped = '1' then
                logEv(TbEvStopped, x"0000");
            end if;
            if EvRefused = '1' then
                logEv(TbEvStartRefused, x"0000");
            end if;
            if EvRoleErr = '1' then
                logEv(TbEvRoleErr, x"0000");
            end if;
            if LogPush = '1' then
                logEv(TbEvLogPush, "0000000" & LogIrq & TbLogWrIdx);
            end if;
            if FsClr /= "00" then
                logEv(TbEvFsClr, x"000" & "00" & FsClr);
            end if;
            if TxAbort = '1' then
                logEv(TbEvTxAbort, x"0000");
            end if;

            -- Word events of the codec
            for b in 0 to 1 loop
                if RxValid(b) = '1' then
                    TbEv_v.push((Kind => TbEvRxWord, T => now - Period_c, Data => RxData(16 * b + 15 downto 16 * b),
                                 Info => std_logic_vector(to_unsigned(b, 1)) & RxSync(b) & RxOwn(b) & RxContig(b) & '0' &
                                         RxError(3 * b + 2 downto 3 * b)));
                end if;
            end loop;

        end if;
    end process;

end architecture;
