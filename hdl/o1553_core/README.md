# o1553_core

Top level of Open1553 in phase a: a MIL-STD-1553B remote terminal on a dual-redundant bus with the ECSS-E-ST-50-13C RT
services, programmed by the host through one AXI4-Lite port. It connects the bus interface (`o1553_codec`), the remote
terminal (`o1553_rt`) and the host interface (`o1553_host`) in one clock domain and adds no logic of its own.

| Document | Content |
| --- | --- |
| [specification.md](docs/specification.md) | Requirements |
| [architecture.md](docs/architecture.md) | Ports, generics, connections, start-up, timing at the ports, host sequences |
| [verification_plan.md](docs/verification_plan.md) | Test cases |
