# WP-05C — Open Positions Reconciliation

**สถานะ: APPROVED — Product Owner อนุมัติ Design/Scope 2026-11-25**
**Implementation: AUTHORIZED 2026-12-06 (Foreign Position flatness correction — `FOREIGN_POSITION_FLATNESS_FREEBUFF_HANDOFF.md`)**
**Dependencies:** WP-05A และ WP-05B

## 1. วัตถุประสงค์

สร้าง Authoritative Open Positions Reconciliation ที่แปลง Complete/Stable Live Position Snapshot เป็น Durable Position Mapping / Volume / Ticket / Full Close Facts ให้ Canonical Reducer และ Runtime Coordinator โดยไม่สร้าง Mapping หรือ State Machine ซ้ำ

## 2. Source Inspection Findings

- `CTGKGridPositionReconciler` ปัจจุบันเป็น Reset/Close-confirmation component; `STGKGridPositionRecord` เก็บเพียง Ticket, Symbol และ Magic Number
- `CountLiveOwnedPositions()` คืนค่าเป็น Count และอ่าน Symbol/Magic เท่านั้น; ไม่มี Position Identifier, Volume หรือ Complete Position Records สำหรับ Position Lifecycle Reconciliation
- ดังนั้น Component เดิมไม่ใช่ Authoritative WP-05C Snapshot Adapter โดยตรง; สามารถ reuse เฉพาะ Ownership Predicate/แนวทาง Fresh Scan ได้ แต่ต้องไม่ทำให้ Reset Close semantics เปลี่ยน
- WP-05C ต้องมี Full Snapshot DTO/Port ที่เก็บ Position Identifier, Ticket, Symbol, Magic และ Volume พร้อม Failure/Completeness semantics

## 3. In Scope

- แยก Live Position Snapshot Acquisition ออกจาก Pure Reconciliation Policy ผ่าน Testable Port/Interface
- Enumerate Account Positions ทั้งหมด; หาก Enumeration, Ticket Selection หรือ Required Property Read ใดล้มเหลว ให้ Snapshot ทั้งชุด Invalid
- Capture Position Identifier, Position Ticket, Symbol, Magic Number และ Volume
- พิสูจน์ Snapshot Completeness/Stability ก่อน Mutation; ใช้สอง Full Scans ที่ Position Set และ Relevant Fields ตรงกัน หรือ Contract การ Retry ที่เทียบเท่าและพิสูจน์ได้
- Acquire และ Consume Accepted Snapshot ภายใน Serialized EA Event เดียวกัน; ห้าม Queue หรือ Apply Observation ที่ stale หลัง Reconciliation/Entry Confirmation รอบใหม่
- สำหรับ Full Close ต้อง Validate Current executable-side quote ณ เวลาที่ Consume Stable Snapshot (BUY=Ask, SELL=Bid) และคำนวณ Post-close State ตาม WP-05A.2
- Filter exact Symbol + Instance Magic หลัง Full Account Scan ผ่านเท่านั้น
- Match Durable Mapping ด้วย Position Identifier; Ticket เป็น Refreshable Operational Handle
- Volume ลดลง: Partial Close / Position Metadata Update; Mapping และ ACTIVE คงอยู่เมื่อ Volume ยังมากกว่าศูนย์
- Volume เท่าเดิม: ไม่มี State Mutation เว้นแต่ Ticket เปลี่ยน
- Volume เพิ่มขึ้นสำหรับ Hedging Position Identifier เดิม: Conflicting Evidence / Fail Closed
- Mapping ที่หายไปจาก Complete/Stable Snapshot: Reason-free Full Close ผ่าน Durable Transition ของ WP-05A.2
- Owned Live Position ที่ไม่มี Mapping หรือ Valid Unresolved Entry Request: Orphan / Fail Closed
- ส่ง Validated Position Projection และผล Reconciliation ให้ Runtime Coordinator
- รักษา Entry Deal Association correlation pipeline เดิม; หากจำเป็นต้องอ่าน Deal History เพื่อ Entry Fill Correlation ให้จำกัดเฉพาะ Entry Deals เท่านั้น

## 4. Out of Scope

- Closing Deal History เพื่อยืนยัน Full Close
- TP/NON_TP, SL/Manual classification, Close Price หรือ Close Reason inference
- Production `OnTradeTransaction` Integration (WP-05D)
- Order Execution, Demo/Live Trading หรือ Trade Requests
- เปลี่ยน Entry Selection, Grid Geometry หรือ Trading Behavior

## 5. Approved Architecture Constraints

- Full Close เกิดจากการที่ Position Identifier ที่มี Durable Mapping หายไปจาก Complete/Stable Open Positions Snapshot
- ห้ามตีความ Scan Failure, Partial Scan หรือ Unstable Scan ว่าไม่มี Position; Complete/Stable Scan ที่ Owned Projection ว่าง (แม้ Account Position Total ≠ 0 เพราะ Foreign/manual/other-instance Positions) เป็นหลักฐานว่า Instance นี้ flat ได้ตาม §8.2
- Position Identifier เป็น Canonical Lifecycle Identity; Position Ticket เป็น Operational Handle
- Partial Close ไม่ลบ Mapping และไม่เปลี่ยน Anchor/Level ออกจาก ACTIVE ขณะที่ Volume ยังเหลือ
- Full Close เป็น Reason-free Atomic Durable Transition; Mapping Removal และ Anchor/Level State Update ต้องอยู่ใน Journal Transition เดียว
- State-based idempotency; ไม่เพิ่ม Processed Close Event Registry
- Entry Deal Association ที่มีอยู่ยังคงแยกจาก Closing Deal History
- Open Positions Snapshot ไม่สามารถสร้างประวัติ Position ที่เปิดและปิดทั้งหมดระหว่าง EA Offline หรือระหว่าง Observation กลับมาได้ และไม่ให้ Close Reason/Close Price/Partial-Close History; ข้อมูลเหล่านี้ไม่ใช่ Requirement ของ Grid State Contract ที่อนุมัติแล้ว

## 6. Acceptance Criteria

- [ ] Failed/Incomplete/Unstable Snapshot ไม่มี Durable State Mutation
- [ ] Foreign/Manual/Other Instance Positions ไม่ถูก Adopt หรือแก้ไข
- [ ] Complete/Stable Scan ที่ Owned Set ว่างพิสูจน์ Instance flat ได้ แม้ Account Position Total ≠ 0 จาก Foreign Position
- [ ] Identifier เป็น Mapping Key; Ticket Refresh ไม่สร้าง Position Lifecycle ใหม่
- [ ] Partial Close ปรับ Volume/Ticket และคง ACTIVE
- [ ] Full Close ทำได้เมื่อ Position หายจาก Complete/Stable Snapshot เท่านั้น
- [ ] Full Close ใช้ Reason-free Durable Transition และไม่อ่าน Closing Deal History
- [ ] Full Close State ใช้ Current executable-side quote ณ เวลาที่ Consume Stable Snapshot; BUY ใช้ Ask, SELL ใช้ Bid; ห้ามใช้ Quote/Snapshot ที่ stale
- [ ] Orphan/Conflicting Evidence เข้า Fail Closed โดยไม่เดา Mapping
- [ ] Duplicate Snapshot/Reconciliation เป็น Idempotent
- [ ] Storage Append/Apply Failure ไม่เกิด Partial In-memory Transition
- [ ] Tests ใช้ Fake Position Snapshot/Ports และไม่มี Trade Request

## 7. Dependencies / Gate

ต้องใช้ Restore Contract จาก WP-05B และ Canonical Persistence Contract จาก WP-05A.2/WP-05A.3

การ Implement ต้องได้รับ Product Owner Approval แยกต่างหาก และต้องรัน Latest no-trade Grid Regression Baseline ก่อน Source Change

---

## 8. Technical Contract Addendum (CTO Preparation — 2026-11-27)

ส่วนนี้ทำให้ Approved Scope เชื่อมกับ Source API ปัจจุบันได้โดยไม่เปลี่ยน Product Behavior

### 8.1 Component Boundary

- คง `CTGKGridPositionReconciler` เดิมไว้สำหรับ Reset/Close-confirmation; WP-05C เพิ่ม Snapshot Acquisition component แยกต่างหาก ไม่ขยายความหมายของ `CountLiveOwnedPositions()` ให้เป็น Authoritative Snapshot
- เพิ่ม Read-only Snapshot DTO/Port และ Production MT5 Adapter ที่อ่าน Position Identifier, Ticket, Symbol, Magic และ Volume ครบทุก Position
- แยก Reconciliation Policy/Orchestration ออกจาก MT5 Account API และแยก Mapping Journal Port ออกจาก `CTrade` Execution Port
- Reducer ยังคงเป็น Canonical Mapping/State Authority; Coordinator ยังคงเป็น Runtime/Engine Authority

### 8.2 Snapshot Freshness and Stability

- ใช้สอง Full Account Scans ใน serialized EA event เดียวกัน และเปรียบเทียบ Owned Position Set แบบไม่ขึ้นกับลำดับ Enumeration
- ต้องตรวจ Enumeration count, Ticket selection และ Property Read ทุกขั้นตอน; failure ใด ๆ ทำให้ Snapshot ใช้ไม่ได้ทั้งชุด
- Snapshot ต้องมี Acquisition Generation, Consumed flag/token และ Reducer Base Sequence; Consume ปฏิเสธ Token ที่เก่ากว่า/ถูกใช้แล้ว หรือ Base Sequence ไม่ตรงกับ Reducer ปัจจุบัน
- ห้าม Queue accepted snapshot; Acquisition และ Consume ต้องอยู่ใน Event เดียวกัน
- Empty Owned Set ยอมรับได้เมื่อ (1) Full Scan ทั้งสองรอบสำเร็จ (2) ทุก Position ที่ Enumerate ผ่าน Ticket selection และ Required Property Read (3) ทั้งสองรอบรายงาน Account Position Total ตรงกัน (4) Owned Position Set (Symbol + Instance Magic) ตรงกันแบบไม่ขึ้นกับลำดับ และ (5) Owned Position Set ทั้งสองรอบว่าง
- Account Position Total ที่ไม่ใช่ศูนย์เพราะ Foreign/manual/other-instance Positions ไม่ทำให้ Empty Owned Set ถูกปฏิเสธ; ไม่ต้องเปรียบเทียบรายละเอียดของ Foreign Position ระหว่างสองรอบ นอกเหนือจาก Full-scan validation และ Account Total ที่ตรงกัน
- Scan ที่ล้มเหลว/ไม่สมบูรณ์, Total ไม่ตรงกัน หรือ Owned Set ไม่ตรงกัน ยังคง Invalid/Unstable และห้ามใช้พิสูจน์ Flatness

### 8.3 Durable Batch Transaction

- หนึ่ง Stable Snapshot อาจสร้างหลาย Metadata/Full Close updates; ทั้งหมดต้อง Persist เป็น Journal Record เดียวชนิด `TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE` ด้วย Versioned Reconciliation Batch payload
- Reducer ต้อง Validate/Apply sub-events แบบ Transactional; malformed/conflicting event หนึ่งรายการต้องทำให้ทั้ง Batch ไม่เปลี่ยน In-memory State
- Append/Flush failure ต้องไม่เปลี่ยน Reducer/Coordinator; หาก Journal Append สำเร็จแต่ Apply หลัง Append ล้มเหลว ให้ Fail Closed และ Recovery จาก Journal เท่านั้น
- No-op batch ไม่ Append และไม่เพิ่ม Sequence; Duplicate Snapshot ต้องไม่สร้าง Full Close ซ้ำ
- ต้องรักษา Legacy Lifecycle Payload replay compatibility

### 8.4 Unresolved Entry Evidence

- Snapshot เพียงอย่างเดียวห้ามสร้าง Position Mapping หรือเดา Target
- Owned Live Position ที่ไม่มี Mapping จะไม่ถูก Adopt; อนุญาตให้คงเป็น unresolved evidence ได้เฉพาะเมื่อ Position Identifier เชื่อมโยงกับ Durable Entry Deal Association ของ Single Valid Unresolved Entry Request ได้
- ต้องเพิ่ม Read-only Deal Association projection ให้ Reconciliation Policy ตรวจ Request ID, Position Identifier และ Associated Volume ได้โดยไม่แก้ Deal state
- กรณี evidence ไม่ครบให้ Request คง unresolved และ Target ไม่เป็น ACTIVE; ถ้าไม่สามารถพิสูจน์ว่า Live Position เป็นของ Request ที่ unresolved ให้ Fail Closed เป็น Orphan

### 8.5 Runtime Gate Release

- หลัง Durable Batch สำเร็จ ให้สร้าง Runtime Hydration Projection ใหม่จาก Canonical Reducer เท่านั้น
- เพิ่ม Explicit Coordinator API สำหรับ Release Gate หลังตรวจ Accepted Snapshot และ Reducer Projection ตรงกันครบ (Identity/Symbol/Magic/Config Epoch/Identifier/Target/Ticket/Volume/Unresolved Request)
- Release API ต้องใช้ Quote ปัจจุบันที่ Valid; Full Close ใช้ BUY=Ask / SELL=Bid ณ Consume Time
- Release Gate ไม่สร้าง Candidate; รีเซ็ต Quote Baseline และอนุญาต Price Processing ใน Event ถัดไป
- Hydration/Release failure หลัง Durable Commit ต้องคง Fail Closed; Recovery ต้องเริ่มจาก Reducer/Journal ห้ามสร้าง compensating state เอง

### 8.6 Proposed New Modules

- `GridOpenPositionSnapshot.mqh`: Snapshot DTO, fakeable acquisition port, read-only MT5 port, stable two-scan acquisition
- `GridOpenPositionReconciliation.mqh`: diff policy, freshness guard, durable batch coordination, canonical Coordinator hydration and Gate release
- ชื่อไฟล์เปลี่ยนได้โดย Implementer หาก responsibility และ API boundary คงเดิม
