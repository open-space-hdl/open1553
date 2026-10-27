# Changelog

The notable changes of Open1553. The versions follow semantic versioning: 0.y.z while the core is at TRL 3, a major
version for an incompatible change of ports, generics or the register map, a minor version for a feature and a patch
version for a fix.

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
