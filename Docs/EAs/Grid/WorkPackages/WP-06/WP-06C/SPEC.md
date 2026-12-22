# WP-06C — Initial Anchor & Grid Entry Runtime

สถานะ: WP-06C.1 implementation authorized by Product Owner on 2026-12-01; WP-06C.2 implementation not yet authorized

## Objective
เชื่อม Initial Entry และ normal Grid candidate flow เข้ากับ Entry Execution Pipeline เพื่อสร้าง Anchor จาก fill จริง และเปิด Position สำหรับ Grid Level ที่ eligible ภายใต้ contract หนึ่ง Request ต่อหนึ่ง Position Identifier

## Scope
- Initial Entry wait โดยใช้ executable-side quote และ hard Bounds
- Persist typed Initial Entry Intent พร้อม immutable request-time configuration snapshot ก่อนส่ง market request
- Correlate actual Deal(s) ผ่าน WP-06B และสร้าง Anchor จาก fill evidence จริง
- Atomic Initial Bootstrap: canonical config + Anchor + geometry + Anchor mapping + ACTIVE ใน journal commit เดียว
- สร้าง Engine/Coordinator geometry หลัง Bootstrap durable เท่านั้น
- Normal tick orchestration: process event/deal evidence → persist Deal Associations → complete/stable Position snapshot → persist Position Mapping + ACTIVE → WP-05C fresh-snapshot reconciliation/gate release → manage existing Positions → evaluate at most one candidate
- Route Candidate → Resolver → Policy → Entry Adapter → Coordinator request result
- Accepted/PLACED request remains unresolved until WP-06B + WP-05C complete
- Suppress duplicate request while unresolved; preserve deferred-candidate policy
- Bounds block new entries only; management of existing Positions continues
- Diagnostics for candidate/target/request/order/deal/position/mapping/state

## D-06-03 Initial Bootstrap Contract

### Initial Intent
- Fresh instance may enter WAIT_INITIAL_ENTRY only after WP-06A confirms no canonical Grid, no owned live Position and no unresolved Request.
- When executable-side quote is within inclusive Bounds, validate and capture the complete request-time configuration: Symbol, Instance ID, Magic, Mode, Upper/Lower Bounds, Grid Step and Fixed Lot.
- Persist typed `INITIAL_ENTRY` Intent and the captured configuration snapshot durably before calling Entry Adapter.
- Initial Intent is pre-configuration: it has no Anchor, Level ID, normal Config Epoch or Grid geometry.
- The captured configuration is immutable for this Request. EA reinitialization/restart must restore and use exactly the captured values; current chart Inputs must not mutate an unresolved Request. It may continue only when its accepted Execution Result and positive exact Order Ticket are durably recorded.
- Accepted/PLACED is not Fill. Persist execution outcome and exact positive Order Ticket as required by WP-06B.
- While unresolved, no other Entry Request is allowed.
- Return to WAIT_INITIAL_ENTRY after a rejected/terminal no-fill result only when authoritative execution result and successful complete exact-order History evidence prove there is no Entry Deal. Incomplete History is never proof of no fill.
- Once no-fill is durably resolved, discard that attempt's captured configuration. A subsequent new Initial Intent captures and validates the then-current Inputs.
- If the Request fills, the captured configuration becomes the sole configuration source for Initial Bootstrap. Current Inputs that differ are treated as pending input changes after canonical Bootstrap; they must not alter the in-flight Request or its Bootstrap.
- The captured Fixed Lot is validated using the WP-06A configuration/input validation contract and persisted in the Initial Intent. WP-06C must not reimplement D-06-04 legacy migration or create a second Fixed Lot store; the Bootstrap promotes the captured value into the existing canonical Reducer/Journal/Snapshot projection.

### Evidence and Atomic Bootstrap
1. WP-06B correlates all Entry Deals by exact persisted Order Ticket. All contributing Deals must share one Position Identifier; aggregate volume must be positive, not exceed Requested Volume, and reconcile to the Position's current volume within Symbol volume-step precision.
2. Acquire a complete/stable Open Positions snapshot. Prove exact Instance Symbol, Magic and Position Identifier. No Comment/price/time heuristic.
3. Anchor = actual Deal fill:
   - one Deal: its actual DEAL_PRICE;
   - multiple partial Deals for the same Position Identifier: volume-weighted average `sum(price × volume) / sum(volume)`;
   - normalize to Symbol tick precision and compare with Position average open price within one tick. Mismatch => Recovery Error.
4. The stable snapshot must include Position average open price (`POSITION_PRICE_OPEN`) as part of the same complete/stable evidence window; do not combine a separately timed, unstable read with the snapshot.
5. Append one versioned Initial Bootstrap journal record containing Request ID, exact Order/Deal evidence references, Position Identifier, the complete captured request-time configuration (Mode, Bounds, Grid Step, Fixed Lot), actual Anchor, Config Epoch, deterministic geometry, Anchor Position Mapping and Anchor ACTIVE. Mark `has_canonical_fixed_lot=true` and `fixed_lot_migration_key="-"` because this is initial configuration, not legacy migration.
6. Reducer validates the entire compound transition against a temporary projection before persistence. Append + flush one journal record before publishing in-memory state.
7. If append/flush fails, no in-memory transition. If durable append succeeds but publication fails, keep gates closed and rebuild by replaying the durable record; never append a second bootstrap or expose partial state.
8. Only after durable commit, projection validation and runtime hydration may normal candidate evaluation begin.

Initial Intent and Initial Bootstrap are distinct journal semantics. Do not emulate them with RESET_COMMITTED, a normal Grid Entry Intent or independent Lifecycle/Reducer writes. Multiple Position Identifiers for one Request remain unsupported and fail closed.

## Request-Time Configuration Decision — D-06-08 (Product Owner approved 2026-12-01)
- The complete Initial Entry configuration snapshot is captured and durably associated with the Initial Intent before the Trade Request: Symbol, Instance ID, Magic, Mode, Upper/Lower Bounds, Grid Step and Fixed Lot.
- The snapshot is immutable while that Request is unresolved, including across EA reinitialization or terminal restart. Current Inputs cannot mutate the Request.
- If that attempt is durably resolved as no-fill, its snapshot is discarded; the next Initial Intent captures the then-current validated Inputs.
- If the Request fills, Bootstrap uses only the captured snapshot. Any different current chart Inputs are processed as pending input changes after Bootstrap using WP-06A rules.
- This is not a new canonical store: Intent persists the in-flight request snapshot; successful Bootstrap promotes it into the existing canonical Reducer/Journal/Snapshot authority.

## Persistence / Recovery Architecture (CTO proposal)
- A fresh instance must first commit a valid empty pre-configuration STATE snapshot at checkpoint sequence 0 through the existing Snapshot Storage Bootstrap operation. The current storage Append API requires a committed manifest; no Initial Intent can be appended safely before this step.
- Empty pre-configuration manifest with no Intent is valid and must restore to WAIT_INITIAL_ENTRY, not Recovery Error.
- Current WP-06A Startup Recovery only follows the canonical-config path after any committed manifest. WP-06C must add a Config Epoch 0 pre-configuration recovery branch that validates empty/pending/no-fill/fill states before calling TryGetPersistedConfig.
- Proposed typed Initial Intent payload v4 adds captured Mode, Lower Bound, Upper Bound, Grid Step and Fixed Lot to the existing typed request identity/volume/timestamp fields. Request volume must equal captured normalized Fixed Lot. Existing normal Entry v3 payload remains supported.
- Proposed STATE payload v5 persists those request-time fields in the Initial Request row while preserving read compatibility for STATE v1-v4. No canonical Fixed Lot is published until Bootstrap.
- Proposed Production Snapshot Storage envelope schema v2 preserves schema v1 read compatibility and existing record types 1-7, and adds Type 8 INITIAL_ENTRY_RESOLVED and Type 9 INITIAL_BOOTSTRAP. The separate GridEntryMappingStorage adapter currently uses schema v3; if retained in the test/adapter surface, advance it to v4 with v1-v3 compatibility and strict per-version record-type limits. STATE payload v5 is independent of the outer storage envelope.
- Type 8 is valid only after WP-06B exposes finalized Initial NO_FILL with exact Order Ticket and zero Deals. It durably clears that Initial attempt; only then may a new Intent capture current Inputs.
- Type 9 atomically commits captured config, Config Epoch 1, actual Deal VWAP Anchor, geometry/initial Level states, Anchor Mapping and ACTIVE. Append + flush precedes Reducer publication; failure requires Recovery Error and replay, never a second Bootstrap.
- These are proposed schema details for design sign-off; no source/schema has been changed.

## Pre-configuration Recovery Safety
- A restored Initial Intent may continue only when its accepted Execution Result and positive exact Order Ticket are durably present. If the Intent exists without an Execution Result, the process may have stopped before or after the Adapter sent the request; this is an ambiguous send outcome. Fail closed and never resubmit automatically.
- An accepted result without a positive exact Order Ticket is already a WP-06B Recovery Error condition.

## Position Snapshot / Mapping Contract
- Extend the existing WP-05C Stable Position record and MT5 source to include `POSITION_PRICE_OPEN`; both full scans must compare it as part of the same stable Owned Position Set.
- Initial Bootstrap uses a dedicated pre-configuration confirmation path. WP-05C's existing Reconciliation Run requires Config Epoch > 0 and cannot run before Initial Bootstrap.
- For normal Entry, WP-06C must add the missing production caller for existing Reducer `ApplyPositionMapping()`. WP-05C currently validates unmapped Positions as unresolved Deal evidence but does not create Mapping.
- Normal Mapping is permitted only after WP-06B finalization and a complete/stable Position snapshot prove exact Position Identifier, Symbol, Magic, Ticket, aggregate volume and Position average open price within one tick of Deal VWAP.
- Append + flush the existing POSITION_MAPPING record, then ApplyCommittedRecord. Reducer already atomically creates Mapping + ACTIVE and clears the unresolved Request while validating finalized Deal count/Position Identifier/volume.
- After durable Mapping, hydrate Coordinator from canonical Reducer projection and use WP-05C with a fresh Stable Snapshot to verify reconciliation and release the gate. Any post-commit failure keeps the gate closed and requires canonical replay/hydration.

## Recovery Mapping Architecture — D-06-10 (Product Owner approved 2026-12-01)

Automatic Position Mapping remains the default path. WP-06C must also preserve an architecture seam for a future Manual Mapping resolver so an owned Position that cannot be safely mapped automatically can be resolved by an explicit user decision without redesigning canonical persistence, Reducer, ownership validation or reconciliation.

- If automatic mapping encounters an orphan, conflict or ambiguous association, enter Recovery Mode / Recovery Error, preserve all Deal/Order/Position evidence, and keep the Entry Gate closed. Never guess a mapping or silently adopt a Position.
- A future UI or Recovery Tool may let the user propose an association between an eligible Position owned by this exact Grid Instance and its intended Request / Anchor / Grid Level. UI and manual operation are deferred; WP-06C does not implement them.
- Manual Mapping is not Foreign Position adoption. The candidate must still be proven as owned by this Instance and pass the same shared validation as automatic mapping: exact Symbol, Magic and Instance ownership; durable exact Order→Deal association and Position Identifier; exact current Ticket; aggregate volume; `POSITION_PRICE_OPEN` vs Deal VWAP within one tick where applicable; uniqueness/no conflicting mapping; valid target Level/Anchor; and a fresh complete/stable snapshot.
- Revalidate all evidence immediately before commit. If ownership, Deal association or uniqueness cannot be proven, reject the proposal and remain in Recovery Error. Symbol/Comment/price/time similarity alone is never sufficient.
- An explicit user-confirmed mapping must use the same canonical `POSITION_MAPPING` journal record, Reducer transition, append/flush-before-publication, idempotent replay and audit/diagnostic path as Automatic Mapping. No separate mapping database, direct in-memory mutation or bypass is allowed.
- The mapping decision source (Automatic vs future Manual resolver) must remain separate from the shared validation and persistence path. After durable mapping, WP-05C fresh-snapshot reconciliation must pass before the Entry Gate can reopen.
- Unowned/manual trades, Foreign Symbol/Magic Positions, other-Instance Positions and any Position without sufficient ownership/Deal evidence remain ineligible even if selected by a user.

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
- Reducer/Storage changes outside D-06-03 Initial Intent/Bootstrap. D-06-04 Fixed Lot schema, migration, replay and Snapshot compatibility are owned and delivered by WP-06A; WP-06C consumes those APIs and must not reimplement D-06-04.
- True terminal restart/power-loss proof; this remains separate D-06-06 research.

## Dependencies
- WP-06A bootstrap/recovery gate and validated Input/Fixed Lot contract
- WP-06B exact Deal Association and read-only completed-fill projection
- WP-05A/B/C canonical persistence, restoration and Position reconciliation
- D-06-03 approved Initial Intent/Bootstrap contract
- D-06-04 canonical Fixed Lot schema amendment and migration delivered by WP-06A
- D-06-08 approved request-time configuration snapshot semantics
- Selected Tester configuration must validate current one Request : one Position Identifier limit before broader E2E acceptance

## Implementation Breakdown
### WP-06C.1 — Initial Entry & Atomic Bootstrap
- Typed Initial Intent with immutable request-time configuration snapshot
- Initial request execution and accepted/rejected/no-fill result handling
- Pending Initial Intent restore after EA reinitialization/restart
- Durable Initial no-fill resolution and retry eligibility
- Complete/stable Position evidence including average open price
- Atomic Bootstrap record, Reducer validation, journal flush/publication and replay
- Focused tests for restart, config changes, no-fill retry and fill-to-bootstrap

### WP-06C.2 — Normal Entry Runtime & Position Mapping
- Normal candidate runtime orchestration through existing Candidate → Resolver → Policy → Adapter path
- Keep Mapping proposal source (Automatic now; future Manual resolver deferred) separate from shared ownership/evidence validation and canonical durable Mapping commit; no Manual Mapping UI or operation in WP-06C
- Exact WP-06B completed-fill projection consumption
- Stable Position confirmation → durable POSITION_MAPPING + ACTIVE through the Reducer → Coordinator hydration → fresh WP-05C snapshot reconciliation and Gate release
- Coordinator reconciliation and deferred candidate behavior
- Production EA OnTick/OnTimer integration and bounded serialized worker ordering
- Existing Position management continues outside Bounds; no new entry outside Bounds

Implementation order is C.1 then C.2. Design/planning and test-plan preparation may proceed in parallel; implementation, user verification and formal CTO review remain sequential one card at a time. C.2 detailed draft/review: [SPEC](WP-06C.2/SPEC.md) · [TEST_PLAN](WP-06C.2/TEST_PLAN.md) · [CTO DESIGN REVIEW](WP-06C.2/DESIGN_REVIEW.md). C.2 Design Review completed 2026-12-02; OQ-C2-01 approved and incorporated. Implementation is not authorized.

## Acceptance Criteria
- Fresh Grid waits outside Bounds and sends no request.
- Initial BUY/SELL sends one request only inside Bounds.
- Initial Intent durably stores the complete request-time configuration before any Trade Request.
- EA reinitialization/restart cannot replace unresolved Intent configuration with current Inputs.
- Durable no-fill clears the attempt; a later retry captures then-current Inputs.
- Actual Deal fill (or weighted partial fill) becomes Anchor; never request/current quote approximation.
- Position average open price is part of the complete/stable snapshot and agrees with Deal VWAP within one tick.
- Initial config, Anchor mapping and ACTIVE become visible only after exact evidence and atomic durable commit.
- Coordinator geometry derives from captured config + actual Anchor.
- Normal entries use existing Candidate → Resolver → Policy → Adapter path.
- At most one candidate per price check; priority and state transitions match existing Engine contract.
- No duplicate request while unresolved; no premature ACTIVE.
- Owned orphan/ambiguous/conflicting Position fails closed with evidence preserved; future Manual resolver can reuse the same validator and canonical commit path without redesign, but is not implemented here.
- Event evidence and stable Position reconciliation precede next candidate evaluation.
- Unit/fake-port tests + no-trade regression pass; CTO review APPROVED.

## Initial Fill Slippage Outside Captured Bounds (D-06-09)

If the Initial Entry quote passed the captured Bounds check but the actual completed-fill Deal VWAP is outside the immutable Lower/Upper Bounds in that Initial Intent, the system must enter Recovery Error (Fail Closed). Preserve the Deal and Position evidence. Do not shift/widen Bounds, fabricate Grid geometry, promote an out-of-Bounds Anchor, or automatically close the Position. Keep the Entry Gate closed until explicit recovery. This behavior is PO-approved under D-06-09 (2026-12-01); see Test C-49.
