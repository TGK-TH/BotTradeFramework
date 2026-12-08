# WP-06 — Design Decisions / Open Questions

อัปเดต: 2026-12-03
สถานะ: WP-06A/B/C DONE with CTO Formal Code Reviews APPROVED. D-06-08..D-06-10 approved; D-06-11 TP retry policy and D-06-12 Reset Close retry policy approved by Product Owner on 2026-12-03. WP-06D design decisions approved; Product Owner authorized WP-06D implementation on 2026-12-03 after reporting fresh no-trade Grid Regression PASS. Await selection of one Implementer (Codex, Freebuff, Claude Code, Antigravity). WP-06E implementation NOT authorized.

## Confirmed Product Constraints
- Goal: operational functional Grid V1 in MT5 Strategy Tester before Demo.
- Intended account: MT5 Hedging.
- Chart Symbol only; system-managed Instance ID/Magic.
- Inputs: Upper/Lower Bounds, Grid Mode BUY/SELL, Grid Step, Fixed Lot.
- Initial Entry only inside inclusive Bounds; actual fill establishes Anchor.
- Outside Bounds blocks new entries only; existing Position management continues.
- One unresolved Entry Request per Instance.
- Current supported contract: one Entry Request : one Position Identifier. Multiple identifiers/overfill fail closed.
- Multi-Position architecture is deferred until after Tester validation and before Demo.
- Unit Tests never send Trade Requests. No Demo/Live execution in WP-06.

## D-06-01 — Per-Position TP (Product Owner approved)
- TP is broker-side per Position, not Basket TP.
- BUY = actual fill + 1 × entry-time GridStep; SELL = actual fill − 1 × entry-time GridStep.
- Applies to Anchor and normal Grid Positions.
- Existing Position TP is not changed by GridStep Input changes; new Positions use current Step.
- After TP close, Level must not re-enter until original Entry Level is retouched/crossed.
- Full Close remains reason-free; no TP/SL/manual Closing Deal classification.
- WP-06D verifies this behavior and defines TP modification failure handling.

## D-06-02 — Minimal Strategy Tester Probe (CLOSED)
- Product Owner accepted closure on 2026-11-28 after R-03 evidence and CTO review.
- R-03: MT5 build 6361, XAUUSD M1, Real Ticks; one BUY 0.01 request, Order #2, Deal #2, Position ID #2; exact-order History, required properties, four callbacks, overflow 0 and same-run recovery passed for that run.
- It does not prove SELL symmetry, partial-fill/multi-Deal behavior, True Terminal Restart or crash/power-loss durability.
- TRUE_RESTART_RECOVERY remains NOT_TESTED. Same-run cold-state recovery is not a true process restart.
- No further Probe request is authorized by closure.

## D-06-03 — Initial Entry / Atomic Anchor Bootstrap (Product Owner approved)
- Persist typed INITIAL_ENTRY Intent before first request; no fabricated Anchor/Level/Config Epoch.
- Correlate exact Order→Deal evidence and confirm one Position Identifier with consistent volume.
- Anchor uses actual Deal Price; partial Deals for one Identifier use volume-weighted average.
- One compound canonical journal record commits config incl. Fixed Lot, Config Epoch, geometry, Anchor mapping and ACTIVE.
- Append/flush before in-memory publication; failure/uncertainty keeps gate closed.
- No normal candidate evaluation before Bootstrap commit.

## D-06-04 — Canonical Configuration Authority (Product Owner approved)
- Canonical Mapping Reducer Snapshot + Journal owns trading config/geometry incl. Instance/Symbol/Magic, Mode, Bounds, Step, Anchor, geometry, Config Epoch, Deal Associations, Position Mappings and Fixed Lot.
- Lifecycle persistence owns orchestration/reset metadata only. Duplicate legacy values are mirrors; mismatch fails closed.
- Missing Fixed Lot migration may adopt validated current Input only for a persisted legacy canonical Grid state after a complete/stable full-account snapshot proves no owned live Position and canonical recovery proves no unresolved Request; otherwise Recovery Error.
- WP-06A owns the D-06-04 schema amendment in the existing Reducer + Journal + Snapshot: dedicated versioned `FIXED_LOT_MIGRATION` record, canonical Fixed Lot/presence projection, backward-compatible legacy Snapshot read, and new Snapshot serialization/replay/rotation support. No second store and no `LIFECYCLE_UPDATE` overloading.
- Migration append + flush precedes projection publication; identical replay is a no-op; conflicting duplicate/evidence fails closed. Migration records source Config Epoch and preserves it because this is schema normalization, not a user-requested trading configuration transition.
- A fresh instance with no canonical Grid state defers Fixed Lot persistence to WP-06C's atomic Initial Bootstrap. WP-06C consumes the WP-06A Fixed Lot API and may change Reducer/Storage only for D-06-03 Initial Intent/Bootstrap.
- Config Epoch advances only through committed canonical configuration transitions; schema migration preserves the existing epoch.

## D-06-05 — Exact Tester Execution Contract
- Not a separate design choice awaiting discovery: WP-06E must record the exact supported Hedging account mode, Symbol constraints, actual filling mode, tick model and Request/Order/Deal/Position evidence.
- Validate one Request : one Position Identifier in that exact configuration. If more than one Identifier appears, stop and preserve evidence; current architecture is not accepted for that configuration.
- R-03's one BUY/single Deal is not sufficient to close this acceptance.

## D-06-06 — True EA/Terminal Restart Recovery (Separate Research)
- Not part of WP-06A–E implementation or WP-06E acceptance.
- Genuine terminal restart requires a new terminal process using the same terminal data folder; EA reinit/re-attach or same-run cold-state simulation is not sufficient.
- Keep TRUE_RESTART_RECOVERY=NOT_TESTED until demonstrated. Process-crash/power-loss claims require separate evidence and are not inferred from FileFlush invocation.
- Separate Trello card #25 remains a research item; no implementation or trade request authorized.

## D-06-07 — Entry Order Terminal Fill / No-Fill Resolution (Product Owner approved 2026-11-30)
- Normal accepted Entry Request whose exact History Order is terminal and whose complete exact-order History scan proves zero Deals must be durably resolved as no-fill; clear the unresolved Request and return its target to `READY` for a later normal evaluation/retry.
- Terminal partial fill with valid positive Deals is accepted at actual filled volume only after every Deal is durably recorded, the exact Order is terminal/finalized, and a complete/stable Position snapshot confirms the same single Position Identifier and aggregate volume within Symbol volume-step precision.
- Initial Entry no-fill returns to `WAIT_INITIAL_ENTRY` under D-06-03; do not apply normal Grid `READY` semantics to Initial Intent.
- Incomplete History, active/nonterminal Order, missing/invalid Order Ticket, multiple Position Identifiers, overfill or contradictory evidence must not resolve or map; enter Recovery Error and keep Entry Gate closed.
- This decision defines Product behavior only. WP-06B implementation requires separate explicit PO authorization.



## D-06-08 — Immutable Initial Request-Time Configuration Snapshot (Product Owner approved 2026-12-01)
- Before sending an Initial Entry Trade Request, persist a typed Initial Intent containing the complete validated request-time configuration: Symbol, Instance ID, Magic, Mode, Upper/Lower Bounds, Grid Step and Fixed Lot.
- This snapshot is immutable for the lifetime of that unresolved Request, including across EA reinitialization/terminal restart. Current chart Inputs cannot mutate or replace it.
- If the attempt is durably resolved as no-fill, discard its snapshot and allow a subsequent Initial Intent to capture the then-current validated Inputs.
- If the Request fills, the atomic Initial Bootstrap must use only the captured snapshot. Different current Inputs are processed as pending changes after Bootstrap under WP-06A rules.
- The Intent snapshot is temporary in-flight evidence, not a second canonical configuration store. Successful Bootstrap promotes the captured values into the existing canonical Reducer/Journal/Snapshot authority.
- WP-06C must preserve D-06-04 ownership: do not reimplement legacy Fixed Lot migration or create a parallel Fixed Lot persistence path.

## D-06-09 — Initial Fill Slippage Outside Captured Bounds
- Approved by Product Owner on 2026-12-01.
- Scenario: the Initial Entry executable quote is inside the inclusive Bounds captured in its durable Initial Intent, but the actual completed-fill Deal VWAP is outside those captured Bounds because of slippage.
- Required behavior: enter Recovery Error (Fail Closed). Preserve all durable Deal and Position evidence for explicit recovery.
- Do not shift, widen, or otherwise mutate the captured Bounds; do not fabricate Grid geometry or promote an Anchor outside Bounds; do not automatically close the resulting Position.
- Keep the Entry Gate closed until an explicit recovery procedure resolves the condition. Existing evidence must remain available; no automatic retry or compensating trade is implied.
- Rationale: preserve the approved hard-Bounds contract and avoid inventing geometry or taking an unapproved position-closing action.

## D-06-10 — Manual Mapping Recovery Capability (Product Owner approved 2026-12-01)
- Automatic Position Mapping remains the default. If it cannot safely resolve an owned Position because of orphan, ambiguity or conflict, enter Recovery Mode / Recovery Error, preserve all evidence and keep the Entry Gate closed.
- WP-06 architecture must support a future user-assisted Manual Mapping resolver/UI without redesigning canonical Mapping persistence, Reducer, ownership validation or WP-05C reconciliation. UI and manual operation are deferred; WP-06C does not implement them.
- Manual Mapping may only resolve a Position proven to belong to the exact current Grid Instance. It must never adopt Foreign Symbol/Magic, another Instance, manually opened/unowned or otherwise unproven Positions.
- Automatic and future Manual proposals share the same validation and commit path: exact ownership; durable Request/Order/Deal association; Position Identifier/Ticket; volume; Position open-price vs Deal VWAP within one tick where applicable; valid target Level/Anchor; uniqueness/no conflict; and a fresh complete/stable snapshot revalidated at commit.
- User confirmation authorizes only the proposed eligible association. Commit through the existing canonical `POSITION_MAPPING` Journal + Reducer path, append/flush before publication, idempotent replay and audit diagnostics. No parallel mapping store, direct mutation or validation bypass.
- Entry Gate reopens only after durable Mapping and WP-05C fresh-snapshot reconciliation. If evidence cannot prove ownership or association, reject and remain in Recovery Error.

## D-06-11 — TP Protection Retry Policy (Product Owner approved 2026-12-03)
- Maximum 3 TP modification attempts per Position Identifier, including the initial attempt (not 1 initial attempt plus 3 retries).
- At most 1 attempt per serialized management cycle. Every attempt requires fresh Position reselection and exact ownership/Identifier revalidation.
- Persist per-Position protection status and attempt count in Lifecycle orchestration metadata keyed by Position Identifier; retry state must survive restart and must not silently reset.
- Verify broker-side TP after every modification by freshly selecting the exact Position; CTrade/request return alone is not proof of protection.
- Exhaustion or non-retryable failure => `POSITION_PROTECTION_ERROR`, close the new-entry gate, retain Position Mapping/ACTIVE, and do not automatically close the Position.
- This decision approves TP retry/error behavior only. Reset close retry behavior is governed separately by D-06-12.

## D-06-12 — Reset Close Retry Policy (Product Owner approved 2026-12-03)
- Maximum 3 close attempts per Position Identifier, including the initial attempt (not 1 initial attempt plus 3 retries).
- At most 1 close attempt for a given Position Identifier per serialized management cycle. Before each attempt, acquire a fresh complete/stable Position snapshot, then freshly reselect the exact Position and revalidate exact ownership and Position Identifier.
- Persist per-Position reset-close status and attempt count in Lifecycle orchestration metadata keyed by Position Identifier; the state must survive restart and must never silently reset.
- Never issue a duplicate close request while a previous close outcome remains unresolved. A CTrade/request return alone does not prove closure; only the fresh complete/stable snapshot and WP-05C reconciliation establish whether the Position remains or is fully closed.
- After 3 unsuccessful attempts or a non-retryable close rejection, enter `RESET_CLOSE_ERROR`, keep reset pending and the new-entry gate closed; retain Position Mapping/ACTIVE while the Position remains. Do not force-clear mapping, assume flat, commit reset or rebuild geometry.
- Continue safe Position/TP observation and require explicit recovery. Partial Close remains ACTIVE while positive volume remains; Full Close requires stable-snapshot absence.

## WP-06 Contract Summary
- WP-06A: canonical-first startup, D-06-04 Fixed Lot schema amendment + safe legacy migration (dedicated journal record, Reducer projection and versioned Snapshot compatibility), Lifecycle mirror validation, stable Position reconciliation and gate release.
- WP-06C uses WP-06A Fixed Lot validation/normalization contracts. A fresh instance has no canonical Fixed Lot projection yet, so D-06-08 requires the validated Fixed Lot to be captured in the pre-config Initial Intent and promoted only by atomic Bootstrap. WP-06C must not reimplement D-06-04 legacy migration or create a parallel canonical store.
- WP-06B: bounded fixed-capacity OnTradeTransaction intake, serialized exact Order→Deal correlation, versioned/idempotent Deal evidence, terminal fill-set finalization, D-06-07 durable normal no-fill/partial-fill handling, bounded exact-order History fallback; CR-01..CR-06 accepted, Product Owner reports all current Grid tests PASS, 11 affected programs compile 0 errors/0 warnings, CTO Formal Code Review APPROVED (2026-12-01).
- WP-06C: typed Initial Intent, atomic Initial Bootstrap, actual fill-derived Anchor, normal Grid candidate execution.
- WP-06D: per-Position TP protection/retry, reason-free Full Close + retouch behavior, exact-owned close/reconcile/reset sequencing.
- WP-06E: focused integrated Tester scenarios, exact configuration verification and reproducibility package.

## Execution / Approval Boundary
- WP-06A is Done after Freebuff implementation, PO-reported Compile/Runtime PASS and CTO Formal Review APPROVED on 2026-11-30. WP-06B CTO Design/Contract Sign-off is APPROVED on 2026-11-30 after D-06-07 PO approval; Product Owner implementation authorization was received on 2026-11-30 and remains limited to WP-06B. WP-06C Design/Planning is authorized; WP-06C implementation is not authorized. WP-06D/E remain unauthorized.
- WP-06C Design/Planning was explicitly authorized by PO on 2026-12-01; this does not authorize implementation. WP-06C implementation still requires a separate explicit PO authorization and fresh no-trade Grid Regression PASS. WP-06D/E require their own separate authorization.
- Implementation/User Verification/CTO Review remain sequential one WP at a time.
- No Demo/Live requests; no commit/push without explicit approval.
