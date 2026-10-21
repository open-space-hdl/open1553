# o1553_core: Verification Plan

## 1. Overview

The core is verified at its ports as a remote terminal on a dual-redundant bus, programmed and read by a host through
the AXI4-Lite port, with the operational sequences of the user guide. The far ends are the models of the repository:

- The host: the UVVM AXI4-Lite VVC (`tb/o1553_tb_axilite_master.vhd`). It programs the registers and the buffers,
  reads the status registers, the buffers and the event log, and runs the host sequences of D9 (architecture
  section 6) with pauses between the accesses.
- The bus controller and the other terminals: the bus model of the repository (`tb/o1553_tb_bus.vhd`) on both buses,
  with the message helpers of `tb/o1553_tb_msg_pkg.vhd`. It sends the commands and data words with the faults and
  timing deviations of the codec and RT plans, plays the second terminal of RT to RT transfers, decodes every word the
  core sends and logs it with its timing.
- The RT address straps and the error injection ports are driven by the test sequence; the indications and `Irq` are
  logged with their clock cycle.

The tests cross every seam between the modules (section 5); the behaviour of each module itself is verified by its own
testbench, and the core tests repeat it only where the assembled core adds something: the timing at the ports, the
host sequences against the bus traffic, the containment of memory errors from the memory to the bus and to the host.

Measurement for the report: a monitor of the host port records, per read, the cycles from the read address handshake
to the read data handshake, and the report states the longest host read during the bus traffic of TC-CORE-04,
TC-CORE-08 and TC-CORE-09. The request pattern of the RT on its memory port is a measured property of the RT
verification report (`o1553_rt_tb` with a memory model without wait cycles); the core testbench observes ports only.

## 2. Test configuration

| Testbench | Harness | DUT and environment |
| --- | --- | --- |
| `o1553_core_tb` | `o1553_core_th` | `o1553_core`; AXI4-Lite VVC on the host port; bus model on both buses; drivers of the straps and of the error injection; logs of the indications and `Irq`; monitor of the host reads |

| VUnit configuration | `ClkFreq_g`, `SyncStages_g`, `RamRdLatency_g`, `EccPipeline_g` | Purpose |
| --- | --- | --- |
| `c100` | 100 MHz, 2, 1, 1 | Nominal; all tests |
| `c16` | 16 MHz, 2, 1, 1 | Lowest clock, `rtRespMin` without margin |
| `c400` | 400 MHz, 2, 1, 1 | Highest clock |
| `s4` | 16 MHz, 4, 1, 1 | Longest synchroniser |
| `l2` | 100 MHz, 2, 1, 0 | Shortest memory latency (2) |
| `l7` | 16 MHz, 2, 4, 2 | Longest memory latency (7) at the lowest clock: `rtRespMin` 72 cycles |

`ScrubPeriod_g` is 0.0 in every configuration (the pacer is verified in `o1553_host_tb`). The tests marked "all" run in
every configuration, the others in `c100`. Every test runs under a VUnit watchdog, and every wait has a time-out.

## 3. Test cases

| Test ID | Description | Requirements |
| --- | --- | --- |
| `test_start_up` (TC-CORE-01) | Reset: register reset values through the host port; a command during the initialisation not answered; after `INIT_DONE` the first command answered at 6.0 us; `RT_ADDRESS` shows the straps; the default illegal command tables act on the bus (subaddress 8 and a broadcast transmit command illegal, mode codes with their T/R bit) | CORE-IF-01, CORE-IF-02, CORE-ST-01, CORE-RT-01, CORE-RT-04 |
| `test_messages` (TC-CORE-02) | Receive, transmit, broadcast receive and mode messages with 1, 2 and 32 data words on both buses: transmit data written by the host reach the bus, received data reach the published buffer with the status word and the message count, the event records with the time tag of the command event and `Irq` with the record and interrupt enables of the control words; word count too high and a data word that is not contiguous: no status word, nothing published; broadcast mode command: no status word, the indication and the broadcast command received bit (all) | CORE-RT-01, CORE-IF-02, CORE-ST-03 |
| `test_rt_to_rt` (TC-CORE-03) | RT to RT transfers with the bus model as the second terminal, the core receiving and transmitting, on both buses | CORE-RT-01 |
| `test_response_time` (TC-CORE-04) | `RESP_TIME` below `rtRespMin`, at `rtRespMin`, 6.0 us, 12.0 us and above: the response time measured at the ports within one cycle of the bounded value, for receive, transmit and mode commands; at `rtRespMin` illegal receive and transmit commands answered with the message error bit, also while the host reads the memory window back to back (all) | CORE-RT-02 |
| `test_configuration` (TC-CORE-05) | Each configuration field on the bus: `RT_EN` = '0' silent; `BCST_EN`; `ILLEGAL_EN` with a table entry changed through the window; `LOG_ERRORS` (a record of a message error without record enable); service request, busy, subsystem flag and terminal flag in the status word, each alone; the vector word (mode code 16); the BIT word with host bits (mode code 19); `BUS_EN` silent on a disabled bus; `MON_EN` with an echo fault of the bus model | CORE-RT-03 |
| `test_status_indications` (TC-CORE-06) | Status registers after messages: `RT_STATUS`, `RT_LAST_CMD`, `BIT` (loopback error), `RT_FRAME` after mode code 17, `TX_IN_USE` during a transmit message of buffer 1, `BUS_STATUS` after mode codes 4, 5, 20 and 21, a message on the shut-down bus received with its status word suppressed (record word 2 bit 6); the indications at the ports with the timing of RT-TM-04, `Rt_SyncData` and `SYNC_DATA`; the interrupt flags of the indications | CORE-RT-04, CORE-RT-05 |
| `test_address` (TC-CORE-07) | Straps with wrong parity and with address 31 at the reset: no response on either bus, `RT_ADDRESS` flags, `BIT` flag and `Irq`; straps changed and `COMMAND.ADDR_CHECK`: the new address answered | CORE-RT-06 |
| `test_receive_lock` (TC-CORE-08) | A BC process sends receive messages to one subaddress back to back on both buses (each data word carries the message number and its index; word counts 1 to 32; invalid messages with word count errors, invalid words and superseding commands in between); a host process runs the receive sequence of architecture section 6 with pauses of 0 to 30 us between the accesses. Every completed read: the words of one valid message, complete, with the word count of its status word, a message number not older than the one of the read before; repeated reads counted and more than 0 (the race happened) (all) | CORE-BO-01 |
| `test_transmit_switch` (TC-CORE-09) | A BC process sends transmit commands to one subaddress back to back on both buses; a host process runs the transmit sequence of architecture section 6 with a version number in every word and pauses of 0 to 30 us. Every transmitted message: all words of one version, versions in order; waits of the host for `TX_IN_USE` counted and more than 0 (all) | CORE-BO-02 |
| `test_memory_errors` (TC-CORE-10) | A double error injected through `ErrInj_BitFlip` into a receive control word, a transmit control word, an illegal command table entry, a receive status word, a message count, a transmit data word, an event record word and a receive data word, one at a time: the bus behaviour of D14 (status word only; no data word stored; no publication and a record with error code 14; the transmission ending before the word), SLVERR for the host reads, the terminal flag in the next status word, BIT word bit 4, `ECC_DED`, the counter of the source. For the receive status word and the message count also: the next message ends with the same error code and has the terminal flag in its status word; the host makes the subaddress illegal, an illegal command to it ends with error code 8 and reads no double error (`ECC_PROTOCOL` unchanged); the host repairs the descriptor with the procedure of the user guide (`MSG_ACTIVE` = '0', `MemLatency` + 18 cycles, both words 0, the subaddress legal again, BIT word bit 4 cleared), and the next message is published with the message count 1 and a status word without the terminal flag. A single error in the same regions: corrected on the bus and for the host, counted, written back by the scrubber. A double error read by the data job of a superseded message (a receive command on bus B 0 to `MemLatency` + 12 cycles after data word 0 of a receive message on bus A whose receive status word has a double error): the new message published without the message error; whenever `ECC_PROTOCOL` counts the double error, `ECC_DED`, BIT word bit 4 and the terminal flag of the next status word are set; offsets with and without the read (all) | CORE-FT-01, CORE-FT-02, CORE-FT-03, CORE-FT-04 |
| `test_ecss_services` (TC-CORE-11) | Time message (subaddress 29 receive to 29 transmit), frame number (mode code 17 to subaddress 1 transmit word 1), health word (`HEALTH` to subaddress 1 transmit word 0, reset services of subaddress 1 receive), data wrap-around (subaddress 30), each also with its enable off alone | CORE-RT-03 |
| `test_dual_bus` (TC-CORE-12) | A command on the other bus during a received message and during a transmission (superseding; the transmission aborted); shutdown and override mode codes: `BUS_STATUS` and no response on the shut-down bus; `BUS_EN` | CORE-RT-01, CORE-RT-03, CORE-RT-04 |
| `test_reset_mode` (TC-CORE-13) | Mode code 8: `Rt_ResetReq`, protocol state reset, buffer memory unchanged; `Rst`: buffer memory initialised again, registers at their reset values | CORE-ST-01, CORE-RT-05 |
| `lint/synth_check.py` (TC-CORE-14) | Elaboration and synthesis of `o1553_core` at 16, 100 and 400 MHz, `SyncStages_g` 2 and 4, `RamRdLatency_g` 1 and 4, `EccPipeline_g` 0 and 2 (`MemLatency` 2 and 7), scrub period 0.0 and 1 ms, without latches; a clock frequency and a scrub period outside the rules stop with their messages | CORE-CF-01, CORE-CF-02, CORE-ST-02 |

## 4. Negative tests

| Check | Proven by |
| --- | --- |
| Torn receive data in a host read | TC-CORE-08 (every completed read checked word by word) |
| Mixed transmit buffers on the bus | TC-CORE-09 (every transmitted message checked word by word) |
| A double error of each memory region reaching the bus or the host as valid data | TC-CORE-10 |
| An invalid address answered | TC-CORE-07 |
| A disabled bus or RT answering | TC-CORE-05 |

## 5. Seams crossed

| Seam | Test cases |
| --- | --- |
| `o1553_codec` to `o1553_rt`: word events, line activity | every test with messages |
| `o1553_rt` to `o1553_codec`: transmit stream, its result, shutdown and fail-safe release | TC-CORE-02, TC-CORE-04, TC-CORE-10 (transmission ended), TC-CORE-12 |
| `o1553_rt` to `o1553_host`: memory port | every test with messages; `MemLatency` 2, 3 and 7 |
| `o1553_rt` to `o1553_host`: event log, time tag, record events | TC-CORE-02, TC-CORE-08, TC-CORE-10 |
| `o1553_host` to `o1553_rt`: configuration, double error event | TC-CORE-05, TC-CORE-10 |
| `o1553_rt` to `o1553_host`: state, indications | TC-CORE-06, TC-CORE-07 |
| `o1553_host` to and from `o1553_codec`: bus enables, loopback monitor, transmitter state | TC-CORE-05, TC-CORE-06, TC-CORE-12 |
| Reset distribution | TC-CORE-01, TC-CORE-13 |
| Error injection to the buffer memory | TC-CORE-10 |
| Host port: registers and memory window together with the bus traffic | TC-CORE-04, TC-CORE-08, TC-CORE-09 |

## 6. Functional coverage

| Coverpoint | Requirements | Bins | Goal |
| --- | --- | --- | --- |
| `FORMAT` | CORE-RT-01 | receive, transmit, RT to RT receive and transmit, mode without and with data word, broadcast receive, broadcast mode, each on bus A and bus B | 100 % |
| `HOST_RACE` | CORE-BO-01, CORE-BO-02 | receive read repeated after a publication; transmit switch waited for `TX_IN_USE`, with `PENDING` and with `BUF` | 100 % |
| `DED_REGION` | CORE-FT-01 | receive control word, transmit control word, table entry, receive status word, message count, transmit data word, event record word, receive data word | 100 % |
| `RESPONSE_TIME` | CORE-RT-02 | below the minimum, `rtRespMin`, 6.0 us, 12.0 us, above the maximum | 100 % |

## 7. Generic coverage

| Generic | Declared range | Simulated | Synthesised |
| --- | --- | --- | --- |
| `ClkFreq_g` | 16 MHz to 400 MHz, multiples of 2 MHz | 16, 100, 400 MHz | 16, 100, 400 MHz |
| `SyncStages_g` | 2 to 4 | 2, 4 | 2, 4 |
| `RamRdLatency_g` | 1 to 4 | 1, 4 | 1, 4 |
| `EccPipeline_g` | 0 to 2 | 0, 1, 2 | 0, 1, 2 |
| `ScrubPeriod_g` | 0.0 or at least 1 ms | 0.0 | 0.0, 1 ms (simulated in `o1553_host_tb`) |

## 8. Traceability

Every requirement of the specification is covered by the test cases of section 3; `python tools/compliance.py` lists
the test cases per requirement and per clause in [the compliance matrix](../../../docs/compliance.md).
