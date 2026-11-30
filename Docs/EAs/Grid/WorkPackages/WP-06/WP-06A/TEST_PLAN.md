# WP-06A — Test Plan

สถานะ: Test Plan finalized; PO authorized implementation on 2026-11-30. Implementer: Freebuff. See IMPLEMENTATION_TASK.md.

## Preconditions
- D-06-04 canonical configuration authority and the WP-06A-owned canonical schema amendment/migration contract approved.
- Latest no-trade Grid Regression baseline run and recorded by Product Owner before implementation.
- Tests use fake identity/storage/snapshot/journal ports where possible; no Trade Request.

## Test Cases
| ID | Scenario | Expected |
|---|---|---|
| A-01 | Valid new instance, no owned Positions | Initialize safely; WAIT_INITIAL_ENTRY; no request; do not persist a fake Grid config or migration record; validated Fixed Lot remains pending for WP-06C Initial Bootstrap |
| A-02 | Invalid Mode/Bounds/Step/Lot | Reject initialization before any mutation/trade |
| A-03 | Symbol volume min/max/step invalid for Fixed Lot | Reject config; no request |
| A-04 | Identity initialization fails | Block all runtime actions |
| A-05 | No prior canonical Grid state/Snapshot and no owned Position | Treat as fresh instance; WAIT_INITIAL_ENTRY; no legacy migration or fabricated canonical config |
| A-06 | Snapshot missing but owned Position exists | RECOVERY_ERROR; no adoption |
| A-07 | Snapshot exists but checksum/replay invalid | RECOVERY_ERROR; gate closed |
| A-08 | Restored identity/config mismatch | RECOVERY_ERROR; no request |
| A-09 | Complete/stable empty owned snapshot and canonical projection agrees | Reconciliation succeeds; gate released |
| A-10 | Invalid/unstable/incomplete snapshot | Gate remains closed; no durable mutation |
| A-11 | Owned unmapped Position / orphan | Fail closed; no mapping guess |
| A-12 | Foreign Symbol/Magic positions present | Not adopted; untouched |
| A-13 | Repeated init after persisted state | No duplicate state transition |
| A-14 | OnDeinit while Positions exist | No close request; persisted state retained |
| A-15 | Any bootstrap/storage/reconcile error | New entry remains blocked and diagnostic identifies stage |
| A-16 | Legacy canonical schema lacks Fixed Lot; complete/stable account snapshot proves no owned Position and no unresolved Request; Input valid | Dedicated migration record append + flush succeeds; canonical projection adopts exactly Input before gate release |
| A-17 | Legacy schema has an owned live Position | Migration blocked; Recovery Error; do not infer Fixed Lot |
| A-18 | Legacy schema has an unresolved Entry Request | Migration blocked; Recovery Error; do not infer Fixed Lot |
| A-19 | Lifecycle Fixed Lot mirror differs from canonical Fixed Lot after migration/recovery | Recovery Error; no precedence or silent repair |
| A-20 | Migration append/flush fails or outcome is uncertain | No in-memory Lot publication; gate remains closed |
| A-21 | Restart after durable migration commit | Same Fixed Lot restored; migration is not applied twice |
| A-22 | Config Epoch change requested by uncommitted Inputs | Canonical Config Epoch/config remains unchanged until reset commit succeeds |
| A-23 | Load legacy journal envelope schema v1 and legacy STATE Snapshot payload v1 (18-field header) | Existing record types 1–5 replay unchanged; Fixed Lot remains explicitly absent; no fabricated/default Lot; migration gate evaluated |
| A-24 | Replay schema-v2 FIXED_LOT_MIGRATION record after restart/recovery | Fixed Lot projection restored exactly; v2 record replay is deterministic/idempotent while legacy v1 journal records remain readable |
| A-25 | Duplicate migration record | Identical migration is a no-op; conflicting identity/value/version fails closed |
| A-26 | Snapshot written/compacted after successful migration, then restart | New Snapshot retains Fixed Lot, presence flag and deterministic migration key; duplicate migration remains idempotent and conflicting migration fails closed |
| A-27 | Migrate at Config Epoch 1, commit RESET_COMMITTED at Epoch 2, compact Snapshot and restart; then replay identical/conflicting Epoch-1 migration records | Restore succeeds at Epoch 2; Fixed Lot and original Epoch-1 migration key remain unchanged; identical old-source duplicate is idempotent; conflicting duplicate fails closed |

## Regression / Evidence
- Compile production EA and test EA.
- Run relevant Identity, Lifecycle, Runtime Restoration, Mapping Reducer/Snapshot, Open Position Snapshot/Reconciliation tests.
- Run full latest no-trade Grid Regression suite.
- Product Owner records exact MetaEditor output and Test EA PASS summary.
