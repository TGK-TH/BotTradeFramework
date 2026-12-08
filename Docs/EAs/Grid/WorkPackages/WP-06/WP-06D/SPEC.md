# WP-06D — Position Management, TP & Configuration Reset

สถานะ: TP contract และ D-06-01 / D-06-11 / D-06-12 ได้รับอนุมัติ; WP-06D implementation authorized และ Freebuff เป็นผู้ดำเนินการ. Product Owner อนุมัติ Mode Reset Technical Contract และ Feasibility Follow-up decisions เมื่อ 2026-12-04 (Gate B complete) และ CTO ปิด Gate C เมื่อ 2026-12-04. Freebuff implement canonical Mode Reset records, Lifecycle Mirror Schema 2, Bootstrap statuses และ close/commit orchestration แล้ว (compile 0 errors 0 warnings) และ implement **POST_RESET Initial Entry runtime และ post-ANCHOR_BOOTSTRAP New Entry Gate** เพิ่มในรอบ remediation ของ CTO review รอบแรกแล้ว — ดู `IMPLEMENTATION_REPORT.md` §10. Product Owner รัน no-trade test ครบทุกไฟล์หลัง remediation รอบแรกแล้วเมื่อ 2026-12-06 และรายงานว่าผ่านทั้งหมด (ดู `IMPLEMENTATION_REPORT.md` §10.10). CTO Code Review รอบสอง (2026-12-06) ขอแก้การผูก gate ของ POST_RESET Initial Entry — แยกสิทธิ์แล้ว (`GridRuntimeGates.mqh`) พร้อม test ระดับ EA; Product Owner รัน no-trade tests ครบทุกไฟล์ของรอบนี้แล้ว (2026-12-06) และรายงานว่าผ่านหมด — formal review รอบถัดไปยังไม่เริ่ม (ดู `IMPLEMENTATION_REPORT.md` §11). รายละเอียดและข้อกำหนดล่าสุดอยู่ใน `MODE_RESET_CTO_ARCHITECTURE.md`

## Objective
Integrate safe broker-side TP management, Position lifecycle handling, and Mode/GridStep reset orchestration. Existing owned Positions must remain managed even when new entries are blocked.

## Scope
1. Set broker-side TP per Position using actual fill and the GridStep active when that Position was opened:
   - BUY: actual Entry Fill Price + 1 × GridStep
   - SELL: actual Entry Fill Price − 1 × GridStep
   - applies to Anchor and normal Grid Positions; no Basket TP.
2. Validate exact ownership before every modification/close: Instance Symbol + Magic + Position Identifier + current Position Ticket. Never use a stale Ticket without reselecting/validating the Identifier.
3. Verify TP placement and manage failure/retry without losing mapping or assuming protection succeeded.
4. Preserve existing TP on already-open Positions when GridStep input changes; new Positions use the new Step.
5. Use reason-free WP-05A.2/WP-05C Full Close semantics; do not inspect Closing Deal reason to classify TP/SL/manual close.
6. Ensure TP closure cannot cause immediate re-entry: Level must wait for price to retouch/cross the original Entry Level using existing Level/quote states.
7. Add the Production Mode Reset trigger/orchestration after Canonical Journal replay and Input comparison. Do not treat the un-wired Lifecycle `CLOSE_REQUIRED` path as an existing Production trigger. Close only exact owned Positions, then acquire fresh complete/stable snapshot and reconcile before reset commit/rebuild.
8. Mode change: close all old-mode owned Positions → prove flat → commit new Mode + GridStep + Lower/Upper Bounds พร้อมกัน โดย FixedLot คงค่าเดิมจาก Canonical Config → WAIT_INITIAL_ENTRY; first new-mode fill becomes new Anchor.
9. GridStep change: close old Positions → prove flat → commit new Step/config and rebuild geometry around the same persisted Anchor; existing positions are already flat, new positions use new Step.
10. Continue TP/close/recovery management outside Bounds; Bounds blocks new entries only.

## TP Placement / Failure Contract
- TP target is derived from persisted actual Deal fill evidence, Position direction and the canonical GridStep for the Position's Config Epoch. A Step reset cannot commit while any old Position mapping remains, so an open mapping must belong to the current canonical Config Epoch; mismatch is Recovery Error. Never derive from request quote or an uncommitted/current UI Input.
- Persist per-Position TP protection status and retry count in Lifecycle orchestration metadata, keyed by exact Position Identifier. Lifecycle stores operational retry metadata only; it is not a second TP/config authority. Recompute the intended TP from durable Deal evidence + canonical Step. Missing/corrupt retry metadata with an open Position => fail closed and require re-verification/recovery; do not silently reset an exhausted counter.
- After WP-05C confirms a newly opened Position, select it by current Ticket and revalidate Symbol/Magic/Identifier before TP modification.
- Treat a successful CTrade method return as a request result only. Verify the resulting Position SL/TP properties from a fresh selection; the stored TP must equal the intended target within Symbol tick precision.
- If TP is absent/wrong or the modify result is retryable/uncertain, retain Position Mapping and ACTIVE, block additional new Entries for that Instance, and retry only after a fresh Position reselect/revalidation. Do not send repeated modify calls in the same processing cycle.
- Use the Product Owner-approved D-06-11 bounded retry policy: maximum 3 attempts per Position Identifier including the initial attempt, with at most one attempt per serialized management cycle. After exhaustion or a non-retryable rejection, enter visible POSITION_PROTECTION_ERROR and keep new-entry gate closed. Do not silently accept an unprotected Position and do not auto-close it as a fallback.
- A later successful verification clears the protection error. Retry counters/state must be deterministic and restart-safe; if outcome cannot be established, fail closed and require recovery.

## TP Retouch / Re-entry Contract
- TP close reason is never read or persisted.
- Full Close is established only when Position Identifier is absent from a complete/stable WP-05C snapshot.
- The existing Level/quote state contract must prevent immediate re-entry after Full Close. For BUY, while executable Bid remains beyond the original Entry Level on the TP side, the Level is not eligible; it becomes eligible only after Bid retouches/crosses back through the original Entry Level. For SELL, use executable Ask symmetrically.
- If the quote has already returned through the Entry Level before the Full Close is observed, normal existing activation/eligibility rules apply; do not fabricate a TP-specific state from close history.
- WP-06D tests must prove the above for Anchor and normal Levels without reintroducing TP/Non-TP/SL/manual classification. If current reason-free state transitions cannot satisfy this, stop and raise a design finding rather than changing WP-05A.2 semantics silently.

## Reset / Close Contract
- Production Mode Reset starts during Bootstrap after Canonical Journal replay and Input comparison. If a reset is already pending, resume its persisted target first. Do not rely on the un-wired Lifecycle `CLOSE_REQUIRED` state as a Production trigger. See `MODE_RESET_CTO_ARCHITECTURE.md` for the proposed production flow.
- Each close request is issued only for a currently reselected and revalidated owned Position.
- After a close attempt, do not infer closure from the CTrade return. Acquire a fresh complete/stable snapshot and reconcile.
- If Position Identifier remains with positive volume and the previous attempt is conclusively resolved, keep mapping/ACTIVE and retry only after a fresh complete/stable snapshot and exact Position reselection/ownership/Identifier revalidation in a later serialized cycle; maximum 3 close attempts per Position Identifier including the initial attempt, with at most one attempt for that Identifier per cycle. Persist attempt/status in the shared TP/Reset metadata owner keyed by exact Position Identifier. Never issue duplicate close requests while a previous result is unresolved.
- If the EA restarts and cannot determine whether the previous Close request has finished, stop in `RESET_CLOSE_UNRESOLVED`, keep the new-entry gate closed and wait for explicit operator recovery. Never resend automatically.
- After 3 unsuccessful attempts or a non-retryable close rejection, enter RESET_CLOSE_ERROR, keep reset pending and new-entry gate closed; do not force-clear mapping, assume flat or auto-rebuild. Continue safe TP/Position observation and require explicit recovery.
- Partial Close remains ACTIVE while volume > 0. Full Close is only stable-snapshot absence.
- Any invalid/unstable snapshot, storage failure, or remaining mapping blocks reset commit/rebuild.
- Once all owned Position mappings are durably cleared and stable snapshot proves flat, commit the requested reset exactly once.
- Mode reset: new Mode + GridStep + Lower/Upper Bounds committed together; FixedLot unchanged; no Anchor mapping; wait for first new-mode fill to establish new Anchor.
- GridStep reset: same Anchor retained, new geometry/config epoch committed only after flat proof.
- Foreign/manual/other-instance positions are never closed. No automatic close on OnDeinit.

## Lifecycle Mirror หลัง Mode Reset
- Canonical Journal/Snapshot เป็นแหล่งข้อมูลจริงเพียงแห่งเดียว; Lifecycle Mirror เป็นข้อมูลสำรอง ไม่ใช่แหล่งตัดสินใจ
- หลัง MODE_RESET_COMMITTED ถูก append, flush และ publish สำเร็จ ให้เขียน Mirror จาก Canonical: Mode/Step/Lower/Upper ใหม่, FixedLot เดิม, ไม่มี Anchor และ Config Epoch ใหม่
- Mirror Schema 2 ต้องเก็บ Lower Bound, Upper Bound และ Config Epoch; ต้องอ่าน Schema 1 เดิมได้ด้วย แต่ Schema 1 ไม่มี Bounds/Epoch จึงใช้ยืนยันความตรงของค่าเหล่านี้ไม่ได้
- Reset Key แบบเต็มเก็บใน Canonical เท่านั้น; Mirror เก็บ Config Epoch เป็นตัวเลข
- ใช้ Terminal Global Variables และ commit-marker protocol เดิม: ลบ commit marker ก่อนเขียน, เขียนทุก field, เขียน marker เป็นลำดับสุดท้าย, flush แล้ว Restore/read-back เทียบค่าที่คาดหวัง; มี SaveIfChanged/equivalent เพื่อไม่เขียนซ้ำ
- MT5 ไม่มี atomic replace สำหรับ Global Variables และ GlobalVariablesFlush() คืน void; read-back ยืนยันได้เฉพาะค่าที่ Terminal อ่านเห็นในขณะนั้น ไม่ใช่หลักฐานว่า OS/power crash จะไม่ทำให้ข้อมูลหาย
- หาก Mirror หาย/อ่านไม่ได้/ไม่ตรงหลัง valid committed Mode Reset ให้ปิด Trade Gate และซ่อมจาก Canonical; หากไม่มี committed reset history ให้ Mirror absent แล้ว fail closed
- WAIT_MIRROR_REPAIR ต้องให้ OnInit สำเร็จเพื่อ EA ค้างอยู่บนกราฟ แต่ g_runtime_ready=false และปิดทุก Trade worker; ใช้ serialized OnTimer repair path ที่ไม่ขึ้นกับ g_runtime_ready; เปิดขั้นต่อไปได้หลัง read-back ผ่านเท่านั้น
- Schema 1 หลัง valid Mode Reset, Mirror absent จากการหมดอายุ/ถูกลบ และ config mismatch ที่อธิบายได้จาก committed reset ถือว่าซ่อมได้จาก Canonical
- Instance namespace/Identity, Magic และ FixedLot mismatch ต้อง fail closed และห้ามซ่อมทับ; namespace mismatch ที่เก็บอยู่ในชื่อ GV จะปรากฏเป็น absent ไม่ใช่ field mismatch
- หลัง `ANCHOR_BOOTSTRAP` สำเร็จ ต้อง refresh Mirror จาก Canonical ที่มี Anchor แล้วและ read-back ให้ตรงก่อนเปิด New Entry Gate
- หาก refresh หลัง Anchor ล้มเหลว ให้ปิดเฉพาะการเปิด Position ใหม่; หลัง hydrate geometry และ WP-05C reconciliation แล้ว TP/protection และ close management ของ Position ที่เปิดอยู่ต้องทำงานต่อได้ตามปกติ; retry Mirror แยกจาก Entry worker
- รายละเอียดการตัดสินใจและเงื่อนไข Gate C อยู่ใน `MODE_RESET_CTO_ARCHITECTURE.md` §8.5

## Out of Scope
- Multi-Position-per-Request support
- TP/SL policy changes beyond D-06-01
- Manual/foreign Position management
- Demo/Live validation
- Closing Deal classification or Basket TP

## Dependencies
- WP-06A/B/C and WP-05A/B/C accepted
- D-06-01 TP contract, D-06-11 TP retry policy and D-06-12 Reset Close retry policy approved
- Existing reset/close Runtime and CTrade close adapter
- WP-05C complete/stable snapshot and reason-free reconciliation contract

## Acceptance Criteria
- Anchor and normal BUY/SELL Positions receive correct broker-side TP based on actual fill and entry-time Step.
- Existing TP is unchanged by Step input changes.
- Failed/uncertain TP modification retains mapping, blocks new entries and follows bounded retry/error contract.
- TP close cannot re-enter before original Entry Level retouch/cross; proven without close-reason inference.
- Only exact owned Positions are modified/closed.
- Partial Close remains ACTIVE; Full Close requires stable snapshot absence.
- Mode/Step reset never commits until all owned Positions are proven flat and mappings are durably cleared.
- Mode reset waits for a new initial fill; Step reset retains same Anchor and rebuilds geometry.
- Existing Position management remains enabled outside Bounds.
- Unit tests use fake ports and send no Trade Requests; Tester execution is separately authorized.
- CTO formal review APPROVED.
