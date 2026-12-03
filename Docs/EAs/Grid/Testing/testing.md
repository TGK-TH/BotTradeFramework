# คู่มือทดสอบ Grid

อัปเดตล่าสุด: 2026-11-26

## ก่อนเริ่ม

- เปิด Repository ที่เป็น Source of Truth: `BotTradeFramework`
- Compile Test EA ใน MetaEditor แล้วรันบนกราฟตามวิธีของ Test นั้น
- อ่านผลจากแท็บ Experts
- อย่าถือว่าการตรวจโค้ดผ่านหมายถึง Compile/Runtime ผ่าน
- Unit/Regression Test EA ไม่ส่งคำสั่งซื้อขายจริง; ข้อยกเว้นคือ Demo Integration Test ที่ระบุชัดเจนว่าต้องเปิด Safety Input และคลิก START บนบัญชี Demo เท่านั้น ควรตรวจ Source Code ก่อนรันหากไฟล์มีการเปลี่ยนแปลงภายหลัง

## Unit Tests: Framework

| ไฟล์ | สิ่งที่ทดสอบ | ผลที่ผู้ใช้รายงาน |
|---|---|---|
| `Experts/TGK/Tests/Framework/test_framework.mq5` | Smoke test ของ Test framework | ผ่าน |
| `Experts/TGK/Tests/Framework/test_framework_selftest.mq5` | ตรวจว่า Runner นับ Assertion ที่ล้มเหลวและ Test ที่ไม่มี Assertion ได้ถูกต้อง | ผ่าน |

ใน Self-test จะมี Diagnostic Probe ที่ตั้งใจพิมพ์ผล FAIL เพื่อทดสอบตัวตรวจจับ ความสำเร็จที่ใช้ตัดสินคือผลของ Outer Self-test Suite ที่ต้องเป็น PASS

## Unit/Integration Tests: Grid components

| ไฟล์ | สิ่งที่ทดสอบ | ผลที่ผู้ใช้รายงาน |
|---|---|---|
| `Experts/TGK/Tests/Grids/test_grid_types.mq5` | Enum และการกำหนด/อ่านค่าฟิลด์ของโครงสร้างข้อมูล | PASS (ผู้ใช้ยืนยัน Regression 11/11 เมื่อ 2026-11-07) |
| `Experts/TGK/Tests/Grids/test_grid_persistence.mq5` | Save/Restore, mismatch, invalid enum, Level State และ Delete | PASS (ผู้ใช้ยืนยัน Regression 11/11 เมื่อ 2026-11-07) |
| `Experts/TGK/Tests/Grids/test_grid_level_engine.mq5` | Two-sided levels, Anchor Re-entry, State transitions, Candidate selection และ exact crossing | PASS (ผู้ใช้รายงาน 2026-11-04) |
| `Experts/TGK/Tests/Grids/test_grid_level_runtime_coordinator.mq5` | Candidate handoff, one unresolved request, Deferred Candidate, initial Anchor registration, explicit Position mapping, partial/full close, durable Anchor activation และ Reducer/Coordinator context APIs | ผู้ใช้รายงาน Compile/Run ผ่าน 2026-11-18 หลังเพิ่ม context/epoch tests |
| `Experts/TGK/Tests/Grids/test_grid_entry_mapping_storage.mq5` | Append/Replay Journal, Schema/Sequence, large decimal identifier text, Instance isolation, Comment independence, incomplete tail และ malformed record; ไม่มี Trade Request | PASS (ผู้ใช้ยืนยัน Compile/Run และ Regression 12/12 เมื่อ 2026-11-12) |
| `Experts/TGK/Tests/Grids/test_grid_entry_mapping_reducer.mq5` | Typed Payload validation, deterministic replay, Request/Deal/Position mapping, partial fill/close, reset retention, geometry-derived Level Count, Snapshot codec และ direct tests สำหรับ context/mapping queries; ไม่มี Trade Request | ผู้ใช้รายงาน Compile/Run ผ่าน 2026-11-18 หลังแก้ out-of-range query ให้ใช้ index 200 |
| `Experts/TGK/Tests/Grids/test_grid_entry_mapping_snapshot.mq5` | Reducer Snapshot round-trip, dual Manifest Slot, Journal generation rotation, crash recovery, capacity และ bounded retention; ไม่มี Trade Request | PASS (ผู้ใช้ยืนยัน 2026-11-14) |
| `Experts/TGK/Tests/Grids/test_grid_entry_execution_policy.mq5` | Entry Policy pure-decision tests 44 Cases / 6 Groups; ไม่มี Trade API หรือ File I/O | ผู้ใช้รายงานว่า test files ผ่าน 2026-11-18; log ล่าสุดไม่ได้แจกแจงจำนวน cases |
| `Experts/TGK/Tests/Grids/test_grid_entry_execution_resolver.mq5` | Resolver/Caller provenance, stale context, fail-closed และ fresh mapping tests; ไม่มี Trade Request | ผู้ใช้รายงานว่า test files ผ่าน 2026-11-18 |
| `Experts/TGK/Tests/Grids/test_grid_entry_execution.mq5` | Entry Adapter Fake Port tests 13 cases: Persist-before-send, Policy/Identity gate, retcode, duplicate prevention, retry IDs, ticket precision, sequence mismatch และ Recovery lock; Test EA ไม่เรียก CTrade หรือ File I/O | Static PASS; ผู้ใช้รายงาน Compile/Run ผ่านเมื่อ 2026-11-19 |
| `Experts/TGK/Tests/Grids/test_grid_entry_execution_pipeline.mq5` | Entry Pipeline integration ด้วย Fake Port: Candidate → Resolver/Policy → Adapter → Coordinator request state; 9 cases P01–P08, P11; ไม่มี Real Trade Request | ผู้ใช้รายงาน Compile/Run ผ่านเมื่อ 2026-11-20 |
| `Experts/TGK/Tests/Grids/test_grid_runtime_restoration.mq5` | WP-05B Runtime Hydration no-trade tests B-01 ถึง B-13: persisted config, canonical Engine geometry, Anchor/Level/Position/Request hydration, reconciliation gate, failed hydration fail-closed | ผู้ใช้รายงาน Compile/Run PASS บน Source ล่าสุดหลัง Remediation รอบที่ 2 เมื่อ 2026-11-26 |
| `Experts/TGK/Tests/Grids/test_grid_identity.mq5` | Initialize และ Identity คงเดิมเมื่อเรียกซ้ำบนกราฟเดียว | ผ่าน |
| `Experts/TGK/Tests/Grids/test_grid_lifecycle.mq5` | Lifecycle + Persistence integration, Anchor restore, reset recovery และ safe error state | ผ่าน (ผู้ใช้รายงาน 2026-10-29) |
| `Experts/TGK/Tests/Grids/test_grid_state_machine.mq5` | Grid State Machine: Initial State, Anchor จาก Fill, Mode/Step Reset และ Recovery Error | ผ่าน (ผู้ใช้รายงาน 2026-10-27) |
| `Experts/TGK/Tests/Grids/test_grid_position_reconciler.mq5` | Ownership filtering ด้วย Symbol + Magic Number, close-attempt outcomes, fresh position reconciliation และ retry policy | ผ่าน (ผู้ใช้รายงาน 2026-10-29; ยืนยันซ้ำ 2026-10-30) |
| `Experts/TGK/Tests/Grids/test_grid_runtime_orchestrator.mq5` | ประสาน Lifecycle/Position Reconciler, reset-close retry, restart ระหว่าง reset และ safe recovery | ผ่าน (ผู้ใช้รายงาน 2026-10-30) |
| `Experts/TGK/Tests/Grids/test_grid_order_execution.mq5` | Ownership filtering, CLOSE_REQUIRED gate, retcode classification, aggregate batch result และ Adapter identity guard; ไม่มี trade request | ผ่าน (ผู้ใช้รายงาน 2026-10-31) |
| `Experts/TGK/Tests/Grids/test_grid_identity_multichart.mq5` | กราฟคนละหน้าต่างต้องได้ Instance ID และ Magic Number คนละค่า | ผ่าน |
| `Experts/TGK/Tests/Grids/test_grid_restart_persistence.mq5` | Restore Identity, Snapshot และ Level State หลัง Restore กราฟ/โปรไฟล์ | ผ่านหลังปรับเงื่อนไข Chart ID |

ผล Compile/Runtime ข้างต้นเป็นผลที่ผู้ใช้รายงานจาก MetaEditor/MT5 ไม่ใช่ผลจากการรันโดย Assistant. ผู้ใช้รายงานเมื่อ 2026-11-18 ว่า Compile/Run ผ่านครบหลังแก้ Reducer boundary test.

ณ 2026-11-26 มี Grid Test Sources 21 ไฟล์ใน Directory: 15 Component/Regression Tests ก่อน Policy Test, Policy Test EA 1 ไฟล์, Resolver/Caller Integration Test EA 1 ไฟล์, Entry Adapter Test EA 1 ไฟล์, Pipeline Test EA 1 ไฟล์, WP-05B Runtime Restoration Test EA 1 ไฟล์ และ Demo Integration Test 1 ไฟล์ที่แยก Safety Gate ออกจาก Regression Suite. Product Owner รายงานว่า WP-05B Test Suite และ Latest no-trade Grid Regression ผ่านบน Source ล่าสุดเมื่อ 2026-11-26. ให้ตรวจ Directory จริงก่อนนับ Full Regression ทุกครั้ง

ผู้ใช้รายงานเมื่อ 2026-11-18 ว่า Compile/Run Test ทั้งหมดผ่านหลังแก้ `test_grid_entry_mapping_reducer.mq5`: fixture มี valid normal level indices 0–199 ดังนั้น out-of-range query ใช้ index 200. ห้ามเริ่ม Phase ถัดไปก่อนผู้ใช้อนุมัติแยกต่างหาก

## Grid Entry CTrade Adapter — WP-03 (Complete; User-reported Compile/Run PASS 2026-11-19)

เพิ่ม `Include/BotTrade/Grid/GridEntryExecutionAdapter.mqh` และ `Experts/TGK/Tests/Grids/test_grid_entry_execution.mq5` (13 Test IDs E01–E13). Adapter บันทึก Entry Intent ก่อนเรียก Port; Production Port ใช้ `CTGKGridEntryMappingSnapshotStorage` และ `CTrade`; Test EA ใช้ Fake Port ในหน่วยความจำ จึงไม่มี Trade Request หรือ File I/O จากตัว Test.

Coverage: policy/identity/volume guards, BUY/SELL metadata, Intent → Trade → Execution Result ordering, intent write failure, result write failure lock, `DONE`/`DONE_PARTIAL`/`PLACED` awaiting reconciliation, `MARKET_CLOSED`, failed-send retry with sequence-derived Request ID, duplicate prevention, decimal ticket strings > 2^53, and Journal/Reducer sequence mismatch after uncertain write.

Static Review และ `git diff --check` ผ่าน; ผู้ใช้รายงานเมื่อ 2026-11-19 ว่า Compile และ Run Test ทั้งหมดหลัง WP-03 ผ่านใน MetaEditor/MT5. นี่เป็น User-reported PASS; Assistant ไม่ได้รัน MetaEditor/MT5 เอง. Test EA ใช้ Fake Port และไม่ส่ง Trade Request; Demo Integration Test ยังคงแยก Safety Gate และต้องได้รับอนุมัติแยกต่างหาก

## WP-04 Entry Pipeline Integration — Complete; user-reported Compile/Run PASS 2026-11-20

Contract และ Test Plan: [phase-grid-entry-pipeline-integration.md](../Phases/phase-grid-entry-pipeline-integration.md)

เพิ่ม `Include/BotTrade/Grid/GridEntryExecutionPipeline.mqh` เพื่อบังคับลำดับ Candidate → Resolver/Policy → Adapter → Runtime Coordinator request state. เพิ่ม `Experts/TGK/Tests/Grids/test_grid_entry_execution_pipeline.mq5` ซึ่งมี 9 Test IDs (P01–P08, P11) ใช้ Fake Port ในหน่วยความจำเท่านั้น. ผู้ใช้รายงานเมื่อ 2026-11-20 ว่า Compile และ Run Tests ทั้งหมดผ่าน รวม Test EA และ Grid Regression ที่เกี่ยวข้องหลังเพิ่ม coverage P08/P11.

Accepted `DONE`, `DONE_PARTIAL`, `PLACED` และผลที่ Adapter ต้อง Recovery จะคง Coordinator request เป็น unresolved; Pipeline ไม่สร้าง Position Mapping และไม่ตั้ง Level เป็น `ACTIVE`. Deal/Position reconciliation ยังเป็น dependency ของ WP-05.

## WP-05A.1 — Anchor State Model (Implemented; user-reported Compile/Test PASS; CTO Review APPROVED 2026-11-21)

Developer handoff:
- Specification: [SPEC.md](../WorkPackages/WP-05A/Phase-1.1/SPEC.md)
- Test Plan: [TEST_PLAN.md](../WorkPackages/WP-05A/Phase-1.1/TEST_PLAN.md)
- Trello Card: https://trello.com/c/K2y13ndo/12-wp-05a1-anchor-state-model (Done; user Compile/Test PASS; CTO APPROVED; user confirmed 2026-11-21)

Test Coverage: เพิ่ม 4 Test Blocks ครอบคลุม A01–A08 ใน `test_grid_entry_mapping_reducer.mq5`; Existing Reducer Suite เดิมคงไว้สำหรับ A09. ผู้ใช้รายงานเมื่อ 2026-11-21 ว่า Compile และ Run Tests ผ่านทั้งหมด. Unit Tests ใช้ In-memory Records และไม่มี Trade Request. Review Record: [CODE_REVIEW.md](../WorkPackages/WP-05A/Phase-1.1/CODE_REVIEW.md). Anchor State ยังไม่ Durable ข้าม Restart เพราะ Journal/Snapshot serialization เป็น Scope ของ WP-05A Cards ถัดไป.

## Grid Entry Mapping Storage — implementation foundation (ผ่านตามผลผู้ใช้รายงาน 2026-11-12)

เพิ่ม Test EA `test_grid_entry_mapping_storage.mq5` สำหรับ Append/Replay Journal โดยไม่มี Trade Request ผล Compile/Runtime ที่ผู้ใช้รายงานเมื่อ 2026-11-12: PASS ทั้ง Test ใหม่นี้และ Grid Regression Tests ทั้ง 12 ไฟล์ (รวม 13 Test EAs):
- Validate Symbol/Instance identity และชื่อไฟล์แยก Instance
- Append หลาย Record และตรวจ Sequence
- Round-trip Identifier ที่เกิน (2^{53}) ในรูป Decimal String
- ตรวจ Comment เป็น Opaque Payload ไม่ใช่ Mapping Key
- Ignore เฉพาะ Incomplete Tail และตัด Tail ก่อน Append ครั้งถัดไป
- Reject Complete Malformed Record

สถานะ: **PASS ตามผลผู้ใช้รายงาน 2026-11-12** — Compile ผ่านและ Test EA นี้พร้อม Grid Regression Tests ทั้ง 12 ไฟล์ผ่านใน MetaEditor/MT5 ผลนี้ยังไม่ครอบคลุม Typed Mapping Reducer, Write/Flush Failure Injection, Entry Policy หรือ CTrade Adapter


## Grid Entry Mapping Typed Reducer — ผ่านตามผลผู้ใช้รายงาน (2026-11-14)

เพิ่ม:
- `Include/BotTrade/Grid/GridEntryMappingReducer.mqh` — Pure Current-State Reducer สำหรับ Typed Payload v1; ไม่มี CTrade/OrderSend dependency และไม่อ่าน Order Comment
- `Experts/TGK/Tests/Grids/test_grid_entry_mapping_reducer.mq5` — Unit Test EA ใช้ Record fixtures เท่านั้น ไม่มี Trade Request

Test cases ที่เขียนไว้:
- Replay configuration และ Level State ก่อนสร้าง Entry Request
- Partial fill หลาย Deal ต่อ Position Identifier เดียว, Position Ticket refresh โดยคง Position Identifier และ Identifier ที่เกิน (2^{53}) ในรูป Decimal String
- Position Mapping ต้องผ่าน Execution Result + Deal Association + Instance ID/Symbol/Magic/Logical Target validation
- Partial close ลด Volume แต่คง Position Mapping และ Level ACTIVE; confirmed full close ลบ Position/Deal/Request mapping แต่คง Level WAIT_RETURN
- Completed Mode/Step Reset ลบ Level State เก่า; Reset ที่ยังมี Active Position ต้องถูกปฏิเสธ
- หนึ่ง Unresolved Request ต่อ Instance; PLACED ยังรอ Reconciliation; MARKET_CLOSED ปลด Request เพื่อให้เริ่ม Request ใหม่ได้
- ปฏิเสธ Position Identifier conflict, Magic mismatch, non-decimal Deal Ticket, unknown payload field และ Sequence gap

ผลตรวจจาก Assistant: ตรวจ whitespace/final newline, delimiter balance และยืนยันว่าไฟล์ใหม่ไม่มี Trade API call ผ่าน; ไม่ได้ Compile หรือ Run ใน MetaEditor/MT5

ผู้ใช้ยืนยันเมื่อ 2026-11-14 ว่า Compile/Run Test EA นี้และ Historical/Grid Regression Tests ทั้งหมดผ่านใน MetaEditor/MT5

สถานะ: **PASS ตามผลผู้ใช้รายงาน 2026-11-14**

## WP-05A.2 — Anchor State Transitions (Implemented 2026-11-23; User Verification PASS 2026-11-23; CTO Code Review CHANGES REQUESTED (CR-01, then CR-02/CR-03); CR-01 fix verified by user 2026-11-24; CR-02/CR-03 fix implemented 2026-11-24, MetaEditor Compile PASS 2026-11-24 (Freebuff via Wine), runtime re-verification pending)

SPEC: [WP-05A.2 SPEC](../WorkPackages/WP-05A/Phase-1.2/SPEC.md)
TEST_PLAN: [WP-05A.2 TEST_PLAN](../WorkPackages/WP-05A/Phase-1.2/TEST_PLAN.md)
Freebuff Task: [IMPLEMENTATION_TASK](../WorkPackages/WP-05A/Phase-1.2/IMPLEMENTATION_TASK.md)

Approved target test coverage:
- Anchor mapping confirmation activates Anchor State; Accepted execution result or Deal Association alone does not.
- Partial close updates remaining Volume / refreshed Ticket and retains ACTIVE.
- Full close uses Position Identifier and one reason-free atomic lifecycle transition; TP/SL/manual close distinctions are not part of Grid state.
- BUY/SELL quote-side equality, wrong-side and activation-crossing boundaries.
- `WAIT_RETURN` legacy replay/load normalization to `READY`; preserve `WAIT_ACTIVATION` numeric ordinal and reserve the legacy enum slot.
- State-based idempotency, duplicate snapshots, new Position at the same logical Level, restart/replay and crash boundaries.
- Append/flush/apply failures, invalid payloads, conflicting evidence and snapshot round-trip.
- No Closing Deal History integration and no test Trade Requests.

**Implementation state (2026-11-23):** Source and tests were implemented by Freebuff after the user-reported pre-change no-trade Grid Regression Baseline passed. The reducer/engine tests now assert the reason-free transition contract and `WAIT_RETURN` normalization. Evidence and any limitations are recorded in [IMPLEMENTATION_REPORT.md](../WorkPackages/WP-05A/Phase-1.2/IMPLEMENTATION_REPORT.md). The user reported (2026-11-23) that every changed file compiled PASS in MetaEditor. The first full run had 3 failing assertions in `test_grid_entry_mapping_reducer` (C16 interrupted replay) because the fixture passed a truncated `record_count` while `Replay()` requires `record_count == ArraySize(records)`; Freebuff fixed only the fixture, and the user then reported the tests PASS. CTO review then returned CR-01 (no durable Anchor `WAIT_ACTIVATION -> READY` transition). The CR-01 fix adds a validated `ANCHOR_STATE` lifecycle record with Engine signal, Coordinator durability gate and adapter append, plus CR01-01 to CR01-13 tests. After the CR-01 compile and fixture corrections the user re-ran Compile and the full Grid no-trade suites on 2026-11-24 and reported every test file PASS. The CTO re-review of that state returned CR-02 (P1) and CR-03 (P2): `RecordAnchorActivation()` now validates the canonical Anchor State (`WAIT_ACTIVATION`) and the absence of an Anchor Position Mapping **before** any Journal append (invalid activation appends nothing and mutates nothing), and `test_grid_entry_execution.mq5` adds CR02-01…04 plus CR03-01 (SELL activation through Adapter → Journal → Reducer). Freebuff ran MetaEditor64 through Wine on 2026-11-24 (prefix `$HOME/wine-python-mt5`) for both programs that include the Adapter (`test_grid_entry_execution.mq5` and `test_grid_entry_execution_pipeline.mq5`) with 0 errors and 0 warnings. The user ran the full no-trade Grid Regression suite on 2026-11-24 and reported **every test file PASS** (CR02-01…04 and CR03-01 included), so these additions are now user-verified at runtime. Formal CTO re-review has not started.

**Historical addendum — 2026-12-03 (WP-06C.2 CTO finding CR-C2-03):** ข้อกำหนดของ CR02-01 ที่บันทึกไว้ข้างต้น ("จะต้องปฏิเสธ Anchor activation เมื่อ Reducer รายงาน Anchor เป็น `READY` อยู่แล้ว") ถูกแทนที่แล้วโดย WP-06C.2 `SPEC.md` §7 (อนุมัติ 2026-12-02) ซึ่งกำหนดให้สถานะนั้นถือเป็น already-durable และ **confirm โดยไม่ append `ANCHOR_STATE` ซ้ำ** ตามที่ `SPEC.md` อนุญาตให้ transition ในหน่วยความจำแบบ `READY → WAIT_ACTIVATION` เกิดขึ้นได้จริง Test ที่ใช้อยู่ในปัจจุบันคือ `RunAnchorActivationConfirmedWhenCanonicalReady` ใน `Experts/TGK/Tests/Grids/test_grid_entry_execution.mq5` (ชื่อ Test: "CR02-01 already canonical READY activation is confirmed without an append") ส่วนผลการรีวิวและผลทดสอบเดิมไม่ถูกแก้ไข และให้ยึด `SPEC.md` §7 ของ WP-06C.2 เป็นความจริงปัจจุบัน โดยมีหลักฐานอยู่ใน `Docs/EAs/Grid/WorkPackages/WP-06/WP-06C/WP-06C.2/IMPLEMENTATION_REPORT.md` §11 และ §12

## Snapshot Serialization + Journal Rotation — Design Contract (ตกลง 2026-11-14; ยังไม่ Implement)

Retention หลัง Rotation/Cleanup สำเร็จ:
- Snapshot Current State 1 ไฟล์ และ Active Journal 1 ไฟล์
- ไม่มี Old Journal Generation หรือ Temporary Data File ค้างหลัง Cleanup
- Manifest Slot คงที่ 2 ไฟล์ (manifest_A.dat, manifest_B.dat) เขียนทับสลับกัน
- ระหว่าง Rotation อนุญาตให้ Old/New Generation อยู่ร่วมกันชั่วคราว
- ลบ Old Generation ได้หลัง New Snapshot + Journal ผ่าน Flush, Read-back Validation และ Manifest Commit เท่านั้น

Recovery Contract:
- Manifest ระบุ Storage Identity, Commit Epoch, Snapshot/Journal Generation, Snapshot Checkpoint Sequence, Schema และ Checksum
- เขียน Manifest Slot ที่ไม่ Active; Slot Active เดิมต้องยังใช้ได้หากการเขียน Slot ใหม่ล้มเหลว
- Commit สำเร็จเมื่อ Manifest ใหม่ Flush และ Read-back Validation ผ่าน และ Data Files ที่อ้างถึงผ่าน Validation แล้ว
- Recovery เลือก Manifest ที่ Valid และ Commit Epoch สูงสุด จากนั้น Restore Snapshot ณ N และ Replay Journal ต่อจาก N+1
- Crash ก่อน Commit ใช้ Old Generation; Crash หลัง Commit ใช้ New Generation และทำ Cleanup ซ้ำได้
- หากไม่มี Manifest/Data Set ที่ Valid ให้ Recovery Error และห้าม Trade
- หลัง Cleanup ต้องตรวจว่าคงเหลือ Snapshot 1 + Journal 1 + Manifest 2 Slots; Cleanup failure ต้องไม่ลบ Active Data
- Capacity Limits ที่ตกลงแล้ว: Grid Levels 1,000/Instance (คำนวณจาก Bounds + Grid Step + Anchor, รวม Anchor และทั้งสองฝั่ง), Position Mappings 1,000/Instance, Deal Associations 100/Request, Unresolved Requests 1/Instance, Snapshot 16 MiB, Active Journal 16 MiB, Serialized Record 64 KiB (รวม Metadata/Checksum/Delimiter), String Field 4 KiB และ Serialization Buffer 16 MiB
- หากเกิน Limit ให้ปฏิเสธการเขียน/Rotation โดยไม่ Truncate และไม่ลบข้อมูลที่ยังจำเป็นต่อ Recovery; คง Generation เดิมไว้ และเข้า Recovery/Maintenance Error เมื่อไม่สามารถดำเนินการอย่างปลอดภัย
- หลัง Position Mapping ผ่าน Validation ให้ Prune Deal Associations ที่ไม่จำเป็นต่อ Recovery ออกจาก Current State

Crash Test ขั้นต่ำ: crash/failure ระหว่าง Snapshot temp write/flush/read-back, Journal generation creation/validation, Manifest inactive-slot write/flush/read-back, Commit, การลบ Old Snapshot/Journal และ Startup Cleanup; ทุกกรณีต้องพิสูจน์ว่าเลือก Old หรือ New Generation ได้ตาม Commit Point โดยไม่ผสม Generation และไม่ทำ Sequence ซ้ำ/หาย

## Grid Order Execution Adapter — Round 1 (2026-10-31)

ผู้ใช้ยืนยันว่า Compile และ Run ผ่านครบทั้ง 10 Tests หลังเพิ่ม Order Execution Policy/Adapter:

- `test_grid_order_execution.mq5` — ผ่าน
- `test_grid_runtime_orchestrator.mq5` — ผ่าน
- `test_grid_position_reconciler.mq5` — ผ่าน
- `test_grid_lifecycle.mq5` — ผ่าน
- `test_grid_state_machine.mq5` — ผ่าน
- `test_grid_types.mq5` — ผ่าน
- `test_grid_persistence.mq5` — ผ่าน
- `test_grid_identity.mq5` — ผ่าน
- `test_grid_identity_multichart.mq5` — ผ่าน
- `test_grid_restart_persistence.mq5` — ผ่าน

ผลนี้ยืนยันเฉพาะ Unit/Regression Tests ที่ไม่ส่งคำสั่งปิด Position จริง ยังไม่ได้ยืนยัน Demo integration ของ CTrade close request

## Grid Regression Baseline ก่อน Grid State Machine (2026-10-26)

ผู้ใช้ยืนยันผล Compile/Runtime ว่าผ่านครบทั้ง 5 ไฟล์ก่อนเริ่ม Grid State Machine:

- `test_grid_types.mq5` — ผ่าน
- `test_grid_persistence.mq5` — ผ่าน
- `test_grid_identity.mq5` — ผ่าน
- `test_grid_identity_multichart.mq5` — ผ่าน
- `test_grid_restart_persistence.mq5` — ผ่าน

ให้ถือผลนี้เป็น Baseline ที่ผู้ใช้รายงานก่อนเริ่ม State Machine และรัน Regression Test ที่เกี่ยวข้องซ้ำหลังมีการแก้ Source Code

## Grid Regression หลัง Grid State Machine — ผู้ใช้รายงานว่าผ่าน (2026-10-27)

หลังเพิ่ม `GridStateMachine.mqh` ผู้ใช้ยืนยันว่า Test ใหม่ของ State Machine และ Regression Tests เดิมทั้ง 5 ไฟล์ Compile/Runtime ผ่านทั้งหมด:

- `test_grid_state_machine.mq5` — ผ่าน
- `test_grid_types.mq5` — ผ่าน
- `test_grid_persistence.mq5` — ผ่าน
- `test_grid_identity.mq5` — ผ่าน
- `test_grid_identity_multichart.mq5` — ผ่าน
- `test_grid_restart_persistence.mq5` — ผ่าน

ผลนี้เป็นการยืนยันจากผู้ใช้ ไม่ใช่การรัน MetaEditor/MT5 โดย Assistant

## Grid State Machine Test — ผู้ใช้รายงานว่าผ่าน (2026-10-27)

ไฟล์: `Experts/TGK/Tests/Grids/test_grid_state_machine.mq5`

ทดสอบ State transitions โดยไม่ส่งคำสั่งซื้อขาย:

- Initialize และรอ Fill แรก
- ใช้ราคาที่ Fill จริงเป็น Anchor
- Mode change ต้องรอให้จำนวน Position ที่เหลือเป็นศูนย์ก่อน Apply Configuration และล้าง Anchor
- Step change ต้องคง Anchor เดิม
- ปฏิเสธ Configuration/Fill ที่ไม่ถูกต้อง
- `RECOVERY_ERROR` ต้องปิดกั้นการเปลี่ยน State

ผู้ใช้ยืนยันว่า Compile และรัน Test นี้ผ่านใน MetaEditor/MT5 เมื่อ 2026-10-27

## Grid Lifecycle Integration Test — ผ่านตามผลผู้ใช้รายงาน (2026-10-29)

ไฟล์: `Experts/TGK/Tests/Grids/test_grid_lifecycle.mq5`

ทดสอบโดยไม่ส่งคำสั่งซื้อขาย:

- Instance ใหม่ที่ไม่มี Position เริ่มที่ `WAIT_INITIAL_ENTRY`
- บันทึก Fill จริงและ Restore Anchor/State ได้
- Mode reset ยังคงอยู่หลัง Restart และไม่ Apply จนจำนวน Position ที่ตรวจยืนยันเป็นศูนย์
- ไม่มี Snapshot แต่มี Position ให้เข้า `RECOVERY_ERROR`
- Magic Number ไม่ตรงกับ Snapshot ให้เข้า `RECOVERY_ERROR`
- Snapshot มี Commit Marker แต่ข้อมูล Mode เสียหาย ให้เข้า `RECOVERY_ERROR`

ผู้ใช้รายงานเมื่อ 2026-10-29 ว่า Compile/Runtime Test นี้ผ่าน และ Regression Tests ที่เกี่ยวข้องผ่านทั้งหมดหลังการแก้ Source ใน Phase นี้

ข้อกำหนดการรัน: ใช้กราฟ Demo/Test ที่ไม่มีการส่งคำสั่งซื้อขายจาก Test EA นี้ ตัว Test ใช้ Namespace เฉพาะและพยายามลบ Snapshot ที่สร้างหลังจบการทดสอบ หาก Test ถูกหยุดกลางคันอาจมี Global Variables ค้างอยู่ภายใต้ Instance ID ที่ขึ้นต้นด้วย `L` พร้อม timestamp

## ขั้นตอนทดสอบ Multi-chart Identity

1. Compile `test_grid_identity_multichart.mq5`
2. Attach EA บนกราฟหนึ่ง
3. ตรวจ Experts Log ว่า Test Suite จบด้วย PASS
4. EA จะเปิดกราฟชั่วคราว Symbol/Timeframe เดียวกันเพื่อทดสอบ Identity แยกกัน แล้วปิดกราฟทดสอบนั้น
5. Test นี้อาจใช้ค่าใน Magic sequence ไปหนึ่งลำดับ แม้จะลบ Registry ของกราฟชั่วคราวแล้ว

## ขั้นตอนทดสอบ Restart Persistence

1. บันทึก Profile ที่มีกราฟทดสอบไว้
2. Attach `test_grid_restart_persistence.mq5` และใช้ `TestSlot` เช่น `R1`
3. รอบแรกจะบันทึก Test Fixture และพิมพ์คำแนะนำใน Experts Log
4. สลับไป Profile อื่น แล้วกลับมา Profile ที่บันทึกไว้
5. Attach EA อีกครั้งบนกราฟที่ถูก Restore โดยใช้ `TestSlot` เดิม
6. ตรวจผลการกู้คืน Instance ID, Magic Number, Snapshot และสถานะ Level
7. รอบสองจะลบข้อมูลทดสอบของ Slot นั้นหลังการตรวจเสร็จ

ข้อควรระวัง:

- อย่าใช้ TestSlot เดียวกันกับการทดสอบพร้อมกันหลายกราฟ
- หากหยุดหลังรอบแรก ข้อมูล Global Variables สำหรับทดสอบอาจยังคงอยู่ ต้องกลับมารันให้ครบหรือทำความสะอาดเฉพาะ Namespace ของ Test
- Chart ID แสดงเป็นข้อมูลวินิจฉัยเท่านั้น ไม่ใช่ Assertion เพราะ MT5 อาจนำ Chart ID เดิมกลับมาใช้ตอน Restore Profile
- การปิดกราฟเดิมแล้วเปิดกราฟใหม่ด้วยตนเองเป็นคนละกรณีกับการ Restore Profile การได้ Instance ID/Magic Number ใหม่อาจเป็นพฤติกรรมที่คาดหมาย และไม่ได้พิสูจน์การ Restore Grid เดิม

## Grid Runtime & Position Reconciliation Test — ผ่านตามผลผู้ใช้รายงาน (2026-10-29)

ไฟล์: `Experts/TGK/Tests/Grids/test_grid_position_reconciler.mq5`

Test EA นี้ไม่ส่งคำสั่งซื้อขาย ครอบคลุม:

- Position ต้องตรงทั้ง Symbol และ Magic Number จึงนับเป็นของ Instance นี้
- นับจาก Snapshot fixture โดยไม่ต้องเปิด Position จริง
- Close attempt ที่ Accepted ต้องรอตรวจบัญชีใหม่ และถ้ายังมี Position ในการตรวจรอบถัดไปต้องลองใหม่ได้
- Market Closed หรือ Failed ไม่ถือว่าปิดสำเร็จ
- Reconciler ที่สร้างใหม่หลัง Restart ต้องตรวจ Position ใหม่
- Count ที่ไม่ถูกต้องต้องเข้า Recovery Error แทนการตีความว่า Position เป็นศูนย์

ผู้ใช้รายงานว่า Compile/Run Test นี้และ Regression Tests ทั้ง 7 ไฟล์เดิมผ่านครบทั้งหมดใน MetaEditor/MT5 เมื่อ 2026-10-29

## Grid Runtime Orchestration Test — ผ่านตามผลผู้ใช้รายงาน (2026-10-30)

ไฟล์: `Experts/TGK/Tests/Grids/test_grid_runtime_orchestrator.mq5`

Test EA นี้ใช้ Snapshot fixture และไม่ส่งคำสั่งซื้อขาย ครอบคลุม:

- Fresh instance เริ่มที่ `WAIT_INITIAL_ENTRY` และเปลี่ยนเป็น `ACTIVE` หลังบันทึก Fill จริง
- Reset ส่งสถานะ `CLOSE_REQUIRED` เมื่อยังมี Position ของ Instance
- Close attempt ที่ Accepted ต้องรอการตรวจ Position รอบใหม่; หาก Position ยังอยู่จะกลับไป `CLOSE_REQUIRED`
- เมื่อ Position เป็นศูนย์ จึง Apply pending Mode และกลับไปรอ Initial Entry
- Restart ระหว่าง pending reset ต้อง Restore และ reconcile จาก Position snapshot ใหม่
- Close failure และ Market Closed ต้องคงความสามารถในการ Retry
- ไม่มี Snapshot แต่มี Position ต้องไม่ Adopt และต้องรายงาน `ERROR`

**ผลการทดสอบ:** ผู้ใช้รายงานเมื่อ 2026-10-30 ว่า Compile/Run `test_grid_runtime_orchestrator.mq5` และ Grid Regression Tests เดิมทั้ง 8 ไฟล์ใน MetaEditor/MT5 ผ่านทั้งหมด รวม 9 ไฟล์ จึงถือว่า Grid Runtime Orchestration Round 1 เสร็จสมบูรณ์ ผลนี้เป็นการยืนยันจากผู้ใช้ ไม่ใช่การรัน MetaEditor/MT5 โดย Assistant

## Grid Order Execution Policy Test — เพิ่มแล้ว รอผล Compile/Runtime

ไฟล์: `Experts/TGK/Tests/Grids/test_grid_order_execution.mq5`

Unit Test นี้ Compile ทั้ง Policy และ Adapter แต่ไม่ส่งคำสั่งซื้อขายจริง ทดสอบ:

- Close Batch ต้องมีเฉพาะ Ticket ที่ตรง Symbol + Magic Number
- ไม่สร้าง Batch เมื่อ Runtime status ไม่ใช่ CLOSE_REQUIRED
- ปฏิเสธ Identity ที่ไม่ถูกต้อง
- จำแนก DONE, DONE_PARTIAL และ PLACED เป็น Accepted เพื่อรอ Reconciliation
- จำแนก MARKET_CLOSED และ Failed request เป็นผลลัพธ์ที่ต้อง Retry
- รวมผล Batch ที่มีทั้ง Accepted, Market Closed และ Failed อย่างระมัดระวัง
- Batch ว่างไม่ถือเป็นการปิดสำเร็จ

ผล Compile/Runtime: ยังไม่มีการยืนยันจากผู้ใช้

## Grid Order Execution — Demo Integration Test (Implementation รอ Compile/Runtime)

ไฟล์: `Experts/TGK/Tests/Grids/test_grid_order_execution_demo.mq5`

Test EA นี้แยกจาก EA หลักและส่งคำสั่งซื้อขายจริงบน Demo เพื่อทดสอบเส้นทาง CTrade close:

- ค่าเริ่มต้น EnableDemoTest=false และต้องคลิก START บนกราฟหลังเปิด Input เป็น true
- ปฏิเสธบัญชีเงินจริง/Contest และบัญชีที่ไม่ใช่ Hedging
- ตรวจสิทธิ์ Trade และ Volume Min/Max/Step ก่อนส่งคำสั่ง
- เปิด Owned BUY 2 Positions ด้วย Instance Magic และ Foreign BUY 1 Position ด้วย Magic ที่แยกและตรวจ collision แล้ว
- บันทึก Fill Price จริงของ Owned Position แรกเป็น Anchor
- Request Mode reset แล้วใช้ Runtime + Adapter ปิดเฉพาะ Owned Positions
- ยืนยัน Foreign Position ด้วย Symbol + Magic + Ticket และแสดงปุ่ม CLEANUP FOREIGN POSITION ให้ผู้ใช้ตรวจสอบก่อน
- เมื่อผู้ใช้กด Cleanup จะตรวจ Ticket/Symbol/Magic/จำนวนซ้ำก่อนปิดด้วย PositionClose(ticket)
- Final Verification ต้องพบ Owned=0 และ Foreign=0 จึงรายงาน FINAL PASS
- หาก Test ล้มเหลว จะหยุดและรายงาน Test Magic/Ticket/จำนวนที่อาจเหลือ โดยไม่พยายามปิด Position ที่ไม่ตรงกับ Test Identity

**วิธีใช้:** ใช้บัญชี Demo แบบ Hedging บนกราฟใหม่ที่ไม่มี Production Grid EA, Compile EA, เปิด EnableDemoTest=true และคลิก START เมื่อพร้อม จากนั้นตรวจ Foreign Position ใน Trade tab ก่อนคลิก CLEANUP FOREIGN POSITION

**ข้อควรระวัง:** Test EA เปิด BUY 3 Positions ตาม TestLot และอาจมี Spread/Commission; หาก Test หยุดกลางคันให้ตรวจและจัดการ Test Positions ด้วย Symbol + Magic Number ก่อนเริ่มใหม่

ผลการทดสอบ (ผู้ใช้รายงาน 2026-11-02): Compile ผ่านและ Demo Integration ผ่านครบ โดยเปิด Owned BUY 2 + Foreign BUY 1, Adapter ปิด Owned ได้ครบและตรวจว่า Foreign Ticket/Magic เดิมยังอยู่ จากนั้นผู้ใช้กด CLEANUP เพื่อปิด Foreign Position และ EA รายงาน `TGK DEMO INTEGRATION: FINAL RESULT: PASS` เวลา 22:58:52

ผลนี้ยืนยันเส้นทาง Live Scan, ticket-specific `CTrade.PositionClose()` และ Runtime reconciliation ใน Demo Test Scenario เท่านั้น ไม่ใช่การยืนยันว่า Grid V1 ทั้งระบบเสร็จสมบูรณ์

## Grid Order Execution — Demo Integration Test (Implementation รอ Compile/Runtime)

ไฟล์: `Experts/TGK/Tests/Grids/test_grid_order_execution_demo.mq5`

Test EA นี้แยกจาก EA หลักและส่งคำสั่งซื้อขายจริงบน Demo เพื่อทดสอบเส้นทาง CTrade close:

- ค่าเริ่มต้น EnableDemoTest=false และต้องคลิก START บนกราฟหลังเปิด Input เป็น true
- ปฏิเสธบัญชีเงินจริง/Contest และบัญชีที่ไม่ใช่ Hedging
- ตรวจสิทธิ์ Trade และ Volume Min/Max/Step ก่อนส่งคำสั่ง
- เปิด Owned BUY 2 Positions ด้วย Instance Magic และ Foreign BUY 1 Position ด้วย Magic ที่แยกและตรวจ collision แล้ว
- บันทึก Fill Price จริงของ Owned Position แรกเป็น Anchor
- Request Mode reset แล้วใช้ Runtime + Adapter ปิดเฉพาะ Owned Positions
- ยืนยัน Foreign Position ด้วย Symbol + Magic + Ticket และแสดงปุ่ม CLEANUP FOREIGN POSITION ให้ผู้ใช้ตรวจสอบก่อน
- เมื่อผู้ใช้กด Cleanup จะตรวจ Ticket/Symbol/Magic/จำนวนซ้ำก่อนปิดด้วย PositionClose(ticket)
- Final Verification ต้องพบ Owned=0 และ Foreign=0 จึงรายงาน FINAL PASS
- หาก Test ล้มเหลว จะหยุดและรายงาน Test Magic/Ticket/จำนวนที่อาจเหลือ โดยไม่พยายามปิด Position ที่ไม่ตรงกับ Test Identity

**วิธีใช้:** ใช้บัญชี Demo แบบ Hedging บนกราฟใหม่ที่ไม่มี Production Grid EA, Compile EA, เปิด EnableDemoTest=true และคลิก START เมื่อพร้อม จากนั้นตรวจ Foreign Position ใน Trade tab ก่อนคลิก CLEANUP FOREIGN POSITION

**ข้อควรระวัง:** Test EA เปิด BUY 3 Positions ตาม TestLot และอาจมี Spread/Commission; หาก Test หยุดกลางคันให้ตรวจและจัดการ Test Positions ด้วย Symbol + Magic Number ก่อนเริ่มใหม่

ผลการทดสอบ (ผู้ใช้รายงาน 2026-11-02): Compile ผ่านและ Demo Integration ผ่านครบ โดยเปิด Owned BUY 2 + Foreign BUY 1, Adapter ปิด Owned ได้ครบและตรวจว่า Foreign Ticket/Magic เดิมยังอยู่ จากนั้นผู้ใช้กด CLEANUP เพื่อปิด Foreign Position และ EA รายงาน `TGK DEMO INTEGRATION: FINAL RESULT: PASS` เวลา 22:58:52

ผลนี้ยืนยันเส้นทาง Live Scan, ticket-specific `CTrade.PositionClose()` และ Runtime reconciliation ใน Demo Test Scenario เท่านั้น ไม่ใช่การยืนยันว่า Grid V1 ทั้งระบบเสร็จสมบูรณ์

## Grid Level Runtime Coordinator — Round 1 (Completed — User Verified 12/12 PASS, 2026-11-09)

เอกสาร Contract และ Test Plan: [phase-grid-level-runtime-coordinator-round-1.md](../Phases/phase-grid-level-runtime-coordinator-round-1.md)

Source: `Include/BotTrade/Grid/GridLevelRuntimeCoordinator.mqh`
Test EA: `Experts/TGK/Tests/Grids/test_grid_level_runtime_coordinator.mq5`

ขอบเขต Test สำคัญ:
- Serialized Entry Request: หนึ่ง unresolved request ต่อ Instance
- Deferred Candidate: BUY เก็บราคาต่ำสุด / SELL เก็บราคาสูงสุด และตรวจ Level State ล่าสุดก่อนนำกลับมาใช้
- Accepted/Placed ไม่เปลี่ยน Level เป็น ACTIVE; ต้องมี Reconciliation ยืนยัน Position ที่ Mapping ตรง Request
- Position mapping ต้องตรวจ Symbol + Magic + Ticket + Anchor/Level Index + Volume และปฏิเสธ mapping ซ้ำ/ไม่ถูกต้อง
- Historical Round 1 behavior (2026-11-09) required an explicit close reason; superseded by WP-05A.2 (2026-11-24): Partial Close คง ACTIVE; Full Close เป็น reason-free transition หลัง authoritative Open Positions reconciliation
- Coordinator ไม่มี Trade API หรือ Live Account API

**Baseline:** ผู้ใช้ยืนยันว่า Grid Regression Tests เดิมครบ 11 ไฟล์ผ่านทั้งหมดเมื่อ 2026-11-07 ก่อนเริ่ม Implementation

**ผลการทดสอบ (ผู้ใช้รายงาน 2026-11-09): PASS 12/12** — `test_grid_level_runtime_coordinator.mq5` และ Grid Regression Tests เดิมทั้ง 11 ไฟล์ Compile และ Run ผ่านทั้งหมดใน MetaEditor/MT5 ผลนี้เป็นการยืนยันจากผู้ใช้; Assistant ไม่ได้รัน MetaEditor/MT5 เอง

## Grid Level Engine — Round 1 Test Plan (ผ่านตามผลผู้ใช้รายงาน 2026-11-04)

Design Specification: [phase-grid-level-engine-design.md](../Phases/phase-grid-level-engine-design.md)

Test EA ที่เตรียมไว้: `Experts/TGK/Tests/Grids/test_grid_level_engine.mq5`

หลังจาก Design Review ผู้ใช้ยืนยันข้อกำหนดหลักแล้ว Test Plan ต้องครอบคลุม:
- Two-sided Level calculation, Anchor แยกจาก Grid Levels, `level_count` ไม่นับ Anchor และ Bounds แบบ Hard Filter
- Initial State ตาม Current Price (BUY ใช้ Ask, SELL ใช้ Bid)
- Activation และ Retrace ในทิศทางที่ถูกต้อง
- Candidate selection: BUY ราคาต่ำที่สุด, SELL ราคาสูงที่สุด, สูงสุดหนึ่ง Candidate ต่อ Price Check
- Candidate selection ที่รวมทั้ง `READY` และ `WAIT_RETURN`, รวมถึง Anchor
- Unselected `READY`/`WAIT_RETURN` ที่ถูกข้ามและอยู่ผิดด้านของราคาเปลี่ยนเป็น `WAIT_ACTIVATION`; `ACTIVE` คงเดิม
- Retry/Reconciliation และการแทน Candidate เดิมด้วย Candidate ที่ดีกว่า
- ยืนยัน Position จริงก่อนเปลี่ยนเป็น `ACTIVE`
- TP -> `WAIT_RETURN`; SL/Manual/Other close ใช้ Current Price กำหนด State
- Anchor TP/Re-entry และการแยก State ของแต่ละ Level

**ผลการทดสอบ (ผู้ใช้รายงาน 2026-11-04): PASS** — ผู้ใช้ Compile ใหม่และรัน Grid Regression Tests ครบทั้ง 11 ไฟล์ใน MetaEditor/MT5 ผ่านทั้งหมด รวม `test_grid_level_engine.mq5` ซึ่งเป็น Test ใหม่ของ Round 1 รายละเอียด Edge Contracts อยู่ใน [Implementation Round 1](../Phases/phase-grid-level-engine-implementation-round-1.md)

ผลนี้เป็นการยืนยันจากผู้ใช้ ไม่ใช่การรัน MetaEditor/MT5 โดย Assistant และยังไม่ครอบคลุม Production EA Event Handler หรือ Live Grid V1 Integration


## Persistent Entry Mapping — Typed Reducer และ Snapshot/Rotation Test Contract

Design/Retention Policy: [Grid Entry Execution Adapter — Round 1](../Phases/phase-grid-entry-execution-adapter-round-1.md)

### Typed Mapping Payload & State Reducer (เดิมผ่านตามผลผู้ใช้รายงาน; ปรับ Source เพิ่ม Snapshot Codec — รอ Compile/Run ซ้ำ)

Test EA: `Experts/TGK/Tests/Grids/test_grid_entry_mapping_reducer.mq5`

- ใช้ Record fixtures เท่านั้น ไม่มี Trade Request หรือ CTrade
- ทดสอบ Payload validation, deterministic replay, Request/Logical Target uniqueness และ unresolved-request limit
- ทดสอบ Deal association หลาย Deal ต่อ Position Identifier เดียว และตรวจ conflict ของ Request/Deal/Position
- ทดสอบ Symbol + Magic + Position Identifier + Logical Target validation
- ทดสอบ Accepted/Placed ที่ยังไม่ถือเป็น Fill, Partial Close และ Full Close หลัง Reconciliation
- เมื่อ Position ปิดและ Reconciliation ยืนยันแล้ว ต้องลบ Position Mapping แต่คง Grid Level State
- Comment ต้องไม่ส่งผลต่อ Reducer; Identifier ต้องคงเป็น Decimal String
- Conflict หรือ Invalid Transition ต้องทำให้ Restore ล้มเหลวอย่างปลอดภัย

### Snapshot + Journal Rotation (Implementation Draft; รอ Compile/Run)

Test EA: `Experts/TGK/Tests/Grids/test_grid_entry_mapping_snapshot.mq5`

- Snapshot เก็บ Current State เท่านั้น ไม่สะสม Closed Trade/Deal History
- เก็บ Level State แม้ไม่มี Position; Prune Level หลัง Mode/Step Reset สำเร็จและไม่มี Position/Request เก่าค้างเท่านั้น
- Level นอก Bounds ไม่ถูกลบเพียงเพราะอยู่นอก Bounds
- ทดสอบ 16 MiB Journal Threshold, Sequence Continuity, Restart และ Snapshot Integrity
- Failure/Crash Injection ครอบคลุม Snapshot Write/Flush/Validation/Commit, Journal Switch และ Old Journal Cleanup
- ต้อง Recover เป็น State ที่สมบูรณ์ได้ทุก Crash Point และห้ามลบ Generation เก่าก่อน Generation ใหม่ผ่านการตรวจสอบ
- Boundary Tests สำหรับทุก Hard Limit: ต่ำกว่า/เท่ากับ/เกิน Limit รวมถึง String/Record ที่เกินขอบเขต 1 Byte
- Position Mappings ครบ 1,000 หรือ Deal Associations ครบ 100 ต่อ Request: ปฏิเสธรายการใหม่, เข้า `RECOVERY_ERROR`, บล็อก Entry ใหม่ และเก็บข้อมูลเดิมทั้งหมด
- Journal เต็ม: Pause Append, ทำ Rotation ก่อน Append ถัดไป; หาก Rotation ล้มเหลวให้เข้า `MAINTENANCE_ERROR` และคง Generation เดิม
- Snapshot/Buffer/Record/String เกิน Limit: ยกเลิกก่อน Commit/Write ตามจุดที่เหมาะสม โดยไม่ Truncate หรือทำลาย Generation เดิม
- ทดสอบ Status `NORMAL`, `MAINTENANCE_ERROR`, `RECOVERY_ERROR` รวมถึงการบล็อก Entry ใหม่ แต่ยัง Inspection/Reconciliation Position เดิมได้
- ห้ามลบ Position Mapping ที่ยังมี Position เปิดอยู่หรือ Unresolved Request เพื่อแก้ Capacity Overflow

Implementation ที่เพิ่มแล้ว:
- `Include/BotTrade/Grid/GridEntryMappingSnapshotStorage.mqh`: Snapshot/Journal generation files, Manifest A/B, checksum/identity/sequence validation, Flush + Read-back, Commit Point, Recovery, repeatable Cleanup และ incomplete-tail repair
- `Include/BotTrade/Grid/GridEntryMappingReducer.mqh`: `ExportSnapshot()` / `RestoreSnapshot()`; Snapshot เก็บ Config, Level State ทุก non-anchor Level, Active Position Mapping และ Unresolved Request/Deal Associations ที่ยังจำเป็น
- Level Count ตรวจจาก Bounds + Grid Step + Anchor ตามสูตรที่ตกลง; Anchor เป็นหนึ่งใน 1,000 Levels, Level Index ของ non-anchor เป็น 0 ถึง `level_count-2`
- Test ครอบคลุม Snapshot round-trip, Journal ต่อจาก N+1, Manifest alternation, pre/post-commit crash, cleanup interruption, fallback ไป Older Valid Generation, Recovery Error, Journal tail repair, 16 MiB Journal Rotation, Snapshot >16 MiB, 64 KiB Record, 4 KiB String Field, 1,000/1,001 Position Mappings และ 100/101 Deal Associations
- Test EA ไม่มี CTrade, OrderSend หรือ Trade Request; ยังต้องพิสูจน์ MQL5 File API จริงใน MetaEditor/MT5

ผล Compile/Runtime: ยังไม่มีการยืนยันจากผู้ใช้; Assistant ทำได้เพียง Static Checks และไม่ได้ Compile/Run MetaEditor/MT5

## Grid Entry Execution Policy — WP-01

เอกสาร Design Baseline และ Test Contract: [phase-grid-entry-execution-policy.md](../Phases/phase-grid-entry-execution-policy.md)

Test EA: `Experts/TGK/Tests/Grids/test_grid_entry_execution_policy.mq5`

Production Policy: `Include/BotTrade/Grid/GridEntryExecutionPolicy.mqh` สร้างตาม Contract. ผู้ใช้รายงานเมื่อ 2026-11-18 ว่า test files ผ่านทั้งหมด ยกเว้น Reducer Test EA ที่มี failure ตามรายละเอียดสถานะปัจจุบันด้านบน

Test Inventory: **44 Test IDs / 6 Groups**
- A: Valid Candidate (4)
- B: Candidate Validation (13)
- C: Identity & Execution State (6)
- D: Request & Level Eligibility (9)
- E: Decision Precedence (6)
- F: Stateless & Deterministic (6)

Test Contract ใช้ API Names ที่ผู้ใช้ออนุมัติ: `CTGKGridEntryExecutionPolicy`, `STGKGridEntryExecutionCandidate`, `STGKGridEntryTargetLevel`, `STGKGridEntryExecutionLevelContext`, `STGKGridEntryExecutionContext`, `STGKGridEntryExecutionResult` และ Policy enums ที่ระบุใน Phase document. `Evaluate()` ใช้ input const references, result output reference และ return type `void`; ต้องกำหนด Decision, Reason Code และ Target Level ทุก path.

Caller/Resolver ต้อง Resolve Level Context ตาม `candidate.instance_id` และ target key แล้วส่ง Context สดของ Target Level ใน Current Instance เท่านั้น. เมื่อ Resolve ล้มเหลว Caller ต้อง Fail Closed และห้ามเรียก Policy; ห้ามแทน Resolve failure ด้วย mapping=false. Policy Unit Tests ยืนยันการใช้ Context ที่ส่งให้แต่ละ call แต่ไม่พิสูจน์ provenance correctness; ต้องมี Integration Tests แยกสำหรับ Resolver.

ขอบเขต Policy/Test เป็น Pure Decision เท่านั้น ไม่มี Trade API, `CTrade`, `OrderSend`, File I/O หรือ Persistent Storage dependency. Policy Test EA อยู่ในกลุ่มไฟล์ที่ผู้ใช้รายงานว่าผ่านในการรันล่าสุด; Demo Integration Test ไม่รวมใน Gate นี้.

ผล Phase 2 Static Acceptance (2026-11-17): 44 unique Test IDs; Group counts 4/13/6/9/6/6; F02 ใช้ Context Level 0 unmapped, Level 7 mapped, แล้วประเมิน Level 0 ซ้ำ โดย reuse Result object เดิมและ assert ครบทุก output หลังแต่ละ call; F05/F06 reuse Result object ข้าม Execution State; boundary cases และ E01–E06 precedence ครบ.

ผล WP-01: Static Review ยืนยัน Validation order, Output assignment ทุก path และไม่มี Trade API, `CTrade`, `OrderSend`, File I/O, Persistent Storage หรือ Reducer dependency ใน Policy. ผู้ใช้รายงานว่า Policy test file ผ่านในการรันชุดล่าสุด; failure ที่เหลือเป็น assertion ใน Reducer test EA.

## Grid Entry Execution Resolver / Caller — WP-02 (ผ่านตามผลผู้ใช้รายงาน 2026-11-18)

เอกสาร Work Package: [phase-grid-entry-execution-resolver.md](../Phases/phase-grid-entry-execution-resolver.md)

Test EA: `Experts/TGK/Tests/Grids/test_grid_entry_execution_resolver.mq5`

Inventory: **17 unique Test IDs** — A01–A02 resolve success (READY unmapped Level and mapped Anchor); B01–B11 verify Instance/Symbol/Magic/Mode/Epoch/Target keys, unconfigured/recovery state, and runtime/persistent state disagreement; C01–C03 cover unresolved-state consistency and stale runtime Config Epoch; F01 tests fresh Level 0 unmapped → Level 7 mapped → Level 0 evaluation.

Test EA ใช้ Reducer/Coordinator fixtures ใน memory ไม่มี Trade API, `CTrade`, `OrderSend`, File I/O หรือ Persistent Storage operation. Resolver failure ต้องคืน `false`, ไม่เรียก Policy และไม่เขียนทับ Result; coherent unresolved request เรียก Policy และได้ `REJECT / UNRESOLVED_REQUEST`.

Static Review: 17 unique IDs; delimiters, newline, whitespace และ no-trading dependency checks ผ่าน; `git diff --check` ผ่าน. ผู้ใช้รายงาน Compile/Run test files ผ่านทั้งหมดหลังแก้ Reducer boundary test เป็น index 200; ไม่รวม Demo Integration Test.

## นโยบาย Regression Test

ก่อนเริ่มพัฒนาหรือ Refactor Grid feature ให้ระบุ Regression Tests ที่เกี่ยวข้องและรันก่อนแก้โค้ด หากพฤติกรรมที่กำลังจะเปลี่ยนยังไม่มี Test รองรับ ให้ตกลงและเพิ่ม Test ก่อนหรือเป็นส่วนหนึ่งของงานตามขอบเขตที่อนุมัติ

## WP-06A — Production EA Bootstrap & Recovery Gate (Done 2026-11-30)

Test EA: `Experts/TGK/Tests/Grids/test_grid_bootstrap_recovery.mq5` — no Trade Requests; **A-01..A-27** ครอบคลุม Input/Symbol validation, canonical recovery, Fixed Lot migration/schema compatibility, Lifecycle mirror validation, fresh/restored instance behavior, stable Position reconciliation gate และ CR-01 migration-key recovery หลัง Config Epoch เปลี่ยน

CR-01 / A-27 เพิ่มกรณี legacy Fixed Lot migration ที่ Config Epoch 1 → `RESET_COMMITTED` เป็น Epoch 2 → Snapshot export/rotation/restart/restore → identical old-source migration replay ต้อง idempotent และ conflicting replay ต้อง fail closed. Fixed Lot และ immutable migration key ต้องคงเดิมหลัง restore.

**ผล Compile (หลักฐานหลัง remediation):** ผู้ใช้รายงาน MetaEditor compile ผ่าน 7 affected MQL5 programs โดยแต่ละโปรแกรม 0 errors / 0 warnings; รายชื่ออยู่ใน [WP-06A CODE_REVIEW](../WorkPackages/WP-06/WP-06A/CODE_REVIEW.md). Earlier implementer compile sweep ครอบคลุม 25 affected Grid programs, 0 errors / 0 warnings ตาม Implementation Report.

**ผล Runtime (ผู้ใช้รายงาน 2026-11-30): PASS** — ผู้ใช้ยืนยัน WP-06A tests ทั้งหมด รวม A-27, affected persistence tests และ full no-trade Grid Regression suite ผ่านทั้งหมดใน MetaEditor/MT5. Assistant ไม่ได้รัน MetaEditor/MT5 เอง. CTO Formal Code Review = APPROVED; ดู [IMPLEMENTATION_REPORT](../WorkPackages/WP-06/WP-06A/IMPLEMENTATION_REPORT.md) และ [CODE_REVIEW](../WorkPackages/WP-06/WP-06A/CODE_REVIEW.md).

**ขอบเขตที่ยังไม่พิสูจน์:** WP-06A ไม่ได้ implement WP-06B Deal Intake/Association; unresolved Request/Order/Deal evidence ยังคง gated. ไม่ได้พิสูจน์ SELL/partial fills/True Terminal Restart/crash durability หรือ Demo/Live behavior. D-06-06 ยังคงแยกเป็น research.

**Test inventory ณ 2026-11-30:** ตรวจ Directory จริงพบ 25 `.mq5` files ใน `Experts/TGK/Tests/Grids/` (รวม no-trade tests, `test_grid_trade_event_probe.mq5` และ Demo Integration test); จำนวนไฟล์ไม่ใช่จำนวน Test IDs. ก่อนจัดชุด Regression ใหม่ให้ตรวจรายการไฟล์จริงเสมอ.

**สถานะถัดไป (อัปเดต 2026-12-01):** WP-06B DONE หลัง PO-reported Grid tests PASS และ CTO Formal Code Review APPROVED. WP-06C Design/Planning เสร็จแล้ว; Product Owner อนุมัติ Implement WP-06C.1 เมื่อ 2026-12-01; WP-06C.2 ยังไม่ได้รับอนุญาต.
