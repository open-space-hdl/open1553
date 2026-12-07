---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Protocol control of the data block transfer engine of the RT (DB-1): watches the protocol
-- subaddresses, evaluates the distribution transfer descriptors at the frame synchronizations,
-- maintains the DTC and the ATR, prepares and feeds the acquisition transfers and checks the ATC;
-- every memory access is an operation of the memory job unit, issued by priority.
--
-- Documentation: hdl/o1553_dbt/docs/architecture.md (sections 5 to 7)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_codec_pkg.halfBitCycles;
    use work.o1553_bc_pkg.toSl;
    use work.o1553_rt_pkg.all;
    use work.o1553_dbt_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_dbt_rt is
    generic (
        ClkFreq_g : real
    );
    port (
        Clk              : in    std_logic;
        Rst              : in    std_logic;
        -- Active state and the configuration taken at the activation (o1553_dbt)
        Active           : in    std_logic;
        Cfg_RingBase     : in    std_logic_vector(12 downto 0);
        Cfg_RingSize     : in    std_logic_vector(13 downto 0);
        Cfg_AcqBase      : in    std_logic_vector(12 downto 0);
        Cfg_M1En         : in    std_logic;
        Cfg_M1Sa         : in    std_logic_vector(4 downto 0);
        Cfg_RdIdx        : in    std_logic_vector(12 downto 0);
        -- Submit of an acquisition and commands
        Cfg_AcqSize      : in    std_logic_vector(11 downto 0);
        Cfg_AcqQos       : in    std_logic;
        Cfg_AcqMode      : in    std_logic;
        Cmd_AcqSubmit    : in    std_logic;
        Cmd_AcqReset     : in    std_logic;
        Cmd_Clr          : in    std_logic;
        -- State of o1553_rt
        Rt_FrameSync     : in    std_logic;
        Rt_SyncData      : in    std_logic_vector(15 downto 0);
        Rt_ResetReq      : in    std_logic;
        Stat_TxInUse     : in    std_logic;
        Stat_TxInUseSa   : in    std_logic_vector(4 downto 0);
        Stat_TxInUsePend : in    std_logic;
        Stat_TxInUseBuf  : in    std_logic;
        -- Operations of the memory job unit
        Op_Valid         : out   std_logic;
        Op_Ready         : in    std_logic;
        Op_Code          : out   Op_t;
        Op_Src           : out   std_logic_vector(12 downto 0);
        Op_Dst           : out   std_logic_vector(12 downto 0);
        Op_DstRing       : out   std_logic;
        Op_N             : out   std_logic_vector(3 downto 0);
        Op_Data          : out   Slv16Arr4_t;
        Op_Dep           : out   std_logic_vector(3 downto 0);
        Op_Zero          : out   std_logic;
        Op_Filler        : out   std_logic;
        Op_Sel           : out   std_logic;
        Op_Done          : in    std_logic;
        Op_RdData        : in    Slv16Arr4_t;
        Op_Ded           : in    std_logic_vector(3 downto 0);
        -- State and events (architecture section 3.3)
        Stat_DtdPending  : out   std_logic;
        Stat_DistResult  : out   std_logic_vector(2 downto 0);
        Stat_AcqState    : out   std_logic_vector(1 downto 0);
        Stat_AcqResult   : out   std_logic_vector(3 downto 0);
        Stat_Late        : out   std_logic;
        Stat_Ded         : out   std_logic;
        Stat_Refused     : out   std_logic;
        Stat_DtcCount    : out   std_logic_vector(7 downto 0);
        Stat_Abc         : out   std_logic_vector(7 downto 0);
        Stat_Frames      : out   std_logic_vector(7 downto 0);
        Stat_WrIdx       : out   std_logic_vector(12 downto 0);
        Stat_Lost        : out   std_logic_vector(15 downto 0);
        Ev_Block         : out   std_logic;
        Ev_LengthError   : out   std_logic;
        Ev_AcqDone       : out   std_logic;
        Ev_Reset         : out   std_logic;
        Ev_Overflow      : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_dbt_rt is

    constant H_c      : positive := halfBitCycles(ClkFreq_g);
    -- Period of the watch rounds: 8 H, 4 us (DB-WA-01)
    constant Watch_c  : positive := 8 * H_c;
    constant Ring_c   : positive := 8192;
    -- Jobs of a round: the counts of the data subaddresses 11 to 26 four at a time (round indexes 0, 4, 8, 12),
    -- then those of 27, 28, 1 and, in a watch round with mode 1, the mode 1 subaddress (round index 16)
    constant RiProt_c : natural := Segs_c;
    -- The segments of an acquisition are in place: the ATR is queued
    constant AqAtr_c  : natural := 63;

    type Task_t is (TkNone_s, TkSel_s, TkM1Rx_s, TkRefill_s, TkRound_s, TkEval_s, TkRead_s, TkPw_s, TkAcq_s);

    type Read_t is (RdDtd_s, RdCfg_s, RdAtc_s);

    constant NoDep_c : std_logic_vector(3 downto 0) := "0000";

    type Eval_t is (EvIdle_s, EvWait_s, EvStatus_s, EvCopy_s, EvLock_s, EvFix_s, EvHeader_s);

    type Seg2_t is array (0 to 1) of natural range 0 to 63;

    -- Kind of the ATR being written: the pattern after a granted reset, a reset request, a transfer
    type AtrKind_t is (AkIdle_s, AkReset_s, AkXfer_s);

    type TwoProcess_r is record
        ActiveR    : std_logic;
        Init       : std_logic;
        -- Operation in progress
        OpValid    : std_logic;
        OpBusy     : std_logic;
        OpCode     : Op_t;
        OpSrc      : std_logic_vector(12 downto 0);
        OpDst      : std_logic_vector(12 downto 0);
        OpDstRing  : std_logic;
        OpN        : natural range 0 to Chunk_c;
        OpData     : Slv16Arr4_t;
        OpDep      : std_logic_vector(3 downto 0);
        OpZero     : std_logic;
        OpFiller   : std_logic;
        OpSel      : std_logic;
        Cur        : Task_t;
        -- Watch and frame rounds (DB-WA-01, DB-WA-05)
        WatchCnt   : natural range 0 to Watch_c;
        RoundReq   : std_logic;
        FrameReq   : std_logic;
        RoundBusy  : std_logic;
        RoundFrame : std_logic;
        RoundIdx   : natural range 0 to RiProt_c + 4;
        FrameNum   : std_logic_vector(7 downto 0);
        -- Message counts: last read and last taken; references of the data subaddresses
        Cnt27      : std_logic_vector(15 downto 0);
        Cnt28      : std_logic_vector(15 downto 0);
        Cnt1       : std_logic_vector(15 downto 0);
        CntM1      : std_logic_vector(15 downto 0);
        Done27     : std_logic_vector(15 downto 0);
        Done28     : std_logic_vector(15 downto 0);
        Done1      : std_logic_vector(15 downto 0);
        DoneM1     : std_logic_vector(15 downto 0);
        Ref        : CntArr_t;
        Chg        : std_logic_vector(Segs_c - 1 downto 0);
        LateSeg    : std_logic_vector(Segs_c - 1 downto 0);
        FrM1       : std_logic_vector(15 downto 0);
        -- Received DTD waiting for the frame synchronization (DB-WA-03)
        DtdPend    : std_logic;
        DtdW0      : std_logic_vector(15 downto 0);
        DtdW1      : std_logic_vector(15 downto 0);
        -- Sequence-locked reads of the DTD, word 1 of SA 1 and the ATC; the first count is that of the round
        AtcReq     : std_logic;
        RdKind     : Read_t;
        RdC1       : std_logic_vector(15 downto 0);
        -- DTC and ATR, and their writes with the buffer switch (DB-DI-09, DB-AQ-04)
        DtcW0      : std_logic_vector(15 downto 0);
        DtcW1      : std_logic_vector(15 downto 0);
        DtcReq     : std_logic;
        AtrW0      : std_logic_vector(15 downto 0);
        AtrW1      : std_logic_vector(15 downto 0);
        AtrKind    : AtrKind_t;
        AtrReq     : std_logic;
        PwBusy     : std_logic;
        PwAtr      : std_logic;
        PwKind     : AtrKind_t;
        PwW0       : std_logic_vector(15 downto 0);
        PwW1       : std_logic_vector(15 downto 0);
        PwStep     : natural range 0 to 2;
        PwTarget   : std_logic;
        -- Mode 1 collection of the frame being received (architecture section 5.1)
        ColOpen    : std_logic;
        ColPos     : natural range 0 to Ring_c - 1;
        ColCnt     : natural range 0 to MaxWords_c;
        ColFull    : std_logic;
        ColMiss    : std_logic;
        ColDed     : std_logic;
        ColAband   : std_logic;
        M1Busy     : std_logic;
        M1Step     : natural range 0 to 2;
        M1C1       : std_logic_vector(15 downto 0);
        M1Pub      : std_logic;
        M1Wc       : natural range 0 to 32;
        M1J        : natural range 0 to 32;
        M1Ded      : std_logic;
        -- Evaluation of a DTD (DB-DI-01 to DB-DI-10)
        EvState    : Eval_t;
        EvW0       : std_logic_vector(15 downto 0);
        EvW1       : std_logic_vector(15 downto 0);
        EvChg      : std_logic_vector(Segs_c - 1 downto 0);
        EvFrame    : std_logic_vector(7 downto 0);
        EvP        : natural range 0 to Ring_c - 1;
        EvL        : natural range 0 to HdrWords_c + MaxWords_c;
        EvK        : natural range 0 to Segs_c;
        EvJ        : natural range 0 to MaxWords_c + 1;
        EvOk       : std_logic_vector(Segs_c - 1 downto 0);
        EvPub      : std_logic_vector(Segs_c - 1 downto 0);
        EvColCnt   : natural range 0 to MaxWords_c;
        EvIncompl  : std_logic;
        EvDed      : std_logic;
        -- Acquisition (DB-AQ-01 to DB-AQ-06, DB-RS-02, DB-RS-03)
        AqState    : AcqState_t;
        AqResult   : AcqRes_t;
        AqDedAfter : std_logic;
        AqSize     : std_logic_vector(11 downto 0);
        AqQos      : std_logic;
        AqMode     : std_logic;
        AqSa       : natural range 0 to 31;
        AqK        : natural range 0 to AqAtr_c;
        AqJ        : natural range 0 to 32;
        AqStep     : natural range 0 to 2;
        AqBusy     : std_logic;
        AqTarget   : std_logic;
        Abc        : unsigned(7 downto 0);
        Frames     : unsigned(7 downto 0);
        -- Mode 1 transmit: segment and state of each buffer, selection, refill (DB-AQ-03)
        TxSeg      : Seg2_t;
        TxValid    : std_logic_vector(1 downto 0);
        TxSel      : std_logic;
        TxNext     : natural range 0 to 64;
        TxInUseR   : std_logic;
        TxTaken    : std_logic;
        RfReq      : std_logic;
        RfBuf      : std_logic;
        RfJ        : natural range 0 to 32;
        -- Ring
        WrIdx      : natural range 0 to Ring_c - 1;
        Seq        : unsigned(15 downto 0);
        Lost       : unsigned(15 downto 0);
        -- State and events
        DistResult : DistRes_t;
        Late       : std_logic;
        Ded        : std_logic;
        Refused    : std_logic;
        EvBlock    : std_logic;
        EvLength   : std_logic;
        EvAcqDone  : std_logic;
        EvReset    : std_logic;
        EvOvf      : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;

    -- Free words of the ring for a record that starts at ring word p (DB-RG-02)
    function ringFree (
        p  : natural;
        rd : natural;
        s  : natural) return integer is
    begin
        return s - 1 - ((p - rd) mod s);
    end function;

    function ringAdd (
        p : natural;
        n : natural;
        s : natural) return natural is
    begin
        return (p + n) mod s;
    end function;

    -- Messages counted between two reads of a 16-bit message count
    function cntDiff (
        a : std_logic_vector(15 downto 0);
        b : std_logic_vector(15 downto 0)) return natural is
    begin
        return to_integer(unsigned(a) - unsigned(b));
    end function;

    -- The buffer of a transmit subaddress is in use by the RT (o1553_rt RT-BF-02)
    function inUse (
        txInUse : std_logic;
        txSa    : std_logic_vector(4 downto 0);
        pend    : std_logic;
        buf     : std_logic;
        sa      : natural;
        target  : std_logic) return boolean is
    begin
        return txInUse = '1' and to_integer(unsigned(txSa)) = sa and (pend = '1' or buf = target);
    end function;

    -- Next block count: 1 after a reset, then up to 255 and 1 again (ECSS 8.6.2.2d7)
    function nextCount (c : unsigned(7 downto 0)) return unsigned is
    begin
        if c = 0 or c = 255 then
            return to_unsigned(1, 8);
        end if;
        return c + 1;
    end function;

    -- Segment of copy step s: the segment on the mode 1 subaddress first (first < segs), then the others in their
    -- order (architecture section 5.1)
    function copySeg (
        s     : natural;
        first : natural;
        segs  : natural) return natural is
    begin
        if first >= segs then
            return s;
        elsif s = 0 then
            return first;
        elsif s - 1 < first then
            return s - 1;
        end if;
        return s;
    end function;

    function bufIdx (b : std_logic) return natural is
    begin
        if b = '1' then
            return 1;
        end if;
        return 0;
    end function;

begin

    p_comb : process (all) is
        variable v         : TwoProcess_r;
        variable S_v       : natural range 1 to Ring_c;
        variable Rd_v      : natural range 0 to Ring_c - 1;
        variable M1Sa_v    : natural range 0 to 31;
        variable AcqB_v    : natural range 0 to Ring_c - 1;
        variable Bytes_v   : natural range 0 to 4096;
        variable W_v       : natural range 0 to MaxWords_c;
        variable Segs_v    : natural range 0 to 64;
        variable AqBytes_v : natural range 0 to 4096;
        variable N_v       : natural range 0 to 32;
        variable Ok_v      : boolean;
        variable Wait_v    : boolean;
        variable Lost_v    : boolean;
        variable Late_v    : boolean;
        variable Word_v    : std_logic_vector(15 downto 0);
        variable W0_v      : std_logic_vector(15 downto 0);
        variable W1_v      : std_logic_vector(15 downto 0);
        variable WDed_v    : boolean;
        variable CDed_v    : boolean;
        variable C_v       : std_logic_vector(15 downto 0);
        variable Sa_v      : natural range 0 to 31;
        variable Wc_v      : natural range 0 to 32;
        variable InUse_v   : std_logic;
        variable NewPos_v  : natural range 0 to Ring_c - 1;
        variable Miss_v    : std_logic;
        variable Reset_v   : boolean;
        variable AqRst_v   : boolean;
        variable LostN_v   : natural range 0 to 1;
        variable Hdr_v     : Slv16Arr4_t;
        variable First_v   : natural range 0 to 63;
        variable Kc_v      : natural range 0 to Segs_c;
        variable FrPath_v  : boolean;
        variable M1Rx_v    : boolean;
        variable Cond_v    : boolean;
        variable AtrDone_v : boolean;

        -- Issue an operation of the memory job unit for task t
        procedure issue (
            t      : Task_t;
            code   : Op_t;
            src    : unsigned(12 downto 0);
            dst    : unsigned(12 downto 0);
            ring   : std_logic;
            n      : natural;
            zero   : std_logic;
            filler : std_logic;
            sel    : std_logic) is
        begin
            v.OpValid   := '1';
            v.OpBusy    := '1';
            v.Cur       := t;
            v.OpCode    := code;
            v.OpSrc     := std_logic_vector(src);
            v.OpDst     := std_logic_vector(dst);
            v.OpDstRing := ring;
            v.OpN       := n;
            v.OpDep     := NoDep_c;
            v.OpZero    := zero;
            v.OpFiller  := filler;
            v.OpSel     := sel;
        end procedure;

        -- A listed read of n words (architecture section 6.1); dep marks the addresses in the receive buffer that
        -- the first word read, a receive status word, names
        procedure readList (
            t   : Task_t;
            a0  : unsigned(12 downto 0);
            a1  : unsigned(12 downto 0);
            a2  : unsigned(12 downto 0);
            a3  : unsigned(12 downto 0);
            n   : natural;
            dep : std_logic_vector(3 downto 0)) is
        begin
            issue(t, OpRead_c, a0, (others => '0'), '0', n, '0', '0', '0');
            v.OpData(0) := "000" & std_logic_vector(a0);
            v.OpData(1) := "000" & std_logic_vector(a1);
            v.OpData(2) := "000" & std_logic_vector(a2);
            v.OpData(3) := "000" & std_logic_vector(a3);
            v.OpDep     := dep;
        end procedure;

        -- The read of one word
        procedure read1 (
            t    : Task_t;
            addr : unsigned(12 downto 0)) is
        begin
            readList(t, addr, addr, addr, addr, 1, NoDep_c);
        end procedure;

        -- Reopen the mode 1 collection at ring word p (architecture section 5.1); the messages counted up to the
        -- frame round belong to the frame before
        procedure reopen (
            p    : natural;
            frm1 : std_logic_vector(15 downto 0)) is
        begin
            v.ColPos   := p;
            v.ColCnt   := 0;
            v.ColFull  := '0';
            v.ColMiss  := '0';
            v.ColDed   := '0';
            v.ColAband := '0';
            v.ColOpen  := '1';
            if cntDiff(frm1, v.DoneM1) < 32768 then
                v.DoneM1 := frm1;
            end if;
        end procedure;

        -- Reset of the acquisition protocol (DB-RS-02): the reset request in the ATR
        procedure acqReset is
        begin
            v.AqState := AqResetOut_c;
            v.AqStep  := 0;
            v.AqK     := 0;
            v.AtrW0   := (others => '0');
            v.AtrW1   := "010" & std_logic_vector(to_unsigned(SaData0_c, 5)) & x"00";
            v.AtrKind := AkReset_s;
            v.AtrReq  := '1';
            v.Abc     := (others => '0');
            v.TxValid := "00";
            v.RfReq   := '0';
            v.Frames  := (others => '0');
        end procedure;

        -- A deadline missed (DB-TM-04)
        procedure late is
        begin
            v.Late  := '1';
            v.EvOvf := '1';
        end procedure;

        -- The DTC after an evaluation: SIZE, mode, SA and block count of the DTD (DB-DI-06, DB-DI-07)
        procedure setDtc (
            w0   : std_logic_vector(15 downto 0);
            w1   : std_logic_vector(15 downto 0);
            err  : std_logic;
            rstf : std_logic) is
        begin
            v.DtcW0            := w0;
            v.DtcW1            := w1;
            v.DtcW1(PwQos_c)   := err;
            v.DtcW1(PwReset_c) := rstf;
            v.DtcReq           := '1';
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        v           := r;
        v.OpValid   := '0';
        v.EvBlock   := '0';
        v.EvLength  := '0';
        v.EvAcqDone := '0';
        v.EvReset   := '0';
        v.EvOvf     := '0';
        v.ActiveR   := Active;
        S_v         := minimum(Ring_c, maximum(1, to_integer(unsigned(Cfg_RingSize))));
        Rd_v        := to_integer(unsigned(Cfg_RdIdx)) mod S_v;
        M1Sa_v      := to_integer(unsigned(Cfg_M1Sa));
        AcqB_v      := to_integer(unsigned(Cfg_AcqBase));
        Bytes_v     := sizeBytes(r.EvW0(11 downto 0));
        W_v         := blockWords(Bytes_v);
        Segs_v      := segments(Bytes_v);
        AqBytes_v   := sizeBytes(r.AqSize);
        -- The segment on the mode 1 subaddress is copied first: a mode 1 block of the next frame may write there at
        -- once (architecture section 5.1)
        First_v := 63;
        if Cfg_M1En = '1' and M1Sa_v >= SaData0_c and M1Sa_v <= SaDataN_c then
            First_v := M1Sa_v - SaData0_c;
        end if;
        Kc_v := minimum(Segs_c, copySeg(r.EvK, First_v, Segs_v));
        -- A message of the mode 1 subaddress to copy: a copy in progress, a new message while the collection is
        -- open, or the last message of the frame ended before the decision (architecture section 5.1)
        M1Rx_v := r.M1Step /= 0 or (r.ColOpen = '1' and r.CntM1 /= r.DoneM1) or
                  (r.EvState = EvWait_s and r.CntM1 = r.FrM1 and r.DoneM1 /= r.FrM1);
        -- From the frame synchronization to the decision of its evaluation (architecture section 5.3)
        FrPath_v := r.FrameReq = '1' or (r.RoundBusy = '1' and r.RoundFrame = '1') or r.EvState = EvWait_s or
                    r.EvState = EvStatus_s;
        -- The ATR last requested is written: no ATR write requested or in progress; a write of the DTC does not
        -- count (DB-AQ-05, DB-AQ-06, DB-RS-03)
        AtrDone_v := r.AtrReq = '0' and (r.PwBusy = '0' or r.PwAtr = '0');
        Reset_v   := false;
        AqRst_v   := false;
        LostN_v   := 0;

        if Cmd_Clr = '1' then
            v.Lost    := (others => '0');
            v.Late    := '0';
            v.Ded     := '0';
            v.Refused := '0';
        end if;

        -------------------------------------------------------------------------------------------
        -- Results of the operation in progress
        -------------------------------------------------------------------------------------------
        if Op_Done = '1' and r.OpBusy = '1' then
            v.OpBusy := '0';

            case r.Cur is

                when TkRound_s =>
                    -- The message counts of a job of a round (DB-WA-01, DB-WA-05); a count read with a double error
                    -- is not taken (DB-FT-03)
                    if r.RoundIdx < Segs_c then

                        -- Four data subaddresses; a frame round reads the mode 1 subaddress among them
                        for k in 0 to Segs_c - 1 loop
                            if k / 4 = r.RoundIdx / 4 then
                                C_v := Op_RdData(k mod 4);
                                if Op_Ded(k mod 4) = '1' then
                                    v.Ded := '1';
                                else
                                    if r.Init = '0' and C_v /= r.Ref(k) then
                                        v.Chg(k) := '1';
                                        -- A segment that the running evaluation has not taken is superseded
                                        -- (DB-TM-04)
                                        if r.EvState = EvCopy_s or r.EvState = EvLock_s then
                                            v.LateSeg(k) := '1';
                                        end if;
                                    end if;
                                    v.Ref(k) := C_v;
                                    if SaData0_c + k = M1Sa_v then
                                        v.CntM1 := C_v;
                                        v.FrM1  := C_v;
                                        if r.Init = '1' then
                                            v.DoneM1 := C_v;
                                        end if;
                                    end if;
                                end if;
                            end if;
                        end loop;

                        v.RoundIdx := r.RoundIdx + 4;
                    else
                        -- Subaddresses 27, 28 and 1 and, in a watch round with mode 1, the mode 1 subaddress
                        if Op_Ded(0) = '1' then
                            v.Ded := '1';
                        else
                            v.Cnt27 := Op_RdData(0);
                            if r.Init = '1' then
                                v.Done27 := Op_RdData(0);
                            end if;
                        end if;
                        if Op_Ded(1) = '1' then
                            v.Ded := '1';
                        else
                            v.Cnt28 := Op_RdData(1);
                            if r.Init = '1' then
                                v.Done28 := Op_RdData(1);
                            end if;
                        end if;
                        if Op_Ded(2) = '1' then
                            v.Ded := '1';
                        else
                            v.Cnt1 := Op_RdData(2);
                            if r.Init = '1' then
                                v.Done1 := Op_RdData(2);
                            end if;
                        end if;
                        if r.OpN = 4 then
                            if Op_Ded(3) = '1' then
                                v.Ded := '1';
                            else
                                v.CntM1 := Op_RdData(3);
                            end if;
                        end if;
                        -- End of the round
                        v.RoundBusy := '0';
                        if r.Init = '1' then
                            -- End of the activation: the RT reset of DB-RS-01
                            v.Init  := '0';
                            Reset_v := true;
                        elsif r.RoundFrame = '1' then
                            -- End of a frame round: the collection of the frame ended is closed; the evaluation of
                            -- its DTD and the check of the ATC follow (DB-DI-01, DB-AQ-05, DB-RS-03)
                            v.ColOpen := '0';
                            if (r.AqState = AqResetOut_c or r.AqState = AqOutst_c) and AtrDone_v and
                               v.Cnt28 /= r.Done28 then
                                v.AtcReq := '1';
                            end if;
                            if r.EvState = EvIdle_s then
                                v.EvState := EvWait_s;
                                v.EvChg   := v.Chg;
                                v.EvFrame := r.FrameNum;
                            else
                                -- The evaluation of the frame before still runs: the DTD of the frame ended is not
                                -- evaluated, whether it has been read or is still to be read; it counts as taken
                                -- (DB-DI-01, DB-TM-04)
                                if r.DtdPend = '1' or v.Cnt27 /= r.Done27 then
                                    late;
                                end if;
                                v.DtdPend := '0';
                                v.Done27  := v.Cnt27;
                                -- A decided evaluation has its record space: the collection of the next frame lies
                                -- behind it; an evaluation still to decide opens it at its decision
                                if r.EvState /= EvWait_s and r.EvState /= EvStatus_s then
                                    reopen(r.ColPos, v.FrM1);
                                end if;
                            end if;
                        end if;
                    end if;

                when TkM1Rx_s =>
                    -- Copy of a message of the mode 1 subaddress into the collection (DB-WA-02, DB-TM-02)
                    if r.M1Step = 0 then
                        Word_v := Op_RdData(0);
                        -- The RT writes word counts up to 32; a status word read with a double error may show more
                        -- and is not taken
                        Wc_v := minimum(32, to_integer(unsigned(Word_v(6 downto 1))));
                        if Op_Ded(0) = '1' then
                            v.Ded    := '1';
                            v.DoneM1 := r.M1C1;
                            v.M1Busy := '0';
                        elsif Word_v(StBcst_c) = '1' or Wc_v = 0 or r.ColAband = '1' then
                            v.DoneM1 := r.M1C1;
                            v.M1Busy := '0';
                        elsif r.ColFull = '1' or r.ColCnt + Wc_v > MaxWords_c or
                              HdrWords_c + r.ColCnt + Wc_v > ringFree(r.ColPos, Rd_v, S_v) then
                            v.ColFull := '1';
                            v.DoneM1  := r.M1C1;
                            v.M1Busy  := '0';
                        else
                            v.M1Pub  := Word_v(StBuf_c);
                            v.M1Wc   := Wc_v;
                            v.M1J    := 0;
                            v.M1Ded  := '0';
                            v.M1Step := 1;
                        end if;
                    elsif r.M1Step = 1 then
                        if Op_Ded(0) = '1' then
                            v.M1Ded := '1';
                        end if;
                        v.M1J := r.M1J + r.OpN;
                        if r.M1J + r.OpN >= r.M1Wc then
                            v.M1Step := 2;
                        end if;
                    else
                        -- Second count of the sequence lock: the words count only when it is unchanged; a count read
                        -- with a double error is not taken (DB-FT-03)
                        if Op_Ded(0) = '1' then
                            v.Ded := '1';
                        end if;
                        if Op_Ded(0) = '0' and Op_RdData(0) = r.M1C1 then
                            v.ColCnt := r.ColCnt + r.M1Wc;
                            if r.M1Ded = '1' then
                                v.ColDed := '1';
                            end if;
                        else
                            v.ColMiss := '1';
                            late;
                        end if;
                        v.DoneM1 := r.M1C1;
                        v.M1Step := 0;
                        v.M1Busy := '0';
                    end if;

                when TkSel_s =>
                    v.TxSel := r.OpSel;
                    if Op_Ded(0) = '1' then
                        v.Ded := '1';
                    end if;

                when TkRefill_s =>
                    if Op_Ded(0) = '1' then
                        v.AqDedAfter := '1';
                    end if;
                    v.RfJ := r.RfJ + r.OpN;
                    if r.RfJ + r.OpN >= segWords(AqBytes_v, r.TxNext) then
                        v.TxSeg(bufIdx(r.RfBuf))   := r.TxNext;
                        v.TxValid(bufIdx(r.RfBuf)) := '1';
                        v.TxNext                   := r.TxNext + 1;
                        v.RfReq                    := '0';
                    end if;

                when TkRead_s =>
                    -- Sequence-locked read of the DTD, word 1 of SA 1 or the ATC in one listed read: the status word,
                    -- the words of the buffer it names and the count; the first count is that of the round (DB-WA-02)
                    Word_v := Op_RdData(0);
                    -- Word count limited as in the copy of a mode 1 message
                    Wc_v := minimum(32, to_integer(unsigned(Word_v(6 downto 1))));
                    W0_v := Op_RdData(1);
                    if r.RdKind = RdCfg_s then
                        W1_v   := Op_RdData(1);
                        C_v    := Op_RdData(2);
                        WDed_v := Op_Ded(1) = '1';
                        CDed_v := Op_Ded(2) = '1';
                        Ok_v   := Op_Ded(0) = '0' and Word_v(StBcst_c) = '0' and Wc_v >= 2;
                    else
                        W1_v   := Op_RdData(2);
                        C_v    := Op_RdData(3);
                        WDed_v := Op_Ded(1) = '1' or Op_Ded(2) = '1';
                        CDed_v := Op_Ded(3) = '1';
                        Ok_v   := Op_Ded(0) = '0' and Word_v(StBcst_c) = '0' and Wc_v = 2;
                    end if;
                    -- A status word or count read with a double error, or a word of a message to take (DB-FT-03)
                    if Op_Ded(0) = '1' or CDed_v or (Ok_v and WDed_v) then
                        v.Ded := '1';
                    end if;
                    if Ok_v and not WDed_v and not CDed_v and C_v = r.RdC1 then

                        case r.RdKind is

                            when RdDtd_s =>
                                v.DtdW0   := W0_v;
                                v.DtdW1   := W1_v;
                                v.DtdPend := '1';

                            when RdCfg_s =>
                                -- Reset services command, bit 15 of ECSS Table 8-10 (DB-WA-04)
                                if W1_v(0) = '1' then
                                    AqRst_v := true;
                                end if;

                            when others =>
                                -- ATC (DB-AQ-05, DB-RS-03)
                                if W1_v(PwReset_c) = '1' and (r.AqState = AqResetOut_c or r.AqState = AqOutst_c) then
                                    if r.AqState = AqOutst_c then
                                        v.AqResult  := ArReset_c;
                                        v.EvAcqDone := '1';
                                    end if;
                                    v.AqState := AqIdle_c;
                                    v.AtrW0   := (others => '0');
                                    v.AtrW1   := "000" & std_logic_vector(to_unsigned(SaData0_c, 5)) & x"00";
                                    v.AtrKind := AkIdle_s;
                                    v.AtrReq  := '1';
                                    v.Abc     := (others => '0');
                                    v.TxValid := "00";
                                    v.RfReq   := '0';
                                    v.EvReset := '1';
                                elsif r.AqState = AqOutst_c and W1_v(7 downto 0) = std_logic_vector(r.Abc) then
                                    if r.AqQos = '0' then
                                        v.AqResult := ArCompleted_c;
                                    elsif W1_v(PwQos_c) = '0' then
                                        v.AqResult := ArSuccess_c;
                                    else
                                        v.AqResult := ArFail_c;
                                    end if;
                                    v.AqState   := AqIdle_c;
                                    v.EvAcqDone := '1';
                                    v.TxValid   := "00";
                                    v.RfReq     := '0';
                                end if;

                        end case;

                    end if;

                    -- The message counts as taken, also when it was not acted on

                    case r.RdKind is

                        when RdDtd_s =>
                            v.Done27 := r.RdC1;

                        when RdCfg_s =>
                            v.Done1 := r.RdC1;

                        when others =>
                            v.Done28 := r.RdC1;
                            v.AtcReq := '0';

                    end case;

                when TkPw_s =>
                    -- Write of the DTC or the ATR with the buffer switch of D9
                    if r.PwStep = 0 then
                        if Op_Ded(0) = '1' then
                            v.PwTarget := '0';
                            v.Ded      := '1';
                        else
                            v.PwTarget := not Op_RdData(0)(CtrlTxBuf_c);
                        end if;
                        v.PwStep := 1;
                    elsif r.PwStep = 1 then
                        v.PwStep := 2;
                    else
                        if Op_Ded(0) = '1' then
                            v.Ded := '1';
                        end if;
                        v.PwStep := 0;
                        v.PwBusy := '0';
                        if r.PwAtr = '1' then
                            v.Frames := (others => '0');
                            if r.PwKind = AkXfer_s and r.AqState = AqPrepare_c then
                                v.AqState := AqOutst_c;
                            end if;
                        end if;
                    end if;

                when TkAcq_s =>
                    -- Preparation of an acquisition: segments into the transmit buffers (DB-AQ-02, DB-AQ-03)
                    if r.AqStep = 0 then
                        if Op_Ded(0) = '1' then
                            v.AqTarget := '0';
                            v.Ded      := '1';
                        else
                            v.AqTarget := not Op_RdData(0)(CtrlTxBuf_c);
                        end if;
                        if r.AqMode = '1' and r.AqK = 1 then
                            -- The second segment of mode 1 goes into the buffer that is not selected
                            v.AqTarget := not r.TxSel;
                        end if;
                        v.AqJ    := 0;
                        v.AqStep := 1;
                    elsif r.AqStep = 1 then
                        if Op_Ded(0) = '1' then
                            -- A double error in the acquisition buffer before the ATR ends the transfer (DB-FT-04)
                            v.AqResult  := ArDed_c;
                            v.EvAcqDone := '1';
                            v.AqState   := AqIdle_c;
                            v.AqStep    := 0;
                            v.AqBusy    := '0';
                        else
                            v.AqJ := r.AqJ + r.OpN;
                            if r.AqJ + r.OpN >= segWords(AqBytes_v, r.AqK) then
                                if r.AqMode = '1' and r.AqK = 1 then
                                    -- Not selected: the RT takes the first segment first
                                    v.TxSeg(bufIdx(r.AqTarget))   := 1;
                                    v.TxValid(bufIdx(r.AqTarget)) := '1';
                                    v.AqK                         := 2;
                                    v.AqStep                      := 0;
                                    v.AqBusy                      := '0';
                                else
                                    v.AqStep := 2;
                                end if;
                            end if;
                        end if;
                    else
                        if Op_Ded(0) = '1' then
                            v.Ded := '1';
                        end if;
                        if r.AqMode = '1' then
                            v.TxSel                       := r.AqTarget;
                            v.TxSeg(bufIdx(r.AqTarget))   := 0;
                            v.TxValid(bufIdx(r.AqTarget)) := '1';
                        end if;
                        v.AqK    := r.AqK + 1;
                        v.AqStep := 0;
                        v.AqBusy := '0';
                    end if;
                    Cond_v := (r.AqMode = '0' and v.AqK >= segments(AqBytes_v)) or
                              (r.AqMode = '1' and v.AqK >= minimum(2, segments(AqBytes_v)));
                    if v.AqState = AqPrepare_c and v.AqStep = 0 and v.AqK /= AqAtr_c and Cond_v then
                        -- Every segment in place: the ATR (DB-AQ-04)
                        v.Abc     := nextCount(r.Abc);
                        v.AtrW0   := "0000" & r.AqSize;
                        v.AtrW1   := r.AqQos & '0' & r.AqMode & std_logic_vector(to_unsigned(r.AqSa, 5)) &
                                     std_logic_vector(nextCount(r.Abc));
                        v.AtrKind := AkXfer_s;
                        v.AtrReq  := '1';
                        v.TxNext  := minimum(2, segments(AqBytes_v));
                        v.AqK     := AqAtr_c;
                    end if;

                when TkEval_s =>

                    case r.EvState is

                        when EvStatus_s =>

                            -- Status words of up to four segments: new in the frame, the word count of the segment,
                            -- not broadcast (DB-DI-05)
                            for k in 0 to Segs_c - 1 loop
                                if k / 4 = r.EvK / 4 and k mod 4 < r.OpN then
                                    Word_v     := Op_RdData(k mod 4);
                                    Ok_v       := Op_Ded(k mod 4) = '0' and r.EvChg(k) = '1' and
                                                  Word_v(StBcst_c) = '0' and
                                                  to_integer(unsigned(Word_v(6 downto 1))) = segWords(Bytes_v, k);
                                    v.EvOk(k)  := toSl(Ok_v);
                                    v.EvPub(k) := Word_v(StBuf_c);
                                    if Op_Ded(k mod 4) = '1' then
                                        v.Ded := '1';
                                    end if;
                                end if;
                            end loop;

                            v.EvK := r.EvK + r.OpN;

                        when EvCopy_s =>
                            if Op_Ded(0) = '1' then
                                v.EvDed := '1';
                            end if;
                            v.EvJ := r.EvJ + r.OpN;
                            if r.EvJ + r.OpN >= segWords(Bytes_v, Kc_v) then
                                v.EvJ := 0;
                                if r.EvOk(Kc_v) = '1' then
                                    v.EvState := EvLock_s;
                                else
                                    v.EvK := r.EvK + 1;
                                end if;
                            end if;

                        when EvLock_s =>
                            -- Second count of the sequence lock of segment k (DB-WA-02, DB-TM-03)
                            Late_v := Op_Ded(0) = '1' or Op_RdData(0) /= r.Ref(Kc_v) or r.LateSeg(Kc_v) = '1';
                            if Op_Ded(0) = '1' then
                                v.Ded := '1';
                            end if;
                            v.EvState := EvCopy_s;
                            v.EvK     := r.EvK + 1;
                            if Late_v then
                                late;
                                if r.EvW1(PwQos_c) = '1' then
                                    -- Not delivered: length error; the collection behind the record is dropped
                                    setDtc(r.EvW0, r.EvW1, '1', '0');
                                    v.EvLength   := '1';
                                    v.DistResult := DiLength_c;
                                    v.EvState    := EvIdle_s;
                                    v.ColAband   := '1';
                                    v.ColPos     := r.EvP;
                                else
                                    v.EvIncompl := '1';
                                end if;
                            end if;

                        when EvFix_s =>
                            v.EvJ := r.EvJ + r.OpN;

                        when others =>
                            -- Header written: the write index advances over the record (DB-RG-02)
                            assert r.WrIdx = r.EvP
                                report "o1553_dbt_rt: record not at the write index"
                                severity error;
                            v.WrIdx   := ringAdd(r.EvP, r.EvL, S_v);
                            v.Seq     := r.Seq + 1;
                            v.EvBlock := '1';
                            setDtc(r.EvW0, r.EvW1, '0', '0');
                            if r.EvIncompl = '1' then
                                v.DistResult := DiIncompl_c;
                            else
                                v.DistResult := DiDelivered_c;
                            end if;
                            v.EvState := EvIdle_s;

                    end case;

                -- coverage off
                when others =>
                    null;
                -- coverage on

            end case;

        end if;

        -------------------------------------------------------------------------------------------
        -- Events of the RT and of the host
        -------------------------------------------------------------------------------------------
        -- Frame synchronization: frame round, count of the frames of an outstanding request once its ATR is written
        -- (DB-AQ-06)
        if Rt_FrameSync = '1' and r.Init = '0' and r.ActiveR = '1' then
            v.FrameReq := '1';
            v.FrameNum := Rt_SyncData(7 downto 0);
            if (r.AqState = AqResetOut_c or r.AqState = AqOutst_c) and AtrDone_v and r.Frames /= 255 then
                v.Frames := r.Frames + 1;
            end if;
        end if;

        -- Watch period (DB-WA-01)
        if r.WatchCnt < Watch_c then
            v.WatchCnt := r.WatchCnt + 1;
        else
            v.RoundReq := '1';
        end if;

        -- Mode 1 transmit: the RT takes a buffer of the mode 1 subaddress (DB-AQ-03, DB-TM-04)
        InUse_v := '0';
        if Stat_TxInUse = '1' and to_integer(unsigned(Stat_TxInUseSa)) = r.AqSa and Stat_TxInUsePend = '0' and
           r.AqMode = '1' and r.AqState = AqOutst_c then
            InUse_v := '1';
        end if;
        v.TxInUseR := InUse_v;
        if InUse_v = '1' and r.TxInUseR = '0' then
            v.TxTaken := Stat_TxInUseBuf;
            if r.TxValid(bufIdx(Stat_TxInUseBuf)) = '1' then
                v.TxValid(bufIdx(Stat_TxInUseBuf)) := '0';
            else
                -- The RT sends a buffer whose next segment is not yet written: a refill came too late
                late;
            end if;
        end if;
        if InUse_v = '0' and r.TxInUseR = '1' and r.AqState = AqOutst_c and r.TxNext < segments(AqBytes_v) then
            v.RfReq := '1';
            v.RfBuf := r.TxTaken;
            v.RfJ   := 0;
        end if;

        -- Submit of an acquisition (DB-AQ-01). A write of the DTC or the ATR in progress or requested does not refuse
        -- it: the preparation (priority 7) follows those writes (priority 6), so the ATR after a granted reset is
        -- written before the segments of the transfer
        if Cmd_AcqSubmit = '1' and Active = '1' then
            -- A supported mode: mode 0 up to 1024 bytes, mode 1 when enabled
            Cond_v := (Cfg_AcqMode = '0' and sizeBytes(Cfg_AcqSize) <= MaxBytes0_c) or
                      (Cfg_AcqMode = '1' and Cfg_M1En = '1');
            if r.AqState = AqIdle_c and r.Init = '0' and Cond_v then
                v.AqState    := AqPrepare_c;
                v.AqSize     := Cfg_AcqSize;
                v.AqQos      := Cfg_AcqQos;
                v.AqMode     := Cfg_AcqMode;
                v.AqK        := 0;
                v.AqStep     := 0;
                v.AqDedAfter := '0';
                v.TxValid    := "00";
                v.RfReq      := '0';
                if Cfg_AcqMode = '1' then
                    v.AqSa := M1Sa_v;
                else
                    v.AqSa := SaData0_c;
                end if;
            else
                v.Refused := '1';
            end if;
        end if;

        -- Reset of the RT (DB-RS-01) and of the acquisition protocol (DB-RS-02)
        if Rt_ResetReq = '1' and r.Init = '0' and r.ActiveR = '1' then
            Reset_v := true;
        end if;
        if Cmd_AcqReset = '1' and r.Init = '0' and r.ActiveR = '1' then
            AqRst_v := true;
        end if;
        if Reset_v then
            v.DtcW0            := (others => '0');
            v.DtcW1            := (others => '0');
            v.DtcW1(PwReset_c) := '1';
            v.DtcReq           := '1';
            v.DtdPend          := '0';
            v.EvState          := EvIdle_s;
            reopen(r.WrIdx, v.FrM1);
            AqRst_v            := true;
        end if;
        if AqRst_v then
            acqReset;
        end if;

        -------------------------------------------------------------------------------------------
        -- Evaluation: after the DTD read and the copy of the last mode 1 message of the frame ended,
        -- decide at once; mode 0 decides after the status words of its segments (architecture 5.1)
        -------------------------------------------------------------------------------------------
        Wait_v := r.Cnt27 /= r.Done27 or r.M1Busy = '1';
        Lost_v := false;
        if Cfg_M1En = '1' and r.DoneM1 /= r.FrM1 and r.ColAband = '0' and r.ColFull = '0' then
            if r.CntM1 = r.FrM1 then
                -- The last message of the frame ended is still to be copied
                Wait_v := true;
            else
                -- Superseded before its copy
                Lost_v := true;
            end if;
        end if;
        if r.EvState = EvWait_s and v.EvState = EvWait_s and not Wait_v then
            Miss_v := r.ColMiss;
            if Lost_v then
                late;
                Miss_v := '1';
            end if;
            if r.DtdPend = '0' then
                -- No DTD in the frame ended: the collection starts again at its position
                v.EvState := EvIdle_s;
                reopen(r.ColPos, r.FrM1);
            else
                v.DtdPend   := '0';
                v.EvW0      := r.DtdW0;
                v.EvW1      := r.DtdW1;
                v.EvP       := r.ColPos;
                v.EvK       := 0;
                v.EvJ       := 0;
                v.EvOk      := (others => '0');
                v.LateSeg   := (others => '0');
                v.EvIncompl := '0';
                v.EvDed     := '0';
                Bytes_v     := sizeBytes(r.DtdW0(11 downto 0));
                W_v         := blockWords(Bytes_v);
                v.EvL       := HdrWords_c + W_v;
                v.EvState   := EvIdle_s;
                NewPos_v    := r.ColPos;
                if r.DtdW1(PwReset_c) = '1' then
                    -- Reset flag (DB-DI-02)
                    setDtc(r.DtdW0, r.DtdW1, '0', '1');
                    v.EvReset    := '1';
                    v.DistResult := DiReset_c;
                elsif (r.DtdW1(PwMode_c) = '1' and
                       (Cfg_M1En = '0' or to_integer(unsigned(r.DtdW1(12 downto 8))) /= M1Sa_v)) or
                      (r.DtdW1(PwMode_c) = '0' and Bytes_v > MaxBytes0_c) then
                    -- A mode the RT does not support (DB-DI-03)
                    v.DistResult := DiUnsupp_c;
                elsif r.DtdW1(7 downto 0) = r.DtcW1(7 downto 0) then
                    -- No new data (DB-DI-04)
                    v.DistResult := DiNoNew_c;
                elsif r.DtdW1(PwMode_c) = '1' then
                    -- Mode 1: the collection decides at once (DB-DI-05 to DB-DI-08)
                    if r.ColAband = '1' or r.ColFull = '1' or HdrWords_c + W_v > ringFree(r.ColPos, Rd_v, S_v) then
                        LostN_v      := 1;
                        v.DistResult := DiRingFull_c;
                    elsif r.DtdW1(PwQos_c) = '1' and (r.ColCnt /= W_v or Miss_v = '1') then
                        setDtc(r.DtdW0, r.DtdW1, '1', '0');
                        v.EvLength   := '1';
                        v.DistResult := DiLength_c;
                    else
                        v.EvIncompl := toSl(r.ColCnt < W_v) or Miss_v;
                        v.EvDed     := r.ColDed;
                        v.EvColCnt  := minimum(r.ColCnt, W_v);
                        v.EvJ       := minimum(r.ColCnt, W_v);
                        v.EvState   := EvFix_s;
                        NewPos_v    := ringAdd(r.ColPos, HdrWords_c + W_v, S_v);
                    end if;
                else
                    -- Mode 0: the status words of the segments first
                    v.EvState := EvStatus_s;
                end if;
                if v.EvState /= EvStatus_s then
                    reopen(NewPos_v, r.FrM1);
                end if;
            end if;
        end if;
        -- Mode 0: every status word read (DB-DI-05, DB-DI-06, DB-DI-08)
        if r.EvState = EvStatus_s and r.EvK >= Segs_v and not (r.OpBusy = '1' and r.Cur = TkEval_s) then
            Ok_v := true;

            for k in 0 to Segs_c - 1 loop
                if k < Segs_v and r.EvOk(k) = '0' then
                    Ok_v := false;
                end if;
            end loop;

            v.EvState := EvIdle_s;
            NewPos_v  := r.EvP;
            if r.EvW1(PwQos_c) = '1' and not Ok_v then
                setDtc(r.EvW0, r.EvW1, '1', '0');
                v.EvLength   := '1';
                v.DistResult := DiLength_c;
            elsif r.EvL > ringFree(r.EvP, Rd_v, S_v) then
                LostN_v      := 1;
                v.DistResult := DiRingFull_c;
            else
                v.EvIncompl := toSl(not Ok_v);
                v.EvState   := EvCopy_s;
                v.EvK       := 0;
                v.EvJ       := 0;
                NewPos_v    := ringAdd(r.EvP, r.EvL, S_v);
            end if;
            reopen(NewPos_v, r.FrM1);
        end if;
        if r.EvState = EvCopy_s and r.EvK >= Segs_v and not (r.OpBusy = '1' and r.Cur = TkEval_s) then
            v.EvState := EvHeader_s;
        end if;
        if r.EvState = EvFix_s and not (r.OpBusy = '1' and r.Cur = TkEval_s) and r.EvJ >= W_v and
           (Bytes_v mod 2 = 0 or r.EvColCnt < W_v or r.EvJ > W_v) then
            v.EvState := EvHeader_s;
        end if;

        -------------------------------------------------------------------------------------------
        -- Issue the next operation, by priority (architecture section 6.1)
        -------------------------------------------------------------------------------------------
        if r.OpBusy = '0' and r.OpValid = '0' and Op_Ready = '1' and Active = '1' and r.ActiveR = '1' and
           not Reset_v and not AqRst_v then

            -- Mode 1 transmit: the selected buffer was sent, the other one holds the next segment (1)
            if r.Init = '0' and r.AqMode = '1' and r.AqState = AqOutst_c and r.TxValid(bufIdx(r.TxSel)) = '0' and
               r.TxValid(bufIdx(not r.TxSel)) = '1' then
                issue(TkSel_s, OpCtrl_c, descAddr('1', r.AqSa, DescCtrl_c), (others => '0'), '0', 1, '0', '0',
                      not r.TxSel);

            -- Mode 1 receive: copy of a message into the collection (2)
            elsif r.Init = '0' and Cfg_M1En = '1' and M1Rx_v then
                if r.M1Step = 0 then
                    if cntDiff(r.CntM1, r.DoneM1) >= 2 then
                        -- A message was published and superseded before its copy (DB-TM-04)
                        v.ColMiss := '1';
                        late;
                    end if;
                    v.M1C1   := r.CntM1;
                    v.M1Busy := '1';
                    read1(TkM1Rx_s, descAddr('0', M1Sa_v, DescStatus_c));
                elsif r.M1Step = 1 then
                    N_v := minimum(Chunk_c, r.M1Wc - r.M1J);
                    issue(TkM1Rx_s, OpCopy_c, bufAddr('0', M1Sa_v, r.M1Pub, r.M1J),
                          to_unsigned(ringAdd(r.ColPos, HdrWords_c + r.ColCnt + r.M1J, S_v), 13), '1', N_v, '0',
                          '0', '0');
                else
                    read1(TkM1Rx_s, descAddr('0', M1Sa_v, DescCount_c));
                end if;

            -- Mode 1 transmit: refill of the buffer that the RT has sent (3)
            elsif r.Init = '0' and r.RfReq = '1' and r.AqState = AqOutst_c then
                if inUse(Stat_TxInUse, Stat_TxInUseSa, Stat_TxInUsePend, Stat_TxInUseBuf, r.AqSa, r.RfBuf) then
                    -- Taken again before its refill: too late (DB-TM-04)
                    late;
                    v.RfReq  := '0';
                    v.TxNext := r.TxNext + 1;
                else
                    N_v := minimum(Chunk_c, segWords(AqBytes_v, r.TxNext) - r.RfJ);
                    issue(TkRefill_s, OpCopy_c, to_unsigned((AcqB_v + 32 * r.TxNext + r.RfJ) mod Ring_c, 13),
                          bufAddr('1', r.AqSa, r.RfBuf, r.RfJ), '0', N_v, '0', '0', '0');
                end if;

            -- Rounds (4): the round of the activation, a frame round, a watch round; no watch round from the frame
            -- synchronization to the decision of the evaluation (architecture section 5.3)
            elsif r.RoundBusy = '1' or (r.Init = '0' and (r.FrameReq = '1' or (r.RoundReq = '1' and not FrPath_v))) then
                if r.RoundBusy = '0' then
                    v.RoundBusy := '1';
                    v.WatchCnt  := 0;
                    v.RoundReq  := '0';
                    if r.FrameReq = '1' then
                        v.FrameReq   := '0';
                        v.RoundFrame := '1';
                        v.RoundIdx   := 0;
                        v.Chg        := (others => '0');
                    else
                        v.RoundFrame := '0';
                        v.RoundIdx   := RiProt_c;
                    end if;
                end if;
                if v.RoundIdx < Segs_c then
                    -- Four data subaddresses
                    Sa_v := SaData0_c + v.RoundIdx;
                    readList(TkRound_s, descAddr('0', Sa_v, DescCount_c), descAddr('0', Sa_v + 1, DescCount_c),
                             descAddr('0', Sa_v + 2, DescCount_c), descAddr('0', Sa_v + 3, DescCount_c), 4, NoDep_c);
                else
                    -- Subaddresses 27, 28 and 1, and the mode 1 subaddress in a watch round with mode 1
                    N_v := 3;
                    if v.RoundFrame = '0' and Cfg_M1En = '1' then
                        N_v := 4;
                    end if;
                    readList(TkRound_s, descAddr('0', SaDist_c, DescCount_c), descAddr('0', SaAcq_c, DescCount_c),
                             descAddr('0', SaCfg_c, DescCount_c), descAddr('0', M1Sa_v, DescCount_c), N_v, NoDep_c);
                end if;

            -- Evaluation (5): the status words of the segments four per job
            elsif r.Init = '0' and r.EvState = EvStatus_s and r.EvK < Segs_v then
                Sa_v := SaData0_c + r.EvK;
                readList(TkEval_s, descAddr('0', Sa_v, DescStatus_c), descAddr('0', Sa_v + 1, DescStatus_c),
                         descAddr('0', Sa_v + 2, DescStatus_c), descAddr('0', Sa_v + 3, DescStatus_c),
                         minimum(4, Segs_v - r.EvK), NoDep_c);
            elsif r.Init = '0' and r.EvState = EvCopy_s and r.EvK < Segs_v then
                -- Copy step EvK: segment Kc_v (the segment on the mode 1 subaddress first)
                N_v := minimum(Chunk_c, segWords(Bytes_v, Kc_v) - r.EvJ);
                issue(TkEval_s, OpCopy_c, bufAddr('0', SaData0_c + Kc_v, r.EvPub(Kc_v), r.EvJ),
                      to_unsigned(ringAdd(r.EvP, HdrWords_c + 32 * Kc_v + r.EvJ, S_v), 13), '1', N_v, '0',
                      toSl(Bytes_v mod 2 = 1 and Kc_v = Segs_v - 1 and r.EvJ + N_v = segWords(Bytes_v, Kc_v)),
                      '0');
            elsif r.Init = '0' and r.EvState = EvLock_s then
                read1(TkEval_s, descAddr('0', SaData0_c + Kc_v, DescCount_c));
            elsif r.Init = '0' and r.EvState = EvFix_s and r.EvJ < W_v then
                -- Mode 1 with fewer words than SIZE: zeros up to the end of the block (DB-DI-07)
                N_v := minimum(Chunk_c, W_v - r.EvJ);
                issue(TkEval_s, OpWrite_c, (others => '0'),
                      to_unsigned(ringAdd(r.EvP, HdrWords_c + r.EvJ, S_v), 13), '1', N_v, '1', '0', '0');
            elsif r.Init = '0' and r.EvState = EvFix_s and r.EvJ = W_v and Bytes_v mod 2 = 1 and
                  r.EvColCnt >= W_v then
                -- Mode 1 with a filler octet received from the bus: the low byte of the last word as zero
                issue(TkEval_s, OpCopy_c,
                      to_unsigned((to_integer(unsigned(Cfg_RingBase)) +
                                   ringAdd(r.EvP, HdrWords_c + W_v - 1, S_v)) mod Ring_c, 13),
                      to_unsigned(ringAdd(r.EvP, HdrWords_c + W_v - 1, S_v), 13), '1', 1, '0', '1', '0');
            elsif r.Init = '0' and r.EvState = EvHeader_s then
                Hdr_v(0)               := r.EvW0;
                Hdr_v(0)(12)           := r.EvW1(PwMode_c);
                Hdr_v(0)(13)           := r.EvW1(PwQos_c);
                Hdr_v(0)(HdrIncompl_c) := r.EvIncompl;
                Hdr_v(0)(HdrDed_c)     := r.EvDed;
                Hdr_v(1)               := "000" & r.EvW1(12 downto 0);
                Hdr_v(1)(PwMode_c)     := '0';
                Hdr_v(2)               := std_logic_vector(r.Seq);
                Hdr_v(3)               := x"00" & r.EvFrame;
                v.OpData               := Hdr_v;
                issue(TkEval_s, OpWrite_c, (others => '0'), to_unsigned(r.EvP, 13), '1', HdrWords_c, '0', '0', '0');

            -- Sequence-locked reads (6): the DTD, word 1 of SA 1, the ATC, each in one listed read: the status word,
            -- the words in the buffer it names, the count
            elsif r.Init = '0' and (r.Cnt27 /= r.Done27 or r.Cnt1 /= r.Done1 or r.AtcReq = '1') then
                if r.Cnt27 /= r.Done27 then
                    v.RdKind := RdDtd_s;
                    v.RdC1   := r.Cnt27;
                    Sa_v     := SaDist_c;
                elsif r.Cnt1 /= r.Done1 then
                    v.RdKind := RdCfg_s;
                    v.RdC1   := r.Cnt1;
                    Sa_v     := SaCfg_c;
                else
                    v.RdKind := RdAtc_s;
                    v.RdC1   := r.Cnt28;
                    Sa_v     := SaAcq_c;
                end if;
                if Sa_v = SaCfg_c then
                    -- Word 1 only
                    readList(TkRead_s, descAddr('0', Sa_v, DescStatus_c), bufAddr('0', Sa_v, '0', 1),
                             descAddr('0', Sa_v, DescCount_c), descAddr('0', Sa_v, DescCount_c), 3, "0010");
                else
                    readList(TkRead_s, descAddr('0', Sa_v, DescStatus_c), bufAddr('0', Sa_v, '0', 0),
                             bufAddr('0', Sa_v, '0', 1), descAddr('0', Sa_v, DescCount_c), 4, "0110");
                end if;

            -- Writes of the DTC and the ATR (6)
            elsif r.Init = '0' and (r.PwBusy = '1' or r.DtcReq = '1' or r.AtrReq = '1') then
                Sa_v := SaAcq_c when r.PwAtr = '1' else SaDist_c;
                if r.PwBusy = '0' then
                    v.PwBusy := '1';
                    if r.DtcReq = '1' then
                        v.DtcReq := '0';
                        v.PwAtr  := '0';
                        v.PwW0   := r.DtcW0;
                        v.PwW1   := r.DtcW1;
                        Sa_v     := SaDist_c;
                    else
                        v.AtrReq := '0';
                        v.PwAtr  := '1';
                        v.PwKind := r.AtrKind;
                        v.PwW0   := r.AtrW0;
                        v.PwW1   := r.AtrW1;
                        Sa_v     := SaAcq_c;
                    end if;
                    read1(TkPw_s, descAddr('1', Sa_v, DescCtrl_c));
                elsif r.PwStep = 1 then
                    if not inUse(Stat_TxInUse, Stat_TxInUseSa, Stat_TxInUsePend, Stat_TxInUseBuf, Sa_v, r.PwTarget) then
                        v.OpData(0) := r.PwW0;
                        v.OpData(1) := r.PwW1;
                        issue(TkPw_s, OpWrite_c, (others => '0'), bufAddr('1', Sa_v, r.PwTarget, 0), '0', 2, '0',
                              '0', '0');
                    end if;
                else
                    issue(TkPw_s, OpCtrl_c, descAddr('1', Sa_v, DescCtrl_c), (others => '0'), '0', 1, '0', '0',
                          r.PwTarget);
                end if;

            -- Preparation of an acquisition (7)
            elsif r.Init = '0' and r.AqState = AqPrepare_c and r.AqK /= AqAtr_c then
                if r.AqMode = '1' then
                    Sa_v := r.AqSa;
                else
                    Sa_v := SaData0_c + r.AqK mod Segs_c;
                end if;
                if r.AqStep = 0 then
                    v.AqBusy := '1';
                    read1(TkAcq_s, descAddr('1', Sa_v, DescCtrl_c));
                elsif r.AqStep = 1 then
                    if not inUse(Stat_TxInUse, Stat_TxInUseSa, Stat_TxInUsePend, Stat_TxInUseBuf, Sa_v, r.AqTarget) then
                        N_v := minimum(Chunk_c, segWords(AqBytes_v, r.AqK) - r.AqJ);
                        issue(TkAcq_s, OpCopy_c, to_unsigned((AcqB_v + 32 * r.AqK + r.AqJ) mod Ring_c, 13),
                              bufAddr('1', Sa_v, r.AqTarget, r.AqJ), '0', N_v, '0', '0', '0');
                    end if;
                else
                    issue(TkAcq_s, OpCtrl_c, descAddr('1', Sa_v, DescCtrl_c), (others => '0'), '0', 1, '0', '0',
                          r.AqTarget);
                end if;
            end if;
        end if;

        -- Lost blocks (DB-DI-08): counted, saturating, cleared by the host
        if LostN_v > 0 then
            v.EvOvf := '1';
            if v.Lost /= x"FFFF" then
                v.Lost := v.Lost + 1;
            end if;
        end if;

        -------------------------------------------------------------------------------------------
        -- Activation and deactivation (DB-EN-01 to DB-EN-03)
        -------------------------------------------------------------------------------------------
        if Active = '1' and r.ActiveR = '0' then
            v.Init       := '1';
            v.RoundBusy  := '1';
            v.RoundFrame := '1';
            v.RoundIdx   := 0;
            v.WrIdx      := 0;
            v.Seq        := (others => '0');
            v.ColPos     := 0;
            v.ColCnt     := 0;
            v.ColOpen    := '1';
            v.DtdPend    := '0';
            v.EvState    := EvIdle_s;
            v.AqState    := AqResetOut_c;
            v.OpBusy     := '0';
            v.OpValid    := '0';
        end if;
        if Active = '0' then
            v.OpBusy    := '0';
            v.OpValid   := '0';
            v.Init      := '0';
            v.RoundBusy := '0';
            v.RoundReq  := '0';
            v.FrameReq  := '0';
            v.EvState   := EvIdle_s;
            v.AtcReq    := '0';
            v.DtcReq    := '0';
            v.AtrReq    := '0';
            v.PwBusy    := '0';
            v.PwStep    := 0;
            v.M1Busy    := '0';
            v.M1Step    := 0;
            v.AqBusy    := '0';
            v.AqStep    := 0;
            v.RfReq     := '0';
            v.TxValid   := "00";
            v.ColOpen   := '0';
            v.EvBlock   := '0';
            v.EvLength  := '0';
            v.EvAcqDone := '0';
            v.EvReset   := '0';
            v.EvOvf     := '0';
        end if;

        r_next <= v;
    end process;

    -- Outputs
    Op_Valid        <= r.OpValid;
    Op_Code         <= r.OpCode;
    Op_Src          <= r.OpSrc;
    Op_Dst          <= r.OpDst;
    Op_DstRing      <= r.OpDstRing;
    Op_N            <= std_logic_vector(to_unsigned(r.OpN, 4));
    Op_Data         <= r.OpData;
    Op_Dep          <= r.OpDep;
    Op_Zero         <= r.OpZero;
    Op_Filler       <= r.OpFiller;
    Op_Sel          <= r.OpSel;
    Stat_DtdPending <= r.DtdPend;
    Stat_DistResult <= r.DistResult;
    Stat_AcqState   <= r.AqState;
    Stat_AcqResult  <= r.AqDedAfter & r.AqResult;
    Stat_Late       <= r.Late;
    Stat_Ded        <= r.Ded;
    Stat_Refused    <= r.Refused;
    Stat_DtcCount   <= r.DtcW1(7 downto 0);
    Stat_Abc        <= std_logic_vector(r.Abc);
    Stat_Frames     <= std_logic_vector(r.Frames);
    Stat_WrIdx      <= std_logic_vector(to_unsigned(r.WrIdx, 13));
    Stat_Lost       <= std_logic_vector(r.Lost);
    Ev_Block        <= r.EvBlock;
    Ev_LengthError  <= r.EvLength;
    Ev_AcqDone      <= r.EvAcqDone;
    Ev_Reset        <= r.EvReset;
    Ev_Overflow     <= r.EvOvf;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.ActiveR    <= '0';
                r.Init       <= '0';
                r.OpValid    <= '0';
                r.OpBusy     <= '0';
                r.WatchCnt   <= 0;
                r.RoundReq   <= '0';
                r.FrameReq   <= '0';
                r.RoundBusy  <= '0';
                r.DtdPend    <= '0';
                r.AtcReq     <= '0';
                r.DtcW0      <= (others => '0');
                r.DtcW1      <= (others => '0');
                r.DtcReq     <= '0';
                r.AtrReq     <= '0';
                r.PwBusy     <= '0';
                r.PwStep     <= 0;
                r.ColOpen    <= '0';
                r.M1Busy     <= '0';
                r.M1Step     <= 0;
                r.EvState    <= EvIdle_s;
                r.AqState    <= AqResetOut_c;
                r.AqResult   <= ArNone_c;
                r.AqDedAfter <= '0';
                r.AqMode     <= '0';
                r.AqSa       <= SaData0_c;
                r.AqBusy     <= '0';
                r.AqStep     <= 0;
                r.Abc        <= (others => '0');
                r.Frames     <= (others => '0');
                r.TxValid    <= "00";
                r.TxInUseR   <= '0';
                r.RfReq      <= '0';
                r.WrIdx      <= 0;
                r.Seq        <= (others => '0');
                r.Lost       <= (others => '0');
                r.DistResult <= DiNone_c;
                r.Late       <= '0';
                r.Ded        <= '0';
                r.Refused    <= '0';
                r.EvBlock    <= '0';
                r.EvLength   <= '0';
                r.EvAcqDone  <= '0';
                r.EvReset    <= '0';
                r.EvOvf      <= '0';
            end if;
        end if;
    end process;

end architecture;
