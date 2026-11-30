# WP-06B — Trade Event Intake & Entry Deal Correlation

สถานะ: CTO Design Sign-off — APPROVED (2026-11-30); implementation NOT authorized. Product Owner approved D-06-07 terminal fill/no-fill behavior on 2026-11-30. ดู [DESIGN_REVIEW.md](DESIGN_REVIEW.md) สำหรับ review disposition.

## Objective
เชื่อม Entry Request ที่บันทึกถาวรแล้วกับ Entry Deal จริงของ MT5 ด้วย Order Ticket ที่ตรงกันทุกประการ ก่อนส่งหลักฐานให้ WP-05C ตรวจสอบ Position และทำ Mapping

## Scope — Minimum Required
1. รับ TRADE_TRANSACTION_DEAL_ADD ผ่าน OnTradeTransaction แบบสั้น ๆ โดยเก็บ Deal Ticket ลง bounded queue/dirty set เท่านั้น ห้ามแก้ Reducer, เขียน Journal, ทำ Mapping หรือสแกน History ใน callback
2. ประมวลผลแบบ serialized นอก callback: อ่าน Deal จาก History แล้วจับคู่ด้วย DEAL_ORDER == persisted Order Ticket ของ accepted unresolved Request เท่านั้น
3. ตรวจสอบข้อมูลที่จำเป็น: Deal Ticket, Order Ticket, Entry/Deal direction, Symbol, Magic, Position Identifier, Volume และ Deal Price
4. รองรับหลาย Deals จาก partial fills ได้เฉพาะเมื่อทุก Deal มี Position Identifier เดียวกัน และ aggregate volume ไม่เกิน Requested Volume; ราคา Anchor ใช้ volume-weighted average ของ Deal Price จริง
5. Deal evidence เป็น provisional จนกว่า exact-order History scan จะ complete และ History Order จะเป็น terminal; บันทึก durable `ENTRY_ORDER_FINALIZED` ก่อนอนุญาตให้ WP-06C ทำ Mapping/Bootstrap
6. Deal Ticket ซ้ำพร้อม evidence tuple เหมือนเดิมต้องเป็น idempotent no-op ทั้ง live apply, Journal replay และ Snapshot restore; Ticket เดิมแต่ field ใดต่างกันต้องเป็น Recovery Error
7. มี bounded exact-order History fallback เมื่อ callback หาย, queue overflow หรือเริ่มทำงานโดยมี accepted unresolved Request และ Order Ticket ที่บันทึกไว้แล้ว
8. Terminal normal Request ที่ complete History ยืนยันว่าไม่มี Deal ต้องบันทึก durable no-fill resolution และคืน target สู่ READY; terminal partial fill ที่มี Deal ถูกต้องรับตาม actual filled volume หลัง stable Position reconciliation
9. Initial Entry ที่ terminal no-fill ให้กลับ WAIT_INITIAL_ENTRY ตาม D-06-03; incomplete/contradictory evidence ทุกกรณีเข้า Recovery Error และปิด Entry Gate

## Explicitly Out of Scope
- รองรับหลาย Position Identifiers ต่อหนึ่ง Entry Request
- Position Mapping จาก callback หรือ Deal เพียงอย่างเดียว
- Closing Deal, TP/SL/manual close reason classification
- การทดสอบ power-loss durability หรือการอ้างว่าพิสูจน์ True Terminal Restart แล้ว
- Demo/Live trading และการเปลี่ยน Entry Policy

## Correlation Contract
- หนึ่ง Instance มี accepted unresolved Entry Request ได้ไม่เกินหนึ่งรายการ
- Request ต้องมี durable Request ID และ persisted Order Ticket ก่อน Correlation
- CTrade.ResultDeal() เป็นเพียง hint; ต้อง enumerate History Deals ที่มี exact DEAL_ORDER เท่ากับ Order Ticket เพื่อไม่พลาด partial Deals
- ห้ามใช้ Comment, ราคาโดยประมาณ, เวลาใกล้เคียง หรือ Magic เพียงอย่างเดียวเพื่อจับคู่
- Deal ต้องเป็น entry/increasing exposure และทิศทางตรงกับ Request; Symbol/Magic ต้องตรงกับ Instance; Ticket/Identifier ต้อง valid; Volume/Price ต้องเป็นค่าบวกและถูกต้อง
- หลาย Deals อนุญาตเฉพาะ Position Identifier เดียวและยอดรวมไม่เกิน Requested Volume; Position Identifier ที่สองหรือ volume เกินเป็น Recovery Error
- Deal Association ต้อง durable ก่อน WP-05C reconciliation; callback receipt หรือ execution result ไม่ใช่ fill confirmation

## Durable Evidence Projection
เพิ่ม versioned Deal Association v2 evidence ให้เก็บอย่างน้อย:
- Request ID และ exact Order Ticket
- Deal Ticket และ Position Identifier (เก็บเป็น exact 64-bit identifiers; ใช้ canonical decimal string ใน persisted representation)
- Symbol, Magic, Deal Entry type และ Deal direction/type
- Deal Volume, actual Deal Price และ Deal time (millisecond precision หาก API ให้ได้)

Journal/Reducer version contract:
- Preserve Journal schema v1/v2 readers and record types 1–6; introduce `ENTRY_ORDER_FINALIZED` record type 7 only under Journal schema v3. New readers support v1/v2/v3 and enforce each schema's allowed record-type range.
- Do not overload `LIFECYCLE_UPDATE`; do not globally bump unrelated typed payload versions.
- Upgrade STATE Snapshot serialization to retain expanded Deal v2 evidence and finalized/no-fill state; continue reading existing STATE v1/v2 and legacy Deal v1. Never fabricate absent legacy fields; unresolved legacy evidence lacking required fields fails closed.
- Expose read-only completed-fill projection to WP-06C: Request type, Order Ticket, Position Identifier, Deal count, aggregate volume, volume-weighted actual fill price, and finalized/no-fill status.
- Identical Deal replay is no-op; same Ticket with changed evidence is Recovery Error. Any unseen Deal after finalization is Recovery Error.

Reducer ต้องเปรียบเทียบ evidence ทั้งชุดเมื่อพบ Deal Ticket เดิม:
- identical evidence: no-op โดยไม่เพิ่ม volume หรือ journal event ซ้ำ
- conflicting evidence: Recovery Error; ห้าม overwrite หรือ double-count
- schema เก่าที่ไม่มี Order Ticket/Deal Price: ห้ามสร้างข้อมูลที่ไม่มีอยู่ขึ้นมา; unresolved request ที่ต้องพึ่ง field เหล่านี้ให้ fail closed

## Bounded History Recovery
- ใช้ exact persisted Order Ticket เลือก History Order และสแกนเฉพาะ bounded time interval ที่ครอบคลุม Order setup ถึงเวลาปัจจุบัน โดย filter ทุก Deal ด้วย exact DEAL_ORDER
- Fixed implementation constants: queue capacity 128 Deal Tickets; maximum 32 Deal records processed per serialized cycle; maximum 256 Deal records in one bounded recovery window; maximum 3 History/property-read attempts across separate processing cycles; unresolved Order older than 24 hours enters Recovery Error and requires explicit recovery. Keep the exact persisted Order Ticket filter even within this bounded window.
- Recovery window starts 60 seconds before the persisted Order setup time and ends at current server time, but never exceeds the 24-hour age limit. If the selected History window contains more than 256 Deal records, do not truncate and continue as if complete; fail closed with a bounded-work diagnostic.
- Queue overflow sets a dirty/recovery-needed flag; bounded exact-order History recovery is then mandatory. Do not run a full History scan every tick.
- Queue overflow ต้องแสดง recovery-needed state อย่างชัดเจน ไม่ใช่ทิ้ง event เงียบ ๆ
- History Order/selection/property read ที่ไม่สำเร็จหรือผลลัพธ์ไม่สมบูรณ์ ไม่ใช่หลักฐานว่าไม่มี Fill; คง Request unresolved และ Entry Gate ปิด เมื่อ retry limit หมดให้เข้า Recovery Error
- Accepted/PLACED/DONE/DONE_PARTIAL Request ต้องมี persisted Order Ticket ที่ valid และมากกว่า 0 ก่อน correlation; ResultDeal เป็นเพียง hint. Order Ticket ขาด/เป็น 0 => Recovery Error และห้าม heuristic correlation.
- Order active/nonterminal รวม `STARTED`, `PLACED`, `PARTIAL` และ request-transition states ต้องคง pending; ห้าม finalize/Mapping.
- Validate History Order เทียบ exact Request: Order Ticket, Symbol, Magic, BUY/SELL type, setup time, Position Identifier และ requested volume. Validate every Deal: `DEAL_ORDER`, `DEAL_ENTRY=IN`, `DEAL_TYPE`, Symbol, Magic, Position Identifier, Volume และ Price.
- Terminal FILLED ต้องมี complete consistent Deal set. Terminal CANCELED ที่มี partial fill ยอมรับได้เมื่อทุก Deal ใช้ Position Identifier เดียว และ stable Position volume เท่ากับ aggregate Deal volume ภายใน Symbol volume-step precision. Multiple IDs/overfill/contradictory evidence => Recovery Error.
- Terminal normal Request ที่ไม่มี Deal: ต้อง complete exact-order History scan แล้ว persist durable no-fill resolution ก่อน clear unresolved Request และคืน target `READY`. Initial Request no-fill คืน `WAIT_INITIAL_ENTRY` ตาม D-06-03. Incomplete History ห้ามใช้ตัดสิน no-fill.
- หลัง persist exact-order Deals และ durable finalization แล้ว จึง acquire complete/stable Position Snapshot และส่งต่อให้ WP-05C/WP-06C; WP-06B ไม่ทำ Mapping เอง.

การมี fallback สำหรับ unresolved request หลัง EA เริ่มทำงานใหม่เป็นข้อกำหนดด้านกลไก แต่ยังไม่ใช่หลักฐานว่า True Terminal Restart ผ่านแล้ว; D-06-06 แยกพิสูจน์เรื่องนั้นต่างหาก

## Initial Entry Compatibility
WP-06B ต้องรับ typed INITIAL_ENTRY Request จาก WP-06C ได้ แม้ยังไม่มี normal Config Epoch โดยอนุญาตเฉพาะ Request type นี้เท่านั้น การ Correlate ใช้ exact Order Ticket path เดียวกันและ persist Deal evidence ให้ครบก่อน WP-06C ทำ atomic Initial Bootstrap

## Acceptance Criteria
- Valid Deal(s) ถูกเชื่อมกับ Request ผ่าน exact Order Ticket และบันทึกเพียงครั้งเดียว
- Partial Deals ภายใต้ Position Identifier เดียว aggregate ถูกต้องและไม่เกิน Requested Volume
- Duplicate/out-of-order callback และ History observation ให้ผล deterministic
- Callback loss/queue overflow/unresolved startup ถูกกู้ด้วย bounded exact-order History path
- Invalid, incomplete หรือ conflicting evidence ไม่สร้าง durable association ที่ผิด และ Entry Gate ยังคงปิด
- WP-05C ทำ Mapping ได้หลัง Deal Association durable และ Position Snapshot complete/stable เท่านั้น
- Focused fake Event/History/Reducer tests และ no-trade Grid Regression ผ่าน; CTO Review APPROVED

## Dependencies
- WP-06A: Production EA event lifecycle / Recovery Gate
- WP-05A/B/C: canonical reducer, persistence, restoration และ open-position reconciliation
- D-06-02: Minimal Strategy Tester Probe — CLOSED; evidence ใช้ยืนยัน observed BUY path เท่านั้น ไม่ได้พิสูจน์ SELL, partial-fill impossibility หรือ True Restart
- WP-06C: typed Initial Entry Intent / atomic Initial Bootstrap

Implementation ต้องมี final SPEC/TEST_PLAN approval, fresh no-trade regression PASS และ Product Owner authorization แยกต่างหาก
