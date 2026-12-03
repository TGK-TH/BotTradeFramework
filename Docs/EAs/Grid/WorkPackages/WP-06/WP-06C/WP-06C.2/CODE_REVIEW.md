# WP-06C.2 — CTO Formal Code Review

**Review date:** 2026-12-03  
**Result:** CHANGES_REQUESTED — NOT APPROVED  
**Implementer:** Freebuff  
**Product Owner verification:** User reports that all affected Grid test files passed on 2026-12-03.  
**Compile evidence:** IMPLEMENTATION_REPORT records 0 errors / 0 warnings for all seven affected programs. CTO did not run MetaEditor or MT5.

## Scope

Reviewed the staged implementation against:
- `WP-06C.2/SPEC.md`
- `WP-06C.2/TEST_PLAN.md`
- `WP-06C.2/IMPLEMENTATION_REPORT.md`
- Approved C.2 design decisions, including OQ-C2-01
- Production wiring, Normal Entry Runtime, Entry Adapter, Coordinator additions, and affected tests

Reviewed paths:
- `Experts/TGK/TGK_GridV1.mq5`
- `Experts/TGK/Tests/Grids/test_grid_entry_execution.mq5`
- `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5`
- `Include/BotTrade/Grid/GridEntryExecutionAdapter.mqh`
- `Include/BotTrade/Grid/GridLevelRuntimeCoordinator.mqh`
- `Include/BotTrade/Grid/GridNormalEntryRuntime.mqh`

No source or test code was changed by CTO during this review. No Commit, Push, Stage, Unstage, or destructive Git operation was performed.

## Review findings

### CR-C2-01 — P1: Snapshot failure policy conflicts with the approved SPEC and TEST_PLAN

**Evidence**
- `GridNormalEntryRuntime.mqh:457-462`: failed `m_mapping_acquirer.Acquire()` always returns `REQUEST_UNRESOLVED`, without inspecting `snapshot.status`.
- `GridNormalEntryRuntime.mqh:525-528`: failed `Consume()` also returns `REQUEST_UNRESOLVED`.
- `GridOpenPositionSnapshot.mqh` distinguishes `INVALID` (scan/property read failure) from `UNSTABLE` (bounded two-scan retries exhausted).
- SPEC §10 explicitly lists invalid/unstable stable snapshots and stale generation/base sequence as Recovery Required.
- TEST_PLAN C-64 instead says reject/reacquire and does not state that Recovery is required.
- Current C-64 test only exhausts the unstable-snapshot path and expects a later cycle to map successfully. It does not exercise stale generation/base-sequence rejection before consume/commit.

**Assessment**

The implementation follows the retry interpretation implied by TEST_PLAN C-64, but does not follow SPEC §10. The runtime also collapses distinct acquisition outcomes into one retry state. This is a genuine contract inconsistency, not merely a stylistic concern. The no-mapping/no-new-entry invariant is preserved while the Request remains unresolved, but the approved fail-closed/recovery contract is not consistently implemented.

**CTO recommendation**

The Acquirer already performs bounded internal retries. After those retries:
1. `INVALID` should enter Recovery Error.
2. `UNSTABLE` should enter Recovery Error under the currently approved SPEC §10; if Product Owner wants next-cycle retry instead, SPEC §10 and TEST_PLAN C-64 must be explicitly reconciled before implementation approval.
3. A failed `Consume()` caused by stale generation/base sequence or an invalid/used snapshot token should fail closed into Recovery Required, not silently remain unresolved.

Add separate tests for invalid acquisition, exhausted unstable acquisition, and stale/invalid consume token. Keep the Request unresolved and do not publish Mapping/ACTIVE in every failure case.

**Disposition:** OPEN — implementation/design clarification required. This finding blocks approval.

### CR-C2-02 — P2: No SELL-direction Normal Entry Runtime test

**Evidence**
- IMPLEMENTATION_REPORT §8 acknowledges that the new runtime suite drives BUY only.
- `test_grid_normal_entry_runtime.mq5:1683-1737` implements C-77/C-78 as a BUY-lowest-only fixture.
- The runtime has a mode-dependent executable-side Bounds branch in `ProcessCandidate()` (BUY Ask / SELL Bid).
- TEST_PLAN C-78 explicitly covers both BUY and SELL crossing multiple eligible Levels, with BUY-lowest and SELL-highest selection.

**Assessment**

Existing Engine/Coordinator SELL tests do not exercise the new C.2 Runtime's SELL-side executable quote, canonical Bounds check, and candidate-to-pipeline integration together.

**Required follow-up**

Add a no-trade fake-port SELL-mode runtime case proving:
- SELL uses Bid for the executable-side Bounds check;
- a quote outside Bounds sends no Request;
- when inside Bounds and multiple eligible Levels are crossed, exactly one Request targets the highest/most expensive eligible Level;
- canonical Fixed Lot is used.

**Disposition:** OPEN — test coverage required.

### CR-C2-03 — P2: CR02-01 contract supersession is not reflected in historical documentation

**Evidence**
- The C.2 SPEC §7 explicitly requires idempotent confirmation when the canonical Anchor is already READY.
- The revised `test_grid_entry_execution.mq5` now asserts that approved C.2 behavior. The code and test change are consistent with the current C.2 contract; this is not a production-code defect.
- The closed WP-05A Phase-1.2 `IMPLEMENTATION_REPORT.md`, `CODE_REVIEW.md`, `CR-02_CR-03_REVIEW_FIX_HANDOFF.md`, and `Docs/EAs/Grid/Testing/testing.md` still describe CR02-01 as rejecting canonical READY.

**Required follow-up**

Add a dated historical addendum (do not rewrite the old review decision) stating that CR02-01's expectation was superseded by WP-06C.2 SPEC §7, and link the revised test and C.2 decision. This preserves the historical WP-05A review while preventing future reviewers from treating the old expectation as current.

**Disposition:** OPEN — documentation consistency required before C.2 closure.

### CR-C2-04 — P3: Staged whitespace and implementation-report state are inaccurate

**Evidence**
- `git diff --cached --check` reports trailing whitespace at `test_grid_normal_entry_runtime.mq5:972`.
- All seven Freebuff paths are staged (`A`/`M` in the index); the working tree has no corresponding unstaged paths.
- IMPLEMENTATION_REPORT says no staging was performed and still says the final test round is not user-verified, while the Product Owner has now reported all affected test files PASS.

**Required follow-up**
- Remove the trailing whitespace.
- Update IMPLEMENTATION_REPORT with the Product Owner's final test result and accurate staged/uncommitted repository state. Do not commit.

**Disposition:** OPEN — minor quality/report correction.

## Positive review observations

The following reviewed paths are consistent with the approved C.2 design:
- Exact current Request ID, Order Ticket, request type, target and configuration context are checked before Mapping; an older finalized projection is not adopted for a newer unresolved Request.
- Mapping locates the exact Position Identifier within the owned Symbol/Magic set and validates volume and `POSITION_PRICE_OPEN` against Deal VWAP.
- The durable `POSITION_MAPPING` append precedes Reducer publication through `ApplyCommittedRecord`; no second Mapping store or direct Coordinator Mapping mutation was found.
- Post-Mapping flow captures the deferred candidate, hydrates from canonical Reducer state, runs WP-05C with a fresh snapshot, and restores only after Gate release.
- Normal Level activation is persisted before the candidate enters Resolver/Policy/Adapter.
- OnTick and OnTimer share `RunRuntimeCycle()`; OnTradeTransaction remains enqueue-only.
- OQ-C2-01 normal-fill slippage behavior is implemented without shifting Anchor/geometry, widening Bounds or auto-closing the Position.
- Static scan of the new no-trade runtime test found no `CTrade`, `OrderSend`, `.Buy()`, `.Sell()` or `PositionClose` calls.

## Repository state observed

- Branch: `feature/grid-trading`
- Branch was ahead of `origin/feature/grid-trading` by 1 commit at review time.
- Seven implementation/report paths were staged and uncommitted.
- No unstaged paths were present at the review check.
- `git diff --cached --check` fails only on the trailing-whitespace line noted in CR-C2-04.
- No repository state was changed by CTO during review.

## Final decision

**WP-06C.2 is NOT APPROVED yet.**

The primary blocker is CR-C2-01: the approved SPEC and TEST_PLAN disagree on exhausted unstable/stale snapshot handling, and the implementation currently retries without distinguishing invalid, unstable and stale-consume outcomes. CR-C2-02 also requires direct SELL runtime coverage. CR-C2-03 and CR-C2-04 must be closed before the package is marked Done.

After remediation, Product Owner must rerun the affected compile/test suites. CTO will then perform a focused re-review of the changed hunks and update this decision. Trello Card #27 must remain In Progress until formal approval.
