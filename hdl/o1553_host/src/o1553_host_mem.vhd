---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Buffer memory of the Open1553 host interface (HI-3): 8192 words of 16 bits in an olo_ft_ram_sp_scrub,
-- shared by the host access, the RT, the BC, the BM, the data block transfer engine of the RT (DB-1) and the
-- initialisation in this priority (olo_base_arb_prio,
-- combinational grant). The host access holds one access of the host and takes the memory in the cycle
-- after it arrives, so every host write reaches the memory and a request of the RT waits at most one cycle;
-- the initialisation writes the default tables and zeros after the reset. Read responses return memLatency
-- cycles after their acceptance, only to the owner of the read; the error flags of the reads go out per source
-- (the reads of the RT, the BC, the BM and DB-1 are the protocol reads).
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
        Clk               : in    std_logic;
        Rst               : in    std_logic;
        -- Memory port of the RT
        Mem_Req_Valid     : in    std_logic;
        Mem_Req_Ready     : out   std_logic;
        Mem_Req_Addr      : in    std_logic_vector(12 downto 0);
        Mem_Req_Write     : in    std_logic;
        Mem_Req_WrData    : in    std_logic_vector(15 downto 0);
        Mem_Rsp_Valid     : out   std_logic;
        Mem_Rsp_Data      : out   std_logic_vector(15 downto 0);
        Mem_Rsp_Ded       : out   std_logic;
        Mem_InitDone      : out   std_logic;
        -- Memory port of the BC
        BcMem_Req_Valid   : in    std_logic;
        BcMem_Req_Ready   : out   std_logic;
        BcMem_Req_Addr    : in    std_logic_vector(12 downto 0);
        BcMem_Req_Write   : in    std_logic;
        BcMem_Req_WrData  : in    std_logic_vector(15 downto 0);
        BcMem_Rsp_Valid   : out   std_logic;
        BcMem_Rsp_Data    : out   std_logic_vector(15 downto 0);
        BcMem_Rsp_Ded     : out   std_logic;
        -- Memory port of the BM
        BmMem_Req_Valid   : in    std_logic;
        BmMem_Req_Ready   : out   std_logic;
        BmMem_Req_Addr    : in    std_logic_vector(12 downto 0);
        BmMem_Req_Write   : in    std_logic;
        BmMem_Req_WrData  : in    std_logic_vector(15 downto 0);
        BmMem_Rsp_Valid   : out   std_logic;
        BmMem_Rsp_Data    : out   std_logic_vector(15 downto 0);
        BmMem_Rsp_Ded     : out   std_logic;
        -- Memory port of DB-1
        DbtMem_Req_Valid  : in    std_logic;
        DbtMem_Req_Ready  : out   std_logic;
        DbtMem_Req_Addr   : in    std_logic_vector(12 downto 0);
        DbtMem_Req_Write  : in    std_logic;
        DbtMem_Req_WrData : in    std_logic_vector(15 downto 0);
        DbtMem_Rsp_Valid  : out   std_logic;
        DbtMem_Rsp_Data   : out   std_logic_vector(15 downto 0);
        DbtMem_Rsp_Ded    : out   std_logic;
        -- Host access (memory window)
        Hst_Wr            : in    std_logic;
        Hst_Rd            : in    std_logic;
        Hst_Addr          : in    std_logic_vector(12 downto 0);
        Hst_WrData        : in    std_logic_vector(15 downto 0);
        Hst_RdValid       : out   std_logic;
        Hst_RdData        : out   std_logic_vector(15 downto 0);
        -- Error injection into the next write
        ErrInj_BitFlip    : in    std_logic_vector(eccCodewordWidth(16) - 1 downto 0);
        ErrInj_Valid      : in    std_logic;
        -- Scrubber
        Scrub_Enable      : in    std_logic;
        Scrub_PassDone    : out   std_logic;
        Scrub_Overrun     : out   std_logic;
        -- Single and double errors per source: 0 protocol reads (RT, BC, BM and DB-1), 1 host reads, 2 scrubber
        Ecc_Sec           : out   std_logic_vector(2 downto 0);
        Ecc_Ded           : out   std_logic_vector(2 downto 0)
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
    constant ReqDbt_c  : natural := 1;
    constant ReqBm_c   : natural := 2;
    constant ReqBc_c   : natural := 3;
    constant ReqRt_c   : natural := 4;
    constant ReqHost_c : natural := 5;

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

    type TwoProcess_r is record
        -- Host access: one write or one read
        WrPend      : std_logic;
        WrAddr      : std_logic_vector(12 downto 0);
        WrData      : std_logic_vector(15 downto 0);
        RdPend      : std_logic;
        RdAddr      : std_logic_vector(12 downto 0);
        -- Initialisation
        InitAddr    : unsigned(12 downto 0);
        InitDone    : std_logic;
        -- Owner of the reads in flight, one bit per requester, aligned with RdValid at index RdLat_c
        OwnRt       : std_logic_vector(1 to RdLat_c);
        OwnBc       : std_logic_vector(1 to RdLat_c);
        OwnBm       : std_logic_vector(1 to RdLat_c);
        OwnDbt      : std_logic_vector(1 to RdLat_c);
        OwnHost     : std_logic_vector(1 to RdLat_c);
        -- Output register
        RspValid    : std_logic;
        RspData     : std_logic_vector(15 downto 0);
        RspDed      : std_logic;
        BcRspValid  : std_logic;
        BcRspDed    : std_logic;
        BmRspValid  : std_logic;
        BmRspDed    : std_logic;
        DbtRspValid : std_logic;
        DbtRspDed   : std_logic;
        HstRdValid  : std_logic;
        HstRdData   : std_logic_vector(15 downto 0);
        EccSec      : std_logic_vector(2 downto 0);
        EccDed      : std_logic_vector(2 downto 0);
    end record;

    signal r, r_next : TwoProcess_r;

    signal Req         : std_logic_vector(5 downto 0);
    signal Grant       : std_logic_vector(5 downto 0);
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

    -- Requests: the host access, the RT, the BC, the BM, DB-1, the initialisation. olo_axi_lite_slave presents the
    -- accesses of the host at least 3 cycles apart, and each takes one cycle of the memory, so a request of the RT
    -- waits at most one cycle (HI-MEM-02, MemWait of o1553_rt), a request of the BC as well while the RT makes
    -- none (HI-MEM-06); the BM is never active beside the BC and waits for the host access and the RT
    -- (HI-MEM-07); DB-1 waits for the host access, the RT and the BM (HI-MEM-08). The grant is decided in every
    -- cycle: a request that the BC, the BM or DB-1 withdraws leaves no grant behind
    Req(ReqHost_c) <= r.WrPend or r.RdPend;
    Req(ReqRt_c)   <= Mem_Req_Valid;
    Req(ReqBc_c)   <= BcMem_Req_Valid;
    Req(ReqBm_c)   <= BmMem_Req_Valid;
    Req(ReqDbt_c)  <= DbtMem_Req_Valid;
    Req(ReqInit_c) <= not r.InitDone;

    i_arb : entity olo.olo_base_arb_prio
        generic map (
            Width_g   => 6,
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
        variable Prot_v  : std_logic;
    begin
        v := r;

        -- Granted request on the memory port (HI-MEM-02); the scrubber uses the cycles without one
        RamAddr   <= (others => '0');
        RamWrEna  <= '0';
        RamWrData <= (others => '0');
        RamRdEna  <= '0';
        HstWr_v   := r.WrPend = '1';
        if Grant(ReqHost_c) = '1' then
            if HstWr_v then
                RamAddr   <= r.WrAddr;
                RamWrEna  <= '1';
                RamWrData <= r.WrData;
            else
                RamAddr  <= r.RdAddr;
                RamRdEna <= '1';
            end if;
        elsif Grant(ReqRt_c) = '1' then
            RamAddr   <= Mem_Req_Addr;
            RamWrEna  <= Mem_Req_Write;
            RamWrData <= Mem_Req_WrData;
            RamRdEna  <= not Mem_Req_Write;
        elsif Grant(ReqBc_c) = '1' then
            RamAddr   <= BcMem_Req_Addr;
            RamWrEna  <= BcMem_Req_Write;
            RamWrData <= BcMem_Req_WrData;
            RamRdEna  <= not BcMem_Req_Write;
        elsif Grant(ReqBm_c) = '1' then
            RamAddr   <= BmMem_Req_Addr;
            RamWrEna  <= BmMem_Req_Write;
            RamWrData <= BmMem_Req_WrData;
            RamRdEna  <= not BmMem_Req_Write;
        elsif Grant(ReqDbt_c) = '1' then
            RamAddr   <= DbtMem_Req_Addr;
            RamWrEna  <= DbtMem_Req_Write;
            RamWrData <= DbtMem_Req_WrData;
            RamRdEna  <= not DbtMem_Req_Write;
        elsif Grant(ReqInit_c) = '1' then
            RamAddr  <= std_logic_vector(r.InitAddr);
            RamWrEna <= '1';
            if r.InitAddr(12 downto 8) = "00001" then
                RamWrData <= Table_c(to_integer(r.InitAddr(7 downto 0)));
            end if;
        end if;

        -- Host access served in the cycle after its arrival
        if Grant(ReqHost_c) = '1' then
            if HstWr_v then
                v.WrPend := '0';
            else
                v.RdPend := '0';
            end if;
        end if;

        -- New access of the host (architecture 5.2). olo_axi_lite_slave has answered a write already and
        -- cannot hold it; the write is taken here and written in the next cycle, before the next access of the
        -- slave can arrive
        if Hst_Wr = '1' then
            v.WrPend := '1';
            v.WrAddr := Hst_Addr;
            v.WrData := Hst_WrData;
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

        -- Owner of each read, delayed by the read latency of the RAM (HI-MEM-05)
        v.OwnRt(1)   := Grant(ReqRt_c) and not Mem_Req_Write;
        v.OwnBc(1)   := Grant(ReqBc_c) and not BcMem_Req_Write;
        v.OwnBm(1)   := Grant(ReqBm_c) and not BmMem_Req_Write;
        v.OwnDbt(1)  := Grant(ReqDbt_c) and not DbtMem_Req_Write;
        v.OwnHost(1) := '1' when Grant(ReqHost_c) = '1' and not HstWr_v else '0';

        for i in 2 to RdLat_c loop
            v.OwnRt(i)   := r.OwnRt(i - 1);
            v.OwnBc(i)   := r.OwnBc(i - 1);
            v.OwnBm(i)   := r.OwnBm(i - 1);
            v.OwnDbt(i)  := r.OwnDbt(i - 1);
            v.OwnHost(i) := r.OwnHost(i - 1);
        end loop;

        -- Responses: to the RT, the BC, the BM or DB-1, the owner of the read, with the double error flag; to the host only
        -- without a double error, so that the read time-out of the host port answers a read with a double error
        -- (HI-HP-05)
        v.RspValid    := RamRdValid and r.OwnRt(RdLat_c);
        v.RspData     := RamRdData;
        v.RspDed      := RamRdValid and r.OwnRt(RdLat_c) and RamRdEccDed;
        v.BcRspValid  := RamRdValid and r.OwnBc(RdLat_c);
        v.BcRspDed    := RamRdValid and r.OwnBc(RdLat_c) and RamRdEccDed;
        v.BmRspValid  := RamRdValid and r.OwnBm(RdLat_c);
        v.BmRspDed    := RamRdValid and r.OwnBm(RdLat_c) and RamRdEccDed;
        v.DbtRspValid := RamRdValid and r.OwnDbt(RdLat_c);
        v.DbtRspDed   := RamRdValid and r.OwnDbt(RdLat_c) and RamRdEccDed;
        v.HstRdValid  := RamRdValid and r.OwnHost(RdLat_c) and not RamRdEccDed;
        v.HstRdData   := RamRdData;

        -- Error flags per source; the reads of the RT, the BC, the BM and DB-1 are the protocol reads (HI-ECC-01,
        -- HI-ECC-03 to HI-ECC-05)
        Prot_v      := r.OwnRt(RdLat_c) or r.OwnBc(RdLat_c) or r.OwnBm(RdLat_c) or r.OwnDbt(RdLat_c);
        v.EccSec(0) := RamRdValid and Prot_v and RamRdEccSec;
        v.EccDed(0) := RamRdValid and Prot_v and RamRdEccDed;
        v.EccSec(1) := RamRdValid and r.OwnHost(RdLat_c) and RamRdEccSec;
        v.EccDed(1) := RamRdValid and r.OwnHost(RdLat_c) and RamRdEccDed;
        v.EccSec(2) := ScrubEccSec;
        v.EccDed(2) := ScrubEccDed;

        r_next <= v;
    end process;

    Mem_Req_Ready    <= Grant(ReqRt_c);
    Mem_Rsp_Valid    <= r.RspValid;
    Mem_Rsp_Data     <= r.RspData;
    Mem_Rsp_Ded      <= r.RspDed;
    BcMem_Req_Ready  <= Grant(ReqBc_c);
    BcMem_Rsp_Valid  <= r.BcRspValid;
    BcMem_Rsp_Data   <= r.RspData;
    BcMem_Rsp_Ded    <= r.BcRspDed;
    BmMem_Req_Ready  <= Grant(ReqBm_c);
    BmMem_Rsp_Valid  <= r.BmRspValid;
    BmMem_Rsp_Data   <= r.RspData;
    BmMem_Rsp_Ded    <= r.BmRspDed;
    DbtMem_Req_Ready <= Grant(ReqDbt_c);
    DbtMem_Rsp_Valid <= r.DbtRspValid;
    DbtMem_Rsp_Data  <= r.RspData;
    DbtMem_Rsp_Ded   <= r.DbtRspDed;
    Mem_InitDone     <= r.InitDone;
    Hst_RdValid      <= r.HstRdValid;
    Hst_RdData       <= r.HstRdData;
    Ecc_Sec          <= r.EccSec;
    Ecc_Ded          <= r.EccDed;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.WrPend      <= '0';
                r.WrAddr      <= (others => '0');
                r.WrData      <= (others => '0');
                r.RdPend      <= '0';
                r.RdAddr      <= (others => '0');
                r.InitAddr    <= (others => '0');
                r.InitDone    <= '0';
                r.OwnRt       <= (others => '0');
                r.OwnBc       <= (others => '0');
                r.OwnBm       <= (others => '0');
                r.OwnDbt      <= (others => '0');
                r.OwnHost     <= (others => '0');
                r.RspValid    <= '0';
                r.RspData     <= (others => '0');
                r.RspDed      <= '0';
                r.BcRspValid  <= '0';
                r.BcRspDed    <= '0';
                r.BmRspValid  <= '0';
                r.BmRspDed    <= '0';
                r.DbtRspValid <= '0';
                r.DbtRspDed   <= '0';
                r.HstRdValid  <= '0';
                r.HstRdData   <= (others => '0');
                r.EccSec      <= (others => '0');
                r.EccDed      <= (others => '0');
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
