# WP-06C.1 — Implementation Report

สถานะ: REMEDIATED (CR-01..CR-03) — PRODUCT OWNER RE-TEST PASS (2026-12-02); AWAITING CTO RE-REVIEW

(CTO Formal Code Review 2026-12-02 = CHANGES_REQUESTED → CR-01..CR-03 แก้ครบ; Product Owner รันเทสต์ใหม่ 2026-12-02 ผ่านทุกไฟล์)

## Task Identity and Authorization
- Work Package: `WP-06C.1` — Initial Entry & Atomic Bootstrap
- SPEC: [SPEC.md](SPEC.md)
- TEST_PLAN: [TEST_PLAN.md](TEST_PLAN.md)
- Shared contract: [../SPEC.md](../SPEC.md), [../TEST_PLAN.md](../TEST_PLAN.md)
- Decisions: [../../WP-06_DECISIONS.md](../../WP-06_DECISIONS.md) (D-06-03, D-06-08, D-06-09, D-06-10)
- Authorization: Product Owner authorize implementation 2026-12-01; implementer เลือกโดย Product Owner
- Implementation date: 2026-12-02
- Scope boundary: ทำเฉพาะ WP-06C.1 — ไม่ได้เริ่ม WP-06C.2 (Normal candidate entry ยังคงปิด)

## Implementer
- Agent: Freebuff
- Branch: `feature/grid-trading` (HEAD `2e8356d` ตอนเริ่มงาน; ไม่มี Commit/Push)
- Pre-work `git status --short --untracked-files=all`: clean (ไม่มี staged/unstaged/untracked ของผู้ใช้ให้ preserve)

## Changed Files

| ไฟล์ | ประเภท | จุดประสงค์ |
|---|---|---|
| `Include/BotTrade/Grid/GridTypes.mqh` | M | เพิ่ม shared helper `TGKGridComputeLevelCounts`, `TGKGridBuildLevelPrices`, `TGKGridInitialLevelState` (geometry เดียวร่วมกัน) |
| `Include/BotTrade/Grid/GridLevelEngine.mqh` | M | `BuildLevels`/`InitializeStates` เรียก shared helper แทนสูตรที่ซ้ำ (behavior เดิม) |
| `Include/BotTrade/Grid/GridEntryMappingStorage.mqh` | M | record schema 3 → 4, record type 8/9, `TGKGridMappingMaxRecordTypeForSchema`, append range |
| `Include/BotTrade/Grid/GridEntryMappingSnapshotStorage.mqh` | M | Production envelope schema 1 → 2 (อ่าน 1 ได้), per-envelope record-type gate, test seam `SetWriteEnvelopeSchemaForTest` |
| `Include/BotTrade/Grid/GridEntryMappingReducer.mqh` | M | Intent payload v4, STATE payload v5, record 8/9 handlers, Initial Intent projection, epoch-0 snapshot tolerance |
| `Include/BotTrade/Grid/GridOpenPositionSnapshot.mqh` | M | เพิ่ม `price_open` + อ่าน `POSITION_PRICE_OPEN` + ใช้ใน `SetsMatch` |
| `Include/BotTrade/Grid/GridBootstrapRecovery.mqh` | M | pre-configuration (Config Epoch 0) recovery branch + Initial Bootstrap mirror tolerance |
| `Include/BotTrade/Grid/GridInitialEntryRuntime.mqh` | **A** | `CTGKGridInitialEntryRuntime` — Initial Entry/Bootstrap runtime ใหม่ |
| `Experts/TGK/TGK_GridV1.mq5` | M | ต่อ Initial Entry path ใน `OnInit`/`OnTick` + diagnostics |
| `Experts/TGK/Tests/Grids/test_grid_initial_entry.mq5` | **A** | no-trade unit tests ของ WP-06C.1 (Fake ports เท่านั้น) |
| `Experts/TGK/Tests/Grids/test_grid_entry_deal_correlation.mq5` | M | ปรับ assertion เดียว: STATE payload เป็น `v5` ตาม SPEC ข้อ 11 (เดิม assert `v4`) |

ไม่ได้แก้ไฟล์ dokument/roadmap อื่น และไม่ได้แก้ `IMPLEMENTATION_REPORT.md` ของ WP อื่น

## Implementation Summary (Scope → Code → Test)

| SPEC Scope | การ implement | Test |
|---|---|---|
| 1. Fresh storage สร้าง durable empty pre-config STATE ที่ checkpoint 0 ก่อน Intent | `CTGKGridInitialEntryRuntime::EnsurePreConfiguration()` เขียน Snapshot ว่างผ่าน `CTGKGridEntryMappingSnapshotStorage::Bootstrap` ด้วย sequence 0 (ไม่ bootstrap เองในโมดูล) | C-31, C-32 |
| 2. Typed INITIAL_ENTRY Intent + immutable request-time snapshot ก่อนยิง order | `SendInitialEntry()` เขียน payload `v4|ENTRY_INTENT|...|upper|lower|step|fixed_lot` (17 ฟิลด์) ก่อน `SendMarketOrder`; capture จาก validated Inputs | C-02, C-03, C-26 |
| 3. ใช้ WP-06A validation/Fixed Lot authority เดิม | เรียก `TGKGridNormalizeFixedLot` ผ่าน Reducer/Engine เดิม ไม่สร้าง store ใหม่ ไม่ทำ migration ซ้ำ | C-02, C-06 |
| 4. executable-side quote + inclusive Bounds | `IsExecutableQuoteInsideBounds()`: BUY ใช้ ask, SELL ใช้ bid, `lower <= quote <= upper` | C-01, C-02 |
| 5. accepted/rejected/terminal no-fill/restart; ambiguous send = Recovery Error | `Classify()`: Intent ไม่มี durable Execution Result → `RECOVERY_ERROR`, ไม่ resubmit; Intent+Result → `REQUEST_UNRESOLVED` | C-04, C-48, C-23/C-27/C-33 |
| 6. Type 8 ก่อน retry; retry capture Inputs ปัจจุบัน | `ResolveInitialNoFill()`: append `INITIAL_ENTRY_RESOLVED` (type 8) → publish → clear; retry รอบใหม่ capture Inputs ใหม่ | C-05, C-25, C-34/C-35 |
| 7. exact Order/Deal, one Position Identifier, aggregate volume, stable snapshot + POSITION_PRICE_OPEN | `BootstrapInitialFill()`: finalized fill ของ request เดียว, `owned_count == 1`, `Acquire()` แบบ Stable 2-scans, volume/price_open ตรง VWAP ภายในหนึ่ง tick | C-06, C-07, C-08, C-09 |
| 8. Anchor จาก Deal จริง/VWAP + เปรียบ price_open ในหนึ่ง tick | Anchor = Deal VWAP (Reducer recompute จาก `m_deals`); runtime เทียบ `price_open` กับ VWAP ด้วย `SYMBOL_TRADE_TICK_SIZE/2` | C-06, C-07 |
| 9. out-of-Bounds fill = Recovery Error, ไม่เลื่อน Bounds/ไม่ปิด Position | Reducer `ApplyInitialBootstrap` reject `anchor < lower || anchor > upper`; runtime แค่ `Fail()` (ไม่มี close path) | C-49 |
| 10. Atomic Type 9: config + epoch 1 + anchor + geometry + mapping + ACTIVE ใน record เดียว, append ก่อน publish, replay idempotent | `ApplyInitialBootstrap()` ตรวจทุกอย่างก่อน แล้ว commit ทั้งหมดในครั้งเดียว; runtime append → publish; publish fail → `ReplayDurableState()` ไม่ append ซ้ำ | C-06, C-11, C-12, C-36, C-30 |
| 11. envelope v2 + อ่าน v1, STATE v5, คง version/type limit | `TGK_GRID_MAPPING_SNAPSHOT_SCHEMA_VERSION 2`, `TGKGridMappingRecordTypeAllowedInSnapshotSchema`, STATE v5 (header 21 / request row 26, อ่าน v1–v4) | C-45, C-46, C-31 |
| 12. no-trade unit tests + ต่อ Production EA initial-entry path | `test_grid_initial_entry.mq5` + `TGK_GridV1.mq5` wiring | ทั้งชุด |

### Storage/Contract versions ที่ใช้

| รายการ | ค่า | Backward reader |
|---|---|---|
| Production Snapshot Storage envelope (manifest/journal header) | 2 | 1 |
| Standalone `GridEntryMappingStorage` record schema | 4 | 1, 2, 3 |
| Journal record type | 1–9 (8/9 เฉพาะ envelope 2) | ตาม schema |
| `ENTRY_INTENT` payload | v4 (17 ฟิลด์) | v1–v3 |
| STATE payload | v5 (header 21, request row 26) | v1–v4 |
| `INITIAL_ENTRY_RESOLVED` | `v1|INITIAL_ENTRY_RESOLVED|<request>|<order>` (4 ฟิลด์) | ไม่มี (schema ใหม่) |
| `INITIAL_BOOTSTRAP` | `v1|INITIAL_BOOTSTRAP|...` (20 ฟิลด์) | ไม่มี (schema ใหม่) |

### พฤติกรรมสำคัญที่ตัดสินใจภายในกรอบ SPEC
- ทุก durable append ของ WP-06C.1 วิ่งผ่าน `CTGKGridEntryMappingSnapshotStorage` **instance เดียวกับ WP-06B deal journal** (`g_storage`) ไม่ใช้ storage ภายในของ port เพื่อกัน sequence diverge
- `ProcessCycle()` เรียก `SynchronizeDurableState()` ก่อน `Classify()`: ถ้า durable sequence มากกว่า in-memory (append สำเร็จแต่ publish ไม่สำเร็จ/มี record ค้าง) จะ replay จาก Snapshot+Journal แทนการ append ซ้ำ — ตรงกับ safety contract "append success/publish failure ต้อง gate closed และ recover ด้วย replay"
- `GridBootstrapRecovery::Run()` คืน `WAIT_INITIAL_ENTRY` สำหรับ store ที่ Config Epoch 0 (แทนการรายงาน corruption) และยอมรับ Lifecycle mirror ที่ "ไม่มี" เฉพาะ origin Initial Bootstrap (`fixed_lot_migration_key == "-"`) เท่านั้น; mirror ที่มีแต่ขัดแย้งยัง fail closed
- EA รัน Initial Entry cycle ใน `OnTick`; `OnTimer` ยังคงเป็น Deal worker ของ WP-06B เท่านั้น

## Tests Added / Updated

### เพิ่ม: `Experts/TGK/Tests/Grids/test_grid_initial_entry.mq5`
ใช้ `CTGKGridTestRunner` เดิม, Fake execution port (ไม่มีการยิง order จริง), scripted read-only Position source และ **Production Snapshot Storage/Reducer ตัวจริง**

| Test ID | Test function | สิ่งที่พิสูจน์ |
|---|---|---|
| C-01 | `RunC01OutsideBoundsSendsNothing` | quote นอก Bounds → ไม่มี request, ไม่มี Intent |
| C-02 | `RunC02InsideBoundsSendsOnce` | BUY/SELL ใน Bounds → Intent 1 ครั้ง + request 1 ครั้ง, ทิศทางถูก, capture ครบ |
| C-03 | `RunC03IntentAppendFailureSendsNothing` | Intent append fail → ไม่ยิง order |
| C-04 | `RunC04AcceptedWithoutEvidence` | accepted ไม่มีหลักฐาน → unresolved, ไม่ยิงซ้ำ, ไม่มี canonical |
| C-05 | `RunC05NoFillResolution` | finalized no-fill → `RESOLUTION_PENDING` → Type 8 → `NO_FILL_RESOLVED` (ไม่มี retry อัตโนมัติ) |
| C-06 / C-12 / C-36 | `RunC06BootstrapFromActualFill` | Anchor = fill จริง (4000.0 ไม่ใช่ quote 4000.5), epoch 1, mapping 1, ACTIVE, geometry, reconciliation pending |
| C-07 | `RunC07PartialDealsVwap` | 2 partial deals → weighted VWAP + aggregate volume |
| C-28 | `RunC28PriceOpenMismatch` | `POSITION_PRICE_OPEN` ต่างจาก Deal VWAP 10 ticks → Recovery Error; ต่าง 0.4 tick → Bootstrap ผ่าน (พิสูจน์ว่าเกณฑ์คือหนึ่ง tick จริง) |
| C-08 | `RunC08MultiplePositionsFailClosed` | 2 Position Identifier → Recovery Error, ไม่ bootstrap |
| C-09 | `RunC09UnstableSnapshot` | snapshot ไม่ stable → Recovery Error, ไม่มี record 9 |
| C-10 | `RunC10BootstrapAppendFailure` | Type 9 append fail → ไม่มี partial publication |
| C-11 / C-13 / C-37 | `RunC11ReplayAfterDurableBootstrap` | durable Type 9 + publish fail → replay สร้าง canonical ครบ, record 9 มี 1 ครั้ง, cycle ถัดไปไม่ append ซ้ำ |
| C-23/C-27/C-33/C-48 | `RunC23RestorePendingIntent`, `RunC48AmbiguousDispatch` | ปิด/เปิด runtime ใหม่แล้วยัง unresolved, ไม่ยิงซ้ำ, ใช้ captured config; Intent ไม่มี Result = Recovery Error |
| C-24 | (อยู่ใน `RunC23RestorePendingIntent`) | Inputs ปัจจุบันเปลี่ยน → in-flight ยังใช้ captured Bounds/Mode |
| C-25/C-34/C-35 | `RunC25NoFillRetryCapturesNewInputs`, `RunC34NoFillResolutionFailure` | หลัง Type 8 retry capture Inputs ใหม่; Type 8 append fail = Recovery Error และ attempt ยังอยู่ |
| C-26 | `RunC26BootstrapUsesCapturedConfig` | Inputs เปลี่ยนระหว่างรอ fill → bootstrap ยังใช้ captured config |
| C-29 | `RunC29MalformedIntent` | payload version ผิด / volume ไม่ตรง lot / epoch ไม่ใช่ 0 / lower > upper → reject ไม่มี Request |
| C-30 | `RunC30BootstrapConfigMismatch` | Type 9 config ไม่ตรง captured Intent → reject ไม่มี partial |
| C-31/C-32 | `RunC31EmptyPreConfiguration` | pre-config Snapshot ที่ sequence 0 + restore เป็น IDLE |
| C-45/C-46 | `RunC45SchemaOneCompatibility` | เขียน schema 1 จริงด้วย seam → อ่าน/replay ได้; type 8/9 ถูกปฏิเสธทั้ง gate และ `Append`; schema 2 ยอมรับ |
| C-49 | `RunC49FillOutsideBounds` | fill slippage นอก Bounds → Recovery Error, ไม่มี geometry/record 9, ไม่มี compensating trade |
| CR-01 | `RunCR01DealRecoveryBlocksInitialEntry` | Deal recovery error → runtime sticky `RECOVERY_ERROR`; สอง cycle ไม่มี request/Intent ทั้ง memory และ durable |
| CR-03 | `RunCR03NearBoundaryLevelCounts` | Bounds ที่ `4.9999999995` steps: canonical count = 5/11 และ Type 9 ถูก accept; ถ้า Reducer ยังใช้ epsilon เดิมจะ reject |

### แก้ไข: `Experts/TGK/Tests/Grids/test_grid_entry_deal_correlation.mq5`
- B-09: assert STATE payload เป็น `v5` (เดิม `v4`) เพราะ SPEC ข้อ 11 กำหนด STATE v5 — เป็นการปรับ expectation ตาม contract ใหม่ ไม่ใช่การผ่อน assertion
- B-19/B-28: ปรับ version expectation/fixture guard ตาม schema ใหม่ (ดูหัวข้อ "แก้ไขหลัง Product Owner run ครั้งที่ 2")

### แก้ไขหลัง Product Owner run ครั้งที่ 1 (2026-12-02): test fixture 3 จุด
Product Owner รายงานผลรันจริง: **22 tests, 18 passed, 4 failed / 185 assertions, 176 passed, 9 failed** — ทั้ง 4 failure มาจาก fixture/expectation ของ test เอง ไม่ใช่ production code (`GridInitialEntryRuntime.mqh` ไม่ถูกแก้เลยในรอบนี้):

| Test | อาการ | Root cause | การแก้ |
|---|---|---|---|
| C-04 | `Anchor mapping query is healthy` = false | `TryGetPositionMapping()` ของ Reducer fail closed เมื่อ `m_config_epoch <= 0` (ถูกต้องตาม contract) แต่ test คาดว่า healthy ในสถานะ pre-configuration | เปลี่ยน assertion เป็นยืนยันว่า query **fail closed ก่อนมี canonical config** (AssertFalse) และยังคง AssertFalse ว่าไม่มี Anchor mapping |
| C-05 | เหมือน C-04 | เหมือน C-04 | เหมือน C-04 |
| C-25 | `new attempt is unresolved` ได้ `BLOCKED` (0) แทน `REQUEST_UNRESOLVED` (2), ไม่มี request ใหม่, Intent ใหม่มี Bounds/Step เป็น 0 | `STGKGridInitialEntryRequest changed;` ไม่เคยถูกเซต `fixed_lot` → `fixed_lot = 0.0` → `ValidateRequest()` ปฏิเสธ (ถูกต้อง) | เพิ่ม `SetBuyRequest(changed, UnitLot());` ก่อน override Bounds/Mode/Step |
| C-30 | `fixture and fill evidence are ready` = false | test สร้าง Storage/Reducer เองแล้ว append ทันที โดยไม่เคย commit empty pre-configuration manifest → `NextSequence()`/`Append()` คืน false และ `Replay()` ไม่มี committed state | เปลี่ยนไปใช้ `BeginFixture()` (เรียก `EnsurePreConfiguration()` ให้) แทนการ `Initialize` สองตัวตรง ๆ |

ไม่มีการผ่อน assertion ใด ๆ: C-04/C-05 ยังยืนยัน "ไม่มี Anchor mapping" และ C-25/C-30 ยังคงยืนยันข้อกำหนดเดิมทุกข้อ
หลังแก้: `test_grid_initial_entry.mq5` compile `0 errors, 0 warnings` (10876 ms) — Product Owner รันซ้ำแล้ว **PASS 22/22**

### แก้ไขหลัง Product Owner run ครั้งที่ 2 (2026-12-02): `test_grid_entry_deal_correlation` fixture/expectation 2 จุด
Product Owner รายงาน: `test_grid_initial_entry` ผ่านแล้ว แต่ `test_grid_entry_deal_correlation` ได้ **30 tests, 28 passed, 2 failed / 251 assertions, 249 passed, 2 failed** (B-19, B-28) — ทั้งสอง failure มาจาก expectation/fixture ของ test ที่ยังอ้าง schema เดิม ไม่ใช่ production code (`GridEntryMappingStorage.mqh` / `GridEntryMappingReducer.mqh` ไม่ถูกแก้ในรอบนี้):

| Test | อาการ | Root cause | การแก้ |
|---|---|---|---|
| B-19 | `Journal schema v3` | expected=3, actual=4 — test ยัง assert ค่าเดิมของ `TGK_GRID_ENTRY_MAPPING_SCHEMA_VERSION` ทั้งที่ WP-06C.1 bump record schema 3 → 4 สำหรับ `INITIAL_ENTRY_RESOLVED`/`INITIAL_BOOTSTRAP` (SPEC ข้อ 11) | เปลี่ยน expected เป็น 4 พร้อม label `Journal record schema v4`; ปรับ label/comment ที่ยังเขียน "schema 3" ให้ตรงกับ record schema ปัจจุบัน |
| B-28 | `corrupt mapped Snapshot fixture removes one retained Deal record` | expected=1, actual=0 — fixture guard เช็ค `mapped_snapshot_fields[0] == TGK_GRID_MAPPING_STATE_PAYLOAD_VERSION` (`"v4"`) แต่ reducer export เป็น `TGK_GRID_MAPPING_STATE_INITIAL_PAYLOAD_VERSION` (`"v5"`) แล้ว guard จึง false และ loop ตัด `D` record ไม่ทำงาน (payload ไม่ถูก corrupt จริง) | guard ยอมรับทั้ง `v4` และ `v5` (header ยังเป็น 21 ฟิลด์เท่ากัน) แล้วตัด `D` record + เซต `deal_count = 0` ตามเดิม; label assertion เป็น `STATE v5 mapped Snapshot without Deal evidence is rejected` |

ไม่มีการผ่อน assertion: B-19 ยังยืนยัน schema version ที่ contract กำหนด และ B-28 ยังยืนยันว่า mapped positive-fill Snapshot ที่ขาด retained Deal evidence ต้องถูก reject (payload ที่ corrupt แล้วยังทำให้ `finalized_deals != final_deal_count` → `RestoreSnapshot` คืน false ตามเดิม)
หลังแก้: `test_grid_entry_deal_correlation.mq5` compile `0 errors, 0 warnings` (11676 ms) — Product Owner รันซ้ำแล้ว **PASS 30/30**

## Remediation after CTO Formal Code Review — CHANGES_REQUESTED (2026-12-02)

CTO review บน Card #26 (Trello) สรุปเป็น `CHANGES_REQUESTED` พร้อม CR-01..CR-03 Scope ถูก freeze ที่ finding ทั้งสาม: ไม่เปลี่ยน SPEC/TEST_PLAN, ไม่แตะ WP-06C.2 และไม่แตะไฟล์นอกขอบเขต C.1

### Finding Closure Matrix

| ID | Severity | Required correction | Acceptance condition | Code/test location | Evidence | Status |
|---|---|---|---|---|---|---|
| CR-01 | P1 | Entry Gate ต้อง Fail Closed เมื่อ WP-06B Deal worker อยู่ใน Recovery Error ก่อน Initial Entry cycle | เมื่อ Deal worker recovery error: ไม่มี Initial Request, runtime อยู่ใน Recovery Error และไม่กลับมา IDLE เอง | `Experts/TGK/TGK_GridV1.mq5` (`OnTick` guard, `OnTimer` propagation), `Include/BotTrade/Grid/GridInitialEntryRuntime.mqh` (`ProcessCycle` sticky guard, `EnterRecoveryError`), test `RunCR01DealRecoveryBlocksInitialEntry` | static trace (ทุก path ที่เรียก `ProcessCycle` คือ `OnTick` เดียว) + test ใหม่ (2 cycles, `send_count == 0`, `RequestCount() == 0`, ไม่มี durable Intent) — test รันโดย Product Owner 2026-12-02: **PASS** | FIXED (PO re-test PASS 2026-12-02) |
| CR-02 | P2 | Type 9 publication ต้องไม่เหลือ partial state เมื่อ allocation ล้มเหลว | build ทั้ง Level/Position ใน temp array ก่อน, allocate/rollback ก่อนเขียน field ใด ๆ | `Include/BotTrade/Grid/GridEntryMappingReducer.mqh` `ApplyInitialBootstrap()` (commit block) | structural review: allocation ทั้งสองเกิดก่อน mutation แรก และ `ArrayResize` ที่สองล้มเหลว → คืน `m_levels` เป็นขนาดเดิม; C-30 ยังยืนยันว่า Type 9 ที่ถูก reject ไม่มี partial publication | FIXED (allocation-failure injection ไม่มีใน harness — ดู Limitations 9) |
| CR-03 | P2 | Runtime/Reducer/Engine ต้องใช้ level-count rule เดียวกัน | Reducer ไม่มี epsilon ของตัวเอง; geometry ใกล้ integer boundary ต้องไม่ถูก reject | `TGKGridComputeLevelCounts()` ใน `GridTypes.mqh` เป็น canonical; `GridEntryMappingReducer::ComputeLevelCounts()` delegate; test `RunCR03NearBoundaryLevelCounts` | `(4000-3500.00000005)/100 = 4.9999999995` steps: canonical rule = 5 lower levels / 11 total; fixture เดียวกันจะถูก reject ถ้า Reducer ยังใช้ `+1e-10` เดิม — test รันโดย Product Owner 2026-12-02: **PASS** | FIXED (PO re-test PASS 2026-12-02) |

### Regression Matrix (prior findings ยังไม่ regress)

| Prior item | การเปลี่ยนแปลงที่อาจกระทบ | หลักฐาน | Status |
|---|---|---|---|
| B-19 / B-28 (`test_grid_entry_deal_correlation` schema expectation/fixture) | ไม่มีการแก้ไฟล์ทดสอบนั้นหรือ storage/reducer schema | diff ไม่แตะ B-19/B-28; compile ผ่าน | คงเดิม (PASS 30/30 ก่อน remediation) |
| C-04 / C-05 (Anchor mapping fail closed ตอน pre-config) | `ProcessCycle` guard ใหม่เป็น sticky Recovery Error เท่านั้น | fixture ไม่ได้เรียก `EnterRecoveryError`; C-04/C-05 path ไม่เปลี่ยน | คงเดิม (PASS 22/22 ก่อน remediation) |
| C-25 / C-30 (fixture `fixed_lot` / `BeginFixture`) | `ApplyInitialBootstrap` เปลี่ยนเฉพาะลำดับ allocation | C-30 ยังใช้ `BeginFixture` + reject path เดิม | คงเดิม |
| C-45 / C-46 (envelope schema 1/2 + type gate) | ไม่แตะ envelope/type gate | diff ไม่แตะ `GridEntryMappingSnapshotStorage`/`GridEntryMappingStorage` | คงเดิม |

### Requirement-to-Code Trace (affected paths)
1. `OnTick` → `if(!g_runtime_ready || g_deal_recovery_error) return;` → ไม่มีทางเข้าถึง `g_initial_entry.ProcessCycle()`
2. `OnTimer` → `ProcessCycle` ของ Deal correlator คืน recovery error → `g_deal_recovery_error = true` → `g_initial_entry.EnterRecoveryError()` (ยกเว้น status `BOOTSTRAPPED` ที่ไม่มี Initial cycle เหลือ)
3. `CTGKGridInitialEntryRuntime::ProcessCycle` → guard `m_recovery_required || status == RECOVERY_ERROR` ก่อน `SynchronizeDurableState()`/`Classify()`
4. `ApplyInitialBootstrap` → validate ทั้งหมด → build `published_levels`/`published_positions` → allocate published arrays (rollback) → copy → เปลี่ยน config/epoch/anchor/mapping/ACTIVE
5. `ComputeLevelCounts` → `TGKGridComputeLevelCounts` (GridTypes) ตัวเดียวกับที่ Runtime/Engine ใช้

### API Semantics Audit
- `ArrayResize(dst, n)`: คืนขนาดจริงหลังเรียก; ใช้เป็น success test ตามที่โค้ดทั้งไฟล์ทำอยู่แล้ว การย่อขนาด (rollback) ไม่ต้อง allocate ใหม่
- `ArraySize(m_levels)` ถูกใช้เป็นขนาดก่อน commit; pre-condition ของ Type 9 บังคับ `ArraySize(m_levels) == 0` และ `ArraySize(m_positions) == 0` ก่อนถึง commit block
- `StringToDouble`/`DoubleToString(...,8)` round-trip ของ Bounds ใน fixture ต่างกันไม่เกิน `1e-13` จึงผ่าน tolerance `1e-8` ของ captured-config comparison
- `MathFloor` ใช้กับค่าที่ผ่าน guard แล้วเท่านั้น (step > 0, anchor ภายใน Bounds, total <= 1000) จึงไม่มี negative/NaN

### Adversarial Review (failure modes ที่ตั้งใจท้าทาย)
| Failure mode | Disposition |
|---|---|
| Deal recovery error แล้ว OnTick ยังส่ง Initial Entry | ปิดด้วย EA guard + runtime sticky flag (CR-01); test ยืนยัน `send_count == 0` สองรอบ |
| Recovery error แล้ว runtime กลับ IDLE จาก classification รอบถัดไป | `ProcessCycle` คืน `RECOVERY_ERROR` ก่อน `Classify()`; `Restore()` ล้าง flag เฉพาะตอน `OnInit` |
| Allocation ของ `m_positions` ล้มหลัง `m_levels` ถูก resize | ทำ allocation ทั้งคู่ก่อน mutation และ rollback ขนาด `m_levels` (CR-02) |
| Reducer ปฏิเสธ Type 9 ที่ Runtime สร้างจาก count rule ต่างกัน | canonical helper ตัวเดียว (CR-03) + test ที่ boundary |
| การ tighten validation ของ helper (bounds > 0, total > 1) ไป reject ข้อมูลเดิม | legacy snapshot ที่ config epoch > 0 ต้องมี positive Bounds/อย่างน้อย 2 levels ตาม geometry ของ Engine อยู่แล้ว; เป็น fail-closed ที่สอดคล้อง contract |

### Re-test Evidence (Product Owner, 2026-12-02)
- Product Owner รายงานหลัง remediation: **เทสต์ผ่านทุกไฟล์** — `test_grid_initial_entry` (24 tests = 22 เดิม + `RunCR01DealRecoveryBlocksInitialEntry`, `RunCR03NearBoundaryLevelCounts`) ผ่าน และ test EA อื่นทั้งหมดใน `Experts/TGK/Tests/Grids/` ผ่าน (full no-trade Grid Regression)
- ไม่มี code change หลัง compile gate 28/28 (`0 errors, 0 warnings`) — การแก้ไขรอบ remediation ถูก freeze ก่อนการรันเทสต์นี้
- หมายเหตุ: หลักฐานนี้เป็นการรายงานผลของ Product Owner (ผู้รัน MT5 test suite ตาม AGENTS.md); implementer ไม่ได้รันเทสต์เอง

## Compile Evidence

Environment (ตาม AGENTS.md "Verified compile environment"): `WINEPREFIX="$HOME/wine-python-mt5"`, `/usr/local/bin/wine`, `MetaEditor64.exe`, `/inc:` ชี้ repository root, log UTF-16LE แปลงด้วย `iconv`

ตรวจสอบ consumer ของ `.mqh` ที่แก้ทั้งหมดด้วย `grep -rl` และ compile **ทุก** program ใน `Experts/TGK/Tests/Grids/` (27 ไฟล์) + EA:

| Program | Result |
|---|---|
| `Experts/TGK/TGK_GridV1.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_bootstrap_recovery.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_entry_deal_correlation.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_entry_execution.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_entry_execution_pipeline.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_entry_execution_policy.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_entry_execution_resolver.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_entry_mapping_reducer.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_entry_mapping_snapshot.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_entry_mapping_storage.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_identity.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_identity_multichart.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_initial_entry.mq5` (**ใหม่**) | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_level_engine.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_level_runtime_coordinator.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_lifecycle.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_open_position_reconciliation.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_open_position_snapshot.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_order_execution.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_order_execution_demo.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_persistence.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_position_reconciler.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_restart_persistence.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_runtime_orchestrator.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_runtime_restoration.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_state_machine.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_trade_event_probe.mq5` | `0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_types.mq5` | `0 errors, 0 warnings` |

**สรุป: 28/28 programs — `0 errors, 0 warnings`** (EA + 27 test EAs)

หลัง remediation CR-01..CR-03 (2026-12-02) compile ซ้ำทั้ง 28 programs (EA + 27 test EAs) ด้วย loop เดียวกัน: ทุกโปรแกรมยังเป็น `0 errors, 0 warnings` (เช่น `test_grid_initial_entry.mq5` 12477 ms, `TGK_GridV1.mq5` 9416 ms)

Compile PASS เป็นเพียงหลักฐานว่า compiler ผ่าน ไม่ใช่หลักฐานว่า test หรือ runtime ผ่าน

## Tests Run

| Test EA / Suite | Result | Evidence |
|---|---|---|
| ทุก Grid test EA | **Not run by Implementer** | AGENTS.md สงวนการรัน MT5 test suite ให้ Product Owner |
| `test_grid_initial_entry` (run 1, 2026-12-02) | **FAIL** — 22 tests, 18 passed, 4 failed; 185 assertions, 176 passed, 9 failed | Product Owner รายงาน Log จาก MT5; failure ทั้งหมดเป็น fixture/expectation (C-04, C-05, C-25, C-30) แก้แล้วตามหัวข้อ "แก้ไขหลัง Product Owner run ครั้งที่ 1" |
| `test_grid_initial_entry` (run 2, 2026-12-02) | **PASS** — 22/22 tests | Product Owner รายงานผ่านหลังแก้ fixture 4 จุด |
| `test_grid_entry_deal_correlation` (run 1, 2026-12-02) | **FAIL** — 30 tests, 28 passed, 2 failed; 251 assertions, 249 passed, 2 failed | Product Owner รายงาน Log จาก MT5; failure ทั้งหมดเป็น expectation/fixture (B-19, B-28) แก้แล้วตามหัวข้อ "แก้ไขหลัง Product Owner run ครั้งที่ 2" |
| `test_grid_entry_deal_correlation` (run 2 หลังแก้ B-19/B-28) | **PASS** — 30/30 tests | Product Owner รายงานผ่าน 2026-12-02 |
| Full Grid Regression (no-trade) | **PASS** — test files อื่นทั้งหมดผ่าน | Product Owner รายงานผ่าน 2026-12-02 |
| `test_grid_initial_entry` (หลัง remediation CR-01/CR-03, 2026-12-02) | **PASS** — suite 24 tests (22 เดิม + `RunCR01DealRecoveryBlocksInitialEntry`, `RunCR03NearBoundaryLevelCounts`) | Product Owner รายงานว่าเทสต์ผ่านทุกไฟล์ 2026-12-02 |
| test EA อื่นทั้งหมดใน `Experts/TGK/Tests/Grids/` (หลัง remediation) | **PASS** — full no-trade Grid Regression ผ่านทุกไฟล์ | Product Owner รายงานว่าเทสต์ผ่านทุกไฟล์ 2026-12-02 |

## Tests Not Run / Limitations

1. **MT5 test suites รันโดย Product Owner เท่านั้น** — Implementer compile เท่านั้น (ดู `Tests Run`)
2. `test_grid_initial_entry` ใช้ `CTGKGridEntryMappingSnapshotStorage` ตัวจริง จึงต้องรันบน terminal ที่ล็อกอินบัญชีจริง (ไฟล์ Journal/Snapshot ต้องเขียนได้) ไม่ใช่ Strategy Tester trading — **ห้าม** ตั้งเป็น trading mode
3. `Run()` path ของ canonical state ต้องมี Lifecycle mirror; WP-06C.1 อนุโลมเฉพาะกรณี mirror ไม่มีจริงและ origin เป็น Initial Bootstrap เท่านั้น (mirror ที่มีแต่ขัดแย้งยัง fail closed) — เป็นการตีความที่ควรให้ CTO ยืนยัน
4. หลัง Bootstrap สำเร็จ `coordinator.IsReconciliationPending()` ยังเป็น true; WP-05C reconciliation ของ Anchor position เป็นงานถัดไป ไม่ได้ทำใน C.1
5. `CTGKGridEntryCTradePort` ยังถือ storage handle ที่สองบนไฟล์ชุดเดียวกัน (initialize แล้ว replay เท่านั้น) — WP-06C.1 ไม่ใช้ handle นั้นเขียนเลย; ห้ามใช้ `port.AppendRecord()`/`port.NextSequence()` กับ instance นี้ในอนาคต
6. C-11 พิสูจน์ "append สำเร็จแต่ publish ไม่สำเร็จ" ด้วยการ append ผ่าน storage ตรง ๆ แล้วให้ runtime replay; ไม่ได้จำลอง process crash จริง (อยู่นอก scope ตาม D-06-06)
7. C-24 ถูกพิสูจน์รวมใน C-23 test function (ไม่มี test function แยกชื่อ C-24) และ C-12/C-13 รวมอยู่ใน C-06/C-11 — coverage ครบแต่ไม่แยกชื่อ test function
8. C-05 คืน runtime status `NO_FILL_RESOLVED` (ไม่ใช่ `WAIT_INITIAL_ENTRY`): TEST_PLAN หมายถึงสถานะ Grid ที่ไม่มี canonical config ซึ่งตรงกัน (ยืนยันด้วย `HasCanonicalConfig() == false` และไม่มี Anchor mapping) — ควรให้ CTO ยืนยันการตีความชื่อ status นี้
9. **CR-02 allocation-failure injection ไม่มีใน test harness** — MQL5 ไม่มี seam สำหรับบังคับให้ `ArrayResize` ของ `m_positions` ล้มเหลวหลังจาก `m_levels` สำเร็จ การปิด finding ใช้ structural guarantee (allocate ทั้งคู่ก่อน mutation + rollback) และ C-30 สำหรับ reject path; allocation-failure path ยังไม่มี runtime test
10. **CR-01 การเชื่อมที่ระดับ EA ไม่มี unit test** — `OnTick`/`OnTimer` ของ `TGK_GridV1.mq5` ไม่ได้อยู่ใน include ที่ test EA โหลดได้; test ใหม่พิสูจน์เฉพาะ runtime gate (`EnterRecoveryError` + sticky `ProcessCycle`) ส่วน EA wiring อาศัย compile + static trace และต้องให้ CTO ยืนยัน
11. `TGK_GridV1.mq5` **compile only — ไม่ได้ attach หรือรันบน chart** (เหมือน WP-06A/WP-06B): การรัน EA จะส่ง Initial Entry จริงเมื่อราคาอยู่ใน Bounds ซึ่งเป็นการเทรดนอกขอบเขต WP-06C.1 (Out of Scope: Demo/Live/Strategy Tester trading) ดังนั้น EA path มีเพียง compile evidence; runtime ของ EA path ต้องได้รับอนุญาตแยกจาก Product Owner

## Self-Review Evidence

### Requirement-to-Code Trace
1. `OnInit` → `g_bootstrap.Run()` → (fresh) `WAIT_INITIAL_ENTRY` → `g_initial_entry.Initialize` → `EnsurePreConfiguration()` → `g_entry_port.Initialize` → `Restore()`
2. `OnTick` → `g_initial_entry.ProcessCycle(request, bid, ask)` → `SynchronizeDurableState()` → `Classify()` → หนึ่งใน: `Fail` / `RESOLUTION_PENDING`→`ResolveInitialNoFill` / `REQUEST_UNRESOLVED` / `BOOTSTRAPPED` / `IDLE`→`SendInitialEntry`
3. `SendInitialEntry` → `AppendAndApply(ENTRY_INTENT)` → `SendMarketOrder` → `AppendAndApply(EXECUTION_RESULT)`
4. `BootstrapInitialFill` → ตรวจ finalized fill + `Acquire()` Stable + volume/price_open → `AppendAndApply(INITIAL_BOOTSTRAP)` → Coordinator hydrate
5. `ApplyCommittedRecord`/`Replay` → `ApplyEntryIntent`(v4) / `ApplyInitialEntryResolved` / `ApplyInitialBootstrap`

### Acceptance Evidence Audit
| Acceptance criterion | หลักฐานที่มี | สถานะ |
|---|---|---|
| C.1 tests + regression PASS | Product Owner รันใหม่ 2026-12-02 หลัง remediation: ทุกไฟล์ใน `Experts/TGK/Tests/Grids/` ผ่าน (รวม `test_grid_initial_entry` 24 tests); ก่อน remediation ก็ผ่าน 22/22 + 30/30 + full no-trade regression | **DONE — PO re-test PASS 2026-12-02** |
| affected programs compile 0/0 | ตาราง Compile Evidence 28/28 | DONE (Implementer) |
| ไม่มี Trade Request ใน unit tests | Fake port ไม่มี `OrderSend`/`CTrade`; ไม่มี `.mq5` ใหม่เรียก CTrade | DONE (static) |
| IMPLEMENTATION_REPORT ครบหัวข้อ | ไฟล์นี้ | DONE |
| ไม่ Commit/Push | `git status` ยังเป็น working tree, ไม่มี commit ใหม่ | DONE |

### Adversarial Review (failure modes ที่ตั้งใจท้าทาย)
- **ยิงซ้ำหลัง accepted แต่ยังไม่มีหลักฐาน** → C-04 ยืนยันไม่ยิงซ้ำ
- **append สำเร็จ/publish ล้ม** → `ReplayDurableState()`; C-11 ยืนยัน record 9 มีครั้งเดียวและ state ครบ
- **Type 9 append ล้ม** → ไม่มี publication ใด ๆ (C-10) เพราะ commit เกิดหลัง validation ทั้งหมด
- **no-fill retry ก่อน Type 8 durable** → ทำไม่ได้เพราะ `Classify()` คืน `RESOLUTION_PENDING` จนกว่า append สำเร็จ (C-05, C-34)
- **fill slippage นอก Bounds** → Recovery Error, ไม่เลื่อน Bounds, ไม่ปิด Position (C-49)
- **Position evidence ไม่ stable / หลาย Position** → fail closed (C-08, C-09)
- **legacy envelope ลักลอบ type 8/9** → gate ที่ทั้ง `Append` และ reader (C-46)
- **malformed/unsupported Intent** → reject โดยไม่มี Request (C-29)

## Quality Checks
- `git diff --check`: ผ่าน (exit 0) ทั้งก่อนและหลัง remediation; `git diff --cached --check`: ผ่าน (exit 0)
- Full diff review: อ่าน diff ของ `GridTypes`, `GridLevelEngine`, `GridOpenPositionSnapshot`, `GridBootstrapRecovery`, `GridEntryMappingStorage`, `GridEntryMappingSnapshotStorage`, `TGK_GridV1` และช่วงสำคัญของ Reducer (`ExportSnapshot`, `RestoreSnapshotInternal`, `ApplyInitialBootstrap`, `ApplyRecord`) แล้ว
- Remediation diff review (2026-12-02): อ่าน diff ของ `TGK_GridV1` (OnTick guard + OnTimer propagation), `GridInitialEntryRuntime` (sticky guard + `EnterRecoveryError`), `GridEntryMappingReducer` (count delegation + atomic commit) และ test ใหม่ 2 ตัว แล้ว
- ตรวจว่า Engine validation เดิมครอบ conditions ที่ helper เพิ่ม (bounds > 0, anchor ใน Bounds)
- Git status (ตรวจ 2026-12-02 หลัง Product Owner re-test): 13 path อยู่ใน index (`M `/`A `, worktree clean) — implementer ไม่ได้เป็นผู้ stage และไม่ได้ unstage/commit/push ใด ๆ รวมถึง `.serena/memories/workflow/current-phase.md` ที่ไม่ได้แก้
- ไม่มีการ commit/push/stage โดย implementer ในรอบ remediation

## Contract / Scope Deviations
- ไม่มีส่วนที่ขยาย scope เกิน WP-06C.1
- ปรับ expectation ของ test เดิม 1 จุด (`v4` → `v5`) ตาม SPEC ข้อ 11 ซึ่งเป็น contract ที่ได้รับอนุมัติแล้ว
- CR-03 ทำให้ count rule เป็น canonical ตัวเดียว: Reducer จึงเข้มขึ้นเล็กน้อย (Bounds ต้อง > 0 และต้องมีอย่างน้อย 2 levels) ตาม geometry ของ Engine — เป็น fail closed ไม่ใช่การเปลี่ยน contract
- ไม่ได้แก้ `PROJECT_STATUS.md` / roadmap / phase docs เพราะ CTO ยังไม่ APPROVED (รอบล่าสุด = CHANGES_REQUESTED; จะอัปเดตตอนปิด WP)

## Remaining Issues
1. รอ **CTO re-review CR-01..CR-03** — Product Owner re-test หลัง remediation ผ่านครบทุกไฟล์แล้ว (2026-12-02); ยังไม่มี `CODE_REVIEW.md` ในโฟลเดอร์ WP-06C.1 (จะอัปเดต `PROJECT_STATUS.md`/docs หลัง APPROVED ตาม Documentation Consistency Gate)
2. ต้องให้ CTO ยืนยันการตีความ Initial Bootstrap mirror tolerance (ข้อ 3 ใน Limitations)
3. WP-05C reconciliation ของ Anchor position หลัง Bootstrap ยัง pending (งานถัดไป ไม่ใช่ scope C.1)
4. WP-06C.2 (normal candidate entry) ยังไม่เริ่ม — ตาม Implementation Boundary

## Safety Confirmation
- [x] No Trade Requests in Unit Tests (Fake port เท่านั้น ไม่มี `CTrade`/`OrderSend` ใน test EA ใหม่)
- [x] No Demo/Live/Strategy Tester trade execution (ไม่ได้รันอะไรบน MT5)
- [x] No Commit/Push
- [x] WP-06C.2 not started
