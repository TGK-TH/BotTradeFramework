# WP-06D — CTO Architecture: Durable Mode Reset

สถานะ: **Product Owner approved — Gate B complete; Gate C cleared for implementation 2026-12-04.** Implementation complete; CTO Formal Code Review รอบ 7 **APPROVED (2026-12-08)** หลัง Product Owner รายงาน No-Trade Tests ทุกไฟล์ PASS. Strategy Tester acceptance ยังแยกต่างหากและต้องได้รับอนุมัติก่อน; WP-06D ยังไม่ปิด
วันที่: 2026-12-04
เจ้าของ Architecture: CTO
Implementer: Freebuff (feasibility review only at this stage)

เอกสารนี้เป็น Architecture ที่ CTO ออกแบบเอง โดยใช้ MODE_RESET_DESIGN_PROPOSAL.md Rev 2 เป็น input สำหรับตรวจข้อเท็จจริง ไม่ใช่การรับรอง Proposal Rev 2 ทั้งฉบับ

## 1. Product Contract

Mode Reset เปลี่ยน configuration แบบ atomic ชุดเดียว:
- GridMode
- GridStep
- Lower Bound
- Upper Bound

FixedLot **คงเดิมจาก Canonical Config** และห้ามอ่านค่าจาก EA Input มาแทน FixedLot ที่ commit แล้ว

Mode Reset มีลำดับ:
1. ปิด New Entry Gate
2. บันทึก Durable Reset Intent พร้อม Target Config
3. ปิดเฉพาะ Position ที่เป็นของ Instance นี้ โดยใช้ D-06-12
4. ใช้ Complete/Stable Snapshot + WP-05C เพื่อยืนยัน Full Close และล้าง Mapping แบบ durable
5. เมื่อ Broker Snapshot และ Canonical Mapping พิสูจน์ว่า Flat จึง Commit Mode + Step + Bounds พร้อมกัน
6. เข้า WAIT_ANCHOR_BOOTSTRAP (Config Epoch ใหม่ แต่ยังไม่มี Anchor)
7. รอ Initial Entry โดยใช้ Config จาก Canonical เท่านั้น
8. ใช้ Deal VWAP จริงเป็น Anchor และสร้าง Geometry
9. เปิด Normal Entry ได้หลัง Hydration + WP-05C Reconciliation ผ่าน

Step Reset คง semantics เดิม: คง Anchor เดิม, ปิด Position ทั้งหมด, พิสูจน์ Flat, แล้วใช้ RESET_COMMITTED เพื่อ rebuild geometry รอบ Anchor เดิม ไม่รวมการเปลี่ยน semantics ของ Step Reset ใน Architecture นี้

## 2. Architecture Ownership / Production Facts

### 2.1 Ownership
- Canonical Snapshot + Journal + Reducer เป็น authority ของ trading state
- EA เป็นเจ้าของ serialized worker และ orchestration
- Reset Orchestrator เป็นเจ้าของการดำเนิน Mode Reset
- Position Metadata Owner เป็นเจ้าของ operational retry metadata ร่วมกันระหว่าง TP Manager และ Reset Orchestrator
- Lifecycle mirror ไม่ใช่ authority ของ config หรือ Position Mapping

### 2.2 Production facts ที่ต้องยึด

จากโค้ดปัจจุบัน:
- TGK_GridV1.mq5 wire Bootstrap, Deal Correlator, Initial Entry, Normal Entry และ TP Manager
- CTGKGridLifecycle / CTGKGridStateMachine / CTGKGridRuntimeOrchestrator ไม่ได้ถูก wire เข้า Production EA
- CTGKGridBootstrapRecovery ตรวจ Legacy Lifecycle mirror แต่ Production EA ยังไม่มี writer ที่ใช้ mirror เป็น reset orchestrator
- DetectPendingInputChange เปรียบเทียบ Mode, Step, Bounds และ FixedLot กับ Canonical
- Reducer ปัจจุบันรองรับ ENTRY_INTENT v4, INITIAL_ENTRY_RESOLVED ที่ epoch 0 เท่านั้น และ INITIAL_BOOTSTRAP ที่สร้าง epoch 1
- Position Reconciliation Batch มี POSITION_CLOSED แบบ reason-free อยู่แล้ว โดย Full Close เกิดจากการไม่พบ Position Identifier ใน Complete/Stable Snapshot

**ผล:** ห้ามอ้างว่า Lifecycle `CLOSE_REQUIRED` ใน class ที่ไม่ได้ wire อยู่ เป็น production trigger ที่มีอยู่แล้ว Mode Reset ต้องเริ่มจาก Bootstrap หลังอ่าน Canonical state และตรวจ Input difference; ถ้ามี pending reset ให้ทำ target เดิมต่อก่อน หากไม่มี pending reset และ Mode Input ต่างจาก Canonical จึงสร้าง Durable Reset Intent ลง Journal ก่อนเริ่มปิด Position การเปลี่ยน Inputs ใน MT5 จะทำให้ EA เริ่ม OnInit ใหม่อยู่แล้ว จึงไม่ต้องสร้างการตรวจ Inputs แบบ polling ระหว่าง Tick เพิ่มอีกชุด

## 3. Reset Trigger and Target Integrity

1. หลัง Canonical replay ใน Bootstrap:
   - ถ้ามี pending Mode Reset อยู่แล้ว ให้ resume reset key/target เดิมก่อนอ่าน Inputs เพื่อสร้างงานใหม่
   - ถ้าไม่มี pending reset และ Canonical anchored: ถ้า Input Mode ต่างจาก Canonical Mode ให้สร้าง Mode Reset; ถ้า Mode เท่าเดิมแต่ Step/Bounds ต่าง ให้คง Step Reset semantics เดิม
   - หาก Canonical anchorless หลัง Mode Reset commit ให้ใช้ Canonical target เท่านั้นและเข้า WAIT_ANCHOR_BOOTSTRAP; ห้ามสร้าง reset ใหม่จาก Inputs ในช่วงนี้
2. Mode Reset Target ถูก capture จาก Input Mode + Step + Lower + Upper ณ เวลาที่สร้าง Durable Intent
3. FixedLot ต้องเท่ากับ Canonical FixedLot หลัง normalization; หากไม่เท่า ให้ BLOCKED ด้วย FIXED_LOT_CHANGE_UNSUPPORTED ห้ามรวม FixedLot ใน Reset
4. เมื่อ Durable Intent ถูก commit แล้ว Target Config จาก Journal เป็น authority; ห้ามเปลี่ยน target จาก EA Inputs ระหว่าง Reset
5. หาก Inputs เปลี่ยนอีกระหว่าง Reset ให้ทำ Reset เดิมต่อด้วย target ที่ persist ไว้ ห้าม overwrite หรือเริ่ม Reset ซ้อน เมื่อ Anchor Bootstrap เสร็จจึงประเมิน Input difference ใหม่
6. มี Mode Reset ได้ครั้งละหนึ่งรายการต่อ Instance; ห้ามสร้าง Reset ใหม่เมื่อ pending หรือ anchorless

การตรวจ target ต้องผ่าน validation ของ Symbol, Mode, Step, Bounds, Tick/Price precision และ level-count constraints ที่ใช้ได้โดยไม่ต้องมี Anchor ก่อน append Durable Intent

## 4. Canonical State Machine

~~~
ANCHORED (epoch N)
   |
   | MODE_RESET_REQUESTED (type 10; epoch unchanged)
   v
MODE_RESET_PENDING (epoch N; old config remains canonical)
   |
   | Close owned Positions + WP-05C reconciliation
   | Require complete/stable flat proof and canonical mappings empty
   |
   | MODE_RESET_COMMITTED (type 11; one epoch advance)
   v
ANCHORLESS / WAIT_ANCHOR_BOOTSTRAP (epoch N+1; new config committed)
   |
   | POST_RESET Initial Entry + actual Deal evidence
   | ANCHOR_BOOTSTRAP (type 12; epoch unchanged)
   v
ANCHORED (epoch N+1; new config + new Anchor + geometry)
~~~

ห้าม commit type 11 หากยังมี Position Mapping, unresolved Request, Deal evidence ที่ยังไม่ถูก clear หรือ pending close result ที่ยัง unresolved

### 4.1 Record type 10 — MODE_RESET_REQUESTED

Payload:
~~~
v1|MODE_RESET_REQUESTED|<from_epoch>|<reset_key>|<target_mode>|<target_step>|<target_lower>|<target_upper>|<instance_id>
~~~

Reducer validation:
- Current state anchored, Config Epoch > 0, no existing pending Mode Reset
- Target Mode ต้องต่างจาก Current Mode
- Target Step/Bounds ผ่าน validation
- Instance ID ตรง
- ไม่มี unresolved Entry Request
- Reset Key เป็น token ที่ unique ต่อ Instance + source epoch และถูก persist ใน record
- Record นี้ **ไม่เปลี่ยน** Mode/Step/Bounds/FixedLot/Anchor/Geometry และ **ไม่ advance Config Epoch**
- ตั้ง pending reset projection พร้อม target config; consumers ต้องปิด New Entry Gate ทันที

Reducer ไม่สามารถพิสูจน์ Broker flatness ได้; การตรวจ broker snapshot เป็นหน้าที่ Orchestrator ก่อน record type 11 เท่านั้น

### 4.2 Record type 11 — MODE_RESET_COMMITTED

Payload:
~~~
v1|MODE_RESET_COMMITTED|<from_epoch>|<to_epoch>|<reset_key>|<target_mode>|<target_step>|<target_lower>|<target_upper>|<instance_id>
~~~

Reducer validation:
- มี pending intent และ key/target/from_epoch ต้องตรงทุก field
- to_epoch ต้องเท่ากับ from_epoch + 1
- Canonical Position Mapping = 0, Request = 0, Deal = 0
- FixedLot ต้องมี canonical value ที่ valid และคงเดิม
- Target config ต้องตรงกับ Durable Intent ทุก field
- Apply แบบ all-or-nothing

ผลหลัง Apply:
- Config Epoch = N+1 เพียงครั้งเดียว
- Mode/Step/Lower/Upper เปลี่ยนพร้อมกัน
- FixedLot คงเดิม
- has_anchor = false, anchor = 0, level_count = 0, level rows = 0
- Positions/Requests/Deals ว่าง
- pending reset ถูก clear
- last committed mode_reset_key ถูกเก็บเพื่อ audit
- ห้ามสร้าง Geometry จนกว่าจะมี Anchor จาก POST_RESET fill จริง

### 4.3 Record type 12 — ANCHOR_BOOTSTRAP

ใช้ structure ใกล้เคียง INITIAL_BOOTSTRAP แต่มี semantics แยก:
- ต้องเป็น POST_RESET Initial Request ของ Config Epoch ปัจจุบัน
- Current Canonical ต้อง anchorless, epoch > 0, ไม่มี levels/positions
- Request config (Mode/Step/Bounds/FixedLot) ต้องเท่ากับ Canonical projection ทุกค่า
- ต้องมี accepted execution result, finalized Order, complete Deal evidence และหนึ่ง Position Identifier
- Anchor ต้องมาจาก actual Deal VWAP, อยู่ใน Bounds และผ่าน tick tolerance
- Geometry สร้างจาก Canonical Step/Bounds + actual Anchor
- Mapping/Levels/Anchor ACTIVE ถูก commit ใน record เดียว
- Config Epoch **ไม่ advance**; Anchor/Geometry/Mapping ทั้งหมดใช้ epoch N+1
- Duplicate bootstrap หรือ bootstrap เมื่อมี Anchor แล้ว => Recovery Error

## 5. Snapshot and Journal Compatibility

- Record payload schema 4 → 5; record types 1–9 คงเลขเดิม; เพิ่ม type 10–12
- Snapshot envelope schema 2 → 3; ต้องปรับทั้ง `TGKGridMappingMaxRecordTypeForSchema` และ `TGKGridMappingRecordTypeAllowedInSnapshotSchema` ให้สอดคล้องกัน
- Reader รองรับ record schema 1–5 และ envelope schema 1–3; type 10–12 ต้องถูกปฏิเสธเมื่ออ่าน schema เก่าที่ไม่รองรับ
- STATE v5 → v6; v1–v5 ยังอ่านได้
- STATE v6 ต้อง persist อย่างน้อย:
  - has_anchor
  - last committed mode_reset_key
  - pending reset flag
  - pending reset key
  - pending source Config Epoch
  - pending target Mode/Step/Lower/Upper
- STATE v1–v5 infer has_anchor จาก anchor > 0 และไม่มี pending reset
- Export/Restore/Compaction/Rotation ต้อง preserve pending target และ reset key ครบถ้วน
- Snapshot guards ต้องรองรับ anchorless epoch > 0 โดยไม่ยอมรับ geometry/Mapping ที่ค้างอยู่
- ขนาดสูงสุดจริงตามการตรวจของ Freebuff: Snapshot 16 MiB, Journal 16 MiB, และแต่ละ Journal Record 64 KiB (64 KiB ไม่ใช่ขนาด Snapshot)
- STATE v6 export/restore ต้องรองรับทั้ง anchored และ anchorless epoch > 0; Rotation ต้องทดสอบกรณี anchorless ด้วย
- Rotation เป็นหน้าที่ Storage/Journal layer และต้องถูกเรียกจาก Production path ก่อน Journal เต็ม; หลัง Rotation ต้อง refresh snapshot payload/checkpoint ที่ส่งให้ Entry Port เพื่อไม่ใช้ข้อมูลเก่า

## 6. Initial Entry: FRESH vs POST_RESET

Initial Intent v5 เป็นการเพิ่มรูปแบบการทำงานใหม่ ไม่ใช่เพียงเพิ่ม source field ต่อท้าย v4 เพราะ Reducer/Runtime ปัจจุบันบังคับ epoch 0 หลายจุด ต้องเพิ่ม branch ที่สอดคล้องกันอย่างน้อยใน Apply Intent, Apply Resolved, unresolved-request projection, runtime Classify และ Hydrate:
- FRESH: config_epoch = 0; config มาจาก Inputs ที่ผ่าน validation; ใช้ INITIAL_BOOTSTRAP type 9 เพื่อสร้าง epoch 1 โดยคงพฤติกรรม v4 เดิม
- POST_RESET: config_epoch = current canonical epoch (>0); source = POST_RESET; config มาจาก Canonical projection เท่านั้น; ใช้ ANCHOR_BOOTSTRAP type 12 โดยไม่ advance epoch

Reducer validation:
- POST_RESET ใช้ได้เฉพาะเมื่อ Canonical anchorless และไม่มี levels/positions/deals
- Payload config ต้องเท่ากับ Canonical Mode/Step/Bounds/FixedLot
- At most one active Initial Request at a time
- Multiple sequential no-fill Initial Requests ใน Config Epoch เดียวกัน **อนุญาต**: เมื่อ no-fill finalized และไม่มี Deal ค้าง ให้ append INITIAL_ENTRY_RESOLVED แล้วรอ quote รอบถัดไป โดย Epoch ไม่เปลี่ยน
- ห้ามส่ง Intent ใหม่หากมี unresolved Request หรือ dispatch outcome ยัง ambiguous
- หลัง ANCHOR_BOOTSTRAP สำเร็จ ห้าม POST_RESET Intent เพิ่มใน epoch เดิม

INITIAL_ENTRY_RESOLVED ต้องรองรับ 2 รูปแบบเท่านั้น:
1. FRESH: epoch 0 + pre-config shape เดิม
2. POST_RESET: epoch เท่ากับ canonical epoch + anchorless shape + request.config_epoch ตรงกัน

## 7. Reset Close Orchestration and Retry Safety

### 7.1 One shared metadata owner

ปัจจุบัน TP Manager มี CTGKGridPositionOrchestrationMetadata เป็นเจ้าของภายใน และ Metadata record เดียวมีทั้ง protection fields และ close fields การเพิ่ม Reset Orchestrator ที่สร้าง owner อีกตัวจะเสี่ยงให้ TP/Reset เขียนทับข้อมูลกัน

Architecture ที่กำหนด:
- สร้าง Position Metadata Owner หนึ่ง instance ต่อ EA/Instance
- Initialize จาก Position Metadata Store ครั้งเดียว
- ส่ง owner เดียวกันให้ TP Manager และ Reset Orchestrator ผ่าน reference/pointer
- ทุก mutation เป็น read-modify-persist ผ่าน owner เดียว
- TP fields และ Reset Close fields เป็นคนละ field group; ห้าม replace record ด้วย partial record
- Close retry record ต้องผูกกับ reset_key และ Position Identifier
- Metadata file ต้องมี versioned format และอ่าน legacy 7-field record ได้ โดยห้าม silently reset TP attempts
- `PruneExcept` ปัจจุบันลบ record ที่ไม่มี Mapping; ต้องเปลี่ยนเงื่อนไขให้ Reset-owned metadata อยู่ครบจน Reset commit/error recovery จบ
- Persistence failure หรือ malformed metadata => fail closed; ห้ามส่ง Modify/Close request โดยใช้ retry state ที่ไม่ durable

### 7.2 Close attempt state

ต่อ Position Identifier + Reset Key:
- Maximum 3 attempts รวม initial attempt
- Maximum 1 attempt ต่อ Identifier ต่อ serialized cycle
- ก่อนแต่ละครั้ง: acquire fresh complete/stable snapshot → reselect exact current ticket → validate Symbol + Magic + Position Identifier + positive volume
- Persist attempt reservation / IN_FLIGHT และ increment counter **ก่อน** เรียก ClosePosition
- CTrade return ไม่ใช่หลักฐาน Full Close
- รอบถัดไปต้อง acquire snapshot ใหม่และ run WP-05C reconciliation; ถ้า Identifier หายไปจาก complete/stable snapshot ให้ WP-05C append reason-free POSITION_CLOSED batch และ clear mapping durably
- Partial close: หาก volume ยัง > 0 ให้ Mapping/ACTIVE คงอยู่และ persist observed volume/ticket ผ่าน reconciliation; retry ได้ใน cycle ถัดไปเมื่อ previous attempt ถูกพิสูจน์ว่า resolved
- ห้ามยิง Close ซ้ำขณะที่ previous attempt ยัง unresolved
- 3 attempts หมด หรือ non-retryable rejection => RESET_CLOSE_ERROR; pending reset/target config ยังคงอยู่; gate ปิด; ห้าม force-clear Mapping หรือ commit reset

### 7.3 กรณีปิดโปรแกรม/ไฟดับระหว่างส่งคำสั่งปิด (Product Owner approved)

หากเปิด EA กลับมาแล้วพบว่าคำสั่งปิดครั้งก่อนยังมีผลไม่ชัดเจน:
- ห้ามส่งคำสั่งปิดซ้ำอัตโนมัติ
- ตรวจข้อมูล Position และประวัติคำสั่งที่อ่านได้ก่อน หากหลักฐานยืนยัน Full Close ได้ ให้ WP-05C ทำการบันทึก Full Close ตามปกติ
- หากยังพิสูจน์ไม่ได้ว่าคำสั่งก่อนหน้าสิ้นสุดแล้วหรือไม่ ให้คงสถานะ `RESET_CLOSE_UNRESOLVED`, ปิด New Entry Gate และหยุดรอผู้ใช้/ผู้ดูแลตรวจสอบและสั่งกู้คืนเอง
- ห้ามถือว่าการไม่พบ Order/Deal หรือ CTrade return เป็นหลักฐานว่าคำสั่งไม่เคยถูกส่ง
- การลองปิดครั้งถัดไปทำได้เฉพาะเมื่อผลของครั้งก่อนถูกยืนยันชัดเจนแล้ว และยังอยู่ในเพดาน 3 ครั้งตาม D-06-12

ข้อจำกัดที่ยืนยันจาก Freebuff: Port ปัจจุบันไม่เก็บ `ResultOrder()` / `ResultDeal()` และไม่มีการค้นประวัติคำสั่งตาม Position; แม้เพิ่มการอ่าน History ก็ไม่สามารถพิสูจน์ได้ทุกกรณีว่า request ที่ timeout จะไม่ถูกดำเนินการภายหลัง ดังนั้นกรณีที่ยังคลุมเครือต้องหยุดรอคนตรวจสอบ ไม่ใช่ retry อัตโนมัติ

### 7.4 Worker ordering

ระหว่าง Mode Reset pending:
1. Process WP-06B Deal evidence
2. Acquire fresh complete/stable Position snapshot
3. Run WP-05C reconciliation เพื่อ commit observed Full Close / Partial Close
4. Reset Orchestrator ประเมิน pending reset และ close owned Positions ทีละ Identifier
5. TP Manager ต้องข้าม Position Identifier ที่ Reset Orchestrator เป็นเจ้าของในรอบนั้น ห้ามส่ง TP modification ให้ Position ดังกล่าว; การสลับลำดับ worker อย่างเดียวไม่เพียงพอ
6. เมื่อ snapshot owned count = 0, Reducer PositionCount/RequestCount/DealCount = 0 และไม่มี close attempt unresolved จึง append+flush type 11 แล้ว publish
7. Anchorless Initial Entry runtime ทำงานหลัง commit เท่านั้น

Foreign/manual/other-instance Positions ไม่ถูกปิดและไม่นับเป็น owned flatness blocker

## 8. Lifecycle Mirror / D-06-04 Reconciliation

Product Owner เลือกให้ Lifecycle Mirror เปลี่ยนตาม Canonical state ใหม่ด้วย ไม่ใช่ปล่อยค่าเก่าค้างไว้

### 8.1 Authority and write order
- Canonical Snapshot + Journal + Reducer ยังคงเป็นแหล่งข้อมูลจริงเพียงแห่งเดียว
- Lifecycle Mirror เป็นข้อมูลสำรอง/ภาพสะท้อนสถานะ ใช้ช่วย Bootstrap และตรวจความสอดคล้องเท่านั้น ห้ามใช้แทน Canonical หรือเป็นตัวอนุมัติ Trade
- หลัง type 11 `MODE_RESET_COMMITTED` ถูก append, flush และ publish สำเร็จแล้ว ให้เขียน Lifecycle Mirror จาก Canonical projection ใหม่:
  - Mode / GridStep / Lower / Upper = Target Config ที่ commit แล้ว
  - FixedLot = Canonical FixedLot เดิม
  - Anchor = ไม่มี (anchorless)
  - Epoch / reset key = ค่าใหม่จาก Canonical หากรูปแบบ Mirror รองรับ; หากต้องเพิ่ม field/version ให้ทำ migration แบบอ่าน format เดิมได้
- ห้ามเขียน Mirror ก่อน Canonical commit และห้ามให้ Mirror write failure ย้อนกลับหรือแก้ Canonical state เพราะไม่มี transaction ข้ามสอง storage

### 8.2 Crash-safe mirror update
- Mirror update ต้องทำซ้ำได้ (idempotent) และต้องไม่ยอมรับไฟล์ที่เขียนไม่ครบ
- ใช้กลไกเขียนแบบปลอดภัยที่รองรับโดย Storage ปัจจุบัน: เขียนข้อมูลใหม่ให้ครบ, flush/close, แล้วแทนที่ Mirror เดิมแบบ atomic หาก platform/API รองรับ; จากนั้นอ่านกลับและตรวจค่า/identity ก่อนถือว่าสำเร็จ
- หาก atomic replace ใช้ไม่ได้ ต้องให้ Freebuff เสนอวิธีป้องกันไฟล์ครึ่งเขียนที่เทียบเท่า และ CTO ตรวจแบบก่อน implement; ห้ามสมมติว่า atomic rename มีอยู่โดยไม่ตรวจ API จริง
- หลัง Canonical commit แล้ว แต่ก่อน Mirror update สำเร็จ ให้คง New Entry Gate ปิดและยังไม่เริ่ม POST_RESET Initial Entry
- หาก Mirror write/verification ล้มเหลวในช่วงหลัง MODE_RESET_COMMITTED และก่อน Initial Entry ให้คง New Entry Gate ปิดและลองซ่อมจาก Canonical projection ใน serialized cycle ถัดไป; ห้ามส่ง Initial Entry Trade Request ระหว่าง Mirror ยังไม่ตรง
- กฎข้างต้นเป็น startup/reset gate เท่านั้น; ห้ามนำไปปิดการดูแล Position ที่เปิดอยู่แล้วหลัง ANCHOR_BOOTSTRAP (ดู §8.6)

### 8.3 Startup reconciliation
- Bootstrap ต้องอ่าน Canonical ก่อน แล้วเปรียบเทียบ Lifecycle Mirror
- หาก Canonical มี valid `MODE_RESET_COMMITTED` และ Mirror ยังเป็นค่าเดิม/หายไป/ไม่สมบูรณ์จากการหยุดกลางการเขียน ให้สร้าง Mirror ใหม่จาก Canonical โดยอัตโนมัติ ก่อนเปิด Initial Entry worker
- หาก Mirror ตรงกับ Canonical อยู่แล้ว ให้ดำเนินต่อได้
- หาก Mirror มี Mode/Step/Bounds/Anchor ที่ขัดแย้งกับ Canonical โดยไม่มี valid reset history อธิบาย ให้ fail closed
- Instance ID / Symbol / Magic และ FixedLot mismatch ยังคง fail closed เสมอ; ห้ามซ่อมทับ identity หรือ FixedLot mismatch โดยอัตโนมัติ
- หาก Mirror ใหม่ยังเขียน/ตรวจกลับไม่สำเร็จ ให้คง `WAIT_MIRROR_REPAIR` (หรือ Bootstrap status ที่เทียบเท่า) และปิดทุก Trade worker จนกว่าจะซ่อมสำเร็จ
- เมื่อ Mirror repair สำเร็จแล้ว จึงเข้า `WAIT_ANCHOR_BOOTSTRAP`; Mirror ไม่ได้สร้าง Anchor และห้ามเปลี่ยน Canonical config

### 8.4 Required implementation investigation
- ตรวจ Lifecycle mirror format, current read/restore validation, Persistence write API, flush/close behavior, file replacement guarantees และ Bootstrap call order ก่อนเลือกวิธีเขียนจริง
- หากจำเป็นต้องเพิ่ม Mirror schema/version ให้รองรับ legacy format โดยไม่ตีความข้อมูลเก่าเป็น Canonical state
- บันทึก Mirror repair diagnostics: canonical epoch/reset key, mirror version/state, repair result และ error stage

### 8.6 Mirror refresh after ANCHOR_BOOTSTRAP — Product Owner approved 2026-12-04
- หลัง `ANCHOR_BOOTSTRAP` ถูก append, flush และ publish สำเร็จ ให้สร้าง Lifecycle Mirror ใหม่จาก Canonical projection ซึ่งตอนนี้มี Anchor แล้ว; ห้ามสร้างค่าจาก Inputs หรือค่าที่คำนวณคาดเดา
- อ่าน Mirror กลับและตรวจ Schema, Identity, Magic, FixedLot, Mode/Step/Bounds, Config Epoch และ Anchor ให้ตรงกับ Canonical ก่อนอนุญาต New Entry Gate
- หากการเขียนหรือ read-back ไม่สำเร็จ ให้คง New Entry Gate ปิดและ retry จาก Canonical ใน serialized cycle; ห้ามเปิด Position ใหม่จนกว่า Mirror จะตรง
- ความล้มเหลวในขั้นนี้ **ห้ามปิดกั้นการดูแล Position ที่เปิดอยู่แล้ว**: หลัง hydrate geometry และ WP-05C reconciliation ตามลำดับ ให้ TP/protection และ close/position management ทำงานต่อได้ตามปกติ แม้ Mirror refresh ยังไม่สำเร็จ
- การ retry Mirror refresh ต้องแยกจากการเปิด Position ใหม่ และต้องไม่ทำให้มีการส่ง Entry Request; ห้ามให้ `g_runtime_ready` หรือสถานะซ่อม Mirror ทำให้ TP/close worker ถูกปิดกั้น
- หากพบ Identity/Magic/FixedLot mismatch หรือ Canonical อ่านไม่ได้ ให้ fail closed ตามกฎเดิม; ข้อยกเว้นนี้ใช้เฉพาะ Mirror write/read-back failure หลัง Canonical ANCHOR_BOOTSTRAP ที่ valid เท่านั้น

### 8.5 Feasibility Follow-up — CTO Decisions (Product Owner approved 2026-12-04)

The follow-up report `MODE_RESET_MIRROR_FEASIBILITY_REVIEW.md` confirmed five blockers and platform limitations. The Product Owner approved the following decisions; these supersede conflicting wording in §§8.1–8.4 and are mandatory implementation constraints:

1. **Mirror Schema 2:** extend `STGKGridInstanceData` with `lower_bound`, `upper_bound`, and numeric `config_epoch`. `Restore()` must continue reading Schema 1 and Schema 2. Schema 1 has no Bounds/Epoch evidence; it is eligible for repair only under the committed-reset predicate below. Do not treat legacy zero defaults as proof that Bounds match.
2. **Reset key:** retain the full reset key only in Canonical Journal/Snapshot. Mirror stores `config_epoch` only; never hash/truncate the key into a double.
3. **Write protocol:** choose option A — retain Terminal Global Variables and the existing invalidate/commit-marker protocol. Write all Schema 2 fields, write the commit marker last, flush, then Restore/read back and compare every supported field. Add `SaveIfChanged`/equivalent to avoid needless writes. Do not implement generation swap or migrate Mirror to files in WP-06D.
4. **Flush limitation:** `GlobalVariablesFlush()` returns void; its durability result cannot be verified. Read-back proves only the current terminal-visible values, not that they survived an OS/power failure. The accepted safety guarantee is that missing/unreadable/mismatching Mirror never opens the Trade Gate; the system remains closed and retries repair from Canonical. Do not claim 100% disk-durability verification.
5. **Repair host:** `WAIT_MIRROR_REPAIR` returns `INIT_SUCCEEDED` so the EA remains attached, but `g_runtime_ready` stays false and all trading workers remain disabled. A serialized `OnTimer` repair path may run independently of `g_runtime_ready`. Only after successful read-back may Bootstrap advance to `WAIT_ANCHOR_BOOTSTRAP`. Timer setup/teardown and no-trade behavior must be tested.
6. **Repair eligibility:** replace the existing FixedLot-migration-key exemption. Automatic repair is allowed only when Canonical proves a valid committed Mode Reset and is in the expected anchorless post-reset state, and the Mirror verdict is ABSENT or REPAIRABLE_CONFIG_MISMATCH. An absent Mirror without committed Mode Reset history must fail closed. Identity/namespace, Magic, and FixedLot mismatches are never repaired. Where Instance ID/Symbol are encoded in the GV namespace rather than stored values, document that a namespace mismatch appears as ABSENT; it is not a readable field-level mismatch.
7. **Schema 1 Bounds policy / natural expiry:** a Schema 1 Mirror after a valid committed Mode Reset is missing required Bounds/Epoch and is therefore repairable from Canonical to Schema 2, provided identity namespace/Magic and FixedLot checks pass. Mirror absence caused by Terminal Global Variable expiry/deletion is treated the same way after valid reset history; repair is a normal recovery path, not evidence of corruption.

**Required Bootstrap behavior:** add the anchorless Canonical read path before the existing anchored-only `TryGetPersistedConfig`; do not weaken that method's existing semantics. Distinguish MATCH, ABSENT, REPAIRABLE_CONFIG_MISMATCH, IDENTITY_MISMATCH, LOT_MISMATCH, and UNREADABLE. A failed repair remains `WAIT_MIRROR_REPAIR`; no POST_RESET Initial Intent or Trade Request may be sent.

**Gate C review result (2026-12-04): CLEARED FOR IMPLEMENTATION.** CTO reviewed the Schema 2/legacy Schema 1 contract, anchorless Canonical projection, reset-history repair eligibility, timer-driven startup repair, commit-marker/read-back limits, and the post-ANCHOR_BOOTSTRAP refresh/failure-isolation rule in §8.6. Product Owner explicitly authorized Freebuff to proceed. Implementation must satisfy all requirements and tests in this document, SPEC and TEST_PLAN; clearance is not code approval. CTO code review and Product Owner compile/MT5 verification remain required.

## 9. Runtime Bootstrap / EA Integration

Production ไม่ใช้ CTGKGridLifecycle/StateMachine/RuntimeOrchestrator ดังนั้น:
- เพิ่ม Bootstrap status `PENDING_MODE_RESET` สำหรับ reset ที่ยังปิด Position ไม่เสร็จ, `WAIT_MIRROR_REPAIR` สำหรับ Mirror ที่ต้องซ่อม/ตรวจยืนยันหลัง Canonical commit และ `WAIT_ANCHOR_BOOTSTRAP` สำหรับ canonical epoch > 0 ที่ commit config แล้วแต่ยังไม่มี Anchor
- เพิ่ม accessor `TryGetAnchorlessConfig` ให้แยก has_anchor=false ออกจาก invalid canonical config; ห้ามเปลี่ยน semantics ของ `TryGetPersistedConfig` เดิม
- Bootstrap ต้องตรวจ pending reset / anchorless state ก่อนเรียก accessor เดิมที่ต้องมี Anchor
- เพิ่ม status ใหม่ในทุกจุดที่ตัดสิน `g_runtime_ready`; `PENDING_MODE_RESET` ต้องเปิดเฉพาะ Reset worker ส่วน `WAIT_ANCHOR_BOOTSTRAP` ต้องเปิดเฉพาะ Initial Entry worker
- เมื่อ anchorless และ `g_initial_entry_active` ทำงานอยู่ ต้องไม่เรียก TP Manager หรือ Normal Entry; หลัง Anchor Bootstrap สำเร็จจึงกลับเข้า Hydration + WP-05C reconciliation ตามลำดับ
- Pending Mode Reset ที่ restart มา ต้อง initialize Reset Orchestrator จาก canonical pending reset state และ target ที่ persist ไว้; ห้ามสร้าง target ใหม่จาก Inputs
- Anchorless startup ห้าม Hydrate geometry หรือเรียก WP-05C ด้วย geometry ที่ไม่มีอยู่; gate คงปิดจน Initial Entry fill + ANCHOR_BOOTSTRAP
- หลัง ANCHOR_BOOTSTRAP ต้อง hydrate geometry และ run WP-05C reconciliation ก่อน normal entry
- หาก Mirror refresh หลัง ANCHOR_BOOTSTRAP ล้มเหลว ให้ใช้สถานะ `ANCHOR_MIRROR_REFRESH_PENDING`: ปิดเฉพาะ Normal Entry worker; หลัง Hydration + WP-05C reconciliation ต้องเปิด TP/protection และ close/position-management workers ต่อไปได้ และ retry Mirror แยกผ่าน serialized cycle
- Normal Entry Runtime ต้อง return WAIT_ANCHOR_BOOTSTRAP โดยไม่สร้าง candidate/ส่ง request เมื่อ anchorless
- Diagnostics ต้องแสดง reset key, phase, target epoch/config, Position Identifier, attempt count และ error stage
- Inputs ที่เปลี่ยนระหว่าง pending reset ไม่สามารถแก้ canonical target; ใช้ canonical projection สำหรับ POST_RESET Initial Entry

## 10. Test Plan (no Trade Requests)

เพิ่ม/ปรับ tests อย่างน้อย:

| ID | Scenario | Expected |
|---|---|---|
| MR-01 | MODE_RESET_REQUESTED valid | pending durable; config/anchor/epoch ไม่เปลี่ยน; gate closed |
| MR-02 | invalid target/mode same/epoch/key/instance | reject atomic; state unchanged |
| MR-03 | duplicate pending reset / conflicting key | reject or Recovery Error; no second reset |
| MR-04 | Snapshot v6 pending reset export/restore/compaction | target config/key/phase preserved |
| MR-05 | restart during close phase | resume same reset key/target; never derive target from Inputs |
| MR-06 | close retry reservation persisted before call | attempt count survives restart; no same-cycle duplicate |
| MR-07 | crash with IN_FLIGHT close attempt | no resend until prior attempt resolved; ambiguous => fail closed |
| MR-08 | exact ownership revalidation | foreign/manual/other-instance never closed |
| MR-09 | partial close | mapping remains ACTIVE with reduced volume; retry only later cycle |
| MR-10 | full close | complete/stable absence + WP-05C appends reason-free close event; mapping cleared |
| MR-11 | 3 attempts exhausted/nonretryable | RESET_CLOSE_ERROR; pending intent retained; no force-clear |
| MR-12 | Flat proof incomplete/unstable or canonical mapping remains | no MODE_RESET_COMMITTED |
| MR-13 | MODE_RESET_COMMITTED | Mode/Step/Bounds atomic; FixedLot unchanged; epoch N+1; anchorless |
| MR-14 | crash after append before publish | restart replay produces exactly anchorless epoch N+1 |
| MR-15 | POST_RESET Initial Intent config mismatch | reject before Trade Request |
| MR-16 | POST_RESET no-fill repeated sequentially | INITIAL_ENTRY_RESOLVED accepted; epoch unchanged; next Intent allowed |
| MR-17 | POST_RESET fill | ANCHOR_BOOTSTRAP uses actual VWAP; epoch unchanged; one mapping/geometry |
| MR-18 | duplicate ANCHOR_BOOTSTRAP | Recovery Error; no duplicate levels/mapping |
| MR-19 | restart while anchorless | WAIT_ANCHOR_BOOTSTRAP; no geometry hydration/WP-05C/normal entry |
| MR-20 | EA Inputs change while reset pending | persisted target remains authoritative |
| MR-21 | Mirror ยังเป็นค่าเดิมหลัง valid Mode Reset commit | Bootstrap ซ่อม Mirror จาก Canonical ให้ตรงก่อนเปิด Initial Entry; gate ปิดระหว่างซ่อม |
| MR-22 | shared TP + Reset metadata owner | TP and close fields survive each other's writes; no counter clobber |
| MR-23 | metadata persistence failure | no TP Modify/Close request is sent using non-durable retry state |
| MR-24 | regression Step Reset | existing RESET_COMMITTED semantics and same Anchor preserved |
| MR-25 | fresh FRESH Initial Entry regression | v4 compatibility and INITIAL_BOOTSTRAP epoch 1 unchanged |
| MR-26 | Legacy 7-field metadata migration | TP retry counters preserved; no silent reset |
| MR-27 | Prune while Mode Reset pending/error | Reset-owned retry metadata retained until reset is terminal and mapping is gone |
| MR-28 | Journal reaches 16 MiB during pending reset | Rotation occurs before append; if rotation/append fails, no Trade Request and gate remains closed |
| MR-29 | Snapshot envelope schema 2 with record type 10–12 | New record types rejected; legacy schema compatibility preserved |
| MR-30 | STATE v6 anchorless Export/Restore/Rotate | roundtrip succeeds with no anchor/levels/mapping; invalid residual geometry rejected |
| MR-31 | restart with IN_FLIGHT close and unresolved outcome | no automatic resend; `RESET_CLOSE_UNRESOLVED`, gate closed, operator recovery required |
| MR-32 | restart with close outcome conclusively Full Closed | WP-05C records reason-free Full Close; reset may continue without another Close |
| MR-33 | pending reset and changed EA Inputs on restart | original persisted target/key resumed; new inputs cannot overwrite it |
| MR-34 | TP worker sees Reset-owned Identifier | TP modification skipped for that Identifier during reset |
| MR-35 | Mirror ขาด/เก่าหลัง crash หลัง Canonical commit | สร้าง Mirror ใหม่จาก Canonical ได้เอง; ไม่มีการส่ง Trade Request ก่อนซ่อมสำเร็จ |
| MR-36 | Bootstrap status / runtime-ready gates | pending reset runs only Reset worker; anchorless runs Initial Entry only; normal/TP workers stay gated |
| MR-37 | Canonical commit สำเร็จแต่ Mirror write ล้มเหลว | gate ปิด; ไม่มี POST_RESET Intent; retry ซ่อมจาก Canonical ได้ใน cycle ถัดไป |
| MR-38 | Mirror ถูกเขียนไม่ครบ/เสียหายจาก crash | ตรวจพบว่าไม่สมบูรณ์; สร้างใหม่จาก Canonical; ไม่ยอมรับข้อมูลครึ่งไฟล์ |
| MR-39 | Mirror update สำเร็จและอ่านกลับ | Mode/Step/Bounds/FixedLot/anchorless state ตรง Canonical ก่อนเปิด Initial Entry |
| MR-40 | Mirror identity หรือ FixedLot ไม่ตรง | fail closed; ห้าม auto-repair ทับ identity หรือ FixedLot |
| MR-41 | valid ANCHOR_BOOTSTRAP หลัง Mode Reset | เขียน Mirror ใหม่จาก Canonical ที่มี Anchor แล้ว; read-back ต้องตรงทุก field ก่อนเปิด New Entry Gate |
| MR-42 | Mirror refresh หลัง ANCHOR_BOOTSTRAP ล้มเหลว | ปิดเฉพาะ New Entry Gate; retry แบบ serialized; TP/protection และ close management ของ Position ที่เปิดอยู่ยังทำงานต่อหลัง hydrate + WP-05C reconciliation |

Full no-trade regression remains PO-run. No Trade Requests in unit tests. WP-06E remains unauthorized.

## 11. CTO Decisions After Feasibility Review

ข้อสรุปต่อไปนี้เป็นข้อกำหนดของแบบฉบับปรับปรุง:

1. **Metadata หลัง Reset:** เก็บข้อมูล retry ของ Position ที่ Reset เป็นเจ้าของไว้ตลอดช่วง Reset รวมถึงกรณี error; ห้าม `PruneExcept` ลบทิ้งก่อน Reset จบ เมื่อ Reset commit สำเร็จและไม่มี Mapping ที่เกี่ยวข้องแล้ว จึงอนุญาตให้ prune ได้ โดย `last_committed_mode_reset_key` คงอยู่ใน Canonical state เพื่อการตรวจสอบ
2. **Journal Rotation:** Storage/Journal layer เป็นเจ้าของการตรวจพื้นที่และเรียก Rotation ไม่ให้ TP หรือ Reset worker จัดการไฟล์ Journal เอง เมื่อ Rotation หรือการบันทึก Intent/การจอง attempt ไม่สำเร็จ ต้องไม่ส่ง Trade Request และคง Gate ปิด
3. **Journal เต็มระหว่าง Reset:** ห้ามข้ามการบันทึกเพื่อให้ Reset เดินต่อ; คง pending state และหยุดงานที่ต้องส่งคำสั่งซื้อขายจนกว่าจะแก้ปัญหาพื้นที่/การจัดเก็บได้ หากบันทึก pending state เองไม่ได้ ให้ fail closed และแจ้ง Recovery Error
4. **Anchorless Config:** เพิ่ม accessor แยก `TryGetAnchorlessConfig` แทนการเปลี่ยนความหมายของ `TryGetPersistedConfig` ซึ่งมีผู้เรียกใช้อยู่หลายจุด
5. **Inputs เปลี่ยนระหว่าง Reset:** Target ที่บันทึกไว้แล้วเป็นตัวจริงจน Reset จบ; ไม่แก้ Target และไม่เริ่ม Reset ซ้อน หลัง Anchor ใหม่ถูกสร้างแล้วจึงตรวจ Inputs อีกครั้ง
6. **TP กับ Reset:** TP Manager ข้าม Position Identifier ที่ Reset เป็นเจ้าของในรอบนั้น ไม่ใช้แค่การสลับลำดับ worker
7. **Anchor Bootstrap:** ต้องยืนยันว่ามี Position ที่เป็นของ Instance นี้เพียงหนึ่งรายการ และเป็น ANCHOR mapping เท่านั้น; หากมี Position อื่นหรือหลายรายการให้หยุดแบบ fail closed
8. **Crash ขณะ Close:** ใช้นโยบายที่ Product Owner อนุมัติใน §7.3 คือ หากผลคำสั่งเดิมยังไม่ชัดเจนหลังเปิดระบบกลับมา ให้หยุดรอผู้ใช้ตรวจสอบ ห้ามส่ง Close ซ้ำอัตโนมัติ

## 12. Product Owner Decision

**Lifecycle Mirror policy — Product Owner approved (2026-12-04):** Mirror ต้องถูกอัปเดตให้ตรงกับ Canonical หลัง Mode Reset commit ไม่ใช่ปล่อยค่าเก่าค้างไว้

ข้อกำหนดที่ CTO นำไปใช้ใน Architecture นี้:
- Canonical Journal/Snapshot เป็นแหล่งข้อมูลจริงเพียงแห่งเดียว
- เขียน Mirror หลัง Canonical commit เท่านั้น; Mirror ไม่สามารถย้อนหรือเปลี่ยน Canonical ได้
- ถ้าโปรแกรมหยุดก่อน Mirror update สำเร็จ ให้ Bootstrap ซ่อม Mirror จาก Canonical โดยอัตโนมัติ
- ระหว่าง Mirror ไม่ตรงหรือซ่อมไม่สำเร็จ ให้ปิด Trade Gate ไว้ก่อน
- Identity และ FixedLot mismatch ยังคง fail closed; ห้าม auto-repair ทับค่าเหล่านี้

## 13. Approval Gates

- Gate A: CTO Architecture ปรับตามผล Feasibility Review แล้ว (เสร็จ)
- Gate B: Product Owner อนุมัติ Technical Contract ฉบับเต็ม รวมถึง Lifecycle Mirror policy และ schema changes (record schema v5, envelope schema v3, record types 10–12, STATE v6, Initial Intent v5, shared metadata owner) แล้ว เมื่อ 2026-12-04
- Gate C: **CLEARED FOR IMPLEMENTATION (2026-12-04)** — CTO ตรวจ Schema 2/Schema 1, anchorless Canonical projection, เงื่อนไขซ่อม Mirror จาก committed reset, timer-driven startup repair, ข้อจำกัด commit-marker/read-back และ post-ANCHOR_BOOTSTRAP refresh/failure isolation (§8.6) แล้ว; ผลนี้คือ clearance ไม่ใช่ code approval
- Implementation status (2026-12-06): CTO Code Review รอบแรก (2026-12-05) = REQUEST CHANGES 7 ข้อ; remediation เสร็จและ Product Owner รัน no-trade test ผ่านทุกไฟล์; CTO Code Review รอบสอง (2026-12-06) = REQUEST CHANGES เรื่อง POST_RESET Initial Entry ถูก Normal Entry Gate บล็อก — remediation เสร็จ (`GridRuntimeGates.mqh`, §11.1 metadata retention, `test_grid_ea_runtime_gates.mq5`) และ Product Owner รัน no-trade test ครบทุกไฟล์ของรอบนี้แล้วรายงานว่าผ่านหมด
- Documentation status (2026-12-06, after round 3): CTO Code Review รอบสาม = REQUEST CHANGES เฉพาะเอกสาร — (1) สถานะ gap ใน `IMPLEMENTATION_REPORT.md` §7 ไม่ตรงกับ §11 และไม่ระบุข้อที่ขวางการปิด WP, (2) หัวเอกสาร/§13 ของเอกสารนี้ไม่ตรงสถานะ review, (3) trailing whitespace ใน staged handoff file. แก้เอกสารครบแล้ว: §7 ของรายงานเป็น acceptance classification (Gap 3 = BLOCKING, Gap 7 = เสนอเลื่อน, Gap 5 = ปิดพร้อมหลักฐาน), หัวเอกสารและ §13 นี้ตรงสถานะรอบ 3, handoff ไม่มี trailing whitespace ใน working tree; **ไม่มีการเปลี่ยน Source Code/Test และไม่เปลี่ยนข้อกำหนดที่ Product Owner อนุมัติ**. Gate C ยังคงเป็น clearance ไม่ใช่ code approval; ประเด็น instance เก่าที่ไม่มี Mirror ยังรอ CTO ตัดสิน (`IMPLEMENTATION_REPORT.md` §12.3); ยังไม่มี commit/push
- Gap 3 evidence (2026-12-06): traceability §13.2 และ integrated no-trade suite §13.3 อยู่ใน `IMPLEMENTATION_REPORT.md`; Product Owner รายงาน no-trade tests ผ่านทุกไฟล์หลังแก้ accessor (§13.5/§13.9). เป็นหลักฐาน ไม่ใช่ code approval
- §7.4 foreign-flatness resolved (2026-12-06): CTO/PO เลือก Option A — WP-05C `GridOpenPositionSnapshot.mqh` ยอมรับ stable empty Owned Set ขณะ Foreign/manual/other-instance Positions เปิดอยู่ และ Scenario 8 ถูกทดสอบเป็น commit สำเร็จโดยไม่แตะ foreign (WP-05C `IMPLEMENTATION_REPORT.md` §17; WP-06D §13.10). Product Owner รัน no-trade tests ใหม่บน build หลังแก้แล้ว **ผ่านทั้งหมด (2026-12-07)** — นับเป็นหลักฐาน Test ได้แล้ว แต่ยังไม่ใช่ CTO approval; MT-2…MT-8 มี test แล้วใน `test_grid_mirror_repair.mq5` (2026-12-07, WP-06D `IMPLEMENTATION_REPORT.md` §14) และ **PO รัน PASS 14/14 tests, 267/267 assertions (§14.5)** — CTO Review รอบ 4 ไม่ผ่าน (R1–R3) และ Implementer ทำ remediation แล้ว (§14.8: MT-7 serialized cycles, per-case cleanup, MT-2 wording) ด้วย compile 0/0 และ **Product Owner รันไฟล์ปัจจุบันแล้ว PASS 14/14 tests, 542/542 assertions (§14.5)** — รอ CTO Review รอบ 5; ยังไม่มี commit/push

- Current status (2026-12-08): WP-06D Source Code / No-Trade Test implementation ผ่าน CTO Formal Code Review รอบ 7; Product Owner รายงาน No-Trade Tests ทุกไฟล์ PASS. Strategy Tester acceptance ยัง pending และต้องได้รับอนุมัติแยกก่อนเริ่ม WP-06E
