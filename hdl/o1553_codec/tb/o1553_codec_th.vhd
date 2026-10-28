---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Harness of the o1553_codec testbench: clock, the codec, the bus model of tb/ on both buses and the
-- log of the events of the codec (word events with the clock edge of the event register, transmission
-- results, loopback errors, acceptance cycles of further words).
--
-- Documentation: hdl/o1553_codec/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library uvvm_util;
    context uvvm_util.uvvm_util_context;

library uvvm_vvc_framework;

library work;
    use work.o1553_codec_tb_pkg.all;
    use work.o1553_codec_tb_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_codec_th is
    generic (
        ClkFreqHz_g  : positive;
        SyncStages_g : positive
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_codec_th is

    -- The clock period follows from the frequency generic of the testbench
    constant Period_c : time := 1 sec / ClkFreqHz_g;

    -- Receiver outputs of the model
    signal ModelRxP : std_logic_vector(1 downto 0);
    signal ModelRxN : std_logic_vector(1 downto 0);

begin

    i_ti_uvvm_engine : entity uvvm_vvc_framework.ti_uvvm_engine;

    p_clk : process is
    begin
        TbClk <= '0';
        wait for Period_c / 2;
        TbClk <= '1';
        wait for Period_c - Period_c / 2;
    end process;

    i_dut : entity work.o1553_codec
        generic map (
            ClkFreq_g    => real(ClkFreqHz_g),
            SyncStages_g => SyncStages_g
        )
        port map (
            Clk           => TbClk,
            Rst           => TbRst,
            Bus_TxP       => TbBusTxP,
            Bus_TxN       => TbBusTxN,
            Bus_TxInh     => TbBusTxInh,
            Bus_RxEn      => TbBusRxEn,
            Bus_RxP       => TbBusRxP,
            Bus_RxN       => TbBusRxN,
            Cfg_BusEn     => TbCfgBusEn,
            Cfg_MonEn     => TbCfgMonEn,
            Tx_Valid      => TbTxValid,
            Tx_Ready      => TbTxReady,
            Tx_Sync       => TbTxSync,
            Tx_Data       => TbTxData,
            Tx_Last       => TbTxLast,
            Tx_Bus        => TbTxBus,
            Tx_Abort      => TbTxAbort,
            Tx_Busy       => TbTxBusy,
            Tx_Done       => TbTxDone,
            Tx_Result     => TbTxResult,
            Tx_Suppressed => TbTxSupp,
            Rx_Valid      => TbRxValid,
            Rx_Sync       => TbRxSync,
            Rx_Data       => TbRxData,
            Rx_Error      => TbRxError,
            Rx_Contig     => TbRxContig,
            Rx_Gap        => TbRxGap,
            Rx_Own        => TbRxOwn,
            Rx_Active     => TbRxActive,
            Rx_NoWord     => TbRxNoWord,
            Rx_NoWordLen  => TbRxNoLen,
            Sd_Set        => TbSdSet,
            Sd_Clr        => TbSdClr,
            Fs_Clr        => TbFsClr,
            Stat_TxEn     => TbStatTxEn,
            Stat_Shutdown => TbStatShut,
            Stat_FailSafe => TbStatFs,
            Mon_Error     => TbMonError
        );

    i_bus : entity work.o1553_tb_bus
        port map (
            Bus_TxP   => TbBusTxP,
            Bus_TxN   => TbBusTxN,
            Bus_TxInh => TbBusTxInh,
            Bus_RxEn  => TbBusRxEn,
            Bus_RxP   => ModelRxP,
            Bus_RxN   => ModelRxN
        );

    TbBusRxP <= ModelRxP or TbRxBoth;
    TbBusRxN <= ModelRxN or TbRxBoth;

    -- Event log: an output seen at a rising edge was set at the edge before
    p_log : process (TbClk) is
        variable Ev_v       : RxEv_t;
        variable PrevBusy_v : std_logic                    := '0';
        variable PrevAct_v  : std_logic_vector(1 downto 0) := "00";
    begin
        if rising_edge(TbClk) and TbRst = '0' then
            if TbTxBusy /= PrevBusy_v then
                TbEv_v.busyPush(now - Period_c);
            end if;

            for b in 0 to 1 loop
                if TbRxActive(b) /= PrevAct_v(b) then
                    TbEv_v.actPush(b, now - Period_c);
                end if;
                if TbRxValid(b) = '1' then
                    Ev_v.T      := now - Period_c;
                    Ev_v.Sync   := TbRxSync(b);
                    Ev_v.Data   := TbRxData(16 * b + 15 downto 16 * b);
                    Ev_v.Err    := TbRxError(3 * b + 2 downto 3 * b);
                    Ev_v.Contig := TbRxContig(b);
                    Ev_v.Gap    := to_integer(unsigned(TbRxGap(16 * b + 15 downto 16 * b)));
                    Ev_v.Own    := TbRxOwn(b);
                    TbEv_v.rxPush(b, Ev_v);
                end if;
                if TbRxNoWord(b) = '1' then
                    TbEv_v.noWordPush(b, (T   => now - Period_c,
                                          Len => to_integer(unsigned(TbRxNoLen(16 * b + 15 downto 16 * b)))));
                end if;
                if TbMonError(b) = '1' then
                    TbEv_v.monPush(b, now - Period_c);
                end if;
            end loop;

            if TbTxDone = '1' then
                TbEv_v.txPush((T => now - Period_c, Result => TbTxResult, Supp => TbTxSupp));
            end if;
            if TbTxReady = '1' and TbTxBusy = '1' then
                TbEv_v.readyPush(now);
            end if;
        end if;
        if rising_edge(TbClk) then
            PrevBusy_v := TbTxBusy;
            PrevAct_v  := TbRxActive;
        end if;
    end process;

end architecture;
