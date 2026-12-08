# WP-06D — Test Plan

สถานะ: Product Owner ยืนยัน No-Trade Tests ทุกไฟล์ผ่านหมด (2026-12-08) หลัง remediation R1/R2 และการแก้ durable TP/Reset error state. CTO Formal Code Review รอบ 7 APPROVED สำหรับ Source Code และ No-Trade Test implementation (ดู IMPLEMENTATION_REPORT.md §17). WP-06D ยังไม่ปิด: Strategy Tester acceptance เป็นขั้นแยกและต้องได้รับ Product Owner approval ก่อนส่ง Trade Requests; WP-06E ยังไม่ได้รับอนุญาต

คู่มือ Strategy Tester แบบทีละขั้น: `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/STRATEGY_TESTER_GUIDE.md` (คู่มือยังไม่ใช่การอนุมัติให้เริ่มส่ง Trade Requests)

## Preconditions
- WP-06A/B/C and WP-05A/B/C contracts available.
- D-06-01 approved per-Position broker-side TP rule.
- Fresh no-trade Grid Regression baseline recorded.
- Unit tests use fake Position/Trade/Storage/Snapshot ports only; no Trade API requests.

## Required No-Trade Tests
| ID | Scenario | Expected |
|---|---|---|
| D-01 | BUY/SELL Anchor and normal Position | TP target = actual fill ± entry-time GridStep |
| D-02 | Existing Position after GridStep input change | Existing TP unchanged; new Position uses new Step |
| D-03 | TP modify success response but selected Position still has wrong/missing TP | Not accepted as protected; mapping retained; new-entry gate closed |
| D-04 | Retryable/uncertain TP modification | One retry max per serialized cycle; reselect/revalidate exact Identifier each time |
| D-05 | TP retry exhaustion/non-retryable rejection | POSITION_PROTECTION_ERROR after maximum 3 attempts including the initial attempt (one per serialized cycle); retry metadata survives restore; mapping/ACTIVE retained; no automatic close |
| D-06 | Foreign Symbol/Magic/Identifier | Never modified |
| D-07 | Partial Close leaves positive volume | Position remains ACTIVE and mapped |
| D-08 | Full Close but Position still appears in snapshot | No Full Close transition |
| D-09 | Position Identifier absent from complete/stable snapshot | Reason-free Full Close transition only |
| D-10 | BUY TP-side quote remains above Entry Level after close | Level cannot re-enter until Bid retouches/crosses original Entry Level |
| D-11 | SELL TP-side quote remains below Entry Level after close | Level cannot re-enter until Ask retouches/crosses original Entry Level |
| D-12 | Quote already crossed Entry Level before Full Close is observed | Existing normal Level/quote rules apply; no fabricated close reason |
| D-13 | Reset close result accepted but Position remains | No duplicate close while prior outcome is unresolved; maximum 3 attempts per Position Identifier including initial, at most 1 attempt for that Identifier per serialized cycle; fresh complete/stable snapshot + exact Position reselection/ownership/Identifier revalidation before each attempt; restart-safe attempt metadata; then RESET_CLOSE_ERROR with reset pending, gate closed, mapping retained and no rebuild |
| D-14 | Invalid/unstable snapshot or storage failure during reset | No Full Close, reset commit or rebuild |
| D-15 | Mode change with owned Positions | Close owned only → stable flat proof → commit new Mode → WAIT_INITIAL_ENTRY |
| D-16 | GridStep change with owned Positions | Close owned only → stable flat proof → commit new Step → same Anchor geometry rebuilt |
| D-17 | Restart during TP protection error or pending reset | Restore TP/reset attempt counters and pending status from Lifecycle metadata; revalidate exact Identifier and live TP/snapshot before any further attempt; missing/corrupt metadata fails closed |
| D-18 | Price outside Bounds with owned Position | TP/protection/reset management continues; new entries blocked |

| D-19 | Mode Reset commit แล้ว Mirror update สำเร็จ | Mirror ตรง Mode/Step/Bounds/FixedLot และไม่มี Anchor ก่อน Initial Entry |
| D-20 | Crash หลัง Canonical commit ก่อน Mirror update | Startup ซ่อม Mirror จาก Canonical; gate ปิดระหว่างซ่อม; ไม่ส่ง Trade Request |
| D-21 | Mirror write ล้มเหลวหรือเขียนไม่ครบ | ไม่ยอมรับ Mirror; gate ปิด; retry repair จาก Canonical ได้ |
| D-22 | Mirror update เสร็จแต่ read-back mismatch | ไม่เปิด Initial Entry; คงสถานะรอซ่อม |
| D-23 | Mirror identity หรือ FixedLot mismatch | fail closed; ไม่ auto-repair ทับ identity/FixedLot |
| D-24 | Mirror ถูกต้องตรง Canonical อยู่แล้ว | ไม่เขียนซ้ำโดยไม่จำเป็น; Bootstrap ผ่านได้ |

### Mirror Feasibility Follow-up Tests (MT-1…MT-8)

| ID | Scenario | Expected |
|---|---|---|
| MT-1 | Canonical anchored / no committed Mode Reset history + Mirror absent | Fail closed; no automatic repair |
| MT-2 | Canonical anchorless after valid committed Mode Reset + Mirror absent | (1) Mirror absent จาก valid committed Mode Reset repair origin: Bootstrap ต้องไม่ hydrate geometry และไม่สร้าง POST_RESET Intent ก่อนพิสูจน์ repair; (2) ระหว่าง repair pending หรือล้มเหลว สถานะ/gate คง fail-closed ที่ `WAIT_MIRROR_REPAIR`; (3) หลัง serialized repair สำเร็จและ read-back ยืนยัน Mirror แล้ว Bootstrap จึงไปยัง canonical stage ถัดไป (`WAIT_ANCHOR_BOOTSTRAP` สำหรับ anchorless canonical state); (4) ไม่มี Trade Request |
| MT-3 | Schema 2 Mirror Bounds/Epoch comparison; Schema 1 legacy read | Schema 2 compares Lower/Upper/Epoch exactly; Schema 1 is readable but cannot prove these fields and is repairable only after valid committed reset |
| MT-4 | Inject Mirror Save failure | Remain WAIT_MIRROR_REPAIR; all trade workers disabled |
| MT-5 | Commit marker removed / fields partially written | Treated as ABSENT and repaired from Canonical; partial values never accepted |
| MT-6 | Repair from Canonical | Canonical epoch/config/mapping/journal remain unchanged |
| MT-7 | Three or more serialized timer cycles with repair failure | Remain WAIT_MIRROR_REPAIR; zero Trade Requests; retry only through serialized repair path |
| MT-8 | Schema compatibility | Schema 1 is read by new build; Schema 2 is rejected by old build (fail closed, no downgrade); test isolation cleans its GV namespace |
| MT-9 | Valid ANCHOR_BOOTSTRAP after Mode Reset | Mirror is refreshed from anchored Canonical; read-back verifies Anchor and all config/identity fields before New Entry Gate opens |
| MT-10 | Anchor Mirror refresh write/read-back failure | New Position entries remain blocked and retry is serialized; after geometry hydration + WP-05C reconciliation, existing Position TP/protection and close management continue; no new Entry Request |

### Strategy Tester Scenarios (separate authorization)
- Confirm actual broker-side TP for BUY and SELL Anchor/normal Positions.
- Confirm TP close + retouch-before-reentry for both directions.
- Confirm Mode and GridStep reset order and flat proof.
- Confirm TP modify failure handling only if Tester can deterministically induce it; otherwise retain as fake-port test and document untested broker failure path.
- All Tester scenarios require explicit Product Owner approval before sending simulated requests.

## Regression
- Position Reconciliation / Mapping Reducer / Snapshot Storage
- Runtime Restoration / Lifecycle reset
- Order Execution Adapter
- Full latest no-trade Grid Regression

No Unit Test may send a Trade Request. No Demo/Live execution.
