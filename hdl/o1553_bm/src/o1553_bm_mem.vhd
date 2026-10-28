---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Record writer of the bus monitor (BM-1): takes the completed records of both message trackers in
-- the order of their completion, reads the filter table, gives each record its sequence number and
-- copies it from the message buffer into the ring of the buffer memory; write index, lost count and
-- events.
--
-- Documentation: hdl/o1553_bm/docs/architecture.md (sections 6 and 7)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_bc_pkg.toSl;
    use work.o1553_bm_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_bm_mem is
    port (
        Clk           : in    std_logic;
        Rst           : in    std_logic;
        -- Active state and configuration (o1553_bm)
        Active        : in    std_logic;
        Cfg_RingBase  : in    std_logic_vector(12 downto 0);
        Cfg_RingSize  : in    std_logic_vector(13 downto 0);
        Cfg_FiltBase  : in    std_logic_vector(12 downto 0);
        Cfg_Filter    : in    std_logic;
        Cfg_RdIdx     : in    std_logic_vector(12 downto 0);
        Cfg_IrqLevel  : in    std_logic_vector(12 downto 0);
        Cmd_LostClr   : in    std_logic;
        -- Completed records and lost records of the trackers of bus A (0) and bus B (1)
        Rec_Valid     : in    std_logic_vector(1 downto 0);
        Rec_Slot      : in    Slv2Arr_t;
        Rec_Len       : in    Slv6Arr_t;
        Rec_Msg       : in    std_logic_vector(1 downto 0);
        Rec_Cw1       : in    Slv16Arr_t;
        Rec_Cw2       : in    Slv16Arr_t;
        Rec_RtRt      : in    std_logic_vector(1 downto 0);
        Rec_Lost      : in    std_logic_vector(1 downto 0);
        -- Slot written or discarded, per tracker
        Rel_Valid     : out   std_logic_vector(1 downto 0);
        Rel_Slot      : out   std_logic_vector(1 downto 0);
        -- Read ports of the message buffers
        Buf_RdAddr    : out   std_logic_vector(7 downto 0);
        Buf_RdEna     : out   std_logic_vector(1 downto 0);
        Buf_RdData    : in    Slv16Arr_t;
        Buf_RdValid   : in    std_logic_vector(1 downto 0);
        Buf_RdDed     : in    std_logic_vector(1 downto 0);
        -- Memory port
        Mem_Req_Valid : out   std_logic;
        Mem_Req_Ready : in    std_logic;
        Mem_Req_Addr  : out   std_logic_vector(12 downto 0);
        Mem_Req_Write : out   std_logic;
        Mem_Req_Data  : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Valid : in    std_logic;
        Mem_Rsp_Data  : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Ded   : in    std_logic;
        -- State and events
        Stat_WrIdx    : out   std_logic_vector(12 downto 0);
        Stat_Lost     : out   std_logic_vector(15 downto 0);
        Stat_Seq      : out   std_logic_vector(15 downto 0);
        Ev_Record     : out   std_logic;
        Ev_Overflow   : out   std_logic;
        Ev_Level      : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_bm_mem is

    constant QDepth_c : positive := 2 * Slots_c;
    constant FDepth_c : positive := 4;
    constant Ring_c   : positive := 8192;
    constant LenMax_c : positive := HdrWords_c + MaxData_c;

    type Entry_t is record
        Trk  : natural range 0 to 1;
        Slot : natural range 0 to Slots_c - 1;
        Len  : natural range 0 to LenMax_c;
        Msg  : std_logic;
        Cw1  : std_logic_vector(15 downto 0);
        Cw2  : std_logic_vector(15 downto 0);
        RtRt : std_logic;
    end record;

    type Queue_t is array (0 to QDepth_c - 1) of Entry_t;

    type FData_t is array (0 to FDepth_c - 1) of std_logic_vector(15 downto 0);

    type FIdx_t is array (0 to FDepth_c - 1) of natural range 0 to LenMax_c - 1;

    type State_t is (Idle_s, Filter_s, Check_s, Copy_s);

    type TwoProcess_r is record
        Queue    : Queue_t;
        QCnt     : natural range 0 to QDepth_c;
        State    : State_t;
        Cur      : Entry_t;
        -- Filter reads: record and interrupt bit of command word 1 and, RT to RT, of command word 2
        FiltN    : natural range 0 to 4;
        FiltIss  : natural range 0 to 4;
        FiltRsp  : natural range 0 to 4;
        Bits     : std_logic_vector(3 downto 0);
        FiltErr  : std_logic;
        IrqBit   : std_logic;
        -- Copy: words read from the buffer, returned, written into the ring
        RdK      : natural range 0 to LenMax_c;
        RetK     : natural range 0 to LenMax_c;
        WrDone   : natural range 0 to LenMax_c;
        InFlight : natural range 0 to FDepth_c;
        FData    : FData_t;
        FIdx     : FIdx_t;
        FDed     : std_logic_vector(FDepth_c - 1 downto 0);
        FCnt     : natural range 0 to FDepth_c;
        BufErr   : std_logic;
        CurSeq   : std_logic_vector(15 downto 0);
        -- Memory request register; reads with a response pending; responses to drop after a deactivation
        ReqValid : std_logic;
        ReqAddr  : std_logic_vector(12 downto 0);
        ReqWrite : std_logic;
        ReqData  : std_logic_vector(15 downto 0);
        RdPend   : natural range 0 to 7;
        Drop     : natural range 0 to 7;
        -- Ring and counters
        ActiveR  : std_logic;
        WrIdx    : natural range 0 to Ring_c - 1;
        Seq      : unsigned(15 downto 0);
        Lost     : unsigned(15 downto 0);
        -- Outputs
        RelValid : std_logic_vector(1 downto 0);
        RelSlot  : natural range 0 to Slots_c - 1;
        RdEna    : std_logic_vector(1 downto 0);
        RdAddr   : std_logic_vector(7 downto 0);
        EvRecord : std_logic;
        EvOvf    : std_logic;
        EvLevel  : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;

begin

    p_comb : process (all) is
        variable v        : TwoProcess_r;
        variable S_v      : natural range 1 to Ring_c;
        variable Free_v   : integer;
        variable Unread_v : natural;
        variable Idx_v    : natural range 0 to LenMax_c - 1;
        variable Pos_v    : natural range 0 to 2 * Ring_c;
        variable Cw_v     : std_logic_vector(15 downto 0);
        variable Word_v   : std_logic_vector(15 downto 0);
        variable Bit_v    : std_logic;
        variable Accept_v : boolean;
        variable LostN_v  : natural range 0 to 3;
        variable NewIdx_v : natural range 0 to Ring_c - 1;

        -- The current record is written or discarded: its slot goes back to its tracker
        procedure giveBack is
        begin
            v.RelValid(r.Cur.Trk) := '1';
            v.RelSlot             := r.Cur.Slot;
            v.State               := Idle_s;
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        v          := r;
        v.RelValid := "00";
        v.RdEna    := "00";
        v.EvRecord := '0';
        v.EvOvf    := '0';
        v.EvLevel  := '0';
        v.ActiveR  := Active;
        LostN_v    := 0;
        S_v        := minimum(Ring_c, maximum(1, to_integer(unsigned(Cfg_RingSize))));

        -- Memory request taken; read responses (in the order of the reads)
        Accept_v := r.ReqValid = '1' and Active = '1' and Mem_Req_Ready = '1';
        if Accept_v then
            v.ReqValid := '0';
            if r.ReqWrite = '0' then
                v.RdPend := v.RdPend + 1;
            end if;
        end if;
        if Mem_Rsp_Valid = '1' and r.RdPend > 0 then
            v.RdPend := v.RdPend - 1;
            if r.Drop > 0 then
                v.Drop := r.Drop - 1;
            end if;
        end if;

        -- Queue of completed records in the order of completion, bus A first in the same cycle (BM-RC-05)
        for t in 0 to 1 loop
            if Rec_Valid(t) = '1' and Active = '1' and v.QCnt < QDepth_c then
                v.Queue(v.QCnt) := (Trk  => t,
                                    Slot => to_integer(unsigned(Rec_Slot(t))),
                                    Len  => to_integer(unsigned(Rec_Len(t))),
                                    Msg  => Rec_Msg(t),
                                    Cw1  => Rec_Cw1(t),
                                    Cw2  => Rec_Cw2(t),
                                    RtRt => Rec_RtRt(t));
                v.QCnt          := v.QCnt + 1;
            end if;
            if Rec_Lost(t) = '1' and Active = '1' then
                LostN_v := LostN_v + 1;
            end if;
        end loop;

        case r.State is

            when Idle_s =>
                if r.QCnt > 0 and r.ReqValid = '0' then
                    v.Cur := r.Queue(0);

                    for i in 0 to QDepth_c - 2 loop
                        v.Queue(i) := v.Queue(i + 1);
                    end loop;

                    v.QCnt    := v.QCnt - 1;
                    v.FiltErr := '0';
                    v.FiltIss := 0;
                    v.FiltRsp := 0;
                    v.Bits    := (others => '0');
                    v.IrqBit  := '0';
                    if r.Queue(0).Msg = '1' and Cfg_Filter = '1' then
                        v.FiltN := 4 when r.Queue(0).RtRt = '1' else 2;
                        v.State := Filter_s;
                    else
                        v.State := Check_s;
                    end if;
                end if;

            when Filter_s =>
                -- Reads of the record bit and the interrupt bit of each command word (BM-FI-01)
                if v.ReqValid = '0' and r.FiltIss < r.FiltN then
                    Cw_v       := r.Cur.Cw1 when r.FiltIss < 2 else r.Cur.Cw2;
                    v.ReqValid := '1';
                    v.ReqWrite := '0';
                    v.ReqAddr  := Cfg_FiltBase(12 downto 8) & toSl(r.FiltIss mod 2 = 1) & filterWord(Cw_v);
                    v.FiltIss  := r.FiltIss + 1;
                end if;
                if Mem_Rsp_Valid = '1' and r.RdPend > 0 and r.Drop = 0 and r.FiltRsp < r.FiltN then
                    Cw_v  := r.Cur.Cw1 when r.FiltRsp < 2 else r.Cur.Cw2;
                    Bit_v := Mem_Rsp_Data(filterBit(Cw_v));
                    if Mem_Rsp_Ded = '1' then
                        -- Taken as set (BM-FI-04)
                        Bit_v     := '1';
                        v.FiltErr := '1';
                    end if;
                    v.Bits(r.FiltRsp) := Bit_v;
                    v.FiltRsp         := r.FiltRsp + 1;
                    if r.FiltRsp + 1 = r.FiltN then
                        v.IrqBit := v.Bits(1) or (r.Cur.RtRt and v.Bits(3));
                        if (v.Bits(0) or (r.Cur.RtRt and v.Bits(2))) = '1' then
                            v.State := Check_s;
                        else
                            -- Not selected: discarded without a sequence number (BM-FI-02)
                            giveBack;
                        end if;
                    end if;
                end if;

            when Check_s =>
                -- Free words of the ring (BM-RG-03); the sequence number is taken also by a lost record (BM-RC-04)
                Free_v   := S_v - 1 - ((r.WrIdx - to_integer(unsigned(Cfg_RdIdx))) mod S_v);
                v.CurSeq := std_logic_vector(r.Seq);
                v.Seq    := r.Seq + 1;
                if r.Cur.Len > Free_v then
                    LostN_v := LostN_v + 1;
                    giveBack;
                else
                    v.RdK      := 0;
                    v.RetK     := 0;
                    v.WrDone   := 0;
                    v.InFlight := 0;
                    v.FCnt     := 0;
                    v.BufErr   := '0';
                    v.State    := Copy_s;
                end if;

            when Copy_s =>
                -- Ring write of the oldest word read, with the sequence number and the error flags put in
                if Accept_v and r.ReqWrite = '1' then
                    v.WrDone := r.WrDone + 1;
                end if;
                if v.ReqValid = '0' and r.FCnt > 0 then
                    Idx_v  := r.FIdx(0);
                    Word_v := r.FData(0);
                    if Idx_v = HdrSeq_c then
                        Word_v := r.CurSeq;
                    elsif r.Cur.Msg = '1' and Idx_v = HdrFlags_c then
                        Word_v(FlFilterErr_c) := r.FiltErr;
                        Word_v(FlBufErr_c)    := r.BufErr or r.FDed(0);
                    elsif r.Cur.Msg = '0' and Idx_v = ShInfo_c then
                        Word_v(ShBufErr_c) := r.BufErr or r.FDed(0);
                    end if;
                    Pos_v := r.WrIdx + Idx_v;
                    if Pos_v >= S_v then
                        Pos_v := Pos_v - S_v;
                    end if;
                    v.ReqValid := '1';
                    v.ReqWrite := '1';
                    v.ReqAddr  := std_logic_vector(unsigned(Cfg_RingBase) + to_unsigned(Pos_v mod Ring_c, 13));
                    v.ReqData  := Word_v;

                    for i in 0 to FDepth_c - 2 loop
                        v.FData(i) := r.FData(i + 1);
                        v.FIdx(i)  := r.FIdx(i + 1);
                        v.FDed(i)  := r.FDed(i + 1);
                    end loop;

                    v.FCnt := r.FCnt - 1;
                end if;
                -- Words returned by the message buffer (only while reads are in flight)
                if Buf_RdValid(r.Cur.Trk) = '1' and r.InFlight > 0 and v.FCnt < FDepth_c then
                    v.FData(v.FCnt) := Buf_RdData(r.Cur.Trk);
                    v.FIdx(v.FCnt)  := copyIndex(r.RetK, r.Cur.Msg = '1', r.Cur.Len);
                    v.FDed(v.FCnt)  := Buf_RdDed(r.Cur.Trk);
                    v.FCnt          := v.FCnt + 1;
                    v.RetK          := r.RetK + 1;
                    v.InFlight      := v.InFlight - 1;
                    if Buf_RdDed(r.Cur.Trk) = '1' then
                        v.BufErr := '1';
                    end if;
                end if;
                -- Reads of the message buffer, at most four words read and not yet written
                if r.RdK < r.Cur.Len and r.InFlight + r.FCnt < FDepth_c then
                    v.RdEna(r.Cur.Trk) := '1';
                    v.RdAddr           := std_logic_vector(to_unsigned(r.Cur.Slot * SlotWords_c +
                                                                       copyIndex(r.RdK, r.Cur.Msg = '1', r.Cur.Len), 8));
                    v.RdK              := r.RdK + 1;
                    v.InFlight         := v.InFlight + 1;
                end if;
                -- Every word in the ring: the write index advances over the record (BM-RG-02)
                if v.WrDone = r.Cur.Len then
                    NewIdx_v := r.WrIdx + r.Cur.Len;
                    if r.WrIdx + r.Cur.Len >= S_v then
                        NewIdx_v := r.WrIdx + r.Cur.Len - S_v;
                    end if;
                    v.WrIdx    := NewIdx_v;
                    v.EvRecord := r.IrqBit;
                    Unread_v   := (NewIdx_v - to_integer(unsigned(Cfg_RdIdx))) mod S_v;
                    if Unread_v >= to_integer(unsigned(Cfg_IrqLevel)) then
                        v.EvLevel := '1';
                    end if;
                    giveBack;
                end if;

            -- coverage off
            when others =>
                v.State := Idle_s;
            -- coverage on

        end case;

        -- Lost records (BM-RG-03, BM-RG-05): counted only while active (BM-EN-02), saturating, cleared by the host
        if Cmd_LostClr = '1' then
            v.Lost := (others => '0');
        end if;
        if LostN_v > 0 and Active = '1' then
            v.EvOvf := '1';
            if v.Lost > x"FFFF" - LostN_v then
                v.Lost := x"FFFF";
            else
                v.Lost := v.Lost + LostN_v;
            end if;
        end if;

        -- Activation: write index and sequence number from 0 (BM-EN-01); deactivation: everything stops, the
        -- responses of reads in flight are dropped, the write index and the lost count keep their values (BM-EN-03)
        if Active = '1' and r.ActiveR = '0' then
            v.WrIdx := 0;
            v.Seq   := (others => '0');
        end if;
        if Active = '0' then
            v.State    := Idle_s;
            v.QCnt     := 0;
            v.ReqValid := '0';
            v.FCnt     := 0;
            v.InFlight := 0;
            v.RelValid := "00";
            v.RdEna    := "00";
            v.EvRecord := '0';
            v.EvLevel  := '0';
            v.Drop     := v.RdPend;
        end if;

        r_next <= v;
    end process;

    -- Outputs
    Rel_Valid     <= r.RelValid;
    Rel_Slot      <= std_logic_vector(to_unsigned(r.RelSlot, 2));
    Buf_RdAddr    <= r.RdAddr;
    Buf_RdEna     <= r.RdEna;
    Mem_Req_Valid <= r.ReqValid and Active;
    Mem_Req_Addr  <= r.ReqAddr;
    Mem_Req_Write <= r.ReqWrite;
    Mem_Req_Data  <= r.ReqData;
    Stat_WrIdx    <= std_logic_vector(to_unsigned(r.WrIdx, 13));
    Stat_Lost     <= std_logic_vector(r.Lost);
    Stat_Seq      <= std_logic_vector(r.Seq);
    Ev_Record     <= r.EvRecord;
    Ev_Overflow   <= r.EvOvf;
    Ev_Level      <= r.EvLevel;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.QCnt     <= 0;
                r.State    <= Idle_s;
                r.InFlight <= 0;
                r.FCnt     <= 0;
                r.ReqValid <= '0';
                r.RdPend   <= 0;
                r.Drop     <= 0;
                r.ActiveR  <= '0';
                r.WrIdx    <= 0;
                r.Seq      <= (others => '0');
                r.Lost     <= (others => '0');
                r.RelValid <= "00";
                r.RdEna    <= "00";
                r.EvRecord <= '0';
                r.EvOvf    <= '0';
                r.EvLevel  <= '0';
            end if;
        end if;
    end process;

end architecture;
