---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Signals between the test sequence and the harness of the o1553_codec testbench, and the protected
-- type of the event log that the harness writes (word events, transmission results, loopback errors,
-- word acceptance cycles).
--
-- Documentation: hdl/o1553_codec/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_codec_tb_pkg is

    -- Clock (harness) and reset (test sequence)
    signal TbClk : std_logic := '0';
    signal TbRst : std_logic := '1';

    -- Inputs of the codec, driven by the test sequence
    signal TbCfgBusEn : std_logic_vector(1 downto 0)  := "11";
    signal TbCfgMonEn : std_logic                     := '0';
    signal TbTxValid  : std_logic                     := '0';
    signal TbTxSync   : std_logic                     := '0';
    signal TbTxData   : std_logic_vector(15 downto 0) := (others => '0');
    signal TbTxLast   : std_logic                     := '0';
    signal TbTxBus    : std_logic                     := '0';
    signal TbTxAbort  : std_logic                     := '0';
    signal TbSdSet    : std_logic_vector(1 downto 0)  := "00";
    signal TbSdClr    : std_logic_vector(1 downto 0)  := "00";
    signal TbFsClr    : std_logic_vector(1 downto 0)  := "00";
    -- Both receiver outputs of a bus forced to '1' (a faulty transceiver), ORed with the outputs of the model
    signal TbRxBoth   : std_logic_vector(1 downto 0) := "00";

    -- Outputs of the codec, driven through the harness
    signal TbBusTxP   : std_logic_vector(1 downto 0);
    signal TbBusTxN   : std_logic_vector(1 downto 0);
    signal TbBusTxInh : std_logic_vector(1 downto 0);
    signal TbBusRxEn  : std_logic_vector(1 downto 0);
    signal TbBusRxP   : std_logic_vector(1 downto 0);
    signal TbBusRxN   : std_logic_vector(1 downto 0);
    signal TbTxReady  : std_logic;
    signal TbTxBusy   : std_logic;
    signal TbTxDone   : std_logic;
    signal TbTxResult : std_logic_vector(1 downto 0);
    signal TbTxSupp   : std_logic;
    signal TbRxValid  : std_logic_vector(1 downto 0);
    signal TbRxSync   : std_logic_vector(1 downto 0);
    signal TbRxData   : std_logic_vector(31 downto 0);
    signal TbRxError  : std_logic_vector(5 downto 0);
    signal TbRxContig : std_logic_vector(1 downto 0);
    signal TbRxGap    : std_logic_vector(31 downto 0);
    signal TbRxOwn    : std_logic_vector(1 downto 0);
    signal TbRxActive : std_logic_vector(1 downto 0);
    signal TbRxNoWord : std_logic_vector(1 downto 0);
    signal TbRxNoLen  : std_logic_vector(31 downto 0);
    signal TbStatTxEn : std_logic_vector(1 downto 0);
    signal TbStatShut : std_logic_vector(1 downto 0);
    signal TbStatFs   : std_logic_vector(1 downto 0);
    signal TbMonError : std_logic_vector(1 downto 0);

    -- Word event of a bus; T is the clock edge at which the event register of the codec was set
    type RxEv_t is record
        T      : time;
        Sync   : std_logic;
        Data   : std_logic_vector(15 downto 0);
        Err    : std_logic_vector(2 downto 0);
        Contig : std_logic;
        Gap    : natural;
        Own    : std_logic;
    end record;

    -- Line activity without a word of a bus (CD-DE-14); T as for a word event, Len its count of cycles
    type NoWordEv_t is record
        T   : time;
        Len : natural;
    end record;

    -- Transmission result
    type TxEv_t is record
        T      : time;
        Result : std_logic_vector(1 downto 0);
        Supp   : std_logic;
    end record;

    -- Word of the transmit stream
    type TxWord_t is record
        Sync : std_logic;
        Data : std_logic_vector(15 downto 0);
    end record;

    type TxWordArr_t is array (natural range <>) of TxWord_t;

    constant EvMax_c : positive := 4096;

    type RxEvArr_t is array (0 to EvMax_c - 1) of RxEv_t;

    type TxEvArr_t is array (0 to 1023) of TxEv_t;

    type TimeArr_t is array (0 to EvMax_c - 1) of time;

    type NoWordArr_t is array (0 to 255) of NoWordEv_t;

    type EvLog_t is protected

        procedure rxPush (
            b  : natural;
            ev : RxEv_t);

        impure function rxCount (b : natural) return natural;

        impure function rxGet (
            b : natural;
            i : natural) return RxEv_t;

        procedure txPush (ev : TxEv_t);

        impure function txCount return natural;

        impure function txGet (i : natural) return TxEv_t;

        procedure monPush (
            b : natural;
            t : time);

        impure function monCount (b : natural) return natural;

        impure function monGet (
            b : natural;
            i : natural) return time;

        -- Clock edges at which Tx_Ready was '1' during a transmission (acceptance of a further word)
        procedure readyPush (t : time);

        impure function readyCount return natural;

        impure function readyGet (i : natural) return time;

        -- Clock edges at which Rx_Active of a bus changed (the edge of the register), alternately rising and
        -- falling
        procedure actPush (
            b : natural;
            t : time);

        impure function actCount (b : natural) return natural;

        impure function actGet (
            b : natural;
            i : natural) return time;

        -- Clock edges at which Tx_Busy changed (the edge of the register), alternately rising and falling
        procedure busyPush (t : time);

        impure function busyCount return natural;

        impure function busyGet (i : natural) return time;

        -- Events of line activity without a word of a bus (CD-DE-14)
        procedure noWordPush (
            b  : natural;
            ev : NoWordEv_t);

        impure function noWordCount (b : natural) return natural;

        impure function noWordGet (
            b : natural;
            i : natural) return NoWordEv_t;

        procedure clear;

    end protected;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_codec_tb_pkg is

    type EvLog_t is protected body

        type RxEvArr2_t is array (0 to 1) of RxEvArr_t;

        type TimeArr2_t is array (0 to 1) of TimeArr_t;

        type NatArr_t is array (0 to 1) of natural;

        type NoWordArr2_t is array (0 to 1) of NoWordArr_t;

        variable Rx_v        : RxEvArr2_t;
        variable RxCnt_v     : NatArr_t := (0, 0);
        variable Tx_v        : TxEvArr_t;
        variable TxCnt_v     : natural  := 0;
        variable Mon_v       : TimeArr2_t;
        variable MonCnt_v    : NatArr_t := (0, 0);
        variable Ready_v     : TimeArr_t;
        variable ReadyCnt_v  : natural  := 0;
        variable Busy_v      : TimeArr_t;
        variable Act_v       : TimeArr2_t;
        variable ActCnt_v    : NatArr_t := (0, 0);
        variable BusyCnt_v   : natural  := 0;
        variable NoWord_v    : NoWordArr2_t;
        variable NoWordCnt_v : NatArr_t := (0, 0);

        procedure rxPush (
            b  : natural;
            ev : RxEv_t) is
        begin
            assert RxCnt_v(b) < EvMax_c
                report "o1553_codec_tb: event log full"
                severity failure;
            Rx_v(b)(RxCnt_v(b)) := ev;
            RxCnt_v(b)          := RxCnt_v(b) + 1;
        end procedure;

        impure function rxCount (b : natural) return natural is
        begin
            return RxCnt_v(b);
        end function;

        impure function rxGet (
            b : natural;
            i : natural) return RxEv_t is
        begin
            return Rx_v(b)(i);
        end function;

        procedure txPush (ev : TxEv_t) is
        begin
            Tx_v(TxCnt_v) := ev;
            TxCnt_v       := TxCnt_v + 1;
        end procedure;

        impure function txCount return natural is
        begin
            return TxCnt_v;
        end function;

        impure function txGet (i : natural) return TxEv_t is
        begin
            return Tx_v(i);
        end function;

        procedure monPush (
            b : natural;
            t : time) is
        begin
            Mon_v(b)(MonCnt_v(b)) := t;
            MonCnt_v(b)           := MonCnt_v(b) + 1;
        end procedure;

        impure function monCount (b : natural) return natural is
        begin
            return MonCnt_v(b);
        end function;

        impure function monGet (
            b : natural;
            i : natural) return time is
        begin
            return Mon_v(b)(i);
        end function;

        procedure readyPush (t : time) is
        begin
            Ready_v(ReadyCnt_v) := t;
            ReadyCnt_v          := ReadyCnt_v + 1;
        end procedure;

        impure function readyCount return natural is
        begin
            return ReadyCnt_v;
        end function;

        impure function readyGet (i : natural) return time is
        begin
            return Ready_v(i);
        end function;

        procedure actPush (
            b : natural;
            t : time) is
        begin
            Act_v(b)(ActCnt_v(b)) := t;
            ActCnt_v(b)           := ActCnt_v(b) + 1;
        end procedure;

        impure function actCount (b : natural) return natural is
        begin
            return ActCnt_v(b);
        end function;

        impure function actGet (
            b : natural;
            i : natural) return time is
        begin
            return Act_v(b)(i);
        end function;

        procedure busyPush (t : time) is
        begin
            Busy_v(BusyCnt_v) := t;
            BusyCnt_v         := BusyCnt_v + 1;
        end procedure;

        impure function busyCount return natural is
        begin
            return BusyCnt_v;
        end function;

        impure function busyGet (i : natural) return time is
        begin
            return Busy_v(i);
        end function;

        procedure noWordPush (
            b  : natural;
            ev : NoWordEv_t) is
        begin
            NoWord_v(b)(NoWordCnt_v(b)) := ev;
            NoWordCnt_v(b)              := NoWordCnt_v(b) + 1;
        end procedure;

        impure function noWordCount (b : natural) return natural is
        begin
            return NoWordCnt_v(b);
        end function;

        impure function noWordGet (
            b : natural;
            i : natural) return NoWordEv_t is
        begin
            return NoWord_v(b)(i);
        end function;

        procedure clear is
        begin
            RxCnt_v     := (0,
                            0);
            TxCnt_v     := 0;
            MonCnt_v    := (0,
                            0);
            ReadyCnt_v  := 0;
            BusyCnt_v   := 0;
            ActCnt_v    := (0,
                            0);
            NoWordCnt_v := (0,
                            0);
        end procedure;

    end protected body;

end package body;
