# o1553_host: Architecture and Design Description

## 1. Block diagram

![o1553_host: the host port (HI-1) with olo_axi_lite_slave, the register file (HI-2) with the event log and
interrupts (HI-4), the buffer memory (HI-3) with the arbiter, the host access, the initialisation and the
olo_ft_ram_sp_scrub, the EDAC monitor (HI-5) and the reset and time base (HI-6)](img/o1553_host_arch.drawio.svg)

| Entity | Blocks | Content |
| --- | --- | --- |
| `o1553_host` | HI-1, HI-6 | Top level: `olo_axi_lite_slave`, address decode between registers and memory window, reset generator, time base |
| `o1553_host_regs` | HI-2, HI-4, HI-5 | Register file with the event log index and the interrupt flags, from the generated `o1553_regs_pkg`; the EDAC monitor |
| `o1553_host_mem` | HI-3 | Arbiter (`olo_base_arb_prio`), host access, initialisation, `olo_ft_ram_sp_scrub`, response routing |
| `olo_ft_ecc_monitor` | HI-5 | In `o1553_host_regs`; three channels: protocol reads, host reads, scrubber |
| `o1553_host_pkg` | | `memLatency`, default table words of the initialisation |
| `o1553_regs_pkg` | | Generated: register addresses, field positions and reset values |

## 2. Interfaces

### 2.1 Generics

| Generic | Type | Default | Range | Description |
| --- | --- | --- | --- | --- |
| `ClkFreq_g` | `real` | none | 16.0e6 to 400.0e6, integer multiple of 2.0e6 | Frequency of `Clk` in Hz; checked by `checkClkFreq` of `o1553_codec_pkg` |
| `RamRdLatency_g` | `positive` | 1 | 1 to 4 | `RamRdLatency_g` of `olo_ft_ram_sp_scrub` |
| `EccPipeline_g` | `natural` | 1 | 0 to 2 | `EccPipeline_g` of `olo_ft_ram_sp_scrub` |
| `ScrubPeriod_g` | `real` | 0.0 | 0.0 or at least 1.0e-3 | `ScrubPeriod_g` of `olo_ft_ram_sp_scrub` |

### 2.2 Ports

| Port | Width | Dir | Description |
| --- | --- | --- | --- |
| `Clk` | 1 | in | Clock |
| `RstIn` | 1 | in | Reset input of the core, asynchronous, high-active |
| `Rst` | 1 | out | Synchronous high-active reset of all blocks of the core |
| `S_AxiLite_*` | address 16, data 32 | | AXI4-Lite slave port |
| `Irq` | 1 | out | Interrupt, level, high-active |
| `ErrInj_BitFlip`, `ErrInj_Valid` | 22, 1 | in | Error injection into the buffer memory (codeword of 16 data bits) |
| `Mem_Req_Valid`, `Mem_Req_Ready`, `Mem_Req_Addr`, `Mem_Req_Write`, `Mem_Req_WrData` | 1, 1, 13, 1, 16 | in, out, in, in, in | Memory requests of the protocol engine |
| `Mem_Rsp_Valid`, `Mem_Rsp_Data`, `Mem_Rsp_Ded` | 1, 16, 1 | out | Read responses, `MemLatency` cycles after the acceptance |
| `Mem_InitDone` | 1 | out | Buffer memory initialised |
| `Log_WrIdx` | 8 | out | Record index of the next event record |
| `Log_Push`, `Log_Irq` | 1, 1 | in | Record complete; it requests an interrupt |
| `Time_Tag` | 32 | out | Time tag in microseconds |
| `Ecc_DedEvent` | 1 | out | Double error of any source (one-cycle pulse) |
| `Rt_TimeSync`, `Rt_FrameSync`, `Rt_SyncData`, `Rt_ResetReq`, `Rt_SelfTestReq` | 1, 1, 16, 1, 1 | in | Indications of the RT |
| `Cfg_*` (RT) | `o1553_rt` architecture section 3.1 | out | Configuration of the RT |
| `Stat_*` (RT) | `o1553_rt` architecture section 3.2 | in | State of the RT |
| `Cfg_BusEn`, `Cfg_MonEn` | 2, 1 | out | Configuration of the codec |
| `Stat_TxEn`, `Stat_Shutdown`, `Stat_FailSafe` | 2 each | in | Transmitter state of the codec |

## 3. Address map and registers

### 3.1 Address map

| Byte address | Content |
| --- | --- |
| 0x0000 to 0x0063 | Registers (section 3.3) |
| 0x0064 to 0x7FFF | No register: reads 0, writes ignored |
| 0x8000 to 0xFFFF | Memory window: word w of the buffer memory at 0x8000 + 4 x w, in bits 15 to 0 |

The memory map of the buffer memory (descriptors, illegal command tables, event log, subaddress buffers) is that of
`o1553_rt`, architecture section 4.1.

### 3.2 Access types

| Access | Meaning |
| --- | --- |
| RO | Read only; writes ignored |
| RW | Read and write, with byte enables |
| W1 | Command: writing '1' gives a one-cycle pulse; reads 0 |
| W1C | Writing '1' clears the bit (a flag of the host interface, or through a one-cycle pulse a bit kept by the RT) |
| W1S | Writing '1' sets the bit kept by the RT (one-cycle pulse); reads the state |
| RC | Read only; the read clears the counters |

### 3.3 Registers

| Address | Register | Access | Fields (bits, reset value) |
| --- | --- | --- | --- |
| 0x0000 | `ID` | RO | `VERSION` 15:0 (0x0001: release 0.1), `IDENT` 31:16 (0x1553) |
| 0x0004 | `CONTROL` | RW | `RT_EN` 0 (1), `BCST_EN` 1 (1), `ILLEGAL_EN` 2 (1), `LOG_ERRORS` 3 (1), `MON_EN` 4 (1), `SCRUB_EN` 5 (1), `BUS_EN` 9:8 (11), `WRAP_EN` 16 (1), `TIME_EN` 17 (1), `FRAME_EN` 18 (1), `HEALTH_EN` 19 (1) |
| 0x0008 | `COMMAND` | W1 | `ADDR_CHECK` 0 (`Cfg_AddrCheck`), `ECC_CLR` 1 (clear all error counters) |
| 0x000C | `RESP_TIME` | RW | `RESP_TIME` 15:0 (6.0 us in cycles) |
| 0x0010 | `TERM_COND` | RW | `SERVICE_REQ` 0, `BUSY` 1, `SUBSYS_FLAG` 2, `TERM_FLAG` 3 (all 0) |
| 0x0014 | `VECTOR` | RW | `VECTOR` 15:0 (0) |
| 0x0018 | `BIT` | W1C, RW | `FAULTS` 7:0 (BIT word bits 7 to 0 of the RT; W1C through `Cfg_BitClr`), `HOST` 15:8 (RW, 0, `Cfg_BitHost`) |
| 0x001C | `HEALTH` | W1S | `HEALTH` 15:0 (health word of the RT; W1S through `Cfg_HealthSet`) |
| 0x0020 | `RT_ADDRESS` | RO | `ADDR` 4:0, `VALID` 8, `PARITY_ERR` 9, `ADDR_31` 10 |
| 0x0024 | `RT_STATUS` | RO | `STATUS_WORD` 15:0, `TF_INHIBIT` 16, `MSG_ACTIVE` 17 |
| 0x0028 | `RT_LAST_CMD` | RO | `LAST_CMD` 15:0 |
| 0x002C | `RT_FRAME` | RO | `FRAME` 7:0 |
| 0x0030 | `TX_IN_USE` | RO | `SA` 4:0, `BUF` 5, `PENDING` 6, `IN_USE` 7 |
| 0x0034 | `BUS_STATUS` | RO | `TX_EN` 1:0, `SHUTDOWN` 3:2, `FAIL_SAFE` 5:4 |
| 0x0038 | `CORE_STATUS` | RO | `INIT_DONE` 0 |
| 0x003C | `TIME_TAG` | RO | `TIME_TAG` 31:0 |
| 0x0040 | `LOG_WR_IDX` | RO | `WR_IDX` 7:0 |
| 0x0044 | `LOG_RD_IDX` | RW | `RD_IDX` 7:0 (0) |
| 0x0048 | `IRQ_FLAGS` | W1C | `RECORD` 0, `LOG_OVF` 1, `TIME_SYNC` 2, `FRAME_SYNC` 3, `RESET_REQ` 4, `SELF_TEST` 5, `BIT` 6, `ECC_SEC` 7, `ECC_DED` 8, `SCRUB_OVR` 9 (all 0) |
| 0x004C | `IRQ_ENABLE` | RW | Bits of `IRQ_FLAGS` (all 0) |
| 0x0050 | `SYNC_DATA` | RO | `SYNC_DATA` 15:0: data word of the last mode code 17 |
| 0x0054 | `ECC_PROTOCOL` | RC | `SEC` 15:0, `DED` 31:16: errors of the protocol reads |
| 0x0058 | `ECC_HOST` | RC | `SEC` 15:0, `DED` 31:16: errors of the host reads |
| 0x005C | `ECC_SCRUB` | RC | `SEC` 15:0, `DED` 31:16: errors found by the scrubber |
| 0x0060 | `SCRUB_PASSES` | RO | `PASSES` 15:0: completed scrub passes, modulo 65536 |

The register description `hdl/o1553_host/regs/o1553_regs.yml` holds this table; `tools/regmap.py` generates
`o1553_regs_pkg`, the [register map](register_map.md) page and `sw/o1553_regs.h` from it.

## 4. Host port (HI-1)

`olo_axi_lite_slave` (`AxiAddrWidth_g` = 16, `AxiDataWidth_g` = 32) serves one access at a time and presents it on its
register interface (`Rb_*`). Bit 15 of `Rb_Addr` selects the memory window. Register reads are answered in the cycle
after `Rb_Rd`, except the error counters (two cycles, the read port of `olo_ft_ecc_monitor`). Memory accesses go to
the host access of HI-3; a read is answered when its data returns.

The slave answers every write with OKAY at once and offers no error input for reads. A read with a double error
(HI-HP-02, D14) is therefore not acknowledged by the host access: the read time-out of the slave (`ReadTimeoutClks_g`
= 128) answers it with SLVERR (HI-HP-05). A regular read takes at most 64 cycles (HI-HP-04), so the time-out never ends
a regular read. The slave takes no other access during the 128 cycles; the memory keeps serving the protocol engine,
and the double error is counted and sets `ECC_DED` (section 7), so software learns about it also without the
response. A read error input of `olo_axi_lite_slave` (`Rb_RdErr`) would answer at once; it is a possible later item of
open-logic-ft.

## 5. Buffer memory (HI-3)

### 5.1 Arbitration and memory port

Three requesters share the single port of `olo_ft_ram_sp_scrub`: the protocol engine, the host access and the
initialisation, in this priority (`olo_base_arb_prio` with `Latency_g` = 0, combinational grant). The granted request
drives `Addr`, `WrEna`, `WrData` and `RdEna` in the same cycle; `Mem_Req_Ready` is the grant of the protocol engine,
so a request of the RT is accepted in the cycle it is presented (`MemWait` = 0; the RT budget allows 1). The scrubber
uses the cycles without a request.

A read returns from the RAM `RamRdLatency_g` + `EccPipeline_g` cycles after it was accepted (`RdValid`); a shift
register of the same length carries the owner of each read (protocol engine or host), and one output register
delivers the data, the double error flag and the owner's valid: `MemLatency` = `RamRdLatency_g` + `EccPipeline_g` + 1.
The single and double error flags of the reads go to the EDAC monitor, per owner.

```text
cycle        c         c+1 ... c+L      c+L+1
request      accepted
RdValid                         '1'
Mem_Rsp                                  valid  (L = RamRdLatency_g + EccPipeline_g)
```

### 5.2 Host access

The host access queues up to 5 writes of the host and holds one read:

- A write is taken from `Rb_Wr` into the queue; the slave has already answered it and cannot be held, so the queue
  takes every write that arrives while the protocol engine occupies the memory. The oldest queued write is written
  when the host access is granted. Writes need `Rb_ByteEna` bits 1 and 0 set (HI-HP-03); otherwise the access is
  dropped.
- A read is taken from `Rb_Rd`, requested after the queued writes (so that it returns what the host wrote before) and
  answered with `Rb_RdValid` when its data returns. The slave takes no further access until then.

`olo_axi_lite_slave` presents two writes at least 4 cycles apart, and a write is requested from the cycle after its
arrival. A queue of 5 therefore holds the writes of every run of up to 19 consecutive requests of the protocol engine
(a queue of n: 4n - 1), and no write is lost while the protocol engine requests the memory in at most 16 of any 64
consecutive cycles, the bound of the memory port. The RT stays well within it: at most 10 consecutive requests (the two
reads of a lookup followed by the 8 writes of a record) and at most 13 in 64 cycles (the end of a message:
publication, record and the lookup of the next command); the protocol engines of later releases keep the same bound.
The host waits a few cycles at most and is answered well within 64 cycles. The queue is a set of registers in the
two-process record, not a RAM, and relies on the TMR of the synthesis tool like the other registers.

### 5.3 Initialisation

After the reset a counter walks the 8192 word addresses with the lowest priority and writes each word: the table
words of `o1553_host_pkg.tableDefault` (specification section 6) in 0x0100 to 0x01FF, 0 elsewhere. After the last
write `Mem_InitDone` and `CORE_STATUS.INIT_DONE` become '1'. Without other traffic the initialisation takes 8192
cycles (82 us at 100 MHz); the RT accepts no command before it ends (RT-CV-01).

## 6. Register file, event log and interrupts (HI-2, HI-4)

- Configuration fields are registers with the reset values of section 3.3, driving the `Cfg_*` outputs. `RESP_TIME`
  resets to round(6.0e-6 x `ClkFreq_g`).
- Command fields (W1, W1C of `BIT`, W1S of `HEALTH`) give one-cycle pulses: `Cfg_AddrCheck`, the clear of the error
  counters, `Cfg_BitClr` (the written ones of bits 7 to 0), `Cfg_HealthSet` (the written ones).
- Status fields read the `Stat_*` inputs directly.
- Event log: `WR_IDX` advances at every `Log_Push`; a push with `WR_IDX` + 1 = `RD_IDX` (modulo 256) sets `LOG_OVF`.
- Interrupt flags: each flag is set by its event (`RECORD`: `Log_Push` and `Log_Irq`; `TIME_SYNC`, `FRAME_SYNC`,
  `RESET_REQ`, `SELF_TEST`: the indications; `BIT`: a bit of `Stat_Bit` 7 to 0 rising; `ECC_SEC`, `ECC_DED`: the event
  outputs of the EDAC monitor; `SCRUB_OVR`: `Scrub_Overrun`) and cleared by a written '1', the event winning in the
  same cycle. `Irq` = any (flags and enables), registered.
- `SYNC_DATA` takes `Rt_SyncData` at `Rt_FrameSync`.

## 7. EDAC monitor (HI-5)

`olo_ft_ecc_monitor` with `Channels_g` = 3 and `CounterWidth_g` = 16: channel 0 the protocol reads, channel 1 the host
reads (the flags of the RAM qualified by the owner of the read), channel 2 the scrubber (`Scrub_EccSec`,
`Scrub_EccDed`). A read of `ECC_PROTOCOL`, `ECC_HOST` or `ECC_SCRUB` reads the channel with read-and-clear;
`COMMAND.ECC_CLR` drives `Clr`. `Evt_Sec` and `Evt_Ded` set the interrupt flags; `Evt_Ded` is `Ecc_DedEvent`, which sets
BIT word bit 4 of the RT and so the terminal flag condition (D14).

## 8. Reset and time base (HI-6)

- `olo_base_reset_gen` (`SyncTmr_g` = true, `AsyncResetOutput_g` = false) turns `RstIn` into `Rst`.
- `olo_base_strobe_gen` (`FreqClkHz_g` = `ClkFreq_g`, `FreqStrobeHz_g` = 1.0e6) gives the microsecond tick; at an
  integer multiple of 2 MHz the tick is exact. A 32-bit counter, 0 after the reset, counts the ticks (`Time_Tag`).
- Every register of the module has a reset value (D16); the initialisation and the host access have a `when others`
  branch to their idle state (D15).

## 9. Notes for the user guide

- A host read of a memory word with a double error is answered with SLVERR after the read time-out of 128 clock cycles;
  the host port takes no other access meanwhile. The error is also counted (`ECC_HOST`) and sets the interrupt flag
  `ECC_DED`, so software learns about it without relying on the response. A read of a word with a single error is
  answered with OKAY and the corrected word.
- The content of the buffer memory is defined from `CORE_STATUS.INIT_DONE` on; host writes before may be overwritten
  by the initialisation.
- A memory write needs both byte enables of bits 15 to 0; write whole 32-bit words.
