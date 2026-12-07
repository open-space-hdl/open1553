# o1553_dbt: Specification

## 1. Overview

`o1553_dbt` is the data block transfer engine of Open1553. In phase d it contains the RT engine (architecture block
DB-1): it runs the RT side of the Data Block Transfer service of ECSS 8.6 in hardware, so that an RT conforms to it
without real-time software. It evaluates the distribution transfer descriptors (DTD) that the BC sends to subaddress
27, delivers each accepted block into a ring in the buffer memory and maintains the distribution transfer confirmation
(DTC); it places the blocks that the host submits for acquisition into the transmit subaddresses, maintains the
acquisition transfer request (ATR) and evaluates the acquisition transfer confirmation (ATC) that the BC sends to
subaddress 28. The BC engine (DB-2) follows in phase e.

| Block | Function |
| --- | --- |
| DB-1 | RT engine: distribution (DTD, DTC, reassembly from flat or deep subaddressing), acquisition (ATR, ATC, segmentation), block counts, quality of service, protocol resets, the ring of the distributed blocks |

The engine works on the buffer memory as the host software of release 0.3 does, with the publication and the buffer
switch of D9: it reads the message counts, status words and published buffers of the receive subaddresses, and
writes the transmit buffers and the selection of their control words. It takes the frame synchronization and the
reset of the RT and the transmit buffer in use from outputs of `o1553_rt` that exist since phase a; `o1553_rt` is not
changed. The core includes it with `IncludeDbt_g`; it runs in the RT role only. All blocks run in `Clk`. Clause
references: ECSS = ECSS-E-ST-50-13C, MIL = MIL-STD-1553B (Notice 2). The architecture decisions (D) and
interpretations (I) are those of the core [architecture](../../../docs/architecture.md), section 6.

Terms used below:

- DTD, DTC, ATR, ATC: the four protocol word pairs of ECSS Tables 8-3 to 8-6, two data words each: the DTD in a
  receive message to subaddress 27, the DTC in the transmit buffer of subaddress 27, the ATR in the transmit buffer of
  subaddress 28, the ATC in a receive message to subaddress 28. The field layout follows I3 (architecture section 4.1).
- SIZE: the 12-bit byte count of a protocol word pair; the value 0 stands for 4096 bytes. `B` = the byte count
  (SIZE, or 4096 for 0); `W` = ceil(`B` / 2) words. An odd `B` leaves a filler octet in the low byte of the last word.
- Segment: 64 bytes of a block in one message of 32 data words, the last segment `B` - 64 x (`n` - 1) bytes, `n` =
  ceil(`B` / 64) segments.
- Mode 0 (flat): segment `k` (0 to `n` - 1) in subaddress 11 + `k`. Mode 1 (deep): every segment in the one mode 1
  subaddress `Cfg_DbtM1Sa`, one message after the other.
- Frame synchronization: a valid frame synchronization message to the RT (mode code 17), reported by `o1553_rt` as
  the one-cycle pulse `Rt_FrameSync` with its data word on `Rt_SyncData` (D19, RT-SV-03). The communication frame at
  the RT is the time between two of them (D33).
- RT reset: the activation of DB-1 and the mode command reset remote terminal (`Rt_ResetReq`, I4); I28.
- Half bit: 0.5 us, `H` = `ClkFreq_g` / 2 MHz clock cycles.
- The configuration inputs `Cfg_Dbt*` are register fields of `o1553_host` (register map 0.4); architecture section 3
  lists them.

## 2. Requirements

### 2.1 Interfaces

| ID | Requirement | Clauses |
| --- | --- | --- |
| DB-IF-01 | DB-1 shall access the buffer memory through one memory port: requests as a valid / ready stream of 13-bit word address, write flag and 16 data bits; for every read one response, in the order of the requests, with the data and the double error flag of the ECC. It shall make no request before `Mem_InitDone`. | none |
| DB-IF-02 | DB-1 shall take from `o1553_rt` the frame synchronization (`Rt_FrameSync`, `Rt_SyncData`), the reset request (`Rt_ResetReq`) and the transmit buffer in use (`Stat_TxInUse`, `Stat_TxInUseSa`, `Stat_TxInUsePend`, `Stat_TxInUseBuf`), and shall have no output to `o1553_rt`, `o1553_codec` or any other protocol engine. | ECSS 8.6.1.2b, 8.6.2.2m |
| DB-IF-03 | DB-1 shall take its configuration as levels and its commands as one-cycle pulses from the register file, and present its state as levels and its events as one-cycle pulses (architecture section 3). | none |
| DB-IF-04 | DB-1 shall take whether the BC is active (`Stat_BcActive`) for DB-EN-01. | none |

### 2.2 Enable

| ID | Requirement | Clauses |
| --- | --- | --- |
| DB-EN-01 | DB-1 shall be active (`Stat_DbtActive`) while `Cfg_DbtEn` = '1', the BC is not active and the buffer memory is initialised. When it becomes active it shall take `Cfg_DbtRingBase`, `Cfg_DbtRingSize`, `Cfg_DbtAcqBase`, `Cfg_DbtM1En` and `Cfg_DbtM1Sa` and keep them while it is active, start the write index and the sequence number at 0, and perform an RT reset (DB-RS-01). | ECSS 8.6.1.2c, 8.6.2.2a |
| DB-EN-02 | While DB-1 is not active it shall make no memory request and give no event, and its state machines shall be in their idle state. | none |
| DB-EN-03 | When DB-1 becomes inactive it shall make no further memory request after the one in progress: a block not yet delivered shall not be delivered (the write index does not advance over it), and the DTC, the ATR and the control words keep the values last written. The write index and the lost count shall keep their values until DB-1 becomes active again. | none |
| DB-EN-04 | While DB-1 is active it shall be the only writer of the control words and transmit buffers of subaddresses 11 to 28; it shall change only bit 0 (selected transmit buffer) of a control word and keep the other bits as read (DB-FT-05 excepted). | (D9, D32) |

### 2.3 Watching the subaddresses

| ID | Requirement | Clauses |
| --- | --- | --- |
| DB-WA-01 | While active, DB-1 shall read the message counts of subaddresses 1, 27 and 28 receive and, with `Cfg_DbtM1En` = '1', of the mode 1 subaddress receive, each at least once every 8`H` cycles plus the waits of its memory port, and shall take a count that differs from the one read before as new messages. From a frame synchronization to the decision of its evaluation the reads of DB-WA-05 shall take the place of these reads. | ECSS 8.6.1.2a, 8.6.2.2m, 8.7.3h |
| DB-WA-02 | DB-1 shall read the words of a published receive buffer with the sequence lock of D9: the message count, the receive status word (published buffer, word count, broadcast flag), the words, and the message count again. The words shall be taken only when both counts are equal; otherwise the message is missed (DB-TM-04). A message with the broadcast flag shall not be taken (I29). | (D9); ECSS 8.6.1.2a |
| DB-WA-03 | A new valid message to subaddress 27 receive with two data words shall be the received DTD; DB-1 shall show that a DTD waits for its evaluation (`Stat_DbtDtdPending`) until the next frame synchronization. A later DTD before that frame synchronization shall replace it. | ECSS 8.6.1.2a, b |
| DB-WA-04 | A new valid message to subaddress 1 receive with at least two data words whose word 1 has bit 0 (bit 15 of ECSS Table 8-10, I3) set shall reset the acquisition protocol (DB-RS-02). | ECSS 8.7.3c, h |
| DB-WA-05 | At each frame synchronization DB-1 shall read the message counts of subaddresses 11 to 26, 27, 28 and 1 receive; the counts of one frame synchronization are the reference of the evaluation at the next one. After the evaluation at a frame synchronization (or at once when no DTD waits) the mode 1 collection shall start again empty. | ECSS 8.6.1.1m, 8.6.1.2a, b, 8.6.2.2m, 8.7.3h |

### 2.4 Distribution

| ID | Requirement | Clauses |
| --- | --- | --- |
| DB-DI-01 | At the first frame synchronization after a received DTD, DB-1 shall evaluate that DTD once, against the DTC it maintains (D33). Without a frame synchronization no DTD shall be evaluated. A DTD whose frame synchronization comes while the evaluation of the frame before still runs shall not be evaluated, whether DB-1 has read it before that frame synchronization or not; `Stat_DbtLate` and the event "overflow" shall show it. | ECSS 8.6.1.2b |
| DB-DI-02 | A DTD with the reset flag '1' shall set the DTC to the reset flag '1', the error flag '0' and SIZE, mode, SA and block count copied from the DTD; a block collected since the previous evaluation shall be discarded; the event "reset" shall be given. | ECSS 8.6.1.2b3, c |
| DB-DI-03 | A DTD with the reset flag '0' and a mode that DB-1 does not support shall be ignored and the DTC kept: mode 1 while `Cfg_DbtM1En` = '0' or with an SA other than `Cfg_DbtM1Sa`, and mode 0 with `B` above 1024 (I27). | ECSS 8.6.1.2b2 |
| DB-DI-04 | A DTD with the reset flag '0', a supported mode and the block count of the DTC shall be ignored and the DTC kept (no new data). | ECSS 8.6.1.2b1d |
| DB-DI-05 | For a DTD with the reset flag '0', a supported mode and another block count, the correctly received bytes shall be (I26): in mode 0, the bytes of each segment `k` whose subaddress 11 + `k` received a new message in the frame of the DTD (since the frame synchronization before it, DB-WA-05) with the word count of that segment; in mode 1, the data words of the new messages to the mode 1 subaddress in the frame of the DTD, in their order, two bytes each, at most `W` words. | ECSS 8.6.1.2b1, e, f, 8.6.1.1m |
| DB-DI-10 | A message to the mode 1 subaddress (one of 11 to 26) shall count for one block only, in the mode of its DTD: in mode 0 as the segment of its subaddress, in mode 1 as a message of the collection. The evaluation of a DTD of mode 0 shall discard the mode 1 collection of its frame. | ECSS 8.6.1.2e, f |
| DB-DI-06 | With QoS '0' the block shall be accepted; with QoS '1' it shall be accepted when the correctly received bytes equal `B` rounded up to even. A block with QoS '1' and another count shall not be delivered: the DTC shall get SIZE, mode, SA and block count of the DTD with the error flag '1' and the reset flag '0', and the event "length error" shall be given. | ECSS 8.6.1.2b1a to c |
| DB-DI-07 | An accepted block shall be delivered as a record into the ring (DB-RG-01) and the DTC shall get SIZE, mode, SA and block count of the DTD with the error and reset flags '0'; the event "block" shall be given. A block of QoS '0' with fewer correctly received bytes than `B` shall be delivered with the flag "incomplete" and the words of the missing segments as found in the buffers (mode 0) or zero (mode 1). | ECSS 8.6.1.2b1a, b, d, e, f |
| DB-DI-08 | An accepted block that does not fit into the ring (DB-RG-02) shall not be delivered and the DTC kept; the lost count shall count it and the event "overflow" shall be given (D34). | ECSS 8.6.1.2b1 |
| DB-DI-09 | DB-1 shall write the DTC into subaddress 27 transmit with the buffer switch of D9: both words into the buffer that is neither selected nor in use, then the selection; the RT then transmits both words of the new DTC or both of the one before. | ECSS 8.6.1.2a, c |

### 2.5 Acquisition

| ID | Requirement | Clauses |
| --- | --- | --- |
| DB-AQ-01 | While DB-1 is active, the command `Cmd_DbtAcqSubmit` with `Cfg_DbtAcqSize`, `Cfg_DbtAcqQos` and `Cfg_DbtAcqMode` shall start an acquisition transfer of the `W` words at `Cfg_DbtAcqBase` when no transfer is being prepared or outstanding and no reset is outstanding, the mode is supported (mode 1 only with `Cfg_DbtM1En` = '1') and in mode 0 `B` is at most 1024; a write of the DTC or the ATR in progress or still to come shall not refuse it, and the transfer starts once that write has ended. Otherwise it shall be refused: no memory request, `Stat_DbtRefused` set. While DB-1 is not active, `Cmd_DbtAcqSubmit` and `Cmd_DbtAcqReset` shall have no effect (DB-EN-02): no memory request, the state and `Stat_DbtRefused` unchanged. | ECSS 8.6.2.2b, f |
| DB-AQ-02 | In mode 0 DB-1 shall write segment `k` into a transmit buffer of subaddress 11 + `k` and select it, for every segment, before it writes the ATR (buffer switch of D9). | ECSS 8.6.2.2b, g, h, i |
| DB-AQ-03 | In mode 1 DB-1 shall write the first segment into a transmit buffer of the mode 1 subaddress and select it, and the second segment into its other buffer, before it writes the ATR. When the RT has taken the selected buffer for a transmit message of the subaddress (`Stat_TxInUsePend` = '0'), DB-1 shall select the buffer with the next segment; when that message has ended, it shall write the segment after the next one into the buffer that the RT took. | ECSS 8.6.2.2b, j, k, l |
| DB-AQ-04 | DB-1 shall then write the ATR into subaddress 28 transmit with the buffer switch of D9 (consistent pair): reset flag '0', QoS and mode of the transfer, SA 11 in mode 0 or the mode 1 subaddress in mode 1, SIZE, and the next acquisition block count: 1 after a reset, otherwise the count before plus 1, 1 after 255. The transfer is then outstanding. | ECSS 8.6.2.2c, d, e |
| DB-AQ-05 | While a transfer is outstanding, at every frame synchronization DB-1 shall read the ATC if a new message to subaddress 28 receive has come: an ATC with the outstanding block count shall end the transfer as completed (QoS '0'), successful (QoS '1', error flag '0') or unsuccessful (QoS '1', error flag '1'); the result shall be shown (`Stat_DbtAcqResult`) and the event "acquisition done" given. An ATC with another block count shall be ignored. | ECSS 8.6.2.2m2 to m4 |
| DB-AQ-06 | DB-1 shall count the frame synchronizations since the ATR of the outstanding transfer or reset request was written (`Stat_DbtFrames`, 8 bits, saturating). | ECSS 8.6.2.2f |

### 2.6 Protocol resets

| ID | Requirement | Clauses |
| --- | --- | --- |
| DB-RS-01 | An RT reset (activation, `Rt_ResetReq`) shall set the DTC to reset flag '1' and all other fields 0, discard a collected block, and reset the acquisition protocol (DB-RS-02). | ECSS 8.6.1.2c, 8.6.2.2a, d4 (I28) |
| DB-RS-02 | A reset of the acquisition protocol (DB-RS-01, DB-WA-04, the command `Cmd_DbtAcqReset`) shall end an outstanding or a starting transfer without a result and write the ATR with the reset flag '1', QoS '0', mode '0', SA 11, SIZE 0 and block count 0; the reset is then outstanding. | ECSS 8.6.2.2a, d, 8.7.3h |
| DB-RS-03 | While the reset is outstanding, at every frame synchronization DB-1 shall read the ATC if a new message to subaddress 28 receive has come; an ATC with the reset flag '1' shall complete the reset: the ATR shall get the reset flag '0' with block count 0 (I28), the next transfer the block count 1, and the event "reset" shall be given. An ATC with the reset flag '1' while a transfer is outstanding shall complete a reset in the same way and end the transfer with the result "reset". | ECSS 8.6.2.2m1 |

### 2.7 Ring

| ID | Requirement | Clauses |
| --- | --- | --- |
| DB-RG-01 | The ring shall be the `S` words from `Cfg_DbtRingBase` (`S` = `Cfg_DbtRingSize`, 64 to 8192 words); ring word `i` is memory word `Cfg_DbtRingBase` + `i` modulo 8192. A block record (4 header words and `W` data words, architecture section 4.2) shall be written at ring words `w` to `w` + `L` - 1 modulo `S` (`w` the write index). The filler octet of an odd `B` shall be written as zero. | ECSS 8.6.1.2d |
| DB-RG-02 | A record shall be written only when it fits: `L` <= `S` - 1 - ((`w` - `Cfg_DbtRdIdx`) modulo `S`), with the read index of the host in `Cfg_DbtRdIdx`, which acts at once. The write index (`Stat_DbtWrIdx`) shall advance by `L` modulo `S` only after every word of the record has been written. | none |
| DB-RG-03 | DB-1 shall write only ring words, the transmit buffers and control words of DB-EN-04, and read only the descriptors and buffers of the subaddresses of section 2.3, the control words it changes, the acquisition buffer (`W` words at `Cfg_DbtAcqBase`) and ring words. | none |
| DB-RG-04 | Each delivered record shall carry a sequence number, counting the delivered records modulo 2^16 from 0 at the activation. The lost count (`Stat_DbtLost`, 16 bits) shall saturate and be cleared by `Cmd_DbtClr`. | none |

### 2.8 Timing

| ID | Requirement | Clauses |
| --- | --- | --- |
| DB-TM-01 | In mode 1 acquisition, with transmit commands to the mode 1 subaddress at the shortest intermessage gap (4 us) and every memory port of higher priority loaded to its limit (architecture section 7), every segment shall be transmitted in its order, each once. | ECSS 8.6.2.2j to l |
| DB-TM-02 | In mode 1 distribution, with receive messages to the mode 1 subaddress at the shortest intermessage gap and the RT and the host loading their memory ports to their limits, the words of every message shall be taken (DB-WA-02) before the next message to the subaddress is published; with the BM active and loading its port to its limit as well, from a clock frequency of 20 MHz (architecture section 7). | ECSS 8.6.1.2b1, f |
| DB-TM-03 | Under the load of DB-TM-02 (with the BM active, from a clock frequency of 20 MHz), the counts of DB-WA-05 shall be read, and in the evaluation of a DTD each segment of a mode 0 block of up to 1024 bytes taken, before a new message to its subaddress can be published after the frame synchronization, when the first message of the new frame to a data block subaddress starts at least `T_min` after the end of the frame synchronization message (architecture section 7). | ECSS 8.6.1.2b |
| DB-TM-04 | When a deadline of DB-TM-01 to DB-TM-03 is missed (the RT takes a transmit buffer whose next segment is not yet written; a receive count changes during the sequence lock of DB-WA-02, or advances by two or more between two watch rounds), DB-1 shall set `Stat_DbtLate` and give the event "overflow"; the missed message contributes no correctly received bytes (DB-DI-05). A missed deadline may also cost the mode 1 block of the next frame: when a block of QoS '1' is refused after the evaluation has reserved its record space, the mode 1 collection of the next frame shall be dropped and that block refused and counted as DB-DI-08 states, the DTC unchanged and the ring contiguous (architecture section 5.1). | none |

### 2.9 Events

| ID | Requirement | Clauses |
| --- | --- | --- |
| DB-EV-01 | DB-1 shall give one-cycle events: "block" (DB-DI-07), "length error" (DB-DI-06), "acquisition done" (DB-AQ-05, DB-RS-03), "reset" (DB-DI-02, DB-RS-03) and "overflow" (DB-DI-08, DB-TM-04). | ECSS 7.5.1a |

### 2.10 Fault tolerance and bounded waits

| ID | Requirement | Clauses |
| --- | --- | --- |
| DB-FT-01 | From an illegal state the distribution state machine shall return to its idle state, the acquisition state machine and the memory job unit through a reset of the acquisition protocol (DB-RS-02); the reset shall bring every register to its reset value. | none |
| DB-FT-02 | Every wait of DB-1 shall have the bound of section 3, and every timer shall end its wait at or beyond its limit (`>=`). | none |
| DB-FT-03 | A protocol word (DTD, ATC, word 1 of subaddress 1), a message count or a receive status word read with a double error shall not be acted on; `Stat_DbtDed` shall be set. A word of a block read with a double error shall be written as read, and the record shall have the flag "double error". | none |
| DB-FT-04 | A word of the acquisition buffer read with a double error before the ATR is written shall end the submitted transfer without an ATR, with the result "double error" and the event "acquisition done"; after the ATR (mode 1) the word shall be written as read and the result of the transfer shall carry the flag "double error". | none |
| DB-FT-05 | A control word read with a double error shall be written with the new selection in bit 0 and '0' in bits 1 to 15: no event record (bit 1) and no interrupt (bit 2) for the messages of the subaddress, bits 15 to 3 '0' as the layout has them (architecture section 6.2); `Stat_DbtDed` shall be set. | none |
| DB-FT-06 | DB-1 shall not hold back the RT, the codec, the host or another protocol engine: its memory requests have the lowest priority of the protocol engines (D8) and it has no other output to them. | none |

### 2.11 Configuration

| ID | Requirement | Clauses |
| --- | --- | --- |
| DB-CF-01 | `ClkFreq_g` shall be that of the codec; DB-1 shall stop the elaboration for a `ClkFreq_g` that the codec does not accept. | none |
| DB-CF-02 | `MemLatency_g` (1 to 8) shall be the latency of the memory port in clock cycles from the acceptance of a read to its response. | none |
| DB-CF-03 | `Cfg_DbtRingSize` shall be bounded to 64 to 8192 words; a `Cfg_DbtM1Sa` outside 11 to 26 (the data block subaddresses of ECSS Table 6-1) shall leave mode 1 unsupported; mode 1 shall be off after the reset (`Cfg_DbtM1En` reset value '0'). | ECSS 6.4a, 8.6.1.2b2 |

## 3. Waits and counters

| Wait or counter | Start | End | Bound |
| --- | --- | --- | --- |
| Watch round | The start of the previous round | The reads of DB-WA-01 | 8`H` + 2 cycles plus the waits of the memory port; none from a frame synchronization to the decision of its evaluation (architecture section 7) |
| Frame round | Frame synchronization | The reads of DB-WA-05 | 19 reads in 5 jobs after at most one job or chunk of lower priority and one mode 1 transmit selection (architecture section 7) |
| Buffer switch | A buffer to write | The buffer neither selected nor in use | One transmit message of the subaddress (at most 33 words of 40`H` cycles after its command) |
| DTD evaluation | Frame synchronization | DTC written, record written or refused | The evaluation times of architecture section 7: at most 578 us for a mode 0 block of 1024 bytes and 1040 us for a mode 1 block of 4096 bytes with 2016 words written as zeros, at 20 MHz beside the BM |
| Acquisition preparation | `Cmd_DbtAcqSubmit` | ATR written | At most 2 x 512 + 16 memory requests and one buffer switch per segment |
| Outstanding transfer or reset | ATR written | ATC, or a reset | None in DB-1: the host keeps the time-out (ECSS 8.6.2.2f note) with `Stat_DbtFrames` |
| Frames since the request | ATR written | ATC or reset | 255, saturating |
| Lost count | Activation | `Cmd_DbtClr` | 2^16 - 1, saturating |
| Sequence number | Activation | Next activation | Modulo 2^16 |

## 4. Partner behaviour

### 4.1 Bus controller

A BC that uses the service sends, for each RT, a DTD with the reset flag before the first distribution, the segments
of a block and its DTD within one communication frame, one DTD per frame, and reads the DTC not earlier than the second
frame after the DTD (ECSS 8.6.1.1a, m, n). It polls the ATR, acquires a block in one frame and sends the ATC in that
frame or by the second frame after it, and resets the acquisition protocol at its start with the reset services
command (ECSS 8.6.2.1c to j, 8.7.3h). It sends a frame synchronization message at the start of every frame (ECSS 8.3.1,
8.3.2); DB-1 needs it, and evaluates nothing without it (user guide, integration constraints). It sends the segments
of a mode 0 block in the order of their subaddresses, from SA 11 on (ECSS 8.6.1.1g); the deadlines of DB-TM-03 rest
on this order, and another order may miss them, which `Stat_DbtLate` shows. A frame is longer than the evaluation of
its block (architecture section 7). At the rates of the standard, one block per RT every second frame or less often
(ECSS 8.6.1.2b, 8.6.1.1n, p; described in 4.5.5.4), no message of the next block reaches the subaddresses of a block in
the frame of its evaluation. A BC that distributes to one RT in consecutive frames starts the first message of a frame
to a data block subaddress of the RT at least `T_min` after the end of the frame synchronization message (architecture
section 7; user guide, integration constraints); an earlier message may miss a deadline of DB-TM-03, which
`Stat_DbtLate` shows. Messages follow each other with a gap of at least 4 us (MIL 4.3.3.7); a transmit
command is followed by the status word and the data words of the RT, a receive command by the data words of the BC.

### 4.2 Remote terminal

`o1553_rt` publishes a valid receive message after its status word: it writes the receive status word and then the
message count + 1, and writes the next message to the subaddress into the other buffer (RT-BF-01). It latches the
selected transmit buffer when it validates a transmit command and shows it as in use until the last data word has
been read (RT-BF-02). It pulses `Rt_FrameSync` with the data word of a valid mode code 17 and `Rt_ResetReq` for mode
code 8 (RT-IF-07). The RT answers the subaddresses that the illegal command tables allow; the host makes subaddresses
1 and 11 to 28 legal for the word counts of the protocol.

### 4.3 Host and buffer memory

The memory answers every read after `MemLatency_g` cycles; a request waits for the host access and for the requests of
the RT and the BM (D8). The host configures DB-1 while it is inactive, places the ring and the acquisition buffer where
no other block has a region (core architecture section 7.7), reads the records between its read index and the write
index and then writes the read index, writes a block into the acquisition buffer before it submits it and does not
change it until the transfer has ended, and does not write the control words and transmit buffers of DB-EN-04 while
DB-1 is active. If it does, the next write of DB-1 replaces what the host wrote, and the DTC and ATR pairs are
consistent only as DB-1 writes them (D32).

## 5. Error conditions

| Condition | Detection | Response |
| --- | --- | --- |
| DTD of an unsupported mode | Mode, SA and SIZE of the DTD | Ignored, DTC kept (DB-DI-03) |
| DTD without new data | Block count equal to that of the DTC | Ignored, DTC kept (DB-DI-04) |
| Block of QoS '1' with a wrong number of bytes | Correctly received bytes against SIZE | Not delivered, DTC error flag, event "length error" |
| Block of QoS '0' with missing bytes | Correctly received bytes against SIZE | Delivered with the flag "incomplete" |
| Ring full | Free words against the record length | Not delivered, DTC kept, lost count, event "overflow" |
| Deadline missed | Buffer taken before its segment, receive count advanced by two | `Stat_DbtLate`, event "overflow" |
| Submit while a transfer is being prepared or outstanding or a reset is outstanding, or of an unsupported mode | State and configuration | Refused, `Stat_DbtRefused` |
| ATC with another block count | Block count | Ignored |
| Double error in a protocol word, count or status word | ECC flag of the read | Not acted on, `Stat_DbtDed` |
| Double error in a block word | ECC flag of the read | Written as read, flag "double error" |
| Double error in the acquisition buffer | ECC flag of the read | Before the ATR: transfer ended, result "double error"; after it: written as read, result flag |
| Double error in a control word | ECC flag of the read | Written with the new selection and the other bits '0', `Stat_DbtDed` |
| Message with the broadcast flag | Receive status word | Not taken (I29) |
| No frame synchronization | (none) | No evaluation; `Stat_DbtDtdPending` stays set |
| Illegal state | `when others` | Idle state |

## 6. Configuration parameters

| Generic | Default | Range | Description |
| --- | --- | --- | --- |
| `ClkFreq_g` | (none) | 16 MHz to 400 MHz, integer multiples of 2 MHz | Clock frequency, that of the codec |
| `MemLatency_g` | 3 | 1 to 8 | Latency of the memory port |

## 7. Interpretation of the standard

| Clause | Statement | Interpretation |
| --- | --- | --- |
| ECSS 8.6.1.2b1 | The QoS check compares the number of correctly received bytes with the number of bytes of the DTD | The data words of the valid messages to the data subaddresses in the frame of the DTD (ECSS 8.6.1.1m), per segment with its word count in mode 0 (I26) |
| ECSS 8.6.1.1g, 8.6.2.1g1 | Mode 0 uses SA 11 on, 64 bytes per subaddress; the BC acquires at most 1024 bytes in mode 0 | SA 11 to 26 hold 1024 bytes before the protocol subaddresses; a mode 0 DTD with more bytes is a mode DB-1 does not support (I27) |
| ECSS 8.6.1.2b | Within the communication frame following the frame of the DTD | At the first frame synchronization after the DTD (D33) |
| ECSS 8.6.1.2c, 8.6.2.2d4 | After an RT reset the DTC fields are zero; the ATR reset flag also signals an RT reset | The activation of DB-1 and mode code 8 are RT resets; after the reset is granted the ATR shows the reset flag '0' with block count 0, which the BC takes as no new data (I28) |
| ECSS 8.6.1.1e7a | Block counts per RT address | Messages with the broadcast flag carry no protocol words or segments (I29) |
