# o1553_bm: Verification Report

## 1. Test results

Run with GHDL 6.0.0 (mcode), VUnit 5.0.0.dev7 and UVVM 2026.03.20 on commit b59ce8f: `python run.py -p 1 --xunit-xml
results.xml "*o1553_bm_tb*"`, the 48 tests of `o1553_bm_tb` below, 48 passed, 0 skipped. `python run.py --compile`
and `python lint/synth_check.py` (59 configurations, 0 failed) ran on the same commit. The faults of section 7 ran on
the same commit.

| Testbench | Tests | Passed |
| --- | --- | --- |
| `o1553_bm_tb` | 48 (17 test cases in `c100`; TC-BM-01, TC-BM-02, TC-BM-03 and TC-BM-10 also in `c16`, `c16_s4`, `c400`, `c100_l1`, `c100_l8` and `c16_l8`; TC-BM-11 also in `c100_l1`, `c100_l8` and `c16_l8`; TC-BM-15 also in `c100_l1`, `c100_l8`, `c16` and `c16_l8`) | 48 |

The QuestaSim regression, with code coverage and in the optimised run without it, runs with the release batch of
phase c (section 6).

## 2. Summary

All test cases pass; every requirement of the specification is covered by a test case
([compliance matrix](../../../docs/compliance.md)). In every test the memory model checks each write of the BM against
the ring and each read against the filter table (BM-RG-04), and holds requests back at random. The words on the bus
come from the bus model of the shared bench, and the expected records from the words it sent and the record formats of
the architecture. VSG reports no errors and no warnings. The BM synthesises with `ghdl --synth` without latches in the
configurations of section 5.

Findings of the verification and their resolution:

| Finding | Resolution |
| --- | --- |
| A data word where a status word is expected, not contiguous, ended the message with the flag "gap" (TC-BM-04) | BM-MR-08: a word of the wrong sync type gives "sync"; "gap" only where a contiguous data word is expected |
| The record writer took a word of the message buffer in the delta cycle in which its own registers had changed at the clock edge but the output of the buffer had not yet: the count of reads in flight went below 0, a range error of the simulator in every test | A word of the buffer and a response to a filter read are taken only while one is expected |
| A data word of the BC after a gap longer than the wait for a contiguous word was expected to give "gap" (TC-BM-07, bench) | The wait ends first: "word count low" only, and the word is a word outside the message (verification plan updated) |
| A status word without its command was planned as a word outside a message (TC-BM-09, plan) | It begins a message as any valid word with command sync (BM-MR-01); the plan states it |
| The bound of the lost records counted records that complete while all slots wait (BM-RG-05) | A record is lost when it begins while all four slots of its bus are held, or an activity comes while the one before it waits; the specification states it |

## 3. Timing checks

The timing requirements are checked at the ports in clock cycles, in every configuration of the test case:

| Quantity | Check | Test case |
| --- | --- | --- |
| Response window: status word 2 cycles before and after `Cfg_BmTimeout` (in quarter cycles at 18 us, in cycles at 14 and 30 us), for status word 1 and status word 2 | taken before, "no response" after, one change between (BM-MR-04) | TC-BM-03 |
| End of a message without a response | first write of its record after `Cfg_BmTimeout` + 36`H` + `rxLatency` + 2 cycles from the word event of the command, within 60 cycles of it | TC-BM-03 |
| Time-out below 14 us | taken as 14 us: a status word at 13 us is taken (BM-CF-03) | TC-BM-01 |
| Response time of each status word | the recorded value within 2 cycles of the time from the reference crossing of the word before to the mid-sync crossing of the status word sent, 4 to 12 us and around the window | TC-BM-02, TC-BM-03 |
| Gap of a word outside a message | within 2 cycles of the time from the reference crossing of the valid word before | TC-BM-04, TC-BM-07, TC-BM-09 |
| Time tag | within 3 cycles of the time base at `rxLatency` after the reference crossing of command word 1 or of the word | every test case with records |
| Duration of line activity without a word | within 1 cycle of the level at the ports plus the latencies of `Rx_Active`; all ones beyond 2^16 - 1 cycles | TC-BM-10 |
| Throughput: per bus and word time a message or word record and an activity record on both buses, every request waiting one cycle and none served in 20 cycles of every word time | no record lost (BM-RG-05) | TC-BM-15 |

## 4. Functional coverage

Every bin of the coverpoints of the verification plan (section 5) is reached, and each bin is checked on its own:

| Coverpoint | Reached by |
| --- | --- |
| `FORMAT` | BC to RT, RT to BC, RT to RT, mode commands without data word, with a received and with a transmitted data word, and the broadcast forms of BC to RT, RT to RT and the mode commands, on bus A and on bus B (TC-BM-02) |
| `WORD_COUNT` | 1, 2, 31 and 32 data words (TC-BM-02); one too few of the BC and of the RT, one and two too many, 34 for 32 (TC-BM-05) |
| `RESPONSE_TIME` | 4, 5, 6, 8, 9, 12 us (TC-BM-02, TC-BM-03); around the window of 14, 18 and 30 us; beyond it; none (TC-BM-03) |
| `FLAG` | Broadcast and RT to RT (TC-BM-02), no response 1 and 2 (TC-BM-03), status address 1 and 2 (TC-BM-04), word count low and high (TC-BM-05), invalid word (TC-BM-06), sync (TC-BM-04, TC-BM-05, TC-BM-07), gap (TC-BM-07), superseded (TC-BM-08), own (TC-BM-13), filter error (TC-BM-11), buffer error (TC-BM-14) |
| `ERROR_CLASS` x `POSITION` | Sync, Manchester, bit count and parity errors in command word 2, a data word of the BC, status word 1, a data word of the RT, status word 2 and after the last word (TC-BM-06) |
| `RECORD_TYPE` | Message (TC-BM-02), word (TC-BM-09), activity (TC-BM-10) |
| `RING` | Plain, across the ring end and across memory word 8191, full, level reached, rings of 64 and 8192 words (TC-BM-12, TC-BM-01) |
| `SUPERSEDED_STATE` | A command on the other bus in the response window, among the data words of the BC, before the status word of the transmitting RT of an RT to RT transfer, among the data words of the RT, before status word 2, and with the RT stopping, in both directions (TC-BM-08) |

## 5. Generic ranges

| Generic | Declared range | Simulated | Synthesised |
| --- | --- | --- | --- |
| `ClkFreq_g` | 16 MHz to 400 MHz, integer multiples of 2 MHz | 16, 100, 400 MHz | 16, 100, 400 MHz; 125 MHz stops with the message of CD-CF-01 |
| `SyncStages_g` | 2 to 4 | 2, 4 | 2, 3, 4 |
| `MemLatency_g` | 1 to 8 | 1, 3, 8 | 1, 3, 8 |

## 6. Code coverage

Statement, branch and state machine coverage is collected with QuestaSim in the regression of the release of phase c
and reported in [docs/coverage.md](../../../docs/coverage.md), with a justification for every remaining miss. The
recovery branches of the state machines are marked as excluded (`coverage off`), since they cannot be reached through
the ports.

## 7. Checks of the testbench

TC-BM-17 provokes each check of the bench once: the memory model flags the word of a record outside its ring and the
two filter reads outside its filter table, the record checker flags a changed data word, a record that never comes and
a record that comes where none is expected; each as an expected alert.

Each of the following faults, inserted one at a time into the RTL of the BM (the file restored after the run), fails
the test cases listed in `c100`; the RTL of the repository passes all of them.

| Block | Fault | Failing test case |
| --- | --- | --- |
FAULT_ROWS
