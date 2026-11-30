# Current TGK BotTradeFramework / Grid V1 Phase

Updated: 2026-11-30 — WP-06A implementation authorized and started.

## Repository / Workflow
- Repository: /Users/tachagon/Documents/13_Trade/1_Bot/BotTradeFramework
- Branch: feature/grid-trading
- WP-05A/B/C complete and closed.
- User = Product Owner/QA; ChatGPT = CTO/Technical Lead; user chooses Codex or Freebuff.
- Design/planning can be parallel; implementation, user verification and CTO review remain sequential, one card at a time.
- No commit/push unless explicitly requested. Preserve all staged/unstaged/untracked changes. Unit tests must not send Trade Requests.
- Freebuff is the user-selected implementer for WP-06A only; do not infer Freebuff is selected for later WPs.

## Fresh Baseline and Authorization
- On 2026-11-30, user reported all current no-trade Grid Regression tests passed. Treat as fresh pre-change baseline for WP-06A.
- Product Owner explicitly authorized WP-06A implementation on 2026-11-30 and selected Freebuff.
- WP-06A Trello #19 moved Ready -> In Progress: https://trello.com/c/3mG6BCRO/19-wp-06a-production-ea-bootstrap-recovery-gate
- Durable handoff: `Docs/EAs/Grid/WorkPackages/WP-06/WP-06A/IMPLEMENTATION_TASK.md`
- Scope sources: WP-06A/SPEC.md and TEST_PLAN.md. Freebuff must not use Serena MCP and must work from repository files only.
- No WP-06A source implementation or test result is claimed yet. Freebuff must compile changed MQL5 programs to 0 errors/0 warnings; user runs MT5 tests and reports results. CTO review only after user reports PASS.

## WP-06 Design Set
- WP-06A: canonical-first Production EA bootstrap/recovery; Fixed Lot schema migration only on safe empty instance; Lifecycle mirror mismatch fails closed; stable snapshot + WP-05C gate. Tests A-01..A-22 (22).
- WP-06B: bounded OnTradeTransaction enqueue; serialized exact DEAL_ORDER == persisted Order Ticket; versioned/idempotent Deal Associations; partial Deals only one Position Identifier and <= requested volume; bounded exact-order History fallback. Tests B-01..B-09 (9).
- WP-06C: typed pre-config INITIAL_ENTRY Intent; atomic Initial Bootstrap journal commit with actual/weighted Deal fill Anchor, canonical config/Fixed Lot, Config Epoch, geometry, Anchor mapping and ACTIVE. Tests C-01..C-22 (22).
- WP-06D: broker-side per-Position TP actual fill ± entry-time Step; verify modify result; CTO proposed max 3 TP/reset-close attempts (one per serialized cycle), persisted in Lifecycle orchestration metadata; protection/reset error blocks new entries without auto-close or forced rebuild. These retry defaults require explicit PO acceptance/revision before WP-06D implementation. Tests D-01..D-18 (18).
- WP-06E: eight focused integrated Strategy Tester scenarios and reproducibility package; no profitability, Demo/Live or True Restart claim. Tests E-01..E-08 (8).

## Product Decisions / Boundaries
- D-06-01 TP approved.
- D-06-02 Minimal Strategy Tester Probe CLOSED on R-03; observed BUY/single-Deal and same-run recovery only. SELL, partial fill, true terminal restart and crash durability not proven.
- D-06-03 Initial Intent + atomic Bootstrap approved.
- D-06-04 canonical Reducer Snapshot/Journal config authority incl. Fixed Lot approved; Lifecycle owns orchestration metadata.
- D-06-05 exact Hedging Tester configuration and one Request : one Position Identifier must be verified in WP-06E; multiple IDs fail closed.
- D-06-06 genuine restart proof is deferred separate research; not a WP-06/WP-06E prerequisite.
- Multi-Position Architecture #16 stays Product Backlog until after Strategy Tester validation and before Demo.
- WP-06B–E implementation is not authorized. Stop after WP-06A for user verification and CTO review; request separate PO authorization before WP-06B.
- No Production implementation may send Trade Requests during WP-06A. No Strategy Tester trading run authorized by this WP. No Demo/Live.

## Documents
WP-06A handoff and status are recorded in SPEC.md, TEST_PLAN.md, IMPLEMENTATION_TASK.md, PROJECT_STATUS.md and Trello #19.
