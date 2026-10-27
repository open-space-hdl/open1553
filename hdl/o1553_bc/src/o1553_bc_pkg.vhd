---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Package of the bus controller o1553_bc: formats of the bus profile in the buffer memory, result
-- codes, the message format of a descriptor, the profile check and the worst-case duration of a
-- message.
--
-- Documentation: hdl/o1553_bc/docs/architecture.md (sections 4, 6.2, 6.5, 7)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_bc_pkg is

    -- Descriptor words (architecture section 4.4)
    constant DescCtrl_c    : natural := 0;
    constant DescCw1_c     : natural := 1;
    constant DescCw2_c     : natural := 2;
    constant DescBuf_c     : natural := 3;
    constant DescResult_c  : natural := 8;
    constant DescStatus1_c : natural := 9;
    constant DescStatus2_c : natural := 10;
    constant DescCount_c   : natural := 11;
    constant DescFrame_c   : natural := 12;
    constant DescLatch_c   : natural := 13;
    constant DescDone_c    : natural := 14;

    -- Control word bits
    constant CtrlRtRt_c   : natural := 2;
    constant CtrlTxBuf_c  : natural := 3;
    constant CtrlRecord_c : natural := 4;
    constant CtrlIrq_c    : natural := 5;
    constant CtrlSrCond_c : natural := 6;
    constant CtrlDemand_c : natural := 7;

    -- Result word bits
    constant ResBus_c       : natural := 4;
    constant ResException_c : natural := 5;
    constant ResBuf_c       : natural := 6;
    constant ResLate_c      : natural := 13;
    constant ResNotSent_c   : natural := 14;

    -- Result codes (architecture section 4.7); 13 and 15 are reserved
    subtype BcRes_t is std_logic_vector(3 downto 0);

    constant BcResNone_c      : BcRes_t := x"0";
    constant BcResNoResp_c    : BcRes_t := x"1";
    constant BcResInvalid_c   : BcRes_t := x"2";
    constant BcResSync_c      : BcRes_t := x"3";
    constant BcResAddress_c   : BcRes_t := x"4";
    constant BcResGap_c       : BcRes_t := x"5";
    constant BcResCountLow_c  : BcRes_t := x"6";
    constant BcResCountHigh_c : BcRes_t := x"7";
    constant BcResTransmit_c  : BcRes_t := x"8";
    constant BcResMemory_c    : BcRes_t := x"9";
    constant BcResGuard_c     : BcRes_t := x"A";
    constant BcResRefused_c   : BcRes_t := x"B";
    constant BcResLineBusy_c  : BcRes_t := x"C";
    constant BcResNotPub_c    : BcRes_t := x"E";

    -- Profiles (BC-PC-01)
    subtype BcProfile_t is std_logic_vector(1 downto 0);

    constant ProfileEcss_c : BcProfile_t := "00";
    constant ProfileMil_c  : BcProfile_t := "01";
    constant ProfileOpen_c : BcProfile_t := "10";

    -- Command words of the synchronization messages: mode code 17 and mode code 1 in broadcast on subaddress 31
    constant CmdFrameSync_c : std_logic_vector(15 downto 0) := x"FBF1";
    constant CmdTimeSync_c  : std_logic_vector(15 downto 0) := x"FFE1";

    -- Bounds of the configuration (BC-FR-09, BC-TM-01, BC-TM-02)
    constant FrameTimeMin_c : positive := 2000;
    constant LatchTimeMin_c : positive := 20;
    constant LatchTimeMax_c : positive := 1000;

    -- Most slots of a list (BC-PR-02)
    constant MaxSlots_c : positive := 256;

    function toSl (b : boolean) return std_logic;

    -- Message format of a descriptor (architecture section 6.2)
    type BcFormat_t is record
        RtRt     : boolean;               -- command word 2 is sent after command word 1
        Bcst     : boolean;               -- address 31 in command word 1
        Mode     : boolean;               -- subaddress 0 or 31
        TxWords  : natural range 0 to 32; -- data words the BC sends from its buffer
        ModeWord : boolean;               -- the BC sends word 2 of the descriptor as a data word
        Resp1    : boolean;               -- a status word is expected after the words of the BC
        RxWords  : natural range 0 to 32; -- data words expected after that status word
        Resp2    : boolean;               -- RT to RT: the status word of the receiving terminal is expected
        BufWords : natural range 0 to 32; -- words of one data buffer (n)
    end record;

    function bcFormat (
        cw1  : std_logic_vector(15 downto 0);
        cw2  : std_logic_vector(15 downto 0);
        rtrt : std_logic) return BcFormat_t;

    -- Effective profile (BC-PC-01): the open profile only with allowOpen
    function bcProfile (
        reg       : BcProfile_t;
        allowOpen : boolean) return BcProfile_t;

    -- Profile check (architecture section 7): true when the message may be sent. frameOk: with time
    -- synchronization the frame index is at most N-2 and 10 ms have passed since the start of frame 0
    function bcAllowed (
        profile  : BcProfile_t;
        cw1      : std_logic_vector(15 downto 0);
        cw2      : std_logic_vector(15 downto 0);
        rtrt     : std_logic;
        srCond   : std_logic;
        timeSync : std_logic;
        frameOk  : boolean;
        word0    : std_logic_vector(15 downto 0)) return boolean;

    -- Time message: receive message to subaddress 29 that is no RT to RT transfer (BC-TD-01)
    function isTimeMessage (
        cw1  : std_logic_vector(15 downto 0);
        rtrt : std_logic) return boolean;

    -- Worst-case duration in clock cycles from the presentation of the command word to the earliest
    -- presentation of the next one (architecture section 6.5)
    function bcWorstCycles (
        fmt     : BcFormat_t;
        halfBit : positive;
        timeout : natural;
        gap     : natural) return natural;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_bc_pkg is

    function toSl (b : boolean) return std_logic is
    begin
        if b then
            return '1';
        end if;
        return '0';
    end function;

    function bcFormat (
        cw1  : std_logic_vector(15 downto 0);
        cw2  : std_logic_vector(15 downto 0);
        rtrt : std_logic) return BcFormat_t is
        variable F_v  : BcFormat_t;
        variable Sa_v : natural;
        variable Wc_v : natural;
        variable N_v  : natural;
    begin
        Sa_v := to_integer(unsigned(cw1(9 downto 5)));
        Wc_v := to_integer(unsigned(cw1(4 downto 0)));
        N_v  := 32 when Wc_v = 0 else Wc_v;
        F_v  := (RtRt => false,
                 Bcst => cw1(15 downto 11) = "11111",
                 Mode => Sa_v = 0 or Sa_v = 31,
                 TxWords => 0,
                 ModeWord => false,
                 Resp1 => false,
                 RxWords => 0,
                 Resp2 => false,
                 BufWords => N_v);
        if rtrt = '1' and not F_v.Mode then
            -- RT to RT: the transmitting terminal answers with its status word and the data words of command word 2
            Wc_v         := to_integer(unsigned(cw2(4 downto 0)));
            F_v.RtRt     := true;
            F_v.Resp1    := true;
            F_v.RxWords  := 32 when Wc_v = 0 else Wc_v;
            F_v.Resp2    := not F_v.Bcst;
            F_v.BufWords := F_v.RxWords;
        elsif F_v.Mode then
            F_v.BufWords := 1;
            if Wc_v >= 16 and cw1(10) = '0' then
                F_v.ModeWord := true;
            elsif Wc_v >= 16 then
                F_v.RxWords := 1;
            end if;
            F_v.Resp1 := not F_v.Bcst;
            if F_v.Bcst then
                F_v.RxWords := 0;
            end if;
        elsif cw1(10) = '0' then
            F_v.TxWords := N_v;
            F_v.Resp1   := not F_v.Bcst;
        elsif not F_v.Bcst then
            F_v.Resp1   := true;
            F_v.RxWords := N_v;
        end if;
        return F_v;
    end function;

    function bcProfile (
        reg       : BcProfile_t;
        allowOpen : boolean) return BcProfile_t is
    begin
        if reg = ProfileMil_c then
            return ProfileMil_c;
        elsif reg = ProfileOpen_c and allowOpen then
            return ProfileOpen_c;
        end if;
        return ProfileEcss_c;
    end function;

    function isTimeMessage (
        cw1  : std_logic_vector(15 downto 0);
        rtrt : std_logic) return boolean is
    begin
        return rtrt = '0' and cw1(10) = '0' and unsigned(cw1(9 downto 5)) = 29;
    end function;

    function bcAllowed (
        profile  : BcProfile_t;
        cw1      : std_logic_vector(15 downto 0);
        cw2      : std_logic_vector(15 downto 0);
        rtrt     : std_logic;
        srCond   : std_logic;
        timeSync : std_logic;
        frameOk  : boolean;
        word0    : std_logic_vector(15 downto 0)) return boolean is
        variable Sa1_v  : natural;
        variable Mc_v   : natural;
        variable Mode_v : boolean;
        variable Bcst_v : boolean;
        variable Tr1_v  : std_logic;
        variable Sa2_v  : natural;
        variable Fine_v : natural;
        variable Wc_v   : natural;
    begin
        if profile = ProfileOpen_c then
            return true;
        end if;
        Sa1_v  := to_integer(unsigned(cw1(9 downto 5)));
        Mc_v   := to_integer(unsigned(cw1(4 downto 0)));
        Mode_v := Sa1_v = 0 or Sa1_v = 31;
        Bcst_v := cw1(15 downto 11) = "11111";
        Tr1_v  := cw1(10);
        Sa2_v  := to_integer(unsigned(cw2(9 downto 5)));
        -- Rules of the MIL and ECSS profiles
        if Mode_v then
            -- The RT to RT bit with a mode command: no format of MIL 4.3.3.6.3, not sent as a mode command either
            if rtrt = '1' then
                return false;
            end if;
            -- Reserved mode codes, a T/R bit or a broadcast that MIL Table I does not give the mode code
            if (Mc_v >= 9 and Mc_v <= 15) or Mc_v >= 22 then
                return false;
            end if;
            if Tr1_v = '0' and Mc_v /= 17 and Mc_v /= 20 and Mc_v /= 21 then
                return false;
            end if;
            if Tr1_v = '1' and (Mc_v = 17 or Mc_v = 20 or Mc_v = 21) then
                return false;
            end if;
            if Bcst_v and (Mc_v = 0 or Mc_v = 2 or Mc_v = 16 or Mc_v = 18 or Mc_v = 19) then
                return false;
            end if;
        elsif rtrt = '1' then
            -- RT to RT: a receive command and a transmit command to another terminal, no mode commands
            if Tr1_v = '1' or cw2(10) = '0' or Sa2_v = 0 or Sa2_v = 31 or cw2(15 downto 11) = "11111" or
               cw2(15 downto 11) = cw1(15 downto 11) then
                return false;
            end if;
            -- Broadcast only for the broadcast mode commands (MIL 30.6)
            if Bcst_v then
                return false;
            end if;
        else
            -- A transmit command with the broadcast address; broadcast data messages (MIL 30.6), in the ECSS
            -- profile the time message excepted (ECSS 8.2.1.1d)
            if Bcst_v and Tr1_v = '1' then
                return false;
            end if;
            if Bcst_v and not (profile = ProfileEcss_c and Sa1_v = 29) then
                return false;
            end if;
        end if;
        if profile = ProfileMil_c then
            return true;
        end if;
        -- Rules of the ECSS profile only
        if Mode_v and (Mc_v = 0 or Mc_v = 3 or Mc_v = 19 or Mc_v = 20 or Mc_v = 21) then
            return false;
        end if;
        if Mode_v and Mc_v = 16 and srCond = '0' then
            return false;
        end if;
        if Mode_v and Sa1_v = 0 then
            return false;
        end if;
        if rtrt = '1' then
            return false;
        end if;
        if not Mode_v and Sa1_v = 8 then
            return false;
        end if;
        if isTimeMessage(cw1, rtrt) then
            Fine_v := to_integer(unsigned(word0(1 downto 0)));
            Wc_v   := to_integer(unsigned(cw1(4 downto 0)));
            if timeSync = '1' and not frameOk then
                return false;
            end if;
            if word0(15 downto 8) /= x"00" or Wc_v /= 3 + (Fine_v + 1) / 2 then
                return false;
            end if;
        end if;
        return true;
    end function;

    function bcWorstCycles (
        fmt     : BcFormat_t;
        halfBit : positive;
        timeout : natural;
        gap     : natural) return natural is
        variable Words_v : natural;
        variable Resp_v  : natural;
    begin
        Words_v := 1 + fmt.TxWords + fmt.RxWords;
        if fmt.RtRt then
            Words_v := Words_v + 1;
        end if;
        if fmt.ModeWord then
            Words_v := Words_v + 1;
        end if;
        Resp_v := 0;
        if fmt.Resp1 then
            Resp_v := Resp_v + 1;
        end if;
        if fmt.Resp2 then
            Resp_v := Resp_v + 1;
        end if;
        return 2 + 40 * halfBit * Words_v + Resp_v * (timeout + 37 * halfBit) + gap;
    end function;

end package body;
