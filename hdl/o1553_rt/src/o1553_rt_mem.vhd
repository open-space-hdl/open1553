---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Buffer access of the Open1553 remote terminal (RT-4): owns the memory port and serves the jobs of the
-- sequencer: the lookup of a command (illegal command table and control word), the data words of a
-- message (receive into the buffer that is not published, transmit from the selected buffer or a
-- substituted source), the publication of a message and the event records (MIL-STD-1553B 30.7, D9, D10).
--
-- Documentation: hdl/o1553_rt/docs/architecture.md (sections 4 and 6)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_rt_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_rt_mem is
    port (
        Clk            : in    std_logic;
        Rst            : in    std_logic;
        -- Memory port
        Mem_Req_Valid  : out   std_logic;
        Mem_Req_Ready  : in    std_logic;
        Mem_Req_Addr   : out   std_logic_vector(12 downto 0);
        Mem_Req_Write  : out   std_logic;
        Mem_Req_WrData : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Valid  : in    std_logic;
        Mem_Rsp_Data   : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Ded    : in    std_logic;
        -- Configuration and the registers of the ECSS services
        Cfg_IllegalEn  : in    std_logic;
        Cfg_WrapEn     : in    std_logic;
        Cfg_TimeEn     : in    std_logic;
        Cfg_FrameEn    : in    std_logic;
        Cfg_HealthEn   : in    std_logic;
        Health         : in    std_logic_vector(15 downto 0);
        Frame          : in    std_logic_vector(7 downto 0);
        -- Lookup of a command; it also sets the subaddress of the data jobs that follow
        Lk_Start       : in    std_logic;
        Lk_Tr          : in    std_logic;
        Lk_Sa          : in    std_logic_vector(4 downto 0);
        Lk_Wc          : in    std_logic_vector(4 downto 0);
        Lk_Bcst        : in    std_logic;
        Lk_Done        : out   std_logic;
        Lk_Legal       : out   std_logic;
        Lk_Ded         : out   std_logic;
        Lk_Ctrl        : out   std_logic_vector(15 downto 0);
        -- Data word k of the message: write (receive) or read (transmit)
        Dw_Start       : in    std_logic;
        Dw_Write       : in    std_logic;
        Dw_K           : in    std_logic_vector(4 downto 0);
        Dw_Data        : in    std_logic_vector(15 downto 0);
        Dw_Done        : out   std_logic;
        Dw_RdData      : out   std_logic_vector(15 downto 0);
        Dw_Ded         : out   std_logic;
        Dw_Buf         : out   std_logic;
        -- Publication of a valid message: status word, then message count
        Pb_Start       : in    std_logic;
        Pb_Tr          : in    std_logic;
        Pb_Sa          : in    std_logic_vector(4 downto 0);
        Pb_Buf         : in    std_logic;
        Pb_Words       : in    std_logic_vector(5 downto 0);
        Pb_Bcst        : in    std_logic;
        Pb_Fail        : out   std_logic;
        -- Event record
        Rc_Start       : in    std_logic;
        Rc_Cond        : in    std_logic;
        Rc_Data        : in    std_logic_vector(16 * RecordWords_c - 1 downto 0);
        Rc_Irq         : in    std_logic;
        Log_WrIdx      : in    std_logic_vector(7 downto 0);
        Log_Push       : out   std_logic;
        Log_Irq        : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_rt_mem is

    -- Destination of a read response; a read of a lookup that a newer lookup replaced is stale
    type Tag_t is (TagLkTable, TagLkCtrl, TagDwStatus, TagDwData, TagPbCount, TagStale);

    type TagArr_t is array (0 to 3) of Tag_t;

    type Job_t is (
        Idle_s, PbStatus_s, PbCountRd_s, PbCountWait_s, PbCountWr_s, DwStatusRd_s, DwStatusWait_s,
        DwAccess_s, DwWait_s, RcWrite_s, RcPush_s
    );

    type TwoProcess_r is record
        -- Request register
        ReqValid : std_logic;
        ReqAddr  : MemAddr_t;
        ReqWrite : std_logic;
        ReqData  : std_logic_vector(15 downto 0);
        -- Tags of the reads in flight, oldest first
        Tags     : TagArr_t;
        TagCnt   : natural range 0 to 4;
        -- Lookup
        LkPend   : natural range 0 to 2;
        LkRsp    : natural range 0 to 2;
        LkTr     : std_logic;
        LkSa     : natural range 0 to 31;
        LkWc     : natural range 0 to 31;
        LkBcst   : std_logic;
        LkTable  : std_logic_vector(15 downto 0);
        LkDed    : std_logic;
        LkCtrl   : std_logic_vector(15 downto 0);
        LkDone   : std_logic;
        -- Message context for the data jobs
        MsgTr    : std_logic;
        MsgSa    : natural range 0 to 31;
        TxBuf    : std_logic;
        SrcBuf   : std_logic;
        SrcWords : natural range 0 to 32;
        SrcDed   : std_logic;
        -- Pending jobs
        PbPend   : std_logic;
        PbTr     : std_logic;
        PbSa     : natural range 0 to 31;
        PbStatus : std_logic_vector(15 downto 0);
        PbCount  : std_logic_vector(15 downto 0);
        PbFail   : std_logic;
        DwPend   : std_logic;
        DwWrite  : std_logic;
        DwK      : natural range 0 to 31;
        DwWrData : std_logic_vector(15 downto 0);
        RcPend   : std_logic;
        RcData   : std_logic_vector(16 * RecordWords_c - 1 downto 0);
        RcIrq    : std_logic;
        RcCond   : std_logic;
        -- Job state machine
        Job      : Job_t;
        RcWord   : natural range 0 to RecordWords_c - 1;
        DwDone   : std_logic;
        DwRdData : std_logic_vector(15 downto 0);
        DwDed    : std_logic;
        Push     : std_logic;
        PushIrq  : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;

begin

    p_comb : process (all) is
        variable v        : TwoProcess_r;
        variable Free_v   : boolean;
        variable Tag_v    : Tag_t;
        variable Count_v  : unsigned(15 downto 0);
        variable SaTab_v  : natural range 0 to 31;
        variable Issued_v : boolean;
        variable Subst_v  : boolean;

        -- Next access into the request register; for a read the tag is queued
        procedure issue (
            addr  : MemAddr_t;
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
            Issued_v := true;
        end procedure;

        variable SubData_v : std_logic_vector(15 downto 0);
    begin
        v        := r;
        v.LkDone := '0';
        v.DwDone := '0';
        v.Push   := '0';
        v.PbFail := '0';
        Issued_v := false;

        -- Accepted request
        if r.ReqValid = '1' and Mem_Req_Ready = '1' then
            v.ReqValid := '0';
        end if;
        -- The cycle of a new lookup issues nothing, so that the request register is free for its first read in the
        -- next cycle (rtDecision, architecture section 6.2)
        Free_v := v.ReqValid = '0' and Lk_Start = '0';

        -- Read response, routed by the oldest tag
        if Mem_Rsp_Valid = '1' and r.TagCnt > 0 then
            Tag_v := r.Tags(0);

            for i in 0 to 2 loop
                v.Tags(i) := r.Tags(i + 1);
            end loop;

            v.TagCnt := v.TagCnt - 1;

            case Tag_v is
                when TagLkTable =>
                    v.LkTable := Mem_Rsp_Data;
                    v.LkDed   := r.LkDed or Mem_Rsp_Ded;
                    v.LkRsp   := r.LkRsp + 1;
                when TagLkCtrl =>
                    v.LkCtrl := Mem_Rsp_Data;
                    v.LkDed  := r.LkDed or Mem_Rsp_Ded;
                    v.TxBuf  := Mem_Rsp_Data(CtrlTxBuf_c);
                    v.LkRsp  := r.LkRsp + 1;
                when TagDwStatus =>
                    -- Receive: the buffer that is not published; transmit of subaddress 29 or 30: the published
                    -- receive buffer and its word count
                    v.SrcBuf := Mem_Rsp_Data(0);
                    -- The RT writes word counts up to 32; a status word read with a double error may show more
                    -- (its data job ends with error 10)
                    v.SrcWords := minimum(32, to_integer(unsigned(Mem_Rsp_Data(6 downto 1))));
                    v.SrcDed   := Mem_Rsp_Ded;
                    v.Job      := DwAccess_s;
                when TagDwData =>
                    v.DwRdData := Mem_Rsp_Data;
                    v.DwDed    := Mem_Rsp_Ded or r.SrcDed;
                    v.DwDone   := '1';
                    v.Job      := Idle_s;
                when TagPbCount =>
                    if Mem_Rsp_Ded = '1' then
                        -- Count unknown: no publication, so that the count of a publication always changes (D9); the
                        -- record of the message reports it, also a record kept only for this case
                        v.PbFail                           := '1';
                        v.PbPend                           := '0';
                        v.Job                              := Idle_s;
                        v.RcData(16 * 2 + 3 downto 16 * 2) := RtErrPublish_c;
                        v.RcData(16 * 2 + 15)              := '1';
                        v.RcIrq                            := '1';
                        v.RcCond                           := '0';
                    else
                        v.PbCount := Mem_Rsp_Data;
                        v.Job     := PbStatus_s;
                    end if;
                when TagStale =>
                    null;
            end case;

        end if;

        -- Lookup: done when both reads have returned (not for a lookup that a new one replaces in this cycle)
        if r.LkPend = 0 and r.LkRsp = 2 and Lk_Start = '0' then
            v.LkRsp  := 0;
            v.LkDone := '1';
        end if;

        -- New jobs
        if Lk_Start = '1' then

            -- Reads of a lookup still in flight belong to the command that the new one superseded
            for i in 0 to 3 loop
                if v.Tags(i) = TagLkTable or v.Tags(i) = TagLkCtrl then
                    v.Tags(i) := TagStale;
                end if;
            end loop;

            SaTab_v  := 31 when unsigned(Lk_Sa) = 0 else to_integer(unsigned(Lk_Sa));
            v.LkPend := 2;
            v.LkRsp  := 0;
            v.LkDed  := '0';
            v.LkTr   := Lk_Tr;
            v.LkSa   := SaTab_v;
            v.LkWc   := to_integer(unsigned(Lk_Wc));
            v.LkBcst := Lk_Bcst;
            v.MsgTr  := Lk_Tr;
            v.MsgSa  := to_integer(unsigned(Lk_Sa));
            v.SrcDed := '0';
        end if;
        if Pb_Start = '1' then
            v.PbPend := '1';
            v.PbTr   := Pb_Tr;
            v.PbSa   := to_integer(unsigned(Pb_Sa));
            -- Status word of the descriptor: buffer, word count, broadcast (architecture section 4.2)
            v.PbStatus := "00000000" & Pb_Bcst & Pb_Words & Pb_Buf;
        end if;
        if Dw_Start = '1' then
            v.DwPend   := '1';
            v.DwWrite  := Dw_Write;
            v.DwK      := to_integer(unsigned(Dw_K));
            v.DwWrData := Dw_Data;
        end if;
        if Rc_Start = '1' then
            v.RcPend := '1';
            v.RcData := Rc_Data;
            v.RcIrq  := Rc_Irq;
            v.RcCond := Rc_Cond;
        end if;

        -- The two reads of a lookup come first (those of a replaced lookup are not issued)
        if Free_v and r.LkPend > 0 and Lk_Start = '0' then
            if r.LkPend = 2 then
                issue(tableAddr(r.LkTr, r.LkSa, r.LkBcst, r.LkWc), '0', x"0000", TagLkTable);
            else
                issue(descAddr(r.LkTr, r.LkSa, DescCtrl_c), '0', x"0000", TagLkCtrl);
            end if;
            v.LkPend := r.LkPend - 1;
        end if;

        -- Other jobs, one access at a time: publication, data word, event record
        case r.Job is

            when Idle_s =>
                if v.PbPend = '1' then
                    -- Publication: read the count, write the status word, write the count + 1 (D9)
                    v.Job := PbCountRd_s;
                elsif v.DwPend = '1' then
                    v.DwPend := '0';
                    -- Word 0 of a receive message, or of a transmit message of subaddress 29 or 30 with its service
                    -- enabled, first reads the status word of the receive side of the subaddress
                    if v.DwK = 0 and (v.MsgTr = '0' or (v.MsgSa = 29 and Cfg_TimeEn = '1') or
                                      (v.MsgSa = 30 and Cfg_WrapEn = '1')) then
                        v.Job := DwStatusRd_s;
                    else
                        v.Job := DwAccess_s;
                    end if;
                elsif v.RcPend = '1' then
                    v.Job    := RcWrite_s;
                    v.RcWord := 0;
                end if;

            when PbStatus_s =>
                if Free_v and not Issued_v then
                    issue(descAddr(r.PbTr, r.PbSa, DescStatus_c), '1', r.PbStatus, TagPbCount);
                    v.Job := PbCountWr_s;
                end if;

            when PbCountRd_s =>
                if Free_v and not Issued_v then
                    issue(descAddr(r.PbTr, r.PbSa, DescCount_c), '0', x"0000", TagPbCount);
                    v.Job := PbCountWait_s;
                end if;

            when PbCountWait_s =>
                null;

            when PbCountWr_s =>
                if Free_v and not Issued_v then
                    Count_v  := unsigned(r.PbCount) + 1;
                    issue(descAddr(r.PbTr, r.PbSa, DescCount_c), '1', std_logic_vector(Count_v), TagPbCount);
                    v.PbPend := '0';
                    v.Job    := Idle_s;
                    -- Published: a record kept only for a failed publication is not written
                    if r.RcCond = '1' then
                        v.RcPend := '0';
                    end if;
                end if;

            when DwStatusRd_s =>
                if Free_v and not Issued_v then
                    issue(descAddr('0', r.MsgSa, DescStatus_c), '0', x"0000", TagDwStatus);
                    v.Job := DwStatusWait_s;
                end if;

            when DwStatusWait_s =>
                null;

            when DwAccess_s =>
                Subst_v   := false;
                SubData_v := x"0000";
                if r.MsgTr = '1' then
                    -- Substituted transmit words (architecture section 6.3)
                    if r.MsgSa = 1 and r.DwK = 0 and Cfg_HealthEn = '1' then
                        Subst_v   := true;
                        SubData_v := Health;
                    elsif r.MsgSa = 1 and r.DwK = 1 and Cfg_FrameEn = '1' then
                        Subst_v   := true;
                        SubData_v := x"00" & Frame;
                    elsif r.MsgSa = 29 and Cfg_TimeEn = '1' and r.DwK < 5 and r.DwK >= r.SrcWords then
                        Subst_v := true;
                    end if;
                end if;
                if Subst_v then
                    v.DwRdData := SubData_v;
                    v.DwDed    := r.SrcDed;
                    v.DwDone   := '1';
                    v.Job      := Idle_s;
                elsif r.MsgTr = '0' and r.SrcDed = '1' then
                    -- Receive with the receive status word read with a double error: the buffer that is not published
                    -- is unknown, nothing is written (RT-FT-01)
                    v.DwDone := '1';
                    v.DwDed  := '1';
                    v.Job    := Idle_s;
                elsif Free_v and not Issued_v then
                    if r.MsgTr = '0' then
                        -- Receive: into the buffer that is not published
                        issue(bufAddr('0', r.MsgSa, not r.SrcBuf, r.DwK), '1', r.DwWrData, TagDwData);
                        v.DwDone := '1';
                        v.DwDed  := r.SrcDed;
                        v.Job    := Idle_s;
                    elsif (r.MsgSa = 29 and Cfg_TimeEn = '1' and r.DwK < 5) or (r.MsgSa = 30 and Cfg_WrapEn = '1') then
                        issue(bufAddr('0', r.MsgSa, r.SrcBuf, r.DwK), '0', x"0000", TagDwData);
                        v.Job := DwWait_s;
                    else
                        issue(bufAddr('1', r.MsgSa, r.TxBuf, r.DwK), '0', x"0000", TagDwData);
                        v.Job := DwWait_s;
                    end if;
                end if;

            when DwWait_s =>
                null;

            when RcWrite_s =>
                if Free_v and not Issued_v then
                    issue(logAddr(Log_WrIdx, r.RcWord), '1', r.RcData(16 * r.RcWord + 15 downto 16 * r.RcWord),
                          TagDwData);
                    if r.RcWord = RecordWords_c - 1 then
                        v.Job := RcPush_s;
                    else
                        v.RcWord := r.RcWord + 1;
                    end if;
                end if;

            when RcPush_s =>
                -- The last word has been accepted
                if v.ReqValid = '0' then
                    v.Push    := '1';
                    v.PushIrq := r.RcIrq;
                    v.RcPend  := '0';
                    v.Job     := Idle_s;
                end if;

            -- coverage off
            when others =>
                v.Job := Idle_s;
            -- coverage on

        end case;

        -- A new lookup starts a new message: the data job of the message it superseded ends, also a read issued in
        -- this cycle; its publication and its event record continue
        if Lk_Start = '1' then

            for i in 0 to 3 loop
                if v.Tags(i) = TagDwData or v.Tags(i) = TagDwStatus then
                    v.Tags(i) := TagStale;
                end if;
            end loop;

            v.DwPend := '0';
            v.DwDone := '0';
            if v.Job = DwStatusRd_s or v.Job = DwStatusWait_s or v.Job = DwAccess_s or v.Job = DwWait_s then
                v.Job := Idle_s;
            end if;
        end if;

        r_next <= v;
    end process;

    Mem_Req_Valid  <= r.ReqValid;
    Mem_Req_Addr   <= std_logic_vector(r.ReqAddr);
    Mem_Req_Write  <= r.ReqWrite;
    Mem_Req_WrData <= r.ReqData;

    Lk_Done   <= r.LkDone;
    Lk_Legal  <= '1' when Cfg_IllegalEn = '0' else r.LkTable(r.LkWc mod 16);
    Lk_Ded    <= r.LkDed;
    Lk_Ctrl   <= r.LkCtrl;
    Dw_Done   <= r.DwDone;
    Dw_RdData <= r.DwRdData;
    Dw_Ded    <= r.DwDed;
    -- Buffer of the message: receive target or transmit source
    Dw_Buf   <= not r.SrcBuf when r.MsgTr = '0' else r.TxBuf;
    Pb_Fail  <= r.PbFail;
    Log_Push <= r.Push;
    Log_Irq  <= r.PushIrq;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.ReqValid <= '0';
                r.ReqAddr  <= (others => '0');
                r.ReqWrite <= '0';
                r.ReqData  <= (others => '0');
                r.TagCnt   <= 0;
                r.LkPend   <= 0;
                r.LkRsp    <= 0;
                r.LkTr     <= '0';
                r.LkSa     <= 0;
                r.LkWc     <= 0;
                r.LkBcst   <= '0';
                r.LkTable  <= (others => '0');
                r.LkDed    <= '0';
                r.LkCtrl   <= (others => '0');
                r.LkDone   <= '0';
                r.MsgTr    <= '0';
                r.MsgSa    <= 0;
                r.TxBuf    <= '0';
                r.SrcBuf   <= '0';
                r.SrcWords <= 0;
                r.SrcDed   <= '0';
                r.PbPend   <= '0';
                r.DwPend   <= '0';
                r.RcPend   <= '0';
                r.Job      <= Idle_s;
                r.RcWord   <= 0;
                r.DwDone   <= '0';
                r.Push     <= '0';
                r.PbFail   <= '0';
                r.RcCond   <= '0';
                r.PushIrq  <= '0';
            end if;
        end if;
    end process;

end architecture;
