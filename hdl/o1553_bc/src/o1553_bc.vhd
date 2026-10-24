---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Bus controller of Open1553 (BC-1 to BC-3): role state with its complement, start and stop, the
-- configuration taken at the start, the frame scheduler, the message sequencer and the memory jobs.
--
-- Documentation: hdl/o1553_bc/docs/architecture.md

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
entity o1553_bc is
    generic (
        ClkFreq_g          : real;
        SyncStages_g       : positive range 2 to 4 := 2;
        MemLatency_g       : positive range 1 to 8 := 3;
        AllowOpenProfile_g : boolean               := false
    );
    port (
        Clk                 : in    std_logic;
        Rst                 : in    std_logic;
        -- Codec
        Rx_Valid            : in    std_logic_vector(1 downto 0);
        Rx_Sync             : in    std_logic_vector(1 downto 0);
        Rx_Data             : in    std_logic_vector(31 downto 0);
        Rx_Error            : in    std_logic_vector(5 downto 0);
        Rx_Contig           : in    std_logic_vector(1 downto 0);
        Rx_Gap              : in    std_logic_vector(31 downto 0);
        Rx_Own              : in    std_logic_vector(1 downto 0);
        Rx_Active           : in    std_logic_vector(1 downto 0);
        Tx_Valid            : out   std_logic;
        Tx_Ready            : in    std_logic;
        Tx_Sync             : out   std_logic;
        Tx_Data             : out   std_logic_vector(15 downto 0);
        Tx_Last             : out   std_logic;
        Tx_Bus              : out   std_logic;
        Tx_Abort            : out   std_logic;
        Tx_Done             : in    std_logic;
        Tx_Result           : in    std_logic_vector(1 downto 0);
        Tx_Suppressed       : in    std_logic;
        Fs_Clr              : out   std_logic_vector(1 downto 0);
        Stat_TxEn           : in    std_logic_vector(1 downto 0);
        -- Memory port
        Mem_Req_Valid       : out   std_logic;
        Mem_Req_Ready       : in    std_logic;
        Mem_Req_Addr        : out   std_logic_vector(12 downto 0);
        Mem_Req_Write       : out   std_logic;
        Mem_Req_WrData      : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Valid       : in    std_logic;
        Mem_Rsp_Data        : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Ded         : in    std_logic;
        Mem_InitDone        : in    std_logic;
        -- Event log and time tag
        Log_WrIdx           : in    std_logic_vector(7 downto 0);
        Log_Push            : out   std_logic;
        Log_Irq             : out   std_logic;
        Time_Tag            : in    std_logic_vector(31 downto 0);
        -- Tick, frame start, test input, RT state
        Bc_TimeTick         : in    std_logic;
        Bc_FrameSync        : out   std_logic;
        Bc_FrameNum         : out   std_logic_vector(7 downto 0);
        ErrInj_RoleFlip     : in    std_logic := '0';
        Rt_MsgActive        : in    std_logic;
        -- Configuration (architecture section 3.1)
        Cfg_RtEn            : in    std_logic;
        Cfg_LogErrors       : in    std_logic;
        Cfg_BcProfile       : in    std_logic_vector(1 downto 0);
        Cfg_BcTimeSync      : in    std_logic;
        Cfg_BcTickSrc       : in    std_logic;
        Cfg_BcFrames        : in    std_logic_vector(8 downto 0);
        Cfg_BcFrameTime     : in    std_logic_vector(19 downto 0);
        Cfg_BcTickTimeout   : in    std_logic_vector(23 downto 0);
        Cfg_BcTsDelay       : in    std_logic_vector(15 downto 0);
        Cfg_BcLatchTime     : in    std_logic_vector(9 downto 0);
        Cfg_BcTimeout       : in    std_logic_vector(15 downto 0);
        Cfg_BcGap           : in    std_logic_vector(15 downto 0);
        Cfg_BcFrameTable    : in    std_logic_vector(12 downto 0);
        Cfg_BcStatusTable   : in    std_logic_vector(7 downto 0);
        Cfg_BcRtBus         : in    std_logic_vector(31 downto 0);
        Cfg_BcFrameRsvd     : in    std_logic_vector(7 downto 0);
        -- Commands (architecture section 3.2)
        Cmd_BcStart         : in    std_logic;
        Cmd_BcStop          : in    std_logic;
        Cmd_BcTick          : in    std_logic;
        Cmd_BcFsClr         : in    std_logic_vector(1 downto 0);
        -- State and events (architecture section 3.3)
        Stat_BcActive       : out   std_logic;
        Stat_BcState        : out   std_logic_vector(1 downto 0);
        Stat_BcFrameNum     : out   std_logic_vector(7 downto 0);
        Stat_BcFrameCount   : out   std_logic_vector(15 downto 0);
        Ev_BcFrame          : out   std_logic;
        Ev_BcBusy           : out   std_logic;
        Ev_BcNotSent        : out   std_logic;
        Ev_BcLate           : out   std_logic;
        Ev_BcTickMissing    : out   std_logic;
        Ev_BcTickEarly      : out   std_logic;
        Ev_BcListEnd        : out   std_logic;
        Ev_BcStopped        : out   std_logic;
        Ev_BcStartRefused   : out   std_logic;
        Ev_BcRoleErr        : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture struct of o1553_bc is

    -- The clock frequency is one that the codec accepts (BC-CF-01)
    constant ClkOk_c : boolean := checkClkFreq(ClkFreq_g);

    type TwoProcess_r is record
        -- Role state and its complement (section 9)
        Role       : std_logic;
        RoleN      : std_logic;
        Start      : std_logic;
        StopReq    : std_logic;
        Stopping   : std_logic;
        -- Configuration taken at the start
        Profile    : std_logic_vector(1 downto 0);
        TimeSync   : std_logic;
        TickSrc    : std_logic;
        Frames     : std_logic_vector(8 downto 0);
        FrameTime  : std_logic_vector(19 downto 0);
        TickTo     : std_logic_vector(23 downto 0);
        TsDelay    : std_logic_vector(15 downto 0);
        LatchTime  : std_logic_vector(9 downto 0);
        Timeout    : std_logic_vector(15 downto 0);
        Gap        : std_logic_vector(15 downto 0);
        FrameTable : std_logic_vector(12 downto 0);
        StTable    : std_logic_vector(7 downto 0);
        -- Outputs
        FrameNum   : std_logic_vector(7 downto 0);
        FsClr      : std_logic_vector(1 downto 0);
        EvFrame    : std_logic;
        EvStopped  : std_logic;
        EvRefused  : std_logic;
        EvRoleErr  : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;

    signal Active      : std_logic;
    signal FsReq       : std_logic;
    signal FsTsm       : std_logic;
    signal FsNum       : std_logic_vector(7 downto 0);
    signal FsIdx       : std_logic_vector(7 downto 0);
    signal FsTmOk      : std_logic;
    signal FsGo        : std_logic;
    signal Guard       : unsigned(29 downto 0);
    signal WkStart     : std_logic;
    signal WkIdx       : std_logic_vector(7 downto 0);
    signal WkDone      : std_logic;
    signal ListAddr    : std_logic_vector(12 downto 0);
    signal ListValid   : std_logic;
    signal FrameCount  : std_logic_vector(15 downto 0);
    signal Running     : std_logic;
    signal SchedLate   : std_logic;
    signal SeqLate     : std_logic;
    signal Stopped     : std_logic;
    signal CtrlPassed  : std_logic;
    signal FtStart     : std_logic;
    signal FtList      : std_logic_vector(12 downto 0);
    signal FtSlot      : std_logic_vector(7 downto 0);
    signal FtDone      : std_logic;
    signal FtSlotDed   : std_logic;
    signal FtDed       : std_logic;
    signal FtCountDed  : std_logic;
    signal FtSlotW0    : std_logic_vector(15 downto 0);
    signal FtSlotW1    : std_logic_vector(15 downto 0);
    signal FtCtrl      : std_logic_vector(15 downto 0);
    signal FtCw1       : std_logic_vector(15 downto 0);
    signal FtCw2       : std_logic_vector(15 downto 0);
    signal FtBuf       : std_logic_vector(15 downto 0);
    signal FtResult    : std_logic_vector(15 downto 0);
    signal FtCount     : std_logic_vector(15 downto 0);
    signal FtLatch     : std_logic_vector(15 downto 0);
    signal FtDoneCnt   : std_logic_vector(15 downto 0);
    signal FtTable     : std_logic_vector(15 downto 0);
    signal FtWord0     : std_logic_vector(15 downto 0);
    signal DwStart     : std_logic;
    signal DwWrite     : std_logic;
    signal DwAddr      : std_logic_vector(12 downto 0);
    signal DwData      : std_logic_vector(15 downto 0);
    signal DwBusy      : std_logic;
    signal DwDone      : std_logic;
    signal DwRdData    : std_logic_vector(15 downto 0);
    signal DwDed       : std_logic;
    signal RsStart     : std_logic;
    signal RsDesc      : std_logic_vector(8 downto 0);
    signal RsResult    : std_logic_vector(15 downto 0);
    signal RsStatus1   : std_logic_vector(15 downto 0);
    signal RsStatus2   : std_logic_vector(15 downto 0);
    signal RsCountWr   : std_logic;
    signal RsCount     : std_logic_vector(15 downto 0);
    signal RsFrame     : std_logic_vector(15 downto 0);
    signal RsDoneWr    : std_logic;
    signal RsDoneCnt   : std_logic_vector(3 downto 0);
    signal RsTableWr   : std_logic;
    signal RsTableRt   : std_logic_vector(4 downto 0);
    signal RsTableData : std_logic_vector(15 downto 0);
    signal RsTable2Wr  : std_logic;
    signal RsTable2Rt  : std_logic_vector(4 downto 0);
    signal RsTable2Dat : std_logic_vector(15 downto 0);
    signal RsRecord    : std_logic;
    signal RsRecData   : std_logic_vector(16 * RecordWords_c - 1 downto 0);
    signal RsIrq       : std_logic;
    signal RsBusy      : std_logic;

begin

    -- The BC is active only while the copies are complementary (BC-RO-01, BC-RO-04)
    Active <= r.Role and not r.RoleN;

    p_comb : process (all) is
        variable v : TwoProcess_r;
    begin
        v           := r;
        v.Start     := '0';
        v.StopReq   := '0';
        v.FsClr     := "00";
        v.EvFrame   := '0';
        v.EvStopped := '0';
        v.EvRefused := '0';
        v.EvRoleErr := '0';

        if r.Role = r.RoleN then
            -- Copies not complementary after an upset: inactive, restored to the inactive state (BC-RO-04)
            v.Role      := '0';
            v.RoleN     := '1';
            v.Stopping  := '0';
            v.EvRoleErr := '1';
        elsif Active = '0' then
            if Cmd_BcStart = '1' then
                if Cfg_RtEn = '0' and Rt_MsgActive = '0' and Mem_InitDone = '1' then
                    -- Start: the configuration is taken here (BC-RO-01, BC-FR-09)
                    v.Role       := '1';
                    v.RoleN      := '0';
                    v.Start      := '1';
                    v.Profile    := Cfg_BcProfile;
                    v.TimeSync   := Cfg_BcTimeSync;
                    v.TickSrc    := Cfg_BcTickSrc;
                    v.Frames     := Cfg_BcFrames;
                    v.FrameTime  := Cfg_BcFrameTime;
                    v.TickTo     := Cfg_BcTickTimeout;
                    v.TsDelay    := Cfg_BcTsDelay;
                    v.LatchTime  := Cfg_BcLatchTime;
                    v.Timeout    := Cfg_BcTimeout;
                    v.Gap        := Cfg_BcGap;
                    v.FrameTable := Cfg_BcFrameTable;
                    v.StTable    := Cfg_BcStatusTable;
                else
                    v.EvRefused := '1';
                end if;
            end if;
        else
            if Cmd_BcStop = '1' then
                v.StopReq  := '1';
                v.Stopping := '1';
            end if;
            if Stopped = '1' then
                -- Stop or control passed after the message in progress (BC-RO-03, BC-RV-07)
                v.Role      := '0';
                v.RoleN     := '1';
                v.Stopping  := '0';
                v.EvStopped := '1';
            end if;
            v.FsClr := Cmd_BcFsClr;
        end if;

        -- Frame start
        if FsGo = '1' then
            v.FrameNum := FsNum;
            v.EvFrame  := '1';
        end if;

        -- Test input: the complement copy inverted (BC-IF-10)
        if ErrInj_RoleFlip = '1' then
            v.RoleN := not v.RoleN;
        end if;

        r_next <= v;
    end process;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.Role       <= '0';
                r.RoleN      <= '1';
                r.Start      <= '0';
                r.StopReq    <= '0';
                r.Stopping   <= '0';
                r.Profile    <= ProfileEcss_c;
                r.TimeSync   <= '0';
                r.TickSrc    <= '0';
                r.Frames     <= (others => '0');
                r.FrameTime  <= (others => '0');
                r.TickTo     <= (others => '0');
                r.TsDelay    <= (others => '0');
                r.LatchTime  <= (others => '0');
                r.Timeout    <= (others => '0');
                r.Gap        <= (others => '0');
                r.FrameTable <= (others => '0');
                r.StTable    <= (others => '0');
                r.FrameNum   <= (others => '0');
                r.FsClr      <= "00";
                r.EvFrame    <= '0';
                r.EvStopped  <= '0';
                r.EvRefused  <= '0';
                r.EvRoleErr  <= '0';
            end if;
        end if;
    end process;

    -- Outputs
    Fs_Clr            <= r.FsClr;
    Bc_FrameSync      <= FsGo;
    Bc_FrameNum       <= FsNum when FsGo = '1' else r.FrameNum;
    Stat_BcActive     <= Active;
    Stat_BcState      <= "00" when Active = '0' else
                         "11" when r.Stopping = '1' else
                         "01" when FrameCount = x"FFFF" and Running = '1' else
                         "10";
    Stat_BcFrameNum   <= r.FrameNum;
    Stat_BcFrameCount <= FrameCount;
    Ev_BcFrame        <= r.EvFrame;
    Ev_BcLate         <= SchedLate or SeqLate;
    Ev_BcStopped      <= r.EvStopped;
    Ev_BcStartRefused <= r.EvRefused;
    Ev_BcRoleErr      <= r.EvRoleErr;

    -- BC-1 Frame scheduler
    i_sched : entity work.o1553_bc_sched
        generic map (
            ClkFreq_g    => ClkFreq_g,
            SyncStages_g => SyncStages_g
        )
        port map (
            Clk             => Clk,
            Rst             => Rst,
            Active          => Active,
            Start           => r.Start,
            Cfg_TimeSync    => r.TimeSync,
            Cfg_TickSrc     => r.TickSrc,
            Cfg_Frames      => r.Frames,
            Cfg_FrameTime   => r.FrameTime,
            Cfg_TickTimeout => r.TickTo,
            Cfg_TsDelay     => r.TsDelay,
            Cfg_LatchTime   => r.LatchTime,
            Bc_TimeTick     => Bc_TimeTick,
            Cmd_Tick        => Cmd_BcTick,
            Wk_Start        => WkStart,
            Wk_Idx          => WkIdx,
            Wk_Done         => WkDone,
            Fs_Req          => FsReq,
            Fs_Tsm          => FsTsm,
            Fs_Num          => FsNum,
            Fs_Idx          => FsIdx,
            Fs_TmOk         => FsTmOk,
            Fs_Go           => FsGo,
            Guard_Cycles    => Guard,
            Ev_Late         => SchedLate,
            Ev_TickMissing  => Ev_BcTickMissing,
            Ev_TickEarly    => Ev_BcTickEarly,
            Stat_FrameNum   => open,
            Stat_FrameCount => FrameCount,
            Stat_Running    => Running
        );

    -- BC-2 and BC-3 Message sequencer
    i_seq : entity work.o1553_bc_seq
        generic map (
            ClkFreq_g          => ClkFreq_g,
            SyncStages_g       => SyncStages_g,
            AllowOpenProfile_g => AllowOpenProfile_g
        )
        port map (
            Clk           => Clk,
            Rst           => Rst,
            Active        => Active,
            Rx_Valid      => Rx_Valid,
            Rx_Sync       => Rx_Sync,
            Rx_Data       => Rx_Data,
            Rx_Error      => Rx_Error,
            Rx_Contig     => Rx_Contig,
            Rx_Own        => Rx_Own,
            Rx_Active     => Rx_Active,
            Tx_Valid      => Tx_Valid,
            Tx_Ready      => Tx_Ready,
            Tx_Sync       => Tx_Sync,
            Tx_Data       => Tx_Data,
            Tx_Last       => Tx_Last,
            Tx_Bus        => Tx_Bus,
            Tx_Abort      => Tx_Abort,
            Tx_Done       => Tx_Done,
            Tx_Result     => Tx_Result,
            Tx_Suppressed => Tx_Suppressed,
            Stat_TxEn     => Stat_TxEn,
            Cfg_Profile   => r.Profile,
            Cfg_TimeSync  => r.TimeSync,
            Cfg_Timeout   => r.Timeout,
            Cfg_Gap       => r.Gap,
            Cfg_RtBus     => Cfg_BcRtBus,
            Cfg_FrameRsvd => Cfg_BcFrameRsvd,
            Cfg_LogErrors => Cfg_LogErrors,
            Fs_Req        => FsReq,
            Fs_Tsm        => FsTsm,
            Fs_Num        => FsNum,
            Fs_TmOk       => FsTmOk,
            Fs_Go         => FsGo,
            Guard_Cycles  => Guard,
            Frame_Count   => FrameCount,
            List_Addr     => ListAddr,
            List_Valid    => ListValid,
            Ft_Start      => FtStart,
            Ft_List       => FtList,
            Ft_Slot       => FtSlot,
            Ft_Done       => FtDone,
            Ft_SlotDed    => FtSlotDed,
            Ft_Ded        => FtDed,
            Ft_CountDed   => FtCountDed,
            Ft_SlotW0     => FtSlotW0,
            Ft_SlotW1     => FtSlotW1,
            Ft_Ctrl       => FtCtrl,
            Ft_Cw1        => FtCw1,
            Ft_Cw2        => FtCw2,
            Ft_Buf        => FtBuf,
            Ft_Result     => FtResult,
            Ft_Count      => FtCount,
            Ft_Latch      => FtLatch,
            Ft_DoneCnt    => FtDoneCnt,
            Ft_Table      => FtTable,
            Ft_Word0      => FtWord0,
            Dw_Start      => DwStart,
            Dw_Write      => DwWrite,
            Dw_Addr       => DwAddr,
            Dw_Data       => DwData,
            Dw_Busy       => DwBusy,
            Dw_Done       => DwDone,
            Dw_RdData     => DwRdData,
            Dw_Ded        => DwDed,
            Rs_Start      => RsStart,
            Rs_Desc       => RsDesc,
            Rs_Result     => RsResult,
            Rs_Status1    => RsStatus1,
            Rs_Status2    => RsStatus2,
            Rs_CountWr    => RsCountWr,
            Rs_Count      => RsCount,
            Rs_Frame      => RsFrame,
            Rs_DoneWr     => RsDoneWr,
            Rs_DoneCnt    => RsDoneCnt,
            Rs_TableWr    => RsTableWr,
            Rs_TableRt    => RsTableRt,
            Rs_TableData  => RsTableData,
            Rs_Table2Wr   => RsTable2Wr,
            Rs_Table2Rt   => RsTable2Rt,
            Rs_Table2Data => RsTable2Dat,
            Rs_Record     => RsRecord,
            Rs_RecData    => RsRecData,
            Rs_Irq        => RsIrq,
            Rs_Busy       => RsBusy,
            Time_Tag      => Time_Tag,
            Stop_Req      => r.StopReq,
            Stopped       => Stopped,
            Ctrl_Passed   => CtrlPassed,
            Ev_Busy       => Ev_BcBusy,
            Ev_NotSent    => Ev_BcNotSent,
            Ev_Late       => SeqLate
        );

    -- BC-2 Memory jobs
    i_mem : entity work.o1553_bc_mem
        port map (
            Clk             => Clk,
            Rst             => Rst,
            Active          => Active,
            Mem_Req_Valid   => Mem_Req_Valid,
            Mem_Req_Ready   => Mem_Req_Ready,
            Mem_Req_Addr    => Mem_Req_Addr,
            Mem_Req_Write   => Mem_Req_Write,
            Mem_Req_WrData  => Mem_Req_WrData,
            Mem_Rsp_Valid   => Mem_Rsp_Valid,
            Mem_Rsp_Data    => Mem_Rsp_Data,
            Mem_Rsp_Ded     => Mem_Rsp_Ded,
            Cfg_FrameTable  => r.FrameTable,
            Cfg_StatusTable => r.StTable,
            Wk_Start        => WkStart,
            Wk_Idx          => WkIdx,
            Wk_Done         => WkDone,
            Wk_ListEnd      => Ev_BcListEnd,
            List_Addr       => ListAddr,
            List_Valid      => ListValid,
            Ft_Start        => FtStart,
            Ft_List         => FtList,
            Ft_Slot         => FtSlot,
            Ft_Done         => FtDone,
            Ft_SlotDed      => FtSlotDed,
            Ft_Ded          => FtDed,
            Ft_CountDed     => FtCountDed,
            Ft_SlotW0       => FtSlotW0,
            Ft_SlotW1       => FtSlotW1,
            Ft_Ctrl         => FtCtrl,
            Ft_Cw1          => FtCw1,
            Ft_Cw2          => FtCw2,
            Ft_Buf          => FtBuf,
            Ft_Result       => FtResult,
            Ft_Count        => FtCount,
            Ft_Latch        => FtLatch,
            Ft_DoneCnt      => FtDoneCnt,
            Ft_Table        => FtTable,
            Ft_Word0        => FtWord0,
            Dw_Start        => DwStart,
            Dw_Write        => DwWrite,
            Dw_Addr         => DwAddr,
            Dw_Data         => DwData,
            Dw_Busy         => DwBusy,
            Dw_Done         => DwDone,
            Dw_RdData       => DwRdData,
            Dw_Ded          => DwDed,
            Rs_Start        => RsStart,
            Rs_Desc         => RsDesc,
            Rs_Result       => RsResult,
            Rs_Status1      => RsStatus1,
            Rs_Status2      => RsStatus2,
            Rs_CountWr      => RsCountWr,
            Rs_Count        => RsCount,
            Rs_Frame        => RsFrame,
            Rs_DoneWr       => RsDoneWr,
            Rs_DoneCnt      => RsDoneCnt,
            Rs_TableWr      => RsTableWr,
            Rs_TableRt      => RsTableRt,
            Rs_TableData    => RsTableData,
            Rs_Table2Wr     => RsTable2Wr,
            Rs_Table2Rt     => RsTable2Rt,
            Rs_Table2Data   => RsTable2Dat,
            Rs_Record       => RsRecord,
            Rs_RecData      => RsRecData,
            Rs_Irq          => RsIrq,
            Rs_Busy         => RsBusy,
            Log_WrIdx       => Log_WrIdx,
            Log_Push        => Log_Push,
            Log_Irq         => Log_Irq
        );

end architecture;
