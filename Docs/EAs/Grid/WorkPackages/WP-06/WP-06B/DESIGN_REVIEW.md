# WP-06B — CTO Design / Contract Review

Updated: 2026-11-30  
Status: **CTO DESIGN SIGN-OFF — APPROVED (2026-11-30)**  
Product Owner decision: **D-06-07 APPROVED (2026-11-30)**  
Implementation authorization: **AUTHORIZED by Product Owner (2026-11-30); Freebuff selected initially, ChatGPT now continuing the uncommitted work after Freebuff quota exhaustion.**

## 1. Review Scope

Reviewed the current WP-06B `SPEC.md` and `TEST_PLAN.md` against:
- WP-06A Production EA shell and canonical Reducer/Journal/Snapshot implementation;
- `GridEntryMappingReducer.mqh`, `GridEntryMappingStorage.mqh`, `GridEntryMappingSnapshotStorage.mqh`;
- `GridEntryExecutionAdapter.mqh` and `GridEntryExecutionPipeline.mqh`;
- WP-05C Open Position Reconciliation;
- WP-06C Initial Intent / Atomic Bootstrap contract;
- D-06-02 Probe source and its recorded limitations.

No Source Code was modified and no Compile/Runtime test was run.

## 2. Findings

### CRITICAL — B-CR-01: No durable fill-set completion boundary

Current Reducer accepts Deal Association while aggregate volume is merely `<= Requested Volume`. Current `ApplyPositionMapping` only requires mapped Position volume to be `<= associated Deal volume`. There is no durable state proving that the exact-order Deal set is complete and the broker Order is terminal.

Consequences:
- An observed partial Deal set could be mistaken for the complete fill set.
- A Position could be mapped while its Order is still active and a later Deal may arrive.
- WP-05C may observe a Position whose volume matches only the currently observed subset, while the Request remains unresolved.

Required correction:
- Correlation must remain provisional until a complete exact-order History scan and a terminal History Order state are both established.
- Persist an explicit terminal/fill-set-finalized marker before any Position Mapping.
- Mapping must require finalized evidence and Position volume equal to aggregate Deal volume within Symbol volume-step precision; not merely less than or equal.
- A new Deal Ticket for an already-finalized Order is a conflict and must fail closed. An exact duplicate of an already persisted Deal remains a no-op.

### CRITICAL — B-CR-02: Duplicate Deal idempotency contract conflicts with Reducer

WP-06B requires identical Deal Ticket + identical evidence to be an idempotent no-op. Current `ApplyDealAssociation` rejects any existing Deal Ticket through `FindDeal(fields[2]) >= 0`. The current snapshot parser also rejects duplicate Deal Tickets unconditionally.

Required correction:
- Compare the complete evidence tuple for an existing Deal Ticket.
- Exact equality => no-op, including deterministic Journal replay.
- Any changed field => Recovery Error; never overwrite or double-count.
- Apply the same semantics to live append/apply and Snapshot restore/replay.

### MAJOR — B-MJ-01: Current Deal Association schema cannot carry required evidence

Current v1 Deal Association payload stores only Request ID, Deal Ticket, Position Identifier and Volume. The current Snapshot D-record stores the same four fields. It cannot durably prove exact Order Ticket, Symbol/Magic, Deal Entry/Direction or actual Deal Price, and cannot compute the approved partial-fill VWAP after restart.

Required correction:
- Define an exact versioned Deal Association v2 payload containing at least Request ID, exact Order Ticket, Deal Ticket, Position Identifier, Symbol, Magic, Deal Entry, Deal Type, Volume and actual Deal Price. Preserve all 64-bit identifiers as canonical decimal strings. Include Deal time (prefer millisecond precision) for diagnostics/deterministic ordering.
- Add a read-only completed-fill projection for WP-06C, including Order Ticket, Position Identifier, Deal count, aggregate volume, volume-weighted actual fill price and finalized status.
- Version Snapshot serialization to preserve the expanded Deal evidence and finalization marker. Keep readers for existing STATE v1/v2 and legacy Deal v1. Do not fabricate missing legacy fields; an unresolved legacy Deal v1 set that needs the missing evidence must fail closed.
- Because WP-06A established Journal schema v2 with record type 6, any new record type must be version-gated. Recommended: add a dedicated `ENTRY_ORDER_FINALIZED` record type 7 under Journal schema v3; new readers accept v1/v2/v3 and enforce the allowed record-type range per schema. Do not overload `LIFECYCLE_UPDATE`.

### MAJOR — B-MJ-02: Accepted Request may have no usable Order Ticket

Current `ApplyExecutionResult` accepts decimal Order Ticket `0` for an accepted outcome. `TryGetUnresolvedRequest` does not require a positive persisted Order Ticket. Without a valid Order Ticket, exact `DEAL_ORDER` correlation and bounded exact-order History fallback are impossible.

Required correction:
- Accepted/PLACED/DONE/DONE_PARTIAL unresolved Requests require a valid positive exact Order Ticket before correlation.
- `ResultDeal()` remains a hint only and never substitutes for Order Ticket.
- Missing/zero/invalid Order Ticket after an accepted execution result => Recovery Error; never guess by Comment, Magic, price or time.

### MAJOR — B-MJ-03: Order terminality and no-fill resolution are underspecified

The current contract says to collect all Deals but does not define when the set is complete or how a terminal Order with zero/partial fill resolves the durable Request.

Required correction:
- Validate the selected History Order against persisted Request: exact Order Ticket, Symbol, Magic, BUY/SELL Order Type, setup time, Position Identifier and requested volume.
- Treat active/nonterminal states (including `ORDER_STATE_STARTED`, `PLACED`, `PARTIAL` and request-transition states) as pending; do not finalize or map.
- Only finalize after a complete exact-order History scan and a terminal Order state. Validate each Deal's `DEAL_ORDER`, `DEAL_ENTRY`, `DEAL_TYPE`, Symbol, Magic, Position Identifier, Volume and Price.
- Under the current Hedging entry contract, only `DEAL_ENTRY_IN` with direction matching the Request is valid. Multiple Position Identifiers, overfill or contradictory Order/Deal evidence => Recovery Error.
- A terminal canceled Order with a positive partial fill may be accepted only after all Deals share one Position Identifier and the stable Position volume equals the complete aggregate Deal volume.
- A terminal Order with no Deals requires a durable no-fill resolution record; it must not be treated as “no fill” when History is incomplete.

**Product Owner decision — RESOLVED (D-06-07, approved 2026-11-30):** The Product Owner approved the CTO recommendation. A normal accepted Request whose Order is terminal and whose complete exact-order History scan proves zero Deals is durably resolved and its target returns to `READY` for a later retry. A terminal partial fill with valid positive Deal evidence is accepted at actual filled volume after stable Position reconciliation. Initial Entry no-fill returns to `WAIT_INITIAL_ENTRY` under D-06-03. Incomplete or contradictory evidence enters Recovery Error and keeps Entry Gate closed.

### MAJOR — B-MJ-04: Serialized worker is not yet defined in the Production EA

WP-06A's `TGK_GridV1.mq5` has no `OnTimer` or event queue. WP-06B requires processing outside `OnTradeTransaction`, including startup recovery when no tick arrives.

Required correction:
- `OnTradeTransaction` only enqueues exact `trans.deal` plus `trans.order` as a callback hint into a fixed-capacity queue (128), or sets a dirty flag. The persisted Request Order Ticket and `DEAL_ORDER` remain authoritative. No History API, Reducer mutation, Journal append, Snapshot scan or Position scan in the callback.
- Add a serialized `OnTimer` worker (CTO proposal: 1-second cadence) and start it for both READY and WAIT_INITIAL_ENTRY runtime states; kill it on `OnDeinit`.
- Process at most 32 newly queued/newly persisted Deal evidence records per cycle. Queue overflow sets an explicit recovery-needed flag and forces bounded exact-order History recovery. While an accepted Request remains unresolved, poll its exact Order each timer cycle even without a callback so missed events and terminal no-fill are detected.
- Clarify retry semantics: the maximum 3 attempts should count failed/incomplete full History acquisition attempts, not successful pagination cycles. A successful bounded scan may require multiple 32-record persistence cycles (up to the 256-record window); already persisted exact Deal evidence is skipped idempotently on subsequent cycles.

### MAJOR — B-MJ-05: Bounded History scan needs an exact completeness algorithm

Required correction:
- Validate the exact History Order first; derive the bounded window from its setup time (60 seconds before setup through current server time), with the existing 24-hour maximum age.
- `HistorySelect` failure, any invalid ticket in the selected range, any required `DEAL_ORDER` read failure, any required matching Deal property read failure, or a selected window exceeding 256 records => incomplete/fail closed. Never infer zero fill.
- During a `HistorySelect` enumeration, use `HistoryDealsTotal()` + `HistoryDealGetTicket(index)` and ticket-based property getters. Do not call `HistoryDealSelect()` inside the enumeration: it replaces the selected Deal list and invalidates the scan.
- Re-scan the bounded window on later cycles, skip exact already-durable Deal evidence, and only append the finalization marker after a complete scan has found no additional unseen Deal.
- Do not run a full-account History scan every tick.

### MAJOR — B-MJ-06: WP-05C / WP-06C responsibility boundary is inaccurate

WP-05C Reconciliation validates owned Positions and durable Deal Association evidence; it does not discover Deals or create a new Entry Position Mapping. WP-06C owns the normal/initial mapping/bootstrap transition after evidence is complete.

Required correction:
- WP-06B owns callback intake, exact Order→Deal correlation, durable per-Deal evidence, terminal/fill-set finalization and the read-only completed-fill projection.
- WP-06C owns complete/stable Position snapshot acquisition, WP-05C reconciliation, comparison against finalized aggregate volume/Position Identifier, and the normal Position Mapping or atomic Initial Bootstrap commit.
- No Mapping/ACTIVE transition is allowed from callback or Deal evidence alone.

### MAJOR — B-MJ-07: Initial Request compatibility needs an explicit shared projection

WP-06C's approved Initial Intent is pre-configuration and has no normal Config Epoch. Current Reducer unresolved-request projection is based on the normal Entry Request schema.

Required correction:
- WP-06B must consume a typed unresolved-request projection that distinguishes normal Entry Request from typed INITIAL_ENTRY and does not invent a normal Config Epoch for Initial Intent.
- WP-06C owns Initial Intent and Initial Bootstrap semantics. WP-06B must not implement or redefine D-06-03; it only correlates the persisted Order and exposes completed Deal evidence through the shared interface.

## 3. MQL5 Order-State Reference

The official MQL5 order-properties reference distinguishes active `ORDER_STATE_PARTIAL` from historical terminal states and notes that an order can be canceled after partial execution. This is why WP-06B must not equate “some Deals observed” with “fill set complete”:

- [MQL5 Order Properties](https://www.mql5.com/en/docs/constants/tradingconstants/orderproperties)
- [MQL5 order properties guide](https://www.mql5.com/en/book/automation/experts/experts_order_properties)

The D-06-02 Probe observed only one BUY / one Deal and does not prove partial-fill broker behavior. WP-06B fake tests can prove deterministic handling of multiple same-Order Deals; any broker/Tester partial-fill claim remains separate evidence and requires explicit PO approval before a Trade Request probe.

## 4. Required Test Plan Expansion

Retain B-01..B-09 and add at least:
- B-10: accepted execution result with Order Ticket 0 => Recovery Error; no heuristic correlation.
- B-11: Order remains active / ORDER_STATE_PARTIAL => no finalization, no mapping, gate remains closed.
- B-12: terminal FILLED Order + complete Deal set => finalization only when aggregate evidence is consistent.
- B-13: terminal CANCELED Order with partial Deals => valid only for one Position Identifier and stable Position volume equal to aggregate Deal volume.
- B-14: terminal no-fill Order + complete exact History => durable no-fill resolution; incomplete History must not clear Request.
- B-15: identical duplicate Deal evidence during callback/History/replay => no-op; same Ticket with any changed field => Recovery Error.
- B-16: unseen Deal arrives after finalization => Recovery Error; exact known duplicate remains no-op.
- B-17: complete bounded History with >32 matching Deals paginates across cycles without exceeding 32 new records/cycle; >256 selected records fails closed.
- B-18: History selection, ticket enumeration, DEAL_ORDER or matching Deal property read failure => incomplete; retry counter counts failed full acquisition attempts only.
- B-19: Snapshot v1/v2 compatibility, Deal v1 legacy handling, Deal v2/finalization v3 persistence and replay/compaction.
- B-20: Initial Intent pre-Config-Epoch projection is accepted by the correlator without creating normal configuration or Anchor state.
- B-21: verifies that Mapping before durable Deal finalization is rejected and finalized evidence is available for the WP-06C handoff. It does not exercise WP-05C or the stable Position Acquirer. The C.2 order is: finalized Deal set → complete/stable Position Snapshot → durable WP-06C.2 Mapping → fresh WP-05C reconciliation/Gate release.

Every test remains no-trade and uses fake Event/History/Deal/Reducer/Snapshot ports.

## 5. Implementation Boundary / Authorization

- The SPEC/TEST_PLAN were amended on 2026-11-30 to resolve the findings above and record D-06-07. This review is a design/contract sign-off only; it does not authorize implementation.
- Expected core impact: Entry Mapping Reducer + Journal/State Snapshot compatibility; a bounded event-intake queue; an exact-order History correlator; WP-06A EA event wiring; focused fake-port tests and affected persistence/reconciliation regression tests.
- No Trade Requests in Unit Tests. No Demo/Live. No Source Code changes during this design review.
- After SPEC/TEST_PLAN are finalized, require fresh no-trade Grid Regression PASS and explicit Product Owner implementation authorization. User chooses Codex or Freebuff.
- No commit/push without explicit authorization.

## 6. Review Disposition

**APPROVED — CTO DESIGN / CONTRACT SIGN-OFF (2026-11-30).** The Product Owner decision is recorded as D-06-07; SPEC.md and TEST_PLAN.md now define terminal fill/no-fill outcomes, durable finalization, duplicate idempotency, schema/version compatibility, serialized worker and exact History completeness, plus the WP-05C/WP-06C handoff boundary. Findings B-CR-01 through B-MJ-07 are accepted as mandatory implementation requirements and are reflected in the updated contract and tests. The design sign-off remains the governing technical contract. Product Owner subsequently authorized WP-06B implementation on 2026-11-30; implementation is IN PROGRESS. This authorization does not authorize WP-06C–E.

## 7. CR-01..CR-03 Remediation Contract Addendum (2026-11-30)

This addendum records the technical choices used to remediate the formal code-review findings without changing Product Owner trading behavior:

- **CR-01:** Keep full finalized Deal Association evidence after Position Mapping in STATE v4. A late callback for a mapped positive-fill Order is checked against the exact terminal History Order, exact `DEAL_ORDER`, every durable Deal evidence tuple and the final count/Position Identifier/aggregate volume/VWAP. Exact duplicate is a no-op; unseen or changed evidence is Recovery Error. If evidence was already released after Position close, an owned Order without a retained finalized Request fails closed rather than being discarded.
- **CR-02:** A terminal positive-fill History Order must expose `ORDER_POSITION_ID > 0` and that identifier must equal the single Position Identifier across all matching Deals. Terminal no-fill may have Position Identifier zero.
- **CR-03:** Entry Intent v3 persists `request_time_ms` from `TimeTradeServer()` immediately before Intent append / market request. STATE v4 persists it. History Order setup time may be at most 2 seconds earlier than the Request timestamp, allowing for second-level MT5 Order setup resolution. Entry Intent v1/v2 and STATE v1/v2/v3 remain readable; an unresolved legacy Request without time evidence fails closed.
- STATE v4 retains mapped Deal evidence within a 1,000-row per-Instance Snapshot cap, aligned with the 1,000 Position Mapping limit; exceeding the cap fails closed before evidence is appended. The separate 256-record History recovery-window cap is unchanged.

These are implementation-level resolutions of CR-01..CR-03. They do not constitute runtime verification or a repeat CTO Formal Code Review approval. Product Owner must run the remediation tests and no-trade regression before the next formal review.


## CR-05 Implementation Contract Follow-up — 2026-12-01

The approved design's single 128-entry callback queue is implemented with a bounded secondary evidence buffer of 128 entries. This is an implementation-level refinement, not a product behavior change. Every callback accepted into either buffer retains its exact Deal Ticket and callback Order hint. The serialized worker resolves actual DEAL_ORDER and accounts for each retained event before clearing overflow state. If the total bounded capacity of 256 is exhausted, the event cannot be retained and the worker fails closed as Recovery Error. No full-account History scan is introduced. Runtime verification remains pending.
