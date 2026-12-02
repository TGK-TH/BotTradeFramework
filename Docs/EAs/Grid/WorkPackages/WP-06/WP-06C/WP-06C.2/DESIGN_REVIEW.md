# WP-06C.2 — CTO Design Review

**Review started:** 2026-12-02  
**Status:** CONDITIONAL — findings documented; Product Owner decision OQ-C2-01 pending.  
**Implementation authorization:** NOT GRANTED.  
**Implementer:** Not selected for this card.

## 1. Review scope and evidence

Reviewed WP-06C shared SPEC/TEST_PLAN/DESIGN_REVIEW, WP-06C.1 SPEC and handoff, WP-06B SPEC/TEST_PLAN, Trello Card #27, and production source paths:

- Experts/TGK/TGK_GridV1.mq5
- Include/BotTrade/Grid/GridEntryDealCorrelation.mqh
- Include/BotTrade/Grid/GridEntryMappingReducer.mqh
- Include/BotTrade/Grid/GridEntryExecutionAdapter.mqh
- Include/BotTrade/Grid/GridEntryExecutionPipeline.mqh
- Include/BotTrade/Grid/GridLevelEngine.mqh
- Include/BotTrade/Grid/GridLevelRuntimeCoordinator.mqh
- Include/BotTrade/Grid/GridOpenPositionSnapshot.mqh
- Include/BotTrade/Grid/GridOpenPositionReconciliation.mqh
- Include/BotTrade/Grid/GridInitialEntryRuntime.mqh
- Include/BotTrade/Grid/GridBootstrapRecovery.mqh

No MQL5 source/test files were edited. No MetaEditor compile, MT5 runtime test, Strategy Tester, Demo or Live trade was run.

## 2. Findings

### DR-C2-01 — WP-05C / Mapping order is inconsistent across documents
**Severity: P1 — must correct before implementation**

- WP-06C.2 card and current WP-06C Design Review specify: exact stable Position evidence → durable POSITION_MAPPING + ACTIVE → Coordinator hydration → fresh WP-05C reconciliation/Gate release.
- WP-06B TEST_PLAN B-21 and WP-06B Design Review describe WP-05C reconciliation before WP-06C Mapping.
- WP-05C CTGKGridOpenPositionReconciliation performs snapshot diff, canonical projection hydration and Gate release; it does not create Mapping.
- B-21 test source verifies finalization before Mapping, but does not exercise a real WP-05C reconciliation or stable Position Acquirer sequence.

**Disposition:** correct WP-06B B-21 documentation and shared WP-06C wording. Keep WP-06B implementation/test source unchanged because WP-06B is closed. C.2 Mapping sequence is authoritative.

### DR-C2-02 — Completed-fill projection can be stale for the current Request
**Severity: P1 — must guard**

TryGetCompletedFillProjection returns the latest finalized Request in durable history. While a newer Request is unresolved, it may still be the previous Request's projection.

**Disposition:** compare exact Request ID, Order Ticket, Request type, target kind, Level index and Config Epoch against TryGetUnresolvedRequest before Mapping. A finalized projection alone never authorizes Mapping. For no-fill, compare its Request ID to Coordinator's exact pending Request ID.

### DR-C2-03 — Normal Level activation has no durable Production Adapter path
**Severity: P1 — must implement inside C.2**

GridLevelEngine::UpdateActivationStates changes normal Level state WAIT_ACTIVATION → READY. The production Adapter has RecordAnchorActivation but no normal-Level equivalent. Resolver/Policy compare Coordinator state with canonical Reducer state, so a Level becoming READY only in memory may be rejected while Reducer still says WAIT_ACTIVATION.

**Disposition:** add narrow RecordLevelActivation using existing LIFECYCLE_UPDATE / LEVEL_STATE and Reducer ApplyLevelState. Append/flush/apply before Candidate → Resolver → Policy → Adapter. Already-canonical READY is a no-op. If required activation persistence fails, send no candidate and enter Recovery Required. Keep Engine selection/activation behavior unchanged.

Anchor activation retains RecordAnchorActivation, with an idempotent already-canonical READY path to avoid false conflict/duplicate append.

### DR-C2-04 — WP-05C hydration clears the process-local deferred candidate
**Severity: P1 — must preserve same-process behavior**

CTGKGridLevelRuntimeCoordinator::HydrateRuntimeState rebuilds runtime state and clears deferred-candidate fields. C.2 must hydrate after Mapping before WP-05C Gate release; without explicit capture/restore, a deferred candidate retained during the unresolved Request is lost.

**Disposition:** add validated capture/restore APIs. Capture before hydration; restore only after Gate release, Request resolution and eligibility revalidation. Offer no earlier than next new tick. Deferred candidate remains process-local; true restart may discard it and wait for fresh crossing.

### DR-C2-05 — C.1 Bootstrap-to-normal-runtime handoff is incomplete
**Severity: P1 — must wire**

C.1 deliberately leaves Coordinator pending WP-05C reconciliation after Initial Bootstrap. C.2 must perform fresh reconciliation, switch off Initial Entry runtime and enable normal runtime only after Gate release. Production Entry Port/Adapter/Pipeline must also initialize for an already-canonical Grid startup, not only a fresh Initial Entry path.

**Disposition:** include canonical-startup and fresh-post-Bootstrap startup in C.2 wiring/tests. Reuse committed Snapshot Storage and ports.

### DR-C2-06 — Normal Mapping must support an account with existing Grid Positions
**Severity: P1 — validation requirement**

C.1 Bootstrap is a one-Position case. A normal Grid may already have several mapped Positions. C.2 must locate exactly one Position matching the current finalized Deal Position Identifier, not require OwnedCount == 1. Existing Positions remain tied to canonical Mappings; any owned orphan/ambiguity fails closed through shared validator/WP-05C.

**Disposition:** add explicit multi-owned-Position coverage. Never adopt other Symbol/Magic/Instance Positions.

### DR-C2-07 — Canonical configuration and Bounds must gate every normal Request
**Severity: P1 — validation requirement**

Normal execution uses persisted canonical Mode/Bounds/Step/Config Epoch and Fixed Lot, not changed chart Inputs. Executable-side quote is Ask for BUY and Bid for SELL. Outside inclusive Bounds suppresses new Requests but must not short-circuit due WP-06B evidence processing or WP-05C reconciliation.

**Disposition:** check Bounds immediately before Adapter execution. Discard/resolve an offered candidate without sending a Request. TP/close execution remains WP-06D; C.2 must not invent it.

### DR-C2-08 — OnTick and OnTimer need one quote identity and one worker
**Severity: P1 — runtime ordering**

C.2 calls one shared serialized worker from OnTick and OnTimer; OnTradeTransaction remains enqueue-only. Use time_msc + Bid + Ask as quote identity. Timer may process evidence without a new tick, but cannot evaluate the same quote twice.

### DR-C2-09 — B-21 test documentation overstates its coverage
**Severity: P2 — documentation correction**

B-21 test EA does not run WP-05C Acquirer/Reconciliation. It proves Mapping before finalization is rejected and finalized evidence is available before Mapping handoff. Test Plan must not claim WP-05C-before-Mapping sequencing.

**Disposition:** correct B-21 description. Actual stable-snapshot/Mapping/WP-05C order acceptance belongs to C.2 C-38/C-41 and this C.2 Test Plan.

## 3. Proposed runtime contract

1. One shared OnTick/OnTimer worker; callback remains enqueue-only.
2. WP-06B bounded Deal processing.
3. Exact current Request ↔ completed-fill projection match.
4. Complete/stable Position snapshot: exact Identifier/Ticket/Symbol/Magic/volume and POSITION_PRICE_OPEN vs Deal VWAP within one tick.
5. Append/flush existing POSITION_MAPPING.
6. Reducer ApplyCommittedRecord → ApplyPositionMapping atomically creates Mapping + ACTIVE and resolves Request.
7. Canonical Coordinator hydration.
8. Fresh WP-05C snapshot, reconciliation and explicit Gate release.
9. Deferred candidate restoration, if still eligible.
10. On a new tick only: persist normal-Level activation as required, check Bounds, then at most one existing-pipeline candidate.

No candidate during Deal backlog, unresolved Request, Mapping, recovery or pending Gate.

## 4. Product Owner question

### OQ-C2-01 — Normal Entry fill slippage outside Bounds

**CTO recommendation:** if executable-side quote was inside canonical Bounds when the normal Request was sent, allow exact finalized Deal/Position Mapping even if completed-fill VWAP is outside Bounds. A normal fill does not redefine Anchor/geometry; do not shift Bounds or automatically close the Position. Suppress subsequent new Requests while executable quote is outside Bounds, while continuing safe reconciliation.

This does not silently extend D-06-09's Initial Anchor Bootstrap failure rule to normal Grid Levels. Explicit PO confirmation is required because this determines normal-fill slippage behavior.

**Status:** awaiting PO decision.

## 5. Git / repository observation

Handoff states 13 paths remain staged, with additional unstaged documentation and untracked CODE_REVIEW.md. Live Serena shell check during this review instead reported:

- Repository: /Users/tachagon/Documents/13_Trade/1_Bot/BotTradeFramework
- Branch: feature/grid-trading
- HEAD: 1cbc308c91d673a31a7f39a2aff022281a9b5ad7
- git status --porcelain=v2 --branch: branch header only; no staged/unstaged/untracked paths
- git diff --stat and git diff --cached --stat: empty
- git diff --check and git diff --cached --check: pass

This differs from the handoff. No Commit/Push/Stage/Unstage/Reset/Checkout/Restore/Clean/Stash operation was performed. Documentation updates for this review create new unstaged changes; no existing user changes were found by the live status check.

## 6. Disposition / next gate

- WP-06C.1 remains DONE / CTO APPROVED.
- WP-06C.2 Design Review is CONDITIONAL pending OQ-C2-01.
- WP-06C.2 Implementation remains NOT AUTHORIZED.
- No Implementer selected; no source/test implementation; no Compile/Run; no Commit/Push.
- After PO resolves OQ-C2-01, CTO finalizes C.2 SPEC/TEST_PLAN and parent WP-06C documents, Trello #27 and Serena Memory. Product Owner must then separately authorize implementation.
