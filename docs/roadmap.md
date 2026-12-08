# Open1553 Roadmap

This page tracks the development phases and the state of every module. A module is done when its verification report
is written and its regression is green.

## Technology readiness

The core is at **TRL 3** for phases a to d, the remote terminal, the bus controller, the bus monitor and the data block
transfer engine of the RT: fully verified by simulation. Every module passes every test in GHDL and in QuestaSim; code
coverage is closed or justified ([coverage](coverage.md)), and the traceability matrix is complete. The core is not
tested on hardware and has no flight heritage. The [TRL page](https://openspacehdl.org/trl/) explains what the levels
mean for an IP core.

| Next level | What is needed | State |
| --- | --- | --- |
| TRL 3 of phase e | The data block transfer engine of the BC implemented and fully verified by simulation (GHDL and QuestaSim, code coverage closed), traceability matrix complete | Open |
| TRL 4 | Synthesis and timing closure on a target FPGA; hardware test with transceivers on a dual-redundant bus as part of a reference system of the family; hardware test plan and test report | Open |

## Development phases

| Phase | Content | State |
| --- | --- | --- |
| a | Remote terminal: Manchester II codec, dual-redundant bus, RT protocol with mode codes and response timing, ECSS-E-ST-50-13C RT services, host interface with buffer memory, core top level | Done (release 0.1.0): verified with GHDL and QuestaSim, code coverage closed or justified |
| b | Bus controller: communication frames with and without time synchronization, time distribution, message lists with timed and conditional slots, profile check, role change with the remote terminal | Done (release 0.2.0): verified with GHDL and QuestaSim, code coverage closed or justified |
| c | Bus monitor: records of the messages, of the words outside a message and of the line activity of both buses, filter table per RT address, T/R bit and subaddress, ring in the buffer memory, alone or beside the remote terminal | Done (release 0.3.0): verified with GHDL and QuestaSim, code coverage closed or justified |
| d | Data block transfer engine of the RT (ECSS-E-ST-50-13C clause 8.6): distribution and acquisition of blocks in flat and deep subaddressing, block counts, quality of service, protocol resets | Done (release 0.4.0): verified with GHDL and QuestaSim, code coverage closed or justified |
| e | Data block transfer engine of the BC (ECSS-E-ST-50-13C clause 8.6) | Open |

## Open items

| Item | State |
| --- | --- |
| Open Logic 4.8.0-ft.2: the submodule `open-logic` moves from 4.7.0-ft.11 to 4.8.0-ft.2 | Open; release 0.4.0 uses 4.7.0-ft.11 |

## Hardening candidates

Improvements for a later version, beyond the protection scope of the current one ([user
guide](user_guide.md), section 7):

| Candidate | Purpose |
| --- | --- |
| Bounded wait of the bus controller for a slot fetch | Ends, without a stop and a start by the host, the state in which the fetch flag of the BC is stuck at '1' after an upset that the TMR of the synthesis tool does not mask: the frames go on without slots |
