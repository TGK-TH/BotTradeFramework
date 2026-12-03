# WP-06B — Trade Event Intake & Entry Deal Correlation

สถานะ: CTO Design Sign-off — APPROVED (2026-11-30); Product Owner authorized implementation on 2026-11-30. CR-01..CR-06 remediation reviewed and accepted; Product Owner reports all Grid tests PASS on the final source; CTO Formal Code Review APPROVED (2026-12-01). WP-06B complete within its approved scope. ดู [DESIGN_REVIEW.md](DESIGN_REVIEW.md) และ [CODE_REVIEW.md](CODE_REVIEW.md).

## Objective
เชื่อม Entry Request ที่บันทึกถาวรแล้วกับ Entry Deal จริงของ MT5 ด้วย Order Ticket ที่ตรงกันทุกประการ ก่อนส่ง completed-fill evidence ให้ WP-06C.2 ตรวจ Stable Position และทำ durable Mapping; WP-05C ทำ fresh reconciliation หลัง Mapping เท่านั้น

## Scope — Minimum Required
1. รับ TRADE_TRANSACTION_DEAL_ADD ผ่าน OnTradeTransaction แบบสั้น ๆ โดยเก็บ exact `trans.deal` พร้อม `trans.order` เป็น callback hint ลง fixed-capacity queue/dirty flag เท่านั้น; durable persisted Order Ticket และ `DEAL_ORDER` เป็น authority. ห้ามแก้ Reducer, เขียน Journal, ทำ Mapping หรือสแกน History ใน callback
2. ประมวลผลแบบ serialized นอก callback: อ่าน Deal จาก History แล้วจับคู่ด้วย DEAL_ORDER == persisted Order Ticket ของ accepted unresolved Request เท่านั้น
3. ตรวจสอบข้อมูลที่จำเป็น: Deal Ticket, Order Ticket, Entry/Deal direction, Symbol, Magic, Position Identifier, Volume และ Deal Price
4. รองรับหลาย Deals จาก partial fills ได้เฉพาะเมื่อทุก Deal มี Position Identifier เดียวกัน และ aggregate volume ไม่เกิน Requested Volume; ราคา Anchor ใช้ volume-weighted average ของ Deal Price จริง
5. Deal evidence เป็น provisional จนกว่า exact-order History scan จะ complete และ History Order จะเป็น terminal; บันทึก durable `ENTRY_ORDER_FINALIZED` ก่อนอนุญาตให้ WP-06C ทำ Mapping/Bootstrap
6. Deal Ticket ซ้ำพร้อม evidence tuple เหมือนเดิมต้องเป็น idempotent no-op ทั้ง live apply, Journal replay และ Snapshot restore; Ticket เดิมแต่ field ใดต่างกันต้องเป็น Recovery Error
7. มี bounded exact-order History fallback เมื่อ callback หาย, queue overflow หรือเริ่มทำงานโดยมี accepted unresolved Request และ Order Ticket ที่บันทึกไว้แล้ว
8. Terminal normal Request ที่ complete History ยืนยันว่าไม่มี Deal ต้องบันทึก durable no-fill resolution และคืน target สู่ READY; terminal partial fill ที่มี Deal ถูกต้องส่งต่อให้ WP-06C.2 ตรวจ Stable Position evidence และทำ Mapping ตาม actual filled volume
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
- Deal Association ต้อง durable ก่อน WP-06C.2 ทำ Position Mapping และ WP-05C post-Mapping reconciliation; callback receipt หรือ execution result ไม่ใช่ fill confirmation

## Durable Evidence Projection
เพิ่ม versioned Deal Association v2 evidence ให้เก็บอย่างน้อย:
- Request ID และ exact Order Ticket
- Deal Ticket และ Position Identifier (เก็บเป็น exact 64-bit identifiers; ใช้ canonical decimal string ใน persisted representation)
- Symbol, Magic, Deal Entry type และ Deal direction/type
- Deal Volume, actual Deal Price และ Deal time (millisecond precision หาก API ให้ได้)

Journal/Reducer version contract:
- Preserve Journal schema v1/v2 readers and record types 1–6; introduce `ENTRY_ORDER_FINALIZED` record type 7 only under Journal schema v3. New readers support v1/v2/v3 and enforce each schema's allowed record-type range.
- Do not overload `LIFECYCLE_UPDATE`; do not globally bump unrelated typed payload versions.
- Upgrade STATE Snapshot serialization to v4: retain expanded Deal v2 evidence, finalized/no-fill state, durable Request timestamp, and finalized Deal evidence after Position Mapping. Continue reading STATE v1/v2/v3 and legacy Deal v1. Never fabricate absent legacy fields; unresolved legacy evidence lacking required fields fails closed.
- Upgrade Entry Intent to v3 with a positive `request_time_ms` captured from server time immediately before the Intent append / market request. Keep Entry Intent v1/v2 readable; legacy unresolved Requests with no timestamp fail closed during correlation. STATE v4 persists the timestamp.
- Retain the finalized Request's full Deal evidence after Position Mapping so a late callback can be checked after Snapshot restore. The durable mapped-Deal evidence capacity is 1,000 rows per Instance, aligned with the 1,000 Position Mapping limit; reject further Deal evidence before exceeding that cap rather than writing an incomplete Snapshot. The separate bounded History recovery-window limit remains 256 selected records.
- Expose read-only completed-fill projection to WP-06C: Request type, Order Ticket, Position Identifier, Deal count, aggregate volume, volume-weighted actual fill price, and finalized/no-fill status.
- Identical Deal replay is no-op; same Ticket with changed evidence is Recovery Error. Any unseen Deal after finalization is Recovery Error.

Reducer ต้องเปรียบเทียบ evidence ทั้งชุดเมื่อพบ Deal Ticket เดิม:
- identical evidence: no-op โดยไม่เพิ่ม volume หรือ journal event ซ้ำ
- conflicting evidence: Recovery Error; ห้าม overwrite หรือ double-count
- schema เก่าที่ไม่มี Order Ticket/Deal Price: ห้ามสร้างข้อมูลที่ไม่มีอยู่ขึ้นมา; unresolved request ที่ต้องพึ่ง field เหล่านี้ให้ fail closed

## Bounded History Recovery
- ใช้ exact persisted Order Ticket เลือก History Order และสแกนเฉพาะ bounded time interval ที่ครอบคลุม Order setup ถึงเวลาปัจจุบัน โดย filter ทุก Deal ด้วย exact DEAL_ORDER
- Fixed implementation constants: primary callback queue capacity 128 plus overflow evidence buffer capacity 128 (256 retained callback events total); maximum 32 new Deal records processed per serialized cycle; maximum 256 Deal records in one bounded recovery window; maximum 3 History/property-read attempts across separate processing cycles; unresolved Order older than 24 hours enters Recovery Error and requires explicit recovery. Keep the exact persisted Order Ticket filter even within this bounded window.
- While an accepted Request remains unresolved, the serialized OnTimer worker polls that one exact Order each timer cycle, even if no Deal callback was queued. This detects missed callbacks and terminal no-fill transitions. It is a bounded single-Order History window, not a full-account scan and not an OnTick scan.
- Recovery window starts 60 seconds before the persisted Order setup time and ends at current server time, but never exceeds the 24-hour age limit. If the selected History window contains more than 256 Deal records, do not truncate and continue as if complete; fail closed with a bounded-work diagnostic.
- Resolve the callback's exact Deal Ticket to its actual `DEAL_ORDER` using a ticket-based History lookup before the bounded window enumeration; callback `trans.order` remains a hint only. If `HistoryDealSelect(ticket)` is used for this lookup, it must run outside `HistoryDealsTotal()` enumeration; reselect the bounded window with `HistorySelect` before enumerating.
- Queue overflow sets a dirty/recovery-needed flag; the next serialized worker cycle performs bounded exact-order History recovery. Successful complete acquisition clears the overflow state. Do not run a full History scan every tick.
- Queue overflow ต้องแสดง recovery-needed state อย่างชัดเจน ไม่ใช่ทิ้ง event เงียบ ๆ
- History Order/selection/property read ที่ไม่สำเร็จหรือผลลัพธ์ไม่สมบูรณ์ ไม่ใช่หลักฐานว่าไม่มี Fill; คง Request unresolved และ Entry Gate ปิด เมื่อ retry limit หมดให้เข้า Recovery Error
- Accepted/PLACED/DONE/DONE_PARTIAL Request ต้องมี persisted Order Ticket ที่ valid และมากกว่า 0 ก่อน correlation; ResultDeal เป็นเพียง hint. Order Ticket ขาด/เป็น 0 => Recovery Error และห้าม heuristic correlation.
- Order active/nonterminal รวม `STARTED`, `PLACED`, `PARTIAL` และ request-transition states ต้องคง pending; ห้าม finalize/Mapping.
- Validate History Order เทียบ exact Request: Order Ticket, Symbol, Magic, BUY/SELL type, setup time, Position Identifier และ requested volume. Request timestamp ต้องถูกเปรียบเทียบกับ Order setup time โดยยอมให้ Order setup เร็วกว่า Request ได้ไม่เกิน 2 วินาทีเพื่อรองรับความละเอียดระดับวินาทีของ MT5; Order ที่เก่ากว่านั้นหรือ Request timestamp ขาดหายต้อง fail closed. Validate every Deal: `DEAL_ORDER`, `DEAL_ENTRY=IN`, `DEAL_TYPE`, Symbol, Magic, Position Identifier, Volume และ Price.
- สำหรับ Terminal positive fill ต้องมี `ORDER_POSITION_ID > 0` และต้องตรงกับ Position Identifier เดียวกันของ Deal set ทุกตัว; ค่า 0 หรือไม่ตรงต้อง Recovery Error. Terminal no-fill อนุญาต Order Position Identifier เป็น 0 เท่านั้น.
- Terminal FILLED ต้องมี complete consistent Deal set. Terminal CANCELED ที่มี partial fill ยอมรับได้เมื่อทุก Deal ใช้ Position Identifier เดียว และ stable Position volume เท่ากับ aggregate Deal volume ภายใน Symbol volume-step precision. Multiple IDs/overfill/contradictory evidence => Recovery Error.
- Terminal normal Request ที่ไม่มี Deal: ต้อง complete exact-order History scan แล้ว persist durable no-fill resolution ก่อน clear unresolved Request และคืน target `READY`. Initial Request no-fill คืน `WAIT_INITIAL_ENTRY` ตาม D-06-03. Incomplete History ห้ามใช้ตัดสิน no-fill.
- หากมี late `DEAL_ADD` callback หลัง durable finalization (ทั้ง no-fill และ positive fill หลัง Mapping) ให้ใช้ callback Order Ticket เป็นเพียง hint และตรวจ exact Deal Ticket กับ History/`DEAL_ORDER`. สำหรับ positive fill ที่ Mapping แล้ว ต้องเทียบ Deal Ticket/evidence ทุกตัวกับ durable evidence ที่คงอยู่ใน STATE v4: exact duplicate เป็น no-op, unseen หรือ changed evidence เป็น Recovery Error; หาก History ยังไม่เห็น callback Deal ให้คง incomplete/retry. หาก exact `DEAL_ORDER` ตรงกับ no-fill Order ให้ Recovery Error. หาก Position close ทำให้ retained evidence ถูก release ไปแล้ว และ History ยืนยันว่า Order เป็นของ Instance นี้แต่ไม่มี finalized tombstone ให้ Recovery Error แทนการทิ้ง callback เงียบ ๆ.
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
- WP-06C.2 ทำ Mapping ได้หลัง Deal Association durable และ Position Snapshot complete/stable เท่านั้น; WP-05C ทำ fresh Position reconciliation หลัง Mapping และไม่สร้าง Mapping เอง
- Focused fake Event/History/Reducer tests และ no-trade Grid Regression ผ่าน; CTO Review APPROVED

## Dependencies
- WP-06A: Production EA event lifecycle / Recovery Gate
- WP-05A/B/C: canonical reducer, persistence, restoration และ open-position reconciliation
- D-06-02: Minimal Strategy Tester Probe — CLOSED; evidence ใช้ยืนยัน observed BUY path เท่านั้น ไม่ได้พิสูจน์ SELL, partial-fill impossibility หรือ True Restart
- WP-06C: typed Initial Entry Intent / atomic Initial Bootstrap

Implementation ต้องมี final SPEC/TEST_PLAN approval, fresh no-trade regression PASS และ Product Owner authorization แยกต่างหาก


## CR-05 — Bounded Queue Overflow Evidence (2026-12-01)

- The callback intake has two preallocated fixed buffers: primary queue capacity 128 and overflow evidence buffer capacity 128. Each retained event stores exact Deal Ticket plus callback Order Ticket hint.
- When the primary queue is full, subsequent callbacks are retained in the overflow evidence buffer and set overflow/recovery flags. Callback handling remains allocation-free and performs no History access.
- The serialized worker processes every retained event from both buffers. It resolves actual DEAL_ORDER by exact Deal Ticket; callback Order Ticket is only a hint and is replaced in memory by the actual resolved Order Ticket.
- Events for the current unresolved Order are then covered by the bounded exact-order History acquisition; events for other Orders must match a finalized Request and its complete retained Deal evidence. An owned Order without a retained finalized Request fails closed. Foreign Orders may be ignored only after exact Order evidence confirms they are foreign.
- Overflow flags and both queue counts may be cleared only after every retained callback has been accounted for and the current exact-order acquisition/finalization path succeeds. An incomplete History lookup preserves the buffers and flags for retry.
- If both buffers are full (more than 256 retained callback events), the next callback cannot be retained; mark overflow unrecoverable and enter Recovery Error before any queue clear. Never guess or run an unbounded full-account History scan.
- Existing limits remain: at most 32 new durable Deal evidence records per serialized cycle and at most 256 selected History records per Order window.
- This is a bounded callback-evidence mechanism, not a persistent queue across Terminal restart. True Terminal Restart / power-loss durability remains outside WP-06B claims.
