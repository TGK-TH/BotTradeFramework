# WP-06D — Test Plan

สถานะ: Design/Planning complete; D-06-11 และ D-06-12 approved; Product Owner authorized implementation 2026-12-03 and reported fresh no-trade Grid Regression PASS; waiting for Implementer selection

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

## Strategy Tester Scenarios (separate authorization)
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
