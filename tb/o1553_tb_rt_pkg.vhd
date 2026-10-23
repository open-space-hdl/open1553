---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Remote terminal model for the Open1553 testbenches: fault and message types and the protected type
-- of the control object of the model o1553_tb_rt (the remote terminals 0 to 30 with their status
-- conditions, buffers, response times and faults, and the log of the messages the model saw). The
-- object itself is in o1553_tb_rt_var_pkg.
--
-- The model is written from MIL-STD-1553B (4.3.3.5.1.7, 4.3.3.5.3, 4.3.3.5.4, 4.3.3.6, 4.3.3.8, 4.4.3,
-- 30.7, 30.9) independently of the RTL. It answers the commands that the bus model o1553_tb_bus
-- decodes from the transmit outputs of the core and sends its words through the transmit queues of
-- the bus model. What it does not reproduce: superseding commands, illegal command tables (a fault
-- makes a command illegal), the RT address straps and anything below the word level of the bus model.
--
-- Documentation: hdl/o1553_bc/docs/verification_plan.md (sections 1 and 8)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_tb_bus_pkg.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_tb_rt_pkg is

    -- Faults of the response of a remote terminal
    type TbRtFault_t is (
        TbRtNone,       -- correct response
        TbRtNoResp,     -- no response
        TbRtRespTime,   -- response time FaultTime instead of the configured one
        TbRtAddress,    -- status word with the address Arg
        TbRtWord,       -- word Arg of the response (0 = status word) with the fault WordFault, FaultBit, FaultTime
        TbRtSync,       -- word Arg of the response with the other sync type
        TbRtCountLow,   -- one data word less than the word count
        TbRtCountHigh,  -- one data word more than the word count
        TbRtGap,        -- a gap of FaultTime before data word Arg (1 = the first data word)
        TbRtStatusOnly, -- the status word without its data words
        TbRtIllegal     -- illegal command: status word with the message error bit, no data words
    );

    type TbRtFaultCfg_t is record
        Kind      : TbRtFault_t;
        Arg       : natural;
        WordFault : TbFault_t;
        FaultBit  : natural;
        FaultTime : time;
        Count     : natural; -- messages the fault applies to; 0 = every message
    end record;

    constant TbRtNoFault_c : TbRtFaultCfg_t := (Kind => TbRtNone, Arg => 0, WordFault => TbFaultNone, FaultBit => 0,
                                                FaultTime => 0 ns, Count => 0);

    -- Error the model found in the words of the bus controller
    type TbRtErr_t is (
        TbRtErrNone,      -- message correct
        TbRtErrInvalid,   -- a word not valid (sync, Manchester code, bit count, parity)
        TbRtErrSync,      -- a data word with the command sync, or a command with the data sync
        TbRtErrCountLow,  -- fewer data words than the word count
        TbRtErrCountHigh, -- more words than the format has
        TbRtErrRtToRt     -- RT to RT: the data of the transmitting terminal missing, late or wrong
    );

    -- Message seen by the model: one transmission of the core on one bus
    type TbRtMsg_t is record
        BusIdx    : natural;
        Cmd1      : std_logic_vector(15 downto 0);
        Cmd2      : std_logic_vector(15 downto 0); -- transmit command of an RT to RT transfer, otherwise 0
        RtToRt    : boolean;
        Words     : natural;                       -- words of the transmission of the core
        TCmdRef   : time;                          -- reference crossing of the first word
        TLastRef  : time;                          -- reference crossing of the last word
        Err       : TbRtErr_t;                     -- error of the words of the core (receiving terminal)
        Resp      : boolean;                       -- a status word was sent (the transmitting terminal of RT to RT)
        Status    : std_logic_vector(15 downto 0);
        TMidSync  : time;                          -- planned mid-sync crossing of that status word
        Resp2     : boolean;                       -- RT to RT: the receiving terminal sent its status word
        Status2   : std_logic_vector(15 downto 0);
        TMidSync2 : time;
        ModeData  : std_logic_vector(15 downto 0); -- data word of a mode command, received or sent
    end record;

    constant TbRtMsgInit_c : TbRtMsg_t := (BusIdx => 0, Cmd1 => x"0000", Cmd2 => x"0000", RtToRt => false, Words => 0,
                                           TCmdRef => 0 ns, TLastRef => 0 ns, Err => TbRtErrNone, Resp => false,
                                           Status => x"0000", TMidSync => 0 ns, Resp2 => false, Status2 => x"0000",
                                           TMidSync2 => 0 ns, ModeData => x"0000");

    -- Words returned by the control object have a constrained subtype (QuestaSim, unconstrained function results)
    subtype TbRtWord_t is std_logic_vector(15 downto 0);

    constant TbRtLog_c : positive := 1024;

    type TbRtMsgArr_t is array (0 to TbRtLog_c - 1) of TbRtMsg_t;

    type TbRtFaultArr_t is array (0 to 30) of TbRtFaultCfg_t;

    -- Data words of a terminal: (T/R, subaddress, word)
    type TbRtBuf_t is array (0 to 2 * 32 * 32 - 1) of std_logic_vector(15 downto 0);

    type TbRt_t is protected

        -- Configuration of terminal rt (0 to 30)
        procedure setPresent (
            rt      : natural;
            present : boolean);

        impure function isPresent (rt : natural) return boolean;

        -- Response time: reference crossing of the last word to the mid-sync crossing of the status word
        procedure setRespTime (
            rt : natural;
            t  : time);

        impure function getRespTime (rt : natural) return time;

        -- Status word bits from conditions: instrumentation (9), service request (8), reserved (7 to 5), busy (3),
        -- subsystem flag (2), terminal flag (0); the other bits of the argument are ignored
        procedure setStatusBits (
            rt   : natural;
            bits : std_logic_vector(15 downto 0));

        impure function getStatusBits (rt : natural) return TbRtWord_t;

        -- Dynamic bus control: the terminal accepts the offer of mode code 0
        procedure setAcceptControl (
            rt     : natural;
            accept : boolean);

        impure function getAcceptControl (rt : natural) return boolean;

        procedure setBroadcast (
            rt     : natural;
            enable : boolean);

        impure function getBroadcast (rt : natural) return boolean;

        procedure setVector (
            rt   : natural;
            word : std_logic_vector(15 downto 0));

        impure function getVector (rt : natural) return TbRtWord_t;

        procedure setBitWord (
            rt   : natural;
            word : std_logic_vector(15 downto 0));

        impure function getBitWord (rt : natural) return TbRtWord_t;

        -- Data wrap-around: subaddress 30 transmits the words received on subaddress 30 (default on)
        procedure setWrap (
            rt     : natural;
            enable : boolean);

        impure function getWrap (rt : natural) return boolean;

        -- Faults
        procedure setFault (
            rt    : natural;
            fault : TbRtFaultCfg_t);

        impure function getFault (rt : natural) return TbRtFaultCfg_t;

        -- Counts one use of the fault of rt; a fault with a count ends after its last use
        procedure useFault (rt : natural);

        -- Buffers: tr = '1' transmit, '0' receive; word 0 to 31
        procedure setWord (
            rt   : natural;
            tr   : std_logic;
            sa   : natural;
            w    : natural;
            data : std_logic_vector(15 downto 0));

        impure function getWord (
            rt : natural;
            tr : std_logic;
            sa : natural;
            w  : natural) return TbRtWord_t;

        -- State of the terminal kept by the model (MIL 4.3.3.5.3, 4.3.3.5.4)
        procedure setMe (
            rt : natural;
            me : std_logic);

        impure function getMe (rt : natural) return std_logic;

        procedure setBcr (
            rt  : natural;
            bcr : std_logic);

        impure function getBcr (rt : natural) return std_logic;

        procedure setLastCmd (
            rt  : natural;
            cmd : std_logic_vector(15 downto 0));

        impure function getLastCmd (rt : natural) return TbRtWord_t;

        procedure setTfInhibit (
            rt      : natural;
            inhibit : boolean);

        impure function getTfInhibit (rt : natural) return boolean;

        -- Transmitter of bus b of terminal rt shut down (mode codes 4, 5, 20, 21)
        procedure setShutdown (
            rt   : natural;
            b    : natural;
            down : boolean);

        impure function getShutdown (
            rt : natural;
            b  : natural) return boolean;

        -- Reset of the terminal state (mode code 8): message error, broadcast received, terminal flag inhibit,
        -- shutdowns; the configuration and the buffers are kept
        procedure resetTerminal (rt : natural);

        -- Log of the messages
        procedure msgPush (msg : TbRtMsg_t);

        impure function msgCount return natural;
        impure function msgGet (i : natural) return TbRtMsg_t;

        -- Clears the configuration, faults, buffers, state and log of all terminals
        procedure clear;

    end protected;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_tb_rt_pkg is

    type TbRt_t is protected body

        type BoolArr_t is array (0 to 30) of boolean;

        type TimeArr_t is array (0 to 30) of time;

        type WordArr_t is array (0 to 30) of std_logic_vector(15 downto 0);

        type BitArr_t is array (0 to 30) of std_logic;

        type ShutArr_t is array (0 to 61) of boolean;

        type BufArr_t is array (0 to 30) of TbRtBuf_t;

        constant StatusMask_c : std_logic_vector(15 downto 0) := x"03ED";

        variable Present_v : BoolArr_t      := (others => false);
        variable Resp_v    : TimeArr_t      := (others => 8 us);
        variable Bits_v    : WordArr_t      := (others => x"0000");
        variable Accept_v  : BoolArr_t      := (others => false);
        variable Bcst_v    : BoolArr_t      := (others => true);
        variable Vector_v  : WordArr_t      := (others => x"0000");
        variable BitW_v    : WordArr_t      := (others => x"0000");
        variable Wrap_v    : BoolArr_t      := (others => true);
        variable Fault_v   : TbRtFaultArr_t := (others => TbRtNoFault_c);
        variable Buf_v     : BufArr_t       := (others => (others => x"0000"));
        variable Me_v      : BitArr_t       := (others => '0');
        variable Bcr_v     : BitArr_t       := (others => '0');
        variable LastCmd_v : WordArr_t      := (others => x"0000");
        variable TfInh_v   : BoolArr_t      := (others => false);
        variable Shut_v    : ShutArr_t      := (others => false);
        variable Log_v     : TbRtMsgArr_t;
        variable LogCnt_v  : natural        := 0;

        procedure setPresent (
            rt      : natural;
            present : boolean) is
        begin
            Present_v(rt) := present;
        end procedure;

        impure function isPresent (rt : natural) return boolean is
        begin
            return rt <= 30 and Present_v(rt);
        end function;

        procedure setRespTime (
            rt : natural;
            t  : time) is
        begin
            Resp_v(rt) := t;
        end procedure;

        impure function getRespTime (rt : natural) return time is
        begin
            return Resp_v(rt);
        end function;

        procedure setStatusBits (
            rt   : natural;
            bits : std_logic_vector(15 downto 0)) is
        begin
            Bits_v(rt) := bits and StatusMask_c;
        end procedure;

        impure function getStatusBits (rt : natural) return TbRtWord_t is
        begin
            return Bits_v(rt);
        end function;

        procedure setAcceptControl (
            rt     : natural;
            accept : boolean) is
        begin
            Accept_v(rt) := accept;
        end procedure;

        impure function getAcceptControl (rt : natural) return boolean is
        begin
            return Accept_v(rt);
        end function;

        procedure setBroadcast (
            rt     : natural;
            enable : boolean) is
        begin
            Bcst_v(rt) := enable;
        end procedure;

        impure function getBroadcast (rt : natural) return boolean is
        begin
            return Bcst_v(rt);
        end function;

        procedure setVector (
            rt   : natural;
            word : std_logic_vector(15 downto 0)) is
        begin
            Vector_v(rt) := word;
        end procedure;

        impure function getVector (rt : natural) return TbRtWord_t is
        begin
            return Vector_v(rt);
        end function;

        procedure setBitWord (
            rt   : natural;
            word : std_logic_vector(15 downto 0)) is
        begin
            BitW_v(rt) := word;
        end procedure;

        impure function getBitWord (rt : natural) return TbRtWord_t is
        begin
            return BitW_v(rt);
        end function;

        procedure setWrap (
            rt     : natural;
            enable : boolean) is
        begin
            Wrap_v(rt) := enable;
        end procedure;

        impure function getWrap (rt : natural) return boolean is
        begin
            return Wrap_v(rt);
        end function;

        procedure setFault (
            rt    : natural;
            fault : TbRtFaultCfg_t) is
        begin
            Fault_v(rt) := fault;
        end procedure;

        impure function getFault (rt : natural) return TbRtFaultCfg_t is
        begin
            return Fault_v(rt);
        end function;

        procedure useFault (rt : natural) is
        begin
            if Fault_v(rt).Kind /= TbRtNone and Fault_v(rt).Count > 0 then
                Fault_v(rt).Count := Fault_v(rt).Count - 1;
                if Fault_v(rt).Count = 0 then
                    Fault_v(rt) := TbRtNoFault_c;
                end if;
            end if;
        end procedure;

        procedure setWord (
            rt   : natural;
            tr   : std_logic;
            sa   : natural;
            w    : natural;
            data : std_logic_vector(15 downto 0)) is
            variable T_v : natural;
        begin
            T_v                                 := 1 when tr = '1' else 0;
            Buf_v(rt)(T_v * 1024 + sa * 32 + w) := data;
        end procedure;

        impure function getWord (
            rt : natural;
            tr : std_logic;
            sa : natural;
            w  : natural) return TbRtWord_t is
            variable T_v : natural;
        begin
            T_v := 1 when tr = '1' else 0;
            return Buf_v(rt)(T_v * 1024 + sa * 32 + w);
        end function;

        procedure setMe (
            rt : natural;
            me : std_logic) is
        begin
            Me_v(rt) := me;
        end procedure;

        impure function getMe (rt : natural) return std_logic is
        begin
            return Me_v(rt);
        end function;

        procedure setBcr (
            rt  : natural;
            bcr : std_logic) is
        begin
            Bcr_v(rt) := bcr;
        end procedure;

        impure function getBcr (rt : natural) return std_logic is
        begin
            return Bcr_v(rt);
        end function;

        procedure setLastCmd (
            rt  : natural;
            cmd : std_logic_vector(15 downto 0)) is
        begin
            LastCmd_v(rt) := cmd;
        end procedure;

        impure function getLastCmd (rt : natural) return TbRtWord_t is
        begin
            return LastCmd_v(rt);
        end function;

        procedure setTfInhibit (
            rt      : natural;
            inhibit : boolean) is
        begin
            TfInh_v(rt) := inhibit;
        end procedure;

        impure function getTfInhibit (rt : natural) return boolean is
        begin
            return TfInh_v(rt);
        end function;

        procedure setShutdown (
            rt   : natural;
            b    : natural;
            down : boolean) is
        begin
            Shut_v(2 * rt + b) := down;
        end procedure;

        impure function getShutdown (
            rt : natural;
            b  : natural) return boolean is
        begin
            return Shut_v(2 * rt + b);
        end function;

        procedure resetTerminal (rt : natural) is
        begin
            Me_v(rt)           := '0';
            Bcr_v(rt)          := '0';
            TfInh_v(rt)        := false;
            Shut_v(2 * rt)     := false;
            Shut_v(2 * rt + 1) := false;
        end procedure;

        procedure msgPush (msg : TbRtMsg_t) is
        begin
            assert LogCnt_v < TbRtLog_c
                report "o1553_tb_rt: message log full"
                severity failure;
            Log_v(LogCnt_v) := msg;
            LogCnt_v        := LogCnt_v + 1;
        end procedure;

        impure function msgCount return natural is
        begin
            return LogCnt_v;
        end function;

        impure function msgGet (i : natural) return TbRtMsg_t is
        begin
            return Log_v(i);
        end function;

        procedure clear is
        begin
            Present_v := (others => false);
            Resp_v    := (others => 8 us);
            Bits_v    := (others => x"0000");
            Accept_v  := (others => false);
            Bcst_v    := (others => true);
            Vector_v  := (others => x"0000");
            BitW_v    := (others => x"0000");
            Wrap_v    := (others => true);
            Fault_v   := (others => TbRtNoFault_c);
            Buf_v     := (others => (others => x"0000"));
            Me_v      := (others => '0');
            Bcr_v     := (others => '0');
            LastCmd_v := (others => x"0000");
            TfInh_v   := (others => false);
            Shut_v    := (others => false);
            LogCnt_v  := 0;
        end procedure;

    end protected body;

end package body;
