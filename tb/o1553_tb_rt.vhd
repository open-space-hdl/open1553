---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Remote terminal model for the Open1553 testbenches. Per bus a process takes every transmission of the
-- core from the log of the bus model o1553_tb_bus (words decoded from the transmit outputs of the core),
-- interprets it as a message of a bus controller and answers for the terminals that the control object
-- TbRt_v (o1553_tb_rt_var_pkg) makes present: status word at the response time after the reference
-- crossing of the last word, data words contiguous after it, RT to RT transfers with both terminals,
-- broadcast, the mode codes of MIL-STD-1553B Table I, the status word reset of 4.3.3.5.4 and the faults
-- of TbRtFault_t. The words go to the transmit queues of the bus model with an absolute start time.
--
-- A transmission is complete when the bus model logs its end (Bus_TxInh '1'), half a bit time after the
-- reference crossing of its last word, so response times from 2.5 us are exact; a shorter one starts
-- when the model decides. Every message is logged in TbRt_v.
--
-- Documentation: hdl/o1553_bc/docs/verification_plan.md (sections 1 and 8)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_tb_bus_pkg.all;
    use work.o1553_tb_bus_var_pkg.all;
    use work.o1553_tb_rt_pkg.all;
    use work.o1553_tb_rt_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_tb_rt is
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_tb_rt is

    -- RT to RT time-out of the receiving terminal (MIL 30.9): first data word at most 57.0 us after the receive
    -- command, mid-sync crossing to reference crossing
    constant RtToRtTimeout_c : time := 57 us;

begin

    g_bus : for b in 0 to 1 generate

        p_rt : process is
            type LogArr_t is array (0 to 63) of TbLog_t;

            type WordArr_t is array (0 to 40) of TbWord_t;

            type TimeArr_t is array (0 to 40) of time;

            variable Rx_v       : LogArr_t;
            variable NRx_v      : natural := 0;
            variable RxIdx_v    : natural := 0;
            variable TxnIdx_v   : natural := 0;
            variable Txn_v      : TbTxn_t;
            variable E_v        : TbLog_t;
            variable Msg_v      : TbRtMsg_t;
            variable H_v        : time;
            -- Response built by buildResponse
            variable Resp_v     : WordArr_t;
            variable NResp_v    : natural;
            variable RespT_v    : TimeArr_t; -- start of each word
            variable RespOk_v   : boolean;   -- status word and data words without a fault that a receiver sees
            variable RespAddr_v : boolean;   -- address field of the status word unchanged

            function fieldAddr (w : std_logic_vector(15 downto 0)) return natural is
            begin
                return to_integer(unsigned(w(15 downto 11)));
            end function;

            function fieldSa (w : std_logic_vector(15 downto 0)) return natural is
            begin
                return to_integer(unsigned(w(9 downto 5)));
            end function;

            -- Word count or mode code field; for the word count 0 means 32
            function fieldWc (w : std_logic_vector(15 downto 0)) return natural is
            begin
                if unsigned(w(4 downto 0)) = 0 then
                    return 32;
                end if;
                return to_integer(unsigned(w(4 downto 0)));
            end function;

            function fieldMc (w : std_logic_vector(15 downto 0)) return natural is
            begin
                return to_integer(unsigned(w(4 downto 0)));
            end function;

            function isMode (w : std_logic_vector(15 downto 0)) return boolean is
            begin
                return fieldSa(w) = 0 or fieldSa(w) = 31;
            end function;

            -- Mode code defined by MIL Table I with this T/R bit
            function modeLegal (
                mc : natural;
                tr : std_logic) return boolean is
            begin
                if tr = '1' then
                    return mc <= 8 or mc = 16 or mc = 18 or mc = 19;
                end if;
                return mc = 17 or mc = 20 or mc = 21;
            end function;

            -- Mode code allowed in broadcast by MIL Table I (with its T/R bit)
            function modeBroadcast (
                mc : natural;
                tr : std_logic) return boolean is
            begin
                if tr = '1' then
                    return mc = 1 or (mc >= 3 and mc <= 8);
                end if;
                return mc = 17 or mc = 20 or mc = 21;
            end function;

            -- Status word of terminal rt from its state and conditions
            impure function statusWord (
                rt      : natural;
                illegal : boolean;
                dbca    : boolean) return TbRtWord_t is
                variable W_v : std_logic_vector(15 downto 0);
            begin
                W_v               := TbRt_v.getStatusBits(rt);
                W_v(15 downto 11) := std_logic_vector(to_unsigned(rt, 5));
                W_v(10)           := '1' when illegal else TbRt_v.getMe(rt);
                W_v(4)            := TbRt_v.getBcr(rt);
                W_v(1)            := '1' when dbca else '0';
                if TbRt_v.getTfInhibit(rt) then
                    W_v(0) := '0';
                end if;
                return W_v;
            end function;

            -- Execution of a mode code by terminal rt on bus b (data: the received data word)
            procedure execMode (
                rt   : natural;
                mc   : natural;
                data : std_logic_vector(15 downto 0)) is
            begin

                case mc is

                    when 4 =>
                        TbRt_v.setShutdown(rt, 1 - b, true);

                    when 5 =>
                        TbRt_v.setShutdown(rt, 1 - b, false);

                    when 6 =>
                        TbRt_v.setTfInhibit(rt, true);

                    when 7 =>
                        TbRt_v.setTfInhibit(rt, false);

                    when 20 | 21 =>
                        -- Data word 0 selects bus A, 1 bus B; the bus of the command and other values change nothing
                        if unsigned(data) <= 1 and to_integer(unsigned(data)) /= b then
                            TbRt_v.setShutdown(rt, to_integer(unsigned(data)), mc = 20);
                        end if;

                    when others =>
                        null;

                end case;

            end procedure;

            -- Words of the response of terminal rt to a command whose last word has the reference crossing
            -- lastRef: status word and nData data words (data(i) from getData), with the faults of rt applied
            procedure buildResponse (
                rt      : natural;
                status  : std_logic_vector(15 downto 0);
                lastRef : time;
                nData   : natural;
                sa      : natural;
                mc      : integer;
                modeW   : std_logic_vector(15 downto 0)) is
                variable F_v   : TbRtFaultCfg_t;
                variable T_v   : time;
                variable N_v   : natural;
                variable D_v   : std_logic_vector(15 downto 0);
                variable Src_v : std_logic;
            begin
                F_v        := TbRt_v.getFault(rt);
                NResp_v    := 0;
                RespOk_v   := true;
                RespAddr_v := true;
                if F_v.Kind = TbRtNoResp then
                    RespOk_v := false;
                    TbRt_v.useFault(rt);
                    return;
                end if;
                T_v := TbRt_v.getRespTime(rt);
                if F_v.Kind = TbRtRespTime then
                    T_v := F_v.FaultTime;
                end if;
                Resp_v(0)         := tbWord('1', status);
                Resp_v(0).StartAt := lastRef + T_v - 3 * H_v;
                if F_v.Kind = TbRtAddress then
                    Resp_v(0).Data(15 downto 11) := std_logic_vector(to_unsigned(F_v.Arg mod 32, 5));
                    RespAddr_v                   := false;
                end if;
                N_v := nData;
                if F_v.Kind = TbRtStatusOnly or F_v.Kind = TbRtIllegal then
                    N_v := 0;
                elsif F_v.Kind = TbRtCountLow and N_v > 0 then
                    N_v := N_v - 1;
                end if;
                -- Source of the data words: transmit buffer, wrap-around on subaddress 30, or the mode data word
                Src_v := '1';
                if sa = 30 and TbRt_v.getWrap(rt) then
                    Src_v := '0';
                end if;

                for i in 1 to N_v loop
                    if mc >= 0 then
                        D_v := modeW;
                    else
                        D_v := TbRt_v.getWord(rt, Src_v, sa, i - 1);
                    end if;
                    Resp_v(i) := tbWord('0', D_v);
                end loop;

                NResp_v := 1 + N_v;
                if F_v.Kind = TbRtCountHigh then
                    Resp_v(NResp_v) := tbWord('0', x"A5A5");
                    NResp_v         := NResp_v + 1;
                end if;
                if F_v.Kind = TbRtWord and F_v.Arg < NResp_v then
                    Resp_v(F_v.Arg).Fault     := F_v.WordFault;
                    Resp_v(F_v.Arg).FaultBit  := F_v.FaultBit;
                    Resp_v(F_v.Arg).FaultTime := F_v.FaultTime;
                    RespOk_v                  := false;
                elsif F_v.Kind = TbRtSync and F_v.Arg < NResp_v then
                    Resp_v(F_v.Arg).Sync := not Resp_v(F_v.Arg).Sync;
                    RespOk_v             := false;
                elsif F_v.Kind = TbRtGap and F_v.Arg >= 1 and F_v.Arg < NResp_v then
                    Resp_v(F_v.Arg).Gap := F_v.FaultTime;
                    RespOk_v            := false;
                end if;
                -- Planned start of every word (contiguous unless a gap)
                RespT_v(0) := Resp_v(0).StartAt;

                for i in 1 to NResp_v - 1 loop
                    RespT_v(i) := RespT_v(i - 1) + 40 * H_v + Resp_v(i).Gap;
                end loop;

                for i in 0 to NResp_v - 1 loop
                    TbBus_v.txPush(b, Resp_v(i));
                end loop;

                TbRt_v.useFault(rt);
            end procedure;

            -- Valid command for terminal rt: status word reset (MIL 4.3.3.5.4) except mode codes 2 and 18, last
            -- command word except mode code 18
            procedure validCommand (
                rt  : natural;
                cmd : std_logic_vector(15 downto 0)) is
                variable Keep_v : boolean;
            begin
                Keep_v := isMode(cmd) and cmd(10) = '1' and (fieldMc(cmd) = 2 or fieldMc(cmd) = 18);
                if not Keep_v then
                    TbRt_v.setMe(rt, '0');
                    TbRt_v.setBcr(rt, '0');
                end if;
                if not (isMode(cmd) and cmd(10) = '1' and fieldMc(cmd) = 18) then
                    TbRt_v.setLastCmd(rt, cmd);
                end if;
            end procedure;

            -- Terminal rt answers a message that is addressed to it (no RT to RT transfer)
            procedure respond (rt : natural) is
                variable Cmd_v     : std_logic_vector(15 downto 0);
                variable Tr_v      : std_logic;
                variable Mc_v      : integer;
                variable Illegal_v : boolean;
                variable Busy_v    : boolean;
                variable Data_v    : std_logic_vector(15 downto 0);
                variable Last_v    : std_logic_vector(15 downto 0);
                variable N_v       : natural;
                variable Dbca_v    : boolean;
                variable F_v       : TbRtFaultCfg_t;
                variable St_v      : TbRtWord_t;
            begin
                Cmd_v     := Rx_v(0).Data;
                Tr_v      := Cmd_v(10);
                Mc_v      := -1;
                F_v       := TbRt_v.getFault(rt);
                St_v      := TbRt_v.getStatusBits(rt);
                Illegal_v := F_v.Kind = TbRtIllegal;
                Busy_v    := St_v(3) = '1';
                Last_v    := TbRt_v.getLastCmd(rt);
                validCommand(rt, Cmd_v);
                Data_v    := x"0000";
                N_v       := 0;
                Dbca_v    := false;
                if isMode(Cmd_v) then
                    Mc_v      := fieldMc(Cmd_v);
                    Illegal_v := Illegal_v or not modeLegal(Mc_v, Tr_v);
                    if Tr_v = '0' and Mc_v >= 16 then
                        Msg_v.ModeData := Rx_v(1).Data;
                    end if;
                    if not Illegal_v then
                        if Tr_v = '1' and Mc_v >= 16 then
                            Data_v         := TbRt_v.getVector(rt) when Mc_v = 16 else
                                              Last_v when Mc_v = 18 else
                                              TbRt_v.getBitWord(rt);
                            Msg_v.ModeData := Data_v;
                            N_v            := 1;
                        end if;
                        Dbca_v := Mc_v = 0 and TbRt_v.getAcceptControl(rt);
                    end if;
                elsif Tr_v = '0' then
                    if not Illegal_v and not Busy_v then

                        for i in 1 to fieldWc(Cmd_v) loop
                            TbRt_v.setWord(rt, '0', fieldSa(Cmd_v), i - 1, Rx_v(i).Data);
                        end loop;

                    end if;
                elsif not Illegal_v and not Busy_v then
                    N_v := fieldWc(Cmd_v);
                end if;
                if Illegal_v then
                    TbRt_v.setMe(rt, '1');
                end if;
                buildResponse(rt, statusWord(rt, Illegal_v, Dbca_v), Rx_v(NRx_v - 1).TRef, N_v, fieldSa(Cmd_v),
                              Mc_v, Data_v);
                if NResp_v > 0 then
                    Msg_v.Resp     := true;
                    Msg_v.Status   := Resp_v(0).Data;
                    Msg_v.TMidSync := RespT_v(0) + 3 * H_v;
                end if;
                if isMode(Cmd_v) and not Illegal_v then
                    execMode(rt, Mc_v, Msg_v.ModeData);
                    if Mc_v = 8 then
                        TbRt_v.resetTerminal(rt);
                    end if;
                end if;
            end procedure;

            -- Broadcast message (address 31, no RT to RT transfer): every present terminal with broadcast receives
            procedure broadcast is
                variable Cmd_v : std_logic_vector(15 downto 0);
                variable Mc_v  : natural;
                variable Ok_v  : boolean;
                variable St_v  : TbRtWord_t;
            begin
                Cmd_v := Rx_v(0).Data;
                if isMode(Cmd_v) and Cmd_v(10) = '0' and fieldMc(Cmd_v) >= 16 and NRx_v >= 2 then
                    Msg_v.ModeData := Rx_v(1).Data;
                end if;

                for rt in 0 to 30 loop
                    if TbRt_v.isPresent(rt) and TbRt_v.getBroadcast(rt) and not TbRt_v.getShutdown(rt, b) then
                        if Msg_v.Err /= TbRtErrNone then
                            TbRt_v.setMe(rt, '1');
                        else
                            validCommand(rt, Cmd_v);
                            Ok_v := true;
                            St_v := TbRt_v.getStatusBits(rt);
                            if isMode(Cmd_v) then
                                Mc_v := fieldMc(Cmd_v);
                                Ok_v := modeBroadcast(Mc_v, Cmd_v(10));
                                if Ok_v then
                                    execMode(rt, Mc_v, Msg_v.ModeData);
                                    if Mc_v = 8 then
                                        TbRt_v.resetTerminal(rt);
                                    end if;
                                end if;
                            elsif Cmd_v(10) = '1' then
                                Ok_v := false;
                            elsif St_v(3) = '0' then

                                for i in 1 to fieldWc(Cmd_v) loop
                                    TbRt_v.setWord(rt, '0', fieldSa(Cmd_v), i - 1, Rx_v(i).Data);
                                end loop;

                            end if;
                            if not Ok_v then
                                TbRt_v.setMe(rt, '1');
                            end if;
                            TbRt_v.setBcr(rt, '1');
                        end if;
                    end if;
                end loop;

            end procedure;

            -- RT to RT transfer: the transmitting terminal answers its transmit command, the receiving terminal
            -- (or the broadcast receivers) take the data words and the receiving terminal sends its status word
            procedure rtToRt is
                variable Cmd1_v : std_logic_vector(15 downto 0);
                variable Cmd2_v : std_logic_vector(15 downto 0);
                variable A_v    : natural;
                variable B_v    : natural;
                variable Wc_v   : natural;
                variable Ok_v   : boolean;
                variable Last_v : time;
                variable Ill_v  : boolean;
                variable N_v    : natural;
                variable St_v   : TbRtWord_t;
            begin
                Cmd1_v       := Rx_v(0).Data;
                Cmd2_v       := Rx_v(1).Data;
                Msg_v.RtToRt := true;
                Msg_v.Cmd2   := Cmd2_v;
                A_v          := fieldAddr(Cmd1_v);
                B_v          := fieldAddr(Cmd2_v);
                Wc_v         := fieldWc(Cmd1_v);
                if not Rx_v(1).Valid then
                    Msg_v.Err := TbRtErrInvalid;
                elsif NRx_v > 2 then
                    Msg_v.Err := TbRtErrCountHigh;
                elsif Cmd2_v(10) /= '1' or isMode(Cmd2_v) or B_v = 31 or B_v = A_v then
                    Msg_v.Err := TbRtErrRtToRt;
                end if;
                if Msg_v.Err /= TbRtErrNone then
                    if A_v <= 30 and TbRt_v.isPresent(A_v) then
                        TbRt_v.setMe(A_v, '1');
                    end if;
                    return;
                end if;
                -- Transmitting terminal: a transmit command, whatever precedes it (MIL 30.8)
                NResp_v := 0;
                if TbRt_v.isPresent(B_v) and not TbRt_v.getShutdown(B_v, b) then
                    Ill_v := TbRt_v.getFault(B_v).Kind = TbRtIllegal;
                    St_v  := TbRt_v.getStatusBits(B_v);
                    validCommand(B_v, Cmd2_v);
                    if Ill_v then
                        TbRt_v.setMe(B_v, '1');
                    end if;
                    N_v := 0 when Ill_v or St_v(3) = '1' else fieldWc(Cmd2_v);
                    buildResponse(B_v, statusWord(B_v, Ill_v, false), Rx_v(1).TRef, N_v, fieldSa(Cmd2_v), -1,
                                  x"0000");
                    if NResp_v > 0 then
                        Msg_v.Resp     := true;
                        Msg_v.Status   := Resp_v(0).Data;
                        Msg_v.TMidSync := RespT_v(0) + 3 * H_v;
                    end if;
                end if;
                -- What the receivers see: a valid status word of B with its address and Wc_v data words, the first
                -- within the RT to RT time-out
                Ok_v := NResp_v = 1 + Wc_v and RespOk_v and RespAddr_v and Wc_v > 0;
                if Ok_v then
                    Ok_v := RespT_v(1) + 3 * H_v - Rx_v(0).TRef <= RtToRtTimeout_c;
                end if;
                if not Ok_v then
                    Msg_v.Err := TbRtErrRtToRt;
                end if;
                Last_v := 0 ns;
                if NResp_v > 0 then
                    Last_v := RespT_v(NResp_v - 1) + 39 * H_v;
                end if;

                for rt in 0 to 30 loop
                    if TbRt_v.isPresent(rt) and rt /= B_v and not TbRt_v.getShutdown(rt, b) and
                       (rt = A_v or (A_v = 31 and TbRt_v.getBroadcast(rt))) then
                        validCommand(rt, Cmd1_v);
                        St_v := TbRt_v.getStatusBits(rt);
                        if Ok_v and St_v(3) = '0' then

                            for i in 1 to Wc_v loop
                                TbRt_v.setWord(rt, '0', fieldSa(Cmd1_v), i - 1, Resp_v(i).Data);
                            end loop;

                        end if;
                        if not Ok_v then
                            TbRt_v.setMe(rt, '1');
                        end if;
                        if A_v = 31 then
                            TbRt_v.setBcr(rt, '1');
                        elsif Ok_v then
                            Ill_v := TbRt_v.getFault(rt).Kind = TbRtIllegal;
                            if Ill_v then
                                TbRt_v.setMe(rt, '1');
                            end if;
                            buildResponse(rt, statusWord(rt, Ill_v, false), Last_v, 0, fieldSa(Cmd1_v), -1, x"0000");
                            if NResp_v > 0 then
                                Msg_v.Resp2     := true;
                                Msg_v.Status2   := Resp_v(0).Data;
                                Msg_v.TMidSync2 := RespT_v(0) + 3 * H_v;
                            end if;
                        end if;
                    end if;
                end loop;

            end procedure;

            -- One complete transmission of the core
            procedure serve is
                variable Cmd_v : std_logic_vector(15 downto 0);
                variable Exp_v : natural;
                variable Rt_v  : natural;
            begin
                H_v            := TbBus_v.getHalfBit(b);
                Msg_v          := TbRtMsgInit_c;
                Msg_v.BusIdx   := b;
                Msg_v.Words    := NRx_v;
                Msg_v.TCmdRef  := Rx_v(0).TRef;
                Msg_v.TLastRef := Rx_v(NRx_v - 1).TRef;
                Cmd_v          := Rx_v(0).Data;
                Msg_v.Cmd1     := Cmd_v;
                if not Rx_v(0).Valid then
                    Msg_v.Err := TbRtErrInvalid;
                elsif Rx_v(0).Sync /= '1' then
                    Msg_v.Err := TbRtErrSync;
                elsif not isMode(Cmd_v) and Cmd_v(10) = '0' and NRx_v >= 2 and Rx_v(1).Sync = '1' then
                    rtToRt;
                else
                    -- Words of the format
                    if isMode(Cmd_v) then
                        Exp_v := 2 when Cmd_v(10) = '0' and fieldMc(Cmd_v) >= 16 else 1;
                    else
                        Exp_v := 1 + fieldWc(Cmd_v) when Cmd_v(10) = '0' else 1;
                    end if;

                    for i in 1 to NRx_v - 1 loop
                        if Msg_v.Err = TbRtErrNone and not Rx_v(i).Valid then
                            Msg_v.Err := TbRtErrInvalid;
                        elsif Msg_v.Err = TbRtErrNone and Rx_v(i).Sync = '1' then
                            Msg_v.Err := TbRtErrSync;
                        end if;
                    end loop;

                    if Msg_v.Err = TbRtErrNone and NRx_v < Exp_v then
                        Msg_v.Err := TbRtErrCountLow;
                    elsif Msg_v.Err = TbRtErrNone and NRx_v > Exp_v then
                        Msg_v.Err := TbRtErrCountHigh;
                    end if;
                    Rt_v := fieldAddr(Cmd_v);
                    if Rt_v = 31 then
                        broadcast;
                    elsif TbRt_v.isPresent(Rt_v) and not TbRt_v.getShutdown(Rt_v, b) then
                        if Msg_v.Err /= TbRtErrNone then
                            -- Message error: no status word (MIL 4.4.3.6)
                            TbRt_v.setMe(Rt_v, '1');
                        else
                            respond(Rt_v);
                        end if;
                    end if;
                end if;
                TbRt_v.msgPush(Msg_v);
            end procedure;

        -- Comment for the style checker: subprograms above, statements below
        begin

            loop
                wait for 10 ns;
                -- Logs of the bus model cleared: start again
                if TbBus_v.rxCount(b) < RxIdx_v or TbBus_v.txnCount(b) < TxnIdx_v then
                    RxIdx_v  := 0;
                    TxnIdx_v := 0;
                    NRx_v    := 0;
                end if;

                while TbBus_v.rxCount(b) > RxIdx_v loop
                    E_v     := TbBus_v.rxGet(b, RxIdx_v);
                    RxIdx_v := RxIdx_v + 1;
                    if E_v.Index = 0 then
                        NRx_v := 0;
                    end if;
                    if NRx_v <= Rx_v'high then
                        Rx_v(NRx_v) := E_v;
                        NRx_v       := NRx_v + 1;
                    end if;
                end loop;

                while TbBus_v.txnCount(b) > TxnIdx_v loop
                    Txn_v    := TbBus_v.txnGet(b, TxnIdx_v);
                    TxnIdx_v := TxnIdx_v + 1;
                    if Txn_v.Words > 0 and NRx_v > 0 then
                        serve;
                    end if;
                    NRx_v := 0;
                end loop;

            end loop;

        end process;

    end generate;

end architecture;
