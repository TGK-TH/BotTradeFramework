# WP-06C — CTO Design Review

วันที่: 2026-12-01
สถานะ: Parent Design/Planning complete for C.1 and shared contract; D-06-03 and D-06-08..D-06-10 PO-approved. WP-06C.1 DONE/CTO APPROVED. WP-06C.2 detailed Design Review completed 2026-12-02; OQ-C2-01 approved by Product Owner and incorporated; implementation not authorized

## 1. Review Scope and Evidence

Reviewed current repository on `feature/grid-trading`, WP-06A/B interfaces, WP-05C implementation, current Production EA shell, Mapping Reducer/Storage, Snapshot serialization and Coordinator/Entry Pipeline.

This review is design/planning only. No MQL5 source or test code was changed, no Compile/Runtime test was run, and no Trade Request was sent.

## 2. Existing Components and Actual Boundaries

### WP-06B
- `STGKGridCompletedFillProjection` is exposed read-only through `TryGetCompletedFillProjection()`.
- It reports the latest finalized Request: Request ID/type, exact Order Ticket, Position Identifier, Deal count, aggregate volume, VWAP, finalized and no-fill flags.
- WP-06B retains the individual durable Deal Associations in the Reducer and validates late Deal evidence. WP-06C must not implement a second Deal correlator.
- Initial terminal NO_FILL is finalized by WP-06B but remains represented in the Request projection for WP-06C to resolve. Normal Entry no-fill already clears the normal Request and returns its target to READY.

### WP-05C
- `GridOpenPositionSnapshot.mqh` acquires a complete/stable Owned Position Set through two full account scans and bounded retries.
- WP-06C.1 added `POSITION_PRICE_OPEN` to `STGKGridOpenPositionRecord`; the Acquirer compares it across both scans as part of the stable Position set. WP-05C does not compare it to Deal VWAP; the C.1/C.2 caller performs the one-tick VWAP validation.
- `GridOpenPositionReconciliation.mqh` reconciles existing Mapping metadata and Full Close evidence. For an unmapped live Position it only accepts the Position as unresolved evidence when a durable Deal Association links it to the one unresolved Request.
- WP-05C does **not** create Position Mapping. It currently has no caller that emits `TGK_GRID_MAPPING_RECORD_POSITION_MAPPING`.
- Reducer `ApplyPositionMapping()` already validates finalized positive-fill evidence, exact Position Identifier, aggregate volume and Deal count, then creates Mapping + ACTIVE and clears the unresolved Request in one reducer transition. It has no Production caller and does not validate Position average open price; that check belongs in the caller using the Stable Snapshot.
- WP-05C `Run()` is a reconciliation-gate release flow and requires Coordinator reconciliation-pending state. Reuse it after mapping by hydrating the Coordinator from the newly canonical Reducer projection, then running WP-05C with a fresh Stable Snapshot to validate and release the gate.

### WP-06A Startup Recovery
- A fresh store has no committed manifest. Snapshot Storage `Append()` refuses writes until a committed state exists.
- Therefore, before the first Initial Intent, WP-06C must commit a valid empty pre-configuration STATE snapshot at checkpoint sequence 0 using the existing Storage Bootstrap operation. Only then may it append the typed Initial Intent.
- A crash after the empty pre-configuration manifest but before Initial Intent is a valid empty pre-configuration instance, not corruption.
- Current `GridBootstrapRecovery.Run()` validates current Inputs first, treats no committed manifest as Fresh, and for every committed manifest proceeds to `TryGetPersistedConfig()`. It cannot currently restore a committed pre-configuration store whose Config Epoch is zero. WP-06C must add an explicit pre-configuration recovery branch before the canonical-config-only path.
- Existing Reducer restore accepts pre-configuration STATE v4 with typed INITIAL_ENTRY evidence, but that Request record does not yet contain the approved request-time configuration snapshot.

### Production EA
- `OnTradeTransaction` currently only enqueues Deal hints, as required.
- `OnTimer` runs the bounded WP-06B Deal worker.
- `OnTick` now runs the WP-06C.1 Initial Entry runtime path; normal Grid candidate evaluation is still not wired and belongs to WP-06C.2.
- WP-06C must introduce one serialized runtime cycle that orders Deal evidence, Initial/normal mapping, stable reconciliation, and at-most-one candidate evaluation. No candidate may be evaluated while WP-06B has pending/unresolved evidence or the Position Reconciliation Gate is closed.

## 3. Proposed Persistence Contract

### 3.1 Empty Pre-configuration Store
1. Fresh startup validates Identity and obtains a complete/stable full-account snapshot proving zero Positions owned by this Instance.
2. Serialize the empty Reducer state (Config Epoch 0, no Anchor, no Levels, no Positions, no Fixed Lot, no Request).
3. Commit that valid empty pre-configuration Snapshot at checkpoint sequence 0 through the existing Snapshot Storage Bootstrap operation.
4. If the Bootstrap operation fails or its outcome is uncertain, do not send a Trade Request. Recovery must re-open and classify the committed manifest rather than blindly repeating it.
5. The next durable record may then be an Initial Intent.

### 3.2 Initial Intent
- Keep the existing outer ENTRY_INTENT record family, but introduce a new typed Initial Intent payload version (proposed v4).
- Add the complete immutable request-time configuration to the Initial Intent: Mode, Lower Bound, Upper Bound, Grid Step and Fixed Lot. Symbol, Instance ID and Magic remain the exact Storage/Reducer identity fields; requested volume must equal the captured normalized Fixed Lot.
- Preserve Config Epoch = 0, target = ANCHOR, level index = -1. Do not fabricate Anchor, geometry or canonical Fixed Lot before fill confirmation.
- Add the captured configuration to the request projection and STATE Snapshot request row. Proposed STATE payload v5; retain read compatibility for STATE v1-v4.
- Normal ENTRY Intent payloads remain compatible and do not carry an Initial configuration snapshot.
- The Initial Intent append + flush must complete before the adapter is called. If persistence fails or is uncertain, no Trade Request.

### 3.3 Journal Envelope and New Record Semantics
For the Production Snapshot Storage path, propose advancing its current outer storage envelope schema from v1 to v2 (this version is shared by manifest, snapshot envelope and Journal envelope). Preserve v1 read compatibility and existing record type values:
- Schema v1 readers accept only existing record types 1-7; schema v2 readers accept types 1-9. New writes use schema v2. The separate legacy `GridEntryMappingStorage.mqh` adapter currently uses schema v3; if it remains part of the test/adapter surface, advance it to v4 and preserve schema v1-v3 compatibility with the same record-type limits.
- Type 8: `INITIAL_ENTRY_RESOLVED`. Valid only for an Initial Request whose WP-06B finalization projection proves terminal NO_FILL, zero Deals and exact Order Ticket. One durable record clears the Initial Request attempt. It must not create Canonical Config, Anchor, Mapping or ACTIVE.
- Type 9: `INITIAL_BOOTSTRAP`. One compound durable record commits captured request-time config, Config Epoch 1, actual Deal VWAP Anchor, deterministic Grid geometry/initial Level states, Anchor Position Mapping and Anchor ACTIVE. Reducer validates that the originating Initial Intent and WP-06B finalized positive-fill evidence match the complete record. Append + flush precedes one atomic Reducer publication.
- A duplicate/conflicting Bootstrap, mismatched config, Order, Position Identifier, Deal count, volume, geometry or already-consumed Initial Intent fails closed.
- A durable append followed by failed in-memory publication requires Recovery Error and replay of the one committed record. Never append a compensating/second Bootstrap.

### 3.4 Initial No-Fill State
- Immediate rejected execution outcome that WP-06B authoritatively records as failed and not accepted leaves no unresolved Request; next Initial Intent may capture then-current Inputs.
- Accepted Request terminal NO_FILL is first finalized by WP-06B. WP-06C then consumes the read-only no-fill projection and appends Type 8 before allowing another Initial Intent.
- Crash before Type 8: replay still exposes finalized Initial NO_FILL; WP-06C retries the same resolution step, never resends the old Request.
- Crash after Type 8 append but before Reducer publication: replay applies Type 8 once; a new attempt may then capture current Inputs.
- No-fill resolution never creates a canonical Grid configuration.

### 3.5 Atomic Initial Bootstrap
The Type 9 Reducer transition must validate and publish as one unit:
- One unresolved Initial Request with captured config and Config Epoch 0.
- WP-06B finalized positive Deal set for the exact Request and exact Order Ticket.
- All contributing Deals share exactly one Position Identifier; aggregate volume is positive and equals the Stable Position volume within Symbol volume-step precision; no overfill.
- Stable Position has exact Symbol/Magic/Identifier and positive Ticket.
- Stable Position average open price is present in the same complete/stable scan pair and agrees with normalized Deal VWAP within one Symbol tick.
- Actual Anchor is normalized Deal VWAP, never request quote/current price.
- Captured Bounds contain the actual Anchor so deterministic geometry can be built. If not, follow the PO decision still required in Section 7; do not silently shift Bounds.
- Config Epoch is initialized to 1. Canonical Fixed Lot is the captured validated Fixed Lot and uses migration key `-` (Initial Bootstrap origin).
- Anchor Mapping and Anchor ACTIVE are part of the same Reducer commit.
- Initial normal Level states must match the existing Engine initialization rule relative to actual Anchor: BUY levels at/above Anchor start WAIT_ACTIVATION and lower levels READY; SELL levels at/below Anchor start WAIT_ACTIVATION and higher levels READY. Anchor is ACTIVE.
- Reuse one deterministic geometry implementation for Engine and Reducer validation; do not introduce a second, divergent Grid geometry formula.

### 3.6 Normal Entry Position Mapping
- Consume WP-06B completed-fill projection only after finalization.
- Acquire complete/stable Position Snapshot; prove exact one Position Identifier, Symbol, Magic, Ticket and aggregate volume. Compare `POSITION_PRICE_OPEN` with Deal VWAP within one tick.
- Build the existing `POSITION_MAPPING` record from the exact Request/Order/Position evidence; append + flush, then call `ApplyCommittedRecord()`.
- Existing Reducer `ApplyPositionMapping()` creates Mapping + ACTIVE and resolves the Request atomically. It also verifies the finalized Deal count and Position Identifier.
- After durable Mapping, hydrate Coordinator exclusively from the canonical Reducer projection, then use WP-05C with a fresh complete/stable Snapshot to validate metadata/close state and release the Reconciliation Gate. Any failure after durable Mapping leaves the Gate closed and requires canonical replay/hydration.
- WP-05C remains the source of Snapshot/diff safeguards; WP-06C owns the missing mapping orchestration and Mapping write.

### 3.7 Storage Envelope Versioning Correction
- The production EA uses `CTGKGridEntryMappingSnapshotStorage`, whose `TGK_GRID_MAPPING_SNAPSHOT_SCHEMA_VERSION` is currently 1 and is embedded in the manifest, Snapshot envelope, Journal header and Journal records. It is not currently schema v3/v4.
- Therefore the production persistence proposal is envelope schema v2, with explicit backward readers for v1 manifests/snapshots/journal segments and strict record-type bounds (v1: types 1-7; v2: types 1-9). New writes use v2.
- The separate `GridEntryMappingStorage.mqh` currently uses its own schema v3 and is a distinct adapter/test surface. If retained in the regression matrix, advance it to v4 and preserve v1-v3 readers with per-schema allowed record-type limits. Do not conflate its version with Snapshot Storage's version.
- STATE payload v5 remains an independent Reducer snapshot-payload version; it is not the outer storage envelope version.

## 4. Pre-configuration Recovery Classification

After Storage Replay + Reducer Restore, Config Epoch 0 is valid only if it contains no canonical Mode/Bounds/Step/Anchor/Fixed Lot/Levels/Positions and only the allowed typed Initial Request evidence.

Classify:
1. **EMPTY_PRECONFIG** — no Initial Request and no fill evidence. Safe to wait for a new Initial Intent after validating current Inputs.
2. **INITIAL_REQUEST_PENDING** — one Initial Request with captured config, a durably persisted accepted Execution Result and a positive exact Order Ticket. Restore it and suppress all new Requests while WP-06B resolves the Order/Deal evidence.
3. **INITIAL_DISPATCH_AMBIGUOUS** — Initial Intent exists but no durable Execution Result exists (or accepted result lacks a positive Order Ticket). After restart the system cannot prove whether the Adapter sent the Trade Request; enter Recovery Error and never resend automatically. Preserve the captured config and evidence for explicit recovery.
4. **INITIAL_NO_FILL_PENDING_RESOLUTION** — WP-06B exposes finalized Initial NO_FILL. Append Type 8; only after durable application return to EMPTY_PRECONFIG.
5. **INITIAL_FILL_PENDING_BOOTSTRAP** — WP-06B exposes finalized positive fill. Acquire Stable Position evidence and attempt the one atomic Bootstrap. No normal candidate evaluation.
6. **CANONICAL_BOOTSTRAPPED** — Config Epoch > 0. Continue existing WP-06A canonical recovery, Fixed Lot checks, Lifecycle mirror, hydration and WP-05C reconciliation.
7. Any other Config Epoch 0 combination, multiple Initial Requests, normal Entry Request, Position/Mapping without Bootstrap, invalid captured config or contradictory evidence => Recovery Error.

Current Inputs never replace a restored unresolved Initial Request's captured config. A durably resolved no-fill permits the next new Intent to capture current validated Inputs. A filled Request bootstraps from captured config; different current Inputs become pending changes after Bootstrap.

## 5. WP-06C Runtime Cycle Proposal

One shared serialized worker is called from OnTick and OnTimer; OnTradeTransaction remains enqueue-only.

1. Acquire latest quote/tick identity and record whether a new price observation is available.
2. Process bounded WP-06B callback/History work first. If queue/history work remains or any evidence is incomplete, do not evaluate candidates.
3. If pre-configuration: process Initial no-fill resolution or Initial fill-to-Bootstrap only. Suppress all other requests.
4. If canonical: when a Request is unresolved, wait for WP-06B finalization. Once fill is finalized, confirm stable Position and persist Mapping + ACTIVE before proceeding.
5. Hydrate/reconcile from canonical Reducer state; keep the Gate closed until WP-05C confirms a fresh complete/stable snapshot and releases it.
6. Run existing Position management hooks (TP/reset remain WP-06D; WP-06C must not invent them).
7. Only when all evidence and gates are clear, and a new price observation has not already been evaluated, update Coordinator price once, select at most one candidate, then use Candidate → Resolver → Policy → Adapter.
8. Accepted Request remains unresolved; no second Request until exact fill/no-fill evidence and Position Mapping/Resolution complete.

The worker must not assume one OnTick and one OnTimer are independent cycles. Track processed tick identity and serialize all state mutation. Repeated Timer cycles without a new tick may process evidence/recovery but must not repeat candidate evaluation for the same price observation.

## 6. Work Package Split

### WP-06C.1 — Initial Entry & Atomic Bootstrap (first implementation dependency)
- Empty pre-configuration Store bootstrap
- Initial Intent v4 + request-time configuration projection + STATE v5
- Pre-configuration Recovery classification
- Immediate rejection and durable terminal no-fill resolution
- Stable Position average open price
- Atomic Initial Bootstrap type 9, geometry/Level states and replay
- Tests C-01..C-13 and C-23..C-30, plus C-31..C-37

### WP-06C.2 — Normal Entry Runtime & Position Mapping
- Serialized EA runtime cycle and quote/tick de-duplication
- Candidate → Resolver → Policy → Adapter integration
- Normal `POSITION_MAPPING` payload creation and durable Mapping + ACTIVE
- Stable Position/VWAP confirmation
- WP-05C post-Mapping reconciliation/gate release
- Bounds, foreign-instance isolation and deferred candidate behavior
- Tests C-14..C-22 and C-38..C-42

Design/planning may proceed in parallel. Implementation, PO runtime verification and CTO Formal Review are sequential: C.1 must close before C.2 implementation begins.

## 7. Product Owner Decision — Resolved

**D-06-09: Initial fill slippage outside captured Bounds (PO-approved 2026-12-01).**

An Initial market request may be sent while the executable quote is inside Bounds, but the actual completed-fill Deal VWAP can slip outside the immutable Bounds captured in the Initial Intent. Existing geometry validation requires Anchor to be within Lower/Upper Bounds.

The Product Owner approved the CTO recommendation:
- Enter Recovery Error (Fail Closed).
- Preserve all durable Deal and Position evidence.
- Do not shift/widen Bounds, fabricate Grid geometry, or promote an out-of-Bounds Anchor.
- Do not automatically close the resulting Position.
- Keep the Entry Gate closed until an explicit recovery procedure resolves the condition.

This decision resolves OQ-06C-01 and unblocks the C.1 design contract and Test C-49. It does not authorize WP-06C implementation.

## 8. Manual Mapping Recovery Architecture — D-06-10 (PO-approved 2026-12-01)

The earlier Product Owner agreement requires the architecture to support future user-assisted Manual Mapping if Automatic Mapping cannot resolve a Position. Current WP-06C scope remains Automatic Mapping first; no UI/Recovery Tool or manual-operation workflow is implemented in this WP.

### Required architecture contract
- Automatic Mapping is the default resolver. An owned orphan, ambiguous association or mapping conflict transitions to Recovery Mode / Recovery Error, preserves all evidence and keeps the Entry Gate closed.
- Provide a resolver seam so a future Manual Mapping source can propose a candidate association without owning or bypassing validation, persistence, Reducer state or reconciliation.
- The user may only select an eligible Position proven to belong to the exact current Grid Instance. Manual selection cannot adopt Foreign, other-Instance, manually opened/unowned or otherwise unproven Positions.
- Both Automatic and future Manual decisions pass one shared validator: exact Instance ownership (Symbol + Magic + available Instance evidence), durable exact Request/Order/Deal association, Position Identifier and current Ticket, aggregate volume, `POSITION_PRICE_OPEN` vs Deal VWAP within one Symbol tick where applicable, target Level/Anchor validity, uniqueness and absence of conflicting mapping, and a fresh complete/stable Position snapshot.
- Revalidate against a fresh snapshot at commit time. If evidence is missing, stale, ambiguous or contradictory, reject and remain in Recovery Error.
- User confirmation is an explicit authorization of the proposed association, not a bypass. The accepted mapping must be committed through the existing canonical `POSITION_MAPPING` journal + Reducer path, append/flush before publication, with idempotent replay and auditable diagnostics. No second mapping store or direct in-memory mutation.
- Entry Gate reopens only after durable Mapping and WP-05C reconciliation using a fresh complete/stable snapshot.

### Scope boundary
The UI/Recovery Tool, operator experience and any manual handling of Positions without provable Instance ownership are deferred. D-06-10 is an architecture compatibility requirement, not authorization to implement Manual Mapping now and not a change to the current one-Request : one-Position-Identifier limit.

## 9. Safety and Validation Boundaries
- No Trade Requests in Unit Tests.
- No Strategy Tester trading execution is included in WP-06C; that belongs to separately authorized WP-06E.
- No Demo/Live.
- No True Terminal Restart / power-loss proof claim. D-06-06 remains separate research.
- No Multi-Position-per-Request support; multiple Position Identifiers remain Recovery Error.
- No source edits, Compile claims, Commit or Push during this design review.
