# WP-06D R2 Cleanup Verification Remediation — Freebuff Handoff

**Role:** Freebuff implementation handoff  
**Project:** TGK BotTradeFramework  
**Work Package:** WP-06D — Mirror Feasibility Tests (MT-2 through MT-8)  
**Scope:** Fix the remaining R2 cleanup-verification findings only  
**Status:** CTO Review returned REQUEST CHANGES; R1 is already accepted

---

## 1. Objective

Complete R2 so the MT-2…MT-8 test suite can prove that cleanup removed **every** Terminal Global Variable belonging to the exact isolated test Instance namespace.

The current implementation is close, but it has one correctness gap:

- `CollectKeysWithPrefix()` silently skips a failed `GlobalVariableName(index)` read.
- Therefore, a partial enumeration can be mistaken for a complete enumeration and cleanup can incorrectly pass.

There is also a maintainability gap:

- The test independently reconstructs the Mirror namespace prefix instead of obtaining it from the production persistence implementation.
- The test and production code could drift apart in a future change.

Fix these two points with the smallest safe change. Do not reopen R1.

## 2. R1 is accepted — preserve it

The CTO accepted the current R1 approach:

- The EA's `OnTick()` and `OnTimer()` call the shared production dispatcher.
- MT-7 invokes that same shared dispatcher directly for three distinct invocations.
- The test correctly states that these are direct invocations of the shared worker seam, **not actual operating-system timer events**.

Do not change `GridRuntimeWorkerDispatch.mqh`, the EA worker ordering, MT-7 cycle sequencing, or R1 documentation unless a directly necessary compile issue is found. If such an issue appears, stop and report it instead of expanding scope.

## 3. R2-A — Enumeration must fail closed

### Current defect

In `Experts/TGK/Tests/Grids/test_grid_mirror_repair.mq5`, `CollectKeysWithPrefix()` currently does this when `GlobalVariableName(i)` returns an empty name:

- Checks `GetLastError()`.
- Resets the error if non-zero.
- Continues scanning.
- Returns the count of names it happened to collect.

This is unsafe for a cleanup proof. A failed name lookup must never be interpreted as “there are no more keys”.

### Required correction

Refactor enumeration so the caller can distinguish:

1. Complete successful enumeration, including zero matching keys.
2. Enumeration failure / incomplete scan.

Acceptance requirements:

- Check the result of every `GlobalVariableName(i)` call.
- If any index cannot be read, mark the entire enumeration as failed and return failure. Do not silently skip the index.
- Do not return a partial count as a successful result.
- `CountKeysWithPrefix()`, `DeleteKeysWithPrefix()`, cleanup verification, and all callers must propagate enumeration failure.
- A failed enumeration must fail the test / cleanup assertion. It must not report cleanup success.
- Preserve exact delimiter-terminated prefix matching. For example, namespace `ABC.` must not match `ABC2.`.
- Collect the full list before deleting any key because deletion changes enumeration indices.
- Check the return value of every `GlobalVariableDel(name)`. Any deletion failure must make cleanup fail.
- Call `GlobalVariablesFlush()` after deletion, then perform a fresh full enumeration. Cleanup passes only if that enumeration succeeds and returns zero matching keys.
- Avoid treating a legitimate zero-key namespace as an enumeration error.
- If the platform API provides no reliable way to distinguish an unreadable name from a valid empty name, fail closed and document the limitation; do not silently skip it.

Do not add retry loops that can hide a persistent enumeration failure.

## 4. R2-B — Use the production namespace prefix

### Current concern

The test's `MirrorPrefixFor()` independently formats:

`TGK.G.<account>.<symbol>.<instance>.`

Production currently constructs its namespace in `CTGKGridPersistence::Initialize()`. Keeping two independent format strings risks future drift.

### Required correction

Use the production implementation as the single source of truth for the exact prefix.

Preferred minimal approach:

- Add a small read-only accessor to `CTGKGridPersistence` (for example, `NamespacePrefix()`) that returns the exact delimiter-terminated prefix used by its internal `Key(suffix)` method.
- Return an empty string / failure when the persistence object is not initialized.
- In the test, initialize a temporary `CTGKGridPersistence` for the requested symbol and Instance ID, then obtain the prefix through that accessor.
- Make the test's `MirrorPrefixFor()` delegate to this production accessor, or remove it and use the accessor directly.
- Keep the returned prefix exact, including the final delimiter.
- Do not duplicate the format string in another test helper.

This should be a read-only accessor only. Do not change the production namespace format, key names, persistence schema, save protocol, or deletion behavior.

If adding the accessor is not safe or the class cannot expose it without a wider change, stop and report the obstacle plus the smallest alternative. Do not silently choose a second independent prefix implementation.

## 5. Cleanup coverage that must remain

Preserve and verify the existing R2 coverage:

- Every MT-2…MT-8 fixture is registered before its first persistent write.
- Each test case performs its own cleanup and verifies the result.
- The suite-level cleanup safety net remains.
- The final OnDeinit cleanup remains a last-resort cleanup for only registered test namespaces.
- Cleanup touches only the exact isolated Instance prefix and the exact Canonical file stem for that test Instance.
- No broad deletion by symbol, account, or general TGK prefix.
- The test for an unknown future suffix remains.
- The test for a high-index level key such as `lv.70` remains.
- The sibling Instance isolation test (for example, `MT8E` vs `MT8E2`) remains and proves the sibling's keys survive cleanup of the first Instance.
- After Canonical file cleanup, a fresh storage object reopens the same Instance and verifies there is no committed state and no matching Snapshot/Journal files.
- Any cleanup or verification failure must be counted as a test failure.

If a fixture fails during `Prepare()` after registration, the suite-level safety net must still be able to clean its partially created namespace.

## 6. Safety and scope limits

- No real Trade Requests.
- No opening, closing, or modifying account Positions.
- Do not run the EA on a live or demo trading account.
- Do not change Grid trading behaviour, Mirror repair eligibility, Schema 1/2 rules, Canonical authority, or worker gates.
- Do not change R1 or expand into WP-06E / Strategy Tester trading.
- Do not refactor unrelated persistence or test code.
- Do not modify other MT-2…MT-8 expected behaviours except where required to propagate cleanup failure.
- Do not stage, unstage, commit, or push anything.
- Preserve all existing staged, unstaged, and untracked changes.

## 7. Required verification and report

1. Compile every affected MQL5 program using the project's existing compile workflow.
2. Report the exact list of compiled programs and the compile result (errors and warnings).
3. Do **not** run the MT5 test suite; the Product Owner runs MT5 tests.
4. Do not claim MT-2…MT-8 passed unless the Product Owner has run them.
5. Run:
   - `git diff --check`
   - `git diff --cached --check`
6. Update `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/IMPLEMENTATION_REPORT.md` with:
   - The enumeration-failure correction.
   - The production-backed prefix source.
   - How deletion errors and post-flush verification are handled.
   - Compile evidence.
   - A clear statement that MT5 tests were not run by Freebuff.
   - A clear statement that MT-7 tests the shared production dispatcher directly, not an actual OS timer event.
7. Return the changed-file list, concise implementation summary, compile evidence, diff-check results, and any limitation to the CTO for review.
8. Do not mark WP-06D Done.

## 8. Acceptance checklist

- [ ] Enumeration failure cannot be treated as a successful partial scan.
- [ ] All enumeration callers propagate failure.
- [ ] Every key deletion result is checked.
- [ ] Flush is followed by a fresh complete enumeration.
- [ ] Cleanup succeeds only when the complete enumeration proves zero keys under the exact prefix.
- [ ] The exact prefix comes from the production persistence implementation.
- [ ] Unknown suffix, `lv.70`, and sibling namespace isolation tests remain.
- [ ] Per-case, suite-level, and OnDeinit cleanup paths remain safe.
- [ ] Canonical cleanup is verified by fresh storage reopen and file enumeration.
- [ ] R1 implementation and accepted MT-7 semantics remain unchanged.
- [ ] Affected programs compile with reported evidence.
- [ ] No MT5 tests, Trade Requests, staging changes, commit, or push by Freebuff.
