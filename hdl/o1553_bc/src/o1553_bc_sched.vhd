---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Frame scheduler of the bus controller (BC-1): microsecond time base of the frame grid, frame starts
-- with and without time synchronization, the tick input, the latch walk requests, the frame guard limit,
-- frame number, index and count.
--
-- Documentation: hdl/o1553_bc/docs/architecture.md (section 5)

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

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_bc_sched is
    generic (
        ClkFreq_g    : real;
        SyncStages_g : positive range 2 to 4 := 2
    );
    port (
        Clk               : in    std_logic;
        Rst               : in    std_logic;
        -- Role and the configuration taken at the start
        Active            : in    std_logic;
        Start             : in    std_logic;
        Cfg_TimeSync      : in    std_logic;
        Cfg_TickSrc       : in    std_logic;
        Cfg_Frames        : in    std_logic_vector(8 downto 0);  -- 1 to 256
        Cfg_FrameTime     : in    std_logic_vector(19 downto 0); -- us, at least 2000
        Cfg_TickTimeout   : in    std_logic_vector(23 downto 0); -- us, at least the frame time
        Cfg_TsDelay       : in    std_logic_vector(15 downto 0); -- us
        Cfg_LatchTime     : in    std_logic_vector(9 downto 0);  -- us, 20 to 1000
        -- Tick
        Bc_TimeTick       : in    std_logic;
        Cmd_Tick          : in    std_logic;
        -- Latch walk of the next frame
        Wk_Start          : out   std_logic;
        Wk_Idx            : out   std_logic_vector(7 downto 0);
        Wk_Done           : in    std_logic;
        -- Frame start towards the sequencer: the request holds until the sequencer presents the synchronization
        -- message (Fs_Go) or the frame is skipped
        Fs_Req            : out   std_logic;
        Fs_Tsm            : out   std_logic;
        Fs_Num            : out   std_logic_vector(7 downto 0);
        Fs_Idx            : out   std_logic_vector(7 downto 0);
        Fs_TmOk           : out   std_logic;
        Fs_Go             : in    std_logic;
        -- Cycles from now to the start of the latch window of the current frame; 0 from a tick on
        Guard_Cycles      : out   unsigned(29 downto 0);
        -- Events and state
        Ev_Late           : out   std_logic;
        Ev_TickMissing    : out   std_logic;
        Ev_TickEarly      : out   std_logic;
        Stat_FrameNum     : out   std_logic_vector(7 downto 0);
        Stat_FrameCount   : out   std_logic_vector(15 downto 0);
        Stat_Running      : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_bc_sched is

    -- Clock cycles per microsecond (an integer by D1)
    constant Pre_c : positive := clkMhz(ClkFreq_g);

    -- Time since the start of frame 0 from which a time message may be sent (ECSS 8.2.1.1e)
    constant TimeMsgHoldUs_c : positive := 10000;
    -- Cycles from the first cycle of a due frame to the presentation of its synchronization message taken by the
    -- encoder (Fs_Go) when nothing holds it back: the sequencer enters Sync_s, presents, the encoder takes it
    constant FsLat_c         : positive := 2;

    -- Off_s: inactive; Walk_s: latch walk of the next frame; Due_s: the frame is due, waiting for the walk and the
    -- sequencer; Run_s: in a frame
    type State_t is (Off_s, Walk_s, Due_s, Run_s);

    type TwoProcess_r is record
        State     : State_t;
        -- Grid of the cycle: phase within the microsecond and microseconds since the nominal start of the frame
        GridPh    : natural range 0 to Pre_c - 1;
        GridUs    : natural range 0 to 2 ** 24 - 1;
        -- Tick: delay to frame 0 and time since the last tick
        TsPend    : std_logic;
        TsPh      : natural range 0 to Pre_c - 1;
        TsUs      : natural range 0 to 2 ** 16 - 1;
        TickSeen  : std_logic;
        TickLate  : std_logic; -- no tick within the tick time-out of the previous one
        TickPh    : natural range 0 to Pre_c - 1;
        TickUs    : natural range 0 to 2 ** 24 - 1;
        Since0Us  : natural range 0 to TimeMsgHoldUs_c;
        -- Frame of the cycle: the current frame was started by a tick (a synchronized cycle)
        Synced    : std_logic;
        Cut       : std_logic;
        -- Current and next frame
        Num       : unsigned(7 downto 0);
        Idx       : natural range 0 to 255;
        NextNum   : unsigned(7 downto 0);
        NextIdx   : natural range 0 to 255;
        NextTsm   : std_logic;
        NextGrid  : std_logic; -- the next frame starts on the grid (not by a tick or a tick time-out)
        WalkDone  : std_logic;
        WalkReq   : std_logic;
        WalkNext  : std_logic; -- the walk of the next frame on the grid has started in this frame
        Late      : std_logic;
        FsWait    : natural range 0 to FsLat_c + 1;
        Count     : unsigned(15 downto 0);
        -- Outputs
        Guard     : unsigned(29 downto 0);
        EvLate    : std_logic;
        EvMissing : std_logic;
        EvEarly   : std_logic;
    end record;

    signal r, r_next : TwoProcess_r;
    signal TickSync  : std_logic_vector(0 downto 0);
    signal TickHist  : std_logic_vector(2 downto 0);

begin

    p_comb : process (all) is
        variable v        : TwoProcess_r;
        variable N_v      : natural range 1 to 256;
        variable D_v      : natural range 0 to 2 ** 20 - 1;
        variable L_v      : natural range 0 to 1023;
        variable Tick_v   : boolean;
        variable UsTick_v : boolean;
        variable End_v    : natural range 0 to 2 ** 25 - 1;
        variable Rem_v    : unsigned(29 downto 0);
        variable Prod_v   : unsigned(34 downto 0);

        -- Advances to the next frame number and index (without time synchronization modulo N)
        procedure nextFrame is
        begin
            if Cfg_TimeSync = '0' then
                v.NextNum := to_unsigned((to_integer(r.Num) + 1) mod N_v, 8);
                v.NextIdx := (to_integer(r.Num) + 1) mod N_v;
            else
                v.NextNum := r.Num + 1;
                v.NextIdx := (r.Idx + 1) mod N_v;
            end if;
            v.NextTsm := '0';
        end procedure;

        -- Starts the latch walk of the next frame
        procedure walk is
        begin
            v.WalkReq  := '1';
            v.WalkDone := '0';
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        v           := r;
        v.WalkReq   := '0';
        v.EvLate    := '0';
        v.EvMissing := '0';
        v.EvEarly   := '0';
        N_v         := maximum(1, minimum(256, to_integer(unsigned(Cfg_Frames))));
        if Cfg_TimeSync = '1' then
            N_v := maximum(2, N_v);
        end if;
        D_v := maximum(FrameTimeMin_c, to_integer(unsigned(Cfg_FrameTime)));
        L_v := maximum(LatchTimeMin_c, minimum(LatchTimeMax_c, to_integer(unsigned(Cfg_LatchTime))));

        -- Time base: grid, tick delay and time since the tick advance by one microsecond every Pre_c cycles
        UsTick_v := r.GridPh = Pre_c - 1;
        if UsTick_v then
            v.GridPh := 0;
            if r.GridUs < 2 ** 24 - 1 then
                v.GridUs := r.GridUs + 1;
            end if;
            if r.Since0Us < TimeMsgHoldUs_c then
                v.Since0Us := r.Since0Us + 1;
            end if;
        else
            v.GridPh := r.GridPh + 1;
        end if;
        if r.TsPend = '1' then
            if r.TsPh = Pre_c - 1 then
                v.TsPh := 0;
                if r.TsUs < 2 ** 16 - 1 then
                    v.TsUs := r.TsUs + 1;
                end if;
            else
                v.TsPh := r.TsPh + 1;
            end if;
        end if;
        if r.TickPh = Pre_c - 1 then
            v.TickPh := 0;
            if r.TickUs < 2 ** 24 - 1 then
                v.TickUs := r.TickUs + 1;
            end if;
        else
            v.TickPh := r.TickPh + 1;
        end if;

        if Wk_Done = '1' then
            v.WalkDone := '1';
        end if;

        -- Tick: a rising edge after two cycles of '0', or the command of the host (BC-IF-08, BC-TK-01)
        if Cfg_TickSrc = '1' then
            Tick_v := Cmd_Tick = '1';
        else
            Tick_v := TickHist = "001";
        end if;
        Tick_v := Tick_v and Cfg_TimeSync = '1' and r.State /= Off_s;

        case r.State is

            when Off_s =>
                if Start = '1' then
                    -- First frame: number 0 without, number 1 with time synchronization (BC-FR-01, BC-TK-03)
                    v.Count    := (others => '1');
                    v.Synced   := '0';
                    v.TickSeen := '0';
                    v.TsPend   := '0';
                    v.Cut      := '0';
                    v.Since0Us := 0;
                    if Cfg_TimeSync = '1' then
                        v.NextNum := to_unsigned(1, 8);
                        v.NextIdx := 1;
                    else
                        v.NextNum := to_unsigned(0, 8);
                        v.NextIdx := 0;
                    end if;
                    v.NextTsm  := '0';
                    v.NextGrid := '0';
                    v.Late     := '0';
                    walk;
                    v.State    := Walk_s;
                end if;

            when Walk_s =>
                -- First frame after the start, or the frame after a tick time-out: due when the walk is complete;
                -- the grid starts there. Frame 0 of a tick is due at its delay (below)
                if v.WalkDone = '1' and r.TsPend = '0' then
                    v.GridPh   := 0;
                    v.GridUs   := 0;
                    v.FsWait   := 0;
                    v.State    := Due_s;
                    v.WalkNext := '0';
                end if;

            when Due_s =>
                -- The frame is due; Fs_Req is set while in this state and the walk is complete
                if v.WalkDone = '1' and r.FsWait <= FsLat_c then
                    v.FsWait := r.FsWait + 1;
                end if;
                if Fs_Go = '1' then
                    -- Late when the walk or the sequencer held the frame start back (BC-FR-08, BC-LA-03)
                    v.EvLate := r.Late or toSl(r.FsWait > FsLat_c);
                    v.Late   := '0';
                    v.Num    := r.NextNum;
                    v.Idx    := r.NextIdx;
                    v.Count  := r.Count + 1;
                    v.Cut    := '0';
                    if r.NextTsm = '1' then
                        v.Synced   := '1';
                        v.Since0Us := 0;
                    end if;
                    v.State := Run_s;
                elsif r.NextGrid = '1' and r.GridUs >= D_v - L_v then
                    -- The synchronization message could not start until the latch window of this frame: the frame is
                    -- skipped (BC-TM-04)
                    v.EvLate := '1';
                    v.Num    := r.NextNum;
                    v.Idx    := r.NextIdx;
                    v.Count  := r.Count + 1;
                    v.State  := Run_s;
                end if;

            when Run_s =>
                -- Next frame on the grid: latch window, then the nominal start (BC-FR-08)
                v.NextGrid := not (r.Synced and toSl(r.Idx >= N_v - 1));
                if v.NextGrid = '1' then
                    -- Also after a frame skipped at the start of its latch window (Due_s)
                    if UsTick_v and r.GridUs + 1 >= D_v - L_v and r.WalkNext = '0' then
                        nextFrame;
                        walk;
                        v.WalkNext := '1';
                    end if;
                    if UsTick_v and r.GridUs + 1 >= D_v then
                        -- Nominal start of the next frame: the grid goes on from here
                        v.GridUs   := 0;
                        v.FsWait   := 0;
                        v.Late     := not v.WalkDone;
                        v.State    := Due_s;
                        v.WalkNext := '0';
                    end if;
                elsif r.TickLate = '1' and r.GridUs >= D_v then
                    -- Last frame of a synchronized cycle without a tick: the frames continue (BC-TK-04)
                    nextFrame;
                    v.Synced := '0';
                    walk;
                    v.State  := Walk_s;
                end if;

            -- coverage off
            when others =>
                v.State := Off_s;
            -- coverage on

        end case;

        -- Missing tick: one event per tick time-out without a tick (BC-TK-04); the last frame of the cycle ends
        if r.TickSeen = '1' and r.TickUs >= maximum(D_v, to_integer(unsigned(Cfg_TickTimeout))) and
           r.State /= Off_s then
            v.EvMissing := '1';
            v.TickLate  := '1';
            v.TickUs    := 0;
            v.TickPh    := 0;
        end if;
        if r.State = Walk_s then
            v.TickLate := '0';
        end if;

        -- Tick: cut the cycle, latch walk of frame 0, frame 0 after the delay (BC-TK-02, BC-TK-05)
        if Tick_v then
            if r.TsPend = '1' then
                v.EvEarly := '1';
            else
                if r.Synced = '1' and r.Idx < N_v - 1 then
                    v.EvEarly := '1';
                end if;
                v.TsPend   := '1';
                v.TsPh     := 0;
                v.TsUs     := 0;
                v.TickSeen := '1';
                v.TickLate := '0';
                v.TickPh   := 0;
                v.TickUs   := 0;
                v.Cut      := '1';
                v.NextNum  := (others => '0');
                v.NextIdx  := 0;
                v.NextTsm  := '1';
                v.NextGrid := '0';
                v.Late     := '0';
                walk;
                v.State    := Walk_s;
            end if;
        end if;
        if r.TsPend = '1' and r.State = Walk_s and r.TsUs >= to_integer(unsigned(Cfg_TsDelay)) and r.TsPh = 0 then
            -- Frame 0 is due: the grid of the cycle starts at the nominal time, also when the walk is not complete
            v.TsPend   := '0';
            v.GridPh   := 0;
            v.GridUs   := 0;
            v.FsWait   := 0;
            v.Late     := not v.WalkDone;
            v.State    := Due_s;
            v.WalkNext := '0';
        end if;
        -- Guard: cycles to the start of the latch window of the current frame (section 5.5)
        if r.State /= Run_s or r.Cut = '1' or Tick_v then
            v.Guard := (others => '0');
        else
            if v.NextGrid = '1' then
                End_v := D_v;
            elsif r.TickLate = '1' then
                End_v := maximum(D_v, r.GridUs);
            else
                -- Last frame of a synchronized cycle: its latest end is the tick time-out, not before D (BC-TK-04)
                End_v := maximum(D_v, r.GridUs + maximum(D_v, to_integer(unsigned(Cfg_TickTimeout))) - r.TickUs);
            end if;
            if End_v > r.GridUs + L_v then
                Prod_v := to_unsigned(End_v - L_v - r.GridUs, 26) * to_unsigned(Pre_c, 9);
                Rem_v  := Prod_v(29 downto 0) - to_unsigned(r.GridPh + 1, 30);
                if Prod_v(34 downto 30) /= 0 then
                    Rem_v := (others => '1');
                end if;
            else
                Rem_v := (others => '0');
            end if;
            v.Guard := Rem_v;
        end if;

        -- Inactive: everything off (BC-RO-02)
        if Active = '0' then
            v.State  := Off_s;
            v.TsPend := '0';
            v.Guard  := (others => '0');
        end if;

        r_next <= v;
    end process;

    -- Outputs
    Wk_Start        <= r.WalkReq;
    Wk_Idx          <= std_logic_vector(to_unsigned(r.NextIdx, 8));
    Fs_Req          <= '1' when r.State = Due_s and r.WalkDone = '1' and Active = '1' else '0';
    Fs_Tsm          <= r.NextTsm;
    Fs_Num          <= std_logic_vector(r.NextNum);
    Fs_Idx          <= std_logic_vector(to_unsigned(r.NextIdx, 8));
    Guard_Cycles    <= r.Guard;
    Ev_Late         <= r.EvLate;
    Ev_TickMissing  <= r.EvMissing;
    Ev_TickEarly    <= r.EvEarly;
    Stat_FrameNum   <= std_logic_vector(r.Num);
    Stat_FrameCount <= std_logic_vector(r.Count);
    Stat_Running    <= '1' when r.State /= Off_s else '0';

    -- Time message window (ECSS 8.2.1.1e): frame index at most N-2 and 10 ms after the start of frame 0
    Fs_TmOk <= '1' when r.Since0Us >= TimeMsgHoldUs_c and r.Idx <= to_integer(unsigned(Cfg_Frames)) - 2 else '0';

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r        <= r_next;
            TickHist <= TickHist(1 downto 0) & TickSync(0);
            if Rst = '1' then
                r.State     <= Off_s;
                r.GridPh    <= 0;
                r.GridUs    <= 0;
                r.TsPend    <= '0';
                r.TsPh      <= 0;
                r.TsUs      <= 0;
                r.TickSeen  <= '0';
                r.TickLate  <= '0';
                r.TickPh    <= 0;
                r.TickUs    <= 0;
                r.Since0Us  <= 0;
                r.Synced    <= '0';
                r.Cut       <= '0';
                r.Num       <= (others => '0');
                r.Idx       <= 0;
                r.NextNum   <= (others => '0');
                r.NextIdx   <= 0;
                r.NextTsm   <= '0';
                r.NextGrid  <= '0';
                r.WalkDone  <= '0';
                r.WalkReq   <= '0';
                r.WalkNext  <= '0';
                r.Late      <= '0';
                r.FsWait    <= 0;
                r.Count     <= (others => '0');
                r.Guard     <= (others => '0');
                r.EvLate    <= '0';
                r.EvMissing <= '0';
                r.EvEarly   <= '0';
                TickHist    <= (others => '1');
            end if;
        end if;
    end process;

    -- Tick input: triplicated synchroniser (BC-IF-08)
    i_tick : entity olo.olo_intf_sync
        generic map (
            Width_g      => 1,
            RstLevel_g   => '0',
            SyncStages_g => SyncStages_g,
            SyncTmr_g    => true
        )
        port map (
            Clk          => Clk,
            Rst          => Rst,
            DataAsync(0) => Bc_TimeTick,
            DataSync     => TickSync
        );

end architecture;
