# o1553_core: Verification Report

## 1. Test results

Run with GHDL 6.0.0 (mcode), VUnit 5.0.0.dev7 and UVVM 2026.03.20 on commit 0380f24, whose sources and
testbenches are those of release 0.1.0 (0358bc8): `python run.py -p 2 --xunit-xml results.xml`, 201 tests of the
repository, 201 passed, 0 skipped; the tests of `o1553_core_tb` below.

The QuestaSim regression of release 0.1.0 (0358bc8) passes with code coverage and in the optimised run without it,
201 of 201 tests each, 0 skipped; section 6 gives the code coverage.

| Testbench | Tests | Passed |
| --- | --- | --- |
| `o1553_core_tb` | 38 (13 test cases in `c100`; 5 of them also in `c16`, `c400`, `s4`, `l2` and `l7`) | 38 |

## 2. Summary

All test cases pass; every one of the 19 requirements of the specification is covered by a test case
([compliance matrix](../../../docs/compliance.md)). The tests cross every seam between `o1553_codec`, `o1553_rt` and
`o1553_host` (verification plan, section 5) at the ports of the core: the bus model on both buses with the echo of the
transceivers, the AXI4-Lite VVC on the host port, the straps, the error injection and the indications. VSG reports no
errors and no warnings. The core synthesises with `ghdl --synth` without latches in the configurations of section 5.

Findings of the verification and their resolution:

| Finding | Resolution |
| --- | --- |
| Nine faults of the connections passed every test of the first round (section 7): the line activity of the buses swapped, the contiguity of the words, the abort of a transmission, the suppressed status word, the time tag of the records, two status conditions swapped, the frame and the health service swapped, the records of errors always enabled, the buffer and pending bits of `TX_IN_USE` swapped | TC-CORE-02: word count too high, data words not contiguous (gap 0.6 us), the time tag of the records, broadcast mode commands; TC-CORE-05: each status condition alone, `LOG_ERRORS`; TC-CORE-06: `TX_IN_USE` of buffer 1, the record of a message on a shut-down bus; TC-CORE-11: the frame and the health service alone; TC-CORE-12: a transmission aborted by a command on the other bus; TC-CORE-04: illegal commands at `rtRespMin` under host traffic |
| A double error in a receive status word or a message count stays: the RT reads these words before it writes them and stops at the double error, so every later message to the subaddress ends with error code 10 or 14 and sets the terminal flag, and the host was not to write them (D9) | The host repairs the descriptor while the subaddress is illegal and no message uses it, with the publication bound of the RT (CORE-FT-04, user guide section 7); TC-CORE-10 checks the persistence, that an illegal command reads no word of the descriptor, and the publication with the message count 1 after the repair |
| A double error read by the data job of a message that a new command supersedes reached the new receive message in one clock cycle (found in `o1553_rt`, TC-RT-11) | The RT ignores that result (`o1553_rt` architecture, section 6.2); the double error is still reported: TC-CORE-10 sweeps the new command over the data job and checks that whenever `ECC_PROTOCOL` counts the double error, `ECC_DED`, BIT word bit 4 and the terminal flag of the next status word are set, and that the new message is published without the message error (CORE-FT-02) |
| The order of reads and writes at the host port: `olo_axi_lite_slave` serves a waiting read before a waiting write, so a master that issues reads continuously can delay its writes (TC-CORE-04 with the AXI4-Lite VVC, which runs its read and write channels independently) | A property of the host port, stated in the notes for the user guide (`o1553_host` architecture, section 9); a processor that issues its accesses in program order is not affected |

Defects of the testbench found while bringing it up, all corrected before the runs of this report: data words of a
receive command not initialised in TC-CORE-01 (the RT treated the invalid words correctly as a message error), the
subaddress field of `TX_IN_USE` expected 0 when no buffer is in use (it keeps the last subaddress; only `IN_USE`
matters), the terminal flag after a double error of a host read not expected (the core sets it, CORE-FT-02).

## 3. Measured at the ports

| Quantity | Requirement | Measured |
| --- | --- | --- |
| Receive sequence of D9 against back-to-back messages (TC-CORE-08) | every completed read one valid message (CORE-BO-01) | 324 to 436 completed reads per configuration, 40 to 41 of them repeated after a publication; every completed read one valid message, complete, word by word |
| Transmit sequence of D9 against back-to-back transmit commands (TC-CORE-09) | every transmitted message one version (CORE-BO-02) | 161 to 198 versions per configuration, 731 to 904 waits for `TX_IN_USE` (with `PENDING` in `c16`, `l7`, `s4`); every transmitted message one version, versions in order |
| Host reads beside the messages at `rtRespMin` (TC-CORE-04) | within 64 cycles (HI-HP-04) | `MemLatency` + 3 cycles: 5 (`l2`), 6 (`c100`, `c16`, `c400`, `s4`), 10 (`l7`) |
| Response time at the ports (TC-CORE-04, all configurations) | `RESP_TIME`, bounded to `rtRespMin` to 24`H`, within one cycle (CORE-RT-02) | within one cycle for every value, receive, transmit and mode commands, also at `rtRespMin` with host traffic |

The request pattern of the RT on its memory port is a measured property of the RT verification report (longest run 10
requests, at most 11 in any 64 cycles); the host interface takes the memory for one cycle per host access, so the RT
waits at most one cycle whatever the pattern.

## 4. Functional coverage

| Coverpoint | Reached by |
| --- | --- |
| `FORMAT` | Receive, transmit and mode messages with and without data word on both buses (TC-CORE-02, TC-CORE-04), RT to RT receiving and transmitting on both buses (TC-CORE-03), broadcast receive and broadcast mode commands on both buses (TC-CORE-02) |
| `HOST_RACE` | Receive reads repeated after a publication, transmit switches that waited for `TX_IN_USE` with `PENDING` and with `BUF` (TC-CORE-08, TC-CORE-09; `PENDING` in `c16`, `s4` and `l7`) |
| `DED_REGION` | Receive control word, transmit control word, table entry, receive status word, message count, transmit data word, event record word, receive data word (TC-CORE-10, all configurations) |
| `RESPONSE_TIME` | Below the minimum, `rtRespMin`, 6.0 us, 12.0 us, above the maximum (TC-CORE-04, all configurations) |

## 5. Generic ranges

| Generic | Declared range | Simulated | Synthesised |
| --- | --- | --- | --- |
| `ClkFreq_g` | 16 MHz to 400 MHz, integer multiples of 2 MHz | 16, 100, 400 MHz | 16, 100, 400 MHz; 125 MHz stops with the message of CD-CF-01 |
| `SyncStages_g` | 2 to 4 | 2, 4 | 2, 4 |
| `RamRdLatency_g` | 1 to 4 | 1, 4 | 1, 4 |
| `EccPipeline_g` | 0 to 2 | 0, 1, 2 | 0, 1, 2 |
| `ScrubPeriod_g` | 0.0 or at least 1 ms | 0.0 (1 ms in `o1553_host_tb`) | 0.0, 1 ms; 999 us stops with the message of HI-CF-03 |

## 6. Code coverage

Statement, branch and state machine coverage of release 0.1.0 is collected with QuestaSim and reported in
[docs/coverage.md](../../../docs/coverage.md), with a justification for every remaining miss.

## 7. Checks of the testbench

Each of the following faults of the connections of the top level, inserted one at a time (the file restored after the
run), fails the test cases listed; the RTL of the repository passes all of them. The table lists the failing test
cases among those run for the fault; test cases without a configuration ran in `c100`.

In the first round 31 of 45 faults failed a test case. After the extensions of the testbench (section 2), the run
over all 46 faults (with the memory latency two cycles too short added) gives 41 of 46; the 5 others are listed after
the table with the reason.

| Block | Fault | Failing test case |
| --- | --- | --- |
| Bus A and bus B | Receivers of bus A and bus B swapped | TC-CORE-02 |
| Bus A and bus B | Transmitters of bus A and bus B swapped | TC-CORE-02 |
| Bus A and bus B | Receiver enables of bus A and bus B swapped | TC-CORE-05, TC-CORE-12 |
| Bus A and bus B | Bus enables of CONTROL swapped | TC-CORE-05, TC-CORE-12 |
| Bus A and bus B | Transmitter enables of BUS_STATUS swapped | TC-CORE-06, TC-CORE-12 |
| Bus A and bus B | Shutdown state of BUS_STATUS swapped | TC-CORE-06 |
| Bus A and bus B | Line activity of bus A and bus B swapped at the RT | TC-CORE-02 |
| Memory latency | MemLatency_g of the RT 2 cycles too long | TC-CORE-04 (c16, l7) |
| Memory latency | MemLatency_g of the RT two cycles too short | TC-CORE-04 (c16, l7) |
| Codec and RT | Own words not marked (echo taken as received words) | TC-CORE-02 |
| Codec and RT | Bus of the transmission inverted | TC-CORE-02 |
| Codec and RT | Abort of a transmission not passed | TC-CORE-12 |
| Codec and RT | Suppressed transmission not reported | TC-CORE-06 |
| Codec and RT | Shutdown set and clear swapped | TC-CORE-06 |
| Codec and RT | Loopback errors not passed to the RT | TC-CORE-05 |
| Codec and RT | Contiguity of the words not passed (always contiguous) | TC-CORE-02 |
| Codec and RT | Word errors of bus B not passed | TC-CORE-08 |
| Host interface and RT | Memory initialisation not awaited by the RT | TC-CORE-01 |
| Host interface and RT | Record index fixed at 0 | TC-CORE-02 |
| Host interface and RT | Interrupt request of the records not passed | TC-CORE-02 |
| Host interface and RT | Time tag of the records 0 | TC-CORE-02 |
| Host interface and RT | Double error events of the host not passed to the RT | TC-CORE-10 |
| Host interface and RT | Response time of the RT fixed at 6.0 us at 100 MHz | TC-CORE-04 |
| Host interface and RT | Service request and subsystem flag swapped | TC-CORE-05 |
| Host interface and RT | Frame service and health service enables swapped | TC-CORE-11 |
| Host interface and RT | Time service and wrap-around enables swapped | TC-CORE-11 |
| Host interface and RT | Records of errors always enabled | TC-CORE-05 |
| Host interface and RT | BIT clear not passed | TC-CORE-10 |
| Host interface and RT | Health set not passed | TC-CORE-11 |
| Host interface and RT | Address check not passed | TC-CORE-07 |
| Host interface and RT | Vector word 0 | TC-CORE-02 |
| Host interface and RT | Host BIT bits 0 | TC-CORE-05 |
| Host interface and RT | Status word and last command word swapped in the status registers | TC-CORE-06 |
| Host interface and RT | Buffer and pending of TX_IN_USE swapped | TC-CORE-06 |
| Host interface and RT | Frame number 0 in RT_FRAME | TC-CORE-06 |
| Host interface and RT | Frame synchronisation not passed to the host | TC-CORE-06 |
| Host interface and RT | Address errors swapped in RT_ADDRESS | TC-CORE-07 |
| Host interface and RT | BIT word 0 in the status registers | TC-CORE-07, TC-CORE-10 |
| Host interface and RT | Loopback monitor always enabled | TC-CORE-05 |
| Host interface and RT | Error injection not connected | TC-CORE-10 |
| Host interface and RT | Indication of mode code 1 not at the port | TC-CORE-06 |

These faults pass every test, since no behaviour at the ports of the core depends on them:

| Block | Fault | Why it cannot show at the ports |
| --- | --- | --- |
| Bus A and bus B | Fail-safe state of the RT swapped | The fail-safe state is never reached in the core: the longest transmission of the RT (33 words, 660 us) is shorter than the fail-safe time of the codec (700 us); the codec testbench verifies the fail-safe timer, the RT testbench its reaction |
| Memory latency | `MemLatency_g` of the RT one cycle too short | `rtRespMin` becomes one cycle shorter (67 instead of 68 cycles at 16 MHz), within the one cycle of RT-TM-01, and `rtDecision` still covers the one wait cycle behind a host access that the host interface allows; two cycles too short fails TC-CORE-04 |
| Codec and RT | Result of the transmission always complete | A transmission through the codec cannot end with an underrun: the RT reads every data word a word time ahead, and a double error in a data word ends the transmission by the RT itself (TC-CORE-10); the RT testbench verifies the reaction to the result |
| Reset | Codec or RT reset from the reset input without the synchroniser | In a simulation without metastability the modules only leave the reset a few cycles earlier, before the memory is initialised; the synchronised reset of all modules is a structural rule (CORE-ST-01, HI-TB-01), checked by review |

The checks of CORE-FT-04 in TC-CORE-10 rest on the RT: an illegal command neither reads nor writes the status word and
the message count of its subaddress. Two faults of `o1553_rt_seq`, inserted one at a time, fail TC-CORE-10 in `c100`:
an illegal command that starts the receive data job (it reads the receive status word with the double error) and an
illegal command that publishes its message (it reads the message count with the double error).
