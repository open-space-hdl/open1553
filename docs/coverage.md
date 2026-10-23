# Open1553: Code Coverage

## 1. Method

The code coverage of the Open1553 sources is measured with QuestaSim (Questa Pro Microchip Edition 2024.3) over the
complete regression of `run.py`, the same test set that GHDL runs, at a time resolution of 1 fs:

```shell
python run.py --questa --coverage -p 1
```

The sources of `hdl/<module>/src` are compiled with `+cover=sbcef`: statements, branches, conditions, expressions
(focused expression coverage) and state machines. Open Logic, UVVM and the testbenches are not instrumented; Open Logic
is verified by its own regression. `run.py` merges the coverage of all tests into `coverage/coverage.ucdb` and writes
the reports `coverage/coverage_report.txt` (details per instance) and `coverage/coverage_byfile.txt`; a design unit
is covered when any of its instances in any test covers it.

Closure rules:

- Statements, branches, state machine states and transitions: every item is covered by a test or listed with its
  justification in section 4.
- Conditions and expressions: reported, not a closure criterion. Focused expression coverage requires every input
  term to change the result while the other terms do not mask it; many combinations cannot occur by construction.
  Every miss was reviewed for untested behaviour (section 3); the remaining ones are listed with their reason in
  section 4.
- `-- coverage off` / `-- coverage on` enclose the `when others` branch of the five case statements on a state
  register (`o1553_codec_decoder` two, `o1553_codec_encoder`, `o1553_rt_mem`, `o1553_rt_seq`), whose enumerated type
  lists every state: the branch recovers from an illegal state, which needs an upset of the state register and cannot
  be reached through the ports.
- QuestaSim recognises the state machines of `o1553_codec_encoder` and `o1553_codec_decoder` (`r.State`). The state
  registers of `o1553_rt_seq` and `o1553_rt_mem` are not extracted as state machines; their states and transitions are
  covered through the statements and branches: every `when` branch and every assignment of a next state is covered.

## 2. Result

Run on commit 0358bc8, whose sources, testbenches and `run.py` are those of release 0.1.0, with Open Logic
4.7.0-ft.10 and UVVM 4f1e13bf: 201 of 201 tests passed, 0 skipped, with code coverage (1 h 7 min) and in the optimised
run without it (1 h 7 min).

| File | Statements | Branches | FSM states | FSM transitions | Conditions | Expressions |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `o1553_codec.vhd` | 16 / 16 | 5 / 5 |  |  |  |  |
| `o1553_codec_bus_selector.vhd` | 23 / 23 | 12 / 12 |  |  | 2 / 2 | 3 / 3 |
| `o1553_codec_decoder.vhd` | **186 / 187** | **102 / 104** | 4 / 4 | **8 / 12** | **22 / 25** | 4 / 4 |
| `o1553_codec_encoder.vhd` | 88 / 88 | 36 / 36 | 2 / 2 | 2 / 2 | 5 / 5 | **1 / 2** |
| `o1553_codec_fail_safe.vhd` | 26 / 26 | 12 / 12 |  |  |  |  |
| `o1553_codec_monitor.vhd` | 23 / 23 | 16 / 16 |  |  | 7 / 7 |  |
| `o1553_codec_pkg.vhd` | 13 / 13 |  |  |  |  | 2 / 2 |
| `o1553_core.vhd` | 5 / 5 |  |  |  |  |  |
| `o1553_host.vhd` | 12 / 12 | 7 / 7 |  |  |  | 12 / 12 |
| `o1553_host_mem.vhd` | 81 / 81 | 25 / 25 |  |  | 2 / 2 | 24 / 24 |
| `o1553_host_pkg.vhd` | 11 / 11 | 11 / 11 |  |  | 6 / 6 |  |
| `o1553_host_regs.vhd` | 153 / 153 | 55 / 55 |  |  | 4 / 4 |  |
| `o1553_rt.vhd` | 9 / 9 |  |  |  |  | 2 / 2 |
| `o1553_rt_addr.vhd` | 26 / 26 | 13 / 13 |  |  | 2 / 2 | 2 / 2 |
| `o1553_rt_mem.vhd` | 183 / 183 | 91 / 91 |  |  | **50 / 53** | **7 / 8** |
| `o1553_rt_mode.vhd` | 42 / 42 | 32 / 32 |  |  | 2 / 2 | 2 / 2 |
| `o1553_rt_pkg.vhd` | 18 / 18 | 14 / 14 |  |  |  |  |
| `o1553_rt_seq.vhd` | 409 / 409 | 208 / 208 |  |  | **148 / 155** | 17 / 17 |
| `o1553_rt_status.vhd` | 42 / 42 | 20 / 20 |  |  |  | 2 / 2 |
| `o1553_rt_svc.vhd` | 9 / 9 | 9 / 9 |  |  |  |  |
| Total | 1375 / 1376 (99.9 %) | 668 / 670 (99.7 %) | 6 / 6 (100.0 %) | 10 / 14 (71.4 %) | 250 / 263 (95.1 %) | 78 / 80 (97.5 %) |

Every item that the ports can reach is covered. The items not covered are listed in section 4 with the reason
why no input sequence reaches them. The host interface (`o1553_host*`), the bus selector, the fail-safe timer, the
monitor and the address, mode, status and service blocks of the RT are covered completely.

## 3. Gaps found and closed

A QuestaSim run with code coverage before the release showed reachable behaviour that no test exercised. The tests
below close these gaps. One of them found a defect: the result of a data job of a superseded message could be taken
for the new message; the RTL was corrected (`o1553_rt` verification report, section 2). Another one found that the
record bit "status word sent" of a message ended during a transmission on a shut-down bus was '1'; `Tx_Suppressed` of
the codec is a level (CD-IF-03), and the RT samples it when the message ends.

| Gap | Test |
| --- | --- |
| Both receiver outputs of a bus at '1' | TC-CD-20 (new) |
| A sync followed by an idle line; a crossing of class Q2 after the boundary crossing behind the parity bit, before the check time; a parity error ended by the next sync before the check time | TC-CD-10 (extended) |
| `Tx_Suppressed` during a transmission and outside it | TC-CD-15 (extended: checked at every clock edge) |
| A word of another source while the monitor waits for the own word | TC-CD-18 (extended) |
| Address check requested during the settling time after a reset | TC-RT-02 (extended: each cycle of the settling time) |
| Mode code 8 illegal and with a double error in its table entry, addressed and broadcast | TC-RT-07 (extended) |
| RT to RT: a transmit command with subaddress 0; a data word, an invalid word and a valid command to the RT in place of the status word of the other terminal; the time-out decided by the sum at the event of the first data word (57.5 us) | TC-RT-09 (extended) |
| A new command on the other bus while a read of the message before is in flight: its lookup, the fetch of a transmit data word, the receive data job (also with a double error in the read in flight), the publication (with and without a double error in the count); record bit 6 on a shut-down bus | TC-RT-11 (extended: cycle sweeps in all three memory latencies) |
| Mode codes 20 and 21 with T/R = '1' | TC-RT-12 (extended) |
| Health reset command by broadcast, with and without the health service | TC-RT-15 (extended) |
| A failed publication with `Cfg_LogErrors` = '0' | TC-RT-16 (extended) |
| A mode code with a double error in its table entry; transmit of subaddresses 29 and 30 after a double error in the receive status word | TC-RT-17 (extended) |
| `Cfg_RtEn` = '0' in each cycle of the lookup and of the data job | TC-RT-18 (extended: all three memory latencies) |
| A receive command without data words, followed by a command after a gap or by an idle bus; a valid command contiguous in place of a data word on bus B | TC-RT-21 (extended) |
| The double error of a data job of a superseded message reported by the EDAC monitor of the core | TC-CORE-10 (extended: sweep in all six configurations) |

## 4. Remaining misses

Each item below cannot be reached through the ports; the reason follows from the RTL. Line numbers are those of
release 0.1.0.

### 4.1 State machines

`o1553_codec_decoder` (`r.State`), transitions `Hunt_s -> Bits_s` and `Check_s -> Bits_s` (line 308), `Hunt_s ->
Check_s` and `SyncEnd_s -> Check_s` (line 358): the assignments of lines 308 and 358 are in the branches `SyncEnd_s` and
`Bits_s` of the case statement on the next state `v.State` (line 298). At that statement `v.State` equals `r.State`,
except after the check timer has set `Hunt_s` from `Check_s` (line 292), so line 308 runs only in `SyncEnd_s` and line
358 only in `Bits_s`; QuestaSim derives the four transitions without that relation. All transitions that the design
can take are covered.

### 4.2 Statements and branches

| Location | Item | Reason |
| --- | --- | --- |
| `o1553_codec_decoder.vhd` line 246 | Crossing with `PrevValid` = '0' (all false) | A crossing needs `LastPol` /= zero (line 224). `LastPol` leaves zero only at line 220, which sets `PrevValid` = '1', and returns to zero only at line 237 together with `PrevValid` = '0' (also the reset): `LastPol` /= zero implies `PrevValid` = '1'. |
| `o1553_codec_decoder.vhd` lines 446, 447 | Gap of a new word saturated (`GapS_v` < 0 or `GapS_v` / 2 >= `GapMax_c`) | `GapNow_v` < `GapMax_c` is the number of cycles since the reference crossing of the last valid word, rounded down from half cycles: 2 `GapNow_v` >= 2 `T_v` - `RefX` - 1. The current crossing `XTime_v` is later than `RefX` and earlier than 2 `T_v`, so 0 <= `GapS_v` < 2 `GapNow_v`. |

### 4.3 Conditions and expressions

The row names are those of the QuestaSim report (`<term>_0`, `<term>_1`: the term decides the result with the value 0
or 1).

| Location | Rows not hit | Reason |
| --- | --- | --- |
| `o1553_codec_decoder.vhd` line 234 | `(r.LastPol /= LineZero_c)_0` | `IdleDone` is cleared only when a zero level is accepted (line 217), which follows a polarity and so `LastPol` /= zero; `LastPol` returns to zero only together with `IdleDone` = '1' (line 236). `LastPol` = zero implies `IdleDone` = '1'. |
| `o1553_codec_decoder.vhd` line 446 | `(GapS_v < 0)_1`, `((GapS_v / 2) >= GapMax_c)_1` | The condition of the saturated gap is never true (section 4.2). |
| `o1553_codec_encoder.vhd` line 227 | `r.Suppressed_1` | `r.Suppressed` is set at the end of a cycle in `Send_s` with `Enc_TxOff` = '1' (lines 132, 133) and cleared only by the start of a transmission (line 126) or the reset (line 253). `Enc_TxOff` comes only from the bus selector: '1' while `Enc_Active` (`r.State` = `Send_s`, line 220) and the transmitter of the bus is disabled or `Cut` = '1' (`o1553_codec_bus_selector.vhd` lines 97 to 105). `Cut` becomes '1' one cycle after the first such cycle and holds while `Enc_Active` (line 81); the bus `Sel` (line 66) follows `r.TxBus`, which is fixed during the transmission (line 123). Within `Send_s`, `r.Suppressed` = '1' therefore implies `Cut` = '1' and so `Enc_TxOff` = '1'. |
| `o1553_rt_mem.vhd` line 216 | `r.LkDed_1` | The table entry is the first of the two reads of a lookup, and `LkDed` is cleared when the lookup starts (line 275); responses of a superseded lookup are `TagStale`. At its response `LkDed` is '0'. |
| `o1553_rt_mem.vhd` line 305 | `(Lk_Start = '0')_0` | `Free_v` contains `Lk_Start` = '0' (line 201): while `Free_v` is true, `Lk_Start` is '0'. |
| `o1553_rt_mem.vhd` lines 364, 398 | `Issued_v_1` | A data job starts only after the result of the lookup of its message (both reads returned); a new lookup ends the data job (line 456). No lookup read is issued while a data job runs. |
| `o1553_rt_seq.vhd` line 280 | all rows | QuestaSim cannot map the condition rows of the procedure `endMessage`, which it inlines ("tryToMapElements: unable to match inlined subprogram condition rows", at elaboration); the statements and branches of the procedure are covered. |
| `o1553_rt_seq.vhd` line 313 | `r.DecDone_0` | `endMessage` without an error is called only at the presentation (lines 687, 691) and at the end of the transmission (line 778), both after the result of the lookup. |
| `o1553_rt_seq.vhd` line 424 | `(r.State /= Reset_s)_0` | `Reset_s` is entered after the result of the lookup of mode code 8, and no lookup starts in `Reset_s` (line 799). |
| `o1553_rt_seq.vhd` line 443 | `(r.Bcst = '0')_0` | A broadcast transmit command to a subaddress is a fixed illegal combination (line 431). |
| `o1553_rt_seq.vhd` line 641 | `r.DecDone_0` | `Respond_s` is entered from `Lookup_s` with the result (line 495), or from `RxData_s` (line 631), which is entered only after it. |

## 5. Reproduction

```shell
python run.py --questa --coverage -p 1
vcover report -du=* -details -zeros -code sbf coverage/coverage.ucdb
vcover report -srcfile=* -details -zeros coverage/coverage.ucdb
```

The second command lists the statements, branches and state machine items that are not covered, per design unit; the
third lists all metrics per file, merged over the instances.
