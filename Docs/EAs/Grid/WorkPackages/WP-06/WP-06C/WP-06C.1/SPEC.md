# WP-06C.1 — Initial Entry & Atomic Bootstrap

สถานะ: IMPLEMENTATION AUTHORIZED โดย Product Owner วันที่ 2026-12-01  
Implementer: Product Owner เป็นผู้เลือก (Codex หรือ Freebuff)

## Objective
ทำให้ Grid Instance ใหม่สามารถรอราคาเข้า Bounds, ส่ง Initial Entry ได้อย่างปลอดภัย และเมื่อมีหลักฐาน Fill/Position ครบถ้วน จึงตั้งค่า Grid จากค่าที่บันทึกไว้ตอนส่งคำสั่งและราคาที่ Fill จริง โดยทุกขั้นตอนต้องกู้คืนได้และไม่ส่งคำสั่งซ้ำจากผลลัพธ์ที่คลุมเครือ

## Source of Truth
- WP-06C shared contract: [../SPEC.md](../SPEC.md)
- WP-06C full test plan: [../TEST_PLAN.md](../TEST_PLAN.md)
- Approved architecture findings: [../DESIGN_REVIEW.md](../DESIGN_REVIEW.md)
- Decisions: [../../WP-06_DECISIONS.md](../../WP-06_DECISIONS.md)
- Repository rules: [../../../../../../../AGENTS.md](../../../../../../../AGENTS.md)

หากข้อความในเอกสารนี้กับ shared SPEC/TEST_PLAN ขัดกัน ให้หยุดและแจ้ง CTO; ห้ามเดาหรือเปลี่ยน Contract เอง

## Scope
1. Fresh storage ต้องสร้าง durable empty pre-configuration STATE snapshot ที่ checkpoint sequence 0 ก่อน append Initial Intent.
2. บันทึก Typed INITIAL_ENTRY Intent พร้อม immutable request-time snapshot ให้ครบ: Symbol, Instance ID, Magic, Mode, Lower/Upper Bounds, Grid Step และ Fixed Lot ก่อนเรียก Trade Adapter.
3. ใช้ WP-06A validation/Fixed Lot authority เดิม ห้ามสร้าง canonical Fixed Lot store ใหม่หรือทำ legacy migration ซ้ำ.
4. Initial Entry ใช้ executable-side quote และ inclusive Bounds; นอก Bounds ห้ามส่ง request.
5. จัดการ accepted/rejected/terminal no-fill และ restart ตาม contract. Intent ที่ไม่มี durable Execution Result เป็น ambiguous send: Recovery Error และห้าม resubmit.
6. Initial no-fill ต้อง append durable INITIAL_ENTRY_RESOLVED (Type 8) ก่อนอนุญาต retry; retry ใหม่ capture Inputs ปัจจุบัน.
7. เมื่อมี finalized WP-06B fill evidence ให้ยืนยัน exact Order/Deal, one Position Identifier, aggregate volume และ complete/stable Position snapshot ที่มี POSITION_PRICE_OPEN.
8. คำนวณ Anchor จาก Deal จริงหรือ weighted Deal VWAP; เปรียบเทียบ POSITION_PRICE_OPEN ภายในหนึ่ง Symbol tick.
9. ถ้า Deal VWAP อยู่นอก captured Bounds ให้ Recovery Error; เก็บหลักฐาน ห้ามเลื่อน Bounds, สร้าง geometry/Anchor ปลอม หรือปิด Position อัตโนมัติ.
10. Atomic INITIAL_BOOTSTRAP (Type 9) ต้อง commit captured config, Config Epoch 1, actual Anchor, geometry, Anchor Mapping และ ACTIVE ใน record เดียว; append/flush ก่อน publish; replay ต้อง idempotent.
11. รองรับ Production Snapshot Storage envelope v2 พร้อมอ่าน v1 เดิมได้; STATE payload v5 เป็นคนละ version. หาก standalone GridEntryMappingStorage adapter ยังอยู่ใน test surface ให้คง backward readers และ version/type limits ตาม shared SPEC.
12. เพิ่ม/ปรับ no-trade unit tests และเชื่อม Production EA initial-entry path เฉพาะเท่าที่จำเป็นสำหรับ C.1.

## Out of Scope
- Normal Grid candidate entry/runtime และ Position Mapping ของ Grid Level ปกติ (WP-06C.2)
- Manual Mapping UI/resolver operation; คงเพียง compatibility seam ตาม D-06-10
- TP, close, Mode/Step reset (WP-06D)
- Strategy Tester trading, Demo/Live, real Trade Requests in Unit Tests
- True terminal restart/power-loss proof (แยก D-06-06)
- Multi-Position-per-Request

## Required Safety Contract
- Persist + flush Intent ก่อน Trade Request; failure = no request.
- Accepted/PLACED ไม่ใช่ Fill และไม่ทำให้ Anchor/ACTIVE เกิดขึ้น.
- Unresolved request suppresses duplicate requests.
- Restore ต่อได้เฉพาะเมื่อมี durable accepted Execution Result และ positive exact Order Ticket.
- Missing Execution Result หลัง restore = ambiguous dispatch; Recovery Error; never auto-resubmit.
- No-fill retry ทำได้หลัง Type 8 durable commit เท่านั้น.
- Bootstrap ทำได้เมื่อ exact completed-fill + stable Position evidence ผ่านทุก validation.
- Type 9 append/flush failure ต้องไม่มี partial publication; append success/publish failure ต้อง gate closed และ recover ด้วย replay.
- C.1 Unit Tests ใช้ Fake ports เท่านั้น ไม่มี CTrade/OrderSend/Trade Request.
- ห้ามเปลี่ยน API/contract ของ WP-06A/B/WP-05C นอกเหนือจาก backward-compatible extensions ที่จำเป็นและระบุใน shared SPEC.

## Approved Decisions
- D-06-03 Initial Intent / Atomic Bootstrap.
- D-06-08 immutable request-time configuration snapshot.
- D-06-09 out-of-Bounds fill slippage => Recovery Error, preserve evidence, no automatic close.
- D-06-10 future Manual Mapping compatibility seam; no UI/manual resolver implementation in this card.

## Test Coverage
ต้องครอบคลุม C-01..C-13, C-23..C-37, C-45, C-46, C-48 และ C-49 ตาม shared TEST_PLAN. C-50..C-57 เป็น future compatibility tests ไม่ใช่การบังคับสร้าง Manual Mapping UI.

## Acceptance Criteria
- ทุก C.1 tests และ relevant full no-trade Grid Regression PASS ตามผู้ใช้รายงาน.
- ทุก affected MQL5 program compile ได้ 0 errors, 0 warnings; หาก environment compile ใช้ไม่ได้ต้องรายงานข้อจำกัดพร้อมหลักฐาน.
- ไม่มี Trade Request ใน Unit Tests; ไม่มี Demo/Live/Strategy Tester trading.
- IMPLEMENTATION_REPORT.md ระบุ changed files, behavior, tests added/run, exact compile evidence, tests not run และ remaining issues.
- CTO Formal Code Review จะเริ่มหลังผู้ใช้รายงาน Compile/Test PASS เท่านั้น.
- ไม่ Commit/Push.

## Implementation Boundary
ทำเฉพาะ WP-06C.1. ห้ามเริ่ม WP-06C.2 แม้พบงานที่เกี่ยวข้อง; บันทึก dependency แล้วหยุดให้ CTO/PO ตัดสินใจ.
