# WP-06C.2 Design Review — TGK BotTradeFramework
Updated: 2026-12-02
Status: CONDITIONAL; Product Owner decision OQ-C2-01 pending. Implementation NOT AUTHORIZED.

## Authoritative draft documents
- Docs/EAs/Grid/WorkPackages/WP-06/WP-06C/WP-06C.2/SPEC.md
- Docs/EAs/Grid/WorkPackages/WP-06/WP-06C/WP-06C.2/TEST_PLAN.md
- Docs/EAs/Grid/WorkPackages/WP-06/WP-06C/WP-06C.2/DESIGN_REVIEW.md

## Critical design rules
1. Exact current Request match is mandatory. TryGetCompletedFillProjection returns the latest finalized Request and can be stale while a newer Request remains unresolved. Compare exact Request ID, Order Ticket, Request type, target kind, Level index and Config Epoch.
2. Correct sequence: WP-06B finalization → complete/stable Position snapshot → durable POSITION_MAPPING + ACTIVE through Reducer → Coordinator hydration → fresh WP-05C snapshot/reconciliation/Gate release. WP-05C does not create Mapping.
3. Normal Level WAIT_ACTIVATION → READY must be durably recorded through existing LIFECYCLE_UPDATE / LEVEL_STATE before Resolver/Policy/Adapter can authorize a candidate. Add RecordLevelActivation; keep Engine behavior unchanged. Anchor activation must accept canonical READY as already durable.
4. Capture deferred candidate before post-Mapping Coordinator hydration; restore after Gate release only if still eligible/unmapped. It remains process-local and may be lost on true terminal restart.
5. C.1 Bootstrap requires fresh WP-05C reconciliation before normal entries. Initialize normal Entry Port/Adapter/Pipeline for both canonical startup and post-Bootstrap transition.
6. Multiple existing owned Positions are normal; locate exactly one Position matching current fill's Position Identifier. Never require OwnedCount == 1 or adopt another Instance/foreign Position.
7. Use persisted canonical config and Fixed Lot; BUY Bounds check uses Ask, SELL uses Bid. Bounds block new Requests only; due evidence/reconciliation continues. TP/close belongs WP-06D.
8. One shared OnTick/OnTimer worker; OnTradeTransaction enqueue-only; deduplicate quote by time_msc + Bid + Ask.

## Open Product Owner decision
OQ-C2-01: For normal Entry, if request-time executable quote was inside canonical Bounds but actual completed-fill VWAP / POSITION_PRICE_OPEN slips outside, CTO recommends allow exact Mapping, do not shift geometry or auto-close, and continue blocking new requests while current quote is outside. Await explicit PO confirmation.

## Trello
Card #27 remains In Progress / design-planning only. Description and comment updated 2026-12-02. Implementation authorization not granted.

## Git
At start of review, live status was clean despite prior Handoff claiming staged/unstaged changes. After documentation-only updates, docs are unstaged/new untracked; no staged changes. No source/test files edited, no Commit/Push/Stage/Unstage or destructive Git commands.
