# WP-06D — Feasibility Review: Durable Mode Reset (CTO Architecture)

สถานะ: **Implementer Feasibility Review — ไม่ใช่ Architecture ใหม่ และไม่มีการแก้ Source/Schema/Test**
วันที่: 2026-12-04
ผู้ตรวจ: Freebuff (Implementer)
เอกสารที่ตรวจ: `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/MODE_RESET_CTO_ARCHITECTURE.md`
ขอบเขต: ตรวจความเป็นไปได้กับ Source จริงใน Repository เท่านั้น (read-only)

เอกสารนี้แยก **ข้อเท็จจริงที่ยืนยันจากโค้ด** ออกจาก **สมมติฐาน/ข้อที่ยังพิสูจน์ไม่ได้** ทุกข้อที่มีข้อสรุปจะอ้าง file + symbol (+ บรรทัดเมื่อมีนัยสำคัญ)

---

## 0. สรุปผู้บริหาร

| หัวข้อ | ผล |
|---|---|
| Overall Feasibility | **Feasible with Blockers** |
| Architecture direction (canonical-first, atomic commit, separate anchor-bootstrap record) | สอดคล้องกับโครงสร้างจริง และทำได้ |
| จำนวน Blocker | 4 (B-1…B-4) |
| จำนวนข้อที่ต้องแก้ถ้อยคำ/Design ก่อน implement | 6 (N-1…N-6) |
| ข้อที่ต้องให้ CTO ตัดสิน | 8 (Q-1…Q-8) |
| สิ่งที่แก้ไขในรอบนี้ | เพิ่มเอกสารนี้ไฟล์เดียว; ไม่แตะ Source / Schema / Test / Trello / commit |

Blocker ทั้ง 4 ไม่ได้มาจาก "ทิศทางผิด" แต่มาจาก **invariant ของ Canonical Reducer ที่ปัจจุบันผูกกับ "epoch > 0 ต้องมี Anchor และ Geometry เสมอ"** ซึ่งกระจายอยู่หลายจุด และจาก **ความสามารถของ Port ที่มีอยู่จริง** (Close resolution)

---

## 1. ภาพรวม Source ที่เกี่ยวจริง (Production Path)

ยืนยันจาก `Experts/TGK/TGK_GridV1.mq5` (include list และ global objects):

- Production ใช้: `CTGKGridIdentity`, `CTGKGridEntryMappingSnapshotStorage`, `CTGKGridEntryMappingReducer`, `CTGKGridLevelRuntimeCoordinator`, `CTGKGridBootstrapRecovery`, `CTGKGridEntryDealCorrelator`, `CTGKGridInitialEntryRuntime`, `CTGKGridNormalEntryRuntime`, `CTGKGridPositionCTradePort`, `CTGKGridPositionMetadataFileStore`, `CTGKGridPositionTpManager`
- **ไม่ถูก wire**: `CTGKGridLifecycle`, `CTGKGridStateMachine`, `CTGKGridRuntimeOrchestrator` — ยืนยันว่า Architecture §2.2 ถูกต้อง
- ลำดับ worker จริง (`RunRuntimeCycle`, บรรทัด 300): Deal → Initial Entry (ถ้า active) → Normal Entry → TP Manager
- `g_tp_manager.IsProtectionError()` เป็นตัวเดียวที่ปิด Entry Gate ในรอบปกติ (บรรทัด 395)
- `HasPendingInputChange()` ถูกคำนวณครั้งเดียวใน `CTGKGridBootstrapRecovery::Run()` (`DetectPendingInputChange`, บรรทัด 320) และ EA ใช้เพียงแสดง Comment (บรรทัด 74) — **ยังไม่มีกลไกตรวจจับ Input ต่างซ้ำในรอบ runtime และไม่มี Reset component ใด ๆ**

ผล: Architecture §3 (trigger) ไม่มีของเดิมให้ต่อยอดเลย นอกจาก flag ครั้งเดียวตอน OnInit — ต้องออกแบบ trigger ใหม่ทั้งหมด (ไม่ใช่ "เชื่อมของเดิม")

---

## 2. Architecture Section Review

### 2.1 §4.1 Record type 10 — `MODE_RESET_REQUESTED`

**ทำได้** แต่ต้องแตะ 4 ชั้น schema ไม่ใช่ 1 (ดู N-2):

| ไฟล์ | Symbol | ต้องแก้ |
|---|---|---|
| `GridEntryMappingStorage.mqh` | `ENUM_TGK_GRID_MAPPING_RECORD_TYPE` (บรรทัด 30–42) | เพิ่ม 10/11/12 |
| `GridEntryMappingStorage.mqh` | `TGKGridMappingMaxRecordTypeForSchema` (14), `ParseRecord` (196), `Append` (531) | schema 5 → max 12; ผ่อน range check |
| `GridEntryMappingSnapshotStorage.mqh` | `TGKGridMappingRecordTypeAllowedInSnapshotSchema` (19) | envelope schema 3 |
| `GridEntryMappingSnapshotStorage.mqh` | `IsValidRecordType` (~1170), `ParseJournalRecord` | ผ่อน cap ที่ `INITIAL_BOOTSTRAP` |
| `GridEntryMappingReducer.mqh` | `ApplyRecord` (2511) | เพิ่ม case 10/11/12 |
| `GridEntryMappingReducer.mqh` | private state + `ExportSnapshot` (2643) + `RestoreSnapshotInternal` (2832) | pending reset projection |

ข้อเท็จจริงสำคัญ: **ไม่มีแนวคิด "pending" ใด ๆ ใน Reducer ปัจจุบัน** ทุก field เป็น committed state ล้วน การเพิ่ม pending projection จึงเป็นการเพิ่ม state machine ที่สองในคลาสเดียว

### 2.2 §4.2 Record type 11 — `MODE_RESET_COMMITTED`

**ทำได้ แต่ `ApplyResetCommitted` เดิมใช้เป็นแม่แบบไม่ได้**:

- `ApplyResetCommitted` (1908) บังคับ `config_epoch > m_config_epoch`, `anchor > 0`, `level_count > 0` และคำนวณ `ComputeLevelCounts` จาก Anchor — เป็น Step Reset semantics ตรงตามที่ CTO ระบุ (ใช้ซ้ำไม่ได้กับ anchorless)
- **ห้ามลอกโครงสร้างการ mutate ของ `ApplyResetCommitted`**: เมธอดนี้เขียน `m_config_epoch`, `m_mode`, `m_grid_step` ฯลฯ ลง member ก่อน `ArrayResize(m_levels, ...)` และถ้า allocation ล้มจะตั้ง `RECOVERY_ERROR` โดย state ถูกแก้ไปแล้วบางส่วน (1910–1970)
- แม่แบบที่ถูกต้องคือ `ApplyInitialBootstrap` (2248) ซึ่ง (ก) ตรวจทุกอย่างก่อน mutate และ (ข) build publication ลง array ชั่วคราวแล้วจึงสลับ (มี rollback เมื่อ allocation ตัวที่สองล้ม — CR-02)
- ข้อกำหนด "Position/Request/Deal = 0" **ทำได้จริงและสอดคล้องของเดิม**: `ApplyPositionClosed` (~1800) ลบ Position, `RemoveDealsForRequest(request_id)` และลบ Request ทิ้งในระเบียนเดียว ดังนั้นหลัง Full Close ครบทุกตัว `PositionCount()/RequestCount()/DealCount()` = 0 ตามเงื่อนไข type 11 โดยธรรมชาติ
- ข้อกำหนด `has_anchor=false, anchor=0, level_count=0` **ขัดกับ invariant ที่ใช้อยู่ 7+ จุด** → ดู B-2/B-3

### 2.3 §4.3 Record type 12 — `ANCHOR_BOOTSTRAP`

**ทำได้ และมีของเดิมที่ใช้ซ้ำได้เกือบทั้งหมด**:

- `ApplyInitialBootstrap` (2248–2500) ตรวจครบตามที่ CTO ต้องการอยู่แล้ว: recompute VWAP จาก Deal ทุกตัว (`priced_volume/ deal_volume`), `anchor` ต้องเท่า VWAP ภายใน tick, ต้องอยู่ใน Bounds (D-06-09), `ComputeLevelCounts` + `TGKGridBuildLevelPrices` + `TGKGridInitialLevelState`, และตรวจ request/order/position identifier ตรงกัน
- ข้อแตกต่างที่ต้องแยก: `ApplyInitialBootstrap` บังคับ `config_epoch == TGK_GRID_MAPPING_INITIAL_CONFIG_EPOCH` (=1) และ `m_config_epoch == 0` (2323–2326) จึงต้องมี branch ใหม่ ไม่ใช่แก้เงื่อนไขเดิม (แก้เดิม = ทำลาย FRESH regression MR-25)
- จำเป็นต้องมี payload builder ใหม่: `BuildBootstrapPayload` (GridInitialEntryRuntime.mqh:306) hard-code `TGK_GRID_MAPPING_INITIAL_CONFIG_EPOCH` ใน field ที่ 18

### 2.4 §5 Snapshot / Journal compatibility

- **ถ้อยคำที่ต้องแก้**: Architecture §5 เขียน "Snapshot cap 64 KiB" — ไม่ตรงกับโค้ด ค่าจริงคือ
  - `TGK_GRID_MAPPING_MAX_SNAPSHOT_BYTES` = 16 MiB (`GridEntryMappingSnapshotStorage.mqh:10`)
  - `TGK_GRID_MAPPING_MAX_JOURNAL_BYTES` = 16 MiB (บรรทัด 11)
  - `TGK_GRID_MAPPING_MAX_RECORD_BYTES` = 65536 (64 KiB) (`GridEntryMappingReducer.mqh:337`)
  - `TGK_GRID_MAPPING_MAX_SERIALIZATION_BUFFER_BYTES` = 16 MiB (บรรทัด 335)
  - 64 KiB คือ **per-record** cap ไม่ใช่ Snapshot cap
- STATE v5 = 21 header fields ยืนยันจาก `ExportSnapshot` format string (2684) และ `RestoreSnapshotInternal` `header_count = has_fixed_lot_header ? 21 : 18` (2861)
- STATE v1–v5 อ่านได้ผ่าน prefix check + 2 header widths; v6 (23) ต้องเพิ่ม constant + branch และต้องแยก validation ของ epoch>0 ออกเป็น anchored/anchorless (ดู B-3)
- **Journal rotation ไม่ได้ถูกใช้ใน Production**: `NeedsRotation` (1485) และ `Rotate` (1520) มีอยู่จริง แต่ `grep` ทั้ง repo พบผู้เรียกเฉพาะใน test (`test_grid_bootstrap_recovery.mq5:1372,1458`, `test_grid_entry_mapping_snapshot.mq5` หลายจุด) ไม่มี caller ใน Production เลย
  - ผล: "Journal segment/rotation caps เดิมยังคงใช้" ยังไม่เป็นพฤติกรรมจริงของ Production — ปัจจุบันเมื่อ Journal ชน 16 MiB `Append` จะคืน `false` เฉย ๆ (1424–1429) ไม่ rotate ไม่ block
  - และ `Rotate` บังคับ `checkpoint_sequence == LastSequence()` (1520) พร้อม `ExportSnapshot` ที่ครบถ้วน → **จะ rotate ไม่ได้เลยในสภาวะ anchorless** ถ้าไม่แก้ Export guard (B-3)

### 2.5 §6 Initial Entry FRESH vs POST_RESET

ยืนยันสมมติฐานของ CTO ว่าโค้ดปัจจุบันผูก FRESH = epoch 0 และ Bootstrap = epoch 1 **ที่ 4 ชั้น**:

| ชั้น | หลักฐาน |
|---|---|
| Payload builder | `BuildInitialIntentPayload` (280) เขียน literal `0` ที่ field index 9 |
| Reducer intent | `ApplyEntryIntent` (~1160–1180): initial ต้อง `config_epoch == 0` และ `fields[offset+7] == "0"`, ต้อง `m_config_epoch == 0`, `levels/positions/deals` ว่าง |
| Reducer resolved | `ApplyInitialEntryResolved` (2205): ต้อง `m_config_epoch == 0`, `levels/positions` ว่าง, `ArraySize(m_requests) == 1` |
| Reducer bootstrap | `ApplyInitialBootstrap` (2323): ต้อง `config_epoch == 1` และ `m_config_epoch == 0` |
| Runtime classify | `Classify` (480): `HasCanonicalConfig()` → BOOTSTRAPPED; มิฉะนั้นถ้า `ConfigEpoch() != 0` → `Fail()` |
| Runtime hydrate | `HydratePublishedState` (950): ถ้า `config.config_epoch != INITIAL_CONFIG_EPOCH` → `Fail()` |

เพิ่มจุดที่ CTO ยังไม่ระบุ: `TryGetUnresolvedRequest` (~4290) บังคับ initial request `config_epoch == 0` — ถ้าไม่แก้ POST_RESET request จะทำให้ `BuildHydrationProjection` (GridBootstrapRecovery.mqh:161) คืน false → Bootstrap เป็น RECOVERY_ERROR

ผล: "Initial Intent v5 + source" อย่างเดียวไม่พอ ต้องมี branch ใหม่ใน 6 จุดข้างต้น และต้องไม่แตะเงื่อนไข FRESH เดิม

### 2.6 §7 Reset Close / Retry Safety

**ใช้ซ้ำได้ (โดยไม่เปลี่ยน semantics):**

- `TGK_GRID_POSITION_MAX_ATTEMPTS` = 3 (`GridPositionProtection.mqh:35`) — ตรงกับ PO decision "3 attempts รวมครั้งแรก"
- `TGKGridIsNonRetryablePositionRejection` (438) — ใช้เป็น non-retryable gate ได้ตรง ๆ
- รูปแบบ "persist ก่อนยิง request" มีอยู่แล้วใน TP: `StoreRecord` + `Persist` ก่อน `ModifyTakeProfit` (RunCycle ~940)
- การ revalidate แบบ fresh select: `CTGKGridPositionCTradePort::SelectOwnedPosition` (500) ตรวจ ticket + symbol + magic + identifier ทุกครั้ง
- Full close proof: WP-05C `AppendCloseEvent` → `POSITION_CLOSED` reason-free (GridOpenPositionReconciliation.mqh:163–200) + `ApplyPositionClosed` ลบ mapping/deals/request
- Partial close: `ApplyPositionMetadata` (~1755) ยอมรับ volume ลดลง, **ปฏิเสธ volume เพิ่ม** และ **ปฏิเสธ record ที่ volume+ticket ไม่เปลี่ยน** (คืน false) — orchestrator ต้อง tolerate no-op นี้ ไม่ใช่ถือเป็น error

**ยังไม่มี / ต้องเพิ่ม:**

- `STGKGridPositionOrchestrationRecord` (57) มีแค่ `close_attempts` + `close_status` (IDLE/PENDING/ERROR) ไม่มี reset_key, ไม่มี IN_FLIGHT/unresolved, ไม่มี timestamp/หลักฐานว่า request ออกไปแล้วหรือยัง
- `ITGKGridPositionOperationsPort::ClosePosition(ulong ticket, uint &result_retcode)` (459) และ production impl (597) **ทิ้ง `CTrade::ResultOrder()`/`ResultDeal()`** (ต่างจาก `GridEntryExecutionAdapter.mqh:172` ที่เก็บไว้) → ไม่มี handle ระดับ Order/Deal ของคำสั่ง Close ให้ reconcile ภายหลัง
- ไม่มี history/order probe ใน port นี้เลย

### 2.7 §7.4 Worker ordering — พบลำดับที่ทำให้ TP ค้าง (N-6)

`CTGKGridPositionTpManager::RunCycle` (810) วนทุก canonical mapping และเรียก `Fail(position_identifier, ...)` เมื่อ `m_port.SelectPosition(ticket)` หรือ `ReadSelectedPosition` ล้มเหลว (ช่วง 940–1010) — `Fail` ตั้ง `m_recovery_required = true` แบบ sticky

ถ้า Reset Orchestrator ปิด Position สำเร็จในรอบเดียวกัน **ก่อน** TP รัน:
1. Position หายจาก broker แต่ Mapping ยังอยู่ (WP-05C จะล้างในรอบถัดไป)
2. TP เห็น mapping ที่ select ไม่ได้ → `POSITION_PROTECTION_ERROR` แบบถาวร
3. Entry Gate ปิดจนกว่าจะ restart → Reset เดินต่อไม่ได้ในทางปฏิบัติ

Architecture §7.4 วาง Reset Orchestrator เป็นข้อ 4 และ TP เป็นข้อ 5 ซึ่งเข้าเงื่อนไขนี้พอดี ต้องแก้ลำดับหรือให้ TP ข้าม identifier ที่ Reset เป็นเจ้าของ (เป็นการแก้ contract ของ TP → ต้องให้ CTO ตัดสิน)

### 2.8 §8 Lifecycle Mirror / D-06-04

ข้อเท็จจริงที่ทำให้ conflict **แคบกว่าที่ Architecture เขียน**:

- Production **ไม่มี mirror writer**: `grep -rn "CTGKGridPersistence"` พบเฉพาะ `GridPersistence.mqh` (นิยาม), `GridLifecycle.mqh` (ไม่ถูก wire), และ `GridBootstrapRecovery.mqh:64` (อ่านเท่านั้น)
- ดังนั้น "best-effort mirror write" ยังไม่มีของเดิมให้ทำ — สิ่งที่ต้องตัดสินคือ "จะเขียน mirror ต่อหรือไม่" และ tolerance ของการอ่าน
- จุด conflict จริงคือ `ValidateLifecycleMirror` (270):
  - mirror absent → คืน false แต่ `Run()` ผ่อนผันเฉพาะกรณี `has_fixed_lot && fixed_lot_migration_key == "-"` (597–604)
  - mirror present → ต้องตรง `mode` (305) และ `anchor_price` (313) เป๊ะ
- ผลกับ Mode Reset: instance ที่มี legacy mirror (mode/anchor เก่า) เมื่อทำ Mode Reset สำเร็จและ restart จะ **ติด RECOVERY_ERROR ทุกครั้ง** เพราะ mirror ไม่มีใครอัปเดต และ canonical reset history ไม่ถูกนำมาอธิบาย
- การแก้ต้องเปลี่ยน predicate ของ D-06-04 ("mismatch ใด ๆ = fail closed") → ตรงกับที่ Architecture ระบุว่าต้องรอ PO approval; **แต่ Architecture ยังไม่ได้ระบุว่า Reducer ต้อง expose "has valid MODE_RESET_COMMITTED history" ให้ Bootstrap ใช้** ซึ่งเป็น dependency เชิงกลไกที่ขาดไม่ได้

### 2.9 §9 Runtime bootstrap / EA integration

- ต้องเพิ่ม status ใหม่จริง: `ENUM_TGK_GRID_BOOTSTRAP_STATUS` (GridBootstrapRecovery.mqh:19) ปัจจุบันมี 4 ค่า (BLOCKED/WAIT_INITIAL_ENTRY/READY/RECOVERY_ERROR) — Architecture ระบุ WAIT_ANCHOR_BOOTSTRAP แต่ยังขาด **PENDING_MODE_RESET** (pending ก่อน commit) ซึ่งเป็นคนละสภาวะและต้องไม่ hydrate
- จุดที่ Bootstrap จะ "ตาย" ก่อนถึง branch ใหม่: `Run()` เรียก `TryGetPersistedConfig` (547) ซึ่งคืน false สำหรับ anchorless (3954: `m_level_count <= 1` หรือ `ArraySize(m_levels) != m_level_count - 1` หรือ anchor หลุด Bounds) → `return m_status` ด้วย RECOVERY_ERROR
- JW: `HasCanonicalConfig()` (4140) = `m_level_count > 1` → anchorless epoch>0 จะถูกมองว่า "ไม่มี config" ทั้งที่ epoch>0 ซึ่งปัจจุบันถือเป็น state ขัดแย้ง
- `CTGKGridLevelRuntimeCoordinator::HydrateRuntimeState` (GridLevelRuntimeCoordinator.mqh:1427) ต้องมี anchor และ epoch>0 (ValidatePersistedConfig ~228–280) → ต้องข้ามทั้ง Hydration และ WP-05C reconciliation ในสภาวะ anchorless ตามที่ Architecture ระบุ (ถูกต้อง) แต่ต้องมีประตูปลดล็อกหลัง ANCHOR_BOOTSTRAP ที่ไม่พึ่ง Hydration เดิม
- `CTGKGridNormalEntryRuntime::RunCycle` (1032) เรียก `TryGetPersistedConfig` ก่อนทุกอย่างและ `Fail()` ถ้าไม่ผ่าน → anchorless จะกลายเป็น RECOVERY_ERROR ถาวร ไม่ใช่ WAIT_ANCHOR_BOOTSTRAP (Architecture ถูก แต่ต้องแก้จุดนี้จริง)
- Input ที่เปลี่ยนระหว่าง pending: ปัจจุบันไม่มีใครอ่าน Canonical target นอกจาก `DetectPendingInputChange` (320) ที่เป็น one-shot → ต้องมี accessor ของ pending target สำหรับ POST_RESET intent

---

## 3. Technical Blockers (มีหลักฐาน)

### B-1 — POST_RESET Initial Intent ไม่สามารถใช้ `ApplyEntryIntent` ได้

- หลักฐาน: `GridEntryMappingReducer.mqh` ~1160–1180 บังคับ `config_epoch == 0` + `m_config_epoch == 0` + `levels/positions/deals == 0`; `TryGetUnresolvedRequest` (~4290) บังคับ initial request epoch 0; `Classify` (GridInitialEntryRuntime.mqh:480) fail ถ้า epoch != 0
- ผลกระทบ: ต้องเพิ่ม payload version ใหม่ (v5) + branch ใหม่ 3 จุด (intent/resolved/unresolved projection) + classify/hydrate ใหม่
- ระดับ: **Blocker ต่อ scope "เพิ่ม source field"** แต่ไม่ใช่ blocker ต่อ feasibility (ทำได้) → ต้องแก้ถ้อยคำ Architecture §6 ให้ระบุว่าเป็น branch ใหม่ ไม่ใช่ field ต่อท้ายเท่านั้น

### B-2 — Bootstrap แยก "anchorless epoch>0" จาก "canonical เสีย" ไม่ได้

- หลักฐาน: `TryGetPersistedConfig` (3954) + `HasCanonicalConfig` (4140) + `Run` (547) + `ValidatePreConfigurationState` (246)
- ผลกระทบ: restart ระหว่าง anchorless (ซึ่งเป็นสภาวะปกติของ Mode Reset ระหว่างรอ Initial Entry) จะจบที่ RECOVERY_ERROR; ถ้าไม่มี branch ใหม่ Instance จะกู้ไม่ได้เลยหลัง commit type 11
- ระดับ: **Blocker** (ต้องมีก่อน implement type 11)

### B-3 — Snapshot export/restore ปฏิเสธ anchorless epoch>0

- หลักฐาน:
  - `ExportSnapshot` (2660): `(m_config_epoch > 0 && level_state_count != m_level_count - 1)` → anchorless (level_state_count = 0, level_count = 0) คืน false
  - `RestoreSnapshotInternal` (~3020): สาขา `config_epoch != 0` บังคับ `mode` เป็น BUY/SELL, `ComputeLevelCounts(lower, upper, anchor, ...)` สำเร็จ และ `level_state_count == level_count - 1`
  - `Rotate` (1520) ต้องมี `ExportSnapshot` ที่สำเร็จ → rotate ไม่ได้ในสภาวะนี้
- ผลกระทบ: STATE v6 ต้องแยก invariant เป็น 2 สาขา (anchored / anchorless) ทั้ง export และ restore; ถ้าไม่ทำ จะไม่มีทาง snapshot/compact ระหว่าง reset และ MR-04/MR-14 จะทดสอบไม่ได้
- ระดับ: **Blocker** (gas limit ของ durability)

### B-4 — Ambiguous Close recovery ยังพิสูจน์ไม่ได้ด้วย Port ปัจจุบัน

- หลักฐาน: `ITGKGridPositionOperationsPort::ClosePosition` (459) คืนแค่ `bool` + `retcode`; impl (597) เรียก `m_trader.PositionClose(ticket)` แล้ว **ไม่เก็บ `ResultOrder()`/`ResultDeal()`**; port ไม่มี history/order query
- สิ่งที่ MT5 ให้ได้จริงและมีอยู่ในโปรเจกต์แล้ว: `HistorySelect(from,to)` และ `HistoryDealGetInteger(DEAL_POSITION_ID / DEAL_ENTRY)` (GridEntryDealCorrelation.mqh:1147–1217) → สามารถสร้าง read-only probe ได้ แต่ **ยังไม่มี `HistorySelectByPosition`** ในโค้ด
- ข้อจำกัดที่พิสูจน์ไม่ได้: หลัง crash ที่ metadata เป็น IN_FLIGHT ไม่มีหลักฐานใดในระบบที่แยก "คำสั่งไม่เคยถึง server" ออกจาก "คำสั่งถึงและกำลังดำเนินการ/จะดำเนินการภายหลัง" ได้ 100%
- ระดับ: **Blocker ต่อข้อกำหนด "no duplicate close"** → ต้องให้ CTO ตัดสินนโยบาย (Q-1) ก่อนออกแบบ retry จริง

---

## 4. MT5 API Limitations (ตอบคำถามวิกฤตของ §7.3)

**คำตอบ: ยังพิสูจน์ไม่ได้ด้วย API/Port ที่มีอยู่ตอนนี้**

| หลักฐานที่ต้องการ | มีหรือไม่ |
|---|---|
| Order ticket ของคำสั่ง Close | ไม่มี — `ResultOrder()` ถูกทิ้ง (port impl 597–612) |
| Deal ticket ของคำสั่ง Close | ไม่มี — `ResultDeal()` ถูกทิ้ง |
| Query สถานะ Order/Deal ตาม position | ไม่มีใน port; `HistorySelect` แบบช่วงเวลามี (DealCorrelation) แต่ไม่มี `HistorySelectByPosition` |
| หลักฐาน Full Close | มี — complete/stable snapshot ไม่พบ identifier → WP-05C `POSITION_CLOSED` |
| หลักฐาน Partial Close | มี — `ApplyPositionMetadata` (volume ลด) |
| แยก "ไม่เคยส่ง" vs "ส่งแล้วแต่ยังไม่เกิดผล" | **ไม่มี** |

ข้อสรุปเชิงเทคนิค: วิธีที่ปลอดภัยคือ **ไม่ resend ขณะ IN_FLIGHT** และใช้ complete/stable snapshot เป็นตัวตัดสินว่า "ยังมี Position อยู่" → ถ้ายังมีและ volume ไม่ลด แปลว่ายังไม่สำเร็จ (หรือถูก reject) จึงค่อยพิจารณา attempt ถัดไปในรอบใหม่ **แต่** ยังเหลือหน้าต่าง "คำสั่ง timeout ที่ server execute ภายหลัง" ซึ่งต้อง fail closed หรือรอ History ยืนยัน

ข้อควรระวังที่ต้องแจ้ง CTO: บัญชีเป็น Hedging และ `PositionClose(ticket)` ปิด volume ณ เวลาที่ request → คำสั่งซ้ำหลังปิดเต็มจะมีผลเป็น `TRADE_RETCODE_POSITION_CLOSED` (อยู่ใน non-retryable list แล้ว) ความเสียหายจึงถูกจำกัด แต่ไม่ควรใช้ข้อนี้เป็นเหตุผลให้ retry แบบไม่ตรวจ

---

## 5. Persistence / Migration Risks

1. **Metadata CSV 7 fields แบบ hard-coded** (`GridPositionProtection.mqh:161`: `StringSplit(...) != 7` → Load false → `m_failed`) ไม่มี version header
   - การเพิ่ม `reset_key`, `IN_FLIGHT`, attempt timestamp จะทำให้ไฟล์เดิมอ่านไม่ได้ → TP Manager ปฏิเสธทั้ง instance (fail closed) จนกว่าจะมีตัวอ่าน legacy
   - ต้องมี versioned record (เช่น field count 7/10 หรือ prefix `v2`) และ preserve TP counters เดิม
2. **Metadata ถูกเขียนทับทั้งไฟล์ทุกครั้ง** (`Save` ~250) จาก in-memory array ของ owner เดียว → ถ้ามีสอง owner จะ data loss ทันที (ยืนยันความจำเป็นของ one-owner ตาม §7.1)
3. **`PruneExcept` (378) ทิ้ง record ที่ไม่มี mapping** และเรียกทุก TP cycle (~886) → retry state ของ identifier ที่ mapping ถูกล้างแล้วจะหาย silently; ถ้า Reset ต้องการเก็บ terminal state (attempts exhausted) ไว้ audit จะขัดกับพฤติกรรมนี้
4. **STATE v6 + has_anchor**: ทุกจุดที่อ่าน STATE ต้องแยกสาขา; `RestoreSnapshotInternal` ยาว ~600 บรรทัดและตรวจ field_count แบบเป๊ะ → ความเสี่ยง regression สูง
5. **Schema สองแกน**: record payload schema (`TGK_GRID_ENTRY_MAPPING_SCHEMA_VERSION` = 4, GridEntryMappingStorage.mqh:8) และ envelope schema (`TGK_GRID_MAPPING_SNAPSHOT_SCHEMA_VERSION` = 2, SnapshotStorage:8) — การเขียน record 10–12 ต้องผ่าน **ทั้ง** `TGKGridMappingMaxRecordTypeForSchema` และ `TGKGridMappingRecordTypeAllowedInSnapshotSchema`; ถ้าแก้ข้างเดียว record จะถูก reject ตอน replay
6. **Legacy `CTGKGridEntryMappingStorage`** (ไฟล์เก่า) ยังถูก compile โดย `test_grid_entry_mapping_storage.mq5` และ `test_grid_entry_deal_correlation.mq5` แม้ไม่ใช่ production path → ถ้าแก้ enum/schema ต้องแก้ทั้งสองคลาสให้สอดคล้อง ไม่งั้น test เหล่านี้ compile/behavior เพี้ยน
7. **Journal 16 MiB แบบไม่มี rotation ใน production** (ดู §2.4) — record 10–12 เพิ่มปริมาณ; ต้องตัดสินเจ้าของ `Rotate` ก่อน ไม่ใช่หลัง

---

## 6. Production Wiring / Initialization Risks

1. **ไม่มี Reset component และไม่มี periodic input-difference detection** → Architecture §3 ต้องสร้าง trigger ใหม่ (OnInit one-shot ไม่พอ เพราะ Input เปลี่ยนระหว่างรันได้ และ CTO §3.5 ต้องใช้ target ที่ persist)
2. **Bootstrap ต้องรู้จัก pending reset ก่อน hydrate**: ลำดับปัจจุบันคือ validate → replay → `TryGetPersistedConfig` → `TryGetFixedLot` → mirror → hydration → reconciliation ทั้งหมดอยู่ใน `Run()` เดียว (421–680) การแทรก branch ใหม่ต้องทำ **ก่อน** `TryGetPersistedConfig` ไม่ใช่หลัง
3. **หลัง Mode Reset commit แล้ว restart**: `TryGetPersistedConfig` ล้ม → RECOVERY_ERROR (B-2); การผ่อนผัน mirror ต้องอาศัยข้อมูลจาก Reducer ที่ยังไม่มี accessor (N: ต้องเพิ่ม "last committed mode reset")
4. **TP / Reset ordering** (N-6) ทำให้ Entry Gate ค้างถาวรถ้าลำดับผิด
5. **`g_runtime_ready`**: EA ตั้งเป็น false เมื่อ status ไม่ใช่ READY/WAIT_INITIAL_ENTRY (บรรทัด 155) → status ใหม่ทุกตัวต้องถูกเพิ่มในเงื่อนไขนี้ ไม่งั้น worker ไม่รันเลย
6. **`g_initial_entry_active` gate**: เมื่อ active จะ `return` ก่อนถึง TP (บรรทัด ~360) → สภาวะ anchorless ที่ใช้ Initial Entry runtime ต้องคงพฤติกรรมนี้ไว้ (คือ TP ไม่รัน) ซึ่งสอดคล้องกับ Architecture แต่ต้องเขียนให้ชัดว่าห้าม TP รันตอน anchorless
7. **Entry port bootstrap**: `g_entry_port.Initialize(..., g_storage.SnapshotPayload(), g_storage.CheckpointSequence())` (บรรทัด ~215) ใช้ snapshot payload ที่ bootstrap อ่านไว้ — หลัง rotate/commit ต้องรีเฟรชค่านี้ ไม่งั้น stale (ปัจจุบันไม่มี rotate จึงยังไม่พัง)

---

## 7. Reusable Existing Components (ไม่ต้องเปลี่ยน semantics)

| Component | ใช้ทำอะไรใน Mode Reset |
|---|---|
| `TGKGridComputeLevelCounts` / `TGKGridBuildLevelPrices` / `TGKGridInitialLevelState` | สร้าง Geometry หลัง ANCHOR_BOOTSTRAP (ใช้อยู่แล้วใน `ApplyInitialBootstrap`) |
| `TGKGridNormalizeFixedLot` | คง FixedLot canonical (ห้ามอ่าน Input) |
| `TGKGridIsNonRetryablePositionRejection` | gate ล้มเลิก attempt |
| `CTGKGridPositionCTradePort` (Select/Read/Close) | ownership revalidation + close |
| `CTGKGridOpenPositionAcquirer` (two-scan stable snapshot) | fresh complete/stable snapshot ก่อนทุก attempt |
| `CTGKGridOpenPositionReconciliation` + `ApplyPositionClosed` | flat proof + mapping clear แบบ durable |
| `CTGKGridDealHistoryMT5Port` (`HistorySelect`, `DEAL_POSITION_ID`, `DEAL_ENTRY`) | ต้นทางของหลักฐาน close history ที่ยังไม่มี (base ให้ extend) |
| `ApplyInitialBootstrap` validation logic (VWAP/ bounds / tick / counts) | ตรรกะ type 12 |
| `ApplyCommittedRecord` + `Storage.Append` + flush | durable-before-publish pattern |
| `CTGKGridEntryMappingSnapshotStorage` manifest/generation | durability ของ snapshot (แต่ต้องแก้ export/restore guard) |

---

## 8. Test Impact

**มีอยู่แล้วและครอบพฤติกรรมที่เกี่ยวข้อง**

- `test_grid_bootstrap_recovery.mq5` — mirror absent tolerance, `Rotate`/compaction
- `test_grid_entry_mapping_reducer.mq5` — record 1–9, STATE roundtrip, snapshot guard
- `test_grid_entry_mapping_snapshot.mq5` — envelope schema 1/2, record-type gate, rotation ที่ cap, failure points
- `test_grid_initial_entry.mq5` — v4 intent, epoch 0→1 bootstrap
- `test_grid_normal_entry_runtime.mq5`, `test_grid_open_position_reconciliation.mq5`, `test_grid_level_runtime_coordinator.mq5`
- `test_grid_position_management.mq5` — 8 TP tests (**PO ยังไม่รัน**; และจะต้องแก้ signature ถ้าแชร์ metadata owner)

**ต้องแก้เมื่อ implement (ยังไม่แตะตอนนี้)**

- ทุก test ที่ assert STATE v5 header count / roundtrip → ต้องเพิ่ม v6 case
- test ที่ assert record-type ต่อ envelope schema (2 = สูงสุด 9)
- test ที่ assert metadata CSV 7 fields
- test ที่เรียก `CTGKGridPositionTpManager::Initialize(reducer, port, store, ...)` (ถ้าเปลี่ยนเป็น owner reference)
- test ที่ assert bootstrap status enum (เพิ่มค่า)

**ยังขาด**

- MR-01…MR-25 ทั้งชุด
- STATE v6 roundtrip **ผ่าน `Rotate`** (เพราะ rotation ไม่ถูกเรียกใน production, MR-04 ต้องเรียกเอง)
- envelope schema 2 + record 10–12 → ต้อง reject (พิสูจน์ backward compat)
- legacy 7-field metadata → upgrade path ไม่ reset TP attempts
- anchorless epoch>0: export/restore/rotate ต้องไม่ยอมรับ geometry ค้าง
- journal เต็ม (16 MiB) ระหว่าง reset — พฤติกรรมที่ต้องการยังไม่ถูกกำหนด (Q-3)

---

## 9. Suggested Implementation Sequence (dependency-aware, ยังไม่ได้รับอนุมัติ)

1. **Reducer foundation**: STATE v6 header + `has_anchor` + pending reset projection + split export/restore invariant (B-3) — พร้อม tests ของ STATE เองก่อน (ยังไม่เพิ่ม record type)
2. **Schema plumbing**: record payload schema 5 + envelope schema 3 + max-type maps + `IsValidRecordType` (ทั้ง 2 storage) — tests ยืนยัน schema 2/4 ยังอ่านได้และ reject type ใหม่
3. **Record 11** (`MODE_RESET_COMMITTED`, anchorless) + reducer tests (MR-13, MR-14) — ไม่มี UI/EA ยัง
4. **Record 10** + pending projection roundtrip + atomic reject tests (MR-01…MR-04)
5. **Accessors**: anchorless config projection + last-committed reset + pending target (สำหรับ bootstrap/initial entry)
6. **Bootstrap**: `WAIT_ANCHOR_BOOTSTRAP` + `PENDING_MODE_RESET` + mirror exemption ที่ผูกกับ canonical reset (ต้องมี PO approval ก่อน)
7. **Initial Entry v5 / POST_RESET**: intent → resolved → classify → hydrate (B-1) + `ANCHOR_BOOTSTRAP` type 12 (MR-15…MR-19, MR-25)
8. **Metadata owner refactor** (one owner, versioned legacy-compatible store) + TP regression (MR-22, MR-23)
9. **Close orchestration**: reservation before call, one attempt/cycle, snapshot revalidation, flat proof (MR-06…MR-12) — หลังได้ข้อสรุป Q-1
10. **EA wiring**: trigger + gate + ordering + diagnostics (MR-05, MR-19, MR-20)
11. **Compile gate** ทุกโปรแกรมที่ include ไฟล์ที่แก้ + full Grid regression โดย PO

---

## 10. Questions Requiring CTO Decision (ไม่ตัดสินเอง)

- **Q-1 (B-4 / §7.3)**: นโยบาย ambiguous close — (a) เพิ่ม read-only resolution (เก็บ `ResultOrder/ResultDeal` + `HistorySelectByPosition` + order lookup) แล้วให้ retry ได้เมื่อพิสูจน์, หรือ (b) กำหนด IN_FLIGHT → ต้อง explicit operator recovery เสมอ (ปลอดภัยสุด แต่ Mode Reset จะค้างจนมีคนสั่ง)
- **Q-2 (N-5)**: `PruneExcept` ต้องเก็บ terminal close record (attempts exhausted) ไว้นอก prune scope หรือไม่ และถ้าเก็บ จะล้างเมื่อใด
- **Q-3 (§5)**: เจ้าของ `Rotate` ใน production คือใคร (Bootstrap/Reset/periodic) และพฤติกรรมที่ต้องการเมื่อ Journal ชน 16 MiB ระหว่าง pending reset
- **Q-4 (§8)**: predicate ที่แน่นอนของ mirror exemption (ต้องมี `MODE_RESET_COMMITTED` ที่ valid กี่ตัวล่าสุด / ต้องตรง target ใด) และจะให้ Production ยังเขียน mirror ต่อหรือไม่
- **Q-5**: Accessor ของ anchorless canonical — เพิ่มเมธอดใหม่ (`TryGetAnchorlessConfig`) หรือเปลี่ยน `TryGetPersistedConfig` ให้คืน anchor=0/level_count=0 (กระทบ 7 call sites: bootstrap, normal entry, TP, initial entry)
- **Q-6**: Mode Reset pending + Input เปลี่ยนเป็น Mode เดิม/ต่าง → กติกา reject/ignore (Architecture §3.5 ระบุหลักการแล้ว แต่ยังไม่ระบุกรณี reset key ชนกัน)
- **Q-7 (N-6 / §7.4)**: TP Manager ต้อง "ข้าม identifier ที่ Reset เป็นเจ้าของ" หรือเพียงสลับลำดับ (TP ก่อน close ในรอบเดียวกัน) — ทางแรกแก้ contract ของ TP
- **Q-8 (§4.3)**: `ANCHOR_BOOTSTRAP` ต้องบังคับว่า Position ที่ bootstrap ต้องเป็น ANCHOR mapping เดียวเท่านั้นหรือไม่ (ปัจจุบัน `ApplyInitialBootstrap` บังคับ `OwnedCount() == 1` ที่ runtime และ `FindPositionByTarget("ANCHOR",-1) < 0` ที่ reducer) — ยืนยันให้ตรงกันสำหรับ POST_RESET

---

## 11. ข้อจำกัดของ Review นี้

- ไม่ได้ compile หรือรัน test ใด ๆ (ข้อจำกัดตาม handoff) — ข้อสรุปทั้งหมดมาจากการอ่าน Source จริงและ `grep`
- ไม่ได้ตรวจ MT5 build/runtime behavior ของ `PositionClose` ในสนามจริง; ข้อสรุปเรื่อง ambiguous close มาจาก API surface ของ Port และ CTrade ที่มีในโค้ด
- ไม่ได้แก้ Source, Schema, Test, เอกสารเดิม, Trello; ไม่มี commit/push
