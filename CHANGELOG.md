# Changelog

The notable changes of Open1553. The versions follow semantic versioning: 0.y.z while the core is at TRL 3, a major
version for an incompatible change of ports, generics or the register map, a minor version for a feature and a patch
version for a fix.

## [0.4.0] - 2026-12-08

The data block transfer engine of the RT: with `IncludeDbt_g`, `o1553_dbt` (DB-1) runs the RT side of the data
block transfer service of ECSS-E-ST-50-13C 8.6 in hardware: the distribution of blocks with the DTD and the DTC in
mode 0 and, on one subaddress, in mode 1, into a ring in the buffer memory, and the acquisition of the blocks that
the host submits with the ATR and the ATC, with quality of service, block counts and the reset of the acquisition
protocol (8.7.3h). TRL 3 for the remote terminal, the bus controller, the bus monitor and the data block transfer
engine of the RT: verified by simulation (GHDL and QuestaSim, code coverage). The data block transfer engine of the
BC follows in phase e.

### Added

- `o1553_dbt`: the data block transfer engine of the RT (DB-1), the RT side of the data block transfer service of
  ECSS-E-ST-50-13C 8.6 and the reset of the acquisition protocol of 8.7.3h: evaluation of the DTD at the frame
  synchronization, the blocks of mode 0 and of mode 1 on one subaddress in a ring in the buffer memory, the DTC,
  acquisition of the blocks that the host submits with the ATR and the ATC, quality of service, block counts, resets;
  its timing budget in clock cycles (`tools/dbt_budget.py`). The protocol model of the BC side of the service in `tb/`.
- `o1553_core`: generic `IncludeDbt_g` with `o1553_dbt` in the RT role; a warning at the elaboration for `IncludeBm_g`
  and `IncludeDbt_g` below 20 MHz.
- Register map 0.4 (`ID` 0x15530004): the registers of DB-1 0x00C8 to 0x00F0, the flags `DBT_BLOCK` to `DBT_OVERFLOW`
  of `IRQ_FLAGS` (bits 23 to 27, `IRQ_ENABLE` widened to 28 bits), `CORE_STATUS` bit `DBT_INCLUDED`; a fourth memory
  port of the buffer memory for DB-1, served after the RT, the BC and the BM.
- User guide: the data block transfer engine of the RT (sections 6.19 to 6.22, 8.7), its conformance.

### Changed

- CI: the GHDL regression in six parallel jobs (`tools/ci_shard.py`, a guard that every test is in exactly one of
  them), the synthesis check as its own job, `simulation-ghdl` as the result of all of them; it also runs on every
  push to `develop` and `main`, and a new head of a pull request cancels the run before. The documentation website is
  deployed with GitHub Pages from `main` only, at every push to it.
- `run.py --questa` takes QuestaSim from `VUNIT_MODELSIM_PATH` (the directory of `vsim`) or from `vsim` on the
  `PATH` and stops with a message when neither is given; it has no installation path of a particular host.

### Fixed

- `o1553_rt`: a receive status word read by the data job with a double error could carry a word count above 32, and
  a simulation stopped with a range error at its conversion; the word count is limited to 32 when it is read. No
  effect in hardware. The memory model of the RT testbench flips every bit of a word in a set of double error
  patterns (TC-RT-17) ([#48](https://github.com/open-space-hdl/open1553/issues/48)).

Found in `o1553_dbt` by the code coverage review before this release (no released version contains `o1553_dbt`):

- `o1553_dbt`: the same range error for a receive status word read with a double error by the copy of a mode 1
  message or by the sequence-locked read of the DTD, the ATC or subaddress 1; the word count is limited to 32 when it
  is read
  ([#48](https://github.com/open-space-hdl/open1553/issues/48)).
- `o1553_dbt`: a submit in the idle acquisition state was refused while a write of the DTC or the ATR was in progress
  or the ATR after a granted reset was still to come (DB-AQ-01); a frame synchronization during a write of the DTC was
  not counted (`Stat_DbtFrames`, DB-AQ-06), and the ATC was read one frame late when a frame round ended during such a
  write (DB-AQ-05). The submit is accepted whenever the acquisition is idle, and the frame count and the check of the
  ATC need only the ATR of the request written. DB-AQ-01 states that a submit and `Cmd_DbtAcqReset` have no effect
  while DB-1 is inactive ([#51](https://github.com/open-space-hdl/open1553/issues/51)).
- `o1553_dbt`: a double error in the second message count of the copy of a mode 1 message did not set
  `Stat_DbtDed` (DB-FT-03); the copy now sets it ([#52](https://github.com/open-space-hdl/open1553/issues/52)).
- User guide section 6.22: the row of `DBT_STATUS.DED` follows DB-FT-03 to DB-FT-05 (protocol words, message counts,
  receive status words and control words; a word of a block gives the record flag, a word of the acquisition buffer
  the result flag).

### Verification

- Code coverage of release 0.4.0 (QuestaSim, the full regression of 502 tests): every statement, branch and condition
  of `o1553_dbt` that the ports can reach with an effect is covered by a test, and every remaining miss is justified
  ([coverage](docs/coverage.md)). TC-DB-14 is new; TC-DB-04, TC-DB-05, TC-DB-08, TC-DB-09, TC-DB-10 and TC-DB-12 are
  extended, and a fault of every new check fails its test case (`o1553_dbt` verification report, section 7).

## [0.3.1] - 2026-12-01

### Fixed

- The compile order lists the bus monitor sources (`o1553_bm_pkg`, `o1553_bm_trk`, `o1553_bm_mem`, `o1553_bm`), so a
  tool that analyses `compile_order.txt` builds the core.
- Documentation website: builds with Python-Markdown 3.11.3 (heading anchors hook takes the new optional argument;
  markdown pinned).

## [0.3.0] - 2026-10-29

The bus monitor: `o1553_bm` records the traffic of both buses into a ring in the buffer memory: every message,
reconstructed from the words and their timing with flags for its deviations, each word outside a message and each
line activity without a word, selected by a filter table per RT address, T/R bit and subaddress (MIL-STD-1553B 4.4.4).
With `IncludeBm_g` it runs alone or beside the remote terminal, never beside the bus controller: a start of the BC is
refused while the BM is enabled or active. TRL 3 for the remote terminal, the bus controller and the bus monitor:
verified by simulation (GHDL and QuestaSim, code coverage). The data block transfer engines follow in phase d.

### Added

- `o1553_bm`; generic `IncludeBm_g`; ports `ErrInj_BmBitFlip`, `ErrInj_BmValid`.
- `o1553_codec`: the event of line activity without a word (`Rx_NoWord`, `Rx_NoWordLen`); every other output and its
  timing unchanged.
- Register map 0.3 (`ID` 0x15530003): the BM registers 0x009C to 0x00C4, the flags `BM_RECORD`, `BM_OVERFLOW` and
  `BM_LEVEL` of `IRQ_FLAGS` (bits 20 to 22, `IRQ_ENABLE` widened to 23 bits), `CORE_STATUS` bit `BM_INCLUDED`; a
  third memory port of the buffer memory for the BM, served after the RT and the BC.
- User guide: the bus monitor (sections 6.15 to 6.18, 8.6), its protection scope and conformance.

### Changed

- The start condition of the BC includes `BM_CONTROL.EN` and the activity of the BM (`o1553_core_role`).

## [0.2.0] - 2026-10-28

The bus controller: `o1553_bc` with communication frames with and without time synchronization (ECSS-E-ST-50-13C
8.3), the time synchronization and time messages, message lists with timed, conditional and on-demand slots, every
message format of MIL-STD-1553B including broadcast and RT to RT transfers, the response checks, the end-of-frame latch
of the transmit data and the profile check (ECSS, MIL, open behind `AllowOpenProfile_g`). The core runs as remote
terminal or, with `IncludeBc_g`, as bus controller, one role at a time, the role held with its complement
(`ErrInj_RoleFlip`). TRL 3 for the remote terminal and the bus controller: verified by simulation (GHDL and QuestaSim,
code coverage). The bus monitor follows in phase c.

### Added

- `o1553_bc` and its ports `Bc_TimeTick`, `Bc_FrameSync`, `Bc_FrameNum`, `ErrInj_RoleFlip`; generics `IncludeBc_g`,
  `AllowOpenProfile_g`.
- Register map 0.2 (`ID` 0x15530002): the BC registers 0x0064 to 0x0098, the BC interrupt flags, `CORE_STATUS`
  bits `BC_INCLUDED` and `OPEN_PROFILE`; a second memory port of the buffer memory for the BC.
- User guide: the bus controller (sections 6.10 to 6.14, 8.5), its protection scope and conformance.

### Changed

- Verification: the test end compares the alert counters of every level itself and ends the simulation with a
  failure, whatever the stop limits of the test.
- Open Logic 4.7.0-ft.11. Its changes (`olo_base_crc`, the constraint script of `olo_base_ram_sdp`) concern no
  entity of the core.

## [0.1.0] - 2026-10-23

First release: the remote terminal of a MIL-STD-1553B terminal per ECSS-E-ST-50-13C on a dual-redundant bus, with
the bus interface `o1553_codec` (Manchester II codec and word layer of both buses), the remote terminal `o1553_rt`
(mode codes, response timing, buffer memory), the host interface `o1553_host` (AXI4-Lite register port and buffer
memory window, SECDED ECC with error injection; C header `sw/o1553_regs.h`) and the core top level `o1553_core`.
TRL 3 for the remote terminal: verified by simulation (GHDL and QuestaSim, code coverage). The bus controller and the
bus monitor follow in phases b and c.
