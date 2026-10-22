# o1553_core: Architecture and Design Description

## 1. Block diagram

![o1553_core: the host interface o1553_host with the host port, the buffer memory and the reset synchroniser, the remote
terminal o1553_rt with the address straps and the indications, and the bus interface o1553_codec with the transceiver
signals of both buses](img/o1553_core_arch.drawio.svg)

| Entity | Content |
| --- | --- |
| `o1553_core` | Top level (`struct`): `o1553_host`, `o1553_rt` and `o1553_codec` and their connections; no logic of its own |

The core has no register and no process: every function is in a module, and the top level only connects them
(CORE-ST-01). The internal interfaces are those of the core architecture, section 6.

## 2. Interfaces

### 2.1 Generics

| Generic | Type | Default | Range | To |
| --- | --- | --- | --- | --- |
| `ClkFreq_g` | `real` | none | 16.0e6 to 400.0e6, integer multiple of 2.0e6 | all three modules |
| `ScrubPeriod_g` | `real` | 0.0 | 0.0 or at least 1.0e-3 | `o1553_host` |
| `SyncStages_g` | `positive` | 2 | 2 to 4 | `o1553_codec`, `o1553_rt` |
| `RamRdLatency_g` | `positive` | 1 | 1 to 4 | `o1553_host` |
| `EccPipeline_g` | `natural` | 1 | 0 to 2 | `o1553_host` |

`o1553_rt` gets `MemLatency_g` = `RamRdLatency_g` + `EccPipeline_g` + 1 (`o1553_host_pkg.memLatency`, 2 to 7). The
checks of the generics are those of the modules: `ClkFreq_g` in `o1553_codec`, `o1553_rt` and `o1553_host`
(`checkClkFreq`), `ScrubPeriod_g` in `o1553_host`.

### 2.2 Ports

| Port | Width | Dir | Description |
| --- | --- | --- | --- |
| `Clk` | 1 | in | Clock (D1) |
| `Rst` | 1 | in | Reset input, asynchronous, high-active; synchronised in `o1553_host` |
| `S_AxiLite_ArAddr`, `S_AxiLite_ArValid`, `S_AxiLite_ArReady` | 16, 1, 1 | in, in, out | Host port, read address |
| `S_AxiLite_RData`, `S_AxiLite_RResp`, `S_AxiLite_RValid`, `S_AxiLite_RReady` | 32, 2, 1, 1 | out, out, out, in | Host port, read data |
| `S_AxiLite_AwAddr`, `S_AxiLite_AwValid`, `S_AxiLite_AwReady` | 16, 1, 1 | in, in, out | Host port, write address |
| `S_AxiLite_WData`, `S_AxiLite_WStrb`, `S_AxiLite_WValid`, `S_AxiLite_WReady` | 32, 4, 1, 1 | in, in, in, out | Host port, write data |
| `S_AxiLite_BResp`, `S_AxiLite_BValid`, `S_AxiLite_BReady` | 2, 1, 1 | out, out, in | Host port, write response |
| `Irq` | 1 | out | Interrupt, level, high-active (D10) |
| `Bus_TxP`, `Bus_TxN`, `Bus_TxInh` | 2 each | out | Transmitter of each bus (index 0 bus A, 1 bus B) |
| `Bus_RxP`, `Bus_RxN` | 2 each | in | Receiver comparator outputs of each bus, asynchronous |
| `Bus_RxEn` | 2 | out | Receiver enable of each bus |
| `Rt_Addr`, `Rt_AddrParity` | 5, 1 | in | Address straps and their odd parity, asynchronous |
| `Rt_TimeSync`, `Rt_FrameSync`, `Rt_SyncData`, `Rt_ResetReq`, `Rt_SelfTestReq` | 1, 1, 16, 1, 1 | out | Indications (D19) |
| `ErrInj_BitFlip`, `ErrInj_Valid` | 22, 1 | in | Error injection into the buffer memory, default no injection |

## 3. Connections

| Signals | From | To | Content |
| --- | --- | --- | --- |
| `Rst` (synchronised) | `o1553_host` | `o1553_codec`, `o1553_rt` | Reset of the modules; `o1553_host` resets itself with it |
| `Rx_Valid`, `Rx_Sync`, `Rx_Data`, `Rx_Error`, `Rx_Contig`, `Rx_Gap`, `Rx_Own`, `Rx_Active` | `o1553_codec` | `o1553_rt` | Word events and line activity of both buses |
| `Tx_Valid`, `Tx_Sync`, `Tx_Data`, `Tx_Last`, `Tx_Bus`, `Tx_Abort` / `Tx_Ready`, `Tx_Done`, `Tx_Result`, `Tx_Suppressed` | `o1553_rt` / `o1553_codec` | `o1553_codec` / `o1553_rt` | Transmit word stream and its result |
| `Sd_Set`, `Sd_Clr`, `Fs_Clr` | `o1553_rt` | `o1553_codec` | Transmitter shutdown and fail-safe release |
| `Stat_FailSafe`, `Mon_Error` | `o1553_codec` | `o1553_rt`, `o1553_host` (`Stat_FailSafe`) | Fail-safe state and loopback errors |
| `Stat_TxEn`, `Stat_Shutdown` | `o1553_codec` | `o1553_host` | Transmitter state of both buses |
| `Cfg_BusEn`, `Cfg_MonEn` | `o1553_host` | `o1553_codec` | Bus enables, loopback monitor |
| `Mem_Req_*`, `Mem_Rsp_*`, `Mem_InitDone` | `o1553_rt` / `o1553_host` | `o1553_host` / `o1553_rt` | Memory port of the protocol engine |
| `Log_WrIdx`, `Time_Tag` / `Log_Push`, `Log_Irq` | `o1553_host` / `o1553_rt` | `o1553_rt` / `o1553_host` | Event log index, time tag, record events |
| `Cfg_*` (RT), `Ecc_DedEvent` | `o1553_host` | `o1553_rt` | Configuration of the RT, double error event |
| `Stat_*` (RT) | `o1553_rt` | `o1553_host` | State of the RT |
| `Rt_TimeSync`, `Rt_FrameSync`, `Rt_SyncData`, `Rt_ResetReq`, `Rt_SelfTestReq` | `o1553_rt` | `o1553_host` and the ports | Indications |

`Tx_Busy` of `o1553_codec` has no user in phase a and stays open (the BC of phase b uses it). Every other output of a
module has a user; every input of a module is driven (CORE-ST-03).

## 4. Reset and start-up

1. `Rst` asserts the synchronised reset of all modules (`olo_base_reset_gen` in `o1553_host`, `SyncTmr_g` = true).
2. After its release, `o1553_host` initialises the buffer memory: 8192 writes, 8192 cycles without host traffic
   (82 us at 100 MHz), the default illegal command tables of I8 and 0 elsewhere; then `Mem_InitDone` and
   `CORE_STATUS.INIT_DONE`.
3. `o1553_rt` validates the address straps at the end of the reset (RT-AD-02) and answers no command before
   `Mem_InitDone` (RT-CV-01). The host programs the registers and the buffers from `INIT_DONE` on; with the reset values
   the RT answers every legal command at 6.0 us response time.

## 5. Timing at the ports

The response time is measured from the reference crossing of the last word at `Bus_RxP`/`Bus_RxN` to the mid-sync
crossing of the status word at `Bus_TxP`/`Bus_TxN` (D6, I11). The shortest value, `rtRespMin` (RT architecture
section 8), depends on the generics:

| `ClkFreq_g` | `SyncStages_g` | `MemLatency_g` | `rtRespMin` |
| --- | --- | --- | --- |
| 16 MHz | 2 | 3 | 68 cycles (4.25 us) |
| 16 MHz | 4 | 3 | 70 cycles (4.375 us) |
| 16 MHz | 2 | 7 | 72 cycles (4.5 us) |
| 100 MHz | 2 to 4 | 2 to 7 | 400 cycles (4.0 us) |
| 400 MHz | 2 to 4 | 2 to 7 | 1600 cycles (4.0 us) |

A request of the RT waits at most one cycle for the memory behind a host access (HI-MEM-02); `rtRespMin` includes that
wait (RT architecture section 6.2), so host traffic does not change the response time.

## 6. Host sequences of D9

The two sequences below are those the user guide gives; the test cases of CORE-BO-01 and CORE-BO-02 run them as
written. Word addresses of the buffer memory (window address 0x8000 + 4 x word): receive descriptor of subaddress
`sa` at `sa` x 4 (word 0 control, 1 status, 2 message count), transmit descriptor at 0x0080 + `sa` x 4, receive
buffer `b` at 0x1000 + `sa` x 64 + `b` x 32, transmit buffer `b` at 0x1800 + `sa` x 64 + `b` x 32.

Receive (sequence lock):

1. Read the message count C1 (descriptor word 2).
2. Read the status word (descriptor word 1): published buffer `b` (bit 0), word count `n` (bits 6 to 1).
3. Read `n` data words of buffer `b`.
4. Read the message count C2. If C2 differs from C1, repeat from 1; otherwise the words of step 3 are one complete
   message. C1 = 0 means no message yet.

Transmit (buffer switch):

1. Read the control word of the transmit descriptor (selected buffer `s`, bit 0) and `TX_IN_USE`.
2. The free buffer is `f` = not `s`. If `TX_IN_USE` shows `IN_USE` for this subaddress with `PENDING` or with `BUF` =
   `f`, wait and repeat from 1.
3. Write the data words into buffer `f`.
4. Write the control word with bit 0 = `f`, the enables unchanged. From the next transmit command on, the RT sends
   buffer `f`; a command that has latched `s` finishes with `s`.

The reads of each sequence may be slowed down by the host at any point (an interrupt between two accesses); the
sequences stay correct, since the core writes only the buffer that is not published (receive) and reads only the
selected buffer (transmit).

## 7. Notes for the user guide

- The core resets the protocol state on mode code 8 and the whole core on `Rst`; the buffer memory is initialised only
  by `Rst` (D11).
- The response time range starts at `rtRespMin` of section 5; `RESP_TIME` below it gives `rtRespMin`.
- The two host sequences of section 6, with their addresses.
