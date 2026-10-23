---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Testbench of the remote terminal model o1553_tb_rt: the test sequence sends messages of a bus
-- controller through the verified o1553_codec and checks the answers of the model at the bus (words
-- and times logged by the bus model), as the codec decodes them, and in the buffers and the message
-- log of the model. Expected words and times come from MIL-STD-1553B and the configuration of the
-- model, not from the model code.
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

library vunit_lib;
    context vunit_lib.vunit_context;

library work;
    use work.o1553_tb_pkg.all;
    use work.o1553_tb_bus_pkg.all;
    use work.o1553_tb_bus_var_pkg.all;
    use work.o1553_tb_msg_pkg.all;
    use work.o1553_tb_rt_pkg.all;
    use work.o1553_tb_rt_var_pkg.all;
    use work.o1553_tb_rt_tb_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_tb_rt_tb is
    generic (
        runner_cfg : string
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_tb_rt_tb is

    constant Word_c : time := 20 us;

begin

    test_runner_watchdog(runner, 50 ms);

    i_th : entity work.o1553_tb_rt_th;

    p_seq : process is
        type TxArr_t is array (0 to 40) of std_logic_vector(16 downto 0);

        variable Tx_v   : TxArr_t;
        variable S0_v   : natural;
        variable E0_v   : natural;
        variable Ref_v  : time;
        variable Ref2_v : time;
        variable L_v    : TbLog_t;
        variable M_v    : TbRtMsg_t;
        variable F_v    : TbRtFaultCfg_t;
        variable D_v    : std_logic_vector(15 downto 0);

        -- UVVM warns when the time stamp of a log message has more decimals than it prints: log on whole
        -- microseconds
        procedure logAligned (msg : string) is
        begin
            wait for 1 us - (now mod 1 us);
            log(ID_LOG_HDR, msg);
        end procedure;

        function cmdWord (
            addr : natural;
            tr   : std_logic;
            sa   : natural;
            wc   : natural) return std_logic_vector is
        begin
            return '1' & tbCmd(addr, tr, sa, wc);
        end function;

        function dataWord (data : std_logic_vector(15 downto 0)) return std_logic_vector is
        begin
            return '0' & data;
        end function;

        -- Sends Tx_v(0 to n - 1) as one transmission of the codec on bus b and waits for its end; Ref_v is the
        -- reference crossing of its last word, S0_v and E0_v the counts of the model words and the codec events
        -- before the answer
        procedure send (
            b : natural;
            n : natural) is
            variable T_v : time;
        begin
            S0_v := TbBus_v.sentCount(b);
            E0_v := TbEvCnt(b);
            T_v  := now;
            -- Drive the stream right after a clock edge: a value set in the time step of an edge would reach the
            -- encoder after its next-state logic was sampled
            wait until rising_edge(TbClk);

            for i in 0 to n - 1 loop
                TbTxValid <= '1';
                TbTxSync  <= Tx_v(i)(16);
                TbTxData  <= Tx_v(i)(15 downto 0);
                TbTxLast  <= '1' when i = n - 1 else '0';
                TbTxBus   <= '1' when b = 1 else '0';

                loop
                    wait until rising_edge(TbClk);
                    exit when TbTxReady = '1' or now - T_v > 1 ms;
                end loop;

            end loop;

            TbTxValid <= '0';
            TbTxLast  <= '0';

            loop
                wait until rising_edge(TbClk);
                exit when TbTxDone = '1' or now - T_v > 2 ms;
            end loop;

            check_value(now - T_v < 1 ms, ERROR, "transmission of " & to_string(n) & " words ended");
            wait for 1 us;
            Ref_v := TbBus_v.rxGet(b, TbBus_v.rxCount(b) - 1).TRef;
        end procedure;

        -- Waits for the answer and checks that the model sent n words on bus b, the first with the command sync
        -- and the status word st, its mid-sync crossing resp after Ref_v
        procedure expectWords (
            b    : natural;
            n    : natural;
            st   : std_logic_vector(15 downto 0);
            resp : time;
            msg  : string) is
        begin
            wait for resp + n * Word_c + 10 us;
            if TbBus_v.sentCount(b) - S0_v /= n and TbRt_v.msgCount > 0 then
                M_v := TbRt_v.msgGet(TbRt_v.msgCount - 1);
                log(ID_SEQUENCER, "last message of the model: bus " & to_string(M_v.BusIdx) & ", command " &
                                  to_hstring(M_v.Cmd1) & ", " & to_string(M_v.Words) & " words, error " &
                                  TbRtErr_t'image(M_v.Err) & ", response " & to_string(M_v.Resp) & ", messages " &
                                  to_string(TbRt_v.msgCount) & ", rx log " & to_string(TbBus_v.rxCount(b)) &
                                  ", transmissions " & to_string(TbBus_v.txnCount(b)));
            end if;
            check_value(TbBus_v.sentCount(b) - S0_v, n, ERROR, msg & ": words of the model");
            if n > 0 and TbBus_v.sentCount(b) > S0_v then
                L_v := TbBus_v.sentGet(b, S0_v);
                check_value(L_v.Sync, '1', ERROR, msg & ": status word sync");
                check_value(L_v.Data, st, ERROR, msg & ": status word");
                check_value(L_v.TMidSync - Ref_v, resp, ERROR, msg & ": response time");
            end if;
        end procedure;

        -- Word k of the answer as the model sent it
        impure function sent (
            b : natural;
            k : natural) return TbLog_t is
        begin
            return TbBus_v.sentGet(b, S0_v + k);
        end function;

        -- Word k of the answer as the codec decoded it
        impure function decoded (
            b : natural;
            k : natural) return TbRtmEv_t is
        begin
            return TbEvLog(b)(E0_v + k);
        end function;

        -- Checks the data words 1 to n of the answer: data, data sync, contiguous, valid in the codec
        procedure expectData (
            b    : natural;
            n    : natural;
            base : std_logic_vector(15 downto 0);
            msg  : string) is
        begin
            check_value(TbEvCnt(b) - E0_v >= 1 + n, ERROR, msg & ": words decoded by the codec");

            for k in 1 to n loop
                L_v := sent(b, k);
                check_value(L_v.Sync, '0', ERROR, msg & ": data sync of word " & to_string(k));
                check_value(L_v.Data, std_logic_vector(unsigned(base) + k - 1), ERROR,
                            msg & ": data word " & to_string(k));
                check_value(L_v.TStart - sent(b, k - 1).TStart, Word_c, ERROR,
                            msg & ": word " & to_string(k) & " contiguous");
                check_value(decoded(b, k).Err, "000", ERROR, msg & ": word " & to_string(k) & " valid");
            end loop;

        end procedure;

        -- Status word sent for mode code 2 to rt on bus b
        procedure modeStatus (
            b   : natural;
            rt  : natural;
            st  : std_logic_vector(15 downto 0);
            msg : string) is
        begin
            Tx_v(0) := cmdWord(rt, '1', 31, 2);
            send(b, 1);
            expectWords(b, 1, st, TbRt_v.getRespTime(rt), msg);
        end procedure;

        procedure setFault (
            rt    : natural;
            kind  : TbRtFault_t;
            arg   : natural   := 0;
            wf    : TbFault_t := TbFaultNone;
            fbit  : natural   := 0;
            ftime : time      := 0 ns;
            count : natural   := 1) is
        begin
            F_v := (Kind => kind,
                    Arg => arg,
                    WordFault => wf,
                    FaultBit => fbit,
                    FaultTime => ftime,
                    Count => count);
            TbRt_v.setFault(rt, F_v);
        end procedure;

        -- Transmit command of 3 words from subaddress 7 of rt on bus 0
        procedure transmit3 (rt : natural) is
        begin
            Tx_v(0) := cmdWord(rt, '1', 7, 3);
            send(0, 1);
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        test_runner_setup(runner, runner_cfg);
        disable_log_msg(ALL_MESSAGES);
        enable_log_msg(ID_LOG_HDR);
        enable_log_msg(ID_SEQUENCER);
        TbRst <= '1';
        wait for 200 ns;
        TbRst <= '0';
        wait for 1 us;

        while test_suite loop

            if run("test_receive") then
                logAligned("RT model: receive commands, response time, absent terminal");
                TbRt_v.setPresent(5, true);

                for b in 0 to 1 loop

                    for wc in 1 to 32 loop
                        if wc <= 2 or wc = 32 then
                            Tx_v(0) := cmdWord(5, '0', 3, wc);

                            for i in 1 to wc loop
                                Tx_v(i) := dataWord(std_logic_vector(to_unsigned(16#1000# + 64 * b + i, 16)));
                            end loop;

                            send(b, 1 + wc);
                            expectWords(b, 1, tbStatus(5), 8 us, "receive " & to_string(wc) & " on bus " & to_string(b));
                            check_value(TbEvCnt(b) - E0_v, 1, ERROR, "status word decoded");
                            check_value(decoded(b, 0).Err, "000", ERROR, "status word valid");
                            check_value(decoded(b, 0).Sync, '1', ERROR, "status word with the command sync");

                            for i in 1 to wc loop
                                check_value(TbRt_v.getWord(5, '0', 3, i - 1), Tx_v(i)(15 downto 0), ERROR,
                                            "received data word " & to_string(i));
                            end loop;

                            M_v := TbRt_v.msgGet(TbRt_v.msgCount - 1);
                            check_value(M_v.Resp and M_v.Err = TbRtErrNone and M_v.Words = 1 + wc, ERROR,
                                        "message log");
                        end if;
                    end loop;

                end loop;

                -- Response times at the limits of MIL 4.3.3.8
                for t in 0 to 1 loop
                    TbRt_v.setRespTime(5, 4 us + t * 8 us);
                    Tx_v(0) := cmdWord(5, '0', 3, 1);
                    Tx_v(1) := dataWord(x"4444");
                    send(0, 2);
                    expectWords(0, 1, tbStatus(5), 4 us + t * 8 us, "response time");
                end loop;

                -- A terminal that is not present does not answer
                Tx_v(0) := cmdWord(6, '0', 3, 1);
                send(0, 2);
                expectWords(0, 0, x"0000", 8 us, "absent terminal");

            elsif run("test_transmit") then
                logAligned("RT model: transmit commands, wrap-around, busy");
                TbRt_v.setPresent(5, true);

                for i in 0 to 31 loop
                    TbRt_v.setWord(5, '1', 7, i, std_logic_vector(to_unsigned(16#7000# + i, 16)));
                end loop;

                for b in 0 to 1 loop

                    for wc in 1 to 32 loop
                        if wc = 1 or wc = 32 then
                            Tx_v(0) := cmdWord(5, '1', 7, wc);
                            send(b, 1);
                            expectWords(b, 1 + wc, tbStatus(5), 8 us, "transmit " & to_string(wc));
                            expectData(b, wc, x"7000", "transmit " & to_string(wc));
                        end if;
                    end loop;

                end loop;

                -- Data wrap-around on subaddress 30 (MIL 30.7)
                Tx_v(0) := cmdWord(5, '0', 30, 3);
                Tx_v(1) := dataWord(x"3A00");
                Tx_v(2) := dataWord(x"3A01");
                Tx_v(3) := dataWord(x"3A02");
                send(0, 4);
                expectWords(0, 1, tbStatus(5), 8 us, "wrap-around receive");
                Tx_v(0) := cmdWord(5, '1', 30, 3);
                send(0, 1);
                expectWords(0, 4, tbStatus(5), 8 us, "wrap-around transmit");
                expectData(0, 3, x"3A00", "wrap-around transmit");

                -- Busy: a transmit command gets the status word only (MIL 4.3.3.5.3.8)
                TbRt_v.setStatusBits(5, x"0008");
                Tx_v(0) := cmdWord(5, '1', 7, 4);
                send(0, 1);
                expectWords(0, 1, tbStatus(5, busy => '1'), 8 us, "busy");

            elsif run("test_mode_codes") then
                logAligned("RT model: mode codes, status bits, status word reset");
                TbRt_v.setPresent(5, true);
                TbRt_v.setStatusBits(5, x"0105");
                TbRt_v.setVector(5, x"BEEF");
                TbRt_v.setBitWord(5, x"0F0F");
                modeStatus(0, 5, tbStatus(5, sr => '1', ssf => '1', tf => '1'), "mode code 2 with SR, SSF and TF");
                TbRt_v.setStatusBits(5, x"0000");
                -- Mode code 16: vector word
                Tx_v(0) := cmdWord(5, '1', 31, 16);
                send(0, 1);
                expectWords(0, 2, tbStatus(5), 8 us, "mode code 16");
                check_value(sent(0, 1).Data, x"BEEF", ERROR, "vector word");
                -- Mode code 18: the command word before it
                Tx_v(0) := cmdWord(5, '1', 0, 18);
                send(0, 1);
                expectWords(0, 2, tbStatus(5), 8 us, "mode code 18");
                check_value(sent(0, 1).Data, tbCmd(5, '1', 31, 16), ERROR, "last command word");
                -- Mode code 18 does not change the last command word (MIL 4.3.3.5.1.7.13)
                send(0, 1);
                expectWords(0, 2, tbStatus(5), 8 us, "mode code 18 again");
                check_value(sent(0, 1).Data, tbCmd(5, '1', 31, 16), ERROR, "last command word kept");
                -- Mode code 19: BIT word
                Tx_v(0) := cmdWord(5, '1', 31, 19);
                send(0, 1);
                expectWords(0, 2, tbStatus(5), 8 us, "mode code 19");
                check_value(sent(0, 1).Data, x"0F0F", ERROR, "BIT word");
                -- Mode code 17 with its data word
                Tx_v(0) := cmdWord(5, '0', 31, 17);
                Tx_v(1) := dataWord(x"0003");
                send(0, 2);
                expectWords(0, 1, tbStatus(5), 8 us, "mode code 17");
                check_value(TbRt_v.msgGet(TbRt_v.msgCount - 1).ModeData, x"0003", ERROR, "mode data word logged");
                -- Mode code 0: dynamic bus control acceptance only when configured
                Tx_v(0) := cmdWord(5, '1', 31, 0);
                send(0, 1);
                expectWords(0, 1, tbStatus(5), 8 us, "mode code 0 rejected");
                TbRt_v.setAcceptControl(5, true);
                send(0, 1);
                expectWords(0, 1, tbStatus(5) or x"0002", 8 us, "mode code 0 accepted");
                -- Reserved mode code and mode code 17 with T/R = '1': message error bit, kept by mode code 2
                Tx_v(0) := cmdWord(5, '1', 31, 9);
                send(0, 1);
                expectWords(0, 1, tbStatus(5, me => '1'), 8 us, "reserved mode code 9");
                modeStatus(0, 5, tbStatus(5, me => '1'), "mode code 2 after an illegal command");
                Tx_v(0) := cmdWord(5, '1', 31, 1);
                send(0, 1);
                expectWords(0, 1, tbStatus(5), 8 us, "a valid command resets the message error bit");
                Tx_v(0) := cmdWord(5, '1', 31, 17);
                send(0, 1);
                expectWords(0, 1, tbStatus(5, me => '1'), 8 us, "mode code 17 with T/R = 1");
                -- Mode codes 4 and 5: shutdown and override of the other bus
                Tx_v(0) := cmdWord(5, '1', 31, 4);
                send(0, 1);
                expectWords(0, 1, tbStatus(5), 8 us, "mode code 4");
                Tx_v(0) := cmdWord(5, '1', 31, 2);
                send(1, 1);
                expectWords(1, 0, x"0000", 8 us, "no answer on the shut-down bus");
                Tx_v(0) := cmdWord(5, '1', 31, 5);
                send(0, 1);
                expectWords(0, 1, tbStatus(5), 8 us, "mode code 5");
                modeStatus(1, 5, tbStatus(5), "answer on the bus after the override");
                -- Mode codes 6 and 7: terminal flag inhibit and its override; the model executes a mode code after
                -- its status word, so each acts from the next status word on
                TbRt_v.setStatusBits(5, x"0001");
                Tx_v(0) := cmdWord(5, '1', 31, 6);
                send(0, 1);
                expectWords(0, 1, tbStatus(5, tf => '1'), 8 us, "mode code 6");
                modeStatus(0, 5, tbStatus(5), "terminal flag inhibited");
                Tx_v(0) := cmdWord(5, '1', 31, 7);
                send(0, 1);
                expectWords(0, 1, tbStatus(5), 8 us, "mode code 7");
                modeStatus(0, 5, tbStatus(5, tf => '1'), "terminal flag after the override");
                -- Mode code 8: reset of the terminal state (here the shutdown of bus B)
                Tx_v(0) := cmdWord(5, '1', 31, 4);
                send(0, 1);
                expectWords(0, 1, tbStatus(5, tf => '1'), 8 us, "mode code 4 again");
                Tx_v(0) := cmdWord(5, '1', 31, 8);
                send(0, 1);
                expectWords(0, 1, tbStatus(5, tf => '1'), 8 us, "mode code 8");
                modeStatus(1, 5, tbStatus(5, tf => '1'), "bus B after the reset");

            elsif run("test_broadcast") then
                logAligned("RT model: broadcast messages and the broadcast command received bit");
                TbRt_v.setPresent(3, true);
                TbRt_v.setPresent(7, true);
                TbRt_v.setPresent(9, true);
                TbRt_v.setBroadcast(9, false);
                Tx_v(0) := cmdWord(31, '0', 2, 4);

                for i in 1 to 4 loop
                    Tx_v(i) := dataWord(std_logic_vector(to_unsigned(16#B000# + i, 16)));
                end loop;

                send(0, 5);
                expectWords(0, 0, x"0000", 8 us, "broadcast receive");

                for i in 1 to 4 loop
                    check_value(TbRt_v.getWord(3, '0', 2, i - 1), Tx_v(i)(15 downto 0), ERROR, "terminal 3");
                    check_value(TbRt_v.getWord(7, '0', 2, i - 1), Tx_v(i)(15 downto 0), ERROR, "terminal 7");
                    check_value(TbRt_v.getWord(9, '0', 2, i - 1), x"0000", ERROR, "terminal 9 without broadcast");
                end loop;

                modeStatus(0, 3, tbStatus(3, bcr => '1'), "BCR after the broadcast");
                modeStatus(0, 3, tbStatus(3, bcr => '1'), "mode code 2 keeps BCR");
                Tx_v(0) := cmdWord(3, '0', 2, 1);
                Tx_v(1) := dataWord(x"0001");
                send(0, 2);
                expectWords(0, 1, tbStatus(3), 8 us, "a valid command resets BCR");
                modeStatus(0, 9, tbStatus(9), "no BCR without broadcast");
                -- Broadcast mode codes: allowed (1) and not allowed (2) in broadcast
                Tx_v(0) := cmdWord(31, '1', 31, 1);
                send(0, 1);
                expectWords(0, 0, x"0000", 8 us, "broadcast mode code 1");
                modeStatus(0, 7, tbStatus(7, bcr => '1'), "BCR after mode code 1 in broadcast");
                Tx_v(0) := cmdWord(31, '1', 31, 2);
                send(0, 1);
                expectWords(0, 0, x"0000", 8 us, "broadcast mode code 2");
                modeStatus(0, 7, tbStatus(7, me => '1', bcr => '1'), "illegal broadcast: ME and BCR");

            elsif run("test_rt_to_rt") then
                logAligned("RT model: RT to RT transfers");
                TbRt_v.setPresent(4, true);
                TbRt_v.setPresent(12, true);
                TbRt_v.setRespTime(4, 6 us);
                TbRt_v.setRespTime(12, 10 us);

                for i in 0 to 31 loop
                    TbRt_v.setWord(12, '1', 5, i, std_logic_vector(to_unsigned(16#C000# + i, 16)));
                end loop;

                Tx_v(0) := cmdWord(4, '0', 2, 5);
                Tx_v(1) := cmdWord(12, '1', 5, 5);
                send(0, 2);
                expectWords(0, 7, tbStatus(12), 10 us, "RT to RT, transmitting terminal");
                expectData(0, 5, x"C000", "RT to RT data");
                Ref2_v  := sent(0, 5).TRef;
                check_value(sent(0, 6).Data, tbStatus(4), ERROR, "status word of the receiving terminal");
                check_value(sent(0, 6).TMidSync - Ref2_v, 6 us, ERROR, "response time of the receiving terminal");

                for i in 1 to 5 loop
                    check_value(TbRt_v.getWord(4, '0', 2, i - 1), std_logic_vector(to_unsigned(16#C000# + i - 1, 16)),
                                ERROR, "data of the receiving terminal");
                end loop;

                M_v := TbRt_v.msgGet(TbRt_v.msgCount - 1);
                check_value(M_v.RtToRt and M_v.Resp and M_v.Resp2 and M_v.Err = TbRtErrNone, ERROR, "message log");

                -- First data word 55 us after the receive command: in time; 60 us: time-out of the receiver
                for t in 0 to 1 loop
                    setFault(12, TbRtRespTime, ftime => 15 us + t * 5 us);
                    send(0, 2);
                    expectWords(0, 6 + 1 - t, tbStatus(12), 15 us + t * 5 us, "RT to RT time-out " & to_string(t));
                    if t = 1 then
                        check_value(TbRt_v.msgGet(TbRt_v.msgCount - 1).Err = TbRtErrRtToRt, ERROR, "time-out logged");
                    end if;
                end loop;

                modeStatus(0, 4, tbStatus(4, me => '1'), "receiving terminal: message error after the time-out");
                -- Transmitting terminal absent: no status word of the receiving terminal
                TbRt_v.setPresent(12, false);
                Tx_v(0) := cmdWord(4, '0', 2, 5);
                Tx_v(1) := cmdWord(12, '1', 5, 5);
                send(0, 2);
                expectWords(0, 0, x"0000", 8 us, "transmitting terminal absent");
                TbRt_v.setPresent(12, true);
                -- One data word too few from the transmitting terminal
                setFault(12, TbRtCountLow);
                send(0, 2);
                expectWords(0, 5, tbStatus(12), 10 us, "transmitting terminal one word short");
                -- Broadcast RT to RT: the transmitting terminal answers, the receivers take the data
                Tx_v(0) := cmdWord(31, '0', 2, 3);
                Tx_v(1) := cmdWord(12, '1', 5, 3);
                send(0, 2);
                expectWords(0, 4, tbStatus(12), 10 us, "broadcast RT to RT");
                modeStatus(0, 4, tbStatus(4, bcr => '1'), "receiver of the broadcast RT to RT");

            elsif run("test_faults") then
                logAligned("RT model: faults of the response");
                TbRt_v.setPresent(5, true);

                for i in 0 to 31 loop
                    TbRt_v.setWord(5, '1', 7, i, std_logic_vector(to_unsigned(16#7000# + i, 16)));
                end loop;

                setFault(5, TbRtNoResp);
                transmit3(5);
                expectWords(0, 0, x"0000", 8 us, "no response");
                transmit3(5);
                expectWords(0, 4, tbStatus(5), 8 us, "fault used once");
                setFault(5, TbRtNoResp, count => 0);
                transmit3(5);
                expectWords(0, 0, x"0000", 8 us, "persistent fault 1");
                transmit3(5);
                expectWords(0, 0, x"0000", 8 us, "persistent fault 2");
                TbRt_v.setFault(5, TbRtNoFault_c);
                setFault(5, TbRtRespTime, ftime => 2.5 us);
                transmit3(5);
                expectWords(0, 4, tbStatus(5), 2.5 us, "response time 2.5 us");
                setFault(5, TbRtRespTime, ftime => 40 us);
                transmit3(5);
                expectWords(0, 4, tbStatus(5), 40 us, "response time 40 us");
                setFault(5, TbRtAddress, arg => 9);
                transmit3(5);
                expectWords(0, 4, tbStatus(9), 8 us, "status word of address 9");
                setFault(5, TbRtWord, arg => 0, wf => TbFaultParity);
                transmit3(5);
                expectWords(0, 4, tbStatus(5), 8 us, "status word with even parity");
                check_value(decoded(0, 0).Err /= "000", ERROR, "codec: status word invalid");
                setFault(5, TbRtWord, arg => 2, wf => TbFaultMissMid, fbit => 5);
                transmit3(5);
                expectWords(0, 4, tbStatus(5), 8 us, "data word 2 without a mid-bit transition");
                check_value(decoded(0, 2).Err /= "000", ERROR, "codec: data word 2 invalid");
                setFault(5, TbRtSync, arg => 0);
                transmit3(5);
                wait for 80 us;
                check_value(sent(0, 0).Sync, '0', ERROR, "status word with the data sync");
                check_value(decoded(0, 0).Sync, '0', ERROR, "codec: data sync");
                setFault(5, TbRtSync, arg => 1);
                transmit3(5);
                expectWords(0, 4, tbStatus(5), 8 us, "data word 1 with the command sync");
                check_value(decoded(0, 1).Sync, '1', ERROR, "codec: command sync");
                setFault(5, TbRtCountLow);
                transmit3(5);
                expectWords(0, 3, tbStatus(5), 8 us, "one data word too few");
                setFault(5, TbRtCountHigh);
                transmit3(5);
                expectWords(0, 5, tbStatus(5), 8 us, "one data word too many");
                check_value(sent(0, 4).Data, x"A5A5", ERROR, "extra data word");
                setFault(5, TbRtGap, arg => 2, ftime => 2 us);
                transmit3(5);
                expectWords(0, 4, tbStatus(5), 8 us, "gap before data word 2");
                check_value(sent(0, 2).TStart - sent(0, 1).TStart, Word_c + 2 us, ERROR, "gap of 2 us");
                check_value(decoded(0, 2).Contig, '0', ERROR, "codec: data word 2 not contiguous");
                setFault(5, TbRtStatusOnly);
                transmit3(5);
                expectWords(0, 1, tbStatus(5), 8 us, "status word only");
                setFault(5, TbRtIllegal);
                transmit3(5);
                expectWords(0, 1, tbStatus(5, me => '1'), 8 us, "illegal command");

            elsif run("test_bc_errors") then
                logAligned("RT model: errors of the bus controller");
                TbRt_v.setPresent(5, true);
                -- Receive command for 4 data words with 3
                Tx_v(0) := cmdWord(5, '0', 3, 4);

                for i in 1 to 4 loop
                    Tx_v(i) := dataWord(std_logic_vector(to_unsigned(i, 16)));
                end loop;

                send(0, 4);
                expectWords(0, 0, x"0000", 8 us, "word count too low");
                check_value(TbRt_v.msgGet(TbRt_v.msgCount - 1).Err = TbRtErrCountLow, ERROR, "count low logged");
                modeStatus(0, 5, tbStatus(5, me => '1'), "message error bit after the error");
                -- Receive command for 2 data words with 3
                Tx_v(0) := cmdWord(5, '0', 3, 2);
                send(0, 4);
                expectWords(0, 0, x"0000", 8 us, "word count too high");
                check_value(TbRt_v.msgGet(TbRt_v.msgCount - 1).Err = TbRtErrCountHigh, ERROR, "count high logged");
                -- Transmit command followed by a data word
                Tx_v(0) := cmdWord(5, '1', 7, 2);
                send(0, 2);
                expectWords(0, 0, x"0000", 8 us, "transmit command with a data word");
                -- Mode code 17 followed by a word with the command sync
                Tx_v(0) := cmdWord(5, '0', 31, 17);
                Tx_v(1) := cmdWord(1, '0', 1, 1);
                send(0, 2);
                expectWords(0, 0, x"0000", 8 us, "data word with the command sync");
                check_value(TbRt_v.msgGet(TbRt_v.msgCount - 1).Err = TbRtErrSync, ERROR, "sync error logged");

            end if;
        end loop;

        o1553TestEnd(runner);
        wait;
    end process;

end architecture;
