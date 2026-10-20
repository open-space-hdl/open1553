---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Message helpers of the Open1553 testbenches: the bus controller and the other terminals on the bus
-- model of tb/. Command and status words built from their fields (MIL-STD-1553B 4.3.3.5.1, 4.3.3.5.3),
-- the words of a message queued on a bus, and the words a core sent decoded from the log of the model
-- with their response time (MIL-STD-1553B 4.3.3.8: from the mid-bit zero crossing of the parity bit of
-- the last word to the mid-sync zero crossing of the status word, here at the ports of the core).
--
-- Documentation: hdl/o1553_rt/docs/verification_plan.md (section 1)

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

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_tb_msg_pkg is

    type TbDataArr_t is array (natural range <>) of std_logic_vector(15 downto 0);

    -- Command word: address, T/R bit, subaddress, word count 1 to 32 (32 is sent as 0) or mode code 0 to 31
    function tbCmd (
        addr : natural;
        tr   : std_logic;
        sa   : natural;
        wc   : natural) return std_logic_vector;

    -- Status word: address and the bits of MIL 4.3.3.5.3 (instrumentation, reserved and dynamic bus control
    -- acceptance '0')
    function tbStatus (
        addr : natural;
        me   : std_logic := '0';
        sr   : std_logic := '0';
        bcr  : std_logic := '0';
        busy : std_logic := '0';
        ssf  : std_logic := '0';
        tf   : std_logic := '0') return std_logic_vector;

    -- Queues a command (or status) word on bus b; gap from the end of the previous word of the model (0 ns:
    -- contiguous to it, or at once after an idle line)
    procedure tbSendCmd (
        b    : natural;
        word : std_logic_vector(15 downto 0);
        gap  : time := 0 ns);

    -- Queues the first n data words of data on bus b, contiguous to the word before them
    procedure tbSendData (
        b    : natural;
        data : TbDataArr_t;
        n    : natural);

    -- Number of words the model has sent on bus b (index of the next word in its log)
    impure function tbSentCount (b : natural) return natural;

    -- Number of words the core has sent on bus b (index of the next word in its log)
    impure function tbRxCount (b : natural) return natural;

    -- Waits until the core has sent at least n words on bus b since its log index r0, at most timeout; returns
    -- whether they came
    procedure tbWaitRx (
        b       : natural;
        r0      : natural;
        n       : natural;
        timeout : time;
        ok      : out boolean);

    -- Waits until the model has sent all words queued on bus b, at most timeout
    procedure tbWaitSent (
        b       : natural;
        timeout : time);

    -- Word i of the log of the core on bus b
    impure function tbRxWord (
        b : natural;
        i : natural) return TbLog_t;

    -- Word i of the log of the model on bus b
    impure function tbSentWord (
        b : natural;
        i : natural) return TbLog_t;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_tb_msg_pkg is

    function tbCmd (
        addr : natural;
        tr   : std_logic;
        sa   : natural;
        wc   : natural) return std_logic_vector is
        variable W_v : std_logic_vector(15 downto 0);
    begin
        W_v(15 downto 11) := std_logic_vector(to_unsigned(addr, 5));
        W_v(10)           := tr;
        W_v(9 downto 5)   := std_logic_vector(to_unsigned(sa, 5));
        W_v(4 downto 0)   := std_logic_vector(to_unsigned(wc mod 32, 5));
        return W_v;
    end function;

    function tbStatus (
        addr : natural;
        me   : std_logic := '0';
        sr   : std_logic := '0';
        bcr  : std_logic := '0';
        busy : std_logic := '0';
        ssf  : std_logic := '0';
        tf   : std_logic := '0') return std_logic_vector is
        variable W_v : std_logic_vector(15 downto 0);
    begin
        W_v               := (others => '0');
        W_v(15 downto 11) := std_logic_vector(to_unsigned(addr, 5));
        W_v(10)           := me;
        W_v(8)            := sr;
        W_v(4)            := bcr;
        W_v(3)            := busy;
        W_v(2)            := ssf;
        W_v(0)            := tf;
        return W_v;
    end function;

    procedure tbSendCmd (
        b    : natural;
        word : std_logic_vector(15 downto 0);
        gap  : time := 0 ns) is
    begin
        TbBus_v.txPush(b, tbWord('1', word, gap));
    end procedure;

    procedure tbSendData (
        b    : natural;
        data : TbDataArr_t;
        n    : natural) is
    begin

        for i in 0 to n - 1 loop
            TbBus_v.txPush(b, tbWord('0', data(data'low + i), 0 ns));
        end loop;

    end procedure;

    impure function tbSentCount (b : natural) return natural is
    begin
        return TbBus_v.sentCount(b);
    end function;

    impure function tbRxCount (b : natural) return natural is
    begin
        return TbBus_v.rxCount(b);
    end function;

    procedure tbWaitRx (
        b       : natural;
        r0      : natural;
        n       : natural;
        timeout : time;
        ok      : out boolean) is
        variable T_v : time;
    begin
        T_v := now;

        while TbBus_v.rxCount(b) < r0 + n and now - T_v < timeout loop
            wait for 100 ns;
        end loop;

        ok := TbBus_v.rxCount(b) >= r0 + n;
    end procedure;

    procedure tbWaitSent (
        b       : natural;
        timeout : time) is
        variable T_v : time;
    begin
        T_v := now;

        while not TbBus_v.isIdle(b) and now - T_v < timeout loop
            wait for 100 ns;
        end loop;

        check_value(TbBus_v.isIdle(b), ERROR, "words of the model on bus " & to_string(b) & " sent");
    end procedure;

    impure function tbRxWord (
        b : natural;
        i : natural) return TbLog_t is
    begin
        return TbBus_v.rxGet(b, i);
    end function;

    impure function tbSentWord (
        b : natural;
        i : natural) return TbLog_t is
    begin
        return TbBus_v.sentGet(b, i);
    end function;

end package body;
