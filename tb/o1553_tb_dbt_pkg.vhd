---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Protocol model of the Data Block Transfer service, bus controller side, on the bus model of tb/:
-- the protocol words, the segmentation of a block, the block counts, the messages of a distribution
-- and of an acquisition, the reset services command, and the DTC that the standard requires of an RT
-- after a DTD. Written from the text of the standard only, independently of the RT engine of Open1553.
--
-- Sources:
--   ECSS-E-ST-50-13C 6.4 and Table 6-1      subaddresses of the protocol (SA 1, 11 to 26, 27, 28)
--   ECSS-E-ST-50-13C 7.5, Table 7-10         the SendData primitive
--   ECSS-E-ST-50-13C 8.6.1.1, Tables 8-3, 8-4 distribution, BC requirements; DTD and DTC layout
--   ECSS-E-ST-50-13C 8.6.1.2                 distribution, RT requirements: the expected DTC
--   ECSS-E-ST-50-13C 8.6.2.1, Tables 8-5, 8-6 acquisition, BC requirements; ATC and ATR layout
--   ECSS-E-ST-50-13C 8.6.2.2                 acquisition, RT requirements
--   ECSS-E-ST-50-13C 8.7.3, Tables 8-9, 8-10 terminal configuration: reset services in word 1 of SA 1R
--   ECSS-E-ST-50-13C 8.3, Table 8-2          frame synchronization message, frame number
--   Open1553 architecture I3                 the standard numbers the most significant bit 0
--
-- Documentation: hdl/o1553_dbt/docs/verification_plan.md (section 1)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library uvvm_util;
    context uvvm_util.uvvm_util_context;

library work;
    use work.o1553_tb_bus_pkg.all;
    use work.o1553_tb_bus_var_pkg.all;
    use work.o1553_tb_msg_pkg.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_tb_dbt_pkg is

    -- Subaddresses of Table 6-1
    constant TbSaCfg_c   : natural := 1;
    constant TbSaData0_c : natural := 11;
    constant TbSaDataN_c : natural := 26;
    constant TbSaDist_c  : natural := 27;
    constant TbSaAcq_c   : natural := 28;

    -- The fields of a protocol word pair (Tables 8-3 to 8-6): word 1 carries 4 reserved bits and the 12-bit
    -- number of bytes; word 2 the QoS (DTD, ATR) or Error (DTC, ATC) flag, the Reset flag, the Mode flag, the
    -- 5-bit SA and the 8-bit block count, in this order from the most significant bit (I3)
    type TbPw_t is record
        Size  : natural range 0 to 4095;
        Flag  : std_logic;
        Reset : std_logic;
        Mode  : std_logic;
        Sa    : natural range 0 to 31;
        Count : natural range 0 to 255;
    end record;

    constant TbPwZero_c : TbPw_t := (Size => 0, Flag => '0', Reset => '0', Mode => '0', Sa => 0, Count => 0);

    -- The two data words of a protocol word pair, and the pair of two data words
    function tbPwWords (pw : TbPw_t) return TbDataArr_t;

    function tbPwOf (
        w1 : std_logic_vector(15 downto 0);
        w2 : std_logic_vector(15 downto 0)) return TbPw_t;

    function tbPwString (pw : TbPw_t) return string;

    -- The number of bytes of a SIZE field: zero is 4096 (8.6.1.1e2a, 8.6.2.2d2b)
    function tbBytes (size : natural) return natural;

    -- Segmentation (8.6.1.1g to l, 8.6.2.2g to l): 64 bytes per message of 32 words, the last message shorter;
    -- an odd number of bytes leaves a filler octet in the least significant byte of the last word
    function tbSegments (bytes : natural) return natural;

    function tbSegWords (
        bytes : natural;
        k     : natural) return natural;

    -- Block count of the next transfer (8.6.1.1e7, 8.6.2.2d7): 1 after a reset, then up to 255, then 1 again
    function tbNextCount (c : natural) return natural;

    -- The DTC that 8.6.1.2b and c require of an RT after a DTD: the fields copied from the DTD with the given
    -- Error and Reset flags
    function tbDtcOf (
        dtd   : TbPw_t;
        err   : std_logic;
        reset : std_logic) return TbPw_t;

    -- The DTC of an RT after an RT reset (8.6.1.2c): all fields zero, the Reset flag set
    function tbDtcAfterRtReset return TbPw_t;

    -- Word 1 of the terminal configuration on SA 1R (Table 8-10): bit 15 "Reset Data Acquisition Protocol", the
    -- least significant bit of the data word (I3)
    function tbResetServices (resetAcq : boolean) return std_logic_vector;

    -- Frame synchronization message (8.3): data word of mode code 17 with the frame number in its least
    -- significant byte (Table 8-2, I3)
    function tbFrameData (frame : natural) return std_logic_vector;

    -- Messages of the BC on bus b to RT rt, each after the gap; each waits for the status word of the RT (and the
    -- data words of a transmit command) and returns them; ok is false when the RT did not answer completely
    procedure tbBcReceive (
        b      : natural;
        rt     : natural;
        sa     : natural;
        data   : TbDataArr_t;
        n      : natural;
        gap    : time;
        ok     : out boolean;
        status : out std_logic_vector(15 downto 0));

    procedure tbBcTransmit (
        b      : natural;
        rt     : natural;
        sa     : natural;
        n      : natural;
        gap    : time;
        ok     : out boolean;
        status : out std_logic_vector(15 downto 0);
        data   : out TbDataArr_t);

    -- Broadcast frame synchronization message (mode code 17 with a data word, no response)
    procedure tbBcFrameSync (
        b     : natural;
        frame : natural;
        gap   : time);

    -- Mode code 8, reset remote terminal, to RT rt (the status word comes back)
    procedure tbBcResetRt (
        b   : natural;
        rt  : natural;
        gap : time;
        ok  : out boolean);

    -- Distribution (8.6.1.1d, g to m): the segments of a block of words in mode 0 (SA 11 on) or in mode 1 (the SA of
    -- the DTD), then the DTD; ok is false when the RT did not answer a message
    procedure tbDistribute (
        b   : natural;
        rt  : natural;
        blk : TbDataArr_t;
        dtd : TbPw_t;
        gap : time;
        ok  : out boolean);

    -- Only the DTD (8.6.1.1a, e, f): a reset or a descriptor without segments
    procedure tbSendDtd (
        b   : natural;
        rt  : natural;
        dtd : TbPw_t;
        gap : time;
        ok  : out boolean);

    -- Read of the DTC (8.6.1.1b, n): transmit command to SA 27T with two words
    procedure tbReadDtc (
        b   : natural;
        rt  : natural;
        gap : time;
        ok  : out boolean;
        dtc : out TbPw_t);

    -- Poll of the ATR (8.6.2.1f): transmit command to SA 28T with two words
    procedure tbPollAtr (
        b   : natural;
        rt  : natural;
        gap : time;
        ok  : out boolean;
        atr : out TbPw_t);

    -- Acquisition of the block of an ATR (8.6.2.1g, 8.6.2.2g to l): the segments from SA 11T on (mode 0) or from
    -- the SA of the ATR (mode 1); blk receives the words in their order
    procedure tbAcquire (
        b   : natural;
        rt  : natural;
        atr : TbPw_t;
        gap : time;
        ok  : out boolean;
        blk : out TbDataArr_t);

    -- ATC (8.6.2.1h to k): receive command to SA 28R with two words
    procedure tbSendAtc (
        b   : natural;
        rt  : natural;
        atc : TbPw_t;
        gap : time;
        ok  : out boolean);

    -- Reset services command (8.7.3c, h): receive command to SA 1R with two words, word 0 without a health reset
    procedure tbSendResetServices (
        b   : natural;
        rt  : natural;
        gap : time;
        ok  : out boolean);

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_tb_dbt_pkg is

    function tbPwWords (pw : TbPw_t) return TbDataArr_t is
        variable W_v : TbDataArr_t(0 to 1);
    begin
        W_v(0)              := "0000" & std_logic_vector(to_unsigned(pw.Size, 12));
        W_v(1)(15)          := pw.Flag;
        W_v(1)(14)          := pw.Reset;
        W_v(1)(13)          := pw.Mode;
        W_v(1)(12 downto 8) := std_logic_vector(to_unsigned(pw.Sa, 5));
        W_v(1)(7 downto 0)  := std_logic_vector(to_unsigned(pw.Count, 8));
        return W_v;
    end function;

    function tbPwOf (
        w1 : std_logic_vector(15 downto 0);
        w2 : std_logic_vector(15 downto 0)) return TbPw_t is
        variable P_v : TbPw_t;
    begin
        P_v.Size  := to_integer(unsigned(w1(11 downto 0)));
        P_v.Flag  := w2(15);
        P_v.Reset := w2(14);
        P_v.Mode  := w2(13);
        P_v.Sa    := to_integer(unsigned(w2(12 downto 8)));
        P_v.Count := to_integer(unsigned(w2(7 downto 0)));
        return P_v;
    end function;

    function tbPwString (pw : TbPw_t) return string is
    begin
        return "size " & to_string(pw.Size) & ", flag " & to_string(pw.Flag) & ", reset " & to_string(pw.Reset) &
               ", mode " & to_string(pw.Mode) & ", SA " & to_string(pw.Sa) & ", count " & to_string(pw.Count);
    end function;

    function tbBytes (size : natural) return natural is
    begin
        if size = 0 then
            return 4096;
        end if;
        return size;
    end function;

    function tbSegments (bytes : natural) return natural is
    begin
        return (bytes + 63) / 64;
    end function;

    function tbSegWords (
        bytes : natural;
        k     : natural) return natural is
        variable Rest_v : integer;
    begin
        Rest_v := bytes - 64 * k;
        if Rest_v >= 64 then
            return 32;
        elsif Rest_v <= 0 then
            return 0;
        end if;
        return (Rest_v + 1) / 2;
    end function;

    function tbNextCount (c : natural) return natural is
    begin
        if c = 0 or c >= 255 then
            return 1;
        end if;
        return c + 1;
    end function;

    function tbDtcOf (
        dtd   : TbPw_t;
        err   : std_logic;
        reset : std_logic) return TbPw_t is
        variable P_v : TbPw_t;
    begin
        P_v       := dtd;
        P_v.Flag  := err;
        P_v.Reset := reset;
        return P_v;
    end function;

    function tbDtcAfterRtReset return TbPw_t is
        variable P_v : TbPw_t;
    begin
        P_v       := TbPwZero_c;
        P_v.Reset := '1';
        return P_v;
    end function;

    function tbResetServices (resetAcq : boolean) return std_logic_vector is
        variable W_v : std_logic_vector(15 downto 0);
    begin
        W_v := (others => '0');
        if resetAcq then
            W_v(0) := '1';
        end if;
        return W_v;
    end function;

    function tbFrameData (frame : natural) return std_logic_vector is
    begin
        return x"00" & std_logic_vector(to_unsigned(frame mod 256, 8));
    end function;

    -- Before a message on the idle bus b: the logs of the bus model are cleared when they are nearly full (a block of
    -- 4096 bytes alone takes more than 2100 words); the message reads its log indexes after this
    procedure logRoom (b : natural) is
    begin
        if tbSentCount(b) > TbLog_c - 100 or tbRxCount(b) > TbLog_c - 100 then
            TbBus_v.clear;
        end if;
    end procedure;

    -- Waits until the model has sent its words and the RT has answered with n words on bus b since its log
    -- index r0
    procedure waitAnswer (
        b  : natural;
        r0 : natural;
        n  : natural;
        ok : out boolean) is
        variable Ok_v : boolean;
    begin
        tbWaitSent(b, 40 * 25 us + 1 ms);
        tbWaitRx(b, r0, n, 40 us + n * 21 us, Ok_v);
        -- The transmission ends a quarter bit after its last sample
        wait for 2 us;
        ok := Ok_v;
    end procedure;

    procedure tbBcReceive (
        b      : natural;
        rt     : natural;
        sa     : natural;
        data   : TbDataArr_t;
        n      : natural;
        gap    : time;
        ok     : out boolean;
        status : out std_logic_vector(15 downto 0)) is
        variable R0_v : natural;
        variable Ok_v : boolean;
    begin
        logRoom(b);
        R0_v   := tbRxCount(b);
        tbSendCmd(b, tbCmd(rt, '0', sa, n), gap);
        tbSendData(b, data, n);
        waitAnswer(b, R0_v, 1, Ok_v);
        ok     := Ok_v;
        status := x"0000";
        if Ok_v then
            status := tbRxWord(b, R0_v).Data;
        end if;
    end procedure;

    procedure tbBcTransmit (
        b      : natural;
        rt     : natural;
        sa     : natural;
        n      : natural;
        gap    : time;
        ok     : out boolean;
        status : out std_logic_vector(15 downto 0);
        data   : out TbDataArr_t) is
        variable R0_v : natural;
        variable Ok_v : boolean;
    begin
        logRoom(b);
        R0_v   := tbRxCount(b);
        tbSendCmd(b, tbCmd(rt, '1', sa, n), gap);
        waitAnswer(b, R0_v, n + 1, Ok_v);
        ok     := Ok_v;
        status := x"0000";
        if Ok_v then
            status := tbRxWord(b, R0_v).Data;

            for i in 0 to n - 1 loop
                data(data'low + i) := tbRxWord(b, R0_v + 1 + i).Data;
            end loop;

        end if;
    end procedure;

    procedure tbBcFrameSync (
        b     : natural;
        frame : natural;
        gap   : time) is
        variable D_v : TbDataArr_t(0 to 0);
    begin
        logRoom(b);
        D_v(0) := tbFrameData(frame);
        tbSendCmd(b, tbCmd(31, '0', 0, 17), gap);
        tbSendData(b, D_v, 1);
        tbWaitSent(b, 1 ms);
        wait for 20 us;
    end procedure;

    procedure tbBcResetRt (
        b   : natural;
        rt  : natural;
        gap : time;
        ok  : out boolean) is
        variable R0_v : natural;
        variable Ok_v : boolean;
    begin
        logRoom(b);
        R0_v := tbRxCount(b);
        tbSendCmd(b, tbCmd(rt, '1', 0, 8), gap);
        waitAnswer(b, R0_v, 1, Ok_v);
        ok   := Ok_v;
    end procedure;

    procedure tbDistribute (
        b   : natural;
        rt  : natural;
        blk : TbDataArr_t;
        dtd : TbPw_t;
        gap : time;
        ok  : out boolean) is
        variable Bytes_v : natural;
        variable Seg_v   : TbDataArr_t(0 to 31);
        variable N_v     : natural;
        variable Sa_v    : natural;
        variable Ok_v    : boolean;
        variable All_v   : boolean;
        variable St_v    : std_logic_vector(15 downto 0);
    begin
        Bytes_v := tbBytes(dtd.Size);
        All_v   := true;

        for k in 0 to tbSegments(Bytes_v) - 1 loop
            N_v := tbSegWords(Bytes_v, k);

            for i in 0 to N_v - 1 loop
                Seg_v(i) := blk(blk'low + 32 * k + i);
            end loop;

            if dtd.Mode = '1' then
                Sa_v := dtd.Sa;
            else
                Sa_v := TbSaData0_c + k;
            end if;
            tbBcReceive(b, rt, Sa_v, Seg_v, N_v, gap, Ok_v, St_v);
            All_v := All_v and Ok_v;
        end loop;

        tbSendDtd(b, rt, dtd, gap, Ok_v);
        ok := All_v and Ok_v;
    end procedure;

    procedure tbSendDtd (
        b   : natural;
        rt  : natural;
        dtd : TbPw_t;
        gap : time;
        ok  : out boolean) is
        variable St_v : std_logic_vector(15 downto 0);
    begin
        tbBcReceive(b, rt, TbSaDist_c, tbPwWords(dtd), 2, gap, ok, St_v);
    end procedure;

    procedure tbReadDtc (
        b   : natural;
        rt  : natural;
        gap : time;
        ok  : out boolean;
        dtc : out TbPw_t) is
        variable D_v  : TbDataArr_t(0 to 1);
        variable St_v : std_logic_vector(15 downto 0);
        variable Ok_v : boolean;
    begin
        tbBcTransmit(b, rt, TbSaDist_c, 2, gap, Ok_v, St_v, D_v);
        ok  := Ok_v;
        dtc := tbPwOf(D_v(0), D_v(1));
    end procedure;

    procedure tbPollAtr (
        b   : natural;
        rt  : natural;
        gap : time;
        ok  : out boolean;
        atr : out TbPw_t) is
        variable D_v  : TbDataArr_t(0 to 1);
        variable St_v : std_logic_vector(15 downto 0);
        variable Ok_v : boolean;
    begin
        tbBcTransmit(b, rt, TbSaAcq_c, 2, gap, Ok_v, St_v, D_v);
        ok  := Ok_v;
        atr := tbPwOf(D_v(0), D_v(1));
    end procedure;

    procedure tbAcquire (
        b   : natural;
        rt  : natural;
        atr : TbPw_t;
        gap : time;
        ok  : out boolean;
        blk : out TbDataArr_t) is
        variable Bytes_v : natural;
        variable Seg_v   : TbDataArr_t(0 to 31);
        variable N_v     : natural;
        variable Sa_v    : natural;
        variable Ok_v    : boolean;
        variable All_v   : boolean;
        variable St_v    : std_logic_vector(15 downto 0);
    begin
        Bytes_v := tbBytes(atr.Size);
        All_v   := true;

        for k in 0 to tbSegments(Bytes_v) - 1 loop
            N_v := tbSegWords(Bytes_v, k);
            if atr.Mode = '1' then
                Sa_v := atr.Sa;
            else
                Sa_v := TbSaData0_c + k;
            end if;
            tbBcTransmit(b, rt, Sa_v, N_v, gap, Ok_v, St_v, Seg_v);
            All_v := All_v and Ok_v;

            for i in 0 to N_v - 1 loop
                blk(blk'low + 32 * k + i) := Seg_v(i);
            end loop;

        end loop;

        ok := All_v;
    end procedure;

    procedure tbSendAtc (
        b   : natural;
        rt  : natural;
        atc : TbPw_t;
        gap : time;
        ok  : out boolean) is
        variable St_v : std_logic_vector(15 downto 0);
    begin
        tbBcReceive(b, rt, TbSaAcq_c, tbPwWords(atc), 2, gap, ok, St_v);
    end procedure;

    procedure tbSendResetServices (
        b   : natural;
        rt  : natural;
        gap : time;
        ok  : out boolean) is
        variable D_v  : TbDataArr_t(0 to 1);
        variable St_v : std_logic_vector(15 downto 0);
    begin
        D_v(0) := x"0000";
        D_v(1) := tbResetServices(true);
        tbBcReceive(b, rt, TbSaCfg_c, D_v, 2, gap, ok, St_v);
    end procedure;

end package body;
