# WP-06E — Strategy Tester: BUY Entry & TP — Test Plan

สถานะ: DESIGN REVIEW REVISION — รอ Product Owner อนุมัติ
ห้ามเริ่ม Implementation หรือส่ง simulated Trade Requests จนกว่าจะได้รับอนุมัติแยกต่างหาก

## Preconditions

- WP-06A/B/C/D และ WP-05C complete และ CTO-reviewed
- Fresh full no-trade Grid Regression PASS
- Production EA compile PASS
- No-trade regression tests สำหรับ F-01/F-02 ผ่านก่อน Strategy Tester
- Product Owner อนุมัติ Implementation
- Product Owner อนุมัติ isolated Hedging Tester profile, exact Scenario และ simulated Trade Requests แยกต่างหาก
- ห้ามใช้ Demo/Live

## No-Trade Regression Tests — ก่อน Strategy Tester

| ID | Coverage | Expected |
|---|---|---|
| N-01 | Entry Deal (`DEAL_ENTRY_IN`) ของ exact unresolved/finalized Request | Correlator ทำงานตาม exact Order/Deal contract เดิม |
| N-02 | Closing Deal (`DEAL_ENTRY_OUT` / `DEAL_ENTRY_OUT_BY`) ที่มี Closing Order ของ Instance เดียวกัน | ไม่ถูกตีความเป็น Entry Request และไม่ทำให้ Entry Correlator เข้า Recovery Error |
| N-03 | Unknown/contradictory owned Entry Deal | ยังคง Fail Closed; ไม่มีการละทิ้ง Entry evidence ที่ไม่รู้จัก |
| N-04 | Mapping หายจาก Complete/Stable Snapshot | Durable Full Close Transition ลบ Mapping และอัปเดต Level/Anchor state แบบ Atomic |
| N-05 | Incomplete/Unstable Snapshot หรือ Required Property Read failure | ไม่มี Durable mutation; Mapping ไม่ถูกลบและห้ามสมมติว่า Flat |
| N-06 | Runtime worker order หลัง TP close | Closing Deal classification → Full Close Reconciliation → TP Protection → Entry evaluation |
| N-07 | Position ปิดแล้วและ Mapping ถูก Reconcile ออกก่อน TP Manager | TP Manager ไม่พยายามเลือก/แก้ Position ที่ปิดแล้ว; ไม่มี false Protection Error |
| N-08 | Position ยังมี Mapping แต่การเลือก Position ล้มเหลว โดยไม่มี Complete/Stable Snapshot ยืนยัน Full Close | Fail Closed; ห้ามแปลง Selection failure เป็น Full Close |
| N-09 | มี Position อื่นของ Instance เดียวกันยังเปิดอยู่ | Position ที่ยังอยู่ได้รับ TP Protection ตามปกติหลัง Reconciliation |
| N-10 | Full Close cycle | ไม่มี Entry Request ใหม่ใน management cycle เดียวกัน |

ทุก Test ใช้ Fake Ports / Test Fixtures และไม่มี Trade Request

## Strategy Tester Scenario

### Initial Reproduction Profile

ใช้ค่าจาก Run ที่พบปัญหาเป็นจุดเริ่มต้น:

- Symbol / Timeframe: XAUUSD M5
- Date range: 2026-12-07 00:00 ถึง 2026-12-08 00:00
- Tick model: Every tick based on real ticks
- Execution delay: 100 ms
- Account Margin Mode: Hedging
- Mode: BUY
- Upper / Lower Bounds: 3830 / 3730
- GridStep: 5
- FixedLot: 0.01

Instance ID และ Magic Number ต้องเป็นค่าที่ระบบสร้างสำหรับ Instance ใหม่ใน Isolated Tester Run ให้บันทึกค่าจริงใน Evidence Package ห้ามบังคับใช้ C12345 / 710001 หรือใช้ Persistent State ที่อาจชนกับ Run อื่น ห้ามลบ Global Variables ด้วยตนเอง

Observed baseline:
- BUY entry: 3786.54
- Intended TP: 3791.54
- TP close: 3791.77
- หลัง TP พบ POSITION_PROTECTION_ERROR และ Deal correlation RECOVERY ERROR (attempts=0)

### Mandatory Scenarios

| ID | Scenario | Expected |
|---|---|---|
| E-01 | BUY Initial Entry เมื่อ executable Ask อยู่ใน Bounds | ส่ง Entry Request เพียงหนึ่งครั้ง และได้ exact Order/Deal evidence |
| E-02 | Initial Bootstrap | Actual fill เป็น Anchor; Mapping/ACTIVE เกิดหลัง Durable evidence และ stable Position confirmation |
| E-03 | BUY broker-side TP | TP = actual fill + 1 × entry-time GridStep; fresh Position selection ยืนยัน TP จริง |
| E-04 | TP Closing Deal | Closing Deal ไม่ถูกนำไป Correlate เป็น Entry Deal; ไม่มี Deal correlation RECOVERY ERROR |
| E-05 | TP Full Close | Complete/Stable Snapshot ยืนยัน Identifier หายไป; Durable Full Close Transition ลบ Mapping และอัปเดต Level/Anchor state โดยไม่อ่าน Close Reason |
| E-06 | Post-TP Protection | Full Close Reconciliation เกิดก่อน TP Manager; ไม่มีการเลือก/แก้ Position ที่ปิดแล้ว และไม่มี POSITION_PROTECTION_ERROR |
| E-07 | Remaining Position Protection | หากมี Position อื่นของ Instance เดียวกันที่ยังเปิดอยู่ ต้องได้รับการดูแลตามปกติ |
| E-08 | Post-close Entry Gate | หลัง Durable Reconciliation และ Protection ผ่าน Gate กลับสู่สถานะตาม Bounds/Level/Quote rules; ไม่มี Request ซ้ำใน cycle เดียวกับ Full Close |

หยุด Scenario หลังยืนยัน TP close, Durable Reconciliation, Protection status และ Entry Gate แล้ว ไม่ทดสอบ Entry Request ถัดไปหรือ Re-entry จริง เพราะเป็น WP-06G

## Investigation / Evidence Requirements

- เก็บ Closing Deal Ticket, Closing Order Ticket, DEAL_ENTRY, Position Identifier, Symbol และ Magic จาก History
- Trace Closing Deal ผ่าน OnTradeTransaction queue และ Correlator; ยืนยันว่าไม่ถูกจัดเป็น Entry Request
- เก็บ Correlator outcome / acquisition attempts ก่อนและหลัง TP close
- เก็บ Snapshot completeness/stability evidence, Reducer Sequence, Mapping count ก่อน/หลัง Full Close และ Durable Transition
- Trace worker order ว่า Full Close Reconciliation เสร็จก่อน TP Manager
- เก็บ TP Manager mapped/verified/attempted/status และ failed Identifier
- เก็บ Entry Gate / runtime status หลัง TP close
- หากพบความกำกวม ให้หยุด Scenario และเก็บ log; ห้ามเดา Mapping หรือทำความสะอาด State เอง

## Evidence Package

- Source revision/hash และ EA version
- MT5 terminal/tester build
- Account Margin Mode = Hedging และ actual filling mode
- Symbol constraints, timeframe, date range, tick model, spread และ execution delay
- Instance ID / generated Magic Number ของ Run
- EA Inputs, deposit/currency/leverage/commission/swap assumptions
- Tester report และ Experts log
- Request / Order / Entry Deal / Closing Deal / Position Identifier evidence
- Snapshot / Durable Reconciliation / Protection / Entry Gate diagnostics
- Root cause(s), source changes, no-trade regression results, compile result และ known limitations
- Product Owner acceptance และ CTO review result

## Safety

- ทุก Strategy Tester Run ใน WP นี้ส่ง simulated Trade Requests และต้องได้รับ Product Owner approval อย่างชัดเจนก่อนเริ่ม
- Implementation approval ไม่ถือเป็น Tester Trade approval
- หาก Mapping, Correlation หรือ Snapshot ไม่ชัดเจน ให้หยุดและเก็บหลักฐาน
- No Demo/Live, no optimization/profitability claim, no commit/push
