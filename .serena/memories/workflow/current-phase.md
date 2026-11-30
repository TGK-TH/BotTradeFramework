# Current TGK BotTradeFramework / Grid V1 Phase

Updated: 2026-11-30 — WP-06A–WP-06E Design Set finalized; implementation NOT authorized.

## Repository / Workflow
- Repository: /Users/tachagon/Documents/13_Trade/1_Bot/BotTradeFramework
- Branch: feature/grid-trading
- WP-05A/B/C complete and closed.
- User = Product Owner/QA; ChatGPT = CTO/Technical Lead; user chooses Codex or Freebuff.
- Design/planning can be parallel; implementation, user verification and CTO review remain sequential one card at a time.
- Before each implementation: fresh no-trade Grid Regression PASS and explicit Product Owner authorization.
- No commit/push unless explicitly requested. Preserve all staged/unstaged/untracked changes. Unit tests must not send Trade Requests.

## WP-06 Design Status — 2026-11-30
All child contracts and test plans finalized:
- WP-06A: canonical-first Production EA bootstrap/recovery; Fixed Lot schema migration only on safe empty instance; Lifecycle mirror mismatch fails closed; stable snapshot + WP-05C gate. Tests A-01..A-22 (22).
- WP-06B: bounded OnTradeTransaction enqueue; serialized exact DEAL_ORDER == persisted Order Ticket; versioned/idempotent Deal Associations; partial Deals only one Position Identifier and <= requested volume; bounded exact-order History fallback. Constants: queue 128 tickets, process 32 Deal records/cycle, maximum 256 records/window, 3 read attempts across cycles, 60-second pre-Order window, maximum unresolved age 24 hours; cap exceedance fails closed. Tests B-01..B-09 (9).
- WP-06C: typed pre-config INITIAL_ENTRY Intent; atomic Initial Bootstrap journal commit with actual/weighted Deal fill Anchor, canonical config/Fixed Lot, Config Epoch, geometry, Anchor mapping and ACTIVE; normal Candidate→Resolver→Policy→Adapter flow after commit. Tests C-01..C-22 (22).
- WP-06D: broker-side per-Position TP actual fill ± entry-time Step; verify modify result; CTO proposed max 3 TP/reset-close attempts (one per serialized cycle), persisted in Lifecycle orchestration metadata; protection/reset error blocks new entries without auto-close or forced rebuild. These retry defaults require explicit PO acceptance/revision before WP-06D implementation. Reason-free Full Close and retouch-before-reentry; exact-owned close/reconcile/reset. Tests D-01..D-18 (18).
- WP-06E: eight focused integrated Strategy Tester scenarios and reproducibility package; no profitability, Demo/Live or True Restart claim. Tests E-01..E-08 (8).

## Product Decisions / Boundaries
- D-06-01 TP approved.
- D-06-02 Minimal Strategy Tester Probe CLOSED on R-03; observed BUY/single-Deal and same-run recovery only. SELL, partial fill, true terminal restart and crash durability not proven.
- D-06-03 Initial Intent + atomic Bootstrap approved.
- D-06-04 canonical Reducer Snapshot/Journal config authority incl. Fixed Lot approved; Lifecycle owns orchestration metadata.
- D-06-05 exact Hedging Tester configuration and one Request : one Position Identifier must be verified in WP-06E; multiple IDs fail closed.
- D-06-06 genuine restart proof is deferred separate research; not a WP-06/WP-06E prerequisite.
- Multi-Position Architecture #16 stays Product Backlog until after Strategy Tester validation and before Demo.
- No Production implementation authorized; no Strategy Tester trade run authorized by this design work; no Demo/Live.

## Trello
- Parent #17 and child #19–#23 moved to Ready with final design descriptions.
- D-06-02 #24 remains Done.
- D-06-06 #25 explicitly marked Deferred Research in Product Backlog.
- Multi-Position Architecture #16 remains Product Backlog.

## Documents Updated
- Docs/EAs/Grid/README.md, ROADMAP.md, architecture.md
- Docs/EAs/Grid/WorkPackages/WP-06/README.md, ARCHITECTURE.md, WP-06_DECISIONS.md
- WP-06A–E/SPEC.md and TEST_PLAN.md
- D-06-02 Probe IMPLEMENTATION_REPORT.md status note
- PROJECT_STATUS.md
No .mq5/.mqh source implementation is authorized or changed by this design task. git diff --check passed; all 19 changed Markdown files had 0 broken local links; no compile/runtime tests were run. Current next step: PO selects and explicitly authorizes WP-06A after a fresh no-trade regression baseline PASS.