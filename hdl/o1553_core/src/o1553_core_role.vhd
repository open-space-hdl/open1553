---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Role of the Open1553 core (D20): the encoder stream and the fail-safe release of the active protocol
-- engine, the result of a transmission to the engine that started it, the transmission abort and the
-- record events of both engines, and the RT held disabled while the BC is active. With the BM, the start
-- condition of the BC (D27). The paths of the encoder stream are combinational; one register holds the owner
-- of the transmission in progress.
--
-- Documentation: hdl/o1553_core/docs/architecture.md (section 3.1)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_core_role is
    port (
        Clk              : in    std_logic;
        Rst              : in    std_logic;
        -- Role: Stat_BcActive of o1553_bc, '1' only while its role copies say BC
        Bc_Active        : in    std_logic;
        -- RT enable: CONTROL.RT_EN of the host interface, and the enable the RT sees
        Cfg_RtEnIn       : in    std_logic;
        Rt_CfgRtEn       : out   std_logic;
        -- Start condition of the BC: a message of the RT in progress, BM_CONTROL.EN and the activity of the BM
        -- ('0' without the BM), into Rt_MsgActive of o1553_bc
        Rt_MsgActive     : in    std_logic;
        Bm_En            : in    std_logic;
        Bm_Active        : in    std_logic;
        Bc_StartBlock    : out   std_logic;
        -- Transmit stream, fail-safe release and record events of the RT
        Rt_TxValid       : in    std_logic;
        Rt_TxReady       : out   std_logic;
        Rt_TxSync        : in    std_logic;
        Rt_TxData        : in    std_logic_vector(15 downto 0);
        Rt_TxLast        : in    std_logic;
        Rt_TxBus         : in    std_logic;
        Rt_TxAbort       : in    std_logic;
        Rt_TxDone        : out   std_logic;
        Rt_TxResult      : out   std_logic_vector(1 downto 0);
        Rt_TxSuppressed  : out   std_logic;
        Rt_FsClr         : in    std_logic_vector(1 downto 0);
        Rt_LogPush       : in    std_logic;
        Rt_LogIrq        : in    std_logic;
        -- Transmit stream, fail-safe release and record events of the BC
        Bc_TxValid       : in    std_logic;
        Bc_TxReady       : out   std_logic;
        Bc_TxSync        : in    std_logic;
        Bc_TxData        : in    std_logic_vector(15 downto 0);
        Bc_TxLast        : in    std_logic;
        Bc_TxBus         : in    std_logic;
        Bc_TxAbort       : in    std_logic;
        Bc_TxDone        : out   std_logic;
        Bc_TxResult      : out   std_logic_vector(1 downto 0);
        Bc_TxSuppressed  : out   std_logic;
        Bc_FsClr         : in    std_logic_vector(1 downto 0);
        Bc_LogPush       : in    std_logic;
        Bc_LogIrq        : in    std_logic;
        -- Encoder and fail-safe release of the codec
        Tx_Valid         : out   std_logic;
        Tx_Ready         : in    std_logic;
        Tx_Sync          : out   std_logic;
        Tx_Data          : out   std_logic_vector(15 downto 0);
        Tx_Last          : out   std_logic;
        Tx_Bus           : out   std_logic;
        Tx_Abort         : out   std_logic;
        Tx_Busy          : in    std_logic;
        Tx_Done          : in    std_logic;
        Tx_Result        : in    std_logic_vector(1 downto 0);
        Tx_Suppressed    : in    std_logic;
        Fs_Clr           : out   std_logic_vector(1 downto 0);
        -- Record events into the event log of the host interface
        Log_Push         : out   std_logic;
        Log_Irq          : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_core_role is

    type TwoProcess_r is record
        -- Owner of the transmission in progress: '1' the BC, '0' the RT
        Owner : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;

begin

    p_comb : process (all) is
        variable v : TwoProcess_r;
    begin
        v := r;

        -- The owner follows the role while the encoder is idle and holds during a transmission, so the end of a
        -- transmission of the BC aborted at a role error reaches the BC, never the RT
        if Tx_Busy = '0' then
            v.Owner := Bc_Active;
        end if;

        r_next <= v;
    end process;

    -- Encoder stream of the active engine; Tx_Ready to that engine only (D20)
    Tx_Valid   <= Bc_TxValid when Bc_Active = '1' else Rt_TxValid;
    Tx_Sync    <= Bc_TxSync when Bc_Active = '1' else Rt_TxSync;
    Tx_Data    <= Bc_TxData when Bc_Active = '1' else Rt_TxData;
    Tx_Last    <= Bc_TxLast when Bc_Active = '1' else Rt_TxLast;
    Tx_Bus     <= Bc_TxBus when Bc_Active = '1' else Rt_TxBus;
    Rt_TxReady <= Tx_Ready and not Bc_Active;
    Bc_TxReady <= Tx_Ready and Bc_Active;

    -- Abort of either engine: the abort of the BC in the cycle of a role error reaches the encoder although the
    -- stream already follows the RT (CORE-RL-03)
    Tx_Abort <= Rt_TxAbort or Bc_TxAbort;

    -- Result of a transmission to its owner
    Rt_TxDone       <= Tx_Done and not r.Owner;
    Rt_TxResult     <= Tx_Result when r.Owner = '0' else (others => '0');
    Rt_TxSuppressed <= Tx_Suppressed and not r.Owner;
    Bc_TxDone       <= Tx_Done and r.Owner;
    Bc_TxResult     <= Tx_Result when r.Owner = '1' else (others => '0');
    Bc_TxSuppressed <= Tx_Suppressed and r.Owner;

    -- Fail-safe release of the active engine; the RT releases no cut in the BC role (I20, CORE-RL-02)
    Fs_Clr <= Bc_FsClr when Bc_Active = '1' else Rt_FsClr;

    -- RT held disabled while the BC is active (D20)
    Rt_CfgRtEn <= Cfg_RtEnIn and not Bc_Active;

    -- The BC refuses a start while the BM is enabled or active (D27); the enable covers the cycle in which both
    -- would start at the end of the memory initialisation, the activity the cycle after a clear of the enable
    Bc_StartBlock <= Rt_MsgActive or Bm_En or Bm_Active;

    -- Record events of both engines; they never coincide (D20, CORE-RL-05)
    Log_Push <= Rt_LogPush or Bc_LogPush;
    Log_Irq  <= (Rt_LogPush and Rt_LogIrq) or (Bc_LogPush and Bc_LogIrq);

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.Owner <= '0';
            end if;
        end if;
    end process;

    -- synthesis translate_off
    p_check : process (Clk) is
    begin
        if rising_edge(Clk) then
            assert Rst = '1' or not (Rt_LogPush = '1' and Bc_LogPush = '1')
                report "o1553_core_role: record events of both engines in one cycle"
                severity error;
        end if;
    end process;

    -- synthesis translate_on

end architecture;
