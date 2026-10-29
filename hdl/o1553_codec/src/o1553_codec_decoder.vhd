---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Decoder of one bus of the Open1553 bus interface (CD-3): glitch filter, zero-crossing detector with
-- half-cycle resolution, classification of the intervals between crossings in half bits, word state
-- machine with sync, bit and parity decoding, word validation, a word event at a fixed latency after
-- the reference crossing, gap, contiguity and own-transmission flag, and the line activity
-- (MIL-STD-1553B 4.3.3.2, 4.3.3.5, 4.4.1.1, 4.4.1.2, 4.5.2.1.2.1).
--
-- Documentation: hdl/o1553_codec/docs/architecture.md (section 7)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_codec_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_codec_decoder is
    generic (
        ClkFreq_g    : real;
        SyncStages_g : positive range 2 to 4 := 2
    );
    port (
        Clk          : in    std_logic;
        Rst          : in    std_logic;
        Enable       : in    std_logic;
        -- Synchronised line state ("10" positive, "01" negative, "00" zero)
        Line         : in    std_logic_vector(1 downto 0);
        -- The encoder transmits on this bus
        TxActive     : in    std_logic;
        -- Word events
        Rx_Valid     : out   std_logic;
        Rx_Sync      : out   std_logic;
        Rx_Data      : out   std_logic_vector(15 downto 0);
        Rx_Error     : out   std_logic_vector(2 downto 0);
        Rx_Contig    : out   std_logic;
        Rx_Gap       : out   std_logic_vector(15 downto 0);
        Rx_Own       : out   std_logic;
        -- Line activity: from the start of activity until the line has been zero for 0.4 us
        Rx_Active    : out   std_logic;
        -- Line activity without a recognised sync half: event when Rx_Active falls, with the cycles of Rx_Active
        -- = '1' (CD-DE-14)
        Rx_NoWord    : out   std_logic;
        Rx_NoWordLen : out   std_logic_vector(15 downto 0)
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_codec_decoder is

    constant H_c      : positive := halfBitCycles(ClkFreq_g);
    constant F_c      : positive := glitchCycles(ClkFreq_g);
    -- Zero state of at least 0.4 us (ceil(0.8 H)): the line is idle; a zero window at a crossing is shorter
    constant Idle_c   : positive := (8 * H_c + 9) / 10;
    -- Check timer: 3 half bits plus the filter delay after the reference crossing, in half cycles
    constant Check_c  : positive := 2 * (3 * H_c + F_c);
    -- Own-transmission window after the transmission (CD-DE-10)
    constant OwnExt_c : positive := loopCycles(ClkFreq_g) + SyncStages_g + F_c + 2;
    constant GapMax_c : natural  := 2 ** 16 - 1;
    constant ActMax_c : natural  := 2 ** 16 - 1;

    -- Interval classes (architecture section 7.4)
    type Class_t is (Q1, Q2, Q3, Q4, Bad);

    type State_t is (Hunt_s, SyncEnd_s, Bits_s, Check_s);

    -- Times: Now and the sample time stamps in clock cycles (16 bit), crossing times in half cycles
    -- as 2 x time (17 bit); all differences are taken modulo the width
    type TwoProcess_r is record
        Now        : unsigned(15 downto 0);
        LineR      : std_logic_vector(1 downto 0);
        -- Glitch filter
        Acc        : std_logic_vector(1 downto 0);
        Cand       : std_logic_vector(1 downto 0);
        CandCnt    : natural range 0 to F_c;
        CandTime   : unsigned(15 downto 0);
        -- Crossing detector
        LastPol    : std_logic_vector(1 downto 0);
        LastPolEnd : unsigned(15 downto 0);
        ZeroTime   : unsigned(15 downto 0);
        IdleDone   : std_logic;
        PrevX      : unsigned(16 downto 0);
        PrevValid  : std_logic;
        -- The next crossing is the first after an idle line: its interval begins at the start of activity
        FirstX     : std_logic;
        -- Word state machine
        State      : State_t;
        MidPhase   : std_logic;
        SyncT      : std_logic;
        BitCnt     : natural range 0 to 17;
        Data       : std_logic_vector(15 downto 0);
        Par        : std_logic;
        RefX       : unsigned(16 downto 0);
        CheckB1    : std_logic;
        -- An error was reported: further errors are suppressed until idle or a valid word (CD-DE-07)
        ErrLock    : std_logic;
        -- Gap, contiguity and own flag of the word in progress
        GapCnt     : natural range 0 to GapMax_c;
        WordGap    : std_logic_vector(15 downto 0);
        WordContig : std_logic;
        WordOwn    : std_logic;
        OwnCnt     : natural range 0 to OwnExt_c;
        -- Event register
        OValid     : std_logic;
        OSync      : std_logic;
        OData      : std_logic_vector(15 downto 0);
        OErr       : std_logic_vector(2 downto 0);
        OContig    : std_logic;
        OGap       : std_logic_vector(15 downto 0);
        OOwn       : std_logic;
        -- Activity without a word (CD-DE-14): a sync half recognised in this activity, its cycles, event register
        SyncSeen   : std_logic;
        ActCnt     : natural range 0 to ActMax_c;
        ONoWord    : std_logic;
        ONoWordLen : std_logic_vector(15 downto 0);
    end record;

    signal r, r_next : TwoProcess_r;

    function classify (d : unsigned(16 downto 0)) return Class_t is
        constant D_c : natural := to_integer(d);
    begin
        if D_c < H_c then
            return Bad;
        elsif D_c < 3 * H_c then
            return Q1;
        elsif D_c < 5 * H_c then
            return Q2;
        elsif D_c < 7 * H_c then
            return Q3;
        elsif D_c < 9 * H_c then
            return Q4;
        else
            return Bad;
        end if;
    end function;

begin

    p_comb : process (all) is
        variable v         : TwoProcess_r;
        variable T_v       : unsigned(15 downto 0);
        variable S_v       : std_logic_vector(1 downto 0);
        variable Acc_v     : boolean;
        variable AccSt_v   : std_logic_vector(1 downto 0);
        variable AccT_v    : unsigned(15 downto 0);
        variable XEv_v     : boolean;
        variable XDir_v    : std_logic;
        variable XTime_v   : unsigned(16 downto 0);
        variable IdleEv_v  : boolean;
        variable Cls_v     : Class_t;
        variable SyncCls_v : boolean;
        variable Diff_v    : unsigned(16 downto 0);
        variable GapS_v    : integer;
        variable OwnWin_v  : std_logic;
        variable Sync_v    : boolean;
        variable Emit_v    : boolean;
        variable Err_v     : std_logic_vector(2 downto 0);
        variable Bit_v     : std_logic;
        variable BitEv_v   : boolean;
        variable GapNow_v  : natural range 0 to GapMax_c;
    begin
        v         := r;
        v.OValid  := '0';
        v.ONoWord := '0';
        v.Now     := r.Now + 1;
        T_v       := r.Now;
        S_v       := r.LineR;
        v.LineR   := Line;
        Acc_v     := false;
        AccSt_v   := LineZero_c;
        AccT_v    := (others => '0');
        XEv_v     := false;
        XDir_v    := '0';
        XTime_v   := (others => '0');
        IdleEv_v  := false;
        Cls_v     := Bad;
        Sync_v    := false;
        Emit_v    := false;
        Err_v     := RxErrNone_c;

        -- Glitch filter (architecture section 7.2): a new state is accepted after F samples, with the time
        -- stamp of its first sample
        if S_v /= LineZero_c and S_v = r.LastPol then
            v.LastPolEnd := T_v;
        end if;
        if S_v = r.Acc then
            v.CandCnt := 0;
        elsif S_v = r.Cand and r.CandCnt > 0 then
            if r.CandCnt + 1 = F_c then
                Acc_v     := true;
                AccSt_v   := S_v;
                AccT_v    := r.CandTime;
                v.Acc     := S_v;
                v.CandCnt := 0;
            else
                v.CandCnt := r.CandCnt + 1;
            end if;
        else
            v.Cand     := S_v;
            v.CandCnt  := 1;
            v.CandTime := T_v;
        end if;

        -- Crossing detector (architecture section 7.3)
        if Acc_v then
            -- The accepting sample is the latest sample of the accepted polarity, also for a level of only F
            -- samples, none of which matched the registered polarity
            if AccSt_v /= LineZero_c then
                v.LastPolEnd := T_v;
            end if;
            if AccSt_v = LineZero_c then
                v.ZeroTime := AccT_v;
                v.IdleDone := '0';
            elsif r.LastPol = LineZero_c then
                -- Start of activity after an idle line: reference for the first interval
                v.LastPol   := AccSt_v;
                v.PrevX     := (AccT_v & '0') - 1;
                v.PrevValid := '1';
                v.FirstX    := '1';
            elsif AccSt_v /= r.LastPol then
                -- Zero crossing at the middle between the last sample of the old and the first sample of
                -- the new polarity
                XEv_v     := true;
                XDir_v    := '1' when AccSt_v = LineNeg_c else '0';
                XTime_v   := (AccT_v & '0') - resize(AccT_v - r.LastPolEnd, 17);
                v.LastPol := AccSt_v;
            end if;
        end if;
        if not Acc_v and r.Acc = LineZero_c and r.IdleDone = '0' and r.LastPol /= LineZero_c and
           to_integer(T_v - r.ZeroTime) >= Idle_c then
            IdleEv_v    := true;
            v.IdleDone  := '1';
            v.LastPol   := LineZero_c;
            v.PrevValid := '0';
            v.FirstX    := '0';
        end if;

        -- Interval class of a crossing. A sync half lies in Q3 or Q4; the first half of a sync after an idle
        -- line also in Q2: it has no preceding crossing, and the receiver threshold delays its start
        -- (architecture section 7.4)
        if XEv_v then
            if r.PrevValid = '1' then
                Cls_v := classify(XTime_v - r.PrevX);
            end if;
            v.PrevX     := XTime_v;
            v.PrevValid := '1';
            v.FirstX    := '0';
        end if;
        SyncCls_v := Cls_v = Q3 or Cls_v = Q4 or (r.FirstX = '1' and Cls_v = Q2);

        -- Own-transmission window (CD-DE-10)
        if TxActive = '1' then
            v.OwnCnt := OwnExt_c;
        elsif r.OwnCnt > 0 then
            v.OwnCnt := r.OwnCnt - 1;
        end if;
        OwnWin_v := '1' when TxActive = '1' or r.OwnCnt > 0 else '0';

        -- Cycles since the reference crossing of the last valid word, at this cycle (GapNow_v) and the next
        GapNow_v := r.GapCnt;
        if r.GapCnt < GapMax_c then
            v.GapCnt := r.GapCnt + 1;
        end if;

        -- Word state machine (architecture section 7.5)
        -- Recovery of an illegal state at once, also on an idle bus
        case r.State is
            when Hunt_s | SyncEnd_s | Bits_s | Check_s =>
                null;
            -- coverage off
            when others =>
                v.State := Hunt_s;
            -- coverage on
        end case;

        -- Check timer: the word event at a fixed time after the reference crossing (CD-DE-08)
        if r.State = Check_s then
            Diff_v := (T_v & '0') - r.RefX;
            if to_integer(Diff_v) >= Check_c then
                Emit_v := true;
                if oddParity(r.Data) = r.Par then
                    Err_v    := RxErrNone_c;
                    GapNow_v := to_integer(Diff_v) / 2;
                    v.GapCnt := GapNow_v + 1;
                else
                    Err_v := RxErrParity_c;
                end if;
                v.State := Hunt_s;
            end if;
        end if;

        if XEv_v then

            case v.State is

                when Hunt_s =>
                    if SyncCls_v then
                        Sync_v := true;
                    end if;

                when SyncEnd_s =>
                    if Cls_v = Q3 then
                        -- Boundary crossing before bit 0
                        v.State    := Bits_s;
                        v.MidPhase := '0';
                    elsif Cls_v = Q4 then
                        -- Last sync half merged with the first half of bit 0: mid-bit crossing of bit 0
                        v.State    := Bits_s;
                        v.MidPhase := '1';
                        v.Data(15) := XDir_v;
                        v.BitCnt   := 1;
                    else
                        Emit_v  := true;
                        Err_v   := RxErrSync_c;
                        v.State := Hunt_s;
                    end if;

                when Bits_s =>
                    Bit_v   := '0';
                    BitEv_v := false;
                    if r.MidPhase = '0' then
                        if Cls_v = Q1 then
                            Bit_v   := XDir_v;
                            BitEv_v := true;
                        else
                            Emit_v  := true;
                            Err_v   := RxErrManchester_c;
                            v.State := Hunt_s;
                        end if;
                    else
                        if Cls_v = Q1 then
                            v.MidPhase := '0';
                        elsif Cls_v = Q2 then
                            Bit_v   := XDir_v;
                            BitEv_v := true;
                        else
                            Emit_v  := true;
                            Err_v   := RxErrManchester_c;
                            v.State := Hunt_s;
                        end if;
                    end if;
                    if BitEv_v then
                        -- Mid-bit crossing: falling is a one, rising a zero (MIL 4.3.3.2)
                        v.MidPhase := '1';
                        if r.BitCnt < 16 then
                            v.Data(15 - r.BitCnt) := Bit_v;
                            v.BitCnt              := r.BitCnt + 1;
                        else
                            -- Parity bit: reference crossing
                            v.Par     := Bit_v;
                            v.BitCnt  := 17;
                            v.RefX    := XTime_v;
                            v.CheckB1 := '0';
                            v.State   := Check_s;
                        end if;
                    end if;
                    -- A sync half after an error starts the next word
                    if v.State = Hunt_s and (Cls_v = Q3 or Cls_v = Q4) then
                        Sync_v := true;
                    end if;

                when Check_s =>
                    if r.CheckB1 = '0' then
                        if Cls_v = Q1 then
                            v.CheckB1 := '1';
                        elsif Cls_v = Q2 then
                            -- Mid-bit crossing of a bit after the parity bit
                            Emit_v  := true;
                            Err_v   := RxErrBitCount_c;
                            v.State := Hunt_s;
                        end if;
                    elsif Cls_v = Q1 then
                        Emit_v  := true;
                        Err_v   := RxErrBitCount_c;
                        v.State := Hunt_s;
                    end if;
                    if v.State = Check_s and SyncCls_v then
                        -- Sync of the next word before the check time: the word ends here
                        Emit_v := true;
                        if oddParity(r.Data) = r.Par then
                            Err_v    := RxErrNone_c;
                            GapNow_v := to_integer((T_v & '0') - r.RefX) / 2;
                            v.GapCnt := GapNow_v + 1;
                        else
                            Err_v := RxErrParity_c;
                        end if;
                        v.State := Hunt_s;
                        Sync_v  := true;
                    end if;

                -- coverage off
                when others =>
                    null;
                -- coverage on

            end case;

        end if;

        if IdleEv_v then
            v.ErrLock := '0';
            if r.State = SyncEnd_s then
                Emit_v  := true;
                Err_v   := RxErrSync_c;
                v.State := Hunt_s;
            elsif r.State = Bits_s then
                -- The line returned to zero before the parity bit
                Emit_v  := true;
                Err_v   := RxErrBitCount_c;
                v.State := Hunt_s;
            end if;
        end if;

        -- Word event (event register); an invalid word is reported only once per error burst
        if Emit_v and Err_v /= RxErrNone_c and r.ErrLock = '1' then
            Emit_v := false;
        end if;
        if Emit_v then
            v.ErrLock := '1' when Err_v /= RxErrNone_c else '0';
            v.OValid  := '1';
            v.OSync   := r.SyncT;
            v.OData   := r.Data;
            v.OErr    := Err_v;
            v.OContig := r.WordContig;
            v.OGap    := r.WordGap;
            v.OOwn    := r.WordOwn;
        end if;

        -- Mid-sync crossing: a new word begins (sync type from the direction, gap, contiguity and own flag)
        if Sync_v then
            v.State   := SyncEnd_s;
            v.SyncT   := XDir_v;
            v.BitCnt  := 0;
            v.Data    := (others => '0');
            v.Par     := '0';
            v.WordOwn := OwnWin_v;
            if GapNow_v = GapMax_c then
                v.WordGap    := (others => '1');
                v.WordContig := '0';
            else
                GapS_v := 2 * GapNow_v - to_integer((T_v & '0') - XTime_v);
                if GapS_v < 0 or GapS_v / 2 >= GapMax_c then
                    v.WordGap := (others => '1');
                else
                    v.WordGap := std_logic_vector(to_unsigned(GapS_v / 2, 16));
                end if;
                v.WordContig := '1' when 5 * GapS_v >= 32 * H_c and 5 * GapS_v <= 48 * H_c else '0';
            end if;
        end if;

        -- Activity without a word (CD-DE-14): counted from the start of activity, which clears the count and the
        -- flag; the event comes with the idle event, so that it is in the cycle in which Rx_Active falls
        if r.LastPol = LineZero_c then
            if Acc_v and AccSt_v /= LineZero_c then
                v.ActCnt   := 0;
                v.SyncSeen := '0';
            end if;
        elsif r.ActCnt < ActMax_c then
            v.ActCnt := r.ActCnt + 1;
        end if;
        if Sync_v then
            v.SyncSeen := '1';
        end if;
        if IdleEv_v and r.SyncSeen = '0' then
            v.ONoWord    := '1';
            v.ONoWordLen := std_logic_vector(to_unsigned(v.ActCnt, 16));
        end if;

        r_next <= v;
    end process;

    Rx_Valid  <= r.OValid;
    Rx_Sync   <= r.OSync;
    Rx_Data   <= r.OData;
    Rx_Error  <= r.OErr;
    Rx_Contig <= r.OContig;
    Rx_Gap    <= r.OGap;
    Rx_Own    <= r.OOwn;
    Rx_Active <= '0' when r.LastPol = LineZero_c else '1';

    Rx_NoWord    <= r.ONoWord;
    Rx_NoWordLen <= r.ONoWordLen;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' or Enable = '0' then
                r.Now        <= (others => '0');
                r.LineR      <= LineZero_c;
                r.Acc        <= LineZero_c;
                r.Cand       <= LineZero_c;
                r.CandCnt    <= 0;
                r.CandTime   <= (others => '0');
                r.LastPol    <= LineZero_c;
                r.LastPolEnd <= (others => '0');
                r.ZeroTime   <= (others => '0');
                r.IdleDone   <= '1';
                r.PrevX      <= (others => '0');
                r.PrevValid  <= '0';
                r.FirstX     <= '0';
                r.State      <= Hunt_s;
                r.MidPhase   <= '0';
                r.SyncT      <= '0';
                r.BitCnt     <= 0;
                r.Data       <= (others => '0');
                r.Par        <= '0';
                r.RefX       <= (others => '0');
                r.CheckB1    <= '0';
                r.ErrLock    <= '0';
                r.GapCnt     <= GapMax_c;
                r.WordGap    <= (others => '1');
                r.WordContig <= '0';
                r.WordOwn    <= '0';
                r.OwnCnt     <= 0;
                r.OValid     <= '0';
                r.OSync      <= '0';
                r.OData      <= (others => '0');
                r.OErr       <= RxErrNone_c;
                r.OContig    <= '0';
                r.OGap       <= (others => '1');
                r.OOwn       <= '0';
                r.SyncSeen   <= '0';
                r.ActCnt     <= 0;
                r.ONoWord    <= '0';
                r.ONoWordLen <= (others => '0');
            end if;
        end if;
    end process;

end architecture;
