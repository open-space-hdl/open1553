---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Harness of the o1553_core testbench: clock, the core, the bus model and the remote terminal model of
-- tb/ on both buses, the UVVM AXI4-Lite VVC as the host, the monitor of the host reads, the log of the
-- indications and the log of the frame start outputs of the BC; the error injection of the buffer memory and
-- of the message buffers of the BM.
--
-- Documentation: hdl/o1553_core/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library uvvm_vvc_framework;

library work;
    use work.o1553_core_tb_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_core_th is
    generic (
        ClkFreqHz_g        : positive;
        SyncStages_g       : positive;
        RamRdLatency_g     : positive;
        EccPipeline_g      : natural;
        IncludeBc_g        : boolean;
        AllowOpenProfile_g : boolean;
        IncludeBm_g        : boolean;
        IncludeDbt_g       : boolean
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_core_th is

    -- The clock period follows from the frequency generic of the testbench
    constant Period_c : time := 1 sec / ClkFreqHz_g;
    -- Instance of the AXI4-Lite VVC
    constant Axi_c    : natural := 1;

    -- Host port
    signal ArAddr  : std_logic_vector(15 downto 0);
    signal ArValid : std_logic;
    signal ArReady : std_logic;
    signal AwAddr  : std_logic_vector(15 downto 0);
    signal AwValid : std_logic;
    signal AwReady : std_logic;
    signal WData   : std_logic_vector(31 downto 0);
    signal WStrb   : std_logic_vector(3 downto 0);
    signal WValid  : std_logic;
    signal WReady  : std_logic;
    signal BResp   : std_logic_vector(1 downto 0);
    signal BValid  : std_logic;
    signal BReady  : std_logic;
    signal RData   : std_logic_vector(31 downto 0);
    signal RResp   : std_logic_vector(1 downto 0);
    signal RValid  : std_logic;
    signal RReady  : std_logic;

    -- Bus
    signal BusTxP   : std_logic_vector(1 downto 0);
    signal BusTxN   : std_logic_vector(1 downto 0);
    signal BusTxInh : std_logic_vector(1 downto 0);
    signal BusRxEn  : std_logic_vector(1 downto 0);
    signal BusRxP   : std_logic_vector(1 downto 0);
    signal BusRxN   : std_logic_vector(1 downto 0);

begin

    i_ti_uvvm_engine : entity uvvm_vvc_framework.ti_uvvm_engine;

    p_clk : process is
    begin
        TbClk <= '0';
        wait for Period_c / 2;
        TbClk <= '1';
        wait for Period_c - Period_c / 2;
    end process;

    i_dut : entity work.o1553_core
        generic map (
            ClkFreq_g          => real(ClkFreqHz_g),
            ScrubPeriod_g      => 0.0,
            SyncStages_g       => SyncStages_g,
            RamRdLatency_g     => RamRdLatency_g,
            EccPipeline_g      => EccPipeline_g,
            IncludeBc_g        => IncludeBc_g,
            AllowOpenProfile_g => AllowOpenProfile_g,
            IncludeBm_g        => IncludeBm_g,
            IncludeDbt_g       => IncludeDbt_g
        )
        port map (
            Clk               => TbClk,
            Rst               => TbRst,
            S_AxiLite_ArAddr  => ArAddr,
            S_AxiLite_ArValid => ArValid,
            S_AxiLite_ArReady => ArReady,
            S_AxiLite_AwAddr  => AwAddr,
            S_AxiLite_AwValid => AwValid,
            S_AxiLite_AwReady => AwReady,
            S_AxiLite_WData   => WData,
            S_AxiLite_WStrb   => WStrb,
            S_AxiLite_WValid  => WValid,
            S_AxiLite_WReady  => WReady,
            S_AxiLite_BResp   => BResp,
            S_AxiLite_BValid  => BValid,
            S_AxiLite_BReady  => BReady,
            S_AxiLite_RData   => RData,
            S_AxiLite_RResp   => RResp,
            S_AxiLite_RValid  => RValid,
            S_AxiLite_RReady  => RReady,
            Irq               => TbIrq,
            Bus_TxP           => BusTxP,
            Bus_TxN           => BusTxN,
            Bus_TxInh         => BusTxInh,
            Bus_RxEn          => BusRxEn,
            Bus_RxP           => BusRxP,
            Bus_RxN           => BusRxN,
            Rt_Addr           => TbRtAddr,
            Rt_AddrParity     => TbRtAddrPar,
            Rt_TimeSync       => TbTimeSync,
            Rt_FrameSync      => TbFrameSync,
            Rt_SyncData       => TbSyncData,
            Rt_ResetReq       => TbResetReq,
            Rt_SelfTestReq    => TbSelfTest,
            ErrInj_BitFlip    => TbErrInjFlip,
            ErrInj_Valid      => TbErrInjValid,
            Bc_TimeTick       => TbBcTick,
            Bc_FrameSync      => TbBcFrameSync,
            Bc_FrameNum       => TbBcFrameNum,
            ErrInj_RoleFlip   => TbRoleFlip,
            ErrInj_BmBitFlip  => TbBmErrFlip,
            ErrInj_BmValid    => TbBmErrValid
        );

    i_axi : entity work.o1553_tb_axilite_master
        generic map (
            InstanceIdx_g => Axi_c,
            AddrWidth_g   => 16
        )
        port map (
            Clk     => TbClk,
            ArAddr  => ArAddr,
            ArValid => ArValid,
            ArReady => ArReady,
            AwAddr  => AwAddr,
            AwValid => AwValid,
            AwReady => AwReady,
            WData   => WData,
            WStrb   => WStrb,
            WValid  => WValid,
            WReady  => WReady,
            BResp   => BResp,
            BValid  => BValid,
            BReady  => BReady,
            RData   => RData,
            RResp   => RResp,
            RValid  => RValid,
            RReady  => RReady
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

    -- Remote terminals of the BC role (only the terminals that the test sequence makes present answer)
    i_rt : entity work.o1553_tb_rt;

    -- Frame start outputs: Bc_FrameSync is combinational, so a '1' seen at a rising edge was set in the cycle that
    -- ends there
    p_fs : process is
    begin
        wait until rising_edge(TbClk);
        if TbBcFrameSync = '1' then
            TbFsTime(TbFsCnt mod 256) <= now - Period_c;
            TbFsNum(TbFsCnt mod 256)  <= TbBcFrameNum;
            TbFsCnt                   <= TbFsCnt + 1;
        elsif TbBcFrameNum /= x"00" then
            TbFsNumOther <= TbFsNumOther + 1;
        end if;
    end process;

    -- Host port monitor: cycles from the read address handshake to the read data handshake, per read
    p_rdmon : process is
        variable Start_v   : natural := 0;
        variable Cycle_v   : natural := 0;
        variable Busy_v    : boolean := false;
        variable Max_v     : natural := 0;
        variable ClrSeen_v : boolean := false;
    begin
        wait until rising_edge(TbClk);
        Cycle_v := Cycle_v + 1;
        if TbRdLatClr /= ClrSeen_v then
            ClrSeen_v := TbRdLatClr;
            Max_v     := 0;
        end if;
        if ArValid = '1' and ArReady = '1' then
            Start_v := Cycle_v;
            Busy_v  := true;
        end if;
        if RValid = '1' and RReady = '1' and Busy_v then
            Busy_v       := false;
            TbRdLatLast  <= Cycle_v - Start_v;
            TbRdRespLast <= RResp;
            if RResp = "00" and Cycle_v - Start_v > Max_v then
                Max_v := Cycle_v - Start_v;
            end if;
        end if;
        TbRdLatMax <= Max_v;
    end process;

    -- Indications: count and time of the rising edge of each pulse; the data word with the frame synchronisation
    p_ind : process is
        variable Last_v : std_logic_vector(3 downto 0) := "0000";
        variable Now_v  : std_logic_vector(3 downto 0);
    begin
        wait until rising_edge(TbClk);
        Now_v := TbSelfTest & TbResetReq & TbFrameSync & TbTimeSync;

        for i in 0 to 3 loop
            if Now_v(i) = '1' and Last_v(i) /= '1' then
                TbIndCnt(i)  <= TbIndCnt(i) + 1;
                TbIndTime(i) <= now;
                if i = 1 then
                    TbIndSyncData <= TbSyncData;
                end if;
            end if;
        end loop;

        Last_v := Now_v;
    end process;

end architecture;
