---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Message tracker of the bus monitor, one per bus (BM-1): reconstructs the messages of its bus from
-- the word events and their timing, and completes each message record, word record and activity
-- record into a slot of its message buffer, from where the record writer copies it.
--
-- Documentation: hdl/o1553_bm/docs/architecture.md (sections 5 and 6.1)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library olo;

library work;
    use work.o1553_codec_pkg.all;
    use work.o1553_bc_pkg.all;
    use work.o1553_bm_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_bm_trk is
    generic (
        ClkFreq_g    : real;
        SyncStages_g : positive range 2 to 4 := 2;
        Bus_g        : natural range 0 to 1  := 0
    );
    port (
        Clk            : in    std_logic;
        Rst            : in    std_logic;
        -- Active state and configuration taken at the activation (o1553_bm)
        Active         : in    std_logic;
        Cfg_Timeout    : in    std_logic_vector(15 downto 0);
        Cfg_Outside    : in    std_logic;
        Cfg_Activity   : in    std_logic;
        -- Word events and line activity without a word of this bus (o1553_codec)
        Rx_Valid       : in    std_logic;
        Rx_Sync        : in    std_logic;
        Rx_Data        : in    std_logic_vector(15 downto 0);
        Rx_Error       : in    std_logic_vector(2 downto 0);
        Rx_Contig      : in    std_logic;
        Rx_Gap         : in    std_logic_vector(15 downto 0);
        Rx_Own         : in    std_logic;
        Rx_NoWord      : in    std_logic;
        Rx_NoWordLen   : in    std_logic_vector(15 downto 0);
        Time_Tag       : in    std_logic_vector(31 downto 0);
        -- Command word 1 on the other bus (in) and on this bus (out): superseded (BM-MR-09)
        Sup_In         : in    std_logic;
        Sup_Out        : out   std_logic;
        -- Completed record of a slot, to the record writer
        Rec_Valid      : out   std_logic;
        Rec_Slot       : out   std_logic_vector(1 downto 0);
        Rec_Len        : out   std_logic_vector(5 downto 0);
        Rec_Msg        : out   std_logic;
        Rec_Cw1        : out   std_logic_vector(15 downto 0);
        Rec_Cw2        : out   std_logic_vector(15 downto 0);
        Rec_RtRt       : out   std_logic;
        -- A record lost for want of a slot (BM-RG-05)
        Rec_Lost       : out   std_logic;
        -- Slot written or discarded by the record writer
        Rel_Valid      : in    std_logic;
        Rel_Slot       : in    std_logic_vector(1 downto 0);
        -- Read port of the message buffer, for the record writer
        Buf_RdAddr     : in    std_logic_vector(7 downto 0);
        Buf_RdEna      : in    std_logic;
        Buf_RdData     : out   std_logic_vector(15 downto 0);
        Buf_RdValid    : out   std_logic;
        Buf_RdDed      : out   std_logic;
        -- Error injection of the message buffer (olo_ft_ram_sdp)
        ErrInj_BitFlip : in    std_logic_vector(21 downto 0);
        ErrInj_Valid   : in    std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_bm_trk is

    constant H_c       : positive := halfBitCycles(ClkFreq_g);
    constant RxLat_c   : positive := rxLatency(ClkFreq_g, SyncStages_g);
    -- Ends of the response window after Cfg_Timeout and of the wait for a contiguous word (architecture 5.4)
    constant StExtra_c : natural := 36 * H_c + RxLat_c + 2;
    constant ContLim_c : natural := 40 * H_c + RxLat_c + 2;
    constant ElapMax_c : natural := 2 ** 17 - 1;
    constant AgeMax_c  : natural := 15;

    type State_t is (Idle_s, Cmd2_s, DataBc_s, Status1_s, DataRt_s, Status2_s, Tail_s, End_s);

    type Wr_t is (WrIdle_s, WrHdr_s, WrShort_s);

    type TwoProcess_r is record
        -- Message in progress
        State     : State_t;
        Fmt       : BcFormat_t;
        Cw1       : std_logic_vector(15 downto 0);
        Cw2       : std_logic_vector(15 downto 0);
        St1       : std_logic_vector(15 downto 0);
        St2       : std_logic_vector(15 downto 0);
        Rt1       : std_logic_vector(15 downto 0);
        Rt2       : std_logic_vector(15 downto 0);
        Flags     : std_logic_vector(15 downto 0);
        ErrCls    : std_logic_vector(2 downto 0);
        ErrPos    : natural range 0 to 63;
        Tt        : std_logic_vector(31 downto 0);
        NData     : natural range 0 to MaxData_c;
        Pos       : natural range 0 to 63;
        Expect    : natural range 0 to 32;
        RtCnt     : natural range 0 to 32;
        StOnly    : std_logic;
        Slot      : natural range 0 to Slots_c - 1;
        NoSlot    : std_logic;
        Elapsed   : natural range 0 to ElapMax_c;
        -- Slots that hold a record (being filled or waiting for the writer)
        Busy      : std_logic_vector(Slots_c - 1 downto 0);
        -- Pending word event
        WValid    : std_logic;
        WSync     : std_logic;
        WData     : std_logic_vector(15 downto 0);
        WErr      : std_logic_vector(2 downto 0);
        WContig   : std_logic;
        WGap      : std_logic_vector(15 downto 0);
        WOwn      : std_logic;
        WTt       : std_logic_vector(31 downto 0);
        WAge      : natural range 0 to AgeMax_c;
        -- Pending activity without a word
        AValid    : std_logic;
        ALen      : std_logic_vector(15 downto 0);
        ATt       : std_logic_vector(31 downto 0);
        -- Writing of a header or of a word or activity record into the buffer
        Wr        : Wr_t;
        WrK       : natural range 0 to HdrWords_c - 1;
        WrSlot    : natural range 0 to Slots_c - 1;
        ShInfo    : std_logic_vector(15 downto 0);
        ShData    : std_logic_vector(15 downto 0);
        ShGap     : std_logic_vector(15 downto 0);
        ShTt      : std_logic_vector(31 downto 0);
        BufWrEna  : std_logic;
        BufWrAddr : std_logic_vector(7 downto 0);
        BufWrData : std_logic_vector(15 downto 0);
        -- Outputs
        SupOut    : std_logic;
        RecValid  : std_logic;
        RecSlot   : natural range 0 to Slots_c - 1;
        RecLen    : natural range 0 to HdrWords_c + MaxData_c;
        RecMsg    : std_logic;
        RecCw1    : std_logic_vector(15 downto 0);
        RecCw2    : std_logic_vector(15 downto 0);
        RecRtRt   : std_logic;
        Lost      : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;

    function bufAddr (
        slot : natural;
        word : natural) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(slot * SlotWords_c + word, 8));
    end function;

begin

    p_comb : process (all) is
        variable v       : TwoProcess_r;
        variable Valid_v : boolean;
        variable Cmd_v   : boolean;
        variable End_v   : boolean;
        variable Keep_v  : boolean;
        variable Free_v  : integer range -1 to Slots_c - 1;
        variable Lim_v   : natural;
        variable Word_v  : std_logic_vector(15 downto 0);

        -- Lowest free slot, -1 when none
        impure function freeSlot return integer is
        begin

            for i in 0 to Slots_c - 1 loop
                if v.Busy(i) = '0' then
                    return i;
                end if;
            end loop;

            return -1;
        end function;

        -- Data word of the message: stored while fewer than 32 (BM-MR-12)
        procedure storeData is
        begin
            if r.NoSlot = '0' and r.NData < MaxData_c then
                v.BufWrEna  := '1';
                v.BufWrAddr := bufAddr(r.Slot, HdrWords_c + r.NData);
                v.BufWrData := r.WData;
            end if;
            if r.NData < MaxData_c then
                v.NData := r.NData + 1;
            end if;
            v.Pos            := minimum(63, r.Pos + 1);
            v.Flags(FlOwn_c) := r.Flags(FlOwn_c) or r.WOwn;
            v.Elapsed        := r.WAge;
        end procedure;

        -- A word where a word of the message is expected ends it (BM-MR-08); the word is handled again. dataPos: a
        -- contiguous data word is expected (data words are then missing), else a status word
        procedure deviation (dataPos : boolean) is
        begin
            if dataPos then
                v.Flags(FlCntLow_c) := '1';
            end if;
            if not Valid_v then
                v.Flags(FlInvalid_c) := '1';
                v.ErrCls             := r.WErr;
                v.ErrPos             := r.Pos;
            elsif Cmd_v or not dataPos then
                -- Wrong sync type: command sync where a data word, data sync where a status word is expected
                v.Flags(FlSync_c) := '1';
            else
                -- A data word that is not contiguous
                v.Flags(FlGap_c) := '1';
            end if;
            End_v  := true;
            Keep_v := true;
        end procedure;

        -- Next state after the data words of the BC
        procedure afterBc is
        begin
            if v.Fmt.Resp1 then
                v.State := Status1_s;
            else
                v.State := Tail_s;
            end if;
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        v          := r;
        v.SupOut   := '0';
        v.RecValid := '0';
        v.Lost     := '0';
        v.BufWrEna := '0';
        End_v      := false;
        Keep_v     := false;
        Valid_v    := r.WErr = RxErrNone_c;
        Cmd_v      := r.WSync = '1';

        -- Slot written or discarded by the writer
        if Rel_Valid = '1' then
            v.Busy(to_integer(unsigned(Rel_Slot))) := '0';
        end if;

        -- Timers
        if r.Elapsed < ElapMax_c then
            v.Elapsed := r.Elapsed + 1;
        end if;
        if r.WValid = '1' and r.WAge < AgeMax_c then
            v.WAge := r.WAge + 1;
        end if;

        -- Command word 1 on the other bus (BM-MR-09)
        if Sup_In = '1' and r.State /= Idle_s and r.State /= End_s then
            v.Flags(FlSuperseded_c) := '1';
        end if;

        -- Writing of a header or of a word or activity record (one word per cycle)
        case r.Wr is

            when WrIdle_s =>
                null;

            when WrHdr_s =>
                v.BufWrEna  := '1';
                v.BufWrAddr := bufAddr(r.WrSlot, r.WrK);

                case r.WrK is
                    when HdrInfo_c => Word_v := RecMsg_c & toSl(Bus_g = 1) & std_logic_vector(to_unsigned(r.NData, 6)) &
                                                "0000000";
                    when HdrFlags_c => Word_v := r.Flags;
                    when HdrErr_c => Word_v := r.ErrCls & "0000000" & std_logic_vector(to_unsigned(r.ErrPos, 6));
                    when HdrCw1_c => Word_v := r.Cw1;
                    when HdrCw2_c => Word_v := r.Cw2;
                    when HdrSt1_c => Word_v := r.St1;
                    when HdrSt2_c => Word_v := r.St2;
                    when HdrRt1_c => Word_v := r.Rt1;
                    when HdrRt2_c => Word_v := r.Rt2;
                    when HdrTtLo_c => Word_v := r.Tt(15 downto 0);
                    when HdrTtHi_c => Word_v := r.Tt(31 downto 16);
                    when others => Word_v := (others => '0');
                end case;

                v.BufWrData := Word_v;
                if r.WrK = HdrWords_c - 1 then
                    v.Wr       := WrIdle_s;
                    v.State    := Idle_s;
                    v.RecValid := '1';
                    v.RecSlot  := r.WrSlot;
                    v.RecLen   := HdrWords_c + r.NData;
                    v.RecMsg   := '1';
                    v.RecCw1   := r.Cw1;
                    v.RecCw2   := r.Cw2;
                    v.RecRtRt  := r.Flags(FlRtRt_c);
                else
                    v.WrK := r.WrK + 1;
                end if;

            when WrShort_s =>
                v.BufWrEna  := '1';
                v.BufWrAddr := bufAddr(r.WrSlot, r.WrK);

                case r.WrK is
                    when ShInfo_c => Word_v := r.ShInfo;
                    when ShData_c => Word_v := r.ShData;
                    when ShGap_c => Word_v := r.ShGap;
                    when ShTtLo_c => Word_v := r.ShTt(15 downto 0);
                    when ShTtHi_c => Word_v := r.ShTt(31 downto 16);
                    when others => Word_v := (others => '0');
                end case;

                v.BufWrData := Word_v;
                if r.WrK = ShortWords_c - 1 then
                    v.Wr       := WrIdle_s;
                    v.RecValid := '1';
                    v.RecSlot  := r.WrSlot;
                    v.RecLen   := ShortWords_c;
                    v.RecMsg   := '0';
                else
                    v.WrK := r.WrK + 1;
                end if;

            -- coverage off
            when others =>
                v.Wr := WrIdle_s;
            -- coverage on

        end case;

        -- Message reconstruction (architecture section 5.3), one decision per cycle while nothing is written
        if r.Wr = WrIdle_s and r.State /= End_s then
            if r.WValid = '1' then
                v.WValid := '0';

                case r.State is

                    when Idle_s =>
                        if Valid_v and Cmd_v then
                            -- Command word 1 begins a message (BM-MR-01)
                            Free_v := freeSlot;
                            if Free_v >= 0 then
                                v.Slot         := Free_v;
                                v.Busy(Free_v) := '1';
                                v.NoSlot       := '0';
                            else
                                v.NoSlot := '1';
                            end if;
                            v.Cw1             := r.WData;
                            v.Cw2             := (others => '0');
                            v.St1             := (others => '0');
                            v.St2             := (others => '0');
                            v.Rt1             := (others => '0');
                            v.Rt2             := (others => '0');
                            v.Flags           := (others => '0');
                            v.Flags(FlBcst_c) := toSl(r.WData(15 downto 11) = "11111");
                            v.Flags(FlOwn_c)  := r.WOwn;
                            v.ErrCls          := (others => '0');
                            v.ErrPos          := 0;
                            v.Tt              := r.WTt;
                            v.NData           := 0;
                            v.Pos             := 1;
                            v.RtCnt           := 0;
                            v.StOnly          := '0';
                            v.Elapsed         := r.WAge;
                            v.SupOut          := '1';
                            v.Fmt             := bcFormat(r.WData, x"0000", '0');
                            if not v.Fmt.Mode and r.WData(10) = '0' then
                                v.Expect := v.Fmt.TxWords;
                                v.State  := Cmd2_s;
                            elsif v.Fmt.ModeWord then
                                v.Expect := 1;
                                v.State  := DataBc_s;
                            elsif v.Fmt.Resp1 then
                                v.State := Status1_s;
                            else
                                v.State := Tail_s;
                            end if;
                        elsif Cfg_Outside = '1' then
                            -- Word outside a message (BM-MR-10, BM-RC-02)
                            Free_v := freeSlot;
                            if Free_v >= 0 then
                                v.Busy(Free_v) := '1';
                                v.WrSlot       := Free_v;
                                v.WrK          := 0;
                                v.Wr           := WrShort_s;
                                v.ShInfo       := RecWord_c & toSl(Bus_g = 1) & r.WSync & r.WOwn & r.WContig &
                                                  r.WErr & "0000000";
                                v.ShData       := r.WData;
                                v.ShGap        := r.WGap;
                                v.ShTt         := r.WTt;
                            else
                                v.Lost := '1';
                            end if;
                        end if;

                    when Cmd2_s =>
                        if Valid_v and Cmd_v and r.WContig = '1' and r.WData(10) = '1' then
                            -- RT to RT transfer (BM-MR-02)
                            v.Cw2             := r.WData;
                            v.Fmt             := bcFormat(r.Cw1, r.WData, '1');
                            v.Flags(FlRtRt_c) := '1';
                            v.Flags(FlOwn_c)  := r.Flags(FlOwn_c) or r.WOwn;
                            v.Pos             := r.Pos + 1;
                            v.Elapsed         := r.WAge;
                            v.State           := Status1_s;
                        elsif Valid_v and not Cmd_v and r.WContig = '1' then
                            storeData;
                            v.Expect := r.Expect - 1;
                            v.State  := DataBc_s;
                            if r.Expect = 1 then
                                afterBc;
                            end if;
                        else
                            deviation(true);
                        end if;

                    when DataBc_s =>
                        if Valid_v and not Cmd_v and r.WContig = '1' then
                            storeData;
                            v.Expect := r.Expect - 1;
                            if r.Expect = 1 then
                                afterBc;
                            end if;
                        else
                            deviation(true);
                        end if;

                    when Status1_s | Status2_s =>
                        if unsigned(r.WGap) > unsigned(Cfg_Timeout) then
                            -- No status word within the window (BM-MR-04)
                            if r.State = Status1_s then
                                v.Flags(FlNoResp1_c) := '1';
                            else
                                v.Flags(FlNoResp2_c) := '1';
                            end if;
                            End_v  := true;
                            Keep_v := true;
                        elsif Valid_v and Cmd_v then
                            v.Pos            := r.Pos + 1;
                            v.Flags(FlOwn_c) := r.Flags(FlOwn_c) or r.WOwn;
                            v.Elapsed        := r.WAge;
                            if r.State = Status1_s then
                                v.St1 := r.WData;
                                v.Rt1 := r.WGap;
                                -- Status address (BM-MR-05): the transmitting RT of an RT to RT transfer
                                if (r.Flags(FlRtRt_c) = '1' and r.WData(15 downto 11) /= r.Cw2(15 downto 11)) or
                                   (r.Flags(FlRtRt_c) = '0' and r.WData(15 downto 11) /= r.Cw1(15 downto 11)) then
                                    v.Flags(FlStAddr1_c) := '1';
                                end if;
                                if r.Fmt.RxWords > 0 then
                                    v.Expect := r.Fmt.RxWords;
                                    v.RtCnt  := 0;
                                    v.StOnly := r.WData(10) or r.WData(3);
                                    v.State  := DataRt_s;
                                elsif r.Fmt.Resp2 then
                                    v.State := Status2_s;
                                else
                                    v.State := Tail_s;
                                end if;
                            else
                                v.St2 := r.WData;
                                v.Rt2 := r.WGap;
                                if r.WData(15 downto 11) /= r.Cw1(15 downto 11) then
                                    v.Flags(FlStAddr2_c) := '1';
                                end if;
                                v.State := Tail_s;
                            end if;
                        else
                            deviation(false);
                        end if;

                    when DataRt_s =>
                        if Valid_v and not Cmd_v and r.WContig = '1' then
                            storeData;
                            v.RtCnt  := r.RtCnt + 1;
                            v.Expect := r.Expect - 1;
                            if r.Expect = 1 then
                                if r.Fmt.Resp2 then
                                    v.State := Status2_s;
                                else
                                    v.State := Tail_s;
                                end if;
                            end if;
                        elsif r.RtCnt = 0 and r.StOnly = '1' then
                            -- A status word with message error or busy alone (BM-MR-06, I25)
                            End_v  := true;
                            Keep_v := true;
                        else
                            deviation(true);
                        end if;

                    when Tail_s =>
                        if Valid_v and not Cmd_v and r.WContig = '1' then
                            -- Word count high (BM-MR-07)
                            v.Flags(FlCntHigh_c) := '1';
                            storeData;
                        else
                            End_v  := true;
                            Keep_v := true;
                        end if;

                    -- coverage off
                    when others =>
                        v.State := Idle_s;
                    -- coverage on

                end case;

            elsif r.AValid = '1' then
                -- Line activity without a word (BM-RC-03)
                v.AValid := '0';
                Free_v   := freeSlot;
                if Free_v >= 0 then
                    v.Busy(Free_v) := '1';
                    v.WrSlot       := Free_v;
                    v.WrK          := 0;
                    v.Wr           := WrShort_s;
                    v.ShInfo       := RecAct_c & toSl(Bus_g = 1) & "0000000000000";
                    v.ShData       := r.ALen;
                    v.ShGap        := (others => '0');
                    v.ShTt         := r.ATt;
                else
                    v.Lost := '1';
                end if;

            elsif r.State /= Idle_s then
                -- No word event: the end of the response window or of the wait for a contiguous word
                if r.State = Status1_s or r.State = Status2_s then
                    Lim_v := to_integer(unsigned(Cfg_Timeout)) + StExtra_c;
                else
                    Lim_v := ContLim_c;
                end if;
                if r.Elapsed >= Lim_v then
                    End_v := true;

                    case r.State is
                        when Status1_s => v.Flags(FlNoResp1_c) := '1';
                        when Status2_s => v.Flags(FlNoResp2_c) := '1';
                        when Cmd2_s | DataBc_s => v.Flags(FlCntLow_c) := '1';
                        when DataRt_s =>
                            if r.RtCnt /= 0 or r.StOnly = '0' then
                                v.Flags(FlCntLow_c) := '1';
                            end if;
                        when others => null;
                    end case;

                end if;
            end if;

            -- End of the message: the header goes into its slot, or the record is lost without a slot
            if End_v then
                if Keep_v then
                    v.WValid := '1';
                end if;
                if r.NoSlot = '1' then
                    v.Lost  := '1';
                    v.State := Idle_s;
                else
                    v.State  := End_s;
                    v.Wr     := WrHdr_s;
                    v.WrK    := 0;
                    v.WrSlot := r.Slot;
                end if;
            end if;
        end if;

        -- New word event and activity without a word, kept until they are handled
        if Rx_Valid = '1' then
            if v.WValid = '0' then
                v.WValid  := '1';
                v.WSync   := Rx_Sync;
                v.WData   := Rx_Data;
                v.WErr    := Rx_Error;
                v.WContig := Rx_Contig;
                v.WGap    := Rx_Gap;
                v.WOwn    := Rx_Own;
                v.WTt     := Time_Tag;
                v.WAge    := 0;
            else
                -- Not reached at the word rate of a bus (architecture section 7)
                v.Lost := '1';
            end if;
        end if;
        if Rx_NoWord = '1' and Cfg_Activity = '1' then
            if v.AValid = '0' then
                v.AValid := '1';
                v.ALen   := Rx_NoWordLen;
                v.ATt    := Time_Tag;
            else
                v.Lost := '1';
            end if;
        end if;

        r_next <= v;
    end process;

    -- Outputs
    Sup_Out   <= r.SupOut;
    Rec_Valid <= r.RecValid;
    Rec_Slot  <= std_logic_vector(to_unsigned(r.RecSlot, 2));
    Rec_Len   <= std_logic_vector(to_unsigned(r.RecLen, 6));
    Rec_Msg   <= r.RecMsg;
    Rec_Cw1   <= r.RecCw1;
    Rec_Cw2   <= r.RecCw2;
    Rec_RtRt  <= r.RecRtRt;
    Rec_Lost  <= r.Lost;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' or Active = '0' then
                r.State    <= Idle_s;
                r.NoSlot   <= '0';
                r.Elapsed  <= 0;
                r.Busy     <= (others => '0');
                r.WValid   <= '0';
                r.WAge     <= 0;
                r.AValid   <= '0';
                r.Wr       <= WrIdle_s;
                r.WrK      <= 0;
                r.BufWrEna <= '0';
                r.SupOut   <= '0';
                r.RecValid <= '0';
                r.Lost     <= '0';
            end if;
        end if;
    end process;

    -- Message buffer: four slots of 64 words with SECDED (BM-FT-03)
    i_buf : entity olo.olo_ft_ram_sdp
        generic map (
            Depth_g        => BufWords_c,
            Width_g        => 16,
            RamRdLatency_g => 1,
            EccPipeline_g  => 1
        )
        port map (
            Clk            => Clk,
            Rst            => Rst,
            Wr_Addr        => r.BufWrAddr,
            Wr_Ena         => r.BufWrEna,
            Wr_Data        => r.BufWrData,
            Rd_Addr        => Buf_RdAddr,
            Rd_Ena         => Buf_RdEna,
            Rd_Data        => Buf_RdData,
            Rd_Valid       => Buf_RdValid,
            Rd_EccSec      => open,
            Rd_EccDed      => Buf_RdDed,
            ErrInj_BitFlip => ErrInj_BitFlip,
            ErrInj_Valid   => ErrInj_Valid
        );

end architecture;
