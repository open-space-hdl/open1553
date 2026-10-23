---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Status registers of the Open1553 remote terminal (RT-2): the status word with its reset after every
-- valid command, the last command word, the BIT word with its latched fault indications and the terminal
-- flag with its inhibit (MIL-STD-1553B 4.3.3.5.3, 4.3.3.5.4, 4.3.3.5.1.7.13, 4.3.3.5.1.7.14).
--
-- Documentation: hdl/o1553_rt/docs/architecture.md (sections 3.4 and 7)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_rt_status is
    port (
        Clk            : in    std_logic;
        Rst            : in    std_logic;
        -- Validated RT address
        Addr           : in    std_logic_vector(4 downto 0);
        -- Conditions of the host
        Cfg_ServiceReq : in    std_logic;
        Cfg_Busy       : in    std_logic;
        Cfg_SubsysFlag : in    std_logic;
        Cfg_TermFlag   : in    std_logic;
        Cfg_BitHost    : in    std_logic_vector(7 downto 0);
        Cfg_BitClr     : in    std_logic_vector(7 downto 0);
        -- Events of the sequencer: a valid command (reset of the status word unless KeepStatus, update of
        -- the last command word unless KeepLast), a message error, a valid broadcast message
        Cmd_Valid      : in    std_logic;
        Cmd_Word       : in    std_logic_vector(15 downto 0);
        Cmd_KeepStatus : in    std_logic;
        Cmd_KeepLast   : in    std_logic;
        Msg_SetMe      : in    std_logic;
        Msg_SetBcr     : in    std_logic;
        -- Mode code handler
        TfInhSet       : in    std_logic;
        TfInhClr       : in    std_logic;
        RtReset        : in    std_logic;
        -- Fault indications for the BIT word
        Mon_Error      : in    std_logic_vector(1 downto 0);
        FailSafe       : in    std_logic_vector(1 downto 0);
        BitMem         : in    std_logic;
        BitTx          : in    std_logic;
        BitAddr        : in    std_logic;
        -- State
        StatusWord     : out   std_logic_vector(15 downto 0);
        LastCmd        : out   std_logic_vector(15 downto 0);
        BitWord        : out   std_logic_vector(15 downto 0);
        TfInhibit      : out   std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_rt_status is

    type TwoProcess_r is record
        Me       : std_logic;
        Sr       : std_logic;
        Bcr      : std_logic;
        Busy     : std_logic;
        Ssf      : std_logic;
        Tf       : std_logic;
        LastCmd  : std_logic_vector(15 downto 0);
        Bits     : std_logic_vector(7 downto 0);
        TfInh    : std_logic;
        FailSafe : std_logic_vector(1 downto 0);
    end record;

    signal r, r_next : TwoProcess_r;

begin

    p_comb : process (all) is
        variable v     : TwoProcess_r;
        variable Set_v : std_logic_vector(7 downto 0);
        variable Tf_v  : std_logic;
    begin
        v          := r;
        v.FailSafe := FailSafe;

        -- BIT word: latched fault indications, cleared by the host; a new fault wins over the clear
        Set_v  := '0' & BitAddr & BitTx & BitMem & (FailSafe and not r.FailSafe) & Mon_Error;
        v.Bits := (r.Bits and not Cfg_BitClr) or Set_v;

        -- Message error and broadcast received of the message that ended; a new command in the same cycle (it ended
        -- that message) resets them below
        if Msg_SetMe = '1' then
            v.Me := '1';
        end if;
        if Msg_SetBcr = '1' then
            v.Bcr := '1';
        end if;

        -- Status word reset after a valid command, except mode codes 2 and 18 (MIL 4.3.3.5.4, I10)
        if Cmd_Valid = '1' then
            if Cmd_KeepStatus = '0' then
                v.Me   := '0';
                v.Bcr  := '0';
                v.Sr   := Cfg_ServiceReq;
                v.Busy := Cfg_Busy;
                v.Ssf  := Cfg_SubsysFlag;
                Tf_v   := Cfg_TermFlag;
                if r.Bits /= x"00" then
                    Tf_v := '1';
                end if;
                v.Tf := Tf_v and not r.TfInh;
            end if;
            if Cmd_KeepLast = '0' then
                v.LastCmd := Cmd_Word;
            end if;
        end if;

        -- Terminal flag inhibit (mode codes 6, 7)
        if TfInhSet = '1' then
            v.TfInh := '1';
        elsif TfInhClr = '1' then
            v.TfInh := '0';
        end if;

        -- Reset remote terminal (mode code 8): protocol state to its reset values, BIT word kept
        if RtReset = '1' then
            v.Me      := '0';
            v.Sr      := '0';
            v.Bcr     := '0';
            v.Busy    := '0';
            v.Ssf     := '0';
            v.Tf      := '0';
            v.LastCmd := (others => '0');
            v.TfInh   := '0';
        end if;

        r_next <= v;
    end process;

    -- Address, ME, instrumentation, SR, reserved, BCR, busy, SSF, DBCA, TF (MIL 4.3.3.5.3)
    StatusWord <= Addr & r.Me & '0' & r.Sr & "000" & r.Bcr & r.Busy & r.Ssf & '0' & r.Tf;
    LastCmd    <= r.LastCmd;
    BitWord    <= Cfg_BitHost & r.Bits;
    TfInhibit  <= r.TfInh;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.Me       <= '0';
                r.Sr       <= '0';
                r.Bcr      <= '0';
                r.Busy     <= '0';
                r.Ssf      <= '0';
                r.Tf       <= '0';
                r.LastCmd  <= (others => '0');
                r.Bits     <= (others => '0');
                r.TfInh    <= '0';
                r.FailSafe <= "00";
            end if;
        end if;
    end process;

end architecture;
