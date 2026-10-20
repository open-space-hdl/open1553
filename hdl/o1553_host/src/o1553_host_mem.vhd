---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Buffer memory of the Open1553 host interface (HI-3): 8192 words of 16 bits in an olo_ft_ram_sp_scrub,
-- shared by the protocol engine, the host and the initialisation in this priority (olo_base_arb_prio,
-- combinational grant). The host access queues the writes of the host and holds one read; the
-- initialisation writes the default tables and zeros after the reset. Read responses return
-- memLatency cycles after their acceptance, routed to their requester; the error flags of the reads
-- go out per requester.
--
-- Documentation: hdl/o1553_host/docs/architecture.md (section 5)

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library olo;
    use olo.olo_ft_pkg_ecc.all;

library work;
    use work.o1553_host_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity o1553_host_mem is
    generic (
        ClkFreq_g      : real;
        RamRdLatency_g : positive range 1 to 4 := 1;
        EccPipeline_g  : natural range 0 to 2  := 1;
        ScrubPeriod_g  : real                  := 0.0
    );
    port (
        Clk            : in    std_logic;
        Rst            : in    std_logic;
        -- Memory port of the protocol engine
        Mem_Req_Valid  : in    std_logic;
        Mem_Req_Ready  : out   std_logic;
        Mem_Req_Addr   : in    std_logic_vector(12 downto 0);
        Mem_Req_Write  : in    std_logic;
        Mem_Req_WrData : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Valid  : out   std_logic;
        Mem_Rsp_Data   : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Ded    : out   std_logic;
        Mem_InitDone   : out   std_logic;
        -- Host access (memory window)
        Hst_Wr         : in    std_logic;
        Hst_Rd         : in    std_logic;
        Hst_Addr       : in    std_logic_vector(12 downto 0);
        Hst_WrData     : in    std_logic_vector(15 downto 0);
        Hst_RdValid    : out   std_logic;
        Hst_RdData     : out   std_logic_vector(15 downto 0);
        -- Error injection into the next write
        ErrInj_BitFlip : in    std_logic_vector(eccCodewordWidth(16) - 1 downto 0);
        ErrInj_Valid   : in    std_logic;
        -- Scrubber
        Scrub_Enable   : in    std_logic;
        Scrub_PassDone : out   std_logic;
        Scrub_Overrun  : out   std_logic;
        -- Single and double errors per source: 0 protocol reads, 1 host reads, 2 scrubber
        Ecc_Sec        : out   std_logic_vector(2 downto 0);
        Ecc_Ded        : out   std_logic_vector(2 downto 0)
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of o1553_host_mem is

    -- Read latency of olo_ft_ram_sp_scrub; the output register adds one cycle (memLatency)
    constant RdLat_c : positive := RamRdLatency_g + EccPipeline_g;

    -- Requesters of the arbiter: the highest index has priority
    constant ReqInit_c : natural := 0;
    constant ReqHost_c : natural := 1;
    constant ReqProt_c : natural := 2;

    -- Default words of the illegal command tables (word addresses 0x0100 to 0x01FF)
    type Table_t is array (0 to 255) of std_logic_vector(15 downto 0);

    function tableInit return Table_t is
        variable Table_v : Table_t;
    begin

        for i in Table_v'range loop
            Table_v(i) := tableDefault(i);
        end loop;

        return Table_v;
    end function;

    constant Table_c : Table_t := tableInit;

    type QAddr_t is array (0 to HostWrQueue_c - 1) of std_logic_vector(12 downto 0);
    type QData_t is array (0 to HostWrQueue_c - 1) of std_logic_vector(15 downto 0);

    type TwoProcess_r is record
        -- Host access: queued writes and one read
        QAddr      : QAddr_t;
        QData      : QData_t;
        QCnt       : natural range 0 to HostWrQueue_c;
        RdPend     : std_logic;
        RdAddr     : std_logic_vector(12 downto 0);
        -- Initialisation
        InitAddr   : unsigned(12 downto 0);
        InitDone   : std_logic;
        -- Owner of the reads in flight, aligned with RdValid at index RdLat_c
        OwnProt    : std_logic_vector(1 to RdLat_c);
        OwnHost    : std_logic_vector(1 to RdLat_c);
        -- Output register
        RspValid   : std_logic;
        RspData    : std_logic_vector(15 downto 0);
        RspDed     : std_logic;
        HstRdValid : std_logic;
        HstRdData  : std_logic_vector(15 downto 0);
        EccSec     : std_logic_vector(2 downto 0);
        EccDed     : std_logic_vector(2 downto 0);
    end record;

    signal r, r_next : TwoProcess_r;

    signal Req         : std_logic_vector(2 downto 0);
    signal Grant       : std_logic_vector(2 downto 0);
    signal RamAddr     : std_logic_vector(12 downto 0);
    signal RamWrEna    : std_logic;
    signal RamWrData   : std_logic_vector(15 downto 0);
    signal RamRdEna    : std_logic;
    signal RamRdData   : std_logic_vector(15 downto 0);
    signal RamRdValid  : std_logic;
    signal RamRdEccSec : std_logic;
    signal RamRdEccDed : std_logic;
    signal ScrubEccSec : std_logic;
    signal ScrubEccDed : std_logic;

begin

    -- Requests: the protocol engine, the host access (a queued write before the read), the initialisation
    Req(ReqProt_c) <= Mem_Req_Valid;
    Req(ReqHost_c) <= '1' when r.QCnt > 0 or r.RdPend = '1' else '0';
    Req(ReqInit_c) <= not r.InitDone;

    i_arb : entity olo.olo_base_arb_prio
        generic map (
            Width_g   => 3,
            Latency_g => 0
        )
        port map (
            Clk       => Clk,
            Rst       => Rst,
            In_Req    => Req,
            Out_Grant => Grant
        );

    p_comb : process (all) is
        variable v       : TwoProcess_r;
        variable HstWr_v : boolean;
    begin
        v := r;

        -- Granted request on the memory port (HI-MEM-02); the scrubber uses the cycles without one
        RamAddr   <= (others => '0');
        RamWrEna  <= '0';
        RamWrData <= (others => '0');
        RamRdEna  <= '0';
        HstWr_v   := r.QCnt > 0;
        if Grant(ReqProt_c) = '1' then
            RamAddr   <= Mem_Req_Addr;
            RamWrEna  <= Mem_Req_Write;
            RamWrData <= Mem_Req_WrData;
            RamRdEna  <= not Mem_Req_Write;
        elsif Grant(ReqHost_c) = '1' then
            if HstWr_v then
                RamAddr   <= r.QAddr(0);
                RamWrEna  <= '1';
                RamWrData <= r.QData(0);
            else
                RamAddr  <= r.RdAddr;
                RamRdEna <= '1';
            end if;
        elsif Grant(ReqInit_c) = '1' then
            RamAddr  <= std_logic_vector(r.InitAddr);
            RamWrEna <= '1';
            if r.InitAddr(12 downto 8) = "00001" then
                RamWrData <= Table_c(to_integer(r.InitAddr(7 downto 0)));
            end if;
        end if;

        -- Host access served: the oldest queued write, else the read
        if Grant(ReqHost_c) = '1' then
            if HstWr_v then

                for i in 0 to HostWrQueue_c - 2 loop
                    v.QAddr(i) := r.QAddr(i + 1);
                    v.QData(i) := r.QData(i + 1);
                end loop;

                v.QCnt := r.QCnt - 1;
            else
                v.RdPend := '0';
            end if;
        end if;

        -- New access of the host. Writes come at least 4 cycles apart from olo_axi_lite_slave and are requested
        -- from the cycle after their arrival, so the queue holds the writes of every run of up to
        -- 4 x HostWrQueue_c - 1 consecutive requests of the protocol engine; a read holds the host port until its
        -- response, so it waits behind the queued writes (architecture 5.2)
        if Hst_Wr = '1' and v.QCnt < HostWrQueue_c then
            v.QAddr(v.QCnt) := Hst_Addr;
            v.QData(v.QCnt) := Hst_WrData;
            v.QCnt          := v.QCnt + 1;
        end if;
        if Hst_Rd = '1' then
            v.RdPend := '1';
            v.RdAddr := Hst_Addr;
        end if;

        -- Initialisation: every word once, with the lowest priority (HI-MEM-04)
        if Grant(ReqInit_c) = '1' then
            if r.InitAddr = MemWords_c - 1 then
                v.InitDone := '1';
            else
                v.InitAddr := r.InitAddr + 1;
            end if;
        end if;

        -- Owner of each read, delayed by the read latency of the RAM
        v.OwnProt(1) := Grant(ReqProt_c) and not Mem_Req_Write;
        v.OwnHost(1) := '1' when Grant(ReqHost_c) = '1' and not HstWr_v else '0';

        for i in 2 to RdLat_c loop
            v.OwnProt(i) := r.OwnProt(i - 1);
            v.OwnHost(i) := r.OwnHost(i - 1);
        end loop;

        -- Responses: to the protocol engine with the double error flag; to the host only without a double
        -- error, so that the read time-out of the host port answers a read with a double error (HI-HP-05)
        v.RspValid   := RamRdValid and r.OwnProt(RdLat_c);
        v.RspData    := RamRdData;
        v.RspDed     := RamRdValid and r.OwnProt(RdLat_c) and RamRdEccDed;
        v.HstRdValid := RamRdValid and r.OwnHost(RdLat_c) and not RamRdEccDed;
        v.HstRdData  := RamRdData;

        -- Error flags per source (HI-ECC-01)
        v.EccSec(0) := RamRdValid and r.OwnProt(RdLat_c) and RamRdEccSec;
        v.EccDed(0) := RamRdValid and r.OwnProt(RdLat_c) and RamRdEccDed;
        v.EccSec(1) := RamRdValid and r.OwnHost(RdLat_c) and RamRdEccSec;
        v.EccDed(1) := RamRdValid and r.OwnHost(RdLat_c) and RamRdEccDed;
        v.EccSec(2) := ScrubEccSec;
        v.EccDed(2) := ScrubEccDed;

        r_next <= v;
    end process;

    Mem_Req_Ready <= Grant(ReqProt_c);
    Mem_Rsp_Valid <= r.RspValid;
    Mem_Rsp_Data  <= r.RspData;
    Mem_Rsp_Ded   <= r.RspDed;
    Mem_InitDone  <= r.InitDone;
    Hst_RdValid   <= r.HstRdValid;
    Hst_RdData    <= r.HstRdData;
    Ecc_Sec       <= r.EccSec;
    Ecc_Ded       <= r.EccDed;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.QAddr      <= (others => (others => '0'));
                r.QData      <= (others => (others => '0'));
                r.QCnt       <= 0;
                r.RdPend     <= '0';
                r.RdAddr     <= (others => '0');
                r.InitAddr   <= (others => '0');
                r.InitDone   <= '0';
                r.OwnProt    <= (others => '0');
                r.OwnHost    <= (others => '0');
                r.RspValid   <= '0';
                r.RspData    <= (others => '0');
                r.RspDed     <= '0';
                r.HstRdValid <= '0';
                r.HstRdData  <= (others => '0');
                r.EccSec     <= (others => '0');
                r.EccDed     <= (others => '0');
            end if;
        end if;
    end process;

    -- SECDED buffer memory with scrubber (HI-MEM-01)
    i_ram : entity olo.olo_ft_ram_sp_scrub
        generic map (
            Depth_g        => MemWords_c,
            Width_g        => 16,
            RamRdLatency_g => RamRdLatency_g,
            EccPipeline_g  => EccPipeline_g,
            ScrubClkHz_g   => ClkFreq_g,
            ScrubPeriod_g  => ScrubPeriod_g
        )
        port map (
            Clk            => Clk,
            Rst            => Rst,
            Addr           => RamAddr,
            WrEna          => RamWrEna,
            WrData         => RamWrData,
            RdEna          => RamRdEna,
            RdData         => RamRdData,
            RdValid        => RamRdValid,
            RdEccSec       => RamRdEccSec,
            RdEccDed       => RamRdEccDed,
            ErrInj_BitFlip => ErrInj_BitFlip,
            ErrInj_Valid   => ErrInj_Valid,
            Scrub_Enable   => Scrub_Enable,
            Scrub_EccSec   => ScrubEccSec,
            Scrub_EccDed   => ScrubEccDed,
            Scrub_PassDone => Scrub_PassDone,
            Scrub_Overrun  => Scrub_Overrun
        );

end architecture;
