# WP-06C.2 — Normal Entry Runtime & Position Mapping

**Status:** Design Review complete; OQ-C2-01 approved 2026-12-02. **Product Owner authorized implementation on 2026-12-02; Implementer: Freebuff.** Fresh pre-implementation no-trade Grid Regression baseline: Product Owner reported ALL PASS on 2026-12-02; implementation start gate SATISFIED.
**Date:** 2026-12-02  
**Parent:** WP-06C / Trello #21  
**Card:** [WP-06C.2 — Normal Entry Runtime & Position Mapping](https://trello.com/c/P71HAXeY/27-wp-06c2-normal-entry-runtime-position-mapping)

## 1. Objective

Connect Initial Bootstrap, WP-06B Deal correlation, the existing Candidate → Resolver → Policy → Adapter pipeline, canonical Position Mapping, and WP-05C reconciliation into one safe production runtime.

C.2 does not redesign Grid selection or send trades from Unit Tests. It ensures that a new entry is never evaluated against incomplete Deal evidence, an unresolved request, an unverified Position, or a closed reconciliation gate.

## 2. Authority and reuse

| Component | Responsibility in C.2 | Must not do |
|---|---|---|
| WP-06B CTGKGridEntryDealCorrelator | Exact Order → Deal correlation, durable Deal evidence/finalization, read-only completed-fill projection | Create Position Mapping or infer ownership heuristically |
| CTGKGridOpenPositionAcquirer | Full-account two-scan stable snapshot; exact Symbol + Magic owned set; Identifier, Ticket, volume and POSITION_PRICE_OPEN | Mutate Reducer or adopt unowned Positions |
| WP-06C.2 Mapping orchestration | Match current finalized Request to one exact owned Position; append existing POSITION_MAPPING | Create another Mapping store or directly mutate Coordinator/Reducer mappings |
| CTGKGridEntryMappingReducer | Canonical authority; ApplyCommittedRecord dispatches to existing ApplyPositionMapping, atomically publishing Mapping + ACTIVE and resolving Request | Accept guessed or incomplete association |
| WP-05C CTGKGridOpenPositionReconciliation | After durable Mapping, fresh stable snapshot, reconciliation, Coordinator hydration and explicit Gate release | Create Mapping for an unmapped Position |
| Existing Candidate → Resolver → Policy → Adapter | Validate and execute at most one eligible candidate | Bypass unresolved-request, Bounds or reconciliation gates |

Do not recreate Deal correlation, Fixed Lot storage, Position ownership or Position Mapping persistence.

## 3. Startup and Initial Bootstrap handoff

### 3.1 Existing canonical Grid on EA startup

1. WP-06A Bootstrap/Recovery restores canonical Reducer state and performs its existing WP-05C startup reconciliation.
2. C.2 initializes the normal Entry Adapter/Pipeline and production Entry Port against the **same committed Snapshot Storage**. The Entry Port must not bootstrap a second store when committed state already exists.
3. Normal runtime is enabled only when canonical configuration is healthy and the Coordinator Reconciliation Gate is open.
4. Normal request volume comes from the canonical Fixed Lot projection (TryGetFixedLot), normalized against Symbol volume constraints. Current chart Inputs must not replace canonical Fixed Lot/configuration.

### 3.2 Fresh Grid after C.1 Initial Bootstrap

C.1 deliberately leaves the Coordinator in PENDING_RECONCILIATION after publishing Config Epoch 1, Anchor and Anchor Mapping.

1. C.2 runs WP-05C with a **fresh complete/stable Position snapshot** after C.1 Bootstrap.
2. Only successful WP-05C reconciliation and explicit Gate release permit normal entry.
3. The EA then leaves the Initial Entry runtime path and enables normal runtime. A bootstrapped Grid must not remain treated as a pending Initial Entry.
4. Do not evaluate a normal candidate on the same price observation that completed Bootstrap/reconciliation. Wait for the next new tick identity.

If post-Bootstrap reconciliation fails, preserve canonical Bootstrap/evidence, keep the Gate closed and enter Recovery Required. Do not roll back or create another Anchor.

## 4. One shared serialized runtime cycle

OnTick and OnTimer call one shared RunRuntimeCycle entry point. OnTradeTransaction remains enqueue-only: it may retain exact Deal/Order hints in WP-06B bounded buffers, but must not read History, scan Positions, append Journal records or mutate the Reducer.

The worker order is:

1. **Reentrancy and quote capture:** acquire latest MqlTick; validate Bid/Ask and time_msc.
2. **WP-06B first:** process bounded callback/History work; preserve its queue, overflow, pagination and retry limits.
3. **Backlog gate:** if WP-06B reports INCOMPLETE, PAGINATE, work remains pending, queue/overflow remains, NeedsRecovery remains true, or Recovery Error is present, do not map or evaluate/send a candidate.
4. **Resolve current Request:** inspect unresolved Request and completed-fill projection using Section 5 exact-match rules. Never use an older projection for a newer Request.
5. **Mapping/no-fill:** positive finalized fill follows Section 5. Terminal no-fill creates no Mapping; hydrate from resolved Reducer state and run WP-05C with a fresh stable snapshot.
6. **Post-commit reconciliation:** after Mapping, hydrate Coordinator from canonical Reducer state, then run WP-05C with a new stable snapshot. Never reuse the pre-Mapping snapshot as Gate-release proof.
7. **Runtime readiness:** no candidate while Request, Deal evidence, Mapping or recovery is unresolved, or the Reconciliation Gate is closed.
8. **New-tick gate:** candidate evaluation is allowed only once per new quote identity. Timer cycles without a new quote may process evidence/recovery but cannot repeat candidate evaluation.
9. **Price and activation:** call Coordinator price evaluation once for the new tick. Persist every normal-Level activation required for Resolver approval (Section 7).
10. **Bounds and candidate:** use canonical Bounds and executable-side quote. Outside Bounds, do not call the Entry Adapter; safely discard any offered candidate. Inside Bounds, route at most one candidate through the existing pipeline.
11. **Return:** preserve diagnostics and sticky Recovery Required state. No second Request until current Request is durably resolved and reconciliation has reopened the Gate.

MQL5 event handlers for one EA are serialized by the terminal event loop. The shared worker is still required so OnTick and OnTimer cannot apply different processing orders or evaluate the same quote twice.

### 4.1 Tick identity

Use MqlTick.time_msc, Bid and Ask as one quote identity. Changed Bid/Ask with the same millisecond timestamp is a distinct observation; the exact same tuple observed by OnTimer and OnTick is one observation. Invalid/zero tick time or invalid quote cannot authorize a candidate.

OnTimer may process WP-06B/recovery without a new tick. It may evaluate a candidate only if it observes a quote identity not already evaluated.

## 5. Exact completed-fill → Position Mapping

### 5.1 Exact Request match is mandatory

TryGetCompletedFillProjection returns the latest finalized Request in durable history. That may be a **previous** Request while a newer Request is unresolved.

Before Mapping, obtain TryGetUnresolvedRequest and require the completed-fill projection to match that exact Request:

- exact request_id;
- exact positive order_ticket;
- Request type is normal ENTRY, not INITIAL_ENTRY;
- exact target_kind and level_index;
- exact current Config Epoch and Mode/context;
- finalized == true, no_fill == false;
- positive Deal count, aggregate volume and fill VWAP;
- one exact Position Identifier shared by every contributing Deal.

A finalized projection belonging to an older Request is not evidence for the current Request. Ignore it while the current Request remains unresolved. Missing, duplicate, malformed or conflicting association fails closed; never map by “latest fill” alone.

For no-fill, compare the projection Request ID with the Coordinator's exact pending Request ID before resolving it.

### 5.2 Stable Position evidence

Acquire a complete/stable snapshot using the existing CTGKGridOpenPositionAcquirer and current Reducer sequence as base_sequence. The accepted snapshot compares two full scans and includes POSITION_PRICE_OPEN in the same scan pair.

Within the owned set, find **exactly one** Position whose POSITION_IDENTIFIER equals the finalized fill's Position Identifier. Do not require the account to contain only one owned Position: a normal Grid may already have multiple mapped Positions.

For the matching Position, require:

- exact current Grid Symbol and Magic Number;
- positive exact Position Identifier and current Position Ticket;
- volume equal to aggregate Deal volume after Symbol volume normalization and within Reducer's accepted numeric precision (1e-8); mismatch is Recovery Error;
- POSITION_PRICE_OPEN and Deal VWAP agree within one SYMBOL_TRADE_TICK_SIZE; missing/invalid tick size or a difference greater than one tick is Recovery Error;
- no duplicate Position Identifier/Ticket; the Acquirer already rejects duplicates in the full account scan;
- valid target Level/Anchor and no existing/conflicting Mapping.

Other owned Positions are not candidates for this Request. They remain associated with existing canonical Mappings; any owned orphan/ambiguity fails closed through the shared validator/WP-05C. Foreign Symbol/Magic and other-instance Positions are never adopted.

Consume the accepted snapshot exactly once against the same Reducer LastSequence captured at acquisition. If the sequence changes before consume/commit, reject and reacquire; never map from stale evidence.

### 5.3 Durable Mapping commit

1. Build the existing canonical POSITION_MAPPING payload from exact Request/Order/Deal/Position evidence and canonical Grid context.
2. Verify next Journal sequence equals reducer.LastSequence + 1.
3. Append and flush through existing Storage/Journal port.
4. Only after durable append, apply the committed record through Reducer's existing ApplyCommittedRecord dispatch to ApplyPositionMapping.
5. Reducer atomically publishes Position Mapping + target ACTIVE + Request resolution. No direct Coordinator mutation and no second Mapping store.
6. If append fails, do not publish Mapping/ACTIVE. If append succeeds but Reducer publication fails, preserve the durable record, enter Recovery Required and rebuild only by canonical replay. Never append a compensating Mapping.

### 5.4 Fresh WP-05C reconciliation after Mapping

1. Capture any process-local deferred candidate before Coordinator hydration (Section 8).
2. Hydrate Coordinator exclusively from the new canonical Reducer projection. Hydration places it in PENDING_RECONCILIATION.
3. Run WP-05C using a **new** complete/stable Position snapshot whose base_sequence includes the durable Mapping.
4. WP-05C may apply existing Position metadata/close reconciliation as one canonical batch. It does not create Mapping.
5. Only successful WP-05C APPLIED or NO_CHANGE, including hydration and explicit Gate release, permits entry processing.
6. Restore captured deferred candidate only after Gate release and only if it remains eligible and unmapped. Otherwise discard it.
7. Any failure after durable Mapping leaves Mapping intact, Gate closed and Recovery Required set. Recovery replays and reruns WP-05C.

### 5.5 Terminal no-fill

For an exact current Request finalized as NO_FILL:

- never create POSITION_MAPPING or ACTIVE;
- never infer no-fill from incomplete History;
- confirm the no-fill projection belongs to Coordinator's exact pending Request ID;
- hydrate from canonical Reducer state after WP-06B durably resolves the Request;
- run WP-05C with a fresh stable snapshot and release the Gate before the next candidate.

A stale no-fill projection for an older Request cannot resolve a newer Request.

## 6. Existing Candidate / Execution path

- Preserve BUY-lowest and SELL-highest candidate selection, one candidate per new tick, existing Resolver context checks and Policy eligibility.
- Use persisted Config Epoch, Mode, Bounds, Grid geometry and canonical Fixed Lot. Changed chart Inputs cannot silently alter an active Grid.
- Accepted/PLACED is not a fill. The Request remains unresolved until exact WP-06B finalization and Mapping/no-fill resolution complete.
- No duplicate Request while Coordinator or Reducer has an unresolved Request.
- Unit Tests use fake ports and contain no CTrade, OrderSend, .Buy() or .Sell() calls.

## 7. Durable normal Level activation

GridLevelEngine.UpdateActivationStates changes normal Level state WAIT_ACTIVATION → READY inside the Engine. The production Adapter currently has RecordAnchorActivation but no normal-Level equivalent. Resolver/Policy compare Coordinator state with canonical Reducer state, so a Level that becomes READY only in memory can be rejected while Reducer still says WAIT_ACTIVATION.

C.2 adds a narrow RecordLevelActivation Adapter path using the **existing** LIFECYCLE_UPDATE / LEVEL_STATE record and Reducer ApplyLevelState:

1. After one Coordinator price update, inspect normal Levels.
2. For each Level READY in Coordinator but WAIT_ACTIVATION in Reducer, validate exact Config Epoch/index and absence of conflicting Position Mapping.
3. Append + flush existing LEVEL_STATE, then apply it to Reducer.
4. Do not enter Candidate → Resolver → Policy → Adapter until all required activation records for that price observation are durable.
5. If any append/apply fails, send no candidate and mark runtime/Adapter Recovery Required. Successfully committed independent Level records replay; uncommitted Levels remain non-entry-eligible, which is conservative.
6. If Reducer already says READY, do not append a duplicate.

For Anchor activation, retain RecordAnchorActivation. It must recognize a canonical Anchor already READY as an idempotent already-durable state and confirm pending Coordinator activation without a duplicate append. If Reducer remains WAIT_ACTIVATION, retain append/flush/apply-before-confirm.

This does not change Engine selection, activation direction, Grid geometry or Policy eligibility. It ensures activation authorizing a normal entry is canonical before Resolver approval.

The reverse in-memory transition READY → WAIT_ACTIVATION remains a conservative runtime state. It is not permission to enter; Coordinator will not offer that target until an activation-direction crossing occurs. On restore, canonical READY plus current quote still requires a fresh observed crossing before a candidate can be selected. Test this recovery behavior explicitly.

## 8. Deferred candidate across reconciliation

Coordinator retains one best deferred candidate while a Request is unresolved. WP-05C HydrateRuntimeState rebuilds Coordinator and clears process-local deferred-candidate fields.

To preserve existing same-process behavior:

- add read-only capture and validated restore APIs;
- capture before post-Mapping hydration;
- restore only after WP-05C releases the Gate, Request is resolved and target remains READY/unmapped;
- offer no earlier than the next new tick;
- discard if target became ACTIVE, invalid, conflicting or otherwise ineligible.

Deferred candidates remain process-local; they are **not** added to durable Snapshot/Journal. A true EA/Terminal restart may discard one and require a fresh price crossing. Never fabricate a deferred candidate from current price during restore.

## 9. Bounds and existing Positions

- Bounds come from canonical persisted Grid configuration.
- BUY uses executable Ask; SELL uses executable Bid.
- New Request is allowed only when executable-side quote is inside inclusive [LowerBound, UpperBound].
- If Coordinator offers a candidate outside Bounds, do not call Entry Adapter. Resolve/discard it using the existing failed-candidate state rule (or equivalent explicit discard API) so it cannot remain offered.
- Do not return early from the whole runtime cycle merely because price is outside Bounds. WP-06B evidence processing and due WP-05C reconciliation continue.
- C.2 does not close/modify/adopt existing Positions because of Bounds. TP/close/reset execution remains WP-06D. In C.2, existing Position management means safe evidence/reconciliation and canonical Mapping maintenance, not new close/TP execution.

## 10. Recovery / Fail-Closed rules

Enter Recovery Required / Recovery Error, preserve available evidence and keep Entry Gate closed when:

- completed-fill projection does not match exact current unresolved Request;
- owned Position Identifier is missing, duplicated, ambiguous or conflicts with another Mapping;
- Symbol/Magic/volume/Ticket/open-price evidence is missing or contradictory;
- stable snapshot is invalid/unstable or generation/base sequence is stale;
- durable Mapping append succeeds but Reducer publication/hydration/WP-05C Gate release fails;
- WP-06B queue overflow is unrecoverable or bounded History work exhausts its retry contract;
- runtime/Reducer/Coordinator state cannot be reconciled deterministically.

Foreign Symbol/Magic and other-instance Positions are never candidates for adoption. Manual Mapping UI/operation is not implemented. D-06-10's future resolver seam uses the same validator and canonical commit path.

## 11. Scope boundaries

### In scope
- Production EA normal runtime integration and one shared OnTick/OnTimer worker.
- Normal candidate pipeline wiring.
- Exact WP-06B completed-fill projection consumption.
- Stable Position/VWAP validation and durable existing POSITION_MAPPING commit.
- Post-Mapping WP-05C reconciliation and Gate release.
- No-fill resolution handoff.
- Normal-Level activation persistence using existing LEVEL_STATE.
- Deferred-candidate preservation across same-process Coordinator hydration.
- Tick de-duplication, Bounds gating and fail-closed diagnostics.
- No-trade Unit Tests and relevant regression coverage.

### Out of scope
- Strategy redesign, candidate priority/geometry/activation rule changes.
- New Fixed Lot store or reimplementation of WP-06A Fixed Lot migration.
- New Deal correlation or History scanning outside WP-06B.
- Second Position Mapping database or direct in-memory Mapping mutation.
- Manual Mapping UI/operator workflow.
- TP/SL, close execution and Mode/Step reset (WP-06D).
- Strategy Tester trading (WP-06E), Demo or Live.
- True terminal crash/power-loss proof (D-06-06).
- Multi-Position-per-Request support.

## 12. Product Owner decision required

### OQ-C2-01 — Normal Entry fill VWAP outside Bounds

For a normal Grid Entry, executable-side quote may be inside canonical Bounds when Request is sent, but market slippage can place completed Deal VWAP / POSITION_PRICE_OPEN outside Bounds.

**CTO recommendation:** if request-time executable quote passed canonical Bounds and all exact Deal/Position evidence is valid, allow normal Position Mapping. Do not shift Grid geometry, widen Bounds or automatically close the Position. Bounds remain a filter on sending new Requests; while current executable quote is outside Bounds, suppress subsequent new entries but continue safe reconciliation.

Reason: unlike Initial Entry, a normal fill does not define or move Anchor/geometry. D-06-09's Initial Bootstrap Recovery Error rule should not be silently generalized without PO approval.

**Status: APPROVED by Product Owner on 2026-12-02.** If request-time executable quote passed canonical Bounds and exact Deal/Position evidence is valid, accept Mapping even when fill VWAP / `POSITION_PRICE_OPEN` is outside Bounds. Do not shift Anchor/geometry, widen Bounds or auto-close. Suppress new Requests while executable-side quote is outside Bounds; continue evidence processing and safe reconciliation. D-06-09 remains specific to Initial Entry. This decision resolves OQ-C2-01; it does not authorize implementation.

## 13. Acceptance criteria

- Initial Bootstrap cannot enter normal candidate processing until WP-05C reconciles its Anchor Position and releases Gate.
- Normal candidate uses canonical Config/Fixed Lot, existing BUY-lowest / SELL-highest priority and at most one candidate per new tick.
- OnTick and OnTimer cannot evaluate same quote twice.
- No candidate during Deal/history backlog, unresolved Request, unresolved Mapping, recovery or pending Gate.
- Stale completed-fill projection from previous Request cannot map or resolve current Request.
- Stable Position evidence proves exact Identifier/Ticket/Symbol/Magic/volume and POSITION_PRICE_OPEN vs Deal VWAP within one tick.
- Multiple existing owned Positions are supported; the current fill maps to exactly one matching Position and other owned Positions remain canonically reconciled.
- Mapping + ACTIVE + Request resolution occur only through existing POSITION_MAPPING append/flush + Reducer ApplyPositionMapping.
- Post-Mapping WP-05C uses a new stable snapshot and explicitly releases Gate before entries resume.
- Normal Level activation is durably recorded before Resolver/Policy/Adapter can authorize its candidate.
- Deferred-candidate behavior survives same-process post-Mapping hydration only when still eligible; no durable candidate is fabricated after restart.
- Bounds suppress new Requests outside inclusive executable-side Bounds but do not disable due evidence/reconciliation.
- No foreign/other-instance Position is mapped or managed.
- All Unit Tests remain no-trade; relevant programs compile with 0 errors/0 warnings; PO reports tests PASS; CTO Formal Code Review APPROVED.
- No implementation begins until this Design/Planning Review is closed and PO separately authorizes WP-06C.2.
