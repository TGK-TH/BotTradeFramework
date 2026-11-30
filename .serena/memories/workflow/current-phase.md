# Current Phase — TGK BotTradeFramework

Updated: 2026-11-30

## WP-06A status — DONE
- WP-05A/B/C are closed. PO reported fresh no-trade Grid Regression baseline PASS immediately before WP-06A implementation.
- WP-06A implemented by Freebuff and is formally DONE as of 2026-11-30. PO reported all WP-06A tests PASS after CR-01 remediation, including A-27, affected persistence tests and full no-trade Grid Regression.
- Post-CR-01 MetaEditor compile evidence: 7 directly/transitively affected MQL5 programs, each 0 errors / 0 warnings. Earlier implementer compile sweep: 25 affected Grid programs, each 0 errors / 0 warnings. CTO did not run MetaEditor/MT5.
- CTO Formal Code Review APPROVED. No Critical/Major findings remain. Static Trade API scan and diff checks passed. See `Docs/EAs/Grid/WorkPackages/WP-06/WP-06A/CODE_REVIEW.md` and `IMPLEMENTATION_REPORT.md`.
- Trello card #19 is in Done. No commit/push.

## Implemented WP-06A canonical schema contract
- Add enum TGK_GRID_MAPPING_RECORD_FIXED_LOT_MIGRATION=6 without renumbering 1–5; journal writer schema 2, readers accept v1/v2; record type 6 only in v2.
- Migration payload v1: v1|FIXED_LOT_MIGRATION|instance_id|symbol|magic|source_config_epoch|migration_key|fixed_lot. Migration key deterministic from canonical identity + source Config Epoch + migration schema version.
- Reducer projection includes Fixed Lot, explicit presence and fixed_lot_migration_key. STATE Snapshot v2 retains 18 original header fields and appends has_fixed_lot|fixed_lot|fixed_lot_migration_key; legacy STATE v1 (18 fields) remains readable.
- Other typed payloads remain v1; do not globally bump TGK_GRID_MAPPING_PAYLOAD_VERSION.
- Migration append+flush before in-memory publication; identical replay no-op; conflicts fail closed. Migration preserves Config Epoch.
- CR-01 fix: restore parses immutable source epoch from migration key and accepts 0 < source_epoch <= current Config Epoch; first-time migration still requires source epoch == current. Older-source replay is idempotent only for exact existing key + lot; conflict fails closed. A-27 tests epoch 1 migration → committed reset epoch 2 → snapshot rotation/restart → duplicate/conflict.
- Migration only for persisted legacy state after complete/stable full-account Position snapshot proves no owned live Position and canonical recovery proves no unresolved Request. Fresh instance does not fabricate config/migration; Fixed Lot remains pending for WP-06C Initial Bootstrap.
- WP-06C consumes WP-06A Fixed Lot API and may extend Reducer/Storage only for D-06-03 Initial Intent/Bootstrap.

## Current WP-06 status / next step
- WP-06A: DONE.
- WP-06B: next planning item; SPEC/TEST_PLAN design finalized and Trello #20 is in Ready. Implementation NOT AUTHORIZED; must wait for explicit PO authorization.
- WP-06C–E: design finalized but implementation unauthorized.
- Implementation order remains WP-06A → WP-06B → WP-06C → WP-06D → WP-06E; planning can be parallel, implementation/user verification/CTO review sequential one WP at a time.
- WP-06D retry defaults (TP/reset maximum 3 attempts, one per serialized cycle) remain CTO proposals and require explicit PO acceptance/revision before WP-06D implementation.
- D-06-02 Probe CLOSED: R-03 proves one BUY request/one Deal and same-run recovery only. SELL, partial fills, True Terminal Restart and crash durability remain unproven.
- D-06-06 True EA/Terminal Restart Recovery Proof remains separate deferred research, not WP-06 blocker; TRUE_RESTART_RECOVERY=NOT_TESTED.
- Multi-Position Architecture card #16 remains Product Backlog until after Tester validation and before broker Demo.
- No Trade Requests in Unit Tests. Strategy Tester trading runs require separate explicit PO approval. No Demo/Live authorization. No commit/push without explicit request.

## Documentation Sync (2026-11-30)
- Project status, Grid roadmap/readme/architecture/testing guide, WP-06 overview/architecture/decisions and Trello parent #17 synchronized to WP-06A Done / WP-06B next planning and unauthorized.
- Grid test directory verified at 25 .mq5 files. WP-06A bootstrap test EA covers A-01..A-27.
- Documentation-only sync does not run MetaEditor/MT5 compile/runtime tests.
