# WP-06C.2 — Implementation Report

**Work Package:** WP-06C.2 Normal Entry Runtime & Position Mapping
**Card:** [WP-06C.2 — Normal Entry Runtime & Position Mapping](https://trello.com/c/P71HAXeY/27-wp-06c2-normal-entry-runtime-position-mapping)
**SPEC:** `Docs/EAs/Grid/WorkPackages/WP-06/WP-06C/WP-06C.2/SPEC.md`
**TEST_PLAN:** `Docs/EAs/Grid/WorkPackages/WP-06/WP-06C/WP-06C.2/TEST_PLAN.md`
**DESIGN_REVIEW:** `Docs/EAs/Grid/WorkPackages/WP-06/WP-06C/WP-06C.2/DESIGN_REVIEW.md`
**Implementer:** Freebuff
**Authorization:** Product Owner authorized implementation on 2026-12-02. Fresh no-trade Grid Regression baseline reported ALL PASS by Product Owner on 2026-12-02.
**Status:** Implemented; CTO review round 1 returned CHANGES_REQUESTED (CR-C2-01…04). Remediation implemented and recompiled on 2026-12-03 (§12); the Product Owner reports all affected no-trade Grid test files PASS after the remediation (§13). Previous rounds: Product Owner test runs on 2026-12-03 passed `test_grid_normal_entry_runtime` and `test_grid_entry_execution` after the §9 fixture Bootstrap, §10 `NO_FILL` position token / assertion-ordering fixes and the §11 CR02-01 contract supersession. **Product-Owner-verified; not yet CTO-approved. No commit, no push.**

---

## 1. Changed files

| Path | Change | Purpose |
|---|---|---|
| `Include/BotTrade/Grid/GridNormalEntryRuntime.mqh` | **new** | WP-06C.2 normal runtime: one serialized cycle, exact Request ↔ completed-fill projection match, stable Position/VWAP validation, durable `POSITION_MAPPING` commit, canonical hydration, post-Mapping WP-05C Gate release, no-fill handoff, normal Level activation persistence, deferred-candidate capture/restore, tick identity, canonical Bounds/Fixed Lot gating. |
| `Include/BotTrade/Grid/GridEntryExecutionAdapter.mqh` | modified | Added `RecordLevelActivation()` (existing `LIFECYCLE_UPDATE` / `LEVEL_STATE` record + existing `ApplyLevelState`) and an idempotent already-canonical-READY branch in `RecordAnchorActivation()`. |
| `Include/BotTrade/Grid/GridLevelRuntimeCoordinator.mqh` | modified | Added read-only `CaptureDeferredCandidate()` and validated `RestoreDeferredCandidate()`. No existing behavior changed. |
| `Experts/TGK/TGK_GridV1.mq5` | modified | One shared `RunRuntimeCycle()` called by both `OnTick` and `OnTimer`; WP-06B first, then C.1 Initial Entry or C.2 normal runtime; Entry port + normal runtime always bind the same committed Storage; Initial Bootstrap hands over to normal runtime. |
| `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5` | **new** | No-trade C.2 unit suite (C-58…C-81) using the real Reducer, Storage, Coordinator, Adapter/Pipeline, Reconciliation and Runtime with fake execution/Position ports. |
| `Docs/EAs/Grid/WorkPackages/WP-06/WP-06C/WP-06C.2/IMPLEMENTATION_REPORT.md` | **new** | This report. |

Files inspected but **not** changed: `GridEntryDealCorrelation.mqh`, `GridEntryMappingReducer.mqh`, `GridOpenPositionSnapshot.mqh`, `GridOpenPositionReconciliation.mqh`, `GridBootstrapRecovery.mqh`, `GridInitialEntryRuntime.mqh`, `GridEntryExecutionPipeline.mqh`, `GridLevelEngine.mqh`, all existing test EAs.

No commit, no push, no destructive Git command and no staging/unstaging operation was executed by the Implementer. The Product Owner staged the seven implementation/report paths earlier; this remediation round leaves its edits **unstaged** on top of that index (§12.7).

---

## 2. Implementation summary

### 2.1 Runtime order (§4)

`CTGKGridNormalEntryRuntime::RunCycle(bid, ask, time_msc, deal_backlog, outcome)`:

1. Reject invalid quote identity / zero `time_msc`; validate canonical persisted config (`config_epoch > 0`, normal Levels > 0).
2. If the Coordinator does not match the canonical context or is in `PENDING_RECONCILIATION` → hydrate from the Reducer only and run WP-05C; the observation that completed reconciliation never evaluates a candidate.
3. `deal_backlog` (WP-06B INCOMPLETE/PAGINATE/pending/queue/overflow/recovery) → no Mapping, no candidate.
4. Unresolved Request → exact resolution (`ResolveCurrentRequest`) or no-fill handoff (`ResolveNoFill`); while still unresolved the Coordinator price baseline is kept current so one deferred candidate survives, and no candidate is offered or sent.
5. New-tick gate: `time_msc + Bid + Ask` tuple; a repeated tuple performs no price evaluation (`EvaluationCount`).
6. One `UpdatePrice`; durable Anchor activation (if pending) and every required normal Level activation are persisted **before** Candidate → Resolver → Policy → Adapter.
7. Inclusive Bounds on the executable side (BUY Ask / SELL Bid). Outside Bounds the offered candidate is resolved with the existing failed-candidate rule and no Adapter call is made.
8. Canonical Fixed Lot (`TryGetFixedLot` + `TGKGridNormalizeFixedLot`) → existing pipeline.

### 2.2 Exact Mapping (§5)

- `TryGetCompletedFillProjection` is only accepted when it matches the exact current `TryGetUnresolvedRequest`: same `request_id`, positive `order_ticket`, `request_type == ENTRY`, same `target_kind`/`level_index`, same Config Epoch/Mode, `finalized == true`, `no_fill == false`, positive Deal count/volume/VWAP, one decimal Position Identifier.
- A finalized projection of an older Request is ignored (Request stays unresolved, no Recovery). Reachable non-matching evidence fails closed.
- Complete/stable snapshot via the existing `CTGKGridOpenPositionAcquirer` with `base_sequence = reducer.LastSequence()`; exactly one owned Position with the exact Identifier is required (multiple owned Positions are supported; other owned Positions keep their canonical Mappings; Foreign Symbol/Magic is filtered out by the Acquirer and never adopted).
- Volume must equal the aggregate Deal volume after Symbol volume normalization; `POSITION_PRICE_OPEN` must agree with the Deal VWAP within one `SYMBOL_TRADE_TICK_SIZE`. Invalid tick size is a Recovery Error.
- Snapshot is consumed once against the same `LastSequence`; the Journal sequence must equal `LastSequence + 1`.
- Durable `POSITION_MAPPING` append happens **before** `ApplyCommittedRecord`, which atomically publishes Mapping + ACTIVE and resolves the Request. Append failure publishes nothing and keeps the Request unresolved.
- After a durable commit: capture the deferred candidate → hydrate from the Reducer projection only → WP-05C with a **new** stable snapshot → explicit Gate release → validated restore of the deferred candidate (offered no earlier than the next new tick).

### 2.3 No-fill (§5.5)

Terminal `NO_FILL` for the exact current Request creates no Mapping/ACTIVE; the exact Request ID is compared with the Coordinator pending ID (or the tracked in-process Request ID); the Coordinator is hydrated from canonical resolved state and WP-05C releases the Gate before the next candidate.

### 2.4 Level activation (§7)

`RecordLevelActivation()` uses the existing `LIFECYCLE_UPDATE` / `LEVEL_STATE` record and existing `ApplyLevelState`. It validates exact Config Epoch/index, Coordinator READY, canonical WAIT_ACTIVATION, absence of a conflicting Mapping, and appends/flushes before publishing. Canonical READY is an idempotent no-op. Any failure → no candidate + Recovery Required; the uncommitted Level stays non-entry-eligible.

`RecordAnchorActivation()` keeps its append/flush/apply path, and now treats a canonical Anchor already READY plus a pending Coordinator activation as already durable (confirm only, no duplicate record).

### 2.5 Deferred candidate (§8)

Coordinator additions are read-only capture and validated restore; nothing is added to the Journal/Snapshot. Restore requires a reconciled, idle Runtime, no Request unresolved, no already offered/deferred candidate, a valid mapping key and READY target. A true restart may discard the candidate and waits for a fresh crossing (no fabrication).

### 2.6 Bounds / Fixed Lot / priority (§6, §9, OQ-C2-01)

Bounds come from the canonical persisted configuration; executable side is Ask for BUY and Bid for SELL. Outside inclusive Bounds no new Request is sent and the candidate is discarded, but evidence and reconciliation are not short-circuited. OQ-C2-01 is applied: a normal fill whose VWAP/open price is outside Bounds is still mapped when request-time evidence was valid; Bounds and geometry are untouched and no Position is closed. Candidate priority remains the Engine's BUY-lowest / SELL-highest, one candidate per new tick.

### 2.7 Production EA wiring

`OnTick` and `OnTimer` both call `RunRuntimeCycle()`, which runs WP-06B first, derives the backlog verdict, then runs either C.1 Initial Entry (until `BOOTSTRAPPED`) or the C.2 normal runtime. `OnTradeTransaction` remains enqueue-only. The Entry port and the normal runtime bind the same committed Snapshot Storage. After Initial Bootstrap the Linux process switches to normal runtime on a later cycle, which then hydrates + reconciles (C-72). `OnDeinit` still never closes or erases anything.

---

## 3. Acceptance criteria → implementation / test

| AC / DR | Implementation | Test |
|---|---|---|
| AC1 Bootstrap cannot enter normal candidates before WP-05C release | `RunCycle` reconcile branch, EA handover | C-72 |
| AC2 canonical Config/Fixed Lot, BUY-lowest/SELL-highest, one per tick | `TryGetFixedLot`, Engine priority, tick identity | C-77, C-78, C-73 |
| AC3 OnTick/OnTimer never evaluate one quote twice | shared worker + quote identity + `EvaluationCount` | C-73 (C-74 same path) |
| AC4 no candidate during backlog/unresolved/recovery/pending Gate | backlog gate, unresolved branch, sticky recovery | C-58, C-61, C-66, C-75 |
| AC5 stale projection cannot resolve/map current Request | exact projection match | C-58 |
| AC6 Identifier/Ticket/Symbol/Magic/volume/open-price proof | `MapExactFill` | C-59, C-62, C-63 |
| AC7 multiple owned Positions supported | exact-Identifier search over owned set | C-59 |
| AC8 Mapping+ACTIVE+resolution only via append + `ApplyPositionMapping` | append → `ApplyCommittedRecord` | C-59, C-65 |
| AC9 post-Mapping WP-05C new snapshot + explicit release | `RunReconciliation` | C-59, C-66, C-76 |
| AC10 activation durable before Resolver/Policy/Adapter | `RecordLevelActivation`, `RecordAnchorActivation` | C-67, C-68, C-69 |
| AC11 deferred candidate survives same-process hydration | capture/restore | C-70, C-71 |
| AC12 Bounds suppress new Requests but not evidence/reconciliation | Bounds gate | C-76, C-81 |
| AC13 no foreign/other-instance Position mapped | Acquirer Symbol+Magic filter | C-59 (C-79) |
| AC14 no-trade tests, 0/0 compile | fake ports | §5.1 static scan |
| DR-C2-01 Mapping order | implement → hydrate → reconcile | C-59 |
| DR-C2-02 stale projection guard | exact Request match | C-58, C-60 |
| DR-C2-03 durable normal Level activation | adapter record | C-67, C-68 |
| DR-C2-04 hydration clears deferred candidate | capture/restore | C-70 |
| DR-C2-05 C.1 → normal handoff | EA + runtime | C-72 |
| DR-C2-06 multiple owned Positions | exact match | C-59 |
| DR-C2-07 canonical config + Bounds | persisted config only | C-76, C-77, C-81 |
| DR-C2-08 one quote identity/worker | shared worker | C-73 |

---

## 4. Compile evidence (implementer, separate from test evidence)

Environment: verified local MetaEditor under Wine (`WINEPREFIX=$HOME/wine-python-mt5`, `metaeditor64.exe`, `/inc:` = repository root), as documented in `AGENTS.md`. Result is judged from the log `Result:` line, not the exit code.

Every program that includes a changed header (`GridEntryExecutionAdapter.mqh`, `GridLevelRuntimeCoordinator.mqh`, `GridNormalEntryRuntime.mqh`) was compiled:

| Program | Result |
|---|---|
| `Experts/TGK/TGK_GridV1.mq5` | `Result: 0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_entry_execution.mq5` | `Result: 0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_entry_execution_pipeline.mq5` | `Result: 0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_level_runtime_coordinator.mq5` | `Result: 0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_open_position_reconciliation.mq5` | `Result: 0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_runtime_restoration.mq5` | `Result: 0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5` | `Result: 0 errors, 0 warnings` |

Log file used: `compile.log` at repository root (UTF-16LE, read with `iconv`).

This is compile evidence only. It does not prove runtime correctness.

---

## 5. Test evidence

### 5.1 Tests added (not executed by the implementer)

New suite: `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5`.

| Test ID | What the test drives | Invariant asserted |
|---|---|---|
| C-58 | Older Request finalized NO_FILL, newer Request unresolved; rehydrate; run | No Mapping; current Request remains unresolved; no Recovery; no Trade Request |
| C-59 / C-79 | Existing mapped Position + Foreign Position + new exact fill | Only the exact Identifier maps; Foreign is never mapped; count stays 2 |
| C-60 | Forged finalization with a foreign Order Ticket | Reducer rejects it; no Mapping; Request unresolved |
| C-61 | Terminal NO_FILL for the current Request | No Mapping; Gate released; later crossing allowed |
| C-62 | Position volume ≠ Deal aggregate | Recovery Error; no Mapping |
| C-63 | `POSITION_PRICE_OPEN` two ticks from VWAP | Recovery Error; no Mapping |
| C-64 | Unstable Position snapshot then stable retry | Unstable snapshot never maps; stable snapshot maps |
| C-65 | Mapping Journal append failure injection | Nothing published; Request preserved; retry maps |
| C-66 | Post-Mapping WP-05C Gate failure injection | Durable Mapping preserved; Gate closed; Recovery Error; no new Request |
| C-67 | Canonical WAIT_ACTIVATION Level activated by a rising tick, entered on a later falling tick | LEVEL_STATE is durable before the ENTRY_INTENT that targets it |
| C-68 | Same activation with append failure injection | Recovery Error; no Request; canonical Level still WAIT_ACTIVATION |
| C-69 | Anchor pending activation while the Reducer Anchor is already READY | Confirm only; no duplicate record |
| C-70 | Deferred candidate retained during an unresolved Request, captured across Mapping hydration, restored after Gate release | Same quote identity does not offer it; the next new tick offers it |
| C-73 / C-74 | Repeat of the same `time_msc`/Bid/Ask tuple | One evaluation; no second Trade Request |
| C-75 | Fill finalized while `deal_backlog = true` | No Mapping during backlog; Mapping completes once cleared |
| C-76 / C-81 | Request sent inside Bounds, fill VWAP outside Bounds, quote outside Bounds | Mapping still committed; no new Request; Bounds unchanged; no close; no Recovery |
| C-77 / C-78 | Multiple crossed Levels, changed chart-lot variable | One Request; lowest crossed Level; canonical Fixed Lot used |
| C-71 | Simulated restart after Mapping | No deferred candidate fabricated; canonical Mapping preserved |
| C-72 | Real C.1 Initial Entry runtime → Bootstrap → normal runtime handover | Gate pending after Bootstrap; handover reconciles and releases; no candidate on that observation |

Existing suites were **not** modified. C-14…C-19, C-38…C-44, C-50…C-57 remain covered by `test_grid_entry_execution_pipeline.mq5`, `test_grid_entry_deal_correlation.mq5`, `test_grid_open_position_snapshot.mq5`, `test_grid_open_position_reconciliation.mq5`, `test_grid_entry_mapping_reducer.mq5`.

### 5.2 Tests run by implementer

**None.** No MetaEditor/MT5 test suite was executed. Test execution remains with the Product Owner.

Product Owner reported on 2026-12-03 12:32 that `test_grid_normal_entry_runtime` returned `18 total, 1 passed, 17 failed` / `144 assertions, 36 passed, 108 failed`. Root cause and fix are recorded in §9.

### 5.3 Static checks performed

- No-trade scan of the new suite for `CTrade|OrderSend|.Buy(|.Sell(|PositionClose|trade.Buy|trade.Sell` → **no matches** (C-80).
- `OnTradeTransaction` in `TGK_GridV1.mq5` remains enqueue-only (`EnqueueDeal` only).
- Journal append precedes Reducer publication in the Mapping path and in both activation paths (source inspection).

---

## 6. Self-review evidence

### 6.1 Requirement-to-code trace highlights

- The only Mapping writer is the new `MapExactFill`, which calls `m_storage.Append(TGK_GRID_MAPPING_RECORD_POSITION_MAPPING, ...)` then `m_reducer.ApplyCommittedRecord(...)`; no second Mapping store and no direct Coordinator/Reducer mapping mutation.
- No-fill never writes Mapping; the Request is resolved durably by WP-06B before the runtime runs.
- Price evaluation happens once per quote identity and only after backlog/Request/Gate checks; outside Bounds the Adapter is never called.
- The EA cannot run both C.1 and C.2 in the same cycle; the initial runtime ends at `BOOTSTRAPPED` and the normal path reconciles on a later cycle.

### 6.2 Adversarial checks performed

- **Stale projection**: a finalized older projection with a mismatched Request ID returns without Mapping and without Recovery (C-58). Verified in source that the check precedes any snapshot acquisition.
- **Ownership**: the Acquirer filters by exact Symbol + Magic, so a Foreign Position cannot enter the owned set; the mapping search requires an exact Identifier match and rejects duplicates (C-59).
- **Append vs publish**: an injected append failure leaves `PositionCount == 0` and the Request unresolved; a retried cycle maps (C-65). A post-commit failure keeps the durable record and sets Recovery (C-66).
- **Idempotency**: canonical READY Level is a no-op; canonical READY Anchor confirms the pending activation without appending (C-69).
- **Retry/consistency**: unstable snapshot is not evidence; a stable retry maps (C-64).
- **Ordering**: activation record sequence precedes the Entry Intent sequence (C-67).
- **Duplicate evaluation**: identical tuple does not increment `EvaluationCount` and sends nothing (C-73).

### 6.3 Known deviations / judgment calls (for CTO review)

1. **Deferred candidate requires price evaluation while unresolved.** To honour §8, the runtime still calls `UpdatePrice` on a new tick while a Request is unresolved, so the Coordinator can retain one deferred candidate; no candidate is offered or sent. `PersistLevelActivations` also runs there so later Levels can be READY.
2. **Invalid/unstable/stale Mapping snapshot is Recovery Required.** (Changed in the §12 remediation after CTO finding CR-C2-01; the original implementation returned `REQUEST_UNRESOLVED` and retried.) The Acquirer's bounded retries are the only retry allowed: a remaining `INVALID`, an exhausted `UNSTABLE` and a rejected single-use consume token all fail closed into `RECOVERY_ERROR` per SPEC §10, publish no Mapping/ACTIVE and leave the Request durably unresolved. `LastAcquisitionStatus()` keeps `INVALID` and `UNSTABLE` distinguishable for diagnostics.
3. **Mapping append failure** keeps the Request unresolved for retry (per §5.3) rather than entering Recovery; the Adapter's own intent/result append failures still enter Recovery as before.
4. **C-74** is exercised through the same "repeated quote identity" path as C-73 rather than a separate timer handler; the handler distinction is EA-level and both handlers call the same worker.
5. **C-60** is reachable in this build mainly as a durable-rejection case: the Reducer refuses a finalization that names another Order Ticket, so no forged projection can be constructed. The runtime's exact-match guards exist but their reachable mismatch branch is the stale-projection case (C-58).
6. **`m_reconciliation` failure injections** must be re-applied after `Initialize()` (which clears them); the runtime stores its own flags and re-applies them before every `Run`. Production never enables them.

---

## 7. Quality checks

- `git diff --check` → clean (exit 0), re-run after the 2026-12-03 fixture fix and after the §12 remediation.
- Full diff of the three modified files reviewed; new files read end to end.
- Git state: the seven implementation/report paths were staged by the Product Owner; the §12 remediation edits are unstaged. No user change was touched, reverted or committed.
- `git diff --cached --check` still reports the pre-fix trailing whitespace at `test_grid_normal_entry_runtime.mq5:972` because the index holds the earlier blob; the working tree line is fixed (§12.4). Re-staging is the Product Owner's step.
- Local Markdown links in this report point to files that exist.

---

## 8. Known limitations and handoff

- **Not verified at runtime.** No MT5 test has been run; behavior is compile-verified and statically reviewed only.
- **SELL-direction runtime coverage** was added in the §12 remediation (C-78 SELL priority, SELL executable-Bid Bounds, SELL out-of-Bounds discard) after CTO finding CR-C2-02. It has never been run by any owner yet; it is compile-verified only.
- **C-52…C-57 (manual resolver compatibility)** are untouched by C.2 by design.
- **C-72 covers the same-process handover**, not a terminal restart after Bootstrap.

### Product Owner must compile

1. `Experts/TGK/TGK_GridV1.mq5`
2. `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5`
3. Regression consumers of the changed headers: `test_grid_entry_execution.mq5`, `test_grid_entry_execution_pipeline.mq5`, `test_grid_level_runtime_coordinator.mq5`, `test_grid_open_position_reconciliation.mq5`, `test_grid_runtime_restoration.mq5`

### Product Owner must run

1. `test_grid_normal_entry_runtime` (primary C.2 suite)
2. The affected suites listed in TEST_PLAN §4 that can run in the no-trade environment
3. The full no-trade Grid Regression suite

All runs must be no-trade. No Strategy Tester trade execution, Demo or Live execution is authorized by this report.

After Product Owner reports Compile/Test results, CTO Formal Code Review is the next gate. The Card is **not** Done.

---

## 9. Post-verification fix (2026-12-03) — Product Owner-reported suite failure

### 9.1 Reported result

Product Owner reported the run of `test_grid_normal_entry_runtime` at 2026-12-03 12:32: `Tests: 18 total, 1 passed, 17 failed`, `Assertions: 144 total, 36 passed, 108 failed`, `FINAL RESULT: FAIL`.

The shape of the log identified a single fixture defect rather than 17 independent product defects: **every** failing test reported `FAIL: fixture is ready | actual=false` as its first assertion, and every runtime status read back as `6` (`TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR`) instead of `IDLE`/`REQUEST_UNRESOLVED`. Only C-72 passed, because it builds its fixture through `CTGKGridInitialEntryRuntime::EnsurePreConfiguration()` instead of the local helper.

### 9.2 Root cause

`CTGKGridEntryMappingSnapshotStorage::Append()` and `NextSequence()` both require `m_has_committed_state == true`:

```
if(!m_initialized ||
   !m_has_committed_state ||
   ...)
  return false;
```

A freshly `Initialize()`d store has no committed manifest until `Bootstrap()` writes generation 1 (D-06-03). The local `BeginGrid()` fixture called `AppendDurable(RESET_COMMITTED)` on that fresh store, so the first durable append returned `false`, `BeginGrid()` returned `false`, the runtime was never initialized, and every later assertion inherited the uninitialized/recovery state. `C-69` failed for the same reason inside its own `reducer_ready` expression.

This is a test-fixture defect; no production path was affected. `TGK_GridV1.mq5` and `GridNormalEntryRuntime.mqh` always run against a store that the production port or the C.1 Initial Bootstrap has already committed.

### 9.3 Changes in this round

| File | Change |
|---|---|
| `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5` | Added `PrepareFreshStore()`: `Initialize` → `DeleteAllFilesForTest` → `Initialize` → `RecoveryStatus() == NORMAL` → `reducer.Initialize` → `reducer.ExportSnapshot(empty)` → `storage.Bootstrap(empty_payload, reducer.LastSequence())`, i.e. the same empty pre-configuration commit the C.1 runtime performs in `EnsurePreConfiguration()`. `BeginGrid()` and the C-69 fixture now use it, and both start from a clean store so a fixed Instance Id cannot inherit committed files from an aborted earlier run. |
| `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5` | C-60 no longer poisons the live Reducer. `ReplayOnly()` applies a record through `Replay()`, and a rejected record sets `m_failed` + `RECOVERY_ERROR` permanently; that made the runtime return `RECOVERY_ERROR` instead of the asserted `REQUEST_UNRESOLVED`. The forged `ENTRY_ORDER_FINALIZED` is now replayed into a probe Reducer that was first loaded from the same durable Journal (`storage.Replay` → `RestoreSnapshot` → `Replay`), so the exact `fields[3] != request.order_ticket` guard runs on a Request that really exists while the live Runtime keeps a healthy evidence view. Added assertion `the probe replays the durable Journal`. |

No production source file was changed in this round; `GridNormalEntryRuntime.mqh`, `GridEntryExecutionAdapter.mqh`, `GridLevelRuntimeCoordinator.mqh` and `TGK_GridV1.mq5` are unchanged from the reviewed implementation.

### 9.4 Compile evidence (implementer, re-run)

All seven affected programs were recompiled after the fixture fix, same environment as §4, log `compile.log` (UTF-16LE):

| Program | Result |
|---|---|
| `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5` | `Result: 0 errors, 0 warnings` |
| `Experts/TGK/TGK_GridV1.mq5` | `Result: 0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_entry_execution.mq5` | `Result: 0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_entry_execution_pipeline.mq5` | `Result: 0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_level_runtime_coordinator.mq5` | `Result: 0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_open_position_reconciliation.mq5` | `Result: 0 errors, 0 warnings` |
| `Experts/TGK/Tests/Grids/test_grid_runtime_restoration.mq5` | `Result: 0 errors, 0 warnings` |

This is compile evidence only; it does not prove the tests now pass.

### 9.5 Test evidence after the fix

**Not run by the implementer.** The suite must be re-run by the Product Owner. What was verified statically for the two fixes:

- `PrepareFreshStore()` mirrors `CTGKGridInitialEntryRuntime::EnsurePreConfiguration()` line for line on the store-side requirements (`HasCommittedState` gate, `ExportSnapshot`, `Bootstrap(payload, LastSequence())`), so a fresh store now has `m_next_sequence == 1` and `m_has_committed_state == true` before the first `AppendDurable`.
- `AppendDurable` still asserts `storage.NextSequence() == reducer.LastSequence() + 1`, which holds because the bootstrap checkpoint is `reducer.LastSequence() == 0`.
- The C-60 probe is loaded only from durable bytes (`storage.Replay`), restored at the checkpoint, then replayed forward, so the forged record is applied to a Reducer that already contains RESET_COMMITTED, the Entry Intent and the Execution Result of the live Request. The live Reducer receives no forged record.
- The no-trade scan was re-run over the suite: no `OrderSend`, `CTrade`, `PositionClose`, `SymbolInfoTick` or `CopyTicks` matches.

### 9.6 Addendum to §6.3 judgment calls

Judgment call 5 in §6.3 is superseded: C-60 now exercises the exact Order-Ticket rejection guard on a probe copy of the durable Journal, not merely the stale-projection path.

## 10. Post-verification fix, round 2 (2026-12-03) — four remaining failures

### 10.1 Reported result

Product Owner re-ran the suite at 2026-12-03 12:51 after the §9 fixture fix: `Tests: 18 total, 14 passed, 4 failed`, `Assertions: 145 total, 134 passed, 11 failed`, `FINAL RESULT: FAIL`. The failing tests were C-58, C-61, C-64 and C-65. The §9 `PrepareFreshStore()` fix is confirmed working: every fixture now reaches `PASS: fixture is ready`.

### 10.2 Root causes (three, all in the test file)

1. **C-58 and C-61 — malformed `NO_FILL` finalization payload.** `CTGKGridEntryMappingReducer::ApplyEntryOrderFinalized()` requires a `NO_FILL` record to carry the reserved no-position token `TGK_GRID_MAPPING_FINALIZATION_NO_POSITION` (`"-"`) and rejects any other value:

   ```
   if(status == "NO_FILL")
   {
     if(position_identifier != TGK_GRID_MAPPING_FINALIZATION_NO_POSITION ||
        ...)
       return false;
   }
   ```

   Both fixtures passed `"0"`, so the durable append was rejected. Because `AppendDurable()` applies the record through `Replay()`, a rejected record sets `m_failed` + `RECOVERY_ERROR`; every downstream assertion in those two tests then read `6` (`TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR`).

2. **C-64 — assertion read after the recovery cycle.** `no Mapping from an unstable snapshot` evaluated `reducer.PositionCount()` after the later stable cycle had already committed the Mapping. The unstable cycle itself behaved correctly (`the Request stays unresolved after an unstable snapshot` passed).

3. **C-65 — the same ordering defect.** `no Mapping is published` evaluated `reducer.PositionCount()` after the retried cycle had published it (`the retried Mapping is published` passed).

No production behaviour was wrong in any of the four cases; the runtime, reducer, coordinator and adapter are unchanged.

### 10.3 Changes in this round

| File | Change |
|---|---|
| `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5` | C-58 and C-61 build the `NO_FILL` finalization with `"-"` instead of `"0"`. |
| `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5` | C-64 captures `unstable_mapping_count` immediately after the unstable cycle and asserts on that value. |
| `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5` | C-65 captures `failed_mapping_count` between the injected append failure and the retry, and asserts on that value. |

### 10.4 Compile evidence (implementer, re-run)

Only the test program changed, so only it was recompiled (same environment as §4, log `compile.log`):

| Program | Result |
|---|---|
| `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5` | `Result: 0 errors, 0 warnings, 18020 ms elapsed` |

The previously compiled production and regression programs are unaffected: no production source file changed since §9.4.

### 10.5 Test evidence after this fix

**Not run by the implementer.** The suite must be re-run by the Product Owner. Static verification of the three fixes:

- `"-"` is exactly `TGK_GRID_MAPPING_FINALIZATION_NO_POSITION`, and the rest of the payload (`status NO_FILL`, `order_state CANCELED`, `deal_count 0`, zero volume/VWAP, `fields[3]` equal to the request's Order Ticket) satisfies every other guard in `ApplyEntryOrderFinalized()`; the request is then resolved with `unresolved = false` and its target returns to `READY` (D-06-07), which is what `ResolveNoFill()` and the second crossing in C-61 depend on.
- C-58's older Request is resolved as no-fill before the newer Intent is appended, so `ApplyEntryIntent()`'s `HasUnresolvedRequestInternal()` guard and the `LEVEL` `READY` requirement are both met; the projection read by `ResolveCurrentRequest()` is the older no-fill, which is rejected as `fill.request_id != request.request_id` and leaves the newer Request unresolved without Recovery.
- C-64 and C-65 now assert on a snapshot of the count taken at the moment under test instead of on post-recovery state.
- The no-trade scan over the suite still finds no `OrderSend`, `CTrade`, `PositionClose`, `SymbolInfoTick` or `CopyTicks`.

### 10.6 Self-review evidence for this round

Requirement-to-test trace (all four failures map to TEST_PLAN cases already present; no new test case was added):

| Test | Guard the fixture now reaches | Evidence |
|---|---|---|
| C-58 | `ApplyEntryOrderFinalized()` NO_FILL token rule, then `ResolveCurrentRequest()`'s `fill.request_id != request.request_id` rejection | Older Request is finalized as no-fill with `"-"`, the newer Intent is accepted only because no Request is unresolved, and the projection read in the next cycle is the older finalization |
| C-61 | The same NO_FILL token rule plus the D-06-07 resolve-and-return-to-READY transition consumed by `ResolveNoFill()` | No-fill durable, Request resolved, target back to `READY`, Gate released by WP-05C, second crossing sends a second Request |
| C-64 | `MapExactFill()`'s `Acquire()` failure branch (unstable snapshot is not evidence) | `unstable_mapping_count` captured on the rejected cycle, stable snapshot maps afterwards |
| C-65 | `MapExactFill()`'s durable-append failure branch | `failed_mapping_count` captured between the injected failure and the retry |

Adversarial checks performed: `IsAcceptedOutcome("DONE")`, `IsFinalizationStatus("NO_FILL")`, `IsTerminalOrderState("CANCELED")`, the `"-"` token, and `ApplyEntryIntent()`'s `LEVEL == READY` and no-unresolved-request guards were read in the reducer to confirm each fixture stops at the intended guard rather than an earlier rejection. `ReleaseReconciliationGate()` was re-read to confirm an unresolved Entry Request is a legal hydration projection (so C-58's rehydration cannot fail), and `TryGetCompletedFillProjection()` returns the last finalized Request, which is the older no-fill for C-58 and the current no-fill for C-61.

Quality checks: `git diff --check` exit 0; full diff of the edited hunks reviewed; working tree after this round is the same set as before (`IMPLEMENTATION_REPORT.md` modified, `TGK_GridV1.mq5` / `GridEntryExecutionAdapter.mqh` / `GridLevelRuntimeCoordinator.mqh` modified, `GridNormalEntryRuntime.mqh` added, `test_grid_normal_entry_runtime.mq5` untracked); no commit and no push.

### 10.7 Handoff

The Product Owner must re-run `test_grid_normal_entry_runtime` and, if it passes, the regression list in §8. The implementer has **not** run any MT5 suite in this round and does not claim any test result.

## 11. Regression conflict in `test_grid_entry_execution` (2026-12-03) — contract supersession

### 11.1 Reported result

Product Owner reported `test_grid_normal_entry_runtime` **PASS** and `test_grid_entry_execution` **FAIL**: `Tests: 20 total, 19 passed, 1 failed`, `Assertions: 149 total, 147 passed, 2 failed`. The only failing test was CR02-01 (`activation is rejected | actual=true`, `activation remains pending for recovery | actual=false`).

### 11.2 Why it fails, and why this is a contract conflict rather than a bug

CR02-01 is the WP-06C.1 regression test for CTO finding CR-02. It hand-builds a pending Coordinator Anchor activation while the Reducer already reports `READY`, and asserts that the Adapter **rejects** it, appends nothing and leaves the activation pending.

WP-06C.2 SPEC §7 (approved) requires the opposite for exactly that state:

> For Anchor activation, retain `RecordAnchorActivation`. It must recognize a canonical Anchor already READY as an idempotent already-durable state and confirm pending Coordinator activation without a duplicate append.

The SPEC also explicitly permits the conservative in-memory reverse transition:

> The reverse in-memory transition READY → WAIT_ACTIVATION remains a conservative runtime state.

So `Reducer READY + Coordinator WAIT_ACTIVATION` is a legal, reachable runtime state; a later activation-direction crossing makes the Coordinator READY and leaves the pending flag set. Without the C.2 branch the Adapter would reject that legal state, the runtime would enter Recovery Error, and C-69 could not pass. The adapter implementation is therefore correct for the approved C.2 contract; CR02-01's expectation is the pre-C.2 behavior and is superseded by SPEC §7.

This is reported as a contract supersession, not a silent test change. The WP-05A Phase-1.2 `IMPLEMENTATION_REPORT.md` (CR02-01 entry), its `CODE_REVIEW.md`, `CR-02_CR-03_REVIEW_FIX_HANDOFF.md` and `Docs/EAs/Grid/Testing/testing.md` still described CR02-01 as a rejection test at that time. CTO finding CR-C2-03 required dated historical addenda there; they were added in §12 (**without** rewriting the earlier review decisions).

### 11.3 Change in this round

| File | Change |
|---|---|
| `Experts/TGK/Tests/Grids/test_grid_entry_execution.mq5` | CR02-01 now asserts the C.2 contract: `RecordAnchorActivation()` confirms an already canonical READY Anchor, appends nothing (`port.call_count` unchanged), keeps `reducer.LastSequence()` unchanged, is not a recovery lock, leaves the canonical state READY with no Mapping, clears the pending flag, and sends no trade. The test name and the runner function were renamed to match (`RunAnchorActivationConfirmedWhenCanonicalReady`). CR02-02 (existing Anchor Mapping) still asserts rejection of a non-`READY` canonical state, CR02-03 (append path) and CR02-04 (duplicate) are unchanged. |

No production source file changed in this round; the adapter branch is the one described in §7 of the SPEC and was already compiled in §9.4.

### 11.4 Compile evidence (implementer, re-run)

| Program | Result |
|---|---|
| `Experts/TGK/Tests/Grids/test_grid_entry_execution.mq5` | `Result: 0 errors, 0 warnings, 10957 ms elapsed` |

### 11.5 Test evidence after this change

**Not run by the implementer.** Static verification: `PrepareAnchorActivation()` leaves the Coordinator with a pending activation, which in this Coordinator means the Engine Anchor already transitioned to `READY`; `RecordAnchorActivation()` therefore takes the idempotent branch, finds `coordinator.GetAnchorState() == READY`, calls `ConfirmAnchorActivation()`, and returns `true` without touching the Journal. Every rewritten assertion is satisfied by that path, and CR02-02 still exits earlier on the Anchor Mapping guard.

Limitations: this round changes a regression test that was user-verified on 2026-11-24 under the older contract; only a Product Owner run can confirm the new expectation, and only the CTO can accept the supersession.
## 12. CTO review round 1 remediation (2026-12-03)

Source: `CODE_REVIEW.md` (same folder), result **CHANGES_REQUESTED**, findings CR-C2-01…CR-C2-04. This round fixes only those findings. No WP-06D/WP-06E work, no new Mapping store, no contract change beyond the CTO-directed C-64 reconciliation below, no MT5 suite run by the Implementer.

### 12.1 Finding Closure Matrix

| ID | Required correction (CTO) | Acceptance condition | Code / test location | Evidence | Status |
|---|---|---|---|---|---|
| CR-C2-01 (P1) | Distinguish invalid, unstable and stale-consume acquisition outcomes; SPEC §10 fail-closed | `INVALID`, exhausted `UNSTABLE` and a rejected consume token each enter Recovery Error, publish no Mapping/ACTIVE, and never resolve the Request from that evidence | `GridNormalEntryRuntime.mqh` `MapExactFill()` (Acquire and Consume branches), `m_last_acquisition_status` + `LastAcquisitionStatus()`, `SetMappingConsumeFailureForTest()`; tests `RunC64InvalidSnapshotFailsClosed`, `RunC64ExhaustedUnstableSnapshot`, `RunC64StaleConsumeTokenFailsClosed` | Static trace below; compile PASS; **tests not run by the Implementer** | FIXED — Product Owner-reported PASS 2026-12-03 (§13) |
| CR-C2-02 (P2) | No-trade SELL runtime case: Bid for the executable-side Bounds check, outside Bounds sends no Request, inside Bounds one Request at the highest crossed Level, canonical Fixed Lot | The three SELL assertions hold with zero Trade Requests beyond the fake port | `test_grid_normal_entry_runtime.mq5`: `ExpectedHighestCrossedLevel()`, `BeginGrid(..., mode)`, `RunC78SellSelectsHighestCrossedLevel`, `RunC78SellBoundsUseExecutableBid`, `RunC76SellOutsideBoundsSendsNoRequest` | Fixture reaches the real `ProcessCandidate()` SELL branch; **not run** | FIXED — Product Owner-reported PASS 2026-12-03 (§13) |
| CR-C2-03 (P2) | Dated historical addendum, without rewriting the old decision | WP-05A Phase-1.2 report / review / handoff and `Testing/testing.md` state that CR02-01's rejection expectation is superseded by C.2 SPEC §7 | `Docs/EAs/Grid/WorkPackages/WP-05A/Phase-1.2/IMPLEMENTATION_REPORT.md` (§0), `CODE_REVIEW.md` (header note), `CR-02_CR-03_REVIEW_FIX_HANDOFF.md` (header note), `Docs/EAs/Grid/Testing/testing.md` | Text added; old decisions untouched | FIXED |
| CR-C2-04 (P3) | Remove trailing whitespace; accurate report + Git state | Line 972 has no trailing whitespace; this report states the PO result and the real staged/unstaged state; no commit | `test_grid_normal_entry_runtime.mq5:972`, this section 12.7 | `git diff --check` exit 0 | FIXED; Product Owner re-staged, `git diff --cached --check` no longer reports line 972 (§12.7, §13) |

### 12.2 Requirement-to-code trace (CR-C2-01)

SPEC §10: "Enter Recovery Required / Recovery Error … when: … stable snapshot is invalid/unstable or generation/base sequence is stale".

`RunCycle` → unresolved Request → `ResolveCurrentRequest()` (exact Request/Order/target/epoch match, positive fill) → `MapExactFill()`:

1. Target eligibility (canonical READY, no existing Mapping) — unchanged.
2. `m_mapping_acquirer.Acquire(reducer.LastSequence(), snapshot)`. The Acquirer runs up to `TGK_GRID_OPEN_POSITION_MAX_ATTEMPTS` scan pairs internally and reports `COMPLETE`, `INVALID` (enumeration / Ticket / property read failure) or `UNSTABLE` (both scans readable but disagreeing after the last attempt). Any non-`COMPLETE` result now calls `Fail()` **after** recording `snapshot.status` in `m_last_acquisition_status`.
3. Owned-set scan for the exact `position_identifier` (duplicate → Recovery), identity/ownership/volume/open-price checks (unchanged).
4. `m_mapping_acquirer.Consume(snapshot, m_reducer.LastSequence())`. `Consume()` rejects a used token, a superseded generation, a symbol/magic mismatch and a Base Sequence that no longer equals the Reducer sequence. Any rejection (or the injected equivalent) now calls `Fail()`.
5. `Fail()` sets `m_recovery_required = true` and `RECOVERY_ERROR`; `RunCycle()` short-circuits on that flag for every later cycle (sticky), so no later stable snapshot can silently convert the evidence into a Mapping. Nothing is appended, nothing is published, and the Request stays durably unresolved for canonical replay.

Distinct outcomes are preserved for diagnostics through `LastAcquisitionStatus()` — `INVALID` versus `UNSTABLE` — instead of the previous single `REQUEST_UNRESOLVED` retry state.

### 12.3 Contract reconciliation recorded (C-64 / SPEC §10)

SPEC §10 already required Recovery Required for invalid/unstable/stale evidence; TEST_PLAN C-64 implied reject-and-reacquire. Per the CTO's CR-C2-01 recommendation the SPEC §10 semantics are implemented. C-64 is now three cases (invalid, exhausted unstable, stale consume) and a dated reconciliation note was added under the C-64 row of `TEST_PLAN.md`; the row text itself was not rewritten, and SPEC.md was not edited because it already mandates this behavior. If the Product Owner prefers next-cycle retry instead, that requires a SPEC/TEST_PLAN change and a new CTO decision — it is not implemented here.

### 12.4 Changes in this round

| File | Change |
|---|---|
| `Include/BotTrade/Grid/GridNormalEntryRuntime.mqh` | Acquire failure (non-`COMPLETE`, i.e. `INVALID`/`UNSTABLE`) → `Fail()`; `Consume()` failure → `Fail()`; added `m_last_acquisition_status`, `LastAcquisitionStatus()` and `SetMappingConsumeFailureForTest()`. Mapping append failure (C-65) still keeps the Request unresolved for retry, per SPEC §5.3. |
| `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5` | Fake Position source: `unstable` replaced by `unstable_scans` (alternates per full scan, so each scan is self-consistent and only the pair disagrees — the only path to a real `UNSTABLE`) and added `fail_read` (`INVALID`). Compiled out the trailing whitespace at line 972. `BeginGrid()` takes an optional `ENUM_TGK_GRID_MODE` and writes the matching `RESET_COMMITTED` payload. Added `ExpectedHighestCrossedLevel()`, the three C-64 cases, and the three SELL tests. |
| `Docs/.../WP-06C.2/TEST_PLAN.md` | Dated C-64 reconciliation note. |
| `Docs/.../WP-05A/Phase-1.2/IMPLEMENTATION_REPORT.md`, `CODE_REVIEW.md`, `CR-02_CR-03_REVIEW_FIX_HANDOFF.md`, `Docs/EAs/Grid/Testing/testing.md` | Dated historical addenda for CR02-01 supersession. |

No production file other than `GridNormalEntryRuntime.mqh` changed; `GridEntryExecutionAdapter.mqh`, `GridLevelRuntimeCoordinator.mqh`, `TGK_GridV1.mq5` and `test_grid_entry_execution.mq5` are byte-identical to the reviewed state.

### 12.5 API semantics audit

| Operation | Contract checked | Source inspected | Result |
|---|---|---|---|
| `CTGKGridOpenPositionAcquirer::Acquire` | Returns `false` for both `INVALID` and `UNSTABLE`; the envelope's `status` is the only discriminator; successful return implies `COMPLETE` and retains the accepted Owned Set | `GridOpenPositionSnapshot.mqh` `Acquire()` / `ResetSnapshot()` | Verified by declaration. `unstable` is set only when a scan pair was readable but disagreed; a failed enumeration/property read returns `false` immediately with `INVALID`. |
| `CTGKGridOpenPositionAcquirer::Consume` | Rejects (returns `false`, no mutation) when not initialized, not `COMPLETE`, already consumed, generation superseded, Base Sequence ≠ current Reducer sequence, or identity mismatch | same file, `Consume()` | Verified. Failure does not consume the token, which is why the C-64 stale probe can still succeed afterwards. |
| `CTGKGridNormalEntryRuntime::Fail()` | Sets sticky `m_recovery_required` and `RECOVERY_ERROR`; `RunCycle()` returns it before any other work | `GridNormalEntryRuntime.mqh` | Verified. |
| `TGKGridBuildLevelPrices` / `TGKGridInitialLevelState` | Geometry is mode-independent, so `RESET_COMMITTED …|SELL|5.0|3980.0|4020.0|4000.0|9` yields the same 8 Level prices and 9-row count as the BUY fixture; each Level starts `READY` after `RESET_COMMITTED` | `GridTypes.mqh`, `GridEntryMappingReducer.mqh::ApplyResetCommitted` | Verified by declaration; `ApplyResetCommitted` accepts `BUY`/`SELL` and validates the computed level count. |
| `CTGKGridLevelEngine::UpdatePrice` (SELL) | Executable side is Bid; `SELL` picks the highest crossed eligible Level; a Level is entry-eligible only when `READY` | `GridLevelEngine.mqh` | Verified. |
| `CTGKGridNormalEntryRuntime::ProcessCandidate` | Executable quote = Ask for BUY, Bid for SELL; outside inclusive Bounds → `RecordEntryRequest(..., FAILED)`, no Adapter call | `GridNormalEntryRuntime.mqh` | Verified (unchanged code, now covered for SELL). |

Unresolved assumptions: none new. The stale-consume *runtime* branch is exercised with the injected-equivalent seam because the production sequence cannot advance between `Acquire()` and `Consume()` inside one serialized call; the real token guard itself is proven directly on the shared Acquirer in the same test.

### 12.6 Adversarial review

| Case | Disposition |
|---|---|
| Snapshot keeps failing forever while a fill is waiting | (a) prevented: `INVALID`/`UNSTABLE` now fail closed on the first exhausted acquisition; the sticky flag blocks retry loops. |
| A transient unstable account scan kills the runtime | Accepted by design under SPEC §10 (CTO CR-C2-01). `LastAcquisitionStatus()` distinguishes it for diagnostics; recovery is canonical replay. |
| A later stable snapshot converts a rejected observation into a Mapping | (b) prevented and asserted: sticky `RECOVERY_ERROR` short-circuit; both C-64 tests re-run a later cycle and assert `RECOVERY_ERROR` with no Mapping. |
| Used/replayed Snapshot token mapped twice | (a) prevented: `Consume()` rejects `snapshot.consumed`/`m_consumed`; asserted (`a used token is rejected`). |
| Base Sequence advanced between acquisition and consume | (a) prevented: `Consume()` rejects the mismatch; asserted directly on the Acquirer and in the runtime branch. |
| `Acquire` returns `true` with a non-`COMPLETE` status | (c) defensive check added in the runtime (`snapshot.status != COMPLETE` → fail closed) even though the Acquirer cannot produce it. |
| SELL test passes because an earlier guard rejects the fixture | (c) not applicable: `port.send_count == 1` plus the recorded request Level/volume/flags prove the candidate reached the Adapter; the discard case asserts `send_count == 0` **and** `candidate_discarded_outside_bounds`. |
| SELL Bounds silently evaluated with Ask | (a) prevented and discriminated: the `4020.0` Bid / `4020.2` Ask case sends only if Bid is used. |
| Leading zero / empty Position Identifier, zero Ticket unless changed | (c) unchanged from the reviewed state. |
| Append failure (C-65) still retried rather than fail-closed | (d) intentional per SPEC §5.3 and not a CTO finding in this round; unchanged. |

### 12.7 Compile and repository evidence

Implementer compile (MetaEditor 64 via Wine, prefix `$HOME/wine-python-mt5`, `/inc:` = repository root). These are the only two programs that include `GridNormalEntryRuntime.mqh` (`grep -rl`):

| Program | Result |
|---|---|
| `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5` | `Result: 0 errors, 0 warnings, 17638 ms elapsed` (final content: 2316 lines, 23 tests) |
| `Experts/TGK/TGK_GridV1.mq5` | `Result: 0 errors, 0 warnings, 15729 ms elapsed` |

Three compile runs during this round each reported 0 errors / 0 warnings; the suite was recompiled once more after its final comment-only edit.

Repository state at handoff: the Product Owner's index still held the seven earlier paths (`A`/`M`); this round's edits were **unstaged** on top of it, and the Implementer performed no `git add`, `git restore`, reset, checkout, stash, commit or push. `git diff --check` → exit 0. `git diff --cached --check` still reported `test_grid_normal_entry_runtime.mq5:972: trailing whitespace` because the index held the earlier blob. After the Product Owner re-staged the remediation that line is gone; `git diff --cached --check` now reports only the CTO's own Markdown hard-break spaces in `CODE_REVIEW.md:3-6`, which the Implementer left untouched (§13).

### 12.8 Tests run / not run

**No MT5 suite was run by the Implementer in this round**, including the new C-64 and SELL cases. Compile PASS is not test evidence and is not CTO approval.

Product Owner must run, in this order:

1. `Experts/TGK/Tests/Grids/test_grid_normal_entry_runtime.mq5` — now 23 tests: C-58…C-63, three C-64 cases, C-65…C-70, C-71…C-73, C-75…C-78 (including the three SELL cases), C-81.
2. `test_grid_entry_execution`, `test_grid_entry_execution_pipeline`, `test_grid_level_runtime_coordinator`, `test_grid_open_position_reconciliation`, `test_grid_open_position_snapshot`, `test_grid_runtime_restoration` (unaffected by the runtime change, re-run as regression).
3. Full no-trade Grid Regression suite.

The Product Owner has since run these suites; see §13.

Then the CTO performs the focused re-review of §12.4 and decides CR-C2-01…04 closure, including acceptance of the C-64 reconciliation in §12.3.

## 13. Product Owner test verification after §12 remediation (2026-12-03)

Product Owner reports that **all affected Grid test files passed** on 2026-12-03 after the CR-C2-01…CR-C2-04 remediation. The Implementer did not run any MT5 suite and does not have per-file counts beyond that report; this section records the Product Owner's result, not an independent run.

| Gate | Result | Evidence source |
|---|---|---|
| Implementer compile gate (§12.7) | `0 errors, 0 warnings` for `test_grid_normal_entry_runtime.mq5` and `TGK_GridV1.mq5` | Implementer, MetaEditor 64 via Wine |
| Product Owner run, `test_grid_normal_entry_runtime.mq5` (23 tests, incl. the three C-64 cases and three SELL cases) | PASS (reported) | Product Owner |
| Product Owner run, `test_grid_entry_execution`, `test_grid_entry_execution_pipeline`, `test_grid_level_runtime_coordinator`, `test_grid_open_position_reconciliation`, `test_grid_open_position_snapshot`, `test_grid_runtime_restoration` | PASS (reported) | Product Owner |
| Product Owner run, full no-trade Grid Regression suite | PASS (reported) | Product Owner |

Because every suite passed, no production or test file was changed after §12. The only post-test edits are this section, the §12.1 status cells, the §12.7 repository-state note and `PROJECT_STATUS.md`.

Repository state after the Product Owner's re-stage (observed by the Implementer, read-only): all sixteen affected paths are staged and uncommitted; the index holds the current content, including the corrected line 972; no source/test path is unstaged. `git diff --check` → exit 0. `git diff --cached --check` reports only `CODE_REVIEW.md:3-6` — the CTO's own two-space Markdown hard breaks, left untouched. No commit or push was performed.

Closure state: CR-C2-01, CR-C2-02, CR-C2-03 and CR-C2-04 are implemented and Product-Owner verified. Formal closure remains the CTO's decision on `CODE_REVIEW.md` (focused re-review of §12.3/§12.4). This report does not claim CTO approval, and Trello Card #27 stays In Progress until CTO approval, the Documentation Consistency Gate and user confirmation.
