---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Package of the o1553_host testbench: signals between the test sequence and the harness, the
-- default tables of the specification (section 6), written from the specification independently of
-- the RTL, the fill pattern and the reference model of the buffer memory.
--
-- Documentation: hdl/o1553_host/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

---------------------------------------------------------------------------------------------------
-- Package Header
---------------------------------------------------------------------------------------------------
package o1553_host_tb_pkg is

    constant TbMemWords_c : positive := 8192;

    -- Clock (harness) and reset input (test sequence); outputs of the DUT
    signal TbClk         : std_logic := '0';
    signal TbRstIn       : std_logic := '1';
    signal TbRst         : std_logic;
    signal TbIrq         : std_logic;
    signal TbInitDone    : std_logic;
    signal TbLogWrIdx    : std_logic_vector(7 downto 0);
    signal TbTimeTag     : std_logic_vector(31 downto 0);
    signal TbEccDedEvent : std_logic;

    -- Error injection into the buffer memory
    signal TbErrInjFlip  : std_logic_vector(21 downto 0) := (others => '0');
    signal TbErrInjValid : std_logic                     := '0';

    -- Record events and indications of the RT, driven by the test sequence
    signal TbLogPush     : std_logic                     := '0';
    signal TbLogIrq      : std_logic                     := '0';
    signal TbRtTimeSync  : std_logic                     := '0';
    signal TbRtFrameSync : std_logic                     := '0';
    signal TbRtSyncData  : std_logic_vector(15 downto 0) := (others => '0');
    signal TbRtResetReq  : std_logic                     := '0';
    signal TbRtSelfTest  : std_logic                     := '0';

    -- State inputs of the RT and of the codec, driven by the test sequence
    signal TbStatAddr        : std_logic_vector(4 downto 0)  := (others => '0');
    signal TbStatAddrValid   : std_logic                     := '0';
    signal TbStatAddrErr     : std_logic_vector(1 downto 0)  := (others => '0');
    signal TbStatStatusWord  : std_logic_vector(15 downto 0) := (others => '0');
    signal TbStatLastCmd     : std_logic_vector(15 downto 0) := (others => '0');
    signal TbStatBit         : std_logic_vector(15 downto 0) := (others => '0');
    signal TbStatTfInhibit   : std_logic                     := '0';
    signal TbStatHealth      : std_logic_vector(15 downto 0) := (others => '0');
    signal TbStatFrame       : std_logic_vector(7 downto 0)  := (others => '0');
    signal TbStatTxInUse     : std_logic                     := '0';
    signal TbStatTxInUseSa   : std_logic_vector(4 downto 0)  := (others => '0');
    signal TbStatTxInUseBuf  : std_logic                     := '0';
    signal TbStatTxInUsePend : std_logic                     := '0';
    signal TbStatMsgActive   : std_logic                     := '0';
    signal TbStatTxEn        : std_logic_vector(1 downto 0)  := (others => '0');
    signal TbStatShutdown    : std_logic_vector(1 downto 0)  := (others => '0');
    signal TbStatFailSafe    : std_logic_vector(1 downto 0)  := (others => '0');

    -- Configuration outputs of the DUT
    signal TbCfgRtEn       : std_logic;
    signal TbCfgBcstEn     : std_logic;
    signal TbCfgIllegalEn  : std_logic;
    signal TbCfgLogErrors  : std_logic;
    signal TbCfgRespTime   : std_logic_vector(15 downto 0);
    signal TbCfgServiceReq : std_logic;
    signal TbCfgBusy       : std_logic;
    signal TbCfgSubsysFlag : std_logic;
    signal TbCfgTermFlag   : std_logic;
    signal TbCfgVector     : std_logic_vector(15 downto 0);
    signal TbCfgBitHost    : std_logic_vector(7 downto 0);
    signal TbCfgBitClr     : std_logic_vector(7 downto 0);
    signal TbCfgWrapEn     : std_logic;
    signal TbCfgTimeEn     : std_logic;
    signal TbCfgFrameEn    : std_logic;
    signal TbCfgHealthEn   : std_logic;
    signal TbCfgHealthSet  : std_logic_vector(15 downto 0);
    signal TbCfgAddrCheck  : std_logic;
    signal TbCfgBusEn      : std_logic_vector(1 downto 0);
    signal TbCfgMonEn      : std_logic;

    -- Pulse outputs, counted by the harness: cycles with the output active, rising edges of the
    -- activity, OR of the values seen
    signal TbAddrCheckCyc : natural                       := 0;
    signal TbAddrCheckPls : natural                       := 0;
    signal TbBitClrCyc    : natural                       := 0;
    signal TbBitClrPls    : natural                       := 0;
    signal TbBitClrOr     : std_logic_vector(7 downto 0)  := (others => '0');
    signal TbHealthSetCyc : natural                       := 0;
    signal TbHealthSetPls : natural                       := 0;
    signal TbHealthSetOr  : std_logic_vector(15 downto 0) := (others => '0');
    signal TbDedEvtCyc    : natural                       := 0;
    signal TbDedEvtPls    : natural                       := 0;

    -- Requester model of the memory port (harness): generated traffic in the word addresses Lo to Hi
    -- RT: the access shapes of o1553_rt (lookup pairs, single data words, publications, 8-write records, a
    --     lookup followed by a record, the end of a message), each followed by 64 to 100 free cycles
    -- Burst: runs of 16 consecutive requests, each followed by 48 to 60 free cycles
    -- Sweep: one read per cycle from Lo to Hi, then off
    -- Hog: one read per cycle without end
    type TbReqMode_t is (TbReqOff, TbReqRt, TbReqBurst, TbReqSweep, TbReqHog);

    signal TbReqMode    : TbReqMode_t := TbReqOff;
    signal TbReqLo      : natural     := 0;
    signal TbReqHi      : natural     := TbMemWords_c - 1;
    signal TbReqWrites  : boolean     := true;
    signal TbReqCheck   : boolean     := true;
    -- Requests accepted, responses received, responses outstanding; generation idle (between operations)
    signal TbReqAcc     : natural := 0;
    signal TbReqRsp     : natural := 0;
    signal TbReqOut     : natural := 0;
    signal TbReqIdle    : boolean := true;
    -- Longest wait of a request for the memory and the cycles waited in total
    signal TbReqWaitMax : natural := 0;
    signal TbReqWaits   : natural := 0;
    -- Directed request of the test sequence (toggle TbDirReq; the model toggles TbDirAck with the response)
    signal TbDirReq     : boolean                       := false;
    signal TbDirAddr    : natural                       := 0;
    signal TbDirWrite   : std_logic                     := '0';
    signal TbDirData    : std_logic_vector(15 downto 0) := (others => '0');
    signal TbDirAck     : boolean                       := false;
    signal TbDirRspData : std_logic_vector(15 downto 0) := (others => '0');
    signal TbDirRspDed  : std_logic                     := '0';

    -- Host port monitor (harness): cycles from the read address handshake to the read data handshake
    signal TbRdLatMax   : natural                      := 0;
    signal TbRdLatLast  : natural                      := 0;
    signal TbRdRespLast : std_logic_vector(1 downto 0) := "00";
    signal TbRdCount    : natural                      := 0;
    signal TbRdLatClr   : boolean                      := false;
    -- Event pulsed by the harness in the cycle in which the register file takes the next write (the cycle after the
    -- write data handshake) plus TbEvAtWrOfs: 0 RECORD, 2 TIME_SYNC, 3 FRAME_SYNC, 4 RESET_REQ, 5 SELF_TEST,
    -- 6 BIT (bit 0 of the BIT word rises), 10 to 19 the event of the BC flag at that IRQ bit; -1 none
    signal TbEvAtWr     : integer := -1;
    signal TbEvAtWrOfs  : integer := 0;

    -- Conflicts observed on the memory (coverpoint CONFLICT): protocol request with a host access to the memory
    -- window in progress, during the initialisation, both
    signal TbCovProtHost     : boolean := false;
    signal TbCovProtInit     : boolean := false;
    signal TbCovHostInit     : boolean := false;
    signal TbCovProtHostInit : boolean := false;

    -- Requester model of the memory port of the BC (harness): generated traffic in the word addresses Lo to Hi
    -- Shapes: the jobs of o1553_bc (fetch of a slot and its descriptor, data word read and write, publication,
    --         status table, record, latch walk with up to 15 reads in consecutive cycles, read of a count followed
    --         by its write), each followed by 0 to 20 free cycles
    -- Hog: a read or a write in every cycle without end
    -- With TbBcWithdraw, a request that waits is withdrawn in one of four cases, as the BC does when it becomes
    -- inactive, and the model then makes no request for MemLatency + 4 cycles while its reads in flight return
    type TbBcMode_t is (TbBcOff, TbBcShapes, TbBcHog);

    signal TbBcMode       : TbBcMode_t := TbBcOff;
    signal TbBcLo         : natural    := 0;
    signal TbBcHi         : natural    := TbMemWords_c - 1;
    signal TbBcWithdraw   : boolean    := false;
    -- Requests accepted, responses received, responses outstanding, requests withdrawn; generation idle
    signal TbBcAcc        : natural := 0;
    signal TbBcRsp        : natural := 0;
    signal TbBcOut        : natural := 0;
    signal TbBcWdr        : natural := 0;
    signal TbBcIdle       : boolean := true;
    -- Longest run of reads in consecutive cycles, most reads in flight
    signal TbBcRunMax     : natural := 0;
    signal TbBcOutMax     : natural := 0;
    -- Directed request of the test sequence to the BC port (toggle TbBcDirReq; the model toggles TbBcDirAck)
    signal TbBcDirReq     : boolean                       := false;
    signal TbBcDirAddr    : natural                       := 0;
    signal TbBcDirWrite   : std_logic                     := '0';
    signal TbBcDirData    : std_logic_vector(15 downto 0) := (others => '0');
    signal TbBcDirAck     : boolean                       := false;
    signal TbBcDirRspData : std_logic_vector(15 downto 0) := (others => '0');
    signal TbBcDirRspDed  : std_logic                     := '0';
    -- Double error flags received by each requester model
    signal TbReqDed       : natural := 0;
    signal TbBcDed        : natural := 0;

    -- Coverpoint ENGINES: RT and BC request in one cycle, BC waiting behind the host access (no request of the
    -- RT), BC waiting behind the RT, responses of the RT and the BC in consecutive cycles while a host read of the
    -- memory window is in flight, BC request withdrawn, a response of the BC after its withdrawn request
    signal TbCovEngBoth   : boolean := false;
    signal TbCovEngBcHost : boolean := false;
    signal TbCovEngBcRt   : boolean := false;
    signal TbCovEngRsp    : boolean := false;
    signal TbCovEngWdr    : boolean := false;
    signal TbCovEngTail   : boolean := false;

    -- Requester model of the memory port of the BM (harness): generated traffic in the word addresses Lo to Hi
    -- Shapes: the jobs of o1553_bm (2 or 4 reads of the filter table in consecutive cycles, a message record of 12
    --         to 44 writes or a word or activity record of 6 writes in consecutive cycles to consecutive words,
    --         the filter reads directly followed by the record), each followed by 0 to 20 free cycles
    -- Hog: a read or a write in every cycle without end
    -- With TbBmWithdraw, a request that waits is withdrawn in one of four cases, as the BM does when it becomes
    -- inactive, and the model then makes no request for MemLatency + 4 cycles while its reads in flight return
    type TbBmMode_t is (TbBmOff, TbBmShapes, TbBmHog);

    signal TbBmMode       : TbBmMode_t := TbBmOff;
    signal TbBmLo         : natural    := 0;
    signal TbBmHi         : natural    := TbMemWords_c - 1;
    signal TbBmWithdraw   : boolean    := false;
    -- Requests accepted, responses received, responses outstanding, requests withdrawn; generation idle
    signal TbBmAcc        : natural := 0;
    signal TbBmRsp        : natural := 0;
    signal TbBmOut        : natural := 0;
    signal TbBmWdr        : natural := 0;
    signal TbBmIdle       : boolean := true;
    -- Longest run of reads and of writes accepted while the request stayed valid, most reads in flight
    signal TbBmRunMax     : natural := 0;
    signal TbBmWrRunMax   : natural := 0;
    signal TbBmOutMax     : natural := 0;
    -- Directed request of the test sequence to the BM port (toggle TbBmDirReq; the model toggles TbBmDirAck)
    signal TbBmDirReq     : boolean                       := false;
    signal TbBmDirAddr    : natural                       := 0;
    signal TbBmDirWrite   : std_logic                     := '0';
    signal TbBmDirData    : std_logic_vector(15 downto 0) := (others => '0');
    signal TbBmDirAck     : boolean                       := false;
    signal TbBmDirRspData : std_logic_vector(15 downto 0) := (others => '0');
    signal TbBmDirRspDed  : std_logic                     := '0';
    signal TbBmDed        : natural                       := 0;

    -- Coverpoint ENGINES of the BM: BM waiting behind the host access (no request of the RT or the BC), behind
    -- the RT, behind the BC, responses of the RT and the BM in consecutive cycles, BM request withdrawn, a
    -- response of the BM after its withdrawn request
    signal TbCovEngBmHost : boolean := false;
    signal TbCovEngBmRt   : boolean := false;
    signal TbCovEngBmBc   : boolean := false;
    signal TbCovEngBmRsp  : boolean := false;
    signal TbCovEngBmWdr  : boolean := false;
    signal TbCovEngBmTail : boolean := false;

    -- Requester model of the memory port of DB-1 (harness): generated traffic in the word addresses Lo to Hi
    -- Shapes: the jobs of o1553_dbt (1 to 4 listed reads in consecutive cycles, the copy of 8 words with up to 4
    --         reads ahead of the writes, 2 to 8 writes, the read and write of a control word), each followed by 0 to
    --         12 free cycles
    -- Hog: a read or a write in every cycle without end
    -- With TbDbtWithdraw, a request that waits is withdrawn in one of four cases, as DB-1 does when it becomes
    -- inactive, and the model then makes no request for MemLatency + 4 cycles while its reads in flight return
    type TbDbtMode_t is (TbDbtOff, TbDbtShapes, TbDbtHog);

    signal TbDbtMode       : TbDbtMode_t := TbDbtOff;
    signal TbDbtLo         : natural     := 0;
    signal TbDbtHi         : natural     := TbMemWords_c - 1;
    signal TbDbtWithdraw   : boolean     := false;
    -- Requests accepted, responses received, responses outstanding, requests withdrawn; generation idle
    signal TbDbtAcc        : natural := 0;
    signal TbDbtRsp        : natural := 0;
    signal TbDbtOut        : natural := 0;
    signal TbDbtWdr        : natural := 0;
    signal TbDbtIdle       : boolean := true;
    -- Longest run of reads and of writes accepted while the request stayed valid, most reads in flight
    signal TbDbtRunMax     : natural := 0;
    signal TbDbtWrRunMax   : natural := 0;
    signal TbDbtOutMax     : natural := 0;
    -- Directed request of the test sequence to the port of DB-1 (toggle TbDbtDirReq; the model toggles TbDbtDirAck)
    signal TbDbtDirReq     : boolean                       := false;
    signal TbDbtDirAddr    : natural                       := 0;
    signal TbDbtDirWrite   : std_logic                     := '0';
    signal TbDbtDirData    : std_logic_vector(15 downto 0) := (others => '0');
    signal TbDbtDirAck     : boolean                       := false;
    signal TbDbtDirRspData : std_logic_vector(15 downto 0) := (others => '0');
    signal TbDbtDirRspDed  : std_logic                     := '0';
    signal TbDbtDed        : natural                       := 0;

    -- Coverpoint ENGINES of DB-1: DB-1 waiting behind the host access (no request of the RT, the BC or the BM),
    -- behind the RT, behind the BM, responses of the RT and DB-1 in consecutive cycles, a request of DB-1 withdrawn,
    -- a response of DB-1 after its withdrawn request
    signal TbCovEngDbtHost : boolean := false;
    signal TbCovEngDbtRt   : boolean := false;
    signal TbCovEngDbtBm   : boolean := false;
    signal TbCovEngDbtRsp  : boolean := false;
    signal TbCovEngDbtWdr  : boolean := false;
    signal TbCovEngDbtTail : boolean := false;

    -- Configuration and command outputs of the BC registers
    signal TbCfgBcProfile     : std_logic_vector(1 downto 0);
    signal TbCfgBcTimeSync    : std_logic;
    signal TbCfgBcTickSrc     : std_logic;
    signal TbCfgBcFrames      : std_logic_vector(8 downto 0);
    signal TbCfgBcFrameTime   : std_logic_vector(19 downto 0);
    signal TbCfgBcTickTimeout : std_logic_vector(23 downto 0);
    signal TbCfgBcTsDelay     : std_logic_vector(15 downto 0);
    signal TbCfgBcLatchTime   : std_logic_vector(9 downto 0);
    signal TbCfgBcTimeout     : std_logic_vector(15 downto 0);
    signal TbCfgBcGap         : std_logic_vector(15 downto 0);
    signal TbCfgBcFrameTable  : std_logic_vector(12 downto 0);
    signal TbCfgBcStatusTable : std_logic_vector(7 downto 0);
    signal TbCfgBcRtBus       : std_logic_vector(31 downto 0);
    signal TbCfgBcFrameRsvd   : std_logic_vector(7 downto 0);
    signal TbCmdBc            : std_logic_vector(4 downto 0);

    type TbNatArr_t is array (natural range <>) of natural;

    -- Command pulses of the BC (bit 0 start, 1 stop, 2 tick, 3 and 4 fail-safe release of bus A and B), counted by
    -- the harness: cycles active, rising edges; cycles with all five active
    signal TbCmdBcCyc : TbNatArr_t(0 to 4) := (others => 0);
    signal TbCmdBcPls : TbNatArr_t(0 to 4) := (others => 0);
    signal TbCmdBcAll : natural            := 0;

    -- State inputs and events of the BC, driven by the test sequence (events: bit i sets the flag of IRQ bit 10 + i)
    signal TbStatBcActive     : std_logic                     := '0';
    signal TbStatBcState      : std_logic_vector(1 downto 0)  := (others => '0');
    signal TbStatBcFrameNum   : std_logic_vector(7 downto 0)  := (others => '0');
    signal TbStatBcFrameCount : std_logic_vector(15 downto 0) := (others => '0');
    signal TbEvBc             : std_logic_vector(9 downto 0)  := (others => '0');

    -- Configuration and command outputs of the BM registers; command pulses counted by the harness (cycles active,
    -- rising edges)
    signal TbCfgBmEn         : std_logic;
    signal TbCfgBmFilter     : std_logic;
    signal TbCfgBmOutside    : std_logic;
    signal TbCfgBmActivity   : std_logic;
    signal TbCfgBmTimeout    : std_logic_vector(15 downto 0);
    signal TbCfgBmRingBase   : std_logic_vector(12 downto 0);
    signal TbCfgBmRingSize   : std_logic_vector(13 downto 0);
    signal TbCfgBmFilterBase : std_logic_vector(12 downto 0);
    signal TbCfgBmRdIdx      : std_logic_vector(12 downto 0);
    signal TbCfgBmIrqLevel   : std_logic_vector(12 downto 0);
    signal TbCmdBmLostClr    : std_logic;
    signal TbCmdBmCyc        : natural := 0;
    signal TbCmdBmPls        : natural := 0;

    -- State inputs and events of the BM, driven by the test sequence (events: bit i sets the flag of IRQ bit 20 + i)
    signal TbStatBmActive : std_logic                     := '0';
    signal TbStatBmWrIdx  : std_logic_vector(12 downto 0) := (others => '0');
    signal TbStatBmLost   : std_logic_vector(15 downto 0) := (others => '0');
    signal TbStatBmSeq    : std_logic_vector(15 downto 0) := (others => '0');
    signal TbEvBm         : std_logic_vector(2 downto 0)  := (others => '0');

    -- Configuration and command outputs of the registers of DB-1; command pulses counted by the harness (bit 0
    -- submit, 1 reset of the acquisition protocol, 2 clear: cycles active, rising edges); the fields of
    -- DBT_ACQ_SUBMIT (SIZE, QOS, MODE) as the configuration outputs drive them in the cycle of the submit pulse
    signal TbCfgDbtEn       : std_logic;
    signal TbCfgDbtM1En     : std_logic;
    signal TbCfgDbtM1Sa     : std_logic_vector(4 downto 0);
    signal TbCfgDbtRingBase : std_logic_vector(12 downto 0);
    signal TbCfgDbtRingSize : std_logic_vector(13 downto 0);
    signal TbCfgDbtRdIdx    : std_logic_vector(12 downto 0);
    signal TbCfgDbtAcqBase  : std_logic_vector(12 downto 0);
    signal TbCfgDbtAcqSize  : std_logic_vector(11 downto 0);
    signal TbCfgDbtAcqQos   : std_logic;
    signal TbCfgDbtAcqMode  : std_logic;
    signal TbCmdDbt         : std_logic_vector(2 downto 0);
    signal TbCmdDbtCyc      : TbNatArr_t(0 to 2)            := (others => 0);
    signal TbCmdDbtPls      : TbNatArr_t(0 to 2)            := (others => 0);
    signal TbDbtSubmitted   : std_logic_vector(13 downto 0) := (others => '0');

    -- State inputs and events of DB-1, driven by the test sequence (events: bit i sets the flag of IRQ bit 23 + i)
    signal TbStatDbtActive    : std_logic                     := '0';
    signal TbStatDbtDtdPend   : std_logic                     := '0';
    signal TbStatDbtDistRes   : std_logic_vector(2 downto 0)  := (others => '0');
    signal TbStatDbtAcqState  : std_logic_vector(1 downto 0)  := (others => '0');
    signal TbStatDbtAcqResult : std_logic_vector(3 downto 0)  := (others => '0');
    signal TbStatDbtLate      : std_logic                     := '0';
    signal TbStatDbtDed       : std_logic                     := '0';
    signal TbStatDbtRefused   : std_logic                     := '0';
    signal TbStatDbtDtcCount  : std_logic_vector(7 downto 0)  := (others => '0');
    signal TbStatDbtAbc       : std_logic_vector(7 downto 0)  := (others => '0');
    signal TbStatDbtFrames    : std_logic_vector(7 downto 0)  := (others => '0');
    signal TbStatDbtWrIdx     : std_logic_vector(12 downto 0) := (others => '0');
    signal TbStatDbtLost      : std_logic_vector(15 downto 0) := (others => '0');
    signal TbEvDbt            : std_logic_vector(4 downto 0)  := (others => '0');

    -- Default word of the illegal command tables at word address 0x0100 to 0x01FF (specification section 6)
    function tbTableDefault (addr : natural) return std_logic_vector;

    -- Content of the buffer memory after the initialisation
    function tbInitWord (addr : natural) return std_logic_vector;

    -- Fill pattern: distinct for every address within a seed and for every seed at one address
    function tbPattern (
        addr : natural;
        seed : natural) return std_logic_vector;

    -- Codeword position of data bit n (bit 0 overall parity, powers of two Hamming parity)
    function tbDataPos (n : natural) return natural;

    type TbMemErr_t is (TbMemOk, TbMemSingle, TbMemDouble);

    type TbMemArr_t is array (0 to TbMemWords_c - 1) of std_logic_vector(15 downto 0);

    type TbErrArr_t is array (0 to TbMemWords_c - 1) of TbMemErr_t;

    -- Reference model of the buffer memory
    type TbRef_t is protected

        -- Content after the initialisation, no errors
        procedure init;

        -- A write: new content, no error
        procedure write (
            addr : natural;
            data : std_logic_vector(15 downto 0));

        -- The error injected into the last write of the word
        procedure setErr (
            addr : natural;
            err  : TbMemErr_t);

        impure function read (addr : natural) return std_logic_vector;

        impure function err (addr : natural) return TbMemErr_t;

    end protected;

end package;

---------------------------------------------------------------------------------------------------
-- Package Body
---------------------------------------------------------------------------------------------------
package body o1553_host_tb_pkg is

    function tbTableDefault (addr : natural) return std_logic_vector is
        constant Entry_c : natural := (addr - 16#0100#) / 4;
        constant Word_c  : natural := addr mod 4;
        constant Tr_c    : natural := Entry_c / 32;
        constant Sa_c    : natural := Entry_c mod 32;
        -- Words of an entry: own 0 to 15, own 16 to 31, broadcast 0 to 15, broadcast 16 to 31
        type Entry_t is array (0 to 3) of std_logic_vector(15 downto 0);

        constant RxSa_c  : Entry_t := (x"FFFF", x"FFFF", x"FFFF", x"FFFF");
        constant TxSa_c  : Entry_t := (x"FFFF", x"FFFF", x"0000", x"0000");
        constant None_c  : Entry_t := (x"0000", x"0000", x"0000", x"0000");
        -- Mode codes T/R = '1': own 0 to 8, 16, 18, 19; broadcast 1, 3 to 8. T/R = '0': 17, 20, 21
        constant ModeT_c : Entry_t := (x"01FF", x"000D", x"01FA", x"0000");
        constant ModeR_c : Entry_t := (x"0000", x"0032", x"0000", x"0032");
    begin
        if Sa_c = 31 and Tr_c = 1 then
            return ModeT_c(Word_c);
        elsif Sa_c = 31 then
            return ModeR_c(Word_c);
        elsif Sa_c = 0 or Sa_c = 8 then
            return None_c(Word_c);
        elsif Tr_c = 1 then
            return TxSa_c(Word_c);
        else
            return RxSa_c(Word_c);
        end if;
    end function;

    function tbInitWord (addr : natural) return std_logic_vector is
    begin
        if addr >= 16#0100# and addr <= 16#01FF# then
            return tbTableDefault(addr);
        else
            return x"0000";
        end if;
    end function;

    function tbPattern (
        addr : natural;
        seed : natural) return std_logic_vector is
        constant Sum_c : unsigned(15 downto 0) := to_unsigned((addr + seed * 499) mod 65536, 16);
        constant Mul_c : unsigned(31 downto 0) := Sum_c * to_unsigned(40503, 16);
    begin
        -- Odd multiplier modulo 2^16: a bijection of the sum, so distinct per address and per seed
        return std_logic_vector(Mul_c(15 downto 0));
    end function;

    function tbDataPos (n : natural) return natural is
        variable Pos_v : natural := 0;
        variable Cnt_v : integer := -1;
    begin

        while Cnt_v < n loop
            Pos_v := Pos_v + 1;
            -- Positions that are not a power of two hold data
            if (to_unsigned(Pos_v, 8) and to_unsigned(Pos_v - 1, 8)) /= 0 then
                Cnt_v := Cnt_v + 1;
            end if;
        end loop;

        return Pos_v;
    end function;

    type TbRef_t is protected body

        variable Mem_v : TbMemArr_t;
        variable Err_v : TbErrArr_t;

        procedure init is
        begin

            for i in 0 to TbMemWords_c - 1 loop
                Mem_v(i) := tbInitWord(i);
                Err_v(i) := TbMemOk;
            end loop;

        end procedure;

        procedure write (
            addr : natural;
            data : std_logic_vector(15 downto 0)) is
        begin
            Mem_v(addr) := data;
            Err_v(addr) := TbMemOk;
        end procedure;

        procedure setErr (
            addr : natural;
            err  : TbMemErr_t) is
        begin
            Err_v(addr) := err;
        end procedure;

        impure function read (addr : natural) return std_logic_vector is
        begin
            return Mem_v(addr);
        end function;

        impure function err (addr : natural) return TbMemErr_t is
        begin
            return Err_v(addr);
        end function;

    end protected body;

end package body;
