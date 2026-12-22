# WP-06D — Mode Reset Lifecycle Mirror Feasibility Follow-up

สถานะ: **Feasibility Review only** — ไม่มี implementation, ไม่มีการแก้ Source/Schema/Test, ไม่มี stage/commit/push
ผู้ตรวจ: Freebuff | วันที่: 2026-12-04 | ขอบเขต: `MODE_RESET_FEASIBILITY_FOLLOWUP_REQUEST.md` ข้อ 1–7
อ้างอิงสัญญา: `MODE_RESET_CTO_ARCHITECTURE.md` §8, §9, §10 (MR-37…MR-40), §11, §12; `SPEC.md` §Lifecycle Mirror หลัง Mode Reset; `TEST_PLAN.md` D-19…D-24

> เอกสารนี้เป็นรายงานใหม่เท่านั้น ไม่ได้แก้ `MODE_RESET_CTO_ARCHITECTURE.md`, `MODE_RESET_DESIGN_PROPOSAL.md`, `MODE_RESET_FEASIBILITY_REVIEW.md`, `SPEC.md`, `TEST_PLAN.md` หรือ Source ใด ๆ

---

## 1. สรุปผล (Verdict)

**Feasible with Blockers** — เจตนารมณ์ของสัญญา (Mirror ตาม Canonical หลัง commit, ซ่อมได้เอง, ปิด gate จนกว่าจะยืนยัน, identity/FixedLot ห้ามซ่อมทับ, crash-safe, idempotent) **implement ได้ทั้งหมดบน component ที่มีอยู่** แต่มี **5 blockers** ที่ต้องแก้ก่อน และมี **1 ข้อกำหนดที่ทำตามตัวอักษรไม่ได้** เพราะ API จริงไม่มี atomic replace และไม่มี flush ที่ตรวจผลได้

| # | Blocker | ลักษณะ |
|---|---|---|
| FB-1 | Mirror storage เป็น Terminal Global Variables ไม่ใช่ไฟล์: ไม่มี temp-write/flush-close/atomic-replace ให้ใช้ และ `GlobalVariablesFlush()` คืน `void` → ยืนยัน durability ไม่ได้ | สัญญาข้อ 5 + §8.2 |
| FB-2 | Format ของ Mirror (`STGKGridInstanceData` + schema 1) **เก็บ Lower/Upper, Config Epoch, has_anchor, reset key ไม่ได้** และค่าเป็น `double` เท่านั้น → MR-39 ("Bounds ตรง") และ §8.1 ("Epoch / reset key") ทำไม่ได้จนกว่าจะมี schema 2 | ข้อกำหนด 1 + MR-39 |
| FB-3 | Bootstrap **ไปไม่ถึงจุดตรวจ Mirror เลย** เมื่อ canonical เป็น anchorless: `TryGetPersistedConfig` บังคับ `level_count > 1` → คืน false → `RECOVERY_ERROR` ที่ stage `CANONICAL_RECOVERY` | ข้อกำหนด 2 |
| FB-4 | **ไม่มีรอบ retry**: `Run()` ถูกเรียกครั้งเดียวใน `OnInit`, `RECOVERY_ERROR` → `INIT_FAILED`, และ `RunRuntimeCycle()` ออกทันทีเมื่อ `!g_runtime_ready` → "retry ซ่อมใน cycle ถัดไป" ยังไม่มีที่ให้รัน | ข้อกำหนด 3 + MR-37 |
| FB-5 | Exemption เดิมจะ **ยอมรับ anchorless + Mirror หาย** โดยไม่ซ่อม: `initial_bootstrap_origin` เช็คแค่ `fixed_lot_migration_key == "-"` ซึ่งคงเป็น `"-"` ตลอดหลัง fresh bootstrap → เดินต่อไป Hydration ด้วย anchor 0 | ข้อกำหนด 3 |

**สรุปหนึ่งบรรทัด:** สถาปัตยกรรมนี้ feasible และปลอดภัยกว่าเดิมมาก เพราะ storage ที่มีอยู่ *all-or-nothing ที่อ่าน* อยู่แล้ว (commit-marker) แต่สัญญาต้องแก้ถ้อยคำ 3 จุด (atomic replace, flush verification, reset key) และต้องเพิ่ม schema 2 + จุดเข้า repair + predicate ใหม่ ก่อน implement

---

## 2. ข้อเท็จจริงที่ยืนยันจาก Source (Confirmed Facts)

### 2.1 Lifecycle Mirror คืออะไรจริง ๆ

| ข้อเท็จจริง | หลักฐาน |
|---|---|
| Mirror ถูกเก็บใน **MT5 Terminal Global Variables** ไม่ใช่ไฟล์ | `CTGKGridPersistence` (`Include/BotTrade/Grid/GridPersistence.mqh`) ทั้งไฟล์ใช้ `GlobalVariableSet/Get/Check/Del/Flush` เท่านั้น |
| Namespace ต่อ instance = `TGK.G.<login>.<symbol>.<instance_id>` | `CTGKGridPersistence::Initialize` (GridPersistence.mqh ~line 46–77), ตรวจความยาวไม่เกิน 63 รวม `.pending_magic` |
| "Snapshot exists" = มี GV ชื่อ `<prefix>.commit` | `HasSnapshot()` (line 85) |
| `Save()` ทำ **invalidate-then-write**: `GlobalVariableDel("commit")` + `GlobalVariablesFlush()` → เขียน 14 ค่า (`schema`,`magic`,`mode`,`state`,`anchor`,`step`,`lot`,`reset_reason`,`pending_mode`,`pending_step`,`pending_magic`,`level_count`,`state_time`) → เขียน `commit` เป็นตัวสุดท้าย → `GlobalVariablesFlush()` | `Save()` (line 92–136) |
| `Restore()` ปฏิเสธถ้าไม่มี `commit` หรือ `(int)schema != 1` | `Restore()` (line 138–~200) |
| `GlobalVariablesFlush()` **ไม่มี return value** → โค้ดที่เรียกแล้ว `return true` ไม่ได้ยืนยันการเขียนลงดิสก์ | MQL5 Reference: `void GlobalVariablesFlush()`, "No return value" |
| Global Variable เก็บได้เฉพาะ `double`; ชื่อยาว ≤ 63 ตัวอักษร; ถ้าไม่ถูกเรียกใช้ 4 สัปดาห์จะถูกลบอัตโนมัติ | MQL5 Reference (`GlobalVariableSet`, "Global Variables of the Terminal") |
| **ไม่มี** API atomic replace/temp file/rename สำหรับ GV; กลไกที่ให้ผลเทียบเท่าคือ commit marker (มีอยู่แล้ว) หรือ generation swap (ยังไม่มี) | ยืนยันจาก API surface ที่มี: `GlobalVariableSet/SetOnCondition/Temp/Check/Get/Name/Time/ Del/DeleteAll/Total/Flush` |

### 2.2 Mirror format ปัจจุบันเก็บอะไรได้

`STGKGridInstanceData` (`Include/BotTrade/Grid/GridTypes.mqh:166–186`): `instance_id`, `symbol`, `magic_number`, `mode`, `state`, `anchor_price`, `grid_step_price`, `fixed_lot`, `reset_reason`, `pending_mode`, `pending_grid_step_price`, `pending_magic_number`, `level_count`, `last_state_change`

**ไม่มี:** `lower_bound`, `upper_bound`, `config_epoch`, `has_anchor`, `mode_reset_key`
→ ข้อกำหนด "Lower/Upper ใหม่" และ "Epoch / reset key" ของ §8.1 **แสดงไม่ได้ใน schema 1**

### 2.3 ผู้อ่าน/ผู้เขียน Mirror ใน production

| บทบาท | หลักฐาน |
|---|---|
| **ผู้อ่าน (production)** | `CTGKGridBootstrapRecovery::ValidateLifecycleMirror()` (`GridBootstrapRecovery.mqh:270–316`) เรียกผ่าน member `CTGKGridPersistence m_lifecycle_mirror` |
| **ผู้เขียน (production)** | **ไม่มี** — `Save()` ถูกเรียกจาก `CTGKGridLifecycle::SaveCurrentState()` เท่านั้น และ `CTGKGridLifecycle` ไม่ถูก wire ใน `TGK_GridV1.mq5` |
| ผู้เขียน (test) | `test_grid_bootstrap_recovery.mq5:328–349` `SeedMirror()`; `test_grid_persistence.mq5`, `test_grid_lifecycle.mq5` |
| ลำดับการเรียก | `Run()` → input/symbol → snapshot acquisition → canonical replay → (PRE_CONFIG exit) → `TryGetPersistedConfig` → fixed-lot migration → **`ValidateLifecycleMirror` (stage `LIFECYCLE_MIRROR`)** → `DetectPendingInputChange` → hydration → reconciliation |

### 2.4 กฎที่ `ValidateLifecycleMirror` บังคับอยู่จริง

1. `Initialize()` ล้มเหลว (prefix ยาวเกิน) → fail closed
2. `!HasSnapshot()` → คืน false พร้อม `m_lifecycle_mirror_absent = true`
3. `Restore()` ล้มเหลว → fail closed (ไม่ใช่ absent)
4. `instance_id` / `symbol` / `magic_number` ไม่ตรง → fail closed
5. `|data.fixed_lot - canonical_lot| > 1e-8` → fail closed
6. `data.mode != config.mode` → fail closed
7. `|data.grid_step_price - config.grid_step| > 1e-8` → fail closed
8. `config.anchor_price > 0` และ anchor ไม่ตรง → fail closed (**ข้ามเมื่อ anchorless**)
9. `data.state == ACTIVE` และ `level_count` ไม่ตรง → fail closed (ข้ามเมื่อไม่ใช่ ACTIVE)

จุดสำคัญ: ข้อ 8/9 **skip โดยธรรมชาติเมื่อ canonical anchorless** → Mirror ที่ anchor 0 + `WAIT_INITIAL_ENTRY` + `level_count 0` จะผ่านกฎเดิมได้ ถ้าค่าอื่นตรง

### 2.5 Exemption ปัจจุบัน (จุดที่ต้องแก้ — FB-5)

`Run()` ~line 596–606:
```
if(!ValidateLifecycleMirror(config, canonical_lot))
{
  bool initial_bootstrap_origin =
    config.has_fixed_lot &&
    config.fixed_lot_migration_key == TGK_GRID_FIXED_LOT_ABSENT_TOKEN;   // "-"
  if(!initial_bootstrap_origin || !m_lifecycle_mirror_absent)
    return m_status;
}
```
`TGK_GRID_FIXED_LOT_MIGRATION_SCHEMA_VERSION`/`TGK_GRID_FIXED_LOT_ABSENT_TOKEN "-"` (`GridEntryMappingReducer.mqh:42–43`) ถูกใช้เป็นค่าเริ่มต้นของ projection ด้วย (`TryGetPersistedConfig` line 3968, `TryGetFixedLot` line 4077) → instance ที่ bootstrap แบบ fresh จะมี key นี้เป็น `"-"` **ตลอดไป** ดังนั้น exemption นี้ไม่ได้ผูกกับ "pre-config origin" อย่างที่เอกสารอ้าง แต่ผูกกับ "ไม่เคย migrate lot" ซึ่งเป็นจริงเกือบทุก instance

ผล: หลัง Mode Reset ถ้า Mirror หาย (crash กลาง `Save`) โค้ดวันนี้จะ **tolerate** แล้วไป Hydration ต่อ ไม่ใช่ `WAIT_MIRROR_REPAIR`

### 2.6 Anchorless canonical ทำให้ Bootstrap ออกก่อนถึงจุดตรวจ Mirror (FB-3)

`TryGetPersistedConfig` (`GridEntryMappingReducer.mqh:3954`) ปฏิเสธเมื่อ:
```
if(m_level_count <= 1 || ArraySize(m_levels) != m_level_count - 1 || ...) return false;
```
และ `HasCanonicalConfig()` = `level_count > 1` (`~line 4136`)

หลัง `MODE_RESET_COMMITTED` (anchorless, `level_count = 0`) → `TryGetPersistedConfig` คืน false → `Run()` คืน `RECOVERY_ERROR` ที่ stage `CANONICAL_RECOVERY` **ก่อน** ถึง `LIFECYCLE_MIRROR` → Mirror repair ถูกเรียกไม่ได้เลย

→ **งาน Mirror ทั้งหมดขึ้นกับ `TryGetAnchorlessConfig` (§9 ของ Architecture, CTO Decision 4) ก่อน** ไม่ใช่ทางเลือก

### 2.7 ไม่มีรอบ retry (FB-4)

`Experts/TGK/TGK_GridV1.mq5`:
- `OnInit()` เรียก `g_bootstrap.Run(inputs, bid, ask)` **ครั้งเดียว** (~line 153)
- `g_runtime_ready = status == READY || status == WAIT_INITIAL_ENTRY` (~line 154)
- `RECOVERY_ERROR` → `return(INIT_FAILED)` (~line 172) → EA ถูกถอดออกจากกราฟ
- `RunRuntimeCycle()` ขึ้นต้นด้วย `if(!g_runtime_ready || g_deal_recovery_error) return;` (~line 300)

→ ถ้า `WAIT_MIRROR_REPAIR` ถูก map เป็น `g_runtime_ready = false` และไม่ใช่ `INIT_FAILED` จะไม่มีอะไรรันต่อ; ถ้า map เป็น `INIT_FAILED` ก็ไม่มี cycle ใดเลยทั้ง session

---

## 3. ตรวจข้อกำหนดทีละข้อ (Requirements 1–7)

| # | ข้อกำหนด | ผล | หมายเหตุ |
|---|---|---|---|
| 1 | Mirror อัปเดต **หลัง** durable `MODE_RESET_COMMITTED` ด้วย Canonical projection (Mode/Step/Lower/Upper ใหม่, FixedLot เดิม, ไม่มี Anchor) | **Feasible with blocker (FB-2)** | Mode/Step/FixedLot/anchorless ทำได้ทันที; Lower/Upper ต้อง schema 2 |
| 2 | Startup ซ่อม Mirror ที่ stale/missing/incomplete จาก Canonical หลัง valid committed reset | **Feasible with blocker (FB-3, FB-5)** | "incomplete" ไม่มีจริงใน storage นี้ — ดู §6 (มีแค่ complete หรือ absent) |
| 3 | ปิด Trade worker / New Entry Gate จนกว่า Mirror write + read-back สำเร็จ (`WAIT_MIRROR_REPAIR`) | **Feasible with blocker (FB-4)** | ต้องมี status ใหม่ + จุดรันนอก `g_runtime_ready`; read-back ทำได้ใน-process เท่านั้น (ไม่พิสูจน์ดิสก์) |
| 4 | Identity / Symbol / Magic / FixedLot mismatch → fail closed ห้าม auto-repair ทับ | **Feasible, ทำได้แล้ว** | กฎ 4–7 ใน §2.4 ครอบ Magic + FixedLot + Mode + Step; ต้องแยก "ห้ามซ่อม" ออกจาก "ซ่อมได้" ในโค้ดซ่อม — ดู N-3 เรื่อง identity |
| 5 | Mirror update crash-safe + idempotent; ตรวจว่ามี safe temp-write + flush/close + atomic replace จริงหรือไม่ | **ทำตามตัวอักษรไม่ได้ (FB-1)** | ไม่มีไฟล์/atomic replace; `GlobalVariablesFlush()` คืน void; idempotent ทำได้ |
| 6 | ตรวจ MR-37…MR-40 และ D-19…D-24 | **เสร็จใน §9** | มี gap 8 จุด |
| 7 | กระทบ mirror format/version, Bootstrap ordering, canonical replay, reset/anchorless flow | **เสร็จใน §7–§10** | canonical replay ไม่กระทบ; ordering กระทบหนัก (FB-3) |

---

## 4. Component ที่ใช้ซ้ำได้จริง (Exact Reusable Components)

| Component | ตำแหน่ง | ใช้ทำอะไรในงานนี้ | ต้องแก้ |
|---|---|---|---|
| `CTGKGridPersistence` | `Include/BotTrade/Grid/GridPersistence.mqh` | writer + reader + verifier ของ Mirror (commit-marker protocol มีอยู่แล้ว) | ใช่ (schema 2, comparison, generation) |
| `CTGKGridPersistence::Save()` | line 92 | เขียน Mirror จาก projection | ใช่ |
| `CTGKGridPersistence::Restore()` | line 138 | read-back verification | ใช่ (รับ schema 1 และ 2) |
| `CTGKGridPersistence::HasSnapshot()` | line 85 | แยก absent vs present | ไม่ |
| `CTGKGridPersistence::DeleteState()` | line 241 | test isolation / reset | ไม่ |
| `CTGKGridBootstrapRecovery` | `GridBootstrapRecovery.mqh` | เจ้าของจุดตัดสิน + ที่ใส่ repair | ใช่ |
| `ValidateLifecycleMirror()` | line 270 | กฎ fail-closed ที่ reusable เกือบทั้งหมด | ใช่ (แยกผลลัพธ์เป็น enum) |
| `m_lifecycle_mirror` (member) | ~line 71 | writer ในมือ Bootstrap แล้ว — ไม่ต้องสร้างคลาสใหม่ | ไม่ |
| `DetectPendingInputChange()` | line 320 | ยืนยัน FixedLot/Mode/Step/Bounds ของ Inputs vs Canonical | ไม่ |
| `TryGetFixedLot()` | `GridEntryMappingReducer.mqh:4072` | Canonical FixedLot (ค่าที่ Mirror ต้องมี) | ไม่ |
| `TryGetPersistedConfig()` | 3954 | Canonical projection (แต่อ่าน anchorless ไม่ได้) | ไม่ (ห้ามเปลี่ยน semantics) |
| `TryGetAnchorState()` | 3936 | อ่าน anchor state (ไม่ใช้กับ anchorless) | ไม่ |
| `STGKGridPersistedConfigProjection` | `GridTypes.mqh` | แหล่งค่า Mode/Step/Bounds/Epoch/FixedLot สำหรับ repair | ไม่ |
| `STGKGridInstanceData` | `GridTypes.mqh:166` | payload ของ Mirror | ใช่ (เพิ่ม field) |
| `ENUM_TGK_GRID_BOOTSTRAP_STATUS` | `GridBootstrapRecovery.mqh:19` | เพิ่ม `WAIT_MIRROR_REPAIR` | ใช่ |
| `ENUM_TGK_GRID_BOOTSTRAP_STAGE` | `GridBootstrapRecovery.mqh:35` | เพิ่ม stage `MIRROR_REPAIR` | ใช่ |
| `StatusText()` / `StageText()` | line 714 / 727 | diagnostics string | ใช่ |
| `TGK_GridV1::OnInit/RunRuntimeCycle` | `TGK_GridV1.mq5` | host ของ repair cycle + gate | ใช่ |
| `SetMigrationAppendFailureForTest()` | line ~640 | **precedent** ของ fault-injection seam (ต้องมีแบบเดียวกันสำหรับ mirror write) | ใช้เป็นแม่แบบ |

**ไม่ต้องแก้เลย:** `GridEntryMappingSnapshotStorage.mqh`, `GridEntryMappingStorage.mqh`, journal record types, STATE payload schema, `GridOpenPositionReconciliation.mqh`, `GridPositionProtection.mqh`

---

## 5. ไฟล์และสิ่งที่ต้องแก้ (Design-level only)

| # | ไฟล์ | สิ่งที่ต้องทำ | เหตุผล |
|---|---|---|---|
| 1 | `Include/BotTrade/Grid/GridTypes.mqh` | ขยาย `STGKGridInstanceData`: `lower_bound`, `upper_bound`, `config_epoch` (**ไม่ต้อง** `has_anchor` — ใช้ `anchor_price == 0` + `state == WAIT_INITIAL_ENTRY` แทน; ถ้า CTO ต้องการชัดเจนให้เพิ่ม `has_anchor` เป็น field ที่ 4) | FB-2 |
| 2 | `Include/BotTrade/Grid/GridPersistence.mqh` | `Save()` → schema 2 + เขียน `lower`,`upper`,`epoch`; คงลำดับ commit-last; `Restore()` → รับ schema 1 (default bounds/epoch = 0) และ 2; เพิ่ม `bool Matches(const STGKGridInstanceData &expected)` หรือ `SaveIfChanged()` สำหรับ D-24; เพิ่ม `Verify()` ที่ `Restore()` แล้วเทียบกับ expected | FB-1, FB-2, D-24 |
| 3 | `GridPersistence.mqh` (ทางเลือก atomicity) | ถ้า CTO เลือก generation swap: เขียนชุด key ใหม่ภายใต้ suffix `.g<N+1>` แล้วเขียน `commit` = N+1 เป็นตัวสุดท้าย, ลบ `.g<N>` หลัง verify | N-7 (ปิดช่อง "ทิ้งค่าเก่าก่อนเขียนค่าใหม่") |
| 4 | `Include/BotTrade/Grid/GridEntryMappingReducer.mqh` | เพิ่ม read-only `bool TryGetAnchorlessConfig(STGKGridPersistedConfigProjection &config)` (ยอม `level_count == 0/1`, `anchor == 0`, `epoch > 0`) และ `bool TryGetLastModeResetKey(string &key)` / `bool HasCommittedModeReset()` | FB-3, predicate ของ repair |
| 5 | `Include/BotTrade/Grid/GridBootstrapRecovery.mqh` | (a) เพิ่ม `TGK_GRID_BOOTSTRAP_WAIT_MIRROR_REPAIR` + `TGK_GRID_BOOTSTRAP_STAGE_MIRROR_REPAIR`; (b) แตก `ValidateLifecycleMirror()` เป็น `ENUM_TGK_GRID_MIRROR_VERDICT { MATCH, ABSENT, REPAIRABLE_CONFIG_MISMATCH, IDENTITY_MISMATCH, LOT_MISMATCH, UNREADABLE }`; (c) หลัง `TryGetFixedLot` ให้ branch anchorless ก่อน `TryGetPersistedConfig`; (d) เพิ่ม `RepairLifecycleMirror(config, canonical_lot)` ที่สร้าง `STGKGridInstanceData` จาก projection แล้ว `SaveIfChanged` + `Verify`; (e) แทน `initial_bootstrap_origin` ด้วย `has_committed_reset_history && verdict ∈ {ABSENT, REPAIRABLE_CONFIG_MISMATCH}`; (f) `StatusText`/`StageText` + accessors `MirrorRepaired()`, `MirrorVerdict()` | FB-3, FB-4, FB-5 |
| 6 | `Experts/TGK/TGK_GridV1.mq5` | (a) `WAIT_MIRROR_REPAIR` → `INIT_SUCCEEDED` แต่ `g_runtime_ready = false`; (b) เปิดทางให้ `RunRuntimeCycle()` เรียก repair ก่อน gate ปิด (หรือ `RunRepairCycle()` แยกที่ถูกเรียกจาก `OnTimer` โดยไม่ผ่าน `g_runtime_ready`); (c) diagnostics: canonical epoch, mirror verdict, repair result, stage | FB-4 |
| 7 | `Experts/TGK/Tests/Grids/test_grid_bootstrap_recovery.mq5` (หรือไฟล์ใหม่) | test seam `SetMirrorSaveFailureForTest()` + `SeedMirrorPartial()` (ลบ `commit` เพื่อจำลองครึ่งเขียน) | MR-37/MR-38 |
| 8 | mirror schema bump | ต้องตัดสิน: ถ้าเพิ่ม schema 2 ต้องถือว่าเป็น "Mirror format change" — ต้องมี migration note ในเอกสาร ไม่ใช่ schema ของ Canonical | N-4 |

**ไม่แตะ:** `GridEntryMappingSnapshotStorage.mqh` (envelope schema 2), `GridEntryMappingStorage.mqh` (payload schema 4), STATE v6, record 10–12, `GridPositionProtection.mqh`, `GridOpenPositionReconciliation.mqh`

---

## 6. Crash Windows และการกู้คืน

นิยาม: Canonical = Journal/Snapshot/Reducer; Mirror = GV set ที่มี `commit` เป็นตัวชี้ความสมบูรณ์

| # | ช่วงเวลา | สภาพบนดิสก์หลัง crash | ผลต่อ Bootstrap | กู้อย่างไร |
|---|---|---|---|---|
| **W0** | ก่อน `MODE_RESET_COMMITTED` ถูก append | Mirror = ค่าเก่า complete; canonical = anchored เก่า | สอดคล้องกัน; ไม่มีอะไรต้องซ่อม | reset รันใหม่ทั้งกระบวนการ |
| **W1** | หลัง `Append(type 11)` ก่อน `GlobalVariablesFlush()` ของ journal | canonical อาจไม่ commit (ถ้า flush ไม่เกิด) หรือ commit | ถ้าไม่ commit → Mirror เก่าตรง canonical เก่า → ปกติ; ถ้า commit → ดู W2 | replay ตัดสิน; ไม่มีทางที่ทั้งคู่ผิดพร้อมกัน |
| **W2** | หลัง publish type 11 ก่อนเรียก mirror `Save()` | Mirror = ค่าเก่า **complete** (mode/step/anchor เก่า), canonical = anchorless epoch N+1 | `ValidateLifecycleMirror` → mode/step mismatch หรือ anchor mismatch → **ต้อง repair** | `RepairLifecycleMirror()` จาก projection → `WAIT_MIRROR_REPAIR` จน verify ผ่าน |
| **W3** | ใน `Save()` หลัง `GlobalVariableDel("commit")` + flush ก่อนเขียน field ครบ | Mirror = **absent** (field เก่าบางส่วนยังอยู่ แต่ไม่มี commit) | verdict = `ABSENT` → repair | เหมือน W2 |
| **W4** | หลังเขียน field ครบก่อนเขียน `commit` | `commit` absent → `HasSnapshot()` false → `ABSENT` | repair | เหมือน W2 |
| **W5** | หลังเขียน `commit` ก่อน `GlobalVariablesFlush()` | ในหน่วยความจำครบ; ดิสก์อาจมี `commit` เก่าหรือไม่มี | ถ้า crash: `commit` อาจไม่มี → `ABSENT` → repair; ถ้ามี (เขียนบังเอิญครบ) → ตรง canonical → ปกติ | repair path ครอบทั้งสองกรณี; **read-back ไม่ได้พิสูจน์ดิสก์** |
| **W6** | หลัง verify ผ่าน ก่อน `WAIT_ANCHOR_BOOTSTRAP` | Mirror ตรง canonical | ปกติ | ไม่ต้องทำอะไร |
| **W7** | crash ระหว่าง repair ซ้ำหลายรอบ | เหมือน W3/W4 ทุกรอบ (idempotent) | repair ซ้ำได้ไม่จำกัด | ไม่มีสถานะค้างกลาง เพราะทุกจุดที่ไม่ครบ = `ABSENT` |

**สรุปความปลอดภัย:** ทุก window ที่ Mirror ไม่ตรง มีปลายทางเดียวคือ `ABSENT` หรือ "ค่าเก่าที่ mismatch ชัดเจน" — ทั้งคู่ตรวจได้ด้วย `HasSnapshot()` + กฎ 4–9 และทั้งคู่ซ่อมได้จาก Canonical โดยไม่ต้องใช้ข้อมูลจาก Mirror เลย จึง **ไม่มีกรณีที่ต้องเดา** และ **ไม่มีกรณีที่ Mirror ครึ่งเขียนถูกอ่านเป็นค่าจริง** (อ่านไม่ได้ถ้าไม่มี `commit`)

**ข้อจำกัดที่ต้องยอมรับ:** ใน W3–W4 ค่า Mirror เดิมถูกทำลายก่อนเขียนค่าใหม่ (invalidate-first) → ไม่มี rollback ไปค่าเก่า ถ้าต้องการ rollback ต้องใช้ generation swap (N-7)

---

## 7. Atomicity: สิ่งที่ API ทำได้จริง vs สิ่งที่สัญญาเขียนไว้

| กลไกในสัญญา §8.2 | มีจริงหรือไม่ | หลักฐาน |
|---|---|---|
| "เขียนข้อมูลใหม่ให้ครบ" | **มี** | `Save()` เขียน 14 field |
| "flush/close" | **มีแต่ตรวจผลไม่ได้** | `GlobalVariablesFlush()` คืน `void`; ไม่มี handle ให้ close |
| "แทนที่เดิมแบบ atomic" | **ไม่มี** | ไม่มี rename/temp file; GV เป็น key-value ในหน่วยความจำ + ไฟล์เดียวของ terminal |
| "อ่านกลับและตรวจค่า/identity" | **มี** | `Restore()` + เทียบกับ projection |

**ทางเลือกที่เทียบเท่า (พร้อม trade-off):**

| ทางเลือก | กลไก | ข้อดี | ข้อเสีย |
|---|---|---|---|
| **A. คง commit-marker เดิม** (แนะนำ) | ลบ `commit` → เขียน field → เขียน `commit` → flush | ไม่ต้องเพิ่ม key; อ่านไม่เคยเห็นครึ่งไฟล์; โค้ดมีอยู่แล้ว | ทำลายค่าเก่าก่อน; ไม่มี rollback; `commit` เป็น `double` (time) ไม่ใช่ generation counter |
| **B. Generation swap** | เขียน `.g<N+1>.*` ครบ → `commit = N+1` → verify → ลบ `.g<N>.*` | ได้ atomic swap จริงเชิงตรรกะ + rollback generation ก่อน | 2× key count; ต้องจัดการ key length (63) และ cleanup; ซับซ้อนขึ้นใน `DeleteState()` |
| **C. เก็บ Mirror ในไฟล์แทน GV** (`FileWrite` + temp + `FileMove`) | ย้าย storage | ได้ atomic rename จริง (`FILE_READ`/`FILE_WRITE` + `FileMove`) | เปลี่ยน storage ทั้งหมด; ต้อง migration จาก GV; กระทบ `CTGKGridLifecycle` และ tests; ไม่อยู่ในขอบเขต WP-06D |

**คำแนะนำ:** A + `Verify()` + `SaveIfChanged()` เพียงพอต่อข้อกำหนด "ไม่ยอมรับไฟล์ครึ่งเขียน" และ "idempotent" อย่างแท้จริง เพราะ read path ปฏิเสธทุกสภาพที่ไม่ครบอยู่แล้ว; ระบุในสถาปัตยกรรมว่า **"atomic replace ไม่มีใน platform นี้; ใช้ commit-marker all-or-nothing equivalent"** แทนถ้อยคำเดิม — ถ้า CTO ต้องการ rollback จริงให้เลือก B

---

## 8. Legacy Mirror Compatibility / Migration

| ประเด็น | ผลกระทบ | ข้อเสนอ |
|---|---|---|
| Mirror schema 1 ที่มีอยู่ใน terminal (ถ้ามี) | อ่านได้ถ้า `Restore()` รับ `schema == 1` และ default `lower/upper/epoch = 0` | ต้องคง branch schema 1 ไว้ตลอด ไม่ลบทิ้ง |
| Mirror schema 2 ถูกอ่านโดย build เก่า | build เก่า: `HasSnapshot() = true` แต่ `Restore()` false → **fail closed** (ไม่ใช่ silent adopt) | ยอมรับได้; ต้องระบุว่า **ไม่มี downgrade** (N-4) |
| instance ที่ไม่เคยมี Mirror | `HasSnapshot() = false` → `ABSENT`; exemption เดิม tolerate เฉพาะ pre-config origin | ต้องเปลี่ยน predicate (FB-5) ไม่งั้น anchorless จะถูก tolerate ผิด |
| Global Variable หมดอายุ 4 สัปดาห์ | Mirror อาจหายเองโดยไม่มี crash/reset | repair path ต้องเป็น **normal path** ไม่ใช่ exceptional (N-2); อย่าถือ `ABSENT` เป็นสัญญาณ corruption |
| GV ถูกลบด้วยมือ / `GlobalVariablesDeleteAll` | เหมือน absent | เหมือนข้างบน |
| Canonical replay / STATE v6 | **ไม่กระทบ** — Mirror ไม่ใช่ canonical และไม่ถูก replay | ไม่ต้องแก้ snapshot/journal |
| `CTGKGridLifecycle` (ยังไม่ wire) | ยังไม่มีผู้เขียน Mirror อีกคน → ไม่มี write conflict ตอนนี้ | ถ้า wire ในอนาคต ต้องมีเจ้าของเดียว (single writer) ชัดเจน |
| FixedLot migration | Mirror ไม่เคยถูก migrate; ค่าที่ถูกคือ Canonical | repair เขียน `fixed_lot = canonical_lot` เสมอ; **ห้าม** ถ้า mismatch กับ canonical ที่Valid → ตามกฎ fail closed |

---

## 9. Test Review — MR-37…MR-40 และ D-19…D-24

### 9.1 สิ่งที่ครอบคลุมแล้ว (พอใช้)

| Test | ครอบอะไร | แหล่งรองรับ |
|---|---|---|
| MR-37 / D-21 | canonical commit สำเร็จ + mirror write ล้ม → gate ปิด, ไม่มี POST_RESET Intent | `Save()` คืน false ได้จริงถ้า `GlobalVariableSet` คืน 0 |
| MR-38 / D-20, D-21 | mirror ไม่ครบ/หาย → สร้างใหม่จาก canonical | `HasSnapshot()` + `Restore()` semantics (§6 W3–W4) |
| MR-39 / D-19, D-22 | mirror ตรง canonical ก่อนเปิด Initial Entry | กฎ 4–9 ใน §2.4 |
| MR-40 / D-23 | identity/magic/FixedLot mismatch → fail closed | กฎ 4–5 |
| D-24 | mirror ตรงอยู่แล้ว → ไม่เขียนซ้ำ | **ต้องมี `SaveIfChanged()`** ซึ่งยังไม่มี |

### 9.2 Gap ที่ต้องเพิ่ม (8 จุด)

| # | Gap | Test ที่ควรมี |
|---|---|---|
| G-1 | ไม่มี test ของ **negative exemption**: Mirror absent + ไม่มี reset history → ต้อง **fail closed** (วันนี้ tolerate ถ้า `migration_key == "-"`) | MT-1: canonical anchored ปกติ + mirror absent → `RECOVERY_ERROR` |
| G-2 | ไม่มี test ว่า **anchorless + mirror absent** → `WAIT_MIRROR_REPAIR` (ไม่ใช่ continue ไป Hydration) | MT-2 |
| G-3 | การยืนยัน "Bounds ตรง" ทำไม่ได้ใน schema 1 → MR-39/D-19 เขียนไม่ได้จริงจนมี schema 2 | MT-3: mirror schema 2 → lower/upper ตรง; schema 1 → ระบุชัดว่า bounds ไม่ถูกตรวจ (หรือ reject) |
| G-4 | ไม่มี fault-injection seam สำหรับ mirror write (ต่างจาก `SetMigrationAppendFailureForTest`) | MT-4: `SetMirrorSaveFailureForTest(true)` → verdict ABSENT/REPAIRABLE, gate ปิด |
| G-5 | ไม่มี test ของ crash boundary "commit ถูกลบแล้วแต่ field ยังไม่ครบ" | MT-5: เขียน field ด้วยมือแต่ไม่เขียน `commit` → `ABSENT` → repair |
| G-6 | ไม่มี test ว่า repair **ไม่แตะ Canonical** (epoch/config/mapping คงเดิม) | MT-6: ก่อน/หลัง repair → reducer projection เท่าเดิม |
| G-7 | ไม่มี test ของ repair ที่ล้มเหลวซ้ำหลายรอบ → ต้องคง `WAIT_MIRROR_REPAIR` ตลอดและไม่ส่ง Trade Request | MT-7: 3 cycles ล้ม → status ไม่เปลี่ยน, request count = 0 |
| G-8 | ไม่มี test ของ legacy mirror schema 1 ถูกอ่านหลังมี schema 2 (และ schema 2 ใน build เก่า = fail closed) | MT-8 |

### 9.3 ปัญหา test isolation ที่ต้องระวัง

Mirror ใช้ terminal global variables ซึ่ง **เป็นของทั้ง terminal ไม่ใช่ของ test case** — test ที่มีอยู่จัดการด้วย `SeedMirror()` (`test_grid_bootstrap_recovery.mq5:328`) และ `mirror.DeleteState(64)` (`:262`) แล้ว แต่:
- test ใหม่ที่เขียน mirror ต้องลบ state **ทั้ง instance ที่ใช้** ใน Setup และ Teardown
- GV อยู่ได้ 4 สัปดาห์ → residue ข้ามรอบรันเป็นไปได้
- ต้องไม่ให้ test ใหม่ทับ namespace ของ `test_grid_persistence` / `test_grid_restart_persistence`

---

## 10. Conflict กับสัญญาที่อนุมัติแล้ว + ทางเลือก

| # | จุดขัดแย้ง | สัญญาปัจจุบัน | ทางเลือกที่เสนอ | Trade-off |
|---|---|---|---|---|
| C-1 | Storage mechanism | §8.2 "atomic replace หาก platform/API รองรับ" | ระบุว่าไม่มี atomic replace; ใช้ commit-marker all-or-nothing (A) | ต้องแก้ถ้อยคำสัญญา; ไม่ได้ rollback |
| C-2 | Flush verification | §8.2 "flush/close แล้วอ่านกลับ" | `GlobalVariablesFlush()` คืน void → เปลี่ยนเป็น "flush แล้ว read-back ระดับ in-process; durability ขึ้นกับ terminal" | ลดความแรงของการรับประกัน; ต้องยอมรับว่า crash ระดับ OS อาจทำให้ commit หาย (แต่ผลคือ ABSENT → repair) |
| C-3 | Reset key | §8.1 "Epoch / reset key = ค่าใหม่จาก Canonical" | เก็บ **เฉพาะ `config_epoch` (numeric)**; reset key (string) เก็บใน Mirror ไม่ได้ → คงเป็น canonical-only | ต้องมี CTO consent; ถ้าจำเป็นต้องมี key ใน Mirror จริง ต้อง hash เป็น double (สูญเสียการอ่านของมนุษย์) |
| C-4 | Bounds | §8.1 + MR-39 ต้องการ Lower/Upper | schema 2 เพิ่ม `lower`/`upper` | format change + legacy branch |
| C-5 | "Incomplete mirror" | §8.3 + MR-38 พูดถึง "ไม่สมบูรณ์จากการหยุดกลางการเขียน" | ใน storage นี้ "incomplete" = absent; ไม่มีสถานะกลางที่อ่านได้ | ปรับถ้อยคำ test ให้ตรงความจริง |
| C-6 | Retry cycle | §8.2 "ลองซ่อมใน serialized cycle ถัดไป" | ต้องเพิ่ม repair entry point นอก `g_runtime_ready` + `INIT_SUCCEEDED` สำหรับ `WAIT_MIRROR_REPAIR` | เปลี่ยน lifecycle ของ EA (EA ต้องอยู่ในกราฟขณะซ่อม) — ต้อง CTO อนุมัติ |
| C-7 | Identity check | §8.3 "Instance ID / Symbol mismatch fail closed" | `Restore()` เติม `instance_id`/`symbol` จาก constructor ไม่ได้อ่านจาก storage → identity mismatch ตรวจไม่ได้จริง; ตรวจได้เฉพาะ `magic` (และ namespace ที่ไม่ตรง = absent) | ต้องยอมรับว่า identity ถูกบังคับโดย namespace; เขียนในเอกสารเพื่อไม่ให้เข้าใจผิดว่าเป็นการตรวจ |
| C-8 | Mirror ownership | §8 ไม่ระบุว่าใครเขียน | Bootstrap เป็นผู้ซ่อม (มี `m_lifecycle_mirror` อยู่แล้ว); Reset Orchestrator เป็นผู้เขียนครั้งแรกหลัง commit | ถ้าไม่มีเจ้าของเดียว จะมี 2 writer ในอนาคต |

---

## 11. คำถามที่ต้องให้ CTO ตัดสิน (Q-1…Q-7)

- **Q-1 (schema 2):** อนุมัติให้ Mirror มี schema 2 (เพิ่ม `lower_bound`, `upper_bound`, `config_epoch`) และ `Restore()` รับทั้ง schema 1/2 หรือไม่? ถ้าไม่ → MR-39/D-19 ต้องถูกแก้ให้ไม่กล่าวถึง Bounds
- **Q-2 (reset key):** ยอมรับว่า Mirror เก็บ reset key ไม่ได้ (GV เป็น `double`) และให้ Mirror เก็บเฉพาะ `config_epoch` หรือไม่?
- **Q-3 (atomicity):** เลือก A (commit-marker เดิม + `SaveIfChanged` + `Verify`) หรือ B (generation swap ที่ได้ rollback)? ผมแนะนำ A
- **Q-4 (repair host):** อนุญาตให้ `WAIT_MIRROR_REPAIR` ทำให้ `OnInit` คืน `INIT_SUCCEEDED` (EA อยู่ในกราฟ) และให้ `OnTimer` เรียก repair นอก `g_runtime_ready` หรือไม่? ทางเลือกคือ fail closed แล้วให้ผู้ใช้ reload EA
- **Q-5 (exemption predicate):** เปลี่ยน `initial_bootstrap_origin` เป็น "มี committed reset history + verdict ∈ {ABSENT, REPAIRABLE_CONFIG_MISMATCH}" ได้หรือไม่? (ปัจจุบัน predicate นี้กว้างเกินและจะ tolerate anchorless ที่ Mirror หาย)
- **Q-6 (Bounds mismatch policy):** ถ้า Mirror schema 1 (ไม่มี bounds) เจอ canonical ที่ bounds ต่างจากค่า default → ถือเป็น `REPAIRABLE` (เขียนทับด้วย schema 2) หรือ fail closed?
- **Q-7 (mirror absent จาก GV หมดอายุ 4 สัปดาห์):** ถือเป็น normal path ที่ต้องซ่อมเงียบ ๆ หรือต้องแจ้งเตือนผู้ใช้?

---

## 12. แยก Confirmed Facts vs Assumptions

**Confirmed (ตรวจจาก source ในรอบนี้):**
- Mirror = Terminal Global Variables; ไม่มีไฟล์/atomic replace (`GridPersistence.mqh` ทั้งไฟล์)
- `GlobalVariablesFlush()` คืน `void`, ไม่มีการตรวจผลในโค้ด (line 101, 134, 221, 259)
- `STGKGridInstanceData` ไม่มี bounds/epoch/reset key (`GridTypes.mqh:166–186`)
- `Restore()` บังคับ `schema == 1` (line ~146)
- ไม่มี production writer ของ Mirror (มีแต่ `CTGKGridLifecycle::SaveCurrentState`, ซึ่งไม่ถูก wire)
- `ValidateLifecycleMirror()` มีอยู่และบังคับกฎ 4–9 (§2.4)
- `TryGetPersistedConfig` ปฏิเสธ `level_count <= 1` (line 3984) → anchorless อ่านไม่ได้
- `Run()` ถูกเรียกครั้งเดียวใน `OnInit`; `RECOVERY_ERROR` → `INIT_FAILED`; `RunRuntimeCycle` gate ด้วย `g_runtime_ready` (`TGK_GridV1.mq5` ~153, ~172, ~300)
- Exemption ปัจจุบันเช็ค `fixed_lot_migration_key == "-"` (`GridBootstrapRecovery.mqh:603`)
- ไม่มี caller ของ `Rotate()`/`NeedsRotation()` ใน production (จากรายงานรอบก่อน — ยังคงจริง)

**Assumption (ยังไม่ได้ยืนยัน/ต้อง CTO ยืนยัน):**
- สมมติว่าไม่มีระบบภายนอกเขียน GV namespace นี้ (ยกเว้น `CTGKGridLifecycle` ที่ยังไม่ wire)
- สมมติว่า EA รัน single-threaded serialized ต่อ instance → ไม่มี write race ระหว่าง repair กับ reset
- ยังไม่ทดสอบพฤติกรรมจริงของ terminal เมื่อ crash ระดับ OS ระหว่าง `GlobalVariablesFlush()` (อ้างอิงเอกสาร MT5 เท่านั้น)
- ยังไม่ยืนยันว่า `GlobalVariableSet` คืน 0 เมื่อดิสก์เต็ม (สมมติว่าล้มเหลว detectable ตาม API doc)

---

## 13. ลำดับงานที่เสนอ (หลัง Gate C)

1. `TryGetAnchorlessConfig` + `HasCommittedModeReset` ใน reducer (read-only) — ปลดล็อก FB-3
2. Mirror schema 2 + `Restore()` legacy branch + `SaveIfChanged` + `Verify` (`GridPersistence.mqh`, `GridTypes.mqh`)
3. แยก `ENUM_TGK_GRID_MIRROR_VERDICT` จาก `ValidateLifecycleMirror()`
4. `RepairLifecycleMirror()` + `WAIT_MIRROR_REPAIR` + stage + `StatusText`/`StageText` (FB-5)
5. เปลี่ยน exemption predicate เป็น reset-history based
6. EA wiring: `INIT_SUCCEEDED` สำหรับ `WAIT_MIRROR_REPAIR` + repair path นอก `g_runtime_ready` (FB-4)
7. Test seam `SetMirrorSaveFailureForTest` + MT-1…MT-8
8. Compile gate `0 errors, 0 warnings` (ตามข้อจำกัดของรอบ implement)

ห้ามเริ่มข้อใดก่อน CTO อนุมัติ Gate C และตอบ Q-1…Q-7
