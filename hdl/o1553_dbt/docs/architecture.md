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
DTD of that frame is not evaluated, whether it was read before the frame synchronization, is being read or is still to
be read: the frame round counts it as taken, and a read of it in progress ends without effect (DB-DI-01, DB-TM-04).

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
| `AqIdle_s` | No transfer; the ATR has the reset flag '0' | `AqPrepare_s` at an accepted submit, also while the DTC or the ATR is written: the preparation (priority 7, section 6.1) follows those writes (priority 6), so the ATR with the reset flag '0' after a granted reset comes before the segments |
| `AqPrepare_s` | Segments into the transmit buffers (DB-AQ-02, DB-AQ-03), then the ATR | `AqOutstanding_s`; `AqIdle_s` with the result "double error" (DB-FT-04) |
| `AqOutstanding_s` | Waits for the ATC with the outstanding block count; in mode 1 feeds the segments | `AqIdle_s` with the result; `AqIdle_s` with "reset" when the ATC grants a reset |
| any | Reset of the acquisition protocol (DB-RS-02) | `AqResetOut_s` once the reset ATR is written |

The block count of the ATR runs 1 to 255 and then 1 again; 0 only in the reset request and after it until the next
transfer. In mode 1 the protocol control keeps for each of the two buffers of the mode 1 subaddress which segment it
holds; when `Stat_TxInUse` names the subaddress with `Stat_TxInUsePend` = '0' and a buffer, that segment is sent: the
other buffer is selected if it holds the next segment, and the taken buffer is refilled after the message with the
segment two ahead. A taken buffer whose segment was already sent means a refill came too late (DB-TM-04).

### 5.3 Frame synchronization and watch rounds

At `Rt_FrameSync` the protocol control orders the frame round (DB-WA-05), then the evaluation of a pending DTD, then
the ATC check of an outstanding transfer or reset; `Stat_DbtFrames` counts the pulse. The ATC check and the count
need the ATR of the transfer or reset written (no ATR write requested or in progress); a write of the DTC does
not hold them back. The frame round reads the
message counts of subaddresses 11 to 26, 27, 28 and 1 receive, in jobs of four listed reads (section 6.1). From the
frame synchronization to the decision of the evaluation (section 5.1) no watch round runs: the frame round has read the
counts that a watch round reads, and the collection of the next frame opens only at the decision, so no watch round
lies on the path of the decision (section 7). Without a pending DTD the evaluation decides at once. Otherwise a watch
round is due 8`H` cycles after the start of the one before (DB-WA-01) and runs as one job: it reads the message counts
of subaddresses 27, 28 and 1 receive and of the mode 1 subaddress receive; a change of the count of subaddress 27
orders the read of the DTD, of subaddress 1 the read of word 1 (DB-WA-04), of the mode 1 subaddress the copy of the
message into the collection; a change of the count of subaddress 28 is kept for the next frame synchronization.

## 6. Memory jobs (`o1553_dbt_mem`)

### 6.1 Jobs and their order

The memory job unit runs one job at a time. A job that moves more than 8 words runs in chunks of 8 words; between two
jobs or chunks the protocol control takes a waiting job of higher priority first, so a job waits at most for one job
or chunk of lower priority. Reads are listed: a read job takes up to four addresses and issues their requests back to
back, and the responses come in the order of the requests (DB-IF-01), so a sequence lock keeps its order within one
job. An address of the list may lie in the receive buffer that the first word read, a receive status word, names
(bit 0, the published buffer): its request waits for that response. A copy reads at most four words ahead of its
writes.

| Priority | Job | Requests | Jobs |
| --- | --- | --- | --- |
| 1 | Mode 1 transmit selection: read the control word, write it with the next buffer | 2 | 1 |
| 2 | Mode 1 receive copy: sequence-locked read of one message into the collection | 2 `w` + 2 | status, chunks, count |
| 3 | Mode 1 transmit refill: one segment from the acquisition buffer into the taken buffer | 2 `w` | chunks |
| 4 | Watch round; frame round (the message counts of subaddresses 11 to 26, 27, 28 and 1) | 4; 19 | 1; 5 listed reads |
| 5 | DTD evaluation: the status words of the segments; per segment the sequence-locked copy of a mode 0 segment into the ring; the header; the DTC | 1 per segment; 2 `w` + 1 per segment; 4; 4 | listed reads of four status words; chunks and the count; 1; 1 |
| 6 | Reads of the DTD, the ATC and word 1 of subaddress 1, sequence-locked (status word, the words in the buffer it names, count; the first count is that of the round) | 4 (DTD, ATC: two words); 3 (SA 1: word 1) | 1 listed read each |
| 7 | Acquisition preparation, per segment: a segment into a free transmit buffer and its selection; the ATR | 2 `w` + 2 per segment, 4 for the ATR | chunks and the selection; 1 |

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
makes 20 requests and the BM 120, each of the BM waiting one cycle for a host access: 260 cycles. Without the BM the
RT takes 20 cycles. In the rest of the word time each request of DB-1 may wait one cycle for the host. In the BC role
the BC port is used and DB-1 is inactive.

The budget counts cycles, since every read of DB-1 waits `MemLatency_g` cycles for its response. A job decided at
cycle `t` has its first request valid at `t` + 3; it ends with its last response or its last write taken, and the
protocol control decides the next job two cycles later. With a request taken every second cycle (the host taking the
cycles between) a job takes, from decision to decision:

| Job | Cycles |
| --- | --- |
| `n` listed reads (`n` = 1 to 4) | 4 + 2 `n` + `MemLatency_g` |
| Sequence-locked read of four words, the words in the buffer that the status word names | 12 + 2 `MemLatency_g` |
| Copy of a chunk of 8 words | 34 + `MemLatency_g`, at least 36 |
| Write of `n` words | 4 + 2 `n` |
| Control word, read and write | 8 + `MemLatency_g`, rounded up to an even number |

The load of the BM comes as one block at the start of each word time: the worst case for DB-1, since a job that the
block interrupts waits for its end, and a watch round that becomes due during the block runs first when it ends. The
times of the table are therefore those of a cycle model of the jobs in their order (section 6.1), with the watch
rounds of section 5.3 and the job durations above, under this load; each is the worst case over the phase of the
load against the event that starts the path. `python tools/dbt_budget.py` computes them. A path from the frame
synchronization starts with the longer of a watch round and a chunk of lower priority in progress, one mode 1 transmit
selection and the DTD not yet read; a path from a message with the chunk of lower priority decided just before it.

| Path | Deadline, at the earliest | 16 MHz, `MemLatency_g` 3 | 16 MHz, 8 | 20 MHz with the BM, 3 | 20 MHz with the BM, 8 |
| --- | --- | --- | --- | --- | --- |
| Mode 1 transmit selection (DB-TM-01): from the latch of a buffer to the validation of the next command to the subaddress | Response time, status word, one data word, the gap of 4 us and the command: 68 us | 4 us | 5 us | 15 us | 16 us |
| Mode 1 transmit refill (DB-TM-01): from the end of a message to the latch of the same buffer | The next message of the subaddress (a 32-word segment, since only the last one is shorter), the gap and the command: 700 us | 14 us | 16 us | 36 us | 37 us |
| Mode 1 receive copy (DB-TM-02): from the publication of a message to the end of its copy | The publication of the next message: the gap, the command, one data word, the response time and the status word: 68 us | 21 us | 24 us | 42 us | 45 us |
| Frame round (DB-WA-05), from the frame synchronization | | 9 us | 11 us | 19 us | 34 us |
| Decision of the frame ended, the collection of the next frame open | Before the copy of the first mode 1 message of the new frame has to end: `T` + 64 us + 68 us, less the copy | 13 us | 18 us | 36 us | 39 us |
| Sequence lock of the segment on the mode 1 subaddress, copied first (DB-TM-03) | The publication of a one-word message to the subaddress that starts `T` after the end of the frame synchronization message: `T` + 64 us | 27 us | 34 us | 59 us | 78 us |
| Sequence lock of segment 0, copied second (DB-TM-03) | As above: `T` + 64 us | 40 us | 50 us | 95 us | 115 us |
| Each further segment (DB-TM-03) | The segments of the next block to SA 11 on take 688 us each | 12 us | 15 us | 27 us | 32 us |
| Evaluation of a 1024-byte mode 0 block, to the event "block" | Within the frame (specification section 4.1) | 217 us | 269 us | 495 us | 578 us |
| Evaluation of a mode 1 block of 4096 bytes with 2016 words written as zeros (DB-DI-07) | Within the frame | 430 us | 472 us | 918 us | 1040 us |

A message is published with its status word (`o1553_rt` architecture section 5.4), at the earliest 64 us after the
start of its command word: the command, one data word, the response time of 4 us (MIL 4.3.3.8) and the status word.
`T`, the start of the first message of a frame to a data block subaddress (SA 11 to 26, the mode 1 subaddress among
them) after the end of the frame synchronization message, is at least the gap of 4 us (MIL 4.3.3.7). The locks of the
first two segments meet their deadline when `T` is at least `T_min`, the later of the two locks less 64 us and at
least 4 us:

| Clock frequency | `MemLatency_g` 3 | `MemLatency_g` 7 | `MemLatency_g` 8 |
| --- | --- | --- | --- |
| 16 MHz | 4 us | 4 us | 4 us |
| 16 MHz, BM active | Not supported (DB-TM-02) | Not supported (DB-TM-02) | Not supported (DB-TM-02) |
| 20 MHz | 4 us | 4 us | 4 us |
| 20 MHz, BM active | 32 us | 37 us | 52 us |

The module accepts `MemLatency_g` 1 to 8 (DB-CF-02), as `o1553_rt`, `o1553_bc` and `o1553_bm` do, for a memory port
outside the core; `o1553_core` passes `RamRdLatency_g` + `EccPipeline_g` + 1, 2 to 7 (CORE-ST-02), so its largest
value is 7. `T_min` grows with `MemLatency_g` and falls with the clock frequency: beside the BM it is 11 to 30 us at
22 MHz, and the gap of 4 us from 24 MHz with `MemLatency_g` up to 7 and from 26 MHz with 8. Without the BM every
deadline holds from 16 MHz with every `MemLatency_g`, also for a message right after the frame synchronization. With
the BM at its limit DB-TM-01 holds at 16 MHz (the selection takes at most 20 us of 68 us, the refill 79 us of
700 us), DB-TM-02 from 20 MHz (at 16 MHz the receive copy takes up to 103 us of 68 us), and DB-TM-03 from 20 MHz with
`T` at least `T_min`.

`T_min` arises only when the BC distributes to one RT in consecutive frames. ECSS gives the RT the whole frame after
the DTD for its evaluation (8.6.1.2b); with QoS '1' the BC reads the DTC not earlier than the second frame after the
DTD and compares it with the last DTD it sent (8.6.1.1n, p). The description of the service in clause 4.5.5.4, which
clause 4.5 marks as an informal description (4.5.1), gives the resulting rates (Figures 4-20 to 4-22): the buffers of
a block are free for the next block in a following frame, at most one block per RT every second frame with Best
Effort QoS and every fourth frame with Verified Length QoS. At these rates no message of the next block reaches the
subaddresses of a block in the frame of its evaluation, and none of its deadlines starts at the frame
synchronization. The specification allows one DTD per frame (section 4.1), beyond these rates; then the first message
of a frame to a data block subaddress of the RT starts `T_min` after the frame synchronization message at the
earliest, an integration constraint on the bus profile (user guide, section 9). ECSS 8.3 does not fix what follows the
frame synchronization message: it puts that message at the start of every frame (8.3.1.1g, 8.3.2.1c) and lets the BC
fix the start time of each message relative to the start of the frame (8.3.3a, b, optional), with which a bus profile
places that first message after `T_min`.

The longest evaluation, a mode 1 block of 4096 bytes with 2016 words written as zeros, takes at most 1040 us, a
1024-byte mode 0 block at most 578 us. A frame lasts at least 1/256 s, 3.9 ms (ECSS 8.3.2.1a, b; with the time service
1/256 of the time synchronization period, 8.3.1.1b, whose recommended value is one second, 8.2.2.1d), and a frame
that carries a 1024-byte block and its DTD (8.6.1.1m) about 11 ms, so a frame lasts longer than the evaluation of its
block.

The verification (TC-DB-09) runs the paths with the memory model holding every request of DB-1 for these loads, at
16 MHz without the BM and at 20 MHz with it, each with `MemLatency_g` 3 and 8: the one-word messages right after the
frame synchronization at `T_min`, which meet every deadline; at 20 MHz with the BM and `MemLatency_g` 8, where the
shortest gap lies below `T_min` at every phase of the load, at the shortest gap, where `Stat_DbtLate` and the event
"overflow" show the missed deadline (DB-TM-04); blocks at the rates of the standard, one every second frame with QoS
'0' and every fourth with QoS '1', with no deadline missed; and the log of the requests of DB-1, which the
verification report sets beside the model.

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
