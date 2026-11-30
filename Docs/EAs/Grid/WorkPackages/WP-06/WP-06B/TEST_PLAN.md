# WP-06B — Focused Test Plan

สถานะ: CTO Design — finalized minimal Grid V1 test plan; implementation NOT authorized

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
