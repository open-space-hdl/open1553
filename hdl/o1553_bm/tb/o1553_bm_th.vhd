---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Harness of the o1553_bm testbench: clock, the BM with o1553_codec, the bus model of both buses,
-- the memory model on the memory port, the time base and the log of the events of the BM.
--
-- Documentation: hdl/o1553_bm/docs/verification_plan.md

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
    use work.o1553_bm_tb_pkg.all;
    use work.o1553_bm_tb_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_bm_th is
    generic (
        ClkFreqHz_g  : positive;
        SyncStages_g : positive;
        MemLatency_g : positive
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_bm_th is

    constant Period_c : time     := 1 sec / ClkFreqHz_g;
    constant Mhz_c    : positive := ClkFreqHz_g / 1_000_000;

    -- Transceiver signals
    signal BusTxP   : std_logic_vector(1 downto 0);
    signal BusTxN   : std_logic_vector(1 downto 0);
    signal BusTxInh : std_logic_vector(1 downto 0);
    signal BusRxEn  : std_logic_vector(1 downto 0);
    signal BusRxP   : std_logic_vector(1 downto 0);
    signal BusRxN   : std_logic_vector(1 downto 0);

    -- Codec to BM
    signal RxValid  : std_logic_vector(1 downto 0);
    signal RxSync   : std_logic_vector(1 downto 0);
    signal RxData   : std_logic_vector(31 downto 0);
    signal RxError  : std_logic_vector(5 downto 0);
    signal RxContig : std_logic_vector(1 downto 0);
    signal RxGap    : std_logic_vector(31 downto 0);
    signal RxOwn    : std_logic_vector(1 downto 0);
    signal RxNoWord : std_logic_vector(1 downto 0);
    signal RxNoLen  : std_logic_vector(31 downto 0);

    -- Memory port
    signal MemValid   : std_logic;
    signal MemReady   : std_logic                     := '1';
    signal MemAddr    : std_logic_vector(12 downto 0);
    signal MemWrite   : std_logic;
    signal MemWrData  : std_logic_vector(15 downto 0);
    signal MemRspVal  : std_logic                     := '0';
    signal MemRspData : std_logic_vector(15 downto 0) := (others => '0');
    signal MemRspDed  : std_logic                     := '0';

    -- Events
    signal EvRecord : std_logic;
    signal EvOvf    : std_logic;
    signal EvLevel  : std_logic;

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
            Tx_Valid      => TbTxValid,
            Tx_Ready      => TbTxReady,
            Tx_Sync       => TbTxSync,
            Tx_Data       => TbTxData,
            Tx_Last       => TbTxLast,
            Tx_Bus        => TbTxBus,
            Tx_Abort      => '0',
            Tx_Busy       => open,
            Tx_Done       => open,
            Tx_Result     => open,
            Tx_Suppressed => open,
            Rx_Valid      => RxValid,
            Rx_Sync       => RxSync,
            Rx_Data       => RxData,
            Rx_Error      => RxError,
            Rx_Contig     => RxContig,
            Rx_Gap        => RxGap,
            Rx_Own        => RxOwn,
            Rx_Active     => open,
            Rx_NoWord     => RxNoWord,
            Rx_NoWordLen  => RxNoLen,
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

    i_dut : entity work.o1553_bm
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
            Rx_NoWord        => RxNoWord,
            Rx_NoWordLen     => RxNoLen,
            Mem_Req_Valid    => MemValid,
            Mem_Req_Ready    => MemReady,
            Mem_Req_Addr     => MemAddr,
            Mem_Req_Write    => MemWrite,
            Mem_Req_WrData   => MemWrData,
            Mem_Rsp_Valid    => MemRspVal,
            Mem_Rsp_Data     => MemRspData,
            Mem_Rsp_Ded      => MemRspDed,
            Mem_InitDone     => TbMemInitDone,
            Time_Tag         => TbTimeTag,
            Stat_BcActive    => TbBcActive,
            Cfg_BmEn         => TbCfgEn,
            Cfg_BmFilter     => TbCfgFilter,
            Cfg_BmOutside    => TbCfgOutside,
            Cfg_BmActivity   => TbCfgActivity,
            Cfg_BmTimeout    => TbCfgTimeout,
            Cfg_BmRingBase   => TbCfgRingBase,
            Cfg_BmRingSize   => TbCfgRingSize,
            Cfg_BmFilterBase => TbCfgFiltBase,
            Cfg_BmRdIdx      => TbCfgRdIdx,
            Cfg_BmIrqLevel   => TbCfgIrqLevel,
            Cmd_BmLostClr    => TbCmdLostClr,
            Stat_BmActive    => TbStatActive,
            Stat_BmWrIdx     => TbStatWrIdx,
            Stat_BmLost      => TbStatLost,
            Stat_BmSeq       => TbStatSeq,
            Ev_BmRecord      => EvRecord,
            Ev_BmOverflow    => EvOvf,
            Ev_BmLevel       => EvLevel,
            ErrInj_BitFlip   => TbErrFlip,
            ErrInj_Valid     => TbErrValid
        );

    -- Memory model: a read accepted at a clock edge is answered MemLatency_g edges later; every access of the BM
    -- is checked against its regions (BM-RG-04)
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
        variable S1_v   : positive  := 377;
        variable S2_v   : positive  := 1009;
        variable R_v    : real;
        variable Held_v : std_logic := '0';
        variable Cyc_v  : natural   := 0;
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
                    TbMem_v.bmWrite(Addr_v, MemWrData, now, Ok_v);
                    if not Ok_v then
                        alert(ERROR, "o1553_bm_th: write of the BM outside the ring, address 0x" &
                                     to_hstring(to_unsigned(Addr_v, 16)));
                    end if;
                else
                    TbMem_v.bmRead(Addr_v, now, D_v, Ded_v, Ok_v);
                    if not Ok_v then
                        alert(ERROR, "o1553_bm_th: read of the BM outside the filter table, address 0x" &
                                     to_hstring(to_unsigned(Addr_v, 16)));
                    end if;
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
            Cyc_v  := (Cyc_v + 1) mod (20 * Mhz_c);
            Held_v := MemValid and not MemReady;

            case TbMem_v.getWait is

                when TbWaitNone =>
                    MemReady <= '1';

                when TbWaitAlways =>
                    MemReady <= Held_v;

                when TbWaitRandom =>
                    MemReady <= '1' when R_v < 0.5 or Held_v = '1' else '0';

                when TbWaitWorst =>
                    MemReady <= '1' when Held_v = '1' and Cyc_v >= 20 else '0';

                when TbWaitStop =>
                    MemReady <= '0';

            end case;

        end if;
    end process;

    -- Time base: microseconds since the end of the reset
    p_time : process (TbClk) is
        variable Cyc_v : natural := 0;
    begin
        if rising_edge(TbClk) then
            if TbRst = '1' then
                Cyc_v     := 0;
                TbT0      <= now;
                TbTimeTag <= (others => '0');
            else
                Cyc_v     := Cyc_v + 1;
                TbTimeTag <= std_logic_vector(to_unsigned(Cyc_v / Mhz_c, 32));
            end if;
        end if;
    end process;

    -- Event log: an output seen at a rising edge was set at the edge before
    p_log : process (TbClk) is
    begin
        if rising_edge(TbClk) and TbRst = '0' then
            if EvRecord = '1' then
                TbEv_v.push(TbEvRecord, now - Period_c);
            end if;
            if EvOvf = '1' then
                TbEv_v.push(TbEvOverflow, now - Period_c);
            end if;
            if EvLevel = '1' then
                TbEv_v.push(TbEvLevel, now - Period_c);
            end if;
        end if;
    end process;

end architecture;
