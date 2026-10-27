---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Harness of the testbench of the remote terminal model: clock, the verified o1553_codec as the bus
-- controller side (the test sequence drives its transmit stream), the bus model and the remote terminal
-- model on both buses, and the log of the words the codec decodes.
--
-- Documentation: hdl/o1553_bc/docs/verification_plan.md (section 8)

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
    use work.o1553_tb_rt_tb_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_tb_rt_th is
    generic (
        ClkFreqHz_g : positive := 100_000_000
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_tb_rt_th is

    -- The clock period follows from the frequency generic of the testbench
    constant Period_c : time := 1 sec / ClkFreqHz_g;

    signal BusTxP   : std_logic_vector(1 downto 0);
    signal BusTxN   : std_logic_vector(1 downto 0);
    signal BusTxInh : std_logic_vector(1 downto 0);
    signal BusRxEn  : std_logic_vector(1 downto 0);
    signal BusRxP   : std_logic_vector(1 downto 0);
    signal BusRxN   : std_logic_vector(1 downto 0);
    signal RxValid  : std_logic_vector(1 downto 0);
    signal RxSync   : std_logic_vector(1 downto 0);
    signal RxData   : std_logic_vector(31 downto 0);
    signal RxError  : std_logic_vector(5 downto 0);
    signal RxContig : std_logic_vector(1 downto 0);

begin

    i_ti_uvvm_engine : entity uvvm_vvc_framework.ti_uvvm_engine;

    p_clk : process is
    begin
        TbClk <= '0';
        wait for Period_c / 2;
        TbClk <= '1';
        wait for Period_c - Period_c / 2;
    end process;

    i_codec : entity work.o1553_codec
        generic map (
            ClkFreq_g    => real(ClkFreqHz_g),
            SyncStages_g => 2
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
            Cfg_BusEn     => "11",
            Cfg_MonEn     => '0',
            Tx_Valid      => TbTxValid,
            Tx_Ready      => TbTxReady,
            Tx_Sync       => TbTxSync,
            Tx_Data       => TbTxData,
            Tx_Last       => TbTxLast,
            Tx_Bus        => TbTxBus,
            Tx_Abort      => '0',
            Tx_Busy       => open,
            Tx_Done       => TbTxDone,
            Tx_Result     => open,
            Tx_Suppressed => open,
            Rx_Valid      => RxValid,
            Rx_Sync       => RxSync,
            Rx_Data       => RxData,
            Rx_Error      => RxError,
            Rx_Contig     => RxContig,
            Rx_Gap        => open,
            Rx_Own        => open,
            Rx_Active     => open,
            Sd_Set        => "00",
            Sd_Clr        => "00",
            Fs_Clr        => "00",
            Stat_TxEn     => open,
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

    -- Log of the words the codec decodes: an output seen at a rising edge was set at the edge before
    p_log : process (TbClk) is
        variable Cnt_v : TbRtmCnt_t := (0, 0);
        variable Ev_v  : TbRtmEv_t;
    begin
        if rising_edge(TbClk) and TbRst = '0' then

            for b in 0 to 1 loop
                if RxValid(b) = '1' then
                    Ev_v.T      := now - Period_c;
                    Ev_v.Sync   := RxSync(b);
                    Ev_v.Data   := RxData(16 * b + 15 downto 16 * b);
                    Ev_v.Err    := RxError(3 * b + 2 downto 3 * b);
                    Ev_v.Contig := RxContig(b);
                    if Cnt_v(b) <= TbRtmEvArr_t'high then
                        TbEvLog(b)(Cnt_v(b)) <= Ev_v;
                    end if;
                    Cnt_v(b) := Cnt_v(b) + 1;
                end if;
            end loop;

            TbEvCnt <= Cnt_v;
        end if;
    end process;

end architecture;
