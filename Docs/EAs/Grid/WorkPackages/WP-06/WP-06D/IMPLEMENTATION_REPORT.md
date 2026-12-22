# WP-06D — Implementation Report

**Work Package:** WP-06D Position Management, TP & Configuration Reset
**Card:** [WP-06D — Position Management, TP & Configuration Reset](https://trello.com/c/najXLNdE)
**SPEC:** `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/SPEC.md`
**TEST_PLAN:** `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/TEST_PLAN.md`
**Architecture:** `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/MODE_RESET_CTO_ARCHITECTURE.md`
**Handoff:** `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/FREEBUFF_IMPLEMENTATION_HANDOFF.md`
**Implementer:** Freebuff
**Authorization:** Product Owner authorized WP-06D implementation on 2026-12-03 (TP) and continuation of Mode Reset implementation on 2026-12-04; CTO Gate C cleared 2026-12-04.
**Status:** **CTO REVIEW ROUND 2 REMEDIATED (2026-12-06).** POST_RESET Initial Entry authorization is now independent of the Normal Entry gate, Normal Entry opens only from a Mirror-proven anchored status, `PruneExcept` retains pending-reset retry metadata (§11.1) and an EA-level gate test covers both the post-reset and the restart path — see §11. Round 1 remediation (2026-12-05): POST_RESET Initial Entry runtime, the post-ANCHOR_BOOTSTRAP (Mirror refresh) new-entry isolation, non-retryable close termination, TP-before-entry ordering, reset-key bound metadata and the review test coverage are implemented — see §10. Remaining acceptance gaps are the ones CTO must decide in §7 gaps 3–5.
**CTO review round 3 (2026-12-06):** **REQUEST CHANGES** เฉพาะเอกสาร/ความเรียบร้อยของไฟล์ — ไม่มี finding ที่ชี้ว่าพฤติกรรมระบบผิด. แก้เอกสารใน §12 แล้ว; **ไม่มีการเปลี่ยน Source Code หรือ Test และไม่เปลี่ยนข้อกำหนดที่ Product Owner อนุมัติ**; รอ formal CTO Code Review รอบ 4.
**Gap 3 closure (2026-12-06, Product Owner authorized):** เพิ่ม traceability §13.2 และ integrated no-trade suite `test_grid_mode_reset_integration.mq5` (6 cases) §13.3; **ไม่มีการแก้ Production Code**. Product Owner รันรอบแรกแล้วพบ 2 cases/11 assertions fail จากข้อขัดแย้ง WP-06D §7.4 กับ WP-05C §8.2 เรื่อง foreign Position กับการพิสูจน์ flatness — วิเคราะห์/ข้อเสนอ minimal fix ที่ §13.8 และปรับ test ให้ pin พฤติกรรมจริงโดยไม่แก้ production. รันซ้ำ (6 cases) ได้ 5/6; เคส commit-once ล้มเพราะ test ใช้ anchored accessor หลัง reset — แก้เป็น `TryGetAnchorlessConfig` แล้ว (§13.9) และ **Product Owner รายงานว่า no-trade tests ผ่านทุกไฟล์** หลังแก้ (2026-12-06). ต่อมา CTO/PO ตัดสิน (**Option A**) ให้แก้ WP-05C: Implementer แก้ `GridOpenPositionSnapshot.mqh` ให้ stable empty Owned Set ยอมรับได้ขณะ foreign Position เปิด, เพิ่ม C-18…C-22 และ integrated Scenario 8 ที่ commit สำเร็จโดย foreign ไม่ถูกแตะ (WP-05C `IMPLEMENTATION_REPORT.md` §17). **Source เปลี่ยน — ต้องให้ Product Owner รัน Test ใหม่;** ต่อมา (2026-12-07) Implementer เพิ่มชุด `test_grid_mirror_repair.mq5` ครอบ MT-2…MT-8 (§14) — compile 0/0 และ **Product Owner รันแล้ว PASS (2026-12-07: 14 tests / 267 assertions, 0 failed — §14.5)**; ต่อมา **CTO Review รอบ 4 ไม่ผ่าน** และสั่ง remediation R1–R3 (`MIRROR_FEASIBILITY_TESTS_REMEDIATION_FREEBUFF_HANDOFF.md`) — Implementer แก้ test + `TEST_PLAN.md` + รายงานนี้แล้ว **compile 0/0 (§14.8)** และ **Product Owner รันไฟล์ปัจจุบันแล้ว PASS (2026-12-07 16:48:35 และ 16:50:23: 14/14 tests, 542/542 assertions, §14.5)** → พร้อมเข้า CTO Review รอบ 5; ยังไม่ Done และยังไม่มี commit/push.
**CTO review round 5 (2026-12-08):** **REQUEST CHANGES** — R1 (MT-7 ยังใช้ test-side serialized cycle ไม่ใช่ production worker dispatch) และ R2 (cleanup พิสูจน์ไม่ครบ: ตรวจเพียง 4 key และ `DeleteState(64)` ไม่ครอบ key นอกช่วง). Implementer แก้ตาม `MIRROR_FEASIBILITY_TESTS_R1_R2_REMEDIATION_FREEBUFF_HANDOFF.md`: เพิ่ม shared production dispatch seam `GridRuntimeWorkerDispatch.mqh` ที่ EA และ test เรียกตัวเดียวกัน, MT-7 เป็น 3 invocation แยก + recovery + idle, cleanup เปลี่ยนเป็น exact-prefix enumeration พร้อม test ของ unknown suffix/`lv.70`/sibling instance — **Source เปลี่ยน (EA + Test) และ compile 0/0 ทั้งสองโปรแกรม**; ยังไม่มีการรันของ Product Owner บนไฟล์นี้ — ดู §15
**CTO review round 6 (2026-12-08):** **REQUEST CHANGES** — R1 ผ่านแล้ว; **R2 ยังไม่ผ่าน** (enumeration ที่ข้าม index ที่อ่านชื่อไม่ได้อาจถูกรายงานเป็น cleanup สำเร็จ และ test ยังสร้าง namespace prefix เองแทนที่จะใช้ของ production). Implementer แก้ตาม `MIRROR_FEASIBILITY_TESTS_R2_CLEANUP_REMEDIATION_FREEBUFF_HANDOFF.md`: enumeration fail-closed, ตรวจผลลบทุก key, flush + fresh complete enumeration, prefix มาจาก `CTGKGridPersistence::NamespacePrefix()` — **Source เปลี่ยน (production include 1 จุด + test) และ compile 0/0 ทั้ง 6 โปรแกรมที่ได้รับผลกระทบ**; ณ ขณะบันทึก CTO ยังไม่มีการรันของ Product Owner บนไฟล์นี้ — ต่อมา Product Owner รัน no-trade tests ครบทุกไฟล์แล้ว **ผ่านหมดทุกไฟล์ (2026-12-08, §16.7)**; ดู §16
**PO verification (2026-12-08, หลัง R1/R2 remediation §15):** Product Owner รัน no-trade tests ครบทุกไฟล์ และรายงานว่า **ผ่านหมดทุกไฟล์** — ดู §15.4. Implementer ไม่ได้รัน test เอง; formal CTO Code Review รอบ 6 ยังไม่เริ่ม.
**PO verification (2026-12-08, หลัง R2 cleanup remediation §16):** Product Owner รัน no-trade tests ครบทุกไฟล์บน source/test ปัจจุบันของรอบ §16 และรายงานว่า **ผ่านหมดทุกไฟล์** — ดู §16.7. Implementer ไม่ได้รัน test เอง; WP-06D ยังไม่ Done และยังไม่มี commit/push.
**PO verification (2026-12-05):** Product Owner reported that **ทุกไฟล์ test ผ่าน** หลังการแก่ source/fixture ใน §9 — full test inventory ใน repo ขณะนั้นคือ 32 โปรแกรม (`Experts/TGK/Tests/Grids` 30 + `Experts/TGK/Tests/Framework` 2) ไม่ใช่เฉพาะ 4 suite ที่แก้รอบนี้ Formal CTO Code Review has not started.
**PO verification (2026-12-06, หลัง remediation รอบแรก):** Product Owner รัน no-trade test ทุกไฟล์ใหม่ (รวม `test_grid_mode_reset_close` และ `test_grid_post_reset_entry` ที่เพิ่มใน §10.7) แล้วรายงานว่า **ผ่านทุกไฟล์** — ดู §10.10. Implementer ไม่ได้รัน test เหล่านี้เอง
**PO verification (2026-12-06, หลัง remediation รอบสอง):** Product Owner รัน no-trade test ครบทุกไฟล์ของรอบนี้ (รวม `test_grid_ea_runtime_gates` และเคส `RunPendingResetMetadataRetention` ที่แก้ fixture ตาม §11.8) และรายงานว่า **ผ่านหมด** (ณ ขณะบันทึก formal CTO Code Review รอบสามยังไม่เริ่ม; รอบสามเริ่มภายหลังและได้ผล REQUEST CHANGES เฉพาะเอกสาร — ดู §12)
**PO verification (2026-12-06, Gap 3 suite):** Product Owner รัน no-trade tests ครบทุกไฟล์หลังแก้ accessor ตาม §13.9 และรายงานว่า **ผ่านทุกไฟล์**. Implementer ไม่ได้รัน test เอง; formal CTO Code Review รอบ 4 ยังไม่เริ่ม
**No commit, no push.** The Implementer ran no MT5 test suite; only MetaEditor compilation.

---

## 1. Changed files (this round)

| Path | Change | Purpose |
|---|---|---|
| `Include/BotTrade/Grid/GridTypes.mqh` | modified | `STGKGridInstanceData` gains `mirror_schema_version`, `lower_bound`, `upper_bound`, `config_epoch`; Mirror Schema constants. |
| `Include/BotTrade/Grid/GridPersistence.mqh` | modified | Mirror **Schema 2** write, commit-marker/last-write protocol retained, read-back verification inside `Save()`, `SaveIfChanged()`, `Verify()`, `RestoreSchema()`; `Restore()` reads Schema 1 and 2; `DeleteState()` covers the new keys. |
| `Include/BotTrade/Grid/GridEntryMappingStorage.mqh` | modified | Envelope schema 5; record types 10 `MODE_RESET_REQUESTED`, 11 `MODE_RESET_COMMITTED`, 12 `ANCHOR_BOOTSTRAP`; per-schema record-type limits. |
| `Include/BotTrade/Grid/GridEntryMappingSnapshotStorage.mqh` | modified | Snapshot/Journal envelope schema 3; schema 1 and 2 remain readable with their original record-type limits; manifest/snapshot/journal schema gates accept 1–3. |
| `Include/BotTrade/Grid/GridEntryMappingReducer.mqh` | modified | POST_RESET Initial Intent payload v5; Mode Reset records 10–12 apply logic; `m_has_anchor`, pending-reset projection, `last_mode_reset_key`; STATE **v6** export/restore (legacy v1–v5 readable); `TryGetAnchorlessConfig()`, `TryGetPendingModeReset()`, `HasCommittedModeReset()`, `HasAnchor()`. |
| `Include/BotTrade/Grid/GridBootstrapRecovery.mqh` | modified | Statuses `PENDING_MODE_RESET`, `WAIT_MIRROR_REPAIR`, `WAIT_ANCHOR_BOOTSTRAP`, `ANCHOR_MIRROR_REFRESH_PENDING`; Mirror verdict enum; canonical-projection Mirror evaluation/repair; anchorless startup path; serialized `RunMirrorRepair()`; `RefreshAnchorMirror()`. |
| `Include/BotTrade/Grid/GridModeResetOrchestrator.mqh` | **new** | Durable Mode Reset intent creation, bounded close orchestration, reason-free Full Close reconciliation, single `MODE_RESET_COMMITTED` commit, shared metadata owner, TP skip list. |
| `Include/BotTrade/Grid/GridPositionProtection.mqh` | modified | `CTGKGridPositionOrchestrationMetadata::GetRecordAt()`; TP Manager exposes its single `Metadata()` owner and skips Reset-owned Identifiers per cycle. |
| `Experts/TGK/TGK_GridV1.mq5` | modified | Reset Orchestrator wiring, `PENDING_MODE_RESET` / `WAIT_MIRROR_REPAIR` serialized maintenance cycles, automatic Mode Reset intent on Input Mode change, post-commit re-Bootstrap, diagnostics. |
| `Experts/TGK/Tests/Grids/test_grid_mode_reset.mq5` | **new** | No-trade tests: Mirror Schema 2 roundtrip/skip-if-unchanged/Schema 1 read, record 10 intent-only semantics, STATE v6 pending roundtrip, record 11 atomic commit, committed anchorless roundtrip, Fixed Lot/mode rejection. |
| `Experts/TGK/Tests/Grids/test_grid_bootstrap_recovery.mq5` | modified | `SeedMirror()` now seeds a Schema 2 Mirror with canonical Bounds/Epoch and `ACTIVE`, matching the new comparison contract. |

TP Protection files from the previous round (`GridPositionProtection.mqh` TP part, `GridOpenPositionSnapshot.mqh`, `GridNormalEntryRuntime.mqh`) are unchanged apart from the shared-owner/skip additions listed above.

No unrelated Work Package, staged or unstaged user work was modified. No schema downgrade, no Mirror file migration.

---

## 2. Canonical Mode Reset layer

**Record 10** `v1|MODE_RESET_REQUESTED|<from_epoch>|<reset_key>|<mode>|<step>|<lower>|<upper>|<instance>` — applies only to an anchored canonical epoch > 0 with no pending reset and no unresolved Request; Mode must differ. It changes no configuration, Anchor or epoch.

**Record 11** `v1|MODE_RESET_COMMITTED|<from>|<to>|<key>|<mode>|<step>|<lower>|<upper>|<instance>` — requires exact pending key/target, `to = from + 1`, zero Positions/Requests/Deals and a canonical FixedLot. It sets Mode/Step/Lower/Upper together, keeps FixedLot, clears geometry, sets `has_anchor = false`, stores `last_mode_reset_key`, and clears the pending projection. A Step `RESET_COMMITTED` is refused while a Mode Reset is pending.

**Record 12** `v1|ANCHOR_BOOTSTRAP|…` — same field order as `INITIAL_BOOTSTRAP`, accepted only when the canonical state is anchorless at the same epoch, the single POST_RESET Initial Request matches, Deal VWAP is the Anchor inside Bounds, and geometry is derived from canonical Step/Bounds. It never advances the epoch.

**Initial Intent v5** — same 17-field layout as v4; legal only for `INITIAL_ENTRY`/`ANCHOR` against the committed anchorless epoch with configuration exactly equal to the canonical projection. `INITIAL_ENTRY_RESOLVED` accepts a POST_RESET no-fill attempt without changing the epoch.

**STATE v6** adds `has_anchor`, `last_mode_reset_key`, pending reset flag/key/source epoch/target Mode/Step/Lower/Upper; legacy v1–v5 restore infers `has_anchor` from `anchor > 0`. Anchorless export/restore rejects residual geometry or Mapping.

## 3. Lifecycle Mirror (Schema 2)

- Fields: existing Schema 1 set + `lower_bound`, `upper_bound`, `config_epoch`. The full reset key is never mirrored.
- Write order: delete `commit`, flush, write every field, write `commit` last, flush, then `Restore()` read-back and field-by-field comparison (`Verify`). `SaveIfChanged()` skips an identical Schema 2 Mirror (ignoring `last_state_change`).
- `GlobalVariablesFlush()` returns void; the read-back proves only Terminal-visible values. No stronger durability is claimed.
- Verdicts: `MATCH`, `ABSENT`, `REPAIRABLE_CONFIG_MISMATCH`, `IDENTITY_MISMATCH`, `LOT_MISMATCH`, `UNREADABLE`. A namespace mismatch appears as `ABSENT` because identity is encoded in the GV key.
- Repair is allowed only when the verdict is `ABSENT`/`REPAIRABLE_CONFIG_MISMATCH` **and** canonical history proves an atomic origin: a committed Mode Reset, or a canonical Fixed Lot with the Initial-Bootstrap marker `-` (the documented WP-06C.1 origin). A legacy migrated canonical configuration with no committed reset fails closed.
- `WAIT_MIRROR_REPAIR` keeps `g_runtime_ready = false`; a serialized `OnTimer` path calls `RunMirrorRepair()` and re-runs Bootstrap on success. No Trade Request can be sent from that path.
- Anchorless startup returns `WAIT_ANCHOR_BOOTSTRAP` without Hydration or WP-05C (no geometry exists).

## 4. Mode Reset Orchestration

`CTGKGridModeResetOrchestrator` per serialized cycle:
1. read the durable pending intent (no intent ⇒ `IDLE`);
2. acquire a fresh complete/stable snapshot;
3. append+apply one reason-free `POSITION_CLOSED` batch for every Mapping absent from that snapshot;
4. if Mapping count = 0, owned count = 0 and no unresolved Request ⇒ append+flush+apply `MODE_RESET_COMMITTED`;
5. otherwise close at most one Identifier: exact reselection and revalidation (Ticket, Identifier, Symbol, Magic, positive volume), durable `close_attempts++`/`PENDING` **before** `ClosePosition`, and the request result is never treated as closure;
6. 3 attempts exhausted ⇒ `RESET_CLOSE_ERROR`, pending intent retained, Mapping retained, no rebuild;
7. a `PENDING` reservation restored from disk is never resent: if the Identifier still exists the cycle reports `RESET_CLOSE_UNRESOLVED` and requires operator recovery.

The TP Manager receives the same `CTGKGridPositionOrchestrationMetadata` instance (single owner) and skips every Reset-owned Identifier in that cycle.

## 5. EA behavior

- `PENDING_MODE_RESET`: only the Reset worker runs; TP/Normal Entry/Deal workers are not entered from that state.
- After commit: Mirror refresh from the anchorless canonical projection, then a full Bootstrap re-run, which reaches `WAIT_ANCHOR_BOOTSTRAP`.
- `WAIT_MIRROR_REPAIR`: only `RunMirrorRepairCycle()` runs until read-back succeeds.
- Diagnostics add `mirror=` and `reset=` status.

## 6. Compile evidence (Implementer — separate from test evidence)

Environment: MetaEditor64 via Wine (`WINEPREFIX=$HOME/wine-python-mt5`), `/inc:` = repository root, verdict from the log `Result:` line.

Every affected MQL5 program was compiled. All reported **`0 errors, 0 warnings`**:

`TGK_GridV1.mq5`, `test_grid_mode_reset.mq5`, `test_grid_persistence.mq5`, `test_grid_restart_persistence.mq5`, `test_grid_runtime_orchestrator.mq5`, `test_grid_lifecycle.mq5`, `test_grid_position_management.mq5`, `test_grid_open_position_snapshot.mq5`, `test_grid_open_position_reconciliation.mq5`, `test_grid_entry_mapping_reducer.mq5`, `test_grid_entry_mapping_snapshot.mq5`, `test_grid_entry_mapping_storage.mq5`, `test_grid_bootstrap_recovery.mq5`, `test_grid_entry_deal_correlation.mq5`, `test_grid_initial_entry.mq5`, `test_grid_normal_entry_runtime.mq5`, `test_grid_entry_execution.mq5`, `test_grid_entry_execution_pipeline.mq5`, `test_grid_entry_execution_policy.mq5`, `test_grid_entry_execution_resolver.mq5`, `test_grid_level_engine.mq5`, `test_grid_level_runtime_coordinator.mq5`, `test_grid_order_execution.mq5`, `test_grid_order_execution_demo.mq5`, `test_grid_identity.mq5`, `test_grid_identity_multichart.mq5`, `test_grid_types.mq5`, `test_grid_state_machine.mq5`, `test_grid_position_reconciler.mq5`, `test_grid_trade_event_probe.mq5`.

This is compile evidence only, not runtime correctness.

## 7. Known gaps / deviations — acceptance classification (CTO review round 3)

เกณฑ์: ข้อใดถูกกำหนดเป็นเกณฑ์ยอมรับของ WP-06D ใน Architecture §10 / TEST_PLAN และยังไม่มีหลักฐานรองรับ = **BLOCKING**; ข้อใดอยู่นอกสัญญาที่ Product Owner อนุมัติ หรือไม่ใช่เกณฑ์ของ Mode Reset = **DEFERRABLE** พร้อมเหตุผล. สถานะของทุกข้อต้องตรงกับ §11.1 — ไม่มีการเปลี่ยนสถานะเป็นปิดโดยไม่มีหลักฐาน

| Gap | สถานะ | ขวางการปิด WP-06D? | เหตุผล / หลักฐาน |
|---|---|---|---|
| 1. POST_RESET Initial Entry runtime | FIXED (รอบ 1, §10.1) | ไม่ | `test_grid_post_reset_entry.mq5`, `test_grid_ea_runtime_gates.mq5`; compile 0/0; PO PASS 2026-12-06 |
| 2. `ANCHOR_MIRROR_REFRESH_PENDING` runtime | FIXED (รอบ 1, §10.2) | ไม่ | `test_grid_ea_runtime_gates.mq5` (`RunAnchorRefreshPending`); PO PASS 2026-12-06 |
| 3. Orchestrator-with-Position / MR-MT coverage | **OPEN — evidence submitted, PO Test PASS, awaiting CTO** | **ใช่** (ข้อเสนอ Implementer) | Traceability §13.2 + integrated suite §13.3; scenarios 1–8 ครอบคลุมแล้วในระดับ integrated รวม scenario 8 (foreign เปิดตอน commit) หลัง WP-05C correction §13.8. Product Owner รัน no-trade tests ใหม่บน build หลังแก้แล้ว **ผ่านทั้งหมด (2026-12-07)** — §13.5. MT-2…MT-8 มี test แล้ว; หลัง CTO Review รอบ 4 ไม่ผ่าน (R1–R3) suite ถูกแก้ (§14.8) และ **PO รันไฟล์ปัจจุบัน PASS 14/14 tests, 542/542 assertions (§14.5)** |
| 4. Metadata reset-key versioning | FIXED (รอบ 1, §10.6) | ไม่ | `test_grid_mode_reset_close.mq5` legacy / restored-PENDING / stale-key cases |
| 5. `PruneExcept` retry retention (MR-27) | FIXED (รอบ 2, §11.1 CR2-05) | ไม่ | `RunPendingResetMetadataRetention`; PO PASS 2026-12-06 — CTO ยืนยันหลักฐานได้ที่ §11.1/§11.5 |
| 6. `IsMirrorRepairOrigin()` fail-closed | FIXED (รอบ 1, §10.5) | ไม่ | `test_grid_bootstrap_recovery` A-27; ผลกระทบเชิงปฏิบัติของ instance เก่าไม่มี Mirror รอ CTO ตัดสิน — §12.3 |
| 7. Step Reset / Inputs-only diagnostics | **OPEN — เสนอเลื่อน (DEFERRABLE)** | ไม่ (ข้อเสนอ Implementer) | อยู่นอกสัญญา WP-06D: Architecture §3/§11 กำหนด "Step Reset คง semantics เดิม"; ไม่มี MR/MT/D ข้อใดใน TEST_PLAN กำหนด Step/Upper/Lower-only reset intent — §7.2 |

1. ~~**POST_RESET Initial Entry runtime is not implemented.**~~ **Implemented in review round 1** — `CTGKGridPostResetEntryRuntime` (`GridPostResetEntryRuntime.mqh`) dispatches the v5 POST_RESET Intent, resolves a finalized no-fill and appends/applies `ANCHOR_BOOTSTRAP` (record type 12) with hydration. Wired into `TGK_GridV1.mq5`. See §10.1; MR-15…MR-19, MR-41, MR-42, MT-9 และ MT-10 ถูกครอบคลุมโดย `test_grid_post_reset_entry.mq5` และ `test_grid_ea_runtime_gates.mq5` ซึ่ง PO รันแล้วผ่าน (2026-12-06) — แต่การ map รายข้อยังไม่ถูกบันทึก (§7.1, 3a)
2. ~~**`ANCHOR_MIRROR_REFRESH_PENDING` … no runtime sets that status**~~ **Implemented in review round 1** — a failed `RefreshAnchorMirror()` now sets `ANCHOR_MIRROR_REFRESH_PENDING` and keeps only the new-entry gate closed; TP/close keep running and the refresh is retried from Canonical. See §10.2.
3. **[BLOCKING — open] Orchestrator-with-Position / MR-MT coverage.** Close-retry / orchestrator-with-Positions tests are not added. `test_grid_mode_reset.mq5` proves intent, atomic commit, STATE v6 and Mirror contracts with no live Position. D-13, MR-06…MR-11, MR-22, MR-23, MR-27, MR-31, MR-34 and MT-1…MT-8 in a real Bootstrap fixture are still PO/CTO test work. รายละเอียดการแบ่งเป็น 3a/3b และข้อเสนอผู้รับงานอยู่ที่ §7.1 — ข้อนี้**ขวางการปิด WP-06D** ตามข้อเสนอของ Implementer เพราะเป็นเกณฑ์ยอมรับหลักของ close orchestration ใน Architecture §10/TEST_PLAN
4. ~~**Metadata file format was not versioned** … close reservations are not tagged with the reset key.~~ **Implemented in review round 1** — the record now carries `close_reset_key` (8-field Schema 2 line); the legacy 7-field line is still read and never matches a real reset key. See §10.6.
5. ~~**TP Manager `PruneExcept()` is unchanged.** … the stricter MR-27 retention rule is not implemented.~~ **Implemented in review round 2** — `PruneExcept()` now retains a record bound to the pending Mode Reset key even after its Mapping is gone, and only prunes once the reset is terminal; a failed pending-reset read fails closed. See §11.1 CR2-05. **Closure evidence:** `RunPendingResetMetadataRetention` ใน `test_grid_mode_reset_close.mq5` ครอบคลุม retention ขณะ reset ยัง pending, prune หลัง reset จบ, และ fail-closed เมื่ออ่าน pending reset ไม่ได้; compile 0 errors/0 warnings (§11.6) และ PO รัน suite นี้แล้วผ่าน (§11.5, §11.8) — CTO สามารถ re-verify หลักฐานได้ที่ §11.1; ข้อนี้**ไม่ขวาง**การปิด WP-06D
6. ~~**Repair-origin interpretation.** … its marker (`fixed_lot_migration_key == "-"`) is retained as a second atomic origin.~~ **Resolved in review round 1** — CTO decision confirmed: no committed Mode Reset history means no automatic Mirror repair. The Fixed-Lot-migration exemption was removed from `IsMirrorRepairOrigin()`. See §10.5 and the open operational consequence noted there, summarised with options for CTO in §12.3.
7. **[DEFERRABLE — proposed deferral] Step Reset / Inputs-only diagnostics.** Step Reset commit and `DetectPendingInputChange` diagnostics are unchanged; Step/Upper/Lower-only changes still do not create a reset intent in the EA. เหตุผลและข้อเสนอผู้รับงานอยู่ที่ §7.2 — ข้อนี้**ไม่ขวางการปิด WP-06D** ตามข้อเสนอของ Implementer เพราะอยู่นอกสัญญาที่ Product Owner อนุมัติ

### 7.1 Gap 3 — แยกเป็น 2 งาน และข้อเสนอ

**มีหลักฐานแล้ว (no-trade, fake ports):** `test_grid_mode_reset_close.mq5` 8 cases (legacy 7-field metadata, retryable exhaustion, non-retryable rejection, restored PENDING, stale reset key, partial close, full close, metadata retention), `test_grid_post_reset_entry.mq5` 5 cases, `test_grid_ea_runtime_gates.mq5` 10 cases, `test_grid_mode_reset.mq5` 10 cases; PO รันทั้งหมดแล้วผ่าน (2026-12-06).

**3a — Traceability matrix (ปิดได้ใน WP-06D, ไม่ต้องแก้ Source Code):** ยังไม่มีตารางที่ผูกแต่ละ MR-xx / MT-xx / D-xx เข้ากับ test case หรือ PO Scenario ที่พิสูจน์ข้อนั้น ทำให้ตรวจ acceptance ไม่ได้ว่า "ครบ" หรือ "ขาด". ข้อเสนอบันทึกตารางนี้ใน TEST_PLAN หรือ §8 ของรายงานโดย Implementer หลัง CTO อนุมัติรูปแบบ (งานเอกสารล้วน; ไม่แตะ production/test code).

**3b — Integrated Bootstrap-fixture coverage (ยังขาดจริง):** MR-06…MR-11, MR-22, MR-23, MR-31, MR-34 และ MT-1…MT-8 บางส่วนถูกทดสอบที่ระดับ orchestrator/gate ด้วย fake ports เท่านั้น ยังไม่มีชุดที่รัน Orchestrator ร่วมกับ Position Mapping จริงในรูปแบบ Bootstrap fixture (Anchor + หลาย Position + shared metadata owner + TP worker พร้อมกัน). MT-1 shape (anchored canonical ที่ไม่มี committed reset history + Mirror absent → fail closed) ถูกใช้เป็นเคส A-27 ของ `test_grid_bootstrap_recovery` แล้ว แต่ยังไม่มีการบันทึก mapping รายข้อ.

**ข้อเสนอ:** 3b เป็น **เงื่อนไขขวางการปิด WP-06D** เว้นแต่ CTO ยอมรับ PO Scenario test (§5 ของ TEST_PLAN) เป็นหลักฐานแทน — เพราะ MR/MT/D เหล่านี้คือเกณฑ์ยอมรับของ close orchestration ซึ่งเป็นหัวใจของ WP-06D; การเลื่อนไป WP ถัดไปจะทำให้ฟีเจอร์หลักไม่มีหลักฐาน integrated เลย. หาก CTO เลือกยอมรับ Scenario แทน ต้องบันทึกเหตุผลใน §13 ของ Architecture ก่อนปิด WP.

### 7.2 Gap 7 — เหตุผลที่เสนอเลื่อน

1. **ขัดสัญญาที่อนุมัติแล้วถ้าแก้:** Architecture §1/§3 และ handoff §3 กำหนดชัดว่า Step Reset คง semantics เดิม (RESET_COMMITTED, Anchor เดิม, rebuild geometry) และ WP-06D ไม่รวมการเปลี่ยน semantics ของ Step Reset; การทำให้ Step/Upper/Lower-only Input change สร้าง reset intent เป็นการเปลี่ยนผลิตภัณฑ์ ไม่ใช่การแก้ defect.
2. **ไม่ใช่เกณฑ์ยอมรับของ WP-06D:** ไม่มี MR-01…MR-42, MT-1…MT-10, D-01…D-24 ข้อใดกำหนดให้ Step/Upper/Lower-only change ต้องสร้าง reset intent หรือกำหนดรูปแบบ `DetectPendingInputChange` diagnostics; MR-24 เป็นเพียง regression ว่า Step Reset เดิมยังทำงาน.
3. **ข้อเสนอ:** บันทึกเป็นรายการแยกสำหรับ WP ถัดไป (เช่น work package ด้าน Diagnostics / Inputs change surface) พร้อมคำถามที่ต้องตัดสิน: จะให้ Step/Upper/Lower-only Input change ถูกตรวจพบและรายงานอย่างไร และต้องมี reset intent หรือไม่; ต้องมี CTO decision + TEST_PLAN เพิ่มก่อน implement.

---

## 8. Tests added (Implementer did not run them)

`Experts/TGK/Tests/Grids/test_grid_mode_reset.mq5` — 10 no-trade cases, fake account source/port and in-memory metadata store over the real Reducer, Snapshot Storage and Mirror:

| Case | Covers |
|---|---|
| Mirror Schema 2 roundtrip | schema 2, Bounds, Epoch, Verify |
| `SaveIfChanged` | commit marker unchanged for identical state (D-24 shape) |
| Schema 1 read | legacy readable, Bounds/Epoch unknown, Schema 2 verify fails (MT-3 shape) |
| Record 10 | intent only: canonical mode/epoch unchanged, pending projection, duplicate refused |
| STATE v6 pending | pending key/target survive export/restore (MR-04 shape) |
| Record 11 | atomic Mode/Step/Bounds, epoch +1, anchorless, FixedLot kept, history recorded (MR-13) |
| Anchorless roundtrip | STATE v6 anchorless restore + committed history (MR-30 shape) |
| Fixed Lot change | refused with `FIXED_LOT_CHANGE_UNSUPPORTED` |
| Same-mode target | refused with `TARGET_INVALID` |
| No Position | zero close requests |

Regression suites listed in §6 must be run by the Product Owner; `test_grid_bootstrap_recovery.mq5` changed at runtime semantics because its seeded Mirror must now carry canonical Bounds/Epoch.

### Product Owner must compile

1. `Experts/TGK/TGK_GridV1.mq5`
2. `Experts/TGK/Tests/Grids/test_grid_mode_reset.mq5`
3. `Experts/TGK/Tests/Grids/test_grid_bootstrap_recovery.mq5` and the regression programs in §6.

### Product Owner must run (no-trade only)

1. `test_grid_mode_reset`
2. `test_grid_bootstrap_recovery`
3. `test_grid_mode_reset_close` (new, §10 + §11 metadata retention case)
4. `test_grid_post_reset_entry` (new, §10)
5. `test_grid_ea_runtime_gates` (new, §11 — EA wiring after reset and after restart)
6. Full no-trade Grid Regression.

Card is **not** Done: CTO Code Review round 2 requested changes (§11), §7 gaps 3 and 7 are still open, and this round's Product Owner compile/MT5 verification has not run yet.

---

## 9. Post-run corrections (PO test feedback, 2026-12-05)

PO รัน `test_grid_bootstrap_recovery` แล้วรายงานผลจริง 2 รอบ รอบแรก 18 tests / 81 assertions failed, รอบสอง 1 test / 3 assertions failed. Implementer ตรวจแล้วพบว่า 2 ใน 3 เป็น bug จริงของ source ที่ WP-06D แนะนำเข้ามา (ไม่ใช่ test fixture) และ 1 เป็นข้อขัดกันของสัญญาที่ PO ตัดสินให้ปรับ test

**แก้ใน source (Implementer):**

1. `GridEntryMappingReducer::RestoreSnapshotInternal` — การ infer `has_anchor` จาก `anchor_price > 0` สำหรับ STATE v1–v5 ถูกวางไว้ *หลัง* shape gate ที่ตัดสิน anchored/anchorless จึงทำให้ legacy STATE ทุกไฟล์ (anchor > 0, `level_count` > 0) ถูก reject ที่ `CANONICAL_RECOVERY` และลามเป็น status `RECOVERY_ERROR` ทุกกรณี — ย้าย inference ขึ้นมาก่อน branch chain แล้ว
2. `GridBootstrapRecovery::BuildMirrorData` — `level_count` ของ Lifecycle Mirror ไม่นับ Anchor ตาม `Docs/EAs/Grid/architecture.md` แต่เดิม projection เขียน `persisted_level_count` (นับรวม Anchor) ทำให้ Mirror ทุกอันเป็น `REPAIRABLE_CONFIG_MISMATCH` — เปลี่ยนเป็น `has_anchor && persisted_level_count > 1 ? persisted_level_count - 1 : 0`

**ปรับ test A-27 (ตามคำตัดสิน PO/CTO):** A-27 append legacy `LIFECYCLE_UPDATE / RESET_COMMITTED` (anchored Step/Bounds reset ของ WP-06A/B ไม่ใช่ Mode Reset) แล้วคาดหวัง `READY` ซึ่งขัดกับ Gate C §294 และ TEST_PLAN MT-1 ที่กำหนดให้ anchored canonical ที่ไม่มี committed Mode Reset history ต้อง fail closed และห้ามซ่อม Mirror อัตโนมัติ

- ไม่มีการผ่อน `IsMirrorRepairOrigin()` และไม่มีการแก้ production code เพื่อให้ test ผ่าน
- A-27 เปลี่ยนไปยืนยันพฤติกรรมที่ถูกต้องแทน: `RECOVERY_ERROR` ที่ stage `LIFECYCLE_MIRROR`, Mirror verdict `REPAIRABLE_CONFIG_MISMATCH`, Mirror ไม่ถูกเขียนทับ (ยัง epoch 1), canonical ยัง epoch 2 พร้อม Fixed Lot และ migration key เดิม, ยัง fail closed หลัง compaction, duplicate/conflict ของ migration record ยัง fail closed
- เจตนาเดิมของ test (migration key source epoch 1 รอดหลัง committed reset + compaction) ยังถูกตรวจครบผ่าน `TryGetPersistedConfig()` บน replay หลัง compaction
- เพิ่ม helper `CBootstrapHarness::ReadMirrorConfigEpoch()` (read-only, ไม่เขียน Mirror) สำหรับ assertion ข้างต้น

**แก้ test fixture `test_grid_mode_reset.mq5`:** `OnInit()` สร้าง `g_instance` จาก `ChartID()` เต็ม ทำให้ชื่อ Terminal Global Variable ยาว 64 ตัวอักษร และ `CTGKGridPersistence::Initialize()` reject อย่างถูกต้อง (>63) — เปลี่ยนเป็น `(long)ChartID() % 100000` + `TimeLocal()` ให้ namespace ยัง unique ต่อ chart/รอบรัน แต่ความยาวรวมอยู่ภายใน limit (ไม่แก้ production limit)

**แก้ test fixture `test_grid_mode_reset.mq5` (รอบสอง):** สองกรณี STATE v6 roundtrip เรียก `RestoreSnapshot(exported, 0)` ทั้งที่ snapshot มี `LastSequence` = 1 (หลัง `MODE_RESET_REQUESTED`) และ 2 (หลัง `MODE_RESET_COMMITTED`) — `RestoreSnapshot()` บังคับ `last_sequence == checkpoint` ตามสัญญาเดิม (test อื่นใช้ `reducer.LastSequence()`) จึงเปลี่ยนมาใช้ `reducer.LastSequence()` ทั้งสองจุด; ไม่ได้แก้ production

**แก้ test fixture `test_grid_mode_reset.mq5` (รอบสาม):** เคส "STATE v6 preserves the pending Mode Reset target" ใช้ตัวแปร `reset_key` ตัวเดิมส่งเข้า `RequestReset()` ครั้งที่สองซึ่งถูกปฏิเสธ; `RequestReset()` เคลียร์ output parameters ที่ต้นฟังก์ชันตาม contract จึงทำให้ key ที่ capture จากคำขอที่สำเร็จถูกล้างก่อน assertion ถัดไป — เปลี่ยนคำขอที่ถูกปฏิเสธให้ใช้ตัวแปรชั่วคราว `refused_key` / `refused_stage`; ไม่ได้แก้ production

**ปรับ regression suite `test_grid_entry_deal_correlation.mq5` (ตาม schema bump ของ WP-06D):** สาม assertion ที่ hard-code format เก่าไว้ — (1) B-09 คาด `v5|STATE|` เปลี่ยนเป็น assert version ของ writer ปัจจุบัน (`TGK_GRID_MAPPING_STATE_MODE_RESET_PAYLOAD_VERSION` = v6); (2) B-19 คาด `TGK_GRID_ENTRY_MAPPING_SCHEMA_VERSION` = 4 เปลี่ยนเป็น 5 (record 10–12); (3) B-28 corruption fixture gate รับเฉพาะ STATE `v4`/`v5` ทำให้ v6 snapshot ไม่ถูกตัด Deal record จริง (`removed_deal_records` = 0) และ assertion "reject" ผ่านด้วยเหตุผลผิด — เพิ่ม v6 ใน gate, ตอนนี้ตัด Deal record ออกจาก STATE ที่ finalize แล้วได้จริงและถูก reject จาก finalized-Deal-set check; ไม่ได้แก้ production

**ปรับ regression suite `test_grid_entry_mapping_snapshot.mq5`:** เคส A3-08 "set READY while Mapping remains serialized" สร้าง corrupt fixture ด้วย `StringReplace("|200|1|0|0|-|R", "|200|0|0|0|-|R")` ซึ่งผูกกับ STATE v2 header; STATE v6 มี field ต่อท้าย (`has_anchor|last_reset_key|pending...`) ทำให้ pattern ไม่ match (ได้ 0), fixture ไม่ถูกแก้ และ restore ผ่าน — เปลี่ยนมาแก้ field ตรง index 17 (Anchor State) ผ่าน helper ใหม่ `ReplaceStateHeaderField()` ที่ตำแหน่ง header เหมือนกันทุก STATE version (v1–v6); ตอนนี้fixture ถูกแก้จริง 1 ตำแหน่งและถูก reject ตามเจตนา; ไม่ได้แก้ production

**Compile evidence (Implementer):** `test_grid_bootstrap_recovery.mq5` = `0 errors, 0 warnings`; `TGK_GridV1.mq5` และ `test_grid_mode_reset.mq5` = `0 errors, 0 warnings` (คอมไพล์ซ้ำหลังการแก้ reducer/mirror projection)

**Test evidence (PO-reported, not Implementer-run):**

| Suite | ผลล่าสุดที่ PO รายงาน (2026-12-05) |
|---|---|
| `test_grid_bootstrap_recovery` | PASS 27/27 tests, 233/233 assertions |
| `test_grid_mode_reset` | PASS 10/10 tests, 65/65 assertions |
| `test_grid_entry_deal_correlation` | PASS 30/30 tests, 251/251 assertions |
| `test_grid_entry_mapping_snapshot` | PASS 31/31 tests, 622/622 assertions |

PO ยืนยันว่า **ทุกไฟล์ test ผ่าน** (full inventory: `Experts/TGK/Tests/Grids` 30 โปรแกรม + `Experts/TGK/Tests/Framework` 2 โปรแกรม) หลังการแก้ใน §9 — ตัวเลข 4 suite ที่ระบุข้างบนเป็นชุดที่ต้องแก้ระหว่างรอบนี้ ส่วนที่เหลือผ่านโดยไม่ต้องแก้ ขั้นถัดไปคือ formal CTO Code Review ตามลำดับ lifecycle (User Verification → Code Review) โดยยังไม่มีการ commit/push

**Final compile gate (Implementer, 2026-12-05):** คอมไพล์ครบ 10 โปรแกรมที่ include header ซึ่งแก้ในรอบนี้ (`GridEntryMappingReducer.mqh`, `GridBootstrapRecovery.mqh`, `GridEntryMappingSnapshotStorage.mqh`, `GridPersistence.mqh`, `GridModeResetOrchestrator.mqh`): `TGK_GridV1.mq5`, `test_grid_bootstrap_recovery`, `test_grid_entry_mapping_reducer`, `test_grid_entry_mapping_snapshot`, `test_grid_mode_reset`, `test_grid_open_position_reconciliation`, `test_grid_persistence`, `test_grid_position_management`, `test_grid_restart_persistence`, `test_grid_runtime_restoration` = **0 errors, 0 warnings ทุกตัว**; `test_grid_entry_deal_correlation.mq5` คอมไพล์แยกก่อนหน้า = 0 errors, 0 warnings

---

## 10. CTO Code Review round 1 — remediation (2026-12-05)

ผลตรวจรอบแรก: **REQUEST CHANGES** 7 ข้อ ด้านล่างคือสิ่งที่ทำจริงในรอบนี้ (Implementer ไม่ได้ commit/push และไม่ได้ stage/unstage ใด ๆ)

### 10.1 POST_RESET Initial Entry Runtime (item 1)

ไฟล์ใหม่ `Include/BotTrade/Grid/GridPostResetEntryRuntime.mqh` — `CTGKGridPostResetEntryRuntime`:

- อ่าน config จาก **canonical projection เท่านั้น** (`TryGetAnchorlessConfig` + `HasCommittedModeReset`); config จาก Inputs ไม่ถูกอ่านเลย
- ส่ง POST_RESET Intent payload **v5** พร้อม `config_epoch` = committed epoch (Reducer รองรับ v5 อยู่แล้ว)
- finalized no-fill → append `INITIAL_ENTRY_RESOLVED` แล้วกลับ IDLE; **อนุญาตให้มีหลาย sequential attempt ใน epoch เดิม** โดย epoch ไม่เปลี่ยน
- finalized fill → append/apply **type 12 `ANCHOR_BOOTSTRAP`** จาก Deal VWAP จริง + complete/stable snapshot (volume และ price_open ต้องตรง) → hydrate geometry จาก committed projection
- ANCHOR_BOOTSTRAP **ไม่ advance epoch**; fill นอก Bounds/ผลไม่ชัด/เกิน 1 Position = `RECOVERY_ERROR` (ไม่ shift Bounds, ไม่ปิด Position)
- ทุก durable write ผ่าน Storage/Journal เดียวกับ runtime อื่น; append ก่อน publish; unresolved attempt ถูกส่งซ้ำไม่ได้

EA wiring: bootstrap status `WAIT_ANCHOR_BOOTSTRAP` จะ init + `Restore()` runtime นี้ทันที (OnInit และหลัง Mode Reset commit) แล้ว worker เรียก `ProcessCycle()` ก่อน TP/Normal Entry — ตรวจแล้วว่าไม่มีทางค้างที่ `WAIT_ANCHOR_BOOTSTRAP` แบบไม่มี worker

### 10.2 ANCHOR_MIRROR_REFRESH_PENDING (item 2, Architecture §8.6)

- `RefreshAnchorMirror()` ที่ล้มเหลวจะตั้ง status `ANCHOR_MIRROR_REFRESH_PENDING` และคง expected projection ไว้ให้ retry
- EA แยก **`g_runtime_ready`** (management/TP/close ทำงานได้) ออกจาก **`g_entry_gate_open`** (เปิด Position ใหม่ได้) — สถานะนี้ปิดเฉพาะ entry gate
- `RunMirrorRepair()` สำเร็จ → กลับ `READY`, เปิด entry gate; ไม่มีการส่ง Entry Request ระหว่างรอ และไม่ปิดกั้น TP/close
- หลัง `ANCHOR_BOOTSTRAP` commit, EA refresh Mirror จาก anchored canonical projection และยืนยันด้วย read-back ก่อนเปิด gate

### 10.3 Non-retryable close rejection (item 3)

`AttemptOneClose()` จำแนก retcode: retryable = `0` (ยังไม่มีคำตอบ), `REQUOTE`, `TIMEOUT`, `PRICE_CHANGED`, `PRICE_OFF`, `TOO_MANY_REQUESTS`, `CONNECTION`, `POSITION_CLOSED`, `CLOSE_ORDER_EXIST`, `DONE`, `DONE_PARTIAL`, `PLACED`; นอกนั้นเป็น documented rejection → persist `close_status = ERROR` แล้ว `RESET_CLOSE_ERROR` ทันที โดย `error_stage = CLOSE_REJECTED_<retcode>` และไม่มีการยิงซ้ำ

### 10.4 TP protection ก่อน Normal Entry (item 4)

`RunRuntimeCycle()` เรียงใหม่: Deal evidence → reconcile → **POST_RESET entry** → **TP protection** → Normal Entry และถ้ามี `PROTECTION_CYCLE_ERROR` หรือ `IsProtectionError()` ใน cycle เดียวกัน จะ `return` ก่อนถึง Normal Entry (ไม่มี Entry ใหม่ใน cycle ที่ TP error)

หมายเหตุ: ไม่ได้ตั้ง `g_entry_gate_open = false` ถาวรในกรณีนี้ เพราะ `g_tp_manager` ถือ protection error แบบ sticky อยู่แล้วจนกว่าจะอ่าน TP จาก broker ใหม่แล้วยืนยันได้ — gate จึงถูกปิดตลอดช่วงที่ error ยังอยู่ และเปิดกลับได้เองเมื่อ TP กลับมา healthy (ไม่ต้องรีสตาร์ต EA)

### 10.5 IsMirrorRepairOrigin() (item 5)

เปลี่ยนเป็น fail-closed ตามคำตัดสิน: ซ่อม Mirror อัตโนมัติได้เฉพาะเมื่อ Canonical มี committed Mode Reset (`HasCommittedModeReset() && has_fixed_lot`) — **ถอดข้อยกเว้น FixedLot-migration-key เดิมออกแล้ว** ไม่ได้ขอ exception ใหม่

ผลข้างเคียงที่ต้องรายงาน CTO: FRESH instance ที่สร้างด้วย atomic `INITIAL_BOOTSTRAP` (epoch 1) ไม่มี Mirror มาก่อน จึงไม่เข้าเงื่อนไขซ่อมอีกต่อไป เพื่อไม่ให้ทุก instance ใหม่ fail closed หลัง restart ผมเพิ่ม **normal write path** (ไม่ใช่ exemption): หลัง `INITIAL_BOOTSTRAP` สำเร็จ EA เขียน Mirror จาก committed projection ด้วย `RefreshAnchorMirror()` + read-back — ตรงกับ §8.1 ที่ Mirror ต้องเปลี่ยนตาม Canonical ใหม่; ถ้า write/read-back ล้มเหลว entry gate ปิดและ retry จาก Canonical

ข้อจำกัดที่ต้องแจ้ง CTO: instance ที่ bootstrap ด้วย `INITIAL_BOOTSTRAP` **ก่อน** การแก้รอบนี้ยังไม่มี Mirror บนเครื่อง เมื่อเปิด EA ใหม่หลังอัปเดตจะ fail closed ที่ `LIFECYCLE_MIRROR` (ไม่มี committed reset history) ซึ่งเป็นพฤติกรรมตามคำตัดสิน แต่ต้องมี operator/CTO ตัดสินว่าจะให้เขียน Mirror ครั้งแรกอย่างไร (เช่น ผ่่าน `WAIT_MIRROR_REPAIR` diagnostic หรือขั้นตอนกู้คืนที่อนุมัติ)

### 10.6 Metadata ผูกกับ Reset Key (item 6)

- `STGKGridPositionOrchestrationRecord` เพิ่ม `close_reset_key`; ไฟล์ metadata เขียน 8 field/record
- `Load()` อ่าน legacy **7-field** ได้ (key ว่าง) โดยไม่รีเซ็ต TP attempts; `Save()` อัปเกรดเป็น 8 field
- ทุกครั้งที่ reserve close attempt จะ stamp `close_reset_key` = pending reset key
- record ที่มี `close_attempts > 0` / `PENDING` / `ERROR` แต่ key ต่างจาก reset ปัจจุบัน → `RESET_CLOSE_UNRESOLVED` ที่ stage `STALE_RESET_METADATA`, ไม่ยิง close และไม่ล้าง record ทิ้ง

### 10.7 Tests (item 7)

เพิ่ม 2 suite ใหม่ (no-trade, fake ports, ไม่มีการส่ง Trade Request จริง):

`Experts/TGK/Tests/Grids/test_grid_mode_reset_close.mq5`

| Case | Covers |
|---|---|
| Legacy 7-field metadata | อ่าน legacy ได้, TP attempts/status/target คงอยู่, key ว่าง, save-upgrade เป็น 8 field |
| Retryable attempts | 3 ครั้งแล้ว exhaustion → `RESET_CLOSE_ERROR` / `ATTEMPTS_EXHAUSTED`, ไม่มีครั้งที่ 4, mapping คงอยู่ |
| Non-retryable rejection | `RESET_CLOSE_ERROR` ทันที, 1 attempt, `close_status = ERROR`, record ผูก reset key, mapping คงอยู่ |
| Restored PENDING | restart แล้วไม่ส่งซ้ำ (`RESET_CLOSE_UNRESOLVED` / `IN_FLIGHT_UNRESOLVED`), ปลดเมื่อ snapshot พิสูจน์ว่าปิดแล้ว → commit |
| Stale reset key | `RESET_CLOSE_UNRESOLVED` / `STALE_RESET_METADATA`, ไม่ยิง close, record ไม่ถูกล้าง |
| Partial close | volume ลดเหลือครึ่งแต่ Position ยังอยู่ → mapping คงอยู่, attempt ถัดไปยิงได้ (attempt 2) |
| Full close | snapshot พิสูจน์ Full Close → mapping 0 → commit, epoch +1, mode ใหม่ |

`Experts/TGK/Tests/Grids/test_grid_post_reset_entry.mq5`

| Case | Covers |
|---|---|
| Fresh store | pre-config store ไม่ใช่ POST_RESET origin → `RECOVERY_ERROR`, ไม่ส่ง request |
| Anchored state | anchored canonical → `BOOTSTRAPPED`, ไม่มี request |
| Intent | นอก Bounds ไม่ส่ง; ใน Bounds ส่ง 1 ครั้งด้วย canonical config (SELL, step 10, bounds 3900/4100, lot canonical), `post_reset = true`, epoch 2; unresolved ไม่ส่งซ้ำ |
| No-fill | finalized NO_FILL เคลียร์แล้วกลับ IDLE, epoch ยัง 2, request ถัดไปส่งได้ (send ครั้งที่ 2) |
| Anchor bootstrap | FILLED → `ANCHOR_BOOTSTRAP` committed, epoch ยัง 2, anchor = fill จริง, mode ยัง SELL, geometry + mapping ถูกสร้าง |

### 10.8 Compile evidence (Implementer)

คอมไพล์ **35 โปรแกรม** (`TGK_GridV1.mq5` + test ทั้งหมด 34 ตัว รวม `Framework` 2 ตัว) = **0 errors, 0 warnings ทุกตัว** (`GATE_FAIL=0`), ลบ `compile.log` ทุกครั้ง, `git diff --check` ผ่าน

หลังการแก้ครั้งสุดท้าย (ลบการปิด entry gate ถาวรเมื่อ TP error และเพิ่มการเขียน Mirror หลัง `INITIAL_BOOTSTRAP`) คอมไพล์ซ้ำ 8 โปรแกรมที่ได้รับผลกระทบโดยตรง — `TGK_GridV1`, `test_grid_mode_reset_close`, `test_grid_post_reset_entry`, `test_grid_mode_reset`, `test_grid_bootstrap_recovery`, `test_grid_initial_entry`, `test_grid_position_management`, `test_grid_open_position_reconciliation` = **0 errors, 0 warnings ทุกตัว** (`GATE_FAIL=0`)

### 10.9 Limitations

- Implementer **ไม่รัน MT5 test suite** และไม่รัน full no-trade Grid Regression — PO เป็นผู้รันและรายงานผล (ผลรอบนี้ดู §10.10)
- พฤติกรรมระดับ EA (ลำดับ worker, gate isolation ระหว่าง Mirror refresh pending กับ TP/close, การเขียน Mirror หลัง INITIAL_BOOTSTRAP) ยังไม่มี automated test ในรอบนี้ — ต้องยืนยันด้วยการอ่านโค้ด/Scenario test ของ PO
- §7 gaps 3, 5, 7 ยังคงเดิม (orchestrator-with-Position coverage เพิ่มบางส่วนใน §10.7 แต่ MR/MT ยังต้อง map, `PruneExcept` retention rule, Step-Reset/Inputs-only diagnostics)
- ไม่มี commit/push; staged/untracked เดิมไม่ถูกแตะ

### 10.10 PO verification หลัง remediation รอบแรก (2026-12-06)

Product Owner รัน no-trade test **ทุกไฟล์** หลังการแก้ใน §10 (รวม 2 suite ใหม่ `test_grid_mode_reset_close` และ `test_grid_post_reset_entry`) และรายงานว่า **ผ่านทุกไฟล์** (ไม่มี failure ค้าง)

- Implementer ไม่ได้รัน suite เหล่านี้เอง; ตัวเลข test/assertion ต่อ suite ให้ PO แนบในรายงานผลรอบนี้ถ้าต้องการบันทึกเป็นตัวเลข
- ยังไม่มี automated test สำหรับพฤติกรรมระดับ EA (§10.9 ข้อ 2) — การยืนยันส่วนนี้ยังขึ้นกับการอ่านโค้ด/Scenario ของ PO และการ review ของ CTO
- §7 gaps 3, 5, 7 ยังคงเปิดอยู่ตามเดิม
- ยังไม่มี commit/push

ผลรอบนี้ถูกใช้เป็น User Verification ของ CTO Code Review รอบแรก; ผลของรอบสองอยู่ที่ §11

---

## 11. CTO Code Review round 2 — remediation (2026-12-06)

ผลตรวจรอบสอง: **REQUEST CHANGES** — `TGK_GridV1.mq5` ตั้ง `g_post_reset_active = true` แต่ยังเรียก `g_post_reset.ProcessCycle()` ผ่านเงื่อนไข `g_post_reset_active && g_entry_gate_open` ซึ่ง `g_entry_gate_open` เป็น false ตลอด `WAIT_ANCHOR_BOOTSTRAP` ทำให้ POST_RESET Initial Entry ส่งคำสั่งสร้าง Anchor ไม่ได้ทั้งหลัง Mode Reset และหลัง Restart

### 11.1 Finding Closure Matrix

| ID | Required correction | Acceptance condition | Code / test location | Evidence | Status |
|---|---|---|---|---|---|
| CR2-01 | แยกสิทธิ์ POST_RESET Initial Entry ออกจาก Normal Entry Gate | worker POST_RESET ทำงานได้เมื่อ Bootstrap = `WAIT_ANCHOR_BOOTSTRAP` และไม่ขึ้นกับ `g_entry_gate_open` | `Include/BotTrade/Grid/GridRuntimeGates.mqh` (`post_reset_entry_open`), `TGK_GridV1.mq5` (`ApplyRuntimeGates()`, step 4 ใช้ `if(g_post_reset_entry_open)`) | `test_grid_ea_runtime_gates.mq5` เคส post-reset commit และ restart-while-anchorless | FIXED |
| CR2-02 | อนุญาตเฉพาะ POST_RESET Initial Entry ตาม Canonical Config ที่บันทึกไว้ | request สร้างจาก `TryGetAnchorlessConfig` + `HasCommittedModeReset` เท่านั้น; runtime ที่ fail/ไม่ init ไม่ส่ง | `GridPostResetEntryRuntime.mqh` (ไม่แก้ในรอบนี้) + gate ปิดเมื่อ status เป็น `BLOCKED`/`RECOVERY_ERROR` | `test_grid_ea_runtime_gates.mq5` เคส `RunPostResetFailureIsClosed`; `test_grid_post_reset_entry.mq5` ยืนยัน payload จาก canonical | FIXED |
| CR2-03 | ห้ามเปิด Normal Entry ก่อน ANCHOR_BOOTSTRAP สำเร็จและ Mirror ผ่านการตรวจสอบ | Normal Entry เปิดเฉพาะ Bootstrap status `READY`/`WAIT_INITIAL_ENTRY`; `WAIT_ANCHOR_BOOTSTRAP` และ `ANCHOR_MIRROR_REFRESH_PENDING` ปิด; unknown status ปิดทุก gate | `GridRuntimeGates.mqh`, `TGK_GridV1.mq5` | `test_grid_ea_runtime_gates.mq5` เคส `RunReadyOpensNormalEntry`, `RunAnchorRefreshPending`, `RunFailClosedStatuses` | FIXED |
| CR2-04 | เพิ่ม Test ระดับ EA ทั้งหลัง Reset และหลัง Restart | มี no-trade test ที่ยืนยัน gate ทั้งสองเส้นทาง และยืนยันว่าเงื่อนไขเดิม (post_reset_active && normal gate) ใช้ไม่ได้ | `Experts/TGK/Tests/Grids/test_grid_ea_runtime_gates.mq5` (ใหม่, 10 tests) | compile 0/0; PO ต้องรัน | FIXED (implementation) / PO test pending |
| CR2-05 | ตรวจสอบและยืนยัน Metadata retention ตาม Architecture §11.1 | record ที่ผูก reset key ของ reset ที่ยัง pending ต้องไม่ถูก prune แม้ Mapping หาย; prune ได้เมื่อ reset จบ; อ่าน pending reset ไม่ได้ = fail closed | `GridPositionProtection.mqh`: `PruneExcept(..., pending_reset_key)` + TP manager ส่ง pending key จาก `TryGetPendingModeReset` | `test_grid_mode_reset_close.mq5` เคส `RunPendingResetMetadataRetention` | FIXED |
| CR2-06 | ปรับสถานะ Gate C ใน Architecture §13 ให้ตรงจริง | §13 และ header แสดง Gate C = cleared 2026-12-04 + สถานะ implementation/review ปัจจุบัน | `MODE_RESET_CTO_ARCHITECTURE.md` §13 และบรรทัดสถานะหัวเอกสาร | ตรวจเอกสารแล้ว | FIXED |
| CR2-07 | อัปเดต IMPLEMENTATION_REPORT ตามผลแก้จริง | รายงานตรงกับ source/test/หลักฐาน compile | ไฟล์นี้ §11 | ตรวจด้วยการอ่าน diff | FIXED |

### 11.2 Requirement-to-Code Trace (EA wiring)

1. `OnInit()` → `g_bootstrap.Run()` คืน status → `ApplyRuntimeGates(status)` (ผ่าน `TGKGridResolveRuntimeGates`)
   - `WAIT_ANCHOR_BOOTSTRAP` → `runtime_ready = true`, `normal_entry_open = false`, `post_reset_entry_open = (post_reset_active && post_reset status ยังค้าง Anchor)`
   - หลัง `g_post_reset.Initialize()/Restore()` เรียก `ApplyRuntimeGates(status)` อีกครั้ง เพราะ `post_reset_active` เพิ่งรู้ค่า
2. `RunRuntimeCycle()` → `if(g_post_reset_entry_open) g_post_reset.ProcessCycle(...)` — ไม่มี `g_entry_gate_open` ในเงื่อนไขแล้ว; `post_reset_cycle = true` ทำให้ Normal Entry ไม่ถูกประเมินในรอบเดียวกัน
3. `RunModeResetCycle()` หลัง commit → `ApplyRuntimeGates(status)` → เริ่ม POST_RESET runtime (ถ้า `WAIT_ANCHOR_BOOTSTRAP`) → `ApplyRuntimeGates(status)` อีกครั้ง
4. หลัง `POST_RESET_BOOTSTRAPPED` → `g_post_reset_active = false`, `g_post_reset_entry_open = false` → `RefreshAnchorMirror()` + read-back → เปิด `g_entry_gate_open` เฉพาะเมื่อ proved
5. `RunMirrorRepairCycle()` และ step retry ของ anchor refresh → `ApplyRuntimeGates(...)` แทนการ set flag เอง (เดิม `RunModeResetCycle` ไม่นับ `ANCHOR_MIRROR_REFRESH_PENDING` ใน `g_runtime_ready` ทำให้ TP/close และ retry path หยุด — แก้แล้ว)
6. Unknown Bootstrap status → resolver คืน false → ทุก gate ปิด

### 11.3 API Semantics Audit

- `ArrayResize`/array ref params: `PruneExcept(string &identifiers[], bool &changed, string pending_reset_key = "")` — MQL5 รองรับ default parameter แบบ scalar; ผู้เรียกเดิม 2 argument ยัง compile ได้ (ยืนยันด้วย compile 0/0 ของทุกโปรแกรมที่ include)
- `CTGKGridEntryMappingReducer::TryGetPendingModeReset(bool&, projection&)` — คืน false เมื่อ runtime view ไม่ healthy; TP manager ถือเป็น fail closed (`Fail("", outcome)`) ไม่ prune ต่อ
- struct return by value (`STGKGridRuntimeGateState Resolve(...)` ใน test) — MQL5 คอมไพล์ผ่าน 0/0
- `g_post_reset.Status()` ก่อน `Initialize()` คืนค่า enum ที่ตั้งใน constructor (`BLOCKED`) ไม่ใช่ค่า uninitialized
- `RunMirrorRepair()` สำเร็จเมื่อ status เป็น `ANCHOR_MIRROR_REFRESH_PENDING` จะตั้ง Bootstrap status เป็น `READY`; resolver จึงเปิด Normal Entry ได้หลัง read-back proof เท่านั้น

### 11.4 Adversarial Review (challenged cases)

| กรณี | ผล |
|---|---|
| `WAIT_ANCHOR_BOOTSTRAP` + POST_RESET runtime ไม่ถูก init (เช่น `Initialize()` fail) | gate ปิด (post_reset_active=false/status BLOCKED) — ไม่ส่ง request |
| POST_RESET runtime `RECOVERY_ERROR` | resolver ปิดทุก entry gate; EA `return` ก่อน TP/Normal Entry |
| Bootstrap status แปลก/unrecognized | resolver คืน false → ทุก gate ปิด |
| `ANCHOR_MIRROR_REFRESH_PENDING` แต่ canonical anchored | Normal Entry ปิด, TP/close ทำงาน (runtime_ready true) |
| restart ระหว่าง POST_RESET request ค้าง | `Restore()` → `REQUEST_UNRESOLVED`/`FILL_PENDING`/`RESOLUTION_PENDING` → ยัง authorized แต่ `ProcessCycle` ไม่ส่งซ้ำ (test เดิม §10.7) |
| reset pending แต่ Mapping หายหมด | metadata record ที่ key ตรง pending ถูกเก็บไว้; pending reset อ่านไม่ได้ → TP cycle fail closed |
| bootstrap status READY แต่ post_reset_active ค้าง true | resolver ปิด post_reset gate เพราะ status ไม่ใช่ `WAIT_ANCHOR_BOOTSTRAP` |

### 11.5 Acceptance Evidence Audit

- CR2-01..03: หลักฐานเป็น unit test ของ resolver ที่ EA ใช้จริง (import เดียวกัน) ไม่ใช่การอ่านโค้ด — แต่ยังไม่ใช่ runtime test ของ EA บน MT5; การยืนยันระดับ EA จริงยังต้องอาศัย Scenario ของ PO/CTO
- CR2-04: test ใหม่ 10 tests — Implementer ไม่ได้รันเอง; Product Owner รันแล้วและรายงาน PASS (2026-12-06)
- CR2-05: test ใหม่ 1 test ใน `test_grid_mode_reset_close` — หลังแก้ fixture ตาม §11.8 Product Owner รันแล้วและรายงาน PASS (2026-12-06)
- CR2-06/07: เอกสารตรวจด้วยการอ่าน diff; `git diff --check` ผ่าน

### 11.6 Compile evidence (Implementer, 2026-12-06)

คอมไพล์ด้วย environment ตาม AGENTS.md (`WINEPREFIX=$HOME/wine-python-mt5`, `/inc:` = repo root) 6 โปรแกรมที่ได้รับผลกระทบ:

| Program | Result |
|---|---|
| `Experts/TGK/TGK_GridV1.mq5` | 0 errors, 0 warnings |
| `Experts/TGK/Tests/Grids/test_grid_ea_runtime_gates.mq5` (ใหม่) | 0 errors, 0 warnings |
| `Experts/TGK/Tests/Grids/test_grid_mode_reset.mq5` | 0 errors, 0 warnings |
| `Experts/TGK/Tests/Grids/test_grid_mode_reset_close.mq5` | 0 errors, 0 warnings |
| `Experts/TGK/Tests/Grids/test_grid_post_reset_entry.mq5` | 0 errors, 0 warnings |
| `Experts/TGK/Tests/Grids/test_grid_position_management.mq5` | 0 errors, 0 warnings |

`GATE_FAIL=0`; `compile.log` ถูกลบหลังทุกครั้ง. `GridPositionProtection.mqh` ถูก include โดย `GridModeResetOrchestrator.mqh` และ EA — โปรแกรมที่ include orchestrator ถูกคอมไพล์ครบทั้งหมดข้างต้น

### 11.7 Changed files (รอบนี้)

| Path | Change |
|---|---|
| `Include/BotTrade/Grid/GridRuntimeGates.mqh` | **new** — pure gate resolver แยก POST_RESET Initial Entry ออกจาก Normal Entry |
| `Experts/TGK/TGK_GridV1.mq5` | `ApplyRuntimeGates()` + `g_post_reset_entry_open`; worker POST_RESET ใช้ gate ของตัวเอง; ลบ manual flag assignment ที่ซ้ำ |
| `Include/BotTrade/Grid/GridPositionProtection.mqh` | `PruneExcept()` รับ `pending_reset_key` และเก็บ record ของ reset ที่ยัง pending; TP manager ส่ง pending key |
| `Experts/TGK/Tests/Grids/test_grid_ea_runtime_gates.mq5` | **new** — 10 EA-gate tests |
| `Experts/TGK/Tests/Grids/test_grid_mode_reset_close.mq5` | เพิ่มเคส `RunPendingResetMetadataRetention` |
| `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/MODE_RESET_CTO_ARCHITECTURE.md` | §13 Gate C + header status ตรงกับสถานะจริง |
| `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/IMPLEMENTATION_REPORT.md` | §11 (รายงานนี้) + สถานะหัวเอกสาร |

Git: ไม่มี commit/push/stage/unstage/reset/clean/stash; ไฟล์ staged เดิมของผู้ใช้ยังอยู่ครบ (ตรวจ `git status --short --untracked-files=all` ก่อนและหลังงาน) — ไฟล์ใหม่ 2 ไฟล์เป็น untracked ตามนโยบาย

### 11.8 Limitations / next owner

- Implementer **ไม่รัน** MT5 test suite; Product Owner รัน `test_grid_ea_runtime_gates`, `test_grid_mode_reset_close` และ full no-trade Grid Regression แล้วรายงานว่า **ผ่านหมด** (2026-12-06)
- (2026-12-06) PO รัน `test_grid_mode_reset_close` แล้วพบ 1 test / 6 assertions failed ใน `RunPendingResetMetadataRetention` ทั้งหมด: fixture ใช้ `position_identifier` ที่ไม่ใช่เลขฐานสิบ (`POS_RESET`/`POS_PLAIN`) ซึ่ง `StoreRecord()` ปฏิเสธตั้งแต่แรก record จึงไม่ถูกเก็บ และ absence assertion ใช้ `GetRecord()` ที่คืน default record เมื่อไม่พบ; แก้เฉพาะ test (identifier เป็นเลขฐานสิบ, absence ใช้ `FindIndex() < 0`) — ไม่มีการเปลี่ยน Production code; compile ไฟล์ test 0 errors/0 warnings; PO รันซ้ำแล้วผ่าน
- gate resolver ครอบคลุมการตัดสินสถานะ แต่ไม่ได้จำลอง `OnInit`/`OnTimer` ทั้งหมดของ EA; พฤติกรรม Broker/Quote จริงยังต้องยืนยันด้วย Scenario test
- §7 gaps 3 (orchestrator-with-Position mapping ของ MR/MT), 7 (Step Reset / Inputs-only diagnostics) ยังเปิด; gap 5 (`PruneExcept` retention / MR-27) ปิดในรอบนี้ — การจัดชั้นปิด/เลื่อนและเหตุผลอยู่ใน §7 (acceptance classification), §7.1 และ §7.2
- ประเด็น §10.5 (instance ที่ bootstrap ก่อนการแก้ยังไม่มี Mirror → fail closed `LIFECYCLE_MIRROR`) ยังรอการตัดสินของ CTO — สรุปผลกระทบและทางเลือกอยู่ใน §12.3

---

## 12. CTO Code Review round 3 — documentation remediation (2026-12-06)

ผลตรวจรอบสาม: **REQUEST CHANGES** และจำกัดขอบเขตไว้ที่เอกสาร/ความเรียบร้อยของไฟล์ — ไม่มี finding ที่ระบุว่าพฤติกรรมระบบผิด. Implementer แก้เฉพาะเอกสารตาม §12.1; **ไม่มีการแก้ Source Code หรือ Test ใด ๆ ในรอบนี้** และไม่มีการเปลี่ยนข้อกำหนดที่ Product Owner อนุมัติ.

### 12.1 Findings และสิ่งที่แก้

| ID | Finding | การแก้ | หลักฐาน |
|---|---|---|---|
| CR3-01 | สถานะ gap ระหว่าง §7 กับ §11 ไม่ตรงกัน และไม่ระบุว่าข้อใดขวางการปิด WP-06D / ข้อใดเลื่อนได้ | §7 เปลี่ยนเป็น acceptance classification table + §7.1 (Gap 3 แยก 3a/3b) + §7.2 (Gap 7 เหตุผลการเลื่อน); Gap 5 ระบุหลักฐานปิดจริง (ไม่เปลี่ยนสถานะเป็นปิดโดยไม่มีหลักฐาน) | ไฟล์นี้ §7, §7.1, §7.2, §11.1, §11.5 |
| CR3-02 | หัวเอกสาร Architecture และ §13 ไม่ตรงสถานะ Review รอบ 3 | ปรับบรรทัดสถานะหัวเอกสารและเพิ่ม bullet documentation status ใน §13; ข้อความ Gate C และข้อกำหนดที่ PO อนุมัติไม่ถูกแก้ | `MODE_RESET_CTO_ARCHITECTURE.md` หัวเอกสาร + §13 |
| CR3-03 | `git diff --cached --check` ไม่ผ่านจาก trailing whitespace 4 จุดใน handoff | แปลง metadata 4 บรรทัดแรกของ handoff เป็น bullet list (ไม่ใช้ trailing spaces) — working tree ไม่มี trailing whitespace แล้ว | §12.2 |

### 12.2 Git checks (Implementer, 2026-12-06)

| คำสั่ง | ผล | หมายเหตุ |
|---|---|---|
| `git diff --check` | exit 0, ไม่มี output | ไม่มีการเพิ่มบรรทัดที่มี trailing whitespace ใน working tree |
| `git diff --cached --check` | **exit 2 — ยังรายงาน 4 บรรทัดเดิม (handoff บรรทัด 3–6)** | ตัว check นี้ตรวจ snapshot ใน index ซึ่งยังมีเนื้อหาเก่า; การแก้ index ต้องใช้ `git add` ซึ่งถูกห้ามในรอบนี้ — ดูด้านล่าง |
| `grep -nE ' +$' FREEBUFF_IMPLEMENTATION_HANDOFF.md` | 0 บรรทัด | ไฟล์ใน working tree สะอาด ไม่มี trailing whitespace |
| `git diff --stat -- Experts Include` | ว่าง | ไม่มีการแก้ Source Code ในรอบนี้ |

**ข้อจำกัดที่ต้องรายงาน CTO:** finding CR3-03 แก้ที่ตัวไฟล์แล้ว (0 trailing whitespace ใน working tree) แต่ `git diff --cached --check` ยัง fail เพราะ index ยังถือ blob เดิมของ handoff ที่ staged ไว้ก่อนรอบนี้. ตามข้อห้าม §4 (ห้าม stage/unstage) Implementer ไม่สามารถอัปเดต index ได้. ขั้นตอนปิด finding นี้คือ owner รัน `git add Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/FREEBUFF_IMPLEMENTATION_HANDOFF.md` หนึ่งครั้ง (หรือ stage ทั้งชุดตามปกติก่อน commit) แล้ว `git diff --cached --check` จะผ่าน — ไม่ต้องแก้ไฟล์เพิ่มเติม

ไม่มี commit / push / stage / unstage / reset / clean / stash ในรอบนี้; ไฟล์ staged/unstaged คงอยู่ตามเดิม (handoff ยัง staged และปรากฏเป็น `AM` เพราะ working tree ถูกแก้ 4 บรรทัดแรก).

### 12.3 ประเด็นรอ CTO ตัดสิน: instance เก่าที่ bootstrap ก่อนการแก้และไม่มี Mirror

**สถานะปัจจุบัน (ไม่เปลี่ยนพฤติกรรม):** instance ที่ bootstrap ด้วย `INITIAL_BOOTSTRAP` ก่อน remediation รอบแรกไม่มี Lifecycle Mirror บนเครื่อง; หลังอัปเดต `IsMirrorRepairOrigin()` อนุญาตซ่อมเฉพาะเมื่อ Canonical มี committed Mode Reset ซึ่ง instance เหล่านี้ไม่มี → Bootstrap จบที่ `LIFECYCLE_MIRROR` / `RECOVERY_ERROR` และไม่เขียน Mirror ใหม่.

**ผลกระทบ:**
- ไม่เปิด Position ใหม่ — ถูกต้องตามคำตัดสิน fail-closed
- `g_runtime_ready = false` → worker จัดการ Position/TP/close ไม่ทำงาน; Position ที่ค้างอยู่ต้องบริหารด้วยมือจนกว่าจะแก้สถานะได้
- ไม่มีข้อมูลสูญหาย: Canonical Snapshot/Journal ยังครบและไม่ถูกแก้

**แนวทางที่เป็นไปได้ (ยังไม่เลือก — รอ CTO):**

| ทางเลือก | ลักษณะ | ข้อดี | ข้อเสีย |
|---|---|---|---|
| A. คงพฤติกรรมเดิม | operator แก้สถานะด้วยขั้นตอนที่อนุมัติแล้ว (เช่น ผ่าน committed reset history) หรือสร้าง instance ใหม่ | ไม่เพิ่มโค้ด/พื้นผิวความเสี่ยง; ไม่ขัดคำตัดสิน §10.5 | instance เก่าจัดการ Position ไม่ได้ระหว่างรอ; ต้องมี runbook ที่ชัดเจน |
| B. ช่องทางกู้คืนแบบ operator ยืนยัน | คำสั่ง/Input เฉพาะกิจที่เขียน Mirror จาก Canonical **หลัง** operator ยืนยัน และยัง fail closed เมื่อ identity/Magic/FixedLot ไม่ตรง | กู้คืนได้ในที่เกิดเหตุ ไม่ต้องรอรอบ deploy | เพิ่มพื้นผิวคำสั่งใหม่ = เปลี่ยนสัญญาที่ PO อนุมัติ ต้องมี Architecture/TEST_PLAN เพิ่มก่อน |
| C. ขยายเงื่อนไขซ่อม | อนุญาตซ่อมเมื่อ Canonical anchored + `INITIAL_BOOTSTRAP` marker `-` (atomic origin เดิมของ WP-06C.1) | ไม่ต้องมีคำสั่งใหม่; instance เก่ากลับมาใช้งานได้เอง | ย้อนคำตัดสิน §10.5 ที่ CTO สั่งถอด exemption นี้ออก — ต้องมีคำตัดสินใหม่ชัดเจน |

Implementer **ไม่ได้** เปลี่ยนพฤติกรรมใด ๆ ในรอบนี้; ต้องการคำตัดสินก่อนดำเนินการ.

### 12.4 สถานะปัจจุบัน

WP-06D ยังไม่ Done. Gap 3 ยัง **BLOCKING** ตามข้อเสนอใน §7.1; Gap 7 เสนอเลื่อนไป WP ถัดไป (§7.2); ประเด็น §12.3 รอ CTO. formal CTO Code Review รอบ 4 เป็นขั้นถัดไป; ยังไม่มี commit/push. ต่อมา (2026-12-06) Product Owner อนุญาตให้ทำ Gap 3 — หลักฐานและตาราง traceability อยู่ใน §13.

---

## 13. Gap 3 closure — traceability และ integrated coverage (2026-12-06)

สถานะ: **ส่งหลักฐานเพื่อให้ CTO ตรวจ ไม่ใช่การอนุมัติตนเอง**. ไม่มีการแก้ Production Code, ไม่เปลี่ยน retry/reset/TP/Mapping/Mirror/runtime-gate policy และไม่มีการ commit/push. Gap 3 ยังไม่ถูกปิดอย่างเป็นทางการจนกว่า CTO จะยอมรับและ Product Owner รัน MT5 test

### 13.1 Changed files (รอบ Gap 3)

| Path | Change | Purpose |
|---|---|---|
| `Experts/TGK/Tests/Grids/test_grid_mode_reset_integration.mq5` | **new** | 6 no-trade integrated cases: Orchestrator + canonical Reducer/durable close path + TP Manager/shared metadata owner + fresh snapshot; หนึ่งเคส pin ข้อขัดแย้ง WP-05C §8.2 (§13.8) |

ไม่มีการแก้ `Include/` หรือ `Experts/TGK/TGK_GridV1.mq5`: `git diff --stat -- Include Experts/TGK/TGK_GridV1.mq5` ว่าง. ไม่มีการแก้ไฟล์ test เดิม.

### 13.2 Gap 3a — requirement-to-test traceability

ระดับ test: **integrated** = production Orchestrator + production Reducer/Snapshot Storage + production Snapshot Acquirer/TP Manager พร้อม fake เฉพาะ external boundary; **orchestrator** = production Orchestrator/Reducer แต่ไม่มี TP worker; **Bootstrap** = production Bootstrap fixture; **EA gate** = ฟังก์ชัน gate ระดับ EA.

| ID | Intent (ย่อ) | Test file / case ที่พิสูจน์ | ระดับ | สถานะ | ข้อจำกัด |
|---|---|---|---|---|---|
| MR-06 | durable close reservation ก่อนเรียก Close, counter รอด restart, no same-cycle duplicate | `test_grid_mode_reset_integration` / `RunRetryStateSurvivesRestart`; `test_grid_mode_reset_close` / `RunRetryableAttemptsExhausted` | integrated; orchestrator | added; existing | restart จำลองด้วย object ใหม่บน store เดียว ไม่ใช่ process crash จริง |
| MR-07 | crash ระหว่าง IN_FLIGHT → ห้าม resend; คลุมเครือ = fail closed | `test_grid_mode_reset_integration` / `RunRetryStateSurvivesRestart`; `test_grid_mode_reset_close` / `RunRestoredUnresolvedAttempt` | integrated; orchestrator | added; existing | เช่นเดียวกับ MR-06 (fake restart) |
| MR-08 | exact ownership; foreign/manual/other-instance ไม่ถูกปิด | `test_grid_mode_reset_integration` / `RunIntegratedMultiPositionReset` | integrated | added | foreign Position ต่าง Magic บน Symbol เดียวกัน; ไม่มี foreign Symbol case ในชุดนี้ |
| MR-09 | partial close คง Mapping/ACTIVE และ retry cycle ถัดไป | `test_grid_mode_reset_close` / `RunPartialCloseRetry` | orchestrator | existing | ไม่ได้รัน TP worker ร่วมในเคส partial volume |
| MR-10 | Full Close จาก stable absence + durable reason-free event | `test_grid_mode_reset_integration` / `RunIntegratedMultiPositionReset`; `test_grid_mode_reset_close` / `RunFullCloseCommits` | integrated | added; existing | — |
| MR-11 | 3 attempts/non-retryable → RESET_CLOSE_ERROR, pending+Mapping คงอยู่, no commit | `test_grid_mode_reset_integration` / `RunRetryExhaustionKeepsPendingAndMappings`; `test_grid_mode_reset_close` / `RunNonRetryableRejection` | integrated; orchestrator | added; existing | เคส existing ของ non-retryable ไม่ได้ assert การคงอยู่ของ pending reset; เคส exhaustion ใหม่ assert ครบ |
| MR-12 | flat proof ไม่ครบ/unstable → ห้าม commit | `test_grid_mode_reset_integration` / `RunIncompleteAndUnstableSnapshotBlocks` | integrated | added | ครอบคลุม failed property read (INVALID) และ scan-pair mismatch (UNSTABLE) |
| MR-13 | MODE_RESET_COMMITTED atomic: Mode/Step/Bounds + epoch N+1, FixedLot เดิม | `test_grid_mode_reset_integration` / `RunIntegratedMultiPositionReset` | integrated | added | ไม่มี crash-replay variant (MR-14 อยู่นอก scope ของ Gap 3) |
| MR-22 | shared TP/Reset metadata owner; write ของกันไม่ clobber counter | `test_grid_mode_reset_integration` / `RunIntegratedMultiPositionReset` | integrated | added | ตรวจ protection attempts/status หลัง orchestrator เขียน close attempts |
| MR-23 | persistence failure → ห้ามส่ง Close ด้วย state ที่ไม่ durable | `test_grid_mode_reset_integration` / `RunMetadataPersistenceFailureSendsNoClose` | integrated | added | inject เฉพาะ metadata store failure; journal append failure ไม่ได้ inject |
| MR-27 | Reset-owned retry metadata คงอยู่จน reset จบ | `test_grid_mode_reset_close` / `RunPendingResetMetadataRetention` | unit (production metadata owner + memory store) | existing | ไม่ได้ผูกกับ live Mapping/Orchestrator cycle ใน suite เดียว |
| MR-31 | restart ด้วย IN_FLIGHT ที่ยังคลุมเครือ → RESET_CLOSE_UNRESOLVED, gate ปิด | `test_grid_mode_reset_integration` / `RunRetryStateSurvivesRestart`; `test_grid_mode_reset_close` / `RunRestoredUnresolvedAttempt` | integrated; orchestrator | added; existing | — |
| MR-32 | restart ที่พิสูจน์ Full Closed ได้ → reconcile แล้วไปต่อโดยไม่ยิง Close ซ้ำ | `test_grid_mode_reset_integration` / `RunRetryStateSurvivesRestart` (ท้ายเคส) | integrated | added | การพิสูจน์ "conclusive" ทำผ่าน stable snapshot ทั้ง instance; ไม่ได้อ่าน Order/Deal history |
| MR-34 | TP worker ข้าม Reset-owned Identifier ในรอบเดียวกัน | `test_grid_mode_reset_integration` / `RunIntegratedMultiPositionReset` | integrated | added | ตรวจ modify call count และ outcome.modify_attempts = 0 |
| MR-36 | Bootstrap status → worker authorization | `test_grid_ea_runtime_gates` / `RunMaintenanceStatusesEnableOneWorker` | EA gate | existing | เป็น predicate ระดับ status ไม่ได้ bootstrap EA จริงใน MT5 |
| D-07 | Partial Close คง ACTIVE/Mapping | `test_grid_mode_reset_close` / `RunPartialCloseRetry` | orchestrator | existing | ตาม MR-09 |
| D-08 | Close result ไม่ใช่ Full Close | `test_grid_mode_reset_integration` / `RunIntegratedMultiPositionReset` (cycle 1) | integrated | added | Position ยังอยู่ใน snapshot หลัง DONE และ Mapping ยังครบ 2 |
| D-09 | Identifier หายจาก complete/stable snapshot → reason-free Full Close | `test_grid_mode_reset_integration` / `RunIntegratedMultiPositionReset`; `test_grid_mode_reset_close` / `RunFullCloseCommits` | integrated | added; existing | — |
| D-13 | retry policy 3 ครั้ง/1 ครั้งต่อ cycle/restart-safe/แล้ว RESET_CLOSE_ERROR | `test_grid_mode_reset_close` / `RunRetryableAttemptsExhausted`; `test_grid_mode_reset_integration` / `RunRetryStateSurvivesRestart`, `RunRetryExhaustionKeepsPendingAndMappings` | orchestrator; integrated | existing; added | — |
| D-14 | snapshot ไม่ครบ/unstable หรือ storage failure → ห้าม Full Close/commit/rebuild | `test_grid_mode_reset_integration` / `RunIncompleteAndUnstableSnapshotBlocks`, `RunMetadataPersistenceFailureSendsNoClose` | integrated | added | journal/storage append failure ไม่ได้ inject; snapshot + metadata persistence ครอบคลุม |
| MT-1 | anchored canonical ที่ไม่มี committed Mode Reset + Mirror ใช้ไม่ได้ → fail closed, ห้ามซ่อม | `test_grid_bootstrap_recovery` / `A-27` | Bootstrap | existing | A-27 ใช้ stale Mirror (REPAIRABLE_CONFIG_MISMATCH) ไม่ใช่ Mirror **absent** ตรง ๆ; predicate "ไม่มี committed reset → ห้ามซ่อม" ถูกพิสูจน์แล้ว แต่ variant absent ยังไม่มี assertion แยก |
| MT-2 | anchorless canonical + Mirror absent → ไม่ hydrate/ไม่ส่ง request ก่อน prove Mirror | `test_grid_mirror_repair` / `MT-2 anchorless canonical with Mirror absent repairs before any hydration` | Bootstrap + Mirror | **added 2026-12-07** | repair แบบ synchronous สำเร็จในรอบเดียว → สถานะจริงคือ `WAIT_ANCHOR_BOOTSTRAP`; `WAIT_MIRROR_REPAIR` ถูก pin ใน MT-4/MT-7 เมื่อ Mirror เขียนไม่สำเร็จ (ดู §14.3) |
| MT-3 | Schema 2 เทียบ Lower/Upper/Epoch แบบตรงตัว; Schema 1 อ่านได้แต่ซ่อมได้เมื่อมี committed reset history | `test_grid_mirror_repair` / MT-3 (2 tests) | Bootstrap + Mirror | **added 2026-12-07** | ครอบคลุม lower/upper/epoch mismatch, schema 1 + committed history, schema 1 + ไม่มี history → fail closed |
| MT-4 | inject Mirror save failure → คง `WAIT_MIRROR_REPAIR`, ทุก trade worker ปิด | `test_grid_mirror_repair` / MT-4 | Bootstrap + Mirror + gate resolver | **added 2026-12-07** | ผ่าน `SetMirrorSaveFailureForTest`; ไม่ได้จำลองดิสก์เต็ม/สิทธิ์ GV จริง |
| MT-5 | commit marker หาย / เขียน field ไม่ครบ → ABSENT แล้วซ่อมจาก Canonical; partial value ห้ามถูกใช้ | `test_grid_mirror_repair` / MT-5 (4 tests) | Bootstrap + Mirror | **added 2026-12-07** | partial-write สร้างด้วยการเขียน GV ตรงตาม namespace (storage ไม่มี API สำหรับ partial write) |
| MT-6 | repair ไม่เปลี่ยน Canonical epoch/config/mapping/journal | `test_grid_mirror_repair` / MT-6 | Bootstrap + Mirror | **added 2026-12-07** | เทียบ exported snapshot + checkpoint + sequence ก่อน/หลัง |
| MT-7 | repair ล้มติดกัน ≥3 รอบ serialized → คง `WAIT_MIRROR_REPAIR`, zero Trade Request | `test_grid_mirror_repair` / MT-7 | Bootstrap + Mirror + gate resolver | **added 2026-12-07; reworked 2026-12-07 (R1)** | 3 cycle แยกกันจริงผ่าน test-side serialized cycle ที่ reproduce dispatch ของ EA (gate จาก `TGKGridResolveRuntimeGates`); ไม่มี timer จริง — §14.8 |
| MT-8 | schema 1 อ่านได้, schema 2 ไม่ถูกยอมรับแบบ partial/ไม่ downgrade, GV namespace สะอาด | `test_grid_mirror_repair` / MT-8 (4 tests) | Bootstrap + Mirror | **added 2026-12-07** | พฤติกรรม build เก่าต่อ schema 2 จำลองได้เท่าที่ harness อนุญาต (reader ที่ไม่รู้ schema 2 → fail closed, ไม่มี downgrade) |

**สรุป 3a:** MR-06…MR-13, MR-22, MR-23, MR-31, MR-32, MR-34 และ D-07…D-14 มี test ที่แตะ production path จริงตามระดับที่ระบุ. **MT-2…MT-8 มี test แล้ว (2026-12-07, §14)** ใน `test_grid_mirror_repair.mq5`; Product Owner รันแล้ว **PASS 14/14 tests, 267/267 assertions** (§14.5) แต่ **ยังไม่ถือว่าปิด** จนกว่า CTO Review — Implementer ไม่รัน MT5 suite เอง. หลัง CTO Review รอบ 4 ไม่ผ่าน (R1–R3) suite ถูกแก้ตาม finding (MT-7 serialized cycles, per-case cleanup, MT-2 wording) — §14.8 — และ **Product Owner รันไฟล์ปัจจุบันแล้ว PASS 14/14 tests, 542/542 assertions (16:48:35/16:50:23, §14.5)**.

### 13.3 Gap 3b — integrated suite และ mapping กับ scenario ที่กำหนด

`test_grid_mode_reset_integration.mq5` seed canonical จริงผ่าน `CTGKGridInitialEntryRuntime` (Anchor) แล้วเพิ่ม owned Mapping ที่สองผ่าน durable record sequence จริง (`ENTRY_INTENT` → `EXECUTION_RESULT` → `DEAL_ASSOCIATION` → `ENTRY_ORDER_FINALIZED` → `POSITION_MAPPING`) ที่ level 7 (3995, READY สำหรับ BUY) เพื่อไม่ให้เป็น mapping ที่ inject ลำพัง. Position/Trade port และ metadata store เป็น fake เฉพาะ boundary.

| Scenario (handoff §3) | Case / หลักฐาน |
|---|---|
| 1. หลาย owned + foreign, ปิดเฉพาะ owned | `RunIntegratedMultiPositionReset`: snapshot owned = 2 จาก 3 Positions; close เฉพาะ ticket ของ Anchor/Level; foreign Magic ไม่ถูก select/close |
| 2. Close result ไม่ลบ Mapping | cycle 1: `ClosePosition` คืน DONE แต่ Position ยังอยู่ใน snapshot → `PositionCount() == 2`; Full Close เกิดเฉพาะ cycle ที่ snapshot absence + reconciliation batch |
| 3. Partial คง Mapping; Full Close ลบครั้งเดียว | partial: `RunPartialCloseRetry` (existing); Full Close: integrated commit + cycle เพิ่มเติมเป็น IDLE และ journal sequence ไม่เปลี่ยน → ไม่มี event ซ้ำ |
| 4. 3 attempts รวมครั้งแรก, 1/cycle, รอด restart | `RunRetryExhaustionKeepsPendingAndMappings` (counter 1→2→3 แล้ว ERROR, ไม่มีครั้งที่ 4); `RunRetryStateSurvivesRestart` (persisted attempt อ่านกลับหลัง restart) |
| 5. Restored reservation ห้ามส่ง Close ซ้ำ | `RunRetryStateSurvivesRestart`: `HasRestoredInFlight()`, cycle → UNRESOLVED, `close_calls` ไม่เพิ่ม; release เฉพาะเมื่อทั้ง instance พิสูจน์ flat |
| 6. Non-retryable/exhausted → ERROR, คง pending+Mapping, ไม่ commit | `RunRetryExhaustionKeepsPendingAndMappings` (pending key/target + 2 Mappings + mode/epoch เดิม); `RunMetadataPersistenceFailureSendsNoClose` (ไม่มี Close เมื่อ state ไม่ durable) |
| 7. Shared metadata owner + TP skip | `RunIntegratedMultiPositionReset`: TP ตรวจ 2 Positions ก่อน reset; หลัง reset เขียน close attempts ค่า protection attempts/status ยังอยู่; `SetResetOwnedIdentifiers` ทำให้ TP cycle มี modify_attempts = 0 |
| 8. Flat ครบ → commit ครั้งเดียว, foreign ไม่ถูกแตะ | `RunIntegratedMultiPositionReset`: owned ปิดครบ, foreign ยังเปิด → `Acquire()` ยอมรับ stable empty Owned Set → cycle คืน `COMMITTED`, Mapping สุดท้ายถูกล้าง, anchorless config SELL/epoch 2/step 10/bounds 3900–4100, pending หมด, cycle ถัดไป `IDLE`; foreign ไม่เคยถูก Close (close_calls คงที่ 2). เสริมด้วย `RunCommitExactlyOnceWithoutForeign` บนบัญชีว่างจริง |
| Failure: snapshot ไม่ครบ/unstable | `RunIncompleteAndUnstableSnapshotBlocks`: INVALID + stage `SNAPSHOT`, ไม่มี Close/Mapping change/commit |
| Failure: empty owned set ที่ไม่ Stable | `test_grid_open_position_snapshot` C-19…C-22: failed Foreign property read → `INVALID`; Total ไม่ตรง หรือ Owned Set ไม่ตรง → `UNSTABLE`; ไม่มี token/flatness proof ในทุกกรณี (เดิม case นี้ pin empty+foreign เป็น INVALID ซึ่งถูกแทนที่ตาม §13.8) |
| Failure: persistence | `RunMetadataPersistenceFailureSendsNoClose`: ERROR + stage `METADATA`, `close_calls == 0`, pending คงอยู่ |

### 13.4 Compile evidence (Implementer)

| รายการ | ค่า |
|---|---|
| Program | `Experts/TGK/Tests/Grids/test_grid_mode_reset_integration.mq5` |
| Environment | `WINEPREFIX="$HOME/wine-python-mt5"`, `/inc:` = repository root ตาม AGENTS.md |
| Result | `Result: 0 errors, 0 warnings` (MetaEditor64, X64 Regular) — compile ซ้ำหลังปรับ accessor ตามผลรันรอบที่สอง (§13.9) |
| Artifact | `Experts/TGK/Tests/Grids/test_grid_mode_reset_integration.ex5` ถูกสร้าง |

ไม่มีการแก้ `.mqh` หรือ production `.mq5` จึงไม่มี consumer อื่นที่ต้อง compile ใหม่จากรอบนี้; ไฟล์ test เดิมไม่ถูกแก้.

### 13.5 Tests run / not run

- **Implementer ไม่ได้รัน MT5 test suite ใด ๆ** ตาม AGENTS.md.
- **Product Owner รัน 2026-12-06 (รอบแรกของ suite ใหม่):** 5 tests, 3 passed / 2 failed; 128 assertions, 117 passed / 11 failed. ต้นเหตุเดียว: flat-proof เมื่อ owned set ว่างแต่บัญชีมี foreign Position — §13.8. Implementer ปรับโครงสร้าง test (ไม่แก้ production).
- **Product Owner รัน 2026-12-06 (รอบที่สอง, หลังปรับโครงสร้าง 6 cases):** 6 tests, 5 passed / 1 failed; 143 assertions, 134 passed / 9 failed. เคสที่ fail คือ commit-once: **commit สำเร็จจริง** (COMMITTED, Mapping = 0, ไม่มี Close เพิ่ม) แต่ assertion อ่าน config ด้วย anchored accessor หลัง reset ซึ่งถูกต้องแล้วที่ต้อง fail — Implementer แก้ test ให้ใช้ `TryGetAnchorlessConfig` (§13.9).
- **Product Owner รายงาน 2026-12-06 (หลังแก้ accessor): no-trade tests ผ่านทุกไฟล์** — รวม `test_grid_mode_reset_integration` (6 cases) และ full no-trade Grid Regression. Implementer ไม่ได้รันเองและไม่มีตัวเลข assertion ของรอบนี้จากผู้ใช้ จึงไม่บันทึกตัวเลขที่นอกเหนือจากที่รายงาน.
- **สำคัญ (2026-12-06):** หลังผล PASS ข้างต้น มีการเปลี่ยน **Source** ตาม WP-05C correction (§13.8) และเปลี่ยน test ของ scenario 8 — ผล PASS เดิม **ไม่ครอบคลุม** build นี้; Product Owner ต้องรันใหม่ก่อน CTO Review.
- **Product Owner รายงาน 2026-12-07: no-trade tests ผ่านทั้งหมดบน build หลัง WP-05C correction** — รวม `test_grid_mode_reset_integration` (6 cases, scenario 8 = commit สำเร็จขณะ foreign เปิด) และ full no-trade Grid Regression. ระหว่างทางพบ `test_grid_persistence` ล้ม 1 test / 2 assertions จาก **fixture ที่ยังเป็น Mirror Schema 1**; Implementer แก้เฉพาะ fixture (ไม่แตะ Production) แล้ว PO รันซ้ำผ่าน (WP-05C `IMPLEMENTATION_REPORT.md` §17.5). ไม่มีตัวเลข test/assertion ของรอบสุดท้ายส่งมา จึงไม่บันทึกตัวเลขเพิ่ม.

### 13.6 Adversarial review (สรุป)

โจมตีเคสที่สำคัญ:
- **Close DONE = ปิดแล้ว?** ไม่: fixture ไม่ลบ Position เอง (`remove_on_close = false`) และ assert ว่า Mapping ยังอยู่หลัง DONE.
- **Foreign ปนเข้ามา?** ไม่: acquirer กรอง Symbol+Magic, owned = 2 จาก 3, และไม่มี close ticket ของ foreign.
- **TP กับ Reset เขียนทับกัน?** ตรวจว่า protection attempts/status รอดหลัง orchestrator เขียน close attempts และ TP ถูก skip ด้วย Reset-owned list.
- **ส่ง Close ด้วย state ไม่ durable?** metadata Persist fail → ไม่มี Close (`METADATA`).
- **Snapshot ไม่ครบ/unstable?** ทั้ง failed read และ scan-pair mismatch ถูก reject ก่อน Close.
- **Restart แล้วส่งซ้ำ?** reservation ที่ยัง unresolved ไม่ถูกส่งซ้ำ และ release เฉพาะเมื่อ owned ทั้งหมด flat.
- **Commit ซ้ำ?** หลัง commit แล้ว cycle เพิ่มเติมเป็น IDLE และ journal sequence ไม่เปลี่ยน.

ข้อจำกัดที่ยังเปิด: (1) journal/storage append failure ไม่ได้ inject; (2) restart เป็น object ใหม่บน in-memory store ไม่ใช่ process crash จริง; (3) MT-2…MT-8 มี Bootstrap-level coverage แล้วใน `test_grid_mirror_repair.mq5` (§14) และ PO รัน PASS 14/14 tests, 267/267 assertions (2026-12-07) — ตัวเลขนี้เป็นของเวอร์ชันก่อน remediation; ไฟล์ปัจจุบันถูกแก้ตาม R1–R3 (§14.8) และ PO รันแล้ว **PASS 14/14 tests, 542/542 assertions (2026-12-07)**, regression window 16:44–16:52 = 34 suites 0 failed — ข้อจำกัดที่เหลืออยู่ใน §14.6; (4) ไม่ได้ทดสอบ TP modify failure ในชุด integrated นี้ (มีอยู่ที่ `test_grid_position_management`/D-03…D-05 เดิม); (5) ~~commit ขณะมี foreign เปิดทำไม่ได้~~ **แก้แล้ว 2026-12-06** — WP-05C Option A ทำให้ stable empty Owned Set ยอมรับได้ขณะ foreign เปิด (§13.10); ยังต้องรัน Test ใหม่กับ build นี้.

### 13.7 สถานะและ finding closure

| Item | สถานะ | หลักฐาน |
|---|---|---|
| Gap 3a traceability | **FIXED (proposed)** | §13.2 |
| Gap 3b integrated coverage (scenarios 1–8 + failure cases) | **FIXED (proposed) — PO Test PASS 2026-12-07; รอ CTO Review** | §13.3, compile §13.4, §13.5 |
| Scenario 8 (foreign Position open during commit) | **FIXED — WP-05C Option A implemented; PO Test PASS 2026-12-07** | §13.8, §13.10; WP-05C `IMPLEMENTATION_REPORT.md` §17 |
| MT-2…MT-8 Bootstrap-level coverage | **TESTS PASS — Product Owner 2026-12-07, 14/14 tests + 542/542 assertions บนไฟล์หลัง remediation; รอ CTO Review รอบ 5** | §14 + §14.8 (`test_grid_mirror_repair.mq5` แก้ตาม R1–R3, compile 0/0 ฝั่ง Implementer) |
| Gap 7 | **DEFERRED (unchanged)** | §7.2 |

ไม่มี commit/push/stage/unstage/reset/clean/stash. ไฟล์ที่เปลี่ยนในรอบนี้มีเพียง test ใหม่ (untracked) และเอกสารนี้; `git diff --stat -- Include Experts/TGK/TGK_GridV1.mq5` ว่าง.

**Next:** CTO Review รอบ 4 ไม่ผ่าน (R1–R3) → remediation เสร็จ (§14.8) → **Product Owner รันไฟล์ปัจจุบันแล้ว PASS 14/14 tests, 542/542 assertions + regression 34 suites 0 failed (§14.5)** → **CTO Review รอบ 5**; **WP-06D ยังไม่ Done** (Implementer ไม่ปิดเอง).

### 13.9 รอบรันที่สอง — commit สำเร็จ แต่ test อ่าน config ผิด accessor

**ผลรัน (Product Owner, 2026-12-06):** `Tests: 6 total, 5 passed, 1 failed`; `Assertions: 143 total, 134 passed, 9 failed`. ทุก assertion ที่กี่ยวกับ commit ผ่าน: `reset commits once both owned Mappings are proven flat`, `no close request in the commit cycle`, `no Mapping remains`, `an extra cycle is idle after the commit`, `no duplicate commit or close event was appended`.

**สาเหตุ:** หลัง `MODE_RESET_COMMITTED` configuration เป็น **anchorless** (`m_has_anchor = false`) ตามสัญญา `TryGetPersistedConfig()` จึงคืน false โดยเจตนา; test เผลอใช้ accessor นั้นต่อจาก commit ทำให้ struct ทุก field เป็น 0 → 9 assertions (committed config + epoch ซ้ำ) ล้ม. ไม่ใช่ defect ของ Orchestrator หรือ Reducer.

**การแก้ (test เท่านั้น):** `RunCommitExactlyOnceWithoutForeign` เปลี่ยนเป็น `TryGetAnchorlessConfig()` + assert `has_config`, เก็บ mode/step/bounds/epoch/fixed lot จาก anchorless projection และเพิ่ม negative assertion ว่า anchored accessor ต้อง reject หลัง reset. Compile ใหม่ `0 errors, 0 warnings`. **Product Owner รายงานว่า no-trade tests ผ่านทุกไฟล์หลังแก้ (2026-12-06)**; ไม่มี production change ในรอบนี้.

### 13.8 ผลรันของ Product Owner และข้อขัดแย้ง WP-06D §7.4 vs WP-05C §8.2

**ผลรัน (Product Owner, 2026-12-06, ก่อนปรับ test):** `Tests: 5 total, 3 passed, 2 failed`; `Assertions: 128 total, 117 passed, 11 failed`. เคสที่ fail: `RunIntegratedMultiPositionReset` (9 assertions) และ `RunRetryStateSurvivesRestart` (2 assertions) — เป็นต้นเหตุเดียวกันทั้งหมด

**Root cause trace (static, จาก log + source):**
1. cycle ที่ควร commit คืนค่า `3` = `TGK_GRID_RESET_CYCLE_INVALID` (ไม่ใช่จำนวน close request; enum COMMITTED = 2).
2. `CTGKGridModeResetOrchestrator::RunCycle()` → `AcquireSnapshot()` คืน false → status INVALID, `outcome.error_stage = "SNAPSHOT"`; จึงไม่มี commit และ Mapping สุดท้ายคงอยู่ → assertion ที่เหลือ (mode/epoch/step/bounds/idle) ล้มตาม
3. `CTGKGridOpenPositionAcquirer::Acquire()` (`Include/BotTrade/Grid/GridOpenPositionSnapshot.mqh` ประมาณบรรทัด 501–517) ตั้ง `empty_with_nonzero_total` เมื่อ Owned Set ว่างแต่ account total ≠ 0 → retry แล้ว `TGK_GRID_OPEN_POSITION_UNSTABLE` → false
4. เมื่อ owned Position ถูกปิดครบแต่ foreign Position ยังเปิดอยู่ ทุก scan pair จึงถูกปฏิเสธตลอด — ตรงกับ WP-05C IMPLEMENTATION_REPORT SR-03 ที่ระบุว่าเป็นพฤติกรรมตาม SPEC §8.2

**ข้อขัดแย้งของสัญญา:**
- `MODE_RESET_CTO_ARCHITECTURE.md` §7.4: "Foreign/manual/other-instance Positions ไม่ถูกปิดและ**ไม่นับเป็น owned flatness blocker**"
- WP-05C SPEC §8.2 + `IMPLEMENTATION_REPORT` SR-03: Empty Owned Set ยอมรับเฉพาะเมื่อทั้งสอง scan รายงาน account total = 0
- ผลรวม: บนบัญชีที่มี EA อื่น/Position manual เปิดอยู่ Mode Reset จะปิด owned Positions ได้แต่ **ไม่มีวัน commit** (fail closed — ไม่มี commit ผิด แต่ WP-06D AC เรื่อง commit หลัง owned flat ทำให้ไม่ได้ในสภาพแวดล้อมนั้น)

**สิ่งที่ Implementer ทำ (ไม่แก้ Production Code ตาม handoff §4):** ปรับ test เป็น 6 cases — เคส multi-position+foreign pin พฤติกรรม INVALID/`SNAPSHOT`, Mapping คงอยู่, ไม่ commit, foreign ไม่ถูกแตะ; แยก `RunCommitExactlyOnceWithoutForeign` เพื่อพิสูจน์ commit-once/idempotence ภายใต้ WP-05C shape ที่อนุมัติ; เคส restart ใช้ fixture ไม่มี foreign. Compile 0 errors/0 warnings.

**ข้อเสนอ minimal fix (ยังไม่ implement — ต้องมีคำตัดสินเพราะเปลี่ยน WP-05C ที่อนุมัติแล้ว):**
- **Option A (แนะนำ):** ใน `CTGKGridOpenPositionAcquirer::Acquire()` ยอมรับ empty Owned Set เมื่อ (ก) ทั้งสอง scan complete — ทุก Position ที่ enumerate ผ่าน property validation, (ข) `first_total == second_total`, และ (ค) ทุก Position ถูก classify เป็น foreign อย่างสมบูรณ์; ลบ/ผ่อน `empty_with_nonzero_total` โดยคง UNSTABLE ไว้เฉพาะ total mismatch หรือ `SetsMatch()` ไม่ตรง. ความเสี่ยง: ถ้า enumeration “มองข้าม” owned Position ไปเงียบ ๆ ก็จะกลายเป็น empty owned — แต่ CaptureScan ตรวจทุก index/property และ total equality อยู่แล้ว; ต้องเพิ่ม WP-05C test "owned empty + foreign present releases the gate" และแก้ SPEC §8.2/SR-03
- **Option B:** เพิ่ม snapshot status แยก `COMPLETE_EMPTY_OWNED` และให้ reconciliation/orchestrator ยอมรับเป็น flat โดยไม่เปลี่ยน semantics ของ `COMPLETE` เดิม — surface ใหญ่กว่า แต่แยกความหมายชัด

### 13.10 การตัดสินและผลการแก้ (2026-12-06)

**สถานะ: RESOLVED — เลือก Option A.** CTO/PO อนุมัติให้แก้ WP-05C ตาม `WP-05C/FOREIGN_POSITION_FLATNESS_FREEBUFF_HANDOFF.md` (ดู `CTO_GAP3_DECISIONS.md`)

**สิ่งที่เปลี่ยน:**
- `Include/BotTrade/Grid/GridOpenPositionSnapshot.mqh` `Acquire()`: ถอด `empty_with_nonzero_total` ออก; ความ Stable ยังต้อง `first_total == second_total` และ `SetsMatch()` ของ Owned Set; validation อื่นคงเดิมทั้งหมด
- WP-05C SPEC §8.2/§5/§6 และ TEST_PLAN §5.4 อัปเดตเป็นสัญญาใหม่ (Empty Owned Set ที่ stable ยอมรับได้ขณะ Account Total ≠ 0)
- `test_grid_open_position_snapshot.mq5`: เพิ่ม C-18…C-22 (Foreign-only accepted, failed read rejected, total mismatch/owned appear/owned disappear → UNSTABLE)
- `RunIntegratedMultiPositionReset`: Scenario 8 เปลี่ยนจาก pin INVALID/`SNAPSHOT` เป็นยืนยัน `COMMITTED` ขณะ foreign เปิด, Mapping ถูกล้าง, foreign ไม่ถูก Close, config anchorless ใหม่, cycle ถัดไป `IDLE`

**Compile:** 0 errors/0 warnings ครบ 10 โปรแกรมที่ include header นี้ (WP-05C `IMPLEMENTATION_REPORT.md` §17.4)
**Test:** ยังไม่รันกับ build นี้ — Product Owner ต้องรัน (WP-05C §17.5).

**ข้อจำกัดที่ยังเปิด:** foreign membership ที่เปลี่ยนระหว่างสอง scan แต่ Total เท่ากันถูกยอมรับตามสัญญา (โดยเจตนา — ไม่เปรียบเทียบรายละเอียด foreign).

---

**ประวัติ (ก่อนการตัดสิน):** handoff scenario 8 ถือเป็น UNCOVERED ที่ pin พฤติกรรมจริง — ส่วนนี้คงไว้เป็นบันทึกว่าเหตุใดจึงต้องแก้ WP-05C ไม่ใช่ PASS.

### 13.10 Product Owner decision and approved follow-up (2026-12-06)

Product Owner approved CTO Option A and all related recommendations:

1. **WP-05C stable empty Owned Set:** a complete/stable pair of full-account scans may prove this instance is flat even when validated Foreign/manual/other-instance Positions remain open. Acceptance requires both scans complete, every enumerated Position validated, equal account totals, and matching Owned Position Sets that are both empty. Failed/partial scans, property-read failures, changed totals, or changed Owned Sets remain invalid/unstable. Foreign Positions are never adopted or closed.
2. **Implementation task:** Freebuff is authorized to update WP-05C SPEC, TEST_PLAN, snapshot acquisition source/tests, and add integrated Scenario 8 proving a Foreign Position remains open while this instance commits reset exactly once. See `Docs/EAs/Grid/WorkPackages/WP-05C/FOREIGN_POSITION_FLATNESS_FREEBUFF_HANDOFF.md` and Trello card #28.
3. **Mirror feasibility tests:** MT-2…MT-8 remain required WP-06D acceptance tests, but are a separate follow-up after the WP-05C correction and Gap 3 review. See `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/MIRROR_FEASIBILITY_TESTS_FREEBUFF_HANDOFF.md` and Trello card #29. MT-1, MT-9 and MT-10 are not included in that task.
4. **Legacy Mirror policy:** retain fail-closed behavior. No automatic repair for legacy instances missing Mirror without valid committed Mode Reset history. Disposable test instances may be recreated only after confirming no Positions remain and their test data may be discarded.

This decision supersedes the pending CTO decision stated in §13.8. WP-06D remains **not Done** until the WP-05C correction, integrated Scenario 8, Product Owner test verification, and CTO review are complete. MT-2…MT-8 remain a separate required follow-up. No Strategy Tester trading, Demo/Live activity, commit, or push is authorized.

---

## 14. MT-2…MT-8 Mirror feasibility tests (2026-12-07)

**Handoff:** `MIRROR_FEASIBILITY_TESTS_FREEBUFF_HANDOFF.md` (Trello card #29)
**Test file ใหม่:** `Experts/TGK/Tests/Grids/test_grid_mirror_repair.mq5`
**Production changes:** ไม่มี — ไม่พบ defect; ทุก expectation ที่ pin ตรงกับ source ที่ CTO review แล้ว (`GridBootstrapRecovery.mqh` / `GridPersistence.mqh` / `GridRuntimeGates.mqh`)

### 14.1 Fixture ที่ใช้

- **Canonical:** legacy STATE v1 (anchored, epoch 1, 8 Levels) → `storage.Bootstrap()` → D-06-04 migration ผ่าน Bootstrap path จริง (`Run()` จบที่ `READY`) → `storage.Append` record 10 (`MODE_RESET_REQUESTED`) และ 11 (`MODE_RESET_COMMITTED`) บน envelope schema 5 → adapter ถูก re-initialize แล้ว replay
- **ผลลัพธ์:** anchorless `SELL`, step 10, bounds 3900–4100, Config Epoch 2, Fixed Lot เดิม, Level/Mapping/Request = 0 — ตรงกับ durable state หลัง commit ที่ crash ก่อนเขียน Mirror
- **Account:** fake source ที่รายงาน `TotalPositions() = 0` เท่านั้น; โปรแกรมนี้ไม่มี trade API dependency จึงส่ง Trade Request ไม่ได้เลย
- **Mirror:** เขียนผ่าน `CTGKGridPersistence` จริง (Terminal Global Variables) สำหรับเคสปกติ; เคสที่ต้องลบ/เขียน key เดี่ยว (MT-5, MT-8) คำนวณ namespace ซ้ำใน test (`TGK.G.<login>.<symbol>.<instance>.<suffix>`) ตาม pattern เดียวกับ `test_grid_mode_reset.mq5` เพราะ persistence API ไม่มี partial-write seam

### 14.2 Cases และจำนวน assertion

| MT | Test name | Assertions |
|---|---|---|
| MT-2 | `MT-2 anchorless canonical with Mirror absent repairs before any hydration` | 42 |
| MT-3 | `MT-3 schema 2 compares Lower/Upper/Epoch exactly` + `MT-3 legacy Schema 1 Mirror is readable and repairable only with reset history` | 103 |
| MT-4 | `MT-4 a failed Mirror save keeps every trade worker disabled` | 25 |
| MT-5 | MT-5 4 tests (commit marker หาย / partial fields / committed แต่ field ขาด / ไม่มี repair origin) | 77 |
| MT-6 | `MT-6 repair never changes Canonical epoch, config or journal` | 27 |
| MT-7 | `MT-7 three separate serialized cycles keep the gate closed` | 95 |
| MT-8 | MT-8 4 tests (schema 1 read, schema 2 partial, unknown schema, namespace cleanup) | 54 |

ตัวเลขในตารางคือ **จำนวน assertion ที่รันจริงของไฟล์ปัจจุบัน** (Product Owner run 16:48:35 และ 16:50:23, §14.5) รวมใน test blocks = **423**. รวมทั้ง suite = **542 assertions** เพราะมี suite-level registry cleanup เพิ่ม **119** (17 isolated instances × 7: cleanup + 4 key checks + reopen + no committed canonical state). ยอดของเวอร์ชันก่อน remediation คือ 267 (14 tests) — เก็บไว้เป็นประวัติใน §14.5 เท่านั้น

### 14.3 MT-2 expectation vs Architecture (แก้ตาม R3 แล้ว)

**สถานะเดิม (ก่อน remediation):** `TEST_PLAN.md` MT-2 เขียนเป็น unconditional final expectation ว่า startup ต้องจบที่ `WAIT_MIRROR_REPAIR` ซึ่งขัดกับ Architecture §8 ที่อนุมัติแล้ว (repair เป็น synchronous: เขียน + read-back สำเร็จแล้วไปต่อได้ทันที) — CTO Review รอบ 4 ยกเป็น finding **R3**

**การแก้ (R3):** แก้เฉพาะถ้อยคำ MT-2 ใน `TEST_PLAN.md` (ทั้งแถวในตาราง No-Trade Tests และตาราง Mirror Feasibility) ให้ตรงกับ Architecture:

1. Mirror absent จาก valid committed Mode Reset repair origin → Bootstrap ต้องไม่ hydrate geometry และไม่สร้าง POST_RESET Intent ก่อนพิสูจน์ repair
2. ระหว่าง repair pending หรือล้มเหลว → สถานะ/gate คง fail-closed ที่ `WAIT_MIRROR_REPAIR`
3. หลัง serialized repair สำเร็จและ read-back ยืนยัน Mirror → Bootstrap ไปยัง canonical stage ถัดไป (`WAIT_ANCHOR_BOOTSTRAP` สำหรับ anchorless canonical state)
4. ไม่มี Trade Request

ไม่ได้เปลี่ยน policy ว่าเฉพาะ valid committed Mode Reset history เท่านั้นที่อนุญาต automatic repair (`IsMirrorRepairOrigin()` ไม่ถูกแตะ) และไม่ได้แก้ production code. Test pin ทั้งสองฝั่งตามเดิม: armed `SetMirrorSaveFailureForTest(true)` → `WAIT_MIRROR_REPAIR` + verdict `ABSENT` + repair-only gates + ไม่มี hydration/journal/POST_RESET Intent; clear seam → repair สำเร็จ → `WAIT_ANCHOR_BOOTSTRAP` + Mirror schema 2 ตรง canonical

รายงานนี้ไม่เหลือถ้อยคำที่อ้างว่า `WAIT_MIRROR_REPAIR` ต้องคงอยู่หลัง repair สำเร็จ: สถานะนั้นเป็นสถานะ fail-closed ระหว่างซ่อมเท่านั้น (§14.7)

### 14.4 Compile evidence (Implementer)

| รายการ | ค่า |
|---|---|
| Program | `Experts/TGK/Tests/Grids/test_grid_mirror_repair.mq5` |
| Environment | `WINEPREFIX="$HOME/wine-python-mt5"`, MetaEditor64, `/inc:` = repository root, `X64 Regular` |
| Result | `Result: 0 errors, 0 warnings` (คอมไพล์ซ้ำหลังปรับ helper `AssertNoHydration`) |
| Artifact | `test_grid_mirror_repair.ex5` ถูกสร้าง; `compile.log` ถูกลบหลังอ่านผล |

ไม่มี production `.mqh`/`.mq5` เปลี่ยนในรอบนี้ จึงไม่มี consumer อื่นที่ต้องคอมไพล์ใหม่

### 14.5 Tests run (Product Owner, 2026-12-07)

- **ขอบเขตของหลักฐาน:** ตัวเลขด้านล่างเป็นของ **ไฟล์ก่อน remediation R1–R3** (ยังไม่มี serialized-cycle MT-7 และยังไม่มี per-case cleanup) — หลังแก้แล้ว **ต้องให้ Product Owner รัน suite ใหม่**; หลักฐานชุดนี้ใช้ยืนยันเฉพาะว่าพฤติกรรมเดิมเคยผ่าน ไม่ใช่ผลของไฟล์ปัจจุบัน
- **Implementer ไม่ได้รัน MT5 test suite ใด ๆ** ตาม `AGENTS.md`; หลักฐานด้านล่างอ่านจาก Terminal journal log ของเครื่องที่ Product Owner รัน: `~/wine-python-mt5/drive_c/Program Files/MetaTrader 5/MQL5/Logs/20261207.log`
- **`test_grid_mirror_repair` — PASS ทุกครั้ง (4 รัน; 2 รันล่าสุดเป็นไฟล์หลัง remediation):**

| เวลา | Build | Tests | Assertions | ผล |
|---|---|---|---|---|
| 16:21:15 | ก่อน remediation (R1–R3) | 14 total, 14 passed, 0 failed | 267 total, 267 passed, 0 failed | `FINAL RESULT: PASS` |
| 16:23:01 | ก่อน remediation | 14 total, 14 passed, 0 failed | 267 total, 267 passed, 0 failed | `FINAL RESULT: PASS` |
| 16:48:35 | **หลัง remediation (ไฟล์ปัจจุบัน)** | 14 total, 14 passed, 0 failed | **542 total, 542 passed, 0 failed** | `FINAL RESULT: PASS` |
| 16:50:23 | **หลัง remediation (ยืนยันซ้ำ)** | 14 total, 14 passed, 0 failed | **542 total, 542 passed, 0 failed** | `FINAL RESULT: PASS` |

- ยืนยันว่าเป็นการรันไฟล์ปัจจุบัน (ไม่ใช่ build เก่า) จากชื่อ test ใหม่ `MT-7 three separate serialized cycles keep the gate closed` และจาก assertion ของ cycle/cleanup ใน log: `cycle 1: exactly one repair attempt in the cycle`, `cycle 1: retry count advanced by no more than one`, `cycle 1: no other worker was dispatched`, `the serialized repair succeeded`, `MT-7: cleanup succeeded`, และ `registry cleanup …` ครบ 17 instances
- 542 = 423 (assertion ใน 14 test blocks ตาม §14.2) + 119 (suite-level registry cleanup: 17 instances × 7 assertions)
- **no-trade Grid Regression รอบเดียวกัน:** ทุก suite summary ใน log ของวันนั้นรายงาน `0 failed` ตั้งแต่ 15:50 เป็นต้นไป (66 suite summaries) และมี `FINAL RESULT: PASS` ของ suite ใหม่; regression รอบสุดท้าย (16:44–16:52) ครอบ **34 suite summaries, 0 failed** — รวม `test_grid_mirror_repair` ที่ 16:48:35 และ 16:50:23 — และ suites ในชุดนี้ครบทุกตัวที่เกี่ยวกับ Grid (bootstrap recovery 27, entry execution 20, deal correlation 30, ea runtime gates 10, mode reset 10, mode reset close 8, post reset entry 5, persistence 6, ฯลฯ)
- **ข้อยกเว้นที่บันทึกไว้:** `test_grid_persistence` ล้มที่ 15:42:36 และ 15:42:53 (`6 tests, 5 passed, 1 failed` / `24 assertions, 22 passed, 2 failed`) จาก fixture ที่ยังเป็น Mirror Schema 1 (§13.5) — หลังแก้ fixture และ build ใหม่ ผ่าน `6/6, 42/42` (15:48:55) และผ่านซ้ำใน regression รอบสุดท้าย; ไม่ใช่ defect ของ production
- สถานะ: **Test PASS (Product Owner)** — ยังไม่ใช่ CTO approval; WP-06D ยังไม่ Done

### 14.6 Limitations

1. **ไม่มี timer จริง** — MT-7 เรียก production dispatcher (`TGKGridRunSerializedRuntimeCycle()`) ตรง ๆ ไม่ใช่ operating-system timer event เพราะ no-trade harness สร้าง timer event ไม่ได้; สิ่งที่พิสูจน์คือ dispatch/ownership ของ worker ตัวเดียวกับที่ `OnTick()`/`OnTimer()` ใช้ (§15.2) ไม่ใช่การพิสูจน์ว่า MT5 ส่ง `OnTimer` จริง
   ส่วน **worker body** ของ Mirror repair (guard `HasPendingMirrorRepair()` → หนึ่ง `RunMirrorRepair()` → re-run Bootstrap) ยังอยู่ในรูป adapter ของ test (`CMirrorWorkerPort::OnMirrorRepairCycle()`) เพราะ `RunMirrorRepairCycle()` ผูกกับ EA globals; งานซ่อมจริงเป็น production `RunMirrorRepair()` ทั้งหมด
2. "partially written" สร้างด้วยการเขียน GV ตรงตาม key ไม่ใช่ crash กลาง `Save()`
3. build เก่าไม่มีใน harness → MT-8 จำลองเฉพาะ reader ที่ไม่รู้ schema 2/ใหม่กว่า = fail closed และไม่ downgrade
4. Terminal Global Variables เป็น in-process store → ไม่พิสูจน์ OS-level durability
5. ไม่ได้รัน TP/close worker จริง; "trade worker ปิด" พิสูจน์ผ่าน gate resolver ตัวเดียวกับ production (`GridRuntimeGates.mqh`)
6. "retry count" ใน MT-7 คือจำนวน attempt ที่ถูกบันทึกที่ขอบของ serialized cycle ใน harness; `CTGKGridBootstrapRecovery` ไม่มี counter ของตัวเอง และ test ไม่ได้ instrument `Save()` โดยตรง — สิ่งที่พิสูจน์คือ "หนึ่ง cycle → ไม่เกินหนึ่ง attempt" ไม่ใช่จำนวนครั้งที่ระบบภายนอกลองใหม่

### 14.7 สถานะ

- MT-2…MT-8: tests added + compile 0/0; CTO Review รอบ 4 ไม่ผ่าน (R1–R3) → remediation รอบแรกทำเสร็จ (§14.8); CTO Review รอบ 5 ไม่ผ่าน (R1/R2 ของ handoff ใหม่) → remediation รอบนี้ทำเสร็จและ **มี production change 1 จุด: shared worker-dispatch seam (§15)** + compile 0/0; **Product Owner รัน suite ใหม่แล้ว PASS (2026-12-08, §15.4)** → พร้อมเข้า CTO Review รอบ 6
- WP-06D ยังไม่ Done; MT-1, MT-9, MT-10 ไม่ถูกรวมในงานนี้และไม่ถูกอ้างว่าปิด
- ไม่มี commit/push/reset/clean/stash; Implementer ไม่ได้ stage/unstage ไฟล์ใด — ณ ตอนตรวจ `test_grid_mirror_repair.mq5` และ `TGK_GridV1.mq5` แสดงเป็น `AM`/`MM` คือมี staged เดิมอยู่ก่อนแล้ว (ไม่ใช่การกระทำของ Implementer) และ staged/unstaged/untracked อื่นถูก Preserve ไว้ทั้งหมด; `git diff --check` = 0, `git diff --cached --check` = 0

### 14.8 Remediation หลัง CTO Review รอบ 4 (R1–R3, 2026-12-07)

**Handoff:** `MIRROR_FEASIBILITY_TESTS_REMEDIATION_FREEBUFF_HANDOFF.md`
**Production changes:** ไม่มี — `git diff --stat -- Include Experts/TGK/TGK_GridV1.mq5` ว่าง; ไม่พบ defect ของ production ในรอบนี้
**หมายเหตุ:** ตัวเลข assertion ของ suite เปลี่ยน; การรันที่บันทึกใน §14.5 เป็นของไฟล์ก่อน remediation

#### Finding Closure Matrix

| ID | สิ่งที่ต้องแก้ | Acceptance condition | ไฟล์/ตำแหน่ง | หลักฐาน | สถานะ |
|---|---|---|---|---|---|
| R1 | MT-7 ต้องพิสูจน์ serialized retry cycles แยกกันจริง | ≥3 failed cycle ที่แยก invocation, แต่ละ cycle มี attempt ≤1, status คง `WAIT_MIRROR_REPAIR`, ไม่มี Trade Request, ยัง fail-closed และ repair เดินต่อได้เฉพาะ repair path | `test_grid_mirror_repair.mq5` / `CMirrorHarness::RunSerializedCycle()`, `RunMT7RepeatedRepairFailures()` | 3 cycle + 1 success cycle + 1 idle cycle พร้อม per-cycle assertions; Product Owner รัน PASS 16:48:35/16:50:23 (95 assertions เฉพาะ MT-7 ใน log) | **FIXED** — dispatch ยังเป็น test-side reproduction ไม่ใช่ production `RunRuntimeCycle()`; limitation อยู่ใน §14.6 ข้อ 1 พร้อม seam proposal ด้านล่าง (ต้องให้ CTO ยอมรับ) |
| R2 | ทุก MT-2…MT-8 case ต้อง cleanup namespace ตัวเองทุก path และตรวจหลัง cleanup | ทุก case มี cleanup + verification; ล้มเหลวกลางทางไม่ทำให้ข้อมูลค้าง; ไม่แตะ namespace อื่น/EA จริง | `test_grid_mirror_repair.mq5`: `CleanupInstance()`, `CleanupAndVerify()`, `AssertNamespaceCleaned()`, `RegisterInstance()`/`CleanupRegisteredInstances()`/`ForceCleanupRegisteredInstances()` | cleanup ครบ 17 sub-cases (MT-2, MT-3a…3e, MT-4, MT-5a…5d, MT-6, MT-7, MT-8a…8d) + registry ก่อน `EndSuite()` + `OnDeinit()`; Product Owner run: `MT-*: cleanup succeeded` ครบทุก case และ `registry cleanup <instance>` ครบ 17 instances, 0 failed | **FIXED** |
| R3 | MT-2 wording ใน TEST_PLAN ต้องตรง Architecture | ถ้อยคำแยก parked state ก่อน repair กับ successful state หลัง repair; ไม่เปลี่ยน repair eligibility policy | `TEST_PLAN.md` (แถว MT-2), รายงาน §14.3 | ถ้อยคำ 4 ข้อ (no hydration / fail-closed ระหว่างรอ / ไป stage ถัดไปหลัง read-back / ไม่มี Trade Request) | **FIXED** |

#### R1 — วิธีและ assertion ต่อ cycle

1. `Prepare()` → `SetupAnchorlessCommitted()` → `DeleteMirror()` → arm `SetMirrorSaveFailureForTest(true)` → startup `Run()` จบที่ `WAIT_MIRROR_REPAIR` และ `HasPendingMirrorRepair() == true` (ยืนยันว่า expectation ถูก arm ก่อน cycle แรก) — `RepairAttempts() == 0`
2. `for(cycle = 1..3)` เรียก `RunSerializedCycle()` แยกทีละครั้ง (ขอบเขต cycle = หนึ่ง invocation) แล้ว assert:
   - cycle รันได้, gate ถูกคำนวณจาก production resolver
   - `repair_gate_active == true`, `repair_attempts == 1`, retry count เพิ่มขึ้น **ไม่เกิน 1** (`RepairAttempts()` delta == 1)
   - `repair_succeeded == false`, `other_worker_dispatches == 0` (ไม่มี worker อื่นได้ cycle)
   - `status_after == WAIT_MIRROR_REPAIR`, stage `MIRROR_REPAIR`, `AssertRepairOnlyGates()` (4 asserts: repair active, runtime ไม่พร้อม, Normal Entry ปิด, POST_RESET ปิด)
   - journal sequence ไม่ขยับ (จึงไม่มี Trade Request/record ใหม่), `RequestCount() == 0`, Mirror ยังไม่มี `commit`, `AssertNoHydration()`
3. หลัง 3 cycle: `RepairAttempts() == 3`, pending ยัง armed (fail-closed), journal count/sequence เท่าเดิม
4. cycle ที่ 4 (clear seam): `repair_attempts == 1`, สำเร็จ, `status_after == WAIT_ANCHOR_BOOTSTRAP`, Mirror ตรง canonical, `RepairAttempts() == 4` — การไปต่อเกิดใน cycle ไม่ใช่จาก test body
5. cycle ที่ 5 (idle): `repair_gate_active == false`, `repair_attempts == 0`, attempt count ไม่ขยับ, status ยัง `WAIT_ANCHOR_BOOTSTRAP` → repair path เข้าถึงได้เฉพาะตอน armed

**Dispatch ที่ reproduce (ไม่ใช่การเรียกฟังก์ชัน EA ตรง ๆ):** `Experts/TGK/TGK_GridV1.mq5` `RunRuntimeCycle()` เรียงลำดับ `if(g_mirror_repair_active) { RunMirrorRepairCycle(); return; }` → `if(g_mode_reset_active) {...}` → runtime-ready workers. `TGK_GridV1.mq5` เป็น EA program ที่ test `#include` ไม่ได้ จึง reproduce เฉพาะลำดับนี้ใน test harness โดยใช้ **production** `TGKGridResolveRuntimeGates()` เป็นตัวตัดสิน gate (เหมือน `ApplyRuntimeGates()`) และ **production** `CTGKGridBootstrapRecovery::RunMirrorRepair()` เป็นตัวทำงานจริง จากนั้นเรียก `Run()` ต่อเมื่อสำเร็จเหมือน `RunMirrorRepairCycle()`

**Seam ที่เสนอให้ CTO (ยังไม่ทำ — เป็น production change):** ย้าย dispatch ของ `RunRuntimeCycle()`/`RunMirrorRepairCycle()` ไปเป็น include เช่น `Include/BotTrade/Grid/GridRuntimeWorker.mqh` ที่รับ dependency ผ่าน `Initialize(...)/setter` โดยให้ `TGK_GridV1.mq5` เหลือเพียง adapter บาง ๆ — test จะได้เรียก worker ตัวจริงพร้อม timer-cycle boundary โดยไม่ต้องเปลี่ยนพฤติกรรม. ต้องมี authorization แยกก่อนแก้ production

#### R2 — cleanup pattern

- `CleanupInstance(instance_id)`: Mirror `DeleteState(64)` → canonical `DeleteAllFilesForTest()` → reopen instance ใหม่แล้วยืนยัน `!HasCommittedState()` (ตรวจจาก storage จริง ไม่ใช่ flag ในหน่วยความจำ)
- `CleanupAndVerify(h, label)` เรียกท้ายทุก case/sub-case: `h.Cleanup()` + `AssertNamespaceCleaned()` (commit/schema/config_epoch/lower_bound ต้องหาย + namespace reopen ได้ + ไม่มี committed canonical)
- Safety net: `Prepare()` ลงทะเบียน instance ใน registry; `CleanupRegisteredInstances()` รันก่อน `Tests.EndSuite()`; `ForceCleanupRegisteredInstances()` รันใน `OnDeinit()` แบบไม่รายงาน assertion (อยู่หลัง suite summary)
- Isolation: ทุก case ใช้ instance id ของตัวเอง (`MT2A`, `MT3A`…) และ registry เก็บเฉพาะ id ที่ case นี้สร้าง; ไม่มีการลบ namespace ของ suite อื่นหรือ instance จริงของ EA

#### Compile evidence (Implementer, หลัง remediation)

| รายการ | ค่า |
|---|---|
| Program | `Experts/TGK/Tests/Grids/test_grid_mirror_repair.mq5` |
| Environment | `WINEPREFIX="$HOME/wine-python-mt5"`, `MetaEditor64.exe`, `/inc:` = repository root |
| Result | `Result: 0 errors, 0 warnings, 13630 ms elapsed, cpu='X64 Regular'` |
| Artifact | `compile.log` ถูกลบหลังอ่านผล |

ไม่มี production `.mqh`/`.mq5` เปลี่ยน จึงไม่มี consumer อื่นที่ต้องคอมไพล์ใหม่

#### Adversarial review (สรุป)

| คำถาม | ผล |
|---|---|
| test ผ่านเพราะ earlier guard? | ไม่ — MT-7 assert ว่า armed จริง (`HasPendingMirrorRepair()`, `RepairAttempts() == 0`) ก่อน cycle แรก; ถ้าไม่ armed cycle จะได้ `repair_attempts == 0` และ FAIL |
| cycle ล้มเหลวแล้วสถานะแอบขยับ? | assert `status_after`, stage, gates, journal sequence, `RequestCount()` ทุก cycle |
| attempt เกินหนึ่งครั้งต่อ cycle? | cycle ทำ attempt เดียวแล้ว return; counter ที่ขอบ cycle ถูก assert ว่า delta == 1 |
| cleanup ลบข้อมูลของ test อื่น/EA จริง? | ใช้ instance id เฉพาะของ case และ registry เฉพาะที่ program นี้สร้าง |
| assertion failure ทำให้ข้อมูลค้าง? | `Tests.Assert*` ไม่ abort; มี per-case cleanup + registry + `OnDeinit` safety net |
| repair path ถูกเรียกนอก gate? | idle cycle assert `repair_gate_active == false` และ attempt count ไม่ขยับ |

#### Git / scope evidence

- `git status --short --untracked-files=all` (หลังแก้): `AM Experts/TGK/Tests/Grids/test_grid_mirror_repair.mq5`, `MM Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/TEST_PLAN.md`, `A Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/IMPLEMENTATION_REPORT.md` — ส่วน `A`/`M` เดิมใน index มาจากก่อนรอบนี้; **Implementer ไม่ได้ stage/unstage/commit/push**
- `git diff --check` = 0, `git diff --cached --check` = 0
- ไม่มี Trade Request, ไม่รัน MT5 suite, ไม่แตะ MT-1/MT-9/MT-10/Strategy Tester, ไม่เปลี่ยน `IsMirrorRepairOrigin()`, Schema 1/2 behaviour, canonical authority หรือ worker gating

#### Next

Product Owner รัน `test_grid_mirror_repair.mq5` (และ full no-trade Grid Regression) บนไฟล์นี้แล้ว **PASS: 14/14 tests, 542/542 assertions ที่ 16:48:35 และ 16:50:23; regression window 16:44–16:52 = 34 suites, 0 failed (§14.5)** → **CTO Review รอบ 5**

**ผลของรอบ 5:** CTO ไม่ผ่าน — R1 (MT-7 ยังไม่ใช้ production worker dispatch; ยังเป็น test-side cycle) และ R2 (cleanup พิสูจน์ไม่ครบ — ตรวจเพียง 4 key และ `DeleteState(64)` ไม่ครอบ key นอกช่วง) remediation รอบปัจจุบันอยู่ใน **§15** และต้องให้ Product Owner รัน suite ใหม่ก่อน CTO Review รอบ 6

## 15. R1/R2 remediation — production dispatch seam และ full-prefix cleanup (2026-12-08)

**Handoff:** `MIRROR_FEASIBILITY_TESTS_R1_R2_REMEDIATION_FREEBUFF_HANDOFF.md`
**Allowed files ที่ใช้จริง:** `Experts/TGK/TGK_GridV1.mq5`, `Experts/TGK/Tests/Grids/test_grid_mirror_repair.mq5`, shared include ใหม่ 1 ไฟล์, รายงานนี้
**Production changes รอบนี้: มี 1 จุด** (ต่างจากรอบก่อน) — เป็นการแยก **dispatch decision/order** ออกเป็น component ที่ production และ test เรียกตัวเดียวกัน ตามหัวข้อ 2.3 ของ handoff; ไม่เปลี่ยน business rule, retry policy, gate meaning หรือลำดับการทำงาน

### 15.1 R1 — shared production serialized worker dispatcher

**ไฟล์ใหม่:** `Include/BotTrade/Grid/GridRuntimeWorkerDispatch.mqh`

- `enum ENUM_TGK_GRID_RUNTIME_WORKER` — `NONE` / `MIRROR_REPAIR` / `MODE_RESET` / `RUNTIME`
- `class CTGKGridRuntimeWorkerPort` — worker ที่ dispatcher จะเรียก (pure virtual, ไม่มีความสามารถเทรด)
- `ENUM_TGK_GRID_RUNTIME_WORKER TGKGridRunSerializedRuntimeCycle(const STGKGridRuntimeGateState &gates, bool deal_recovery_error, CTGKGridRuntimeWorkerPort &workers)` — **dispatch เดียวของระบบ**: Mirror repair → return, Mode Reset → return, runtime ไม่พร้อม/Deal recovery error → ไม่มี worker, ไม่งั้น runtime-ready chain

**Call path ของ production (EA):**

| ขั้น | ตำแหน่ง |
|---|---|
| `OnTimer()` / `OnTick()` | `Experts/TGK/TGK_GridV1.mq5` |
| `RunRuntimeCycle()` | สร้าง `STGKGridRuntimeGateState` จาก flag ที่ `ApplyRuntimeGates()` (มาจาก `TGKGridResolveRuntimeGates()`) แล้วเรียก `TGKGridRunSerializedRuntimeCycle(gates, g_deal_recovery_error, g_runtime_workers)` |
| `CTGKGridEARuntimeWorkerPort` | `OnMirrorRepairCycle()` → `RunMirrorRepairCycle()`, `OnModeResetCycle()` → `RunModeResetCycle()`, `OnRuntimeWorkers()` → `RunReadyRuntimeWorkers()` (อดีต body ของ `RunRuntimeCycle()` หลังสอง early return — ย้ายทั้งก้อนโดยไม่แก้ logic) |

การย้ายทำแบบ mechanical: guard เดิม `if(!g_runtime_ready || g_deal_recovery_error) return;` ย้ายไปอยู่ใน dispatcher (ใช้ค่าเดียวกัน) และการอ่าน flag ทำจากค่าที่ใช้อยู่เดิม ไม่ re-derive ใหม่ทุก cycle — พฤติกรรมจึงเท่าเดิมทุก branch

**Call path ของ test (MT-7):** `CMirrorHarness::RunWorkerCycle()` → `TGKGridRunSerializedRuntimeCycle(harness.gates, false, workers)` โดย `harness.gates` มาจาก `ApplyGates()` ซึ่งเรียก production `TGKGridResolveRuntimeGates()` (ตัวเดียวกับ `ApplyRuntimeGates()`) ที่จุดเดียวกับที่ EA ทำ (หลัง `bootstrap.Run()` และหลัง re-open adapter) และ `workers` คือ `CMirrorWorkerPort`

**หนึ่ง invocation = หนึ่งขอบเขต cycle ที่ test แยกได้** (ไม่มี loop):

1. Cycle 1 — `RunWorkerCycle(cycle1)` + `AssertFailedRepairCycle(...)`
2. Cycle 2 — อีก invocation
3. Cycle 3 — อีก invocation
4. Recovery — อีก invocation หลัง clear `SetMirrorSaveFailureForTest(false)`
5. Idle — invocation สุดท้ายหลัง repair สำเร็จ

**Assertion ต่อ cycle ที่ล้มเหลว** (`AssertFailedRepairCycle()`): dispatcher เลือก `MIRROR_REPAIR`, `mirror_cycles == 1`, `repair_attempts == 1`, cumulative attempts == 1/2/3, `repair_succeeded == false`, `mode_reset_cycles == 0`, `runtime_cycles == 0` (พิสูจน์ early return/ไม่มี worker อื่น), `status_after == WAIT_MIRROR_REPAIR`, stage `MIRROR_REPAIR`, repair ยัง armed, gates ที่ dispatcher ใช้ (mirror active / runtime ไม่พร้อม / Normal Entry ปิด / POST_RESET ปิด), journal sequence + `RequestCount()` + `PositionCount()` ไม่ขยับ, Mirror ไม่มี commit, ไม่มี hydration

**หลัง 3 cycle:** attempts == 3, ยัง armed, journal count/sequence เท่าเดิม, `RequestCount() == 0`, `PositionCount() == 0`
**Recovery invocation:** dispatcher เลือก `MIRROR_REPAIR`, 1 attempt, สำเร็จ, ไม่มี Mode Reset/runtime worker ใน invocation นั้น, ไป `WAIT_ANCHOR_BOOTSTRAP`, attempts == 4, ไม่มี request/POST_RESET Intent ใหม่, Mirror ตรง canonical, ไม่มี hydration
**Idle invocation:** ไม่เลือก repair worker, `repair_attempts == 0`, `mirror_cycles == 0`, attempts ไม่ขยับ, status ยัง `WAIT_ANCHOR_BOOTSTRAP`

**MT-2/MT-4:** เส้นทาง repair ที่สำเร็จ/ล้มเหลวก็เรียกผ่าน `RunWorkerCycle()` แล้ว (ไม่มี `RunMirrorRepair()` ตรง ๆ จาก test body เหลืออยู่ที่ใด) — MT-2 ที่ CTO รับแล้วคงพฤติกรรมเดิม

### 15.2 R2 — full-prefix Global Variable cleanup

- `MirrorPrefixFor(instance_id)` = `TGK.G.<login>.<symbol>.<instance>.` (ลงท้ายด้วยตัวคั่น เพื่อไม่ให้ `ABC` ไปแมตช์ `ABC2`)
- `CollectKeysWithPrefix()` ใช้ `GlobalVariablesTotal()` + `GlobalVariableName(i)` (MQL5 Reference: index ต้องอยู่ใน `0..GlobalVariablesTotal()-1`, คืน `NULL` พร้อม `GetLastError()` เมื่ออ่านไม่ได้ — test reset error และข้ามรายการที่อ่านไม่ได้), เก็บชื่อไว้ก่อนแล้วค่อยลบ (`DeleteKeysWithPrefix()`) เพราะการลบเปลี่ยน index, แล้ว `GlobalVariablesFlush()` และ**นับซ้ำ**
- `CleanupInstance()` = production `DeleteState(64)` → exact-prefix sweep → canonical `DeleteAllFilesForTest()` + exact-stem file sweep (`FileFindFirst(<stem>_*)` / `FileDelete`, เก็บชื่อก่อนลบ) → reopen storage ใหม่ (`!HasCommittedState()`) → ไม่มีไฟล์เหลือ
- `AssertNamespaceCleaned()` = **assert ว่า `CountKeysWithPrefix(exact prefix) == 0`** (แทน hard-coded 4 key) + reopen + no committed canonical + ไม่มีไฟล์
- **Test ที่ preventing การถอยกลับ:** MT-8 เพิ่ม case `MT-8 cleanup removes unknown suffixes and level keys above the delete range` — seed `unknown_future_field` และ `lv.70` (สูงกว่า 63 ซึ่ง `DeleteState(64)` ไม่ครอบ) ใต้ prefix ของ `MT8E`, assert ว่า cleanup ลบทังคู่, prefix เหลือ 0 และ instance ข้างเคียง `MT8E2` (ชื่อต่างกันแค่ตัวอักษรท้าย) **ยังมี** commit/config_epoch ของตนเอง
- Registry ยังคงเป็น safety net: ลงทะเบียนใน `Prepare()` ก่อนแตะ durable state ใด ๆ, `CleanupRegisteredInstances()` ก่อน `EndSuite()`, `ForceCleanupRegisteredInstances()` ใน `OnDeinit()` — cleanup ล้มเหลวทำให้ assertion fail → suite fail

### 15.3 Compile evidence (Implementer, 2026-12-08)

| Program | ผล |
|---|---|
| `Experts/TGK/TGK_GridV1.mq5` (EA — include ใหม่) | `Result: 0 errors, 0 warnings, 22463 ms elapsed, cpu='X64 Regular'` |
| `Experts/TGK/Tests/Grids/test_grid_mirror_repair.mq5` | `Result: 0 errors, 0 warnings, 19860 ms elapsed` (หลังเพิ่ม MT-8 case) และคอมไพล์ซ้ำครั้งสุดท้ายหลังเพิ่ม assertion ของ mapping/idle: `Result: 0 errors, 0 warnings, 14155 ms elapsed, cpu='X64 Regular'` |

Environment: `WINEPREFIX="$HOME/wine-python-mt5"`, `MetaEditor64.exe`, `/inc:` = repository root; `compile.log` ถูกลบหลังอ่านผล; ไม่มีโปรแกรมอื่น include `GridRuntimeWorkerDispatch.mqh`

### 15.4 Test evidence (Product Owner, 2026-12-08)

- **Implementer ไม่ได้รัน MT5 test suite ใด ๆ** ตาม `AGENTS.md` — compile เท่านั้น (§15.3)
- **Product Owner รายงาน (2026-12-08):** รัน no-trade tests ครบทุกไฟล์บน source/test ปัจจุบันของรอบนี้ และ **ผ่านหมดทุกไฟล์** (ไม่พบ failure)
- ไม่ได้ระบุตัวเลข tests/assertions ต่อ suite ในรายงานรอบนี้; ตัวเลข 14 tests / 542 assertions ใน §14.5 เป็นของไฟล์**ก่อน** remediation รอบนี้ (MT-7 เขียนใหม่, MT-8 เพิ่ม 1 case, cleanup assertion เปลี่ยนรูปแบบ) จึงใช้อ้างอิงกับรอบนี้ไม่ได้
- สถานะ: **Test PASS (Product Owner)** — ยังไม่ใช่ CTO approval; WP-06D ยังไม่ Done

### 15.5 Finding Closure Matrix (รอบ R1/R2)

| ID | สิ่งที่ต้องแก้ | Acceptance condition | ไฟล์/ตำแหน่ง | หลักฐาน | สถานะ |
|---|---|---|---|---|---|
| R1 | MT-7 ต้องใช้ production worker dispatch ตัวเดียวกับ `OnTimer()`/`OnTick()` | ไม่มี dispatcher ที่ copy/reimplement, ไม่เรียก `RunMirrorRepair()` แทน worker, 3 invocation แยก, attempt ≤1 ต่อ invocation, ไม่มี worker อื่น, recovery บน invocation ถัดไปของ worker เดียวกัน | `GridRuntimeWorkerDispatch.mqh` (ใหม่), `TGK_GridV1.mq5` (`RunRuntimeCycle()`, `RunReadyRuntimeWorkers()`, `CTGKGridEARuntimeWorkerPort`), `test_grid_mirror_repair.mq5` (`RunWorkerCycle()`, `CMirrorWorkerPort`, `AssertFailedRepairCycle()`) | compile 0/0 ทั้งสองโปรแกรม; call path ตาม §15.1; **Product Owner รัน suite ใหม่แล้ว PASS (2026-12-08, §15.4)** | **FIXED (โค้ด+compile+PO runtime)** |
| R2 | cleanup ต้องพิสูจน์ว่าไม่มี key ใดเหลือใต้ prefix ของ instance | enumerate ด้วย `GlobalVariablesTotal()`/`GlobalVariableName()`, เทียบ exact prefix, ไม่มี key เหลือ, มี test ของ unknown suffix + `lv.N` (N > 63), ไม่แตะ namespace อื่น, canonical ตรวจด้วย reopen + ไม่มีไฟล์ | `test_grid_mirror_repair.mq5`: `MirrorPrefixFor()`, `CollectKeysWithPrefix()`, `DeleteKeysWithPrefix()`, `CleanupInstance()`, `AssertNamespaceCleaned()`, MT-8 case ใหม่ | compile 0/0; MT-8 case ใหม่ครอบ unknown suffix + `lv.70` + sibling `MT8E2`; Product Owner รัน suite ใหม่แล้ว PASS (2026-12-08, §15.4) — **แต่ CTO Review รอบ 6 ยังไม่รับ R2** (enumeration ข้าม index ที่อ่านไม่ได้ได้, prefix สร้างเองใน test) | **OPEN → แก้เพิ่มใน §16** — remediation เสร็จและ **PO รัน suite ใหม่แล้ว PASS (2026-12-08, §16.7)**; รอ CTO Review รอบ 7 |
| R3 (regression) | MT-2 wording/behaviour ที่ CTO รับแล้วต้องไม่เสีย | MT-2 ยัง pin: no hydration/no POST_RESET Intent ก่อน repair, fail-closed ระหว่างรอ, ไป `WAIT_ANCHOR_BOOTSTRAP` หลัง read-back, ไม่มี Trade Request | `test_grid_mirror_repair.mq5::RunMT2MirrorAbsentBeforeRepair()`, `TEST_PLAN.md` | ไม่ได้แก้ถ้อยคำ MT-2; test ยัง assert ครบทั้ง 4 ข้อ (เปลี่ยนเฉพาะวิธีเรียก repair เป็น shared dispatcher) | **FIXED (ไม่ถอย)** |

### 15.6 Git / scope evidence

- `git status --short --untracked-files=all`: `MM Experts/TGK/TGK_GridV1.mq5`, `AM Experts/TGK/Tests/Grids/test_grid_mirror_repair.mq5`, `?? Include/BotTrade/Grid/GridRuntimeWorkerDispatch.mqh` (ไฟล์ใหม่ของรอบนี้), `M Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/IMPLEMENTATION_REPORT.md` — ส่วน staged เดิมมีอยู่ก่อนแล้ว; **Implementer ไม่ได้ stage/unstage/commit/push**
- `git diff --check` = 0; `git diff --cached --check` = 0
- ไม่มี Trade Request, ไม่รัน MT5 suite, ไม่แตะ MT-1/MT-9/MT-10/Strategy Tester; ไม่เปลี่ยน `IsMirrorRepairOrigin()`, Schema 1/2 behaviour, canonical authority, Mirror repair eligibility หรือ gate meaning
- `.mql-auto-forwards/` เป็น artifact ของ MetaEditor และถูก ignore อยู่แล้ว (`.gitignore:11`)

### 15.7 Limitations

1. MT-7 เรียก shared dispatcher **ตรง ๆ** ไม่ใช่ operating-system timer event — no-trade harness สร้าง timer event ไม่ได้; สิ่งที่พิสูจน์คือ dispatch/ownership/early-return ของ worker ตัวเดียวกับที่ `OnTick()`/`OnTimer()` ใช้ ไม่ใช่การที่ MT5 ส่ง `OnTimer` จริง
2. worker body ของ Mirror repair ใน test (`CMirrorWorkerPort::OnMirrorRepairCycle()`) เป็น adapter บาง ๆ (guard → หนึ่ง `RunMirrorRepair()` → re-run Bootstrap) เพราะ `RunMirrorRepairCycle()` ผูกกับ EA globals; งานซ่อมจริงเป็น production ทั้งหมด
3. `GlobalVariableName()` คืน `NULL` พร้อม error เมื่ออ่าน index ไม่ได้ — รายการนั้นถูกข้าม (ไม่ถือว่าเป็น key ของ instance นี้); ความเป็นไปได้ที่ key ของเราจะอ่านไม่ได้พร้อมกันนั้นถือเป็น residual risk ที่บันทึกไว้
4. Terminal Global Variables เป็น in-process store → ไม่พิสูจน์ OS-level durability เหมือนเดิม

### 15.8 Next

Product Owner รัน no-trade tests ครบทุกไฟล์บน source/test ปัจจุบันแล้วรายงานว่า **ผ่านหมดทุกไฟล์ (2026-12-08, §15.4)** → ส่งเข้า **CTO Review รอบ 6**. Implementer ไม่ปิด WP-06D และไม่เปลี่ยนสถานะ Trello / ไม่ commit ไม่ push

**ผลของรอบ 6:** R1 ผ่าน; **R2 ยังไม่ผ่าน** — remediation อยู่ใน **§16** และต้องให้ Product Owner รัน suite ใหม่ก่อน CTO Review รอบ 7

## 16. R2 cleanup remediation รอบ 2 — fail-closed enumeration และ production-backed prefix (2026-12-08)

**Handoff:** `MIRROR_FEASIBILITY_TESTS_R2_CLEANUP_REMEDIATION_FREEBUFF_HANDOFF.md`
**Allowed files ที่ใช้จริง:** `Experts/TGK/Tests/Grids/test_grid_mirror_repair.mq5`, `Include/BotTrade/Grid/GridPersistence.mqh` (accessor read-only 1 ตัว), รายงานนี้
**Production changes รอบนี้: 1 จุด** — เพิ่ม method อ่านค่าล้วน `CTGKGridPersistence::NamespacePrefix()`; **ไม่เปลี่ยน** รูปแบบ namespace, ชื่อ key, schema, save protocol, `DeleteState()` หรือพฤติกรรมการลบใด ๆ
**R1:** ไม่ถูกแก้ — `GridRuntimeWorkerDispatch.mqh`, ลำดับ worker ใน EA และ MT-7 cycle sequencing ไม่มีการเปลี่ยนแปลงในรอบนี้ (EA ถูก compile เพียงเพราะ include chain ของ `GridPersistence.mqh`)

### 16.1 R2-A — enumeration ต้อง fail closed

**Defect เดิม:** `CollectKeysWithPrefix()` ข้าม index ที่ `GlobalVariableName(i)` คืนชื่อว่าง (reset error แล้ว `continue`) แล้วคืนจำนวนที่เก็บได้ → การสแกนที่ไม่ครบถ้วนถูกรายงานเป็น "namespace ว่าง" ได้

**แก้ใน `test_grid_mirror_repair.mq5`:**

| องค์ประกอบ | พฤติกรรมใหม่ |
|---|---|
| `bool CollectKeysWithPrefix(prefix, &names[])` | คืน `false` ทันทีเมื่ออ่านชื่อ index ใดไม่ได้ (log index + `GetLastError()`), ล้าง `names`, **ไม่ข้าม index**; คืน `true` เมื่อสแกนครบ (รวมกรณีพบ 0 key); `prefix == ""` → `false` |
| `bool CountKeysWithPrefix(prefix, &count)` | คืน `false` เมื่อ enumeration ล้มเหลว — แยก "0 key จริง" ออกจาก "สแกนไม่ครบ" ได้เด็ดขาด |
| `bool DeleteKeysWithPrefix(prefix)` | เก็บรายชื่อให้ครบก่อนลบ (การลบเปลี่ยน index), ตรวจ `GlobalVariableDel()` **ทุกตัว** (ล้มเหลว → log + `false`), เรียก `GlobalVariablesFlush()`, แล้ว enumerate ใหม่แบบเต็ม → คืน `true` เฉพาะเมื่อ enumeration ใหม่ **สำเร็จและเหลือ 0 key** |
| `AssertNamespaceCleaned()` | assert ว่า enumeration **complete** ก่อน แล้ว assert จำนวนที่เหลือ = 0; ถ้า scan ไม่ครบจะรายงาน `-1` (ไม่ใช่ 0) เพื่อไม่ให้ผ่าน |
| `CMirrorHarness::Prepare()` | เดิมเรียก sweep แล้วทิ้งค่า return; ตอนนี้ `if(!DeleteKeysWithPrefix(...)) return false;` — case จะไม่เริ่มบน namespace ที่มีของค้าง |
| MT-8 stray case | เปลี่ยนจากการนับแบบเดียวเป็นการ assert `complete` + จำนวน 0 ผ่าน `CountKeysWithPrefix(prefix, &n)` |

- การ match ยังเป็น exact delimiter-terminated prefix (`ABC.` ไม่ match `ABC2.`) ตามเดิม
- ไม่มี retry loop; ไม่มีการกลืน error
- ลำดับการลบ/ไฟล์: `DeleteState(64)` (production) → exact-prefix sweep → `DeleteAllFilesForTest()` + exact-stem file sweep → reopen; ไม่เปลี่ยนจาก §15.2
- per-case, suite registry และ `OnDeinit` safety net ยังครบเหมือนเดิม (`OnDeinit` เป็นตัวสุดท้ายที่เงียบตามดีไซน์เดิม; failure ที่ตรวจได้ใน per-case/registry ถูกนับเป็น test failure)

### 16.2 R2-B — prefix ต้องมาจาก production

- เพิ่ม `string CTGKGridPersistence::NamespacePrefix()` (read-only): คืน `m_prefix + "."` ซึ่งเป็น prefix ที่ `Key(suffix)` ใช้จริง (`Key(suffix) == NamespacePrefix() + suffix`), คืน `""` เมื่อ `Initialize()` ไม่สำเร็จ
- `MirrorPrefixFor(instance_id)` ใน test เปลี่ยนเป็น: สร้าง `CTGKGridPersistence` ชั่วคราว → `Initialize(g_symbol, instance_id)` → คืน `NamespacePrefix()` (`""` เมื่อ init ไม่สำเร็จ)
- `MirrorKeyFor(instance_id, suffix)` = `MirrorPrefixFor(instance_id) + suffix` — **ไม่มี format string ของ namespace ใน test อีก** (ตรวจด้วย `grep -n "TGK.G."` ใน test แล้ว: เหลือเฉพาะชื่อ enum/identifier ที่ไม่ใช่ format)
- ตรวจด้วย `grep -rn "NamespacePrefix"`: ผู้ใช้มีเพียง production class และ test นี้

### 16.3 API Semantics Audit (MQL5 Reference)

| API | Semantics ที่ตรวจ | ผลต่อการออกแบบ |
|---|---|---|
| `int GlobalVariablesTotal()` | จำนวน GV ปัจจุบัน; valid index = `0..total-1` | อ่าน `total` ครั้งเดียวก่อน loop (สแนปช็อตเดียวของการสแกน) |
| `string GlobalVariableName(int index)` | คืนชื่อ; คืน `NULL` พร้อม error เมื่อ index อ่านไม่ได้ | **ไม่มีสัญญาณแยก name ว่างจริงออกจากอ่านไม่ได้** → เลือก fail closed ตาม handoff §3 และบันทึกเป็น limitation (§16.6) |
| `bool GlobalVariableDel(string name)` | คืน `true/false` ต่อ key | ตรวจทุกครั้ง; ล้มเหลว → cleanup fail |
| `void GlobalVariablesFlush()` | **ไม่มี return value** (MQL5 Reference: "Forcibly saves contents... No return value") | ตรวจ return ไม่ได้; หลักฐานที่เหลือคือ fresh complete enumeration หลังลบ (การลบเกิดในหน่วยความจำก่อน flush) — บันทึกใน §16.6 |
| `bool GlobalVariableCheck/Get` | ใช้ใน `HasMirrorKey()`/`MirrorRawValue()` เดิม ไม่เปลี่ยน | — |

### 16.4 Adversarial review (กรณีที่ลองทำให้ "ผ่าน" ทั้งที่หลักฐานไม่ครบ)

| กรณี | ผล |
|---|---|
| enumeration อ่านชื่อไม่ได้กลางทาง | `CollectKeysWithPrefix()` คืน `false` → `Count/Delete/Assert` ล้มเหลว → test fail (ไม่ผ่านแบบ partial) |
| namespace ว่างจริง (0 key) | คืน `true` + count 0 → cleanup ผ่านได้ตามที่ควร |
| ลบ key ไม่สำเร็จ | `DeleteKeysWithPrefix()` คืน `false` → `CleanupInstance()`/`Prepare()` fail → assertion fail |
| ลบแล้วแต่ key ยังอยู่ (flush/ลบไม่จริง) | fresh enumeration หลัง flush ยังเห็น key → ไม่ 0 → fail |
| prefix ว่าง (init ไม่สำเร็จ) | `CollectKeysWithPrefix("")` → `false`; `CountKeysWithPrefix` → `false`; `CleanupInstance` → `false` |
| prefix ไปแมตช์ instance ข้างเคียง (`MT8E` vs `MT8E2`) | ลงท้ายด้วย `.` → ไม่ match; MT-8 ยัง assert ว่า `MT8E2` เก็บ key ของตัวเองไว้ |
| unknown suffix / `lv.70` | sweep ตาม prefix ลบทังคู่; MT-8 ยัง assert ทั้งสองกรณี |
| namespace ของ EA จริง/instance อื่นถูกลบ | sweep จำกัดที่ prefix ของ instance ที่ลงทะเบียนเท่านั้น |
| fixture ล้มหลังลงทะเบียน | registry + `OnDeinit` safety net ยังทำงาน |
| R1 ถอยหลัง | ไม่มีการแก้ `GridRuntimeWorkerDispatch.mqh`/EA/MT-7 sequencing ในรอบนี้ |

### 16.5 Finding Closure Matrix (รอบ R2 cleanup)

| ID | สิ่งที่ต้องแก้ | Acceptance condition | ไฟล์/ตำแหน่ง | หลักฐาน | สถานะ |
|---|---|---|---|---|---|
| R2-A | enumeration ต้อง fail closed ไม่ข้าม index | ทุก index ถูกตรวจ, scan ที่ไม่ครบทายเป็น failure, ไม่คืน partial count, callers propagate, ลบทุก key ตรวจผล, flush + fresh full enumeration = 0 key, ยัง exact-prefix | `test_grid_mirror_repair.mq5`: `CollectKeysWithPrefix()`, `CountKeysWithPrefix()`, `DeleteKeysWithPrefix()`, `AssertNamespaceCleaned()`, `Prepare()`, MT-8 stray case | static trace ตาม §16.1 + compile 0/0 ของ suite; **Product Owner รัน no-trade tests ครบทุกไฟล์แล้ว PASS (2026-12-08, §16.7)** | **FIXED (โค้ด+compile+PO runtime) — รอ CTO Review รอบ 7** |
| R2-B | prefix ต้องมาจาก production | accessor read-only คืน prefix ที่ลงท้ายด้วย `.` (หรือ `""` เมื่อยังไม่ init); test เรียกใช้แทนการ format เอง; ไม่มี format string ซ้ำ | `GridPersistence.mqh` (`NamespacePrefix()`), `test_grid_mirror_repair.mq5` (`MirrorPrefixFor()`, `MirrorKeyFor()`) | `grep` ตาม §16.2 + compile 0/0; **Product Owner รัน no-trade tests ครบทุกไฟล์แล้ว PASS (2026-12-08, §16.7)** | **FIXED (โค้ด+compile+PO runtime) — รอ CTO Review รอบ 7** |
| R1 (regression) | ต้องไม่ถูกแก้/ถอยหลัง | dispatcher ยังเป็นตัวเดียว, MT-7 ยัง 3 invocation แยก + recovery + idle, attempt ≤1/invocation | `GridRuntimeWorkerDispatch.mqh`, `TGK_GridV1.mq5`, MT-7 | ไม่มี diff ของไฟล์เหล่านี้ในรอบนี้; EA compile 0/0 | **FIXED (ไม่ถอย)** |
| R3 (regression) | MT-2 wording/behaviour | MT-2 ยัง pin 4 ข้อเดิม | `RunMT2MirrorAbsentBeforeRepair()` | ไม่ได้แก้ MT-2 ในรอบนี้ | **FIXED (ไม่ถอย)** |

### 16.6 Compile evidence (Implementer, 2026-12-08)

| Program | เหตุที่เกี่ยวข้อง | ผล |
|---|---|---|
| `Experts/TGK/TGK_GridV1.mq5` | include chain `GridLifecycle.mqh` → `GridPersistence.mqh` | `Result: 0 errors, 0 warnings, 18999 ms elapsed, cpu='X64 Regular'` |
| `Experts/TGK/Tests/Grids/test_grid_mirror_repair.mq5` | suite ที่แก้ | `Result: 0 errors, 0 warnings, 19434 ms elapsed, cpu='X64 Regular'`; คอมไพล์ซ้ำครั้งสุดท้ายหลังปรับ doc comment: `Result: 0 errors, 0 warnings, 23090 ms elapsed, cpu='X64 Regular'` |
| `Experts/TGK/Tests/Grids/test_grid_mode_reset.mq5` | include `GridPersistence.mqh` ตรง | `Result: 0 errors, 0 warnings, 11384 ms elapsed, cpu='X64 Regular'` |
| `Experts/TGK/Tests/Grids/test_grid_persistence.mq5` | include `GridPersistence.mqh` ตรง | `Result: 0 errors, 0 warnings, 1789 ms elapsed, cpu='X64 Regular'` |
| `Experts/TGK/Tests/Grids/test_grid_post_reset_entry.mq5` | include `GridPersistence.mqh` ตรง | `Result: 0 errors, 0 warnings, 12987 ms elapsed, cpu='X64 Regular'` |
| `Experts/TGK/Tests/Grids/test_grid_restart_persistence.mq5` | include `GridPersistence.mqh` ตรง | `Result: 0 errors, 0 warnings, 2585 ms elapsed, cpu='X64 Regular'` |

Environment: `WINEPREFIX="$HOME/wine-python-mt5"`, `MetaEditor64.exe`, `/inc:` = repository root; `compile.log` ถูกลบหลังอ่านผลทุกโปรแกรม. รายการโปรแกรมมาจาก `grep -rl "GridPersistence.mqh" --include=*.mq5` (ได้ 4 ไฟล์) + EA ที่ include ผ่าน `GridLifecycle.mqh` + suite ที่แก้.

### 16.7 Test evidence (Product Owner, 2026-12-08)

- **Implementer ไม่ได้รัน MT5 test suite ใด ๆ** ตาม `AGENTS.md`; compile เท่านั้น (§16.6)
- **Product Owner รายงาน (2026-12-08):** รัน no-trade tests ครบทุกไฟล์บน source/test ปัจจุบันของรอบ §16 และ **ผ่านหมดทุกไฟล์** (ไม่พบ failure)
- ไม่ได้ระบุตัวเลข tests/assertions ต่อ suite ในรายงานรอบนี้; จำนวน test/assertion เปลี่ยนจาก §15.4 เพราะเพิ่ม assertion "enumerated completely" ใน `AssertNamespaceCleaned()` และใน MT-8 stray case — **ตัวเลข 14 tests / 542 assertions ใน §14.5 เป็นของไฟล์ก่อน remediation และใช้อ้างอิงกับรอบนี้ไม่ได้**
- **MT-7 ทดสอบ shared production dispatcher ตรง ๆ ไม่ใช่ OS timer event จริง** (เหมือน §15.7 ข้อ 1)
- สถานะ: **Test PASS (Product Owner)** — ยังไม่ใช่ CTO approval; WP-06D ยังไม่ Done

### 16.8 Git / scope evidence

- ไม่มี commit/push/stage/unstage; staged/unstaged/untracked เดิมถูก preserve
- git diff --check = 0
- การตรวจรอบ CTO Review 7 (2026-12-08): git diff --cached --check **ไม่ผ่าน** เพราะมี trailing spaces 4 บรรทัด (บรรทัด 3–6) ในไฟล์ staged เดิม MIRROR_FEASIBILITY_TESTS_R2_CLEANUP_REMEDIATION_FREEBUFF_HANDOFF.md; ไม่แก้หรือ stage ใหม่เพื่อรักษา index เดิม
- ไม่มี Trade Request, ไม่แตะ Position, ไม่รัน EA บนบัญชีจริง, ไม่เปลี่ยน Grid trading behaviour, Mirror repair eligibility, Schema 1/2, Canonical authority หรือ worker gates

### 16.9 Limitations

1. `GlobalVariableName()` ไม่มีสัญญาณแยก "ชื่อว่างจริง" ออกจาก "อ่านไม่ได้" → เลือก fail closed (scan ล้มเหลวทั้งครั้ง) ตาม handoff §3; ไม่มีกรณีที่ test จำลองความล้มเหลวนี้ได้เอง (แพลตฟอร์มไม่เปิดทางให้บังคับให้อ่านชื่อไม่ได้) — พิสูจน์ได้ด้วย static trace เท่านั้น
2. `GlobalVariablesFlush()` เป็น `void` จึงตรวจผลไม่ได้; หลักฐานที่เหลือคือ fresh complete enumeration หลังลบ
3. Terminal Global Variables เป็น in-process store → ไม่พิสูจน์ OS-level durability (เหมือนเดิม)
4. `OnDeinit` cleanup ยังเป็น last-resort ที่ไม่รายงาน assertion (ตามดีไซน์เดิม) — failure ที่ตรวจได้ถูกนับใน per-case และ registry แล้ว

### 16.10 Next

Product Owner รัน no-trade tests ทุกไฟล์บน source/test ปัจจุบันแล้วรายงานว่า **ผ่านหมดทุกไฟล์ (2026-12-08, §16.7)** → ส่งเข้า CTO Review รอบ 7

---

## 17. CTO Formal Code Review รอบ 7 — APPROVED (2026-12-08)

### 17.1 ผลตรวจ

**ผล: APPROVED สำหรับ Source Code และ No-Trade Test implementation ใน WP-06D**

| ID | ประเด็นตรวจ | ผล |
|---|---|---|
| CR7-01 | MT-7 ใช้ TGKGridRunSerializedRuntimeCycle() ตัวเดียวกับ Production EA; 3 failed cycles, recovery และ idle เป็นคนละ invocation; แต่ละ invocation dispatch worker ได้ตาม contract | PASS |
| CR7-02 | Mirror cleanup enumerate ครบหรือ fail closed; ไม่ข้าม index; ตรวจผลการลบทุก key; flush และ enumerate ใหม่; prefix มาจาก CTGKGridPersistence::NamespacePrefix() และมี delimiter ป้องกันการชน instance | PASS |
| CR7-03 | Reset Close ที่บันทึก TGK_GRID_RESET_CLOSE_ERROR แล้วไม่ส่ง Close ซ้ำใน cycle ถัดไปหรือหลังสร้าง orchestrator/metadata owner ใหม่; Mapping ยังคงอยู่ | PASS |
| CR7-04 | TP ที่บันทึก TGK_GRID_PROTECTION_ERROR แล้วไม่ส่ง Modify ซ้ำหลังสร้าง TP manager ใหม่; Mapping ยังคงอยู่ | PASS |

### 17.2 หลักฐาน

- Compile โดย CTO: TGK_GridV1.mq5, test_grid_mode_reset_close.mq5 และ test_grid_position_management.mq5 ผ่าน 0 errors / 0 warnings
- Product Owner รายงานว่า No-Trade Tests ทุกไฟล์ผ่านหมด (2026-12-08); ไม่ได้รัน Trade Request หรือ Strategy Tester ในรอบนี้
- Source review ครอบคลุม shared dispatcher, Mirror enumeration/prefix, durable Reset Close ERROR และ TP Protection ERROR พร้อม restart tests
- git diff --check ผ่าน; git diff --cached --check พบ trailing spaces 4 บรรทัดใน staged handoff file เดิมตาม §16.8

### 17.3 ข้อจำกัดที่ยอมรับ

1. MT-7 เรียก production dispatcher ตัวเดียวกับ OnTick()/OnTimer() แต่ไม่ได้จำลองการเกิด OS timer event จริง
2. ไม่สามารถฉีด failure ของ GlobalVariableName() ใน harness ได้; fail-closed behavior ตรวจจาก source
3. GlobalVariablesFlush() เป็น void; read-back/scan ยืนยันได้เฉพาะ Terminal-visible state ไม่ใช่ OS/power-loss durability
4. Gap 7 — automatic Reset trigger เมื่อเปลี่ยน GridStep/Bounds อย่างเดียว — แยกเป็นงานอนาคต ไม่ใช่ Acceptance Criterion ของ WP-06D
5. Strategy Tester trade scenarios ยังไม่ได้รันและต้องมี Product Owner approval แยก

### 17.4 สถานะและขั้นต่อไป

- CTO Formal Code Review: **APPROVED**
- Product Owner No-Trade Test verification: **PASS (ผู้ใช้รายงาน, 2026-12-08)**
- WP-06D: **CLOSED (2026-12-08)** ตาม Product Owner decision: acceptance ของ WP-06D จำกัดที่ implementation + no-trade verification + CTO Formal Code Review. Strategy Tester scenarios ถูกแยกเป็น WP ย่อยและไม่ใช่เกณฑ์ปิด WP-06D.
- ปัญหา BUY ที่พบใน Strategy Tester (หลัง TP ปิด Position แล้วเกิด `POSITION_PROTECTION_ERROR` และ `Deal correlation RECOVERY ERROR`; Entry Gate ปิดและไม่มีรายการใหม่) ยังเป็น defect ที่เปิดอยู่ ย้ายไป WP-06E เพื่อวิเคราะห์/แก้/ทดสอบ ไม่ได้ยอมรับเป็น PASS.
- WP-06E trade execution ยังไม่ได้รับอนุญาต; ต้องรอ Product Owner อนุมัติอย่างชัดเจนก่อนส่ง simulated Trade Requests.
- Git: staged เดิม 49 paths ยังคงอยู่; หลังอัปเดตเอกสารมี unstaged changes เพิ่ม 8 paths (เอกสาร/Serena memory) และไม่มี untracked; ไม่มี stage/unstage/commit/push จาก CTO
