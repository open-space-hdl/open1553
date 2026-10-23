---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Message sequencer of the bus controller (BC-2, with the time message rule of BC-3): synchronization
-- messages, slots of the frame's list, profile check, gap, timed starts, frame guard, transmission,
-- response validation, results.
--
-- Documentation: hdl/o1553_bc/docs/architecture.md (sections 6 and 7)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_codec_pkg.all;
    use work.o1553_rt_pkg.RecordWords_c;
    use work.o1553_bc_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_bc_seq is
    generic (
        ClkFreq_g          : real;
        SyncStages_g       : positive range 2 to 4 := 2;
        AllowOpenProfile_g : boolean               := false
    );
    port (
        Clk            : in    std_logic;
        Rst            : in    std_logic;
        Active         : in    std_logic;
        -- Codec
        Rx_Valid       : in    std_logic_vector(1 downto 0);
        Rx_Sync        : in    std_logic_vector(1 downto 0);
        Rx_Data        : in    std_logic_vector(31 downto 0);
        Rx_Error       : in    std_logic_vector(5 downto 0);
        Rx_Contig      : in    std_logic_vector(1 downto 0);
        Rx_Own         : in    std_logic_vector(1 downto 0);
        Rx_Active      : in    std_logic_vector(1 downto 0);
        Tx_Valid       : out   std_logic;
        Tx_Ready       : in    std_logic;
        Tx_Sync        : out   std_logic;
        Tx_Data        : out   std_logic_vector(15 downto 0);
        Tx_Last        : out   std_logic;
        Tx_Bus         : out   std_logic;
        Tx_Abort       : out   std_logic;
        Tx_Done        : in    std_logic;
        Tx_Result      : in    std_logic_vector(1 downto 0);
        Tx_Suppressed  : in    std_logic;
        Stat_TxEn      : in    std_logic_vector(1 downto 0);
        -- Configuration taken at the start
        Cfg_Profile    : in    std_logic_vector(1 downto 0);
        Cfg_TimeSync   : in    std_logic;
        Cfg_Timeout    : in    std_logic_vector(15 downto 0);
        Cfg_Gap        : in    std_logic_vector(15 downto 0);
        -- Configuration that acts at once
        Cfg_RtBus      : in    std_logic_vector(31 downto 0);
        Cfg_FrameRsvd  : in    std_logic_vector(7 downto 0);
        Cfg_LogErrors  : in    std_logic;
        -- Frame scheduler
        Fs_Req         : in    std_logic;
        Fs_Tsm         : in    std_logic;
        Fs_Num         : in    std_logic_vector(7 downto 0);
        Fs_TmOk        : in    std_logic;
        Fs_Go          : out   std_logic;
        Guard_Cycles   : in    unsigned(29 downto 0);
        Frame_Count    : in    std_logic_vector(15 downto 0);
        -- List of the next frame (latch walk)
        List_Addr      : in    std_logic_vector(12 downto 0);
        List_Valid     : in    std_logic;
        -- Memory jobs
        Ft_Start       : out   std_logic;
        Ft_List        : out   std_logic_vector(12 downto 0);
        Ft_Slot        : out   std_logic_vector(7 downto 0);
        Ft_Done        : in    std_logic;
        Ft_SlotDed     : in    std_logic;
        Ft_Ded         : in    std_logic;
        Ft_CountDed    : in    std_logic;
        Ft_SlotW0      : in    std_logic_vector(15 downto 0);
        Ft_SlotW1      : in    std_logic_vector(15 downto 0);
        Ft_Ctrl        : in    std_logic_vector(15 downto 0);
        Ft_Cw1         : in    std_logic_vector(15 downto 0);
        Ft_Cw2         : in    std_logic_vector(15 downto 0);
        Ft_Buf         : in    std_logic_vector(15 downto 0);
        Ft_Result      : in    std_logic_vector(15 downto 0);
        Ft_Count       : in    std_logic_vector(15 downto 0);
        Ft_Latch       : in    std_logic_vector(15 downto 0);
        Ft_DoneCnt     : in    std_logic_vector(15 downto 0);
        Ft_Table       : in    std_logic_vector(15 downto 0);
        Ft_Word0       : in    std_logic_vector(15 downto 0);
        Dw_Start       : out   std_logic;
        Dw_Write       : out   std_logic;
        Dw_Addr        : out   std_logic_vector(12 downto 0);
        Dw_Data        : out   std_logic_vector(15 downto 0);
        Dw_Busy        : in    std_logic;
        Dw_Done        : in    std_logic;
        Dw_RdData      : in    std_logic_vector(15 downto 0);
        Dw_Ded         : in    std_logic;
        Rs_Start       : out   std_logic;
        Rs_Desc        : out   std_logic_vector(8 downto 0);
        Rs_Result      : out   std_logic_vector(15 downto 0);
        Rs_Status1     : out   std_logic_vector(15 downto 0);
        Rs_Status2     : out   std_logic_vector(15 downto 0);
        Rs_CountWr     : out   std_logic;
        Rs_Count       : out   std_logic_vector(15 downto 0);
        Rs_Frame       : out   std_logic_vector(15 downto 0);
        Rs_DoneWr      : out   std_logic;
        Rs_DoneCnt     : out   std_logic_vector(3 downto 0);
        Rs_TableWr     : out   std_logic;
        Rs_TableRt     : out   std_logic_vector(4 downto 0);
        Rs_TableData   : out   std_logic_vector(15 downto 0);
        Rs_Table2Wr    : out   std_logic;
        Rs_Table2Rt    : out   std_logic_vector(4 downto 0);
        Rs_Table2Data  : out   std_logic_vector(15 downto 0);
        Rs_Record      : out   std_logic;
        Rs_RecData     : out   std_logic_vector(16 * RecordWords_c - 1 downto 0);
        Rs_Irq         : out   std_logic;
        Rs_Busy        : in    std_logic;
        Time_Tag       : in    std_logic_vector(31 downto 0);
        -- Stop
        Stop_Req       : in    std_logic;
        Stopped        : out   std_logic;
        Ctrl_Passed    : out   std_logic;
        -- Events
        Ev_Busy        : out   std_logic;
        Ev_NotSent     : out   std_logic;
        Ev_Late        : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_bc_seq is

    constant Pre_c        : positive := clkMhz(ClkFreq_g);
    constant H_c          : positive := halfBitCycles(ClkFreq_g);
    constant RxLat_c      : positive := rxLatency(ClkFreq_g, SyncStages_g);
    -- Line activity rises SyncStages_g + F + 1 cycles after the start of activity (CD-DE-13)
    constant ActLat_c     : positive := SyncStages_g + glitchCycles(ClkFreq_g) + 1;
    -- Lower bounds of the time-out and the gap (BC-TM-01, BC-TM-02)
    constant TimeoutMin_c : positive := 28 * H_c;
    constant GapMin_c     : positive := 8 * H_c;
    -- Status word bits that set the exception flag: ME, instrumentation, reserved, busy, SSF, TF (BC-RV-04)
    constant ExcMask_c    : std_logic_vector(15 downto 0) := x"06ED";
    -- Idle line before a command: long enough that the event of any word on the line has come and restarted the gap
    -- (it comes at most rxLatency + 1 cycles after the reference crossing, the line is idle from H + ceil(0.8H) +
    -- SyncStages_g + 2 cycles after it): the idle time ends two cycles after the latest event, so that the gap counts
    -- from the last word (BC-TM-04)
    constant IdleMin_c    : natural := glitchCycles(ClkFreq_g) + 2 * H_c - (8 * H_c + 9) / 10 + 2;

    type IdleArr_t is array (0 to 1) of natural range 0 to IdleMin_c;

    constant SinceMax_c : integer := 2 ** 25 - 1;
    constant SinceMin_c : integer := -(2 ** 21);

    type State_t is (Idle_s, Sync_s, Fetch_s, Wait_s, Send_s, Status_s, Data_s, Status2_s, Check_s, End_s);

    type TwoProcess_r is record
        State      : State_t;
        -- Frame
        InFrame    : std_logic;                    -- a frame has started; its slots may run
        FrameDone  : std_logic;                    -- no further slot in this frame
        List       : std_logic_vector(12 downto 0);
        ListOk     : std_logic;
        Slot       : natural range 0 to MaxSlots_c;
        FrameNum   : std_logic_vector(7 downto 0);
        FrPh       : natural range 0 to Pre_c - 1; -- cycles since the frame start within the microsecond
        FrUs       : natural range 0 to 2 ** 20;   -- microseconds since the frame start
        -- Prefetch of the next slot; a fetch of the frame before that is still in flight is dropped
        FtBusy     : std_logic;
        FtReady    : std_logic;
        FtDrop     : std_logic;
        FtStart    : std_logic;
        -- The results of the message before were written after the fetch had read its descriptor
        FtStale    : std_logic;
        -- Message
        Desc       : std_logic_vector(8 downto 0);
        Ctrl       : std_logic_vector(15 downto 0);
        Cw1        : std_logic_vector(15 downto 0);
        Cw2        : std_logic_vector(15 downto 0);
        BufAddr    : unsigned(12 downto 0);
        OldRes     : std_logic_vector(15 downto 0);
        Count      : std_logic_vector(15 downto 0);
        CountDed   : std_logic;
        Latch      : std_logic_vector(15 downto 0);
        DoneCnt    : std_logic_vector(3 downto 0);
        Timed      : std_logic;
        StartUs    : natural range 0 to 2 ** 20 - 1;
        LastSlot   : std_logic;
        Fmt        : BcFormat_t;
        BusB       : std_logic;
        Worst      : natural range 0 to 2 ** 24;
        -- Transmission
        Word       : natural range 0 to 35;        -- word of the transmission to present
        NWords     : natural range 1 to 35;        -- words of the transmission
        TxValid    : std_logic;
        TxSync     : std_logic;
        TxData     : std_logic_vector(15 downto 0);
        TxLast     : std_logic;
        TxBus      : std_logic;
        TxAbort    : std_logic;
        FirstAcc   : std_logic;
        DataPend   : std_logic;                    -- a transmit data word read is in flight
        DataRdy    : std_logic;                    -- the next transmit data word is ready
        RdIdx      : natural range 0 to 32;        -- next transmit data word to read
        DataWord   : std_logic_vector(15 downto 0);
        TxDed      : std_logic;
        TxCount    : natural range 0 to 32;        -- data words the encoder has taken
        -- Response
        RespT      : integer range SinceMin_c to SinceMax_c; -- cycles since the reference crossing the timer starts from
        WordT      : natural range 0 to 2 ** 16 - 1;
        RxCount    : natural range 0 to 32;
        Status1    : std_logic_vector(15 downto 0);
        Status2    : std_logic_vector(15 downto 0);
        St1Ok      : std_logic;
        St2Ok      : std_logic;
        StatusOnly : std_logic;
        Code       : BcRes_t;
        NotSent    : std_logic;
        Late       : std_logic;
        Sent       : std_logic;                    -- the command was presented
        ModeData   : std_logic_vector(15 downto 0);
        TimeTag    : std_logic_vector(31 downto 0);
        -- Gap: cycles since the reference crossing of the last word on the bus
        Since      : integer range SinceMin_c to SinceMax_c;
        -- Cycles since the line of each bus became idle; line activity of the bus of the message started after the
        -- response window opened
        Idle       : IdleArr_t;
        ActPrev    : std_logic;
        ActSeen    : std_logic;
        -- Last status word received, for the service request condition of the next slot
        LastRt     : std_logic_vector(4 downto 0);
        LastSt     : std_logic_vector(15 downto 0);
        LastOk     : std_logic;
        -- Stop
        StopPend   : std_logic;
        Passed     : std_logic;
        -- Outputs
        FtGoList   : std_logic_vector(12 downto 0);
        DwStart    : std_logic;
        DwWrite    : std_logic;
        DwAddr     : unsigned(12 downto 0);
        DwData     : std_logic_vector(15 downto 0);
        RsStart    : std_logic;
        RsResult   : std_logic_vector(15 downto 0);
        RsCountWr  : std_logic;
        RsDoneWr   : std_logic;
        RsRecord   : std_logic;
        RsRecData  : std_logic_vector(16 * RecordWords_c - 1 downto 0);
        RsIrq      : std_logic;
        StoppedO   : std_logic;
        PassedO    : std_logic;
        EvBusy     : std_logic;
        EvNotSent  : std_logic;
        EvLate     : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;

begin

    p_comb : process (all) is
        variable v         : TwoProcess_r;
        variable Profile_v : BcProfile_t;
        variable Timeout_v : natural range 0 to 2 ** 16 - 1;
        variable Gap_v     : natural range 0 to 2 ** 16 - 1;
        variable Accept_v  : boolean;
        variable Bus_v     : natural range 0 to 1;
        variable Ev_v      : boolean;
        variable EvData_v  : std_logic_vector(15 downto 0);
        variable EvErr_v   : std_logic_vector(2 downto 0);
        variable Mid_v     : integer;
        variable Exp_v     : std_logic_vector(4 downto 0);
        variable Sr_v      : std_logic;
        variable TDue_v    : boolean;
        variable OnTime_v  : boolean;
        variable Ready_v   : boolean;
        variable Pub_v     : std_logic;
        variable Res_v     : std_logic_vector(15 downto 0);
        variable Words_v   : natural range 0 to 32;
        variable Rec_v     : std_logic_vector(16 * RecordWords_c - 1 downto 0);
        variable Fmt_v     : BcFormat_t;
        variable Ok_v      : boolean;
        variable Abort_v   : boolean;
        variable Sel_v     : natural range 0 to 1;

        -- Ends the message with a result code
        procedure finish (code : BcRes_t) is
        begin
            v.Code  := code;
            v.State := End_s;
        end procedure;

        -- Ends a slot that is not sent (BC-SL-06, BC-TM-04, BC-PC-05, BC-FT-01, BC-FT-04)
        procedure notSent (code : BcRes_t) is
        begin
            v.NotSent := '1';
            v.TimeTag := Time_Tag;
            finish(code);
        end procedure;

        -- Word w of the transmission of the BC (architecture section 6.2)
        impure function txWord (w : natural) return std_logic_vector is
        begin
            if w = 0 then
                return r.Cw1;
            elsif w = 1 and (r.Fmt.RtRt or r.Fmt.ModeWord) then
                return r.Cw2;
            end if;
            return r.DataWord;
        end function;

        -- Takes the fetched slot and decides whether it is skipped, not sent or executed (section 6.4)
        procedure beginSlot is
        begin
            v.FtReady  := '0';
            v.Desc     := Ft_SlotW0(8 downto 0);
            v.Ctrl     := Ft_Ctrl;
            v.Cw1      := Ft_Cw1;
            v.Cw2      := Ft_Cw2;
            v.BufAddr  := unsigned(Ft_Buf(12 downto 0));
            v.OldRes   := Ft_Result;
            v.Count    := Ft_Count;
            v.CountDed := Ft_CountDed;
            v.Latch    := Ft_Latch;
            v.DoneCnt  := Ft_DoneCnt(3 downto 0);
            -- The descriptor of the message just ended, fetched before its results were written: the result,
            -- message count and done count are the ones written (BC-DX-02, BC-SL-04)
            if r.FtStale = '1' and Ft_SlotW0(8 downto 0) = r.Desc then
                v.OldRes := r.RsResult;
                if r.RsCountWr = '1' then
                    v.Count    := std_logic_vector(unsigned(r.Count) + 1);
                    v.CountDed := '0';
                end if;
                if r.RsDoneWr = '1' then
                    v.DoneCnt := r.Latch(4 downto 1);
                end if;
            end if;
            v.FtStale    := '0';
            v.Timed      := Ft_SlotW0(14);
            v.StartUs    := to_integer(unsigned(Ft_SlotW0(12 downto 9) & Ft_SlotW1));
            v.LastSlot   := Ft_SlotW0(15);
            v.Fmt        := bcFormat(Ft_Cw1, Ft_Cw2, Ft_Ctrl(CtrlRtRt_c));
            v.Code       := BcResNone_c;
            v.NotSent    := '0';
            v.Late       := '0';
            v.Sent       := '0';
            v.Status1    := (others => '0');
            v.Status2    := (others => '0');
            v.St1Ok      := '0';
            v.St2Ok      := '0';
            v.StatusOnly := '0';
            v.ModeData   := (others => '0');
            v.TxCount    := 0;
            v.RxCount    := 0;
            v.TxDed      := '0';
            v.Passed     := '0';
            if Ft_SlotW0(15) = '1' or r.Slot = MaxSlots_c - 1 then
                v.FrameDone := '1';
            end if;
            v.Slot := r.Slot + 1;
            -- Bus of the message (BC-MF-08)
            if Ft_Ctrl(1 downto 0) = "00" then
                v.BusB := '0';
            elsif Ft_Ctrl(1 downto 0) = "01" then
                v.BusB := '1';
            else
                v.BusB := Cfg_RtBus(to_integer(unsigned(Ft_Cw1(15 downto 11))));
            end if;
            Bus_v := 1 when v.BusB = '1' else 0;
            -- Service request condition: the status word of the message just ended or the status table (BC-SL-03)
            if r.LastOk = '1' and r.LastRt = Ft_Cw1(15 downto 11) then
                Sr_v := r.LastSt(8);
            else
                Sr_v := Ft_Table(8);
            end if;
            v.Worst := minimum(2 ** 24, bcWorstCycles(v.Fmt, H_c, Timeout_v, Gap_v));
            if Ft_SlotDed = '1' then
                -- The descriptor is unknown: nothing of it is written, the frame has no further slots
                v.FrameDone := '1';
                v.State     := Idle_s;
                v.EvNotSent := '1';
            elsif Ft_Ded = '1' or Ft_Latch(5) = '1' then
                notSent(BcResMemory_c);
            elsif Ft_Ctrl(CtrlDemand_c) = '1' and Ft_Latch(4 downto 1) = Ft_DoneCnt(3 downto 0) then
                -- On demand without a request: skipped (BC-SL-04, BC-SL-05)
                v.State := Idle_s;
            elsif Ft_Ctrl(CtrlSrCond_c) = '1' and Sr_v = '0' then
                v.State := Idle_s;
            elsif not bcAllowed(Profile_v, Ft_Cw1, Ft_Cw2, Ft_Ctrl(CtrlRtRt_c), Ft_Ctrl(CtrlSrCond_c), Cfg_TimeSync,
                                Fs_TmOk = '1', Ft_Word0) then
                notSent(BcResRefused_c);
            elsif Stat_TxEn(Bus_v) = '0' then
                notSent(BcResTransmit_c);
            else
                v.State := Wait_s;
            end if;
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        v           := r;
        v.FtStart   := '0';
        v.DwStart   := '0';
        v.RsStart   := '0';
        v.TxAbort   := '0';
        v.StoppedO  := '0';
        v.PassedO   := '0';
        v.EvBusy    := '0';
        v.EvNotSent := '0';
        v.EvLate    := '0';
        Profile_v   := bcProfile(Cfg_Profile, AllowOpenProfile_g);
        Timeout_v   := maximum(TimeoutMin_c, to_integer(unsigned(Cfg_Timeout)));
        Gap_v       := maximum(GapMin_c, to_integer(unsigned(Cfg_Gap)));
        Bus_v       := 1 when r.BusB = '1' else 0;
        Accept_v    := r.TxValid = '1' and Tx_Ready = '1';

        -- Timers: every timer counts up and ends its wait at or beyond its limit (BC-FT-03)
        if r.Since < SinceMax_c then
            v.Since := r.Since + 1;
        end if;
        if r.RespT < SinceMax_c then
            v.RespT := r.RespT + 1;
        end if;
        if r.WordT < 2 ** 16 - 1 then
            v.WordT := r.WordT + 1;
        end if;
        if r.FrPh = Pre_c - 1 then
            v.FrPh := 0;
            if r.FrUs < 2 ** 20 then
                v.FrUs := r.FrUs + 1;
            end if;
        else
            v.FrPh := r.FrPh + 1;
        end if;

        -- Every word of another terminal on either bus restarts the gap from its reference crossing, unless the
        -- last word of the own transmission is later (BC-TM-04). The event may come up to half a cycle early: one
        -- cycle less keeps the gap at least Cfg_BcGap (BC-TM-01)
        for b in 0 to 1 loop
            if Rx_Valid(b) = '1' and Rx_Own(b) = '0' then
                v.Since := minimum(v.Since, RxLat_c);
            end if;
            if Rx_Active(b) = '1' then
                v.Idle(b) := 0;
            elsif r.Idle(b) < IdleMin_c then
                v.Idle(b) := r.Idle(b) + 1;
            end if;
        end loop;

        -- A response has started: the line of the bus of the message became active in the response window
        v.ActPrev := Rx_Active(Bus_v);
        if Rx_Active(Bus_v) = '1' and r.ActPrev = '0' then
            v.ActSeen := '1';
        end if;

        -- Word event on the bus of the message
        Ev_v     := Rx_Valid(Bus_v) = '1' and Rx_Own(Bus_v) = '0';
        EvData_v := Rx_Data(16 * Bus_v + 15 downto 16 * Bus_v);
        EvErr_v  := Rx_Error(3 * Bus_v + 2 downto 3 * Bus_v);

        -- Transmit stream: the encoder took the presented word
        if Accept_v then
            if r.FirstAcc = '1' then
                -- Reference crossing of the last word of the transmission (section 6.3)
                v.FirstAcc := '0';
                v.Since    := 1 - (TxLatency_c + (40 * (r.NWords - 1) + 39) * H_c);
                v.RespT    := v.Since;
            end if;
            if r.Word >= r.NWords - r.Fmt.TxWords and r.Fmt.TxWords > 0 and r.State = Send_s then
                v.TxCount := r.TxCount + 1;
            end if;
            v.TxValid := '0';
            v.Word    := r.Word + 1;
        end if;
        if Dw_Done = '1' and r.DataPend = '1' then
            v.DataPend := '0';
            v.DataRdy  := '1';
            v.DataWord := Dw_RdData;
            if Dw_Ded = '1' then
                v.TxDed := '1';
            end if;
        end if;

        -- Fetch of the next slot
        if Ft_Done = '1' and r.FtBusy = '1' then
            v.FtBusy  := '0';
            v.FtReady := not r.FtDrop;
            v.FtDrop  := '0';
        end if;

        -- Stop request: taken between messages (BC-RO-03)
        if Stop_Req = '1' then
            v.StopPend := '1';
        end if;

        case r.State is

            when Idle_s =>
                if (r.StopPend = '1' or r.Passed = '1') and (r.RsStart = '1' or Rs_Busy = '1') then
                    -- The results of the last message are still being written
                    null;
                elsif r.StopPend = '1' or r.Passed = '1' then
                    v.StoppedO := '1';
                    v.PassedO  := r.Passed;
                    v.StopPend := '0';
                    v.Passed   := '0';
                elsif Fs_Req = '1' then
                    -- Frame start: the synchronization message (BC-FR-04, BC-FR-05)
                    v.State := Sync_s;
                    v.Word  := 0;
                elsif r.InFrame = '1' and r.FrameDone = '0' then
                    if r.FtReady = '1' then
                        beginSlot;
                    elsif r.FtBusy = '0' then
                        if r.ListOk = '0' then
                            v.FrameDone := '1';
                        else
                            v.FtStart  := '1';
                            v.FtBusy   := '1';
                            v.FtGoList := r.List;
                            v.State    := Fetch_s;
                        end if;
                    end if;
                end if;

            when Fetch_s =>
                if r.FtReady = '1' and r.StopPend = '0' then
                    beginSlot;
                elsif Fs_Req = '1' or r.StopPend = '1' then
                    -- A frame start ends the frame, a stop the BC: the slot is dropped
                    v.State := Idle_s;
                end if;

            when Sync_s =>
                -- Presented on an idle line after the gap; the command word goes in the cycle that the scheduler
                -- signals as the frame start (BC-FR-06)
                Bus_v := 1 when Cfg_RtBus(31) = '1' else 0;
                if Fs_Req = '0' and r.TxValid = '0' and r.Word = 0 then
                    -- The request ended before the command word was presented (frame skipped)
                    v.State := Idle_s;
                elsif r.TxValid = '0' and r.Since >= Gap_v - 3 * H_c - TxLatency_c - 1 and
                      Rx_Active(Bus_v) = '0' and r.Idle(Bus_v) >= IdleMin_c and r.FirstAcc = '0' and
                      Tx_Ready = '1' then
                    v.TxValid  := '1';
                    v.TxSync   := '1';
                    v.TxBus    := Cfg_RtBus(31);
                    v.Word     := 0;
                    v.FirstAcc := '1';
                    if Fs_Tsm = '1' then
                        v.TxData := CmdTimeSync_c;
                        v.TxLast := '1';
                        v.NWords := 1;
                    else
                        v.TxData := CmdFrameSync_c;
                        v.TxLast := '0';
                        v.NWords := 2;
                    end if;
                    v.Fmt := bcFormat(v.TxData, x"0000", '0');
                end if;
                if Accept_v then
                    if r.Word = 0 then
                        -- Frame start (BC-IF-09): the frame-relative time base starts here; a slot fetched for the
                        -- frame before is dropped
                        v.FrPh      := 1;
                        v.FrUs      := 0;
                        v.InFrame   := '1';
                        v.FrameDone := '0';
                        v.Slot      := 0;
                        v.List      := List_Addr;
                        v.ListOk    := List_Valid;
                        v.FrameNum  := Fs_Num;
                        v.FtReady   := '0';
                        v.FtDrop    := r.FtBusy;
                        if r.TxLast = '0' then
                            -- Data word of the frame synchronization message (BC-FR-04)
                            v.TxValid := '1';
                            v.TxSync  := '0';
                            v.TxData  := Cfg_FrameRsvd & Fs_Num;
                            v.TxLast  := '1';
                        end if;
                    end if;
                end if;
                if Tx_Done = '1' and r.FirstAcc = '0' and r.TxValid = '0' then
                    v.State := Idle_s;
                end if;

            when Wait_s =>
                -- Earliest presentation: gap, idle line, timed start (BC-SL-01, BC-SL-02, BC-TM-01, BC-TM-04)
                Ready_v  := r.Since >= Gap_v - 3 * H_c - TxLatency_c - 1 and Rx_Active(Bus_v) = '0' and
                            r.Idle(Bus_v) >= IdleMin_c and Tx_Ready = '1';
                TDue_v   := r.Timed = '0' or r.FrUs >= r.StartUs or (r.FrUs + 1 = r.StartUs and r.FrPh = Pre_c - 1);
                OnTime_v := r.FrUs + 1 = r.StartUs and r.FrPh = Pre_c - 1;
                if r.Timed = '1' and TDue_v and not OnTime_v then
                    v.Late := '1';
                end if;
                if r.StopPend = '1' then
                    -- No message in progress: the stop ends the BC at once (BC-RO-03)
                    v.State := Idle_s;
                elsif Ready_v and TDue_v and to_integer(Guard_Cycles) > r.Worst + 1 then
                    -- Present command word 1 (BC-MF-01 to BC-MF-07)
                    v.TxValid  := '1';
                    v.TxSync   := '1';
                    v.TxData   := r.Cw1;
                    v.TxBus    := r.BusB;
                    v.Word     := 0;
                    v.FirstAcc := '1';
                    v.NWords   := 1 + r.Fmt.TxWords;
                    if r.Fmt.RtRt or r.Fmt.ModeWord then
                        v.NWords := v.NWords + 1;
                    end if;
                    v.TxLast   := toSl(v.NWords = 1);
                    v.Sent     := '1';
                    v.TimeTag  := Time_Tag;
                    v.DataRdy  := '0';
                    v.DataPend := '0';
                    v.RdIdx    := 0;
                    if r.Late = '1' or (r.Timed = '1' and not OnTime_v) then
                        v.Late   := '1';
                        v.EvLate := '1';
                    end if;
                    if r.Fmt.ModeWord then
                        v.ModeData := r.Cw2;
                    end if;
                    v.State := Send_s;
                elsif to_integer(Guard_Cycles) <= r.Worst + 1 then
                    -- The message would not end before the latch window (BC-SL-06), or the line stayed busy
                    if Rx_Active(Bus_v) = '1' then
                        notSent(BcResLineBusy_c);
                    else
                        notSent(BcResGuard_c);
                    end if;
                end if;

            when Send_s =>
                -- Transmit data words: read one word ahead of the encoder (section 8.1)
                if r.RdIdx < r.Fmt.TxWords and r.DataPend = '0' and r.DataRdy = '0' and r.TxDed = '0' then
                    Sel_v      := 1 when r.Latch(0) = '1' else 0;
                    v.DwStart  := '1';
                    v.DwWrite  := '0';
                    v.DwAddr   := r.BufAddr + to_unsigned(Sel_v * r.Fmt.BufWords + r.RdIdx, 13);
                    v.DataPend := '1';
                    v.RdIdx    := r.RdIdx + 1;
                end if;
                -- Next word for the encoder
                if v.TxValid = '0' and v.Word < r.NWords and r.TxDed = '0' and v.TxDed = '0' then
                    if v.Word < r.NWords - r.Fmt.TxWords or r.Fmt.TxWords = 0 then
                        v.TxValid := '1';
                        v.TxSync  := '1' when v.Word = 1 and r.Fmt.RtRt else '0';
                        v.TxData  := r.Cw2;
                        v.TxLast  := toSl(v.Word = r.NWords - 1);
                    elsif v.DataRdy = '1' then
                        v.TxValid := '1';
                        v.TxSync  := '0';
                        v.TxData  := v.DataWord;
                        v.TxLast  := toSl(v.Word = r.NWords - 1);
                        v.DataRdy := '0';
                    end if;
                end if;
                -- Prefetch of the next slot once the last word is with the encoder
                if v.Word = r.NWords and r.FtBusy = '0' and r.FtReady = '0' and r.FrameDone = '0' and
                   r.LastSlot = '0' and r.ListOk = '1' and r.Slot < MaxSlots_c then
                    v.FtStart  := '1';
                    v.FtBusy   := '1';
                    v.FtGoList := r.List;
                end if;
                if Tx_Done = '1' then
                    if r.TxDed = '1' or v.TxDed = '1' then
                        finish(BcResMemory_c);
                    elsif Tx_Result /= TxResultComplete_c or Tx_Suppressed = '1' then
                        finish(BcResTransmit_c);
                    elsif r.Fmt.Resp1 then
                        v.State   := Status_s;
                        v.ActSeen := '0';
                    else
                        v.State := Check_s;
                    end if;
                end if;

            when Status_s | Status2_s =>
                -- Status word: in time, valid, command sync, the address of its command (BC-RV-01, BC-TM-02, BC-TM-03)
                if r.State = Status2_s then
                    Exp_v := r.Cw1(15 downto 11);
                elsif r.Fmt.RtRt then
                    Exp_v := r.Cw2(15 downto 11);
                else
                    Exp_v := r.Cw1(15 downto 11);
                end if;
                if Ev_v then
                    Mid_v := r.RespT - RxLat_c - 36 * H_c;
                    if Mid_v > Timeout_v + 1 then
                        finish(BcResNoResp_c);
                    elsif EvErr_v /= RxErrNone_c then
                        finish(BcResInvalid_c);
                    elsif Rx_Sync(Bus_v) = '0' then
                        finish(BcResSync_c);
                    elsif EvData_v(15 downto 11) /= Exp_v then
                        finish(BcResAddress_c);
                    else
                        v.LastRt := Exp_v;
                        v.LastSt := EvData_v;
                        v.LastOk := '1';
                        if EvData_v(3) = '1' then
                            v.EvBusy := '1';
                        end if;
                        v.RespT := RxLat_c + 1;
                        v.WordT := 0;
                        if r.State = Status2_s then
                            v.Status2 := EvData_v;
                            v.St2Ok   := '1';
                            v.State   := Check_s;
                        else
                            v.Status1 := EvData_v;
                            v.St1Ok   := '1';
                            -- Dynamic bus control accepted (BC-RV-07)
                            if r.Fmt.Mode and unsigned(r.Cw1(4 downto 0)) = 0 and EvData_v(1) = '1' then
                                v.Passed := '1';
                            end if;
                            if r.Fmt.RxWords > 0 then
                                -- A data word in progress keeps the line active from the status word on
                                v.State   := Data_s;
                                v.ActSeen := Rx_Active(Bus_v);
                            elsif r.Fmt.Resp2 then
                                v.State := Status2_s;
                            else
                                v.State := Check_s;
                            end if;
                        end if;
                    end if;
                elsif r.RespT >= Timeout_v + ActLat_c + 1 and r.ActSeen = '0' and Rx_Active(Bus_v) = '0' then
                    -- No word has started by the time-out
                    finish(BcResNoResp_c);
                elsif r.RespT >= Timeout_v + 36 * H_c + RxLat_c + 2 then
                    finish(BcResNoResp_c);
                end if;

            when Data_s =>
                -- Data words of the response (BC-RV-02, BC-TM-05)
                if Ev_v then
                    if EvErr_v /= RxErrNone_c then
                        finish(BcResInvalid_c);
                    elsif Rx_Sync(Bus_v) = '1' then
                        finish(BcResSync_c);
                    elsif Rx_Contig(Bus_v) = '0' then
                        finish(BcResGap_c);
                    else
                        -- Received data into the buffer that is not published (BC-DX-02)
                        Sel_v     := 0 when r.OldRes(ResBuf_c) = '1' else 1;
                        v.DwStart := '1';
                        v.DwWrite := '1';
                        v.DwAddr  := r.BufAddr + to_unsigned(Sel_v * r.Fmt.BufWords + r.RxCount, 13);
                        v.DwData  := EvData_v;
                        if r.Fmt.Mode then
                            v.ModeData := EvData_v;
                        end if;
                        v.RxCount := r.RxCount + 1;
                        v.RespT   := RxLat_c + 1;
                        v.WordT   := 0;
                        if r.RxCount + 1 = r.Fmt.RxWords then
                            v.State   := Status2_s when r.Fmt.Resp2 else Check_s;
                            v.ActSeen := '0';
                        end if;
                    end if;
                elsif r.RxCount = 0 and r.RespT >= 4 * H_c and r.ActSeen = '0' and Rx_Active(Bus_v) = '0' and
                      (r.Status1(10) = '1' or r.Status1(3) = '1') then
                    -- No data word after a status word with message error or busy: a response without data words
                    -- (BC-RV-03)
                    v.StatusOnly := '1';
                    v.State      := End_s;
                elsif r.WordT >= 42 * H_c then
                    finish(BcResCountLow_c);
                end if;

            when Check_s =>
                -- Word count too high: the line still active after the last word (BC-TM-05)
                if r.RespT >= 4 * H_c then
                    if Rx_Active(Bus_v) = '1' then
                        finish(BcResCountHigh_c);
                    else
                        v.State := End_s;
                    end if;
                end if;

            when End_s =>
                -- Results once the last data word is written and the results of the message before are out
                if Rs_Busy = '0' and Dw_Busy = '0' and r.DwStart = '0' then
                    Ok_v  := r.Code = BcResNone_c and r.NotSent = '0' and r.StatusOnly = '0';
                    Pub_v := r.OldRes(ResBuf_c);
                    Res_v := (others => '0');
                    if r.Fmt.TxWords > 0 then
                        Words_v := r.TxCount;
                        Pub_v   := r.Latch(0);
                    else
                        Words_v := r.RxCount;
                    end if;
                    v.RsCountWr := '0';
                    if Ok_v then
                        if r.CountDed = '1' then
                            -- Count unknown: nothing published (BC-DX-02)
                            v.Code := BcResNotPub_c;
                        else
                            v.RsCountWr := '1';
                            if r.Fmt.RxWords > 0 then
                                Pub_v := not r.OldRes(ResBuf_c);
                            end if;
                        end if;
                    end if;
                    Res_v(3 downto 0)     := v.Code;
                    Res_v(ResBus_c)       := r.BusB;
                    Res_v(ResException_c) := toSl(((r.Status1 or r.Status2) and ExcMask_c) /= x"0000");
                    Res_v(ResBuf_c)       := Pub_v;
                    Res_v(12 downto 7)    := std_logic_vector(to_unsigned(Words_v, 6));
                    Res_v(ResLate_c)      := r.Late;
                    Res_v(ResNotSent_c)   := r.NotSent;
                    v.RsResult            := Res_v;
                    v.RsDoneWr            := r.Ctrl(CtrlDemand_c) and r.Sent;
                    -- Event record (architecture section 4.6, BC-EV-01)
                    Rec_v               := (others => '0');
                    Rec_v(15 downto 0)  := r.Cw1;
                    Rec_v(31 downto 16) := r.Status1;
                    Rec_v(35 downto 32) := v.Code;
                    Rec_v(36)           := r.BusB;
                    Rec_v(37)           := toSl(r.Fmt.Bcst);
                    Rec_v(38)           := Res_v(ResException_c);
                    Rec_v(39)           := toSl(r.Fmt.RtRt);
                    Rec_v(40)           := Pub_v;
                    Rec_v(46 downto 41) := std_logic_vector(to_unsigned(Words_v, 6));
                    Rec_v(47)           := r.Ctrl(CtrlIrq_c);
                    if r.Fmt.RtRt then
                        Rec_v(63 downto 48) := r.Status2;
                        Rec_v(79 downto 64) := r.Cw2;
                    else
                        Rec_v(63 downto 48) := r.ModeData;
                    end if;
                    Rec_v(111 downto 80)  := r.TimeTag;
                    Rec_v(119 downto 112) := r.FrameNum;
                    Rec_v(120)            := r.Late;
                    Rec_v(121)            := r.NotSent;
                    Rec_v(127)            := '1';
                    v.RsRecData           := Rec_v;
                    v.RsRecord            := r.Ctrl(CtrlRecord_c) or (Cfg_LogErrors and
                                                                      toSl(v.Code /= BcResNone_c or r.NotSent = '1'));
                    v.RsIrq               := r.Ctrl(CtrlIrq_c);
                    v.RsStart             := '1';
                    v.FtStale             := r.FtBusy or r.FtReady;
                    if r.NotSent = '1' then
                        v.EvNotSent := '1';
                    end if;
                    v.State := Idle_s;
                end if;

            -- coverage off
            when others =>
                v.State := Idle_s;
            -- coverage on

        end case;

        -- A role error or a stop ends a transmission of the BC at once (BC-RO-04)
        Abort_v := Active = '0' and (r.TxValid = '1' or r.State = Send_s or r.State = Sync_s);
        if Active = '0' then
            v.State     := Idle_s;
            v.TxValid   := '0';
            v.TxAbort   := toSl(Abort_v);
            v.InFrame   := '0';
            v.FrameDone := '1';
            v.FtBusy    := '0';
            v.FtReady   := '0';
            v.FtDrop    := '0';
            v.DataPend  := '0';
            v.StopPend  := '0';
            v.Passed    := '0';
            v.LastOk    := '0';
            v.FirstAcc  := '0';
        end if;

        r_next <= v;
    end process;

    -- Outputs
    Tx_Valid      <= r.TxValid and Active;
    Tx_Sync       <= r.TxSync;
    Tx_Data       <= r.TxData;
    Tx_Last       <= r.TxLast;
    Tx_Bus        <= r.TxBus;
    Tx_Abort      <= r.TxAbort or (not Active and (r.TxValid or toSl(r.State = Send_s or r.State = Sync_s)));
    Fs_Go         <= r.TxValid and Tx_Ready and Active and toSl(r.State = Sync_s and r.Word = 0);
    Ft_Start      <= r.FtStart;
    Ft_List       <= r.FtGoList;
    Ft_Slot       <= std_logic_vector(to_unsigned(r.Slot mod 256, 8));
    Dw_Start      <= r.DwStart;
    Dw_Write      <= r.DwWrite;
    Dw_Addr       <= std_logic_vector(r.DwAddr);
    Dw_Data       <= r.DwData;
    Rs_Start      <= r.RsStart;
    Rs_Desc       <= r.Desc;
    Rs_Result     <= r.RsResult;
    Rs_Status1    <= r.Status1;
    Rs_Status2    <= r.Status2;
    Rs_CountWr    <= r.RsCountWr;
    Rs_Count      <= std_logic_vector(unsigned(r.Count) + 1);
    Rs_Frame      <= Frame_Count;
    Rs_DoneWr     <= r.RsDoneWr;
    Rs_DoneCnt    <= r.Latch(4 downto 1);
    Rs_TableWr    <= r.St1Ok;
    Rs_TableRt    <= r.Cw2(15 downto 11) when r.Fmt.RtRt else r.Cw1(15 downto 11);
    Rs_TableData  <= r.Status1;
    Rs_Table2Wr   <= r.St2Ok;
    Rs_Table2Rt   <= r.Cw1(15 downto 11);
    Rs_Table2Data <= r.Status2;
    Rs_Record     <= r.RsRecord;
    Rs_RecData    <= r.RsRecData;
    Rs_Irq        <= r.RsIrq;
    Stopped       <= r.StoppedO;
    Ctrl_Passed   <= r.PassedO;
    Ev_Busy       <= r.EvBusy;
    Ev_NotSent    <= r.EvNotSent;
    Ev_Late       <= r.EvLate;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.State      <= Idle_s;
                r.InFrame    <= '0';
                r.FrameDone  <= '1';
                r.List       <= (others => '0');
                r.ListOk     <= '0';
                r.Slot       <= 0;
                r.FrameNum   <= (others => '0');
                r.FrPh       <= 0;
                r.FrUs       <= 0;
                r.FtBusy     <= '0';
                r.FtReady    <= '0';
                r.FtDrop     <= '0';
                r.FtStart    <= '0';
                r.FtStale    <= '0';
                r.Desc       <= (others => '0');
                r.Ctrl       <= (others => '0');
                r.Cw1        <= (others => '0');
                r.Cw2        <= (others => '0');
                r.BufAddr    <= (others => '0');
                r.OldRes     <= (others => '0');
                r.Count      <= (others => '0');
                r.CountDed   <= '0';
                r.Latch      <= (others => '0');
                r.DoneCnt    <= (others => '0');
                r.Timed      <= '0';
                r.StartUs    <= 0;
                r.LastSlot   <= '0';
                r.Fmt        <= bcFormat(x"0000", x"0000", '0');
                r.BusB       <= '0';
                r.Worst      <= 0;
                r.Word       <= 0;
                r.NWords     <= 1;
                r.TxValid    <= '0';
                r.TxSync     <= '0';
                r.TxData     <= (others => '0');
                r.TxLast     <= '0';
                r.TxBus      <= '0';
                r.TxAbort    <= '0';
                r.FirstAcc   <= '0';
                r.DataPend   <= '0';
                r.DataRdy    <= '0';
                r.RdIdx      <= 0;
                r.DataWord   <= (others => '0');
                r.TxDed      <= '0';
                r.TxCount    <= 0;
                r.RespT      <= 0;
                r.WordT      <= 0;
                r.RxCount    <= 0;
                r.Status1    <= (others => '0');
                r.Status2    <= (others => '0');
                r.St1Ok      <= '0';
                r.St2Ok      <= '0';
                r.StatusOnly <= '0';
                r.Code       <= BcResNone_c;
                r.NotSent    <= '0';
                r.Late       <= '0';
                r.Sent       <= '0';
                r.ModeData   <= (others => '0');
                r.TimeTag    <= (others => '0');
                r.Since      <= SinceMax_c;
                r.Idle       <= (others => IdleMin_c);
                r.ActPrev    <= '0';
                r.ActSeen    <= '0';
                r.LastRt     <= (others => '0');
                r.LastSt     <= (others => '0');
                r.LastOk     <= '0';
                r.StopPend   <= '0';
                r.Passed     <= '0';
                r.FtGoList   <= (others => '0');
                r.DwStart    <= '0';
                r.DwWrite    <= '0';
                r.DwAddr     <= (others => '0');
                r.DwData     <= (others => '0');
                r.RsStart    <= '0';
                r.RsResult   <= (others => '0');
                r.RsCountWr  <= '0';
                r.RsDoneWr   <= '0';
                r.RsRecord   <= '0';
                r.RsRecData  <= (others => '0');
                r.RsIrq      <= '0';
                r.StoppedO   <= '0';
                r.PassedO    <= '0';
                r.EvBusy     <= '0';
                r.EvNotSent  <= '0';
                r.EvLate     <= '0';
            end if;
        end if;
    end process;

end architecture;
