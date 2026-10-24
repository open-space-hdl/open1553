---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- MIL-STD-1553B bus model for the Open1553 testbenches: word, fault and timing types and the protected
-- type of the control object of the model o1553_tb_bus (transmit queues, waveform parameters, echo of
-- the own transmission with faults, logs of the words sent by the model and of the words decoded from
-- the outputs of the core). The object itself is in o1553_tb_bus_var_pkg.
--
-- The model is written from MIL-STD-1553B (4.3.3, 4.4.1, 4.5.2.1.2.1) independently of the RTL and
-- works in continuous time. What it does not reproduce: the analogue waveform (amplitude, rise time,
-- noise), only the line states after the receiver comparators of a transceiver; collisions of two
-- transmitters are neither modelled nor detected (the receiver outputs are the OR of the words of the
-- model and the echo).
--
-- Documentation: hdl/o1553_codec/docs/verification_plan.md (section 1)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;
    use ieee.math_real.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_tb_bus_pkg is

    -- Faults of a word sent by the model
    type TbFault_t is (
        TbFaultNone,      -- correct word
        TbFaultSyncHalf,  -- second half of the sync lasts FaultTime instead of 1.5 bit times
        TbFaultSyncFirst, -- first half of the sync lasts FaultTime instead of 1.5 bit times
        TbFaultSyncBoth,  -- first half of the sync lasts FaultTime, the second half FaultTime2
        TbFaultMissMid,   -- bit FaultBit (0 to 16, 16 = parity) has no mid-bit transition
        TbFaultShiftMid,  -- the mid-bit transition of bit FaultBit is shifted by FaultTime
        TbFaultShort,     -- only the first FaultBit bits (0 to 16) are sent, then the line is idle
        TbFaultExtra,     -- FaultBit bits follow the parity bit (alternating one and zero)
        TbFaultParity,    -- even parity
        TbFaultNoSync,    -- the 17 bits are sent without a sync
        TbFaultNoWord     -- no word: the line stays idle for FaultTime (to carry a glitch)
    );

    -- Deviation of the zero crossings with respect to the previous zero crossing (MIL 4.5.2.1.2.1)
    type TbJitter_t is (
        TbJitNone,        -- ideal crossings
        TbJitRandom,      -- uniform within +/- amplitude
        TbJitAlternate,   -- +amplitude and -amplitude alternately on successive intervals
        TbJitStretchSync, -- +amplitude on every sync half, -amplitude on the interval after it
        TbJitShrinkSync   -- -amplitude on every sync half, +amplitude on the interval after it
    );

    type TbWord_t is record
        Sync        : std_logic;                     -- '1' command/status sync, '0' data sync
        Data        : std_logic_vector(15 downto 0); -- bit 15 sent first
        Gap         : time;                          -- from the end of the previous model word to the start
        StartAt     : time;                          -- absolute start of the sync (0 ns: use Gap)
        Fault       : TbFault_t;
        FaultBit    : natural;
        FaultTime   : time;
        FaultTime2  : time;
        GlitchAt    : time;                          -- glitch after the start of the word (negative: none)
        GlitchLen   : time;
        GlitchLevel : integer range -1 to 1;         -- 1 positive, -1 negative, 0 zero
    end record;

    -- Word of the model; gap 0 ns = contiguous with the word before
    function tbWord (
        sync : std_logic;
        data : std_logic_vector(15 downto 0);
        gap  : time := 0 ns) return TbWord_t;

    -- Log entry of a word: sent by the model, or decoded from the outputs of the core
    type TbLog_t is record
        Sync     : std_logic;
        Data     : std_logic_vector(15 downto 0);
        Valid    : boolean; -- decoded outputs: sync, Manchester code, 17 bits and odd parity correct
        TStart   : time;    -- start of the sync
        TMidSync : time;    -- mid-sync zero crossing
        TRef     : time;    -- mid-bit zero crossing of the parity bit (reference crossing)
        TEnd     : time;    -- end of the parity bit
        Index    : natural; -- position in the transmission (decoded outputs)
    end record;

    constant TbLogInit_c : TbLog_t := (Sync => '0', Data => x"0000", Valid => false, TStart => 0 ns,
                                       TMidSync => 0 ns, TRef => 0 ns, TEnd => 0 ns, Index => 0);

    -- Transmission of the core: interval of Bus_TxInh = '0' and its number of complete words
    type TbTxn_t is record
        TStart : time;
        TEnd   : time;
        Words  : natural;
    end record;

    -- Fault of the echo of the own transmission: in word Word of the next transmission. FlipBit inverts bit
    -- Bit (0 = first data bit, the parity is then wrong), FlipTwoBits the bits Bit and Bit + 1 (valid word with
    -- other data), Parity the parity bit, Sync the sync (valid word of the other sync type), Drop the whole word
    type TbEchoFault_t is (TbEchoNone, TbEchoFlipBit, TbEchoFlipTwoBits, TbEchoParity, TbEchoSync, TbEchoDrop);

    constant TbQueue_c  : positive := 256;
    constant TbLog_c    : positive := 2048;
    constant TbTxnLog_c : positive := 1024;

    type TbWordArr_t is array (0 to TbQueue_c - 1) of TbWord_t;

    type TbLogArr_t is array (0 to TbLog_c - 1) of TbLog_t;

    type TbTxnArr_t is array (0 to TbTxnLog_c - 1) of TbTxn_t;

    type TbBus_t is protected

        -- Transmit queue of the model per bus
        procedure txPush (
            b    : natural;
            word : TbWord_t);

        impure function txCount (b : natural) return natural;
        impure function txPeek (b : natural) return TbWord_t;

        -- Removes the head of the queue (a procedure: an optimising simulator may skip a function call whose
        -- result is not used)
        procedure txDrop (b : natural);

        -- The generator of a bus is sending a word
        procedure setBusy (
            b    : natural;
            busy : boolean);

        impure function isIdle (b : natural) return boolean;

        -- Seeds of the random deviations of both buses (kept by clear)
        procedure setSeed (seed : positive);

        -- Waveform parameters
        procedure setHalfBit (
            b : natural;
            t : time);

        impure function getHalfBit (b : natural) return time;

        procedure setJitter (
            b    : natural;
            mode : TbJitter_t;
            amp  : time);

        impure function getJitterMode (b : natural) return TbJitter_t;
        impure function getJitterAmp (b : natural) return time;

        -- Uniform deviation within +/- the amplitude (TbJitRandom)
        impure function randomDeviation (b : natural) return time;

        procedure setZeroWindow (
            b : natural;
            t : time);

        impure function getZeroWindow (b : natural) return time;

        -- Echo of the own transmission of the core to the receiver outputs
        procedure setEcho (
            b      : natural;
            enable : boolean;
            delay  : time);

        impure function getEchoEnable (b : natural) return boolean;
        impure function getEchoDelay (b : natural) return time;

        procedure setEchoFault (
            b      : natural;
            fault  : TbEchoFault_t;
            word   : natural;
            bitIdx : natural);

        impure function getEchoFault (b : natural) return TbEchoFault_t;
        impure function getEchoFaultWord (b : natural) return natural;
        impure function getEchoFaultBit (b : natural) return natural;

        -- Words sent by the model
        procedure sentPush (
            b     : natural;
            entry : TbLog_t);

        impure function sentCount (b : natural) return natural;

        impure function sentGet (
            b : natural;
            i : natural) return TbLog_t;

        -- Words decoded from the outputs of the core
        procedure rxPush (
            b     : natural;
            entry : TbLog_t);

        impure function rxCount (b : natural) return natural;

        impure function rxGet (
            b : natural;
            i : natural) return TbLog_t;

        -- Transmissions of the core
        procedure txnPush (
            b     : natural;
            entry : TbTxn_t);

        impure function txnCount (b : natural) return natural;

        impure function txnGet (
            b : natural;
            i : natural) return TbTxn_t;

        -- Clears queues, logs and faults of both buses and restores the default waveform
        procedure clear;

    end protected;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_tb_bus_pkg is

    function tbWord (
        sync : std_logic;
        data : std_logic_vector(15 downto 0);
        gap  : time := 0 ns) return TbWord_t is
    begin
        return (Sync => sync, Data => data, Gap => gap, StartAt => 0 ns, Fault => TbFaultNone, FaultBit => 0,
                FaultTime => 0 ns, FaultTime2 => 0 ns, GlitchAt => -1 ns, GlitchLen => 0 ns, GlitchLevel => 0);
    end function;

    type TbBus_t is protected body

        type QueueArr_t is array (0 to 1) of TbWordArr_t;

        type LogArr2_t is array (0 to 1) of TbLogArr_t;

        type TxnArr2_t is array (0 to 1) of TbTxnArr_t;

        type NatArr_t is array (0 to 1) of natural;

        type TimeArr_t is array (0 to 1) of time;

        type BoolArr_t is array (0 to 1) of boolean;

        type JitArr_t is array (0 to 1) of TbJitter_t;

        type EchoArr_t is array (0 to 1) of TbEchoFault_t;

        type PosArr_t is array (0 to 1) of positive;

        variable Queue_v   : QueueArr_t;
        variable Head_v    : NatArr_t  := (0, 0);
        variable Count_v   : NatArr_t  := (0, 0);
        variable Busy_v    : BoolArr_t := (false, false);
        variable Half_v    : TimeArr_t := (500 ns, 500 ns);
        variable JitMode_v : JitArr_t  := (TbJitNone, TbJitNone);
        variable JitAmp_v  : TimeArr_t := (0 ns, 0 ns);
        variable Seed1_v   : PosArr_t  := (17, 4711);
        variable Seed2_v   : PosArr_t  := (991, 31337);
        variable Zero_v    : TimeArr_t := (0 ns, 0 ns);
        variable EchoEn_v  : BoolArr_t := (false, false);
        variable EchoDel_v : TimeArr_t := (400 ns, 400 ns);
        variable EFault_v  : EchoArr_t := (TbEchoNone, TbEchoNone);
        variable EWord_v   : NatArr_t  := (0, 0);
        variable EBit_v    : NatArr_t  := (0, 0);
        variable Sent_v    : LogArr2_t;
        variable SentCnt_v : NatArr_t  := (0, 0);
        variable Rx_v      : LogArr2_t;
        variable RxCnt_v   : NatArr_t  := (0, 0);
        variable Txn_v     : TxnArr2_t;
        variable TxnCnt_v  : NatArr_t  := (0, 0);

        procedure txPush (
            b    : natural;
            word : TbWord_t) is
        begin
            assert Count_v(b) < TbQueue_c
                report "o1553_tb_bus: transmit queue full"
                severity failure;
            Queue_v(b)((Head_v(b) + Count_v(b)) mod TbQueue_c) := word;
            Count_v(b)                                         := Count_v(b) + 1;
        end procedure;

        impure function txCount (b : natural) return natural is
        begin
            return Count_v(b);
        end function;

        impure function txPeek (b : natural) return TbWord_t is
        begin
            return Queue_v(b)(Head_v(b));
        end function;

        procedure txDrop (b : natural) is
        begin
            if Count_v(b) > 0 then
                Head_v(b)  := (Head_v(b) + 1) mod TbQueue_c;
                Count_v(b) := Count_v(b) - 1;
            end if;
        end procedure;

        procedure setBusy (
            b    : natural;
            busy : boolean) is
        begin
            Busy_v(b) := busy;
        end procedure;

        impure function isIdle (b : natural) return boolean is
        begin
            return Count_v(b) = 0 and not Busy_v(b);
        end function;

        procedure setSeed (seed : positive) is
        begin
            Seed1_v := (seed,
                        seed + 101);
            Seed2_v := (seed + 7919,
                        seed + 15485);
        end procedure;

        procedure setHalfBit (
            b : natural;
            t : time) is
        begin
            Half_v(b) := t;
        end procedure;

        impure function getHalfBit (b : natural) return time is
        begin
            return Half_v(b);
        end function;

        procedure setJitter (
            b    : natural;
            mode : TbJitter_t;
            amp  : time) is
        begin
            JitMode_v(b) := mode;
            JitAmp_v(b)  := amp;
        end procedure;

        impure function getJitterMode (b : natural) return TbJitter_t is
        begin
            return JitMode_v(b);
        end function;

        impure function getJitterAmp (b : natural) return time is
        begin
            return JitAmp_v(b);
        end function;

        impure function randomDeviation (b : natural) return time is
            variable R_v  : real;
            variable S1_v : positive := Seed1_v(b);
            variable S2_v : positive := Seed2_v(b);
        begin
            uniform(S1_v, S2_v, R_v);
            Seed1_v(b) := S1_v;
            Seed2_v(b) := S2_v;
            return (2.0 * R_v - 1.0) * JitAmp_v(b);
        end function;

        procedure setZeroWindow (
            b : natural;
            t : time) is
        begin
            Zero_v(b) := t;
        end procedure;

        impure function getZeroWindow (b : natural) return time is
        begin
            return Zero_v(b);
        end function;

        procedure setEcho (
            b      : natural;
            enable : boolean;
            delay  : time) is
        begin
            EchoEn_v(b)  := enable;
            EchoDel_v(b) := delay;
        end procedure;

        impure function getEchoEnable (b : natural) return boolean is
        begin
            return EchoEn_v(b);
        end function;

        impure function getEchoDelay (b : natural) return time is
        begin
            return EchoDel_v(b);
        end function;

        procedure setEchoFault (
            b      : natural;
            fault  : TbEchoFault_t;
            word   : natural;
            bitIdx : natural) is
        begin
            EFault_v(b) := fault;
            EWord_v(b)  := word;
            EBit_v(b)   := bitIdx;
        end procedure;

        impure function getEchoFault (b : natural) return TbEchoFault_t is
        begin
            return EFault_v(b);
        end function;

        impure function getEchoFaultWord (b : natural) return natural is
        begin
            return EWord_v(b);
        end function;

        impure function getEchoFaultBit (b : natural) return natural is
        begin
            return EBit_v(b);
        end function;

        procedure sentPush (
            b     : natural;
            entry : TbLog_t) is
        begin
            assert SentCnt_v(b) < TbLog_c
                report "o1553_tb_bus: log of sent words full"
                severity failure;
            Sent_v(b)(SentCnt_v(b)) := entry;
            SentCnt_v(b)            := SentCnt_v(b) + 1;
        end procedure;

        impure function sentCount (b : natural) return natural is
        begin
            return SentCnt_v(b);
        end function;

        impure function sentGet (
            b : natural;
            i : natural) return TbLog_t is
        begin
            return Sent_v(b)(i);
        end function;

        procedure rxPush (
            b     : natural;
            entry : TbLog_t) is
        begin
            assert RxCnt_v(b) < TbLog_c
                report "o1553_tb_bus: log of decoded words full"
                severity failure;
            Rx_v(b)(RxCnt_v(b)) := entry;
            RxCnt_v(b)          := RxCnt_v(b) + 1;
        end procedure;

        impure function rxCount (b : natural) return natural is
        begin
            return RxCnt_v(b);
        end function;

        impure function rxGet (
            b : natural;
            i : natural) return TbLog_t is
        begin
            return Rx_v(b)(i);
        end function;

        procedure txnPush (
            b     : natural;
            entry : TbTxn_t) is
        begin
            assert TxnCnt_v(b) < TbTxnLog_c
                report "o1553_tb_bus: log of transmissions full"
                severity failure;
            Txn_v(b)(TxnCnt_v(b)) := entry;
            TxnCnt_v(b)           := TxnCnt_v(b) + 1;
        end procedure;

        impure function txnCount (b : natural) return natural is
        begin
            return TxnCnt_v(b);
        end function;

        impure function txnGet (
            b : natural;
            i : natural) return TbTxn_t is
        begin
            return Txn_v(b)(i);
        end function;

        procedure clear is
        begin

            for b in 0 to 1 loop
                Head_v(b)    := 0;
                Count_v(b)   := 0;
                Half_v(b)    := 500 ns;
                JitMode_v(b) := TbJitNone;
                JitAmp_v(b)  := 0 ns;
                Zero_v(b)    := 0 ns;
                EchoEn_v(b)  := false;
                EFault_v(b)  := TbEchoNone;
                SentCnt_v(b) := 0;
                RxCnt_v(b)   := 0;
                TxnCnt_v(b)  := 0;
            end loop;

        end procedure;

    end protected body;

end package body;
