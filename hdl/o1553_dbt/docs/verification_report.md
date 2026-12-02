# o1553_dbt: Verification Report

## 1. Test results

Run with GHDL 6.0.0 (mcode), VUnit 5.0.0.dev7 and UVVM 2026.03.20 on commit b14e136: `python run.py -p 2
--xunit-xml results.xml`, 470 tests of the repository, 470 passed, 0 skipped; the tests of `o1553_dbt_tb` below.
`python run.py --compile` and `python lint/synth_check.py` (77 configurations, 0 failed) ran on the same commit.
The faults of section 7 ran on 3edcb04, and those that TC-DB-05 and TC-DB-09 find again on b14e136, whose testbench
differs from 3edcb04 only in these two test cases.

| Testbench | Tests | Passed |
| --- | --- | --- |
| `o1553_dbt_tb` | 46 (13 test cases in `c100`; TC-DB-01, TC-DB-02 and TC-DB-06 also in `c16`, `c20_bm`, `c400`, `c100_l1`, `c100_l8`, `c16_l8` and `c20_bm_l8`; TC-DB-05, TC-DB-08 and TC-DB-10 also in `c100_l1`, `c100_l8` and `c16_l8`; TC-DB-09 in `c16`, `c20_bm`, `c16_l8` and `c20_bm_l8` only) | 46 |

Every test runs under the VUnit watchdog of 2000 ms of simulated time.

## 2. Summary

All test cases pass; every requirement of the specification is covered by a test case
([compliance matrix](../../../docs/compliance.md)). DB-1 runs with the verified `o1553_rt` and `o1553_codec`, and the
BC side of the service is the protocol model of the shared bench (`tb/o1553_tb_dbt_pkg.vhd`), written from ECSS 7.5,
8.6 and 8.7.3 and the word layout of I3 only. In every test the memory model checks each access of DB-1 against its
regions (DB-RG-03) and holds its requests back, at random in the functional configurations and with the load of the
budget in the timing configurations (architecture section 7). Every record is checked word by word against the block
that the protocol model sent, every DTC and ATR as the protocol model reads it from the bus, every acquired block word
by word against the block that the host submitted. VSG reports no errors and no warnings. DB-1 synthesises with
`ghdl --synth` without latches in the configurations of section 5.

Findings of the verification and their resolution:

| Finding | Resolution |
| --- | --- |
| A DTD that came while the evaluation of the frame before still ran, and was still unread at the next frame synchronization (its read waits behind the evaluation), was read later and evaluated one frame late, against DB-DI-01 (TC-DB-09) | The frame round that ends while an evaluation runs takes the DTD of the frame ended as not evaluated, whether it was read or not: `Stat_DbtLate`, the event "overflow", its message count taken (architecture section 5.1) |
| With one read per memory job and watch rounds of four such reads every 8`H`, also during the evaluation, the sequence lock of the first segments of a mode 0 block came after the publication of a one-word message right after the frame synchronization at 16 MHz with `MemLatency_g` 8 and at 20 MHz beside the BM (TC-DB-09); the budget of the architecture had counted each request as one cycle | Reads are listed jobs of up to four addresses, and no watch round runs from the frame synchronization to the decision of the evaluation (architecture sections 5.3 and 6.1). The budget is computed in cycles by a cycle model of the jobs (`tools/dbt_budget.py`, architecture section 7) and gives `T_min`, the earliest start of the first message of a frame to a data block subaddress for distribution to one RT in consecutive frames (user guide, section 9) |
| The two words of the DTD, the ATC and word 1 of subaddress 1 lie in the receive buffer that the status word read before them names, so their requests wait for its response; the budget had counted the read as four independent listed reads | The cycle model counts this read; the figures of architecture section 7 changed by at most 2 us (`T_min` 52 us instead of 53 us at 20 MHz beside the BM with `MemLatency_g` 8) |
| The bench waited for the rising edge of `Stat_DbtDtdPending` after a distribution; with the listed reads the DTD is taken before the wait begins (TC-DB-02) | The bench waits only while the flag is '0', bounded by the time to the next publication on subaddress 27 (68 us) |
| The logs of the harness at a clock edge of 16 or 400 MHz carry a time with two decimals of a nanosecond, which UVVM reports as a warning (TC-DB-09) | The harness writes its logs at the next whole nanosecond |
| The check of DB-WA-01 counted the reads of a watch round that was in progress at the frame synchronization (TC-DB-09 in `c20_bm`) | The check counts from the first read of the frame round, as the job in progress ends before it (verification plan, TC-DB-09) |
| Three faults passed every test of the first fault run (3edcb04): the mode 1 copy without the second count of the sequence lock, the frame round that marks no superseded segment of the running evaluation, and a ring space one word too large. In each case another check reached the same result: the load case of TC-DB-09 also missed later messages, no frame round of TC-DB-09 came after a message to a segment not yet taken, and the full ring of TC-DB-05 was 9 words short of the record | TC-DB-09 slows down only the copy of the first mode 1 message, until the second is published, and adds a segment superseded before the frame round of the next frame; TC-DB-05 takes a ring that holds a second record exactly and one that is one word short of it; each of the three faults fails them (section 7) |
| The lost count saturates at 2^16 - 1 refused blocks (DB-RG-04); a test needs 65535 refused blocks, about 6.6 s of bus time | The saturation rests on design analysis: `o1553_dbt_rt` increments the count only below 0xFFFF; the fault "no saturation" is listed in section 7 as not detected by a test |

## 3. Timing checks

The timing requirements are checked at the ports with the load of architecture section 7 in the timing configurations
(TC-DB-09): every request of DB-1 waits for the ports of higher priority at their limits, 20 cycles of each word time
without the BM (`c16`, `c16_l8`) and 260 with it (`c20_bm`, `c20_bm_l8`), and one cycle for a host access before each
further request.

| Quantity | Check | Configurations |
| --- | --- | --- |
| Mode 1 acquisition of 4096 bytes at the shortest gap (DB-TM-01) | every segment once and in order, no `Stat_DbtLate` | all four |
| Mode 1 distribution of 4034 bytes at the shortest gap, the last message of one word (DB-TM-02) | every message taken, the record complete, no `Stat_DbtLate` | all four |
| Blocks of 1024 bytes at the rates of the standard: mode 0 and mode 1 on SA 26 in turn, one every second frame with QoS '0', one every fourth with QoS '1' | every block delivered, no `Stat_DbtLate` | all four |
| A mode 0 block of 1024 bytes still copied while the first messages of the next frame come at the shortest gap: a mode 1 block of 512 bytes on SA 26, a mode 0 block of 1024 bytes | both blocks delivered intact and in order, no `Stat_DbtLate` | all four |
| One-word blocks on the first two segments copied (SA 26 in mode 1, SA 11 in mode 0), the first message `T_min` after the end of the frame synchronization message (DB-TM-03): 4 us in `c16` and `c16_l8`, 32 us in `c20_bm`, 52 us in `c20_bm_l8` | both blocks delivered, no `Stat_DbtLate` | all four |
| The one-word mode 0 block at the shortest gap, below `T_min` at every phase of the load (DB-TM-04) | the old block refused for its length, `Stat_DbtLate`, the event "overflow"; the new block delivered at the write index | `c20_bm_l8` |
| The cascade: DB-1 slowed down while the old block is copied, a message of the next frame to its segment copied last | the old block refused for its length, the mode 1 block of the next frame refused and counted, the DTC unchanged, the next record at the write index | all four |
| A frame synchronization while the evaluation of the frame before still runs, the DTD of that frame unread (DB-DI-01) | that DTD not evaluated, `Stat_DbtLate` and the event "overflow"; the next DTD evaluated normally | all four |
| A segment of the running evaluation not yet taken, superseded before the frame round of the next frame | its copy refused: the length error of the QoS '1' block, `Stat_DbtLate`, the event "overflow", no record | all four |
| A load beyond the budget during the copy of a mode 1 message, until the next message is published | the second count shows the next message: the message missed, `Stat_DbtLate`, the event "overflow", the block of QoS '1' refused for its length | all four |
| The reads of DB-WA-01 from the first read of the frame round to the decision of the evaluation (DB-WA-05, architecture section 5.3) | the counts of SA 27, 28 and 1 receive read once each, by the frame round | all four |

The memory model logs every request of DB-1 in the first overlapping evaluation (a mode 0 block of 1024 bytes, the DTD
read before the frame synchronization). The table gives, from the frame synchronization, the request of the second
count read of the sequence lock of segments 0, 1 and 14 and the event "block", measured and, in brackets, the range
that the cycle model gives over the phase of the load (`python tools/dbt_budget.py --bench`). The model takes a lock at
the decision after the response of that read, `MemLatency_g` + 2 cycles after its request (0.6 us at 16 MHz with
`MemLatency_g` 8), so the measured lock of segment 1 in `c16_l8` lies within that time of its range:

| Configuration | Lock 0 | Lock 1 | Lock 14 | Event "block" |
| --- | --- | --- | --- | --- |
| `c16` | 34 us (34 to 36) | 48 us (46 to 49) | 211 us (210 to 213) | 212.5 us (211 to 213) |
| `c16_l8` | 43 us (43 to 47) | 57 us (58 to 61) | 261 us (260 to 264) | 262.3 us (261 to 265) |
| `c20_bm` | 70 us (66 to 80) | 106 us (101 to 116) | 469 us (464 to 479) | 470.0 us (465 to 480) |
| `c20_bm_l8` | 87 us (84 to 101) | 125 us (122 to 138) | 562 us (559 to 575) | 564.4 us (560 to 575) |

With one read per job and watch rounds during the evaluation the same evaluation took 334 us (`c16`), 587 us
(`c16_l8`), 726 us (`c20_bm`) and 1564 us (`c20_bm_l8`); the model of that design (`--serial`) gives 334 to 336, 582 to
645, 685 to 717 and 1482 to 1501 us, the two runs beside the BM also copying the first mode 1 messages of the next
frame, which the model leaves out.

## 4. Functional coverage

Every bin of the coverpoints of the verification plan (section 5) is reached, and each bin is checked on its own:

| Coverpoint | Reached by |
| --- | --- |
| `DIST_SIZE` x `MODE` | Mode 0: 1, 63, 64, 65, 127, 1023 and 1024 bytes (TC-DB-02), 130 bytes (TC-DB-04); mode 1: 1, 63, 64, 65, 1024, 2048, 4096 bytes (TC-DB-03), 4034 bytes (TC-DB-09) |
| `DIST_OUTCOME` x `QOS` | Delivered with QoS '0' and '1' (TC-DB-02, TC-DB-03), delivered incomplete (TC-DB-04), length error (TC-DB-04), no new data with QoS '0' and '1' (TC-DB-04), unsupported (TC-DB-01, TC-DB-03, TC-DB-04), ring full (TC-DB-05), reset (TC-DB-04) |
| `ACQ_SIZE` x `MODE` | Mode 0: 1, 63, 64, 65, 1024 bytes (TC-DB-06); mode 1: 1, 63, 64, 65, 1024, 2048, 4096 bytes (TC-DB-07) |
| `ACQ_RESULT` | Completed, successful, unsuccessful (TC-DB-06), reset (TC-DB-08), double error (TC-DB-10), refused (TC-DB-06) |
| `RESET_SOURCE` | Activation (TC-DB-01), mode code 8, reset services command, host command (TC-DB-08), DTD reset flag (TC-DB-04) |
| `BLOCK_COUNT` | 1, 2 to 254, 255 and the wrap to 1 (256 transfers in TC-DB-06) |
| `RING` | Plain, across the ring end, across memory word 8191, exactly full (`S` - 1 words of records), one word short (TC-DB-05) |

## 5. Generic ranges

| Generic | Declared range | Simulated | Synthesised |
| --- | --- | --- | --- |
| `ClkFreq_g` | 16 MHz to 400 MHz, integer multiples of 2 MHz | 16, 20, 100, 400 MHz | 16, 20, 100, 400 MHz; 125 MHz stops with the message of CD-CF-01 |
| `ClkFreq_g` with `MemLatency_g` | The timing configurations | 16 and 20 MHz, each with 3 and 8 | 16 MHz with 3 and 8, 20 MHz with 3 |
| `MemLatency_g` | 1 to 8 | 1, 3, 8 | 1, 3, 8 |

## 6. Code coverage

Statement, branch and state machine coverage is collected with QuestaSim for the release and reported in
[docs/coverage.md](../../../docs/coverage.md), with a justification for every remaining miss. The recovery branches
of the state machines are marked as excluded (`coverage off`), since they cannot be reached through the ports.

## 7. Checks of the testbench

TC-DB-13 provokes each check of the bench once: the memory model flags the writes of a record outside a ring that it
takes as 8 words, the protocol model flags a DTC against a changed expectation, the record checker flags a changed word,
a record that never comes and a record that comes where none is expected; each as an expected alert.

Each of the following faults, inserted one at a time into the RTL of DB-1 (the file restored after the run), fails the
test cases listed in `c100` (in the configuration stated); the RTL of the repository passes all of them (31 of 31).

| Block | Fault | Failing test case |
| --- | --- | --- |
| Protocol control | Reset flag of a DTD ignored | TC-DB-04 |
| Protocol control | SA of a mode 1 DTD not checked | TC-DB-03 |
| Protocol control | Mode 0 DTD above 1024 bytes accepted | TC-DB-04 |
| Protocol control | The block count of the DTC again taken as new | TC-DB-04 |
| Protocol control | Mode 1 with QoS 1: the number of words not compared | TC-DB-04 |
| Protocol control | A segment of an earlier frame counts (frame reference ignored) | TC-DB-04 |
| Protocol control | Mode 1 copy without the second count of the sequence lock | TC-DB-09 (`c16`) |
| Protocol control | Mode 0 copy without the second count of the sequence lock | TC-DB-09 (`c16`) |
| Protocol control | Length error of mode 0 without the error flag in the DTC | TC-DB-04 |
| Protocol control | Flag incomplete not set in the record | TC-DB-04 |
| Protocol control | Block count of the ATR after 255 is 0 | TC-DB-06 |
| Protocol control | ATC with another block count ends the transfer | TC-DB-06 |
| Protocol control | Reset services command taken from bit 15 of the data word | TC-DB-08 |
| Protocol control | Mode code 8 not an RT reset | TC-DB-08 |
| Protocol control | Mode 1 refill with the same segment again | TC-DB-07 |
| Protocol control | No drop of the next collection after a refusal behind its reservation | TC-DB-09 (`c16`) |
| Protocol control | Mode 0 block accepted: the next collection at its record start (no reservation) | TC-DB-09 (`c20_bm`) |
| Protocol control | Frame round marks no superseded segment of the running evaluation | TC-DB-09 (`c16`) |
| Protocol control | Segment on the mode 1 subaddress not copied first | TC-DB-09 (`c20_bm`) |
| Memory job unit | Memory request presented after the deactivation | TC-DB-11 |
| Memory job unit | Filler octet not zeroed | TC-DB-02 |
| Memory job unit | Control word with a double error written with its other bits as read | TC-DB-10 |
| Protocol control | Ring space one word too large | TC-DB-05 |
| Protocol control | DTD in broadcast taken | TC-DB-04 |
| Top level | Mode 1 enabled on a subaddress outside 11 to 26 | TC-DB-01 |
| Protocol control | DTD not yet read when the frame synchronization comes during an evaluation: evaluated later (DB-DI-01) | TC-DB-09 (`c16`) |
| Protocol control | DTD not yet read at such a frame synchronization not dropped (DB-DI-01) | TC-DB-09 (`c16`) |
| Protocol control | Watch rounds on the path of the decision (DB-WA-01, architecture section 5.3) | TC-DB-09 (`c16`) |
| Memory job unit | Words of a sequence-locked read always from buffer 0 (published buffer ignored) | TC-DB-02 |
| Memory job unit | Words of a sequence-locked read requested before the status word returns | TC-DB-02 |
| Protocol control | Status words of a job beyond the first not taken | TC-DB-02 |

One fault cannot fail any test:

| Block | Fault | Why no test fails |
| --- | --- | --- |
| Protocol control | The lost count not saturating at 2^16 - 1 | Needs 65535 refused blocks, about 6.6 s of bus time; the saturation rests on design analysis (section 2) |
