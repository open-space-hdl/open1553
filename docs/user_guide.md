# Open1553 User Guide

This guide describes how to integrate the Open1553 core `o1553_core` into an FPGA design and how to program it: sources,
generics, clock and reset, interfaces, the register and memory maps, the programming sequences of the host, the
protection scope, performance and timing, the integration constraints and the conformance statement. Release 0.1.0 is
the remote terminal (RT) of MIL-STD-1553B (Notice 2) with the RT functions of the ECSS-E-ST-50-13C services; the bus
controller and the bus monitor are later phases ([roadmap](roadmap.md)). The architecture is described in
[architecture.md](architecture.md), the registers in the generated
[register map](../hdl/o1553_host/docs/register_map.md). Clause references: MIL = MIL-STD-1553B, ECSS =
ECSS-E-ST-50-13C; D and I numbers are the decisions and interpretations of the architecture (section 6).

## 1. Sources

| Library | Sources | Order |
| --- | --- | --- |
| `olo` | Open Logic areas `base`, `axi`, `intf` and `ft` of the submodule `open-logic/` | `open-logic/compile_order.txt` |
| `open1553` | `hdl/<module>/src/*.vhd` of every module of `component_list.txt` | `compile_order.txt`: the modules in the order of `component_list.txt`, within a module in dependency order |

All sources are VHDL-2008 and contain no vendor primitive. The top level is `o1553_core`. The Open Logic entities in
use are `olo_ft_ram_sp_scrub`, `olo_ft_ecc_monitor`, `olo_axi_lite_slave`, `olo_base_arb_prio`, `olo_base_reset_gen`,
`olo_base_strobe_gen` and `olo_intf_sync` (architecture, section 8).

## 2. Generics

| Generic | Type | Default | Range | Description |
| --- | --- | --- | --- | --- |
| `ClkFreq_g` | `real` | none | 16.0e6 to 400.0e6, integer multiple of 2.0e6 | Frequency of `Clk` in Hz (section 3); elaboration stops otherwise with a message that names the rule |
| `ScrubPeriod_g` | `real` | 0.0 | 0.0, or at least 1.0e-3 | Scrub pass period of the buffer memory in seconds; 0.0 scrubs in every cycle without a memory access. Elaboration stops for a value below 1 ms other than 0.0 |
| `SyncStages_g` | `positive` | 2 | 2 to 4 | Synchroniser stages of the receiver inputs and the address straps |
| `RamRdLatency_g` | `positive` | 1 | 1 to 4 | Read latency of the RAM of the buffer memory, for the timing of the target technology |
| `EccPipeline_g` | `natural` | 1 | 0 to 2 | Pipeline stages of the ECC decoder of the buffer memory |

The core derives the memory latency `MemLatency` = `RamRdLatency_g` + `EccPipeline_g` + 1 (2 to 7 cycles) and passes it
to the RT. `SyncStages_g` and `MemLatency` lengthen the shortest response time only at low clock frequencies (section
8.1). Every boundary of the ranges is simulated and synthesised ([core verification
report](../hdl/o1553_core/docs/verification_report.md), section 5).

## 3. Clock and reset

All of the core runs in `Clk`; there is no clock domain crossing inside the core. `ClkFreq_g` is the frequency of `Clk`
and an integer multiple of 2 MHz from 16 MHz to 400 MHz (D1): a half bit (0.5 us) is then an exact number of clock
cycles, so the encoder adds no timing error to the bus signal and the microsecond tick of the time tag is exact. Common
system clocks such as 125 MHz or 156.25 MHz are not multiples of 2 MHz; generate a clock such as 100 MHz or 150 MHz
for the core with a PLL. The bit rate on the bus has the accuracy and stability of `Clk`: MIL 4.3.3.3 asks for 1.0 Mb/s
with a combined accuracy and long-term stability of +/- 0.1 % and a short-term stability (over 1 s) of 0.01 %, so the
oscillator of `Clk` needs at least these values.

`Rst` is an asynchronous high-active reset input. The core synchronises it with `olo_base_reset_gen` (`SyncTmr_g` =
true) and resets all of its modules with the synchronised reset. After the reset the core initialises the buffer memory
(8192 cycles, section 6.1). A host on another clock connects through an AXI4-Lite clock converter.

## 4. Interfaces

| Interface | Ports | Function |
| --- | --- | --- |
| Clock and reset | `Clk`, `Rst` | Section 3 |
| Host port | `S_AxiLite_*` | AXI4-Lite slave, 16-bit byte address, 32-bit data: registers and buffer memory (section 4.1) |
| Interrupt | `Irq` | Level, high-active (section 6.6) |
| Transceivers | `Bus_TxP`, `Bus_TxN`, `Bus_TxInh`, `Bus_RxP`, `Bus_RxN`, `Bus_RxEn`, 2 bits each | Index 0 bus A (nominal), index 1 bus B (redundant) (section 4.3) |
| Address straps | `Rt_Addr(4:0)`, `Rt_AddrParity` | RT address and its odd parity, asynchronous (section 4.4) |
| Indications | `Rt_TimeSync`, `Rt_FrameSync`, `Rt_SyncData(15:0)`, `Rt_ResetReq`, `Rt_SelfTestReq` | One-cycle pulses of the mode commands (section 4.5) |
| Error injection | `ErrInj_BitFlip(21:0)`, `ErrInj_Valid` | Error injection into the buffer memory; default no injection (section 4.6) |

### 4.1 Host port

`S_AxiLite_*` is an AXI4-Lite slave (`olo_axi_lite_slave`). Byte addresses 0x0000 to 0x7FFF hold the 32-bit registers;
addresses without a register read 0 and ignore writes. Addresses 0x8000 to 0xFFFF are the memory window: word `w` of the
buffer memory at 0x8000 + 4 x `w`, in bits 15 to 0 (bits 31 to 16 read 0 and are ignored on writes). Every access is
answered with OKAY, except a read of a memory word with a double error, which is answered with SLVERR after the read
time-out of 128 cycles (section 7).

The port serves one access at a time and, when a read and a write wait together, the read first. A master that issues
reads continuously on its read channel can therefore delay its writes for as long as the reads continue; a processor
that issues its accesses in program order is not affected. AXI4-Lite does not order a read against an earlier write on
the other channel: a read that depends on a write waits for the write response. A write to the memory window needs the
byte enables of bits 15 to 0; write whole 32-bit words.

### 4.2 Interrupt

`Irq` is '1' while an interrupt flag of `IRQ_FLAGS` is set whose bit in `IRQ_ENABLE` is set (section 6.6). It comes from
a register.

### 4.3 Transceivers

The core drives and reads the logic signals of one transceiver per bus; the transceivers, the coupling transformers and
the bus are outside the core.

| Signal | Contract at the core ports |
| --- | --- |
| `Bus_TxP`, `Bus_TxN` | Positive and negative halves of the Manchester II signal; at most one of them is '1', both '0' drive no signal. They come from registers |
| `Bus_TxInh` | '1' disables the transmitter; '1' while the bus is idle. The core never drives both buses at the same time |
| `Bus_RxP`, `Bus_RxN` | Comparator outputs of the receiver: `Bus_RxP` = '1' while the line is above the positive threshold, `Bus_RxN` = '1' while it is below the negative threshold, both '0' on an idle line and within the threshold band. Asynchronous; pulses shorter than 50 ns are filtered |
| `Bus_RxEn` | Receiver enable, '1' while the bus is enabled (`CONTROL.BUS_EN`) |

Transceivers that pass the own transmission to their receiver outputs (an echo) are supported: the core marks a
received word as an own word when its sync comes during its own transmission on that bus or up to 1.0 us after it (a
loop delay of the transceiver up to 1.0 us), and never takes own words for commands or data. With such a transceiver
the loopback monitor (`CONTROL.MON_EN` = '1', the reset value) compares every echo with the word sent and reports a
missing or different echo in the BIT word. With a transceiver without an echo, clear `CONTROL.MON_EN`; otherwise every
transmitted word is a loopback error.

**Delays at point A.** MIL-STD-1553B measures the response time and the time-outs at point A of the terminal, on the bus
side of the transceiver (MIL 4.3.3.8). The core measures at its ports (D6, I11): from the reference crossing (the
mid-bit zero crossing of the parity bit) of the last received word at `Bus_RxP`/`Bus_RxN` to the mid-sync zero
crossing of the status word at `Bus_TxP`/`Bus_TxN`. At point A the receiver delay `t_rx` and the transmitter delay
`t_tx` of the transceiver (datasheet values, typically a few hundred nanoseconds each) add to it:

response time at point A = `RESP_TIME` / `ClkFreq_g` + `t_rx` + `t_tx`

The core keeps `RESP_TIME` within `rtRespMin` (at least 4.0 us) and 12.0 us at its ports (section 8.1), so the 4.0 us
minimum of MIL 4.3.3.8 holds at point A for every transceiver. Choose `RESP_TIME` so that `RESP_TIME` / `ClkFreq_g` +
`t_rx` + `t_tx` is at most 12.0 us; the reset value (6.0 us at the ports) meets this with any transceiver delays up to
6.0 us. Time differences measured on one bus (contiguity of the words, the 21.0 us word timer, the 57.0 us of an RT to
RT transfer) are not changed by the delays.

The decoder accepts zero crossings within +/- 150 ns of their nominal intervals at the core ports (MIL 4.5.2.1.2.1,
4.5.2.2.2.1, with a bit rate of the far end within +/- 1 %); the transceiver and the bus must keep the signal within
this tolerance.

### 4.4 Address straps

`Rt_Addr(4:0)` and `Rt_AddrParity` are the address straps of the terminal connector (ECSS 5.5.2): the six signals have
odd parity (an odd number of them is '1'). The core synchronises them (`olo_intf_sync`, `SyncTmr_g` = true) and
validates them at the end of the reset and when the host writes `COMMAND.ADDR_CHECK`. An address with even parity or
the address 31 makes the RT silent on both buses and is shown in `RT_ADDRESS` (`PARITY_ERR`, `ADDR_31`), BIT word bit 6
and the interrupt flag `BIT` (D17, MIL 30.3).

### 4.5 Indications

| Port | Pulse at | Timing (section 8.3) |
| --- | --- | --- |
| `Rt_TimeSync` | Mode code 1 (synchronize), also broadcast | Presentation cycle of the status word |
| `Rt_FrameSync`, `Rt_SyncData` | Mode code 17 (synchronize with data word), also broadcast; `Rt_SyncData` carries its data word | Presentation cycle of the status word |
| `Rt_SelfTestReq` | Mode code 3 (initiate self test) | Presentation cycle of the status word |
| `Rt_ResetReq` | Mode code 8 (reset remote terminal) | First cycle after the end of the status word (broadcast: presentation cycle) |

The same events set the interrupt flags `TIME_SYNC`, `FRAME_SYNC`, `SELF_TEST` and `RESET_REQ`, so the indication ports
may stay open when the host serves the events by interrupt. They let a time slave or a subsystem reset act without
software in the path (D19).

### 4.6 Error injection

`ErrInj_BitFlip` and `ErrInj_Valid` have the semantics of `olo_ft_ram_sp_scrub`: a one-cycle `ErrInj_Valid` latches the
flip pattern (one bit per position of the 22-bit codeword of 16 data bits and 6 check bits, layout of
`olo_ft_pkg_ecc`), and the next write of the buffer memory stores its codeword with these bits inverted. One bit gives
a single error, two bits a double error. The next write can be a write of the RT or a write-back of the scrubber: to
inject into a chosen word, clear `CONTROL.SCRUB_EN`, inject while the RT has no message, write the word through the
memory window and set `CONTROL.SCRUB_EN` again. Leave both ports unconnected (their defaults) in a flight design.

## 5. Registers and buffer memory

### 5.1 Register map

The registers are generated by `tools/regmap.py` from `hdl/o1553_host/regs/o1553_regs.yml`: the
[register map](../hdl/o1553_host/docs/register_map.md) with every field, access type and reset value, the C header
`sw/o1553_regs.h` with the addresses and field masks, and the VHDL package `o1553_regs_pkg`. `ID` reads 0x15530001
(identification 0x1553, register map version 0.1).

### 5.2 Buffer memory map

The buffer memory holds 8192 words of 16 bits. Host byte address = 0x8000 + 4 x word address. The formats of the
descriptors, the table entries, the event records and the error codes are in the
[`o1553_rt` architecture](../hdl/o1553_rt/docs/architecture.md), section 4.

| Region | Word addresses | Host byte addresses | Content |
| --- | --- | --- | --- |
| Subaddress descriptors | 0x0000 to 0x00FF | 0x8000 to 0x83FC | 4 words at T/R x 128 + SA x 4: word 0 control word (host), word 1 status word (RT), word 2 message count (RT), word 3 reserved |
| Illegal command tables | 0x0100 to 0x01FF | 0x8400 to 0x87FC | 4 words at 0x0100 + T/R x 128 + SA x 4: masks of the legal word counts (mode codes) for own commands (words 0, 1) and broadcast commands (words 2, 3) |
| Reserved | 0x0200 to 0x07FF | 0x8800 to 0x9FFC | Bus controller and bus monitor of later phases; reads 0 |
| Event log | 0x0800 to 0x0FFF | 0xA000 to 0xBFFC | 256 records of 8 words at 0x0800 + index x 8 |
| Subaddress buffers | 0x1000 to 0x1FFF | 0xC000 to 0xFFFC | Two buffers of 32 words per T/R bit and subaddress: 0x1000 + T/R x 2048 + SA x 64 + buffer x 32 + word |

T/R is 0 for receive and 1 for transmit. Subaddresses 0 and 31 (mode commands) have no buffers: the table entry and the
control word of subaddress 31 of each T/R bit serve the mode codes of both.

| Descriptor word | Bits |
| --- | --- |
| 0: control word (host) | 0: selected transmit buffer (transmit descriptors); 1: event record enable; 2: interrupt enable |
| 1: status word (RT) | 0: buffer (receive: published; transmit: last used); 6 to 1: word count of the last valid message (1 to 32); 7: broadcast |
| 2: message count (RT) | Valid messages, modulo 65536; 0 = none yet |

| Record word | Content |
| --- | --- |
| 0, 1 | Command word; status word (as sent or as it would have been sent) |
| 2 | 3 to 0: error code (0 none); 4: bus ('1' = B); 5: broadcast; 6: status word sent (the status word went onto the bus: its outputs were driven from the start of the transmission to the end of the message, '0' when the transmitter of the bus was shut down); 7: RT to RT transfer; 8: buffer; 14 to 9: data words transferred; 15: interrupt requested |
| 3, 4 | Data word of a mode command; transmit command of an RT to RT transfer |
| 5, 6 | Time tag of the command, low and high half (microseconds, `TIME_TAG`) |

The host writes only the control words, the illegal command tables and the transmit buffers; the RT writes only the
status words, the message counts, the receive buffers and the event records (D9). Every word has one writer.

## 6. Programming sequences

### 6.1 Start-up and initialisation

1. Release `Rst`. The core initialises the buffer memory in 8192 cycles without other traffic (82 us at 100 MHz): the
   illegal command tables with their defaults (section 6.2), every other word with 0. Wait for
   `CORE_STATUS.INIT_DONE` = 1; host writes to the memory window before may be overwritten by the initialisation.
2. Read `ID` (0x15530001).
3. Read `RT_ADDRESS`: `VALID` = 1 with the address in `ADDR`. With `PARITY_ERR` or `ADDR_31` the straps are wrong;
   after they are corrected, `COMMAND.ADDR_CHECK` validates them again.

From `INIT_DONE` on, the RT answers every legal command with the reset configuration: RT and broadcast enabled, both
buses enabled, response time 6.0 us at the ports, the default tables, the ECSS services enabled, all transmit buffers
0x0000 and buffer 0 selected (status and data valid at all times, MIL 30.5.1). To change the configuration without
answering meanwhile, clear `CONTROL.RT_EN` first and set it again at the end of section 6.2.

### 6.2 Configuration of the RT

1. `RESP_TIME`: the response time in clock cycles at the ports (section 4.3, delays at point A). Values below
   `rtRespMin` act as `rtRespMin`, values above 12.0 us as 12.0 us.
2. `CONTROL`: `BUS_EN` (one bit per bus; a non-redundant bus clears the bit of the unused bus), `MON_EN` (cleared for a
   transceiver without an echo), `BCST_EN`, `ILLEGAL_EN`, `LOG_ERRORS` (a record for every message that ends with an
   error) and the ECSS services `WRAP_EN`, `TIME_EN`, `FRAME_EN`, `HEALTH_EN` (section 6.9). A mission that does not use
   the ECSS services clears them and uses subaddresses 1, 29 and 30 like the others.
3. Illegal command tables, if the defaults do not fit: a set bit `w` in an entry makes word count (mode code) `w` legal,
   `w` = 0 standing for 32 words. The defaults make every subaddress 1 to 30 legal for every word count, broadcast
   receive included, except subaddress 8 (ECSS 6.4d); the mode codes of MIL Table I with their T/R bit and broadcast
   column legal, the reserved mode codes illegal ([`o1553_host` specification](../hdl/o1553_host/docs/specification.md),
   section 6). Broadcast transmit commands and the combinations no message format defines are illegal whatever the
   table says.
4. Control words of the subaddresses (word 0 of each descriptor): bit 1 enables the event record of every message to the
   subaddress, bit 2 its interrupt. The control word of subaddress 31 (receive descriptor at word 0x007C, transmit at
   0x00FC) does this for the mode codes of that T/R bit.
5. Transmit data: section 6.4 for each transmit subaddress.
6. `VECTOR`, `TERM_COND` (service request, busy, subsystem flag, terminal flag of the host) and `BIT.HOST` as the
   application defines them.
7. `IRQ_ENABLE` for the interrupt flags the host serves (section 6.6), after writing 1 to the flags in `IRQ_FLAGS` that
   are already set.
8. `CONTROL.RT_EN` = 1 if it was cleared.

### 6.3 Receive data: sequence lock

The RT writes the data words of a receive message into the buffer of the subaddress that is not published and, when the
message is valid, publishes that buffer: it writes the status word (published buffer, word count) and then increments
the message count. An invalid, illegal, superseded or busy message publishes nothing. The host reads a subaddress `sa`
with this sequence (receive descriptor at word `sa` x 4, buffer `b` at word 0x1000 + `sa` x 64 + `b` x 32):

1. Read the message count C1 (descriptor word 2). C1 = 0: no message yet.
2. Read the status word (descriptor word 1): published buffer `b` (bit 0), word count `n` (bits 6 to 1), broadcast
   (bit 7).
3. Read the `n` data words of buffer `b`.
4. Read the message count C2. If C2 differs from C1, repeat from step 1; otherwise the words of step 3 are one complete
   valid message.

The sequence may be interrupted at any point; it stays correct, since the RT writes only into the buffer that is not
published, so an unchanged count means that the data of step 3 was not touched. The count wraps after 65536 messages,
at least 2.8 s at the shortest messages to one subaddress, so a sequence has to complete well within that time. The
event record of the message (section 6.5) carries the buffer and the word count too.

### 6.4 Transmit data: buffer switch

The RT reads the control word of a transmit subaddress when it validates a transmit command and sends the selected
buffer of that moment until the end of the message. `TX_IN_USE` shows the subaddress (`SA`) while a transmit command is
looked up, with `PENDING` = 1 until the RT has read the control word, then the buffer (`BUF`) until the last data word
has been read. The host updates subaddress `sa` (transmit descriptor at word 0x0080 + `sa` x 4, buffer `b` at word
0x1800 + `sa` x 64 + `b` x 32) with this sequence:

1. Read the control word (descriptor word 0): selected buffer `s` (bit 0). Read `TX_IN_USE`.
2. The free buffer is `f` = not `s`. If `TX_IN_USE` shows `IN_USE` = 1 and `SA` = `sa` with `PENDING` = 1 or `BUF` =
   `f`, wait and repeat from step 1.
3. Write the data words into buffer `f`.
4. Write the control word with bit 0 = `f` and the enables unchanged.

From the next transmit command on, the RT sends buffer `f`; a command that has latched `s` finishes with `s`. Every
transmitted message carries the words of one buffer as the host completed it (ECSS 8.5.2a, 8.6.2.2e). The words that
the ECSS services substitute (section 6.9) come from the RT instead of the buffer.

### 6.5 Event log

The RT writes one record of 8 words per message to a subaddress whose control word enables records, and per message
that ends with an error while `CONTROL.LOG_ERRORS` = 1. `LOG_WR_IDX` is the index of the next record; it advances by
one, modulo 256, when a record is complete. The host keeps its own index in `LOG_RD_IDX`:

1. Read `LOG_WR_IDX` = `w`.
2. While `LOG_RD_IDX` differs from `w`: read the 8 words of the record at word 0x0800 + `LOG_RD_IDX` x 8, then write
   `LOG_RD_IDX` + 1 (modulo 256).

The error code in record word 2 gives the reason of a message that ended with an error (`o1553_rt` architecture,
section 4.5): invalid data word, data word with command sync, data word not contiguous, word count too low or too high,
RT to RT time-out or format, illegal command, superseded, memory double error, busy, transmission not completed, RT
disabled or address invalid, not published. The record with `LOG_WR_IDX` + 1 = `LOG_RD_IDX` fills the ring and sets
`LOG_OVF`; every further record overwrites the oldest unread one. Serve the log before 255 records are unread; after
`LOG_OVF`, set `LOG_RD_IDX` to `LOG_WR_IDX` to restart, or read the records from `LOG_WR_IDX` on in the order of their
time tags.

### 6.6 Interrupts

| Flag | Set by |
| --- | --- |
| `RECORD` | A record that requests an interrupt: the control word enables it, or the message ended with an error |
| `LOG_OVF` | A record that fills the event log (section 6.5) |
| `TIME_SYNC`, `FRAME_SYNC`, `SELF_TEST`, `RESET_REQ` | Mode codes 1, 17, 3 and 8 (section 4.5) |
| `BIT` | A bit of `BIT.FAULTS` changing from 0 to 1 (section 6.7) |
| `ECC_SEC`, `ECC_DED` | A corrected single error, a detected double error in the buffer memory (section 7) |
| `SCRUB_OVR` | A scrub pass that overran `ScrubPeriod_g` |

A flag stays set until the host writes 1 to it; an event in the cycle of the clear sets it again. An interrupt routine
reads `IRQ_FLAGS`, writes the value read back to clear these flags and then serves them, so that no event is lost.

### 6.7 Health word, BIT word and terminal flag

- `BIT.FAULTS` (BIT word bits 7 to 0) latches the faults the core detects: loopback error on bus A (bit 0) and bus B
  (1), fail-safe time-out on bus A (2) and bus B (3), memory double error (4), transmission not completed (5), address
  validation failed (6). A fault sets the interrupt flag `BIT` and stays set until the host writes 1 to its bit.
- While a bit of `BIT.FAULTS` is set or `TERM_COND.TERM_FLAG` = 1, the terminal flag bit of the status word is set,
  unless the bus controller inhibited it with mode code 6 (`RT_STATUS.TF_INHIBIT`).
- `BIT.HOST` holds BIT word bits 15 to 8, which the application defines (results of a self test, for example); they do
  not set the terminal flag. Mode code 19 transmits the whole BIT word.
- The RT health word of ECSS 8.7.2 is kept by the core: writing 1 to a bit of `HEALTH` sets it. With
  `CONTROL.HEALTH_EN` a valid receive message to subaddress 1 clears the bits that are 1 in its word 0, and the health
  word is word 0 of every transmit message of subaddress 1. Bit `n` of ECSS Table 8-8 is bit 15 - `n` of the word (I3).

### 6.8 Mode codes

The RT executes all mode codes of MIL Table I in hardware (D13); which are legal comes from the mode code entries of
the tables (subaddress 31). With the control word of subaddress 31 a mode code is also recorded in the event log, with
its data word in record word 3.

| Mode code | Behaviour of the core | Host |
| --- | --- | --- |
| 0 Dynamic bus control | Status word with the dynamic bus control acceptance bit 0: the offer is rejected (I7) | None; make it illegal if the mission does not use it |
| 1 Synchronize | `Rt_TimeSync`, flag `TIME_SYNC` | Time synchronisation of the application |
| 2 Transmit status word | Status word of the command before, unchanged | None |
| 3 Initiate self test | `Rt_SelfTestReq`, flag `SELF_TEST`; the RT keeps answering normally (I6) | Runs the self test and reports the result in `BIT.HOST` and `TERM_COND.TERM_FLAG` |
| 4, 5 Transmitter shutdown and override | The transmitter of the other bus is shut down or released (`BUS_STATUS.SHUTDOWN`) | None |
| 6, 7 Inhibit terminal flag and override | `RT_STATUS.TF_INHIBIT` set or cleared | None |
| 8 Reset remote terminal | Status word, then the reset of the protocol state: status bits, last command word, terminal flag inhibit, shutdowns of both buses, frame number; `Rt_ResetReq`, flag `RESET_REQ`. The buffer memory, the registers and the BIT word are kept (I4, D11) | Resets the subsystem; clears `CONTROL.RT_EN` while the subsystem needs a silent RT and sets it again |
| 16 Transmit vector word | Status word and `VECTOR` | Sets `VECTOR` and `TERM_COND.SERVICE_REQ` together, clears the service request once the vector has been read (ECSS 6.2.1.2.3) |
| 17 Synchronize with data word | `Rt_FrameSync` with `Rt_SyncData`, flag `FRAME_SYNC`, the data word in `SYNC_DATA` and bits 7 to 0 in `RT_FRAME` | Frame synchronisation of the application |
| 18 Transmit last command word | Status word unchanged and the last command word | None |
| 19 Transmit BIT word | Status word and the BIT word | Keeps `BIT.HOST`, clears `BIT.FAULTS` after handling |
| 20, 21 Selected transmitter shutdown and override | Data word 0 selects bus A, 1 bus B; never the bus of the command; other values change nothing (I5) | None |
| Reserved mode codes | Illegal by default; when the table makes one legal: status word, data word 0x0000 when one is transmitted | None |

### 6.9 ECSS services

The RT functions of the ECSS services that the bus can observe run in hardware, each enabled by a bit of `CONTROL`
(reset value 1, D12). With a service enabled the RT substitutes words of a transmit subaddress:

| Service | `CONTROL` bit | Behaviour | Host |
| --- | --- | --- | --- |
| Time message (ECSS 8.2.1.2) | `TIME_EN` | Words 0 to 4 of subaddress 29 transmit are words 0 to 4 of the last valid time message received on subaddress 29 (also broadcast), words beyond its word count 0x0000 (I13) | Enables the record and interrupt of subaddress 29 receive to receive the time message; writes words 5 and later of subaddress 29 transmit, if used |
| Communication frame number (ECSS 8.3.1.2b, 8.3.2.2b) | `FRAME_EN` | Word 1 of subaddress 1 transmit is the frame number of the last mode code 17 (bits 15 to 8 zero) | None |
| RT health word (ECSS 8.7.1, 8.7.2) | `HEALTH_EN` | Word 0 of subaddress 1 transmit is the health word; word 0 of a receive message to subaddress 1 clears health bits (section 6.7) | Sets health bits through `HEALTH` |
| Data wrap-around (ECSS 8.7.4, MIL 30.7) | `WRAP_EN` | Subaddress 30 transmit sends the last valid message received on subaddress 30 | None |

Word 1 of a receive message to subaddress 1 (the reset services of ECSS 8.7.3) reaches the host through the published
buffer and the record of subaddress 1 receive (I14). The data block transfer of ECSS 8.6 has no engine in release
0.1.0: the host software runs the protocol on the buffers of subaddresses 11 to 28 with the sequences of sections 6.3
and 6.4, which give the consistent transfer descriptors and requests the protocol needs.

## 7. Protection scope

The core is designed for radiation environments together with the triple modular redundancy (TMR) of the synthesis
tool, like the Open Logic ft entities it is built on. It protects the parts in the first rows itself and relies on
TMR for all other logic:

| Part | Protection | Indication and test |
| --- | --- | --- |
| Buffer memory (`olo_ft_ram_sp_scrub`, 8192 words): descriptors, illegal command tables, event log, subaddress buffers | SECDED ECC of the Open Logic ft entities with a scrubber: a single error is corrected (on the way to the bus and to the host, and written back by the scrubber), a double error is detected and contained: it never reaches the bus or the host as valid data (see below) | `ECC_PROTOCOL`, `ECC_HOST`, `ECC_SCRUB` (counters per source), interrupt flags `ECC_SEC` and `ECC_DED`, BIT word bit 4 and the terminal flag, error codes 10 and 14 in the event record, SLVERR on a host read; `SCRUB_PASSES`, `SCRUB_OVR`; error injection through the `ErrInj` ports (section 4.6) |
| Clock domain crossings and reset synchronisers | The core has one clock domain. The receiver inputs and the address straps enter through `olo_intf_sync`, the reset through `olo_base_reset_gen`, both with triplicated synchronisers (`SyncTmr_g` = true): three synchroniser chains and a majority voter. Their registers carry the Synplify attribute `syn_radhardlevel` = `none`, so the TMR of the synthesis tool adds no voters between the stages | none |
| State machines | Recovery state through the `when others` branch and the reset; the fail-safe timer of each bus cuts a transmission after 700 us whatever the state of the protocol (MIL 4.4.1.3) | `BUS_STATUS.FAIL_SAFE`, BIT word bits 2 and 3 |
| All other logic: registers of the control and data paths, counters, pointers, pipeline registers and the register file | TMR of the synthesis tool (for example `syn_radhardlevel` = `tmr` with Synplify, or the equivalent setting of the tool chain). The core adds no protection of its own for this logic; without TMR, an upset in it is not covered | synthesis report |

A double error is contained per region of the buffer memory (D14):

| Double error in | Consequence |
| --- | --- |
| Control word or illegal command table entry, read for a command | The RT answers with its status word only, message error bit set; no data stored or sent; error code 10 in the record |
| Receive status word, read at the first data word of a receive message | No data word of the message is written and nothing published; message error bit, error code 10 |
| Message count, read for a publication | The message is not published (no status word and no count written, so every publication changes the count); error code 14, and the record is written also for a subaddress without records while `CONTROL.LOG_ERRORS` = 1 |
| Word to be transmitted (transmit buffer, or the receive buffer or status word that a service substitutes from) | The transmission ends before that word, so the bus controller sees a word count error |
| Any word read by the host (also an event record or receive data) | The read is answered with SLVERR after the read time-out of 128 cycles; the host port takes no other access meanwhile, the RT keeps its memory access |
| Any word, found by the scrubber | Counted; the word is not written back and keeps its double error until its writer writes it again |

Every double error is counted in the counter of its source, sets `ECC_DED` and BIT word bit 4, and so the terminal flag
of the status words that follow until the host clears the BIT bit. The bus controller learns of the error from the
terminal flag, the host from the interrupt and the counters also without the SLVERR response.

**Finding the word.** A message that meets a double error ends with error code 10 (memory double error) or 14 (not
published) in its event record. Record word 0 is the command word: its T/R bit and subaddress name the descriptor, the
table entry and the buffers the message used. The host reads the control word, the status word and the message count of
that descriptor, the four words of its table entry and, for a transmit message, the words of the selected buffer; the
word with the double error is answered with SLVERR. A double error that the scrubber finds sets `ECC_DED` and counts in
`ECC_SCRUB` without naming the word; a read of the memory window from 0x8000 to 0xFFFC finds it.

**Repair.** The host rewrites the words it owns (control words, table entries, transmit buffers). The RT writes receive
data words, transmit status words and event records again with the next message or record. A receive status word or a
message count with a double error stays: the RT reads these words before it writes them and stops at the double error,
so every following message to that subaddress ends with error code 10 or 14 and sets BIT word bit 4. The host repairs
such a descriptor while the rest of the terminal keeps running (CORE-FT-04):

1. Make the subaddress illegal: write 0x0000 to the four words of its table entry, for the T/R bit of the descriptor
   (`CONTROL.ILLEGAL_EN` = 1). For the receive status word of subaddress 29 with `TIME_EN` or of subaddress 30 with
   `WRAP_EN`, make the transmit side of that subaddress illegal as well, since its transmit messages read the receive
   status word. An illegal command neither reads nor writes the status word, the message count or the buffers of its
   subaddress ([`o1553_rt` architecture](../hdl/o1553_rt/docs/architecture.md), section 6.1).
2. After the write responses, read `RT_STATUS` until `MSG_ACTIVE` = 0: a message validated before step 1 has then
   ended. Between two messages on one bus the RT is idle for at least the length of a command word; only a command on
   the other bus sent during a message can follow it without such a pause.
3. Wait `MemLatency` + 18 cycles of `Clk`, at most 25 cycles (2 us at every clock frequency of the core): the
   publication of that message is then complete (`o1553_rt` architecture, section 6.1).
4. Write the status word and then the message count of the descriptor with 0x0000, their values after the
   initialisation.
5. Write the table entry back with its legal values.
6. Clear BIT word bit 4 (`BIT` = 0x00000010) when all double errors are repaired; the terminal flag clears with it.

The subaddress then reads as after the initialisation: message count 0, no message yet. Host software restarts its
sequence lock state for that subaddress (section 6.3); the next valid message is published with the message count 1.
A reset of the core repairs every word too, since it initialises the whole buffer memory, but it also resets the
configuration.

The integrator:

- enables the TMR of the synthesis tool for the core and the logic around it,
- checks in the synthesis report that TMR was applied, that the synchroniser chains of the crossings were not
  triplicated a second time, and that no register-based storage meant to be protected by TMR was inferred as a RAM
  primitive,
- requests safe state machines, so that synthesis keeps the `when others` branches (AMD Vivado: property
  `FSM_SAFE_STATE` = `default_state` on the state registers; Synplify: attribute `syn_encoding` = `safe`),
- protects the configuration memory of SRAM-based FPGAs by scrubbing; this is part of the FPGA design, not of the
  core.

The ECC paths are verified in simulation by error injection. Whether the protection as a whole meets the
requirements of a mission is shown by a radiation test with the core in operation (TRL 5).

## 8. Performance and timing

All values are at the core ports, measured in simulation by the test cases of the
[core verification report](../hdl/o1553_core/docs/verification_report.md) unless stated otherwise. `H` = `ClkFreq_g` /
2 MHz is the number of cycles of a half bit. The [RT verification report](../hdl/o1553_rt/docs/verification_report.md)
(section 3) gives the timing of the remote terminal measured in all its configurations: response time, mode code
indications, time-outs and its requests on the memory port.

### 8.1 Response time

The RT presents its status word so that its mid-sync crossing comes `RESP_TIME` cycles after the reference crossing of
the last word (+/- 1 cycle). `RESP_TIME` is effective from `rtRespMin` to 24`H` cycles (12.0 us); a smaller value acts
as `rtRespMin`, a larger one as 12.0 us. The reset value is 6.0 us. `rtRespMin` is the decision time of the RT and
depends on the generics:

`rtRespMin` = max(8`H`, 6`H` + `SyncStages_g` + `F` + `MemLatency` + 13) cycles, with the glitch filter length `F` =
ceil(50 ns x `ClkFreq_g`) + 1

| `ClkFreq_g` | `SyncStages_g` | `MemLatency` | `rtRespMin` |
| --- | --- | --- | --- |
| 16 MHz | 2 | 3 (defaults) | 68 cycles (4.25 us) |
| 16 MHz | 4 | 3 | 70 cycles (4.375 us) |
| 16 MHz | 2 | 7 | 72 cycles (4.5 us) |
| 16 MHz | 4 | 7 | 74 cycles (4.625 us), from the formula |
| 28 MHz and above | 2 to 4 | 2 to 7 | 8`H` cycles (4.0 us); simulated at 100 MHz (400 cycles) and 400 MHz (1600 cycles) |

The response time is within one cycle of `RESP_TIME` for every value from below `rtRespMin` to above 12.0 us, for
receive, transmit and mode commands, in every simulated configuration, also with host reads at the shortest response
time (TC-CORE-04). A memory request of the RT waits at most one cycle behind a host access, and `rtRespMin` includes
that wait, so host traffic does not change the response time.

### 8.2 Bus timing

| Quantity | Value |
| --- | --- |
| Bit rate | 1 Mb/s, a half bit exactly `H` cycles; words of a transmission contiguous (20 us per word) |
| Contiguous received word | Mid-sync crossing 2.0 us +/- 0.4 us after the reference crossing of the word before |
| Word count too low | Detected 21.0 us after the event of the last word received |
| RT to RT transfer, receiving RT | First data word at most 57.0 us after the reference crossing of the receive command (MIL 30.9) |
| Fail-safe | A transmission longer than 700 us is cut (measured: 700 us to 700 us + 2 cycles); the transmitter stays off until a valid command on that bus. The longest transmission of the RT is 33 words, 660 us |
| After a message error | Command words on the bus of the message are evaluated again once its line has been idle for 1.0 us |
| New command | Accepted at any time after a message, also in the cycle after its last word; a valid command on either bus supersedes the message in progress |

### 8.3 Indications and data availability

| Event | Time |
| --- | --- |
| `Rt_TimeSync`, `Rt_SelfTestReq` | `RESP_TIME` - 3`H` - 2 cycles (+/- 1) after the reference crossing of the mode command |
| `Rt_FrameSync` with `Rt_SyncData` | `RESP_TIME` - 3`H` - 2 cycles (+/- 1) after the reference crossing of its data word |
| `Rt_ResetReq` | First cycle after the end of the status word; for a broadcast command the presentation cycle |
| Receive data published | When the status word has been sent completely; a broadcast message in the cycle in which the status word would be presented. A message superseded while its status word is sent is not published |
| Event record | Written after the publication (three accesses for the publication, eight for the record); `LOG_WR_IDX` and the flag `RECORD` follow its last word |
| Frame number in subaddress 1 transmit word 1 | Current from the presentation cycle of mode code 17 on: the word is read from a register when it is transmitted |
| Time message in subaddress 29 transmit words 0 to 4 | Current from the publication of the time message on |
| New transmit buffer | Sent from the first transmit command whose control word read follows the control word write of section 6.4 |

The interrupt flags follow the indications by one cycle and `Irq` by one more.

### 8.4 Host port and buffer memory

| Quantity | Value |
| --- | --- |
| Read of the memory window | `MemLatency` + 3 cycles from the read address handshake to the read data handshake: 5 to 10 cycles (6 with the defaults), also beside back-to-back messages |
| Write to the memory window | Answered at once; the word is written in the next cycle, whatever the RT requests |
| Read of a word with a double error | SLVERR 129 cycles after the read address handshake |
| Wait of an RT memory request | At most one cycle |
| Initialisation | 8192 cycles after the reset: 512 us at 16 MHz, 82 us at 100 MHz, 20.5 us at 400 MHz |
| Scrub pass | 8192 words; with `ScrubPeriod_g` = 1 ms one pass per millisecond (measured 996 to 1007 us); with 0.0 in every cycle without an access |

The host sequences of sections 6.3 and 6.4 were run against back-to-back messages on both buses in every simulated
configuration: 324 to 436 complete receive reads, 40 or 41 of them repeated after a publication, every one a valid
message; 161 to 198 transmit buffer versions with 731 to 904 waits for `TX_IN_USE`, every transmitted message one
complete version.

## 9. Integration constraints

| Constraint | Reason |
| --- | --- |
| `ClkFreq_g` equals the frequency of `Clk`, an integer multiple of 2 MHz from 16 MHz to 400 MHz; the oscillator meets +/- 0.1 % accuracy and long-term stability and 0.01 % short-term stability | The bit rate, the response time, every protocol timer and the time tag are derived from it (D1, MIL 4.3.3.3) |
| `RESP_TIME` / `ClkFreq_g` + `t_rx` + `t_tx` at most 12.0 us | The response time is measured at the core ports; at point A the transceiver delays add (section 4.3, MIL 4.3.3.8) |
| One transceiver per bus with the logic contract of section 4.3; zero crossings at the receiver outputs within +/- 150 ns of their nominal intervals; the echo of an own word, if the transceiver passes it, within 1.0 us | Word validation and own-word marking of the decoder (MIL 4.5.2.1.2.1, 4.5.2.2.2.1) |
| `CONTROL.MON_EN` cleared for a transceiver without an echo | Otherwise every transmitted word is a loopback error and sets the terminal flag |
| Address straps with odd parity at the terminal connector; address 0 to 30 | ECSS 5.5.2; an invalid address makes the RT silent (MIL 30.3) |
| `set_false_path` from `Bus_RxP`, `Bus_RxN`, `Rt_Addr`, `Rt_AddrParity` and `Rst`, or the Open Logic constraint scripts of `olo_intf_sync` and `olo_base_reset_gen` (AMD Vivado) | The inputs and the reset enter triplicated synchronisers |
| Output flip-flops of `Bus_TxP`, `Bus_TxN` and `Bus_TxInh` placed in the I/O blocks | The transmit signals come from registers; equal delays keep the zero crossings of the transmitter within its tolerance (MIL 4.5.2.1.1.2) |
| TMR of the synthesis tool enabled for the core | The core protects its buffer memory and synchronisers itself and relies on TMR for all other logic (section 7) |
| Safe implementation of state machines enabled in the synthesis tool | Keeps the `when others` recovery of the state machines (section 7) |
| The host follows the sequences of section 6 and writes only its own words of the buffer memory (control words, tables, transmit buffers) | Every word has one writer; the sequences give consistent messages without a lock (D9) |
| A read that depends on a write waits for the write response; a master does not issue reads continuously while it has writes to make; memory writes use whole 32-bit words | Order of the accesses at the host port (section 4.1) |
| Time-outs of the interconnect between the host and the core longer than 130 cycles of `Clk` | A read of a word with a double error is answered with SLVERR after 128 cycles (section 7) |
| The event log is served before 255 records are unread | A further record overwrites the oldest unread one (section 6.5) |
| Records with error code 10 or 14 are served with the repair of section 7 | A double error in a status word or a message count stays until the host repairs the descriptor |

## 10. Conformance

### 10.1 Scope

Release 0.1.0 of Open1553 is a MIL-STD-1553B remote terminal on a dual standby redundant bus with the RT functions of
the ECSS-E-ST-50-13C services. It implements every RT clause of MIL-STD-1553B (Notice 2) and of the data link layer of
ECSS-E-ST-50-13C, the digital part of the physical layer, and the RT side of the ECSS services listed in section 10.4.
The bus controller (phase b), the bus monitor (phase c) and the data block transfer engines (phase d) are later phases;
their clauses are not implemented in this release. The analogue parts of the bus (transceivers, transformers, stubs,
cables, connectors) are outside the core. The [compliance matrix](compliance.md) lists the requirements and test cases
of every clause.

### 10.2 MIL-STD-1553B

| Clauses | Content | Open1553 0.1.0 |
| --- | --- | --- |
| 4.2, 4.3.1 to 4.3.3.5.3.12, 4.3.3.5.4 | Data bus operation, data form, bit priority, modulation, data code, bit rate, word size and word formats | Implemented |
| 4.3.3.5.1.7 to 4.3.3.5.1.7.17, 30.4.2.1, 30.4.3, 30.4.4 | Mode codes of Table I | Implemented: all mode codes are decoded and executed; dynamic bus control is rejected (I7), the self test runs in the host application (I6), the selected transmitter shutdown serves the two buses of the core (I5) |
| 4.3.3.6 to 4.3.3.6.7.4, 30.4.1, 30.6, 30.8 | Message formats, broadcast | Implemented for the RT: every format including broadcast and RT to RT transfers (I1, I2); the BC side is phase b |
| 4.3.3.8 | Response time | Implemented, measured at the core ports (I11, section 4.3) |
| 4.3.3.9 | Minimum no-response time-out | Implemented for the receiving RT of an RT to RT transfer (30.9); the BC time-out is phase b |
| 4.4.1.1 to 4.4.1.3 | Word validation, transmission continuity, terminal fail-safe | Implemented |
| 4.4.3.1 to 4.4.3.6 | Remote terminal operation: superseding, invalid and illegal commands (I8), valid and invalid data reception | Implemented |
| 4.6.3 to 4.6.3.2 | Dual standby redundant data bus | Implemented |
| 30.3, 30.5.1 to 30.5.3, 30.7, 30.9 | Unique address (I12), status word, busy bit (I9), data wrap-around, RT to RT validation | Implemented |
| 4.5.2.1.1.2, 4.5.2.2.1.2 | Output waveform | Partly: the timing of the transitions in the core; amplitude, waveform and noise belong to the transceiver |
| 4.5.2.1.2.1, 4.5.2.2.2.1 | Input waveform compatibility | Partly: the zero-crossing deviation in the decoder; the other properties belong to the transceiver |
| 4.5.2.1.2.4, 4.5.2.2.2.4 | Noise rejection | Partly: word validation in the core, verified in simulation; the noise rejection test needs the transceiver (TRL 4) |
| 4.3.3.7, 4.4.2, 30.4.2.2 | Intermessage gap, bus controller operation, BC mode codes | Not implemented: bus controller, phase b |
| 4.4.4 | Bus monitor operation | Not implemented: bus monitor, phase c |
| 4.1, 4.5.1, 4.5.2 (other clauses), 4.6.1, 4.6.2, 30.10 | Test and operating requirements, bus and terminal electrical characteristics, isolation, single event failures of the bus routing, connectors | Outside the core (target device, transceiver, harness and board) |
| 30.1, 30.2 | Option selection and application | No requirement on a terminal |

### 10.3 ECSS-E-ST-50-13C: physical and data link layers

The applicability matrix and statement of non-compliance of ECSS 5.2a and 6.1a for the core:

| Clauses | Content | Open1553 0.1.0 |
| --- | --- | --- |
| 5.3a to d, 5.4, 5.5.1, 5.5.3 | Data bus characteristics, terminal characteristics, connectors and pin allocation | Not applicable to the core: harness, transceiver and board |
| 5.3e, f | Redundant or non-redundant data bus | Implemented: two buses, either one disabled by `CONTROL.BUS_EN` |
| 5.5.2 | Address straps and parity | Implemented in the core; the straps are on the board |
| 5.6a | Transmission method | Implemented |
| 6.2.1.1a | Data word formats | Implemented |
| 6.2.1.2.1b, 6.2.1.2.2, 6.2.1.2.3b, 6.2.1.2.4b, 6.2.1.2.5 | Mode code usage and reaction of the RT, terminal status word | Implemented (I4 to I7, I9, I10) |
| 6.2.1.2.1a, 6.2.1.2.3a, 6.2.1.2.4a, 6.5a | Requirements on the bus controller | Not implemented: bus controller, phase b |
| 6.2.2a | Messages and response time-out | Implemented for the RT; the RT also supports RT to RT transfers, which the ECSS profile of the bus controller does not use (I1) |
| 6.3a | Terminal operation | Implemented |
| 6.4a to d | Subaddress usage | Implemented with the default tables (I8); the ECSS services of section 6.9 |

The core meets every requirement on a remote terminal in sections 5 and 6 that concerns its logic; there is no
statement of non-compliance for these clauses. The requirements on the bus controller are not implemented in release
0.1.0.

### 10.4 ECSS-E-ST-50-13C: functions and services

The selection of ECSS Annex A, Table A-1, for an RT with Open1553 0.1.0:

| Function or service | Clauses | Open1553 0.1.0 |
| --- | --- | --- |
| Time distribution | 8.2.1.2a to e, 7.1.1a | RT side implemented: time message on subaddress 29, copy to subaddress 29 transmit (I13), delivery by record and interrupt. The BC side (8.2.1.1) is phase b |
| Time synchronization | 8.2.2.2a to c, 7.1.2a | RT side implemented: mode code 1 with `Rt_TimeSync` and the flag `TIME_SYNC`. The order of time message and synchronisation (8.2.2.2d) belongs to the host application. The BC side (8.2.2.1) is phase b |
| Communication synchronization | 8.3.1.2a, b, 8.3.2.2a, b, 7.2.1a | RT side implemented: mode code 17 with `Rt_FrameSync`, `SYNC_DATA`, the frame number in subaddress 1 transmit word 1. The BC side (8.3.1.1, 8.3.2.1) and the accurate message transfer (8.3.3) are phase b |
| Set data, get data | 8.4, 8.5 | RT side: receive and transmit subaddresses with consistent buffers (8.5.2a, section 6.3 and 6.4). The BC side is phase b |
| Data block transfer | 8.6 | Consistent acquisition transfer request (8.6.2.2e) implemented; the transfer engines are phase d, until then the host software runs the protocol |
| Terminal management | 8.7.1 to 8.7.4 | RT side implemented: RT health word (I3), terminal configuration commands (I14), data wrap-around. The BC side of the data wrap-around (8.7.4c) is phase b |

### 10.5 Managed parameters

Values of the managed parameters of ECSS Annex A, Table A-2, that concern the RT:

| Parameter | Open1553 0.1.0 |
| --- | --- |
| Redundant or non-redundant bus | Either: `CONTROL.BUS_EN`; the transmitter shutdown and override mode codes are implemented |
| Use of the dynamic bus control mode command | Rejected with the status bit 0 (I7); legal in the default table, illegal by table if not used |
| Use of the inhibit terminal flag mode command | Implemented, with the override and the terminal flag bit |
| Use of the reset remote terminal mode command; RT and subsystem reset time | Implemented; the RT resets within a few cycles after its status word and answers again unless the host keeps it disabled while the subsystem resets (I4); the reset time of the subsystem is defined by the application |
| Use of the transmit vector word mode command; content of the vector word | Implemented; the content is the application's (`VECTOR`) |
| Use of the service request bit, of the subsystem flag bit | Set by the host (`TERM_COND`) |
| Time format (P-field); time message in broadcast or direct | Words 0 to 4 of the time message are copied unchanged, whatever their format; broadcast and direct time messages are accepted (I2) |
| Delay of the received time indication | The record and the interrupt `RECORD` of subaddress 29 follow the publication of the time message (section 8.3) |
| Delay and jitter of the synchronization indications | `RESP_TIME` - 3`H` - 2 cycles after the reference crossing of the mode command or its data word, +/- 1 cycle (section 8.3) |
| Time to copy the frame number to subaddress 1 transmit | None: current from the presentation cycle of mode code 17 on |
| Output data buffer refresh time | The host's sequence of section 6.4; a new buffer is sent from the next transmit command after the control word write |
| Deep or flat subaddressing for data distribution | Host software until the engines of phase d |
| Nominal period of time synchronization, communication frames per second or per cycle, frame duration adjustment, accurate message transfer, bus repeaters | Parameters of the bus controller and the mission; the RT accepts any |

### 10.6 Interpretations

Where the standards are open, optional or differ from each other, Open1553 behaves as the interpretations of the
architecture (section 6) state; the module specifications add the interpretations of their clauses.

| ID | Item | Open1553 |
| --- | --- | --- |
| I1 | RT to RT transfers | Both directions implemented with the validation of MIL 30.9 |
| I2 | Broadcast data messages | Accepted where the broadcast table allows them, recorded as broadcast |
| I3 | Bit numbering | Bit 0 is the least significant bit; mapped ECSS fields as section 6.7 and 6.9 state |
| I4 | Reset remote terminal | Status word, reset of the protocol state, silent until the reset is complete; a longer silent period by the host |
| I5 | Selected transmitter shutdown | Data word 0 bus A, 1 bus B; never the bus of the command |
| I6 | Initiate self test | Indication to the host; the RT keeps answering normally |
| I7 | Dynamic bus control | Offer rejected; the terminal never becomes a bus controller |
| I8 | Illegal command detection | Tables in the buffer memory with defaults |
| I9 | Busy bit | Set by the host; transmit data withheld, receive data not published, mode codes executed |
| I10 | Status word reset | Mode codes 2 and 18 leave the status word unchanged; persisting conditions set their bits again |
| I11 | Measuring point | Core ports; the transceiver delays add at point A (section 4.3) |
| I12 | Address 31 on the straps | Invalid address |
| I13 | Partial time message | Words beyond the word count read 0 |
| I14 | Word ranges of subaddress 1 | Tables 8-7 and 8-9 apply; words 0 and 1 used by the hardware |

## 11. Verification and tools

```shell
python run.py -p 4                          # regression with GHDL
python run.py --questa --coverage -p 1      # code coverage with QuestaSim
python lint/lint.py                         # VSG
python run.py --compile                     # compile only, needed before synth_check
python lint/synth_check.py                  # synthesizability at the bounds of the generics, GHDL
python tools/compliance.py --check          # traceability of both standards
python tools/regmap.py --check              # generated register map up to date
python run.py --compile-order               # compile_order.txt of the synthesis sources
```

Every module has a specification, an architecture, a verification plan and a verification report in
`hdl/<module>/docs/`. The core tests in `hdl/o1553_core/tb` drive only the ports of `o1553_core`: a bus model on both
buses, written independently of the RTL, as bus controller and second RT, and the UVVM AXI4-Lite VVC as the host.
