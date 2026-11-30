# Current Phase — TGK BotTradeFramework

Updated: 2026-11-30

## WP-06A status
- WP-05A/B/C are closed. User reported the fresh no-trade Grid Regression baseline PASS on 2026-11-30.
- WP-06A implementation is PO-authorized; implementer selected by user: Freebuff. Trello card #19 remains In Progress.
- Freebuff initially stopped before edits because the existing Canonical Mapping Reducer/Journal/Snapshot schema did not persist Fixed Lot and the WP-06A handoff treated existing core components as read-only.
- On 2026-11-30, PO approved the CTO recommendation: WP-06A owns the D-06-04 schema amendment within the existing canonical store. Add enum TGK_GRID_MAPPING_RECORD_FIXED_LOT_MIGRATION=6 without renumbering 1–5; journal writer schema advances 1→2 while readers accept v1/v2; new record only in v2.
- Migration payload v1 field order: v1|FIXED_LOT_MIGRATION|instance_id|symbol|magic|source_config_epoch|migration_key|fixed_lot. Migration key is deterministic from canonical identity + source Config Epoch + migration schema version.
- Reducer projection gains Fixed Lot, has_canonical_fixed_lot, and fixed_lot_migration_key. STATE Snapshot payload v2 keeps the existing 18 header fields, then adds has_fixed_lot|fixed_lot|fixed_lot_migration_key before typed records; field count is 21 + existing typed-record counts. Continue accepting legacy STATE v1 (18 header fields). Keep other existing typed payloads at v1; do not globally bump TGK_GRID_MAPPING_PAYLOAD_VERSION.
- Persist migration key through Snapshot rotation/compaction for duplicate/conflict detection after journal truncation. fixed_lot_migration_key is - when Fixed Lot comes from WP-06C Initial Bootstrap, and the deterministic migration key for a legacy migration.
- Append + flush before in-memory publication. Identical replay is a no-op; conflicting duplicate/evidence fails closed. Migration preserves Config Epoch because it is schema normalization, not a user-requested trading configuration transition. Existing RESET_COMMITTED/config transitions must preserve an already committed Fixed Lot projection.
- Acquire complete/stable full-account Position snapshot before migration. Apply migration only to persisted legacy Grid state after snapshot proves no owned live Position and canonical recovery proves no unresolved Request. Fresh instances create no fake config/migration in WP-06A; validated Fixed Lot remains pending for WP-06C atomic Initial Bootstrap.
- WP-06C consumes WP-06A's Fixed Lot projection/API and sets migration key - for its Initial Bootstrap; it may extend Reducer/Storage only for D-06-03 and must not reimplement D-06-04.
- WP-06A tests expanded from A-01..A-22 to A-01..A-26. Revised docs: WP-06A SPEC.md, TEST_PLAN.md, IMPLEMENTATION_TASK.md; WP-06C SPEC.md; WP-06_DECISIONS.md; ARCHITECTURE.md; README.md; Grid ROADMAP.md, Grid README.md, Grid architecture.md, PROJECT_STATUS.md; Trello #19.
- Freebuff may resume WP-06A only. No WP-06B–E, no Trade Requests in bootstrap/tests, no Demo/Live, no commit/push. User runs MT5 tests; CTO formal review only after user-reported PASS.
- No Production Code has been changed by ChatGPT as part of this contract amendment. No compile or MT5 tests were run for this documentation update.