---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Testbench of o1553_core: the test cases TC-CORE-01 to TC-CORE-13 of the verification plan. The host
-- is the UVVM AXI4-Lite VVC, the bus controller and the other terminals are the bus model of tb/; the
-- host sequence tests run a bus controller process (p_bc) beside the host sequence of p_main.
--
-- Documentation: hdl/o1553_core/docs/verification_plan.md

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
    use uvvm_vvc_framework.ti_vvc_framework_support_pkg.all;

library bitvis_vip_axilite;
    context bitvis_vip_axilite.vvc_context;

library vunit_lib;
    context vunit_lib.vunit_run_context;

library work;
    use work.o1553_tb_pkg.all;
    use work.o1553_tb_bus_pkg.all;
    use work.o1553_tb_bus_var_pkg.all;
    use work.o1553_tb_msg_pkg.all;
    use work.o1553_regs_pkg.all;
    use work.o1553_core_tb_pkg.all;
    use work.o1553_core_tb_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_core_tb is
    generic (
        runner_cfg     : string;
        ClkFreqHz_g    : positive := 100_000_000;
        SyncStages_g   : positive := 2;
        RamRdLatency_g : positive := 1;
        EccPipeline_g  : natural  := 1
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_core_tb is

    constant Period_c  : time := 1 sec / ClkFreqHz_g;
    -- Latencies of the architectures (o1553_codec sections 4.1 and 7.6, o1553_rt section 8, o1553_host 5.1),
    -- computed here from the generics: half bit H, glitch filter F = ceil(50 ns x f) + 1, rxLatency = S + F + 3H + 1,
    -- txLatency = 2, MemLatency = RamRdLatency + EccPipeline + 1, rtDecision = MemLatency + 9, rtRespMin =
    -- max(8H, rxLatency + 3H + txLatency + rtDecision + 1), largest response time 24H
    constant H_c       : positive := ClkFreqHz_g / 2_000_000;
    constant F_c       : positive := (50 * (ClkFreqHz_g / 1_000_000) + 999) / 1000 + 1;
    constant RxLat_c   : positive := SyncStages_g + F_c + 3 * H_c + 1;
    constant TxLat_c   : positive := 2;
    constant MemLat_c  : positive := RamRdLatency_g + EccPipeline_g + 1;
    constant RtDec_c   : positive := MemLat_c + 9;
    constant RespMin_c : positive := maximum(8 * H_c, RxLat_c + 3 * H_c + TxLat_c + RtDec_c + 1);
    constant RespMax_c : positive := 24 * H_c;
    constant Resp6_c   : positive := 12 * H_c;
    -- Address of the RT, of the other terminal of RT to RT transfers, the window of the memory
    constant Addr_c    : natural := 5;
    constant Other_c   : natural := 7;
    constant Win_c     : natural := 16#8000#;
    constant Axi_c     : natural := 1;
    constant Word_c    : time    := 20 us;

begin

    test_runner_watchdog(runner, 1000 ms);

    i_th : entity work.o1553_core_th
        generic map (
            ClkFreqHz_g    => ClkFreqHz_g,
            SyncStages_g   => SyncStages_g,
            RamRdLatency_g => RamRdLatency_g,
            EccPipeline_g  => EccPipeline_g
        );

    p_main : process is
        variable Seed1_v : positive             := 17;
        variable Seed2_v : positive             := 41;
        variable Data_v  : TbDataArr_t(0 to 31) := (others => x"0000");
        variable Rd_v    : std_logic_vector(31 downto 0);
        variable Rd2_v   : std_logic_vector(31 downto 0);
        variable D2_v    : std_logic_vector(15 downto 0);
        variable D16_v   : std_logic_vector(15 downto 0);
        variable N_v     : natural;
        variable K_v     : natural;
        variable Ok_v    : boolean;
        variable T_v     : time;
        variable L_v     : TbLog_t;
        variable Wd_v    : TbWord_t;
        variable Idx_v   : natural;
        -- Message in progress of the bus controller
        variable MsgB_v  : natural;
        variable MsgS0_v : natural;
        variable MsgR0_v : natural;
        variable MsgRo_v : natural;
        variable MsgT0_v : natural;
        variable MsgN_v  : natural;
        -- Host sequence tests
        variable C1_v    : natural;
        variable C2_v    : natural;
        variable M_v     : natural;
        variable Last_v  : natural;
        variable Reads_v : natural;
        variable Again_v : natural;
        variable Wait_v  : natural;
        variable Ver_v   : natural;
        variable Pend_v  : natural;
        variable Use_v   : natural;
        -- Double error read by a superseded message: read or not, flag of the next status word
        variable Seen_v  : std_logic_vector(1 downto 0);
        variable Ded_v   : boolean;
        variable Tf_v    : std_logic;

        procedure clk (n : natural := 1) is
        begin

            for i in 1 to n loop
                wait until rising_edge(TbClk);
            end loop;

        end procedure;

        procedure seqNote (msg : string) is
        begin
            if now mod 1 ns /= 0 ns then
                wait for 1 ns - now mod 1 ns;
            end if;
            log(ID_SEQUENCER, msg);
        end procedure;

        procedure rnd (
            lo     : natural;
            hi     : natural;
            result : out natural) is
            variable R_v : real;
        begin
            uniform(Seed1_v, Seed2_v, R_v);
            result := lo + integer(floor(R_v * real(hi - lo + 1)));
            if result > hi then
                result := hi;
            end if;
        end procedure;

        procedure rndData (n : natural) is
            variable N_v : natural;
        begin

            for i in 0 to n - 1 loop
                rnd(0, 65535, N_v);
                Data_v(i) := std_logic_vector(to_unsigned(N_v, 16));
            end loop;

        end procedure;

        function cyc (n : integer) return std_logic_vector is
        begin
            return std_logic_vector(to_unsigned(n, 32));
        end function;

        -------------------------------------------------------------------------------------------
        -- Host port
        -------------------------------------------------------------------------------------------
        procedure regWrite (
            addr : natural;
            data : std_logic_vector(31 downto 0)) is
        begin
            axilite_write(AXILITE_VVCT, Axi_c, to_unsigned(addr, 16), data, "write");
            await_completion(AXILITE_VVCT, Axi_c, 10 ms);
            clk(2);
        end procedure;

        procedure regRead (
            addr : natural;
            data : out std_logic_vector(31 downto 0)) is
            variable Cmd_v : natural;
            variable Res_v : bitvis_vip_axilite.vvc_cmd_pkg.t_vvc_result;
        begin
            axilite_read(AXILITE_VVCT, Axi_c, to_unsigned(addr, 16), "read");
            Cmd_v := get_last_received_cmd_idx(AXILITE_VVCT, Axi_c);
            await_completion(AXILITE_VVCT, Axi_c, 10 ms);
            fetch_result(AXILITE_VVCT, Axi_c, Cmd_v, Res_v, "fetch");
            data  := Res_v(31 downto 0);
            clk(1);
        end procedure;

        procedure regCheck (
            addr : natural;
            data : std_logic_vector(31 downto 0);
            msg  : string) is
        begin
            axilite_check(AXILITE_VVCT, Axi_c, to_unsigned(addr, 16), data, msg);
            await_completion(AXILITE_VVCT, Axi_c, 10 ms);
            clk(1);
        end procedure;

        procedure memWrite (
            addr : natural;
            data : std_logic_vector(15 downto 0)) is
        begin
            regWrite(Win_c + 4 * addr, x"0000" & data);
        end procedure;

        procedure memRead (
            addr : natural;
            data : out std_logic_vector(15 downto 0)) is
            variable D_v : std_logic_vector(31 downto 0);
        begin
            regRead(Win_c + 4 * addr, D_v);
            data := D_v(15 downto 0);
        end procedure;

        procedure memCheck (
            addr : natural;
            data : std_logic_vector(15 downto 0);
            msg  : string) is
        begin
            regCheck(Win_c + 4 * addr, x"0000" & data, msg & " (word 0x" & to_hstring(to_unsigned(addr, 16)) & ")");
        end procedure;

        -- Control word of a subaddress: transmit buffer, record and interrupt enables (o1553_rt architecture 4.2)
        procedure setCtrl (
            tr  : std_logic;
            sa  : natural;
            buf : natural   := 0;
            rec : std_logic := '0';
            irq : std_logic := '0') is
            variable B_v : std_logic;
        begin
            B_v := '1' when buf = 1 else '0';
            memWrite(tbDesc(tr, sa, 0), x"000" & '0' & irq & rec & B_v);
        end procedure;

        -- Host read of a word with a double error: SLVERR by the read time-out
        procedure memReadDed (
            addr : natural;
            msg  : string) is
        begin
            shared_axilite_vvc_config(Axi_c).bfm_config.expected_response := SLVERR;
            axilite_read(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * addr, 16), msg);
            await_completion(AXILITE_VVCT, Axi_c, 1 ms);
            shared_axilite_vvc_config(Axi_c).bfm_config.expected_response := OKAY;
            clk(1);
            check_value(TbRdRespLast, "10", ERROR, msg & ": SLVERR");
        end procedure;

        -- Error pattern for the next write of the buffer memory: codeword positions p1 and p2 (p2 = p1: one)
        procedure injArm (
            p1 : natural;
            p2 : natural) is
        begin
            wait until rising_edge(TbClk);
            TbErrInjFlip     <= (others => '0');
            TbErrInjFlip(p1) <= '1';
            TbErrInjFlip(p2) <= '1';
            TbErrInjValid    <= '1';
            wait until rising_edge(TbClk);
            TbErrInjValid    <= '0';
            TbErrInjFlip     <= (others => '0');
        end procedure;

        -- Write of a word of the buffer memory with an injected error (scrubber held by the test); data bits 0 and
        -- 1 sit at the codeword positions 3 and 5
        procedure memWriteErr (
            addr   : natural;
            data   : std_logic_vector(15 downto 0);
            double : boolean) is
        begin
            if double then
                injArm(3, 5);
            else
                injArm(3, 3);
            end if;
            memWrite(addr, data);
        end procedure;

        -- Address straps with odd parity, or with even parity
        procedure setAddr (
            a        : natural;
            parityOk : boolean := true) is
            variable A_v : std_logic_vector(4 downto 0);
        begin
            A_v      := std_logic_vector(to_unsigned(a, 5));
            TbRtAddr <= A_v;
            if parityOk then
                TbRtAddrPar <= not (xor A_v);
            else
                TbRtAddrPar <= xor A_v;
            end if;
        end procedure;

        -- Polls CORE_STATUS until the buffer memory is initialised
        procedure waitInit is
            variable D_v  : std_logic_vector(31 downto 0);
            variable T0_v : time;
        begin
            T0_v := now;

            loop
                regRead(RegCoreStatus_c, D_v);
                exit when D_v(0) = '1' or now - T0_v > 20000 * Period_c;
                wait for 10 us;
            end loop;

            check_value(D_v(0), '1', ERROR, "CORE_STATUS.INIT_DONE after the reset");
        end procedure;

        -- Reset of the core; returns when the buffer memory is initialised; the bus model echoes the transmissions of
        -- the core on both buses (transceiver loopback, the monitor of the codec is enabled by default)
        procedure doReset (
            addr     : natural := Addr_c;
            parityOk : boolean := true) is
        begin
            setAddr(addr, parityOk);
            wait until rising_edge(TbClk);
            TbRst <= '1';
            clk(5);
            TbBus_v.clear;
            TbBus_v.setEcho(0, true, 400 ns);
            TbBus_v.setEcho(1, true, 400 ns);
            TbRst <= '0';
            waitInit;
        end procedure;

        -------------------------------------------------------------------------------------------
        -- Messages of the bus controller
        -------------------------------------------------------------------------------------------
        impure function st (
            me   : std_logic := '0';
            bcr  : std_logic := '0';
            sr   : std_logic := '0';
            busy : std_logic := '0';
            ssf  : std_logic := '0';
            tf   : std_logic := '0') return std_logic_vector is
        begin
            return tbStatus(Addr_c, me => me, sr => sr, bcr => bcr, busy => busy, ssf => ssf, tf => tf);
        end function;

        procedure msgStart (b : natural) is
        begin
            MsgB_v  := b;
            MsgS0_v := tbSentCount(b);
            MsgR0_v := tbRxCount(b);
            MsgRo_v := tbRxCount(1 - b);
            MsgT0_v := TbBus_v.txnCount(b);
            MsgN_v  := 0;
        end procedure;

        procedure sendWord (
            sync : std_logic;
            word : std_logic_vector(15 downto 0);
            gap  : time := 0 ns) is
        begin
            TbBus_v.txPush(MsgB_v, tbWord(sync, word, gap));
            MsgN_v := MsgN_v + 1;
        end procedure;

        procedure sendData (n : natural) is
        begin
            tbSendData(MsgB_v, Data_v, n);
            MsgN_v := MsgN_v + n;
        end procedure;

        -- Receive command with the data words Data_v(0 to n - 1)
        procedure rxMsg (
            b    : natural;
            sa   : natural;
            n    : natural;
            addr : natural := Addr_c) is
        begin
            msgStart(b);
            sendWord('1', tbCmd(addr, '0', sa, n), 4 us);
            sendData(n);
        end procedure;

        procedure txMsg (
            b    : natural;
            sa   : natural;
            n    : natural;
            addr : natural := Addr_c) is
        begin
            msgStart(b);
            sendWord('1', tbCmd(addr, '1', sa, n), 4 us);
        end procedure;

        -- Mode command; with T/R = '0' and a mode code 16 to 31 its data word follows
        procedure mcMsg (
            b    : natural;
            mc   : natural;
            tr   : std_logic                     := '1';
            data : std_logic_vector(15 downto 0) := x"0000";
            addr : natural                       := Addr_c) is
        begin
            msgStart(b);
            sendWord('1', tbCmd(addr, tr, 31, mc), 4 us);
            if tr = '0' and mc >= 16 then
                sendWord('0', data);
            end if;
        end procedure;

        -- Waits for the response of the core on the bus of the message: n words, one transmission, nothing on the
        -- other bus; resp > 0: response time in cycles at the ports, within one cycle (CORE-RT-02)
        procedure expectReply (
            n      : natural;
            status : std_logic_vector(15 downto 0);
            resp   : natural;
            tag    : string) is
            variable St_v   : TbLog_t;
            variable Last_v : TbLog_t;
            variable Dt_v   : time;
            variable Ok_v   : boolean;
        begin
            tbWaitSent(MsgB_v, MsgN_v * 25 us + 1 ms);
            tbWaitRx(MsgB_v, MsgR0_v, n, 40 us + n * Word_c, Ok_v);
            check_value(Ok_v, ERROR, tag & ": " & to_string(n) & " words of the core");
            wait for 2 us;
            if Ok_v then
                St_v := tbRxWord(MsgB_v, MsgR0_v);
                check_value(St_v.Sync = '1' and St_v.Valid, ERROR, tag & ": status word with command sync, valid");
                check_value(St_v.Data, status, ERROR, tag & ": status word");

                for i in 1 to n - 1 loop
                    check_value(tbRxWord(MsgB_v, MsgR0_v + i).Sync = '0' and tbRxWord(MsgB_v, MsgR0_v + i).Valid,
                                ERROR, tag & ": data word " & to_string(i - 1) & " with data sync, valid");
                end loop;

                if resp > 0 then
                    Last_v := tbSentWord(MsgB_v, MsgS0_v + MsgN_v - 1);
                    Dt_v   := St_v.TMidSync - Last_v.TRef;
                    check_value(Dt_v >= (resp - 1) * Period_c and Dt_v <= (resp + 1) * Period_c, ERROR,
                                tag & ": response time " & to_string(Dt_v) & " for " & to_string(resp) &
                                " cycles (+/- 1)");
                end if;
                check_value(TbBus_v.txnCount(MsgB_v), MsgT0_v + 1, ERROR, tag & ": one transmission");
            end if;
            check_value(tbRxCount(MsgB_v), MsgR0_v + n, ERROR, tag & ": no further word of the core");
            check_value(tbRxCount(1 - MsgB_v), MsgRo_v, ERROR, tag & ": nothing on the other bus");
        end procedure;

        -- Data word i of the response
        impure function replyData (i : natural) return std_logic_vector is
        begin
            return tbRxWord(MsgB_v, MsgR0_v + 1 + i).Data;
        end function;

        -- No word of the core on either bus until after the latest response time of the message
        procedure expectNoReply (tag : string) is
        begin
            tbWaitSent(MsgB_v, MsgN_v * 25 us + 1 ms);
            wait for 40 us;
            check_value(tbRxCount(MsgB_v), MsgR0_v, ERROR, tag & ": no word of the core");
            check_value(tbRxCount(1 - MsgB_v), MsgRo_v, ERROR, tag & ": no word of the core on the other bus");
        end procedure;

        -- Mode code 2 (transmit status word)
        procedure checkStatus (
            b      : natural;
            status : std_logic_vector(15 downto 0);
            tag    : string) is
        begin
            mcMsg(b, 2);
            expectReply(1, status, 0, tag & ", mode code 2");
        end procedure;

        -- Published buffer and word count of a receive subaddress (descriptor status word), message count
        procedure readRx (
            sa    : natural;
            buf   : out natural;
            wc    : out natural;
            count : out natural) is
            variable D_v : std_logic_vector(15 downto 0);
        begin
            memRead(tbDesc('0', sa, 1), D_v);
            buf   := to_integer(unsigned(D_v(0 downto 0)));
            wc    := to_integer(unsigned(D_v(6 downto 1)));
            memRead(tbDesc('0', sa, 2), D_v);
            count := to_integer(unsigned(D_v));
        end procedure;

        -- The message Data_v(0 to n - 1) is published in receive subaddress sa, the message count is cnt
        procedure checkReceived (
            sa  : natural;
            n   : natural;
            cnt : natural;
            tag : string) is
            variable B_v : natural;
            variable W_v : natural;
            variable C_v : natural;
        begin
            readRx(sa, B_v, W_v, C_v);
            check_value(W_v, n, ERROR, tag & ": word count of the receive status word");
            check_value(C_v, cnt, ERROR, tag & ": message count");

            for i in 0 to n - 1 loop
                memCheck(tbBuf('0', sa, B_v, i), Data_v(i), tag & ": data word " & to_string(i));
            end loop;

        end procedure;

        -- Number of records written (write index)
        procedure recIndex (idx : out natural) is
            variable D_v : std_logic_vector(31 downto 0);
        begin
            regRead(RegLogWrIdx_c, D_v);
            idx := to_integer(unsigned(D_v(7 downto 0)));
        end procedure;

        -- Error code of record idx (word 2, bits 3 to 0)
        procedure recCode (
            idx  : natural;
            code : out natural) is
            variable D_v : std_logic_vector(15 downto 0);
        begin
            memRead(tbLog(idx, 2), D_v);
            code := to_integer(unsigned(D_v(3 downto 0)));
        end procedure;

        -- Illegal command table entry of a subaddress: masks of the own and of the broadcast commands
        procedure setTable (
            tr   : std_logic;
            sa   : natural;
            own  : std_logic_vector(15 downto 0);
            bcst : std_logic_vector(15 downto 0)) is
        begin
            memWrite(tbTable(tr, sa, 0), own);
            memWrite(tbTable(tr, sa, 1), own);
            memWrite(tbTable(tr, sa, 2), bcst);
            memWrite(tbTable(tr, sa, 3), bcst);
        end procedure;

        -- Repair of the status word and the message count of a descriptor of an illegal subaddress (CORE-FT-04,
        -- user guide section 7): no message in progress, the publication bound of MemLatency + 18 cycles, both
        -- words written with their initialisation values
        procedure repairDesc (
            tr : std_logic;
            sa : natural) is
            variable D_v  : std_logic_vector(31 downto 0);
            variable T0_v : time;
        begin
            T0_v := now;

            loop
                regRead(RegRtStatus_c, D_v);
                exit when D_v(17) = '0' or now - T0_v > 1 ms;
            end loop;

            check_value(D_v(17), '0', ERROR, "RT_STATUS.MSG_ACTIVE before the repair");
            clk(MemLat_c + 18);
            memWrite(tbDesc(tr, sa, 1), x"0000");
            memWrite(tbDesc(tr, sa, 2), x"0000");
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        test_runner_setup(runner, runner_cfg);
        -- Only the aligned notes of the sequence: a log at a fraction of a nanosecond raises a TB_WARNING
        disable_log_msg(ALL_MESSAGES);
        enable_log_msg(ID_SEQUENCER);
        set_alert_stop_limit(ERROR, 0);
        await_uvvm_initialization(VOID);
        disable_log_msg(AXILITE_VVCT, Axi_c, ALL_MESSAGES);
        seqNote("o1553_core_tb: " & to_string(ClkFreqHz_g / 1_000_000) & " MHz, SyncStages " &
                to_string(SyncStages_g) & ", MemLatency " & to_string(MemLat_c) & ", rtRespMin " &
                to_string(RespMin_c) & " cycles");

        while test_suite loop

            if run("test_start_up") then

                -- TC-CORE-01: no answer during the initialisation, reset values, first answer at 6.0 us, default
                -- illegal command tables on the bus
                setAddr(Addr_c);
                wait until rising_edge(TbClk);
                TbRst <= '1';
                clk(5);
                TbBus_v.clear;
                TbBus_v.setEcho(0, true, 400 ns);
                TbBus_v.setEcho(1, true, 400 ns);
                TbRst <= '0';
                -- A command during the initialisation (8192 cycles, 82 us)
                txMsg(0, 3, 2);
                expectNoReply("transmit command during the initialisation");
                waitInit;
                regCheck(RegId_c, x"15530001", "ID");
                regCheck(RegControl_c, x"000F033F", "CONTROL reset value");
                regCheck(RegRespTime_c, cyc(Resp6_c), "RESP_TIME reset value: 6.0 us");
                regCheck(RegRtAddress_c, x"00000105", "RT_ADDRESS: address 5, valid");
                -- First answer: status word and the initialised buffer at 6.0 us
                txMsg(1, 3, 2);
                expectReply(3, st, Resp6_c, "first transmit command");
                -- (one word per check: QuestaSim gave word 1 for both operands of replyData(0) & replyData(1))
                check_value(replyData(0), x"0000", ERROR, "initialised transmit buffer, word 0");
                check_value(replyData(1), x"0000", ERROR, "initialised transmit buffer, word 1");
                -- Default tables: subaddress 8 illegal, mode code 17 with T/R = '1' reserved (message error), mode
                -- code 2 legal
                rndData(1);
                rxMsg(0, 8, 1);
                expectReply(1, st(me => '1'), Resp6_c, "receive command to subaddress 8: illegal");
                mcMsg(0, 17, '1');
                expectReply(1, st(me => '1'), 0, "mode code 17 with T/R = '1': illegal by the default table");
                mcMsg(1, 2);
                expectReply(1, st(me => '1'), 0, "mode code 2: status word of the last command");
                mcMsg(1, 1);
                expectReply(1, st, Resp6_c, "mode code 1");

            elsif run("test_messages") then

                -- TC-CORE-02: receive, transmit, broadcast and mode messages on both buses through the buffer memory
                doReset;
                setCtrl('0', 5, 0, '1', '1');
                regWrite(RegIrqEnable_c, x"00000001");
                K_v := 0;

                for b in 0 to 1 loop

                    for k in 0 to 2 loop
                        N_v := 1 when k = 0 else 2 when k = 1 else 32;
                        -- Receive: published buffer, word count, message count, record and interrupt
                        rndData(N_v);
                        recIndex(Idx_v);
                        regRead(RegTimeTag_c, Rd_v);
                        rxMsg(b, 5, N_v);
                        expectReply(1, st, Resp6_c, "receive " & to_string(N_v) & " words, bus " & to_string(b));
                        regRead(RegTimeTag_c, Rd2_v);
                        -- Time tag of the command event in the record (words 5 and 6) between the two reads
                        memRead(tbLog(Idx_v, 5), D16_v);
                        memRead(tbLog(Idx_v, 6), D2_v);
                        check_value(unsigned(std_logic_vector'(D2_v & D16_v)) >= unsigned(Rd_v) and
                                    unsigned(std_logic_vector'(D2_v & D16_v)) <= unsigned(Rd2_v), ERROR,
                                    "record: time tag of the command event");
                        K_v := K_v + 1;
                        checkReceived(5, N_v, K_v, "receive message");
                        regCheck(RegLogWrIdx_c, cyc((Idx_v + 1) mod 256), "one record per receive message");
                        memCheck(tbLog(Idx_v, 0), tbCmd(Addr_c, '0', 5, N_v), "record: command word");
                        check_value(TbIrq, '1', ERROR, "Irq for the record with interrupt");
                        regWrite(RegIrqFlags_c, x"00000001");
                        -- Transmit: buffer selected by the control word, written by the host
                        rndData(N_v);
                        setCtrl('1', 6, k mod 2);

                        for i in 0 to N_v - 1 loop
                            memWrite(tbBuf('1', 6, k mod 2, i), Data_v(i));
                        end loop;

                        txMsg(b, 6, N_v);
                        expectReply(N_v + 1, st, Resp6_c, "transmit " & to_string(N_v) & " words, bus " &
                                    to_string(b));

                        for i in 0 to N_v - 1 loop
                            check_value(replyData(i), Data_v(i), ERROR, "transmitted word " & to_string(i));
                        end loop;

                    end loop;

                    -- Word count too high and a data word that is not contiguous: message errors, nothing published
                    rndData(3);
                    msgStart(b);
                    sendWord('1', tbCmd(Addr_c, '0', 5, 2), 4 us);
                    sendData(3);
                    expectNoReply("word count too high, bus " & to_string(b));
                    -- A gap of 0.6 us: not contiguous, within the word timer (data word 0, then data word 1)
                    msgStart(b);
                    sendWord('1', tbCmd(Addr_c, '0', 5, 3), 4 us);
                    sendWord('0', Data_v(0), 0.6 us);
                    sendWord('0', Data_v(1));
                    sendWord('0', Data_v(2));
                    expectNoReply("data word 0 not contiguous, bus " & to_string(b));
                    msgStart(b);
                    sendWord('1', tbCmd(Addr_c, '0', 5, 3), 4 us);
                    sendWord('0', Data_v(0));
                    sendWord('0', Data_v(1), 0.6 us);
                    sendWord('0', Data_v(2));
                    expectNoReply("data word 1 not contiguous, bus " & to_string(b));
                    readRx(5, N_v, Idx_v, C1_v);
                    check_value(C1_v, K_v, ERROR, "message errors not published");
                    -- Broadcast receive: no status word, published, broadcast command received bit
                    rndData(4);
                    rxMsg(b, 5, 4, 31);
                    expectNoReply("broadcast receive");
                    K_v := K_v + 1;
                    checkReceived(5, 4, K_v, "broadcast receive");
                    checkStatus(b, st(bcr => '1'), "after the broadcast");
                    -- Mode code 16: the vector word of the host
                    regWrite(RegVector_c, x"0000" & std_logic_vector(to_unsigned(16#1234# + b, 16)));
                    mcMsg(b, 16);
                    expectReply(2, st, Resp6_c, "mode code 16");
                    check_value(replyData(0), std_logic_vector(to_unsigned(16#1234# + b, 16)), ERROR, "vector word");
                    -- Broadcast mode command (mode code 1): no status word, the indication, the broadcast bit
                    Idx_v := TbIndCnt(0);
                    mcMsg(b, 1, '1', x"0000", 31);
                    expectNoReply("broadcast mode code 1, bus " & to_string(b));
                    check_value(TbIndCnt(0), Idx_v + 1, ERROR, "indication of the broadcast mode code 1");
                    checkStatus(b, st(bcr => '1'), "after the broadcast mode code");
                end loop;

            elsif run("test_rt_to_rt") then

                -- TC-CORE-03: RT to RT transfers with the bus model as the other terminal
                doReset;

                for b in 0 to 1 loop
                    -- The core receives from terminal 7: receive command, transmit command, status word and data of 7
                    rndData(6);
                    msgStart(b);
                    sendWord('1', tbCmd(Addr_c, '0', 9, 6), 4 us);
                    sendWord('1', tbCmd(Other_c, '1', 9, 6));
                    sendWord('1', tbStatus(Other_c), 6 us);
                    sendData(6);
                    expectReply(1, st, Resp6_c, "RT to RT, receiving, bus " & to_string(b));
                    checkReceived(9, 6, b + 1, "RT to RT, receiving");
                    -- The core transmits to terminal 7
                    rndData(5);

                    for i in 0 to 4 loop
                        memWrite(tbBuf('1', 9, 0, i), Data_v(i));
                    end loop;

                    msgStart(b);
                    sendWord('1', tbCmd(Other_c, '0', 9, 5), 4 us);
                    sendWord('1', tbCmd(Addr_c, '1', 9, 5));
                    expectReply(6, st, Resp6_c, "RT to RT, transmitting, bus " & to_string(b));

                    for i in 0 to 4 loop
                        check_value(replyData(i), Data_v(i), ERROR, "RT to RT, transmitted word " & to_string(i));
                    end loop;

                end loop;

            elsif run("test_response_time") then

                -- TC-CORE-04: response time at the ports for the values of RESP_TIME, also under host traffic
                doReset;
                rndData(3);

                for i in 0 to 2 loop
                    memWrite(tbBuf('1', 3, 0, i), Data_v(i));
                end loop;

                -- Illegal by the table: receive with 4 words and transmit with 3 words to subaddress 2
                memWrite(tbTable('0', 2, 0), x"FFEF");
                memWrite(tbTable('1', 2, 0), x"FFF7");

                for k in 0 to 5 loop
                    -- Programmed value and the effective one (bounded to rtRespMin .. 24H)
                    if k = 0 then
                        N_v := 10;
                        K_v := RespMin_c;
                    elsif k = 1 then
                        N_v := RespMin_c;
                        K_v := RespMin_c;
                    elsif k = 2 then
                        N_v := Resp6_c;
                        K_v := Resp6_c;
                    elsif k = 3 then
                        N_v := RespMax_c;
                        K_v := RespMax_c;
                    elsif k = 4 then
                        N_v := RespMax_c + 100;
                        K_v := RespMax_c;
                    else
                        -- rtRespMin with the host reading and writing the memory window back to back
                        N_v := RespMin_c;
                        K_v := RespMin_c;
                    end if;
                    regWrite(RegRespTime_c, cyc(N_v));
                    if k = 5 then

                        -- Host reads back to back beside the messages (the VVC keeps reads and writes on separate
                        -- channels, and olo_axi_lite_slave serves a waiting read first: a stream of reads would hold
                        -- the writes back beyond the time-out of the VVC)
                        for i in 0 to 399 loop
                            axilite_read(AXILITE_VVCT, Axi_c, to_unsigned(Win_c + 4 * (16#1F00# + i mod 64), 16),
                                         "host traffic");
                        end loop;

                    end if;
                    rndData(4);
                    rxMsg(k mod 2, 4, 4);
                    expectReply(1, st, K_v, "receive, RESP_TIME " & to_string(N_v));
                    txMsg(k mod 2, 3, 3);
                    expectReply(4, st, K_v, "transmit, RESP_TIME " & to_string(N_v));
                    mcMsg(1 - k mod 2, 17, '0', x"00A5");
                    expectReply(1, st, K_v, "mode code 17, RESP_TIME " & to_string(N_v));
                    if k = 1 or k = 5 then
                        -- The decision of the lookup in time at rtRespMin, also with wait cycles behind the host
                        rndData(4);
                        rxMsg(k mod 2, 2, 4);
                        expectReply(1, st(me => '1'), K_v, "illegal receive at rtRespMin");
                        txMsg(1 - k mod 2, 2, 3);
                        expectReply(1, st(me => '1'), K_v, "illegal transmit at rtRespMin");
                    end if;
                    if k = 5 then
                        await_completion(AXILITE_VVCT, Axi_c, 100 ms);
                        seqNote("host reads beside the messages at rtRespMin: longest " & to_string(TbRdLatMax) &
                                " cycles");
                        check_value(TbRdLatMax <= 64, ERROR, "host reads answered within 64 cycles");
                    end if;
                end loop;

            elsif run("test_configuration") then

                -- TC-CORE-05: the configuration registers act on the bus
                doReset;
                -- RT_EN
                regWrite(RegControl_c, x"000F033E");
                txMsg(0, 3, 1);
                expectNoReply("RT disabled");
                regWrite(RegControl_c, x"000F033F");
                -- BCST_EN: a broadcast receive is ignored
                regWrite(RegControl_c, x"000F033D");
                rndData(2);
                rxMsg(0, 6, 2, 31);
                expectNoReply("broadcast with BCST_EN = 0");
                readRx(6, N_v, K_v, Idx_v);
                check_value(Idx_v, 0, ERROR, "broadcast with BCST_EN = 0 not published");
                regWrite(RegControl_c, x"000F033F");
                -- ILLEGAL_EN with a table entry changed through the window: receive with 2 words to SA 3 illegal
                memWrite(tbTable('0', 3, 0), x"FFFB");
                rndData(2);
                rxMsg(1, 3, 2);
                expectReply(1, st(me => '1'), 0, "receive with an illegal word count");
                regWrite(RegControl_c, x"000F033B");
                rxMsg(1, 3, 2);
                expectReply(1, st, 0, "the same command with ILLEGAL_EN = 0");
                regWrite(RegControl_c, x"000F033F");
                -- Status conditions of the host
                regWrite(RegTermCond_c, x"00000001");
                mcMsg(0, 1);
                expectReply(1, st(sr => '1'), 0, "TERM_COND.SERVICE_REQ");
                regWrite(RegTermCond_c, x"00000002");
                mcMsg(0, 1);
                expectReply(1, st(busy => '1'), 0, "TERM_COND.BUSY");
                regWrite(RegTermCond_c, x"00000004");
                mcMsg(0, 1);
                expectReply(1, st(ssf => '1'), 0, "TERM_COND.SUBSYS_FLAG");
                regWrite(RegTermCond_c, x"00000008");
                mcMsg(0, 1);
                expectReply(1, st(tf => '1'), 0, "TERM_COND.TERM_FLAG");
                regWrite(RegTermCond_c, x"00000000");
                mcMsg(0, 1);
                expectReply(1, st, 0, "TERM_COND cleared");
                -- LOG_ERRORS: a record for a message error of a subaddress without record enable
                rndData(2);

                for e in 0 to 1 loop
                    if e = 0 then
                        regWrite(RegControl_c, x"000F0337");
                    else
                        regWrite(RegControl_c, x"000F033F");
                    end if;
                    recIndex(Idx_v);
                    msgStart(0);
                    sendWord('1', tbCmd(Addr_c, '0', 21, 3), 4 us);
                    sendData(2);
                    expectNoReply("word count too low, LOG_ERRORS = " & to_string(e));
                    wait for 20 us;
                    recIndex(N_v);
                    check_value(N_v, (Idx_v + e) mod 256, ERROR, "records of errors, LOG_ERRORS = " & to_string(e));
                end loop;

                -- BIT word with host bits (mode code 19)
                regWrite(RegBit_c, x"00005A00");
                mcMsg(1, 19);
                expectReply(2, st, 0, "mode code 19");
                check_value(replyData(0)(15 downto 8), x"5A", ERROR, "host BIT bits in the BIT word");
                -- BUS_EN: only bus B enabled
                regWrite(RegControl_c, x"000F023F");
                txMsg(0, 3, 1);
                expectNoReply("bus A disabled");
                txMsg(1, 3, 1);
                expectReply(2, st, 0, "bus B enabled");
                regWrite(RegControl_c, x"000F033F");
                -- MON_EN: a corrupted echo is a loopback error (BIT bit 0) with the monitor only
                regWrite(RegControl_c, x"000F032F");
                TbBus_v.setEchoFault(0, TbEchoFlipBit, 0, 3);
                txMsg(0, 3, 1);
                expectReply(2, st, 0, "loopback error without the monitor");
                regCheck(RegBit_c, x"00005A00", "no loopback error without the monitor");
                regWrite(RegControl_c, x"000F033F");
                TbBus_v.setEchoFault(0, TbEchoFlipBit, 0, 3);
                txMsg(0, 3, 1);
                expectReply(2, st, 0, "loopback error with the monitor");
                regCheck(RegBit_c, x"00005A01", "loopback error of bus A");
                mcMsg(0, 1);
                expectReply(1, st(tf => '1'), 0, "terminal flag of the loopback error");

            elsif run("test_status_indications") then

                -- TC-CORE-06: status registers and indications at the ports
                doReset;
                rndData(3);
                rxMsg(0, 4, 3);
                expectReply(1, st, Resp6_c, "receive");
                regCheck(RegRtLastCmd_c, x"0000" & tbCmd(Addr_c, '0', 4, 3), "RT_LAST_CMD");
                regCheck(RegRtStatus_c, x"0000" & st, "RT_STATUS");

                -- Indications: mode codes 1, 3 and 17 at Cfg_RespTime - 3H - 2 cycles after the reference crossing
                for k in 0 to 2 loop
                    N_v   := 0 when k = 0 else 3 when k = 1 else 1;
                    Idx_v := TbIndCnt(N_v);
                    if k = 2 then
                        mcMsg(1, 17, '0', x"C35A");
                    elsif k = 1 then
                        mcMsg(1, 3);
                    else
                        mcMsg(1, 1);
                    end if;
                    expectReply(1, st, Resp6_c, "indication mode command " & to_string(k));
                    check_value(TbIndCnt(N_v), Idx_v + 1, ERROR, "one indication " & to_string(N_v));
                    L_v := tbSentWord(MsgB_v, MsgS0_v + MsgN_v - 1);
                    T_v := TbIndTime(N_v) - Period_c - L_v.TRef;
                    check_value(T_v >= (Resp6_c - 3 * H_c - 3) * Period_c and
                                T_v <= (Resp6_c - 3 * H_c - 1) * Period_c, ERROR,
                                "indication " & to_string(N_v) & " " & to_string(T_v / Period_c) &
                                " cycles after the reference crossing");
                end loop;

                check_value(TbIndSyncData, x"C35A", ERROR, "Rt_SyncData with the frame synchronisation");
                regCheck(RegSyncData_c, x"0000C35A", "SYNC_DATA");
                regCheck(RegRtFrame_c, x"0000005A", "RT_FRAME: bits 7 to 0 of the data word");
                regCheck(RegIrqFlags_c, x"0000002C", "IRQ_FLAGS: TIME_SYNC, FRAME_SYNC, SELF_TEST");
                -- TX_IN_USE during a transmit message of 32 words
                rndData(32);
                setCtrl('1', 6, 1);
                txMsg(0, 6, 32);
                wait for 200 us;
                regRead(RegTxInUse_c, Rd_v);
                check_value(Rd_v(7 downto 0), "10100110", ERROR, "TX_IN_USE: subaddress 6, buffer 1, in use");
                expectReply(33, st, Resp6_c, "transmit 32 words");
                regRead(RegTxInUse_c, Rd_v);
                check_value(Rd_v(7), '0', ERROR, "TX_IN_USE.IN_USE after the message");
                -- Transmitter shutdown of the other bus and its override (mode codes 4, 5)
                mcMsg(0, 4);
                expectReply(1, st, Resp6_c, "mode code 4 on bus A");
                regCheck(RegBusStatus_c, x"00000009", "BUS_STATUS: bus B shut down");
                -- A message on the shut-down bus: received, its status word suppressed (record word 2 bit 6)
                setCtrl('0', 22, 0, '1');
                recIndex(Idx_v);
                rndData(1);
                rxMsg(1, 22, 1);
                expectNoReply("receive on the shut-down bus B");
                wait for 20 us;
                regRead(RegLogWrIdx_c, Rd_v);
                check_value(to_integer(unsigned(Rd_v(7 downto 0))), (Idx_v + 1) mod 256, ERROR,
                            "record of the message on the shut-down bus");
                memCheck(tbLog(Idx_v, 0), tbCmd(Addr_c, '0', 22, 1), "record of the message on the shut-down bus");
                memRead(tbLog(Idx_v, 2), D16_v);
                seqNote("record word 2 of the message on the shut-down bus: 0x" & to_hstring(D16_v));
                check_value(D16_v(6), '0', ERROR, "record: status word not sent on the shut-down bus");
                mcMsg(0, 5);
                expectReply(1, st, Resp6_c, "mode code 5 on bus A");
                regCheck(RegBusStatus_c, x"00000003", "BUS_STATUS: both transmitters enabled");
                recIndex(Idx_v);
                rxMsg(1, 22, 1);
                expectReply(1, st, Resp6_c, "receive on bus B enabled again");
                wait for 20 us;
                memRead(tbLog(Idx_v, 2), D16_v);
                check_value(D16_v(6), '1', ERROR, "record: status word sent");
                -- Selected transmitter shutdown (mode codes 20, 21): data word 0 = bus A
                mcMsg(1, 20, '0', x"0000");
                expectReply(1, st, Resp6_c, "mode code 20, bus A");
                regCheck(RegBusStatus_c, x"00000006", "BUS_STATUS: bus A shut down");
                mcMsg(1, 21, '0', x"0000");
                expectReply(1, st, Resp6_c, "mode code 21, bus A");
                regCheck(RegBusStatus_c, x"00000003", "BUS_STATUS: both transmitters enabled");

            elsif run("test_address") then

                -- TC-CORE-07: invalid straps, new address by ADDR_CHECK
                doReset(Addr_c, false);
                regCheck(RegRtAddress_c, x"00000205", "RT_ADDRESS: parity error, not valid");
                txMsg(0, 3, 1);
                expectNoReply("wrong parity, bus A");
                txMsg(1, 3, 1);
                expectNoReply("wrong parity, bus B");
                regRead(RegBit_c, Rd_v);
                check_value(Rd_v(6), '1', ERROR, "BIT word bit 6: address validation failed");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(6), '1', ERROR, "BIT interrupt flag");
                doReset(31);
                regCheck(RegRtAddress_c, x"0000041F", "RT_ADDRESS: address 31, not valid");
                mcMsg(0, 2, '1', x"0000", 31);
                expectNoReply("address 31");
                setAddr(9);
                clk(20);
                regWrite(RegCommand_c, x"00000001");
                clk(20);
                regCheck(RegRtAddress_c, x"00000109", "RT_ADDRESS: address 9 after ADDR_CHECK");
                mcMsg(1, 2, '1', x"0000", 9);
                tbWaitSent(1, 1 ms);
                tbWaitRx(1, MsgR0_v, 1, 40 us, Ok_v);
                check_value(Ok_v, ERROR, "address 9 answered");

            elsif run("test_receive_lock") then

                -- TC-CORE-08: the receive sequence of D9 against back-to-back messages of the bus controller
                doReset;
                TbMsgLog_v.clear;
                TbBcSa     <= 10;
                TbBcMsgs   <= 60;
                TbBcMode   <= TbBcReceive;
                Last_v     := 0;
                Reads_v    := 0;
                Again_v    := 0;
                TbRdLatClr <= not TbRdLatClr;

                while not TbBcDone loop
                    -- Message count, status word, data words, message count again (architecture 6)
                    memRead(tbDesc('0', 10, 2), D16_v);
                    C1_v  := to_integer(unsigned(D16_v));
                    rnd(0, 30, N_v);
                    wait for N_v * 1 us;
                    memRead(tbDesc('0', 10, 1), D16_v);
                    K_v   := to_integer(unsigned(D16_v(6 downto 1)));
                    Idx_v := to_integer(unsigned(D16_v(0 downto 0)));
                    rnd(0, 30, N_v);
                    wait for N_v * 1 us;

                    for i in 0 to K_v - 1 loop
                        memRead(tbBuf('0', 10, Idx_v, i), Data_v(i));
                        if i mod 8 = 7 then
                            rnd(0, 20, N_v);
                            wait for N_v * 1 us;
                        end if;
                    end loop;

                    memRead(tbDesc('0', 10, 2), D16_v);
                    C2_v := to_integer(unsigned(D16_v));
                    if C1_v /= C2_v then
                        Again_v := Again_v + 1;
                    elsif C1_v > 0 then
                        -- One valid message, complete, with the word count of its status word, not older than the
                        -- message of the read before
                        Reads_v := Reads_v + 1;
                        M_v     := to_integer(unsigned(Data_v(0)(15 downto 5)));
                        check_value(TbMsgLog_v.getWc(M_v), K_v, ERROR, "read " & to_string(Reads_v) &
                                    ": word count of message " & to_string(M_v));
                        check_value(M_v >= Last_v, ERROR, "read " & to_string(Reads_v) & ": message " &
                                    to_string(M_v) & " not older than message " & to_string(Last_v));
                        Last_v  := M_v;

                        for i in 0 to K_v - 1 loop
                            check_value(Data_v(i), tbMsgWord(M_v, i), ERROR, "read " & to_string(Reads_v) &
                                        ": word " & to_string(i) & " of message " & to_string(M_v));
                        end loop;

                    end if;
                end loop;

                TbBcMode <= TbBcOff;
                seqNote("receive sequence: " & to_string(Reads_v) & " complete reads, " & to_string(Again_v) &
                        " repeated after a publication, last message " & to_string(Last_v) & " of " &
                        to_string(TbBcLast) & "; longest host read " & to_string(TbRdLatMax) & " cycles");
                check_value(Again_v > 0, ERROR, "coverage: a read repeated after a publication");
                check_value(Reads_v > 10, ERROR, "complete reads");
                check_value(TbRdLatMax <= 64, ERROR, "host reads answered within 64 cycles");

            elsif run("test_transmit_switch") then

                -- TC-CORE-09: the transmit sequence of D9 against back-to-back transmit commands
                doReset;
                setCtrl('1', 11, 0);

                for b in 0 to 1 loop

                    for i in 0 to 7 loop
                        memWrite(tbBuf('1', 11, b, i), tbMsgWord(0, i));
                    end loop;

                end loop;

                TbBcSa     <= 11;
                TbBcMsgs   <= 50;
                TbBcMode   <= TbBcTransmit;
                Ver_v      := 0;
                Wait_v     := 0;
                Pend_v     := 0;
                Use_v      := 0;
                TbRdLatClr <= not TbRdLatClr;

                while not TbBcDone loop
                    -- Control word and TX_IN_USE; wait while the free buffer may be in use
                    memRead(tbDesc('1', 11, 0), D16_v);
                    K_v := 1 - to_integer(unsigned(D16_v(0 downto 0)));
                    regRead(RegTxInUse_c, Rd_v);
                    if Rd_v(7) = '1' and unsigned(Rd_v(4 downto 0)) = 11 and
                       (Rd_v(6) = '1' or to_integer(unsigned(Rd_v(5 downto 5))) = K_v) then
                        Wait_v := Wait_v + 1;
                        if Rd_v(6) = '1' then
                            Pend_v := Pend_v + 1;
                        else
                            Use_v := Use_v + 1;
                        end if;
                        rnd(0, 10, N_v);
                        wait for N_v * 1 us;
                    else
                        Ver_v := Ver_v + 1;

                        for i in 0 to 7 loop
                            memWrite(tbBuf('1', 11, K_v, i), tbMsgWord(Ver_v, i));
                            if i = 3 then
                                rnd(0, 30, N_v);
                                wait for N_v * 1 us;
                            end if;
                        end loop;

                        setCtrl('1', 11, K_v);
                        rnd(0, 30, N_v);
                        wait for N_v * 1 us;
                    end if;
                end loop;

                TbBcMode <= TbBcOff;
                seqNote("transmit sequence: " & to_string(Ver_v) & " versions, " & to_string(Wait_v) &
                        " waits for TX_IN_USE (" & to_string(Pend_v) & " pending, " & to_string(Use_v) &
                        " buffer in use); longest host read " & to_string(TbRdLatMax) & " cycles");
                check_value(Wait_v > 0, ERROR, "coverage: the host waited for TX_IN_USE");
                check_value(Ver_v > 10, ERROR, "versions written");

            elsif run("test_memory_errors") then

                -- TC-CORE-10: a double error in each region of the buffer memory at the core ports
                doReset;
                regWrite(RegControl_c, x"000F031F");
                clk(50);
                -- (a) Receive control word: status word only, nothing stored
                memWriteErr(tbDesc('0', 12, 0), x"0000", true);
                rndData(3);
                rxMsg(0, 12, 3);
                expectReply(1, st(me => '1'), 0, "double error in a receive control word");
                readRx(12, N_v, K_v, Idx_v);
                check_value(Idx_v, 0, ERROR, "nothing published");
                mcMsg(0, 1);
                expectReply(1, st(tf => '1'), 0, "terminal flag after the double error");
                regRead(RegBit_c, Rd_v);
                check_value(Rd_v(4), '1', ERROR, "BIT word bit 4");
                regRead(RegIrqFlags_c, Rd_v);
                check_value(Rd_v(8), '1', ERROR, "ECC_DED flag");
                regCheck(RegEccProtocol_c, x"00010000", "ECC_PROTOCOL: one double error");
                regWrite(RegBit_c, x"000000FF");
                regWrite(RegIrqFlags_c, x"000003FF");
                mcMsg(0, 1);
                expectReply(1, st, 0, "terminal flag cleared with the BIT bit");
                -- (b) Transmit control word: status word only, no data word
                memWriteErr(tbDesc('1', 12, 0), x"0000", true);
                txMsg(1, 12, 4);
                expectReply(1, st(me => '1'), 0, "double error in a transmit control word");
                regWrite(RegBit_c, x"000000FF");
                -- (c) Illegal command table entry: status word only
                memWriteErr(tbTable('0', 13, 0), x"FFFF", true);
                rndData(2);
                rxMsg(0, 13, 2);
                expectReply(1, st(me => '1'), 0, "double error in a table entry");
                readRx(13, N_v, K_v, Idx_v);
                check_value(Idx_v, 0, ERROR, "nothing published after the table entry");
                regWrite(RegBit_c, x"000000FF");
                -- (d) Receive status word: no data word stored, message error, record code 10
                memWriteErr(tbDesc('0', 14, 1), x"0000", true);
                rndData(4);
                recIndex(Idx_v);
                rxMsg(1, 14, 4);
                expectReply(1, st(me => '1'), 0, "double error in a receive status word");

                for i in 0 to 3 loop
                    memCheck(tbBuf('0', 14, 1, i), x"0000", "no data word stored, buffer 1");
                    memCheck(tbBuf('0', 14, 0, i), x"0000", "no data word stored, buffer 0");
                end loop;

                -- The double error stays: the next message ends with code 10 too, with the terminal flag (CORE-FT-04)
                recIndex(Idx_v);
                rxMsg(1, 14, 4);
                expectReply(1, st(me => '1', tf => '1'), 0, "receive status word with a double error, next message");
                wait for 20 us;
                recCode(Idx_v, N_v);
                check_value(N_v, 10, ERROR, "record with error code 10, next message");
                regCheck(RegEccProtocol_c, x"00040000", "ECC_PROTOCOL: the double errors of (b), (c) and (d)");
                -- Repair: an illegal command does not access the descriptor (code 8, no double error read)
                setTable('0', 14, x"0000", x"0000");
                recIndex(Idx_v);
                rxMsg(1, 14, 4);
                expectReply(1, st(me => '1', tf => '1'), 0, "illegal command during the repair");
                wait for 20 us;
                recCode(Idx_v, N_v);
                check_value(N_v, 8, ERROR, "record with error code 8 during the repair");
                regCheck(RegEccProtocol_c, x"00000000", "ECC_PROTOCOL: no double error read by an illegal command");
                repairDesc('0', 14);
                setTable('0', 14, x"FFFF", x"FFFF");
                regWrite(RegBit_c, x"00000010");
                rndData(4);
                rxMsg(1, 14, 4);
                expectReply(1, st, 0, "receive after the repair of the status word");
                checkReceived(14, 4, 1, "receive after the repair of the status word");
                regWrite(RegBit_c, x"000000FF");
                -- (e) Message count: no publication, record with error code 14
                setCtrl('0', 15, 0, '1');
                memWriteErr(tbDesc('0', 15, 2), x"0000", true);
                rndData(2);
                recIndex(Idx_v);
                rxMsg(0, 15, 2);
                expectReply(1, st, 0, "double error in a message count");
                wait for 20 us;
                memRead(tbDesc('0', 15, 1), D16_v);
                check_value(D16_v, x"0000", ERROR, "no publication after the double error in the count");
                recCode(Idx_v, N_v);
                check_value(N_v, 14, ERROR, "record with error code 14");
                -- The double error stays: the next message is not published either, with the terminal flag
                -- (CORE-FT-04)
                rndData(2);
                recIndex(Idx_v);
                rxMsg(0, 15, 2);
                expectReply(1, st(tf => '1'), 0, "message count with a double error, next message");
                wait for 20 us;
                recCode(Idx_v, N_v);
                check_value(N_v, 14, ERROR, "record with error code 14, next message");
                regCheck(RegEccProtocol_c, x"00020000", "ECC_PROTOCOL: the double errors of (e)");
                -- Repair: an illegal command does not access the descriptor (code 8, no double error read)
                setTable('0', 15, x"0000", x"0000");
                recIndex(Idx_v);
                rxMsg(0, 15, 2);
                expectReply(1, st(me => '1', tf => '1'), 0, "illegal command during the repair");
                wait for 20 us;
                recCode(Idx_v, N_v);
                check_value(N_v, 8, ERROR, "record with error code 8 during the repair");
                regCheck(RegEccProtocol_c, x"00000000", "ECC_PROTOCOL: no double error read by an illegal command");
                repairDesc('0', 15);
                setTable('0', 15, x"FFFF", x"FFFF");
                regWrite(RegBit_c, x"00000010");
                rndData(2);
                rxMsg(0, 15, 2);
                expectReply(1, st, 0, "receive after the repair of the message count");
                checkReceived(15, 2, 1, "receive after the repair of the message count");
                regWrite(RegBit_c, x"000000FF");
                -- (f) Transmit data word: the transmission ends before that word
                rndData(6);

                for i in 0 to 5 loop
                    memWrite(tbBuf('1', 16, 0, i), Data_v(i));
                end loop;

                memWriteErr(tbBuf('1', 16, 0, 3), Data_v(3), true);
                txMsg(0, 16, 6);
                expectReply(4, st, 0, "double error in transmit data word 3: status word and words 0 to 2");

                for i in 0 to 2 loop
                    check_value(replyData(i), Data_v(i), ERROR, "transmitted word " & to_string(i));
                end loop;

                regWrite(RegBit_c, x"000000FF");
                -- (g) Event record word: SLVERR for the host
                setCtrl('1', 17, 0, '1');
                recIndex(Idx_v);
                txMsg(1, 17, 1);
                expectReply(2, st, 0, "message with a record");
                memRead(tbLog(Idx_v, 0), D16_v);
                check_value(D16_v, tbCmd(Addr_c, '1', 17, 1), ERROR, "record word 0");
                memWriteErr(tbLog(Idx_v, 0), D16_v, true);
                memReadDed(tbLog(Idx_v, 0), "host read of a record word with a double error");
                mcMsg(0, 1);
                expectReply(1, st(tf => '1'), 0, "terminal flag after the double error of a host read");
                regWrite(RegBit_c, x"000000FF");
                -- (h) Receive data word: SLVERR for the host
                rndData(2);
                rxMsg(0, 18, 2);
                expectReply(1, st, 0, "receive for the data word error");
                readRx(18, N_v, K_v, Idx_v);
                memWriteErr(tbBuf('0', 18, N_v, 1), Data_v(1), true);
                memReadDed(tbBuf('0', 18, N_v, 1), "host read of a receive data word with a double error");
                regWrite(RegBit_c, x"000000FF");
                regRead(RegEccHost_c, Rd_v);
                check_value(Rd_v(31 downto 16), x"0002", ERROR, "ECC_HOST: two double errors");
                regRead(RegEccProtocol_c, Rd_v);
                check_value(Rd_v(31 downto 16), x"0001", ERROR, "ECC_PROTOCOL: the double error of (f)");
                -- Single errors: corrected on the bus and for the host, counted, written back by the scrubber
                rndData(4);

                for i in 0 to 3 loop
                    memWrite(tbBuf('1', 19, 0, i), Data_v(i));
                end loop;

                memWriteErr(tbBuf('1', 19, 0, 2), Data_v(2), false);
                memWriteErr(tbDesc('1', 19, 0), x"0000", false);
                txMsg(1, 19, 4);
                expectReply(5, st, 0, "single errors in a control word and a transmit data word");

                for i in 0 to 3 loop
                    check_value(replyData(i), Data_v(i), ERROR, "corrected transmitted word " & to_string(i));
                end loop;

                regCheck(RegEccProtocol_c, x"00000002", "ECC_PROTOCOL: two single errors");
                memCheck(tbBuf('1', 19, 0, 2), Data_v(2), "corrected host read");
                regCheck(RegEccHost_c, x"00000001", "ECC_HOST: one single error");
                regRead(RegScrubPasses_c, Rd_v);
                N_v := to_integer(unsigned(Rd_v(15 downto 0)));
                regWrite(RegControl_c, x"000F033F");
                T_v := now;

                loop
                    wait for 50 us;
                    regRead(RegScrubPasses_c, Rd_v);
                    exit when (to_integer(unsigned(Rd_v(15 downto 0))) - N_v) mod 65536 >= 2 or now - T_v > 50 ms;
                end loop;

                regWrite(RegControl_c, x"000F031F");
                memCheck(tbBuf('1', 19, 0, 2), Data_v(2), "after the scrubber");
                regCheck(RegEccHost_c, x"00000000", "single error written back by the scrubber");

                -- A double error read by the data job of a superseded message: a receive message to subaddress 20 on
                -- bus A (its receive status word with a double error), a receive command to subaddress 21 on bus B
                -- with its start 0 to MemLatency + 12 cycles after that of data word 0 on bus A. The new message is
                -- published without the message error. The double error, whenever the protocol port read it
                -- (ECC_PROTOCOL), sets ECC_DED, BIT word bit 4 and the terminal flag of the next status word, also when
                -- it marks neither message (CORE-FT-02); both cases occur
                memWriteErr(tbDesc('0', 20, 1), x"0000", true);
                regRead(RegEccProtocol_c, Rd_v);
                regWrite(RegIrqFlags_c, x"000003FF");
                regWrite(RegBit_c, x"000000FF");
                Seen_v := "00";

                for off in 0 to MemLat_c + 12 loop
                    readRx(21, N_v, K_v, C1_v);
                    T_v          := now + 10 us;
                    msgStart(0);
                    rndData(2);
                    Wd_v         := tbWord('1', tbCmd(Addr_c, '0', 20, 2));
                    Wd_v.StartAt := T_v;
                    TbBus_v.txPush(0, Wd_v);
                    MsgN_v       := 1;
                    sendData(2);
                    msgStart(1);
                    rndData(2);
                    Wd_v         := tbWord('1', tbCmd(Addr_c, '0', 21, 2));
                    Wd_v.StartAt := T_v + 20 us + off * Period_c;
                    TbBus_v.txPush(1, Wd_v);
                    MsgN_v       := 1;
                    sendData(2);
                    tbWaitSent(1, 1 ms);
                    tbWaitRx(1, MsgR0_v, 1, 100 us, Ok_v);
                    check_value(Ok_v, ERROR, "superseded double error, offset " & to_string(off) & ": status word");
                    if Ok_v then
                        D16_v := tbRxWord(1, MsgR0_v).Data;
                        check_value(D16_v = st or D16_v = st(tf => '1'), ERROR,
                                    "superseded double error, offset " & to_string(off) &
                                    ": status word without the message error");
                    end if;
                    wait for 20 us;
                    checkReceived(21, 2, C1_v + 1, "superseded double error, offset " & to_string(off));
                    regRead(RegEccProtocol_c, Rd_v);
                    check_value(to_integer(unsigned(Rd_v(31 downto 16))) <= 1, ERROR,
                                "superseded double error, offset " & to_string(off) & ": at most one double error");
                    Ded_v := Rd_v(31 downto 16) /= x"0000";
                    regRead(RegIrqFlags_c, Rd_v);
                    check_value(Rd_v(8) = '1', Ded_v, ERROR,
                                "superseded double error, offset " & to_string(off) & ": ECC_DED when counted");
                    regRead(RegBit_c, Rd_v);
                    check_value(Rd_v(4) = '1', Ded_v, ERROR,
                                "superseded double error, offset " & to_string(off) & ": BIT bit 4 when counted");
                    Tf_v  := '1' when Ded_v else '0';
                    txMsg(0, 3, 1);
                    expectReply(2, st(tf => Tf_v), 0,
                                "superseded double error, offset " & to_string(off) & ": next status word");
                    if Ded_v then
                        Seen_v(1) := '1';
                    else
                        Seen_v(0) := '1';
                    end if;
                    regWrite(RegBit_c, x"000000FF");
                    regWrite(RegIrqFlags_c, x"000003FF");
                end loop;

                check_value(Seen_v, "11", ERROR, "superseded double error: read and not read");

            elsif run("test_ecss_services") then

                -- TC-CORE-11: time message, frame number, health word, data wrap-around, each with its enable
                doReset;
                -- Time message: subaddress 29 receive to 29 transmit, words beyond the word count 0
                rndData(3);
                rxMsg(0, 29, 3);
                expectReply(1, st, 0, "time message");
                txMsg(0, 29, 5);
                expectReply(6, st, 0, "transmit subaddress 29");

                for i in 0 to 4 loop
                    D16_v := x"0000";
                    if i < 3 then
                        D16_v := Data_v(i);
                    end if;
                    check_value(replyData(i), D16_v, ERROR, "time word " & to_string(i));
                end loop;

                regWrite(RegControl_c, x"000D033F");
                memWrite(tbBuf('1', 29, 0, 0), x"7777");
                txMsg(0, 29, 1);
                expectReply(2, st, 0, "transmit subaddress 29 without the time service");
                check_value(replyData(0), x"7777", ERROR, "transmit buffer without the time service");
                regWrite(RegControl_c, x"000F033F");
                -- Frame number: mode code 17 to subaddress 1 transmit word 1
                mcMsg(1, 17, '0', x"12AB");
                expectReply(1, st, 0, "mode code 17");
                regWrite(RegHealth_c, x"00008001");
                txMsg(1, 1, 2);
                expectReply(3, st, 0, "transmit subaddress 1");
                check_value(replyData(0), x"8001", ERROR, "health word");
                check_value(replyData(1), x"00AB", ERROR, "frame number");
                memWrite(tbBuf('1', 1, 0, 0), x"1111");
                memWrite(tbBuf('1', 1, 0, 1), x"2222");
                regWrite(RegControl_c, x"000B033F");
                txMsg(1, 1, 2);
                expectReply(3, st, 0, "transmit subaddress 1 without the frame service");
                check_value(replyData(0), x"8001", ERROR, "health word without the frame service");
                check_value(replyData(1), x"2222", ERROR, "buffer word 1 without the frame service");
                regWrite(RegControl_c, x"0007033F");
                txMsg(1, 1, 2);
                expectReply(3, st, 0, "transmit subaddress 1 without the health service");
                check_value(replyData(0), x"1111", ERROR, "buffer word 0 without the health service");
                check_value(replyData(1), x"00AB", ERROR, "frame number without the health service");
                regWrite(RegControl_c, x"000F033F");
                -- Health reset: subaddress 1 receive word 0 clears the bits written
                Data_v(0) := x"8000";
                Data_v(1) := x"0000";
                rxMsg(0, 1, 2);
                expectReply(1, st, 0, "health reset");
                regCheck(RegHealth_c, x"00000001", "health word after the reset command");
                -- Data wrap-around
                rndData(4);
                rxMsg(0, 30, 4);
                expectReply(1, st, 0, "receive subaddress 30");
                txMsg(1, 30, 4);
                expectReply(5, st, 0, "transmit subaddress 30");

                for i in 0 to 3 loop
                    check_value(replyData(i), Data_v(i), ERROR, "wrapped word " & to_string(i));
                end loop;

                regWrite(RegControl_c, x"000E033F");
                memWrite(tbBuf('1', 30, 0, 0), x"3333");
                txMsg(1, 30, 1);
                expectReply(2, st, 0, "transmit subaddress 30 without the wrap-around");
                check_value(replyData(0), x"3333", ERROR, "transmit buffer without the wrap-around");

            elsif run("test_dual_bus") then

                -- TC-CORE-12: superseding command on the other bus, BUS_EN
                doReset;
                -- A receive message on bus A is superseded by a transmit command on bus B after 3 data words
                rndData(10);
                msgStart(0);
                sendWord('1', tbCmd(Addr_c, '0', 20, 10), 4 us);
                sendData(10);
                T_v          := now + 4 us + 4 * Word_c;
                msgStart(1);
                Wd_v         := tbWord('1', tbCmd(Addr_c, '1', 3, 1), 0 ns);
                Wd_v.StartAt := T_v;
                TbBus_v.txPush(1, Wd_v);
                MsgN_v       := 1;
                tbWaitSent(0, 2 ms);
                tbWaitRx(1, MsgR0_v, 2, 100 us, Ok_v);
                check_value(Ok_v, ERROR, "superseding transmit command on bus B answered");
                readRx(20, N_v, K_v, Idx_v);
                check_value(Idx_v, 0, ERROR, "superseded receive message not published");
                -- A transmission of 32 data words on bus A is aborted by a command on bus B
                rndData(32);

                for i in 0 to 31 loop
                    memWrite(tbBuf('1', 6, 0, i), Data_v(i));
                end loop;

                msgStart(0);
                sendWord('1', tbCmd(Addr_c, '1', 6, 32), 4 us);
                K_v          := MsgR0_v;
                T_v          := now + 4 us + Word_c + 200 us;
                msgStart(1);
                Wd_v         := tbWord('1', tbCmd(Addr_c, '1', 3, 1), 0 ns);
                Wd_v.StartAt := T_v;
                TbBus_v.txPush(1, Wd_v);
                MsgN_v       := 1;
                tbWaitRx(1, MsgR0_v, 2, 400 us, Ok_v);
                check_value(Ok_v, ERROR, "command on bus B during the transmission on bus A answered");
                wait for 100 us;
                check_value(tbRxCount(0) - K_v < 33, ERROR, "transmission on bus A aborted after " &
                            to_string(tbRxCount(0) - K_v) & " words");
                -- BUS_EN: bus B disabled
                regWrite(RegControl_c, x"000F013F");
                txMsg(1, 3, 1);
                expectNoReply("bus B disabled");
                txMsg(0, 3, 1);
                expectReply(2, st, 0, "bus A enabled");
                regCheck(RegBusStatus_c, x"00000001", "BUS_STATUS: only bus A enabled");

            elsif run("test_reset_mode") then

                -- TC-CORE-13: mode code 8 keeps the buffer memory, Rst initialises it again
                doReset;
                memWrite(tbBuf('1', 3, 0, 0), x"ABCD");
                mcMsg(0, 4);
                expectReply(1, st, 0, "mode code 4 before the reset");
                regCheck(RegBusStatus_c, x"00000009", "BUS_STATUS: bus B shut down");
                Idx_v := TbIndCnt(2);
                mcMsg(0, 8);
                expectReply(1, st, 0, "mode code 8");
                wait for 50 us;
                check_value(TbIndCnt(2), Idx_v + 1, ERROR, "Rt_ResetReq");
                regCheck(RegBusStatus_c, x"00000003", "BUS_STATUS: shutdown cleared by mode code 8");
                txMsg(1, 3, 1);
                expectReply(2, st, 0, "bus B answers after mode code 8");
                memCheck(tbBuf('1', 3, 0, 0), x"ABCD", "buffer memory kept by mode code 8");
                doReset;
                memCheck(tbBuf('1', 3, 0, 0), x"0000", "buffer memory initialised by Rst");
                regCheck(RegControl_c, x"000F033F", "CONTROL at its reset value");

            end if;

        end loop;

        seqNote("end of the test sequence");
        o1553TestEnd(runner);
        wait;
    end process;

    -- Bus controller of the host sequence tests: back-to-back messages to one subaddress on both buses
    p_bc : process is
        variable Seed1_v : positive := 3;
        variable Seed2_v : positive := 77;
        variable R0_v    : natural;
        variable R1_v    : natural;
        variable Wc_v    : natural;
        variable Wc2_v   : natural;
        variable M_v     : natural;
        variable B_v     : natural;
        variable Ok_v    : boolean;
        variable W_v     : TbWord_t;
        variable L_v     : TbLog_t;
        variable V_v     : natural;
        variable LastV_v : natural;
        variable R_v     : real;

        procedure rnd (
            lo     : natural;
            hi     : natural;
            result : out natural) is
        begin
            uniform(Seed1_v, Seed2_v, R_v);
            result := lo + integer(floor(R_v * real(hi - lo + 1)));
            if result > hi then
                result := hi;
            end if;
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        TbBcDone <= false;
        wait until TbBcMode /= TbBcOff;
        M_v      := 0;
        LastV_v  := 0;

        while M_v < TbBcMsgs loop
            M_v  := M_v + 1;
            B_v  := M_v mod 2;
            R0_v := tbRxCount(B_v);
            if TbBcMode = TbBcReceive then
                rnd(1, 32, Wc_v);
                if M_v mod 11 = 7 then
                    -- Superseded: the message on bus B_v ends by a valid message on the other bus after 3 words
                    R1_v := tbRxCount(1 - B_v);
                    TbBus_v.txPush(B_v, tbWord('1', tbCmd(5, '0', TbBcSa, 20), 0 ns));

                    for i in 0 to 19 loop
                        TbBus_v.txPush(B_v, tbWord('0', tbMsgWord(M_v, i), 0 ns));
                    end loop;

                    TbMsgLog_v.setWc(M_v + 1, Wc_v);
                    W_v         := tbWord('1', tbCmd(5, '0', TbBcSa, Wc_v), 0 ns);
                    W_v.StartAt := now + 4 * Word_c;
                    TbBus_v.txPush(1 - B_v, W_v);

                    for i in 0 to Wc_v - 1 loop
                        TbBus_v.txPush(1 - B_v, tbWord('0', tbMsgWord(M_v + 1, i), 0 ns));
                    end loop;

                    tbWaitSent(B_v, 2 ms);
                    tbWaitSent(1 - B_v, 2 ms);
                    tbWaitRx(1 - B_v, R1_v, 1, 40 us, Ok_v);
                    check_value(Ok_v, ERROR, "p_bc: status word of the superseding message " & to_string(M_v + 1));
                    M_v := M_v + 1;
                elsif M_v mod 7 = 3 then
                    -- Word count too low: one data word less than the command says
                    Wc_v := maximum(Wc_v, 2);
                    TbBus_v.txPush(B_v, tbWord('1', tbCmd(5, '0', TbBcSa, Wc_v), 0 ns));

                    for i in 0 to Wc_v - 2 loop
                        TbBus_v.txPush(B_v, tbWord('0', tbMsgWord(M_v, i), 0 ns));
                    end loop;

                    tbWaitSent(B_v, 2 ms);
                    wait for 40 us;
                    check_value(tbRxCount(B_v), R0_v, ERROR, "p_bc: no status word for message " & to_string(M_v));
                elsif M_v mod 7 = 5 then
                    -- A data word with even parity
                    TbBus_v.txPush(B_v, tbWord('1', tbCmd(5, '0', TbBcSa, Wc_v), 0 ns));

                    for i in 0 to Wc_v - 1 loop
                        W_v := tbWord('0', tbMsgWord(M_v, i), 0 ns);
                        if i = Wc_v / 2 then
                            W_v.Fault := TbFaultParity;
                        end if;
                        TbBus_v.txPush(B_v, W_v);
                    end loop;

                    tbWaitSent(B_v, 2 ms);
                    wait for 40 us;
                    check_value(tbRxCount(B_v), R0_v, ERROR, "p_bc: no status word for message " & to_string(M_v));
                else
                    TbMsgLog_v.setWc(M_v, Wc_v);
                    TbBus_v.txPush(B_v, tbWord('1', tbCmd(5, '0', TbBcSa, Wc_v), 0 ns));

                    for i in 0 to Wc_v - 1 loop
                        TbBus_v.txPush(B_v, tbWord('0', tbMsgWord(M_v, i), 0 ns));
                    end loop;

                    tbWaitSent(B_v, 2 ms);
                    tbWaitRx(B_v, R0_v, 1, 40 us, Ok_v);
                    check_value(Ok_v, ERROR, "p_bc: status word of message " & to_string(M_v));
                end if;
            else
                -- Transmit: 8 data words, all of one version, versions in order
                TbBus_v.txPush(B_v, tbWord('1', tbCmd(5, '1', TbBcSa, 8), 0 ns));
                tbWaitSent(B_v, 2 ms);
                tbWaitRx(B_v, R0_v, 9, 300 us, Ok_v);
                check_value(Ok_v, ERROR, "p_bc: status word and 8 data words of message " & to_string(M_v));
                if Ok_v then
                    V_v     := to_integer(unsigned(tbRxWord(B_v, R0_v + 1).Data(15 downto 5)));
                    check_value(V_v >= LastV_v, ERROR, "p_bc: version " & to_string(V_v) & " not older than " &
                                to_string(LastV_v));
                    LastV_v := V_v;

                    for i in 0 to 7 loop
                        check_value(tbRxWord(B_v, R0_v + 1 + i).Data, tbMsgWord(V_v, i), ERROR,
                                    "p_bc: message " & to_string(M_v) & ", word " & to_string(i) & " of version " &
                                    to_string(V_v));
                    end loop;

                end if;
            end if;
            TbBcLast <= M_v;
            wait for 4 us;
        end loop;

        TbBcDone <= true;
        wait until TbBcMode = TbBcOff;
        TbBcDone <= false;
    end process;

end architecture;
