# Freebuff Handoff — WP-06D Mirror Feasibility Tests Remediation

**Authorization:** Product Owner requested this follow-up after CTO Review of MT-2…MT-8.
**Implementer:** Freebuff.
**Purpose:** Resolve the remaining review findings only. This is not a new feature task.
**No commit/push. Do not stage or unstage. Preserve every existing staged, unstaged and untracked change.**

## Review findings to address

### R1 — MT-7 must prove separate serialized retry cycles

Current MT-7 invokes the mirror repair method repeatedly from one test execution path. That does not prove the requirement of at least three separate serialized timer cycles.

Required:
- Rework MT-7 so each failed retry is triggered by a distinct serialized-cycle invocation, with a clear cycle boundary.
- Prefer exercising the same production serialized worker/path used by OnTimer, through an existing test seam or a narrowly scoped test seam if necessary.
- Do not merely call `RunMirrorRepair()` several times in a loop and label each call a timer cycle.
- Assert after each cycle: retry count advances by no more than one, status remains `WAIT_MIRROR_REPAIR`, and no Trade Request is issued.
- After at least three separate failed cycles, assert the EA remains fail-closed and repair can proceed only through the serialized repair path.
- If the current architecture makes true timer-cycle testing impossible without production changes, do not make speculative production changes. Explain the limitation and propose the smallest safe test seam for CTO approval first.

### R2 — Clean up every test's isolated Terminal Global Variable namespace

Current cleanup is not consistently performed by every MT case.

Required:
- Every MT-2…MT-8 scenario must clean up the exact namespace it created, including all success and failure paths.
- Use a reliable per-test cleanup pattern (e.g. a scoped harness cleanup/finalization helper) so an assertion failure cannot leave test data behind.
- Verify after cleanup that the namespace's relevant keys are absent.
- Do not delete or modify another test's namespace or any real EA instance data.
- Record cleanup verification in the test/report.

### R3 — Align MT-2 wording in TEST_PLAN with approved Architecture

The current `TEST_PLAN.md` wording says Mirror absence must result in `WAIT_MIRROR_REPAIR` as an unconditional final expectation. The approved Architecture permits the repair worker to repair an eligible Mirror and then continue through the prescribed bootstrap stages; the test must distinguish the parked state before repair from the successful state after repair.

Required:
- Update only the MT-2 wording in `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/TEST_PLAN.md` to express:
  1. For a valid committed Mode Reset repair origin with Mirror absent, bootstrap must not hydrate geometry or create POST_RESET Intent before repair is proven.
  2. While repair is pending or fails, status/gates remain fail-closed in `WAIT_MIRROR_REPAIR`.
  3. After serialized repair succeeds and read-back verifies the Mirror, bootstrap may advance to the next valid canonical stage (e.g. `WAIT_ANCHOR_BOOTSTRAP` for anchorless canonical state).
  4. No Trade Request is sent by the no-trade test.
- Keep the wording consistent with the approved Architecture and existing implementation. Do not change the policy that only a valid committed Mode Reset history permits automatic repair.
- Check related MT-2 report wording and correct it if it incorrectly implies that `WAIT_MIRROR_REPAIR` must remain the status after successful repair.

## Scope and constraints

- Main files expected:
  - `Experts/TGK/Tests/Grids/test_grid_mirror_repair.mq5`
  - `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/TEST_PLAN.md`
  - `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/IMPLEMENTATION_REPORT.md`
- No production source changes unless a concrete defect is found. If one is found, stop and report exact evidence plus the minimal proposed fix before editing production code.
- No real Trade Requests; do not mutate real account Positions.
- Do not weaken fail-closed behavior, alter repair eligibility, change Schema 1/2 compatibility, or modify Canonical authority.
- Do not expand scope to MT-1, MT-9, MT-10, Strategy Tester trading, or unrelated tests.
- Do not commit/push, stage/unstage, or discard/overwrite existing user changes.

## Verification and handoff

1. Compile all affected MQL5 programs where possible; report exact program count and errors/warnings.
2. Do not run MT5 test suites; Product Owner runs them.
3. Update the implementation report with the exact MT-7 cycle method, per-cycle assertions, cleanup coverage, and MT-2 wording change.
4. Run `git diff --check` and `git diff --cached --check`.
5. Report all changed files and explicitly confirm no staging, unstaging, commit, or push was performed.
6. Return the work for CTO Review. Do not mark WP-06D Done.
