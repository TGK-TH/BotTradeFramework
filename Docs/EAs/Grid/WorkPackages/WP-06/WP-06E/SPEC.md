# WP-06E — Strategy Tester: BUY Entry & TP

สถานะ: DESIGN FINALIZED — implementation และการส่ง simulated Trade Requests ยังไม่ได้รับอนุญาต

## Objective
ตรวจสอบ BUY Initial Entry → actual-fill Anchor → broker-side TP → TP close ให้ทำงานครบใน MT5 Strategy Tester และแก้ปัญหาที่พบหลัง TP ปิด Position ก่อนเพิ่มขอบเขตไป SELL หรือ Re-entry

## Known Defect to Resolve
ในการทดสอบ XAUUSD M5 (2026-12-07 00:00 ถึง 2026-12-08 00:00, real ticks, execution delay 100 ms, BUY mode, Bounds 3730–3830, GridStep 5, FixedLot 0.01):
- BUY Initial Entry เปิดที่ 3786.54 และ Bootstrap สำเร็จ
- TP ถูกตั้งที่ 3791.54 และ Position ปิดที่ 3791.77
- หลัง TP close ระบบรายงาน `POSITION_PROTECTION_ERROR` และ `Deal correlation RECOVERY ERROR` (attempts=0); Entry Gate ปิดและไม่มี Entry ใหม่
- มีสมมติฐานว่า Closing Deal ถูกส่งเข้า Entry Deal Correlator เสมือนเป็น Opening Deal เพราะ `OnTradeTransaction()` enqueue ทุก `TRADE_TRANSACTION_DEAL_ADD`; ต้องพิสูจน์จาก Source/Tester evidence ก่อนแก้
- สาเหตุของ `POSITION_PROTECTION_ERROR` ยังต้องตรวจแยก ไม่ถือว่าสมมติฐานข้างต้นอธิบายได้ครบ

## Scope
1. ตรวจ BUY Initial Entry ภายใน Bounds และยืนยัน exact Request → Order → Deal → Position correlation
2. ยืนยัน actual fill เป็น Anchor และ Mapping/ACTIVE เกิดหลัง durable evidence + stable Position confirmation เท่านั้น
3. ยืนยัน TP = actual BUY fill + 1 × entry-time GridStep และตรวจ TP จาก Position จริง
4. ตรวจ TP close โดยไม่ใช้ Closing Deal reason
5. วิเคราะห์และแก้ defect หลัง TP close ที่ระบุข้างต้น โดยไม่ทำให้ Closing Deal ถูกตีความเป็น Entry Deal และไม่ทำให้ Position protection worker รายงาน error เมื่อไม่มี Position ที่ยังต้องป้องกัน
6. ทดสอบซ้ำจน TP close เสร็จสมบูรณ์ ระบบไม่เข้า Recovery Error โดยไม่มีเหตุ และ Entry Gate กลับมาทำงานได้ตามกฎเดิม
7. เก็บหลักฐานที่ทำซ้ำได้สำหรับ configuration ที่ระบุ

## Out of Scope
- SELL Entry / TP (WP-06F)
- Normal Grid Re-entry (WP-06G)
- GridStep / Mode Reset (WP-06H)
- Multi-Position-per-Request support
- True EA/Terminal restart proof
- Demo/Live, profitability optimization, parameter optimization

## Dependencies
- WP-06A/B/C/D complete and CTO-reviewed
- Fresh full no-trade Grid Regression PASS before implementation
- Production EA compile PASS
- Product Owner approves implementation and exact Strategy Tester profile/scenario separately

## Acceptance Criteria
- BUY Initial Entry inside Bounds succeeds and uses exact durable Request/Order/Deal/Position evidence
- Actual fill is the Anchor; Mapping/ACTIVE is not published prematurely
- Broker-side TP equals actual fill + entry-time GridStep and is verified by fresh Position selection
- TP close is recognized as a close event, not an Entry Deal
- No false `POSITION_PROTECTION_ERROR` or `Deal correlation RECOVERY ERROR` after a normal TP close
- No duplicate Entry Request, guessed mapping, foreign Position mutation, or unsafe continuation
- Evidence package records source revision, MT5 build, Symbol, timeframe/date range, tick model, execution delay, Hedging/filling mode, all Inputs, Tester report and Experts log
- Product Owner accepts the run and CTO review is APPROVED

## Safety
- This specification does not authorize trade execution. Strategy Tester simulated Trade Requests require separate explicit Product Owner approval.
- No Demo/Live requests, no commit/push without explicit approval.
