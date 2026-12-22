# Freebuff Handoff — WP-05C Stable Empty-Owned Snapshot with Foreign Positions

**Authorization:** Product Owner approved on 2026-12-06.
**Implementer:** Freebuff.
**Scope:** Focused WP-05C contract, implementation and tests correction required by WP-06D Mode Reset.
**No commit/push. Preserve all existing staged, unstaged and untracked changes.**

## Goal

Allow a Mode Reset to prove this Grid instance is flat when other unrelated account Positions remain open.

A Foreign/manual/other-instance Position must never be adopted, closed, or treated as an owned Position. Its presence must not block this instance's reset once a complete and stable account scan proves the Owned Position Set is empty.

## Approved behavior

Accept a stable empty Owned Position Set even when Account Position Total is non-zero, only when all conditions hold:

1. Both full-account scans complete successfully.
2. Every enumerated Position in both scans is validated (ticket selection and required properties).
3. Both scans report the same Account Position Total.
4. Both scans produce matching Owned Position Sets.
5. Both matching Owned Position Sets are empty.

If any enumeration, selection, property read, count check, or stability check fails, the snapshot remains invalid/unstable and must not be used to prove flatness.

Do not require Foreign Position details to match between scans beyond the existing full-scan validation and stable account total. The accepted comparison remains the existing order-independent Owned Set comparison.

## Required changes

1. Update `Docs/EAs/Grid/WorkPackages/WP-05C/SPEC.md` to state the approved empty-owned rule explicitly and remove ambiguity that an empty/partial scan is invalid. A *complete, stable scan whose Owned projection is empty* is valid; an incomplete/partial scan is not.
2. Update `Docs/EAs/Grid/WorkPackages/WP-05C/TEST_PLAN.md` with direct cases for:
   - Account has only validated Foreign Positions; both scans complete, totals match, Owned Sets both empty => accepted stable snapshot.
   - Failure to enumerate/select/read any Position => rejected.
   - Account total differs between scans => unstable/rejected.
   - An owned Position appears between scans => Owned Sets differ; unstable/rejected.
   - An owned Position disappears between scans => Owned Sets differ; unstable/rejected.
   - Empty account (zero total) remains accepted only after both complete scans.
3. Update `Include/BotTrade/Grid/GridOpenPositionSnapshot.mqh` so the current `empty_with_nonzero_total` rejection no longer blocks a valid empty Owned Set under the conditions above. Keep all other fail-closed checks.
4. Add/update no-trade tests in the WP-05C snapshot test suite.
5. Update `Experts/TGK/Tests/Grids/test_grid_mode_reset_integration.mq5` with the previously missing integrated Scenario 8: a Foreign Position remains open while all owned Positions close; the stable empty Owned Set allows reset commit exactly once. Assert the Foreign Position is never closed/adopted and does not block commit.
6. Update the WP-05C implementation report and WP-06D implementation report with changed files and exact evidence.

## Non-negotiable safety

- Unit tests must not send Trade Requests or call real account mutation APIs.
- Do not close, adopt, map, or otherwise mutate Foreign/manual/other-instance Positions.
- Do not accept partial scans, failed property reads, changing totals, or changing Owned Sets.
- Do not weaken duplicate ticket/identifier checks or exact Symbol + Magic ownership filtering.
- No unrelated source changes. If another design conflict is found, stop and report it before expanding scope.
- Do not stage, unstage, commit, or push.

## Verification and handoff

- Compile every affected MQL5 test/EA program to 0 errors / 0 warnings when possible; record exact evidence or limitation.
- Do not run MT5 test suites. Product Owner runs them.
- Report exact tests added/changed and expected outcomes.
- Preserve the current staged state and all unrelated changes.
