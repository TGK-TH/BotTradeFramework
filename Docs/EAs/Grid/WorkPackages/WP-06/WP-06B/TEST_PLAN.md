# WP-06B — Focused Test Plan

สถานะ: CTO Design Sign-off — APPROVED (2026-11-30); Product Owner authorized implementation on 2026-11-30. Product Owner reports all Grid tests and full no-trade Grid Regression PASS on the final CR-06 source, including B-28 tampered STATE v4 Snapshot rejection. CTO accepts CR-01..CR-06; all 11 affected programs compile with 0 errors/0 warnings; CTO Formal Code Review APPROVED (2026-12-01). See [CODE_REVIEW.md](CODE_REVIEW.md).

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
| B-04 | Callback ถูกพลาดหรือ pending queue overflow ทั้งกรณีมีและไม่มี Unresolved Request | Primary queue 128 + bounded overflow evidence buffer 128 ต้องเก็บ Deal Ticket และ Order hint ของทุก callback; Worker resolve actual DEAL_ORDER และ account for ทุก event ในทั้งสอง buffer; ไม่เกิน 32 new evidence records/cycle และไม่เกิน 256 selected History records/window; หาก buffer ทั้งสองเต็มจน event ถัดไปเก็บไม่ได้ให้ Recovery Error; ห้าม clear flags/queues ก่อนตรวจสอบ retained events ครบ |
| B-05 | History Order/Deal selection หรือ required property read ล้มเหลว/ไม่ครบ | ห้ามสรุปว่าไม่มี Fill; Request unresolved และ Entry Gate ปิด |
| B-06 | Deal ไม่ตรง Symbol/Magic/direction/entry type หรือมี invalid Ticket/Position ID/Volume/Price | ไม่สร้าง Association; fail closed ตามประเภทความผิดปกติ |
| B-07 | Order เดียวให้หลาย Position Identifiers หรือ aggregate volume เกิน Request | Recovery Error; ห้าม Mapping/ACTIVE ภายใต้ contract ปัจจุบัน |
| B-08 | ตรวจลำดับ Deal Association → complete/stable Position Snapshot → WP-06C.2 Mapping → WP-05C post-Mapping reconciliation | WP-06C.2 ทำ Mapping หลัง durable evidence เท่านั้น; WP-05C ตรวจ Mapping ที่ durable แล้วและไม่สร้าง Mapping เอง |
| B-09 | Persist/reload/replay versioned Deal evidence รวมถึง legacy record ที่ field ไม่ครบ | v2 evidence คงค่าและ idempotency หลัง replay; ห้าม fabricate Order Ticket/Deal Price จาก legacy record |

## Additional Required Tests (Design Review Closure)

| ID | Scenario | Expected |
|---|---|---|
| B-10 | Accepted execution result has Order Ticket 0/missing/invalid | Recovery Error; no heuristic correlation |
| B-11 | Order remains active, including `ORDER_STATE_PARTIAL`, then becomes terminal without another Deal callback | No finalization while active; serialized timer polling discovers the terminal transition and finalizes only after complete History |
| B-12 | Terminal FILLED Order with complete consistent exact-order Deal set | Durable finalization only after complete scan; finalized fill projection is available |
| B-13 | Terminal CANCELED Order with positive partial Deals | Accept only one Position Identifier and stable Position volume equal to aggregate Deal volume within Symbol volume-step precision |
| B-14 | Terminal normal Order with zero Deals and complete History | Durable no-fill resolution; clear unresolved Request and return target to READY. Incomplete History must not resolve it |
| B-15 | Identical duplicate Deal evidence via callback, History, Journal replay and Snapshot restore; then same Ticket with changed field | Exact duplicate is no-op; changed evidence is Recovery Error; no double count |
| B-16 | Unseen Deal appears after durable finalization | Recovery Error; exact known duplicate remains no-op |
| B-17 | More than 32 matching Deals across worker cycles; more than 256 selected History records | Paginate at max 32 new evidence records/cycle; >256 selected records fails closed |
| B-18 | HistorySelect, ticket enumeration, DEAL_ORDER or required matching Deal property read fails | Mark acquisition incomplete; retry counter counts failed/incomplete full acquisitions, not successful pagination cycles |
| B-19 | Read STATE Snapshot v1/v2 and legacy Deal v1; persist/replay/compact Deal v2 and finalization record | Backward readers preserved; no fabricated legacy fields; Journal schema v3 gates record type 7 |
| B-20 | Typed INITIAL_ENTRY has no normal Config Epoch | Correlator accepts typed projection without creating normal Config/Anchor/Epoch; WP-06C retains Bootstrap ownership |
| B-21 | Attempt Mapping before finalized Deal set; then verify finalized evidence is available for the C.2 handoff | Mapping before finalization is rejected; this WP-06B test proves finalization-before-Mapping only. Stable Position snapshot → durable WP-06C.2 Mapping → fresh WP-05C reconciliation is tested by WP-06C C-38/C-41 and the WP-06C.2 Test Plan |

## Additional Implementation Tests

| ID | Scenario | Expected |
|---|---|---|
| B-22 | Accepted Request is present but no Deal callback was queued (missed callback/startup fallback) | Serialized bounded exact-order scan still discovers and finalizes the fill |
| B-23 | Typed INITIAL_ENTRY reaches terminal no-fill with no Deal callback | Durable no-fill projection remains typed INITIAL_ENTRY; no normal Config/Anchor is fabricated |
| B-24 | Terminal FILLED Order has underfilled Deals, or REJECTED Order has positive Deals | Contradictory Order/Deal evidence enters Recovery Error; no finalization or Mapping |
| B-25 | A normal no-fill Request is followed by a retry that later fills | Latest completed-fill projection identifies the retry Request; older no-fill history does not make the projection ambiguous |
| B-26 | Callback queues a Deal Ticket with the exact Order Ticket, but the Deal is not yet visible in selected History | Acquisition remains incomplete and no no-fill/finalization is allowed; a later timer cycle finalizes only after the queued Deal appears in complete History |
| B-27 | A late DEAL_ADD callback arrives for an Order already durably finalized as no-fill | Callback Order is only a hint: if its Deal Ticket is not yet in History, remain incomplete/retry; if History confirms exact DEAL_ORDER, enter Recovery Error rather than silently discarding the late event |
| B-28 | Positive partial fill is finalized, Position Mapping is committed, STATE v4 is exported/restored, then exact duplicate (with deliberately wrong callback Order hint) and unseen Deal callbacks arrive; additionally remove the retained `D` record from a copy of the mapped STATE v4 Snapshot and decrement its header Deal count | Actual DEAL_ORDER overrides the callback hint; retained evidence survives Mapping/Snapshot; exact duplicate is a no-op; unseen Deal after finalization enters Recovery Error; the mapped STATE v4 Snapshot with missing Deal evidence is rejected |
| B-29 | Terminal positive-fill Order has `ORDER_POSITION_ID=0`, a mismatched Position Identifier, or a valid matching identifier | Zero/mismatch fail closed; a valid positive matching identifier is accepted |
| B-30 | Entry Intent v3 Request timestamp is snapshotted/restored and compared with History Order setup time; legacy v1/v2 Request has no timestamp | Timestamp survives STATE v4; setup time within 2-second tolerance is accepted; earlier setup is rejected; legacy unresolved Request without timestamp fails closed |

All additional tests remain no-trade fake-port tests.



## CR-05 Focused Overflow Scenarios (2026-12-01)

| ID | Scenario | Expected |
|---|---|---|
| B-31 | Primary queue contains 128 callbacks for a newer accepted Request; the overflow buffer retains a late Deal callback for a different older finalized/mapped Order (callback Order hint deliberately points at the newer Order) | Resolve actual DEAL_ORDER, validate the older mapped Order's complete retained Deal evidence, and enter Recovery Error for an unseen late Deal; do not clear either queue or overflow/recovery flags |
| B-32 | An unresolved newer Entry Intent has no accepted Execution Result while the primary and overflow buffers contain callbacks for an older finalized/mapped Order | Do not skip callback validation merely because the current Request lacks an accepted result; unseen/conflicting late Deal enters Recovery Error and retained overflow evidence remains |
| B-33 | Primary queue (128) and overflow evidence buffer (128) are full; callback 257 cannot be retained | Mark overflow unrecoverable; next serialized cycle enters Recovery Error before processing/clearing queues; both buffers and overflow flags remain intact |
| B-34 | 129 Deals belong to the same accepted Request and the 129th callback is retained in overflow buffer | Exact-order fallback paginates no more than 32 new durable Deal records/cycle, finalizes all 129 Deals, then clears both buffers and overflow flags |

All CR-05 scenarios remain fake-port/no-trade tests. B-31..B-34 are named sub-scenarios within the existing B-04 TestRunner block (no extra TestRunner suite cases are implied). B-31 and B-32 must prove that a callback Order hint never overrides actual History DEAL_ORDER.

### B-31/B-32 Fixture Correction (2026-12-01)
- Corrected the mapped-order fixture Position Mapping payload to the canonical field order (`request_id`, `symbol`, `magic`, ...); removed an accidental extra Order Ticket field that shifted the payload schema.
- The fixture now initializes a two-level configuration so it can map the older Request on level 1 and append the newer Request on level 2. Other tests retain the one-level default.
- Test source compiles with 0 errors / 0 warnings. Runtime verification is pending.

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
