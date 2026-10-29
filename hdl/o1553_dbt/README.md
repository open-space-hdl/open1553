# o1553_dbt

Data block transfer engine of Open1553 (ECSS-E-ST-50-13C 7.5, 8.6, 8.7.3h). Phase d contains the RT engine (DB-1): it
runs the RT side of the Data Block Transfer service in hardware: it evaluates the distribution transfer descriptors on
subaddress 27, delivers each accepted block into a ring in the buffer memory and maintains the distribution transfer
confirmation; it places the blocks that the host submits for acquisition into the transmit subaddresses, maintains the
acquisition transfer request on subaddress 28 and evaluates the confirmations of the BC. The BC engine (DB-2) follows
in phase e.

| Document | Content |
| --- | --- |
| [specification.md](docs/specification.md) | Requirements, waits and their bounds |
| [architecture.md](docs/architecture.md) | Blocks, ports, protocol words and records in the buffer memory, state machines, memory jobs, timing budget |
| [verification_plan.md](docs/verification_plan.md) | Test cases |

## Tests

The testbench follows with the RTL of phase d; it needs the libraries of the repository (Open Logic, UVVM, VUnit) and
GHDL or QuestaSim, see the repository README.
