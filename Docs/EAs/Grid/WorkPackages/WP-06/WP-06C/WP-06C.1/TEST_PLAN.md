# WP-06C.1 — Test Plan

สถานะ: IMPLEMENTATION AUTHORIZED โดย Product Owner วันที่ 2026-12-01

## Preconditions
- อ่าน `AGENTS.md`, เอกสารนี้ และ [WP-06C shared SPEC](../SPEC.md).
- Fresh pre-change no-trade Grid Regression baseline: ผู้ใช้รายงานว่าชุด Grid tests ทั้งหมด PASS หลัง WP-06B CR-06 เมื่อ 2026-12-01; working tree ก่อน handoff สะอาด (ไม่มี staged/unstaged/untracked changes).
- ใช้ Fake Execution/Event/History/Position/Storage ports สำหรับ Unit Tests; ห้ามส่ง Trade Request.
- ผู้ใช้เป็นผู้รัน MetaEditor/MT5 tests; Implementer compile affected programs ตาม Developer compile gate เมื่อ environment ใช้ได้.

## Required Test IDs

| ID | Scenario | Expected |
|---|---|---|
| C-01 | Initial executable quote outside Bounds | ไม่ส่ง request; WAIT_INITIAL_ENTRY |
| C-02 | Initial BUY/SELL quote inside Bounds | Typed Intent มี config snapshot ครบ และส่ง request เพียงหนึ่งครั้ง |
| C-03 | Intent append/flush failure | ไม่ส่ง Trade Request |
| C-04 | Accepted/PLACED แต่ Deal/Position evidence ยังไม่ครบ | unresolved; ไม่มี Anchor/ACTIVE; suppress duplicate |
| C-05 | Rejected/terminal no-fill พร้อม exact-order evidence ครบและยืนยัน zero Entry Deal | Type 8 durable resolution; กลับ WAIT_INITIAL_ENTRY; ไม่มี Anchor |
| C-06 | Actual fill ต่างจาก request quote | Anchor ใช้ราคาจาก Deal จริง |
| C-07 | Partial Deals หลายรายการแต่ Position Identifier เดียว | VWAP และ aggregate volume ถูกต้อง |
| C-08 | หลาย Position Identifiers หรือ overfill | Recovery Error; no Bootstrap |
| C-09 | Snapshot incomplete/unstable หรือ ownership mismatch | no Bootstrap; gate closed |
| C-10 | Bootstrap append/flush failure | ไม่มี partial config/Anchor/mapping/ACTIVE |
| C-11 | Durable append ผ่านแต่ publish ล้มเหลว | gate closed; replay publish ได้ครั้งเดียว |
| C-12 | Valid Initial Bootstrap | canonical projection มี captured config, Anchor, geometry, Mapping และ ACTIVE ครบ |
| C-13 | Restart/replay หลัง Bootstrap commit | restore state เดิม; no second Bootstrap |
| C-23 | Reinitialize ระหว่าง unresolved Intent ที่มี durable accepted result + exact Order Ticket | restore Request ID/config เดิม; no duplicate request |
| C-24 | Inputs เปลี่ยนระหว่าง unresolved Intent | in-flight request ใช้ snapshot เดิม; Inputs ใหม่ไม่แก้ Intent |
| C-25 | No-fill durable resolution หลัง Inputs เปลี่ยน | ทิ้ง snapshot attempt เก่า; retry capture Inputs ใหม่ |
| C-26 | Fill สำเร็จหลัง Inputs เปลี่ยน | Bootstrap ใช้ captured config; Inputs ใหม่เป็น pending changes |
| C-27 | Restore unresolved Intent พร้อม durable accepted Order Ticket | restore captured config; no fabricated Anchor/geometry; no new request |
| C-28 | Stable Position snapshot มี average open price | เทียบ Deal VWAP กับ POSITION_PRICE_OPEN ภายในหนึ่ง tick |
| C-29 | Intent malformed/duplicate-conflicting/unsupported version | Recovery Error; no request/bootstrap |
| C-30 | Bootstrap record config ไม่ตรง originating Intent | Reducer reject; no partial publication |
| C-31 | Fresh instance | empty pre-config snapshot sequence 0 durable ก่อน Intent/request |
| C-32 | Restart หลัง empty manifest แต่ก่อน Intent | valid EMPTY_PRECONFIG; WAIT_INITIAL_ENTRY |
| C-33 | Restore Intent หลัง Inputs เปลี่ยน | captured config เดิม; no duplicate |
| C-34 | Finalized Initial NO_FILL | append Type 8 ก่อนเริ่ม attempt ใหม่ |
| C-35 | Crash หลัง Type 8 append ก่อน Reducer publish | replay clears attempt exactly once |
| C-36 | Finalized positive fill + matching Stable Position | Type 9 commits config, Anchor, geometry, Mapping, ACTIVE atomically |
| C-37 | Type 9 append สำเร็จแต่ publish failure | gate closed; replay restores once; no second Bootstrap |
| C-45 | เปิด Production Snapshot Storage v1 files ด้วย code ใหม่ | backward-compatible replay |
| C-46 | Record Type 8/9 ภายใต้ envelope v1/v2 | reject 8/9 under v1; accept valid 8/9 under v2 |
| C-48 | Restore Initial Intent แต่ไม่มี durable Execution Result | Recovery Error; ห้าม resubmit |
| C-49 | Initial Deal VWAP นอก captured Bounds เพราะ slippage | Recovery Error; preserve evidence; no Anchor/geometry promotion, no Bounds shift, no automatic close; gate closed |

## Regression
- WP-06A Bootstrap/Recovery และ Fixed Lot migration/schema tests.
- WP-06B Deal correlation/finalization tests.
- Reducer, Snapshot Storage, Journal rotation/compatibility tests.
- Open Position Snapshot/Reconciliation tests รวม POSITION_PRICE_OPEN stability.
- Entry Pipeline/Adapter tests.
- Full latest no-trade Grid Regression suite.

## Safety / Reporting
- Unit Tests ห้ามเรียก CTrade, OrderSend หรือส่ง Trade Request.
- ห้ามรัน Demo/Live/Strategy Tester trade execution.
- Implementer compile affected programs และรายงานแต่ละโปรแกรม 0 errors / 0 warnings; ไม่ compile = ระบุชัดเจน.
- ผู้ใช้รายงานผล runtime tests; compile evidence ไม่ใช่ runtime evidence.
- Test failure ใด ๆ ให้หยุด forward progress และแก้เฉพาะ C.1 ก่อน.
