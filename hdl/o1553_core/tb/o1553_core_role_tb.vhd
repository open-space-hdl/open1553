---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Unit testbench of o1553_core_role (TC-CORE-20, TC-CORE-29): random streams, aborts, fail-safe releases and
-- record events of both engines, random handshakes and Tx_Busy of the codec, random terms of the start condition
-- of the BC, and changes of the role in every phase of a transmission. A checker compares every output in every cycle with a reference model of
-- architecture section 3.1, which keeps its own owner of the transmission in progress; each test
-- counts the situations it is about, so that a fault of a path cannot pass unseen.
--
-- Documentation: hdl/o1553_core/docs/verification_plan.md (section 9)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;
    use ieee.math_real.all;

library uvvm_util;
    context uvvm_util.uvvm_util_context;

library vunit_lib;
    context vunit_lib.vunit_context;

library work;
    use work.o1553_tb_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_core_role_tb is
    generic (
        runner_cfg : string
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_core_role_tb is

    constant Period_c : time := 10 ns;

    -- Text that marks the end of a test for the post check of vunit_config.py
    constant EndMark_c : string := "o1553_core_role_tb: end of the test";

    signal Clk : std_logic := '0';
    signal Rst : std_logic := '1';

    -- Inputs of the role
    signal BcActive     : std_logic                     := '0';
    signal RtEnIn       : std_logic                     := '0';
    signal RtTxValid    : std_logic                     := '0';
    signal RtTxSync     : std_logic                     := '0';
    signal RtTxData     : std_logic_vector(15 downto 0) := (others => '0');
    signal RtTxLast     : std_logic                     := '0';
    signal RtTxBus      : std_logic                     := '0';
    signal RtTxAbort    : std_logic                     := '0';
    signal RtFsClr      : std_logic_vector(1 downto 0)  := (others => '0');
    signal RtLogPush    : std_logic                     := '0';
    signal RtLogIrq     : std_logic                     := '0';
    signal BcTxValid    : std_logic                     := '0';
    signal BcTxSync     : std_logic                     := '0';
    signal BcTxData     : std_logic_vector(15 downto 0) := (others => '0');
    signal BcTxLast     : std_logic                     := '0';
    signal BcTxBus      : std_logic                     := '0';
    signal BcTxAbort    : std_logic                     := '0';
    signal BcFsClr      : std_logic_vector(1 downto 0)  := (others => '0');
    signal BcLogPush    : std_logic                     := '0';
    signal BcLogIrq     : std_logic                     := '0';
    signal TxReady      : std_logic                     := '0';
    signal TxBusy       : std_logic                     := '0';
    signal TxDone       : std_logic                     := '0';
    signal TxResult     : std_logic_vector(1 downto 0)  := (others => '0');
    signal TxSuppressed : std_logic                     := '0';
    signal RtMsgActive  : std_logic                     := '0';
    signal BmEn         : std_logic                     := '0';
    signal BmActive     : std_logic                     := '0';

    -- Outputs of the role
    signal RtCfgRtEn      : std_logic;
    signal RtTxReady      : std_logic;
    signal RtTxDone       : std_logic;
    signal RtTxResult     : std_logic_vector(1 downto 0);
    signal RtTxSuppressed : std_logic;
    signal BcTxReady      : std_logic;
    signal BcTxDone       : std_logic;
    signal BcTxResult     : std_logic_vector(1 downto 0);
    signal BcTxSuppressed : std_logic;
    signal TxValid        : std_logic;
    signal TxSync         : std_logic;
    signal TxData         : std_logic_vector(15 downto 0);
    signal TxLast         : std_logic;
    signal TxBus          : std_logic;
    signal TxAbort        : std_logic;
    signal FsClr          : std_logic_vector(1 downto 0);
    signal LogPush        : std_logic;
    signal LogIrq         : std_logic;
    signal BcStartBlock   : std_logic;

    -- Reference model: owner of the transmission in progress ('1' the BC)
    signal OwnModel : std_logic := '0';

    -- Situations seen by the checker
    signal SeenDoneOwnerBc : natural := 0; -- end of a transmission of the BC after the role changed to RT
    signal SeenDoneOwnerRt : natural := 0; -- end of a transmission of the RT after the role changed to BC
    signal SeenAbortChange : natural := 0; -- an abort of the BC in the cycle of a change to RT
    signal SeenFsInactive  : natural := 0; -- a fail-safe release of the inactive engine
    signal SeenRtEnBc      : natural := 0; -- RT_EN = '1' in the BC role
    signal SeenIrqDiffer   : natural := 0; -- a push with Log_Irq of the other engine different
    signal SeenReady       : natural := 0; -- cycles with Tx_Ready
    signal SeenChangeBusy  : natural := 0; -- a change of the role while the encoder is busy
    signal SeenBlockMsg    : natural := 0; -- start condition: only a message of the RT in progress
    signal SeenBlockEn     : natural := 0; -- start condition: only BM_CONTROL.EN
    signal SeenBlockActive : natural := 0; -- start condition: only the activity of the BM
    signal SeenBlockNone   : natural := 0; -- start condition: no term
    signal SeenBlockChange : natural := 0; -- a term of the start condition in the cycle of a change of the role

    -- One of two values, without a conditional expression as an actual
    function sel (
        c : boolean;
        a : std_logic;
        b : std_logic) return std_logic is
    begin
        if c then
            return a;
        end if;
        return b;
    end function;

    function sel (
        c : boolean;
        a : std_logic_vector;
        b : std_logic_vector) return std_logic_vector is
    begin
        if c then
            return a;
        end if;
        return b;
    end function;

begin

    test_runner_watchdog(runner, 10 ms);

    Clk <= not Clk after Period_c / 2;

    i_dut : entity work.o1553_core_role
        port map (
            Clk             => Clk,
            Rst             => Rst,
            Bc_Active       => BcActive,
            Cfg_RtEnIn      => RtEnIn,
            Rt_CfgRtEn      => RtCfgRtEn,
            Rt_MsgActive    => RtMsgActive,
            Bm_En           => BmEn,
            Bm_Active       => BmActive,
            Bc_StartBlock   => BcStartBlock,
            Rt_TxValid      => RtTxValid,
            Rt_TxReady      => RtTxReady,
            Rt_TxSync       => RtTxSync,
            Rt_TxData       => RtTxData,
            Rt_TxLast       => RtTxLast,
            Rt_TxBus        => RtTxBus,
            Rt_TxAbort      => RtTxAbort,
            Rt_TxDone       => RtTxDone,
            Rt_TxResult     => RtTxResult,
            Rt_TxSuppressed => RtTxSuppressed,
            Rt_FsClr        => RtFsClr,
            Rt_LogPush      => RtLogPush,
            Rt_LogIrq       => RtLogIrq,
            Bc_TxValid      => BcTxValid,
            Bc_TxReady      => BcTxReady,
            Bc_TxSync       => BcTxSync,
            Bc_TxData       => BcTxData,
            Bc_TxLast       => BcTxLast,
            Bc_TxBus        => BcTxBus,
            Bc_TxAbort      => BcTxAbort,
            Bc_TxDone       => BcTxDone,
            Bc_TxResult     => BcTxResult,
            Bc_TxSuppressed => BcTxSuppressed,
            Bc_FsClr        => BcFsClr,
            Bc_LogPush      => BcLogPush,
            Bc_LogIrq       => BcLogIrq,
            Tx_Valid        => TxValid,
            Tx_Ready        => TxReady,
            Tx_Sync         => TxSync,
            Tx_Data         => TxData,
            Tx_Last         => TxLast,
            Tx_Bus          => TxBus,
            Tx_Abort        => TxAbort,
            Tx_Busy         => TxBusy,
            Tx_Done         => TxDone,
            Tx_Result       => TxResult,
            Tx_Suppressed   => TxSuppressed,
            Fs_Clr          => FsClr,
            Log_Push        => LogPush,
            Log_Irq         => LogIrq
        );

    -- Reference model of the owner: it follows the role while the encoder is idle and holds during a
    -- transmission (architecture section 3.1)
    p_owner : process (Clk) is
    begin
        if rising_edge(Clk) then
            if Rst = '1' then
                OwnModel <= '0';
            elsif TxBusy = '0' then
                OwnModel <= BcActive;
            end if;
        end if;
    end process;

    -- Checker: every output in every cycle, at the falling edge, when the inputs driven after the rising edge
    -- have settled
    p_check : process is
        variable Bc_v      : boolean;
        variable Own_v     : boolean;
        variable Prev_v    : std_logic := '0';
        variable Exp_v     : std_logic;
        variable ExpData_v : std_logic_vector(15 downto 0);
        variable ExpTwo_v  : std_logic_vector(1 downto 0);
    begin
        wait until falling_edge(Clk);
        if Rst = '0' then
            Bc_v  := BcActive = '1';
            Own_v := OwnModel = '1';
            -- Encoder stream of the active engine, Tx_Ready to that engine only
            Exp_v     := sel(Bc_v, BcTxValid, RtTxValid);
            check_value(TxValid, Exp_v, ERROR, "Tx_Valid of the active engine");
            Exp_v     := sel(Bc_v, BcTxSync, RtTxSync);
            check_value(TxSync, Exp_v, ERROR, "Tx_Sync of the active engine");
            ExpData_v := sel(Bc_v, BcTxData, RtTxData);
            check_value(TxData, ExpData_v, ERROR, "Tx_Data of the active engine");
            Exp_v     := sel(Bc_v, BcTxLast, RtTxLast);
            check_value(TxLast, Exp_v, ERROR, "Tx_Last of the active engine");
            Exp_v     := sel(Bc_v, BcTxBus, RtTxBus);
            check_value(TxBus, Exp_v, ERROR, "Tx_Bus of the active engine");
            Exp_v     := TxReady and not BcActive;
            check_value(RtTxReady, Exp_v, ERROR, "Tx_Ready of the RT");
            Exp_v     := TxReady and BcActive;
            check_value(BcTxReady, Exp_v, ERROR, "Tx_Ready of the BC");
            -- Abort of either engine
            Exp_v := RtTxAbort or BcTxAbort;
            check_value(TxAbort, Exp_v, ERROR, "Tx_Abort of both engines");
            -- Result to the owner of the transmission
            Exp_v    := TxDone and not OwnModel;
            check_value(RtTxDone, Exp_v, ERROR, "Tx_Done of the RT");
            Exp_v    := TxDone and OwnModel;
            check_value(BcTxDone, Exp_v, ERROR, "Tx_Done of the BC");
            ExpTwo_v := sel(Own_v, "00", TxResult);
            check_value(RtTxResult, ExpTwo_v, ERROR, "Tx_Result of the RT");
            ExpTwo_v := sel(Own_v, TxResult, "00");
            check_value(BcTxResult, ExpTwo_v, ERROR, "Tx_Result of the BC");
            Exp_v    := TxSuppressed and not OwnModel;
            check_value(RtTxSuppressed, Exp_v, ERROR, "Tx_Suppressed of the RT");
            Exp_v    := TxSuppressed and OwnModel;
            check_value(BcTxSuppressed, Exp_v, ERROR, "Tx_Suppressed of the BC");
            -- Fail-safe release of the active engine (I20)
            ExpTwo_v := sel(Bc_v, BcFsClr, RtFsClr);
            check_value(FsClr, ExpTwo_v, ERROR, "Fs_Clr of the active engine");
            -- RT held disabled in the BC role
            Exp_v := RtEnIn and not BcActive;
            check_value(RtCfgRtEn, Exp_v, ERROR, "RT enable");
            -- Record events of both engines
            Exp_v := RtLogPush or BcLogPush;
            check_value(LogPush, Exp_v, ERROR, "Log_Push of both engines");
            Exp_v := (RtLogPush and RtLogIrq) or (BcLogPush and BcLogIrq);
            check_value(LogIrq, Exp_v, ERROR, "Log_Irq of the engine that pushes");
            -- Start condition of the BC (D27)
            Exp_v := RtMsgActive or BmEn or BmActive;
            check_value(BcStartBlock, Exp_v, ERROR, "start condition of the BC");
            -- Situations
            if TxDone = '1' and OwnModel = '1' and BcActive = '0' then
                SeenDoneOwnerBc <= SeenDoneOwnerBc + 1;
            end if;
            if TxDone = '1' and OwnModel = '0' and BcActive = '1' then
                SeenDoneOwnerRt <= SeenDoneOwnerRt + 1;
            end if;
            if BcTxAbort = '1' and Prev_v = '1' and BcActive = '0' then
                SeenAbortChange <= SeenAbortChange + 1;
            end if;
            if (BcActive = '1' and RtFsClr /= "00") or (BcActive = '0' and BcFsClr /= "00") then
                SeenFsInactive <= SeenFsInactive + 1;
            end if;
            if BcActive = '1' and RtEnIn = '1' then
                SeenRtEnBc <= SeenRtEnBc + 1;
            end if;
            if (RtLogPush = '1' and RtLogIrq /= BcLogIrq) or (BcLogPush = '1' and BcLogIrq /= RtLogIrq) then
                SeenIrqDiffer <= SeenIrqDiffer + 1;
            end if;
            if TxReady = '1' then
                SeenReady <= SeenReady + 1;
            end if;
            if TxBusy = '1' and BcActive /= Prev_v then
                SeenChangeBusy <= SeenChangeBusy + 1;
            end if;
            if RtMsgActive = '1' and BmEn = '0' and BmActive = '0' then
                SeenBlockMsg <= SeenBlockMsg + 1;
            end if;
            if RtMsgActive = '0' and BmEn = '1' and BmActive = '0' then
                SeenBlockEn <= SeenBlockEn + 1;
            end if;
            if RtMsgActive = '0' and BmEn = '0' and BmActive = '1' then
                SeenBlockActive <= SeenBlockActive + 1;
            end if;
            if RtMsgActive = '0' and BmEn = '0' and BmActive = '0' then
                SeenBlockNone <= SeenBlockNone + 1;
            end if;
            if (RtMsgActive or BmEn or BmActive) = '1' and BcActive /= Prev_v then
                SeenBlockChange <= SeenBlockChange + 1;
            end if;
        end if;
        Prev_v := BcActive;
    end process;

    p_seq : process is
        variable Seed1_v : positive := 1553;
        variable Seed2_v : positive := 20;
        variable Role_v  : std_logic;
        variable Done_v  : std_logic;

        impure function rnd (p : real) return std_logic is
            variable R_v : real;
        begin
            uniform(Seed1_v, Seed2_v, R_v);
            if R_v < p then
                return '1';
            end if;
            return '0';
        end function;

        impure function rnd16 return std_logic_vector is
            variable R_v : real;
        begin
            uniform(Seed1_v, Seed2_v, R_v);
            return std_logic_vector(to_unsigned(integer(floor(R_v * 65536.0)) mod 65536, 16));
        end function;

        -- Random inputs of both engines and of the codec for one cycle; the record events of both engines never in
        -- the same cycle unless coincide is true
        procedure drive (
            bcRole   : std_logic;
            busy     : std_logic;
            done     : std_logic;
            coincide : boolean := false) is
            variable Push_v : std_logic;
            variable RtP_v  : std_logic;
        begin
            wait until rising_edge(Clk);
            BcActive     <= bcRole;
            RtEnIn       <= rnd(0.5);
            RtTxValid    <= rnd(0.5);
            RtTxSync     <= rnd(0.5);
            RtTxData     <= rnd16;
            RtTxLast     <= rnd(0.5);
            RtTxBus      <= rnd(0.5);
            RtTxAbort    <= rnd(0.1);
            RtFsClr      <= rnd(0.1) & rnd(0.1);
            BcTxValid    <= rnd(0.5);
            BcTxSync     <= rnd(0.5);
            BcTxData     <= rnd16;
            BcTxLast     <= rnd(0.5);
            BcTxBus      <= rnd(0.5);
            BcTxAbort    <= rnd(0.1);
            BcFsClr      <= rnd(0.1) & rnd(0.1);
            TxReady      <= rnd(0.5);
            TxBusy       <= busy;
            TxDone       <= done;
            TxResult     <= rnd(0.5) & rnd(0.5);
            TxSuppressed <= rnd(0.3);
            Push_v       := rnd(0.2);
            RtP_v        := Push_v and rnd(0.5);
            if coincide then
                RtLogPush <= '1';
                BcLogPush <= '1';
            else
                RtLogPush <= RtP_v;
                BcLogPush <= Push_v and not RtP_v;
            end if;
            RtLogIrq    <= rnd(0.5);
            BcLogIrq    <= rnd(0.5);
            RtMsgActive <= rnd(0.3);
            BmEn        <= rnd(0.3);
            BmActive    <= rnd(0.3);
        end procedure;

        -- Random traffic: the role changes at random, Tx_Busy and Tx_Done form transmissions of random length
        procedure traffic (cycles : natural) is
            variable Busy_v : std_logic := '0';
            variable Left_v : natural   := 0;
            variable R_v    : real;
        begin
            Role_v := '0';

            for c in 1 to cycles loop
                if rnd(0.05) = '1' then
                    Role_v := not Role_v;
                end if;
                if Busy_v = '0' and rnd(0.2) = '1' then
                    uniform(Seed1_v, Seed2_v, R_v);
                    Busy_v := '1';
                    Left_v := 1 + integer(floor(R_v * 12.0));
                end if;
                if Busy_v = '1' and Left_v = 1 then
                    -- Last cycle of the transmission: its end
                    drive(Role_v, '1', '1');
                    Busy_v := '0';
                    Left_v := 0;
                else
                    if Left_v > 0 then
                        Left_v := Left_v - 1;
                    end if;
                    drive(Role_v, Busy_v, '0');
                end if;
            end loop;

        end procedure;

        -- A transmission started in role `first`, the role changed to `second` after k cycles of it, its end in its
        -- cycle n (for first BC and second RT: the role error)
        procedure changeDuring (
            first  : std_logic;
            second : std_logic;
            k      : natural;
            n      : natural) is
        begin
            drive(first, '0', '0');
            drive(first, '0', '0');

            for c in 1 to n loop
                Role_v := first;
                if c > k then
                    Role_v := second;
                end if;
                Done_v := '0';
                if c = n then
                    Done_v := '1';
                end if;
                drive(Role_v, '1', Done_v);
            end loop;

            drive(second, '0', '0');
            drive(second, '0', '0');
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        test_runner_setup(runner, runner_cfg);
        set_alert_stop_limit(ERROR, 0);
        enable_log_msg(ID_SEQUENCER);
        Rst <= '1';
        wait for 5 * Period_c;
        wait until rising_edge(Clk);
        Rst <= '0';

        while test_suite loop

            if run("test_role_tx") then
                -- Stream, Tx_Ready and abort in both roles, with changes of the role
                traffic(4000);
                check_value(SeenReady > 100, ERROR, "cycles with Tx_Ready");
                check_value(SeenChangeBusy > 10, ERROR, "changes of the role during a transmission");

            elsif run("test_role_result") then

                -- A transmission of the BC that ends after a change to RT (role error), at every position of the
                -- change, and one of the RT that ends after a change to BC; then random traffic
                for n in 1 to 8 loop

                    for k in 0 to n - 1 loop
                        changeDuring('1', '0', k, n);
                        changeDuring('0', '1', k, n);
                    end loop;

                end loop;

                traffic(2000);
                check_value(SeenDoneOwnerBc >= 36, ERROR, "ends of BC transmissions after a change to RT");
                check_value(SeenDoneOwnerRt >= 36, ERROR, "ends of RT transmissions after a change to BC");

            elsif run("test_role_abort") then

                -- Aborts of both engines in both roles; an abort of the BC in the cycle of the change to RT, as at a
                -- role error, with the end of its transmission in the next cycle
                for i in 1 to 50 loop
                    drive('1', '0', '0');
                    drive('1', '1', '0');
                    drive('0', '1', '0');
                    BcTxAbort <= '1';
                    drive('0', '0', '1');
                end loop;

                traffic(2000);
                check_value(SeenAbortChange >= 50, ERROR, "aborts of the BC in the cycle of the change to RT");
                check_value(SeenDoneOwnerBc >= 50, ERROR, "ends of the aborted transmissions to the BC");

            elsif run("test_role_fs_clr") then
                traffic(4000);
                check_value(SeenFsInactive > 100, ERROR, "fail-safe releases of the inactive engine");

            elsif run("test_role_rt_enable") then
                traffic(2000);
                check_value(SeenRtEnBc > 100, ERROR, "RT_EN = '1' in the BC role");

            elsif run("test_role_log") then
                -- Record events of either engine, never in the same cycle: the assertion stays silent (the post check
                -- requires its message zero times)
                traffic(4000);
                check_value(SeenIrqDiffer > 100, ERROR, "pushes whose Log_Irq differs from that of the other engine");

            elsif run("test_role_log_coincidence") then
                -- One cycle with a push of both engines: the assertion reports it (the post check requires its message
                -- exactly once); this test alone runs with the stop level failure
                traffic(200);
                drive('0', '0', '0', true);
                traffic(200);

            elsif run("test_role_bc_start_block") then
                -- Start condition of the BC (TC-CORE-29): each term alone, none, and terms in the cycles of a change
                -- of the role; the checker compares the output in every cycle
                traffic(4000);
                check_value(SeenBlockMsg > 100, ERROR, "a message of the RT alone");
                check_value(SeenBlockEn > 100, ERROR, "BM_CONTROL.EN alone");
                check_value(SeenBlockActive > 100, ERROR, "the activity of the BM alone");
                check_value(SeenBlockNone > 100, ERROR, "no term");
                check_value(SeenBlockChange > 50, ERROR, "a term in the cycle of a change of the role");

            end if;

        end loop;

        wait until rising_edge(Clk);
        RtLogPush <= '0';
        BcLogPush <= '0';
        wait for 5 * Period_c;
        log(ID_SEQUENCER, EndMark_c);
        o1553TestEnd(runner);
    end process;

end architecture;
