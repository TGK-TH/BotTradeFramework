# WP-06C — Initial Anchor & Grid Entry Runtime

สถานะ: CTO Design — D-06-03 approved; contract finalized; implementation NOT authorized

## Objective
เชื่อม initial-entry และ normal Grid candidate flow เข้ากับ Entry Execution Pipeline เพื่อสร้าง Anchor จาก fill จริง และเปิด Position สำหรับ Grid Level ที่ eligible ภายใต้ contract หนึ่ง Request ต่อหนึ่ง Position Identifier

## Scope
- Initial Entry wait โดยใช้ executable-side quote และ hard Bounds
- Persist typed Initial Entry Intent ก่อนส่ง market request
- Correlate actual Deal(s) ผ่าน WP-06B และสร้าง Anchor จาก fill evidence จริง
- Atomic Initial Bootstrap: canonical config + Anchor + geometry + Anchor mapping + ACTIVE ใน journal commit เดียว
- สร้าง Engine/Coordinator geometry หลัง Bootstrap durable เท่านั้น
- Normal tick orchestration: process event/deal evidence → persist Deal Associations → complete/stable Position snapshot → WP-05C → manage existing Positions → evaluate at most one candidate
- Route Candidate → Resolver → Policy → Entry Adapter → Coordinator request result
- Accepted/PLACED request remains unresolved until WP-06B + WP-05C complete
- Suppress duplicate request while unresolved; preserve deferred-candidate policy
- Bounds block new entries only; management of existing Positions continues
- Diagnostics for candidate/target/request/order/deal/position/mapping/state

## D-06-03 Initial Bootstrap Contract

### Initial Intent
- Fresh instance may enter WAIT_INITIAL_ENTRY only after WP-06A confirms no canonical Grid, no owned live Position and no unresolved Request.
- When executable-side quote is within inclusive Bounds, persist typed `INITIAL_ENTRY` Intent before calling Entry Adapter.
- Initial Intent is pre-configuration: it has no Anchor, Level ID, normal Config Epoch or Grid geometry.
- Persist execution outcome and exact Order Ticket. Accepted/PLACED is not Fill.
- While unresolved, no other Entry Request is allowed.
- Return to WAIT_INITIAL_ENTRY after a rejected/terminal no-fill result only when authoritative execution result and successful complete exact-order History evidence prove there is no Entry Deal. Incomplete History is never proof of no fill.

### Evidence and Atomic Bootstrap
1. WP-06B correlates all Entry Deals by exact persisted Order Ticket. All contributing Deals must share one Position Identifier; aggregate volume must be positive, not exceed Requested Volume, and reconcile to the Position's current volume within Symbol volume-step precision.
2. Acquire a complete/stable Open Positions snapshot. Prove exact Instance Symbol, Magic and Position Identifier. No Comment/price/time heuristic.
3. Anchor = actual Deal fill:
   - one Deal: its actual DEAL_PRICE;
   - multiple partial Deals for the same Position Identifier: volume-weighted average `sum(price × volume) / sum(volume)`;
   - normalize to Symbol tick precision and compare with Position average open price within one tick. Mismatch => Recovery Error.
4. Append one versioned Initial Bootstrap journal record containing Request ID, exact Order/Deal evidence references, Position Identifier, Mode, Bounds, Grid Step, Fixed Lot read from the WP-06A canonical Fixed Lot contract, actual Anchor, Config Epoch, deterministic geometry, Anchor Position Mapping and Anchor ACTIVE. Mark `has_canonical_fixed_lot=true` and `fixed_lot_migration_key="-"` because this is initial configuration, not legacy migration.
5. Reducer validates the entire compound transition against a temporary projection before persistence. Append + flush one journal record before publishing in-memory state.
6. If append/flush fails, no in-memory transition. If durable append succeeds but publication fails, keep gates closed and rebuild by replaying the durable record; never append a second bootstrap or expose partial state.
7. Only after durable commit, projection validation and runtime hydration may normal candidate evaluation begin.

Initial Intent and Initial Bootstrap are distinct journal semantics. Do not emulate them with RESET_COMMITTED, a normal Grid Entry Intent or independent Lifecycle/Reducer writes. Multiple Position Identifiers for one Request remain unsupported and fail closed.

## Normal Grid Entry Contract
- Each price evaluation obtains current executable-side quote and calls Coordinator UpdatePrice once.
- Execute at most one selected candidate per price check; preserve current BUY-lowest / SELL-highest priority and existing activation/retrace rules.
- Resolver validates Instance/Symbol/Magic/Mode/Config Epoch/Level/target context before Policy/Adapter.
- Intent is durable before Trade Request. DONE/PLACED is not fill confirmation.
- No subsequent request until exact Deal Association is durable and WP-05C reconciles the matching Position snapshot.
- If event/history/snapshot evidence is pending, incomplete or conflicting, do not evaluate/send another candidate.
- If price leaves Bounds after activation, block new entries only; do not disable safe management of existing Positions.

## Out of Scope
- TP/SL, Position close and Mode/Step reset execution (WP-06D)
- Multi-Position-per-Request architecture
- Changes to existing Engine selection, Grid geometry, Policy eligibility or Bounds semantics
- Demo/Live trading
- Reducer/Storage changes outside approved D-06-03 Initial Intent/Bootstrap. D-06-04 Fixed Lot schema, migration, replay and Snapshot compatibility are owned and delivered by WP-06A; WP-06C must consume that API and must not reimplement or redefine it.

## Dependencies
- WP-06A bootstrap/recovery gate
- WP-06B exact Deal Association interface and durable evidence
- WP-05A/B/C canonical persistence, restoration and Position reconciliation
- D-06-03 approved Initial Intent/Bootstrap contract
- D-06-04 canonical Fixed Lot schema amendment and migration delivered by WP-06A
- Selected Tester configuration must validate current one Request : one Position Identifier limit before broader E2E acceptance

## Acceptance Criteria
- Fresh Grid waits outside Bounds and sends no request.
- Initial BUY/SELL sends one request only inside Bounds.
- Actual Deal fill (or weighted partial fill) becomes Anchor; never request/current quote approximation.
- Initial config, Anchor mapping and ACTIVE become visible only after exact evidence and atomic durable commit.
- Coordinator geometry derives from actual Anchor + approved Step/Bounds.
- Normal entries use existing Candidate → Resolver → Policy → Adapter path.
- At most one candidate per price check; priority and state transitions match existing Engine contract.
- No duplicate request while unresolved; no premature ACTIVE.
- Event evidence and stable Position reconciliation precede next candidate evaluation.
- Unit/fake-port tests + no-trade regression pass; CTO review APPROVED.
