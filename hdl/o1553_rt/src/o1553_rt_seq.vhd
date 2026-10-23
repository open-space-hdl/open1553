---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Message sequencer of the Open1553 remote terminal (RT-1): command validation on both buses, the message
-- formats including broadcast and RT to RT transfers, validation of the data words, superseding commands,
-- the response at the programmed time, the RT to RT time-out, the release of the mode codes and the end of
-- every message with its publication and event record (MIL-STD-1553B 4.3.3.6, 4.3.3.8, 4.4.3, 4.6.3.2,
-- 30.6, 30.8, 30.9).
--
-- Documentation: hdl/o1553_rt/docs/architecture.md (section 5)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_codec_pkg.all;
    use work.o1553_rt_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_rt_seq is
    generic (
        ClkFreq_g    : real;
        SyncStages_g : positive range 2 to 4 := 2;
        MemLatency_g : positive range 1 to 8 := 3
    );
    port (
        Clk              : in    std_logic;
        Rst              : in    std_logic;
        -- Word events and line activity of both buses
        Rx_Valid         : in    std_logic_vector(1 downto 0);
        Rx_Sync          : in    std_logic_vector(1 downto 0);
        Rx_Data          : in    std_logic_vector(31 downto 0);
        Rx_Error         : in    std_logic_vector(5 downto 0);
        Rx_Contig        : in    std_logic_vector(1 downto 0);
        Rx_Gap           : in    std_logic_vector(31 downto 0);
        Rx_Own           : in    std_logic_vector(1 downto 0);
        Rx_Active        : in    std_logic_vector(1 downto 0);
        -- Transmit stream
        Tx_Valid         : out   std_logic;
        Tx_Ready         : in    std_logic;
        Tx_Sync          : out   std_logic;
        Tx_Data          : out   std_logic_vector(15 downto 0);
        Tx_Last          : out   std_logic;
        Tx_Bus           : out   std_logic;
        Tx_Abort         : out   std_logic;
        Tx_Done          : in    std_logic;
        Tx_Result        : in    std_logic_vector(1 downto 0);
        Tx_Suppressed    : in    std_logic;
        Fs_Clr           : out   std_logic_vector(1 downto 0);
        -- Address, configuration, time
        Addr             : in    std_logic_vector(4 downto 0);
        AddrValid        : in    std_logic;
        Cfg_RtEn         : in    std_logic;
        Cfg_BcstEn       : in    std_logic;
        Cfg_LogErrors    : in    std_logic;
        Cfg_RespTime     : in    std_logic_vector(15 downto 0);
        Cfg_Busy         : in    std_logic;
        Cfg_Vector       : in    std_logic_vector(15 downto 0);
        Cfg_HealthEn     : in    std_logic;
        Mem_InitDone     : in    std_logic;
        Time_Tag         : in    std_logic_vector(31 downto 0);
        -- Status registers
        StatusWord       : in    std_logic_vector(15 downto 0);
        LastCmd          : in    std_logic_vector(15 downto 0);
        BitWord          : in    std_logic_vector(15 downto 0);
        Cmd_Valid        : out   std_logic;
        Cmd_Word         : out   std_logic_vector(15 downto 0);
        Cmd_KeepStatus   : out   std_logic;
        Cmd_KeepLast     : out   std_logic;
        Msg_SetMe        : out   std_logic;
        Msg_SetBcr       : out   std_logic;
        BitMem           : out   std_logic;
        BitTx            : out   std_logic;
        -- Mode code handler and ECSS services
        Exec             : out   std_logic;
        Exec_Mc          : out   std_logic_vector(4 downto 0);
        Exec_Data        : out   std_logic_vector(15 downto 0);
        Exec_Bus         : out   std_logic;
        HealthClr        : out   std_logic;
        HealthMask       : out   std_logic_vector(15 downto 0);
        -- Jobs of the buffer access
        Lk_Start         : out   std_logic;
        Lk_Tr            : out   std_logic;
        Lk_Sa            : out   std_logic_vector(4 downto 0);
        Lk_Wc            : out   std_logic_vector(4 downto 0);
        Lk_Bcst          : out   std_logic;
        Lk_Done          : in    std_logic;
        Lk_Legal         : in    std_logic;
        Lk_Ded           : in    std_logic;
        Lk_Ctrl          : in    std_logic_vector(15 downto 0);
        Dw_Start         : out   std_logic;
        Dw_Write         : out   std_logic;
        Dw_K             : out   std_logic_vector(4 downto 0);
        Dw_Data          : out   std_logic_vector(15 downto 0);
        Dw_Done          : in    std_logic;
        Dw_RdData        : in    std_logic_vector(15 downto 0);
        Dw_Ded           : in    std_logic;
        Dw_Buf           : in    std_logic;
        Pb_Start         : out   std_logic;
        Pb_Tr            : out   std_logic;
        Pb_Sa            : out   std_logic_vector(4 downto 0);
        Pb_Buf           : out   std_logic;
        Pb_Words         : out   std_logic_vector(5 downto 0);
        Pb_Bcst          : out   std_logic;
        Pb_Fail          : in    std_logic;
        Rc_Start         : out   std_logic;
        Rc_Cond          : out   std_logic;
        Rc_Data          : out   std_logic_vector(16 * RecordWords_c - 1 downto 0);
        Rc_Irq           : out   std_logic;
        -- State
        Stat_TxInUse     : out   std_logic;
        Stat_TxInUseSa   : out   std_logic_vector(4 downto 0);
        Stat_TxInUseBuf  : out   std_logic;
        Stat_TxInUsePend : out   std_logic;
        Stat_MsgActive   : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_rt_seq is

    -- Elaboration check of the clock frequency (RT-CF-01, as CD-CF-01)
    constant ClkOk_c     : boolean  := checkClkFreq(ClkFreq_g);
    constant H_c         : positive := halfBitCycles(ClkFreq_g);
    constant RxLat_c     : positive := rxLatency(ClkFreq_g, SyncStages_g);
    constant RespMin_c   : positive := rtRespMin(ClkFreq_g, SyncStages_g, MemLatency_g);
    constant RespMax_c   : positive := rtRespMax(ClkFreq_g);
    -- Fixed part of the response: first sync half, transmit latency, the cycle of the output register and the
    -- receive latency (architecture section 5.4)
    constant RespFix_c   : positive := 3 * H_c + TxLatency_c + 1 + RxLat_c;
    -- Word time-out 21.0 us, RT to RT time-out 57.0 us to the mid-sync crossing of the first data word and
    -- 76 us to its event (architecture section 5.3)
    constant WordTo_c    : positive := 42 * H_c;
    constant RtRtLimit_c : positive := 114 * H_c;
    constant RtRtTo_c    : positive := 152 * H_c;
    -- Silent cycles after mode code 8
    constant ResetLen_c  : positive := 8;
    -- Idle line that ends the skip mark: 1.0 us, longer than the 1.2H + F - 1 cycles from the fall of Rx_Active to the
    -- event of the last word before the idle line (architecture section 5.2)
    constant IdleClr_c   : positive := 2 * H_c;

    type IdleArr_t is array (0 to 1) of natural range 0 to IdleClr_c;

    type State_t is (Idle_s, Lookup_s, RxCmd_s, RxStatus_s, RxData_s, Respond_s, TxWords_s, Reset_s);

    type TwoProcess_r is record
        State      : State_t;
        Now        : unsigned(15 downto 0);
        -- Message
        MsgBus     : std_logic;
        Cmd        : std_logic_vector(15 downto 0);
        Tr         : std_logic;
        Sa         : natural range 0 to 31;
        Mc         : natural range 0 to 31;
        Words      : natural range 1 to 32;
        IsMode     : boolean;
        Bcst       : std_logic;
        DecDone    : boolean;
        Illegal    : boolean;
        Ded        : boolean;
        Busy       : boolean;
        LogEn      : std_logic;
        IrqEn      : std_logic;
        K          : natural range 0 to 32;
        RtRt       : boolean;
        RtRtAddr   : std_logic_vector(4 downto 0);
        Cmd2       : std_logic_vector(15 downto 0);
        TCmd       : unsigned(15 downto 0);
        TStat      : unsigned(15 downto 0);
        WordTimer  : natural range 0 to WordTo_c;
        RespCnt    : natural range 0 to RespMax_c;
        MdData     : std_logic_vector(15 downto 0);
        RxWord0    : std_logic_vector(15 downto 0);
        TimeTag    : std_logic_vector(31 downto 0);
        StatusSent : std_logic;
        ResetCnt   : natural range 0 to ResetLen_c;
        -- Transmission: words to present after the status word, words sent, data word ready
        TxLeft     : natural range 0 to 32;
        TxSent     : natural range 0 to 32;
        TxReq      : boolean;
        TxBuffered : boolean;
        TxBufData  : std_logic_vector(15 downto 0);
        TxDed      : boolean;
        -- Skip command candidates after a message error until the line has been idle, per bus (RT-DV-06)
        Skip       : std_logic_vector(1 downto 0);
        IdleCnt    : IdleArr_t;
        -- The line has been idle for 1.0 us since the last word event of the bus
        IdleSeen   : std_logic_vector(1 downto 0);
        -- Outputs
        TxVal      : std_logic;
        TxSync     : std_logic;
        TxData     : std_logic_vector(15 downto 0);
        TxLast     : std_logic;
        TxAbort    : std_logic;
        FsClr      : std_logic_vector(1 downto 0);
        CmdValid   : std_logic;
        KeepStatus : std_logic;
        KeepLast   : std_logic;
        SetMe      : std_logic;
        SetBcr     : std_logic;
        BitMem     : std_logic;
        BitTx      : std_logic;
        Exec       : std_logic;
        ExecMc     : std_logic_vector(4 downto 0);
        ExecData   : std_logic_vector(15 downto 0);
        ExecBus    : std_logic;
        HealthClr  : std_logic;
        LkStart    : std_logic;
        DwStart    : std_logic;
        DwWrite    : std_logic;
        DwK        : natural range 0 to 31;
        DwData     : std_logic_vector(15 downto 0);
        PbStart    : std_logic;
        PbTr       : std_logic;
        PbBuf      : std_logic;
        PbWords    : natural range 1 to 32;
        PbSa       : std_logic_vector(4 downto 0);
        PbBcst     : std_logic;
        PbMine     : std_logic;
        RcStart    : std_logic;
        RcCond     : std_logic;
        RcData     : std_logic_vector(16 * RecordWords_c - 1 downto 0);
        RcIrq      : std_logic;
        InUse      : std_logic;
        InUseSa    : std_logic_vector(4 downto 0);
        InUseBuf   : std_logic;
        InUsePend  : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;

begin

    p_comb : process (all) is
        variable v          : TwoProcess_r;
        variable Ev_v       : std_logic_vector(1 downto 0);
        variable Cand_v     : std_logic_vector(1 downto 0);
        variable DataW_v    : std_logic_vector(1 downto 0);
        variable Inv_v      : std_logic_vector(1 downto 0);
        variable ValidC_v   : std_logic_vector(1 downto 0);
        variable Consumed_v : std_logic_vector(1 downto 0);
        variable Word_v     : std_logic_vector(15 downto 0);
        variable B_v        : natural range 0 to 1;
        variable Resp_v     : natural range 0 to 65535;
        variable Present_v  : boolean;
        variable RxFmt_v    : boolean;
        variable Valid_v    : boolean;
        variable Err_v      : RtErr_t;
        variable Ended_v    : boolean;
        variable Gap_v      : unsigned(15 downto 0);
        variable Sum_v      : unsigned(16 downto 0);
        variable Sw_v       : std_logic_vector(15 downto 0);
        variable Info_v     : std_logic_vector(15 downto 0);
        variable Log_v      : boolean;
        variable Words_v    : natural range 0 to 32;

        -- End of the message: record, message error, skip mark, transmission aborted when still running. The inputs
        -- that the procedure reads are parameters, so that process (all) has them in its sensitivity list
        procedure endMessage (
            err       : RtErr_t;
            msgEr     : boolean;
            logErrors : std_logic;
            txSupp    : std_logic) is
        begin
            Sw_v := StatusWord;
            -- The message error bit of an illegal command or a lookup double error may not have reached RT-2 yet
            if msgEr or r.Illegal or r.Ded then
                Sw_v(10) := '1';
            end if;
            -- The skip mark only while the word sequence of the message goes on: not after an idle line since its last
            -- word (an error found by a timer)
            if msgEr then
                v.SetMe := '1';
                if v.IdleSeen(B_v) = '0' then
                    v.Skip(B_v) := '1';
                end if;
            end if;
            if r.State = TxWords_s and err /= RtErrNone_c and err /= RtErrMemory_c and err /= RtErrTransmit_c then
                v.TxAbort := '1';
            end if;
            v.TxVal := '0';
            -- Event record (architecture section 4.4)
            Log_v   := (r.DecDone and r.LogEn = '1') or (err /= RtErrNone_c and logErrors = '1');
            Words_v := r.TxSent;
            if r.Tr = '0' then
                Words_v := r.K;
            end if;
            Info_v             := (others => '0');
            Info_v(3 downto 0) := err;
            Info_v(4)          := r.MsgBus;
            Info_v(5)          := r.Bcst;
            -- Status word sent: presented, and the outputs of its bus driven from the start of the transmission to the
            -- end of the message (Tx_Suppressed is a level, also without Tx_Done)
            Info_v(6)           := r.StatusSent and not txSupp;
            Info_v(8)           := Dw_Buf;
            Info_v(14 downto 9) := std_logic_vector(to_unsigned(Words_v, 6));
            if r.RtRt then
                Info_v(7) := '1';
            end if;
            if (r.DecDone and r.IrqEn = '1') or err /= RtErrNone_c then
                Info_v(15) := '1';
            end if;
            -- A message that is published gets a record also when its publication fails and Cfg_LogErrors is set;
            -- the buffer access writes that record only then (RT-EV-01)
            v.RcCond := '0';
            if not Log_v and v.PbStart = '1' and logErrors = '1' then
                v.RcCond := '1';
            end if;
            if Log_v or v.RcCond = '1' then
                v.RcStart := '1';
                v.RcIrq   := Info_v(15);
                v.RcData  := x"0000" & r.TimeTag(31 downto 16) & r.TimeTag(15 downto 0) & r.Cmd2 & r.MdData & Info_v &
                             Sw_v & r.Cmd;
            end if;
            v.InUse     := '0';
            v.InUsePend := '0';
            v.State     := Idle_s;
            Ended_v     := true;
        end procedure;

        variable New_v  : boolean;
        variable NewB_v : natural range 0 to 1;
    begin
        v           := r;
        v.Now       := r.Now + 1;
        v.TxAbort   := '0';
        v.FsClr     := "00";
        v.CmdValid  := '0';
        v.SetMe     := '0';
        v.SetBcr    := '0';
        v.BitMem    := '0';
        v.BitTx     := '0';
        v.Exec      := '0';
        v.HealthClr := '0';
        v.LkStart   := '0';
        v.DwStart   := '0';
        v.PbStart   := '0';
        v.RcStart   := '0';
        Consumed_v  := "00";
        Ended_v     := false;
        Present_v   := false;
        Sw_v        := StatusWord;
        Info_v      := (others => '0');
        Log_v       := false;

        -- Timers (a reload further down takes precedence)
        if r.WordTimer > 0 then
            v.WordTimer := r.WordTimer - 1;
        end if;
        if (r.State = Lookup_s or r.State = Respond_s) and r.RespCnt > 0 then
            v.RespCnt := r.RespCnt - 1;
        end if;

        -- Effective response time (RT-TM-01) and the cycles from the event of the last word to the presentation
        Resp_v := to_integer(unsigned(Cfg_RespTime));
        if Resp_v < RespMin_c then
            Resp_v := RespMin_c;
        elsif Resp_v > RespMax_c then
            Resp_v := RespMax_c;
        end if;
        Resp_v := Resp_v - RespFix_c;

        -- Words of both buses
        for b in 0 to 1 loop
            Ev_v(b)     := Rx_Valid(b) and not Rx_Own(b);
            Cand_v(b)   := '0';
            DataW_v(b)  := '0';
            Inv_v(b)    := '0';
            ValidC_v(b) := '0';
            if Ev_v(b) = '1' then
                if Rx_Error(3 * b + 2 downto 3 * b) /= RxErrNone_c then
                    Inv_v(b) := '1';
                elsif Rx_Sync(b) = '1' then
                    Cand_v(b) := '1';
                else
                    DataW_v(b) := '1';
                end if;
            end if;
            Word_v := Rx_Data(16 * b + 15 downto 16 * b);
            -- Valid command (RT-CV-01): own address or broadcast, RT enabled, address valid, memory ready; not a
            -- word of the corrupted word sequence on its bus (RT-DV-06)
            if Cand_v(b) = '1' and (cmdAddr(Word_v) = Addr or (cmdAddr(Word_v) = "11111" and Cfg_BcstEn = '1')) and
               Cfg_RtEn = '1' and AddrValid = '1' and Mem_InitDone = '1' and r.Skip(b) = '0' then
                ValidC_v(b) := '1';
            end if;
            -- The skip mark lasts until the line has been idle for 1.0 us (architecture section 5.2)
            if Rx_Active(b) = '1' then
                v.IdleCnt(b) := 0;
            elsif r.IdleCnt(b) < IdleClr_c then
                v.IdleCnt(b) := r.IdleCnt(b) + 1;
            else
                v.Skip(b)     := '0';
                v.IdleSeen(b) := '1';
            end if;
            if Rx_Valid(b) = '1' then
                v.IdleSeen(b) := '0';
            end if;
        end loop;

        B_v    := 1 when r.MsgBus = '1' else 0;
        Word_v := Rx_Data(16 * B_v + 15 downto 16 * B_v);

        -- RT disabled or address invalid during a message (RT-FT-04)
        if r.State /= Idle_s and r.State /= Reset_s and (Cfg_RtEn = '0' or AddrValid = '0') then
            endMessage(RtErrDisabled_c, false, Cfg_LogErrors, Tx_Suppressed);
        end if;

        -- Lookup result (architecture section 6.2)
        -- (a done in the cycle after a new lookup started belongs to the lookup that it superseded)
        if Lk_Done = '1' and r.LkStart = '0' and r.State /= Idle_s and r.State /= Reset_s and not r.DecDone and
           not Ended_v then
            v.DecDone := true;
            v.Ded     := Lk_Ded = '1';
            v.LogEn   := Lk_Ctrl(CtrlLog_c);
            v.IrqEn   := Lk_Ctrl(CtrlIrq_c);
            -- Fixed illegal combinations (RT-IL-02)
            v.Illegal := Lk_Legal = '0' or
                         (r.Bcst = '1' and r.Tr = '1' and (not r.IsMode or r.Mc >= 16)) or
                         (r.IsMode and r.Mc < 16 and r.Tr = '0');
            if v.Illegal or v.Ded then
                v.SetMe := '1';
            end if;
            if v.Ded then
                v.BitMem := '1';
            end if;
            -- Transmit from a subaddress: first data word fetched, the buffer in use known (D9); no transmission:
            -- no buffer in use
            v.InUsePend := '0';
            v.InUse     := '0';
            if r.Tr = '1' and not r.IsMode and not v.Illegal and not v.Ded and not r.Busy and r.Bcst = '0' then
                v.InUse    := '1';
                v.InUseBuf := Lk_Ctrl(CtrlTxBuf_c);
                v.DwStart  := '1';
                v.DwWrite  := '0';
                v.DwK      := 0;
                v.TxReq    := true;
            end if;
        end if;

        -- Receive data word after a double error in the receive status word of the subaddress (its buffers unknown):
        -- nothing is written, the message is not published (RT-FT-01). A done in the cycle after a new lookup started
        -- belongs to the message that the new command superseded
        if Dw_Done = '1' and Dw_Ded = '1' and r.Tr = '0' and not r.Ded and r.State /= Idle_s and r.LkStart = '0' then
            v.Ded    := true;
            v.SetMe  := '1';
            v.BitMem := '1';
        end if;

        -- Publication failed on a double error in the message count: the message is dropped (RT-FT-01); the message
        -- error bit only while no new command has come
        if Pb_Fail = '1' then
            v.BitMem := '1';
            if r.PbMine = '1' then
                v.SetMe := '1';
            end if;
        end if;

        -- Fetched transmit data word
        if Dw_Done = '1' and r.TxReq then
            v.TxReq      := false;
            v.TxBuffered := true;
            v.TxBufData  := Dw_RdData;
            if Dw_Ded = '1' then
                v.TxDed  := true;
                v.BitMem := '1';
            end if;
            -- The last data word has been read: the buffer is no longer in use (D9)
            if r.DwK = r.Words - 1 then
                v.InUse := '0';
            end if;
        end if;

        -- A message ended above is not continued
        if not Ended_v then

            case r.State is

                when Idle_s =>
                    null;

                when Lookup_s =>
                    if v.DecDone then
                        if r.IsMode then
                            if r.Mc >= 16 and r.Tr = '0' then
                                v.State := RxData_s;
                            else
                                v.State := Respond_s;
                            end if;
                        elsif r.Tr = '0' then
                            v.State := RxCmd_s;
                        else
                            v.State := Respond_s;
                        end if;
                    end if;

                -- After a receive command: first data word, or the transmit command of an RT to RT transfer
                when RxCmd_s =>
                    if Inv_v(B_v) = '1' then
                        Consumed_v(B_v) := '1';
                        endMessage(RtErrWord_c, true, Cfg_LogErrors, Tx_Suppressed);
                    elsif DataW_v(B_v) = '1' then
                        Consumed_v(B_v) := '1';
                        if Rx_Contig(B_v) = '1' then
                            v.State := RxData_s;
                        else
                            endMessage(RtErrGap_c, true, Cfg_LogErrors, Tx_Suppressed);
                        end if;
                    elsif Cand_v(B_v) = '1' then
                        if Rx_Contig(B_v) = '0' then
                            -- The BC ended the message: too short; the word is evaluated as a command (RT-DV-02)
                            endMessage(RtErrCountLow_c, true, Cfg_LogErrors, Tx_Suppressed);
                            v.Skip(B_v) := '0';
                        elsif Word_v(10) = '1' and cmdAddr(Word_v) /= Addr and cmdAddr(Word_v) /= "11111" and
                              cmdSa(Word_v) /= 0 and cmdSa(Word_v) /= 31 then
                            Consumed_v(B_v) := '1';
                            v.RtRt          := true;
                            v.RtRtAddr      := cmdAddr(Word_v);
                            v.Cmd2          := Word_v;
                            v.State         := RxStatus_s;
                        elsif ValidC_v(B_v) = '0' then
                            Consumed_v(B_v) := '1';
                            endMessage(RtErrRtRtForm_c, true, Cfg_LogErrors, Tx_Suppressed);
                        end if;
                    elsif r.WordTimer = 0 then
                        endMessage(RtErrCountLow_c, true, Cfg_LogErrors, Tx_Suppressed);
                    end if;

                -- RT to RT: the status word of the transmitting terminal
                when RxStatus_s =>
                    if Cand_v(B_v) = '1' and cmdAddr(Word_v) = r.RtRtAddr then
                        Consumed_v(B_v) := '1';
                        v.TStat         := r.Now;
                        v.WordTimer     := WordTo_c;
                        v.State         := RxData_s;
                    elsif (Cand_v(B_v) = '1' and ValidC_v(B_v) = '0') or DataW_v(B_v) = '1' or Inv_v(B_v) = '1' then
                        Consumed_v(B_v) := '1';
                        endMessage(RtErrRtRtForm_c, true, Cfg_LogErrors, Tx_Suppressed);
                    elsif r.Now - r.TCmd >= RtRtTo_c then
                        endMessage(RtErrRtRtTime_c, true, Cfg_LogErrors, Tx_Suppressed);
                    end if;

                when RxData_s =>
                    if Inv_v(B_v) = '1' then
                        Consumed_v(B_v) := '1';
                        endMessage(RtErrWord_c, true, Cfg_LogErrors, Tx_Suppressed);
                    elsif Cand_v(B_v) = '1' then
                        if Rx_Contig(B_v) = '1' then
                            Consumed_v(B_v) := '1';
                            endMessage(RtErrSyncType_c, true, Cfg_LogErrors, Tx_Suppressed);
                        else
                            endMessage(RtErrCountLow_c, true, Cfg_LogErrors, Tx_Suppressed);
                            v.Skip(B_v) := '0';
                        end if;
                    elsif r.RtRt and r.K = 0 and (r.WordTimer = 0 or r.Now - r.TCmd >= RtRtTo_c) then
                        -- The first data word of an RT to RT transfer did not come (RT-DV-04)
                        endMessage(RtErrRtRtTime_c, true, Cfg_LogErrors, Tx_Suppressed);
                    elsif r.WordTimer = 0 then
                        endMessage(RtErrCountLow_c, true, Cfg_LogErrors, Tx_Suppressed);
                    end if;

                when Respond_s =>
                    null;

                when TxWords_s =>
                    null;

                when Reset_s =>
                    if r.ResetCnt = 0 then
                        v.State := Idle_s;
                    else
                        v.ResetCnt := r.ResetCnt - 1;
                    end if;

                -- coverage off
                when others =>
                    v.State := Idle_s;
                -- coverage on

            end case;

        end if;

        -- Data word of a receive message (from RxCmd_s or RxData_s, also in the cycle of the transition)
        if not Ended_v and (r.State = RxCmd_s or r.State = RxData_s) and DataW_v(B_v) = '1' and
           Rx_Contig(B_v) = '1' then
            Consumed_v(B_v) := '1';
            Valid_v         := true;
            if r.RtRt and r.K = 0 then
                -- RT to RT time-out to the mid-sync crossing of the first data word (RT-DV-04)
                -- (selected by bus, not sliced with B_v: GHDL 6.0 synthesis fails on that slice here)
                Gap_v := unsigned(Rx_Gap(15 downto 0));
                if B_v = 1 then
                    Gap_v := unsigned(Rx_Gap(31 downto 16));
                end if;
                Sum_v := resize(r.TStat - r.TCmd, 17) + resize(Gap_v, 17);
                if Sum_v > RtRtLimit_c then
                    endMessage(RtErrRtRtTime_c, true, Cfg_LogErrors, Tx_Suppressed);
                    Valid_v := false;
                end if;
            end if;
            if Valid_v then
                if r.IsMode then
                    v.MdData := Word_v;
                elsif not r.Illegal and not r.Ded and not r.Busy then
                    v.DwStart := '1';
                    v.DwWrite := '1';
                    v.DwK     := r.K;
                    v.DwData  := Word_v;
                end if;
                if r.K = 0 then
                    v.RxWord0 := Word_v;
                end if;
                v.K         := r.K + 1;
                v.WordTimer := WordTo_c;
                v.State     := RxData_s;
                if r.K + 1 = r.Words then
                    -- Last data word: the response time starts at its event
                    v.State   := Respond_s;
                    v.RespCnt := Resp_v - 1;
                end if;
            end if;
        elsif not Ended_v and r.State = RxData_s and DataW_v(B_v) = '1' then
            Consumed_v(B_v) := '1';
            endMessage(RtErrGap_c, true, Cfg_LogErrors, Tx_Suppressed);
        end if;

        -- Presentation cycle (architecture section 5.4); the decision of the lookup must be complete
        if not Ended_v and r.State = Respond_s and r.RespCnt = 0 and r.DecDone then
            RxFmt_v := r.Tr = '0';
            if RxFmt_v and Rx_Active(B_v) = '1' then
                -- Word count too high (RT-DV-03)
                endMessage(RtErrCountHigh_c, true, Cfg_LogErrors, Tx_Suppressed);
            else
                Present_v := true;
            end if;
        end if;

        if Present_v then
            Err_v := RtErrNone_c;
            if r.Ded then
                Err_v := RtErrMemory_c;
            elsif r.Illegal then
                Err_v := RtErrIllegal_c;
            elsif r.Busy and not r.IsMode then
                Err_v := RtErrBusy_c;
            end if;
            -- Valid broadcast receive message: publication (RT-BF-01), health reset command (RT-SV-05); a receive
            -- message with a status word is published when its status word is complete
            if r.Tr = '0' and not r.IsMode and Err_v = RtErrNone_c and r.Bcst = '1' then
                v.PbStart := '1';
                v.PbSa    := std_logic_vector(to_unsigned(r.Sa, 5));
                v.PbBcst  := r.Bcst;
                v.PbMine  := '1';
                v.PbTr    := '0';
                v.PbBuf   := Dw_Buf;
                v.PbWords := r.Words;
                if r.Sa = 1 and Cfg_HealthEn = '1' then
                    v.HealthClr := '1';
                end if;
            end if;
            -- Mode code release (RT-MC-01), except mode code 8 which follows its status word; mode codes 17, 20 and
            -- 21 are defined with T/R = '0' only and are reserved mode codes with T/R = '1' (RT-MC-14)
            if r.IsMode and not r.Illegal and not r.Ded and (r.Mc /= 8 or r.Bcst = '1') and
               not (r.Tr = '1' and (r.Mc = 17 or r.Mc = 20 or r.Mc = 21)) then
                v.Exec     := '1';
                v.ExecMc   := std_logic_vector(to_unsigned(r.Mc, 5));
                v.ExecData := r.MdData;
                v.ExecBus  := r.MsgBus;
            end if;
            if r.Bcst = '1' then
                -- Broadcast: no transmission (RT-MF-08 to RT-MF-10)
                v.SetBcr := '1';
                if r.IsMode and r.Mc = 8 and not r.Illegal and not r.Ded then
                    endMessage(Err_v, false, Cfg_LogErrors, Tx_Suppressed);
                    v.State    := Reset_s;
                    v.ResetCnt := ResetLen_c;
                else
                    endMessage(Err_v, false, Cfg_LogErrors, Tx_Suppressed);
                end if;
            else
                -- Status word, then the data words of a transmit command or of a transmit mode code
                v.TxLeft := 0;
                if Err_v = RtErrNone_c and r.Tr = '1' then
                    if not r.IsMode then
                        v.TxLeft := r.Words;
                    elsif r.Mc >= 16 then
                        v.TxLeft := 1;
                        if r.Mc = 16 then
                            v.TxBufData := Cfg_Vector;
                        elsif r.Mc = 18 then
                            v.TxBufData := LastCmd;
                        elsif r.Mc = 19 then
                            v.TxBufData := BitWord;
                        else
                            v.TxBufData := x"0000";
                        end if;
                        v.TxBuffered := true;
                        v.MdData     := v.TxBufData;
                    end if;
                end if;
                v.TxVal  := '1';
                v.TxSync := '1';
                v.TxData := StatusWord;
                -- (the message error bit set at the lookup result may not have reached RT-2 yet)
                if r.Illegal or r.Ded then
                    v.TxData(10) := '1';
                end if;
                v.TxLast     := '1' when v.TxLeft = 0 else '0';
                v.StatusSent := '1';
                v.TxSent     := 0;
                v.State      := TxWords_s;
            end if;
        end if;

        -- Transmission: the next word as soon as the encoder took the word before and the data word is fetched
        if r.State = TxWords_s and not Ended_v then
            if r.TxVal = '1' and Tx_Ready = '1' then
                v.TxVal := '0';
                if r.TxSync = '0' then
                    v.TxSent := r.TxSent + 1;
                end if;
            end if;
            if v.TxVal = '0' and r.TxLeft > 0 and v.TxBuffered and not v.TxDed then
                v.TxVal      := '1';
                v.TxSync     := '0';
                v.TxData     := v.TxBufData;
                v.TxLast     := '1' when r.TxLeft = 1 else '0';
                v.TxLeft     := r.TxLeft - 1;
                v.TxBuffered := false;
                -- Fetch the next data word of a subaddress
                if not r.IsMode and r.TxLeft > 1 then
                    v.DwStart := '1';
                    v.DwWrite := '0';
                    v.DwK     := r.Words - r.TxLeft + 1;
                    v.TxReq   := true;
                end if;
            end if;
            if Tx_Done = '1' then
                if Tx_Result = TxResultComplete_c then
                    if not r.IsMode and r.TxLeft = 0 and not r.Busy and not r.Illegal and not r.Ded then
                        -- Status word and message count of a receive message (RT-BF-01) or of a transmit message
                        -- (RT-BF-02), health reset command (RT-SV-05)
                        v.PbStart := '1';
                        v.PbSa    := std_logic_vector(to_unsigned(r.Sa, 5));
                        v.PbBcst  := r.Bcst;
                        v.PbMine  := '1';
                        v.PbTr    := r.Tr;
                        v.PbBuf   := r.InUseBuf;
                        v.PbWords := r.Words;
                        if r.Tr = '0' then
                            v.PbBuf := Dw_Buf;
                            if r.Sa = 1 and Cfg_HealthEn = '1' then
                                v.HealthClr := '1';
                            end if;
                        end if;
                    end if;
                    Err_v := RtErrNone_c;
                    if r.Ded then
                        Err_v := RtErrMemory_c;
                    elsif r.Illegal then
                        Err_v := RtErrIllegal_c;
                    elsif r.Busy and not r.IsMode then
                        Err_v := RtErrBusy_c;
                    end if;
                    endMessage(Err_v, false, Cfg_LogErrors, Tx_Suppressed);
                    if r.IsMode and r.Mc = 8 and not r.Illegal and not r.Ded then
                        -- Reset remote terminal after its status word (RT-MC-08)
                        v.Exec     := '1';
                        v.ExecMc   := "01000";
                        v.ExecBus  := r.MsgBus;
                        v.State    := Reset_s;
                        v.ResetCnt := ResetLen_c;
                    end if;
                elsif r.TxDed then
                    endMessage(RtErrMemory_c, false, Cfg_LogErrors, Tx_Suppressed);
                else
                    v.BitTx := '1';
                    endMessage(RtErrTransmit_c, false, Cfg_LogErrors, Tx_Suppressed);
                end if;
            end if;
        end if;

        -- New valid command: supersedes the message in progress (RT-SU-01); bus A first (RT-SU-03)
        New_v  := false;
        NewB_v := 0;
        if r.State /= Reset_s and v.State /= Reset_s then
            if ValidC_v(0) = '1' and Consumed_v(0) = '0' then
                New_v := true;
            elsif ValidC_v(1) = '1' and Consumed_v(1) = '0' then
                New_v  := true;
                NewB_v := 1;
            end if;
        end if;
        if New_v then
            if r.State /= Idle_s and not Ended_v then
                endMessage(RtErrSuperseded_c, false, Cfg_LogErrors, Tx_Suppressed);
                v.Exec := '0';
            end if;
            Word_v   := Rx_Data(16 * NewB_v + 15 downto 16 * NewB_v);
            v.MsgBus := '1' when NewB_v = 1 else '0';
            v.Cmd    := Word_v;
            v.Tr     := Word_v(10);
            v.Sa     := cmdSa(Word_v);
            v.Mc     := cmdWc(Word_v);
            v.IsMode := cmdSa(Word_v) = 0 or cmdSa(Word_v) = 31;
            -- A mode code has at most one data word
            v.Words := wcWords(cmdWc(Word_v));
            if v.IsMode then
                v.Words := 1;
            end if;
            v.Bcst       := '1' when cmdAddr(Word_v) = "11111" else '0';
            v.DecDone    := false;
            v.Illegal    := false;
            v.Ded        := false;
            v.Busy       := Cfg_Busy = '1';
            v.LogEn      := '0';
            v.IrqEn      := '0';
            v.K          := 0;
            v.RtRt       := false;
            v.Cmd2       := (others => '0');
            v.MdData     := (others => '0');
            v.TCmd       := r.Now;
            v.TimeTag    := Time_Tag;
            v.StatusSent := '0';
            v.TxLeft     := 0;
            v.TxSent     := 0;
            v.TxReq      := false;
            v.TxBuffered := false;
            v.TxDed      := false;
            v.TxVal      := '0';
            v.WordTimer  := WordTo_c;
            -- The response time of a transmit or mode command starts at the command
            v.RespCnt       := Resp_v - 1;
            v.State         := Lookup_s;
            v.FsClr(NewB_v) := '1';
            v.CmdValid      := '1';
            v.KeepStatus    := '1' when v.IsMode and v.Tr = '1' and (v.Mc = 2 or v.Mc = 18) else '0';
            v.KeepLast      := '1' when v.IsMode and v.Tr = '1' and v.Mc = 18 else '0';
            v.LkStart       := '1';
            v.PbMine        := '0';
            -- Transmit command to a subaddress: its buffer is in use from the start of the lookup, which buffer is
            -- pending until the control word has been read (D9)
            v.InUse     := '0';
            v.InUsePend := '0';
            if v.Tr = '1' and not v.IsMode and v.Bcst = '0' and not v.Busy then
                v.InUse     := '1';
                v.InUseSa   := std_logic_vector(to_unsigned(v.Sa, 5));
                v.InUsePend := '1';
            end if;
        end if;

        r_next <= v;
    end process;

    Tx_Valid         <= r.TxVal;
    Tx_Sync          <= r.TxSync;
    Tx_Data          <= r.TxData;
    Tx_Last          <= r.TxLast;
    Tx_Bus           <= r.MsgBus;
    Tx_Abort         <= r.TxAbort;
    Fs_Clr           <= r.FsClr;
    Cmd_Valid        <= r.CmdValid;
    Cmd_Word         <= r.Cmd;
    Cmd_KeepStatus   <= r.KeepStatus;
    Cmd_KeepLast     <= r.KeepLast;
    Msg_SetMe        <= r.SetMe;
    Msg_SetBcr       <= r.SetBcr;
    BitMem           <= r.BitMem;
    BitTx            <= r.BitTx;
    Exec             <= r.Exec;
    Exec_Mc          <= r.ExecMc;
    Exec_Data        <= r.ExecData;
    Exec_Bus         <= r.ExecBus;
    HealthClr        <= r.HealthClr;
    HealthMask       <= r.RxWord0;
    Lk_Start         <= r.LkStart;
    Lk_Tr            <= r.Tr;
    Lk_Sa            <= std_logic_vector(to_unsigned(r.Sa, 5));
    Lk_Wc            <= std_logic_vector(to_unsigned(r.Mc, 5));
    Lk_Bcst          <= r.Bcst;
    Dw_Start         <= r.DwStart;
    Dw_Write         <= r.DwWrite;
    Dw_K             <= std_logic_vector(to_unsigned(r.DwK, 5));
    Dw_Data          <= r.DwData;
    Pb_Start         <= r.PbStart;
    Pb_Tr            <= r.PbTr;
    Pb_Sa            <= r.PbSa;
    Pb_Buf           <= r.PbBuf;
    Pb_Words         <= std_logic_vector(to_unsigned(r.PbWords, 6));
    Pb_Bcst          <= r.PbBcst;
    Rc_Start         <= r.RcStart;
    Rc_Cond          <= r.RcCond;
    Rc_Data          <= r.RcData;
    Rc_Irq           <= r.RcIrq;
    Stat_TxInUse     <= r.InUse;
    Stat_TxInUseSa   <= r.InUseSa;
    Stat_TxInUseBuf  <= r.InUseBuf;
    Stat_TxInUsePend <= r.InUsePend;
    Stat_MsgActive   <= '0' when r.State = Idle_s else '1';

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.State      <= Idle_s;
                r.Now        <= (others => '0');
                r.MsgBus     <= '0';
                r.Cmd        <= (others => '0');
                r.Tr         <= '0';
                r.Sa         <= 0;
                r.Mc         <= 0;
                r.Words      <= 1;
                r.IsMode     <= false;
                r.Bcst       <= '0';
                r.DecDone    <= false;
                r.Illegal    <= false;
                r.Ded        <= false;
                r.Busy       <= false;
                r.LogEn      <= '0';
                r.IrqEn      <= '0';
                r.K          <= 0;
                r.RtRt       <= false;
                r.RtRtAddr   <= (others => '0');
                r.Cmd2       <= (others => '0');
                r.TCmd       <= (others => '0');
                r.TStat      <= (others => '0');
                r.WordTimer  <= 0;
                r.RespCnt    <= 0;
                r.MdData     <= (others => '0');
                r.RxWord0    <= (others => '0');
                r.TimeTag    <= (others => '0');
                r.StatusSent <= '0';
                r.ResetCnt   <= 0;
                r.TxLeft     <= 0;
                r.TxSent     <= 0;
                r.TxReq      <= false;
                r.TxBuffered <= false;
                r.TxBufData  <= (others => '0');
                r.TxDed      <= false;
                r.Skip       <= "00";
                r.IdleCnt    <= (others => 0);
                r.IdleSeen   <= "00";
                r.ExecBus    <= '0';
                r.PbSa       <= (others => '0');
                r.PbBcst     <= '0';
                r.PbMine     <= '0';
                r.RcCond     <= '0';
                r.InUsePend  <= '0';
                r.TxVal      <= '0';
                r.TxSync     <= '0';
                r.TxData     <= (others => '0');
                r.TxLast     <= '0';
                r.TxAbort    <= '0';
                r.FsClr      <= "00";
                r.CmdValid   <= '0';
                r.KeepStatus <= '0';
                r.KeepLast   <= '0';
                r.SetMe      <= '0';
                r.SetBcr     <= '0';
                r.BitMem     <= '0';
                r.BitTx      <= '0';
                r.Exec       <= '0';
                r.ExecMc     <= (others => '0');
                r.ExecData   <= (others => '0');
                r.HealthClr  <= '0';
                r.LkStart    <= '0';
                r.DwStart    <= '0';
                r.DwWrite    <= '0';
                r.DwK        <= 0;
                r.DwData     <= (others => '0');
                r.PbStart    <= '0';
                r.PbTr       <= '0';
                r.PbBuf      <= '0';
                r.PbWords    <= 1;
                r.RcStart    <= '0';
                r.RcData     <= (others => '0');
                r.RcIrq      <= '0';
                r.InUse      <= '0';
                r.InUseSa    <= (others => '0');
                r.InUseBuf   <= '0';
            end if;
        end if;
    end process;

end architecture;
