---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Testbench of o1553_bc: test cases TC-BC-01 to TC-BC-24 of the verification plan. The sequence writes the
-- bus profile into the memory model (the host role), drives the configuration and the commands, and checks
-- the messages at the bus (bus model and remote terminal model), the results in the memory and the outputs.
-- Expected words, times and results come from the stimulus, the specification and the memory formats.
--
-- Documentation: hdl/o1553_bc/docs/verification_plan.md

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
    use work.o1553_codec_pkg.all;
    use work.o1553_tb_pkg.all;
    use work.o1553_tb_bus_pkg.all;
    use work.o1553_tb_bus_var_pkg.all;
    use work.o1553_tb_msg_pkg.all;
    use work.o1553_tb_rt_pkg.all;
    use work.o1553_tb_rt_var_pkg.all;
    use work.o1553_bc_tb_pkg.all;
    use work.o1553_bc_tb_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_bc_tb is
    generic (
        runner_cfg         : string;
        ClkFreqHz_g        : positive := 100_000_000;
        SyncStages_g       : positive := 2;
        MemLatency_g       : positive := 3;
        AllowOpenProfile_g : boolean  := false
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_bc_tb is

    constant Period_c      : time     := 1 sec / ClkFreqHz_g;
    constant Pre_c         : positive := ClkFreqHz_g / 1_000_000;
    constant H_c           : positive := Pre_c / 2;
    constant Word_c        : time     := 20 us;
    -- Cycles from the tick (the clock edge after which Bc_TimeTick or Cmd_BcTick is '1') to Bc_FrameSync of frame 0
    -- with Cfg_BcTsDelay = 0 and a complete latch walk (architecture section 5.3)
    constant TickLatPort_c : natural := SyncStages_g + 5;
    constant TickLatCmd_c  : natural := 4;

    -- Bus profile in the memory model
    constant FrameTab_c : natural := 16#0200#;
    constant StTab_c    : natural := 16#0300#;
    constant List_c     : natural := 16#0400#; -- list of frame index f at List_c + 64 x f
    constant Desc0_c    : natural := 256;      -- descriptor d at word d x 16
    constant Buf0_c     : natural := 16#1800#; -- buffers of descriptor d at Buf0_c + 64 x (d - Desc0_c)

    -- Command words of the synchronization messages
    constant CmdFs_c  : std_logic_vector(15 downto 0) := x"FBF1";
    constant CmdTsm_c : std_logic_vector(15 downto 0) := x"FFE1";

begin

    test_runner_watchdog(runner, 200 ms);

    i_th : entity work.o1553_bc_th
        generic map (
            ClkFreqHz_g        => ClkFreqHz_g,
            SyncStages_g       => SyncStages_g,
            MemLatency_g       => MemLatency_g,
            AllowOpenProfile_g => AllowOpenProfile_g
        );

    p_seq : process is
        variable L_v    : TbLog_t;
        variable E_v    : TbEv_t;
        variable N0_v   : integer;
        variable K_v    : integer;
        variable T_v    : time;
        variable T2_v   : time;
        variable W_v    : std_logic_vector(15 downto 0);
        variable Rd1_v  : std_logic_vector(15 downto 0);
        variable Rd2_v  : std_logic_vector(15 downto 0);
        variable Ok_v   : boolean;
        variable F_v    : TbRtFaultCfg_t;
        variable K2_v   : natural;
        variable I_v    : integer;
        variable Tmax_v : time;

        -- UVVM warns when the time stamp of a log message has more decimals than it prints: log on whole
        -- microseconds
        procedure logAligned (msg : string) is
        begin
            wait for 1 us - (now mod 1 us);
            log(ID_LOG_HDR, msg);
        end procedure;

        procedure pulse (signal s : out std_logic) is
        begin
            wait until rising_edge(TbClk);
            s <= '1';
            wait until rising_edge(TbClk);
            s <= '0';
        end procedure;

        function bufOf (d : natural) return natural is
        begin
            return Buf0_c + 64 * (d - Desc0_c);
        end function;

        -- Words of one data buffer of a message (architecture section 4.4)
        function bufWords (
            cw1  : std_logic_vector(15 downto 0);
            cw2  : std_logic_vector(15 downto 0);
            rtrt : boolean) return natural is
            variable Sa_v : natural;
            variable Wc_v : natural;
        begin
            Sa_v := to_integer(unsigned(cw1(9 downto 5)));
            Wc_v := to_integer(unsigned(cw1(4 downto 0)));
            if rtrt then
                Wc_v := to_integer(unsigned(cw2(4 downto 0)));
            elsif Sa_v = 0 or Sa_v = 31 then
                return 1;
            end if;
            if Wc_v = 0 then
                return 32;
            end if;
            return Wc_v;
        end function;

        -- Descriptor d: host words 0 to 3, BC words 8 to 15 at 0, buffers of the BC for a message that receives
        -- data words (MIL 4.3.3.6)
        procedure descSet (
            d    : natural;
            ctrl : std_logic_vector(15 downto 0);
            cw1  : std_logic_vector(15 downto 0);
            cw2  : std_logic_vector(15 downto 0) := x"0000") is
            variable N_v  : natural;
            variable Rx_v : boolean;
            variable Sa_v : natural;
            variable Mc_v : natural;
        begin
            N_v  := bufWords(cw1, cw2, ctrl(2) = '1');
            Sa_v := to_integer(unsigned(cw1(9 downto 5)));
            Mc_v := to_integer(unsigned(cw1(4 downto 0)));
            if ctrl(2) = '1' then
                Rx_v := true;
            elsif Sa_v = 0 or Sa_v = 31 then
                Rx_v := cw1(10) = '1' and Mc_v >= 16;
            else
                Rx_v := cw1(10) = '1';
            end if;
            TbMem_v.hostWrite(d * 16 + 0, ctrl);
            TbMem_v.hostWrite(d * 16 + 1, cw1);
            TbMem_v.hostWrite(d * 16 + 2, cw2);
            TbMem_v.hostWrite(d * 16 + 3, std_logic_vector(to_unsigned(bufOf(d), 16)));

            for w in 4 to 7 loop
                TbMem_v.hostWrite(d * 16 + w, x"0000");
            end loop;

            -- The result word starts with code 15, which the BC never writes: a result shows that the BC wrote it
            TbMem_v.bcInit(d * 16 + 8, ResInit_c);

            for w in 9 to 15 loop
                TbMem_v.bcInit(d * 16 + w, x"0000");
            end loop;

            if Rx_v then

                for i in 0 to 2 * N_v - 1 loop
                    TbMem_v.bcInit(bufOf(d) + i, x"DEAD");
                end loop;

            end if;
            TbMem_v.regDesc(d, bufOf(d), N_v, Rx_v);
        end procedure;

        -- Transmit buffer b of descriptor d: n words base + k
        procedure bufSet (
            d    : natural;
            b    : natural;
            n    : natural;
            base : natural) is
        begin

            for k in 0 to n - 1 loop
                TbMem_v.hostWrite(bufOf(d) + b * n + k, std_logic_vector(to_unsigned((base + k) mod 65536, 16)));
            end loop;

        end procedure;

        -- Slot i of the list of frame index f
        procedure slotSet (
            f     : natural;
            i     : natural;
            d     : natural;
            last  : boolean;
            timed : boolean := false;
            t     : natural := 0) is
            variable W0_v : std_logic_vector(15 downto 0);
        begin
            W0_v              := (others => '0');
            W0_v(8 downto 0)  := std_logic_vector(to_unsigned(d, 9));
            W0_v(12 downto 9) := std_logic_vector(to_unsigned(t / 65536, 4));
            W0_v(14)          := '1' when timed else '0';
            W0_v(15)          := '1' when last else '0';
            TbMem_v.hostWrite(List_c + 64 * f + 2 * i, W0_v);
            TbMem_v.hostWrite(List_c + 64 * f + 2 * i + 1, std_logic_vector(to_unsigned(t mod 65536, 16)));
        end procedure;

        -- Frame table entry of frame index f: the list of the frame, or no messages
        procedure frameSet (
            f     : natural;
            valid : boolean := true) is
        begin
            if valid then
                TbMem_v.hostWrite(FrameTab_c + f, '1' & "00" & std_logic_vector(to_unsigned(List_c + 64 * f, 13)));
            else
                TbMem_v.hostWrite(FrameTab_c + f, x"0000");
            end if;
        end procedure;

        -- Bus B for descriptor d: bits 1 to 0 of its control word "01" (BC-MF-08)
        procedure toSecondBus (d : natural) is
            variable W_v : std_logic_vector(15 downto 0);
        begin
            W_v := TbMem_v.hostRead(d * 16);
            TbMem_v.hostWrite(d * 16, W_v(15 downto 2) & "01");
        end procedure;

        -- Words on bus A other than those of the frame synchronization messages
        impure function busAWords return natural is
            variable N_v : natural := 0;
            variable I_v : natural := 0;
        begin

            while I_v < TbBus_v.rxCount(0) loop
                if TbBus_v.rxGet(0, I_v).Sync = '1' and TbBus_v.rxGet(0, I_v).Data = CmdFs_c then
                    I_v := I_v + 2;
                else
                    N_v := N_v + 1;
                    I_v := I_v + 1;
                end if;
            end loop;

            return N_v;
        end function;

        -- Empty profile of n frames, status table of the BC
        procedure profileInit (n : natural) is
        begin
            TbMem_v.clear(17);

            for f in 0 to n - 1 loop
                frameSet(f, false);
            end loop;

            for i in 0 to 31 loop
                TbMem_v.bcInit(StTab_c + i, x"0000");
            end loop;

        end procedure;

        -- Starts the BC with the configuration signals as they are, a time-out of 18.0 us and the gap in us
        procedure startBc (gapUs : positive := 4) is
        begin
            TbCfgTimeout <= std_logic_vector(to_unsigned(18 * Pre_c, 16));
            TbCfgGap     <= std_logic_vector(to_unsigned(gapUs * Pre_c, 16));
            wait until rising_edge(TbClk);
            pulse(TbCmdStart);
            wait until rising_edge(TbClk);
            check_value(TbStatActive, '1', ERROR, "BC active after the start command");
        end procedure;

        -- Waits for n further frame starts
        procedure waitFrames (n : natural) is
            variable N_v : natural;
            variable T_v : time;
        begin
            N_v := TbEv_v.count(TbEvFrame);
            T_v := now;

            while TbEv_v.count(TbEvFrame) < N_v + n and now - T_v < 20 ms + n * 6 ms loop
                wait for 10 us;
            end loop;

            check_value(TbEv_v.count(TbEvFrame) >= N_v + n, ERROR, "frame starts");
            -- The synchronization message of the frame (two words) is complete in the log of the bus model
            wait for 50 us;
        end procedure;

        -- Result word of descriptor d
        impure function result (d : natural) return std_logic_vector is
        begin
            return TbMem_v.hostRead(d * 16 + 8);
        end function;

        -- Last message of the RT model
        impure function lastMsg return TbRtMsg_t is
        begin
            return TbRt_v.msgGet(TbRt_v.msgCount - 1);
        end function;

        -- Index in the log of the words of the core on bus b of the n-th (from 0) word with data w, or -1
        impure function findTx (
            b : natural;
            w : std_logic_vector(15 downto 0);
            n : natural) return integer is
            variable K_v : natural := 0;
        begin

            for i in 0 to TbBus_v.rxCount(b) - 1 loop
                if TbBus_v.rxGet(b, i).Data = w and TbBus_v.rxGet(b, i).Sync = '1' then
                    if K_v = n then
                        return i;
                    end if;
                    K_v := K_v + 1;
                end if;
            end loop;

            return -1;
        end function;

        -- Word k after occurrence n of command word w of the core on bus b; an error when it is not in the log
        impure function rxWord (
            b : natural;
            w : std_logic_vector(15 downto 0);
            n : natural;
            k : natural := 0) return TbLog_t is
            variable K_v : integer;
        begin
            K_v := findTx(b, w, n);
            check_value(K_v >= 0 and K_v + k < TbBus_v.rxCount(b), ERROR,
                        "word " & to_string(k) & " after command word " & to_hstring(w) & " number " & to_string(n));
            if K_v < 0 or K_v + k >= TbBus_v.rxCount(b) then
                return TbLogInit_c;
            end if;
            return TbBus_v.rxGet(b, K_v + k);
        end function;

        -- Log index of word number n (from 0) with command word w of the core on bus b after log index k0, or -1
        impure function findAfter (
            b  : natural;
            w  : std_logic_vector(15 downto 0);
            k0 : natural;
            n  : natural) return integer is
            variable K_v : natural := 0;
        begin

            for i in k0 + 1 to TbBus_v.rxCount(b) - 1 loop
                if TbBus_v.rxGet(b, i).Data = w and TbBus_v.rxGet(b, i).Sync = '1' then
                    if K_v = n then
                        return i;
                    end if;
                    K_v := K_v + 1;
                end if;
            end loop;

            return -1;
        end function;

        -- Data word of the last mode command with command word 1 cw that the RT model received or sent
        impure function rtModeData (cw : std_logic_vector(15 downto 0)) return std_logic_vector is
            variable D_v : std_logic_vector(15 downto 0) := x"DEAD";
            variable M_v : TbRtMsg_t;
        begin

            for i in 0 to TbRt_v.msgCount - 1 loop
                M_v := TbRt_v.msgGet(i);
                if M_v.Cmd1 = cw then
                    D_v := M_v.ModeData;
                end if;
            end loop;

            return D_v;
        end function;

        -- Messages of the RT model with command word 1 cw whose command came between t0 and t1
        impure function msgsOf (
            cw : std_logic_vector(15 downto 0);
            t0 : time;
            t1 : time) return natural is
            variable N_v : natural := 0;
            variable M_v : TbRtMsg_t;
        begin

            for i in 0 to TbRt_v.msgCount - 1 loop
                M_v := TbRt_v.msgGet(i);
                if M_v.Cmd1 = cw and M_v.TCmdRef >= t0 and M_v.TCmdRef < t1 then
                    N_v := N_v + 1;
                end if;
            end loop;

            return N_v;
        end function;

        -- Start time of frame start k (from 0) of the BC
        impure function frameStart (k : natural) return time is
        begin
            return TbEv_v.get(TbEvFrameSync, k).T;
        end function;

        -- Runs the profile for n frames and stops after the messages of the last one
        procedure runFrames (
            n     : natural;
            gapUs : positive := 4) is
        begin
            TbEv_v.clear;
            startBc(gapUs);
            waitFrames(n);
            wait for 1500 us;
            pulse(TbCmdStop);
            wait for 1 ms;
            check_value(TbStatActive, '0', ERROR, "BC stopped");
        end procedure;

        -- Checks result word fields
        procedure checkResult (
            d     : natural;
            code  : natural;
            words : natural;
            msg   : string) is
            variable R_v : std_logic_vector(15 downto 0);
            variable S_v : std_logic_vector(15 downto 0);
            variable C_v : std_logic_vector(15 downto 0);
        begin
            R_v := result(d);
            if to_integer(unsigned(R_v(3 downto 0))) /= code or to_integer(unsigned(R_v(12 downto 7))) /= words then
                S_v := TbMem_v.hostRead(d * 16 + 9);
                C_v := TbMem_v.hostRead(d * 16 + 11);
                log(ID_SEQUENCER, msg & ": result word 0x" & to_hstring(R_v) & ", status 0x" & to_hstring(S_v) &
                                  ", count " & to_hstring(C_v));
            end if;
            check_value(to_integer(unsigned(R_v(3 downto 0))), code, ERROR, msg & ": result code");
            check_value(to_integer(unsigned(R_v(12 downto 7))), words, ERROR, msg & ": data words transferred");
        end procedure;

        -- Memory accesses of the BC for dur after a walk was replaced, each checked in the cycle after it is taken:
        -- from the read of the frame table entry of index f on, the BC accesses no word of descriptor d and no slot
        -- of the list of index g (the walk that was replaced)
        procedure watchReplaced (
            f   : natural;
            g   : natural;
            d   : natural;
            dur : time;
            msg : string) is
            variable Rd_v : natural;
            variable Wr_v : natural;
            variable Te_v : time;
            variable T_v  : time;
            variable A_v  : natural;
        begin
            Rd_v := TbMem_v.rdCount;
            Wr_v := TbMem_v.wrCount;
            Te_v := time'high;
            T_v  := now;

            while now - T_v < dur loop
                wait until rising_edge(TbClk);

                while Rd_v < TbMem_v.rdCount loop
                    A_v := TbMem_v.rdAddr(Rd_v);
                    if TbMem_v.rdTime(Rd_v) > Te_v then
                        check_value(A_v / 16 /= d and (A_v < List_c + 64 * g or A_v >= List_c + 64 * g + 512), ERROR,
                                    msg & ": no read of the replaced walk, 0x" & to_hstring(to_unsigned(A_v, 16)));
                    elsif A_v = FrameTab_c + f and Te_v = time'high then
                        Te_v := TbMem_v.rdTime(Rd_v);
                    end if;
                    Rd_v := Rd_v + 1;
                end loop;

                while Wr_v < TbMem_v.wrCount loop
                    A_v := TbMem_v.wrAddr(Wr_v);
                    if TbMem_v.wrTime(Wr_v) > Te_v then
                        check_value(A_v / 16 /= d, ERROR,
                                    msg & ": no write of the replaced walk, 0x" & to_hstring(to_unsigned(A_v, 16)));
                    end if;
                    Wr_v := Wr_v + 1;
                end loop;

            end loop;

            check_value(Te_v /= time'high, ERROR, msg & ": frame table entry read");
        end procedure;

        -- Frame guard (TC-BC-17): message of format k in frame f, its worst-case end 1 us or more before (side 0)
        -- or after (side 1) the latch window at 1900 us. Worst case from the presentation (architecture section
        -- 6.5): 20 us per word of the BC, the time-out and 18.5 us per status word, 20 us per data word of an RT and
        -- the gap; the latency of the encoder and the frame start are a few cycles. A timed slot is presented at its
        -- start time after the frame start.
        procedure guardSlot (
            f    : natural;
            k    : natural;
            side : natural;
            tUs  : natural;
            gUs  : natural) is
            variable Wbc_v : natural;
            variable R_v   : natural;
            variable Wrt_v : natural;
            variable Ns_v  : integer;
            variable S_v   : integer;
        begin

            case k is

                when 0 =>
                    -- BC to RT, 32 data words
                    descSet(256 + f, x"0000", tbCmd(5, '0', 1, 0));
                    bufSet(256 + f, 0, 32, 16#6000# + 64 * f);
                    Wbc_v := 33;
                    R_v   := 1;
                    Wrt_v := 0;

                when 1 =>
                    -- RT to BC, 32 data words
                    descSet(256 + f, x"0000", tbCmd(5, '1', 3, 0));
                    Wbc_v := 1;
                    R_v   := 1;
                    Wrt_v := 32;

                when 2 =>
                    -- RT to RT, 32 data words
                    descSet(256 + f, x"0004", tbCmd(6, '0', 2, 0), tbCmd(5, '1', 5, 0));
                    Wbc_v := 2;
                    R_v   := 2;
                    Wrt_v := 32;

                when 3 =>
                    -- Mode code without a data word (transmit status word)
                    descSet(256 + f, x"0000", tbCmd(5, '1', 31, 2));
                    Wbc_v := 1;
                    R_v   := 1;
                    Wrt_v := 0;

                when 4 =>
                    -- Mode code with a data word of the RT (transmit last command)
                    descSet(256 + f, x"0000", tbCmd(5, '1', 31, 18));
                    Wbc_v := 1;
                    R_v   := 1;
                    Wrt_v := 1;

                when 5 =>
                    -- Mode code with a data word of the BC (synchronize with data word)
                    descSet(256 + f, x"0000", tbCmd(5, '0', 31, 17), x"0005");
                    Wbc_v := 2;
                    R_v   := 1;
                    Wrt_v := 0;

                when 6 =>
                    -- Broadcast mode code (synchronize)
                    descSet(256 + f, x"0000", tbCmd(31, '1', 31, 1));
                    Wbc_v := 1;
                    R_v   := 0;
                    Wrt_v := 0;

                when others =>
                    -- Broadcast BC to RT: the time message to subaddress 29 (ECSS profile)
                    descSet(256 + f, x"0000", tbCmd(31, '0', 29, 3));
                    bufSet(256 + f, 0, 3, 16#0000#);
                    Wbc_v := 4;
                    R_v   := 0;
                    Wrt_v := 0;

            end case;

            Ns_v := 20_000 * Wbc_v + R_v * (1000 * tUs + 18_500) + 20_000 * Wrt_v + 1000 * gUs;
            if side = 0 then
                S_v := (1_900_000 - Ns_v - 1000) / 1000;
            else
                S_v := (1_900_000 - Ns_v + 1999) / 1000;
            end if;
            frameSet(f);
            slotSet(f, 0, 256 + f, true, true, S_v);
        end procedure;

        -- Data words in the result of a message of format k of guardSlot
        function guardWords (k : natural) return natural is
        begin
            if k <= 2 then
                return 32;
            elsif k = 4 then
                return 1;
            elsif k = 7 then
                return 3;
            else
                return 0;
            end if;
        end function;

        -- Publication of the receive descriptor d with n data words (BC-DX-02), from the write log of the memory model:
        -- the data words of an execution go into the buffer that is not published, then the result word publishes
        -- it, then the message count and the frame count follow; e executions, the buffers alternate
        procedure checkPublications (
            d : natural;
            n : natural;
            e : natural) is
            variable Pub_v  : natural := 0;
            variable Data_v : natural := 0;
            variable Exec_v : natural := 0;
            variable Next_v : natural := 0;
            variable A_v    : natural;
        begin

            for i in 0 to TbMem_v.wrCount - 1 loop
                A_v := TbMem_v.wrAddr(i);
                if A_v >= bufOf(d) and A_v < bufOf(d) + 2 * n then
                    check_value((A_v - bufOf(d)) / n /= Pub_v, ERROR,
                                "descriptor " & to_string(d) & ": data into the buffer that is not published");
                    Data_v := Data_v + 1;
                elsif A_v = d * 16 + 8 then
                    check_value(Data_v, n, ERROR, "descriptor " & to_string(d) & ": every data word before the result");
                    Pub_v  := 1 - Pub_v;
                    check_value(TbMem_v.wrData(i)(6) = '1', Pub_v = 1, ERROR,
                                "descriptor " & to_string(d) & ": the result publishes the buffer just written");
                    Data_v := 0;
                    Exec_v := Exec_v + 1;
                    Next_v := 1;
                elsif A_v = d * 16 + 11 then
                    check_value(Next_v, 1, ERROR, "descriptor " & to_string(d) & ": message count after the result");
                    Next_v := 2;
                elsif A_v = d * 16 + 12 then
                    check_value(Next_v, 2, ERROR, "descriptor " & to_string(d) & ": frame count after the message count");
                    Next_v := 0;
                end if;
            end loop;

            check_value(Exec_v, e, ERROR, "descriptor " & to_string(d) & ": executions");
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        test_runner_setup(runner, runner_cfg);
        disable_log_msg(ALL_MESSAGES);
        enable_log_msg(ID_LOG_HDR);
        enable_log_msg(ID_SEQUENCER);
        TbRst <= '1';
        wait for 20 * Period_c;
        TbRst <= '0';
        wait for 2 us;

        while test_suite loop

            if run("test_reset_state") then
                logAligned("TC-BC-01 reset state, start conditions, configuration taken at the start");
                profileInit(4);
                -- Reset values of the state outputs; no word, no memory request, no frame start, no record
                check_value(TbStatActive, '0', ERROR, "inactive after the reset");
                check_value(TbStatState, "00", ERROR, "state inactive");
                check_value(TbStatFrameNum, x"00", ERROR, "frame number after the reset");
                check_value(TbStatFrameCount, x"0000", ERROR, "frame count after the reset");
                check_value(TbFrameSync, '0', ERROR, "no frame start pulse after the reset");
                check_value(TbFrameNum, x"00", ERROR, "Bc_FrameNum after the reset");
                check_value(TbMem_v.rdCount + TbMem_v.wrCount, 0, ERROR, "no memory request while inactive");
                check_value(TbEv_v.count(TbEvFrame) + TbEv_v.count(TbEvFrameSync) + TbEv_v.count(TbEvLogPush), 0,
                            ERROR, "no frame start and no record while inactive");
                -- Start refused: RT enabled, RT message in progress, memory not initialised (BC-RO-01)
                TbCfgRtEn     <= '1';
                pulse(TbCmdStart);
                wait for 2 * Period_c;
                check_value(TbStatActive, '0', ERROR, "refused with the RT enabled");
                TbCfgRtEn     <= '0';
                TbRtMsgActive <= '1';
                pulse(TbCmdStart);
                wait for 2 * Period_c;
                check_value(TbStatActive, '0', ERROR, "refused with an RT message in progress");
                TbRtMsgActive <= '0';
                TbMemInitDone <= '0';
                pulse(TbCmdStart);
                wait for 2 * Period_c;
                check_value(TbStatActive, '0', ERROR, "refused before the memory initialisation");
                TbMemInitDone <= '1';
                check_value(TbEv_v.count(TbEvStartRefused), 3, ERROR, "three start refused events");
                check_value(TbBus_v.rxCount(0) + TbBus_v.rxCount(1), 0, ERROR, "no word while inactive");
                -- Start: the frame time and the number of frames are taken at the start (BC-FR-09); changed while
                -- the BC is active, they have no effect until the next start
                TbCfgFrames    <= std_logic_vector(to_unsigned(2, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(2000, 20));
                TbCfgFrameRsvd <= x"5A";
                startBc;
                TbCfgFrameTime <= std_logic_vector(to_unsigned(5000, 20));
                TbCfgFrames    <= std_logic_vector(to_unsigned(3, 9));
                waitFrames(3);
                T_v            := rxWord(0, CmdFs_c, 1).TMidSync;
                T2_v           := rxWord(0, CmdFs_c, 2).TMidSync;
                check_value(T2_v - T_v, 2000 us, ERROR, "frame time taken at the start");
                check_value(rxWord(0, CmdFs_c, 2, 1).Data, x"5A00", ERROR, "number of frames taken at the start");
                check_value(TbStatState, "10", ERROR, "state running");
                -- Cfg_BcRtBus and Cfg_BcFrameRsvd act at once: the next frame synchronization message on bus B, with
                -- the new reserved byte
                TbCfgRtBus(31) <= '1';
                TbCfgFrameRsvd <= x"A5";
                N0_v           := TbBus_v.rxCount(1);
                waitFrames(1);
                check_value(TbBus_v.rxCount(1), N0_v + 2, ERROR, "frame synchronization on bus B");
                if TbBus_v.rxCount(1) >= N0_v + 2 then
                    check_value(TbBus_v.rxGet(1, N0_v).Data, CmdFs_c, ERROR, "command word on bus B");
                    check_value(TbBus_v.rxGet(1, N0_v + 1).Data(15 downto 8), x"A5", ERROR, "reserved byte at once");
                end if;
                -- The next start takes the changed frame time and number of frames
                pulse(TbCmdStop);
                wait for 100 us;
                check_value(TbStatActive, '0', ERROR, "stopped");
                TbCfgRtBus(31) <= '0';
                TbBus_v.clear;
                startBc;
                waitFrames(4);
                check_value(rxWord(0, CmdFs_c, 1).TMidSync - rxWord(0, CmdFs_c, 0).TMidSync, 5000 us, ERROR,
                            "frame time of the next start");
                check_value(rxWord(0, CmdFs_c, 2, 1).Data(7 downto 0), x"02", ERROR, "three frames: number 2");
                check_value(rxWord(0, CmdFs_c, 3, 1).Data(7 downto 0), x"00", ERROR, "three frames: number 0 again");
                pulse(TbCmdStop);
                wait for 100 us;

            elsif run("test_frames_no_sync") then
                logAligned("TC-BC-04 frames without time synchronization");

                -- N = 1, 8, 256, 0 (taken as 1) and 300 (taken as 256, in c16 only: it takes 257 frames); D = 3000 us,
                -- 2000 us and below the bound (taken as 2000 us)
                for t in 0 to 4 loop
                    next when t = 4 and ClkFreqHz_g /= 16_000_000;
                    profileInit(256);
                    TbBus_v.clear;
                    TbEv_v.clear;
                    K_v            := 1 when t = 0 else 8 when t = 1 else 256 when t = 2 else 0 when t = 3 else 300;
                    TbCfgFrames    <= std_logic_vector(to_unsigned(K_v, 9));
                    TbCfgFrameTime <= std_logic_vector(to_unsigned(3000, 20)) when t = 0 or t = 3 else
                                      std_logic_vector(to_unsigned(1000, 20)) when t = 2 else
                                      std_logic_vector(to_unsigned(2000, 20));
                    TbCfgFrameRsvd <= std_logic_vector(to_unsigned(16#A5# + t, 8));
                    -- Effective number of frames and frame time
                    N0_v := 1 when t = 0 or t = 3 else 8 when t = 1 else 256;
                    K2_v := 3000 when t = 0 or t = 3 else 2000;
                    if t = 4 then
                        -- 258 frames of 2000 us take 516 ms, beyond the watchdog of 200 ms: 600 ms from here
                        set_timeout(runner, 600 ms);
                        -- A broadcast message in the list of frame 0 only: frames 0 and 256
                        descSet(256, x"0000", tbCmd(31, '1', 31, 1));
                        frameSet(0);
                        slotSet(0, 0, 256, true);
                    end if;
                    startBc;
                    K_v := minimum(N0_v, 8) + 2 when t < 4 else 258;
                    waitFrames(K_v);
                    pulse(TbCmdStop);
                    wait for 100 us;
                    check_value(TbStatActive, '0', ERROR, "stopped");

                    for i in 0 to minimum(N0_v, 8) loop
                        K_v := findTx(0, CmdFs_c, i);
                        check_value(K_v >= 0, ERROR, "frame synchronization message " & to_string(i));
                        if K_v >= 0 then
                            L_v := TbBus_v.rxGet(0, K_v + 1);
                            -- Data word: reserved byte and frame number (BC-FR-04)
                            W_v := std_logic_vector(to_unsigned(16#A5# + t, 8)) &
                                   std_logic_vector(to_unsigned(i mod N0_v, 8));
                            check_value(L_v.Data, W_v, ERROR, "frame data word " & to_string(i));
                            check_value(L_v.Sync, '0', ERROR, "frame data word with the data sync");
                            if i > 0 then
                                T_v := rxWord(0, CmdFs_c, i - 1).TMidSync;
                                check_value(TbBus_v.rxGet(0, K_v).TMidSync - T_v, K2_v * 1 us, ERROR,
                                            "frame period " & to_string(i));
                            end if;
                            -- Frame start signal txLatency cycles before the sync (BC-FR-06)
                            E_v := TbEv_v.get(TbEvFrameSync, i);
                            check_value(TbBus_v.rxGet(0, K_v).TStart - E_v.T, TxLatency_c * Period_c, ERROR,
                                        "frame start signal to the sync");
                            check_value(E_v.Data(7 downto 0), W_v(7 downto 0), ERROR, "Bc_FrameNum");
                        end if;
                    end loop;

                    if t = 4 then
                        -- Frame 256 is frame 0 again: number 0, the list of index 0
                        check_value(rxWord(0, CmdFs_c, 256, 1).Data(7 downto 0), x"00", ERROR, "frame 256: number 0");
                        check_value(rxWord(0, tbCmd(31, '1', 31, 1), 1).TStart > rxWord(0, CmdFs_c, 256).TStart and
                                    rxWord(0, tbCmd(31, '1', 31, 1), 1).TStart < rxWord(0, CmdFs_c, 257).TStart,
                                    ERROR, "frame 256 with the list of frame 0");
                    end if;
                end loop;

            elsif run("test_frames_time_sync") then
                logAligned("TC-BC-05 frames with time synchronization");
                TbRt_v.setPresent(5, true);
                -- A: tick from the port, N = 8, delay 1000 us
                profileInit(8);
                TbCfgTimeSync    <= '1';
                TbCfgTickSrc     <= '0';
                TbCfgFrames      <= std_logic_vector(to_unsigned(8, 9));
                TbCfgFrameTime   <= std_logic_vector(to_unsigned(2000, 20));
                TbCfgTsDelay     <= std_logic_vector(to_unsigned(1000, 16));
                TbCfgTickTimeout <= std_logic_vector(to_unsigned(30000, 24));
                TbBus_v.clear;
                startBc;
                -- Before the first tick: frames from number 1 every D (BC-TK-03)
                waitFrames(2);
                check_value(rxWord(0, CmdFs_c, 0, 1).Data, x"0001", ERROR, "first frame number 1");
                check_value(rxWord(0, CmdFs_c, 1, 1).Data, x"0002", ERROR, "second frame number 2");
                check_value(rxWord(0, CmdFs_c, 1).TMidSync - rxWord(0, CmdFs_c, 0).TMidSync, 2000 us, ERROR,
                            "frames before the first tick every D");
                -- Tick of two cycles from the port (BC-TK-01, BC-TK-02)
                TbEv_v.clear;
                wait until rising_edge(TbClk);
                TbTick <= '1';
                T_v    := now;
                wait until rising_edge(TbClk);
                wait until rising_edge(TbClk);
                TbTick <= '0';
                waitFrames(8);
                -- Frame 0: the time synchronization message the delay after the tick, to the cycle, without data word
                E_v := TbEv_v.get(TbEvFrameSync, 0);
                check_value(E_v.T - T_v, 1000 us + TickLatPort_c * Period_c, ERROR, "frame 0 the delay after the tick");
                check_value(E_v.Data(7 downto 0), x"00", ERROR, "frame 0: Bc_FrameNum");
                check_value(rxWord(0, CmdTsm_c, 0, 1).Data, CmdFs_c, ERROR, "no data word after 0xFFE1");
                -- Frames 1 to 7 every D after frame 0, numbered 1 to 7 (BC-FR-02, BC-FR-03)
                T2_v := rxWord(0, CmdTsm_c, 0).TMidSync;

                for i in 1 to 7 loop
                    check_value(rxWord(0, CmdFs_c, i + 1).TMidSync - T2_v, i * 2000 us, ERROR,
                                "frame " & to_string(i) & " i x D after frame 0");
                    check_value(rxWord(0, CmdFs_c, i + 1, 1).Data, std_logic_vector(to_unsigned(i, 16)), ERROR,
                                "frame " & to_string(i) & ": number");
                end loop;

                -- The last frame ends at the next tick, a tick of 1 ms from the port 1500 us into frame 7
                wait for T2_v + 7 * 2000 us + 1500 us - now;
                wait until rising_edge(TbClk);
                TbEv_v.clear;
                TbTick <= '1';
                T_v    := now;
                wait for 1 ms;
                TbTick <= '0';
                waitFrames(1);
                check_value(TbEv_v.get(TbEvFrameSync, 0).T - T_v, 1000 us + TickLatPort_c * Period_c, ERROR,
                            "frame 0 of the next cycle the delay after the tick");
                check_value(rxWord(0, CmdFs_c, 8, 2).Data, CmdTsm_c, ERROR, "frame 7 ends at the next tick");
                pulse(TbCmdStop);
                wait for 100 us;

                -- B: tick by the host command, N = 2; a timed message at 1500 us in frame 1
                profileInit(2);
                TbCfgTickSrc <= '1';
                TbCfgFrames  <= std_logic_vector(to_unsigned(2, 9));
                descSet(256, x"0000", tbCmd(5, '1', 31, 2));
                frameSet(1);
                slotSet(1, 0, 256, true, true, 1500);

                for c in 0 to 1 loop
                    -- Delay 0 (frame 0 waits for its latch walk: late) and 5000 us
                    TbCfgTsDelay <= std_logic_vector(to_unsigned(5000 * c, 16));
                    TbBus_v.clear;
                    startBc;
                    -- The port tick is ignored with the command source
                    wait until rising_edge(TbClk);
                    TbTick <= '1';
                    wait for 3 * Period_c;
                    TbTick <= '0';
                    wait for 100 us;
                    -- The command tick cuts frame 1 (number 1) at 100 us: its message at 1500 us is not sent
                    TbEv_v.clear;
                    wait until rising_edge(TbClk);
                    TbCmdTick <= '1';
                    T_v       := now;
                    wait until rising_edge(TbClk);
                    TbCmdTick <= '0';
                    waitFrames(1);
                    E_v       := TbEv_v.get(TbEvFrameSync, 0);
                    check_value(findTx(0, CmdTsm_c, 1), -1, ERROR, "port tick ignored with the command source");
                    if c = 0 then
                        check_value(E_v.T - T_v >= TickLatCmd_c * Period_c and
                                    E_v.T - T_v <= (TickLatCmd_c + 3 * MemLatency_g + 30) * Period_c, ERROR,
                                    "delay 0: frame 0 after the latch walk of frame 0");
                        check_value(TbEv_v.count(TbEvLate), 1, ERROR, "delay 0: frame 0 late");
                    else
                        check_value(E_v.T - T_v, 5000 us + TickLatCmd_c * Period_c, ERROR,
                                    "frame 0 5000 us after the command tick");
                        check_value(TbEv_v.count(TbEvLate), 0, ERROR, "delay 5000 us: on time");
                    end if;
                    check_value(rxWord(0, CmdTsm_c, 0).TStart > T_v and rxWord(0, CmdFs_c, 0).TStart < T_v, ERROR,
                                "no frame between the tick and frame 0");
                    -- Frame 1 D after frame 0; the last frame (N = 2) ends at the next tick: 1000 us into frame 1
                    -- (c = 0, before its message at 1500 us) or 1800 us (c = 1, after it)
                    waitFrames(1);
                    T2_v      := frameStart(1);
                    wait for T2_v + (1000 + 800 * c) * 1 us - now;
                    wait until rising_edge(TbClk);
                    TbCmdTick <= '1';
                    wait until rising_edge(TbClk);
                    TbCmdTick <= '0';
                    waitFrames(1);
                    pulse(TbCmdStop);
                    wait for 100 us;
                    check_value(T2_v - T_v, (5000 * c + 2000) * 1 us + TickLatCmd_c * Period_c, ERROR,
                                "frame 1 D after the nominal start of frame 0");
                    W_v       := CmdTsm_c when c = 0 else tbCmd(5, '1', 31, 2);
                    check_value(rxWord(0, CmdFs_c, 1, 2).Data, W_v, ERROR, "frame 1 until the next tick");
                    Ok_v      := findTx(0, tbCmd(5, '1', 31, 2), 0) >= 0;
                    check_value(Ok_v, c = 1, ERROR, "message of frame 1 only before the tick");
                end loop;

                -- C: a message in progress at the tick, delay 0: frame 0 after the message and the gap, late
                profileInit(2);
                TbCfgTickSrc <= '0';
                TbCfgTsDelay <= std_logic_vector(to_unsigned(0, 16));
                descSet(256, x"0000", tbCmd(5, '0', 1, 0));
                bufSet(256, 0, 32, 16#2200#);
                frameSet(1);
                slotSet(1, 0, 256, true);
                TbBus_v.clear;
                TbEv_v.clear;
                startBc;
                waitFrames(1);
                wait for frameStart(0) + 300 us - now;
                TbEv_v.clear;
                wait until rising_edge(TbClk);
                TbTick       <= '1';
                wait for 3 * Period_c;
                TbTick       <= '0';
                waitFrames(1);
                pulse(TbCmdStop);
                wait for 100 us;
                L_v          := rxWord(0, CmdTsm_c, 0);
                K_v          := findTx(0, CmdTsm_c, 0);
                check_value(K_v >= 1, ERROR, "frame 0 after the message in progress");
                if K_v >= 1 then
                    -- The last word of the message: the status word of RT 5
                    T_v := 0 ns;

                    for i in 0 to TbBus_v.sentCount(0) - 1 loop
                        if TbBus_v.sentGet(0, i).TStart < L_v.TStart then
                            T_v := TbBus_v.sentGet(0, i).TRef;
                        end if;
                    end loop;

                    check_value(rxWord(0, tbCmd(5, '0', 1, 0), 0).TStart < L_v.TStart, ERROR,
                                "message in progress at the tick completed before frame 0");
                    check_value(L_v.TMidSync - T_v >= 4 us and L_v.TMidSync - T_v <= 4 us + 2 * Period_c, ERROR,
                                "frame 0 the gap after the status word of the message: " &
                                to_string(L_v.TMidSync - T_v));
                end if;
                check_value(TbEv_v.count(TbEvLate), 1, ERROR, "frame 0 late after a message in progress");

                -- D: without time synchronization ticks are ignored: frames go on every D, no 0xFFE1
                profileInit(2);
                TbCfgTimeSync <= '0';
                TbBus_v.clear;
                startBc;
                waitFrames(1);
                wait for 500 us;
                TbTick        <= '1';
                wait for 3 * Period_c;
                TbTick        <= '0';
                pulse(TbCmdTick);
                waitFrames(2);
                pulse(TbCmdStop);
                wait for 100 us;
                check_value(findTx(0, CmdTsm_c, 0), -1, ERROR, "ticks ignored without time synchronization");
                check_value(rxWord(0, CmdFs_c, 2).TMidSync - rxWord(0, CmdFs_c, 1).TMidSync, 2000 us, ERROR,
                            "frames every D without time synchronization");

            elsif run("test_bc_to_rt") then
                logAligned("TC-BC-07 BC to RT messages");
                profileInit(1);
                TbRt_v.setPresent(5, true);
                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(4000, 20));
                -- 1, 2, 31 and 32 data words to subaddresses 1, 2, 15 and 30 on bus A, bus B, the bus of the RT (bus B
                -- by Cfg_BcRtBus) and bus A; a broadcast time message to subaddress 29, then mode code 2 after the gap
                TbCfgRtBus(5) <= '1';
                descSet(256, x"0000", tbCmd(5, '0', 1, 1));
                descSet(257, x"0001", tbCmd(5, '0', 2, 2));
                descSet(258, x"0002", tbCmd(5, '0', 15, 31));
                descSet(259, x"0000", tbCmd(5, '0', 30, 0));
                descSet(260, x"0002", tbCmd(31, '0', 29, 3));
                descSet(261, x"0000", tbCmd(5, '1', 31, 2));
                bufSet(256, 0, 1, 16#1100#);
                bufSet(257, 0, 2, 16#1200#);
                bufSet(258, 0, 31, 16#1300#);
                bufSet(259, 0, 32, 16#1400#);
                bufSet(260, 0, 3, 16#0000#);

                for d in 256 to 261 loop
                    slotSet(0, d - 256, d, d = 261);
                end loop;

                frameSet(0);
                TbBus_v.clear;
                startBc;
                waitFrames(2);
                wait for 3 ms;
                pulse(TbCmdStop);
                wait for 1 ms;
                -- Results: code 0, words, bus, buffer 0 sent, status word, message count 2 (frames 0 and 1), frame
                -- count of the execution
                checkResult(256, 0, 1, "1 data word");
                checkResult(257, 0, 2, "2 data words");
                checkResult(258, 0, 31, "31 data words");
                checkResult(259, 0, 32, "32 data words");
                checkResult(260, 0, 3, "broadcast time message");
                checkResult(261, 0, 0, "mode code 2 after the broadcast");

                for d in 256 to 261 loop
                    W_v  := result(d);
                    Ok_v := d = 257 or d = 258;
                    check_value(W_v(4) = '1', Ok_v, ERROR, "bus of " & to_string(d));
                    check_value(W_v(6), '0', ERROR, "buffer 0 sent by " & to_string(d));
                    check_value(to_integer(unsigned(TbMem_v.hostRead(d * 16 + 11))), 2, ERROR,
                                "message count of " & to_string(d));
                    check_value(TbMem_v.hostRead(d * 16 + 12), TbStatFrameCount, ERROR,
                                "frame count of the execution of " & to_string(d));
                    if d < 260 then
                        check_value(TbMem_v.hostRead(d * 16 + 9), tbStatus(5), ERROR, "status word of " & to_string(d));
                    elsif d = 261 then
                        -- Transmit status word after the broadcast: broadcast command received
                        check_value(TbMem_v.hostRead(d * 16 + 9), tbStatus(5) or x"0010", ERROR,
                                    "status word after the broadcast");
                    end if;
                end loop;

                -- No status word expected for the broadcast: word 9 unchanged, no word of the RT before the next
                -- command; the next command a gap after the last data word of the broadcast (BC-TM-01)
                check_value(TbMem_v.hostRead(260 * 16 + 9), x"0000", ERROR, "broadcast: no status word");
                T_v  := rxWord(0, tbCmd(31, '0', 29, 3), 1, 3).TRef;
                T2_v := rxWord(0, tbCmd(5, '1', 31, 2), 1).TMidSync;
                check_value(T2_v - T_v, 4 us, ERROR, "next message the gap after the broadcast");

                for i in 0 to TbBus_v.sentCount(0) - 1 loop
                    check_value(TbBus_v.sentGet(0, i).TStart < T_v or TbBus_v.sentGet(0, i).TStart > T2_v, ERROR,
                                "no response to the broadcast");
                end loop;

                -- The data of every message at the RT
                check_value(TbRt_v.getWord(5, '0', 1, 0), x"1100", ERROR, "data of 1 word at the RT");

                for k in 0 to 1 loop
                    check_value(TbRt_v.getWord(5, '0', 2, k), std_logic_vector(to_unsigned(16#1200# + k, 16)), ERROR,
                                "data of 2 words at the RT, word " & to_string(k));
                end loop;

                for k in 0 to 30 loop
                    check_value(TbRt_v.getWord(5, '0', 15, k), std_logic_vector(to_unsigned(16#1300# + k, 16)), ERROR,
                                "data of 31 words at the RT, word " & to_string(k));
                end loop;

                for k in 0 to 31 loop
                    check_value(TbRt_v.getWord(5, '0', 30, k), std_logic_vector(to_unsigned(16#1400# + k, 16)), ERROR,
                                "data of 32 words at the RT, word " & to_string(k));
                end loop;

                -- The same messages, the broadcast time message included, on bus B: words only on bus B, result bit 4,
                -- the same results (BC-MF-08)
                for d in 256 to 261 loop
                    toSecondBus(d);
                    TbMem_v.bcInit(d * 16 + 8, ResInit_c);
                end loop;

                for k in 0 to 31 loop
                    TbRt_v.setWord(5, '0', 30, k, x"0000");
                end loop;

                TbBus_v.clear;
                startBc;
                waitFrames(1);
                wait for 2500 us;
                pulse(TbCmdStop);
                wait for 1 ms;
                checkResult(256, 0, 1, "bus B: 1 data word");
                checkResult(257, 0, 2, "bus B: 2 data words");
                checkResult(258, 0, 31, "bus B: 31 data words");
                checkResult(259, 0, 32, "bus B: 32 data words");
                checkResult(260, 0, 3, "bus B: broadcast time message");
                checkResult(261, 0, 0, "bus B: mode code 2 after the broadcast");

                for d in 256 to 261 loop
                    check_value(result(d)(4), '1', ERROR, "bus B: result bit 4 of " & to_string(d));
                    check_value(findTx(1, TbMem_v.hostRead(d * 16 + 1), 0) >= 0, ERROR,
                                "bus B: command word of " & to_string(d));
                end loop;

                check_value(busAWords, 0, ERROR, "bus B: no message word on bus A");

                for k in 0 to 31 loop
                    check_value(TbRt_v.getWord(5, '0', 30, k), std_logic_vector(to_unsigned(16#1400# + k, 16)), ERROR,
                                "bus B: data of 32 words at the RT, word " & to_string(k));
                end loop;

            elsif run("test_rt_to_bc") then
                logAligned("TC-BC-08 RT to BC messages and publication");
                profileInit(1);
                TbRt_v.setPresent(7, true);
                TbRt_v.setStatusBits(7, x"0100");
                TbRt_v.setVector(7, x"7016");
                TbRt_v.setBitWord(7, x"7019");

                -- Data of the RT: subaddress sa, word k = 0x7000 + 0x100 x sa + k
                for sa in 3 to 6 loop

                    for k in 0 to 31 loop
                        TbRt_v.setWord(7, '1', sa, k, std_logic_vector(to_unsigned(16#7000# + 256 * sa + k, 16)));
                    end loop;

                end loop;

                -- MIL profile (mode code 19); 1, 2, 31 and 32 data words, mode codes 16 (with the service request
                -- condition), 18 and 19
                TbCfgProfile   <= "01";
                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(4000, 20));
                descSet(256, x"0000", tbCmd(7, '1', 4, 1));
                descSet(257, x"0000", tbCmd(7, '1', 5, 2));
                descSet(258, x"0000", tbCmd(7, '1', 6, 31));
                descSet(259, x"0000", tbCmd(7, '1', 3, 0));
                descSet(260, x"0040", tbCmd(7, '1', 31, 16));
                descSet(261, x"0000", tbCmd(7, '1', 31, 18));
                descSet(262, x"0000", tbCmd(7, '1', 31, 19));

                for d in 256 to 262 loop
                    slotSet(0, d - 256, d, d = 262);
                end loop;

                frameSet(0);
                startBc;
                waitFrames(2);
                -- The host reads descriptor 259 with the sequence lock while it is executed in every frame: message
                -- count, published buffer, 32 words at 2 us, message count again; a read with an unchanged count has
                -- the data of the RT
                Ok_v := false;

                for r in 0 to 9 loop
                    N0_v := to_integer(unsigned(TbMem_v.hostRead(259 * 16 + 11)));
                    K2_v := 1 when result(259)(6) = '1' else 0;
                    I_v  := 0;

                    for k in 0 to 31 loop
                        if TbMem_v.hostRead(bufOf(259) + 32 * K2_v + k) /=
                           std_logic_vector(to_unsigned(16#7300# + k, 16)) then
                            I_v := I_v + 1;
                        end if;
                        wait for 2 us;
                    end loop;

                    if to_integer(unsigned(TbMem_v.hostRead(259 * 16 + 11))) = N0_v then
                        Ok_v := true;
                        check_value(I_v, 0, ERROR, "read with the sequence lock: data of the RT");
                    end if;
                    wait for 300 us;
                end loop;

                check_value(Ok_v, ERROR, "at least one read with an unchanged message count");
                waitFrames(2);
                wait for 2500 us;
                pulse(TbCmdStop);
                wait for 1 ms;

                -- Four executions of each descriptor
                checkResult(256, 0, 1, "1 data word");
                checkResult(257, 0, 2, "2 data words");
                checkResult(258, 0, 31, "31 data words");
                checkResult(259, 0, 32, "32 data words");
                checkResult(260, 0, 1, "mode code 16");
                checkResult(261, 0, 1, "mode code 18");
                checkResult(262, 0, 1, "mode code 19");

                -- Every execution: data into the buffer that is not published, then the result word publishes it,
                -- then the message count and the frame count; the buffers alternate (BC-DX-02)
                checkPublications(256, 1, 4);
                checkPublications(257, 2, 4);
                checkPublications(258, 31, 4);
                checkPublications(259, 32, 4);
                checkPublications(260, 1, 4);
                checkPublications(261, 1, 4);
                checkPublications(262, 1, 4);

                -- Data in the published buffer, message count 4, frame count of the last execution
                for d in 256 to 259 loop
                    N0_v := 1 when d = 256 else 2 when d = 257 else 31 when d = 258 else 32;
                    K_v  := 4 when d = 256 else 5 when d = 257 else 6 when d = 258 else 3;
                    K2_v := 1 when result(d)(6) = '1' else 0;

                    for k in 0 to N0_v - 1 loop
                        check_value(TbMem_v.hostRead(bufOf(d) + N0_v * K2_v + k),
                                    std_logic_vector(to_unsigned(16#7000# + 256 * K_v + k, 16)), ERROR,
                                    "received data word " & to_string(k) & " of " & to_string(d));
                    end loop;

                end loop;

                for d in 256 to 262 loop
                    check_value(to_integer(unsigned(TbMem_v.hostRead(d * 16 + 11))), 4, ERROR,
                                "message count of " & to_string(d));
                    check_value(TbMem_v.hostRead(d * 16 + 12), TbStatFrameCount, ERROR,
                                "frame count of the last execution of " & to_string(d));
                end loop;

                -- Mode codes: the data word in word 0 of the published buffer
                K2_v := 1 when result(260)(6) = '1' else 0;
                check_value(TbMem_v.hostRead(bufOf(260) + K2_v), x"7016", ERROR, "vector word");
                K2_v := 1 when result(261)(6) = '1' else 0;
                check_value(TbMem_v.hostRead(bufOf(261) + K2_v), tbCmd(7, '1', 31, 16), ERROR, "last command word");
                K2_v := 1 when result(262)(6) = '1' else 0;
                check_value(TbMem_v.hostRead(bufOf(262) + K2_v), x"7019", ERROR, "BIT word");

                -- The 32-word transmit and mode code 19 on bus B, selected by Cfg_BcRtBus, with new data of the RT:
                -- words only on bus B, result bit 4, the same results (BC-MF-08)
                TbCfgRtBus(7) <= '1';
                TbRt_v.setBitWord(7, x"7B19");

                for k in 0 to 31 loop
                    TbRt_v.setWord(7, '1', 3, k, std_logic_vector(to_unsigned(16#7B00# + k, 16)));
                end loop;

                TbMem_v.hostWrite(259 * 16, x"0002");
                TbMem_v.hostWrite(262 * 16, x"0002");
                TbMem_v.bcInit(259 * 16 + 8, ResInit_c or (result(259) and x"0040"));
                TbMem_v.bcInit(262 * 16 + 8, ResInit_c or (result(262) and x"0040"));
                slotSet(0, 0, 259, false);
                slotSet(0, 1, 262, true);
                TbBus_v.clear;
                startBc;
                waitFrames(1);
                wait for 1500 us;
                pulse(TbCmdStop);
                wait for 1 ms;
                checkResult(259, 0, 32, "bus B: 32 data words");
                checkResult(262, 0, 1, "bus B: mode code 19");
                check_value(result(259)(4), '1', ERROR, "bus B: result bit 4 of 259");
                check_value(result(262)(4), '1', ERROR, "bus B: result bit 4 of 262");
                check_value(busAWords, 0, ERROR, "bus B: no message word on bus A");
                K2_v := 1 when result(259)(6) = '1' else 0;

                for k in 0 to 31 loop
                    check_value(TbMem_v.hostRead(bufOf(259) + 32 * K2_v + k),
                                std_logic_vector(to_unsigned(16#7B00# + k, 16)), ERROR,
                                "bus B: received data word " & to_string(k));
                end loop;

                K2_v := 1 when result(262)(6) = '1' else 0;
                check_value(TbMem_v.hostRead(bufOf(262) + K2_v), x"7B19", ERROR, "bus B: BIT word");

                -- Bus A again for RT 7
                TbCfgRtBus(7) <= '0';

            elsif run("test_mode_commands") then
                logAligned("TC-BC-10 mode commands in the MIL profile");
                profileInit(1);
                TbRt_v.setPresent(9, true);
                TbRt_v.setVector(9, x"0F16");
                TbRt_v.setBitWord(9, x"0F19");
                TbCfgProfile   <= "01";
                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(4000, 20));
                -- Every mode code of MIL Table I to RT 9, on subaddresses 31 and 0 in turn: 0 to 8 and 16, 18, 19
                -- with T/R = '1', 17, 20 and 21 with T/R = '0' and word 2; in broadcast the codes Table I allows
                -- there: 1, 3 to 8, 17, 20 and 21. Word 2 of mode codes 20 and 21 selects the transmitter of bus B.

                for i in 0 to 14 loop
                    K_v  := i when i <= 8 else i + 7;
                    K2_v := 31 when i mod 2 = 0 else 0;
                    if K_v = 17 or K_v = 20 or K_v = 21 then
                        W_v := x"0011" when K_v = 17 else x"0001";
                        descSet(256 + i, x"0000", tbCmd(9, '0', K2_v, K_v), W_v);
                    else
                        descSet(256 + i, x"0000", tbCmd(9, '1', K2_v, K_v));
                    end if;
                end loop;

                for i in 0 to 9 loop
                    K_v  := 1 when i = 0 else i + 2 when i <= 6 else 17 when i = 7 else 20 when i = 8 else 21;
                    K2_v := 31 when i mod 2 = 0 else 0;
                    if K_v >= 17 then
                        W_v := x"0022" when K_v = 17 else x"0001";
                        descSet(271 + i, x"0000", tbCmd(31, '0', K2_v, K_v), W_v);
                    else
                        descSet(271 + i, x"0000", tbCmd(31, '1', K2_v, K_v));
                    end if;
                end loop;

                frameSet(0);

                for d in 256 to 280 loop
                    slotSet(0, d - 256, d, d = 280);
                end loop;

                startBc;
                waitFrames(1);
                wait for 3 ms;
                pulse(TbCmdStop);
                wait for 1 ms;

                -- Sent with the result code 0; a data word received for 16, 18 and 19; the status word of RT 9 for the
                -- addressed commands, none in broadcast
                for d in 256 to 280 loop
                    K_v := 1 when d = 265 or d = 267 or d = 268 else 0;
                    checkResult(d, 0, K_v, "mode command " & to_string(d));
                    if d <= 270 then
                        check_value(TbMem_v.hostRead(d * 16 + 9)(15 downto 11), "01001", ERROR,
                                    "status word of RT 9 for " & to_string(d));
                    else
                        check_value(TbMem_v.hostRead(d * 16 + 9), x"0000", ERROR, "no status word for " & to_string(d));
                    end if;
                end loop;

                -- Data words received: vector word, last command (mode code 17 before it), BIT word
                K_v := 1 when result(265)(6) = '1' else 0;
                check_value(TbMem_v.hostRead(bufOf(265) + K_v), x"0F16", ERROR, "vector word");
                K_v := 1 when result(267)(6) = '1' else 0;
                check_value(TbMem_v.hostRead(bufOf(267) + K_v), tbCmd(9, '0', 31, 17), ERROR, "last command word");
                K_v := 1 when result(268)(6) = '1' else 0;
                check_value(TbMem_v.hostRead(bufOf(268) + K_v), x"0F19", ERROR, "BIT word");
                -- Word 2 sent: the RT model received it
                check_value(rtModeData(tbCmd(9, '0', 31, 17)), x"0011", ERROR, "word 2 of mode code 17");
                check_value(rtModeData(tbCmd(9, '0', 0, 20)), x"0001", ERROR, "word 2 of mode code 20");
                check_value(rtModeData(tbCmd(9, '0', 31, 21)), x"0001", ERROR, "word 2 of mode code 21");
                check_value(rtModeData(tbCmd(31, '0', 0, 17)), x"0022", ERROR, "word 2 of mode code 17 in broadcast");
                check_value(rtModeData(tbCmd(31, '0', 31, 20)), x"0001", ERROR, "word 2 of mode code 20 in broadcast");
                check_value(rtModeData(tbCmd(31, '0', 0, 21)), x"0001", ERROR, "word 2 of mode code 21 in broadcast");

                -- Mode code 0 answered with the dynamic bus control acceptance bit: the BC ends after the message, its
                -- result written, no further message (BC-RV-07)
                TbRt_v.setAcceptControl(9, true);
                TbMem_v.bcInit(256 * 16 + 8, ResInit_c);
                TbMem_v.bcInit(257 * 16 + 8, ResInit_c);
                TbEv_v.clear;
                startBc;
                waitFrames(1);
                wait for 3 ms;
                check_value(TbStatActive, '0', ERROR, "BC ended after control passed");
                check_value(TbEv_v.count(TbEvStopped), 1, ERROR, "stopped event");
                checkResult(256, 0, 0, "mode code 0 with the acceptance bit: result written");
                check_value(TbMem_v.hostRead(256 * 16 + 9)(1), '1', ERROR, "status word with the acceptance bit");
                check_value(result(257), ResInit_c, ERROR, "no message after control passed");

                -- Mode code 2 (no data word), mode code 16 (data word received) and the broadcast mode codes 1 and 17
                -- (data word sent) on bus B, with a new vector word and a new word 2: words only on bus B, result bit
                -- 4, the same results (BC-MF-08)
                TbRt_v.setVector(9, x"0B16");
                TbMem_v.hostWrite(278 * 16 + 2, x"0B22");

                for i in 0 to 3 loop
                    K_v := 258 when i = 0 else 265 when i = 1 else 271 when i = 2 else 278;
                    toSecondBus(K_v);
                    TbMem_v.bcInit(K_v * 16 + 8, ResInit_c or (result(K_v) and x"0040"));
                    slotSet(0, i, K_v, i = 3);
                end loop;

                TbBus_v.clear;
                startBc;
                waitFrames(1);
                wait for 1500 us;
                pulse(TbCmdStop);
                wait for 1 ms;

                for i in 0 to 3 loop
                    K_v  := 258 when i = 0 else 265 when i = 1 else 271 when i = 2 else 278;
                    K2_v := 1 when K_v = 265 else 0;
                    checkResult(K_v, 0, K2_v, "bus B: mode command " & to_string(K_v));
                    check_value(result(K_v)(4), '1', ERROR, "bus B: result bit 4 of " & to_string(K_v));
                    check_value(findTx(1, TbMem_v.hostRead(K_v * 16 + 1), 0) >= 0, ERROR,
                                "bus B: command word of " & to_string(K_v));
                    if K_v < 271 then
                        check_value(TbMem_v.hostRead(K_v * 16 + 9)(15 downto 11), "01001", ERROR,
                                    "bus B: status word of RT 9 for " & to_string(K_v));
                    else
                        check_value(TbMem_v.hostRead(K_v * 16 + 9), x"0000", ERROR,
                                    "bus B: no status word for " & to_string(K_v));
                    end if;
                end loop;

                check_value(busAWords, 0, ERROR, "bus B: no message word on bus A");
                K_v := 1 when result(265)(6) = '1' else 0;
                check_value(TbMem_v.hostRead(bufOf(265) + K_v), x"0B16", ERROR, "bus B: vector word");
                check_value(rtModeData(tbCmd(31, '0', 0, 17)), x"0B22", ERROR,
                            "bus B: word 2 of mode code 17 in broadcast");

            elsif run("test_rt_to_rt") then
                logAligned("TC-BC-09 RT to RT transfers in the MIL profile");
                profileInit(1);
                TbRt_v.setPresent(4, true);
                TbRt_v.setPresent(12, true);

                for k in 0 to 31 loop
                    TbRt_v.setWord(12, '1', 5, k, std_logic_vector(to_unsigned(16#C500# + k, 16)));
                end loop;

                TbCfgProfile   <= "01";
                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(4000, 20));
                -- RT to RT with 1 and 32 data words, broadcast RT to RT with 4 data words
                descSet(256, x"0004", tbCmd(4, '0', 1, 1), tbCmd(12, '1', 5, 1));
                descSet(257, x"0004", tbCmd(4, '0', 2, 0), tbCmd(12, '1', 5, 0));
                descSet(258, x"0004", tbCmd(31, '0', 3, 4), tbCmd(12, '1', 5, 4));
                frameSet(0);
                slotSet(0, 0, 256, false);
                slotSet(0, 1, 257, false);
                slotSet(0, 2, 258, true);
                TbBus_v.clear;
                startBc;
                waitFrames(1);
                wait for 3 ms;
                pulse(TbCmdStop);
                wait for 1 ms;
                checkResult(256, 0, 1, "RT to RT 1 word");
                checkResult(257, 0, 32, "RT to RT 32 words");
                -- Broadcast RT to RT: a broadcast data message, refused in the MIL profile (architecture section 7)
                checkResult(258, 11, 0, "broadcast RT to RT refused in the MIL profile");

                for d in 256 to 257 loop
                    check_value(TbMem_v.hostRead(d * 16 + 9), tbStatus(12), ERROR,
                                "status of the transmitting RT in word 9 of " & to_string(d));
                    check_value(TbMem_v.hostRead(d * 16 + 10), tbStatus(4), ERROR,
                                "status of the receiving RT in word 10 of " & to_string(d));
                    -- Both command words contiguous
                    Rd1_v := TbMem_v.hostRead(d * 16 + 1);
                    Rd2_v := TbMem_v.hostRead(d * 16 + 2);
                    L_v   := rxWord(0, Rd1_v, 0);
                    check_value(rxWord(0, Rd1_v, 0, 1).Data, Rd2_v, ERROR,
                                "command word 2 after command word 1 of " & to_string(d));
                    check_value(rxWord(0, Rd1_v, 0, 1).TStart, L_v.TStart + Word_c, ERROR,
                                "command words contiguous in " & to_string(d));
                end loop;

                -- Observed data published, data at the receiving RT
                K_v := 1 when result(256)(6) = '1' else 0;
                check_value(TbMem_v.hostRead(bufOf(256) + K_v), x"C500", ERROR, "observed data word of 1 word");
                check_value(TbRt_v.getWord(4, '0', 1, 0), x"C500", ERROR, "data of 1 word at the receiving RT");
                K_v := 1 when result(257)(6) = '1' else 0;

                for k in 0 to 31 loop
                    check_value(TbMem_v.hostRead(bufOf(257) + 32 * K_v + k), std_logic_vector(to_unsigned(16#C500# + k,
                                16)), ERROR, "observed data word " & to_string(k));
                    check_value(TbRt_v.getWord(4, '0', 2, k), std_logic_vector(to_unsigned(16#C500# + k, 16)),
                                ERROR, "data at the receiving RT");
                end loop;

                -- The 32-word transfer on bus B with new data of the transmitting RT: words only on bus B, result bit 4,
                -- both status words, the same results (BC-MF-08); then bus A and the list of three slots again
                for k in 0 to 31 loop
                    TbRt_v.setWord(12, '1', 5, k, std_logic_vector(to_unsigned(16#CB00# + k, 16)));
                end loop;

                toSecondBus(257);
                TbMem_v.bcInit(257 * 16 + 8, ResInit_c or (result(257) and x"0040"));
                TbMem_v.bcInit(257 * 16 + 9, x"0000");
                TbMem_v.bcInit(257 * 16 + 10, x"0000");
                slotSet(0, 0, 257, true);
                TbBus_v.clear;
                startBc;
                waitFrames(1);
                wait for 1500 us;
                pulse(TbCmdStop);
                wait for 1 ms;
                checkResult(257, 0, 32, "bus B: RT to RT 32 words");
                check_value(result(257)(4), '1', ERROR, "bus B: result bit 4");
                check_value(busAWords, 0, ERROR, "bus B: no message word on bus A");
                check_value(TbMem_v.hostRead(257 * 16 + 9), tbStatus(12), ERROR, "bus B: status of the transmitting RT");
                check_value(TbMem_v.hostRead(257 * 16 + 10), tbStatus(4), ERROR, "bus B: status of the receiving RT");
                Rd1_v := TbMem_v.hostRead(257 * 16 + 1);
                Rd2_v := TbMem_v.hostRead(257 * 16 + 2);
                check_value(rxWord(1, Rd1_v, 0, 1).Data, Rd2_v, ERROR, "bus B: command word 2 after command word 1");
                K_v   := 1 when result(257)(6) = '1' else 0;

                for k in 0 to 31 loop
                    check_value(TbMem_v.hostRead(bufOf(257) + 32 * K_v + k), std_logic_vector(to_unsigned(16#CB00# + k,
                                16)), ERROR, "bus B: observed data word " & to_string(k));
                    check_value(TbRt_v.getWord(4, '0', 2, k), std_logic_vector(to_unsigned(16#CB00# + k, 16)),
                                ERROR, "bus B: data at the receiving RT");
                end loop;

                TbMem_v.hostWrite(257 * 16, x"0004");
                slotSet(0, 0, 256, false);

                for k in 0 to 31 loop
                    TbRt_v.setWord(12, '1', 5, k, std_logic_vector(to_unsigned(16#C500# + k, 16)));
                end loop;

                -- Open profile (c100_open): the broadcast RT to RT transfer, only the status word of the transmitting RT
                if AllowOpenProfile_g then
                    TbCfgProfile <= "10";
                    TbMem_v.bcInit(258 * 16 + 8, ResInit_c);
                    startBc;
                    waitFrames(1);
                    wait for 3 ms;
                    pulse(TbCmdStop);
                    wait for 1 ms;
                    TbCfgProfile <= "01";
                    checkResult(258, 0, 4, "broadcast RT to RT in the open profile");
                    check_value(TbMem_v.hostRead(258 * 16 + 9), tbStatus(12), ERROR, "broadcast: transmitting RT");
                    check_value(TbMem_v.hostRead(258 * 16 + 10), x"0000", ERROR, "broadcast: no second status word");
                    K_v          := 1 when result(258)(6) = '1' else 0;

                    for k in 0 to 3 loop
                        check_value(TbMem_v.hostRead(bufOf(258) + 4 * K_v + k),
                                    std_logic_vector(to_unsigned(16#C500# + k, 16)), ERROR,
                                    "broadcast: observed data word " & to_string(k));
                        check_value(TbRt_v.getWord(4, '0', 3, k), std_logic_vector(to_unsigned(16#C500# + k, 16)),
                                    ERROR, "broadcast: data at RT 4");
                    end loop;

                end if;

                -- Receiving RT silent: no response, word 9 set, word 10 zero
                TbRt_v.setFault(4, (Kind => TbRtNoResp, Arg => 0, WordFault => TbFaultNone, FaultBit => 0,
                                    FaultTime => 0 ns, Count => 0));
                TbMem_v.bcInit(257 * 16 + 8, ResInit_c);
                TbMem_v.bcInit(257 * 16 + 9, x"0000");
                TbMem_v.bcInit(257 * 16 + 10, x"0000");
                startBc;
                waitFrames(1);
                wait for 3 ms;
                pulse(TbCmdStop);
                wait for 1 ms;
                checkResult(257, 1, 32, "receiving RT silent");
                check_value(TbMem_v.hostRead(257 * 16 + 9), tbStatus(12), ERROR, "word 9 with the transmitting RT");
                check_value(TbMem_v.hostRead(257 * 16 + 10), x"0000", ERROR, "word 10 zero");
                TbRt_v.setFault(4, TbRtNoFault_c);
                -- Transmitting RT silent: no response, words 9 and 10 zero
                TbRt_v.setPresent(12, false);
                TbMem_v.bcInit(257 * 16 + 8, ResInit_c);
                TbMem_v.bcInit(257 * 16 + 9, x"0000");
                TbMem_v.bcInit(257 * 16 + 10, x"0000");
                startBc;
                waitFrames(1);
                wait for 3 ms;
                pulse(TbCmdStop);
                wait for 1 ms;
                checkResult(257, 1, 0, "transmitting RT silent");
                check_value(TbMem_v.hostRead(257 * 16 + 9), x"0000", ERROR, "word 9 zero");
                check_value(TbMem_v.hostRead(257 * 16 + 10), x"0000", ERROR, "word 10 zero");

            elsif run("test_timing") then
                logAligned("TC-BC-11 intermessage gap and no-response time-out");
                profileInit(1);
                TbRt_v.setPresent(5, true);
                TbRt_v.setPresent(6, true);
                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(3000, 20));
                -- Gap after a word of the BC (broadcast mode code 1) and after a received word (status word)
                descSet(256, x"0000", tbCmd(31, '1', 31, 1));
                descSet(257, x"0000", tbCmd(5, '1', 31, 2));
                descSet(258, x"0000", tbCmd(5, '1', 31, 2));
                frameSet(0);
                slotSet(0, 0, 256, false);
                slotSet(0, 1, 257, false);
                slotSet(0, 2, 258, true);

                for g in 0 to 3 loop
                    -- Gaps of 4.0, 6.0 and 20.0 us, and 2.0 us taken as 4.0 us (BC-TM-01)
                    K_v          := 4 when g = 0 else 6 when g = 1 else 20 when g = 2 else 2;
                    TbBus_v.clear;
                    TbCfgTimeout <= std_logic_vector(to_unsigned(18 * Pre_c, 16));
                    TbCfgGap     <= std_logic_vector(to_unsigned(K_v * Pre_c, 16));
                    wait until rising_edge(TbClk);
                    pulse(TbCmdStart);
                    waitFrames(1);
                    wait for 1 ms;
                    pulse(TbCmdStop);
                    wait for 1 ms;
                    N0_v         := 4 when g = 3 else K_v;
                    -- After the BC's own data word of the frame synchronization message: exact
                    T_v := rxWord(0, tbCmd(31, '1', 31, 1), 0).TMidSync - rxWord(0, CmdFs_c, 0, 1).TRef;
                    check_value(T_v, N0_v * 1 us, ERROR, "gap " & to_string(K_v) & " us after a word of the BC");
                    -- After the status word of the RT: the mid-sync of the next command from the status word, 0 to 2
                    -- cycles longer (specification section 3)
                    T_v := rxWord(0, tbCmd(5, '1', 31, 2), 1).TMidSync - TbBus_v.sentGet(0, 0).TRef;
                    check_value(T_v >= N0_v * 1 us and T_v <= N0_v * 1 us + 2 * Period_c, ERROR,
                                "gap " & to_string(K_v) & " us after a received word: " & to_string(T_v));
                end loop;

                -- No-response time-out at 14.0, 18.0, 22.0 and 30.0 us, and 10.0 us taken as 14.0 us: RT 5 answers 3
                -- cycles before and after it (outside the accuracy of 1.5 cycles); then mode code 2 to RT 6
                profileInit(1);
                descSet(257, x"0000", tbCmd(5, '1', 31, 2));
                descSet(258, x"0000", tbCmd(6, '1', 31, 2));
                frameSet(0);
                slotSet(0, 0, 257, false);
                slotSet(0, 1, 258, true);

                for t in 0 to 4 loop
                    K_v  := 14 when t = 0 else 18 when t = 1 else 22 when t = 2 else 30 when t = 3 else 10;
                    K2_v := 14 when t = 4 else K_v;

                    for s in 0 to 1 loop
                        TbRt_v.setFault(5, (Kind => TbRtRespTime, Arg => 0, WordFault => TbFaultNone, FaultBit => 0,
                                            FaultTime => K2_v * 1 us + (2 * s - 1) * 3 * Period_c, Count => 0));
                        TbBus_v.clear;
                        TbMem_v.bcInit(257 * 16 + 8, ResInit_c);
                        TbCfgTimeout <= std_logic_vector(to_unsigned(K_v * Pre_c, 16));
                        TbCfgGap     <= std_logic_vector(to_unsigned(4 * Pre_c, 16));
                        wait until rising_edge(TbClk);
                        pulse(TbCmdStart);
                        waitFrames(1);
                        wait for 500 us;
                        pulse(TbCmdStop);
                        wait for 1 ms;
                        checkResult(257, s, 0, "time-out " & to_string(K_v) & " us, response " & to_string(s));
                        -- The next command after the idle line and the gap from the status word, also when it came
                        -- late (BC-TM-03, BC-TM-04)
                        T_v := rxWord(0, tbCmd(6, '1', 31, 2), 0).TMidSync - TbBus_v.sentGet(0, 0).TRef;
                        check_value(T_v >= 4 us and T_v <= 4 us + 2 * Period_c, ERROR,
                                    "next command the gap after the status word: " & to_string(T_v));
                    end loop;

                end loop;

                -- No activity at all: no response decided Cfg_BcTimeout + SyncStages_g + F + 2 cycles after the
                -- reference crossing; the next command presented 4 cycles later, its sync txLatency after that
                TbRt_v.setFault(5, (Kind => TbRtNoResp, Arg => 0, WordFault => TbFaultNone, FaultBit => 0,
                                    FaultTime => 0 ns, Count => 0));
                TbBus_v.clear;
                TbCfgTimeout <= std_logic_vector(to_unsigned(18 * Pre_c, 16));
                wait until rising_edge(TbClk);
                pulse(TbCmdStart);
                waitFrames(1);
                wait for 500 us;
                pulse(TbCmdStop);
                wait for 1 ms;
                TbRt_v.setFault(5, TbRtNoFault_c);
                checkResult(257, 1, 0, "no activity: no response");
                N0_v         := 18 * Pre_c + SyncStages_g + glitchCycles(real(ClkFreqHz_g)) + 2;
                T_v          := rxWord(0, tbCmd(6, '1', 31, 2), 0).TStart - rxWord(0, tbCmd(5, '1', 31, 2), 0).TRef;
                check_value(T_v, (N0_v + 4 + TxLatency_c) * Period_c, ERROR,
                            "no response decided at the bound without activity");

                -- Time-out boundary in quarter cycles: RT 8 + k answers mode code 2 with the mid-sync crossing of its
                -- status word (k - 8) / 4 cycles after the time-out of 18.0 us, k = 0 to 20, in one frame. More than
                -- 1.5 cycles before the time-out: a response; more than 1.5 cycles after it: no response (specification
                -- section 3); in between either, with a single change from response to no response
                profileInit(1);
                frameSet(0);

                for k in 0 to 20 loop
                    TbRt_v.setPresent(8 + k, true);
                    TbRt_v.setRespTime(8 + k, 18 us + (k - 8) * Period_c / 4);
                    descSet(256 + k, x"0000", tbCmd(8 + k, '1', 31, 2));
                    slotSet(0, k, 256 + k, k = 20);
                end loop;

                runFrames(1);
                I_v := 0;

                for k in 0 to 20 loop
                    K_v := to_integer(unsigned(result(256 + k)(3 downto 0)));
                    check_value(K_v = 0 or K_v = 1, ERROR, "time-out boundary, offset " & to_string(k - 8) &
                                                           " quarter cycles: response or no response");
                    if k < 2 then
                        check_value(K_v, 0, ERROR, "time-out boundary, offset " & to_string(k - 8) & ": response");
                    elsif k > 14 then
                        check_value(K_v, 1, ERROR, "time-out boundary, offset " & to_string(k - 8) & ": no response");
                    end if;
                    check_value(K_v >= I_v, ERROR, "time-out boundary, offset " & to_string(k - 8) & ": single change");
                    I_v := K_v;
                end loop;

            elsif run("test_response_errors") then
                logAligned("TC-BC-12 response validation");
                profileInit(1);
                TbRt_v.setPresent(5, true);
                TbRt_v.setPresent(8, true);

                for k in 0 to 31 loop
                    TbRt_v.setWord(5, '1', 3, k, std_logic_vector(to_unsigned(16#5300# + k, 16)));
                end loop;

                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(3000, 20));
                -- RT to BC with 4 data words and the interrupt flag, then mode code 2 to RT 8
                descSet(256, x"0020", tbCmd(5, '1', 3, 4));
                descSet(257, x"0000", tbCmd(8, '1', 31, 2));
                frameSet(0);
                slotSet(0, 0, 256, false);
                slotSet(0, 1, 257, true);

                -- Cases 0 to 4: each word error of the codec in the status word (sync, Manchester, short, extra bits,
                -- parity); 5: status word with the data sync; 6: another address; 7 to 11: the word errors in data
                -- word 2 (word 2 of the response); 12: data word with the command sync; 13: gap before data word 2;
                -- 14: one data word too few; 15: one too many; 16: busy; 17: message error; 18 to 23: the exception
                -- bits 9, 7, 6, 5, 2 and 0 alone; 24: no fault; 25: the status word alone without message error or busy
                for f in 0 to 25 loop
                    TbRt_v.setStatusBits(5, x"0000");
                    F_v := TbRtNoFault_c;
                    if f <= 4 or (f >= 7 and f <= 11) then
                        K_v     := f mod 7 when f <= 4 else f - 7;
                        F_v     := (Kind => TbRtWord,
                                    Arg => 0,
                                    WordFault => TbFaultNone,
                                    FaultBit => 0,
                                    FaultTime => 0 ns,
                                    Count => 1);
                        F_v.Arg := 0 when f <= 4 else 2;

                        case K_v is

                            when 0 =>
                                F_v.WordFault := TbFaultSyncHalf;
                                F_v.FaultTime := 1 us;

                            when 1 =>
                                F_v.WordFault := TbFaultMissMid;
                                F_v.FaultBit  := 5;

                            when 2 =>
                                F_v.WordFault := TbFaultShort;
                                F_v.FaultBit  := 10;

                            when 3 =>
                                F_v.WordFault := TbFaultExtra;
                                F_v.FaultBit  := 2;

                            when others =>
                                F_v.WordFault := TbFaultParity;

                        end case;

                    elsif f = 5 or f = 12 then
                        F_v     := (Kind => TbRtSync,
                                    Arg => 0,
                                    WordFault => TbFaultNone,
                                    FaultBit => 0,
                                    FaultTime => 0 ns,
                                    Count => 1);
                        F_v.Arg := 0 when f = 5 else 2;
                    elsif f = 6 then
                        F_v := (Kind => TbRtAddress,
                                Arg => 6,
                                WordFault => TbFaultNone,
                                FaultBit => 0,
                                FaultTime => 0 ns,
                                Count => 1);
                    elsif f = 13 then
                        F_v := (Kind => TbRtGap,
                                Arg => 2,
                                WordFault => TbFaultNone,
                                FaultBit => 0,
                                FaultTime => 1 us,
                                Count => 1);
                    elsif f = 14 then
                        F_v := (Kind => TbRtCountLow,
                                Arg => 0,
                                WordFault => TbFaultNone,
                                FaultBit => 0,
                                FaultTime => 0 ns,
                                Count => 1);
                    elsif f = 15 then
                        F_v := (Kind => TbRtCountHigh,
                                Arg => 0,
                                WordFault => TbFaultNone,
                                FaultBit => 0,
                                FaultTime => 0 ns,
                                Count => 1);
                    elsif f = 16 then
                        TbRt_v.setStatusBits(5, x"0008");
                    elsif f = 17 then
                        F_v := (Kind => TbRtIllegal,
                                Arg => 0,
                                WordFault => TbFaultNone,
                                FaultBit => 0,
                                FaultTime => 0 ns,
                                Count => 1);
                    elsif f <= 23 then
                        K_v := 9 when f = 18 else 7 when f = 19 else 6 when f = 20 else 5 when f = 21 else
                               2 when f = 22 else 0;
                        TbRt_v.setStatusBits(5, std_logic_vector(shift_left(to_unsigned(1, 16), K_v)));
                    elsif f = 25 then
                        F_v := (Kind => TbRtStatusOnly,
                                Arg => 0,
                                WordFault => TbFaultNone,
                                FaultBit => 0,
                                FaultTime => 0 ns,
                                Count => 1);
                    end if;
                    TbRt_v.setFault(5, F_v);
                    -- Status table entries of RT 5 and RT 6 marked; the result marked
                    TbMem_v.bcInit(StTab_c + 5, x"FFFF");
                    TbMem_v.bcInit(StTab_c + 6, x"0000");
                    TbMem_v.bcInit(256 * 16 + 8, ResInit_c or (result(256) and x"0040"));
                    N0_v := to_integer(unsigned(TbMem_v.hostRead(256 * 16 + 11)));
                    K2_v := 1 when result(256)(6) = '1' else 0;
                    TbEv_v.clear;
                    TbBus_v.clear;
                    startBc;
                    waitFrames(1);
                    wait for 500 us;
                    pulse(TbCmdStop);
                    wait for 500 us;
                    W_v  := result(256);
                    K_v  := 2 when f <= 4 or (f >= 7 and f <= 11) else 3 when f = 5 or f = 12 else 4 when f = 6 else
                            5 when f = 13 else 6 when f = 14 or f = 25 else 7 when f = 15 else 0;
                    check_value(to_integer(unsigned(W_v(3 downto 0))), K_v, ERROR, "case " & to_string(f) & ": code");
                    -- Exception flag: busy, message error and the exception bits
                    Ok_v := f >= 16 and f <= 23;
                    check_value(W_v(5) = '1', Ok_v, ERROR, "case " & to_string(f) & ": exception flag");
                    -- Published only for a complete valid response with data: buffer and message count
                    Ok_v := f >= 18 and f <= 24;
                    check_value(W_v(6) = '1', (K2_v = 1) xor Ok_v, ERROR, "case " & to_string(f) & ": buffer");
                    check_value(to_integer(unsigned(TbMem_v.hostRead(256 * 16 + 11))) = N0_v + 1, Ok_v, ERROR,
                                "case " & to_string(f) & ": message count");
                    if f = 16 then
                        check_value(TbEv_v.count(TbEvBusy), 1, ERROR, "busy event");
                    end if;
                    -- The status table only with a valid status word of RT 5
                    Ok_v := f >= 7;
                    check_value(TbMem_v.hostRead(StTab_c + 5) /= x"FFFF", Ok_v, ERROR,
                                "case " & to_string(f) & ": status table of RT 5");
                    check_value(TbMem_v.hostRead(StTab_c + 6), x"0000", ERROR,
                                "case " & to_string(f) & ": no status word of another address in the status table");
                    -- The next command after the idle line and the gap from the last word of RT 5
                    L_v := rxWord(0, tbCmd(8, '1', 31, 2), 0);
                    I_v := -1;

                    for i in 0 to TbBus_v.sentCount(0) - 1 loop
                        if TbBus_v.sentGet(0, i).TStart < L_v.TStart then
                            I_v := i;
                        end if;
                    end loop;

                    if I_v >= 0 then
                        T_v := L_v.TMidSync - TbBus_v.sentGet(0, I_v).TRef;
                        check_value(T_v >= 4 us, ERROR, "case " & to_string(f) &
                                    ": next command the gap after the last word of RT 5: " & to_string(T_v));
                    end if;
                    -- Decision times: one word too few and the status word alone 21.0 us after the event of the last
                    -- word, one too many 2.0 us after the reference crossing of the last expected word (result written
                    -- a few cycles later)
                    if f = 14 or f = 15 or f = 25 then
                        T_v := 0 ns;

                        for i in 0 to TbMem_v.wrCount - 1 loop
                            if TbMem_v.wrAddr(i) = 256 * 16 + 8 then
                                T_v := TbMem_v.wrTime(i);
                            end if;
                        end loop;

                        if f = 14 or f = 25 then
                            K_v  := 3 when f = 14 else 0;
                            T2_v := TbBus_v.sentGet(0, K_v).TRef + 21 us +
                                    rxLatency(real(ClkFreqHz_g), SyncStages_g) * Period_c;
                        else
                            T2_v := TbBus_v.sentGet(0, 4).TRef + 2 us;
                        end if;
                        check_value(T_v >= T2_v and T_v <= T2_v + 40 * Period_c, ERROR,
                                    "case " & to_string(f) & ": decision time, result written " &
                                    to_string(T_v - T2_v) & " after the bound");
                    end if;
                end loop;

                TbRt_v.setFault(5, TbRtNoFault_c);
                -- An own echoed word is never taken as the status word: with the echo of the transceiver, the echo of
                -- the command to the absent RT 7 has two bits inverted (a valid word that comes in the response time),
                -- but it is the BC's own
                TbRt_v.setFault(5, TbRtNoFault_c);
                descSet(256, x"0000", tbCmd(7, '1', 31, 2));
                slotSet(0, 0, 256, false, true, 500);
                TbBus_v.clear;
                startBc;
                waitFrames(1);
                TbBus_v.setEcho(0, true, 400 ns);
                TbBus_v.setEchoFault(0, TbEchoFlipTwoBits, 0, 3);
                wait for 1 ms;
                pulse(TbCmdStop);
                wait for 500 us;
                TbBus_v.setEcho(0, false, 400 ns);
                TbBus_v.setEchoFault(0, TbEchoNone, 0, 0);
                checkResult(256, 1, 0, "own echoed word not taken as the status word");

            elsif run("test_no_retry") then
                logAligned("TC-BC-13 no automatic retries");
                profileInit(1);
                TbRt_v.setPresent(5, true);
                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(3000, 20));
                descSet(256, x"0000", tbCmd(5, '1', 3, 4));
                frameSet(0);
                slotSet(0, 0, 256, true);

                for f in 0 to 2 loop
                    F_v := (Kind => TbRtNoResp,
                            Arg => 0,
                            WordFault => TbFaultNone,
                            FaultBit => 0,
                            FaultTime => 0 ns,
                            Count => 1);
                    if f = 1 then
                        F_v.Kind := TbRtCountLow;
                    elsif f = 2 then
                        F_v := (Kind => TbRtWord,
                                Arg => 0,
                                WordFault => TbFaultParity,
                                FaultBit => 0,
                                FaultTime => 0 ns,
                                Count => 1);
                    end if;
                    TbRt_v.setFault(5, F_v);
                    N0_v := TbRt_v.msgCount;
                    runFrames(2);

                    -- One message per frame: the faulty one is not repeated, the next frame sends it once more
                    for k in 0 to 1 loop
                        check_value(msgsOf(tbCmd(5, '1', 3, 4), frameStart(k), frameStart(k) + 3000 us), 1, ERROR,
                                    "fault " & to_string(f) & ": one message in frame " & to_string(k));
                    end loop;

                    checkResult(256, 0, 4, "fault " & to_string(f) & ": next frame correct");
                end loop;

            elsif run("test_slots") then
                logAligned("TC-BC-14 untimed and timed slots, skipped slots, list ends");
                profileInit(2);
                TbRt_v.setPresent(5, true);
                TbCfgProfile   <= "01";
                TbCfgFrames    <= std_logic_vector(to_unsigned(2, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(4000, 20));
                -- Frame 0: timed slot at 100 us, two untimed slots back to back, two skipped slots, timed slots at
                -- 500 us and at the latest start the frame guard allows (mode code 19: worst case 80.5 us and 2 cycles
                -- before the latch window at 3800 us: 3718 us); frame 1: no list (only the synchronization message)
                descSet(256, x"0000", tbCmd(5, '1', 31, 2));
                descSet(257, x"0000", tbCmd(5, '1', 31, 18));
                descSet(258, x"0000", tbCmd(5, '1', 31, 19));
                -- On demand without a request and a service request condition that is false: skipped
                descSet(259, x"0080", tbCmd(5, '1', 31, 2));
                descSet(260, x"0040", tbCmd(5, '1', 31, 16));
                descSet(261, x"0000", tbCmd(6, '1', 31, 2));
                descSet(263, x"0000", tbCmd(31, '1', 31, 1));
                descSet(264, x"0000", tbCmd(5, '1', 31, 2));
                frameSet(0);
                frameSet(1, false);
                slotSet(0, 0, 256, false, true, 100);
                slotSet(0, 1, 263, false);
                slotSet(0, 2, 264, false);
                slotSet(0, 3, 259, false);
                slotSet(0, 4, 260, false);
                slotSet(0, 5, 257, false, true, 500);
                slotSet(0, 6, 258, true, true, 3718);
                -- After the last slot: not executed
                slotSet(0, 7, 261, true);
                TbBus_v.clear;
                runFrames(2);
                T_v := rxWord(0, CmdFs_c, 0).TMidSync;
                check_value(rxWord(0, tbCmd(5, '1', 31, 2), 0).TMidSync - T_v, 100 us, ERROR, "timed slot at 100 us");
                -- Untimed slots back to back at the gap: after the status word of RT 5 (0 to 2 cycles longer), after
                -- the BC's own word (exact)
                T2_v := rxWord(0, tbCmd(31, '1', 31, 1), 0).TMidSync - TbBus_v.sentGet(0, 0).TRef;
                check_value(T2_v >= 4 us and T2_v <= 4 us + 2 * Period_c, ERROR,
                            "untimed slot the gap after the status word: " & to_string(T2_v));
                check_value(rxWord(0, tbCmd(5, '1', 31, 2), 1).TMidSync - rxWord(0, tbCmd(31, '1', 31, 1), 0).TRef,
                            4 us, ERROR, "untimed slot the gap after the word of the BC");
                check_value(rxWord(0, tbCmd(5, '1', 31, 18), 0).TMidSync - T_v, 500 us, ERROR,
                            "timed slot at 500 us after two skipped slots");
                check_value(rxWord(0, tbCmd(5, '1', 31, 19), 0).TMidSync - T_v, 3718 us, ERROR,
                            "timed slot at the latest start");
                checkResult(258, 0, 1, "timed slot at the latest start");
                check_value(findTx(0, tbCmd(6, '1', 31, 2), 0), -1, ERROR, "no message after the last slot");
                check_value(TbMem_v.hostRead(259 * 16 + 8), ResInit_c, ERROR, "skipped slot: result unchanged");
                check_value(TbMem_v.hostRead(260 * 16 + 8), ResInit_c, ERROR, "skipped slot: result unchanged");
                check_value(TbMem_v.hostRead(260 * 16 + 11), x"0000", ERROR, "skipped slot: count unchanged");
                -- Frame 1 without a list: no word after its synchronization message until the stop
                K_v := findTx(0, CmdFs_c, 1);
                check_value(K_v >= 0 and TbBus_v.rxCount(0) = K_v + 2, ERROR, "frame without messages");

                -- Late timed slot: a message of 32 words before a slot at 300 us; started the gap after the status
                -- word of the message before, result bit 13, event "late"
                profileInit(1);
                TbCfgFrames <= std_logic_vector(to_unsigned(1, 9));
                descSet(262, x"0000", tbCmd(5, '0', 1, 0));
                descSet(256, x"0000", tbCmd(5, '1', 31, 2));
                bufSet(262, 0, 32, 16#2000#);
                frameSet(0);
                slotSet(0, 0, 262, false);
                slotSet(0, 1, 256, true, true, 300);
                TbBus_v.clear;
                runFrames(1);
                checkResult(256, 0, 0, "late timed slot sent");
                check_value(result(256)(13), '1', ERROR, "late timed slot: result bit 13");
                check_value(TbEv_v.count(TbEvLate) >= 1, ERROR, "late event");
                T2_v        := rxWord(0, tbCmd(5, '1', 31, 2), 0).TMidSync - TbBus_v.sentGet(0, 0).TRef;
                check_value(T2_v >= 4 us and T2_v <= 4 us + 2 * Period_c, ERROR,
                            "late timed slot the gap after the message before: " & to_string(T2_v));

                -- A list without a last flag: 256 slots, the last one (a broadcast mode command) executed, then the
                -- event "list end missing" (BC-PR-02)
                profileInit(1);
                descSet(259, x"0080", tbCmd(5, '1', 31, 2));
                descSet(263, x"0000", tbCmd(31, '1', 31, 1));
                frameSet(0);

                for i in 0 to 255 loop
                    if i = 255 then
                        slotSet(0, i, 263, false);
                    else
                        slotSet(0, i, 259, false);
                    end if;
                end loop;

                TbBus_v.clear;
                runFrames(1);
                check_value(TbEv_v.count(TbEvListEnd) >= 1, ERROR, "list end event");
                checkResult(263, 0, 0, "slot 256 executed");

            elsif run("test_conditions") then
                logAligned("TC-BC-15 service request condition and slots on demand");
                profileInit(2);
                TbRt_v.setPresent(5, true);
                TbRt_v.setPresent(6, true);
                TbRt_v.setVector(5, x"5016");
                TbRt_v.setVector(6, x"6016");
                TbRt_v.setStatusBits(5, x"0100");
                TbRt_v.setStatusBits(6, x"0100");
                TbCfgFrames    <= std_logic_vector(to_unsigned(2, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(3000, 20));
                -- Frame 0: mode code 2 to RT 5, then mode code 16 to RT 5 on its service request (same frame), mode
                -- code 2 to RT 6; frame 1: mode code 16 to RT 6 on its service request from the status table
                descSet(256, x"0000", tbCmd(5, '1', 31, 2));
                descSet(257, x"0040", tbCmd(5, '1', 31, 16));
                descSet(258, x"0000", tbCmd(6, '1', 31, 2));
                descSet(259, x"0040", tbCmd(6, '1', 31, 16));
                frameSet(0);
                frameSet(1);
                slotSet(0, 0, 256, false);
                slotSet(0, 1, 257, false);
                slotSet(0, 2, 258, true);
                slotSet(1, 0, 259, true);
                runFrames(2);
                checkResult(257, 0, 1, "mode code 16 after a service request in the same frame");
                checkResult(259, 0, 1, "mode code 16 after a service request from the status table");
                -- Without the service request bit: skipped, the words the BC writes unchanged (marked)
                TbRt_v.setStatusBits(5, x"0000");

                for w in 8 to 14 loop
                    TbMem_v.bcInit(257 * 16 + w, std_logic_vector(to_unsigned(16#A50# + w, 16)));
                end loop;

                runFrames(2);

                -- Word 13 is the latch word of the walk
                for w in 8 to 14 loop
                    next when w = 13;
                    check_value(TbMem_v.hostRead(257 * 16 + w), std_logic_vector(to_unsigned(16#A50# + w, 16)), ERROR,
                                "skipped without SR: word " & to_string(w) & " unchanged");
                end loop;

                -- On demand: a request during frame S is sent once in frame S+1 (BC-SL-04, BC-LA-02)
                profileInit(1);
                TbCfgFrames <= std_logic_vector(to_unsigned(1, 9));
                descSet(260, x"0080", tbCmd(5, '1', 31, 2));
                frameSet(0);
                slotSet(0, 0, 260, true, true, 1000);
                TbEv_v.clear;
                startBc;
                waitFrames(2);
                -- Request during frame S (before its slot at 1000 us)
                wait for 100 us;
                TbMem_v.hostWrite(260 * 16 + 0, x"0180");
                waitFrames(3);
                wait for 1500 us;
                pulse(TbCmdStop);
                wait for 1 ms;
                K_v := TbEv_v.count(TbEvFrameSync);
                check_value(msgsOf(tbCmd(5, '1', 31, 2), frameStart(1), frameStart(2)), 0, ERROR, "not sent in frame S");
                check_value(msgsOf(tbCmd(5, '1', 31, 2), frameStart(2), frameStart(3)), 1, ERROR, "sent in frame S+1");
                check_value(msgsOf(tbCmd(5, '1', 31, 2), frameStart(3), now), 0, ERROR, "not sent again");
                check_value(TbMem_v.hostRead(260 * 16 + 14), x"0001", ERROR, "done count");
                -- Two requests in one frame: one message
                TbMem_v.hostWrite(260 * 16 + 0, x"0380");
                T_v := now;
                runFrames(3);
                check_value(msgsOf(tbCmd(5, '1', 31, 2), T_v, now), 1, ERROR, "one message for two requests");

                -- A request whose message is not sent stays (transmitter of bus B not enabled in frame S+1, code 8):
                -- the message goes in the next frame that has the slot, and the done count then equals the request
                -- count
                profileInit(1);
                descSet(261, x"0081", tbCmd(5, '1', 31, 2));
                frameSet(0);
                slotSet(0, 0, 261, true, true, 1000);
                TbEv_v.clear;
                startBc;
                waitFrames(2);
                wait for 100 us;
                TbMem_v.hostWrite(261 * 16 + 0, x"0181");
                wait for frameStart(1) + 2500 us - now;
                TbCfgBusEn <= "01";
                waitFrames(1);
                wait for frameStart(2) + 1500 us - now;
                checkResult(261, 8, 0, "request in a frame without the transmitter");
                check_value(result(261)(14), '1', ERROR, "request in a frame without the transmitter: not sent");
                check_value(TbMem_v.hostRead(261 * 16 + 14), x"0000", ERROR,
                            "request in a frame without the transmitter: done count unchanged");
                TbCfgBusEn <= "11";
                waitFrames(2);
                wait for 1500 us;
                pulse(TbCmdStop);
                wait for 1 ms;
                check_value(msgsOf(tbCmd(5, '1', 31, 2), frameStart(2), frameStart(3)), 0, ERROR,
                            "not sent in the frame without the transmitter");
                check_value(msgsOf(tbCmd(5, '1', 31, 2), frameStart(3), frameStart(4)), 1, ERROR,
                            "sent in the next frame");
                check_value(msgsOf(tbCmd(5, '1', 31, 2), frameStart(4), now), 0, ERROR, "not sent again");
                check_value(TbMem_v.hostRead(261 * 16 + 14), x"0001", ERROR, "done count after the message");

                -- The same descriptor in two consecutive slots: the second is fetched before the results of the first
                -- are written and takes them over (BC-DX-02, BC-SL-04). RT to BC: the first execution without a
                -- response (code 1, nothing published), the second publishes the buffer that was not published, with
                -- the message count incremented once
                profileInit(1);

                for k in 0 to 3 loop
                    TbRt_v.setWord(5, '1', 3, k, std_logic_vector(to_unsigned(16#3300# + k, 16)));
                end loop;

                descSet(262, x"0000", tbCmd(5, '1', 3, 4));
                frameSet(0);
                slotSet(0, 0, 262, false);
                slotSet(0, 1, 262, true);
                TbRt_v.setFault(5, (Kind => TbRtNoResp, Arg => 0, WordFault => TbFaultNone, FaultBit => 0,
                                    FaultTime => 0 ns, Count => 1));
                T_v := now;
                runFrames(1);
                TbRt_v.setFault(5, TbRtNoFault_c);
                check_value(msgsOf(tbCmd(5, '1', 3, 4), T_v, now), 2, ERROR, "same descriptor twice: two executions");
                checkResult(262, 0, 4, "same descriptor twice, the first without a response");
                check_value(result(262)(6), '1', ERROR, "same descriptor twice: buffer 1 published");
                check_value(TbMem_v.hostRead(262 * 16 + 11), x"0001", ERROR, "same descriptor twice: message count 1");

                for k in 0 to 3 loop
                    check_value(TbMem_v.hostRead(bufOf(262) + 4 + k), std_logic_vector(to_unsigned(16#3300# + k, 16)),
                                ERROR, "same descriptor twice: data word " & to_string(k));
                end loop;

                -- On demand: one request, the second slot takes the done count the first wrote and is skipped
                descSet(263, x"0080", tbCmd(5, '1', 31, 2));
                slotSet(0, 0, 263, false);
                slotSet(0, 1, 263, true);
                TbEv_v.clear;
                startBc;
                waitFrames(2);
                wait for 100 us;
                TbMem_v.hostWrite(263 * 16 + 0, x"0180");
                waitFrames(2);
                wait for 1500 us;
                pulse(TbCmdStop);
                wait for 1 ms;
                check_value(msgsOf(tbCmd(5, '1', 31, 2), frameStart(0), now), 1, ERROR,
                            "on demand in two consecutive slots: one message");
                check_value(TbMem_v.hostRead(263 * 16 + 14), x"0001", ERROR, "on demand in two consecutive slots: done count");

            elsif run("test_wrap_around") then
                logAligned("TC-BC-24 data wrap-around");
                profileInit(1);
                TbRt_v.setPresent(5, true);
                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(4000, 20));

                for t in 0 to 2 loop
                    K_v  := 1 when t = 0 else 17 when t = 1 else 32;
                    descSet(256, x"0000", tbCmd(5, '0', 30, K_v mod 32));
                    descSet(257, x"0000", tbCmd(5, '1', 30, K_v mod 32));
                    bufSet(256, 0, K_v, 16#3000# + 64 * t);
                    frameSet(0);
                    slotSet(0, 0, 256, false);
                    slotSet(0, 1, 257, true);
                    runFrames(1);
                    checkResult(257, 0, K_v, "wrap-around " & to_string(K_v));
                    N0_v := 1 when result(257)(6) = '1' else 0;

                    for k in 0 to K_v - 1 loop
                        check_value(TbMem_v.hostRead(bufOf(257) + K_v * N0_v + k),
                                    std_logic_vector(to_unsigned(16#3000# + 64 * t + k, 16)), ERROR,
                                    "wrap-around word " & to_string(k));
                    end loop;

                end loop;

            elsif run("test_transmitter") then
                logAligned("TC-BC-22 transmitter not available, fail-safe release");
                profileInit(1);
                TbRt_v.setPresent(5, true);
                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(3000, 20));
                descSet(256, x"0000", tbCmd(5, '1', 31, 2));
                descSet(257, x"0001", tbCmd(5, '1', 3, 1));
                frameSet(0);
                slotSet(0, 0, 256, false);
                slotSet(0, 1, 257, true);

                -- Bus A disabled, shut down, cut by the fail-safe timer (Stat_TxEn(0) = '0'): the message on bus A not
                -- sent (code 8), the message on bus B sent
                for c in 0 to 2 loop
                    TbMem_v.bcInit(256 * 16 + 8, ResInit_c);
                    TbMem_v.bcInit(257 * 16 + 8, ResInit_c);
                    if c = 0 then
                        TbCfgBusEn <= "10";
                    elsif c = 1 then
                        pulse(TbSdSet(0));
                    else
                        TbForceTxOff <= "01";
                    end if;
                    TbBus_v.clear;
                    runFrames(1);
                    TbCfgBusEn   <= "11";
                    TbForceTxOff <= "00";
                    checkResult(256, 8, 0, "bus A not available " & to_string(c));
                    check_value(result(256)(14), '1', ERROR, "bus A not available " & to_string(c) & ": not sent");
                    check_value(findTx(0, tbCmd(5, '1', 31, 2), 0), -1, ERROR,
                                "bus A not available " & to_string(c) & ": no command");
                    checkResult(257, 0, 1, "bus B " & to_string(c));
                    check_value(findTx(1, tbCmd(5, '1', 3, 1), 0) >= 0, ERROR, "bus B " & to_string(c) & ": sent");
                end loop;

                -- The shutdown released: bus A again
                pulse(TbSdClr(0));
                TbMem_v.bcInit(256 * 16 + 8, ResInit_c);
                runFrames(1);
                checkResult(256, 0, 0, "bus A after the release of the shutdown");

                -- A transmission that ends after an underrun or an abort (results forced at the codec output): code 8
                for c in 0 to 1 loop
                    TbMem_v.bcInit(256 * 16 + 8, ResInit_c);
                    TbMem_v.bcInit(257 * 16 + 8, ResInit_c);
                    TbEv_v.clear;
                    startBc;
                    waitFrames(1);
                    TbForceTxResult <= "01" when c = 0 else "10";
                    wait for 2500 us;
                    TbForceTxResult <= "00";
                    pulse(TbCmdStop);
                    wait for 1 ms;
                    checkResult(256, 8, 0, "message on bus A, result " & to_string(c + 1));
                    checkResult(257, 8, 0, "message on bus B, result " & to_string(c + 1));
                end loop;

                -- Release of the fail-safe state per bus: Fs_Clr of that bus only
                TbEv_v.clear;
                startBc;
                pulse(TbCmdFsClr(0));
                wait for 2 * Period_c;
                pulse(TbCmdFsClr(1));
                wait for 2 * Period_c;
                pulse(TbCmdStop);
                wait for 1 ms;
                check_value(TbEv_v.count(TbEvFsClr), 2, ERROR, "two Fs_Clr");
                check_value(TbEv_v.get(TbEvFsClr, 0).Data(1 downto 0), "01", ERROR, "Fs_Clr of bus A only");
                check_value(TbEv_v.get(TbEvFsClr, 1).Data(1 downto 0), "10", ERROR, "Fs_Clr of bus B only");

                -- Transmitter of bus A disabled during a BC to RT message of 32 data words (timed at 1000 us, the bus
                -- disabled 300 us after its start): code 8, the words after it not on the bus
                profileInit(1);
                descSet(258, x"0000", tbCmd(5, '0', 1, 0));
                bufSet(258, 0, 32, 16#6600#);
                frameSet(0);
                slotSet(0, 0, 258, true, true, 1000);
                TbBus_v.clear;
                TbEv_v.clear;
                startBc;
                waitFrames(1);
                wait for frameStart(0) + 1300 us - now;
                TbCfgBusEn <= "10";
                wait for 500 us;
                TbCfgBusEn <= "11";
                wait for 500 us;
                pulse(TbCmdStop);
                wait for 1 ms;
                check_value(result(258)(3 downto 0), x"8", ERROR, "transmitter disabled during the message: code 8");
                check_value(result(258)(14), '0', ERROR, "transmitter disabled during the message: started");
                K_v        := findTx(0, tbCmd(5, '0', 1, 0), 0);
                N0_v       := 0;
                if K_v >= 0 then

                    for i in K_v + 1 to TbBus_v.rxCount(0) - 1 loop
                        exit when TbBus_v.rxGet(0, i).Sync = '1';
                        N0_v := N0_v + 1;
                    end loop;

                end if;
                check_value(K_v >= 0 and N0_v < 32, ERROR,
                            "transmitter disabled during the message: " & to_string(N0_v) & " data words on the bus");

            elsif run("test_profile") then
                logAligned("TC-BC-18 profile check");
                profileInit(1);
                TbRt_v.setPresent(5, true);
                TbRt_v.setPresent(6, true);
                TbRt_v.setStatusBits(5, x"0100");
                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(8000, 20));
                -- 256 to 269, 275 and 276: refused in the ECSS profile, one per rule of architecture section 7 (the
                -- time message rules in TC-BC-19); 270 to 274: allowed counterparts. Word 2 of mode codes 20 and 21
                -- selects the transmitter of bus B. 269 is a broadcast transmit command to subaddress 29, which only the
                -- rule for transmit commands refuses (the broadcast rule exempts the time message subaddress).
                descSet(256, x"0000", tbCmd(5, '1', 31, 0));
                descSet(257, x"0000", tbCmd(5, '1', 31, 3));
                descSet(258, x"0000", tbCmd(5, '1', 31, 19));
                descSet(259, x"0000", tbCmd(5, '0', 31, 20), x"0001");
                descSet(260, x"0000", tbCmd(5, '0', 31, 21), x"0001");
                descSet(261, x"0000", tbCmd(5, '1', 31, 9));
                descSet(262, x"0000", tbCmd(5, '1', 31, 17));
                descSet(263, x"0000", tbCmd(5, '1', 31, 16));
                descSet(264, x"0000", tbCmd(5, '1', 0, 2));
                descSet(265, x"0000", tbCmd(5, '0', 8, 1));
                descSet(266, x"0004", tbCmd(5, '0', 2, 1), tbCmd(6, '1', 3, 1));
                descSet(267, x"0000", tbCmd(31, '0', 1, 1));
                descSet(268, x"0000", tbCmd(31, '1', 31, 2));
                descSet(269, x"0000", tbCmd(31, '1', 29, 1));
                descSet(270, x"0000", tbCmd(5, '1', 31, 2));
                descSet(271, x"0000", tbCmd(5, '0', 1, 1));
                descSet(272, x"0000", tbCmd(31, '0', 29, 3));
                descSet(273, x"0040", tbCmd(5, '1', 31, 16));
                descSet(274, x"0000", tbCmd(31, '1', 31, 1));
                descSet(275, x"0004", tbCmd(5, '0', 2, 1), tbCmd(31, '1', 3, 1));
                descSet(276, x"0000", tbCmd(5, '0', 31, 22), x"0016");
                bufSet(265, 0, 1, 16#0000#);
                bufSet(267, 0, 1, 16#0000#);
                bufSet(271, 0, 1, 16#0000#);
                bufSet(272, 0, 3, 16#0000#);
                frameSet(0);

                for d in 256 to 276 loop
                    slotSet(0, d - 256, d, d = 276);
                end loop;

                -- ECSS profile, and the values "11" and (without AllowOpenProfile_g) "10", which select it: refused
                -- with code 11, the not sent bit, the event "not sent" and a record each
                for p in 0 to 2 loop
                    TbCfgProfile <= "00" when p = 0 else "11" when p = 1 else "10";
                    if p = 2 and AllowOpenProfile_g then
                        exit;
                    end if;

                    for d in 256 to 276 loop
                        TbMem_v.bcInit(d * 16 + 8, ResInit_c);
                    end loop;

                    runFrames(1);
                    K2_v := 0;

                    for d in 256 to 276 loop
                        W_v := result(d);
                        if d <= 269 or d >= 275 then
                            check_value(W_v(3 downto 0), x"B", ERROR, "ECSS refuses " & to_string(d));
                            check_value(W_v(14), '1', ERROR, "ECSS: not sent " & to_string(d));
                            -- Record of the refusal: command word, code, not sent
                            if K2_v < TbEv_v.count(TbEvLogPush) then
                                N0_v  := 16#0800# + 8 * to_integer(unsigned(TbEv_v.get(TbEvLogPush, K2_v).Data(7 downto 0)));
                                Rd1_v := TbMem_v.hostRead(N0_v);
                                Rd2_v := TbMem_v.hostRead(d * 16 + 1);
                                check_value(Rd1_v, Rd2_v, ERROR, "record of " & to_string(d) & ": command word");
                                check_value(TbMem_v.hostRead(N0_v + 2)(3 downto 0), x"B", ERROR,
                                            "record of " & to_string(d) & ": code");
                                check_value(TbMem_v.hostRead(N0_v + 7)(9), '1', ERROR,
                                            "record of " & to_string(d) & ": not sent");
                            end if;
                            K2_v := K2_v + 1;
                        else
                            check_value(W_v(3 downto 0), x"0", ERROR, "ECSS sends " & to_string(d));
                            check_value(W_v(14), '0', ERROR, "ECSS: sent " & to_string(d));
                        end if;
                    end loop;

                    check_value(TbEv_v.count(TbEvNotSent), 16, ERROR, "a not sent event per refusal");
                    check_value(TbEv_v.count(TbEvLogPush), 16, ERROR, "a record per refusal");
                end loop;

                -- MIL profile: reserved, wrong T/R bit, broadcast other than the broadcast mode commands (also the
                -- time message) refused; the formats and mode codes ECSS refuses sent
                TbCfgProfile <= "01";

                for d in 256 to 276 loop
                    TbMem_v.bcInit(d * 16 + 8, ResInit_c);
                end loop;

                runFrames(1);

                for d in 256 to 276 loop
                    W_v  := result(d);
                    Ok_v := d = 261 or d = 262 or d = 267 or d = 268 or d = 269 or d = 272 or d = 275 or d = 276;
                    if Ok_v then
                        check_value(W_v(3 downto 0), x"B", ERROR, "MIL refuses " & to_string(d));
                        check_value(W_v(14), '1', ERROR, "MIL: not sent " & to_string(d));
                    else
                        check_value(W_v(3 downto 0), x"0", ERROR, "MIL sends " & to_string(d));
                        check_value(W_v(14), '0', ERROR, "MIL: sent " & to_string(d));
                    end if;
                end loop;

                check_value(TbEv_v.count(TbEvNotSent), 8, ERROR, "MIL: a not sent event per refusal");

                -- Open profile (AllowOpenProfile_g = true): every message sent with the formats of architecture section
                -- 6.2: a reserved mode code and a mode code 17 with T/R = '1' without word 2, a reserved mode code 22
                -- with T/R = '0' with word 2, a broadcast transmit command expecting nothing (the next command the gap
                -- after it)
                if AllowOpenProfile_g then
                    TbCfgProfile <= "10";

                    for d in 256 to 276 loop
                        TbMem_v.bcInit(d * 16 + 8, ResInit_c);
                    end loop;

                    TbBus_v.clear;
                    runFrames(1);

                    for d in 256 to 276 loop
                        check_value(result(d)(14), '0', ERROR, "open profile sends " & to_string(d));
                        check_value(result(d)(3 downto 0) /= x"F", ERROR, "open profile: result of " & to_string(d));
                    end loop;

                    check_value(rxWord(0, tbCmd(5, '1', 31, 9), 0, 1).Sync, '1', ERROR,
                                "reserved mode code 9: no word 2");
                    check_value(rxWord(0, tbCmd(5, '1', 31, 17), 0, 1).Sync, '1', ERROR,
                                "mode code 17 with T/R = 1: no word 2");
                    L_v := rxWord(0, tbCmd(5, '0', 31, 22), 0, 1);
                    check_value(L_v.Sync = '0' and L_v.Data = x"0016", ERROR, "reserved mode code 22: word 2");
                    T_v := rxWord(0, tbCmd(31, '1', 29, 1), 0).TRef;
                    check_value(rxWord(0, tbCmd(31, '1', 29, 1), 0, 1).TMidSync - T_v, 4 us, ERROR,
                                "broadcast transmit command: nothing expected, next command after the gap");
                end if;

                -- Rules of MIL Table I per mode code and the formats of the RT to RT transfer, refused by the ECSS and
                -- the MIL profile: 256 a mode code with T/R = '0' other than 17, 20 and 21; 257, 258 mode codes 20 and 21
                -- with T/R = '1'; 259 to 262 the broadcast mode codes 0, 16, 18 and 19; 263 to 267 RT to RT transfers
                -- with command word 1 a transmit command, command word 2 a receive command, command word 2 to
                -- subaddress 0 or 31, both to the same RT (MIL 4.3.3.6.3); 268 the RT to RT bit with a mode command;
                -- 269 a correct RT to RT transfer, sent by MIL. The terminals of the RT to RT transfers (9, 10) are
                -- absent, so that the open profile sends them without a collision.
                profileInit(1);
                descSet(256, x"0000", tbCmd(5, '0', 31, 2));
                descSet(257, x"0000", tbCmd(5, '1', 31, 20));
                descSet(258, x"0000", tbCmd(5, '1', 31, 21));
                descSet(259, x"0000", tbCmd(31, '1', 31, 0));
                descSet(260, x"0000", tbCmd(31, '1', 31, 16));
                descSet(261, x"0000", tbCmd(31, '1', 31, 18));
                descSet(262, x"0000", tbCmd(31, '1', 31, 19));
                descSet(263, x"0004", tbCmd(9, '1', 2, 1), tbCmd(10, '1', 3, 1));
                descSet(264, x"0004", tbCmd(9, '0', 2, 1), tbCmd(10, '0', 3, 1));
                descSet(265, x"0004", tbCmd(9, '0', 2, 1), tbCmd(10, '1', 0, 1));
                descSet(266, x"0004", tbCmd(9, '0', 2, 1), tbCmd(10, '1', 31, 1));
                descSet(267, x"0004", tbCmd(9, '0', 2, 1), tbCmd(9, '1', 3, 1));
                descSet(268, x"0004", tbCmd(5, '1', 31, 2), tbCmd(6, '1', 3, 1));
                descSet(269, x"0004", tbCmd(9, '0', 2, 1), tbCmd(10, '1', 3, 1));
                frameSet(0);

                for d in 256 to 269 loop
                    slotSet(0, d - 256, d, d = 269);
                end loop;

                for p in 0 to 2 loop
                    next when p = 2 and not AllowOpenProfile_g;
                    TbCfgProfile <= "00" when p = 0 else "01" when p = 1 else "10";

                    for d in 256 to 269 loop
                        TbMem_v.bcInit(d * 16 + 8, ResInit_c);
                    end loop;

                    TbBus_v.clear;
                    runFrames(1);

                    for d in 256 to 269 loop
                        W_v := result(d);
                        if p = 2 or (p = 1 and d = 269) then
                            check_value(W_v(14), '0', ERROR, "profile " & to_string(p) & " sends " & to_string(d));
                            check_value(W_v(3 downto 0) /= x"F", ERROR,
                                        "profile " & to_string(p) & ": result of " & to_string(d));
                        else
                            check_value(W_v(3 downto 0), x"B", ERROR, "profile " & to_string(p) & " refuses " & to_string(d));
                            check_value(W_v(14), '1', ERROR, "profile " & to_string(p) & ": not sent " & to_string(d));
                        end if;
                    end loop;

                    K_v := 14 when p = 0 else 13 when p = 1 else 0;
                    check_value(TbEv_v.count(TbEvNotSent), K_v, ERROR,
                                "profile " & to_string(p) & ": a not sent event per refusal");
                    if p < 2 then
                        check_value(findTx(0, tbCmd(5, '1', 31, 2), 0), -1, ERROR,
                                    "profile " & to_string(p) & ": RT to RT bit with a mode command not on the bus");
                    else
                        -- Open profile: the mode command alone, as by command word 1 (architecture section 6.2)
                        check_value(rxWord(0, tbCmd(5, '1', 31, 2), 0, 1).Data /= tbCmd(6, '1', 3, 1), ERROR,
                                    "open profile: RT to RT bit with a mode command, no command word 2");
                        checkResult(268, 0, 0, "open profile: RT to RT bit with a mode command");
                        check_value(TbMem_v.hostRead(268 * 16 + 9)(15 downto 11), "00101", ERROR,
                                    "open profile: RT to RT bit with a mode command, status word of RT 5");
                    end if;
                end loop;

            elsif run("test_time_message") then
                logAligned("TC-BC-19 time message rules");
                profileInit(8);
                TbRt_v.setPresent(5, true);
                TbCfgTimeSync    <= '1';
                TbCfgTickSrc     <= '1';
                TbCfgFrames      <= std_logic_vector(to_unsigned(8, 9));
                TbCfgFrameTime   <= std_logic_vector(to_unsigned(2000, 20));
                TbCfgTsDelay     <= std_logic_vector(to_unsigned(100, 16));
                TbCfgTickTimeout <= std_logic_vector(to_unsigned(20000, 24));
                -- Word counts and P-fields; frames 4 (8 ms after frame 0), 5 (10 ms), 6, 7 (index above N-2)
                descSet(256, x"0000", tbCmd(31, '0', 29, 3));
                descSet(257, x"0000", tbCmd(31, '0', 29, 3));
                descSet(258, x"0000", tbCmd(31, '0', 29, 3));
                descSet(259, x"0000", tbCmd(31, '0', 29, 4));
                descSet(260, x"0000", tbCmd(31, '0', 29, 4));
                descSet(261, x"0000", tbCmd(31, '0', 29, 5));
                descSet(262, x"0000", tbCmd(31, '0', 29, 4));
                descSet(263, x"0000", tbCmd(31, '0', 29, 3));
                descSet(264, x"0000", tbCmd(5, '0', 29, 3));

                for d in 256 to 264 loop
                    bufSet(d, 0, 5, 16#0000#);
                end loop;

                TbMem_v.hostWrite(bufOf(259), x"0001");
                TbMem_v.hostWrite(bufOf(260), x"0002");
                TbMem_v.hostWrite(bufOf(261), x"0003");
                TbMem_v.hostWrite(bufOf(262), x"0003");
                TbMem_v.hostWrite(bufOf(263), x"0100");
                frameSet(4);
                frameSet(5);
                frameSet(6);
                frameSet(7);
                slotSet(4, 0, 256, true);
                slotSet(5, 0, 257, true);
                slotSet(6, 0, 259, false);
                slotSet(6, 1, 260, false);
                slotSet(6, 2, 261, false);
                slotSet(6, 3, 262, false);
                slotSet(6, 4, 263, false);
                slotSet(6, 5, 264, true);
                slotSet(7, 0, 258, true);
                TbEv_v.clear;
                startBc;
                pulse(TbCmdTick);
                waitFrames(8);
                wait for 1 ms;
                pulse(TbCmdStop);
                wait for 1 ms;
                checkResult(256, 11, 0, "frame 4, 8 ms after frame 0");
                checkResult(257, 0, 3, "frame 5, 10 ms after frame 0");
                checkResult(258, 11, 0, "frame 7, index above N-2");
                checkResult(259, 0, 4, "one fine octet");
                checkResult(260, 0, 4, "two fine octets");
                checkResult(261, 0, 5, "three fine octets");
                checkResult(262, 11, 0, "word count not matching the P-field");
                checkResult(263, 11, 0, "upper byte of word 0 not zero");
                checkResult(264, 0, 3, "time message to one RT");
                -- Before the first tick: frame 5 (8 ms after the start) refused, frame 6 (10 ms) sent
                profileInit(8);
                descSet(257, x"0000", tbCmd(31, '0', 29, 3));
                descSet(259, x"0000", tbCmd(31, '0', 29, 3));
                bufSet(257, 0, 3, 16#0000#);
                bufSet(259, 0, 3, 16#0000#);
                frameSet(5);
                frameSet(6);
                slotSet(5, 0, 257, true);
                slotSet(6, 0, 259, true);
                runFrames(6);
                checkResult(257, 11, 0, "before the first tick: 8 ms after the start");
                checkResult(259, 0, 3, "before the first tick: 10 ms after the start");
                -- Without time synchronization: no window
                TbCfgTimeSync <= '0';
                profileInit(8);
                descSet(258, x"0000", tbCmd(31, '0', 29, 3));
                bufSet(258, 0, 3, 16#0000#);
                frameSet(7);
                slotSet(7, 0, 258, true);
                runFrames(8);
                checkResult(258, 0, 3, "no window without time synchronization");
                -- Data word 0 of the latched transmit buffer (control word bit 3 = 1: buffer B): 256 with buffer A not
                -- valid (upper byte not zero) and buffer B valid is sent with the words of buffer B; 257 with buffer A
                -- valid and buffer B not valid is refused
                profileInit(8);
                descSet(256, x"0008", tbCmd(31, '0', 29, 3));
                descSet(257, x"0008", tbCmd(31, '0', 29, 3));
                bufSet(256, 0, 3, 16#0100#);
                bufSet(256, 1, 3, 16#0000#);
                bufSet(257, 0, 3, 16#0000#);
                bufSet(257, 1, 3, 16#0100#);
                frameSet(0);
                slotSet(0, 0, 256, false);
                slotSet(0, 1, 257, true);
                TbBus_v.clear;
                runFrames(1);
                checkResult(256, 0, 3, "data word 0 of buffer B valid");
                check_value(result(256)(6), '1', ERROR, "data word 0 of buffer B valid: buffer B sent");

                for k in 0 to 2 loop
                    check_value(rxWord(0, tbCmd(31, '0', 29, 3), 0, k + 1).Data, std_logic_vector(to_unsigned(k, 16)),
                                ERROR, "data word 0 of buffer B valid: word " & to_string(k));
                end loop;

                checkResult(257, 11, 0, "data word 0 of buffer B not valid");
                check_value(findTx(0, tbCmd(31, '0', 29, 3), 1), -1, ERROR, "data word 0 of buffer B not valid: not sent");

            elsif run("test_role_protection") then
                logAligned("TC-BC-02 role copies and the error injection");
                profileInit(1);
                TbRt_v.setPresent(5, true);
                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(4000, 20));
                -- A message of 32 words, a message to an absent RT, a timed slot late in the frame
                descSet(256, x"0000", tbCmd(5, '0', 1, 0));
                descSet(257, x"0000", tbCmd(6, '1', 1, 4));
                descSet(258, x"0000", tbCmd(5, '1', 31, 2));
                bufSet(256, 0, 32, 16#2000#);
                frameSet(0);
                slotSet(0, 0, 256, false);
                slotSet(0, 1, 257, false);
                slotSet(0, 2, 258, true, true, 3000);
                -- On demand without a request: skipped (the long list of the latch walk below)
                descSet(259, x"0080", tbCmd(5, '1', 31, 2));
                -- Inactive: the copies are complementary again in the next cycle, a start two cycles later works
                -- (BC-RO-04)
                pulse(TbRoleFlip);
                wait for 3 * Period_c;
                check_value(TbStatActive, '0', ERROR, "inactive after the injection");
                check_value(TbEv_v.count(TbEvRoleErr), 1, ERROR, "role error event");
                startBc;
                pulse(TbCmdStop);
                wait for 100 us;
                check_value(TbStatActive, '0', ERROR, "stopped after the start following the injection");

                -- Injection at four points of a frame: transmitting, waiting for a response, waiting for a timed
                -- slot, during the latch walk of a list of 256 slots
                for p in 0 to 3 loop
                    if p = 3 then
                        slotSet(0, 2, 258, false, true, 3000);

                        for i in 3 to 255 loop
                            slotSet(0, i, 259, i = 255);
                        end loop;

                    end if;
                    TbEv_v.clear;
                    startBc;
                    waitFrames(1);
                    T_v  := frameStart(0);
                    T2_v := T_v + 300 us when p = 0 else T_v + 770 us when p = 1 else T_v + 2000 us when p = 2 else
                            T_v + 3801 us;
                    if p = 3 then
                        -- Memory requests from the start of the latch window on: the walk is running
                        wait for T_v + 3799 us - now;
                        K2_v := TbMem_v.rdCount + TbMem_v.wrCount;
                    end if;
                    wait for T2_v - now;
                    wait until rising_edge(TbClk);
                    if p = 3 then
                        check_value(TbMem_v.rdCount + TbMem_v.wrCount > K2_v, ERROR, "latch walk running");
                    end if;
                    N0_v       := TbBus_v.rxCount(0);
                    T2_v       := now;
                    TbRoleFlip <= '1';
                    wait until rising_edge(TbClk);
                    TbRoleFlip <= '0';
                    wait until rising_edge(TbClk);
                    check_value(TbStatActive, '0', ERROR, "point " & to_string(p) & ": inactive at once");
                    check_value(TbStatState, "00", ERROR, "point " & to_string(p) & ": state inactive");
                    K_v        := TbMem_v.rdCount + TbMem_v.wrCount;
                    wait for 2 ms;
                    check_value(TbBus_v.rxCount(0), N0_v, ERROR, "point " & to_string(p) & ": no further word");
                    check_value(TbMem_v.rdCount + TbMem_v.wrCount, K_v, ERROR,
                                "point " & to_string(p) & ": no further memory request");
                    check_value(TbEv_v.count(TbEvRoleErr), 1, ERROR, "point " & to_string(p) & ": role error");
                    if p = 0 then
                        -- The transmission ends within the word in progress
                        check_value(TbEv_v.count(TbEvTxAbort) >= 1, ERROR, "transmission aborted");
                        L_v.TEnd := TbBus_v.txnGet(0, TbBus_v.txnCount(0) - 1).TEnd;
                        check_value(L_v.TEnd - T2_v <= 20 us + (TxLatency_c + 2) * Period_c, ERROR,
                                    "transmission aborted within the word: " & to_string(L_v.TEnd - T2_v));
                    end if;
                end loop;

                -- A new start works
                runFrames(1);
                checkResult(258, 0, 0, "after the role errors");

                -- Injection during the latch walk while the memory makes every request wait one cycle, at four
                -- consecutive cycles: a read request not yet taken is withdrawn and never returns, so it must leave the
                -- count of the reads in flight; the next start runs its frame with every message
                TbMem_v.setWait(TbWaitAlways);

                for k in 0 to 3 loop
                    startBc;

                    for i in 1 to 300 + k loop
                        wait until rising_edge(TbClk);
                    end loop;

                    TbRoleFlip <= '1';
                    wait until rising_edge(TbClk);
                    TbRoleFlip <= '0';
                    wait for 100 us;
                    check_value(TbStatActive, '0', ERROR, "walk with waits, injection " & to_string(k) & ": inactive");
                end loop;

                TbMem_v.setWait(TbWaitNone);

                -- Slots 0 and 1 run in the first 1500 us of the frame (slot 2 is timed at 3000 us)
                for d in 256 to 257 loop
                    TbMem_v.bcInit(d * 16 + 8, ResInit_c);
                end loop;

                runFrames(1);
                checkResult(256, 0, 32, "after the injections with a read waiting, slot 0");
                checkResult(257, 1, 0, "after the injections with a read waiting, slot 1");

            elsif run("test_stop") then
                logAligned("TC-BC-03 stop command");
                profileInit(2);
                TbRt_v.setPresent(5, true);
                TbRt_v.setPresent(6, true);
                TbCfgFrames    <= std_logic_vector(to_unsigned(2, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(4000, 20));
                descSet(256, x"0000", tbCmd(5, '0', 1, 0));
                descSet(257, x"0000", tbCmd(6, '1', 31, 2));
                bufSet(256, 0, 32, 16#2000#);
                frameSet(0);
                slotSet(0, 0, 256, false);
                slotSet(0, 1, 257, true, true, 3000);

                -- Stop while transmitting (the message completes), while waiting for a timed start (at once), while
                -- waiting for a response (the response completes, or the time-out ends the message), between frames
                -- in the latch window (at once): the result of the message in progress is written
                for p in 0 to 4 loop
                    TbEv_v.clear;
                    TbBus_v.clear;
                    TbMem_v.bcInit(257 * 16 + 8, ResInit_c);
                    if p = 3 then
                        TbRt_v.setFault(6, (Kind => TbRtNoResp, Arg => 0, WordFault => TbFaultNone, FaultBit => 0,
                                            FaultTime => 0 ns, Count => 0));
                    else
                        TbRt_v.setFault(6, TbRtNoFault_c);
                    end if;
                    N0_v := to_integer(unsigned(TbMem_v.hostRead(256 * 16 + 11)));
                    startBc;
                    waitFrames(1);
                    T_v  := frameStart(0) + 300 us when p = 0 else frameStart(0) + 1800 us when p = 1 else
                            frameStart(0) + 3025 us when p <= 3 else frameStart(0) + 3900 us;
                    wait for T_v - now;
                    pulse(TbCmdStop);
                    T_v  := now;
                    wait until rising_edge(TbClk);
                    if p = 0 or p = 2 or p = 3 then
                        check_value(TbStatState, "11", ERROR, "point " & to_string(p) & ": stopping");
                    end if;
                    wait for 1 ms;
                    check_value(TbStatActive, '0', ERROR, "point " & to_string(p) & ": stopped");
                    check_value(TbEv_v.count(TbEvStopped), 1, ERROR, "point " & to_string(p) & ": stopped event");
                    check_value(to_integer(unsigned(TbMem_v.hostRead(256 * 16 + 11))), N0_v + 1, ERROR,
                                "point " & to_string(p) & ": first message completed");
                    -- No transmission starts after the stop
                    check_value(TbBus_v.txnGet(0, TbBus_v.txnCount(0) - 1).TStart < T_v, ERROR,
                                "point " & to_string(p) & ": no message after the stop");
                    if p = 1 then
                        check_value(result(257), ResInit_c, ERROR, "point 1: timed message not sent");
                    elsif p = 2 or p = 4 then
                        checkResult(257, 0, 0, "point " & to_string(p) & ": response completed");
                    elsif p = 3 then
                        checkResult(257, 1, 0, "point 3: time-out");
                    end if;
                end loop;

                TbRt_v.setFault(6, TbRtNoFault_c);
                -- A restart begins a new frame cycle: frame number 0 first
                TbBus_v.clear;
                TbMem_v.bcInit(257 * 16 + 8, ResInit_c);
                runFrames(2);
                check_value(rxWord(0, CmdFs_c, 0, 1).Data(7 downto 0), x"00", ERROR, "restart with frame number 0");
                checkResult(257, 0, 0, "after the restart");

                -- A stop while the slots of a list are fetched and refused one after the other (reserved mode code 9,
                -- code 11, no message on the bus): the BC stops at once, without executing the slot it was fetching.
                -- The stop sweeps cycle by cycle over more than two slot periods (memory without wait cycles): the slots
                -- with a result are the first ones of the list, each refused, the BC is inactive 2 us after the stop,
                -- and a later stop finds at least as many slots decided
                profileInit(1);
                TbMem_v.setWait(TbWaitNone);
                TbCfgLogErrors <= '0';
                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                frameSet(0);

                for i in 0 to 31 loop
                    descSet(256 + i, x"0000", tbCmd(5, '1', 31, 9));
                    slotSet(0, i, 256 + i, i = 31);
                end loop;

                I_v := 0;

                for k in 0 to 63 loop

                    for i in 0 to 31 loop
                        TbMem_v.bcInit((256 + i) * 16 + 8, ResInit_c);
                    end loop;

                    TbBus_v.clear;
                    TbEv_v.clear;
                    startBc;

                    while TbEv_v.count(TbEvFrameSync) = 0 loop
                        wait until rising_edge(TbClk);
                    end loop;

                    -- 1 us after the end of the frame synchronization message (its command word starts txLatency
                    -- cycles after the frame start output), then k cycles
                    wait for frameStart(0) + TxLatency_c * Period_c + 41 us - now;
                    wait until rising_edge(TbClk);

                    for c in 1 to k loop
                        wait until rising_edge(TbClk);
                    end loop;

                    pulse(TbCmdStop);
                    wait for 2 us;
                    check_value(TbStatActive, '0', ERROR, "stop " & to_string(k) & " cycles into the list: inactive");
                    check_value(TbEv_v.count(TbEvStopped), 1, ERROR, "stop " & to_string(k) & ": stopped event");
                    check_value(TbBus_v.rxCount(0), 2, ERROR, "stop " & to_string(k) & ": no message");
                    K_v := 0;

                    for i in 0 to 31 loop
                        W_v := result(256 + i);
                        if W_v = ResInit_c then
                            exit;
                        end if;
                        check_value(W_v(3 downto 0), x"B", ERROR, "stop " & to_string(k) & ": slot " & to_string(i) &
                                                                  " refused");
                        K_v := i + 1;
                    end loop;

                    for i in K_v to 31 loop
                        check_value(result(256 + i), ResInit_c, ERROR,
                                    "stop " & to_string(k) & ": slot " & to_string(i) & " not executed");
                    end loop;

                    check_value(K_v >= 1 and K_v < 32 and K_v >= I_v, ERROR,
                                "stop " & to_string(k) & ": " & to_string(K_v) & " slots decided");
                    I_v := K_v;
                end loop;

                -- A frame start while the slots of the list before are decided one after the other: the frame starts
                -- at most 3 cycles late, with the event "late" exactly when it is late, and the rest of that list is
                -- not executed (user guide section 6.12). Time synchronization, N = 2: in the first frame (index 1) mode
                -- code 2 to RT 5, then 31 slots with mode code 2 to RT 6. A tick 70 us into the frame, during the first
                -- message, makes the 31 slots not sent (code 10, frame guard) one after the other once that message has
                -- ended, and frame 0 is due 24 us after the tick, while they are decided. The response time of RT 5
                -- sweeps cycle by cycle over more than two slot periods (memory without wait cycles), so that the frame
                -- start meets every cycle of the decision of a slot. The slots with a result are the first ones of the
                -- list, not more for a later response; the message of frame 0 (mode code 2 to RT 6) is sent
                profileInit(2);
                TbMem_v.setWait(TbWaitNone);
                TbCfgTimeSync    <= '1';
                TbCfgTickSrc     <= '1';
                TbCfgFrames      <= std_logic_vector(to_unsigned(2, 9));
                TbCfgFrameTime   <= std_logic_vector(to_unsigned(2000, 20));
                TbCfgTsDelay     <= std_logic_vector(to_unsigned(24, 16));
                TbCfgTickTimeout <= std_logic_vector(to_unsigned(20000, 24));
                descSet(256, x"0000", tbCmd(5, '1', 31, 2));
                descSet(288, x"0000", tbCmd(6, '1', 31, 2));
                frameSet(0);
                slotSet(0, 0, 288, true);
                frameSet(1);
                slotSet(1, 0, 256, false);

                for i in 1 to 31 loop
                    descSet(256 + i, x"0000", tbCmd(6, '1', 31, 2));
                    slotSet(1, i, 256 + i, i = 31);
                end loop;

                I_v    := 31;
                Tmax_v := 0 ns;

                for k in 0 to 63 loop
                    TbRt_v.setRespTime(5, 8 us + k * Period_c);

                    for i in 0 to 32 loop
                        TbMem_v.bcInit((256 + i) * 16 + 8, ResInit_c);
                    end loop;

                    TbBus_v.clear;
                    TbEv_v.clear;
                    startBc;

                    while TbEv_v.count(TbEvFrameSync) = 0 loop
                        wait until rising_edge(TbClk);
                    end loop;

                    wait for frameStart(0) + 70 us - now;
                    wait until rising_edge(TbClk);
                    TbCmdTick <= '1';
                    T_v       := now;
                    wait until rising_edge(TbClk);
                    TbCmdTick <= '0';
                    wait for 200 us;
                    pulse(TbCmdStop);
                    wait for 100 us;
                    T2_v      := TbEv_v.get(TbEvFrameSync, 1).T - (T_v + 24 us + TickLatCmd_c * Period_c);
                    Tmax_v    := maximum(Tmax_v, T2_v);
                    check_value(T2_v >= 0 ns and T2_v <= 3 * Period_c, ERROR,
                                "response " & to_string(k) & ": frame 0 at most 3 cycles late: " & to_string(T2_v));
                    check_value(TbEv_v.count(TbEvLate) = 1, T2_v > 0 ns, ERROR,
                                "response " & to_string(k) & ": late event exactly when late");
                    check_value(TbEv_v.get(TbEvFrameSync, 1).Data(7 downto 0), x"00", ERROR,
                                "response " & to_string(k) & ": frame 0");
                    checkResult(256, 0, 0, "response " & to_string(k) & ": the message during the tick");
                    checkResult(288, 0, 0, "response " & to_string(k) & ": the list of frame 0");
                    K_v       := 0;

                    for i in 1 to 31 loop
                        W_v := result(256 + i);
                        if W_v = ResInit_c then
                            exit;
                        end if;
                        check_value(W_v(3 downto 0), x"A", ERROR, "response " & to_string(k) & ": slot " & to_string(i) &
                                                                  " not sent");
                        K_v := i;
                    end loop;

                    for i in K_v + 1 to 31 loop
                        check_value(result(256 + i), ResInit_c, ERROR,
                                    "response " & to_string(k) & ": slot " & to_string(i) & " not executed");
                    end loop;

                    check_value(K_v >= 1 and K_v < 31 and K_v <= I_v, ERROR,
                                "response " & to_string(k) & ": " & to_string(K_v) & " slots decided");
                    I_v := K_v;
                end loop;

                log(ID_SEQUENCER, "frame start during the decisions of a list: at most " & to_string(Tmax_v / Period_c) &
                                  " cycles late");

            elsif run("test_tick_faults") then
                logAligned("TC-BC-06 missing and early ticks");
                profileInit(8);
                TbRt_v.setPresent(5, true);
                TbRt_v.setPresent(6, true);
                TbCfgTimeSync    <= '1';
                TbCfgTickSrc     <= '1';
                TbCfgFrames      <= std_logic_vector(to_unsigned(8, 9));
                TbCfgFrameTime   <= std_logic_vector(to_unsigned(2000, 20));
                TbCfgTsDelay     <= std_logic_vector(to_unsigned(100, 16));
                TbCfgTickTimeout <= std_logic_vector(to_unsigned(17000, 24));
                -- Lists of index 0 (mode code 2 to RT 5) and 1 (mode code 2 to RT 6)
                descSet(256, x"0000", tbCmd(5, '1', 31, 2));
                descSet(257, x"0000", tbCmd(6, '1', 31, 2));
                frameSet(0);
                frameSet(1);
                slotSet(0, 0, 256, true);
                slotSet(1, 0, 257, true);
                TbBus_v.clear;
                TbEv_v.clear;
                startBc;
                wait until rising_edge(TbClk);
                TbCmdTick <= '1';
                T_v       := now;
                wait until rising_edge(TbClk);
                TbCmdTick <= '0';
                -- Frames 0 to 7, then the tick is missing: the last frame ends 17 ms after the tick; frames 8, 9 and
                -- 10 follow every D with the lists of index 0, 1 and 2 (BC-TK-04)
                waitFrames(12);
                check_value(TbEv_v.count(TbEvTickMissing), 1, ERROR, "one tick missing event");
                K_v := findTx(0, CmdTsm_c, 0);
                check_value(K_v >= 0, ERROR, "frame 0");
                if K_v >= 0 then
                    T2_v := TbBus_v.rxGet(0, K_v).TMidSync;

                    for i in 8 to 10 loop
                        N0_v := findAfter(0, CmdFs_c, K_v, i - 1);
                        check_value(N0_v >= 0, ERROR, "frame " & to_string(i));
                        if N0_v >= 0 then
                            check_value(TbBus_v.rxGet(0, N0_v + 1).Data, std_logic_vector(to_unsigned(i, 16)), ERROR,
                                        "frame " & to_string(i) & ": number");
                            T_v := TbBus_v.rxGet(0, N0_v).TMidSync - T2_v;
                            if i = 8 then
                                -- 17 ms after the tick, the delay of 100 us before frame 0; then the latch walk
                                check_value(T_v >= 16900 us and T_v <= 16910 us, ERROR,
                                            "last frame ends at the tick time-out: " & to_string(T_v));
                                K2_v := N0_v;
                            else
                                check_value(T_v - (TbBus_v.rxGet(0, K2_v).TMidSync - T2_v), (i - 8) * 2000 us, ERROR,
                                            "frame " & to_string(i) & " every D after frame 8");
                            end if;
                        end if;
                    end loop;

                end if;
                -- The lists of index 0 and 1 in frames 0 and 8, and 1 and 9
                check_value(findTx(0, tbCmd(5, '1', 31, 2), 1) >= 0 and findTx(0, tbCmd(5, '1', 31, 2), 2) < 0, ERROR,
                            "list of index 0 in frames 0 and 8");
                check_value(findTx(0, tbCmd(6, '1', 31, 2), 1) >= 0 and findTx(0, tbCmd(6, '1', 31, 2), 2) < 0, ERROR,
                            "list of index 1 in frames 1 and 9");
                -- The next tick starts frame 0 again: the delay after it, number 0, not early
                wait until rising_edge(TbClk);
                TbEv_v.clear;
                TbCmdTick <= '1';
                T_v       := now;
                wait until rising_edge(TbClk);
                TbCmdTick <= '0';
                waitFrames(1);
                check_value(TbEv_v.get(TbEvFrameSync, 0).T - T_v, 100 us + TickLatCmd_c * Period_c, ERROR,
                            "frame 0 the delay after the next tick");
                check_value(TbEv_v.get(TbEvFrameSync, 0).Data(7 downto 0), x"00", ERROR, "frame 0 again");
                check_value(TbEv_v.count(TbEvTickEarly), 0, ERROR, "a tick after the time-out is not early");
                -- Early tick in frame 2 of 8: cycle cut, event, frame 0 the delay after it; a second tick 50 us later,
                -- before the time synchronization message of the first: ignored, event (BC-TK-05)
                waitFrames(2);
                TbEv_v.clear;
                N0_v      := TbBus_v.rxCount(0);
                wait until rising_edge(TbClk);
                TbCmdTick <= '1';
                T_v       := now;
                wait until rising_edge(TbClk);
                TbCmdTick <= '0';
                wait for 50 us;
                pulse(TbCmdTick);
                waitFrames(2);
                check_value(TbEv_v.count(TbEvTickEarly), 2, ERROR, "early tick events");
                check_value(TbEv_v.get(TbEvFrameSync, 0).T - T_v, 100 us + TickLatCmd_c * Period_c, ERROR,
                            "frame 0 the delay after the first early tick");
                check_value(TbBus_v.rxGet(0, N0_v).Data, CmdTsm_c, ERROR, "cycle cut: frame 0 next");
                check_value(TbEv_v.get(TbEvFrameSync, 1).T - TbEv_v.get(TbEvFrameSync, 0).T, 2000 us, ERROR,
                            "frame 1 D after frame 0");
                pulse(TbCmdStop);
                wait for 100 us;

                -- Tick time-out shorter than the end of frame 7: frame 7 ends D after its start
                TbCfgTickTimeout <= std_logic_vector(to_unsigned(15000, 24));
                TbBus_v.clear;
                TbEv_v.clear;
                startBc;
                pulse(TbCmdTick);
                waitFrames(10);
                pulse(TbCmdStop);
                wait for 100 us;
                K_v              := findTx(0, CmdTsm_c, 0);
                if K_v >= 0 then
                    N0_v := findAfter(0, CmdFs_c, K_v, 6);
                    I_v  := findAfter(0, CmdFs_c, K_v, 7);
                    check_value(N0_v >= 0 and I_v >= 0, ERROR, "frames 7 and 8");
                    if N0_v >= 0 and I_v >= 0 then
                        T_v := TbBus_v.rxGet(0, I_v).TMidSync - TbBus_v.rxGet(0, N0_v).TMidSync;
                        check_value(T_v >= 2000 us and T_v <= 2010 us, ERROR,
                                    "frame 7 lasts D with a shorter tick time-out: " & to_string(T_v));
                    end if;
                end if;

                -- After a stop the ticks have no effect (BC-RO-02): stopped in frame 1 of 8 of a synchronized cycle, a
                -- tick raises no early tick event, and the tick time-out of the last tick raises no missing tick event;
                -- the next start runs frames from number 1 and, without a tick, raises no missing tick event either
                TbCfgTickTimeout <= std_logic_vector(to_unsigned(4000, 24));
                TbEv_v.clear;
                startBc;
                pulse(TbCmdTick);
                waitFrames(2);
                pulse(TbCmdStop);
                wait for 100 us;
                check_value(TbStatActive, '0', ERROR, "ticks after a stop: stopped");
                TbBus_v.clear;
                TbEv_v.clear;
                pulse(TbCmdTick);
                wait for 5 ms;
                check_value(TbEv_v.count(TbEvTickEarly), 0, ERROR, "tick after a stop: no early tick event");
                check_value(TbEv_v.count(TbEvTickMissing), 0, ERROR, "tick time-out after a stop: no missing tick event");
                check_value(TbEv_v.count(TbEvFrame), 0, ERROR, "tick after a stop: no frame");
                check_value(TbBus_v.rxCount(0) + TbBus_v.rxCount(1), 0, ERROR, "tick after a stop: no word");
                startBc;
                wait for 5 ms;
                check_value(TbEv_v.get(TbEvFrameSync, 0).Data(7 downto 0), x"01", ERROR,
                            "start after ticks while inactive: frames from number 1");
                check_value(TbEv_v.count(TbEvTickMissing), 0, ERROR,
                            "start after ticks while inactive: no missing tick event without a tick");
                pulse(TbCmdStop);
                wait for 100 us;

                -- A tick during the latch walk of a list of 256 slots (index 2, descriptor 259 with buffer B and request
                -- count 5 selected): the reads of that walk still in flight are dropped, and the walk of frame 0
                -- latches its own descriptor 258 (buffer A, request count 0), whose message sends buffer A
                -- (BC-LA-01, BC-TK-02). Four tick times across the walk
                profileInit(3);
                TbCfgFrames      <= std_logic_vector(to_unsigned(3, 9));
                TbCfgTickTimeout <= std_logic_vector(to_unsigned(20000, 24));
                descSet(258, x"0000", tbCmd(5, '0', 1, 2));
                descSet(259, x"0508", tbCmd(6, '1', 31, 2));
                bufSet(258, 0, 2, 16#A000#);
                bufSet(258, 1, 2, 16#B000#);
                frameSet(0);
                frameSet(2);
                slotSet(0, 0, 258, true);

                for i in 0 to 255 loop
                    slotSet(2, i, 259, i = 255);
                end loop;

                for t in 0 to 3 loop
                    TbMem_v.bcInit(258 * 16 + 8, ResInit_c);
                    TbMem_v.bcInit(258 * 16 + 13, x"FFFF");
                    TbBus_v.clear;
                    TbEv_v.clear;
                    startBc;
                    waitFrames(1);
                    wait for frameStart(0) + 1800 us + 2 us + t * 1300 ns - now;
                    wait until rising_edge(TbClk);
                    TbCmdTick <= '1';
                    T_v       := now;
                    wait until rising_edge(TbClk);
                    TbCmdTick <= '0';
                    watchReplaced(0, 2, 259, 500 us, "tick " & to_string(t) & " during the walk");
                    pulse(TbCmdStop);
                    wait for 100 us;
                    check_value(TbMem_v.hostRead(258 * 16 + 13), x"0000", ERROR,
                                "tick " & to_string(t) & " during the walk: latch word of frame 0");
                    checkResult(258, 0, 2, "tick " & to_string(t) & " during the walk: message of frame 0");

                    for k in 0 to 1 loop
                        W_v := std_logic_vector(to_unsigned(16#A000# + k, 16));
                        check_value(rxWord(0, tbCmd(5, '0', 1, 2), 0, k + 1).Data, W_v, ERROR,
                                    "tick " & to_string(t) & " during the walk: buffer A word " & to_string(k));
                    end loop;

                    check_value(TbEv_v.get(TbEvFrameSync, 1).T - T_v, 100 us + TickLatCmd_c * Period_c, ERROR,
                                "tick " & to_string(t) & " during the walk: frame 0 on time");
                end loop;

            elsif run("test_latch") then
                logAligned("TC-BC-16 latch of the transmit data at the end of the frame");
                profileInit(1);
                TbRt_v.setPresent(5, true);
                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(3000, 20));

                -- Three descriptors of one frame, slots at 1000, 1200, 1400 us; buffer 0 selected
                for d in 256 to 258 loop
                    descSet(d, x"0000", tbCmd(5, '0', d - 255, 2));
                    bufSet(d, 0, 2, 16#A000# + 16 * (d - 256));
                end loop;

                frameSet(0);
                slotSet(0, 0, 256, false, true, 1000);
                slotSet(0, 1, 257, false, true, 1200);
                slotSet(0, 2, 258, true, true, 1400);
                TbBus_v.clear;
                TbEv_v.clear;
                startBc;
                waitFrames(2);
                -- Frame S (frame 1): the host writes the free buffer 1 and switches the selection of all three before
                -- their slots
                wait for 100 us;

                for d in 256 to 258 loop
                    bufSet(d, 1, 2, 16#B000# + 16 * (d - 256));
                    TbMem_v.hostWrite(d * 16, x"0008");
                end loop;

                -- Switch back during the latch window of frame S + 1 (from 2800 us)
                waitFrames(1);
                wait for frameStart(2) + 2850 us - now;

                for d in 256 to 258 loop
                    TbMem_v.hostWrite(d * 16, x"0000");
                end loop;

                waitFrames(3);
                wait for 1500 us;
                pulse(TbCmdStop);
                wait for 1 ms;

                -- Data words of each message on the bus: frames 0 and 1 (S) buffer 0, frames 2 (S + 1) and 3 buffer 1
                -- (the switch back came in the latch window of frame 2), frames 4 and 5 buffer 0
                for d in 256 to 258 loop

                    for f in 0 to 5 loop
                        K_v := findTx(0, tbCmd(5, '0', d - 255, 2), f);
                        check_value(K_v >= 0, ERROR, "message of " & to_string(d) & " in frame " & to_string(f));
                        if K_v >= 0 then
                            W_v := x"A000" when f <= 1 or f >= 4 else x"B000";

                            for k in 0 to 1 loop
                                check_value(TbBus_v.rxGet(0, K_v + 1 + k).Data,
                                            std_logic_vector(unsigned(W_v) + 16 * (d - 256) + k), ERROR,
                                            "data word " & to_string(k) & " of " & to_string(d) & " in frame " &
                                            to_string(f));
                            end loop;

                        end if;
                    end loop;

                end loop;

                check_value(result(256)(6), '0', ERROR, "buffer of the last frame");

                -- 256 slots in the list of frame index 0, one slot in the list of index 1 (N = 2, the list of index 1
                -- after the 256 slots): the latch walk of frame 2 is complete before its start with a latch time of
                -- 200 us; with 20 us frame 2 starts late (below 38.4 MHz), frame 3 on its nominal time
                profileInit(2);
                TbCfgFrames <= std_logic_vector(to_unsigned(2, 9));
                descSet(259, x"0080", tbCmd(5, '1', 31, 2));
                frameSet(0);

                for i in 0 to 255 loop
                    slotSet(0, i, 259, i = 255);
                end loop;

                TbMem_v.hostWrite(FrameTab_c + 1, '1' & "00" & std_logic_vector(to_unsigned(List_c + 64 * 8, 13)));
                slotSet(8, 0, 259, true);

                for c in 0 to 1 loop
                    TbCfgLatchTime <= std_logic_vector(to_unsigned(200 - 180 * c, 10));
                    TbBus_v.clear;
                    runFrames(4);
                    T_v            := rxWord(0, CmdFs_c, 2).TMidSync - rxWord(0, CmdFs_c, 0).TMidSync;
                    check_value(rxWord(0, CmdFs_c, 1).TMidSync - rxWord(0, CmdFs_c, 0).TMidSync, 3000 us, ERROR,
                                "latch time " & to_string(200 - 180 * c) & " us: frame 1 (one slot) on time");
                    if c = 1 and 3 * 256 * Period_c > 20 us then
                        check_value(TbEv_v.count(TbEvLate) >= 1, ERROR, "frame late with a latch time of 20 us");
                        check_value(T_v > 6000 us, ERROR, "frame 2 late with a latch time of 20 us");
                    else
                        check_value(TbEv_v.count(TbEvLate), 0, ERROR,
                                    "latch time " & to_string(200 - 180 * c) & " us: no late frame");
                        check_value(T_v, 6000 us, ERROR,
                                    "latch time " & to_string(200 - 180 * c) & " us: frame 2 on time");
                    end if;
                    check_value(rxWord(0, CmdFs_c, 3).TMidSync - rxWord(0, CmdFs_c, 0).TMidSync, 9000 us, ERROR,
                                "latch time " & to_string(200 - 180 * c) & " us: frame 3 on its nominal time");
                end loop;

                TbCfgLatchTime <= std_logic_vector(to_unsigned(200, 10));

            elsif run("test_frame_guard") then
                logAligned("TC-BC-17 frame guard and the busy line");
                -- Frame 2k + s: format k, ending 1 us or more before (s = 0) or after (s = 1) the latch window at
                -- 1900 us (D = 2000 us, latch time 100 us); MIL profile for the RT to RT transfer
                profileInit(14);
                TbRt_v.setPresent(5, true);
                TbRt_v.setPresent(6, true);
                TbCfgProfile   <= "01";
                TbCfgFrames    <= std_logic_vector(to_unsigned(14, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(2000, 20));
                TbCfgLatchTime <= std_logic_vector(to_unsigned(100, 10));

                for k in 0 to 6 loop
                    guardSlot(2 * k, k, 0, 18, 4);
                    guardSlot(2 * k + 1, k, 1, 18, 4);
                end loop;

                TbBus_v.clear;
                TbEv_v.clear;
                startBc;
                waitFrames(15);
                pulse(TbCmdStop);
                wait for 1 ms;

                for k in 0 to 6 loop
                    checkResult(256 + 2 * k, 0, guardWords(k), "format " & to_string(k) & " ends before the latch window");
                    checkResult(256 + 2 * k + 1, 10, 0, "format " & to_string(k) & " would end in the latch window");
                    check_value(result(256 + 2 * k + 1)(14), '1', ERROR, "format " & to_string(k) & " not sent");
                end loop;

                check_value(TbEv_v.count(TbEvNotSent), 7, ERROR, "seven not sent events");

                -- Every frame on time
                for i in 1 to 14 loop
                    check_value(rxWord(0, CmdFs_c, i).TMidSync - rxWord(0, CmdFs_c, i - 1).TMidSync, 2000 us, ERROR,
                                "frame " & to_string(i) & " on time");
                end loop;

                -- Time-out and gap at their lower bounds and at 30 us: mode code 2; the broadcast time message in the
                -- ECSS profile
                for c in 0 to 2 loop
                    K_v          := 14 when c = 0 else 30 when c = 1 else 18;
                    K2_v         := 4 when c = 0 else 30 when c = 1 else 4;
                    profileInit(2);
                    TbCfgFrames  <= std_logic_vector(to_unsigned(2, 9));
                    TbCfgProfile <= "01" when c <= 1 else "00";
                    N0_v         := 3 when c <= 1 else 7;
                    guardSlot(0, N0_v, 0, K_v, K2_v);
                    guardSlot(1, N0_v, 1, K_v, K2_v);
                    TbCfgTimeout <= std_logic_vector(to_unsigned(K_v * Pre_c, 16));
                    TbCfgGap     <= std_logic_vector(to_unsigned(K2_v * Pre_c, 16));
                    TbEv_v.clear;
                    wait until rising_edge(TbClk);
                    pulse(TbCmdStart);
                    waitFrames(3);
                    pulse(TbCmdStop);
                    wait for 1 ms;
                    checkResult(256, 0, guardWords(N0_v), "time-out " & to_string(K_v) & " us, gap " &
                                                          to_string(K2_v) & " us: ends before the latch window");
                    checkResult(257, 10, 0, "time-out " & to_string(K_v) & " us, gap " & to_string(K2_v) &
                                            " us: would end in the latch window");
                end loop;

                -- A slot that comes up with the gap elapsed and the line idle: A (mode code 2 to RT 5) sent early; B
                -- (the same, timed at 1860 us, worst-case end 1920.5 us) not sent while it waits, long after A; C
                -- (mode code 2 to RT 6, untimed) right after B with the same worst case: not sent either
                profileInit(1);
                TbCfgProfile   <= "00";
                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(2000, 20));
                TbCfgLatchTime <= std_logic_vector(to_unsigned(100, 10));
                descSet(256, x"0000", tbCmd(5, '1', 31, 2));
                descSet(257, x"0000", tbCmd(5, '1', 31, 2));
                descSet(258, x"0000", tbCmd(6, '1', 31, 2));
                frameSet(0);
                slotSet(0, 0, 256, false);
                slotSet(0, 1, 257, false, true, 1860);
                slotSet(0, 2, 258, true);
                TbBus_v.clear;
                TbEv_v.clear;
                startBc;
                waitFrames(1);
                wait for frameStart(0) + 1950 us - now;
                pulse(TbCmdStop);
                wait for 1 ms;
                checkResult(256, 0, 0, "slot A sent");
                checkResult(257, 10, 0, "timed slot B would end in the latch window");
                checkResult(258, 10, 0, "untimed slot C after B, gap elapsed: would end in the latch window");
                check_value(findTx(0, tbCmd(6, '1', 31, 2), 0), -1, ERROR, "slot C: no command on the bus");

                -- Busy line: the bus model keeps bus A active from 900 us of frame 0 to 5900 us, past the latest
                -- start of the message at 1000 us and past the latch window of frame 1 (5800 us); frame 2 on time with
                -- number 2 and the list of index 2 (one list per index: mode code 2 to RT 5, 6 and 7)
                profileInit(3);
                TbRt_v.setPresent(7, true);
                TbCfgProfile   <= "00";
                TbCfgFrames    <= std_logic_vector(to_unsigned(3, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(3000, 20));
                TbCfgLatchTime <= std_logic_vector(to_unsigned(200, 10));

                for f in 0 to 2 loop
                    descSet(256 + f, x"0000", tbCmd(5 + f, '1', 31, 2));
                    frameSet(f);
                end loop;

                slotSet(0, 0, 256, true, true, 1000);
                slotSet(1, 0, 257, true);
                slotSet(2, 0, 258, true);
                TbBus_v.clear;
                TbEv_v.clear;
                startBc;
                waitFrames(1);
                wait for frameStart(0) + 900 us - now;

                -- Five words of another terminal with 980 bits each after the parity bit, 1 us apart (too short for
                -- the idle time of the BC): 5005 us
                for w in 0 to 4 loop
                    TbBus_v.txPush(0, (Sync => '1', Data => x"0000", Gap => 1 us, StartAt => 0 ns,
                                       Fault => TbFaultExtra, FaultBit => 980, FaultTime => 0 ns, FaultTime2 => 0 ns,
                                       GlitchAt => -1 ns, GlitchLen => 0 ns, GlitchLevel => 0));
                end loop;

                waitFrames(1);
                wait for 500 us;
                pulse(TbCmdStop);
                wait for 1 ms;
                checkResult(256, 12, 0, "line busy until the latest start");
                -- Not sent, so not started late (result bit 13)
                check_value(result(256)(14), '1', ERROR, "line busy: not sent");
                check_value(result(256)(13), '0', ERROR, "line busy: not started late");
                check_value(TbEv_v.count(TbEvLate) >= 1, ERROR, "frame 1 without messages: late event");
                check_value(rxWord(0, CmdFs_c, 1).TMidSync - rxWord(0, CmdFs_c, 0).TMidSync, 6000 us, ERROR,
                            "frame 2 on time after the skipped frame 1");
                check_value(rxWord(0, CmdFs_c, 1, 1).Data(7 downto 0), x"02", ERROR, "frame 2: number 2");
                check_value(findTx(0, tbCmd(7, '1', 31, 2), 0) > findTx(0, CmdFs_c, 1), ERROR,
                            "frame 2: the list of index 2");
                check_value(findTx(0, tbCmd(6, '1', 31, 2), 0), -1, ERROR, "the list of the skipped frame 1 not sent");

                -- The line of bus A active over the nominal start of frame 1 (from 2700 us to 3300 us after frame 0) and
                -- idle long before its latch window: frame 1 starts late, after the line and the gap, with its list and
                -- the event "late"; frame 2 on its nominal time (BC-FR-08)
                profileInit(3);

                for f in 0 to 2 loop
                    descSet(256 + f, x"0000", tbCmd(5 + f, '1', 31, 2));
                    frameSet(f);
                    slotSet(f, 0, 256 + f, true);
                end loop;

                TbBus_v.clear;
                TbEv_v.clear;
                startBc;
                waitFrames(1);
                wait for frameStart(0) + 1000 us - now;
                TbBus_v.txPush(0, (Sync => '1', Data => x"0000", Gap => 0 ns, StartAt => frameStart(0) + 2700 us,
                                   Fault => TbFaultExtra, FaultBit => 580, FaultTime => 0 ns, FaultTime2 => 0 ns,
                                   GlitchAt => -1 ns, GlitchLen => 0 ns, GlitchLevel => 0));
                waitFrames(2);
                wait for 500 us;
                pulse(TbCmdStop);
                wait for 1 ms;
                check_value(TbEv_v.count(TbEvLate), 1, ERROR, "line active over a frame start: one late event");
                T_v := rxWord(0, CmdFs_c, 1).TMidSync - rxWord(0, CmdFs_c, 0).TMidSync;
                check_value(T_v > 3300 us and T_v < 3330 us, ERROR,
                            "line active over a frame start: frame 1 after the line: " & to_string(T_v));
                check_value(rxWord(0, CmdFs_c, 1, 1).Data(7 downto 0), x"01", ERROR,
                            "line active over a frame start: frame 1 number");
                check_value(findTx(0, tbCmd(6, '1', 31, 2), 0) > findTx(0, CmdFs_c, 1), ERROR,
                            "line active over a frame start: the list of frame 1");
                checkResult(257, 0, 0, "line active over a frame start: the message of frame 1");
                check_value(rxWord(0, CmdFs_c, 2).TMidSync - rxWord(0, CmdFs_c, 0).TMidSync, 6000 us, ERROR,
                            "line active over a frame start: frame 2 on its nominal time");

                -- Frame guard of the last frame of a synchronized cycle, whose latest end is the tick time-out: the
                -- remaining cycles to its latch window exceed 2^30 when Cfg_BcTickTimeout x ClkFreq_g does (from 65 MHz
                -- on) and saturate. The time-out is chosen so that the cycles less 2^30 would pass below the worst case
                -- of the slot (timed at 1000 us) about 500 us after the frame start: the slot is sent. Then the time-out
                -- at its bound 2^24 - 1 us (all configurations)
                for c in 0 to 1 loop
                    next when c = 0 and Pre_c < 65;
                    profileInit(2);
                    TbCfgProfile     <= "00";
                    TbCfgTimeSync    <= '1';
                    TbCfgTickSrc     <= '1';
                    TbCfgFrames      <= std_logic_vector(to_unsigned(2, 9));
                    TbCfgFrameTime   <= std_logic_vector(to_unsigned(2000, 20));
                    TbCfgLatchTime   <= std_logic_vector(to_unsigned(200, 10));
                    TbCfgTsDelay     <= std_logic_vector(to_unsigned(100, 16));
                    K_v              := 2 ** 30 / Pre_c + 500 + 100 + 2000 + 200 when c = 0 else 2 ** 24 - 1;
                    TbCfgTickTimeout <= std_logic_vector(to_unsigned(K_v, 24));
                    descSet(256, x"0000", tbCmd(5, '1', 31, 2));
                    frameSet(1);
                    slotSet(1, 0, 256, true, true, 1000);
                    TbEv_v.clear;
                    startBc;
                    pulse(TbCmdTick);
                    T_v              := now;
                    wait for T_v + 100 us + 2000 us + 1500 us - now;
                    pulse(TbCmdStop);
                    wait for 1 ms;
                    checkResult(256, 0, 0, "tick time-out " & to_string(K_v) & " us: slot of the last frame");
                    check_value(msgsOf(tbCmd(5, '1', 31, 2), T_v + 2100 us, now), 1, ERROR,
                                "tick time-out " & to_string(K_v) & " us: sent in the last frame");
                end loop;

            elsif run("test_event_log") then
                logAligned("TC-BC-20 event records and events");
                profileInit(2);
                TbRt_v.setPresent(5, true);
                TbRt_v.setPresent(6, true);
                -- MIL profile (RT to RT); two frames
                TbCfgProfile   <= "01";
                TbCfgFrames    <= std_logic_vector(to_unsigned(2, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(3000, 20));
                -- 256: record and interrupt; 257: record, 2 data words; 258: nothing; 259: an error (absent RT); 260:
                -- record, not sent (reserved mode code); 261: record, mode data word sent; 262: record, RT to RT; 263:
                -- record, broadcast, then 264 at the gap; 265 in frame 1: record with frame number 1
                descSet(256, x"0030", tbCmd(5, '1', 31, 2));
                descSet(257, x"0010", tbCmd(5, '0', 1, 2));
                descSet(258, x"0000", tbCmd(5, '1', 31, 2));
                descSet(259, x"0000", tbCmd(7, '1', 31, 2));
                descSet(260, x"0010", tbCmd(5, '1', 31, 9));
                descSet(261, x"0010", tbCmd(5, '0', 31, 17), x"0042");
                descSet(262, x"0014", tbCmd(5, '0', 2, 1), tbCmd(6, '1', 3, 1));
                descSet(263, x"0010", tbCmd(31, '1', 31, 1));
                descSet(264, x"0010", tbCmd(5, '1', 31, 2));
                descSet(265, x"0010", tbCmd(5, '1', 31, 2));
                bufSet(257, 0, 2, 16#4000#);
                frameSet(0);
                frameSet(1);

                for d in 256 to 264 loop
                    slotSet(0, d - 256, d, d = 264);
                end loop;

                slotSet(1, 0, 265, true);
                -- Time tag origin: microseconds of the harness
                wait until rising_edge(TbClk);
                T2_v           := now;
                I_v            := to_integer(unsigned(TbTimeTag));
                TbCfgLogErrors <= '1';
                TbBus_v.clear;
                runFrames(2);
                check_value(TbEv_v.count(TbEvLogPush), 9, ERROR, "nine records with the records of errors");

                -- Each record against the result of its message
                for r in 0 to 8 loop
                    K_v      := 256 when r = 0 else 257 when r = 1 else r + 257;
                    K2_v     := K_v;
                    E_v      := TbEv_v.get(TbEvLogPush, r);
                    N0_v     := 16#0800# + 8 * to_integer(unsigned(E_v.Data(7 downto 0)));
                    W_v      := result(K2_v);
                    Rd1_v    := TbMem_v.hostRead(N0_v);
                    Rd2_v    := TbMem_v.hostRead(K2_v * 16 + 1);
                    check_value(Rd1_v, Rd2_v, ERROR, "record of " & to_string(K2_v) & ": command word 1");
                    Rd1_v    := TbMem_v.hostRead(N0_v + 1);
                    Rd2_v    := TbMem_v.hostRead(K2_v * 16 + 9);
                    check_value(Rd1_v, Rd2_v, ERROR, "record of " & to_string(K2_v) & ": status word");
                    L_v.Data := TbMem_v.hostRead(N0_v + 2);
                    check_value(L_v.Data(4 downto 0), W_v(4 downto 0), ERROR,
                                "record of " & to_string(K2_v) & ": code and bus");
                    check_value(L_v.Data(6), W_v(5), ERROR, "record of " & to_string(K2_v) & ": exception");
                    check_value(L_v.Data(8), W_v(6), ERROR, "record of " & to_string(K2_v) & ": buffer");
                    check_value(L_v.Data(14 downto 9), W_v(12 downto 7), ERROR,
                                "record of " & to_string(K2_v) & ": data words");
                    Ok_v     := K2_v = 263;
                    check_value(L_v.Data(5) = '1', Ok_v, ERROR, "record of " & to_string(K2_v) & ": broadcast");
                    Ok_v     := K2_v = 262;
                    check_value(L_v.Data(7) = '1', Ok_v, ERROR, "record of " & to_string(K2_v) & ": RT to RT");
                    Ok_v     := K2_v = 256;
                    check_value(L_v.Data(15) = '1', Ok_v, ERROR, "record of " & to_string(K2_v) & ": interrupt");
                    check_value(E_v.Data(8) = '1', Ok_v, ERROR, "Log_Irq of " & to_string(K2_v));
                    -- Word 3: mode data word sent, the status word of the receiving RT; word 4: command word 2
                    W_v := x"0042" when K2_v = 261 else TbMem_v.hostRead(262 * 16 + 10) when K2_v = 262 else x"0000";
                    check_value(TbMem_v.hostRead(N0_v + 3), W_v, ERROR, "record of " & to_string(K2_v) & ": word 3");
                    W_v := tbCmd(6, '1', 3, 1) when K2_v = 262 else x"0000";
                    check_value(TbMem_v.hostRead(N0_v + 4), W_v, ERROR, "record of " & to_string(K2_v) & ": word 4");
                    -- Word 7: frame number, late, not sent, bit 15
                    W_v      := result(K2_v);
                    L_v.Data := TbMem_v.hostRead(N0_v + 7);
                    Ok_v     := K2_v = 265;
                    check_value(L_v.Data(7 downto 0) = x"01", Ok_v, ERROR, "record of " & to_string(K2_v) &
                                ": frame number");
                    check_value(L_v.Data(7 downto 1), "0000000", ERROR, "record of " & to_string(K2_v) &
                                ": frame number 0 or 1");
                    check_value(L_v.Data(15 downto 10), "100000", ERROR, "record of " & to_string(K2_v) & ": bit 15");
                    check_value(L_v.Data(9), W_v(14), ERROR, "record of " & to_string(K2_v) & ": not sent");
                    check_value(L_v.Data(8), W_v(13), ERROR, "record of " & to_string(K2_v) & ": late");
                    -- Time tag at the presentation of the command word (txLatency before its sync)
                    if K2_v /= 260 then
                        K_v   := 2 when K2_v = 264 else 3 when K2_v = 265 else 0;
                        L_v   := rxWord(0, TbMem_v.hostRead(K2_v * 16 + 1), K_v);
                        N0_v  := I_v + (L_v.TStart - TxLatency_c * Period_c - T2_v) / 1 us;
                        K_v   := 16#0800# + 8 * to_integer(unsigned(E_v.Data(7 downto 0)));
                        Rd1_v := TbMem_v.hostRead(K_v + 6);
                        Rd2_v := TbMem_v.hostRead(K_v + 5);
                        K_v   := 65536 * to_integer(unsigned(Rd1_v)) + to_integer(unsigned(Rd2_v));
                        check_value(K_v >= N0_v - 1 and K_v <= N0_v + 1, ERROR,
                                    "record of " & to_string(K2_v) & ": time tag " & to_string(K_v) & ", expected " &
                                    to_string(N0_v));
                    end if;
                    -- Log_Push after the last word of the record
                    K_v := 16#0800# + 8 * to_integer(unsigned(E_v.Data(7 downto 0))) + 7;
                    T_v := E_v.T + 1 ns;

                    for i in 0 to TbMem_v.wrCount - 1 loop
                        if TbMem_v.wrAddr(i) = K_v and TbMem_v.wrTime(i) <= E_v.T then
                            T_v := TbMem_v.wrTime(i);
                        end if;
                    end loop;

                    check_value(T_v <= E_v.T, ERROR, "Log_Push of " & to_string(K2_v) & " after the last record word");
                end loop;

                -- The message after the broadcast starts at the gap while the record of the broadcast is written
                K_v := findTx(0, tbCmd(31, '1', 31, 1), 0);
                if K_v >= 0 then
                    check_value(TbBus_v.rxGet(0, K_v + 1).TMidSync - TbBus_v.rxGet(0, K_v).TRef, 4 us, ERROR,
                                "next message at the gap during the record");
                end if;
                -- Without records of errors: only the records of the descriptors with the record enable
                TbCfgLogErrors <= '0';
                runFrames(2);
                check_value(TbEv_v.count(TbEvLogPush), 8, ERROR, "eight records without the records of errors");
                -- The frame start events with the frame number
                check_value(TbEv_v.get(TbEvFrame, 0).Data(7 downto 0), x"00", ERROR, "frame start event of frame 0");
                check_value(TbEv_v.get(TbEvFrame, 1).Data(7 downto 0), x"01", ERROR, "frame start event of frame 1");

            elsif run("test_memory_errors") then
                logAligned("TC-BC-21 double errors in the bus profile and the data");
                profileInit(2);
                TbRt_v.setPresent(5, true);

                for k in 0 to 31 loop
                    TbRt_v.setWord(5, '1', 3, k, std_logic_vector(to_unsigned(16#5300# + k, 16)));
                end loop;

                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(3000, 20));
                descSet(256, x"0000", tbCmd(5, '1', 31, 2));
                descSet(257, x"0000", tbCmd(5, '0', 1, 4));
                descSet(258, x"0000", tbCmd(5, '1', 3, 4));
                bufSet(257, 0, 4, 16#4100#);
                frameSet(0);
                slotSet(0, 0, 256, false);
                slotSet(0, 1, 257, false);
                slotSet(0, 2, 258, true);
                -- Frame table entry: frames without messages
                TbMem_v.setErr(FrameTab_c, TbMemDouble);
                T_v := now;
                runFrames(2);
                check_value(msgsOf(tbCmd(5, '1', 31, 2), T_v, now) + msgsOf(tbCmd(5, '0', 1, 4), T_v, now) +
                            msgsOf(tbCmd(5, '1', 3, 4), T_v, now), 0, ERROR, "frame table entry: no message");
                TbMem_v.setErr(FrameTab_c, TbMemOk);

                -- Slot 1: its descriptor is unknown, nothing of it written, no further slot in the frame, event
                for d in 256 to 258 loop
                    TbMem_v.bcInit(d * 16 + 8, ResInit_c);
                end loop;

                TbMem_v.setErr(List_c + 2, TbMemDouble);
                runFrames(1);
                TbMem_v.setErr(List_c + 2, TbMemOk);
                checkResult(256, 0, 0, "slot 1: slot 0 executed");
                check_value(result(257), ResInit_c, ERROR, "slot 1: its descriptor not written");
                check_value(result(258), ResInit_c, ERROR, "slot 1: no further slot");
                check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "slot 1: not sent event");

                -- Word 1 of slot 1 (the start time, which only the fetch reads): the same
                for d in 256 to 258 loop
                    TbMem_v.bcInit(d * 16 + 8, ResInit_c);
                end loop;

                TbMem_v.setErr(List_c + 3, TbMemDouble);
                runFrames(1);
                TbMem_v.setErr(List_c + 3, TbMemOk);
                checkResult(256, 0, 0, "slot 1 word 1: slot 0 executed");
                check_value(result(257), ResInit_c, ERROR, "slot 1 word 1: its descriptor not written");
                check_value(result(258), ResInit_c, ERROR, "slot 1 word 1: no further slot");
                check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "slot 1 word 1: not sent event");

                -- Each host word of a descriptor (control word, also at the latch; command words; buffer pointer): not
                -- sent, code 9, event
                for w in 0 to 3 loop
                    TbMem_v.bcInit(256 * 16 + 8, ResInit_c);
                    TbMem_v.setErr(256 * 16 + w, TbMemDouble);
                    runFrames(1);
                    TbMem_v.setErr(256 * 16 + w, TbMemOk);
                    checkResult(256, 9, 0, "descriptor word " & to_string(w));
                    check_value(result(256)(14), '1', ERROR, "descriptor word " & to_string(w) & ": not sent");
                    check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "descriptor word " & to_string(w) & ": event");
                end loop;

                -- Transmit data word k of 257 (k = 0, 2): k data words on the bus, code 9
                for k in 0 to 1 loop
                    K2_v := 2 * k;
                    TbMem_v.bcInit(257 * 16 + 8, ResInit_c);
                    TbMem_v.setErr(bufOf(257) + K2_v, TbMemDouble);
                    TbBus_v.clear;
                    runFrames(1);
                    TbMem_v.setErr(bufOf(257) + K2_v, TbMemOk);
                    checkResult(257, 9, K2_v, "transmit data word " & to_string(K2_v));
                    K_v  := findTx(0, tbCmd(5, '0', 1, 4), 0);
                    N0_v := 0;
                    if K_v >= 0 then

                        for i in K_v + 1 to TbBus_v.rxCount(0) - 1 loop
                            exit when TbBus_v.rxGet(0, i).Sync = '1';
                            N0_v := N0_v + 1;
                        end loop;

                    end if;
                    check_value(N0_v, K2_v, ERROR, "transmit data word " & to_string(K2_v) & ": data words on the bus");
                end loop;

                -- Message count of 258: not published, code 14
                TbMem_v.setErr(258 * 16 + 11, TbMemDouble);
                W_v := result(258);
                runFrames(1);
                checkResult(258, 14, 4, "message count");
                check_value(result(258)(6), W_v(6), ERROR, "not published");
                -- The BC reads the message count before it writes it: the double error stays, also after a new start
                runFrames(1);
                checkResult(258, 14, 4, "message count, again");
                check_value(result(258)(6), W_v(6), ERROR, "message count, again: not published");
                -- Repair of user guide section 7: the host writes the count with 0 while the BC is inactive, and the
                -- next execution publishes the other buffer with the count 1
                TbMem_v.hostRepair(258 * 16 + 11, x"0000");
                runFrames(1);
                checkResult(258, 0, 4, "message count repaired");
                check_value(result(258)(6), not W_v(6), ERROR, "message count repaired: published");
                check_value(TbMem_v.hostRead(258 * 16 + 11), x"0001", ERROR, "message count repaired: count 1");
                I_v := 4 when result(258)(6) = '1' else 0;

                for k in 0 to 3 loop
                    check_value(TbMem_v.hostRead(bufOf(258) + I_v + k), std_logic_vector(to_unsigned(16#5300# + k, 16)),
                                ERROR, "message count repaired: data word " & to_string(k));
                end loop;

                -- Result word of 256 (read at the fetch for the published buffer): not sent, code 9. The BC writes the
                -- result word, so the next execution has no error
                TbMem_v.setErr(256 * 16 + 8, TbMemDouble);
                runFrames(1);
                checkResult(256, 9, 0, "result word");
                check_value(result(256)(14), '1', ERROR, "result word: not sent");
                check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "result word: event");
                runFrames(1);
                checkResult(256, 0, 0, "result word written by the BC");
                check_value(TbEv_v.count(TbEvNotSent), 0, ERROR, "result word written by the BC: no event");

                -- Done count of 256 (read at every fetch): not sent, code 9. The BC writes it only after an on-demand
                -- message, so the double error stays until the host writes it with the request count of the control
                -- word (0) while the BC is inactive
                TbMem_v.bcInit(256 * 16 + 8, ResInit_c);
                TbMem_v.setErr(256 * 16 + 14, TbMemDouble);
                runFrames(1);
                checkResult(256, 9, 0, "done count");
                check_value(result(256)(14), '1', ERROR, "done count: not sent");
                check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "done count: event");
                runFrames(1);
                check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "done count, again: event");
                TbMem_v.hostRepair(256 * 16 + 14, x"0000");
                runFrames(1);
                checkResult(256, 0, 0, "done count repaired");
                check_value(TbEv_v.count(TbEvNotSent), 0, ERROR, "done count repaired: no event");

                -- Latch word of 256, after the latch walk of the frame has written it: not sent, code 9. The walk of the
                -- next frame starts 200 us before its start (2800 us after this one) and takes a few microseconds
                TbMem_v.bcInit(256 * 16 + 8, ResInit_c);
                TbEv_v.clear;
                startBc;
                waitFrames(1);
                wait for frameStart(0) + 2900 us - now;
                TbMem_v.setErr(256 * 16 + 13, TbMemDouble);
                waitFrames(1);
                wait for 1500 us;
                pulse(TbCmdStop);
                wait for 1 ms;
                check_value(TbStatActive, '0', ERROR, "latch word: BC stopped");
                checkResult(256, 9, 0, "latch word");
                check_value(result(256)(14), '1', ERROR, "latch word: not sent");
                check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "latch word: event");
                -- The latch walk after the next start writes the latch word again
                runFrames(1);
                checkResult(256, 0, 0, "latch word written by the BC");
                check_value(TbEv_v.count(TbEvNotSent), 0, ERROR, "latch word written by the BC: no event");

                -- Control word of 256 with a double error at the latch walk of the next frame, rewritten by the host
                -- after the walk: latch word bit 5, so not sent in that frame (code 9) although the fetch reads the
                -- control word without an error; the walk of the frame after it latches the word again: sent
                TbMem_v.bcInit(256 * 16 + 8, ResInit_c);
                W_v := TbMem_v.hostRead(256 * 16);
                TbEv_v.clear;
                startBc;
                waitFrames(1);
                wait for frameStart(0) + 2000 us - now;
                TbMem_v.setErr(256 * 16, TbMemDouble);
                wait for frameStart(0) + 2900 us - now;
                check_value(TbMem_v.hostRead(256 * 16 + 13)(5), '1', ERROR, "control word at the latch: latch word bit 5");
                TbMem_v.hostRepair(256 * 16, W_v);
                waitFrames(1);
                wait for 500 us;
                checkResult(256, 9, 0, "control word at the latch, rewritten after the walk");
                check_value(result(256)(14), '1', ERROR, "control word at the latch, rewritten: not sent");
                check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "control word at the latch, rewritten: event");
                waitFrames(1);
                wait for 500 us;
                pulse(TbCmdStop);
                wait for 1 ms;
                checkResult(256, 0, 0, "control word latched again");
                check_value(TbMem_v.hostRead(256 * 16 + 13)(5), '0', ERROR, "control word latched again: latch word");
                check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "control word latched again: no further event");

                -- Single errors: the memory delivers the corrected data
                TbMem_v.bcInit(256 * 16 + 8, ResInit_c);
                TbMem_v.setErr(256 * 16 + 1, TbMemSingle);
                runFrames(1);
                TbMem_v.setErr(256 * 16 + 1, TbMemOk);
                checkResult(256, 0, 0, "single error corrected");

                -- Status table entry of RT 5, read for the service request condition of 259 (mode code 16): not sent,
                -- code 9. The entry keeps the double error until the BC writes it with a valid status word of RT 5 or
                -- the host writes it while the BC is inactive; the condition is then evaluated (status word without the
                -- service request bit: skipped)
                descSet(259, x"0040", tbCmd(5, '1', 31, 16));
                slotSet(0, 0, 259, true);
                TbMem_v.setErr(StTab_c + 5, TbMemDouble);
                runFrames(1);
                checkResult(259, 9, 0, "status table entry");
                check_value(result(259)(14), '1', ERROR, "status table entry: not sent");
                check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "status table entry: event");
                runFrames(1);
                check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "status table entry, again: event");
                -- Mode code 2 to RT 5 (256) before 259 in two frames: the BC writes the entry
                slotSet(0, 0, 256, false);
                slotSet(0, 1, 259, true);
                runFrames(2);
                slotSet(0, 0, 259, true);
                TbMem_v.bcInit(259 * 16 + 8, ResInit_c);
                T_v := now;
                runFrames(1);
                check_value(result(259), ResInit_c, ERROR, "status table entry written by the BC: slot skipped");
                check_value(TbEv_v.count(TbEvNotSent), 0, ERROR, "status table entry written by the BC: no event");
                check_value(msgsOf(tbCmd(5, '1', 31, 16), T_v, now), 0, ERROR,
                            "status table entry written by the BC: no message");
                -- The host writes the entry
                TbMem_v.setErr(StTab_c + 5, TbMemDouble);
                runFrames(1);
                check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "status table entry, second injection: event");
                TbMem_v.hostRepair(StTab_c + 5, x"0000");
                TbMem_v.bcInit(259 * 16 + 8, ResInit_c);
                runFrames(1);
                check_value(result(259), ResInit_c, ERROR, "status table entry repaired: slot skipped");
                check_value(TbEv_v.count(TbEvNotSent), 0, ERROR, "status table entry repaired: no event");
                -- A double error in descriptor word 2 of 259, the status table entry read after it without an error:
                -- not sent, code 9 (not skipped by the condition)
                TbMem_v.setErr(259 * 16 + 2, TbMemDouble);
                T_v := now;
                runFrames(1);
                TbMem_v.setErr(259 * 16 + 2, TbMemOk);
                checkResult(259, 9, 0, "descriptor word 2 of a slot with the condition");
                check_value(result(259)(14), '1', ERROR, "descriptor word 2 of a slot with the condition: not sent");
                check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "descriptor word 2 of a slot with the condition: event");
                check_value(msgsOf(tbCmd(5, '1', 31, 16), T_v, now), 0, ERROR,
                            "descriptor word 2 of a slot with the condition: no message");

                -- Data word 0 of a time message (read at the fetch for the rules of the ECSS profile): not sent, code 9
                descSet(260, x"0000", tbCmd(5, '0', 29, 3));
                bufSet(260, 0, 3, 0);
                slotSet(0, 0, 260, true);
                TbMem_v.setErr(bufOf(260), TbMemDouble);
                T_v := now;
                runFrames(1);
                TbMem_v.setErr(bufOf(260), TbMemOk);
                checkResult(260, 9, 0, "time message data word 0");
                check_value(result(260)(14), '1', ERROR, "time message data word 0: not sent");
                check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "time message data word 0: event");
                check_value(msgsOf(tbCmd(5, '0', 29, 3), T_v, now), 0, ERROR, "time message data word 0: no message");
                -- Without the error the time message is sent
                runFrames(1);
                checkResult(260, 0, 3, "time message");
                -- A double error in descriptor word 2 of the time message, data word 0 read after it without an error:
                -- not sent, code 9
                TbMem_v.setErr(260 * 16 + 2, TbMemDouble);
                T_v := now;
                runFrames(1);
                TbMem_v.setErr(260 * 16 + 2, TbMemOk);
                checkResult(260, 9, 0, "descriptor word 2 of a time message");
                check_value(result(260)(14), '1', ERROR, "descriptor word 2 of a time message: not sent");
                check_value(TbEv_v.count(TbEvNotSent), 1, ERROR, "descriptor word 2 of a time message: event");
                check_value(msgsOf(tbCmd(5, '0', 29, 3), T_v, now), 0, ERROR, "descriptor word 2 of a time message: no message");

            elsif run("test_ownership") then
                logAligned("TC-BC-23 publication and sequence lock of the host");
                profileInit(1);
                TbRt_v.setPresent(5, true);
                TbCfgFrames    <= std_logic_vector(to_unsigned(1, 9));
                TbCfgFrameTime <= std_logic_vector(to_unsigned(3000, 20));
                -- Four executions of one descriptor per frame, back to back
                descSet(256, x"0000", tbCmd(5, '1', 3, 0));
                frameSet(0);

                for i in 0 to 3 loop
                    slotSet(0, i, 256, i = 3);
                end loop;

                TbEv_v.clear;
                startBc;
                waitFrames(1);
                Ok_v := false;
                K_v  := 0;
                T2_v := 0 ns;

                -- Slowed host reads with the sequence lock: count, buffer, 32 words at 2 us, count. Before each read
                -- the RT model gets new data (word k = 32 x r + k), so that the executions carry different data: a read
                -- with an unchanged count has the data of one execution (consistent), otherwise it is retried
                for r in 0 to 39 loop

                    for k in 0 to 31 loop
                        TbRt_v.setWord(5, '1', 3, k, std_logic_vector(to_unsigned(32 * r + k, 16)));
                    end loop;

                    N0_v := to_integer(unsigned(TbMem_v.hostRead(256 * 16 + 11)));
                    W_v  := result(256);
                    K2_v := 1 when W_v(6) = '1' else 0;
                    I_v  := -1;
                    Ok_v := true;

                    for k in 0 to 31 loop
                        L_v.Data := TbMem_v.hostRead(bufOf(256) + 32 * K2_v + k);
                        -- The execution the word comes from
                        if to_integer(unsigned(L_v.Data)) mod 32 /= k then
                            Ok_v := false;
                        elsif I_v < 0 then
                            I_v := to_integer(unsigned(L_v.Data)) / 32;
                        elsif to_integer(unsigned(L_v.Data)) / 32 /= I_v then
                            Ok_v := false;
                        end if;
                        wait for 2 us;
                    end loop;

                    if to_integer(unsigned(TbMem_v.hostRead(256 * 16 + 11))) /= N0_v then
                        K_v := K_v + 1;
                    elsif N0_v > 0 then
                        -- Something published
                        check_value(Ok_v, ERROR, "read " & to_string(r) & " with an unchanged count: one execution");
                        T2_v := now;
                        Ok_v := true;
                    end if;
                end loop;

                -- Ok_v: at least one consistent read
                Ok_v := T2_v > 0 ns;

                pulse(TbCmdStop);
                wait for 1 ms;
                check_value(Ok_v, ERROR, "consistent reads");
                check_value(K_v > 0, ERROR, "retried reads");

            end if;
        end loop;

        o1553TestEnd(runner);
        wait;
    end process;

end architecture;
