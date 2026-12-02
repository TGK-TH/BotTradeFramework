# TGK BotTradeFramework — Project Status

Last updated: 2026-12-02

## Current focus

**Grid V1 — WP-06A/B/C.1 DONE; WP-06C.2 implementation authorized (Freebuff selected), fresh pre-change no-trade Grid Regression baseline PASS (Product Owner-reported 2026-12-02); Freebuff may begin implementation.** WP-05A/B/C และ WP-06A/B ปิดแล้ว. WP-06C.1 Initial Entry & Atomic Bootstrap ปิดแล้ว 2026-12-02 หลัง CR-01..CR-03 remediation, Product Owner-reported full no-trade Grid Regression PASS และ CTO Formal Code Review APPROVED; 28 affected MQL5 programs compile 0 errors / 0 warnings. WP-06C.2 Design/Planning Review เสร็จแล้ว; PO อนุมัติ OQ-C2-01 และอนุมัติ Implementation เมื่อ 2026-12-02 โดยเลือก Freebuff; รอ Fresh no-trade Grid Regression Baseline ก่อนเริ่มแก้ Source/Test. WP-06D/E ยังไม่อนุญาต. ดู `Docs/EAs/Grid/WorkPackages/WP-06/`. ห้าม Commit/Push; รักษา staged/unstaged state. ลำดับ WP-06A → B → C → D → E คงเดิม. D-06-02 Probe CLOSED จาก R-03 (BUY หนึ่ง Request/หนึ่ง Deal และ same-run recovery เท่านั้น); SELL, partial fills, True Terminal Restart และ crash durability ยังไม่พิสูจน์. D-06-06 เป็น research แยก ไม่ใช่ WP-06 prerequisite. WP-06D retry defaults (TP/reset สูงสุด 3 attempts, หนึ่งครั้งต่อ serialized cycle) ยังรอ PO ยอมรับ/แก้ไขก่อน WP-06D. Strategy Tester trade runs ต้องได้รับอนุมัติแยก; ไม่มี Demo/Live authorization. Multi-Position Architecture #16 ยังคง deferred จนหลัง Tester validation และก่อน Demo; WP-05D full Production Event Integration ยังคง deferred.

- Repository checkpoint at start of WP-06C.2 review (2026-12-02): branch `feature/grid-trading`, HEAD `1cbc308c91d673a31a7f39a2aff022281a9b5ad7`; live `git status --porcelain=v2 --branch` reported no staged/unstaged/untracked paths, unlike the preceding handoff which described 13 staged paths plus unstaged/untracked docs. No Git mutation was performed. This review's documentation changes are new unstaged changes; no pre-existing user changes were found by the live check. No Commit/Push/Stage/Unstage/Reset/Checkout/Restore/Clean/Stash.
- WP-05A.1 — Anchor State Model: Done; user Compile/Test PASS and CTO Review APPROVED 2026-11-21.
- WP-05A.2 — Anchor State Transitions: [Trello](https://trello.com/c/1fjrNdNX/13-wp-05a2-anchor-state-transitions); Done / formally closed 2026-11-24; CR-01/CR-02/CR-03 resolved; Freebuff Compile 0 errors/0 warnings for both Adapter consumers; user-reported full no-trade Grid Regression PASS; CTO Review APPROVED.
- WP-05A.3 — Anchor State Persistence Integration & Hardening: [Trello](https://trello.com/c/gaSElnBj/14-wp-05a3-anchor-state-persistence-integration-hardening); DONE 2026-11-25; Product Owner-reported Compile/Runtime PASS after CTO follow-up; CTO Code Review APPROVED; Trello Card moved to Done.
- WP-05B — Runtime State Restoration: [Trello](https://trello.com/c/86s3rVfy/9-wp-05b-runtime-state-restoration); **DONE 2026-11-26**. Freebuff implementation and both CTO remediation rounds complete; user-reported Compile/Runtime PASS on latest source; CTO Formal Code Review APPROVED. See `Docs/EAs/Grid/WorkPackages/WP-05B/CODE_REVIEW.md` and `IMPLEMENTATION_REPORT.md`.
- WP-05C — Open Positions Reconciliation: [Trello](https://trello.com/c/c6iAiBw6/10-wp-05c-open-positions-reconciliation); **DONE / formally closed 2026-11-27** after user-reported Compile PASS and all test files PASS, plus CTO Final Review APPROVED for CR-08/CR-09. See `Docs/EAs/Grid/WorkPackages/WP-05C/IMPLEMENTATION_REPORT.md`. CR-07 is deferred until after Strategy Tester validation and the Multi-Position Architecture decision; it is not a current Strategy Tester gate unless concrete evidence shows a safety defect within the supported Tester contract.
- Approved WP-05A.2 architecture: Position Identifier is canonical; Position Ticket is refreshable metadata; Partial Close retains ACTIVE; Full Close is reason-free and confirmed by authoritative Open Positions reconciliation; no Closing Deal History or TP/SL/manual classification; state-based idempotency; existing Entry Deal Association remains unchanged.
- **Current implementation authorization / next gate:** WP-06A/B/C.1 are DONE. WP-06C.1 CTO Formal Code Review APPROVED 2026-12-02 after CR-01..CR-03 remediation; Product Owner-reported full no-trade Grid Regression PASS and 28 affected programs compile 0 errors/0 warnings. See `Docs/EAs/Grid/WorkPackages/WP-06/WP-06C/WP-06C.1/CODE_REVIEW.md` and `IMPLEMENTATION_REPORT.md`. Next design/implementation gate is WP-06C.2 normal Grid candidate entry; it is not authorized yet and requires explicit Product Owner approval. WP-06D/E remain unauthorized. WP-06D retry defaults (max 3 attempts, one per serialized cycle) require explicit PO acceptance/revision. D-06-02 Probe is CLOSED (#24 Done); D-06-06 True Restart remains separate deferred research (#25 Product Backlog), `TRUE_RESTART_RECOVERY=NOT_TESTED`, and is not a WP-06 blocker. Multi-Position Architecture #16 remains Product Backlog until after Tester validation and before Demo. See `Docs/EAs/Grid/WorkPackages/WP-06/README.md`, `ARCHITECTURE.md`, `WP-06_DECISIONS.md` and [Trello parent #17](https://trello.com/c/VlBVaRt2/17-grid-v1-strategy-tester-readiness).
- Workflow: CTO may plan multiple related Cards in parallel. The user selects the Implementer (current preference: Codex until monthly quota is exhausted, then Freebuff); implementation, User Verification, and CTO formal Code Review remain sequential, one Card at a time. ChatGPT prepares neutral handoffs and does not select/switch agents. See `AGENTS.md`, `Docs/Development/workflow.md`, and Serena memory `workflow/parallel-planning-sequential-execution`.
- Safety: no Demo/Live Trade Request is authorized; no commit/push is authorized. Preserve all existing user changes.

---

## Current phase evidence

- Phase 1 Design/Contract/Test Plan: ผู้ใช้ออนุมัติแล้ว
- Phase 2 Test-First Specification: Finalized; 44 cases; Static checks ผ่าน
- WP-01 Policy Implementation: Source และ Static Review ผ่าน; ผู้ใช้รายงานว่าชุด test files ผ่านทั้งหมดในการรันล่าสุด
- WP-01 scope ไม่รวม Demo Integration Test ซึ่งส่ง Trade Request จริง
- WP-02 dependency review พบช่องว่าง public read-only query; เพิ่ม Reducer context/mapping query และ Coordinator Mode/Config Epoch matching; เพิ่ม Resolver/Caller ที่ Fail Closed และไม่เรียก Policy เมื่อ context ไม่สอดคล้อง
- WP-02 Static Review: 17 Resolver IDs; direct tests ครอบคลุม Reducer `MatchesContext()`/`TryGetPositionMapping()` และ Coordinator context/epoch APIs; static checks ผ่าน
- WP-02 user-reported test result: หลังเปลี่ยน out-of-range assertion เป็น index 200 ผู้ใช้ยืนยัน Compile/Run ผ่านแล้ว
- WP-03: Adapter/Test EA เพิ่มแล้ว; Static PASS; ผู้ใช้รายงาน Compile/Run ของ Test ทั้งหมดผ่านเมื่อ 2026-11-19
- Trello: WP-01 Policy, WP-02 Resolver/Caller, WP-03 Entry CTrade Adapter และ WP-04 Entry Pipeline Integration อยู่ Done; ผู้ใช้ยืนยัน Compile/Run tests ทั้งหมดผ่านเมื่อ 2026-11-20

## Current implementation snapshot

มี Foundations สำหรับ Identity/Persistence, Lifecycle/State Machine, Position Reconciliation/Runtime Orchestration, Close Execution Adapter, Two-sided Level Engine, Runtime Coordinator, Persistent Entry Mapping/Reducer/Snapshot Rotation, Entry Policy, Resolver/Caller และ Entry CTrade Adapter แล้ว; WP-04 Entry Pipeline Integration, WP-06A Production EA bootstrap/recovery shell, WP-06B Trade Event/Deal Correlation และ WP-06C.1 Initial Entry & Atomic Bootstrap เสร็จตามผล Compile/Test ที่ผู้ใช้รายงานและ CTO Review APPROVED. WP-06C.2 normal Grid candidate entry, WP-06D TP/Reset Management และ WP-06E Strategy Tester E2E ยังไม่เสร็จตาม [Roadmap](Docs/EAs/Grid/ROADMAP.md)

## Evidence rules

ผล Compile/Runtime ใน Repository เป็นผลที่ผู้ใช้รายงาน; Static Checks และ Source Review ไม่ใช่หลักฐาน MetaEditor/MT5 Compile/Runtime PASS. ห้ามยกระดับสถานะเป็น Complete โดยไม่มีผลทดสอบที่เกี่ยวข้องและการยืนยันจากผู้ใช้

---

Historical milestone (2026-11-09): **Grid Level Runtime Coordinator — Round 1: Completed (User Verified 12/12 PASS, 2026-11-09).** The user reported the new Coordinator Test EA and all 11 existing Grid Regression Tests compiled and ran successfully in MetaEditor/MT5. Assistant did not independently run MetaEditor/MT5.

Previous completed phase: **Grid Level Engine — Round 1** (user-reported 11/11 tests passed, 2026-11-04).

### Current implementation files
- `Include/BotTrade/Grid/GridLevelRuntimeCoordinator.mqh`: pure coordination of Engine Candidate handoff, one unresolved Entry Request, best Deferred Candidate, explicit Position mapping, and close events; no CTrade or live account scan.
- `Experts/TGK/Tests/Grids/test_grid_level_runtime_coordinator.mq5`: no-trading tests for request lifecycle, BUY/SELL deferred selection, Anchor registration/re-entry, mapping validation, and partial/full close.
- User-reported baseline: all 11 existing Grid Regression Tests passed on 2026-11-07 before implementation.
- **Validation: PASS (user-reported 2026-11-09):** `test_grid_level_runtime_coordinator.mq5` plus all 11 existing Grid Regression Tests compiled and ran successfully in MetaEditor/MT5 — 12/12 PASS. Assistant did not independently run MetaEditor/MT5.

### Design decisions confirmed
- Two-sided Grid Levels from actual Fill Price (Anchor) + Grid Step; Anchor is a separate Re-entry target. Capacity `level_count` includes Anchor as one of the maximum 1,000 Levels, while non-anchor Level State uses zero-based indexes `0..level_count-2`.
- Bounds are hard filters; no shifting levels to bounds. Anchor=4000, Step=5, Bounds=3992..4012 -> 3995, 4005, 4010.
- Initial state uses Current Price: BUY Ask (above/equal WAIT_ACTIVATION, below READY); SELL Bid (below/equal WAIT_ACTIVATION, above READY).
- BUY activates upward through WAIT_ACTIVATION, enters downward through READY/WAIT_RETURN and selects the lowest crossed eligible price.
- SELL is inverse and selects the highest crossed eligible price.
- One candidate maximum per Price Check; Anchor can be a candidate.
- Unselected crossed READY/WAIT_RETURN levels left on the wrong side of Current Price become WAIT_ACTIVATION; ACTIVE is unchanged.
- TP close uses WAIT_RETURN only when Level remains on the retrace side of Current Price; if price has moved past the Level, use WAIT_ACTIVATION. Non-TP close uses WAIT_ACTIVATION/READY from Current Price.
- Accepted request is not proof of open Position. Runtime/Execution must reconcile before ACTIVE; unresolved requests must not be duplicated. A better candidate can replace a definitively failed earlier candidate.
- One logical open Position per Level; partial close leaves ACTIVE until no Position remains. Runtime maps positions to Level IDs.

### Round 1 files changed
- `Include/BotTrade/Grid/GridLevelEngine.mqh`: rewritten for Two-sided levels, Anchor state, activation/entry crossing, best-price candidate selection, close/entry outcome callbacks; caller passes total `level_count`, which Engine validates against Bounds.
- `Include/BotTrade/Grid/GridTypes.mqh`: appended `WAIT_ACTIVATION` enum value, preserving numeric values of existing states.
- `Include/BotTrade/Grid/GridPersistence.mqh`: enum validation now accepts `WAIT_ACTIVATION`.
- `Experts/TGK/Tests/Grids/test_grid_level_engine.mq5`: rewritten to cover new Engine behavior.
- `Experts/TGK/Tests/Grids/test_grid_persistence.mq5`: added WAIT_ACTIVATION save/restore coverage.
- `Experts/TGK/Tests/Grids/test_grid_types.mq5`: added assertion that WAIT_ACTIVATION retains appended enum value 3.
- Existing production Grid EA and Trade API integration remain out of scope.

### Validation
- Baseline: user reported all 10 existing Grid Regression Tests passed on 2026-11-03 before this Round 1 implementation.
- **Final validation: user reported on 2026-11-04 that compilation and all 11 Grid Regression Tests passed in MetaEditor/MT5.** This is user-reported validation; the assistant did not independently run MetaEditor/MT5.
- Round 1 is complete. The result validates the Pure Grid Level Engine and its covered persistence/type contracts; it does not validate production EA event-handler integration, live multi-level order execution, or the full Grid V1 system.

Previous completed implementation phase: Grid Order Execution — Demo Integration Test (user-reported FINAL PASS, 2026-11-02). Earlier phase: **Grid Order Execution Adapter — Round 1: Completed (user-reported 10/10 MetaEditor/MT5 tests passed, 2026-10-31).** See `Docs/EAs/Grid/Phases/phase-grid-order-execution.md`.

### Phase 1 files and result
- `Include/BotTrade/Testing/TestAssert.mqh`
  - Assertions: true/false, int/long equality, double equality with tolerance, string equality.
- `Include/BotTrade/Testing/TestRunner.mqh`
  - Suite/test tracking, assertion logs, failure counts, and final PASS/FAIL summary.
- `Experts/TGK/Tests/Framework/test_framework.mq5`
  - Framework smoke tests; no trading calls.
- User-reported MetaEditor compile and runtime result: passed.

### Phase 2 implementation
- Added `Experts/TGK/Tests/Framework/test_framework_selftest.mq5`.
- It tests failure detection using nested runners:
  1. A deliberately failed assertion must result in 1 failed assertion, 1 failed test, and `AllPassed() == false`.
  2. A test with no assertions must count as 1 failed test, 0 failed assertions, and `AllPassed() == false`.
  3. The outer self-test suite asserts these outcomes and should finish with `FINAL RESULT: PASS` if detection/accounting works.
- The nested probes intentionally print `FINAL RESULT: FAIL`. These are expected diagnostic outputs; the final outer suite result is the acceptance result.
- No trading calls or market-data dependency.
- Status: user later confirmed MetaEditor compilation/runtime passed; see Phase 2 verification below.

## Phase 2 verification
- User reported on 2026-10-21 that `Experts/TGK/Tests/Framework/test_framework_selftest.mq5` compiled and ran in MetaEditor/MT5 with the expected results.
- The deliberate assertion failure was detected and counted; the test without assertions was also marked failed; the outer self-test suite passed.
- Phase 2 is complete based on the user's compile/runtime confirmation.

## Phase 3 progress
Created three test EAs under `Experts/TGK/Tests/Grids/`:
- `test_grid_types.mq5`: checks persisted enum numeric values and `STGKGridInstanceData` field assignment/readback. This is a type-contract/compile test, not behavior-heavy unit coverage because `GridTypes.mqh` contains declarations only.
- `test_grid_persistence.mq5`: integration tests using terminal Global Variables for missing snapshots, save/restore round-trip, identity/symbol mismatch, level-state save/restore, invalid persisted mode, and deletion. It uses a dedicated test instance namespace and does not place trades.
- `test_grid_identity.mq5`: chart integration tests for successful identity initialization and stable Instance ID/Magic Number when initialized repeatedly on the same chart. It does not place trades; it intentionally exercises the persistent chart marker and registry.

### Phase 3 validation status
- User reported on 2026-10-22 that all three Phase 3 test EAs compiled and ran successfully in MetaEditor/MT5:
  - `test_grid_types.mq5`: passed.
  - `test_grid_persistence.mq5`: passed.
  - `test_grid_identity.mq5`: passed.
- Phase 3 is complete based on this user-reported compile/runtime validation.
- Multi-chart isolation and persistence across chart close/reopen remain manual/integration checks beyond the current same-chart identity test; these are not covered by the reported Phase 3 pass.

## Grid Integration Testing — completed

User-reported results on 2026-10-23:
- `Experts/TGK/Tests/Grids/test_grid_identity_multichart.mq5`: compiled and passed.
- `Experts/TGK/Tests/Grids/test_grid_restart_persistence.mq5`: passed after changing the ChartID comparison from an assertion to diagnostic output.
- Unit Test Phases 1–3 had previously been confirmed by the user as passing.

Scope note: restoring a saved chart/Profile and manually opening a fresh chart are different lifecycle scenarios. A fresh chart may receive a new Instance ID/Magic Number; recovery of an existing Grid with open positions from a newly opened chart needs separate design and testing.

## Grid State Machine — implementation round 1 (2026-10-26)

Added:
- `Include/BotTrade/Grid/GridStateMachine.mqh`: validates initial data, records actual initial fill as Anchor, requests Mode/Step/Magic reset, waits for confirmed zero remaining positions before rebuilding, clears Anchor for Mode changes, retains Anchor for Step changes, and blocks state-changing operations in Recovery Error.
- `Experts/TGK/Tests/Grids/test_grid_state_machine.mq5`: no-trading tests for initial state, fill/Anchor, Mode reset, Step reset, invalid inputs, and Recovery Error.
- `Docs/EAs/Grid/Phases/phase-grid-state-machine.md`: lifecycle decision, scope, limitations, and next steps.

Status: user reported on 2026-10-27 that `test_grid_state_machine.mq5` compiled and ran successfully in MetaEditor/MT5. The user also reran all five Grid Regression Tests after the State Machine source changes and reported that all passed. Assistant did not independently run MetaEditor/MT5. Round 1 is complete based on user-reported validation. Order execution, bounds, grid level generation, TP handling, and EA integration remain out of scope for this round.

## Grid Lifecycle Integration — implementation round 1 (2026-10-27)

Added/changed:
- `Include/BotTrade/Grid/GridLifecycle.mqh`: coordinates State Machine transitions with snapshot restore/save for an already-identified Grid Instance; does not execute trades.
- `Include/BotTrade/Grid/GridPersistence.mqh`: added `HasSnapshot()` to distinguish a missing snapshot from a present snapshot that fails Restore.
- `Experts/TGK/Tests/Grids/test_grid_lifecycle.mq5`: no-trading integration tests for fresh initialization, fill/Anchor restore, pending Mode reset across restart, missing snapshot with remaining positions, and Magic mismatch.
- `Docs/EAs/Grid/Phases/phase-grid-lifecycle-integration.md`: scope and test plan.

Safety behavior: missing/invalid snapshot with remaining positions, Magic mismatch, Fixed Lot mismatch, or unsupported input changes during a pending reset leads to `RECOVERY_ERROR`. The caller must supply a fresh remaining-position count filtered by this Instance's Symbol and Magic Number. The coordinator does not initialize `CTGKGridIdentity`; the EA must initialize Identity and pass its Instance ID/Magic Number.

Status: user reported on 2026-10-28 that `test_grid_lifecycle.mq5`, `test_grid_state_machine.mq5`, `test_grid_types.mq5`, `test_grid_persistence.mq5`, `test_grid_identity.mq5`, `test_grid_identity_multichart.mq5`, and `test_grid_restart_persistence.mq5` all compiled and ran successfully in MetaEditor/MT5. Assistant did not independently run MetaEditor/MT5. Round 1 is complete based on user-reported validation. No Order Execution or actual close/open requests are included.

## Grid Runtime & Position Reconciliation — round 1 (2026-10-29)

Added:
- `Include/BotTrade/Grid/GridPositionReconciler.mqh`: exact Symbol + Magic ownership filtering, read-only live position counting, fixture snapshot counting, and close-attempt/reconciliation policy.
- `Experts/TGK/Tests/Grids/test_grid_position_reconciler.mq5`: no-trading tests for ownership isolation, close accepted vs actual closure, market closed, failed close, restart behavior, and invalid count recovery.
- `Docs/EAs/Grid/Phases/phase-grid-runtime-position-reconciliation.md`: scope, test-first coverage, limits, and validation steps.

Safety rules:
- A close request being accepted does not prove the position has closed.
- A fresh live position scan must be filtered by both Symbol and Magic Number.
- A failed live scan returns an invalid count; it must not be treated as zero positions.
- A newly constructed reconciler does not assume an old close request is still pending after restart.
- This is only a read-only/policy boundary. It does not send close requests or connect a complete EA runtime.

Status: user reported Compile/Runtime PASS in MetaEditor/MT5 on 2026-10-29 for the new reconciler test and all seven existing Grid tests. This is user-reported validation; the assistant did not independently run MetaEditor/MT5.

## Grid Runtime Orchestration — implementation round 1 (2026-10-30)

Added:
- `Include/BotTrade/Grid/GridRuntimeOrchestrator.mqh`: accepts an already-initialized Instance ID/Symbol/Magic Number; initializes/restores Lifecycle from a fresh Symbol + Magic position count; coordinates reset state with Position Reconciler; reports `CLOSE_REQUIRED`, `WAIT_CLOSE_CONFIRMATION`, `WAIT_INITIAL_ENTRY`, `ACTIVE`, or `ERROR`.
- `Experts/TGK/Tests/Grids/test_grid_runtime_orchestrator.mq5`: no-trading Snapshot tests for initialization, fill, reset/retry/rebuild, restart during reset, market closed, and orphan positions.
- `Docs/EAs/Grid/Phases/phase-grid-runtime-orchestration.md`: implementation scope and validation procedure.

Safety boundaries:
- The caller must initialize `CTGKGridIdentity` first; Orchestrator does not allocate identity.
- The Orchestrator never opens or closes positions. `CLOSE_REQUIRED` is a signal for a future Execution adapter.
- Each update re-counts positions; accepted close requests are not treated as proof of closure.
- Position ownership is exact Symbol + Magic Number. This phase does not manage pending orders.

Checks performed: source review and `git diff --check` completed successfully; no MetaEditor/MT5 compiler or runtime was run through this workflow. User must compile/run the new test and all eight existing Grid tests before this phase can be marked validated. Do not begin Order Execution until separately scoped and authorized.

## Grid Regression Baseline — user-reported pass (2026-10-26)

The user explicitly confirmed all five current Grid Regression Tests passed before Grid State Machine work began:
- `Experts/TGK/Tests/Grids/test_grid_types.mq5`
- `Experts/TGK/Tests/Grids/test_grid_persistence.mq5`
- `Experts/TGK/Tests/Grids/test_grid_identity.mq5`
- `Experts/TGK/Tests/Grids/test_grid_identity_multichart.mq5`
- `Experts/TGK/Tests/Grids/test_grid_restart_persistence.mq5`

These are user-reported MetaEditor/MT5 results, not tests executed by the assistant. Treat this as the baseline for the current phase; rerun relevant regression tests after source changes.

## Documentation Structure — completed

The documentation hierarchy now reflects that BotTradeFramework will contain multiple EAs, not Grid alone:
- `Docs/README.md`: project-wide documentation index and documentation rules.
- `Docs/Framework/README.md`: scope and rules for genuinely shared components.
- `Docs/Framework/Testing/mql5-test-framework.md`: shared `TestAssert` and `TestRunner` documentation.
- `Docs/EAs/README.md`: index of EAs with documentation and guidance for adding a new EA.
- `Docs/EAs/Grid/README.md`: Grid-specific index and boundary between agreed requirements and implemented behavior.
- `Docs/EAs/Grid/architecture.md`: current Grid architecture and scope boundaries.
- `Docs/EAs/Grid/modules/identity.md`: Grid Identity marker, Instance ID, and Magic Number allocation.
- `Docs/EAs/Grid/modules/persistence.md`: Grid Snapshot keys, save/restore validation, and limitations.
- `Docs/EAs/Grid/Testing/testing.md`: test inventory, procedures, user-reported outcomes, and regression policy.
- `Docs/Decisions/README.md`: central ADR index, separated by scope.
- `Docs/EAs/Grid/Decisions/`: Grid-specific ADRs; neither ADR is a Framework-wide rule.
- `Docs/EAs/Grid/Phases/phase-grid-integration-testing.md`: scope and outcomes of Grid Integration Testing.
- `Docs/Development/workflow.md`: phase workflow and documentation responsibilities.
- `Docs/Development/phase-documentation-structure.md`: record of this documentation restructuring phase.
- Updated root `README.md` and `AGENTS.md` to describe the multi-EA documentation model and maintenance rules.

Validation performed for this documentation-only phase: checked the moved/created files and Markdown references, then ran `git diff --check` and a local-link validation script. No MQL5 compile or runtime test was performed because no MQL5 source behavior changed.

## Grid context and constraints
- Grid V1 is intended to manage one Grid per EA/chart instance.
- Use chart symbol (`_Symbol`), not a user-provided Symbol input.
- Grid instance identity should distinguish multiple instances on different chart windows, including the same symbol/timeframe.
- Automatically generated/persisted Magic Number and Grid Instance identity are preferred over a user-entered Magic Number.
- Manage only positions/orders belonging to the relevant chart symbol and this Grid instance's Magic Number. Never touch manual trades or other EAs.
- Anchor is the actual fill price of the first order.
- Grid levels are derived from Anchor and GridStep; bounds filter eligibility but do not shift levels.
- Initial order waits until price is inside bounds. If price is outside bounds, no new entries; existing positions and their TP management continue.
- After a level's position closes at TP, wait for price to return to that level before reopening it.
- Step changes close existing Grid positions, wait for confirmed closure, then recalculate levels from the previous Anchor using the new step.
- Mode changes close old positions and wait for confirmed closure before starting the new mode with a new Anchor from the first new fill.
- A successful close request is not proof that all positions have closed; reconcile actual account state and retry when needed.
- Restart recovery must preserve Anchor, level state, pending reset, and prior Magic Number; do not infer all state only from remaining positions.
- A known design constraint: `TargetPositionReconciler.mqh` stores one desired direction and cannot be reused unchanged for a multi-level Grid.

## Existing Grid files and prior checks
- `Include/BotTrade/Grid/GridTypes.mqh`
- `Include/BotTrade/Grid/GridPersistence.mqh`
- `Include/BotTrade/Grid/GridIdentity.mqh`
- User previously reported the first two Grid files compiled successfully.
- User reported `Experts/TGK/test_grid_identity.mq5` compiled and ran successfully as a smoke test, not a full Grid unit test suite.

## Important workflow
- Work phase by phase; do not start later phases without explicit user authorization.
- User performs MetaEditor compilation/runtime testing and reports results.
- Update this file after every completed phase, recording actual user-reported outcomes.
- Before any new Grid feature/refactor, run the relevant Grid Regression Tests first. If those tests are not yet available, agree on and add coverage before changing feature logic.

## Recent repository state
- Active branch at last check: `feature/grid-trading`.


## WP-06B CTO Review Update — historical checkpoint before CR-05 remediation (2026-12-01)

- Product Owner reports all current Grid test files PASS, including the latest B-04 and full no-trade Grid Regression.
- CTO repeat review accepts CR-01..CR-03 remediation and accepts CR-04 for its tested no-unresolved-Request fail-closed branch and same-order accepted-Request fallback case.
- CTO identified **CR-05 MAJOR**: when queue overflow occurs while a newer Request is unresolved, the worker only scans that Request's exact Order. The dropped callback may belong to an older finalized/mapped Order; its Deal Ticket and Order hint are not retained, so the current Order scan cannot prove the dropped event was accounted for before overflow state is cleared. The accepted-Request B-04 test currently covers same-order events only. An unresolved Request without accepted execution result also has a branch that may clear overflow without exact-order recovery.
- **CTO disposition: CHANGES_REQUESTED.** WP-06B remains in MT5 Testing and is not approved for closure. See Docs/EAs/Grid/WorkPackages/WP-06/WP-06B/CODE_REVIEW.md for required correction and acceptance tests.
- No source code was changed during this review. Documentation and Trello tracking only; no commit/push. WP-06C–E remain unauthorized.



## Historical — WP-06B CR-05 Implementation Update — 2026-12-01

- CTO implemented CR-05 in source/test after explicit Product Owner authorization.
- Callback intake now has primary queue capacity 128 and secondary overflow evidence buffer capacity 128. Both store exact Deal Ticket and callback Order hint; callback performs no History access or dynamic resize.
- Serialized worker resolves actual DEAL_ORDER for all retained callbacks and validates late events for other finalized/mapped Orders even while a different Request is unresolved or a new Intent has no accepted Execution Result. Callback Order hint is not authoritative.
- Both buffers and overflow/recovery flags clear only after every retained callback is accounted for. If callback 257 arrives after both fixed buffers are full, overflow is marked unrecoverable and the next worker cycle enters Recovery Error before clearing.
- Extended B-04; added B-31 mixed-order late Deal + misleading hint, B-32 unresolved Intent without accepted Execution Result, B-33 bounded-buffer saturation, B-34 same-order 129-Deal pagination.
- MetaEditor compile: test_grid_entry_deal_correlation.mq5 and TGK_GridV1.mq5 each report 0 errors / 0 warnings. Logs: compile_wp06b_cr05_test.log and compile_wp06b_cr05_ea.log.
- Prior PO test PASS predates CR-05 changes. Latest focused correlation test and full no-trade Grid Regression remain pending Product Owner; formal CTO repeat review pending. WP-06B remains open in MT5 Testing; WP-06C–E unauthorized.
- No commit/push; existing staged changes preserved and CR-05 edits remain unstaged.

## Historical — WP-06B CR-06 Snapshot Evidence Validation — 2026-12-01

- Product Owner reported all Grid test files PASS after CR-05 remediation, including the full no-trade Grid Regression. This evidence predates CR-06.
- CTO repeat review accepted CR-05 but identified CR-06 MAJOR: STATE v4 mapped Snapshot restoration could skip finalized Deal evidence validation when the retained Deal count was zero. This contradicted CR-01's requirement to retain the full Deal set after Mapping.
- Corrected `RestoreSnapshotInternal()` so the legacy exception applies only to mapped STATE v1-v3 snapshots. STATE v4 mapped positive-fill snapshots must retain and re-derive their complete finalized Deal set; missing evidence is rejected.
- Extended B-28 with a tampered mapped STATE v4 Snapshot case that removes the encoded Deal record and changes header Deal count 1→0; restoration must fail.
- MetaEditor compile after CR-06: all 11 affected MQL5 programs report 0 errors / 0 warnings. Logs: `$HOME/wp06b_cr06_compile/`.
- Product Owner reports all current Grid test files PASS on the final CR-06 source, including `test_grid_entry_deal_correlation.mq5` and the full no-trade Grid Regression. CTO Formal Code Review APPROVED (2026-12-01); CR-01..CR-06 accepted. Final compile: 11 affected programs, 0 errors / 0 warnings. WP-06B Done; at this historical checkpoint WP-06C Design/Planning had not yet been authorized.
- No commit/push. Original staged implementation changes preserved; CR-06 source/test/docs edits remain unstaged.

## Current Status — WP-06B DONE (2026-12-01)

- Product Owner reports all current Grid test files PASS on the final CR-06 source, including `test_grid_entry_deal_correlation.mq5` and full no-trade Grid Regression.
- CTO Formal Code Review APPROVED; CR-01..CR-06 accepted. B-28 rejects mapped STATE v4 Snapshot with missing finalized Deal evidence; legacy mapped STATE v1-v3 compatibility remains.
- Final MetaEditor compile: all 11 affected MQL5 programs report 0 errors / 0 warnings. Logs: `$HOME/wp06b_final_compile/`.
- Trello Card #20 moved to Done and marked complete. WP-06B closed within approved scope.
- Historical checkpoint: at this point no WP-06C implementation had been authorized; this was superseded later on 2026-12-01 by approval of WP-06C.1 only. Current state is recorded at the top of this file. No commit/push.


## Historical Design / Planning Checkpoint — WP-06C (2026-12-01)

- At this checkpoint, Product Owner had authorized WP-06C Design/Planning only; implementation authorization was granted later on 2026-12-01 specifically for WP-06C.1. Current authorization is recorded at the top of this file.
- PO approved D-06-08: Initial Entry Intent durably captures immutable request-time Symbol, Instance ID, Magic, Mode, Bounds, Grid Step and Fixed Lot. Unresolved Intent retains that snapshot across EA reinitialization/restart. Durable no-fill discards the attempt snapshot; next retry captures current validated Inputs. Fill bootstraps only from captured values; differing Inputs become pending changes after Bootstrap.
- CTO split planning into WP-06C.1 Initial Entry & Atomic Bootstrap (Trello #26) and WP-06C.2 Normal Entry Runtime & Position Mapping (Trello #27), under parent #21. Design may proceed in parallel; implementation order is C.1 then C.2.
- WP-06C reuses WP-05C snapshot/reconciliation and consumes WP-06B read-only completed-fill projection. No duplicate Deal correlation or new parallel Fixed Lot store.
- Identified design requirement: stable Open Position snapshot must include POSITION_PRICE_OPEN within the same stability window for Deal VWAP comparison.
- PO approved D-06-09 (2026-12-01): if actual Initial Deal VWAP slips outside the immutable request-time Bounds, enter Recovery Error; preserve Deal/Position evidence; do not shift Bounds, fabricate geometry, promote Anchor or auto-close Position; keep Entry Gate closed pending explicit recovery. OQ-06C-01 is resolved and Test C-49 now asserts this behavior.
- PO approved D-06-10 (2026-12-01): Automatic Mapping remains default; an owned orphan/ambiguous/conflicting Position enters Recovery Mode / Recovery Error with evidence preserved and Entry Gate closed. Architecture retains a future Manual Mapping resolver seam for a Position proven to belong to this exact Instance. UI/manual operation is deferred; no Foreign/other-Instance/manual-unowned adoption. Manual proposals pass shared ownership, durable Deal evidence, Identifier/Ticket, volume, open-price/VWAP, target validity, uniqueness and fresh stable-snapshot validation, revalidated at commit; user confirmation uses the same canonical POSITION_MAPPING Journal/Reducer path and WP-05C reconciliation.
- Updated WP-06C SPEC/TEST_PLAN/DESIGN_REVIEW, WP-06 decisions and this status file. No MQL5 source/test edits, no Compile/Runtime claims, no Trade Requests, no Demo/Live, no Commit/Push.
- Historical note: at the time of this planning checkpoint, no WP-06C implementation was authorized. This was superseded by the Product Owner's WP-06C.1 authorization later on 2026-12-01; see the current focus and implementation authorization above.
