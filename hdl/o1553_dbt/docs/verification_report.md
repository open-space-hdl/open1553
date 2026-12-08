# o1553_dbt: Verification Report

## 1. Test results

Run with GHDL 6.0.0 (mcode), VUnit 5.0.0.dev7 and UVVM 2026.03.20 on commit a5158a0 (2026-12-07, `python run.py -p 1
"*o1553_dbt_tb*"`): the 47 tests of `o1553_dbt_tb` below, 47 passed, 0 skipped. The test cases extended on commit
9d49ac0 for the conditions of the code coverage review of release 0.4.0 (the testbench differs from a5158a0 only in
them) passed with GHDL in each of their configurations: TC-DB-04 and TC-DB-14 in `c100`, TC-DB-05, TC-DB-08 and
TC-DB-10 in `c100`, `c100_l1`, `c100_l8` and `c16_l8`, 14 of 14. On 9d49ac0 the 47 tests also passed with QuestaSim
(Questa Pro Microchip Edition 2024.3) and code coverage (`python run.py --questa --coverage -p 1 "*o1553_dbt_tb*"`,
section 6): 47 passed, 0 skipped. TC-DB-14 and the case of TC-DB-10
added with it (a double error in the second count of a mode 1 copy) fail with the RTL of commit 6e773c4, before the
fixes of [#51](https://github.com/open-space-hdl/open1553/issues/51) and
[#52](https://github.com/open-space-hdl/open1553/issues/52). The faults of the first table of section 7 ran on 3edcb04,
and those that TC-DB-05 and TC-DB-09 find again on b14e136, whose testbench differs from 3edcb04 only in these two test
cases; the faults of the second table ran on 165e4c7, the two faults of the held frame round of TC-DB-09 (the copy of
a message that the frame round counted and the wait for it at the decision) on 7415082, whose testbench differs from
165e4c7 only in TC-DB-09; the faults of the third table ran on a5158a0, those of the fourth table on 9d49ac0.

The regression of release 0.4.0 (8fc166f) passes in GHDL 6.0.0, 502 of 502 tests, 0 skipped, in the CI of the repository
(run 47884597635 on 16b5f4d, whose files are those of 8fc166f), and in QuestaSim with code coverage on 8fc166f, 502 of
502 tests, 0 skipped (2026-12-07 to 2026-12-08, [coverage](../../../docs/coverage.md), section 2); section 6 gives the
code coverage.

| Testbench | Tests | Passed |
| --- | --- | --- |
| `o1553_dbt_tb` | 47 (14 test cases in `c100`; TC-DB-01, TC-DB-02 and TC-DB-06 also in `c16`, `c20_bm`, `c400`, `c100_l1`, `c100_l8`, `c16_l8` and `c20_bm_l8`; TC-DB-05, TC-DB-08 and TC-DB-10 also in `c100_l1`, `c100_l8` and `c16_l8`; TC-DB-09 in `c16`, `c20_bm`, `c16_l8` and `c20_bm_l8` only) | 47 |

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
| The code coverage review of release 0.4.0 (QuestaSim, statements and branches) found reachable paths that no test exercised: double errors in the message counts, status words, control words and protocol words read by the rounds, the evaluation, the copy of mode 1 messages, the preparation of an acquisition and the switch of its mode 1 buffer; a mode 1 count that advances by two before a copy; the RT taking a mode 1 transmit buffer before its segment is selected; the refill of a buffer while the RT sends it; a mode 1 message counted by a frame round that finds the evaluation of the frame before still undecided; the end of a collection unknown at the decision; mode code 8 after a copied message; writes of the DTC, the ATR and a segment that wait while the RT sends their buffer | A test for each (TC-DB-08, TC-DB-09, TC-DB-10, TC-DB-12); the faults of the second table of section 7 prove their checks |
| One of these tests found that a receive status word read with a double error was decoded before its flag was evaluated: its word count (bits 6 to 1) went into a variable of range 0 to 32, and a word count of 33 to 63 stopped the simulation with a range error (TC-DB-10: the status word of a mode 1 message of 32 words, read as 33). No effect in hardware, where such a word is not taken | The word count is limited to 32 when it is read, in the copy of a mode 1 message and in the sequence-locked read of the DTD, the ATC and word 1 of SA 1. A word without a double error carries the count that the RT wrote with its publication, 1 to 32 (`o1553_rt` architecture section 4.1), so the limit changes no decision for it; in the sequence-locked read the word count is only compared with 2 (`= 2`, `>= 2`), which gives the same result for 32 and for 33 to 63. The other conversions of a memory word into an integer in the RTL of the core fit their range or are only compared: in `o1553_dbt_rt` the word count of the status words of the evaluation (compared with the segment size), the subaddress of a DTD (compared) and the message counts (16-bit arithmetic); in `o1553_bc_seq` the start time of a slot (20 bits into a range of 2^20) and the RT address of a command word (index of a vector of 32). `o1553_rt_mem` had the same conversion of the receive status word ([#48](https://github.com/open-space-hdl/open1553/issues/48), corrected in the same release) |
| The review of the conditions of the code coverage of release 0.4.0 found that a submit in the idle acquisition state was refused while DB-1 wrote the DTC or the ATR, or while the ATR with the reset flag '0' after a granted reset was still to come, against DB-AQ-01, and that a write of the DTC held back the count of the frames of an outstanding transfer or reset (DB-AQ-06) and the check of the ATC at the end of a frame round (DB-AQ-05): all three took any write of the DTC or the ATR as a write of the ATR ([#51](https://github.com/open-space-hdl/open1553/issues/51)) | A submit is accepted whenever the acquisition is idle; its preparation follows the writes of the DTC and the ATR by priority, so the ATR after a granted reset comes before the segments (architecture section 5.2). The frame count and the ATC check need only the ATR of the request written (architecture section 5.3). TC-DB-14 tests each case with the port of DB-1 held at a chosen request and fails on the earlier RTL |
| A test of this review found that the copy of a mode 1 message did not set `Stat_DbtDed` for a double error in its second count, against DB-FT-03 ([#52](https://github.com/open-space-hdl/open1553/issues/52)). The next watch round reads the count with the same double error and sets the flag, unless the RT or the host writes the count before it | The copy sets the flag, as every other read of a message count does. TC-DB-10 injects the double error into two check bits (the word unchanged, an option of the memory model) and repairs the word after the read |
| The review of the conditions and expressions of the same code coverage found terms of `o1553_dbt_rt` that act at the ports but that no test reached: a DTD superseded twice while its sequence-locked read waits, the DTD of the next frame read before the header of the record of the frame before, a frame synchronization while a mode 0 evaluation reads the status words of its segments, mode 1 blocks of QoS '0' with a missed message and of odd SIZE one message short, a mode 1 record without space for its header, the reset services command in broadcast, double errors in word 0 of a DTD and in two check bits of the second count of its sequence-locked read, an ATC with the reset flag '0' and block count 0 while the reset is outstanding, and the saturation of `Stat_DbtFrames` | TC-DB-04, TC-DB-05, TC-DB-08, TC-DB-10 and TC-DB-14 reach each of them (verification plan). 12 of the 13 faults of these terms fail a test; the thirteenth has no effect at the ports within the deadline of DB-TM-03 (section 7) |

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

The test cases extended for the conditions of the review of release 0.4.0 were checked with a run of the 47 tests of
`o1553_dbt_tb` alone with QuestaSim and code coverage on commit 9d49ac0 (section 1). In `o1553_dbt_rt` it hit 571 of 571
statements, 284 of 285 branches (the remaining branch is the saturation of the lost count, section 2), 44 of 44
expression terms and 140 of 174 condition terms. Every term that the review found reachable with an effect at the ports
is hit. The remaining condition terms cannot be reached or have no effect at the ports. Two of them, and one term of
`o1553_dbt_mem`, are reached only by the testbenches of the core: a frame synchronization and an RT reset while DB-1 is
inactive, and a memory response while no read of DB-1 is pending. The release run of the full regression on 8fc166f hits
these three terms as well: 142 of 174 condition terms of `o1553_dbt_rt`, and the same statements, branches and
expression terms.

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

Faults of the code coverage review of release 0.4.0, inserted the same way, each failing the test case listed in
`c100` (in the configuration stated); 21 of 22 detected:

| Block | Fault | Failing test case |
| --- | --- | --- |
| Protocol control | Message count of a data subaddress read with a double error taken by the frame round | TC-DB-10 |
| Protocol control | Message count of SA 28 read with a double error not flagged | TC-DB-10 |
| Protocol control | Message count of SA 1 read with a double error not flagged | TC-DB-10 |
| Protocol control | Message count of the mode 1 subaddress read with a double error taken by a watch round | TC-DB-10 |
| Protocol control | Status word of the mode 1 subaddress read with a double error taken by the copy | TC-DB-10 |
| Protocol control | Control word read with a double error by the switch of the mode 1 buffer not flagged | TC-DB-10 |
| Protocol control | Control word read with a double error by the preparation of a segment not flagged | TC-DB-10 |
| Protocol control | Status word of a segment read with a double error by the evaluation not flagged | TC-DB-10 |
| Protocol control | Second count of the sequence lock read with a double error not flagged | TC-DB-10 |
| Protocol control | Segment missed at its sequence lock in a block of QoS '0': record not marked incomplete | TC-DB-10 |
| Protocol control | The RT takes a mode 1 buffer whose segment is not selected: no deadline missed shown | TC-DB-09 (`c16`) |
| Protocol control | Refill of a mode 1 buffer without the check that the RT sends it | TC-DB-09 (`c16`) |
| Protocol control | No copy, after the frame round, of a mode 1 message that the frame round counted (the evaluation waits for ever) | TC-DB-09 (`c16`) |
| Protocol control | End of the mode 1 collection unknown at the decision: no message counted as missed | TC-DB-10 |
| Protocol control | Count advanced by two before the copy of a mode 1 message: no deadline missed shown | TC-DB-09 (`c16`) |
| Protocol control | The reopened collection always takes the count of the frame round as taken | TC-DB-08 |
| Protocol control | DTC or ATR written without the check that the RT sends the buffer | TC-DB-12 |
| Protocol control | Segment of an acquisition written without the check that the RT sends the buffer | TC-DB-12 |
| Protocol control | Word of a DTD, an ATC or a reset services command read with a double error not flagged | TC-DB-10 |
| Protocol control | Word count of the status word read by the copy of a mode 1 message without the limit to 32 | TC-DB-10 (range error) |
| Protocol control | Word count of the status word of a sequence-locked read without the limit to 32 | TC-DB-10 (range error) |

Faults of the fixes of [#51](https://github.com/open-space-hdl/open1553/issues/51) and
[#52](https://github.com/open-space-hdl/open1553/issues/52), inserted the same way, each failing the test case listed
in `c100`; 12 of 12 detected:

| Block | Fault | Failing test case |
| --- | --- | --- |
| Protocol control | Submit refused while an ATR write is requested | TC-DB-14 |
| Protocol control | Submit refused while a write of the DTC or the ATR is in progress | TC-DB-14 |
| Protocol control | Frame synchronization not counted while the DTC is written | TC-DB-14 |
| Protocol control | ATC not read at a frame round that ends while the DTC is written | TC-DB-14 |
| Protocol control | ATR taken as written while its write is only requested | TC-DB-14 |
| Protocol control | ATR taken as written while it is being written | TC-DB-14 |
| Protocol control | End of the ATR write of a transfer makes it outstanding after a reset of the acquisition protocol | TC-DB-14 |
| Protocol control | Submit acts while DB-1 is inactive | TC-DB-14 |
| Protocol control | Reset command of the host acts while DB-1 is inactive | TC-DB-14 |
| Protocol control | Submit accepted while a transfer is prepared | TC-DB-14 |
| Protocol control | Second count of a mode 1 copy read with a double error not flagged | TC-DB-10 |
| Protocol control | Second count of a mode 1 copy read with a double error taken when its data are unchanged | TC-DB-10 |

Faults of the conditions of the code coverage review of release 0.4.0, inserted the same way, each failing the
test case listed in `c100`; 12 of 13 detected, the thirteenth is in the next table:

| Block | Fault | Failing test case |
| --- | --- | --- |
| Protocol control | DTD already read when the next frame round finds the evaluation of the frame before still running: no deadline missed shown | TC-DB-04 |
| Protocol control | Reset services command in broadcast taken | TC-DB-08 |
| Protocol control | Double error in word 0 of a DTD or an ATC not seen | TC-DB-10 |
| Protocol control | Double error in the second count of a sequence-locked read not flagged | TC-DB-10 |
| Protocol control | Words of a sequence-locked read taken with a double error in the second count | TC-DB-10 |
| Protocol control | Words of a sequence-locked read taken with a changed second count | TC-DB-04 |
| Protocol control | ATC without the reset flag ends a transfer while the reset is outstanding | TC-DB-14 |
| Protocol control | `Stat_DbtFrames` not saturating at 255 | TC-DB-14 |
| Protocol control | Mode 1 record space checked without the header and the `W` words | TC-DB-05 |
| Protocol control | Mode 1 block of QoS '0' with a missed message and `W` words collected not marked incomplete | TC-DB-04 |
| Protocol control | Mode 1 block of odd SIZE with fewer words than `W`: no header after the zero fill | TC-DB-04 |
| Protocol control | Mode 1 block of odd SIZE with fewer words than `W`: filler copy of the zero word | TC-DB-04 |

Three faults cannot fail any test:

| Block | Fault | Why no test fails |
| --- | --- | --- |
| Protocol control | The lost count not saturating at 2^16 - 1 | Needs 65535 refused blocks, about 6.6 s of bus time; the saturation rests on design analysis (section 2) |
| Protocol control | No wait at the decision for the copy of a mode 1 message that the frame round counted | The copy of a counted message comes before every further job of the frame round (architecture section 6.1), so while the collection is open the round ends with every message it counted copied. The wait matters only when a frame round finds the evaluation of the frame before still undecided (TC-DB-09, held frame round); that round takes the DTD as not evaluated, and the decision drops the collection with the message. Without the wait the decision drops it at once: the ports show the same |
| Protocol control | The mode 1 collection reopened at a frame round that ends while a mode 0 evaluation reads the status words of its segments | Such a frame round comes only when the status words of a mode 0 evaluation are still being read at the next frame synchronization, after the deadline of DB-TM-03 (TC-DB-04 holds the port of DB-1 to reach it). From that round to the decision no job reads the collection: no watch round runs from a frame synchronization to the decision of its evaluation (architecture section 5.3), and the reopened collection takes the message count that the frame round has just read as done, so no copy of a mode 1 message starts. The decision then reopens the collection behind the record with the same count, which replaces every field the early reopen set: the ports show the same. They differ only when the reads are held over a second frame synchronization as well: its frame round then finds the collection open and copies the messages of the frame before into free words of the ring (memory requests that the RTL does not make), which the decision drops, and a message superseded during such a copy sets `Stat_DbtLate` and gives the event "overflow" |
