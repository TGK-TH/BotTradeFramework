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
- Existing core components read-only unless a concrete defect is separately approved

## Initialization Contract
1. Validate chart Symbol, Mode, Bounds, Step, Lot, volume min/max/step, tick size/digits. No account mutation or Trade Request.
2. Initialize system-managed Instance Identity/Magic.
3. Recover canonical Mapping Snapshot + Journal; validate schema/checksum/sequence and replay committed projection.
4. Apply only the approved Fixed Lot migration when the canonical legacy schema lacks Fixed Lot:
   - adopt current validated Input only if no owned live Position and no unresolved Request;
   - append/flush an idempotent migration record before gate release;
   - otherwise Recovery Error; never infer historical Lot from Lifecycle or current Input.
5. Restore Lifecycle orchestration metadata.
6. Compare every overlapping legacy mirror (Mode/Step/Anchor/Level count etc.) with canonical projection. Any mismatch is Recovery Error; no silent winner/repair.
7. Hydrate Runtime/Engine/Coordinator exclusively from canonical committed projection.
8. Initialize bounded event intake/processor and execution ports; no request is sent.
9. If an accepted unresolved Request exists, WP-06B exact-order recovery must persist all valid Deal Associations before Position reconciliation.
10. Acquire complete/stable full-account Position snapshot, filter exact Symbol + Magic, and invoke WP-05C.
11. Release restored-instance gate only after successful reconciliation. A genuinely fresh empty instance enters WAIT_INITIAL_ENTRY for WP-06C.

## Technical Contract
- OnInit/OnDeinit/bootstrap never send Trade Requests.
- Full-account scan followed by exact Symbol + Magic ownership filtering; never trust chart symbol-only scans.
- Missing/corrupt state with owned Positions, identity/config mismatch, invalid snapshot, orphan Position, unresolved/conflicting Deal evidence or WP-05C failure => gate closed.
- Foreign/Manual/other-instance Positions are never adopted or modified.
- Existing owned Positions remain visible to management/recovery even when new-entry gate is blocked.
- No approximate price, Comment or time-proximity mapping.
- Canonical Mapping Reducer Snapshot + Journal owns trading config/geometry incl. Fixed Lot. Lifecycle owns orchestration/reset metadata only.
- Config Epoch changes only through committed canonical configuration transitions.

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
