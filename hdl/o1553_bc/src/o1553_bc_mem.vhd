---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Memory jobs of the bus controller (BC-2): the only user of the memory port of the BC. Jobs in the
-- priority data word, fetch of a slot, latch walk, results (status table, descriptor words, event
-- record). One request register; the reads in flight carry tags in request order.
--
-- Documentation: hdl/o1553_bc/docs/architecture.md (section 8)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_rt_pkg.RecordWords_c;
    use work.o1553_rt_pkg.logAddr;
    use work.o1553_bc_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_bc_mem is
    port (
        Clk             : in    std_logic;
        Rst             : in    std_logic;
        Active          : in    std_logic;
        -- Memory port
        Mem_Req_Valid   : out   std_logic;
        Mem_Req_Ready   : in    std_logic;
        Mem_Req_Addr    : out   std_logic_vector(12 downto 0);
        Mem_Req_Write   : out   std_logic;
        Mem_Req_WrData  : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Valid   : in    std_logic;
        Mem_Rsp_Data    : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Ded     : in    std_logic;
        -- Configuration
        Cfg_FrameTable  : in    std_logic_vector(12 downto 0);
        Cfg_StatusTable : in    std_logic_vector(7 downto 0);
        -- Latch walk of the next frame; its list for the sequencer
        Wk_Start        : in    std_logic;
        Wk_Idx          : in    std_logic_vector(7 downto 0);
        Wk_Done         : out   std_logic;
        Wk_ListEnd      : out   std_logic;
        List_Addr       : out   std_logic_vector(12 downto 0);
        List_Valid      : out   std_logic;
        -- Fetch of slot Ft_Slot of the list at Ft_List
        Ft_Start        : in    std_logic;
        Ft_List         : in    std_logic_vector(12 downto 0);
        Ft_Slot         : in    std_logic_vector(7 downto 0);
        Ft_Done         : out   std_logic;
        Ft_SlotDed      : out   std_logic;
        Ft_Ded          : out   std_logic;
        Ft_CountDed     : out   std_logic;
        Ft_SlotW0       : out   std_logic_vector(15 downto 0);
        Ft_SlotW1       : out   std_logic_vector(15 downto 0);
        Ft_Ctrl         : out   std_logic_vector(15 downto 0);
        Ft_Cw1          : out   std_logic_vector(15 downto 0);
        Ft_Cw2          : out   std_logic_vector(15 downto 0);
        Ft_Buf          : out   std_logic_vector(15 downto 0);
        Ft_Result       : out   std_logic_vector(15 downto 0);
        Ft_Count        : out   std_logic_vector(15 downto 0);
        Ft_Latch        : out   std_logic_vector(15 downto 0);
        Ft_DoneCnt      : out   std_logic_vector(15 downto 0);
        Ft_Table        : out   std_logic_vector(15 downto 0);
        Ft_Word0        : out   std_logic_vector(15 downto 0);
        -- Data word access
        Dw_Start        : in    std_logic;
        Dw_Write        : in    std_logic;
        Dw_Addr         : in    std_logic_vector(12 downto 0);
        Dw_Data         : in    std_logic_vector(15 downto 0);
        Dw_Busy         : out   std_logic;
        Dw_Done         : out   std_logic;
        Dw_RdData       : out   std_logic_vector(15 downto 0);
        Dw_Ded          : out   std_logic;
        -- Results of a message
        Rs_Start        : in    std_logic;
        Rs_Desc         : in    std_logic_vector(8 downto 0);
        Rs_Result       : in    std_logic_vector(15 downto 0);
        Rs_Status1      : in    std_logic_vector(15 downto 0);
        Rs_Status2      : in    std_logic_vector(15 downto 0);
        Rs_CountWr      : in    std_logic;
        Rs_Count        : in    std_logic_vector(15 downto 0);
        Rs_Frame        : in    std_logic_vector(15 downto 0);
        Rs_DoneWr       : in    std_logic;
        Rs_DoneCnt      : in    std_logic_vector(3 downto 0);
        Rs_TableWr      : in    std_logic;
        Rs_TableRt      : in    std_logic_vector(4 downto 0);
        Rs_TableData    : in    std_logic_vector(15 downto 0);
        Rs_Table2Wr     : in    std_logic;
        Rs_Table2Rt     : in    std_logic_vector(4 downto 0);
        Rs_Table2Data   : in    std_logic_vector(15 downto 0);
        Rs_Record       : in    std_logic;
        Rs_RecData      : in    std_logic_vector(16 * RecordWords_c - 1 downto 0);
        Rs_Irq          : in    std_logic;
        Rs_Busy         : out   std_logic;
        Log_WrIdx       : in    std_logic_vector(7 downto 0);
        Log_Push        : out   std_logic;
        Log_Irq         : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_bc_mem is

    -- Destination of a read response
    type Tag_t is (
        TagStale, TagData, TagFtSlot0, TagFtSlot1, TagFtDesc, TagFtTable, TagFtWord0, TagWkEntry, TagWkSlot,
        TagWkCtrl
    );

    constant Tags_c : positive := 16;

    type TagArr_t is array (0 to Tags_c - 1) of Tag_t;

    -- Descriptor words read by a fetch, in request order (architecture section 8.1)
    type DescWords_t is array (0 to 7) of natural range 0 to 15;

    constant FtWords_c : DescWords_t := (DescCtrl_c, DescCw1_c, DescCw2_c, DescBuf_c, DescResult_c, DescCount_c,
                                         DescLatch_c, DescDone_c);

    type WordArr_t is array (0 to 7) of std_logic_vector(15 downto 0);

    -- Latch walk: descriptor indices read from the list, latch words to write
    constant WkQ_c : positive := 8;

    type IdxArr_t is array (0 to WkQ_c - 1) of unsigned(8 downto 0);

    type WkAddrArr_t is array (0 to 1) of unsigned(12 downto 0);

    type WkDataArr_t is array (0 to 1) of std_logic_vector(15 downto 0);

    -- Fetch: slot words, the descriptor, the status table entry and data word 0, the responses
    type Fetch_t is (FtIdle_s, FtSlot_s, FtDesc_s, FtExtra_s, FtWait_s);

    -- Results: status table, descriptor words, record words, push
    type Result_t is (RsIdle_s, RsTable_s, RsDesc_s, RsRecord_s, RsPush_s);

    type TwoProcess_r is record
        -- Request register
        ReqValid  : std_logic;
        ReqAddr   : unsigned(12 downto 0);
        ReqWrite  : std_logic;
        ReqData   : std_logic_vector(15 downto 0);
        Tags      : TagArr_t;
        TagCnt    : natural range 0 to Tags_c;
        -- Data job
        DwPend    : std_logic;
        DwWrite   : std_logic;
        DwAddr    : unsigned(12 downto 0);
        DwData    : std_logic_vector(15 downto 0);
        DwWait    : std_logic;
        DwDone    : std_logic;
        DwRdData  : std_logic_vector(15 downto 0);
        DwDed     : std_logic;
        -- Fetch job
        Ft        : Fetch_t;
        FtList    : unsigned(12 downto 0);
        FtSlot    : unsigned(7 downto 0);
        FtIssued  : natural range 0 to 8;
        FtRsp     : natural range 0 to 12;
        FtNeed    : natural range 0 to 12;
        FtDescRx  : natural range 0 to 8;
        FtW       : WordArr_t;
        FtSlotW0  : std_logic_vector(15 downto 0);
        FtSlotW1  : std_logic_vector(15 downto 0);
        FtTable   : std_logic_vector(15 downto 0);
        FtWord0   : std_logic_vector(15 downto 0);
        FtSlotDed : std_logic;
        FtDed     : std_logic;
        FtCntDed  : std_logic;
        FtDone    : std_logic;
        FtNeedTab : std_logic;
        FtNeedW0  : std_logic;
        -- Latch walk
        WkAct     : std_logic;
        WkEntry   : std_logic;                     -- frame table entry still to read
        WkEntAddr : unsigned(12 downto 0);
        WkList    : unsigned(12 downto 0);
        WkNext    : natural range 0 to MaxSlots_c; -- next slot to read
        WkRspNo   : natural range 0 to MaxSlots_c; -- slot responses so far
        WkAhead   : natural range 0 to WkQ_c;      -- slot reads in flight
        WkStop    : std_logic;                     -- the last slot, a double error or slot 256 has been read
        WkIdxQ    : IdxArr_t;                      -- descriptor indices whose control word is still to latch
        WkIdxCnt  : natural range 0 to WkQ_c;
        WkCtrlOut : natural range 0 to 2;          -- control reads in flight, of the first entries of WkIdxQ
        WkWrCnt   : natural range 0 to 2;          -- latch words to write
        WkWrAddr  : WkAddrArr_t;
        WkWrData  : WkDataArr_t;
        WkDone    : std_logic;
        WkListEnd : std_logic;
        ListAddr  : std_logic_vector(12 downto 0);
        ListValid : std_logic;
        -- Results job
        Rs        : Result_t;
        RsDesc    : unsigned(12 downto 0);
        RsWord    : natural range 0 to 7;
        RsResult  : std_logic_vector(15 downto 0);
        RsStatus1 : std_logic_vector(15 downto 0);
        RsStatus2 : std_logic_vector(15 downto 0);
        RsCountWr : std_logic;
        RsCount   : std_logic_vector(15 downto 0);
        RsFrame   : std_logic_vector(15 downto 0);
        RsDoneWr  : std_logic;
        RsDoneCnt : std_logic_vector(3 downto 0);
        RsTableWr : std_logic;
        RsTabAddr : unsigned(12 downto 0);
        RsTabData : std_logic_vector(15 downto 0);
        RsTab2Wr  : std_logic;
        RsTab2Adr : unsigned(12 downto 0);
        RsTab2Dat : std_logic_vector(15 downto 0);
        RsRecord  : std_logic;
        RsRecData : std_logic_vector(16 * RecordWords_c - 1 downto 0);
        RsIrq     : std_logic;
        Push      : std_logic;
        PushIrq   : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;

begin

    p_comb : process (all) is
        variable v       : TwoProcess_r;
        variable Free_v  : boolean;
        variable Tag_v   : Tag_t;
        variable Fmt_v   : BcFormat_t;
        variable Sel_v   : natural range 0 to 1;
        variable Idx_v   : unsigned(8 downto 0);
        variable Latch_v : std_logic_vector(15 downto 0);

        -- Next access into the request register; for a read the tag is queued
        procedure issue (
            addr  : unsigned(12 downto 0);
            write : std_logic;
            data  : std_logic_vector(15 downto 0);
            tag   : Tag_t) is
        begin
            v.ReqValid := '1';
            v.ReqAddr  := addr;
            v.ReqWrite := write;
            v.ReqData  := data;
            if write = '0' then
                v.Tags(v.TagCnt) := tag;
                v.TagCnt         := v.TagCnt + 1;
            end if;
            Free_v := false;
        end procedure;

        -- Address of a descriptor word
        function descWord (
            idx  : unsigned(8 downto 0);
            word : natural) return unsigned is
        begin
            return idx & to_unsigned(word, 4);
        end function;

    -- Comment for the style checker: subprograms above, statements below
    begin
        v           := r;
        v.DwDone    := '0';
        v.FtDone    := '0';
        v.WkDone    := '0';
        v.WkListEnd := '0';
        v.Push      := '0';

        -- Accepted request; a data write is done when the memory has taken it
        if r.ReqValid = '1' and Mem_Req_Ready = '1' then
            v.ReqValid := '0';
            if r.ReqWrite = '1' and r.DwWait = '1' and r.DwWrite = '1' then
                v.DwWait := '0';
                v.DwDone := '1';
            end if;
        end if;
        Free_v := v.ReqValid = '0' and v.TagCnt < Tags_c - 1 and Active = '1';

        -- Read response, routed by the oldest tag
        if Mem_Rsp_Valid = '1' and r.TagCnt > 0 then
            Tag_v := r.Tags(0);

            for i in 0 to Tags_c - 2 loop
                v.Tags(i) := r.Tags(i + 1);
            end loop;

            v.Tags(Tags_c - 1) := TagStale;
            v.TagCnt           := v.TagCnt - 1;

            case Tag_v is

                when TagData =>
                    v.DwRdData := Mem_Rsp_Data;
                    v.DwDed    := Mem_Rsp_Ded;
                    v.DwWait   := '0';
                    v.DwDone   := '1';

                when TagFtSlot0 =>
                    v.FtSlotW0  := Mem_Rsp_Data;
                    v.FtSlotDed := r.FtSlotDed or Mem_Rsp_Ded;
                    v.FtDed     := r.FtDed or Mem_Rsp_Ded;
                    v.FtRsp     := r.FtRsp + 1;

                when TagFtSlot1 =>
                    v.FtSlotW1  := Mem_Rsp_Data;
                    v.FtSlotDed := r.FtSlotDed or Mem_Rsp_Ded;
                    v.FtDed     := r.FtDed or Mem_Rsp_Ded;
                    v.FtRsp     := r.FtRsp + 1;

                when TagFtDesc =>
                    -- A double error in the message count only prevents the publication (BC-DX-02)
                    v.FtW(r.FtDescRx) := Mem_Rsp_Data;
                    v.FtDescRx        := r.FtDescRx + 1;
                    v.FtRsp           := r.FtRsp + 1;
                    if FtWords_c(r.FtDescRx) = DescCount_c then
                        v.FtCntDed := Mem_Rsp_Ded;
                    else
                        v.FtDed := r.FtDed or Mem_Rsp_Ded;
                    end if;

                when TagFtTable =>
                    v.FtTable := Mem_Rsp_Data;
                    v.FtDed   := r.FtDed or Mem_Rsp_Ded;
                    v.FtRsp   := r.FtRsp + 1;

                when TagFtWord0 =>
                    v.FtWord0 := Mem_Rsp_Data;
                    v.FtDed   := r.FtDed or Mem_Rsp_Ded;
                    v.FtRsp   := r.FtRsp + 1;

                when TagWkEntry =>
                    -- Frame table entry: the list of the next frame, or a frame without messages (BC-PR-01, BC-FT-01)
                    if Mem_Rsp_Ded = '1' or Mem_Rsp_Data(15) = '0' then
                        v.WkStop := '1';
                    else
                        v.ListValid := '1';
                        v.ListAddr  := Mem_Rsp_Data(12 downto 0);
                        v.WkList    := unsigned(Mem_Rsp_Data(12 downto 0));
                    end if;

                when TagWkSlot =>
                    v.WkAhead := r.WkAhead - 1;
                    if r.WkStop = '0' then
                        v.WkRspNo := r.WkRspNo + 1;
                        if Mem_Rsp_Ded = '1' then
                            -- The fetch of this slot finds the error again; the walk ends here
                            v.WkStop := '1';
                        else
                            v.WkIdxQ(r.WkIdxCnt) := unsigned(Mem_Rsp_Data(8 downto 0));
                            v.WkIdxCnt           := r.WkIdxCnt + 1;
                            if Mem_Rsp_Data(15) = '1' then
                                v.WkStop := '1';
                            elsif r.WkRspNo = MaxSlots_c - 1 then
                                -- Slot 256 without the last flag: the list ends with it (BC-PR-02)
                                v.WkStop    := '1';
                                v.WkListEnd := '1';
                            end if;
                        end if;
                    end if;

                when TagWkCtrl =>
                    -- Latch word: selected transmit buffer and request count, or the double error (section 8.2)
                    Idx_v := r.WkIdxQ(0);

                    for i in 0 to WkQ_c - 2 loop
                        v.WkIdxQ(i) := v.WkIdxQ(i + 1);
                    end loop;

                    v.WkIdxCnt  := v.WkIdxCnt - 1;
                    v.WkCtrlOut := r.WkCtrlOut - 1;
                    Latch_v     := (others => '0');
                    if Mem_Rsp_Ded = '1' then
                        Latch_v(5) := '1';
                    else
                        Latch_v(4 downto 1) := Mem_Rsp_Data(11 downto 8);
                        Latch_v(0)          := Mem_Rsp_Data(CtrlTxBuf_c);
                    end if;
                    -- At most one latch word is waiting while a control read is in flight
                    v.WkWrAddr(r.WkWrCnt) := descWord(Idx_v, DescLatch_c);
                    v.WkWrData(r.WkWrCnt) := Latch_v;
                    v.WkWrCnt             := r.WkWrCnt + 1;

                when TagStale =>
                    null;

            end case;

        end if;

        -- New jobs
        if Dw_Start = '1' then
            v.DwPend  := '1';
            v.DwWrite := Dw_Write;
            v.DwAddr  := unsigned(Dw_Addr);
            v.DwData  := Dw_Data;
        end if;
        if Ft_Start = '1' then
            v.Ft        := FtSlot_s;
            v.FtList    := unsigned(Ft_List);
            v.FtSlot    := unsigned(Ft_Slot);
            v.FtIssued  := 0;
            v.FtRsp     := 0;
            v.FtNeed    := 10;
            v.FtDescRx  := 0;
            v.FtSlotDed := '0';
            v.FtDed     := '0';
            v.FtCntDed  := '0';
            v.FtNeedTab := '0';
            v.FtNeedW0  := '0';
            v.FtTable   := (others => '0');
            v.FtWord0   := (others => '0');
        end if;
        if Wk_Start = '1' then

            -- A new walk replaces one in progress: its reads in flight are dropped
            for i in 0 to Tags_c - 1 loop
                if v.Tags(i) = TagWkEntry or v.Tags(i) = TagWkSlot or v.Tags(i) = TagWkCtrl then
                    v.Tags(i) := TagStale;
                end if;
            end loop;

            v.WkAct     := '1';
            v.WkEntry   := '1';
            v.WkEntAddr := unsigned(Cfg_FrameTable) + unsigned(Wk_Idx);
            v.WkAhead   := 0;
            v.WkStop    := '0';
            v.WkNext    := 0;
            v.WkRspNo   := 0;
            v.WkIdxCnt  := 0;
            v.WkCtrlOut := 0;
            v.WkWrCnt   := 0;
            v.ListValid := '0';
        end if;
        if Rs_Start = '1' then
            v.Rs        := RsTable_s;
            v.RsDesc    := unsigned(Rs_Desc) & "0000";
            v.RsWord    := 0;
            v.RsResult  := Rs_Result;
            v.RsStatus1 := Rs_Status1;
            v.RsStatus2 := Rs_Status2;
            v.RsCountWr := Rs_CountWr;
            v.RsCount   := Rs_Count;
            v.RsFrame   := Rs_Frame;
            v.RsDoneWr  := Rs_DoneWr;
            v.RsDoneCnt := Rs_DoneCnt;
            v.RsTableWr := Rs_TableWr;
            v.RsTabAddr := unsigned(Cfg_StatusTable) & unsigned(Rs_TableRt);
            v.RsTabData := Rs_TableData;
            v.RsTab2Wr  := Rs_Table2Wr;
            v.RsTab2Adr := unsigned(Cfg_StatusTable) & unsigned(Rs_Table2Rt);
            v.RsTab2Dat := Rs_Table2Data;
            v.RsRecord  := Rs_Record;
            v.RsRecData := Rs_RecData;
            v.RsIrq     := Rs_Irq;
        end if;

        -- Requests in priority: data word, fetch, latch walk, results
        if Free_v and r.DwPend = '1' then
            v.DwPend := '0';
            v.DwWait := '1';
            if r.DwWrite = '1' then
                issue(r.DwAddr, '1', r.DwData, TagStale);
            else
                issue(r.DwAddr, '0', x"0000", TagData);
            end if;
        end if;

        -- Fetch: waits for the results of the message before (the status table, section 4.5)
        case r.Ft is

            when FtIdle_s =>
                -- A new job starts above
                null;

            when FtSlot_s =>
                if Free_v and r.Rs = RsIdle_s then
                    if r.FtIssued = 0 then
                        issue(r.FtList + shift_left(resize(r.FtSlot, 13), 1), '0', x"0000", TagFtSlot0);
                        v.FtIssued := 1;
                    else
                        issue(r.FtList + shift_left(resize(r.FtSlot, 13), 1) + 1, '0', x"0000", TagFtSlot1);
                        v.FtIssued := 0;
                        v.Ft       := FtDesc_s;
                    end if;
                end if;

            when FtDesc_s =>
                -- Descriptor words once word 0 of the slot is known
                if Free_v and v.FtRsp >= 1 then
                    Idx_v := unsigned(v.FtSlotW0(8 downto 0));
                    issue(descWord(Idx_v, FtWords_c(r.FtIssued)), '0', x"0000", TagFtDesc);
                    if r.FtIssued = 7 then
                        v.Ft := FtExtra_s;
                    else
                        v.FtIssued := r.FtIssued + 1;
                    end if;
                end if;

            when FtExtra_s =>
                -- Status table entry for the service request condition, data word 0 of a time message
                if v.FtRsp = 10 then
                    v.FtNeedTab := r.FtW(0)(CtrlSrCond_c);
                    v.FtNeedW0  := toSl(isTimeMessage(r.FtW(1), r.FtW(0)(CtrlRtRt_c)));
                    v.FtNeed    := 10;
                    if v.FtNeedTab = '1' then
                        v.FtNeed := v.FtNeed + 1;
                    end if;
                    if v.FtNeedW0 = '1' then
                        v.FtNeed := v.FtNeed + 1;
                    end if;
                    v.Ft := FtWait_s;
                end if;

            when FtWait_s =>
                if Free_v and r.FtNeedTab = '1' then
                    issue(unsigned(Cfg_StatusTable) & unsigned(r.FtW(1)(15 downto 11)), '0', x"0000", TagFtTable);
                    v.FtNeedTab := '0';
                elsif Free_v and r.FtNeedW0 = '1' then
                    Fmt_v      := bcFormat(r.FtW(1), r.FtW(2), r.FtW(0)(CtrlRtRt_c));
                    Sel_v      := 1 when r.FtW(6)(0) = '1' else 0;
                    issue(unsigned(r.FtW(3)(12 downto 0)) + to_unsigned(Sel_v * Fmt_v.BufWords, 13), '0', x"0000",
                          TagFtWord0);
                    v.FtNeedW0 := '0';
                end if;
                if r.FtNeedTab = '0' and r.FtNeedW0 = '0' and v.FtRsp = r.FtNeed then
                    v.FtDone := '1';
                    v.Ft     := FtIdle_s;
                end if;

            -- coverage off
            when others =>
                v.Ft := FtIdle_s;
            -- coverage on

        end case;

        -- Latch walk (section 8.2): frame table entry, latch writes, control reads, slot reads ahead. Two control
        -- reads and latch words together are in progress at most, so that the write queue never overflows. In the
        -- cycle of a new walk nothing of the walk before is issued: its queues were reset above, and a read issued
        -- now would escape the dropping of its tags
        if r.WkAct = '1' and Wk_Start = '0' then
            if Free_v and r.WkEntry = '1' then
                issue(r.WkEntAddr, '0', x"0000", TagWkEntry);
                v.WkEntry := '0';
                v.WkAhead := 1;
            elsif Free_v and r.WkWrCnt > 0 then
                issue(r.WkWrAddr(0), '1', r.WkWrData(0), TagStale);
                -- A latch word queued by a response in this cycle moves to the head
                v.WkWrAddr(0) := v.WkWrAddr(1);
                v.WkWrData(0) := v.WkWrData(1);
                v.WkWrCnt     := v.WkWrCnt - 1;
            elsif Free_v and r.WkCtrlOut < r.WkIdxCnt and r.WkCtrlOut + r.WkWrCnt < 2 then
                issue(descWord(r.WkIdxQ(r.WkCtrlOut), DescCtrl_c), '0', x"0000", TagWkCtrl);
                v.WkCtrlOut := v.WkCtrlOut + 1;
            elsif Free_v and r.WkStop = '0' and r.ListValid = '1' and r.WkNext < MaxSlots_c and
                  r.WkIdxCnt + r.WkAhead < WkQ_c then
                issue(r.WkList + shift_left(to_unsigned(r.WkNext, 13), 1), '0', x"0000", TagWkSlot);
                v.WkAhead := v.WkAhead + 1;
                v.WkNext  := r.WkNext + 1;
            end if;
            -- The entry read counts as one read ahead until it returns
            if Mem_Rsp_Valid = '1' and r.TagCnt > 0 and r.Tags(0) = TagWkEntry then
                v.WkAhead := v.WkAhead - 1;
            end if;
            -- Done: nothing left to read or to write, and the last write has been taken
            if r.WkEntry = '0' and v.WkStop = '1' and v.WkAhead = 0 and v.WkIdxCnt = 0 and v.WkWrCnt = 0 and
               r.WkWrCnt = 0 and v.ReqValid = '0' then
                v.WkAct  := '0';
                v.WkDone := '1';
            end if;
        end if;

        -- Results (BC-DX-02, BC-DX-03): status table, words 9, 10, 8, 11, 12, 14, then the record
        case r.Rs is

            when RsIdle_s =>
                -- A new job starts above
                null;

            when RsTable_s =>
                -- Status table entries of the terminals that answered (BC-PR-05)
                if Free_v then
                    if r.RsWord = 0 then
                        if r.RsTableWr = '1' then
                            issue(r.RsTabAddr, '1', r.RsTabData, TagStale);
                        end if;
                        v.RsWord := 1;
                    else
                        if r.RsTab2Wr = '1' then
                            issue(r.RsTab2Adr, '1', r.RsTab2Dat, TagStale);
                        end if;
                        v.Rs     := RsDesc_s;
                        v.RsWord := 0;
                    end if;
                end if;

            when RsDesc_s =>
                if Free_v then

                    case r.RsWord is

                        when 0 =>
                            issue(r.RsDesc + DescStatus1_c, '1', r.RsStatus1, TagStale);

                        when 1 =>
                            issue(r.RsDesc + DescStatus2_c, '1', r.RsStatus2, TagStale);

                        when 2 =>
                            issue(r.RsDesc + DescResult_c, '1', r.RsResult, TagStale);

                        when 3 =>
                            if r.RsCountWr = '1' then
                                issue(r.RsDesc + DescCount_c, '1', r.RsCount, TagStale);
                            end if;

                        when 4 =>
                            issue(r.RsDesc + DescFrame_c, '1', r.RsFrame, TagStale);

                        when others =>
                            if r.RsDoneWr = '1' then
                                issue(r.RsDesc + DescDone_c, '1', x"000" & r.RsDoneCnt, TagStale);
                            end if;

                    end case;

                    if r.RsWord = 5 then
                        v.RsWord := 0;
                        v.Rs     := RsRecord_s when r.RsRecord = '1' else RsIdle_s;
                    else
                        v.RsWord := r.RsWord + 1;
                    end if;
                end if;

            when RsRecord_s =>
                if Free_v then
                    issue(logAddr(Log_WrIdx, r.RsWord), '1', r.RsRecData(16 * r.RsWord + 15 downto 16 * r.RsWord),
                          TagStale);
                    if r.RsWord = RecordWords_c - 1 then
                        v.Rs := RsPush_s;
                    else
                        v.RsWord := r.RsWord + 1;
                    end if;
                end if;

            when RsPush_s =>
                -- The last record word has been taken by the memory
                if v.ReqValid = '0' then
                    v.Push    := '1';
                    v.PushIrq := r.RsIrq;
                    v.Rs      := RsIdle_s;
                end if;

            -- coverage off
            when others =>
                v.Rs := RsIdle_s;
            -- coverage on

        end case;

        -- Inactive: all jobs end and issue nothing (Free_v is false); reads in flight are dropped when they return; a
        -- request not yet taken is withdrawn, the arbiter of the memory grants per cycle (BC-RO-02)
        if Active = '0' then
            -- A read not yet taken by the memory is withdrawn and never returns: it leaves the count of the reads in
            -- flight (it is the newest tag; nothing is issued while inactive)
            if r.ReqValid = '1' and r.ReqWrite = '0' then
                v.TagCnt := v.TagCnt - 1;
            end if;

            for i in 0 to Tags_c - 1 loop
                v.Tags(i) := TagStale;
            end loop;

            v.ReqValid := '0';
            v.DwPend   := '0';
            v.DwWait   := '0';
            v.Ft       := FtIdle_s;
            v.WkAct    := '0';
            v.WkEntry  := '0';
            v.WkWrCnt  := 0;
            v.Rs       := RsIdle_s;
        end if;

        r_next <= v;
    end process;

    -- Outputs
    Mem_Req_Valid  <= r.ReqValid and Active;
    Mem_Req_Addr   <= std_logic_vector(r.ReqAddr);
    Mem_Req_Write  <= r.ReqWrite;
    Mem_Req_WrData <= r.ReqData;
    Wk_Done        <= r.WkDone;
    Wk_ListEnd     <= r.WkListEnd;
    List_Addr      <= r.ListAddr;
    List_Valid     <= r.ListValid;
    Ft_Done        <= r.FtDone;
    Ft_SlotDed     <= r.FtSlotDed;
    Ft_Ded         <= r.FtDed;
    Ft_CountDed    <= r.FtCntDed;
    Ft_SlotW0      <= r.FtSlotW0;
    Ft_SlotW1      <= r.FtSlotW1;
    Ft_Ctrl        <= r.FtW(0);
    Ft_Cw1         <= r.FtW(1);
    Ft_Cw2         <= r.FtW(2);
    Ft_Buf         <= r.FtW(3);
    Ft_Result      <= r.FtW(4);
    Ft_Count       <= r.FtW(5);
    Ft_Latch       <= r.FtW(6);
    Ft_DoneCnt     <= r.FtW(7);
    Ft_Table       <= r.FtTable;
    Ft_Word0       <= r.FtWord0;
    Dw_Busy        <= r.DwPend or r.DwWait;
    Dw_Done        <= r.DwDone;
    Dw_RdData      <= r.DwRdData;
    Dw_Ded         <= r.DwDed;
    Rs_Busy        <= '0' when r.Rs = RsIdle_s else '1';
    Log_Push       <= r.Push;
    Log_Irq        <= r.PushIrq;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.ReqValid  <= '0';
                r.ReqAddr   <= (others => '0');
                r.ReqWrite  <= '0';
                r.ReqData   <= (others => '0');
                r.Tags      <= (others => TagStale);
                r.TagCnt    <= 0;
                r.DwPend    <= '0';
                r.DwWrite   <= '0';
                r.DwAddr    <= (others => '0');
                r.DwData    <= (others => '0');
                r.DwWait    <= '0';
                r.DwDone    <= '0';
                r.DwRdData  <= (others => '0');
                r.DwDed     <= '0';
                r.Ft        <= FtIdle_s;
                r.FtList    <= (others => '0');
                r.FtSlot    <= (others => '0');
                r.FtIssued  <= 0;
                r.FtRsp     <= 0;
                r.FtNeed    <= 0;
                r.FtDescRx  <= 0;
                r.FtW       <= (others => (others => '0'));
                r.FtSlotW0  <= (others => '0');
                r.FtSlotW1  <= (others => '0');
                r.FtTable   <= (others => '0');
                r.FtWord0   <= (others => '0');
                r.FtSlotDed <= '0';
                r.FtDed     <= '0';
                r.FtCntDed  <= '0';
                r.FtDone    <= '0';
                r.FtNeedTab <= '0';
                r.FtNeedW0  <= '0';
                r.WkAct     <= '0';
                r.WkEntry   <= '0';
                r.WkEntAddr <= (others => '0');
                r.WkList    <= (others => '0');
                r.WkNext    <= 0;
                r.WkRspNo   <= 0;
                r.WkAhead   <= 0;
                r.WkStop    <= '0';
                r.WkIdxQ    <= (others => (others => '0'));
                r.WkIdxCnt  <= 0;
                r.WkCtrlOut <= 0;
                r.WkWrCnt   <= 0;
                r.WkWrAddr  <= (others => (others => '0'));
                r.WkWrData  <= (others => (others => '0'));
                r.WkDone    <= '0';
                r.WkListEnd <= '0';
                r.ListAddr  <= (others => '0');
                r.ListValid <= '0';
                r.Rs        <= RsIdle_s;
                r.RsDesc    <= (others => '0');
                r.RsWord    <= 0;
                r.RsResult  <= (others => '0');
                r.RsStatus1 <= (others => '0');
                r.RsStatus2 <= (others => '0');
                r.RsCountWr <= '0';
                r.RsCount   <= (others => '0');
                r.RsFrame   <= (others => '0');
                r.RsDoneWr  <= '0';
                r.RsDoneCnt <= (others => '0');
                r.RsTableWr <= '0';
                r.RsTabAddr <= (others => '0');
                r.RsTabData <= (others => '0');
                r.RsTab2Wr  <= '0';
                r.RsTab2Adr <= (others => '0');
                r.RsTab2Dat <= (others => '0');
                r.RsRecord  <= '0';
                r.RsRecData <= (others => '0');
                r.RsIrq     <= '0';
                r.Push      <= '0';
                r.PushIrq   <= '0';
            end if;
        end if;
    end process;

end architecture;
