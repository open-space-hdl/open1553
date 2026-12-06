# o1553_dbt: Verification Plan

## 1. Overview

DB-1 is verified through its ports and through the bus. The harness connects `o1553_dbt` to the verified `o1553_rt`
and `o1553_codec`, so that every protocol word and every segment reaches the buffer memory as the RT publishes it, and
every transmit buffer that DB-1 prepares is sent by the RT on the bus. The far ends are models written independently
of the RTL:

- The bus model of `tb/` as the BC on both buses: commands, data words and gaps of any timing, the frame
  synchronization messages (mode code 17) and the reset services command; it logs every word the RT sends.
- A protocol model in `tb/` (new in phase d) runs the BC side of the Data Block Transfer service on the bus model:
  resets, distribution of blocks in mode 0 and mode 1 with their DTD, the read of the DTC, the poll of the ATR, the
  acquisition of a block and its ATC, at chosen frames and gaps. It is written from the text of ECSS 7.5, 8.6, 8.7.3
  and the protocol word layout of I3 only, never from this specification or the architecture of `o1553_dbt`; its
  header names these clauses as its sources. It computes the expected DTC, ATR and block contents from the standard,
  and it can deviate on purpose (a missing segment, a wrong word count, a repeated block count, a DTD with an
  unsupported mode, an ATC with another block count).
- A memory model with two ports, the RT first and DB-1 second (the order of D8), answers reads after `MemLatency_g`
  cycles and holds the requests of DB-1 for a programmed number of cycles per word time, which emulates the host, the
  BC and the BM at their limits (the load of architecture section 7) or more (negative tests). It injects single and
  double errors at chosen addresses (a double error returns the word with bits 1 and 0 flipped: in a status word the
  buffer bit and the word count) and checks every access of DB-1 against DB-RG-03 in every test.
- The configuration inputs and commands are driven by the test sequence (the host role); the test sequence also
  initialises the RT tables and descriptors as the user guide states, writes the blocks to submit and reads the ring.
  The state outputs and the events are logged with their clock cycle.

`H` and the bounds of the specification (section 3) are computed in the bench from the generics with the formulas of
the architecture.

## 2. Test configuration

| Testbench | Harness | DUT and environment |
| --- | --- | --- |
| `o1553_dbt_tb` | `o1553_dbt_th` | `o1553_dbt` with `o1553_rt` and `o1553_codec`; the bus model and the protocol model as the BC; the memory model with the RT and DB-1 ports; drivers of the configuration inputs and commands; logs of the state outputs and events |

| VUnit configuration | `ClkFreq_g` (`ClkFreqHz_g` of the bench), `MemLatency_g`, load of the memory model | Purpose |
| --- | --- | --- |
| `c100` | 100 MHz, 3, random holds | Nominal; all tests |
| `c16` | 16 MHz, 3, RT and host at their limits | Lowest clock: the deadlines without the BM |
| `c20_bm` | 20 MHz, 3, RT, host and BM at their limits | The deadlines with the BM (DB-TM-02) |
| `c400` | 400 MHz, 3, random holds | Highest clock: largest timers |
| `c100_l1`, `c100_l8` | 100 MHz, 1 and 8, random holds | Range of `MemLatency_g` |
| `c16_l8` | 16 MHz, 8, RT and host at their limits | The deadlines at the lowest clock and the largest latency |
| `c20_bm_l8` | 20 MHz, 8, RT, host and BM at their limits | The deadlines with the BM at the largest latency |

The tests marked "all" run in every configuration, those marked "latency" in `c100`, `c100_l1`, `c100_l8` and
`c16_l8`, "timing" in `c16`, `c20_bm`, `c16_l8` and `c20_bm_l8`, the others in `c100`. Every test runs under a VUnit
watchdog, and every wait has a time-out.

## 3. Test cases

| Test ID | Description | Requirements |
| --- | --- | --- |
| `test_reset_state` (TC-DB-01) | After the reset: inactive, no memory request, no event, state outputs at their reset values, mode 1 off; `Cfg_DbtEn` with the BC active and before `Mem_InitDone`: inactive until both allow it; at the activation the DTC with the reset flag and all other fields 0 and the ATR with the reset flag, SA 11 and all other fields 0, each pair as the bus model reads it; the configuration marked "activation" changed while active has no effect until the next activation; ring sizes below 64 and above 8192 bounded; `Cfg_DbtM1Sa` 2, 10, 27 and 28 with mode 1 enabled: a mode 1 DTD unsupported (all) | DB-EN-01, DB-EN-02, DB-IF-01, DB-IF-03, DB-IF-04, DB-CF-03, DB-RS-01, DB-FT-01 |
| `test_distribution_mode0` (TC-DB-02) | Mode 0 blocks of 1, 63, 64, 65, 127, 1023 and 1024 bytes with QoS '0' and '1', each segment and its DTD in one frame: `Stat_DbtDtdPending` from the DTD to the frame synchronization, the evaluation at the first frame synchronization and not before; the record checked word by word (header, data in bus order, filler octet zero, sequence number, frame number), the DTC as the protocol model reads it in the second frame, the event "block"; frames without a frame synchronization message: the DTD stays pending, no evaluation (all) | DB-WA-01, DB-WA-02, DB-WA-03, DB-DI-01, DB-DI-05, DB-DI-06, DB-DI-07, DB-DI-09, DB-RG-01, DB-RG-04, DB-IF-02, DB-EV-01 |
| `test_distribution_mode1` (TC-DB-03) | Mode 1 blocks of 1, 63, 64, 65, 1024, 2048 and 4096 bytes on mode 1 subaddresses 11, 18 and 26, QoS '0' and '1': record and DTC as in TC-DB-02; a mode 1 DTD with mode 1 off, and with another SA: ignored, DTC kept. With the mode 1 subaddress 11: mode 0 and mode 1 blocks in alternating frames, each delivered once in the mode of its DTD; a mode 0 block whose segment 0 also enters the collection: delivered as mode 0, the collection discarded, the next mode 1 block complete | DB-DI-03, DB-DI-05, DB-DI-07, DB-DI-10, DB-WA-05, DB-CF-03 |
| `test_distribution_cases` (TC-DB-04) | A DTD with the block count of the DTC, with QoS '1' and '0': ignored; QoS '1' with a missing segment, a segment with one word too few and one too many, a mode 1 block one message short: not delivered, DTC with the error flag, event "length error"; the same with QoS '0': delivered with the flag "incomplete"; mode 0 with 1025 bytes (QoS '1') and with SIZE 0 (QoS '0'): unsupported; two DTDs in one frame: the second evaluated; a segment and a DTD in broadcast: not taken; a DTD with the reset flag after a collected mode 1 block: DTC reset, the collection discarded, event "reset"; the segments of a transfer without its DTD in one frame and in the next frame a block that leaves one of their subaddresses out: that segment does not count (QoS '1' length error, QoS '0' incomplete), and mode 1 messages of the frame before are not collected | DB-DI-02, DB-DI-03, DB-DI-04, DB-DI-06, DB-DI-07, DB-WA-02, DB-WA-03, DB-WA-05 |
| `test_ring` (TC-DB-05) | Records across the end of the ring, a ring that crosses memory word 8191, ring sizes 64 and 8192; the host reads and advances the read index; a ring that holds a second record exactly (`S` - 1 words of records): delivered; a ring one word short of it, a full ring: block refused, DTC kept, lost count, event "overflow", write index unchanged, and the retry of the BC with a new block count delivered once the host has read; a mode 1 collection that reaches the read index, with QoS '0': refused at its evaluation; the lost count cleared by `Cmd_DbtClr`, its saturation at 2^16 - 1 resting on design analysis (verification report, section 7) (latency) | DB-RG-01, DB-RG-02, DB-RG-03, DB-RG-04, DB-DI-08 |
| `test_acquisition_mode0` (TC-DB-06) | Submits of 1, 63, 64, 65 and 1024 bytes with QoS '0' and '1': every segment in its subaddress and selected before the ATR, which the protocol model reads as a consistent pair; the acquired block equal to the submitted one; ATC with the block count: completed, successful, unsuccessful, event "acquisition done"; an ATC with another block count ignored; a submit while a transfer is outstanding and of mode 1 with mode 1 off: refused, `Stat_DbtRefused`; `Stat_DbtFrames` counting; 256 transfers: block counts 1 to 255, then 1 (all) | DB-AQ-01, DB-AQ-02, DB-AQ-04, DB-AQ-05, DB-AQ-06, DB-EV-01 |
| `test_acquisition_mode1` (TC-DB-07) | Mode 1 submits of 1, 63, 64, 65, 1024, 2048 and 4096 bytes: the protocol model acquires every segment from the mode 1 subaddress, each once and in order, at gaps of 4 us and of 50 us | DB-AQ-03, DB-AQ-04, DB-TM-01 |
| `test_resets` (TC-DB-08) | Mode code 8 to the RT (`Rt_ResetReq`): DTC with the reset flag, the acquisition reset requested; the reset services command (word 1 bit 0 of subaddress 1 receive, with word 0 for the health word) and `Cmd_DbtAcqReset` while idle, while preparing and while a transfer is outstanding: the transfer ended without a result, the reset ATR; an ATC with the reset flag: the ATR with the reset flag '0' and block count 0, the next transfer with block count 1, event "reset"; an ATC with the reset flag while a transfer is outstanding: result "reset"; word 1 with bit 0 '0', and a message of one word: no reset; mode code 8 after a mode 1 message of the frame has been copied: the collection discarded and that message not taken again, the block of the messages after the reset delivered (latency) | DB-RS-01, DB-RS-02, DB-RS-03, DB-WA-04, DB-EV-01 |
| `test_deadlines` (TC-DB-09) | With the load of the configuration: mode 1 acquisition of 4096 bytes and mode 1 distribution of 4034 bytes (a last message of one word), at intermessage gaps of 4 us, each job of DB-1 meeting its deadline (no `Stat_DbtLate`, every segment once and in order, every message taken). Blocks of 1024 bytes at the rates of the standard, mode 0 and mode 1 on SA 26 in turn, one every second frame with QoS '0' and one every fourth frame with QoS '1' (the DTC read in the second frame after the DTD), in frames of 12 ms (a 1024-byte block with its DTD and the frame synchronization message take at most 11.3 ms), the segments of each block from the first gap after its frame synchronization: every block delivered, no `Stat_DbtLate`. A mode 0 block of 1024 bytes still copied while the first messages of the next frame come at the shortest gap: a mode 1 block on SA 26, one of its segments, and a mode 0 block of 1024 bytes; both blocks delivered intact and in order. The earliest publications on the first two segments copied: a one-word mode 1 block on SA 26 and a one-word mode 0 block on SA 11 that start `T_min` of the configuration (architecture section 7) after the frame synchronization message: both blocks delivered, no `Stat_DbtLate`; in `c20_bm_l8`, where the shortest gap lies below `T_min` at every phase of the load, the one-word mode 0 block at the shortest gap: the old block refused for its length, `Stat_DbtLate` and the event "overflow". The cascade: DB-1 slowed down while the old block is copied, a message of the next frame to its segment copied last: the old block refused for its length, the mode 1 block of the next frame refused and counted, the DTC unchanged, the next record at the write index. A frame synchronization while the evaluation of the frame before still runs, with the DTD of that frame not yet read when it comes (the read waits behind the evaluation): that DTD not evaluated, `Stat_DbtLate` and the event "overflow"; the next DTD evaluated normally. In the first of these evaluations the memory model logs the requests of DB-1: from the first read of the frame round (a job in progress at the frame synchronization ends before it) to the decision of the evaluation (the read of the last status word of its segments) the message counts of subaddresses 27, 28 and 1 receive read once each, by the frame round, and no watch round; the log goes beside the model of architecture section 7 in the verification report. A segment of a mode 0 block of QoS '1' that the running evaluation has not taken, superseded by a message before the frame round of the next frame (24 requests of DB-1 per word time): its copy refused, the length error, `Stat_DbtLate` and the event "overflow", no record. Negative case: the memory model holds DB-1 beyond the load of the table during the copy of a mode 1 message until the next message is published, then gives the load of the configuration again: the second count of the sequence lock shows the next message, the message missed, `Stat_DbtLate` and the event "overflow", the QoS '1' block refused for its length. Negative cases with the port of DB-1 held by the memory model: a mode 1 count that advances by two between two watch rounds (two messages published while the port is held): the first message missed, `Stat_DbtLate` and one event "overflow", the block of QoS '0' delivered incomplete; the RT takes a mode 1 transmit buffer before DB-1 has selected the next segment (the port held from the first read of the BC on): the segment sent again, the refill of that buffer abandoned while the RT sends it (the buffer sent unchanged), `Stat_DbtLate` and two events "overflow", the segment after it sent by the next read. The last mode 1 message of a frame published while the port is held until after the next frame synchronization, with the DTD after it and with the DTD read before it: the frame round counts it, its copy comes before the decision, the block delivered without `Stat_DbtLate`. Negative case: a frame round held until after the next frame synchronization, the DTD of its frame still to be read and a mode 1 message of the next frame published meanwhile: the next frame round finds the evaluation undecided, the DTD not evaluated, `Stat_DbtLate` and one event "overflow", no record, the DTC unchanged; the block of the following frame delivered (timing) | DB-TM-01, DB-TM-02, DB-TM-03, DB-TM-04, DB-DI-01, DB-WA-01, DB-WA-02, DB-WA-05, DB-AQ-03, DB-FT-02, DB-FT-06 |
| `test_double_errors` (TC-DB-10) | Double errors injected into a DTD word, word 1 of an ATC (the transfer outstanding until the ATC comes again), word 1 of the reset services command, the receive status word of subaddress 1 after a reset services command of 32 words (its word count read as 33), the message counts of subaddresses 27, 28 and 1 receive, the receive status word of subaddress 27: not acted on, `Stat_DbtDed`. In a mode 0 block of QoS '0': into the message count of a segment read by the frame round (the segment not new in the frame, no sequence lock for it), its receive status word (the segment not taken) and the second count of its sequence lock (the segment missed, `Stat_DbtLate` and the event "overflow"): the block delivered incomplete, `Stat_DbtDed`. With mode 1: into the message count of the mode 1 subaddress read by a watch round (not taken; once the host has repaired it the message is copied, the block delivered), into its receive status word read by the copy (a message of 32 words, its word count read as 33: the message not taken, the block of QoS '0' incomplete with zeros), into its count read by the frame round after a copied message (the end of the collection unknown: the message counts as missed, `Stat_DbtLate`, the block of QoS '1' refused for its length); into a word of a mode 0 segment and of a mode 1 message: written as read, the record flag "double error"; into the acquisition buffer before the ATR: no ATR, result "double error", event "acquisition done"; into a later mode 1 segment: the result flag; into the control word of subaddress 28 transmit (with its event record and interrupt enabled): written with the selection and the other bits '0', `Stat_DbtDed`, the next ATR sent by the RT, no record or interrupt of the subaddress until the host enables them again; into the control word of subaddress 12 transmit read by the preparation of a segment and of the mode 1 subaddress read by the switch to its next segment: written with the selection and the other bits '0', `Stat_DbtDed`, every segment acquired as prepared. Single errors are corrected by the buffer memory of the core before DB-1 reads a word (TC-CORE-34); the memory model returns words without them (latency) | DB-FT-03, DB-FT-04, DB-FT-05, DB-AQ-05 |
| `test_disable` (TC-DB-11) | `Cfg_DbtEn` = '0' during the copy of a mode 0 block, during a mode 1 collection, during the preparation of an acquisition and during a buffer switch, swept cycle by cycle across one chunk: no further request after the one in progress, the write index never advanced over a part of a record, the DTC and the ATR pairs as last written and consistent; the BC becoming active has the same effect; activation again: write index and sequence number from 0, the RT reset of DB-RS-01 | DB-EN-03, DB-EN-01, DB-EN-02 |
| `test_ownership` (TC-DB-12) | The event and interrupt enables of the control words of subaddresses 11 to 28 kept by every selection of DB-1; the host writes the ATR buffers and the control word of subaddress 28 transmit while DB-1 is active: the next write of DB-1 replaces them, and the protocol model then reads the ATR of DB-1 as a consistent pair; the host resets the acquisition protocol twice while the RT sends the ATR of a transfer (a transmit command of 32 words): the second ATR waits until the RT has read the last word of the buffer it sends, the BC reads the ATR of the transfer as a consistent pair and then the reset request; a mode 1 submit while the BC reads the selected buffer of the mode 1 subaddress: the second segment waits until the RT has read that buffer, the BC reads the buffer as it was and then acquires the block | DB-EN-04, DB-RG-03, DB-RS-02, DB-AQ-03 |
| `test_bench_checks` (TC-DB-13) | Checks of the testbench (section 4): the memory model with an access of DB-1 outside its regions, the protocol model with a DTC and an ATR changed in the expectation, the record checker with a changed word, a record that never comes and one that comes where none is expected; each check fires, as an expected alert | none |
| `lint/synth_check.py` | Elaboration and synthesis of `o1553_dbt` at 16, 20, 100 and 400 MHz, with `MemLatency_g` 1, 3 and 8, without latches; a clock frequency the codec does not accept stops with its message | DB-CF-01, DB-CF-02 |

The memory model checks DB-RG-03 in every test. DB-FT-01 is shown by the `when others` branch of every state machine
(code coverage exclusion, `docs/coverage.md`) and by inspection; the bounds of DB-FT-02 by the measured jobs of
TC-DB-09 and the timers of the architecture.

## 4. Negative tests

| Check | Proven by |
| --- | --- |
| The memory model flags an access of DB-1 outside its regions | TC-DB-13: one alert for the access |
| The protocol model flags a DTC and an ATR that differ from the standard | TC-DB-13: one alert each |
| The record checker flags a wrong word, a missing and an extra record | TC-DB-13: one alert each |
| A missed deadline is visible | TC-DB-09: `Stat_DbtLate` and the event "overflow" under a load beyond the budget |
| The bench detects every RTL fault of the checks of the testbench (verification report section 7) | Faults in the decisions of the evaluation, the block counts, the sequence lock, the buffer switch, the ring arithmetic and the deadlines, each simulated with the tests that must detect it |

## 5. Functional coverage

| Coverpoint | Bins | Test cases |
| --- | --- | --- |
| `DIST_SIZE` x `MODE` | 1, 2 to 63, 64, 65 to 1023, 1024, 1025 to 4095 (mode 1), 4096 (mode 1) | TC-DB-02, TC-DB-03, TC-DB-04 |
| `DIST_OUTCOME` x `QOS` | Delivered, delivered incomplete, length error, no new data, unsupported, ring full, reset | TC-DB-02 to TC-DB-05 |
| `ACQ_SIZE` x `MODE` | As `DIST_SIZE` | TC-DB-06, TC-DB-07 |
| `ACQ_RESULT` | Completed, successful, unsuccessful, reset, double error, refused | TC-DB-06, TC-DB-08, TC-DB-10 |
| `RESET_SOURCE` | Activation, mode code 8, reset services command, host command, DTD reset flag | TC-DB-01, TC-DB-04, TC-DB-08 |
| `BLOCK_COUNT` | 1, 2 to 254, 255, wrap to 1 | TC-DB-06 |
| `RING` | Plain, across the ring end, across memory word 8191, exactly full, one word short | TC-DB-05 |

## 6. Generic coverage

| Generic | Range | Simulated | Synthesised |
| --- | --- | --- | --- |
| `ClkFreq_g` | 16 MHz to 400 MHz, multiples of 2 MHz | 16, 20, 100, 400 MHz | 16, 20, 100, 400 MHz; a frequency that the codec refuses stops the elaboration |
| `ClkFreq_g` with `MemLatency_g` | The timing configurations | 16 and 20 MHz, each with 3 and 8 | 16 and 20 MHz, each with 3 and 8 |
| `MemLatency_g` | 1 to 8 | 1, 3, 8 | 1, 3, 8 |

## 7. Traceability

Every requirement of the specification is covered by a test case of section 3; for DB-FT-01 TC-DB-01 shows the reset
values, and the recovery from an illegal state rests on the `when others` branches (code coverage exclusion). The core
tests of the integration (`o1553_core` verification plan, phase d) cross the seams of DB-1 with the host registers,
the memory arbiter and the RT at the ports of the core. The compliance matrix (`docs/compliance.md`) is generated from
this plan and the specification.
