# WP-06D — Technical Design Proposal: Mode Reset (D-06D-01)

สถานะ: **Revision 2 — Proposal สำหรับ CTO Review; ยังไม่ implement และยังไม่แก้ Canonical Schema / Record Type / Test ใด ๆ**
วันที่: 2026-12-04 (Rev 1: 2026-12-04)
ผู้จัดทำ: Freebuff (Implementer)
เอกสารอ้างอิง: `SPEC.md`, `TEST_PLAN.md`, `IMPLEMENTATION_REPORT.md` (โฟลเดอร์เดียวกัน), `WP-06_DECISIONS.md` (D-06-03 / D-06-04 / D-06-08 / D-06-09 / D-06-11 / D-06-12)

---

## 0. สรุปการแก้ไขจาก Revision 1

| # | หัวข้อ | Rev 1 | Rev 2 |
|---|---|---|---|
| R1 | ขอบเขต config ที่ commit | Mode + Step + Bounds (กำกวมว่า lot ด้วยหรือไม่) | **PO ตัดสินแล้ว**: Mode + Step + Upper + Lower เป็น atomic transition เดียว; FixedLot ไม่เปลี่ยน (§1) |
| R2 | Epoch ของ `ANCHOR_BOOTSTRAP` | N+1 → N+2 | **ไม่ advance epoch** — เป็น structural transition ภายใน epoch เดียวกัน; record ที่ advance epoch มีเพียงตัวที่เปลี่ยน config เท่านั้น (§4) |
| R3 | Initial Intent v5 | เสนอ v5 + `source` แต่ไม่ระบุกลไก persistence ของ epoch | ระบุชัด: epoch อยู่ในฟิลด์ที่มีอยู่แล้วของ `ENTRY_INTENT` (index 9); v5 เติม `source` ต่อท้าย; snapshot ไม่ต้องเพิ่มคอลัมน์เพราะ source infer ได้ (§5) |
| R4 | Canonical commit → Lifecycle mirror | ถือว่า mirror ถูกเขียนอยู่แล้ว | **ตรวจโค้ดแล้วไม่จริง**: production ไม่มีตัวเขียน mirror และไม่มีโค้ด append `RESET_COMMITTED`; กำหนดลำดับ durable ใหม่ + นิยาม authority (§6) |
| R5 | Anchorless restart | ระบุหลักการ | ระบุสถานะ bootstrap/EA/coordinator/initial-entry ที่แน่นอน + จุดที่ห้ามเรียก hydration/WP-05C (§7) |
| R6 | Integration points | ระบุชื่อคลาสกว้าง ๆ | ระบุไฟล์/ฟังก์ชันจริง รวมถึงข้อเท็จจริงว่า `CTGKGridLifecycle` / `CTGKGridStateMachine` / `CTGKGridRuntimeOrchestrator` **ไม่ถูก wire เข้า production** (§8) |
| R7 | Tests | D-19…D-31 | D-19…D-31 แก้ตาม design ใหม่ + D-32…D-40 สำหรับ crash boundary / atomicity / replay (§10) |

---

## 1. PO Decision — Atomic Configuration Change

### 1.1 คำตัดสิน

Mode Reset ต้องเปลี่ยนค่าต่อไปนี้ **พร้อมกันเป็น configuration transition เดียว**:

- GridMode
- GridStep
- Upper Bound
- Lower Bound

**FixedLot ไม่เปลี่ยน**

ระบบต้องไม่เปิดเผยสถานะเทรดระดับกลางที่ "Mode ใหม่ทำงานแล้วแต่ยังใช้ Step/Bounds เก่า" หรือกลับกัน

### 1.2 ผลบังคับต่อ canonical model

1. การเปลี่ยน Mode ต้องเป็น **record เดียว** ที่บรรทุกค่า config ทั้งสี่ค่า และถูก apply แบบ all-or-nothing หลัง validation ครบ (Reducer ไม่มีทาง publish บางส่วน เพราะ mutate หลังผ่านทุกเงื่อนไขเท่านั้น)
2. ต้องมีเพียง **หนึ่ง** การ advance Config Epoch ต่อ Mode Reset หนึ่งครั้ง (ที่ record commit) — ไม่ใช่สองครั้ง
3. `ANCHOR_BOOTSTRAP` จึง **ห้าม** มีความหมายว่าเปลี่ยน config; มันสร้าง Anchor/Geometry ให้ config ที่ commit ไปแล้วเท่านั้น (ดู §4)
4. ระหว่าง `ANCHORLESS` ทุก consumer ต้องอ่าน config จาก canonical projection **เท่านั้น** — ห้ามอ่านจาก EA Inputs (Inputs เป็นเพียง "คำขอ" ที่ `DetectPendingInputChange` ใช้เทียบ)

### 1.3 Workflow ที่ PO กำหนด → เจ้าของงานแต่ละขั้น

| ขั้น | ความหมาย | เจ้าของ (component) |
|---|---|---|
| 1. หยุด entry ใหม่ | ปิด gate ทันทีที่รับรู้ reset request | EA worker (`block_new_entries`) + `CTGKGridNormalEntryRuntime::RunCycle()` |
| 2. ปิด Position ที่เป็นของ Instance นี้ | bounded close ต่อ Position Identifier | `CTGKGridModeResetOrchestrator` + `ITGKGridPositionOperationsPort::ClosePosition()` |
| 3. พิสูจน์ว่า flat | Complete/Stable snapshot + canonical mapping ว่าง | `CTGKGridOpenPositionAcquirer` + Reducer projection |
| 4. commit Mode + Step + Bounds พร้อมกัน | durable append → publish | `CTGKGridEntryMappingSnapshotStorage::Append()` → `CTGKGridEntryMappingReducer::ApplyCommittedRecord()` |
| 5. เข้า `WAIT_INITIAL_ENTRY` | anchorless runtime state | `CTGKGridBootstrapRecovery` (status ใหม่) + EA |
| 6. รอ first valid new-mode Initial Entry fill | Initial Intent `POST_RESET` | `CTGKGridInitialEntryRuntime` (mode ใหม่) |
| 7. ใช้ fill price จริงเป็น Anchor | Deal VWAP | `ApplyAnchorBootstrap()` |
| 8. Bootstrap geometry ด้วย config ที่ commit แล้ว | `TGKGridComputeLevelCounts` + `TGKGridBuildLevelPrices` จาก canonical | `ApplyAnchorBootstrap()` + `HydrateRuntimeState()` + WP-05C |

Step Reset **ไม่เปลี่ยนพฤติกรรม**: ยังใช้ `RESET_COMMITTED`, ยังคง Anchor เดิม, ยัง rebuild geometry (ดู §3.6).

---

## 2. Architecture และ State Transitions

### 2.1 Component map (production จริง ณ วันนี้)

```
TGK_GridV1.mq5  (serialized worker: OnTick/OnTimer → RunRuntimeCycle)
  ├─ CTGKGridBootstrapRecovery        อ่าน canonical + mirror, hydration, WP-05C gate
  │    ├─ CTGKGridEntryMappingSnapshotStorage   (Snapshot + Journal = authority)
  │    ├─ CTGKGridEntryMappingReducer           (deterministic apply)
  │    ├─ CTGKGridLevelRuntimeCoordinator       (runtime geometry / restore status)
  │    ├─ CTGKGridOpenPositionAcquirer          (Complete/Stable account snapshot)
  │    ├─ CTGKGridOpenPositionReconciliation    (WP-05C)
  │    └─ CTGKGridPersistence                   อ่าน mirror เท่านั้น
  ├─ CTGKGridEntryDealCorrelator      WP-06B deal evidence
  ├─ CTGKGridInitialEntryRuntime      WP-06C.1 (+ POST_RESET mode ใหม่)
  ├─ CTGKGridNormalEntryRuntime       WP-06C.2
  └─ CTGKGridPositionTpManager        WP-06D TP (implement แล้ว)

ไม่ได้ถูก wire เข้า production (มีแต่ test):
  CTGKGridLifecycle, CTGKGridStateMachine, CTGKGridRuntimeOrchestrator
```

**หลักฐาน**: `grep -rln "CTGKGridPersistence" Include Experts` → production มีเพียง `GridBootstrapRecovery.mqh` ที่เรียก `Initialize/HasSnapshot/Restore` (อ่าน) ไม่มีการเรียก `Save()`; `CTGKGridLifecycle`/`CTGKGridRuntimeOrchestrator` ถูกอ้างถึงเฉพาะใน `Experts/TGK/Tests/Grids/*`.

ผลคือ Lifecycle mirror ใน production **ว่างเสมอ** และ `ValidateLifecycleMirror()` คืน `false` พร้อม `m_lifecycle_mirror_absent = true` ซึ่ง `Run()` ยอมรับได้เฉพาะเมื่อ `fixed_lot_migration_key == "-"` (bootstrap origin) เท่านั้น — ต้องขยายกฎนี้ (§6.4)

### 2.2 Canonical state transitions

```
                 epoch 0 (PRE_CONFIG, ไม่มี config)
                        │  INITIAL_BOOTSTRAP (type 9)  [มีอยู่แล้ว]
                        ▼
        ANCHORED  epoch = 1,  has_anchor = true
                        │
        ┌───────────────┴─────────────────────────────┐
        │ RESET_COMMITTED (type 5, Step/Bounds reset) │ MODE_RESET_COMMITTED (type 10)
        │ epoch N → N+1, คง Anchor เดิม               │ epoch N → N+1, mode ใหม่, **ไม่มี Anchor**
        ▼                                             ▼
   ANCHORED epoch N+1                          ANCHORLESS epoch N+1
   (geometry rebuild รอบเดียวกัน)                       │ ANCHOR_BOOTSTRAP (type 11)
                                                        │ **epoch คงที่ N+1**
                                                        ▼
                                                 ANCHORED epoch N+1
```

### 2.3 ตาราง transition + invariant

| จาก | record | ถึง | invariant บังคับ |
|---|---|---|---|
| PRE_CONFIG (0) | `INITIAL_BOOTSTRAP` (9) | ANCHORED (1) | ไม่เปลี่ยน (WP-06C.1) |
| ANCHORED (N) | `RESET_COMMITTED` (5) | ANCHORED (N+1) | anchor>0, geometry คำนวณใหม่ทันที, mappings ว่าง |
| ANCHORED (N) | `MODE_RESET_COMMITTED` (10) | ANCHORLESS (N+1) | mode ต่าง, step/bounds ใหม่ผ่านกติกา, flat proof, level_count=0, anchor=0 |
| ANCHORLESS (N+1) | `ANCHOR_BOOTSTRAP` (11) | ANCHORED (N+1) | config ในเรกคอร์ด = canonical ทุกค่า, anchor = Deal VWAP, geometry จาก config นั้น |
| ANCHORLESS | `RESET_COMMITTED` / `MODE_RESET_COMMITTED` | — | **reject** (ไม่มี anchor ให้ rebuild; ต้อง bootstrap ก่อน) |
| ANCHORED | `ANCHOR_BOOTSTRAP` | — | **reject** (`has_anchor == true`) |
| PRE_CONFIG (0) | `MODE_RESET_COMMITTED` | — | **reject** (ไม่มี config ให้เปลี่ยน) |

### 2.4 EA runtime state (หลังเพิ่ม)

```
BOOTSTRAP ─┬─ READY ─────────────────────── ACTIVE / normal entry
           ├─ WAIT_INITIAL_ENTRY (epoch 0)  initial entry FRESH
           ├─ WAIT_ANCHOR_BOOTSTRAP (epoch>0, anchorless)  initial entry POST_RESET   ← ใหม่
           └─ RECOVERY_ERROR                gate ปิดทั้งหมด
```

---

## 3. Canonical Record Definitions และ Payload Requirements

### 3.1 Enum + Journal schema

```cpp
// Include/BotTrade/Grid/GridEntryMappingStorage.mqh
TGK_GRID_MAPPING_RECORD_MODE_RESET_COMMITTED = 10,   // journal schema 5
TGK_GRID_MAPPING_RECORD_ANCHOR_BOOTSTRAP    = 11     // journal schema 5
```

- คงเลข 1–9 เดิมทั้งหมด (ห้าม renumber)
- `TGK_GRID_ENTRY_MAPPING_SCHEMA_VERSION` 4 → **5**; reader รับ {1,2,3,4,5}; writer เขียน 5
- record 10/11 ถูก reject เมื่อ envelope schema < 5 และ reject schema > 5 (รูปแบบเดียวกับที่ WP-06A ทำกับ type 6 / schema 2)
- envelope `TGKJ|<schema>|<sequence>|<record_type>|<hex payload>|<checksum>` ไม่เปลี่ยน

### 3.2 Record 10 — `MODE_RESET_COMMITTED`

```
v1|MODE_RESET_COMMITTED|<config_epoch>|<MODE>|<grid_step>|<lower_bound>|<upper_bound>|<mode_reset_key>|<instance_id>
```

9 ฟิลด์ (index 0..8):

| idx | field | ตัวอย่าง | กติกา |
|---|---|---|---|
| 0 | version | `v1` | = `TGK_GRID_MAPPING_PAYLOAD_VERSION` |
| 1 | record | `MODE_RESET_COMMITTED` | literal |
| 2 | config_epoch | `2` | positive long, **ต้องเท่ากับ `m_config_epoch + 1`** |
| 3 | mode | `SELL` | `BUY`/`SELL`, **ต้องต่างจาก `m_mode`** (OQ-D2) |
| 4 | grid_step | `5.0000000000000000` | positive, finite |
| 5 | lower_bound | `3980.0` | positive, finite |
| 6 | upper_bound | `4020.0` | positive, finite, `lower < upper`, `upper-lower >= step` |
| 7 | mode_reset_key | `MR_I7f3a2_730002_1_2` | token (ผ่าน `IsToken()`), deterministic |
| 8 | instance_id | `I7f3a2…` | ต้องเท่ากับ `m_instance_id` |

**หมายเหตุสำคัญเรื่อง `mode_reset_key`**: `IsToken()` ของ Reducer อนุญาตเฉพาะ `A–Z a–z 0–9 _ -` จึง **ห้าม**ใช้ `:` หรือ `>` (ข้อผิดพลาดที่พบใน Rev 1) รูปแบบที่ใช้ได้:

```
TGKGridModeResetKey(instance_id, magic, from_epoch)
  = "MR_" + instance_id + "_" + magic + "_" + from_epoch + "_" + (from_epoch + 1)
```

parse จากทางขวา (suffix เป็นตัวเลขล้วน 3 กลุ่ม) แล้วยืนยันว่า remainder == `m_instance_id` และ `magic` ตรง — แบบเดียวกับ `TGKGridParseFixedLotMigrationKey()`

**FixedLot ไม่อยู่ใน payload** ตาม PO decision

#### Validation (ทุกข้อก่อน mutate; ล้มเหลวข้อใดข้อหนึ่ง = ไม่มี state เปลี่ยน)

1. Reducer initialized, `!m_failed`, `m_recovery_status == NORMAL`
2. split ได้ 9 ฟิลด์; version/record literal ถูก
3. `m_config_epoch > 0` และ `config_epoch == m_config_epoch + 1`
4. `mode ∈ {BUY,SELL}` และ `mode != m_mode`
5. `grid_step > 0`, `lower > 0`, `upper > 0`, `lower < upper`, `upper - lower >= grid_step` (ยังคำนวณ level counts ไม่ได้เพราะไม่มี Anchor)
6. `instance_id == m_instance_id`
7. **Flat proof ที่ canonical**: `ArraySize(m_positions) == 0`, `!HasUnresolvedRequestInternal()`, `ArraySize(m_deals) == 0`, `m_anchor_price > 0`, `m_level_count > 1`
8. Fixed Lot: `m_has_fixed_lot` ต้องเป็น `true` และ normalize ผ่าน (ไม่เปลี่ยนค่า) — Mode Reset บน instance ที่ยังไม่ migrate lot = reject
9. `mode_reset_key` ตรงกับค่าที่คำนวณได้จาก `(m_instance_id, m_magic_number, m_config_epoch)` และไม่ชนกับ key ที่บันทึกไว้ (`m_mode_reset_key` เดิมต่างกัน)

#### ผลลัพธ์หลัง apply

| field | ก่อน | หลัง |
|---|---|---|
| `m_config_epoch` | N | **N+1** |
| `m_mode` | `BUY` | `SELL` |
| `m_grid_step` / `m_lower_bound` / `m_upper_bound` | เดิม | ใหม่ (atomic พร้อม mode) |
| `m_anchor_price` | > 0 | **0.0** |
| `m_has_anchor` (ใหม่) | `true` | **`false`** |
| `m_level_count` | > 1 | **0** |
| `m_lower_level_count` / `m_upper_level_count` | > 0 | **0** |
| `m_levels[]` | N-1 แถว | **ว่าง** |
| `m_requests[]` / `m_positions[]` / `m_deals[]` | ว่าง (บังคับข้อ 7) | ว่าง |
| `m_anchor_state` | `ACTIVE` | `TGK_GRID_LEVEL_READY` (ไม่ถูกใช้เพราะ `has_anchor=false`) |
| `m_has_fixed_lot` / `m_fixed_lot` / `m_fixed_lot_migration_key` | เดิม | **คงเดิม** |
| `m_mode_reset_key` (ใหม่) | `"-"` หรือ key เก่า | key ของ record นี้ |

### 3.3 Record 11 — `ANCHOR_BOOTSTRAP`

```
v1|ANCHOR_BOOTSTRAP|<request_id>|<symbol>|<magic>|<MODE>|<lower>|<upper>|<step>|<fixed_lot>|<anchor>|<level_count>|<order_ticket>|<position_identifier>|<position_ticket>|<deal_count>|<aggregate_volume>|<vwap>|<config_epoch>|<instance_id>
```

20 ฟิลด์ — โครงเดียวกับ `INITIAL_BOOTSTRAP` v1 ทุกตำแหน่ง (reuse validator ได้) แต่ **ความหมายของ `config_epoch` ต่างกัน**: ที่นี่คือ **epoch ที่ commit แล้ว = N+1 (ไม่ใช่ N+2)**

#### Validation (ต่างจาก `ApplyInitialBootstrap`)

เหมือน `ApplyInitialBootstrap` ทุกข้อ ยกเว้น:

| เงื่อนไข | ค่าใหม่ |
|---|---|
| ก่อน apply | `m_config_epoch > 0` และ **`m_has_anchor == false`** |
| `ArraySize(m_levels)` | ต้อง 0 |
| `ArraySize(m_positions)` | ต้อง 0 |
| `ArraySize(m_requests)` | ต้อง 1 และเป็น Initial Request ของ epoch นี้ |
| `config_epoch` ใน payload | **ต้องเท่ากับ `m_config_epoch`** (ไม่ advance) |
| Request | `request_type == INITIAL_ENTRY`, `target_kind == ANCHOR`, `request.config_epoch == m_config_epoch`, `has_initial_config`, accepted outcome, `order_finalized`, `!no_fill` |
| Config ใน record | mode/step/bounds/**fixed_lot** ต้องเท่ากับ canonical projection ทุกค่า (payload ≠ captured-Inputs) |
| Anchor | `|anchor − vwap| <= 0.5 tick`; อยู่ใน Bounds (D-06-09) |
| Geometry | `TGKGridComputeLevelCounts` + `TGKGridBuildLevelPrices` จาก anchor และ step ที่ commit; `level_states` จาก `TGKGridInitialLevelState(mode, price, anchor)` |
| Level/Position tag | `config_epoch = m_config_epoch` (เท่า config ที่ commit) |

#### ผลลัพธ์หลัง apply

`m_has_anchor = true`, `m_anchor_price = anchor`, `m_level_count = level_count`, `m_levels[]` ตาม geometry, Anchor Mapping 1 รายการ `config_epoch = m_config_epoch`, `m_anchor_state = ACTIVE`, request ถูกปิดเป็น resolved; **`m_config_epoch` ไม่เปลี่ยน**, `m_mode_reset_key` คงไว้เพื่อ audit, `m_fixed_lot*` คงเดิม

หลัง apply แล้ว projection **เหมือน ANCHORED ปกติทุกประการ** → hydration / WP-05C / normal entry ใช้ path เดิม

### 3.4 STATE payload v6

writer ปัจจุบัน = `TGK_GRID_MAPPING_STATE_INITIAL_PAYLOAD_VERSION` (`"v5"`) มี **21 header fields** (0..20: version, `STATE`, symbol, magic, instance, last_seq, epoch, mode, step, lower, upper, anchor, level_count, request_count, deal_count, position_count, level_state_count, anchor_state, has_fixed_lot, fixed_lot, migration_key) ตามด้วย typed records `R/D/P/L`

เสนอ **`TGK_GRID_MAPPING_STATE_MODE_RESET_PAYLOAD_VERSION "v6"`** = 21 + 2 = **23 header fields**

| idx | field | กติกา |
|---|---|---|
| 21 | `has_anchor` | `0`/`1` |
| 22 | `mode_reset_key` | token หรือ `-` |

| ค่า | กติกาความสอดคล้อง |
|---|---|
| `has_anchor = 1` | `anchor > 0`, `level_count > 1`, `level_state_count == level_count - 1` |
| `has_anchor = 0` | `anchor == 0`, `level_count == 0`, `level_state_count == 0`, `position_count == 0`, `mode_reset_key != "-"`, `epoch > 0` |

- Reader รับ v1…v6; v1–v5 **infer** `has_anchor = (anchor > 0)`, `mode_reset_key = "-"` → snapshot เก่าอ่านได้ ไม่ต้อง migrate
- Writer เขียน v6 เสมอเมื่อมี mutation ถัดไป (รวมถึง instance ที่ยังไม่เคย Mode reset — ค่า `has_anchor=1`, `mode_reset_key="-"`)
- `ExportSnapshot()` guard ปัจจุบัน `(m_config_epoch > 0 && level_state_count != m_level_count - 1)` จะทำให้ anchorless export ไม่ได้ → ต้องเปลี่ยนเป็นสองกิ่ง (มี anchor / ไม่มี anchor) ตามตารางข้างบน
- Rotation/Compaction ต้อง preserve `mode_reset_key` ผ่าน STATE (ไม่ใช่ผ่าน record) เหมือน `fixed_lot_migration_key`

### 3.5 Projection API

```cpp
struct STGKGridPersistedConfigProjection
{
  // …ของเดิม…
  bool   has_anchor;        // ใหม่
  string mode_reset_key;    // ใหม่
};
```

`TryGetPersistedConfig()` แยกสองโหมด:

| โหมด | เงื่อนไข |
|---|---|
| Anchored (เดิม) | `epoch > 0`, `level_count > 1`, `ArraySize(m_levels) == level_count-1`, `lower <= anchor <= upper`, step/bounds valid |
| **Anchorless (ใหม่)** | `epoch > 0`, `m_anchor_price == 0`, `m_level_count == 0`, `ArraySize(m_levels) == 0`, `ArraySize(m_positions) == 0`, step/bounds valid, `has_fixed_lot == true`, `mode_reset_key` เป็น token ที่ parse ได้ |

เพิ่ม:
```cpp
bool TryGetAnchorProjection(bool &has_anchor, double &anchor_price, long &config_epoch);
```
`TryGetAnchorState()` **คง signature** แต่ต้องคืน `false` เมื่อ `m_has_anchor == false` (fail closed; callers เดิมที่ถือ `false` = unhealthy ต้องแยกด้วย `TryGetAnchorProjection()`)

### 3.6 Step Reset (`RESET_COMMITTED`) — ไม่เปลี่ยน

- ยังบังคับ `anchor > 0`, `level_count > 1`, geometry คำนวณทันทีใน record เดียว, epoch advance N→N+1 (เพราะ Step/Bounds เป็น config)
- เพิ่มเพียง: ต้อง **reject** เมื่อ `m_has_anchor == false` (anchorless ต้อง bootstrap ก่อน) และต้อง maintain `m_mode_reset_key` เดิม (audit ไม่ถูกล้าง)
- เหตุผลที่ยกเว้นขั้นตอน close→prove-flat→re-Initial Entry: Step reset ไม่เปลี่ยนทิศทางการเทรดและไม่ทำให้ Anchor เดิมผิดความหมาย (SPEC §1.9)

---

## 4. Epoch Semantics และ Idempotency (DR-01)

### 4.1 นิยาม

> **Config Epoch = เวอร์ชันของ configuration ที่ถูก commit** (mode + step + lower + upper + fixed_lot projection) ไม่ใช่ตัวนับเหตุการณ์

ข้อสรุปที่ตามมาโดยตรง: record ที่ **ไม่เปลี่ยนค่า config** ต้องไม่ advance epoch

### 4.2 ข้อเสนอ: `ANCHOR_BOOTSTRAP` **ไม่** advance epoch

| คำถาม CTO | คำตอบ |
|---|---|
| ควร/ไม่ควร advance? | **ไม่ควร** — epoch คงที่ N+1 |
| เป็น transition ประเภทใด? | **Runtime/structural transition** (การเกิด Anchor + Geometry) ไม่ใช่ configuration transition |
| ผลต่อ Request / Mapping / Level / Position State | ทั้งหมดถูก tag ด้วย `config_epoch = N+1` **ก่อนและหลัง** เหมือนกัน; สิ่งที่เปลี่ยนคือ `has_anchor`, `anchor_price`, `anchor_state`, จำนวน level rows, และการมีอยู่ของ Anchor mapping เท่านั้น |
| รับประกันว่า Anchor ใหม่เป็นของ config ที่ commit แล้วอย่างไร | (1) Initial Intent `POST_RESET` ถูกสร้างจาก canonical projection และบรรทุก `config_epoch = N+1` + captured config ที่ต้องเท่ากับ canonical; (2) `ApplyAnchorBootstrap` ปฏิเสธถ้า `request.config_epoch != m_config_epoch`; (3) ปฏิเสธถ้า config ในเรกคอร์ดไม่เท่า canonical ทุกค่า; (4) ปฏิเสธถ้า mode ไม่ตรง; (5) ปฏิเสธถ้า `has_anchor == true` อยู่แล้ว |
| duplicate/replay | §4.4 |

### 4.3 เหตุผลเชิงออกแบบ (ทำไมไม่ N+2)

1. **Config identity ต้องนิ่งตลอดอายุของ config หนึ่งชุด** — TP target, level tagging, mapping tagging, และ `FindLevel()` ล้วนกรองด้วย `m_config_epoch` ถ้า anchor เปลี่ยน epoch กลางคัน geometry ที่เพิ่งสร้างจะถูก tag ด้วย epoch ที่ไม่มี config record ใดรองรับ (config ถูก commit ที่ N+1)
2. **N+2 จะกลายเป็น "configuration ที่ไม่มีอยู่"** — ไม่มี record ใดเปลี่ยน config จาก N+1 เป็น N+2; epoch จะกลายเป็นตัวนับเหตุการณ์ ซึ่งขัดกับ §4.1 และจะทำให้การ audit "config นี้มาจาก decision ใด" ทำไม่ได้
3. **Fresh bootstrap ไม่ใช่ precedent ที่ขัดกัน** — ที่นั่น epoch 0 คือ `PRE_CONFIG` (ยังไม่มี configuration) การ 0→1 คือ **การสร้าง configuration ครั้งแรก** ไม่ใช่ "anchor event" บันทัดฐานนี้จึงไม่สนับสนุนให้ anchor event บน config ที่มีอยู่แล้ว advance epoch
4. **Idempotency ง่ายกว่า** — replay ของ bootstrap บน epoch เดียวกันถูกปฏิเสธด้วยเงื่อนไข `!m_has_anchor` แบบ deterministic; ถ้า advance epoch การ replay จะขึ้นกับ "epoch ปัจจุบันเท่าไร" ซึ่งเปราะกว่า
5. **Step reset ยัง advance** เพราะมันเปลี่ยน Step/Bounds จริง — สอดคล้องกับนิยาม ไม่ใช่ข้อยกเว้น

### 4.4 Idempotency / conflict rules

| สถานการณ์ | พฤติกรรม |
|---|---|
| replay record เดิมด้วย sequence เดิม (หลัง crash ก่อน publish) | `ApplyRecord` ตรวจ `sequence != m_last_sequence + 1` → reject; `ReplayDurableState()`/`Run()` rebuild จาก Snapshot+Journal แล้วได้ผลเท่าเดิม (idempotent ที่ระดับ storage) |
| record 10 ถูก apply แล้ว แล้วเจอ record 10 ที่มี `mode_reset_key` เดิมแต่ epoch/mode ต่าง | `RECOVERY_ERROR` (fail closed) — key collision = ประวัติขัดกัน |
| record 10 ซ้ำด้วย content เดิมแต่ sequence ใหม่ (journal corruption / double commit) | reject (`m_has_anchor == true` หลังตัวแรก, `mode == m_mode` แล้ว) → replay ล้ม → `RECOVERY_ERROR` |
| record 11 ซ้ำหลัง apply สำเร็จ (sequence ใหม่) | reject (`m_has_anchor == true`) → `RECOVERY_ERROR`; ไม่มี mapping/level ถูกเขียนทับ |
| record 11 มาสองตัวในไฟล์เดียว (คนละ request) | ตัวที่สอง reject ด้วยเหตุผลเดียวกัน |
| `mode_reset_key` ที่ parse ไม่ได้ / ไม่ตรง formula | reject ทันที (ไม่ถือเป็น conflict ของประวัติ แต่เป็น payload เสีย) |
| พยายามย้อน epoch (payload epoch <= m_config_epoch) | reject ทุกกรณี (D-06-04) |

**หลักที่ต้องคงไว้**: ไม่มี compensating record, ไม่มี epoch rollback; recovery = replay เข้า Reducer ใหม่จาก Snapshot + Journal เดิม

---

## 5. Initial Intent v5 — Lifecycle และ Recovery (DR-02)

### 5.1 Payload และการ persist

`ENTRY_INTENT` v4 ปัจจุบัน (17 ฟิลด์) มีฟิลด์ `config_epoch` อยู่แล้วที่ **index 9** (hardcode `0`) และ `request_time_ms` ที่ index 12

```
v5|ENTRY_INTENT|<request_id>|<symbol>|<magic>|<MODE>|ANCHOR|-1|<lot>|<config_epoch>|<instance_id>|INITIAL_ENTRY|<request_time_ms>|<upper>|<lower>|<step>|<lot>|<source>
```

18 ฟิลด์ = v4 + `source` ต่อท้าย

| ต้องการจาก CTO | คำตอบ |
|---|---|
| Source ถูก persist อย่างไร | token `FRESH` / `POST_RESET` ที่ **index 17** ของ payload; ตรวจด้วย `IsToken()` |
| Config Epoch ถูก persist/validate อย่างไร | ฟิลด์ **index 9** ของ payload (positive long สำหรับ POST_RESET, `0` สำหรับ FRESH); Reducer เก็บลง `m_requests[].config_epoch` และ STATE v6 persist ฟิลด์นี้ใน row `R` อยู่แล้ว (index 5 ของ row) → **ไม่ต้องเพิ่มคอลัมน์ snapshot**; **source ไม่ต้องเพิ่มคอลัมน์เช่นกัน** เพราะ infer ได้: `config_epoch == 0 → FRESH`, `> 0 → POST_RESET` |
| `INITIAL_ENTRY_RESOLVED` เมื่อ epoch ≠ 0 | ต้องแก้ `ApplyInitialEntryResolved()`: ปัจจุบันบังคับ `m_config_epoch == PRE_CONFIG` และ `ArraySize(m_levels) == 0 && ArraySize(m_positions) == 0` → ผ่อนเป็น "allowed เมื่อ (a) epoch == 0 หรือ (b) **anchorless** และ `request.config_epoch == m_config_epoch`"; ต้องไม่ล้าง config/levels/mapping (ไม่มีอยู่แล้ว) และยังบังคับ `ArraySize(m_requests) == 1` + ไม่มี deal ของ request นั้น |
| rejected/failed/no-fill resolve อย่างไร | ดู §5.3 |
| restart ตัดสิน pending vs resolved อย่างไร | จาก **canonical projection เท่านั้น** (ไม่ใช่ memory): ดู §5.4 |
| ป้องกัน duplicate หลัง restart อย่างไร | §5.5 |
| POST_RESET ต่างจาก FRESH อย่างไร | §5.6 |

### 5.2 Validation matrix

| เงื่อนไข | FRESH (v4/v5) | POST_RESET (v5) |
|---|---|---|
| `m_config_epoch` | ต้อง `0` (PRE_CONFIG) | ต้อง `> 0` และ **anchorless** |
| payload `config_epoch` | `0` | `== m_config_epoch` |
| config ใน payload | captured Inputs — ยอมรับได้ | **ต้องเท่ากับ canonical projection** (mode/step/lower/upper/fixed_lot) |
| `m_levels` / `m_positions` / `m_deals` | ต้องว่าง | ต้องว่าง |
| `m_anchor_state` | READY | READY |
| Fixed Lot | จาก payload | ต้องเท่า `m_fixed_lot` (payload ยังบรรทุกไว้เพื่อ symmetry) |
| Field 9 กับ `fields[offset+7]` | v4 บังคับคู่กันเป็น `0` | ต้องเท่ากันทั้งคู่ที่ `m_config_epoch` |
| FRESH บน instance ที่มี config | reject | — |
| POST_RESET บน instance ที่ anchored | reject | reject (`has_anchor == true`) |

### 5.3 Rejected / failed / no-fill resolution

| กรณี | หลักฐาน canonical | ผลลัพธ์ |
|---|---|---|
| Adapter ปฏิเสธคำขอ (FAILED / REJECTED / MARKET_CLOSED) | `EXECUTION_RESULT` ที่ outcome ไม่ accepted | status `BLOCKED`; request ยัง `unresolved`; **ห้ามส่งคำขอใหม่** — ต้องมี explicit recovery (เหมือน WP-06C.1 เดิม) |
| Accepted แต่ไม่มี Order Ticket / ไม่ finalized | intent + accepted result | `REQUEST_UNRESOLVED` → ต้องรอ WP-06B finalization; ไม่ส่งซ้ำ |
| Finalized = **no-fill** | `order_finalized && no_fill` | `RESOLUTION_PENDING` → append `INITIAL_ENTRY_RESOLVED` → `NO_FILL_RESOLVED`; **epoch ไม่เปลี่ยน**; รอบถัดไปกลับเป็น `IDLE` ที่ epoch เดิม เพื่อรอ quote ใหม่ใน Bounds |
| Finalized = fill แต่ Position ไม่ครบ/ไม่ตรง | `FILL_PENDING` | `BootstrapInitialFill()` ตรวจ snapshot: ไม่ครบ = `RECOVERY_ERROR` (fail closed, ไม่ปิด/ไม่แก้ Position) |
| Fill นอก Bounds (D-06-09) | fill evidence | `RECOVERY_ERROR`; ไม่เลื่อน Bounds, ไม่ close |

### 5.4 Restart recovery decision table (anchorless epoch N+1)

| canonical state | การตัดสิน |
|---|---|
| ไม่มี request ของ epoch นี้ | `IDLE` → รอ quote ส่ง Intent ใหม่ (ครั้งแรกของ epoch นี้) |
| มี request, `unresolved == true`, ไม่มี `EXECUTION_RESULT` | `RECOVERY_ERROR` (ambiguous dispatch — อาจส่งไปแล้ว) |
| มี request + accepted result, ยังไม่ finalized | `REQUEST_UNRESOLVED` |
| มี request + finalized + `no_fill` | `RESOLUTION_PENDING` → resolve |
| มี request + finalized + fill | `FILL_PENDING` → bootstrap |
| `has_anchor == true` | ไม่ใช่ anchorless แล้ว → bootstrap status = READY, ไม่เริ่ม Initial Entry |

ทั้งหมดอ่านจาก Reducer ที่ replay จาก Snapshot+Journal — ไม่มีตัวแปรใน memory ที่มีสิทธิ์ตัดสิน

### 5.5 Duplicate prevention

1. `request_id = "<instance>-INIT-<next_sequence>"` — sequence มาจาก storage (`NextSequence()` ต้องเท่ากับ `reducer.LastSequence()+1`) ⇒ สองคำขอ concurrent ไม่สามารถใช้ id เดียวกันได้
2. append `ENTRY_INTENT` **ก่อน** ส่ง order เสมอ; append ล้มเหลว = ไม่ส่ง
3. มี request ค้าง (`HasUnresolvedRequestInternal()` หรือ `FindRequest(request_id) >= 0`) = reject intent ใหม่
4. `ProcessCycle()` ประมวลผลได้ครั้งละหนึ่งอย่าง: ส่ง intent **หรือ** resolve/bootstrap — ไม่ทำทั้งคู่ในรอบเดียว
5. หลัง bootstrap สำเร็จ `has_anchor == true` ⇒ POST_RESET intent ใหม่ถูก reject ที่ reducer (ไม่ใช่แค่ที่ runtime)

### 5.6 FRESH vs POST_RESET (สรุป)

- FRESH: epoch 0, config มาจาก Inputs ที่ capture ครั้งแรก, `INITIAL_BOOTSTRAP` (type 9) advance 0→1
- POST_RESET: epoch N+1, config มาจาก canonical (Inputs ไม่มีสิทธิ์), `ANCHOR_BOOTSTRAP` (type 11) **ไม่** advance epoch
- ทั้งคู่แชร์ invariant เดียวกัน: 1 instance / 1 config / 1 initial request / 1 anchor

---

## 6. Canonical Commit → Lifecycle Mirror — Durability Sequence (DR-03)

### 6.1 ข้อเท็จจริงที่ตรวจพบ (สำคัญ)

- `CTGKGridPersistence.Save()` ถูกเรียกจาก `CTGKGridLifecycle` (ผ่าน `SaveCurrentState()`) เท่านั้น และ `CTGKGridLifecycle` **ไม่ถูกใช้ใน production EA**
- `CTGKGridBootstrapRecovery` แตะ mirror แบบอ่านอย่างเดียว: `Initialize()`, `HasSnapshot()`, `Restore()`
- ไม่มี production code ใด append `RESET_COMMITTED` หรือ `MODE_RESET_COMMITTED`
- `ValidateLifecycleMirror()` คืน `false` เมื่อ mirror absent และ `Run()` ยอมรับเฉพาะเมื่อ `fixed_lot_migration_key == "-"`

⇒ **ห้ามออกแบบโดยสมมติว่า reset orchestration ต่อกับ mirror แล้ว** มีสองทาง:

| ทางเลือก | เนื้อหา | ข้อดี/ข้อเสีย |
|---|---|---|
| A. Canonical-only | ประกาศ mirror เป็น legacy; ลบการอ่านออก | สะอาด แต่กระทบ test ที่มีอยู่ + operator ที่อ่าน mirror |
| **B. Canonical authority + best-effort mirror (เสนอ)** | canonical เป็น authority เดียว; EA เขียน mirror หลัง commit แบบ best-effort เพื่อ human diagnostics; gate **ไม่** ขึ้นกับ mirror | ไม่ต้องรื้อของเดิม, ไม่สร้าง second authority, crash ของ mirror ไม่บล็อก trading ที่ถูกต้อง |
| C. Two-phase (mirror ก่อน canonical) | mirror เป็น intent log | สร้าง authority ที่สอง + atomicity ปลอม — **ไม่เสนอ** |

### 6.2 ลำดับที่เสนอ (ทางเลือก B) — Mode Reset

| # | ขั้น | durable? | ถ้า crash ที่นี่ |
|---|---|---|---|
| 1 | รับรู้ reset request → ปิด new-entry gate (in-memory), เริ่ม close | ไม่ | restart: canonical ยัง anchored; request หายไป; EA เริ่มใหม่จาก Inputs ที่ยังต่างจาก canonical → `DetectPendingInputChange == true` → gate ปิด, ไม่มีอะไรเสียหาย |
| 2 | close Position ทุกตัว (bounded 3 ครั้ง/identifier, persist `close_attempts`/`close_status` **ก่อน** ส่ง) | ใช่ (metadata) | restart: อ่าน metadata, ทำงานต่อจาก attempt เดิม; budget ไม่ถูกรีเซ็ต |
| 3 | พิสูจน์ flat: Complete/Stable snapshot (2 รอบติดกัน OwnedCount==0) + `PositionCount()==0` + `!HasUnresolvedRequestInternal()` + `DealCount()==0` | ไม่ | restart: เริ่มพิสูจน์ใหม่ |
| 4 | `storage.Append(MODE_RESET_COMMITTED, payload)` + flush | **ใช่** | ถ้า append ไม่สำเร็จ/ไม่ชัดเจน → **ไม่** publish, gate ปิด, รอ restart; canonical ยัง anchored (ปลอดภัย) |
| 5 | `reducer.ApplyCommittedRecord(...)` (publish) | memory | ถ้าล้ม: `ReplayDurableState()`; ถ้ายังล้ม → `RECOVERY_ERROR`; record อยู่บนดิสก์แล้ว รอบหน้า replay ได้ผลเท่าเดิม |
| 6 | `coordinator.RequireAnchorBootstrap()` (invalidate runtime, ปิด gate) | memory | restart: bootstrap เห็น anchorless → เข้า WAIT_ANCHOR_BOOTSTRAP |
| 7 | เขียน Lifecycle mirror (best-effort): mode/step ใหม่, anchor 0, level_count 0, state `WAIT_INITIAL_ENTRY` | ใช่ แต่ไม่ gate | ถ้าล้ม: บันทึก diagnostic; **ไม่** ย้อน canonical; startup ตรวจแล้ว tolerate "absent"
| 8 | Initial Intent POST_RESET | ใช่ (intent) | ตาม §5.4 |
| 9 | `ANCHOR_BOOTSTRAP` append + publish (epoch คงที่) | **ใช่** | §5.4 + §4.4 |
| 10 | `HydrateRuntimeState` + WP-05C reconcile | memory | restart: bootstrap ปกติ (anchored) + reconciliation gate เดิม |
| 11 | เปิด normal entry | memory | — |

### 6.3 Authority ระหว่าง recovery

1. **Canonical Snapshot+Journal = authority เดียว** (D-06-04)
2. mirror mismatch = **fail closed** (ไม่เลือกฝ่ายใด)
3. mirror absent = tolerate เฉพาะเมื่อ canonical เป็น (a) bootstrap origin (`migration_key == "-"`) หรือ (b) **anchorless** (b ใหม่)
4. การซ่อม mirror ทำได้โดย operator ลบ Global Variables ของ mirror แล้ว restart (mirror ถูก reproject จาก canonical ตอน OnInit) — **ห้าม** แก้ canonical ให้ตรง mirror
5. ไม่มี auto-repair ระหว่าง runtime (OQ-D6 คงเดิม)

### 6.4 การแก้ `ValidateLifecycleMirror()`

```
ถ้า mirror absent:
    tolerate เมื่อ (canonical anchorless) หรือ (migration_key == "-")
ถ้า mirror present:
    identity + fixed_lot + mode + step ต้องตรง (เดิม)
    ถ้า canonical anchorless:
        mirror.anchor_price == 0, mirror.level_count == 0,
        mirror.state ∈ {WAIT_INITIAL_ENTRY}, mirror.reset_reason == NONE
    ถ้า canonical anchored:
        กฎเดิม (anchor เทียบเมื่อ canonical anchor > 0; ACTIVE → level_count ตรง)
    ถ้า canonical anchorless แต่ mirror.state == ACTIVE → fail closed
```

---

## 7. Anchorless Restart และ Initial Entry Runtime (DR-04)

### 7.1 Bootstrap (`CTGKGridBootstrapRecovery::Run`)

หลัง `TryGetPersistedConfig(config)` เพิ่มสาขา:

| ลำดับ | การกระทำ |
|---|---|
| 1 | `if(!config.has_anchor)` → ตรวจ `PositionCount()==0`, `!HasUnresolvedRequestInternal()`, `DealCount()==0`, `LevelCount()==0`, `TryGetAnchorState()` คืน `false` (ยืนยัน anchorless) |
| 2 | ตรวจ `ValidateLifecycleMirror()` ตาม §6.4 |
| 3 | `DetectPendingInputChange()` ตามปกติ (Inputs ต่างจาก canonical = pending, ไม่ใช่ reset ที่สอง) |
| 4 | **ข้าม** `BuildHydrationProjection()` และ `HydrateRuntimeState()` (ไม่มี geometry; และ `HydrateRuntimeState` ปฏิเสธ anchor 0 อยู่แล้ว) |
| 5 | **ข้าม** `Initialize()/Run()` ของ `CTGKGridOpenPositionReconciliation` (WP-05C ต้องการ mapping/geometry) |
| 6 | `SetResult(TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP, TGK_GRID_BOOTSTRAP_STAGE_ANCHORLESS_WAIT)` |

Enum ใหม่ **ต่อท้าย** เพื่อไม่ renumber:

```cpp
TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP = 4   // ต่อจาก RECOVERY_ERROR = 3
TGK_GRID_BOOTSTRAP_STAGE_ANCHORLESS_WAIT       // ต่อท้าย stage enum
```

`StatusText()` → `"WAIT_ANCHOR_BOOTSTRAP"`, `IsAnchorless()` accessor ใหม่

### 7.2 EA (`TGK_GridV1.mq5`)

- `m_runtime_ready` true สำหรับ status ใหม่ (ต้องรัน Initial Entry + TP + deal worker)
- `g_initial_entry` ต้องถูก initialize ด้วย **POST_RESET mode** และ `Restore()`; `g_initial_request` ต้อง fill จาก **canonical projection** ไม่ใช่ Inputs:

```
ถ้า status == WAIT_ANCHOR_BOOTSTRAP:
    reducer.TryGetPersistedConfig(config) → ต้องได้ anchorless
    request.mode/step/bounds = config.*    // ห้ามใช้ Inp*
    request.fixed_lot = config.fixed_lot
```

- ห้ามเรียก `g_coordinator.HydrateRuntimeState()` จาก EA ในสถานะนี้ (ที่เดียวที่ hydrate คือ bootstrap/initial-entry)
- หลัง `ANCHOR_BOOTSTRAP` สำเร็จ: `g_initial_entry` hydrate + WP-05C reconcile ต้องวิ่งก่อน normal entry (path เดียวกับ WP-06C.1)

### 7.3 Coordinator

เพิ่ม public seam:

```cpp
bool RequireAnchorBootstrap();
```
- `InvalidateRuntimeState()`
- `m_reconciliation_pending = false`
- `m_restore_status = TGK_GRID_RUNTIME_RESTORE_NONE`
- คงค่า config ที่ commit ไว้ (mode/step/bounds/epoch) เพื่อให้ TP/วินิจฉัยอ่านได้ แต่ไม่มี geometry

### 7.4 Normal Entry Runtime

`RunCycle()` เมื่อ `config.has_anchor == false` → คืนสถานะใหม่ `TGK_GRID_NORMAL_ENTRY_WAIT_ANCHOR_BOOTSTRAP` (ไม่ใช่ `Fail()` / Recovery Error) และ **ไม่** ส่ง request, **ไม่** สร้าง candidate, **ไม่** advance baseline

### 7.5 TP Manager

ไม่ต้องเปลี่ยน: anchorless = ไม่มี mapping → `RunCycle()` คืน `IDLE`; และ `TryGetPersistedConfig()` ที่ถูกแก้ยังคืน anchorless projection ได้ แต่ manager ตรวจ mapping count = 0 ก่อนทำงาน (ตรวจใน implementation รอบนี้แล้ว)

### 7.6 Failure handling (anchorless)

| failure | ผล |
|---|---|
| canonical anchorless แต่มี Position หลงเหลือ | `RECOVERY_ERROR` (ไม่ใช่ fresh start) |
| canonical anchorless แต่มี unresolved request ที่ไม่มี accepted result | Initial Entry runtime → `RECOVERY_ERROR` |
| `ANCHOR_BOOTSTRAP` append ล้ม | ไม่ publish, คง anchorless, gate ปิด, `RECOVERY_ERROR` |
| hydrate หลัง bootstrap ล้ม | `RECOVERY_ERROR`; restart จะ replay แล้ว bootstrap เป็น anchored ปกติ |
| WP-05C หลัง bootstrap ไม่ผ่าน | `RECOVERY_ERROR` (บังคับให้ reconcile ก่อนเปิด entry) |
| Inputs เปลี่ยนระหว่าง anchorless | `DetectPendingInputChange == true`; gate ปิด; **ไม่** commit reset ที่สองจนกว่า bootstrap จะเสร็จ |

---

## 8. Production Source-Code Integration Points (DR-03)

### 8.1 สิ่งที่ไม่ต้องแตะ / ห้ามใช้เป็นที่พึ่ง

| symbol | เหตุผล |
|---|---|
| `CTGKGridLifecycle`, `CTGKGridStateMachine`, `CTGKGridRuntimeOrchestrator` | ไม่อยู่ใน production path; `AdvanceReset()` มีอยู่แต่ไม่มีใครเรียก — **ห้าม**อ้างว่า reset orchestration เชื่อมแล้ว |
| `CTGKGridPersistence` | production ใช้แค่อ่าน; ถ้าเลือกทาง B จะมี EA เขียน best-effort เท่านั้น |
| `CTGKGridEntryExecutionAdapter` | ไม่เกี่ยวกับ reset (ไม่เปิด position ระหว่าง anchorless เพราะไม่มี candidate) |

### 8.2 ไฟล์/ฟังก์ชันที่ต้องแก้ (ตามลำดับการ implement)

| # | ไฟล์ | symbol | การเปลี่ยนแปลง |
|---|---|---|---|
| 1 | `Include/BotTrade/Grid/GridEntryMappingStorage.mqh` | `TGK_GRID_ENTRY_MAPPING_SCHEMA_VERSION`, `ENUM_TGK_GRID_MAPPING_RECORD_TYPE`, `IsSupportedSchema`/record-range check | 4→5; เพิ่ม 10/11; reader รับ 1–5; reject type 10/11 เมื่อ schema < 5 |
| 2 | `Include/BotTrade/Grid/GridEntryMappingReducer.mqh` | `m_has_anchor`, `m_mode_reset_key`, ctor/`Initialize`/`RestoreState` | ฟิลด์ใหม่ + reset ค่า |
| 3 | เดียวกัน | `ApplyModeResetCommitted()` (ใหม่), `ApplyAnchorBootstrap()` (ใหม่), `ApplyRecord()` dispatch | core ของ §3.2/§3.3 |
| 4 | เดียวกัน | `ApplyResetCommitted()` | เพิ่มเงื่อนไข `m_has_anchor == true`; คง `m_mode_reset_key` |
| 5 | เดียวกัน | `ApplyEntryIntent()` | รับ v5 (18 ฟิลด์), POST_RESET branch (§5.2) |
| 6 | เดียวกัน | `ApplyInitialEntryResolved()` | epoch>0 anchorless branch (§5.1) |
| 7 | เดียวกัน | `TryGetPersistedConfig()`, `TryGetAnchorState()`, `TryGetAnchorProjection()` (ใหม่), `STGKGridPersistedConfigProjection` | สองโหมด + ฟิลด์ใหม่ |
| 8 | เดียวกัน | `ExportSnapshot()`, `RestoreSnapshotInternal()` | v6 (23 headers), inference v1–v5, guard สองกิ่ง |
| 9 | เดียวกัน | `TGKGridModeResetKey()` / `TGKGridParseModeResetKey()` (ใหม่, ในไฟล์นี้หรือ `GridTypes.mqh`) | §3.2 key format ที่ผ่าน `IsToken()` |
| 10 | `Include/BotTrade/Grid/GridBootstrapRecovery.mqh` | `Run()`, `ValidateLifecycleMirror()`, `StatusText()`, `StageText()` + accessor `IsAnchorless()` | §6.4, §7.1 |
| 11 | `Include/BotTrade/Grid/GridLevelRuntimeCoordinator.mqh` | `RequireAnchorBootstrap()` (ใหม่) | §7.3 |
| 12 | `Include/BotTrade/Grid/GridNormalEntryRuntime.mqh` | `RunCycle()`, `ENUM_TGK_GRID_NORMAL_ENTRY_STATUS`, `StatusText()` | §7.4 |
| 13 | `Include/BotTrade/Grid/GridInitialEntryRuntime.mqh` | `Initialize(..., ENUM_TGK_GRID_INITIAL_ENTRY_SOURCE)`, `Classify()`, `SendInitialEntry()`, `BuildInitialIntentPayload()` (v5), `HydratePublishedState()` | §5, §7.2; `HydratePublishedState` ต้องไม่ assert `epoch == 1` อีกแต่ต้อง assert `epoch == request.config_epoch` |
| 14 | `Include/BotTrade/Grid/GridModeResetOrchestrator.mqh` (**ใหม่**) | `CTGKGridModeResetOrchestrator` | รับผิดชอบขั้น 1–7 ของ §1.3: gate, close (bounded 3), flat proof, append+publish, mirror best-effort |
| 15 | `Experts/TGK/TGK_GridV1.mq5` | `OnInit()`, `RunRuntimeCycle()`, `ShowDiagnostics()` | wire orchestrator; branch `WAIT_ANCHOR_BOOTSTRAP`; POST_RESET request จาก canonical; block entry ระหว่าง reset |
| 16 | `Experts/TGK/Tests/Grids/*` | test harness | §10 (ยังไม่เขียนในรอบนี้) |

### 8.3 จุดต่อใน EA ที่ต้องแก้ให้ชัด (ปัจจุบัน)

| ปัจจุบัน | ต้องเป็น |
|---|---|
| `g_bootstrap.Run(...)` คืนเฉพาะ READY / WAIT_INITIAL_ENTRY / RECOVERY_ERROR / BLOCKED | + `WAIT_ANCHOR_BOOTSTRAP`; `g_runtime_ready` true สำหรับค่านี้ |
| `if(status == WAIT_INITIAL_ENTRY) g_initial_entry.Initialize(...)` | + branch POST_RESET (`Initialize(..., POST_RESET)`) และ `Restore()` |
| `g_initial_request.* = Inp*` ทุก cycle | POST_RESET: จาก `TryGetPersistedConfig()`; FRESH: คงเดิม |
| `RunRuntimeCycle()` ไม่มีแนวคิด "reset pending" | เพิ่มลำดับ: deal worker → **reset orchestrator** → initial entry → normal entry → TP; `block_new_entries` รวม `reset_pending` |
| `block_new_entries = g_tp_manager.IsProtectionError()` | `... \|\| g_reset.IsPending() \|\| status == WAIT_ANCHOR_BOOTSTRAP` |
| `ShowDiagnostics()` ไม่มี anchorless | เพิ่ม `anchor=none` / `reset=…` |

---

## 9. Backward Compatibility และ Migration

| ของเดิม | ผลกระทบ |
|---|---|
| Journal schema 1–4 | อ่านได้เหมือนเดิม; ไม่ backfill; เขียน 5 ต่อจากจุดเดิม |
| STATE v1–v5 | อ่านได้; infer `has_anchor`; เขียน v6 เมื่อมี mutation ถัดไป |
| Instance ที่ ACTIVE | ไม่เปลี่ยนพฤติกรรม (path ใหม่เกิดหลัง Mode Reset เท่านั้น) |
| Instance ที่ epoch 0 | ไม่เปลี่ยน (WP-06C.1 เดิม) |
| `TryGetPersistedConfig()` callers 5 จุด: `GridBootstrapRecovery::BuildHydrationProjection`, `GridNormalEntryRuntime`, `GridOpenPositionReconciliation`, `GridPositionTpManager`, `GridInitialEntryRuntime` | ต้องทน anchorless: แต่ละจุดต้องแยก "anchorless = รอ bootstrap" ออกจาก "config เสีย" |
| `TryGetAnchorState()` callers | anchorless → `false`; caller ต้องใช้ `TryGetAnchorProjection()` เพื่อแยกเหตุ |
| test fixtures ที่ใช้ `v1\|RESET_COMMITTED\|1\|…` | ยังใช้ได้ (schema 4 envelope + type 5) |
| test ที่ assert `config_epoch == 1` หลัง initial bootstrap | ยังถูก (FRESH path ไม่เปลี่ยน) |
| Docs | `WP-06A` schema record (type 10/11, STATE v6), `ARCHITECTURE.md` §2/§5, Grid testing matrix |
| D-06-04 | ไม่ขัด: epoch monotonic, Fixed Lot คงเดิม, Lifecycle เป็น metadata |

---

## 10. Test Plan (no-trade)

### 10.1 ปรับจาก Rev 1

| ID | Scenario | Expected |
|---|---|---|
| D-19 | `MODE_RESET_COMMITTED` ถูกต้อง (flat, epoch N+1, mode ต่าง) | apply สำเร็จ; **epoch = N+1 (ไม่ใช่ N+2)**; mode/step/bounds ใหม่พร้อมกัน; `has_anchor=false`; anchor 0; level_count 0; levels/positions/deals ว่าง; **FixedLot คงเดิม** |
| D-20 | payload ผิด: epoch ไม่ต่อเนื่อง / mode เดิม / mapping ค้าง / deal ค้าง / step-bounds ผิด / key ผิด / instance ผิด | reject ทุกกรณี; state ไม่เปลี่ยน; ไม่ set Recovery (ยกเว้น key collision) |
| D-21 | `mode_reset_key` ซ้ำด้วย epoch/mode ต่าง | `RECOVERY_ERROR` |
| D-22 | STATE v6 export → restore → replay ต่อ | projection เท่าเดิม (`has_anchor=false`, `mode_reset_key` ครบ); bootstrap ต่อได้ |
| D-23 | STATE v1–v5 อ่านใน store เดิม | อ่านได้; `has_anchor` infer ถูก; ไม่มี record ใหม่ |
| D-24 | Rotation/Compaction หลัง mode reset | `mode_reset_key`/`has_anchor` รอด; replay จาก checkpoint เท่าเดิม |
| D-25 | Mirror: anchorless + mode/step ตรง + anchor 0 + WAIT_INITIAL_ENTRY | ผ่าน; conflict ทุกรูปแบบ fail closed; mirror absent + anchorless = tolerate |
| D-26 | Restart หลัง mode reset ก่อน anchor bootstrap | Bootstrap คืน `WAIT_ANCHOR_BOOTSTRAP`; ไม่เรียก hydration/WP-05C; ไม่มี Trade Request; gate ปิด |
| D-27 | `ANCHOR_BOOTSTRAP` ปกติ (BUY/SELL) | **epoch ยังเป็น N+1**; anchor = VWAP; geometry ตาม mode ใหม่; ACTIVE + Anchor mapping; level states ตาม `TGKGridInitialLevelState` |
| D-28 | `ANCHOR_BOOTSTRAP` ผิด (epoch ≠ canonical, anchor นอก Bounds, config ไม่ตรง, request ค้าง, VWAP ไม่ตรง, `has_anchor==true`) | reject ทั้งหมด; คง anchorless; ไม่มี mapping |
| D-29 | POST_RESET Initial Intent → no-fill | `INITIAL_ENTRY_RESOLVED` ยอมรับที่ epoch>0; กลับ `IDLE` ที่ epoch เดิม; epoch ไม่เปลี่ยน |
| D-30 | POST_RESET intent ที่ config ต่างจาก canonical | reject ก่อนส่ง request |
| D-31 | Regression: `RESET_COMMITTED` (Step reset) | เหมือนเดิม; **reject เมื่อ anchorless** |

### 10.2 เพิ่มใหม่

| ID | Scenario | Expected |
|---|---|---|
| D-32 | Atomicity: record 10 ที่ mode ผ่านแต่ bounds ผิด | ไม่มีฟิลด์ใดถูกเปลี่ยน (mode ยังเก่า, epoch ยัง N) |
| D-33 | Atomicity: หลัง apply อ่าน canonical ทันที | mode/step/lower/upper เป็นชุดใหม่ครบ; ไม่มีสถานะ "mode ใหม่ + step เก่า" |
| D-34 | Epoch invariant: หลัง record 10 + record 11 | epoch = N+1 ทั้งสองครั้ง; `mode_reset_key` ไม่เปลี่ยน |
| D-35 | Duplicate record 11 (sequence ใหม่, content เดิม) | reject → `RECOVERY_ERROR`; ไม่มี mapping ซ้ำ/level ซ้ำ |
| D-36 | Replay ทั้ง journal ตั้งแต่ epoch 1 → หลัง mode reset + bootstrap | projection เท่ากับ running state (deterministic) |
| D-37 | Crash boundary: append record 10 สำเร็จ แต่ publish ล้ม (fail-injection) | `RECOVERY_ERROR` ในรอบนั้น; restart replay ได้ anchorless ที่ถูกต้อง |
| D-38 | Crash boundary: append ล้ม (fail-injection) | canonical ยัง anchored; ไม่มี record ใหม่; restart ปกติ |
| D-39 | Flat proof ไม่ครบ (เหลือ 1 Position / มี unresolved request / มี deal ค้าง) | ไม่ commit; `RESET_CLOSE_PENDING` หรือ error; gate ปิด |
| D-40 | POST_RESET intent สร้างจาก canonical ขณะ EA Inputs ต่าง | intent ใช้ค่า canonical; หลัง bootstrap canonical ยังเป็นค่าเดิม; `DetectPendingInputChange` ยัง true (ไม่ auto-apply) |

### 10.3 Regression ที่ต้องรัน (PO เป็นผู้รัน)

`test_grid_entry_mapping_reducer`, `test_grid_entry_mapping_snapshot`, `test_grid_restart_persistence`, `test_grid_bootstrap_recovery`, `test_grid_runtime_restoration`, `test_grid_open_position_reconciliation`, `test_grid_normal_entry_runtime`, `test_grid_position_management`, `test_grid_initial_entry` + full no-trade Grid Regression

---

## 11. Design Decisions และ OQ ที่ปิดแล้ว

| ID | คำถาม | ข้อสรุป | เหตุผล |
|---|---|---|---|
| DR-01 | epoch ของ anchor bootstrap | **ไม่ advance** | §4.3 |
| DR-02 | Initial Intent v5 | epoch ในฟิลด์เดิม (idx 9), `source` ต่อท้าย (idx 17), snapshot infer source | ไม่เพิ่มคอลัมน์, reader เดิมไม่พัง |
| DR-03 | durability order | append→flush→publish→seam→mirror(best-effort)→runtime (§6.2) | canonical authority เดียว, mirror crash ไม่บล็อก |
| DR-04 | anchorless restart | bootstrap status ใหม่ + ข้าม hydration/WP-05C + EA อ่าน config จาก canonical | ไม่มี geometry ให้ hydrate |
| OQ-D1 | เปลี่ยน lot พร้อม mode ได้หรือไม่ | **ไม่ได้** (PO) | lot กระทบทุก Position ที่จะเปิดใหม่ ต้องมี record เฉพาะ |
| OQ-D2 | บังคับ mode ต่าง | ใช่ | กันการใช้ record นี้แทน `RESET_COMMITTED` |
| OQ-D3 | `has_anchor` explicit | ใช่ (STATE v6) | audit + กัน snapshot เสีย (anchor 0 แต่มี levels) |
| OQ-D4 | ชื่อ seam/สถานะ | `RequireAnchorBootstrap()`, `WAIT_ANCHOR_BOOTSTRAP` | เปิดให้ CTO เปลี่ยนชื่อได้ |
| OQ-D5 | v5 + `source` | ใช่ | ไม่ overloading ความหมาย FRESH |
| OQ-D6 | mirror ล้มหลัง commit | fail closed + reproject เฉพาะ OnInit | ไม่ auto-repair runtime |

---

## 12. Open Questions ที่ยังคงอยู่

| ID | คำถาม | ข้อเสนอของผู้ implement | ผลถ้าไม่ได้รับคำตอบ |
|---|---|---|---|
| OQ-R1 | ใครเป็นเจ้าของการเขียน Lifecycle mirror ใน production (ทางเลือก B: EA เขียน best-effort) | ให้ EA เขียนหลัง commit; ถ้า CTO เลือก A (canonical-only) จะตัดโค้ด mirror ออกและแก้ test ที่ผูก mirror | ถ้าไม่ชัด จะ implement แบบ B (ไม่แตะ test เดิม) |
| OQ-R2 | Close retry budget ของ reset ใช้ `close_attempts` 3 ครั้ง/identifier ร่วมกับ TP protection budget หรือแยก | แยก (คนละ status enum: `PROTECTION_*` vs `RESET_CLOSE_*`) ตาม metadata ที่มีอยู่แล้ว | ถ้ารวม จะทำให้ TP error ปิดโอกาส reset |
| OQ-R3 | Mode Reset ที่ **bounds เปลี่ยนแต่ mode เดิม** อนุญาตหรือไม่ | อนุญาตเฉพาะผ่าน `RESET_COMMITTED` (Step reset) เท่านั้น; `MODE_RESET_COMMITTED` บังคับ mode ต่าง | ถ้าต้องรองรับ ต้องผ่อน validation ข้อ 4 |
| OQ-R4 | EA ต้องมี input/ปุ่มสั่ง Mode Reset หรือรับจาก Input change เท่านั้น | รับจาก Input change (เหมือน WP-06A) + optional diagnostic log | ถ้าต้องมี UI ต้องขอ scope เพิ่ม |

---

## 13. ยืนยันขอบเขตงานรอบนี้

- **ไม่มีการแก้** `GridEntryMappingStorage.mqh`, `GridEntryMappingReducer.mqh`, `GridEntryMappingSnapshotStorage.mqh`, `GridPersistence.mqh`, `GridBootstrapRecovery.mqh`, `GridLevelRuntimeCoordinator.mqh`, `GridInitialEntryRuntime.mqh`, `GridNormalEntryRuntime.mqh`, `TGK_GridV1.mq5`
- **ไม่มีการแก้ test** ใด ๆ; test D-19…D-40 เป็นแผน ยังไม่ถูกเขียน
- **ไม่มี** commit / push
- TP protection ที่ implement ไปแล้ว (`GridPositionProtection.mqh` + patch ใน `GridOpenPositionSnapshot.mqh`, `GridEntryMappingReducer.mqh::TryGetPositionFillProjection`, `GridNormalEntryRuntime.mqh::RunCycle(..., block_new_entries)`, `TGK_GridV1.mq5`) **ไม่ขึ้นกับ** proposal นี้ และไม่ต้องแก้เมื่อ proposal ผ่าน (ยกเว้นถ้า CTO เปลี่ยนรูป projection ตาม OQ-D3 ซึ่งไม่เกิดขึ้นแล้ว)
- Reset Close / Step Reset / Mode Reset orchestration **ยังไม่ implement** จนกว่า proposal จะผ่าน CTO review และ PO อนุมัติ schema change

**ขั้นถัดไปที่ขอ:** CTO review Revision 2 → ตอบ OQ-R1…R4 → PO อนุมัติ schema change (record 10/11, journal 5, STATE v6, INITIAL_ENTRY v5) → Freebuff implement ตาม §8 ภายใน scope ที่อนุมัติ + compile gate 0 errors/0 warnings ทุกโปรแกรมที่กระทบ
