---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Memory job unit of the data block transfer engine (DB-1): runs one operation of the protocol
-- control at a time on the memory port: the listed read of up to four words, the copy of up to eight
-- words from a linear source to a linear destination or into the ring, the write of up to eight
-- words, and the read and write of a control word with a new selected transmit buffer.
--
-- Documentation: hdl/o1553_dbt/docs/architecture.md (section 6)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library work;
    use work.o1553_dbt_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_dbt_mem is
    port (
        Clk           : in    std_logic;
        Rst           : in    std_logic;
        -- Active state and ring (o1553_dbt)
        Active        : in    std_logic;
        Cfg_RingBase  : in    std_logic_vector(12 downto 0);
        Cfg_RingSize  : in    std_logic_vector(13 downto 0);
        -- Operation of the protocol control
        Op_Valid      : in    std_logic;
        Op_Ready      : out   std_logic;
        Op_Code       : in    Op_t;
        Op_Src        : in    std_logic_vector(12 downto 0);
        Op_Dst        : in    std_logic_vector(12 downto 0);
        Op_DstRing    : in    std_logic;
        Op_N          : in    std_logic_vector(3 downto 0);
        Op_Data       : in    Slv16Arr4_t;
        Op_Dep        : in    std_logic_vector(3 downto 0);
        Op_Zero       : in    std_logic;
        Op_Filler     : in    std_logic;
        Op_Sel        : in    std_logic;
        Op_Done       : out   std_logic;
        Op_RdData     : out   Slv16Arr4_t;
        Op_Ded        : out   std_logic_vector(3 downto 0);
        -- Memory port
        Mem_Req_Valid : out   std_logic;
        Mem_Req_Ready : in    std_logic;
        Mem_Req_Addr  : out   std_logic_vector(12 downto 0);
        Mem_Req_Write : out   std_logic;
        Mem_Req_Data  : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Valid : in    std_logic;
        Mem_Rsp_Data  : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Ded   : in    std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_dbt_mem is

    constant FDepth_c : positive := 4;
    constant Ring_c   : positive := 8192;

    type FData_t is array (0 to FDepth_c - 1) of std_logic_vector(15 downto 0);

    type State_t is (Idle_s, Run_s);

    type TwoProcess_r is record
        State    : State_t;
        Code     : Op_t;
        Src      : unsigned(12 downto 0);
        Dst      : unsigned(12 downto 0);
        DstRing  : std_logic;
        N        : natural range 0 to Chunk_c;
        Data     : Slv16Arr4_t;
        Dep      : std_logic_vector(3 downto 0);
        Zero     : std_logic;
        Filler   : std_logic;
        Sel      : std_logic;
        -- Progress: reads issued, responses of a listed read, writes issued and accepted
        RdK      : natural range 0 to Chunk_c;
        GotK     : natural range 0 to 4;
        WrK      : natural range 0 to Chunk_c;
        WrDone   : natural range 0 to Chunk_c;
        InFlight : natural range 0 to FDepth_c;
        FData    : FData_t;
        FDed     : std_logic_vector(FDepth_c - 1 downto 0);
        FCnt     : natural range 0 to FDepth_c;
        CtrlRead : std_logic;
        -- Results: the words of a listed read (the control word in word 0) and their double error flags; a copy
        -- flags a double error of any of its words in bit 0
        RdData   : Slv16Arr4_t;
        Ded      : std_logic_vector(3 downto 0);
        Done     : std_logic;
        -- Memory request register; reads with a response pending; responses to drop after a deactivation
        ReqValid : std_logic;
        ReqAddr  : std_logic_vector(12 downto 0);
        ReqWrite : std_logic;
        ReqData  : std_logic_vector(15 downto 0);
        RdPend   : natural range 0 to 7;
        Drop     : natural range 0 to 7;
    end record;

    signal r, r_next : TwoProcess_r;

begin

    p_comb : process (all) is
        variable v        : TwoProcess_r;
        variable S_v      : natural range 1 to Ring_c;
        variable Accept_v : boolean;
        variable Word_v   : std_logic_vector(15 downto 0);
        variable Rsp_v    : boolean;
        variable Pub_v    : std_logic;
        variable Hold_v   : boolean;
        variable Addr_v   : unsigned(12 downto 0);

        -- Destination address of word i: linear, or ring word (dst + i) mod s; every input is a parameter, so that
        -- the sensitivity of process (all) holds them
        function dstAddr (
            ring : std_logic;
            base : std_logic_vector(12 downto 0);
            dst  : unsigned(12 downto 0);
            s    : natural;
            i    : natural) return std_logic_vector is
            variable Pos_v : natural range 0 to 2 * Ring_c;
        begin
            if ring = '1' then
                Pos_v := to_integer(dst) + i;
                if Pos_v >= s then
                    Pos_v := Pos_v - s;
                end if;
                return std_logic_vector(unsigned(base) + to_unsigned(Pos_v mod Ring_c, 13));
            end if;
            return std_logic_vector(dst + to_unsigned(i, 13));
        end function;

    -- Comment for the style checker: subprograms above, statements below
    begin
        v      := r;
        v.Done := '0';
        S_v    := minimum(Ring_c, maximum(1, to_integer(unsigned(Cfg_RingSize))));

        -- Memory request taken; read responses (in the order of the reads)
        Accept_v := r.ReqValid = '1' and Active = '1' and Mem_Req_Ready = '1';
        if Accept_v then
            v.ReqValid := '0';
            if r.ReqWrite = '0' then
                v.RdPend := v.RdPend + 1;
            else
                v.WrDone := r.WrDone + 1;
            end if;
        end if;
        Rsp_v := false;
        if Mem_Rsp_Valid = '1' and r.RdPend > 0 then
            v.RdPend := v.RdPend - 1;
            if r.Drop > 0 then
                v.Drop := r.Drop - 1;
            else
                Rsp_v := true;
            end if;
        end if;

        case r.State is

            when Idle_s =>
                if Op_Valid = '1' then
                    v.Code     := Op_Code;
                    v.Src      := unsigned(Op_Src);
                    v.Dst      := unsigned(Op_Dst);
                    v.DstRing  := Op_DstRing;
                    v.N        := minimum(Chunk_c, to_integer(unsigned(Op_N)));
                    v.Data     := Op_Data;
                    v.Dep      := Op_Dep;
                    v.Zero     := Op_Zero;
                    v.Filler   := Op_Filler;
                    v.Sel      := Op_Sel;
                    v.RdK      := 0;
                    v.GotK     := 0;
                    v.WrK      := 0;
                    v.WrDone   := 0;
                    v.InFlight := 0;
                    v.FCnt     := 0;
                    v.CtrlRead := '0';
                    v.Ded      := (others => '0');
                    v.State    := Run_s;
                end if;

            when Run_s =>

                case r.Code is

                    when OpRead_c =>
                        -- Listed read: the addresses of Data in their order, back to back; the responses come in
                        -- the same order (architecture section 6.1)
                        if Rsp_v then
                            v.RdData(r.GotK mod 4) := Mem_Rsp_Data;
                            v.Ded(r.GotK mod 4)    := Mem_Rsp_Ded;
                            v.GotK                 := r.GotK + 1;
                            if r.GotK + 1 >= r.N then
                                v.Done  := '1';
                                v.State := Idle_s;
                            end if;
                        end if;
                        -- An address marked in Dep lies in the receive buffer that the first word read, a receive
                        -- status word, names (bit 0): its request waits for that response
                        Pub_v := Mem_Rsp_Data(StBuf_c);
                        if r.GotK > 0 then
                            Pub_v := r.RdData(0)(StBuf_c);
                        end if;
                        Hold_v := r.RdK > 0 and r.Dep(r.RdK mod 4) = '1' and r.GotK = 0 and not Rsp_v;
                        if v.ReqValid = '0' and r.RdK < r.N and not Hold_v then
                            Addr_v := unsigned(r.Data(r.RdK mod 4)(12 downto 0));
                            if r.RdK > 0 and r.Dep(r.RdK mod 4) = '1' and Pub_v = '1' then
                                Addr_v := Addr_v + 32;
                            end if;
                            v.ReqValid := '1';
                            v.ReqWrite := '0';
                            v.ReqAddr  := std_logic_vector(Addr_v);
                            v.RdK      := r.RdK + 1;
                        end if;

                    when OpCtrl_c =>
                        -- Read the control word, then write it with the new bit 0; after a double error the other
                        -- bits are written as '0' (DB-FT-05)
                        if v.ReqValid = '0' and r.RdK = 0 then
                            v.ReqValid := '1';
                            v.ReqWrite := '0';
                            v.ReqAddr  := std_logic_vector(r.Src);
                            v.RdK      := 1;
                        end if;
                        if Rsp_v then
                            v.RdData(0) := Mem_Rsp_Data;
                            v.Ded(0)    := Mem_Rsp_Ded;
                            v.CtrlRead  := '1';
                        end if;
                        if v.ReqValid = '0' and r.CtrlRead = '1' and r.WrK = 0 then
                            Word_v := r.RdData(0);
                            if r.Ded(0) = '1' then
                                Word_v := (others => '0');
                            end if;
                            Word_v(0)  := r.Sel;
                            v.ReqValid := '1';
                            v.ReqWrite := '1';
                            v.ReqAddr  := std_logic_vector(r.Src);
                            v.ReqData  := Word_v;
                            v.WrK      := 1;
                        end if;
                        if v.WrDone = 1 then
                            v.Done  := '1';
                            v.State := Idle_s;
                        end if;

                    when OpCopy_c =>
                        -- Write of the oldest word read; the low byte of the last word as zero for a filler octet
                        if v.ReqValid = '0' and r.FCnt > 0 then
                            Word_v := r.FData(0);
                            if r.Filler = '1' and r.WrK = r.N - 1 then
                                Word_v(7 downto 0) := x"00";
                            end if;
                            v.ReqValid := '1';
                            v.ReqWrite := '1';
                            v.ReqAddr  := dstAddr(r.DstRing, Cfg_RingBase, r.Dst, S_v, r.WrK);
                            v.ReqData  := Word_v;
                            v.WrK      := r.WrK + 1;

                            for i in 0 to FDepth_c - 2 loop
                                v.FData(i) := r.FData(i + 1);
                                v.FDed(i)  := r.FDed(i + 1);
                            end loop;

                            v.FCnt := r.FCnt - 1;
                        end if;
                        -- Words returned
                        if Rsp_v and r.InFlight > 0 then
                            v.FData(v.FCnt) := Mem_Rsp_Data;
                            v.FDed(v.FCnt)  := Mem_Rsp_Ded;
                            v.FCnt          := v.FCnt + 1;
                            v.InFlight      := v.InFlight - 1;
                            if Mem_Rsp_Ded = '1' then
                                v.Ded(0) := '1';
                            end if;
                        end if;
                        -- Reads, at most four words read and not yet written
                        if v.ReqValid = '0' and r.RdK < r.N and r.InFlight + r.FCnt < FDepth_c then
                            v.ReqValid := '1';
                            v.ReqWrite := '0';
                            v.ReqAddr  := std_logic_vector(r.Src + to_unsigned(r.RdK, 13));
                            v.RdK      := r.RdK + 1;
                            v.InFlight := v.InFlight + 1;
                        end if;
                        if v.WrDone = r.N then
                            v.Done  := '1';
                            v.State := Idle_s;
                        end if;

                    -- OpWrite_c
                    when others =>
                        if v.ReqValid = '0' and r.WrK < r.N then
                            Word_v := (others => '0');
                            if r.Zero = '0' then
                                Word_v := r.Data(r.WrK mod 4);
                            end if;
                            v.ReqValid := '1';
                            v.ReqWrite := '1';
                            v.ReqAddr  := dstAddr(r.DstRing, Cfg_RingBase, r.Dst, S_v, r.WrK);
                            v.ReqData  := Word_v;
                            v.WrK      := r.WrK + 1;
                        end if;
                        if v.WrDone = r.N then
                            v.Done  := '1';
                            v.State := Idle_s;
                        end if;

                end case;

            -- coverage off
            when others =>
                v.State := Idle_s;
            -- coverage on

        end case;

        -- Deactivation: everything stops, the responses of reads in flight are dropped (DB-EN-03)
        if Active = '0' then
            v.State    := Idle_s;
            v.ReqValid := '0';
            v.FCnt     := 0;
            v.InFlight := 0;
            v.Done     := '0';
            v.Drop     := v.RdPend;
        end if;

        r_next <= v;
    end process;

    -- Outputs
    Op_Ready      <= '1' when r.State = Idle_s and Active = '1' else '0';
    Op_Done       <= r.Done;
    Op_RdData     <= r.RdData;
    Op_Ded        <= r.Ded;
    Mem_Req_Valid <= r.ReqValid and Active;
    Mem_Req_Addr  <= r.ReqAddr;
    Mem_Req_Write <= r.ReqWrite;
    Mem_Req_Data  <= r.ReqData;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.State    <= Idle_s;
                r.ReqValid <= '0';
                r.RdPend   <= 0;
                r.Drop     <= 0;
                r.FCnt     <= 0;
                r.InFlight <= 0;
                r.Done     <= '0';
                r.Ded      <= (others => '0');
            end if;
        end if;
    end process;

end architecture;
