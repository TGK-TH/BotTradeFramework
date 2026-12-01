# Current Phase — TGK BotTradeFramework
Updated: 2026-12-01

## WP-06A — DONE
- CTO Formal Code Review APPROVED; Trello #19 Done.
- Product Owner-reported Compile/Runtime PASS after CR-01 remediation.
- No commit/push.

## WP-06B — DONE; CTO FORMAL CODE REVIEW APPROVED (2026-12-01)
- Product Owner reports all current Grid test files PASS on final CR-06 source, including B-28 tampered STATE v4 Snapshot rejection and full no-trade Grid Regression.
- CR-01..CR-06 accepted. Final MetaEditor compile: 11 affected programs, each 0 errors / 0 warnings.
- Trello #20 Done; docs and project status updated. No commit/push.
- Scope limitation: no True Terminal Restart/power-loss proof, Strategy Tester trading execution, Demo or Live validation claim.

## WP-06C — DESIGN / PLANNING IN PROGRESS; IMPLEMENTATION NOT AUTHORIZED
- Product Owner authorized WP-06C Design/Planning on 2026-12-01 only.
- D-06-08 PO-approved: Initial Intent durably captures immutable request-time Symbol, Instance ID, Magic, Mode, Upper/Lower Bounds, Grid Step and Fixed Lot before Trade Request. Preserve snapshot across EA reinitialization/restart while unresolved. Durable no-fill discards that attempt; later retry captures then-current validated Inputs. Fill bootstraps only from captured config; different current Inputs become pending after Bootstrap.
- D-06-09 PO-approved (2026-12-01): if actual Initial completed-fill Deal VWAP is outside immutable request-time Bounds due to slippage, enter Recovery Error (Fail Closed); preserve Deal/Position evidence; do not shift/widen Bounds, fabricate geometry, promote an out-of-Bounds Anchor, or automatically close the Position; keep Entry Gate closed pending explicit recovery. OQ-06C-01 resolved; Test C-49 now asserts this behavior.
- D-06-10 PO-approved (2026-12-01): Automatic Mapping remains default. Owned orphan/ambiguous/conflicting Position => Recovery Mode / Recovery Error, preserve evidence, Entry Gate closed. Architecture retains a future Manual Mapping resolver seam for a Position proven to belong to this exact Instance; UI/manual workflow deferred. No Foreign/other-Instance/manual-unowned adoption. Manual proposals pass shared ownership, durable Request/Order/Deal evidence, Identifier/Ticket, volume, POSITION_PRICE_OPEN vs Deal VWAP, target validity, uniqueness/conflict and fresh stable-snapshot checks, revalidated at commit. User confirmation commits through the same canonical POSITION_MAPPING Journal/Reducer path with append/flush, idempotent replay and audit; Entry Gate reopens only after WP-05C fresh-snapshot reconciliation. C-50..C-57 added as future compatibility tests; no UI implementation authorized.
- CTO split planning into Trello #26 WP-06C.1 Initial Entry & Atomic Bootstrap and #27 WP-06C.2 Normal Entry Runtime & Position Mapping, under parent #21. Design may proceed in parallel; implementation order C.1 then C.2, one card at a time.
- Reuse WP-05C stable snapshot/reconciliation; it does not create Position Mapping. WP-06C must implement missing mapping orchestration using existing Reducer ApplyPositionMapping.
- WP-06C must add POSITION_PRICE_OPEN to Stable Position Snapshot and compare against WP-06B Deal VWAP within one tick.
- Fresh persistence needs an empty pre-configuration Snapshot manifest before first Initial Intent. Startup Recovery needs Config Epoch 0 classification for empty/pending/no-fill/fill states.
- Proposed Production Snapshot Storage envelope schema v2 (v1 backward reader; record types 8/9 only under v2), typed Initial Intent v4 and Reducer STATE payload v5; separate legacy GridEntryMappingStorage adapter is schema v3 and may need v4 if retained in test surface. No source/schema has been changed.
- A restored Initial Intent without a durable Execution Result has an ambiguous send outcome; Recovery Error and never automatically resubmit. Continue only with a durable accepted result and positive exact Order Ticket.
- Design docs: Docs/EAs/Grid/WorkPackages/WP-06/WP-06C/SPEC.md, TEST_PLAN.md, DESIGN_REVIEW.md; WP-06 README/ARCHITECTURE/decisions, Grid ROADMAP/README/architecture/Testing, PROJECT_STATUS and Serena current-phase memory updated.
- No MQL5 source/test edits, no Compile/Runtime claims, no Trade Requests, no Strategy Tester trading, no Demo/Live, no Commit/Push.

## WP-06D / WP-06E
- Not authorized. WP-06D retry defaults (TP/reset max 3 attempts, one per serialized cycle) need explicit PO acceptance/revision before implementation.
- WP-06E Strategy Tester E2E requires separate scope/authorization.
- D-06-02 probe closed; only BUY one Request/one Deal and same-run recovery proved. SELL, partial fills and True Terminal Restart not proved. D-06-06 remains deferred research.
- Multi-Position Architecture Trello #16 remains Product Backlog until after Tester validation and before Demo.
