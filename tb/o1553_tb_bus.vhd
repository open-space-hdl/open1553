---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- MIL-STD-1553B bus model of the Open1553 testbenches, for both buses: the other terminals and the
-- transceivers as the core sees them through its ports. Per bus it
--  - sends the words of its queue as line states (Manchester II, syncs, odd parity, MIL 4.3.3) with a
--    programmable half bit, deviation of every zero crossing with respect to the previous one
--    (MIL 4.5.2.1.2.1), zero windows at the crossings (half a window also delays the start and advances
--    the end of the activity: the receiver threshold), glitches and word faults,
--  - passes the own transmission of the core back to the receiver outputs with a delay (echo), with
--    faults on request,
--  - decodes the transmit outputs of the core by sampling the middle of every half bit of the
--    transmission, checks that every transition lies on that grid, that TxP and TxN are never '1'
--    together and that nothing is sent while inhibited, and logs every word and every transmission.
-- What it does not reproduce: amplitudes, rise times and noise (only the comparator outputs of the
-- receivers), and collisions of two transmitters (the outputs are ORed).
--
-- Documentation: hdl/o1553_codec/docs/verification_plan.md (section 1)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library uvvm_util;
    context uvvm_util.uvvm_util_context;

library work;
    use work.o1553_tb_bus_pkg.all;
    use work.o1553_tb_bus_var_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_tb_bus is
    port (
        Bus_TxP   : in    std_logic_vector(1 downto 0);
        Bus_TxN   : in    std_logic_vector(1 downto 0);
        Bus_TxInh : in    std_logic_vector(1 downto 0);
        Bus_RxEn  : in    std_logic_vector(1 downto 0);
        Bus_RxP   : out   std_logic_vector(1 downto 0);
        Bus_RxN   : out   std_logic_vector(1 downto 0)
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of o1553_tb_bus is

    -- Half-bit grid of the core (exact at the clock frequencies of the testbenches)
    constant CoreHalf_c : time := 500 ns;
    constant WordTime_c : time := 20 us;

    signal GenP  : std_logic_vector(1 downto 0) := "00";
    signal GenN  : std_logic_vector(1 downto 0) := "00";
    signal EchoP : std_logic_vector(1 downto 0) := "00";
    signal EchoN : std_logic_vector(1 downto 0) := "00";

begin

    -- Receiver outputs: the words of the model and the echo; a disabled receiver outputs zero
    Bus_RxP <= (GenP or EchoP) and Bus_RxEn;
    Bus_RxN <= (GenN or EchoN) and Bus_RxEn;

    g_bus : for b in 0 to 1 generate

        -------------------------------------------------------------------------------------------
        -- Generator of the model words
        -------------------------------------------------------------------------------------------
        p_gen : process is
            constant MaxHalf_c : positive := 2048;
            constant MaxWord_c : positive := 64;
            constant MaxEv_c   : positive := 4200;

            type LvlArr_t is array (0 to MaxHalf_c - 1) of integer range -1 to 1;

            type TimeArr_t is array (0 to MaxHalf_c) of time;

            type WordArr_t is array (0 to MaxWord_c - 1) of TbWord_t;

            type NatArr_t is array (0 to MaxWord_c - 1) of integer;

            type EvT_t is array (0 to MaxEv_c - 1) of time;

            type EvL_t is array (0 to MaxEv_c - 1) of integer range -1 to 1;

            variable Lvl_v     : LvlArr_t;
            variable Dur_v     : TimeArr_t;
            variable Nom_v     : TimeArr_t; -- nominal time of every half-bit boundary
            variable Act_v     : TimeArr_t; -- actual time of every half-bit boundary
            variable N_v       : natural;
            variable Words_v   : WordArr_t;
            variable NWords_v  : natural;
            variable WStart_v  : NatArr_t;
            variable WEnd_v    : NatArr_t;
            variable WSync_v   : NatArr_t;
            variable WRef_v    : NatArr_t;
            variable W_v       : TbWord_t;
            variable H_v       : time;
            variable Bits_v    : std_logic_vector(16 downto 0);
            variable NBits_v   : natural;
            variable Bit_v     : integer;
            variable D1_v      : time;
            variable D2_v      : time;
            variable T0_v      : time;
            variable LastEnd_v : time := 0 ns;
            variable Anchor_v  : time;
            variable AnchorN_v : time;
            variable Dev_v     : time;
            variable PrevDev_v : time;
            variable Sign_v    : integer;
            variable Stretch_v : boolean;
            variable Zw_v      : time;
            variable EvT_v     : EvT_t;
            variable EvL_v     : EvL_t;
            variable NEv_v     : natural;
            variable Tg_v      : time;
            variable Lg_v      : integer range -1 to 1;
            variable Prior_v   : integer range -1 to 1;
            variable Ins_v     : natural;
            variable Short_v   : boolean;
            variable Entry_v   : TbLog_t;

            procedure addHalf (
                lvl : integer;
                dur : time) is
            begin
                Lvl_v(N_v) := lvl;
                Dur_v(N_v) := dur;
                N_v        := N_v + 1;
            end procedure;

            procedure addEvent (
                t   : time;
                lvl : integer) is
            begin
                EvT_v(NEv_v) := t;
                EvL_v(NEv_v) := lvl;
                NEv_v        := NEv_v + 1;
            end procedure;

        -- Comment for the style checker: subprograms above, statements below
        begin
            GenP(b) <= '0';
            GenN(b) <= '0';

            loop
                -- Wait for a word
                TbBus_v.setBusy(b, false);

                while TbBus_v.txCount(b) = 0 loop
                    wait for 10 ns;
                end loop;

                TbBus_v.setBusy(b, true);

                -- Group of contiguous words
                Words_v(0) := TbBus_v.txPeek(b);
                TbBus_v.txDrop(b);
                NWords_v   := 1;

                while TbBus_v.txCount(b) > 0 and NWords_v < MaxWord_c and
                      Words_v(NWords_v - 1).Fault /= TbFaultShort and Words_v(0).Fault /= TbFaultNoWord loop
                    W_v               := TbBus_v.txPeek(b);
                    exit when W_v.Gap /= 0 ns or W_v.StartAt /= 0 ns or W_v.Fault = TbFaultNoWord;
                    Words_v(NWords_v) := W_v;
                    TbBus_v.txDrop(b);
                    NWords_v          := NWords_v + 1;
                end loop;

                -- Start time
                W_v := Words_v(0);
                if W_v.StartAt /= 0 ns then
                    T0_v := W_v.StartAt;
                else
                    T0_v := LastEnd_v + W_v.Gap;
                end if;
                if T0_v < now then
                    T0_v := now;
                end if;
                if T0_v > now then
                    wait for T0_v - now;
                end if;

                if W_v.Fault = TbFaultNoWord then
                    -- Idle line with an optional glitch
                    if W_v.GlitchAt >= 0 ns then
                        wait for W_v.GlitchAt;
                        GenP(b) <= '1' when W_v.GlitchLevel = 1 else '0';
                        GenN(b) <= '1' when W_v.GlitchLevel = -1 else '0';
                        wait for W_v.GlitchLen;
                        GenP(b) <= '0';
                        GenN(b) <= '0';
                    end if;
                    wait until now >= T0_v + W_v.FaultTime for maximum(0 ns, T0_v + W_v.FaultTime - now);
                    LastEnd_v := now;
                    next;
                end if;

                -- Half bits of the group (level 1 positive, -1 negative) and their nominal durations
                H_v     := TbBus_v.getHalfBit(b);
                N_v     := 0;
                Short_v := false;

                for wi in 0 to NWords_v - 1 loop
                    W_v          := Words_v(wi);
                    WStart_v(wi) := N_v;
                    WSync_v(wi)  := -1;
                    WRef_v(wi)   := -1;
                    if W_v.Fault /= TbFaultNoSync then
                        Bit_v := 1 when W_v.Sync = '1' else -1;

                        for i in 0 to 2 loop
                            if W_v.Fault = TbFaultSyncFirst or W_v.Fault = TbFaultSyncBoth then
                                addHalf(Bit_v, W_v.FaultTime / 3);
                            else
                                addHalf(Bit_v, H_v);
                            end if;
                        end loop;

                        WSync_v(wi) := N_v;

                        for i in 0 to 2 loop
                            if W_v.Fault = TbFaultSyncHalf then
                                addHalf(-Bit_v, W_v.FaultTime / 3);
                            elsif W_v.Fault = TbFaultSyncBoth then
                                addHalf(-Bit_v, W_v.FaultTime2 / 3);
                            else
                                addHalf(-Bit_v, H_v);
                            end if;
                        end loop;

                    end if;
                    -- Data bits most significant first and the odd parity bit (MIL 4.3.2, 4.3.3.5.1.6)
                    Bits_v(16 downto 1) := W_v.Data;
                    Bits_v(0)           := not (xor W_v.Data);
                    if W_v.Fault = TbFaultParity then
                        Bits_v(0) := not Bits_v(0);
                    end if;
                    NBits_v := 17;
                    if W_v.Fault = TbFaultShort then
                        NBits_v := W_v.FaultBit;
                        Short_v := true;
                    end if;

                    for k in 0 to NBits_v - 1 loop
                        Bit_v := 1 when Bits_v(16 - k) = '1' else -1;
                        D1_v  := H_v;
                        D2_v  := H_v;
                        if W_v.Fault = TbFaultShiftMid and k = W_v.FaultBit then
                            D1_v := H_v + W_v.FaultTime;
                            D2_v := H_v - W_v.FaultTime;
                        end if;
                        addHalf(Bit_v, D1_v);
                        if k = 16 then
                            WRef_v(wi) := N_v;
                        end if;
                        if W_v.Fault = TbFaultMissMid and k = W_v.FaultBit then
                            addHalf(Bit_v, D2_v);
                        else
                            addHalf(-Bit_v, D2_v);
                        end if;
                    end loop;

                    if W_v.Fault = TbFaultExtra then

                        for e in 0 to W_v.FaultBit - 1 loop
                            Bit_v := 1 when e mod 2 = 0 else -1;
                            addHalf(Bit_v, H_v);
                            addHalf(-Bit_v, H_v);
                        end loop;

                    end if;
                    WEnd_v(wi) := N_v;
                end loop;

                -- Nominal boundary times, deviations of the zero crossings with respect to the previous crossing
                -- (MIL 4.5.2.1.2.1), actual boundary times
                Nom_v(0) := 0 ns;

                for j in 1 to N_v loop
                    Nom_v(j) := Nom_v(j - 1) + Dur_v(j - 1);
                end loop;

                Act_v(0)  := T0_v;
                Anchor_v  := T0_v;
                AnchorN_v := 0 ns;
                PrevDev_v := 0 ns;
                Sign_v    := 1;
                Stretch_v := false;

                for j in 1 to N_v loop
                    Act_v(j) := Anchor_v + (Nom_v(j) - AnchorN_v);
                    if j < N_v and Lvl_v(j - 1) /= Lvl_v(j) then
                        -- Zero crossing at boundary j
                        Dev_v := 0 ns;

                        case TbBus_v.getJitterMode(b) is
                            when TbJitRandom =>
                                Dev_v := TbBus_v.randomDeviation(b);
                            when TbJitAlternate =>
                                Dev_v  := Sign_v * TbBus_v.getJitterAmp(b);
                                Sign_v := -Sign_v;
                            when TbJitStretchSync =>
                                if Nom_v(j) - AnchorN_v >= 3 * H_v - 1 ps then
                                    Dev_v     := TbBus_v.getJitterAmp(b);
                                    Stretch_v := true;
                                elsif Stretch_v then
                                    Dev_v     := -TbBus_v.getJitterAmp(b);
                                    Stretch_v := false;
                                end if;
                            when TbJitShrinkSync =>
                                if Nom_v(j) - AnchorN_v >= 3 * H_v - 1 ps then
                                    Dev_v     := -TbBus_v.getJitterAmp(b);
                                    Stretch_v := true;
                                elsif Stretch_v then
                                    Dev_v     := TbBus_v.getJitterAmp(b);
                                    Stretch_v := false;
                                end if;
                            when others =>
                                null;
                        end case;

                        Act_v(j)  := Act_v(j) + Dev_v;
                        Anchor_v  := Act_v(j);
                        AnchorN_v := Nom_v(j);
                    end if;
                end loop;

                -- Line state events with zero windows centred on the crossings. The receiver threshold delays the
                -- start of activity and advances its end by half a zero window (the line rises from zero to the
                -- threshold, and falls from it to zero)
                Zw_v  := TbBus_v.getZeroWindow(b);
                NEv_v := 0;
                addEvent(T0_v + Zw_v / 2, Lvl_v(0));

                for j in 1 to N_v - 1 loop
                    if Lvl_v(j - 1) /= Lvl_v(j) then
                        if Zw_v > 0 ns then
                            addEvent(Act_v(j) - Zw_v / 2, 0);
                            addEvent(Act_v(j) + Zw_v / 2, Lvl_v(j));
                        else
                            addEvent(Act_v(j), Lvl_v(j));
                        end if;
                    end if;
                end loop;

                addEvent(Act_v(N_v) - Zw_v / 2, 0);

                -- Glitches: inserted into the event list
                for wi in 0 to NWords_v - 1 loop
                    W_v := Words_v(wi);
                    if W_v.GlitchAt >= 0 ns then
                        Tg_v    := Act_v(WStart_v(wi)) + W_v.GlitchAt;
                        Lg_v    := W_v.GlitchLevel;
                        Ins_v   := 0;
                        Prior_v := 0;

                        while Ins_v < NEv_v and EvT_v(Ins_v) <= Tg_v loop
                            Prior_v := EvL_v(Ins_v);
                            Ins_v   := Ins_v + 1;
                        end loop;

                        for i in NEv_v - 1 downto Ins_v loop
                            EvT_v(i + 2) := EvT_v(i);
                            EvL_v(i + 2) := EvL_v(i);
                        end loop;

                        EvT_v(Ins_v)     := Tg_v;
                        EvL_v(Ins_v)     := Lg_v;
                        EvT_v(Ins_v + 1) := Tg_v + W_v.GlitchLen;
                        EvL_v(Ins_v + 1) := Prior_v;
                        NEv_v            := NEv_v + 2;
                    end if;
                end loop;

                -- Log of the words sent
                for wi in 0 to NWords_v - 1 loop
                    Entry_v        := TbLogInit_c;
                    Entry_v.Sync   := Words_v(wi).Sync;
                    Entry_v.Data   := Words_v(wi).Data;
                    Entry_v.Valid  := Words_v(wi).Fault = TbFaultNone;
                    Entry_v.TStart := Act_v(WStart_v(wi));
                    Entry_v.TEnd   := Act_v(WEnd_v(wi));
                    Entry_v.Index  := wi;
                    if WSync_v(wi) >= 0 then
                        Entry_v.TMidSync := Act_v(WSync_v(wi));
                    end if;
                    if WRef_v(wi) >= 0 then
                        Entry_v.TRef := Act_v(WRef_v(wi));
                    end if;
                    TbBus_v.sentPush(b, Entry_v);
                end loop;

                -- Emission
                for i in 0 to NEv_v - 1 loop
                    if EvT_v(i) > now then
                        wait for EvT_v(i) - now;
                    end if;
                    GenP(b) <= '1' when EvL_v(i) = 1 else '0';
                    GenN(b) <= '1' when EvL_v(i) = -1 else '0';
                end loop;

                LastEnd_v := Act_v(N_v);
                wait for 0 ns;
            end loop;

        end process;

        -------------------------------------------------------------------------------------------
        -- Echo of the own transmission of the core (transceiver loop)
        -------------------------------------------------------------------------------------------
        p_echo : process is
            variable TStart_v : time;
            variable K_v      : natural;
            variable Lvl_v    : integer range -1 to 1;
            variable Word_v   : natural;
            variable Half_v   : natural;
            variable Fault_v  : TbEchoFault_t;
            variable Delay_v  : time;
            variable P_v      : std_logic;
            variable N_v      : std_logic;
        begin
            EchoP(b) <= '0';
            EchoN(b) <= '0';

            loop
                wait until Bus_TxInh(b) = '0';
                if TbBus_v.getEchoEnable(b) then
                    TStart_v := now;
                    Delay_v  := TbBus_v.getEchoDelay(b);
                    Fault_v  := TbBus_v.getEchoFault(b);
                    K_v      := 0;

                    loop
                        -- Stops at once when the transmission ends, also between two half-bit samples
                        wait until Bus_TxInh(b) = '1' for TStart_v + K_v * CoreHalf_c + CoreHalf_c / 2 - now;
                        exit when Bus_TxInh(b) = '1';
                        Lvl_v  := 1 when Bus_TxP(b) = '1' else -1 when Bus_TxN(b) = '1' else 0;
                        Word_v := K_v / 40;
                        Half_v := K_v mod 40;
                        if Word_v = TbBus_v.getEchoFaultWord(b) then

                            case Fault_v is
                                when TbEchoFlipBit =>
                                    if Half_v = 6 + 2 * TbBus_v.getEchoFaultBit(b) or
                                       Half_v = 7 + 2 * TbBus_v.getEchoFaultBit(b) then
                                        Lvl_v := -Lvl_v;
                                    end if;
                                when TbEchoFlipTwoBits =>
                                    if Half_v >= 6 + 2 * TbBus_v.getEchoFaultBit(b) and
                                       Half_v <= 9 + 2 * TbBus_v.getEchoFaultBit(b) then
                                        Lvl_v := -Lvl_v;
                                    end if;
                                when TbEchoParity =>
                                    if Half_v >= 38 then
                                        Lvl_v := -Lvl_v;
                                    end if;
                                when TbEchoSync =>
                                    if Half_v < 6 then
                                        Lvl_v := -Lvl_v;
                                    end if;
                                when TbEchoDrop =>
                                    Lvl_v := 0;
                                when others =>
                                    null;
                            end case;

                        end if;
                        P_v      := '1' when Lvl_v = 1 else '0';
                        N_v      := '1' when Lvl_v = -1 else '0';
                        EchoP(b) <= transport P_v after Delay_v - CoreHalf_c / 2;
                        EchoN(b) <= transport N_v after Delay_v - CoreHalf_c / 2;
                        K_v      := K_v + 1;
                    end loop;

                    EchoP(b) <= transport '0' after Delay_v;
                    EchoN(b) <= transport '0' after Delay_v;
                    if Fault_v /= TbEchoNone then
                        TbBus_v.setEchoFault(b, TbEchoNone, 0, 0);
                    end if;
                else
                    wait until Bus_TxInh(b) = '1';
                end if;
            end loop;

        end process;

        -------------------------------------------------------------------------------------------
        -- Checks of the transmit outputs of the core
        -------------------------------------------------------------------------------------------
        p_check : process (Bus_TxP(b), Bus_TxN(b), Bus_TxInh(b)) is
            variable TStart_v : time := 0 ns;
            variable Off_v    : time;
        begin
            if Bus_TxInh(b)'event and Bus_TxInh(b) = '0' then
                TStart_v := now;
            end if;
            if Bus_TxP(b) = '1' and Bus_TxN(b) = '1' then
                alert(ERROR, "o1553_tb_bus: Bus_TxP and Bus_TxN both '1' on bus " & to_string(b));
            end if;
            if Bus_TxInh(b) = '1' and (Bus_TxP(b) = '1' or Bus_TxN(b) = '1') then
                alert(ERROR, "o1553_tb_bus: transmit signal active while Bus_TxInh = '1' on bus " & to_string(b));
            end if;
            if (Bus_TxP(b)'event or Bus_TxN(b)'event) and Bus_TxInh(b) = '0' then
                -- Transitions only on the half-bit grid of the transmission (CD-EN-02, CD-EN-09)
                Off_v := (now - TStart_v) mod CoreHalf_c;
                if Off_v > 1 ps and Off_v < CoreHalf_c - 1 ps then
                    alert(ERROR, "o1553_tb_bus: transition " & to_string(Off_v) & " off the half-bit grid on bus " &
                                 to_string(b));
                end if;
            end if;
        end process;

        -------------------------------------------------------------------------------------------
        -- Decoder of the transmit outputs of the core (sampling in the middle of every half bit)
        -------------------------------------------------------------------------------------------
        p_mon : process is
            type SlotArr_t is array (0 to 39) of integer range -1 to 1;

            variable TStart_v : time;
            variable K_v      : natural;
            variable Slot_v   : SlotArr_t;
            variable Words_v  : natural;
            variable Entry_v  : TbLog_t;
            variable Ok_v     : boolean;
            variable Bits_v   : std_logic_vector(16 downto 0);
            variable Txn_v    : TbTxn_t;
        begin

            loop
                wait until Bus_TxInh(b) = '0';
                TStart_v := now;
                K_v      := 0;
                Words_v  := 0;

                loop
                    -- Stops at once when the transmission ends, also between two half-bit samples
                    wait until Bus_TxInh(b) = '1' for TStart_v + K_v * CoreHalf_c + CoreHalf_c / 2 - now;
                    exit when Bus_TxInh(b) = '1';
                    Slot_v(K_v mod 40) := 1 when Bus_TxP(b) = '1' else -1 when Bus_TxN(b) = '1' else 0;
                    if K_v mod 40 = 39 then
                        -- Word complete: sync, Manchester code of the 17 bits, odd parity
                        Ok_v := Slot_v(0) /= 0 and Slot_v(1) = Slot_v(0) and Slot_v(2) = Slot_v(0) and
                                Slot_v(3) = -Slot_v(0) and Slot_v(4) = -Slot_v(0) and Slot_v(5) = -Slot_v(0);

                        for k in 0 to 16 loop
                            Ok_v           := Ok_v and Slot_v(6 + 2 * k) /= 0 and
                                              Slot_v(7 + 2 * k) = -Slot_v(6 + 2 * k);
                            Bits_v(16 - k) := '1' when Slot_v(6 + 2 * k) = 1 else '0';
                        end loop;

                        Entry_v          := TbLogInit_c;
                        Entry_v.Sync     := '1' when Slot_v(0) = 1 else '0';
                        Entry_v.Data     := Bits_v(16 downto 1);
                        Entry_v.Valid    := Ok_v and (xor Bits_v) = '1';
                        Entry_v.TStart   := TStart_v + Words_v * WordTime_c;
                        Entry_v.TMidSync := Entry_v.TStart + 3 * CoreHalf_c;
                        Entry_v.TRef     := Entry_v.TStart + 39 * CoreHalf_c;
                        Entry_v.TEnd     := Entry_v.TStart + WordTime_c;
                        Entry_v.Index    := Words_v;
                        TbBus_v.rxPush(b, Entry_v);
                        Words_v          := Words_v + 1;
                    end if;
                    K_v := K_v + 1;
                end loop;

                Txn_v.TStart := TStart_v;
                Txn_v.TEnd   := now - Bus_TxInh(b)'last_event;
                Txn_v.Words  := Words_v;
                TbBus_v.txnPush(b, Txn_v);
            end loop;

        end process;

    end generate;

end architecture;
