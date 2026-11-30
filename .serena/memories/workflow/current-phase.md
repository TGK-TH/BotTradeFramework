# Current Phase — TGK BotTradeFramework

Updated: 2026-11-30

## WP-06A status — DONE
- WP-06A implemented by Freebuff and formally DONE as of 2026-11-30.
- Product Owner reported all WP-06A tests PASS after CR-01 remediation, including A-27, affected persistence tests and full no-trade Grid Regression.
- Post-CR-01 MetaEditor compile: 7 affected MQL5 programs, each 0 errors / 0 warnings; earlier implementer sweep: 25 affected Grid programs, each 0 errors / 0 warnings. CTO did not run MetaEditor/MT5.
- CTO Formal Code Review APPROVED. Trello #19 Done. No commit/push.

## WP-06B status — CTO DESIGN / CONTRACT SIGN-OFF APPROVED (2026-11-30)
- Product Owner explicitly approved all four proposed terminal fill/no-fill behaviors. Recorded as D-06-07 in `Docs/EAs/Grid/WorkPackages/WP-06/WP-06_DECISIONS.md`.
- Normal accepted Request + terminal exact History Order + complete exact-order History with zero Deals => durable no-fill resolution; clear unresolved Request and return target to READY for later normal evaluation/retry.
- Terminal partial fill with valid positive Deals => accept actual filled volume only after durable evidence/finalization and stable Position snapshot confirms one Position Identifier and aggregate volume.
- Initial Entry no-fill => WAIT_INITIAL_ENTRY per D-06-03.
- Incomplete/contradictory evidence, active Order, missing/invalid Order Ticket, multiple Position IDs or overfill => Recovery Error; Entry Gate closed.
- Updated WP-06B SPEC.md, TEST_PLAN.md (B-01..B-21), DESIGN_REVIEW.md and WP-06_DECISIONS.md. Updated PROJECT_STATUS, Grid README/ROADMAP/architecture, WP-06 README/ARCHITECTURE and Trello #20. Parent Trello #17 must also retain D-06-07 note.
- Findings B-CR-01..B-MJ-07 are mandatory implementation requirements. Design sign-off does not authorize implementation.
- WP-06B Trello #20 remains In Progress for design/contract completion; implementation NOT AUTHORIZED.
- No Source Code changes; no MetaEditor/MT5 compile or runtime tests; no Commit/Push.

### WP-06B mandatory implementation contract highlights
1. Durable terminal/fill-set completion marker before Mapping; complete exact-order History scan + terminal Order; Position volume must equal aggregate Deal volume within Symbol volume-step precision.
2. Identical Deal evidence duplicate => no-op across live apply/replay/snapshot restore; same Ticket changed evidence => Recovery Error; unseen Deal after finalization => Recovery Error.
3. Deal Association v2 stores Request ID, exact Order Ticket, Deal Ticket, Position Identifier, Symbol, Magic, Deal Entry/Type, Volume, actual Price and Deal time. Journal schema v3 gates record type 7; STATE v1/v2 and legacy Deal v1 remain readable without fabricating missing fields.
4. Accepted unresolved Request requires positive persisted Order Ticket; ResultDeal is hint only; no heuristic correlation.
5. Active/nonterminal Order states including PARTIAL remain pending. Validate exact Order and all Deal evidence. Canceled partial fill accepted only after one Position ID and stable Position volume match aggregate. No-fill requires durable resolution after complete History.
6. OnTradeTransaction enqueue only; serialized OnTimer worker (1-second cadence proposal); queue 128, max32 new Deal evidence/cycle, max256 selected History records/window, max3 failed/incomplete full acquisition attempts. History enumeration uses HistoryDealsTotal + HistoryDealGetTicket and ticket-based property getters; no HistoryDealSelect inside enumeration.
7. WP-06B owns event intake, exact Order→Deal correlation, durable Deal evidence, finalization and read-only completed-fill projection. WP-06C owns stable Position snapshot, WP-05C reconciliation, Mapping and Initial Bootstrap. No Mapping from callback/Deal evidence alone.
8. Initial Intent projection must not invent normal Config Epoch; WP-06C owns D-06-03 semantics.
9. Tests B-01..B-21, all no-trade fake-port tests.

## Other WP-06 boundaries
- WP-06C–E implementation remains unauthorized and order remains WP-06A → B → C → D → E.
- WP-06D retry defaults (TP/reset max 3 attempts, one per serialized cycle) require explicit PO acceptance/revision before WP-06D implementation.
- D-06-02 Probe CLOSED; proves one BUY/one Deal and same-run recovery only. D-06-06 True Restart remains separate deferred research, TRUE_RESTART_RECOVERY=NOT_TESTED.
- Multi-Position Architecture #16 remains Product Backlog until after Tester validation and before Demo.
- No Trade Requests in Unit Tests. Strategy Tester trading runs require separate explicit PO approval. No Demo/Live. No commit/push without explicit request.