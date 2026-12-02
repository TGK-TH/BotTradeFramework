# WP-06C.2 Design Review — TGK BotTradeFramework
Updated: 2026-12-02
Status: DESIGN REVIEW COMPLETE; OQ-C2-01 approved by Product Owner. Implementation NOT AUTHORIZED.

## Authoritative documents
- Docs/EAs/Grid/WorkPackages/WP-06/WP-06C/WP-06C.2/SPEC.md
- Docs/EAs/Grid/WorkPackages/WP-06/WP-06C/WP-06C.2/TEST_PLAN.md
- Docs/EAs/Grid/WorkPackages/WP-06/WP-06C/WP-06C.2/DESIGN_REVIEW.md

## Product Owner decision OQ-C2-01 — APPROVED 2026-12-02
For normal Entry, if request-time executable quote passed canonical Bounds but completed-fill VWAP / POSITION_PRICE_OPEN slips outside:
- Allow exact Position Mapping if all exact Request/Deal/Position evidence is valid.
- Do not shift Anchor/Grid Geometry, widen Bounds or automatically close the Position.
- Suppress new Requests while current executable-side quote is outside Bounds.
- Continue safe evidence processing and Position reconciliation.
- D-06-09 remains specific to Initial Entry; it is not generalized to normal fills.

## Critical design rules
1. Exact current Request match mandatory: Request ID, Order Ticket, Request type, target kind/Level index, Config Epoch and context. Latest finalized projection may be stale.
2. Sequence: WP-06B finalization → complete/stable Position snapshot → durable POSITION_MAPPING + ACTIVE through Reducer → Coordinator hydration → fresh WP-05C snapshot/reconciliation/Gate release. WP-05C does not create Mapping.
3. Normal Level WAIT_ACTIVATION → READY durably recorded via existing LEVEL_STATE before Resolver/Policy/Adapter approval. Anchor activation handles canonical READY idempotently.
4. Capture deferred candidate before post-Mapping hydration; restore after Gate release only if still eligible/unmapped. Process-local only.
5. C.1 Bootstrap requires fresh WP-05C reconciliation before normal entries; initialize Entry Port/Adapter/Pipeline for canonical and post-Bootstrap startup.
6. Multiple owned Positions allowed; map exactly one Position matching current fill's Position Identifier.
7. Use persisted canonical config/Fixed Lot; BUY Bounds uses Ask, SELL uses Bid. Bounds block new Requests only; due evidence/reconciliation continues. TP/close belongs WP-06D.
8. One shared OnTick/OnTimer worker; OnTradeTransaction enqueue-only; quote identity time_msc + Bid + Ask.

## Test
- C-81 finalized to assert approved normal-fill slippage behavior.
- Supplemental cases C-58..C-81 in TEST_PLAN.

## Trello
- Card #27 remains In Progress for implementation readiness; description and PO decision comment updated 2026-12-02.
- Implementation remains NOT AUTHORIZED; separate explicit PO approval required.

## Git
- At start of review live status was clean despite Handoff claiming staged paths.
- After documentation-only updates, docs and Serena memory are unstaged/new untracked; no staged paths. No source/test files changed. Last git diff --check and cached check passed.
- No Commit/Push/Stage/Unstage or destructive Git commands.
