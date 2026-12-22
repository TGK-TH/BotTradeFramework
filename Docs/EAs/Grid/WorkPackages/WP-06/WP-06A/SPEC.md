# WP-06A — Production EA Bootstrap & Recovery Gate

สถานะ: Contract finalized; PO authorized implementation on 2026-11-30. Implementer: Freebuff. See IMPLEMENTATION_TASK.md.

## Objective
สร้าง Production Grid V1 EA shell และ initialization/recovery lifecycle ที่ประกอบ Identity, canonical persistence, Lifecycle orchestration, Runtime Restoration และ WP-05C ได้อย่างปลอดภัย โดยไม่สร้าง state authority ซ้ำซ้อน

## Scope
- Production EA entry point ใต้ `Experts/TGK/` (กำหนดชื่อไฟล์ใน implementation handoff)
- Chart Symbol only; Inputs: Mode, Upper/Lower Bounds, Grid Step, Fixed Lot
- Validate Inputs และ Symbol trading constraints ก่อน trade action ใด ๆ
- Initialize system-managed Identity/Magic
- Recover canonical Mapping Reducer Snapshot + Journal ก่อน แล้วจึง restore Lifecycle orchestration metadata
- Validate Lifecycle legacy mirrors กับ canonical projection; mismatch ต้อง fail closed
- Restore runtime, acquire complete/stable full-account Position snapshot และเรียก WP-05C
- เปิด Recovery/Entry gate เมื่อ reconciliation สำเร็จเท่านั้น
- Initialize event/deal processor และ execution ports หลัง durable state พร้อม
- Diagnostics: WAIT_INITIAL_ENTRY, READY, RECOVERY_ERROR, BLOCKED
- OnDeinit cleanup อย่างปลอดภัย; ห้าม close positions หรือ erase durable state

## Out of Scope
- Initial/normal Entry execution (WP-06C)
- Deal discovery/correlation implementation (WP-06B)
- TP/close/reset execution (WP-06D)
- Multi-Position-per-Request architecture
- Demo/Live validation

## Dependencies
- WP-05A/B/C source and contracts
- D-06-04 canonical configuration authority + Fixed Lot migration (PO-approved)
- WP-06B Deal Association interface; WP-06A ต้องไม่ปล่อย gate จน unresolved evidence ถูกประมวลผลครบ
- WP-06C owns Initial Entry Intent/Bootstrap; WP-06A เพียงยืนยัน fresh instance eligibility และ gate state
- WP-06A may be implemented before WP-06B/C, but end-to-end gate release tests require their agreed interfaces; execution remains WP-06A → B → C → D → E

## Allowed Files
- New Production EA source under `Experts/TGK/`
- New bootstrap adapter under `Include/BotTrade/Grid/` only when required
- Dedicated no-trade tests under `Experts/TGK/Tests/Grids/`
- WP-06A docs and relevant project status
- **Approved D-06-04 canonical schema amendment only:** `GridEntryMappingReducer.mqh`, `GridEntryMappingStorage.mqh`, `GridEntryMappingSnapshotStorage.mqh`, and directly required canonical persistence tests/consumers. Changes must be limited to Fixed Lot projection, migration record/replay, snapshot schema compatibility and validation.
- All other existing core components remain read-only unless separately approved.

## Initialization Contract
1. Validate chart Symbol, Mode, Bounds, Step, Lot, volume min/max/step, tick size/digits. No account mutation or Trade Request.
2. Initialize system-managed Instance Identity/Magic.
3. Recover canonical Mapping Snapshot + Journal; validate schema/checksum/sequence and replay committed projection.
4. Acquire a complete/stable full-account Position snapshot and filter exact Symbol + Magic. If the snapshot is incomplete/unstable, keep the gate closed and do not migrate.
5. Apply the approved D-06-04 Fixed Lot migration only when a **persisted legacy canonical Grid state** lacks Fixed Lot:
   - adopt the current validated Input only when the snapshot proves there are no owned live Positions and canonical recovery proves there is no unresolved Entry Request;
   - append and flush one dedicated canonical `FIXED_LOT_MIGRATION` record before publishing the Fixed Lot projection or releasing the gate;
   - otherwise enter Recovery Error; never infer historical Fixed Lot from Lifecycle mirrors or Inputs when the instance is unsafe.
   - A genuinely fresh instance with no prior canonical Grid state does not need a legacy migration; WP-06C's Initial Bootstrap will persist its Fixed Lot atomically with the initial configuration.
6. Restore Lifecycle orchestration metadata.
7. Compare every overlapping legacy mirror (Mode/Step/Anchor/Level count/Lot etc.) with canonical projection. Any mismatch is Recovery Error; no silent winner/repair.
8. Hydrate Runtime/Engine/Coordinator exclusively from canonical committed projection.
9. Initialize bounded event intake/processor and execution ports; no request is sent.
10. If an accepted unresolved Request exists, WP-06B exact-order recovery must persist all valid Deal Associations before Position reconciliation; until then keep gate closed.
11. Invoke WP-05C using the already acquired complete/stable snapshot.
12. Release restored-instance gate only after successful durable recovery and reconciliation. A genuinely fresh empty instance enters WAIT_INITIAL_ENTRY for WP-06C.

## D-06-04 Canonical Schema Amendment (approved by PO 2026-11-30)

WP-06A owns the one-time schema extension required to make Fixed Lot part of the existing Canonical Mapping Reducer Snapshot + Journal. This is an amendment to the existing authority, not a second store.

- Append `TGK_GRID_MAPPING_RECORD_FIXED_LOT_MIGRATION = 6` to `ENUM_TGK_GRID_MAPPING_RECORD_TYPE`; preserve existing record type values 1–5. Do not overload `LIFECYCLE_UPDATE` or create a separate configuration store.
- Advance the outer journal schema writer from `TGK_GRID_ENTRY_MAPPING_SCHEMA_VERSION` 1 to 2. Readers must continue accepting schema-1 legacy journal lines and schema-2 lines; only schema 2 may contain record type 6. Existing record payloads and record type values remain replay-compatible.
- Persist the migration payload as version 1 with this field order: `v1|FIXED_LOT_MIGRATION|instance_id|symbol|magic|source_config_epoch|migration_key|fixed_lot`. `migration_key` is deterministic from canonical identity + source Config Epoch + migration schema version. Validate identity, Symbol volume constraints, finite positive Lot and migration key before applying it; serialize Lot at Symbol volume precision.
- Add Fixed Lot, explicit `has_canonical_fixed_lot` presence and `fixed_lot_migration_key` to the Reducer projection. The migration key is `-` when Fixed Lot comes from a later Initial Bootstrap rather than legacy migration; when migrated, retain the deterministic migration key in the projection so idempotency/conflict checks still work after journal rotation.
- Write the `STATE` Snapshot payload as version `v2`: retain the existing 18 header fields unchanged, append `has_fixed_lot`, `fixed_lot`, and `fixed_lot_migration_key` as header fields 19–21 (zero-based indexes 18–20), then append the existing typed records. The v2 field count is `21 + request_count + deal_count + position_count + level_state_count`. Continue accepting legacy `STATE` v1 snapshots with exactly 18 header fields plus typed records; v1 means Fixed Lot is absent, never a default Lot. Keep existing non-STATE typed payloads at v1 rather than globally bumping `TGK_GRID_MAPPING_PAYLOAD_VERSION`.
- Snapshot serialization, parsing, checksum, validation, replay and compaction/rotation must preserve Fixed Lot, its presence flag and migration key. Unknown schema/payload versions fail closed.
- Existing configuration/state commits (including `RESET_COMMITTED`) must preserve an already committed Fixed Lot projection; they must never clear or silently replace it. WP-06C Initial Bootstrap writes Fixed Lot atomically as part of D-06-03.
- Continue to read the existing legacy Snapshot/Journal schema that predates Fixed Lot. Absence is a migration-required state, not a default Lot value. Unknown schema/record versions fail closed.
- Migration is append + flush before in-memory publication. An identical replay/duplicate migration is an idempotent no-op; conflicting migration identity/value or duplicate ambiguity is Recovery Error. A failed/uncertain append must not publish the Lot or release the gate.
- Migration is allowed only for an existing legacy canonical Grid state with a complete/stable account snapshot proving no owned live Position and no unresolved Request. A fresh instance with no canonical Grid state keeps the validated Input pending for WP-06C Initial Bootstrap; it must not create a fake Grid configuration during WP-06A.
- Migration does not advance Config Epoch: it is a one-time schema normalization of an existing configuration, not a user-requested trading configuration transition. The source Config Epoch is recorded in the migration payload/key and remains immutable. A later committed configuration transition may advance the current Config Epoch without changing the migration key. Snapshot restore must validate the key against its embedded source epoch and canonical identity, and require `0 < source_epoch <= current_config_epoch`; it must never recompute the key from the current epoch. An identical migration record from that original source epoch remains idempotent after later resets/compaction, while conflicting evidence fails closed. Any later actual configuration change still follows the normal committed transition contract.
- After migration, the canonical projection is the sole Fixed Lot authority. Lifecycle `lot` remains only a legacy mirror and must match exactly under the existing normalization/precision rules; it is never a migration source.
- WP-06C may extend Reducer/Storage only for D-06-03 Initial Intent/Bootstrap, and must consume the Fixed Lot projection/API delivered by WP-06A. It must not reimplement D-06-04 migration or redefine its schema.

## Technical Contract
- OnInit/OnDeinit/bootstrap never send Trade Requests.
- Full-account scan followed by exact Symbol + Magic ownership filtering; never trust chart symbol-only scans.
- Missing/corrupt state with owned Positions, identity/config mismatch, invalid snapshot, orphan Position, unresolved/conflicting Deal evidence or WP-05C failure => gate closed.
- Foreign/Manual/other-instance Positions are never adopted or modified.
- Existing owned Positions remain visible to management/recovery even when new-entry gate is blocked.
- No approximate price, Comment or time-proximity mapping.
- Canonical Mapping Reducer Snapshot + Journal owns trading config/geometry incl. Fixed Lot. Lifecycle owns orchestration/reset metadata only.
- Config Epoch changes only through committed canonical configuration transitions; D-06-04 schema migration preserves the source epoch as specified above.

## Acceptance Criteria
- Production EA and dedicated no-trade tests compile with 0 errors / 0 warnings (user verification).
- Fresh empty instance reaches WAIT_INITIAL_ENTRY with no request.
- Restored instance opens gate only after durable recovery and successful WP-05C reconciliation.
- Missing/corrupt/mismatched state with owned Positions fails closed.
- Foreign Positions remain untouched.
- Fixed Lot migration is durable, idempotent and blocked under unsafe legacy state.
- Repeated init does not duplicate durable transitions or requests.
- OnDeinit sends no request and retains committed state.
- Focused tests + full no-trade Grid Regression pass; CTO review APPROVED.
