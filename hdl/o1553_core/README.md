# o1553_core

Top level of Open1553 in phase a: a MIL-STD-1553B remote terminal on a dual-redundant bus with the ECSS-E-ST-50-13C RT
services, programmed by the host through one AXI4-Lite port. It connects the bus interface (`o1553_codec`), the remote
terminal (`o1553_rt`) and the host interface (`o1553_host`) in one clock domain and adds no logic of its own.

| Document | Content |
| --- | --- |
| [specification.md](docs/specification.md) | Requirements |
| [architecture.md](docs/architecture.md) | Ports, generics, connections, start-up, timing at the ports, host sequences |
| [verification_plan.md](docs/verification_plan.md) | Test cases |
| [verification_report.md](docs/verification_report.md) | Results, measurements at the ports, coverage, checks of the testbench |

## Tests

The testbench needs the libraries of the repository (Open Logic, UVVM, VUnit) and GHDL or QuestaSim, see the
repository README.

```shell
python run.py -p 2 "*o1553_core_tb*"                      # all test cases in all configurations
python run.py -v "*o1553_core_tb.c100.test_receive_lock"  # one test case in one configuration
python lint/synth_check.py                                # GHDL synthesis (after run.py --compile)
```

| File | Content |
| --- | --- |
| `tb/o1553_core_tb.vhd` | Test sequence: the test cases TC-CORE-01 to TC-CORE-13, with the bus controller process of the host sequence tests |
| `tb/o1553_core_th.vhd` | Harness: clock, the core, the bus model on both buses, the AXI4-Lite VVC as the host, the monitor of the host reads, the log of the indications |
| `tb/o1553_core_tb_pkg.vhd`, `tb/o1553_core_tb_var_pkg.vhd` | Signals between sequence and harness, memory map, words of the host sequence tests, record of the valid messages |
| `tb/vunit_config.py` | Configurations `c100`, `c16`, `c400`, `s4`, `l2` and `l7` (verification plan, section 2) |
| `../../tb/o1553_tb_bus*.vhd`, `../../tb/o1553_tb_msg_pkg.vhd`, `../../tb/o1553_tb_axilite_master.vhd` | Bus model, bus controller helpers and AXI4-Lite master shared by the testbenches |
