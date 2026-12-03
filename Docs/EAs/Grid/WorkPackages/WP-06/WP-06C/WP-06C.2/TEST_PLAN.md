# WP-06C.2 — Test Plan

**Status:** Final after CTO Design Review; OQ-C2-01 approved. Product Owner authorized implementation on 2026-12-02; Implementer: Freebuff. Fresh pre-implementation no-trade Grid Regression baseline: Product Owner reported ALL PASS on 2026-12-02. Implementation start gate is SATISFIED.
**Date:** 2026-12-02

## 1. Preconditions

- WP-06C.1 is DONE and CTO Formal Code Review APPROVED.
- WP-06A, WP-06B and WP-05C are DONE; existing APIs are reused.
- Product Owner separately authorizes WP-06C.2 implementation before source/test implementation begins.
- Fresh no-trade Grid Regression baseline is recorded before implementation.
- Unit Tests use Fake Execution/Journal/History/Position/Snapshot ports. No Trade Requests.

## 2. Existing shared WP-06C coverage retained

- C-14..C-22: candidate context, Policy rejection, unresolved request, duplicate suppression, deferred candidate, candidate priority, evidence handoff, Bounds and foreign-position behavior.
- C-38..C-44: normal Mapping, open-price/VWAP mismatch, stable snapshot price evidence, post-Mapping WP-05C Gate release, tick de-duplication, pending event work and multiple Position Identifiers.
- C-50: owned orphan / ambiguous / conflicting automatic Mapping preserves evidence and fails closed.
- C-51..C-57: future Manual resolver compatibility only; no UI/manual operation in C.2.

C-51..C-57 do not authorize Manual Mapping UI or adoption of Foreign/unowned Positions.

## 3. Additional C.2 tests

| ID | Scenario | Expected |
|---|---|---|
| C-58 | Previous Request is finalized while a newer Request remains unresolved; projection returns previous Request | Exact Request ID/Order/target/epoch mismatch prevents Mapping/no-fill resolution; current Request remains unresolved |
| C-59 | Exact finalized positive-fill projection and one matching Position among multiple owned Positions | Only exact Position Identifier maps to exact target; existing owned Positions are not remapped |
| C-60 | Completed-fill projection has wrong Request ID, Order Ticket, target kind, Level index or Config Epoch | Recovery Required; no Mapping/ACTIVE and no candidate |
| C-61 | Exact terminal no-fill belongs to Coordinator's current pending Request | No Mapping; hydrate canonical state, run fresh WP-05C snapshot and release Gate before next candidate |
| C-62 | Stable Position volume differs from aggregate Deal volume beyond normalized Symbol precision / Reducer tolerance | Recovery Error; no Mapping |
| C-63 | POSITION_PRICE_OPEN differs from Deal VWAP by more than one Symbol tick, or tick size is missing/invalid | Recovery Error; no Mapping |
| C-64 | Snapshot generation or base sequence becomes stale before consume/commit | Reject snapshot; reacquire; no Mapping from stale evidence |
| C-65 | Mapping Journal append/flush fails | No Reducer Mapping/ACTIVE; Request remains unresolved; no candidate |
| C-66 | Mapping append succeeds but Reducer apply, Coordinator hydration or post-Mapping WP-05C Gate release fails | Preserve durable Mapping/evidence; Gate stays closed; Recovery Required; replay only |
| C-67 | Normal Level crosses WAIT_ACTIVATION → READY and is selected on a later eligible tick | Existing LEVEL_STATE record appended/flushed/applied before Resolver/Policy/Adapter can approve candidate |
| C-68 | One or more Level activation records fail during a price observation | No candidate; runtime Recovery Required; successfully committed independent transitions replay; uncommitted Levels remain non-entry-eligible |
| C-69 | Anchor activation is pending but Reducer already contains canonical READY | Treat as already durable, confirm Coordinator activation, no duplicate Anchor record |
| C-70 | Deferred candidate exists while Request unresolved; Mapping causes WP-05C Coordinator hydration | Capture before hydration; restore after Gate release only if eligible/unmapped; offer no earlier than next new tick |
| C-71 | EA/Terminal restart occurs while deferred candidate was process-local | Do not fabricate/restore stale candidate; wait for fresh observed crossing |
| C-72 | C.1 Initial Bootstrap completes and leaves Coordinator reconciliation pending | Normal Entry disabled until fresh WP-05C releases Gate; then Initial runtime deactivated and normal runtime enabled |
| C-73 | Same time_msc, Bid and Ask observed by OnTimer and OnTick | One candidate evaluation total; other handler may process evidence but cannot repeat price evaluation |
| C-74 | OnTimer runs with no new tick identity | Deal/history/recovery work may continue; no candidate evaluation |
| C-75 | WP-06B returns INCOMPLETE/PAGINATE or queue/overflow/recovery work remains | No Mapping and no candidate; preserve Request/evidence and continue bounded worker behavior |
| C-76 | Executable quote outside canonical Bounds while existing mapped Position exists | No new Trade Request; due evidence/reconciliation not skipped; no automatic Position close |
| C-77 | Current chart Fixed Lot Input differs from canonical Reducer Fixed Lot | Normal Request uses canonical persisted Fixed Lot; changed Input cannot silently mutate Grid |
| C-78 | BUY and SELL cross multiple eligible levels in one new tick | At most one candidate; BUY lowest/cheapest, SELL highest/most expensive |
| C-79 | Foreign Symbol/Magic or another Instance Position is present beside exact owned Position | Foreign/other-instance Position never mapped, modified or adopted |
| C-80 | Unit Test invokes normal candidate/mapping path | Static/fake-port checks prove no CTrade, OrderSend, .Buy() or .Sell() call |
| C-81 | Normal fill VWAP is outside Bounds although request-time executable quote was inside | Allow exact Mapping; preserve Anchor/geometry and Bounds; do not auto-close; block subsequent new Requests while executable quote is outside Bounds; continue reconciliation |

> **C-64 reconciliation — 2026-12-03 (CTO finding CR-C2-01).** C-64 above is reconciled with SPEC §10 and is no longer expected to reject-and-reacquire silently. It is exercised as three cases, and an `INVALID` acquisition, an exhausted `UNSTABLE` acquisition and a rejected/stale consume token each enter Recovery Required with no Mapping, no ACTIVE publication and the Request left durably unresolved. The CTO recommendation (2026-12-03) is that the Acquirer's bounded internal retries are the only retry; a next-cycle retry instead would require an explicit SPEC §10 change. Tests: `RunC64InvalidSnapshotFailsClosed`, `RunC64ExhaustedUnstableSnapshot`, `RunC64StaleConsumeTokenFailsClosed` in `test_grid_normal_entry_runtime.mq5`; the row text above is preserved unchanged.

## 4. Suggested test suite allocation

| Test EA / suite | Coverage |
|---|---|
| test_grid_entry_execution_pipeline.mq5 | C-14..C-19, C-67..C-70, C-77..C-78 |
| test_grid_entry_deal_correlation.mq5 | C-43, C-58, C-60..C-61, C-75 |
| New test_grid_normal_entry_runtime.mq5 | C-42, C-58..C-61, C-67..C-78 |
| test_grid_open_position_snapshot.mq5 | C-39..C-40, C-59, C-62..C-64, C-79 |
| test_grid_open_position_reconciliation.mq5 | C-41, C-66, C-70..C-72, C-76 |
| test_grid_entry_mapping_reducer.mq5 | C-38, C-44, C-50, C-58..C-66 |
| Full no-trade Grid Regression | All affected existing Grid test EAs |

Test suite allocation is a proposal; exact file split may be adjusted during implementation planning without changing coverage.

## 5. Regression and static checks

- Re-run tests affected by Reducer, Entry Adapter/Pipeline, WP-06B correlation, Runtime Restoration, Snapshot Acquisition and WP-05C Reconciliation.
- Run the full latest no-trade Grid Regression suite.
- Verify every Unit Test has no CTrade, OrderSend, .Buy() or .Sell() calls.
- Verify OnTradeTransaction remains enqueue-only.
- Verify Journal append/flush precedes Reducer publication.
- Verify no direct in-memory Position Mapping mutation or parallel Mapping store.
- Verify WP-06B bounded queue/History limits are unchanged.
- Verify no Strategy Tester trading, Demo or Live execution under C.2.
- Product Owner performs MetaEditor Compile/Run and reports results. CTO Formal Code Review begins only after relevant Compile/Test PASS is reported.

## 6. Evidence boundary

Fake-port tests can prove deterministic ordering, exact matching, append-before-publication, replay, idempotency, Gate handling and no-trade behavior. They do not prove a real terminal process crash or power-loss recovery. No such claim may be made under C.2.
