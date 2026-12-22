# FREEBUFF HANDOFF — WP-06D Mode Reset Implementation

- **Date:** 2026-12-04
- **Repository:** `/Users/tachagon/Documents/13_Trade/1_Bot/BotTradeFramework`
- **Branch:** `feature/grid-trading`
- **Implementer:** Freebuff
- **Authorization:** Product Owner explicitly authorized Freebuff to continue WP-06D implementation on 2026-12-04. CTO Gate C is cleared for implementation against the approved contract below.

## 1. Start here

Read these repository files before changing code:

1. `AGENTS.md` and applicable project/implementer instructions.
2. `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/MODE_RESET_CTO_ARCHITECTURE.md` — authoritative technical decisions, especially §§8.1–8.6 and §9.
3. `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/SPEC.md`.
4. `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/TEST_PLAN.md`.
5. `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/MODE_RESET_DESIGN_PROPOSAL.md`.
6. `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/MODE_RESET_FEASIBILITY_REVIEW.md` and `MODE_RESET_MIRROR_FEASIBILITY_REVIEW.md`.
7. `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/IMPLEMENTATION_REPORT.md` and current source/tests to understand already completed TP work.

Treat the approved Architecture + SPEC + TEST_PLAN as the contract. If implementation reveals a conflict or a missing decision, stop and report it; do not silently change product behavior.

## 2. Scope and order

Implement the remaining **WP-06D Mode Reset** work only, including persistence, reset orchestration, runtime/bootstrap integration, Lifecycle Mirror behavior, diagnostics and required no-trade tests.

TP Protection work has already been reported implemented by Freebuff; do not rewrite it unnecessarily. Its MT5 verification remains pending with the Product Owner.

Do not start WP-06E Strategy Tester trade execution. Do not add Demo/Live trading authorization.

## 3. Approved Mode Reset behavior

- A Mode change resets **Mode + GridStep + Lower Bound + Upper Bound together**. FixedLot remains unchanged.
- Close only this EA instance's owned Positions. Never close foreign/manual/other-instance Positions.
- Before each Reset Close attempt, take a fresh complete/stable snapshot and freshly select/revalidate the exact Position Identifier, ownership and volume.
- Maximum **3 attempts per Position Identifier including the first**, with at most **1 attempt for that Identifier per serialized cycle**. Persist retry metadata before sending the request; preserve it across restart.
- If a prior Close request's outcome is unresolved after restart, **never resend automatically**. Fail closed and require operator/user recovery. Do not assume flat.
- Only commit the new configuration after complete/stable flat proof and successful reconciliation. Preserve the pending reset and fail closed on error; never force-clear mappings.
- After Mode Reset commit, wait for the first new-mode fill inside Bounds to establish the new Anchor. Anchor is the actual fill/VWAP, not an input or estimate.
- Keep the existing Step Reset behavior unchanged.

## 4. Lifecycle Mirror contract — mandatory

Canonical Snapshot + Journal + Reducer remain the only source of truth. Mirror is only a verified projection; it never authorizes trading by itself.

### Schema and write protocol
- Implement Mirror **Schema 2** with Lower Bound, Upper Bound and numeric Config Epoch.
- New build must continue reading legacy Schema 1. Schema 1 cannot prove Bounds/Epoch and is repairable only when valid committed Mode Reset history proves the expected post-reset state.
- Full Reset Key stays in Canonical Journal/Snapshot only. Mirror stores Config Epoch only.
- Keep Terminal Global Variables and the existing invalidate/commit-marker protocol: invalidate marker, write every field, write commit marker last, flush, then Restore/read-back and compare all supported fields.
- Add SaveIfChanged/equivalent to avoid unnecessary writes. Do not introduce file migration or generation swapping in WP-06D.
- `GlobalVariablesFlush()` returns void. Read-back proves only Terminal-visible values, not OS/power-loss durability. Never claim stronger guarantees.

### Repair eligibility and startup
- Canonical must be read first. Add an anchorless Canonical accessor/path; do not weaken the existing anchored-only `TryGetPersistedConfig`.
- Distinguish MATCH, ABSENT, REPAIRABLE_CONFIG_MISMATCH, IDENTITY_MISMATCH, LOT_MISMATCH and UNREADABLE.
- Auto-repair only when Canonical proves a valid committed Mode Reset and expected anchorless post-reset state, and Mirror is ABSENT or a repairable config mismatch (including legacy Schema 1 / naturally expired Mirror).
- No valid committed reset history + absent Mirror => fail closed.
- Identity/namespace, Magic and FixedLot mismatch => fail closed; never auto-repair them.
- `WAIT_MIRROR_REPAIR`: OnInit returns INIT_SUCCEEDED so EA stays attached; `g_runtime_ready=false`; all trading workers stay disabled. A serialized OnTimer repair path must work independently of `g_runtime_ready`. No POST_RESET Initial Intent or Trade Request before verified repair.
- Keep the documented limitation that namespace mismatch may appear as ABSENT because namespace is encoded in the GV key.

### Critical: refresh after ANCHOR_BOOTSTRAP
Product Owner explicitly approved this additional rule:
- After valid `ANCHOR_BOOTSTRAP` is durably appended, flushed and published, refresh Mirror from the now-anchored Canonical projection.
- Read it back and verify Schema, Identity, Magic, FixedLot, Mode/Step/Bounds, Config Epoch and Anchor before reopening **new Position entries**.
- If this post-anchor Mirror write/read-back fails, block **only new Position entries** and retry Mirror refresh in a separate serialized path.
- After geometry hydration and WP-05C reconciliation, TP/protection and close/position-management workers for already-open Positions **must continue operating normally** while the Mirror refresh is pending.
- Do not let `g_runtime_ready` or a Mirror-refresh status accidentally disable management/protection of an existing Position. Use a distinct status/gate such as `ANCHOR_MIRROR_REFRESH_PENDING` if needed.
- This exception applies only to a valid durable Anchor Bootstrap followed by Mirror write/read-back failure. Identity/Magic/FixedLot mismatch or unreadable Canonical remains fail closed.

## 5. Required tests

Implement/update the no-trade tests in TEST_PLAN, especially:
- MR-01…MR-42 as specified in Architecture §10.
- MT-1…MT-10 as specified in TEST_PLAN.
- D-13…D-18 for Reset/TP interaction and retry behavior.
- Regression coverage for existing Step Reset, fresh Initial Entry, persistence/restore, Position Mapping and runtime restoration.

**MT-9:** Valid ANCHOR_BOOTSTRAP refreshes Mirror from anchored Canonical; read-back verifies Anchor and all required fields before new-entry gate opens.

**MT-10:** Anchor Mirror refresh write/read-back failure blocks new entries and retries serially, while existing Position TP/protection and close management continue after geometry hydration + WP-05C reconciliation; no new Entry Request.

No Unit Test may send a Trade Request. Use fake Position/Trade/Storage/Snapshot ports.

## 6. Safety and repository rules

- Preserve every existing staged, unstaged and untracked change. Inspect `git status` and diffs before editing; do not reset, clean, stash, stage or unstage unrelated work.
- Do not Commit or Push.
- Do not modify unrelated work packages.
- Keep changes limited to WP-06D.
- Run the relevant compile/static checks and all affected no-trade tests. Report exactly what was run and its result. Product Owner runs MetaEditor/MT5 verification.
- If any test or compile fails, report the exact failure; do not claim PASS.
- Update `IMPLEMENTATION_REPORT.md`, WP-06D docs and project status with changed files, test evidence, compile result, known limitations and any remaining work.

## 7. Required completion report to CTO

Provide:
1. Summary of implementation and changed files.
2. How the reset lifecycle and Mirror repair/refresh paths work.
3. How existing Position management remains active if post-anchor Mirror refresh fails.
4. Compile/static-check commands and exact results.
5. Test names/counts and exact PASS/FAIL results.
6. Any unresolved issue or deviation from the approved contract.

**Do not commit or push.**
