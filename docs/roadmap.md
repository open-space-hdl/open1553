# Open1553 Roadmap

This page tracks the development phases and the state of every module. A module is done when its verification report
is written and its regression is green.

## Technology readiness

The core is in development and has no technology readiness level yet. Every module of phase a is implemented and passes
the GHDL regression at unit and core level, and the traceability matrix is complete; the QuestaSim regression, with and
without code coverage, and the closed code coverage are open. The [TRL page](https://openspacehdl.org/trl/) explains
what the levels mean for an IP core.

| Next level | What is needed | State |
| --- | --- | --- |
| TRL 3 | Every module of phase a implemented and fully verified by simulation (GHDL and QuestaSim, code coverage closed), traceability matrix complete | GHDL regression and traceability matrix done; QuestaSim regression and code coverage open |
| TRL 4 | Synthesis and timing closure on a target FPGA; hardware test with transceivers on a dual-redundant bus; hardware test plan and test report | Open |

## Development phases

| Phase | Content | State |
| --- | --- | --- |
| a | Remote terminal: Manchester II codec, dual-redundant bus, RT protocol with mode codes and response timing, ECSS-E-ST-50-13C RT services, host interface with buffer memory, core top level | Implemented, verified with GHDL; QuestaSim regression and code coverage open |
| b | Bus controller: communication frames, time distribution, message lists | Open |
| c | Bus monitor | Open |
| d | Data block transfer engines (ECSS-E-ST-50-13C clause 8.6) for RT and BC | Open |
