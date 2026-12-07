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
| [verification_report.md](docs/verification_report.md) | Results, timing measured against the budget, checks of the testbench |

## Tests

The testbench needs the libraries of the repository (Open Logic, UVVM, VUnit) and GHDL or QuestaSim, see the
repository README.

```shell
python run.py -p 2 "*o1553_dbt_tb*"                   # all test cases in all configurations
python run.py -v "*o1553_dbt_tb.c16.test_deadlines"   # one test case in one configuration
```

| File | Content |
| --- | --- |
| `tb/o1553_dbt_tb.vhd` | Test sequence: the test cases TC-DB-01 to TC-DB-14 |
| `tb/o1553_dbt_th.vhd` | Harness: clock, DB-1 with `o1553_rt` and `o1553_codec`, the bus model of both buses, the memory model with the ports of the RT and of DB-1 and the load of the DB-1 port, the check of DB-WA-01, the time base, the logs of the events and state outputs of DB-1 |
| `tb/o1553_dbt_tb_pkg.vhd`, `tb/o1553_dbt_tb_var_pkg.vhd` | Signals between sequence and harness, memory model with the regions of DB-1 (DB-RG-03), error injection and the logs of the accesses of DB-1 |
| `tb/vunit_config.py` | Configurations `c100`, `c16`, `c20_bm`, `c400`, `c100_l1`, `c100_l8`, `c16_l8` and `c20_bm_l8` (verification plan, section 2) |
| `../../tb/o1553_tb_dbt_pkg.vhd` | Protocol model: the BC side of the data block transfer service, written from ECSS 7.5, 8.6 and 8.7.3 only |
| `../../tb/o1553_tb_bus*.vhd` | Bus model shared by the testbenches of the repository |
