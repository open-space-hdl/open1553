# Changelog

The notable changes of Open1553. The versions follow semantic versioning: 0.y.z while the core is at TRL 3, a major
version for an incompatible change of ports, generics or the register map, a minor version for a feature and a patch
version for a fix.

## [Unreleased]

### Changed

- Verification: the test end compares the alert counters of every level itself and ends the simulation with a
  failure, whatever the stop limits of the test.
- Open Logic 4.7.0-ft.11. Its changes (`olo_base_crc`, the constraint script of `olo_base_ram_sdp`) concern no
  entity of the core.
- Bus controller, MIL profile: a mode command with the RT to RT bit is refused (result code 11), as in the ECSS
  profile; the open profile sends it as the mode command.

### Fixed

- Bus controller: an on-demand descriptor named by two consecutive slots of a frame was sent twice for one request;
  the second slot now decides with the done count that the first wrote (BC-SL-04).
- Bus controller: a tick in a cycle in which the latch walk in progress had a latch word to write corrupted the
  counters of the new walk, and a read issued in that cycle escaped the dropping of the old walk's reads; the new
  walk now starts one cycle later, as from an idle walk (BC-LA-01, BC-TK-02).
- Bus controller: a frame whose start came while the BC was fetching a slot of the list before, with that fetch
  ending in the cycle of the frame start, lost its whole list without an indication: the first fetch of the frame was
  dropped and the sequencer waited for it until the next frame start (BC-FR-08, BC-SL-01).

## [0.1.0] - 2026-10-23

First release: the remote terminal of a MIL-STD-1553B terminal per ECSS-E-ST-50-13C on a dual-redundant bus, with
the bus interface `o1553_codec` (Manchester II codec and word layer of both buses), the remote terminal `o1553_rt`
(mode codes, response timing, buffer memory), the host interface `o1553_host` (AXI4-Lite register port and buffer
memory window, SECDED ECC with error injection; C header `sw/o1553_regs.h`) and the core top level `o1553_core`.
TRL 3 for the remote terminal: verified by simulation (GHDL and QuestaSim, code coverage). The bus controller and the
bus monitor follow in phases b and c.
