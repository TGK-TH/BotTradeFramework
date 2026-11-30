# WP-06B — Focused Test Plan

สถานะ: CTO Design Sign-off — APPROVED (2026-11-30); implementation NOT authorized. Product Owner approved D-06-07. See [DESIGN_REVIEW.md](DESIGN_REVIEW.md) for review disposition.

## Test Principles
- ทดสอบเฉพาะ failure/success paths ที่จำเป็นต่อความถูกต้องของ Grid V1
- Unit Tests ใช้ fake Event, History, Deal, Reducer และ Snapshot; ห้ามส่ง Trade Request
- D-06-02 R-03 เป็นหลักฐาน Tester BUY หนึ่ง Request/หนึ่ง Deal เท่านั้น ไม่ใช้แทนการทดสอบ SELL หรือ partial fills
- True Terminal Restart และ power-loss durability ไม่ใช่ Acceptance Claim ของ WP-06B; ติดตามแยกใน D-06-06

## Required Tests

| ID | Scenario | Expected |
|---|---|---|
| B-01 | Valid Entry Deal; DEAL_ORDER ตรงกับ persisted Order Ticket | บันทึก Deal Association ถูก Request เพียงหนึ่งครั้ง |
| B-02 | Partial Deals หลายรายการจาก Order เดียวกันและ Position Identifier เดียว | ทุก Deal ถูกเก็บ; aggregate volume ไม่เกิน Requested Volume; คำนวณ volume-weighted fill price ได้ถูกต้อง |
| B-03 | Deal Ticket เดิมถูกพบซ้ำ | Evidence เหมือนเดิมเป็น no-op; หาก field ใดต่างกันต้อง Recovery Error และไม่ double-count |
| B-04 | Callback ถูกพลาดหรือ pending queue overflow | queue capacity 128 ทำให้เกิด recovery-needed signal; exact-order History fallback ประมวลผลไม่เกิน 32 records/cycle และไม่เกิน 256 records/window; หากเกิน cap ต้อง fail closed ไม่ truncate evidence |
| B-05 | History Order/Deal selection หรือ required property read ล้มเหลว/ไม่ครบ | ห้ามสรุปว่าไม่มี Fill; Request unresolved และ Entry Gate ปิด |
| B-06 | Deal ไม่ตรง Symbol/Magic/direction/entry type หรือมี invalid Ticket/Position ID/Volume/Price | ไม่สร้าง Association; fail closed ตามประเภทความผิดปกติ |
| B-07 | Order เดียวให้หลาย Position Identifiers หรือ aggregate volume เกิน Request | Recovery Error; ห้าม Mapping/ACTIVE ภายใต้ contract ปัจจุบัน |
| B-08 | ตรวจลำดับ Deal Association → complete/stable Position Snapshot → WP-05C | WP-05C Mapping ได้หลัง durable evidence เท่านั้น; หากเรียกก่อนต้องคง unresolved/orphan และ gate ปิด |
| B-09 | Persist/reload/replay versioned Deal evidence รวมถึง legacy record ที่ field ไม่ครบ | v2 evidence คงค่าและ idempotency หลัง replay; ห้าม fabricate Order Ticket/Deal Price จาก legacy record |

## Additional Required Tests (Design Review Closure)

| ID | Scenario | Expected |
|---|---|---|
| B-10 | Accepted execution result has Order Ticket 0/missing/invalid | Recovery Error; no heuristic correlation |
| B-11 | Order remains active, including `ORDER_STATE_PARTIAL` | No finalization or Mapping; Request remains pending and Entry Gate closed |
| B-12 | Terminal FILLED Order with complete consistent exact-order Deal set | Durable finalization only after complete scan; finalized fill projection is available |
| B-13 | Terminal CANCELED Order with positive partial Deals | Accept only one Position Identifier and stable Position volume equal to aggregate Deal volume within Symbol volume-step precision |
| B-14 | Terminal normal Order with zero Deals and complete History | Durable no-fill resolution; clear unresolved Request and return target to READY. Incomplete History must not resolve it |
| B-15 | Identical duplicate Deal evidence via callback, History, Journal replay and Snapshot restore; then same Ticket with changed field | Exact duplicate is no-op; changed evidence is Recovery Error; no double count |
| B-16 | Unseen Deal appears after durable finalization | Recovery Error; exact known duplicate remains no-op |
| B-17 | More than 32 matching Deals across worker cycles; more than 256 selected History records | Paginate at max 32 new evidence records/cycle; >256 selected records fails closed |
| B-18 | HistorySelect, ticket enumeration, DEAL_ORDER or required matching Deal property read fails | Mark acquisition incomplete; retry counter counts failed/incomplete full acquisitions, not successful pagination cycles |
| B-19 | Read STATE Snapshot v1/v2 and legacy Deal v1; persist/replay/compact Deal v2 and finalization record | Backward readers preserved; no fabricated legacy fields; Journal schema v3 gates record type 7 |
| B-20 | Typed INITIAL_ENTRY has no normal Config Epoch | Correlator accepts typed projection without creating normal Config/Anchor/Epoch; WP-06C retains Bootstrap ownership |
| B-21 | Attempt Mapping before finalized Deal set and stable Position snapshot; then correct handoff | Earlier Mapping rejected; order is finalized Deal set → complete/stable Position Snapshot → WP-05C reconciliation → WP-06C Mapping/Bootstrap |

## Focused Regression
รันเฉพาะ test suites ที่ได้รับผลกระทบ:
- Entry Adapter/Pipeline และ accepted-request persistence
- Mapping Reducer / Snapshot Storage
- Runtime Restoration
- Open Positions Snapshot / Reconciliation

ยืนยันว่า Unit Tests ทุกไฟล์ไม่เรียก Trade API

## Separate Strategy Tester Evidence
D-06-02 R-03 ปิดแล้วและให้หลักฐาน observed BUY path: callback capture, exact Order/Deal lookup, Position Identifier และ same-run recovery. ข้อจำกัดที่ยังไม่พิสูจน์:
- SELL symmetry
- partial-fill/multi-Deal behavior
- True EA/Terminal restart
- power-loss durability

หาก WP-06B implementation จำเป็นต้องยืนยัน broker/Tester behavior เพิ่ม ให้เสนอ Probe/Tester test ที่แยกขอบเขตและขออนุมัติ Product Owner ก่อนส่ง Trade Request; ห้ามขยาย Unit Tests ให้ส่งคำสั่งซื้อขาย
