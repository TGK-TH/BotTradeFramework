# WP-06E — Strategy Tester: BUY Entry & TP

สถานะ: DESIGN REVIEW REVISION — รอ Product Owner ตรวจและอนุมัติขอบเขตฉบับปรับปรุง
ห้ามแก้ Source Code, เริ่ม Implementation หรือส่ง simulated Trade Requests จนกว่าจะได้รับอนุมัติแยกต่างหาก

## Objective

ตรวจสอบ BUY Initial Entry → Anchor จากราคา Fill จริง → broker-side TP → TP Full Close ใน MT5 Strategy Tester และแก้ปัญหาหลัง TP ที่ทำให้ Deal Correlation / Position Protection เข้า Recovery Error ก่อนขยายไป SELL หรือ Re-entry

WP นี้รวมเฉพาะเส้นทาง BUY หนึ่ง Position จนถึง TP close และการกลับสู่สถานะปลอดภัย ไม่ทดสอบการเปิด Position ถัดไป

## Known Tester Observation

การทดสอบ XAUUSD M5:
- วันที่ 2026-12-07 00:00 ถึง 2026-12-08 00:00
- Real ticks, execution delay 100 ms
- BUY, Bounds 3730–3830, GridStep 5, FixedLot 0.01
- BUY เปิดที่ 3786.54 และ Bootstrap สำเร็จ
- TP ตั้งที่ 3791.54
- Position ปิดที่ 3791.77
- หลังปิดพบ `POSITION_PROTECTION_ERROR` และ `Deal correlation RECOVERY ERROR` (attempts=0); Entry Gate ปิด

Root Cause จาก log run เดิมยังต้องผูกกับ Deal Ticket / Order Ticket / Position Identifier จริง แต่การตรวจ Source ยืนยันว่ามีสองเส้นทางที่สามารถสร้างอาการดังกล่าวได้ตามด้านล่าง

## CTO Source Review Findings

### F-01 — Closing Deal เข้า Entry Deal Correlator

- Production `OnTradeTransaction()` enqueue ทุก `TRADE_TRANSACTION_DEAL_ADD` โดยไม่แยก Entry/Closing Deal
- Correlator อ่าน `DEAL_ORDER` จริง แล้วค้นหา unresolved/finalized Entry Request ด้วย Order Ticket นั้น
- หากไม่พบ finalized Request จะอ่าน Order; ถ้า Order เป็น Symbol + Magic ของ Instance เดียวกัน จะเข้า Recovery Error
- Closing Deal ใช้ Order ของการปิด Position ซึ่งไม่ใช่ Order Ticket ของ Entry Request เดิม จึงมีเส้นทางตรงไปยัง Recovery Error
- `IsDealMatchingRequest()` ยืนยัน `DEAL_ENTRY_IN` อยู่แล้ว แต่การตรวจ unknown owned Order เกิดก่อนถึงการตรวจนี้

**ข้อกำหนดแก้ไข:** Entry Correlator ต้องจัดการเฉพาะ Entry Deal (`DEAL_ENTRY_IN`) เท่านั้น Closing Deal (`DEAL_ENTRY_OUT` / `DEAL_ENTRY_OUT_BY`) ต้องไม่ถูกตีความเป็น Entry Request และต้องไม่สร้าง Recovery Error เพียงเพราะไม่มี Entry Request ของ Closing Order นั้น การจัดการ Full Close ยังคงใช้ Complete/Stable Position Snapshot ไม่ใช้ Closing Deal เป็นหลักฐานปิด Position

Unknown/contradictory owned Entry evidence ต้องยังคง Fail Closed; ห้ามแก้ด้วยการละทิ้ง Deal ของ Instance เดียวกันทั้งหมด

### F-02 — Protection ทำงานก่อน Full Close Reconciliation

- Production worker เรียก Deal Correlator ก่อน จากนั้นเรียก `g_tp_manager.RunCycle()` และจึงค่อยเรียก Normal Entry Runtime
- TP Manager วน Durable Position Mapping และเลือก Position ด้วย Ticket ปัจจุบัน
- หาก Position ที่ Mapping อ้างถึงหายไปแล้ว การเลือก/อ่าน Position ไม่สำเร็จจะเรียก Protection Error
- Full Close Reconciliation มีอยู่ใน WP-05C แต่ Normal Entry Runtime เรียกเมื่อ Coordinator ต้อง Hydrate/Reconcile หรือหลัง Request resolution ไม่ใช่การตรวจ Full Close ก่อน TP Manager ทุก management cycle

**ข้อกำหนดแก้ไข:** ต้องมีการตรวจ Complete/Stable Position Snapshot และทำ Durable Full Close Reconciliation ก่อน TP Protection ใน management cycle ที่เกี่ยวข้อง:
1. Snapshot ต้องผ่าน Completeness/Stability ของ WP-05C
2. Mapping ที่หายไปจาก Snapshot เท่านั้นจึงเป็น Full Close
3. Persist Mapping removal + Level/Anchor post-close state เป็น Durable Transition เดียวตาม WP-05C
4. Hydrate/ปรับ Runtime Coordinator จาก Canonical state
5. TP Manager จึงดูแลเฉพาะ Mapping ที่ยังเหลืออยู่

ห้ามแก้โดยให้ TP Manager มองว่า `SelectPosition()` ล้มเหลวเท่ากับ Full Close หรือข้าม Position ที่หายไปโดยไม่มี Snapshot หลักฐาน

หาก Snapshot ไม่สมบูรณ์/ไม่เสถียร ห้ามลบ Mapping หรือสมมติว่า Position ปิดแล้ว; ต้อง Fail Closed ตาม WP-05C และห้ามเปิด Entry ใหม่

### F-03 — Worker Order และการแยก Gate

- Closing Deal classification และ Full Close Snapshot Reconciliation ต้องไม่ทำให้การดูแล Position อื่นที่ยังเปิดอยู่หยุดลง
- Entry Correlation ที่ยังไม่สมบูรณ์หรือ Recovery Error ต้องปิดเฉพาะการเปิด Entry ใหม่ตามกติกาเดิม แต่ห้ามนำ Closing Deal ไปสร้าง Entry Recovery Error
- Full Close Reconciliation ต้องเกิดก่อน TP Protection เพื่อให้ TP Manager ไม่พยายามป้องกัน Mapping ที่ถูกปิดแล้ว
- Entry evaluation ต้องเกิดหลัง Correlation, Reconciliation และ Protection ที่เกี่ยวข้องผ่านแล้วเท่านั้น

## Scope

1. BUY Initial Entry ภายใน Bounds และ exact Request → Order → Entry Deal → Position correlation
2. ใช้ actual fill เป็น Anchor; Mapping/ACTIVE เกิดหลัง Durable evidence และ Complete/Stable Position confirmation เท่านั้น
3. TP = actual BUY fill + 1 × entry-time GridStep และตรวจจาก Position จริง
4. แยก Closing Deal ออกจาก Entry Deal Correlation โดยไม่ใช้ Closing Deal เป็นหลักฐาน Full Close
5. ตรวจ Complete/Stable Snapshot และทำ Durable Full Close Reconciliation ก่อน TP Protection
6. หลัง TP Full Close ต้องไม่มี false `POSITION_PROTECTION_ERROR` หรือ `Deal correlation RECOVERY ERROR`; Mapping ถูกลบและ Level/Anchor state เปลี่ยนตาม WP-05C
7. หลัง Full Close ที่ยืนยันแล้ว TP Manager ต้องไม่พยายามป้องกัน Position ที่ปิดไปแล้ว; Position อื่นที่ยังเปิดอยู่ต้องได้รับการดูแลตามปกติ
8. Entry Gate กลับสู่สถานะที่อนุญาตตาม Bounds/Level/Quote rules หลัง Durable Reconciliation และ Protection ผ่าน โดยไม่ส่ง Entry Request ซ้ำใน management cycle เดียวกับการปิด
9. เก็บหลักฐานที่ทำซ้ำได้สำหรับ Configuration ที่ระบุ

## Out of Scope

- SELL Entry / TP (WP-06F)
- Normal Grid Re-entry และการเปิด Entry Request ถัดไป (WP-06G)
- GridStep / Mode Reset (WP-06H)
- Multi-Position-per-Request support
- True EA/Terminal restart proof
- Demo/Live
- Profitability, optimization หรือการปรับกลยุทธ์
- การใช้ Closing Deal reason/price เพื่อจำแนก TP/SL/manual close

## Dependencies

- WP-06A/B/C/D และ WP-05C complete และ CTO-reviewed
- Fresh full no-trade Grid Regression PASS ก่อน Implementation
- Production EA compile PASS
- Product Owner อนุมัติ Implementation แยกต่างหาก
- Product Owner อนุมัติ Strategy Tester Profile, Scenario และ simulated Trade Requests แยกต่างหากจาก Implementation approval

## Acceptance Criteria

- BUY Initial Entry ใน Bounds สำเร็จด้วย exact Request/Order/Entry Deal evidence
- Actual fill เป็น Anchor; Mapping/ACTIVE ไม่ถูกเผยแพร่ก่อน Durable evidence + stable Position confirmation
- Broker-side TP เท่ากับ actual fill + entry-time GridStep และตรวจจาก fresh Position selection
- Entry Deal Correlator ไม่ตีความ `DEAL_ENTRY_OUT` / `DEAL_ENTRY_OUT_BY` เป็น Entry Request
- Unknown/contradictory owned Entry Deal ยังคง Fail Closed
- Full Close เกิดจาก Complete/Stable Snapshot absence เท่านั้น และใช้ Durable reason-free Transition ของ WP-05C
- Full Close Reconciliation เสร็จก่อน TP Manager ทำงานใน cycle นั้น
- ไม่มี false `POSITION_PROTECTION_ERROR` หรือ `Deal correlation RECOVERY ERROR` หลัง Normal TP close
- Snapshot failure/unstable ไม่มี Durable mutation และไม่ถูกตีความเป็น Flat
- Position อื่นที่ยังเปิดอยู่ยังได้รับ TP Protection
- ไม่มี duplicate Entry Request, guessed Mapping, foreign Position mutation หรือ unsafe continuation
- ไม่มี Entry Request ใหม่ใน management cycle เดียวกับ Full Close; การทดสอบ Re-entry จริงเป็น WP-06G
- Evidence package ครบ, Product Owner ยอมรับผล และ CTO Review APPROVED

## Safety

- เอกสารนี้ไม่อนุญาตให้ส่ง Trade Request
- Unit / Regression Tests ต้องไม่มี Trade Request
- Strategy Tester ใช้ isolated Hedging profile เท่านั้น; ห้าม Demo/Live
- หาก Mapping/Correlation/Snapshot ไม่ชัดเจน ให้หยุด Scenario และเก็บหลักฐาน ห้ามเดาแล้วทำงานต่อ
- ห้ามลบ State หรือ Terminal Global Variables ด้วยตนเองนอกขั้นตอนที่อนุมัติ
- No Commit/Push หากไม่มีคำสั่งชัดเจน
