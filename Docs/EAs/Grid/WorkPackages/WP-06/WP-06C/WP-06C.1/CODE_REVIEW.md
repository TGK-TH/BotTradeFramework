# WP-06C.1 — CTO Formal Code Review

**Review date:** 2026-12-02  
**Result:** APPROVED  
**Previous result:** CHANGES_REQUESTED (2026-12-02); CR-01..CR-03 remediation reviewed in this pass.

## Scope

Reviewed the WP-06C.1 implementation against:
- `WP-06C.1/SPEC.md`
- `WP-06C.1/TEST_PLAN.md`
- Shared WP-06C contract and approved decisions D-06-03, D-06-08, D-06-09 and D-06-10
- The staged working-tree changes for the implementation and tests

No source code was changed by CTO during this review. No Commit/Push or Unstage operation was performed.

## Previous findings — closure

| Finding | Result | Review evidence |
|---|---|---|
| CR-01 [P1] Recovery Error did not close the Initial Entry path | **CLOSED** | Production EA `OnTick` now checks both `g_runtime_ready` and `g_deal_recovery_error` before calling `ProcessCycle`. `OnTimer` propagates Deal worker Recovery Error into the Initial Entry runtime. The runtime's sticky recovery flag is checked before durable-state synchronization/classification. Regression test `RunCR01DealRecoveryBlocksInitialEntry` proves repeated cycles remain Recovery Error and create no request, reducer Intent or durable Intent. |
| CR-02 [P2] Type 9 could leave partial in-memory publication on allocation failure | **CLOSED** | Type 9 validates the empty pre-configuration projection, builds complete temporary Level/Position arrays, allocates both published arrays before mutating projection fields, and rolls the Level array back if Position allocation fails. The failure path is structurally fail-closed. The harness has no deterministic `ArrayResize` allocation-failure injection seam; this limitation is recorded in the implementation report. |
| CR-03 [P2] Runtime and Reducer used different Level-count rounding | **CLOSED** | Reducer `ComputeLevelCounts` now delegates to `TGKGridComputeLevelCounts`; Runtime and Level Engine use the same canonical count/geometry rule. `RunCR03NearBoundaryLevelCounts` exercises a 4.9999999995-step boundary and verifies the Type 9 Bootstrap is accepted with the expected 11 Levels. |

## Review checks

- CR-01 production wiring was traced: the only production call to Initial Entry `ProcessCycle` is from the guarded `OnTick`; Deal worker failure sets the sticky EA flag and calls `EnterRecoveryError` while an Initial Entry cycle is active.
- CR-02 Type 9 preconditions require pre-configuration epoch, no existing Levels or Position mappings, and exactly one Initial Intent. All evidence validation precedes publication.
- CR-03 count calculation is shared; the geometry builder uses the same relative epsilon and expected count.
- Unit test source contains no `CTrade`, `OrderSend`, `.Buy()` or `.Sell()` calls.
- `git diff --check` and `git diff --cached --check` passed.
- Product Owner reported post-remediation full no-trade Grid Regression PASS, including the 24-case `test_grid_initial_entry` suite and all other Grid test EAs.
- Implementer reported all 28 affected programs (Production EA + 27 Grid test EAs) compile with 0 errors and 0 warnings.

## Accepted limitations / boundaries

1. Allocation failure of the second published array is not runtime-injected because the current MQL5 test harness has no safe deterministic `ArrayResize` failure seam. Approval relies on the reviewed allocate-before-publish and rollback structure.
2. Production EA `OnTick`/`OnTimer` wiring is compile-checked and statically traced; the EA was not attached to a live chart because that can send a real Initial Entry Trade Request. No Demo/Live or Strategy Tester trading was performed.
3. Tests simulate durable restore/replay; they do not prove an actual terminal process crash or power-loss recovery. That proof remains outside WP-06C.1 scope.
4. The Initial Bootstrap may proceed when the Lifecycle mirror is absent only for the Initial Bootstrap origin; a present but conflicting mirror still fails closed. This narrow exception is accepted for the canonical Initial Bootstrap path.
5. WP-05C fresh Position reconciliation after Bootstrap remains pending by design and must complete before the Entry Gate can reopen for subsequent Grid entries.
6. WP-06C.2 normal Grid candidate entry, WP-06D management/reset and WP-06E Strategy Tester E2E remain separate work packages and are not authorized by this approval.

## Final decision

**WP-06C.1 is APPROVED and may be closed.** This approval is limited to the implemented Initial Entry & Atomic Bootstrap scope and the evidence listed above. It does not authorize WP-06C.2 or any live/demo trading validation.

The implementation changes remain staged and uncommitted. CTO did not Commit, Push, Stage or Unstage any implementation files.
