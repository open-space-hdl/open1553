---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Bus monitor of Open1553 (BM-1): reconstructs the messages of both buses from the word events of
-- o1553_codec and writes one record per message, per word outside a message and per line activity
-- without a word into a ring in the buffer memory, selected by a filter table. It never transmits.
--
-- Documentation: hdl/o1553_bm/docs/architecture.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_codec_pkg.all;
    use work.o1553_bm_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_bm is
    generic (
        ClkFreq_g    : real;
        SyncStages_g : positive range 2 to 4 := 2;
        MemLatency_g : positive range 1 to 8 := 3
    );
    port (
        Clk              : in    std_logic;
        Rst              : in    std_logic;
        -- Word events and line activity without a word of both buses (o1553_codec)
        Rx_Valid         : in    std_logic_vector(1 downto 0);
        Rx_Sync          : in    std_logic_vector(1 downto 0);
        Rx_Data          : in    std_logic_vector(31 downto 0);
        Rx_Error         : in    std_logic_vector(5 downto 0);
        Rx_Contig        : in    std_logic_vector(1 downto 0);
        Rx_Gap           : in    std_logic_vector(31 downto 0);
        Rx_Own           : in    std_logic_vector(1 downto 0);
        Rx_NoWord        : in    std_logic_vector(1 downto 0);
        Rx_NoWordLen     : in    std_logic_vector(31 downto 0);
        -- Memory port (BM-IF-03)
        Mem_Req_Valid    : out   std_logic;
        Mem_Req_Ready    : in    std_logic;
        Mem_Req_Addr     : out   std_logic_vector(12 downto 0);
        Mem_Req_Write    : out   std_logic;
        Mem_Req_WrData   : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Valid    : in    std_logic;
        Mem_Rsp_Data     : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Ded      : in    std_logic;
        Mem_InitDone     : in    std_logic;
        -- Time base and the BC
        Time_Tag         : in    std_logic_vector(31 downto 0);
        Stat_BcActive    : in    std_logic;
        -- Configuration (architecture section 3.1)
        Cfg_BmEn         : in    std_logic;
        Cfg_BmFilter     : in    std_logic;
        Cfg_BmOutside    : in    std_logic;
        Cfg_BmActivity   : in    std_logic;
        Cfg_BmTimeout    : in    std_logic_vector(15 downto 0);
        Cfg_BmRingBase   : in    std_logic_vector(12 downto 0);
        Cfg_BmRingSize   : in    std_logic_vector(13 downto 0);
        Cfg_BmFilterBase : in    std_logic_vector(12 downto 0);
        Cfg_BmRdIdx      : in    std_logic_vector(12 downto 0);
        Cfg_BmIrqLevel   : in    std_logic_vector(12 downto 0);
        Cmd_BmLostClr    : in    std_logic;
        -- State and events (architecture section 3.2)
        Stat_BmActive    : out   std_logic;
        Stat_BmWrIdx     : out   std_logic_vector(12 downto 0);
        Stat_BmLost      : out   std_logic_vector(15 downto 0);
        Stat_BmSeq       : out   std_logic_vector(15 downto 0);
        Ev_BmRecord      : out   std_logic;
        Ev_BmOverflow    : out   std_logic;
        Ev_BmLevel       : out   std_logic;
        -- Error injection of the message buffers of bus A and bus B (olo_ft_ram_sdp)
        ErrInj_BitFlip   : in    std_logic_vector(43 downto 0) := (others => '0');
        ErrInj_Valid     : in    std_logic_vector(1 downto 0)  := "00"
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_bm is

    constant H_c          : positive := halfBitCycles(ClkFreq_g);
    -- Bounds of BM-CF-03: time-out at least 28 H (14.0 us), ring of 64 to 8192 words
    constant TimeoutMin_c : positive := 28 * H_c;
    -- Stops the elaboration for a clock frequency that the codec does not accept (BM-CF-01)
    constant ClkOk_c      : boolean := checkClkFreq(ClkFreq_g);

    type TwoProcess_r is record
        Active   : std_logic;
        Timeout  : std_logic_vector(15 downto 0);
        RingBase : std_logic_vector(12 downto 0);
        RingSize : std_logic_vector(13 downto 0);
        FiltBase : std_logic_vector(12 downto 0);
        Filter   : std_logic;
        Outside  : std_logic;
        Activity : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;

    -- Between the trackers and the record writer
    signal Sup       : std_logic_vector(1 downto 0);
    signal RecValid  : std_logic_vector(1 downto 0);
    signal RecSlot   : Slv2Arr_t;
    signal RecLen    : Slv6Arr_t;
    signal RecMsg    : std_logic_vector(1 downto 0);
    signal RecCw1    : Slv16Arr_t;
    signal RecCw2    : Slv16Arr_t;
    signal RecRtRt   : std_logic_vector(1 downto 0);
    signal RecLost   : std_logic_vector(1 downto 0);
    signal RelValid  : std_logic_vector(1 downto 0);
    signal RelSlot   : std_logic_vector(1 downto 0);
    signal BufRdAddr : std_logic_vector(7 downto 0);
    signal BufRdEna  : std_logic_vector(1 downto 0);
    signal BufRdData : Slv16Arr_t;
    signal BufRdVld  : std_logic_vector(1 downto 0);
    signal BufRdDed  : std_logic_vector(1 downto 0);

begin

    p_comb : process (all) is
        variable v      : TwoProcess_r;
        variable Size_v : natural;
    begin
        v := r;

        -- Active while enabled, the BC not active and the memory initialised (BM-EN-01); the configuration is
        -- taken at the activation and kept while active
        v.Active := Cfg_BmEn and not Stat_BcActive and Mem_InitDone;
        if v.Active = '1' and r.Active = '0' then
            if unsigned(Cfg_BmTimeout) < TimeoutMin_c then
                v.Timeout := std_logic_vector(to_unsigned(TimeoutMin_c, 16));
            else
                v.Timeout := Cfg_BmTimeout;
            end if;
            Size_v     := minimum(8192, maximum(64, to_integer(unsigned(Cfg_BmRingSize))));
            v.RingSize := std_logic_vector(to_unsigned(Size_v, 14));
            v.RingBase := Cfg_BmRingBase;
            v.FiltBase := Cfg_BmFilterBase;
            v.Filter   := Cfg_BmFilter;
            v.Outside  := Cfg_BmOutside;
            v.Activity := Cfg_BmActivity;
        end if;

        r_next <= v;
    end process;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.Active <= '0';
            end if;
        end if;
    end process;

    Stat_BmActive <= r.Active;

    -- Message trackers of bus A and bus B (architecture section 5)
    g_trk : for b in 0 to 1 generate

        i_trk : entity work.o1553_bm_trk
            generic map (
                ClkFreq_g    => ClkFreq_g,
                SyncStages_g => SyncStages_g,
                Bus_g        => b
            )
            port map (
                Clk            => Clk,
                Rst            => Rst,
                Active         => r.Active,
                Cfg_Timeout    => r.Timeout,
                Cfg_Outside    => r.Outside,
                Cfg_Activity   => r.Activity,
                Rx_Valid       => Rx_Valid(b),
                Rx_Sync        => Rx_Sync(b),
                Rx_Data        => Rx_Data(16 * b + 15 downto 16 * b),
                Rx_Error       => Rx_Error(3 * b + 2 downto 3 * b),
                Rx_Contig      => Rx_Contig(b),
                Rx_Gap         => Rx_Gap(16 * b + 15 downto 16 * b),
                Rx_Own         => Rx_Own(b),
                Rx_NoWord      => Rx_NoWord(b),
                Rx_NoWordLen   => Rx_NoWordLen(16 * b + 15 downto 16 * b),
                Time_Tag       => Time_Tag,
                Sup_In         => Sup(1 - b),
                Sup_Out        => Sup(b),
                Rec_Valid      => RecValid(b),
                Rec_Slot       => RecSlot(b),
                Rec_Len        => RecLen(b),
                Rec_Msg        => RecMsg(b),
                Rec_Cw1        => RecCw1(b),
                Rec_Cw2        => RecCw2(b),
                Rec_RtRt       => RecRtRt(b),
                Rec_Lost       => RecLost(b),
                Rel_Valid      => RelValid(b),
                Rel_Slot       => RelSlot,
                Buf_RdAddr     => BufRdAddr,
                Buf_RdEna      => BufRdEna(b),
                Buf_RdData     => BufRdData(b),
                Buf_RdValid    => BufRdVld(b),
                Buf_RdDed      => BufRdDed(b),
                ErrInj_BitFlip => ErrInj_BitFlip(22 * b + 21 downto 22 * b),
                ErrInj_Valid   => ErrInj_Valid(b)
            );

    end generate;

    -- Record writer (architecture section 6)
    i_mem : entity work.o1553_bm_mem
        port map (
            Clk           => Clk,
            Rst           => Rst,
            Active        => r.Active,
            Cfg_RingBase  => r.RingBase,
            Cfg_RingSize  => r.RingSize,
            Cfg_FiltBase  => r.FiltBase,
            Cfg_Filter    => r.Filter,
            Cfg_RdIdx     => Cfg_BmRdIdx,
            Cfg_IrqLevel  => Cfg_BmIrqLevel,
            Cmd_LostClr   => Cmd_BmLostClr,
            Rec_Valid     => RecValid,
            Rec_Slot      => RecSlot,
            Rec_Len       => RecLen,
            Rec_Msg       => RecMsg,
            Rec_Cw1       => RecCw1,
            Rec_Cw2       => RecCw2,
            Rec_RtRt      => RecRtRt,
            Rec_Lost      => RecLost,
            Rel_Valid     => RelValid,
            Rel_Slot      => RelSlot,
            Buf_RdAddr    => BufRdAddr,
            Buf_RdEna     => BufRdEna,
            Buf_RdData    => BufRdData,
            Buf_RdValid   => BufRdVld,
            Buf_RdDed     => BufRdDed,
            Mem_Req_Valid => Mem_Req_Valid,
            Mem_Req_Ready => Mem_Req_Ready,
            Mem_Req_Addr  => Mem_Req_Addr,
            Mem_Req_Write => Mem_Req_Write,
            Mem_Req_Data  => Mem_Req_WrData,
            Mem_Rsp_Valid => Mem_Rsp_Valid,
            Mem_Rsp_Data  => Mem_Rsp_Data,
            Mem_Rsp_Ded   => Mem_Rsp_Ded,
            Stat_WrIdx    => Stat_BmWrIdx,
            Stat_Lost     => Stat_BmLost,
            Stat_Seq      => Stat_BmSeq,
            Ev_Record     => Ev_BmRecord,
            Ev_Overflow   => Ev_BmOverflow,
            Ev_Level      => Ev_BmLevel
        );

end architecture;
