# WP-06A — Implementation Report (Freebuff)

สถานะ: **IMPLEMENTED + Product Owner MT5 tests PASS + CTO Formal Code Review APPROVED**
วันที่: 2026-11-30
Implementer: **Freebuff**
อ้างอิง: `SPEC.md`, `TEST_PLAN.md`, `IMPLEMENTATION_TASK.md` (ฉบับ PO อนุมัติ D-06-04 schema amendment)

---

## 1. สรุปสิ่งที่ทำ

สร้าง Production EA shell สำหรับ WP-06A และดำเนินการ D-06-04 Canonical Schema Amendment ใน canonical store เดิม (ไม่สร้าง store ที่สอง) ครอบคลุม:

- Outer Journal schema writer 1 → 2 พร้อม reader ที่รับได้ทั้ง v1 และ v2
- Record type ใหม่ `TGK_GRID_MAPPING_RECORD_FIXED_LOT_MIGRATION = 6` (ไม่ renumber 1–5)
- Fixed Lot + presence + migration key ใน Reducer projection
- STATE Snapshot payload v2 (18 header fields เดิม + 3 ฟิลด์ใหม่) และอ่าน STATE v1 เดิมได้
- Migration record แบบ append + flush ก่อน in-memory publication, idempotent replay, conflict fail closed
- Bootstrap adapter ที่เรียงลำดับ Inputs → canonical recovery → snapshot → migration → Lifecycle mirror → Hydration → WP-05C gate
- Test suite A-01..A-27 (no Trade Request; A-27 added by CTO remediation for CR-01)

---

## 2. ไฟล์ที่เปลี่ยนแปลง

| ไฟล์ | สถานะ | ขอบเขต |
|---|---|---|
| `Include/BotTrade/Grid/GridEntryMappingStorage.mqh` | modified | writer schema 2, reader v1/v2, record type 6 |
| `Include/BotTrade/Grid/GridEntryMappingSnapshotStorage.mqh` | modified | journal parse/build/r​ecord-type range รองรับ v1/v2 + type 6 |
| `Include/BotTrade/Grid/GridEntryMappingReducer.mqh` | modified | Fixed Lot projection, migration replay, STATE v2, legacy v1 read |
| `Include/BotTrade/Grid/GridBootstrapRecovery.mqh` | **new** | WP-06A bootstrap/recovery adapter (no-trade) |
| `Experts/TGK/TGK_GridV1.mq5` | **new** | Production EA entry point |
| `Experts/TGK/Tests/Grids/test_grid_bootstrap_recovery.mq5` | **new** | A-01..A-27 no-trade tests |
| `Experts/TGK/Tests/Grids/test_grid_entry_mapping_snapshot.mq5` | modified | ปรับ A3-08 ให้ตรง STATE payload v2 (remediation หลัง PO test, ดู §10) |
| `Docs/EAs/Grid/WorkPackages/WP-06/WP-06A/IMPLEMENTATION_REPORT.md` | **new** | รายงานนี้ |

ไม่ได้แก้ `CODE_REVIEW.md` และไม่ได้แก้ core component อื่นใด (`GridLifecycle`, `GridPersistence`, `GridLevelRuntimeCoordinator`, `GridOpenPositionReconciliation`, `GridOpenPositionSnapshot`, `GridIdentity`) — ใช้งานแบบ read-only ตามสัญญา

---

## 3. Design → Code mapping

### 3.1 Journal schema (D-06-04)

- `TGK_GRID_ENTRY_MAPPING_SCHEMA_VERSION` = 2, เพิ่ม `TGK_GRID_ENTRY_MAPPING_LEGACY_SCHEMA_VERSION` = 1
- `ParseRecord()` / `ParseJournalRecord()` รับ schema 1 และ 2; schema 1 จำกัด record type 1–5, schema 2 รับ 1–6
- `Append()` / `BuildJournalRecord()` เขียน schema 2
- `IsValidRecordType()` ขยายถึง type 6
- Schema/record version ที่ไม่รู้จัก → parse fail → replay fail → gate closed

### 3.2 Reducer projection

เพิ่มใน `STGKGridPersistedConfigProjection`: `has_fixed_lot`, `fixed_lot`, `fixed_lot_migration_key` และ public accessor `TryGetFixedLot()` (absence = explicit state ไม่ใช่ default lot)

Migration record payload (v1 เสมอ):

```
v1|FIXED_LOT_MIGRATION|<instance_id>|<symbol>|<magic>|<source_config_epoch>|<migration_key>|<fixed_lot>
```

- `migration_key` = `FLM1_<instance_id>_<magic>_<source_config_epoch>` (`TGKGridFixedLotMigrationKey()`), deterministic จาก canonical identity + source epoch + migration schema version; symbol/magic ถูก validate ซ้ำจาก payload
- validate: identity ตรง, epoch ตรงกับ committed epoch (>0), lot finite/positive, ตรง Symbol volume min/max/step และ precision, key ตรง, ไม่มี owned Position และไม่มี unresolved Request ใน canonical
- `ApplyFixedLotMigration()`: identical replay = no-op (คืน true เพื่อให้ sequence เดินหน้า), conflicting = false → RECOVERY_ERROR
- Migration ไม่แตะ Config Epoch และ `ApplyResetCommitted()` ไม่ล้าง Fixed Lot ที่ commit แล้ว

### 3.3 Snapshot

- `ExportSnapshot()` เขียน `v2|STATE|...` โดย 18 header fields เดิมคงลำดับเดิม แล้วต่อด้วย index 18 `has_fixed_lot`, 19 `fixed_lot` (Symbol volume precision), 20 `fixed_lot_migration_key` (`-` เมื่อไม่มี/มาจาก Initial Bootstrap)
- `RestoreSnapshotInternal()` รับ v1 (18 header + records, Fixed Lot = absent) และ v2 (21 header + records); field count ต้องตรงเป๊ะ, presence flag ต้องสอดคล้องกับค่า/key, migration key ต้องเป็น key ของ identity+epoch นี้
- `has_fixed_lot = 0` ต้องมี lot = `0` และ key = `-`; `config_epoch == 0` ห้ามมี lot
- Rotation/compaction เก็บ payload ตามที่ export มา จึงรักษา lot/presence/key ไว้ (ไม่ recompute)

### 3.4 Bootstrap sequence (`CTGKGridBootstrapRecovery::Run`)

1. Validate Inputs + Symbol tick size/point/digits + lot volume constraints (stage `INPUT`)
2. `reducer.Initialize`, storage recover ผ่าน `Initialize()` ของ adapter (stage `IDENTITY` ถ้าล้มเหลว)
3. Acquire Complete/Stable snapshot ด้วย base sequence 0 ก่อนการตัดสินใจ durable ใด ๆ (stage `SNAPSHOT_ACQUISITION`)
4. ไม่มี committed state:
   - recovery status ไม่ปกติ → RECOVERY_ERROR (state เสียไม่ถือว่า fresh)
   - มี owned Position → RECOVERY_ERROR
   - ไม่งั้น → `WAIT_INITIAL_ENTRY` โดยไม่เขียน state ใด ๆ
5. Recover canonical (Replay → RestoreSnapshot → Replay records) + `TryGetPersistedConfig` (stage `CANONICAL_RECOVERY`)
6. ไม่มี Fixed Lot → ต้องได้ Complete/Stable snapshot ที่ owned = 0 และไม่มี unresolved Request; append+flush migration record แล้วจึง `ApplyCommittedRecord` (stage `FIXED_LOT_MIGRATION`)
7. Lifecycle mirror validation: instance/symbol/magic, lot, mode, step, anchor (เมื่อ canonical anchor > 0), level_count (เมื่อ mirror ACTIVE) (stage `LIFECYCLE_MIRROR`)
8. Hydration จาก canonical projection เท่านั้น (stage `HYDRATION`)
9. WP-05C reconciliation + gate release (stage `RECONCILIATION`); gate ต้องถูกปลดจริง (`IsReconciliationPending() == false`) จึงคืน `READY`

Inputs ที่ต่างจาก canonical (mode/step/bounds/lot) ไม่ถูก apply และไม่เปลี่ยน Config Epoch — รายงานผ่าน `HasPendingInputChange()` สำหรับ WP-06C/D

### 3.5 Production EA

`Experts/TGK/TGK_GridV1.mq5`: chart symbol เท่านั้น, inputs Mode/Upper/Lower/Step/Fixed Lot, diagnostics `WAIT_INITIAL_ENTRY` / `READY` / `RECOVERY_ERROR` / `BLOCKED` + stage, `OnTick` ไม่มี entry path, `OnDeinit` ล้างเฉพาะ chart comment ไม่ปิด position และไม่ลบ durable state

---

## 4. Test coverage (A-01..A-27)

ไฟล์: `Experts/TGK/Tests/Grids/test_grid_bootstrap_recovery.mq5` (fake account source + real canonical file store + real Lifecycle GlobalVariable mirror)

| ID | กรณีที่ทดสอบ |
|---|---|
| A-01 | fresh instance → WAIT_INITIAL_ENTRY, ไม่เขียน state/migration |
| A-02 | step = 0 และ bounds กลับด้าน → BLOCKED (stage INPUT), ไม่มี durable state |
| A-03 | lot ต่ำกว่า min, lot ไม่ตรง step, lot ถูกต้อง → BLOCKED/BLOCKED/WAIT_INITIAL_ENTRY |
| A-04 | Initialize ด้วย instance ว่างล้มเหลว และ Run คืน BLOCKED/IDENTITY |
| A-05 | ไม่มี canonical state + ไม่มี Position → fresh, ไม่มี fabricated config |
| A-06 | ไม่มี Snapshot แต่มี owned Position → RECOVERY_ERROR (SNAPSHOT_ACQUISITION) |
| A-07 | snapshot checksum/ไฟล์เสีย → RECOVERY_ERROR (CANONICAL_RECOVERY) |
| A-08 | snapshot ของ Magic อื่น → RECOVERY_ERROR (CANONICAL_RECOVERY) |
| A-09 | restored + snapshot ว่าง stable + projection ตรง → READY, gate ปลด |
| A-10 | snapshot ไม่ stable → RECOVERY_ERROR, ไม่มี durable migration |
| A-11 | orphan owned Position (หลัง migrate) → RECOVERY_ERROR (RECONCILIATION) |
| A-12 | foreign symbol/magic + owned mapped Position → READY, foreign ไม่ถูกแตะ, mapping ยังมี 1 รายการ |
| A-13 | Run ซ้ำ → READY, sequence/record count ไม่เปลี่ยน |
| A-14 | มี Position ขณะ re-init → READY, durable sequence คงเดิม, position ยังอยู่ |
| A-15 | failure ระบุ stage/status ชัดเจน |
| A-16 | legacy state + Input lot → append 1 record, canonical lot = Input, key deterministic, READY |
| A-17 | legacy + owned Position → migration blocked, ไม่ infer lot |
| A-18 | legacy + unresolved Request → migration blocked, ไม่ infer lot |
| A-19 | mirror lot ≠ canonical → RECOVERY_ERROR (LIFECYCLE_MIRROR), canonical lot ไม่ถูกซ่อม |
| A-20 | migration append ล้มเหลว (test seam) → ไม่ publish lot, sequence 0, gate ปิด |
| A-21 | restart หลัง migration → lot เดิม, ไม่ migrate ซ้ำ, sequence คงเดิม |
| A-22 | Input เปลี่ยน (step 10) → READY แต่ epoch = 1 และ canonical step = 5, pending flag = true, ไม่มี record ใหม่ |
| A-23 | journal envelope v1 + STATE v1 → replay ได้, lot absent, migration ถูกประเมินและทำงาน |
| A-24 | replay schema-v2 migration record → projection เดิม/key เดิม |
| A-25 | duplicate migration (identical) = no-op; conflicting lot → RECOVERY_ERROR |
| A-26 | rotate/compact แล้ว restart → lot/presence/key คงอยู่; duplicate ยัง idempotent; conflicting ยัง fail closed |
| A-27 | migrate ที่ epoch 1 → RESET_COMMITTED epoch 2 → compact/restart → restore ผ่าน; key epoch 1 และ Lot คงเดิม; duplicate epoch 1 idempotent; conflicting epoch 1 fail closed |

ทุกกรณีไม่มี Trade Request (ไม่มี include/การเรียก trade API ในทั้ง EA และ test)

---

## 5. Compile evidence

คำสั่ง (ตาม AGENTS.md, Wine MetaEditor, `/inc:` ชี้ repository root):

```
export WINEPREFIX="$HOME/wine-python-mt5"
PFX='Z:\Users\tachagon\Documents\13_Trade\1_Bot\BotTradeFramework'
/usr/local/bin/wine "C:\Program Files\MetaTrader 5\MetaEditor64.exe" \
  /compile:"$PFX\<program>" /inc:"$PFX" /log:"$PFX\compile.log"
```

คอมไพล์ทุกโปรแกรมที่ include `BotTrade/Grid` (25 โปรแกรม) ผลลัพธ์:

```
Experts/TGK/TGK_GridV1.mq5                                  Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_bootstrap_recovery.mq5    Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_entry_execution.mq5       Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_entry_execution_pipeline.mq5  Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_entry_execution_policy.mq5    Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_entry_execution_resolver.mq5  Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_entry_mapping_reducer.mq5 Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_entry_mapping_snapshot.mq5 Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_entry_mapping_storage.mq5 Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_identity.mq5              Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_identity_multichart.mq5   Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_level_engine.mq5          Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_level_runtime_coordinator.mq5 Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_lifecycle.mq5             Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_open_position_reconciliation.mq5 Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_open_position_snapshot.mq5 Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_order_execution.mq5       Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_order_execution_demo.mq5  Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_persistence.mq5           Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_position_reconciler.mq5   Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_restart_persistence.mq5   Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_runtime_orchestrator.mq5  Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_runtime_restoration.mq5   Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_state_machine.mq5         Result: 0 errors, 0 warnings
Experts/TGK/Tests/Grids/test_grid_types.mq5                 Result: 0 errors, 0 warnings
Experts/TGK/test_grid_identity.mq5                          Result: 0 errors, 0 warnings
```

`git diff --check` : ไม่มีข้อผิดพลาด

---

## 6. Test evidence (Implementer vs Product Owner)

- Implementer did not run MT5/Strategy Tester suites; Product Owner owns runtime verification.
- Product Owner initially reported one failure in test_grid_entry_mapping_snapshot.mq5 (A3-08); the fixture was corrected for the STATE v2 header without removing assertions.
- CTO then identified and implemented CR-01, adding A-27 for migration at Config Epoch 1 followed by RESET_COMMITTED at Epoch 2, Snapshot compaction/restart, and duplicate/conflict replay.
- **Product Owner's latest report (2026-11-30): all tests passed**, including the WP-06A bootstrap suite, A-27, affected persistence tests and the full no-trade Grid Regression suite. This is PO-reported runtime evidence.

---

## 7. Limitations / implementation notes (CTO disposition: accepted, non-blocking)

1. **WP-05C re-acquire**: `CTGKGridOpenPositionReconciliation.Run()` เป็น read-only component และทำ Acquire ของตัวเองตามสัญญาเดิม WP-06A จึง acquire หนึ่งครั้งเพื่อพิสูจน์ความปลอดภัยของ migration (owned = 0) แล้วให้ WP-05C acquire ใหม่ ณ เวลา reconciliation ถือเป็น fail-closed เพราะ WP-05C จะตรวจ conflict/orphan ซ้ำ
2. **Lifecycle mirror หาย = fail closed**: ถ้ามี canonical state แต่ไม่พบ Lifecycle snapshot จะถือเป็น mismatch → RECOVERY_ERROR (ไม่มี silent repair) tested โดย A-19 path
3. **Input Fixed Lot/Mode/Step/Bounds ที่ต่างจาก canonical ไม่ถือเป็น error**: รายงานเป็น pending config change (`HasPendingInputChange()`) ตาม A-22 แต่ไม่ apply และไม่เปลี่ยน epoch; เฉพาะ Lifecycle mirror ที่ต่างจาก canonical จึงเป็น RECOVERY_ERROR ตาม A-19
4. **migration key**: ใช้ instance identity + magic + epoch (symbol ถูก validate แยกใน payload) ตามคำว่า "canonical identity + source Config Epoch + migration schema version"
5. **A-14**: "ไม่มี close request" เป็นคุณสมบัติเชิงโครงสร้าง (ทั้ง EA และ test ไม่มี trade API ใด ๆ; `OnDeinit` ล้างเฉพาะ comment) ส่วน "persisted state ยังอยู่" ถูกทดสอบตรง ๆ
6. Test seam ใหม่ `SetMigrationAppendFailureForTest()` ใช้เฉพาะ A-20; production ไม่เปิดใช้
7. Fixed Lot ที่ normalize ได้ต้องตรง Symbol volume precision ทุกครั้ง (ไม่ round ให้เงียบ ๆ) — ถ้า Input ไม่ตรง step จะถูก reject ที่ stage INPUT

---

## 8. Git state

At final CTO review, the WP-06A implementation files were staged. CTO review/report updates are maintained as working-tree changes on top of that staged state. No commit/push was performed; no destructive Git command was used. Existing staged content was preserved.

---

## 9. ขั้นต่อไป

1. WP-06A has passed Product Owner MT5 verification and CTO Formal Code Review (APPROVED).
2. Trello card #19 has been moved to Done.
3. WP-06B remains unauthorized; wait for separate explicit Product Owner approval before implementation.
3. Do not begin WP-06B until the Product Owner explicitly authorizes its implementation.

---

## 10. Remediation หลัง Product Owner test (2026-11-30)

### อาการ

`test_grid_entry_mapping_snapshot.mq5` FAIL 3 assertions ใน A3-08:

```
FAIL: A3-08 set READY while Mapping remains serialized | expected=1, actual=0
FAIL: A3-08 READY with Mapping Reducer rejects invalid Anchor Snapshot | actual=true
FAIL: A3-08 READY with Mapping Reducer fails closed | expected=2, actual=0
```

### Root cause

ไม่ใช่ regression ของ Reducer — invariant ยังอยู่ที่ `GridEntryMappingReducer.mqh` (`(anchor_state == ACTIVE) != has_anchor_mapping → return false`)

Test fixture แก้ raw STATE payload ด้วย pattern ของ header v1:

```
"|200|1|R" → "|200|0|R"
```

D-06-04 เปลี่ยน STATE เป็น v2: หลัง `anchor_state` มี `has_fixed_lot|fixed_lot|fixed_lot_migration_key` ดังนั้น payload จริงคือ `...|200|1|0|0|-|R...` → `StringReplace()` คืน 0, payload ไม่ถูกแก้ (ยังเป็น ACTIVE ที่ valid) ดังนั้น `RestoreSnapshot()` จึงสำเร็จและ assertion ที่เหลือล้มตาม

### การแก้ไข

`Experts/TGK/Tests/Grids/test_grid_entry_mapping_snapshot.mq5` — ปรับ pattern ให้ตรง v2 และคง invariant/assertion เดิมทั้งหมด:

```
"|200|1|0|0|-|R" → "|200|0|0|0|-|R"
```

ไม่มี perubahan ฝั่ง production code; ไม่ได้ลด/ข้าม assertion ใด ๆ

### Compile evidence (รอบ remediation)

```
Experts/TGK/Tests/Grids/test_grid_entry_mapping_snapshot.mq5
Result: 0 errors, 0 warnings, 8130 ms elapsed, cpu='X64 Regular'
```

`git diff --check` : ผ่าน

### ยังไม่ยืนยัน

- ยังไม่ได้รัน MT5 test หลังแก้ — ต้องรอ PO re-run; ห้ามถือว่า A3-08 ผ่านจนกว่า PO จะรายงาน


## 11. CTO remediation — CR-01 (2026-11-30)

สถานะ: **Source change implemented; compile PASS; Product Owner MT5 tests PASS; CTO review APPROVED**

### Root cause fixed

- Snapshot validation previously recomputed `fixed_lot_migration_key` from the current Config Epoch. It now parses the source epoch embedded in the deterministic key, validates the exact canonical identity/key shape, and requires `0 < source_epoch <= current_config_epoch`.
- Migration replay now permits an older source epoch only when the exact same migration key and Fixed Lot are already projected. A first-time migration still requires `source_epoch == current_config_epoch`; conflicting duplicates remain fail closed.
- The Fixed Lot projection/key is not regenerated or modified by `RESET_COMMITTED`.

### Regression coverage added

`A-27` in `test_grid_bootstrap_recovery.mq5` exercises: legacy Epoch 1 → Fixed Lot migration → committed reset Epoch 2 → Snapshot export/rotation → restart/restore → identical Epoch-1 duplicate → conflicting Epoch-1 duplicate. It asserts current epoch 2, unchanged Fixed Lot/key, successful restore, idempotency and fail-closed conflict handling.

### Verification status

- `git diff --check` and `git diff --cached --check`: PASS after remediation.
- MetaEditor compile was run after remediation for every directly/transitively identified consumer of the changed Reducer/Bootstrap path; all 7 reported `0 errors, 0 warnings`:
  - `Experts/TGK/TGK_GridV1.mq5`
  - `Experts/TGK/Tests/Grids/test_grid_bootstrap_recovery.mq5`
  - `Experts/TGK/Tests/Grids/test_grid_entry_mapping_reducer.mq5`
  - `Experts/TGK/Tests/Grids/test_grid_entry_mapping_snapshot.mq5`
  - `Experts/TGK/Tests/Grids/test_grid_open_position_reconciliation.mq5`
  - `Experts/TGK/Tests/Grids/test_grid_runtime_restoration.mq5`
  - `Experts/TGK/Tests/Grids/test_grid_entry_mapping_storage.mq5`
- Product Owner reported on 2026-11-30 that A-27, the WP-06A suite, affected persistence tests and the full no-trade Grid Regression suite all PASS in MetaEditor/MT5. This is user-reported runtime evidence; the CTO did not run MetaEditor/MT5.
