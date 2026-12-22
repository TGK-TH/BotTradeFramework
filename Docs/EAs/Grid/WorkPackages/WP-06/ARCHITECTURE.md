# WP-06 — Production EA Integration Architecture

สถานะ: WP-06A/B/C.1/C.2 DONE; CTO Formal Code Reviews APPROVED through WP-06C.2 (2026-12-03). WP-06D implementation authorized by Product Owner on 2026-12-03 after reported fresh no-trade Grid Regression PASS; await user selection of Implementer (Codex, Freebuff, Claude Code, Antigravity). WP-06E remains unauthorized.
อัปเดต: 2026-12-03

## 1. Runtime Composition
```text
Grid V1 EA (.mq5)
  ├─ Inputs / Symbol Contract Validator
  ├─ Grid Identity / Magic
  ├─ Canonical Mapping Snapshot Storage + Reducer
  ├─ Lifecycle / Runtime Orchestrator (metadata only)
  ├─ Runtime Restoration + Stable Open Position Acquirer
  ├─ WP-05C Position Reconciliation
  ├─ Trade Event Intake + Exact Order/Deal Correlator
  ├─ Initial Bootstrap Coordinator
  ├─ Level Engine / Runtime Coordinator
  ├─ Entry Resolver / Policy / Adapter Pipeline
  ├─ Position TP Manager + Reset/Close Adapter
  └─ Strategy Tester Telemetry / Diagnostics
```
EA owns event serialization and orchestration. Reducer remains the sole canonical trading-state authority. No component may independently publish competing trading state.

## 2. Initialization / Recovery
1. Validate chart Symbol and Inputs (Mode, Bounds, Step, Fixed Lot) and Symbol execution constraints.
2. Initialize system-managed Instance Identity/Magic.
3. Recover canonical Mapping Snapshot + Journal; validate schema, checksum, sequence and identity.
4. For a persisted legacy canonical Grid state missing Fixed Lot, apply the WP-06A-owned D-06-04 migration: append + flush a dedicated FIXED_LOT_MIGRATION record, then publish the canonical projection. Require a complete/stable snapshot proving no owned Position and no unresolved Request. Fresh instances defer Fixed Lot persistence to WP-06C Initial Bootstrap.
5. Restore Lifecycle orchestration metadata; compare all duplicate legacy mirrors to canonical projection. Mismatch => Recovery Error.
6. Hydrate runtime from canonical projection only.
7. Initialize bounded event intake and exact-order history processor.
8. Resolve any accepted unresolved Request; persist every valid Deal Association before Position reconciliation.
9. Acquire complete/stable full-account Position snapshot; filter exact Symbol + Magic; run WP-05C.
10. Release restored-instance gate only after reconciliation. Fresh empty instance enters WAIT_INITIAL_ENTRY.
No Trade Request occurs during OnInit/OnDeinit.

## 3. Serialized Event Loop
### OnTradeTransaction
- For relevant DEAL_ADD: enqueue exact 64-bit Deal Ticket plus callback Order hint in preallocated bounded buffers.
- Primary callback queue capacity is 128; a secondary overflow evidence buffer retains the next 128 events. Callback performs no History scan, Reducer mutation, Journal write, Mapping, Position scan, allocation or trade request.
- When both buffers are full and another callback cannot be retained, mark overflow unrecoverable; the serialized worker enters Recovery Error without clearing either buffer.

### Serialized processing (outside callback)
1. Process every retained event from both buffers. Resolve actual `DEAL_ORDER` from exact Deal Ticket; callback Order hint is never authoritative. Events for another Order must match its finalized Request and complete retained Deal evidence, even while a different Request is unresolved or no Request is unresolved.
2. Correlate current Request Deals only by exact `DEAL_ORDER == persisted Order Ticket`.
3. Validate Request ID, Order/Deal tickets, Deal Entry/direction, Symbol, Magic, Position Identifier, positive volume and actual Deal Price.
4. Aggregate partial Deals only for one Position Identifier and not above Requested Volume.
5. Persist versioned Deal Associations idempotently. Identical replay is no-op; conflict is Recovery Error.
6. Acquire complete/stable Position snapshot and call WP-05C only after durable Deal evidence.
7. Manage existing owned Positions (TP protection / reset / close).
8. Evaluate current quote and at most one new candidate only when all gates are open and quote is within Bounds.
No new Entry while an earlier Request is unresolved.

## 4. Initial and Normal Entry
### Initial
- Fresh empty instance waits until executable-side quote is within inclusive Bounds.
- Persist typed INITIAL_ENTRY Intent before request; no fake Anchor/Level/Config Epoch.
- WP-06B exact-order correlates Deal(s); confirm one Position Identifier and stable live Position.
- Anchor uses actual Deal price or volume-weighted partial Deal prices; compare with Position average open price within one tick.
- Append one compound Initial Bootstrap journal record: canonical config incl. Fixed Lot, Anchor, Config Epoch, geometry, Anchor mapping and ACTIVE.
- Append/flush before in-memory publication; any uncertainty keeps gate closed.
- Only after durable Bootstrap may normal candidate processing start.

### Normal
- Coordinator UpdatePrice → Candidate → Resolver → Policy → Entry Adapter.
- Intent is durable before request. Accepted/PLACED is not Fill.
- Exact Deal Association durable + stable Position snapshot + WP-05C are required before Mapping/ACTIVE.
- At most one candidate per price check; existing candidate priority/activation/retrace rules are unchanged.

## 5. Position Management / Reset
- TP is broker-side per Position: BUY actual fill + entry-time Step; SELL actual fill − entry-time Step. Anchor and normal Positions included.
- TP modify result must be verified by fresh Position selection. Failed/uncertain protection retains mapping, blocks new entries, retries at most 3 times (one per serialized cycle), with per-Identifier retry status persisted in Lifecycle orchestration metadata; exhaustion exposes POSITION_PROTECTION_ERROR. No auto-close. These retry limits are CTO defaults pending PO acceptance before WP-06D implementation.
- Existing TP is not rewritten by GridStep Input change.
- TP close reason is not read. Full Close requires Position Identifier absent from complete/stable snapshot. Level/quote contract must enforce retouch/cross of original Entry Level before re-entry.
- Partial Close remains ACTIVE while volume > 0.
- Reset begins only from CLOSE_REQUIRED. Revalidate each owned Position before close. After each attempt, stable snapshot/reconciliation decides whether it remains; never infer close from request return.
- Do not issue duplicate close while prior outcome is unresolved. Reset commit only after all owned mappings cleared and stable snapshot proves flat.
- Mode reset: commit new Mode and wait for first new fill to establish Anchor.
- GridStep reset: commit new Step and rebuild geometry around same Anchor after flat proof.
- Management continues outside Bounds; new entries do not.

## 6. Failure / Safety
Any invalid identity/config, storage fault, incomplete History, event overflow, conflicting Deal evidence, unstable snapshot, orphan owned Position, unsupported multiple Position Identifiers or protection failure closes new-entry gate. Do not adopt foreign Positions or guess mapping. Existing exposure must remain observable; only perform safe verified management. OnDeinit never closes positions or deletes committed state.

## 7. Manual Mapping Recovery Seam (D-06-10)
- Automatic Mapping remains the default. An owned orphan, ambiguous association or conflict enters Recovery Mode / Recovery Error, preserves evidence and keeps the Entry Gate closed.
- Architecture must permit a future user-assisted Manual Mapping resolver to propose an association for a Position proven to belong to the exact Grid Instance; UI/Recovery Tool is deferred.
- Automatic and future Manual decisions share the same strict validator and canonical `POSITION_MAPPING` journal/Reducer commit path. Manual selection cannot bypass exact Symbol/Magic/Instance ownership, durable Request→Order→Deal evidence, Position Identifier/Ticket, volume, Position open-price vs Deal VWAP, target validity, uniqueness/conflict checks or fresh stable snapshot validation.
- Revalidate immediately before commit; reject stale/ambiguous/unproven candidates. User confirmation is not permission to adopt Foreign, other-Instance or manually opened/unowned Positions.
- Append/flush and idempotent replay remain mandatory. Entry Gate reopens only after durable Mapping and WP-05C fresh-snapshot reconciliation. No separate mapping database or direct in-memory mutation.

## 9. Required Telemetry
Instance ID, Symbol, Magic, lifecycle/gate state, Config Epoch, Request ID/type, Order/Deal Ticket (exact 64-bit), Position Identifier, Deal volume/price, candidate target, snapshot generation/base sequence, TP target/verification/retry state, reset state and explicit failure reason. Never convert identifiers through floating point.

## 10. Decision Status
- D-06-01 TP behavior: Product Owner approved; WP-06D specifies verification/failure/retry.
- D-06-02 Probe: CLOSED based on R-03, limited to observed BUY/single Deal and same-run recovery. Not SELL/partial-fill/True Restart proof.
- D-06-03 Initial Intent + atomic Initial Bootstrap: Product Owner approved.
- D-06-04 canonical config authority + Fixed Lot persistence/migration: Product Owner approved; WP-06A owns the schema amendment, dedicated migration record, Reducer projection and Snapshot compatibility. Migration preserves Config Epoch; WP-06C consumes the resulting canonical Fixed Lot API and may extend storage only for D-06-03.
- D-06-05 exact Hedging Tester execution contract: WP-06E verifies the declared configuration; multiple Position IDs per Request stops acceptance.
- D-06-06 genuine EA/Terminal restart proof: separate research/validation card, not WP-06E claim or implementation prerequisite.
- D-06-10 Manual Mapping recovery capability: Product Owner approved 2026-12-01; Automatic Mapping first, future Manual resolver seam for provably owned Positions only, same validation and canonical durable Mapping path, UI deferred.
- WP-06A/B are Done. WP-06B CR-01..CR-06 accepted; PO reports all current Grid tests PASS; 11 affected programs compile 0 errors/0 warnings; CTO Formal Code Review APPROVED (2026-12-01). WP-06C.1 implementation authorized 2026-12-01 after the PO-reported full no-trade Grid Regression PASS following WP-06B CR-06; WP-06C.2 remains unauthorized. WP-06D/E remain unauthorized and require separate approval.
