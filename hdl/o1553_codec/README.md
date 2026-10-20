# o1553_codec

Bus interface of Open1553 (MIL-STD-1553B 4.3.3, 4.4.1, 4.6.3): Manchester II encoder with the command/status and data
syncs (CD-2), one decoder per bus with word validation, reference crossing timing and contiguity (CD-3), the transceiver
interface with the input synchronisers (CD-1), the fail-safe timers (CD-4), the transmission monitor (CD-5) and the bus
selector of the dual-redundant bus (CD-6).

| Document | Content |
| --- | --- |
| [specification.md](docs/specification.md) | Requirements |
| [architecture.md](docs/architecture.md) | Blocks, ports, state machines, timing |
| [verification_plan.md](docs/verification_plan.md) | Test cases |

## Tests

```shell
python run.py "*o1553_codec*"
```

| File | Content |
| --- | --- |
| `tb/o1553_codec_tb.vhd`, `tb/o1553_codec_th.vhd` | Testbench of the codec against the bus model of `tb/` |
