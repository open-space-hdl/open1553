# o1553_dbt: Architecture and Design Description

## 1. Block diagram

![Block diagram of o1553_dbt: the top level o1553_dbt holds the enable state and the configuration taken at the
activation and gives the state outputs and the events to the register file; the protocol control (o1553_dbt_rt) takes
the frame synchronization, the reset request and the transmit buffer in use from o1553_rt and decides the distribution
and the acquisition; the memory job unit (o1553_dbt_mem) runs the reads and writes of the jobs that the protocol
control orders through the memory port](img/o1553_dbt_arch.drawio.svg)

| Entity | Function |
| --- | --- |
| `o1553_dbt` | Top level: enable state, configuration taken at the activation, commands, state outputs, events (sections 3, 8) |
| `o1553_dbt_rt` | Protocol control of the RT engine DB-1: distribution and acquisition state machines, block counts, DTC and ATR contents, watch schedule, deadlines (sections 5, 6) |
| `o1553_dbt_mem` | Memory job unit: sequence-locked reads of receive messages, copies into the ring, buffer switches of transmit subaddresses, writes of the protocol words, ring indexes (section 6) |
| `o1553_dbt_pkg` | Protocol word layout, record format, subaddress addresses (from `o1553_rt_pkg`), job codes |

DB-1 has no memory of its own: it works on the buffer memory through one port, as the host software of release 0.3
does through the host port (D32). It reads the outputs of `o1553_rt` that exist since phase a and has no output to it.

## 2. Interfaces

### 2.1 Generics

| Generic | Type | Default | Range | Description |
| --- | --- | --- | --- | --- |
| `ClkFreq_g` | real | (none) | 16.0e6 to 400.0e6, integer multiples of 2 MHz | Clock frequency, that of the codec |
| `MemLatency_g` | positive | 3 | 1 to 8 | Latency of the memory port |

### 2.2 Ports

| Port | Width | Direction | Description |
| --- | --- | --- | --- |
| `Clk`, `Rst` | 1 | in | Clock and synchronous high-active reset |
| `Rt_FrameSync`, `Rt_SyncData` | 1, 16 | in | Frame synchronization pulse of `o1553_rt` with the data word of mode code 17 |
| `Rt_ResetReq` | 1 | in | Reset remote terminal pulse of `o1553_rt` (mode code 8) |
| `Stat_TxInUse`, `Stat_TxInUseSa`, `Stat_TxInUsePend`, `Stat_TxInUseBuf` | 1, 5, 1, 1 | in | Transmit buffer in use (`o1553_rt` RT-BF-02) |
| `Stat_BcActive` | 1 | in | The BC is active |
| `Mem_Req_Valid`, `Mem_Req_Ready` | 1 | out, in | Memory request stream |
| `Mem_Req_Addr` | 13 | out | Word address |
| `Mem_Req_Write`, `Mem_Req_WrData` | 1, 16 | out | Write flag and data |
| `Mem_Rsp_Valid`, `Mem_Rsp_Data`, `Mem_Rsp_Ded` | 1, 16, 1 | in | Read response with the double error flag |
| `Mem_InitDone` | 1 | in | The buffer memory is initialised |
| `Cfg_Dbt*` | | in | Configuration inputs (section 3.1) |
| `Cmd_DbtAcqSubmit`, `Cmd_DbtAcqReset`, `Cmd_DbtClr` | 1 | in | One-cycle commands (section 3.2) |
| `Stat_Dbt*` | | out | State outputs (section 3.3) |
| `Ev_DbtBlock`, `Ev_DbtLengthError`, `Ev_DbtAcqDone`, `Ev_DbtReset`, `Ev_DbtOverflow` | 1 | out | Events (DB-EV-01) |

## 3. Configuration, commands, state and events

### 3.1 Configuration inputs

| Input | Width | Register field | Taken | Description |
| --- | --- | --- | --- | --- |
| `Cfg_DbtEn` | 1 | `DBT_CONTROL.EN` | at once | Enable (DB-EN-01) |
| `Cfg_DbtM1En` | 1 | `DBT_CONTROL.M1_EN` | activation | Mode 1 supported; reset value '0': a mode 0 RT (DB-CF-03) |
| `Cfg_DbtM1Sa` | 5 | `DBT_CONTROL.M1_SA` | activation | The mode 1 subaddress, 11 to 26 (section 5.1) |
| `Cfg_DbtRingBase` | 13 | `DBT_RING_BASE` | activation | First memory word of the ring |
| `Cfg_DbtRingSize` | 14 | `DBT_RING_SIZE` | activation | Ring size `S` in words, bounded to 64 to 8192 |
| `Cfg_DbtRdIdx` | 13 | `DBT_READ_INDEX` | at once | Read index of the host, ring words from the base |
| `Cfg_DbtAcqBase` | 13 | `DBT_ACQ_BASE` | activation | First memory word of the acquisition buffer |
| `Cfg_DbtAcqSize`, `Cfg_DbtAcqQos`, `Cfg_DbtAcqMode` | 12, 1, 1 | `DBT_ACQ_SUBMIT` | at `Cmd_DbtAcqSubmit` | SIZE, QoS and mode of the transfer to submit |

### 3.2 Commands

| Command | Register field | Effect |
| --- | --- | --- |
| `Cmd_DbtAcqSubmit` | write of `DBT_ACQ_SUBMIT` | Start an acquisition transfer (DB-AQ-01) |
| `Cmd_DbtAcqReset` | `DBT_COMMAND.ACQ_RESET` | Reset the acquisition protocol (DB-RS-02) |
| `Cmd_DbtClr` | `DBT_COMMAND.CLR` | Clear the lost count and `Stat_DbtLate`, `Stat_DbtDed`, `Stat_DbtRefused` |

### 3.3 State outputs and events

| Output | Width | Register field | Description |
| --- | --- | --- | --- |
| `Stat_DbtActive` | 1 | `DBT_STATUS.ACTIVE` | DB-1 is active (DB-EN-01) |
| `Stat_DbtDtdPending` | 1 | `DBT_STATUS.DTD_PENDING` | A DTD waits for the frame synchronization (DB-WA-03) |
| `Stat_DbtDistResult` | 3 | `DBT_STATUS.DIST_RESULT` | Result of the last evaluation: none, delivered, delivered incomplete, length error, ring full, no new data, unsupported, reset |
| `Stat_DbtAcqState` | 2 | `DBT_STATUS.ACQ_STATE` | Acquisition: reset outstanding, idle, preparing, outstanding |
| `Stat_DbtAcqResult` | 4 | `DBT_STATUS.ACQ_RESULT` | Bits 2 to 0 the result of the last transfer: none, completed, successful, unsuccessful, reset, double error; bit 3 a double error after the ATR (DB-FT-04) |
| `Stat_DbtLate`, `Stat_DbtDed`, `Stat_DbtRefused` | 1 each | `DBT_STATUS.LATE`, `.DED`, `.REFUSED` | Sticky until `Cmd_DbtClr`: a deadline missed (DB-TM-04), a double error (DB-FT-03 to DB-FT-05), a submit refused (DB-AQ-01) |
| `Stat_DbtDtcCount`, `Stat_DbtAbc` | 8 each | `DBT_COUNTS` | Block count of the DTC; block count of the ATR |
| `Stat_DbtFrames` | 8 | `DBT_COUNTS` | Frame synchronizations since the ATR of the outstanding transfer or reset (DB-AQ-06) |
| `Stat_DbtWrIdx` | 13 | `DBT_WRITE_INDEX` | Write index, ring words from the base |
| `Stat_DbtLost` | 16 | `DBT_LOST` | Lost count (DB-DI-08) |
| `Ev_DbtBlock` | 1 | `IRQ_FLAGS.DBT_BLOCK`, bit 23 | A block was delivered into the ring |
| `Ev_DbtLengthError` | 1 | `IRQ_FLAGS.DBT_LENGTH_ERROR`, bit 24 | A block of QoS '1' was not delivered for its length |
| `Ev_DbtAcqDone` | 1 | `IRQ_FLAGS.DBT_ACQ_DONE`, bit 25 | An acquisition transfer ended (result in `DBT_STATUS`) |
| `Ev_DbtReset` | 1 | `IRQ_FLAGS.DBT_RESET`, bit 26 | A DTD with the reset flag was evaluated, or the BC granted the acquisition reset |
| `Ev_DbtOverflow` | 1 | `IRQ_FLAGS.DBT_OVERFLOW`, bit 27 | A block did not fit into the ring, or a deadline was missed |

The register names are those of register map 0.4 (`ID` 0x15530004), which `o1553_host` defines with the integration
of phase d: the DBT registers follow `BM_LOST`; `IRQ_FLAGS` and `IRQ_ENABLE` grow to 28 bits, and bits 0 to 22 keep
their positions and meanings; `CORE_STATUS.DBT_INCLUDED` shows `IncludeDbt_g`. The registers of 0.1 to 0.3 keep their
addresses and fields.

## 4. Buffer memory

### 4.1 Protocol words

ECSS Tables 8-3 to 8-6 number the most significant bit 0 (I3). In Open1553 numbering the two data words of a DTD,
DTC, ATR and ATC are:

| Word | Bits | Field |
| --- | --- | --- |
| 0 | 15 to 12 | Reserved, '0' |
| 0 | 11 to 0 | SIZE, the number of bytes (0 = 4096) |
| 1 | 15 | QoS (DTD, ATR) or error flag (DTC, ATC) |
| 1 | 14 | Reset flag |
| 1 | 13 | Mode: '0' flat (SA 11 on), '1' deep (one SA) |
| 1 | 12 to 8 | SA |
| 1 | 7 to 0 | Block count (DBC, ABC) |

### 4.2 Block record in the ring

| Word | Content |
| --- | --- |
| 0 | Bits 11 to 0 SIZE of the DTD; bit 12 mode; bit 13 QoS; bit 14 incomplete (DB-DI-07); bit 15 double error (DB-FT-03) |
| 1 | Bits 7 to 0 block count; bits 12 to 8 SA; bits 15 to 13 '0' |
| 2 | Sequence number (DB-RG-04) |
| 3 | Bits 7 to 0 frame number of the frame synchronization of the evaluation (`Rt_SyncData` bits 7 to 0); bits 15 to 8 '0' |
| 4 to 3 + `W` | The words of the block in their order; bytes in the order of the bus, the first byte in bits 15 to 8; the filler octet of an odd `B` as zero |

The record takes `L` = 4 + `W` ring words: 516 for a mode 0 block of 1024 bytes, 2052 for a mode 1 block of 4096
bytes. The host places the ring, as the acquisition buffer of up to 2048 words, where no other block has a region: in a
core that runs as RT, in the reserved region 0x0200 to 0x07FF, shared with the BM and the bus profile of a backup BC as
the host divides it, or in the buffers of subaddresses that the mission does not use (core architecture section 7.7).

### 4.3 Subaddress words

DB-1 uses the descriptors and buffers of `o1553_rt` (its architecture section 4): the message count (descriptor
word 2), the receive status word (word 1: published buffer, word count, broadcast flag) and the published buffer of
subaddresses 1, 11 to 28 and the mode 1 subaddress receive; the control word (word 0, bit 0 the selected buffer) and
both buffers of subaddresses 11 to 28 and the mode 1 subaddress transmit.

## 5. Protocol control (`o1553_dbt_rt`)

### 5.1 Distribution

![State machines of the protocol control: distribution Idle, Pending and Evaluate; acquisition ResetOut, Idle,
Prepare and Outstanding, with the transitions of sections 5.1 and 5.2](img/o1553_dbt_rt_fsm.drawio.svg)

| State | Meaning | Next |
| --- | --- | --- |
| `DiIdle_s` | No DTD since the last evaluation | `DiPending_s` when a watch round finds a new DTD |
| `DiPending_s` | A DTD waits (`Stat_DbtDtdPending`) | `DiEval_s` at the frame synchronization; a newer DTD replaces it |
| `DiEval_s` | The decisions of DB-DI-02 to DB-DI-08 in this order: reset, mode, block count, correctly received bytes, QoS, ring space; the memory jobs of the outcome | `DiIdle_s` when the DTC (if changed) and the record (if any) are written |

A block and its DTD come in one frame (ECSS 8.6.1.1m), so the data of a block are what arrived in the frame of its
DTD. At every frame synchronization the frame round reads the message counts of subaddresses 11 to 26 (DB-WA-05):
those counts are the end of the frame just ended and the reference of the next one. The correctly received bytes of
mode 0 are taken per segment in the evaluation: segment `k` counts when the message count of subaddress 11 + `k`
changed within the frame of the DTD, its word count is that of the segment and the sequence lock of its copy holds; a
segment that an earlier frame left in a buffer does not count. The copy goes straight into the ring after the header
position, so that a refused block costs no extra memory. The mode 1 words are collected while they come (section 6.2)
into the ring after the header position of the next record; the evaluation then writes only the header and advances
the write index, or drops the collection. After the evaluation at a frame synchronization, or at once when no DTD
waits, the collection starts again empty.

The evaluation decides first and copies after. A mode 1 block decides at once from its collection; a mode 0 block after
the status words of its segments, with the counts of the frame round. The decision fixes the space of the record:
`L` = 4 + `W` words from the record start when the block is accepted, none otherwise, and the collection of the next
frame starts behind it. So the first mode 1 messages of the next frame, which may come while a mode 0 block is still
being copied, never write where that block goes; they wait only for the decision, not for the copy. Mode 1 messages
of the frame ended that the frame round has counted are copied into its collection before the decision. When a block
of QoS '1' is refused after its decision, because a segment misses its sequence lock (DB-TM-04), the space stays
unused: the collection of the next frame, which already lies behind it, is dropped, and that block is refused and
counted at its evaluation, so that the next record starts at the write index again and the ring stays contiguous.

The copy takes the segment on the mode 1 subaddress first and then the others in their order: a mode 1 block of the
next frame may write to its subaddress at once, while the next frame's mode 0 segments come in the order of their
subaddresses from SA 11 on (specification section 4.1). A frame synchronization that comes while the evaluation of the
frame before still runs is counted by the frame round, which marks every segment that it shows superseded as late; the
DTD of that frame is not evaluated (DB-DI-01, DB-TM-04).

The mode 1 subaddress is one of the data block subaddresses 11 to 26 of ECSS Table 6-1 (ECSS 6.4a maps the data
blocks there); a subaddress of 2 to 10 would put a data block on a subaddress that the table leaves to the Get Data and
Set Data services. It may therefore also carry a mode 0 segment. A message to it is collected as it comes and is
also the published buffer of its subaddress at the evaluation; the DTD decides (DB-DI-10): a DTD of mode 0 takes the
segment from the buffer and discards the collection, a DTD of mode 1 takes the collection. So each message counts for
one block only, in the mode of its DTD.

### 5.2 Acquisition

| State | Meaning | Next |
| --- | --- | --- |
| `AqResetOut_s` | ATR with the reset flag written; waits for the ATC with the reset flag (DB-RS-03) | `AqIdle_s` |
| `AqIdle_s` | No transfer; the ATR has the reset flag '0' | `AqPrepare_s` at an accepted submit |
| `AqPrepare_s` | Segments into the transmit buffers (DB-AQ-02, DB-AQ-03), then the ATR | `AqOutstanding_s`; `AqIdle_s` with the result "double error" (DB-FT-04) |
| `AqOutstanding_s` | Waits for the ATC with the outstanding block count; in mode 1 feeds the segments | `AqIdle_s` with the result; `AqIdle_s` with "reset" when the ATC grants a reset |
| any | Reset of the acquisition protocol (DB-RS-02) | `AqResetOut_s` once the reset ATR is written |

The block count of the ATR runs 1 to 255 and then 1 again; 0 only in the reset request and after it until the next
transfer. In mode 1 the protocol control keeps for each of the two buffers of the mode 1 subaddress which segment it
holds; when `Stat_TxInUse` names the subaddress with `Stat_TxInUsePend` = '0' and a buffer, that segment is sent: the
other buffer is selected if it holds the next segment, and the taken buffer is refilled after the message with the
segment two ahead. A taken buffer whose segment was already sent means a refill came too late (DB-TM-04).

### 5.3 Frame synchronization and watch rounds

At `Rt_FrameSync` the protocol control first orders the frame round (DB-WA-05) and a watch round, then the evaluation
of a pending DTD, then the ATC check of an outstanding transfer or reset; `Stat_DbtFrames` counts the pulse. Between
frames a watch round starts every 8`H` cycles when no other job waits (DB-WA-01). A watch round reads the message
counts of subaddresses 27, 28 and 1 receive and of the mode 1 subaddress receive; a change of the count of subaddress
27 orders the read of the DTD, of subaddress 1 the read of word 1 (DB-WA-04), of the mode 1 subaddress the copy of
the message into the collection; a change of the count of subaddress 28 is kept for the next frame synchronization.

## 6. Memory jobs (`o1553_dbt_mem`)

### 6.1 Jobs and their order

The memory job unit runs one job at a time. A job that moves more than 8 words runs in chunks of 8 words (at most 19
requests with the reads of a sequence lock); between two chunks the unit takes a waiting job of higher priority first,
so a job waits at most for one chunk of a job of lower priority:

| Priority | Job | Requests |
| --- | --- | --- |
| 1 | Mode 1 transmit selection: read the control word, write it with the next buffer | 2 |
| 2 | Mode 1 receive copy: sequence-locked read of one message into the collection | 2 `w` + 3 |
| 3 | Mode 1 transmit refill: one segment from the acquisition buffer into the taken buffer | 2 `w` |
| 4 | Watch round; frame round (the message counts of subaddresses 11 to 26) | 4; 16 |
| 5 | DTD evaluation, per segment: sequence-locked copy of a mode 0 segment into the ring; the header; the DTC | 2 `w` + 3 per segment, 4 for the header, 4 for the DTC |
| 6 | Reads of the DTD, the ATC and word 1 of subaddress 1, sequence-locked | 5 each |
| 7 | Acquisition preparation, per segment: a segment into a free transmit buffer and its selection; the ATR | 2 `w` + 2 per segment, 4 for the ATR |

### 6.2 Sequence lock, buffer switch and ring writes

- Sequence lock (DB-WA-02): message count, receive status word, the `w` words of the published buffer, message count;
  the words are taken when both counts are equal and the status word has the broadcast flag '0'; a double error in a
  count or the status word ends the job without taking the words (DB-FT-03).
- Buffer switch (DB-DI-09, DB-AQ-02 to DB-AQ-04): the buffer that is not selected is written when it is not in use
  (`Stat_TxInUse` names another subaddress, or `Stat_TxInUsePend` = '0' and `Stat_TxInUseBuf` names the other
  buffer); the job waits for it, at most one transmit message of the subaddress. Then the control word is read and
  written with bit 0 changed (DB-EN-04).
- A control word read with a double error (DB-FT-05) is written with the new selection in bit 0 and '0' in all other
  bits. The control word of `o1553_rt` (its architecture section 4.2) holds bit 0, the selected transmit buffer;
  bit 1, the event record enable: '0' writes no event record for the messages of the subaddress; bit 2, the interrupt
  enable: '0' requests no interrupt for them; bits 15 to 3 are '0' in the layout. The legality of a command is not
  in the control word but in the illegal command table (I8), so the write legalises nothing; '0' only withholds
  records and interrupts that the host had enabled, and the host learns of the repair from `Stat_DbtDed` and from
  `ECC_DED` of the EDAC monitor, which counts the double error as for every protocol read (D14). Leaving the word
  unwritten is not safe: the RT answers a command whose control word has a double error with its status word and the
  message error only (`o1553_rt` RT-FT-01), so no DTC, ATR or segment of the subaddress could be sent and the
  protocol would stop until the host repaired the word.
- Ring writes: ring word `i` is at memory word (`Cfg_DbtRingBase` + `i`) mod 8192. The free space of DB-RG-02 is
  checked before each word of a collection or a copy against the current `Cfg_DbtRdIdx`; a collection that reaches it
  is marked full and the block is refused at its evaluation (DB-DI-08).

## 7. Timing budget

DB-1 has the lowest priority of the protocol engines (D8), so its budget is what the RT, the BM and the host leave.
At 16 MHz a word time of 40`H` is 320 cycles. In the worst case of the `o1553_bm` architecture (section 7) the RT
makes 20 requests and the BM 120, each of the BM waiting one cycle for a host access: 260 cycles. Of the remaining 60
cycles each request of DB-1 takes one and may wait one for the host: DB-1 makes at least 30 requests per word time,
1.5 per microsecond; at a clock of `f` MHz at least (20 `f` - 260) / 2 per word time. In the BC role the BC port is
used and DB-1 is inactive.

Without the BM the RT leaves 300 of the 320 cycles: at least 150 requests of DB-1 per word time at 16 MHz, 7.5 per
microsecond. The table gives the worst case with the BM, at 16 MHz (1.5 requests per microsecond) and at 20 MHz (70
requests per word time, 3.5 per microsecond):

| Deadline | Time available, at the earliest | Requests of DB-1 on the path | Time needed with the BM at 16 MHz, 20 MHz |
| --- | --- | --- | --- |
| Mode 1 transmit selection (DB-TM-01): from the latch of a buffer to the validation of the next command to the subaddress | Response time, status word, at least one data word, the gap of 4 us and the command: 68 us | One chunk of lower priority (19), the selection (2) | 14 us, 6 us |
| Mode 1 transmit refill (DB-TM-01): from the end of a message to the latch of the same buffer | The next message of the subaddress (a 32-word segment, since only the last one is shorter), the gap and the command: 700 us | 64, and the selections between its chunks | 45 us, 19 us |
| Mode 1 receive copy (DB-TM-02): from the publication of a message to the publication of the next one | The gap, the command, at least one data word, the response time and the status word: 68 us | The watch period (8`H` = 4 us), one chunk of lower priority (19), the watch round (4), the copy (67), two selections (4) | 67 us, 31 us |
| Frame round (DB-TM-03): from the frame synchronization to the first publication of a message of the new frame | The frame synchronization message is broadcast, without a status word: the gap, a message with one data word, the response time and the status word: 68 us | One chunk of lower priority (19), the frame round (19) | 25 us, 11 us |
| Decision of the frame ended, the collection of the new frame open | Before the copy of the first mode 1 message of the new frame has to end (mode 1 receive copy) | Further the watch round (4) and the status words of a mode 0 block (16) | 39 us, 17 us |
| The first two segments copied (the segment on the mode 1 subaddress and segment 0) (DB-TM-03) | A one-word message to their subaddress right after the frame synchronization: 68 us | Further two copies (2 x 67) | 128 us, 55 us |
| Segment `k` (DB-TM-03), the later ones | The next block's segments to SA 11 on take 688 us each: 68 + 688 `k` us | Further 67 per segment, and the jobs of higher priority between the chunks | 128 + 45 (`k` - 1) us, 55 + 19 (`k` - 1) us |

Without the BM every deadline holds at every clock frequency from 16 MHz: the longest path, the first two segments of an
evaluation, needs 26 us at 16 MHz. With the BM at its limit as well, the mode 1 receive copy needs 67 of its 68 us at
16 MHz and the first two segments of an evaluation 128 us of 68 us, so DB-TM-02 and DB-TM-03 hold with the BM active
from 20 MHz; the deadlines of the mode 1 transmit (DB-TM-01) hold at 16 MHz. The verification (DB-TM-01 to DB-TM-03)
runs these cases with the memory model holding every request of DB-1 for the worst load of the table: at 16 MHz
without the BM load and at 20 MHz with it, and a negative case with more load, in which `Stat_DbtLate` and the event
"overflow" show the missed deadline (DB-TM-04). The user guide states the clock frequency of DB-1 beside the BM.

## 8. Reset and fault tolerance

- The enable state, the configuration taken at the activation, the protocol state, the block counts, the indexes and
  the counters are registers; every state machine has a `when others` branch: the distribution to `DiIdle_s`, the
  acquisition and the memory job unit through a reset of the acquisition protocol, so that the BC and DB-1 agree on
  the block counts again (DB-FT-01).
- DB-1 keeps no data in a memory of its own; every word it copies is read with the ECC of the buffer memory, and a
  double error is not laundered silently: a protocol word, count or status word is not acted on, a block word is
  marked in the record, and acquisition data ends the transfer or marks its result (DB-FT-03 to DB-FT-05).
- Every wait has a bound (specification section 3) and ends at or beyond its limit; the transfer outstanding at the BC
  has no bound in DB-1, as ECSS 8.6.2.2f gives its time-out to the application, which reads `Stat_DbtFrames`.
- DB-1 never transmits and has no output to the RT or the codec: an upset of DB-1 changes the contents of the protocol
  subaddresses, never the bus protocol of the RT. The block counts, the sequence numbers and the record headers let the
  host and the BC see an upset of the protocol state; a reset of the acquisition protocol and the reset flag of a DTD
  recover it (ECSS 8.6.1.1a, 8.6.2.2a).
- All other logic relies on the TMR of the synthesis tool (protection scope of the user guide).
