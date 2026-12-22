# Freebuff Handoff — WP-06D Mirror Feasibility Tests: R1/R2 Remediation

**Authorization:** Product Owner requested a detailed follow-up after CTO Review returned REQUEST CHANGES.
**Implementer:** Freebuff.
**Purpose:** Resolve only the two remaining findings in the MT-2…MT-8 Mirror Feasibility Tests.
**Current status:** WP-06D is NOT approved for closure. Return the work to CTO for review.
**Repository safety:** Do not commit/push. Do not stage/unstage. Preserve all existing staged, unstaged and untracked changes. Do not reset, checkout, stash, or overwrite unrelated work.

## 1. Review result and exact scope

The previous remediation improved the tests, but CTO identified two remaining gaps:

- **R1 — MT-7:** `CMirrorHarness::RunSerializedCycle()` is a test-side imitation of the production worker dispatch. MT-7 calls it three times inside a `for` loop. It does not exercise the exact production worker used by `OnTimer()` / `OnTick()`, so it does not prove the actual EA worker dispatch keeps repair serialized and prevents other workers from running.
- **R2 — cleanup:** cleanup is called per scenario, but `AssertNamespaceCleaned()` checks only a subset of known Mirror keys (commit, schema, config_epoch, lower_bound) plus canonical committed state. It does not prove that every Terminal Global Variable under the isolated instance prefix is absent. The fixed `DeleteState(64)` call also makes it important to verify that no higher-numbered level key or other unexpected key survives.

**Allowed files:** primarily
- `Experts/TGK/Tests/Grids/test_grid_mirror_repair.mq5`
- `Experts/TGK/TGK_GridV1.mq5`
- a narrowly scoped shared runtime-worker include, only if needed to let production and test call the same worker dispatcher
- `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/IMPLEMENTATION_REPORT.md`

Do not modify unrelated WP-06D behavior or expand the test scope.

---

## 2. R1 — Test the actual production serialized worker

### 2.1 Required outcome

MT-7 must prove that the **same production worker-dispatch code** used by both `OnTimer()` and `OnTick()`:

1. gives Mirror repair exclusive ownership of a cycle while repair is pending;
2. makes no more than one repair attempt during one worker invocation;
3. returns immediately after the repair branch;
4. does not dispatch Mode Reset, normal entry, TP/protection, close-management, or any other runtime worker while Mirror is unproven;
5. keeps the EA fail-closed after each failed repair cycle;
6. can recover only on a later invocation of that same serialized worker after the injected save failure is removed.

### 2.2 Do not repeat the previous approach

The following is **not acceptable**:
- calling `RunMirrorRepair()` directly from MT-7 to simulate a worker cycle;
- using a test-only `RunSerializedCycle()` that duplicates the production dispatch logic;
- calling a loop three times and labelling each iteration a timer cycle;
- creating a second implementation of the production worker order in the test;
- asserting only the resolver result while bypassing the worker that consumes it.

The test must not claim that it invoked a real operating-system timer event if the no-trade test harness cannot create one. Be precise about what is actually exercised.

### 2.3 Preferred implementation: one shared production dispatch seam

Inspect the current production path first:
- `Experts/TGK/TGK_GridV1.mq5::RunRuntimeCycle()`
- `RunMirrorRepairCycle()`
- `OnTimer()`
- `OnTick()`
- runtime-gate resolution and the repair worker state

If the EA source cannot be included by the test program, extract only the **worker dispatch decision/order** into a small shared production component that can be called by both the EA and the no-trade test. The EA and test must call the same function; do not copy its logic.

Keep account-specific and trade-capable operations behind the existing production callbacks/adapters. The MT-7 test must use fake/no-trade dependencies and must not gain access to a live trade adapter.

The shared seam must preserve the current production order and behavior:
- Mirror repair pending → run one repair cycle and return;
- otherwise Mode Reset pending → run one reset cycle and return;
- otherwise, only if runtime is ready and no recovery error, proceed to normal workers;
- no worker may run while the Mirror repair gate is active.

Do not change business rules, retry policy, gate meanings, or production operation ordering merely to make the test pass.

If a shared seam cannot be introduced safely without broad production refactoring, stop and report the exact obstacle, the files/functions involved, and the smallest safe alternative. Do not implement a broad redesign.

### 2.4 MT-7 cycle structure and assertions

Use one persistent isolated harness/fixture and one production worker invocation per cycle. Make cycle boundaries explicit. Do not hide the invocations inside a loop.

A suitable structure is:
- prepare canonical anchorless state with valid committed Mode Reset origin;
- remove Mirror;
- inject Mirror Save failure;
- evaluate startup/bootstrap and confirm it parks at `WAIT_MIRROR_REPAIR`;
- invoke the shared production worker once for Cycle 1;
- return from that invocation;
- invoke the same shared production worker once again for Cycle 2;
- return from that invocation;
- invoke the same shared production worker once again for Cycle 3;
- after three failed cycles, clear the injected save failure;
- invoke the same shared production worker once for the recovery cycle;
- optionally invoke one further idle cycle and prove it does not attempt repair again.

The exact test-function arrangement may differ, but there must be three individually identifiable worker invocations with a clear boundary between them. Do not use a loop to generate them.

For **each of the first three failed cycles**, assert:
- the shared production worker invocation completed;
- the production gate resolver selected the Mirror repair worker;
- exactly one repair attempt was made in that invocation (never more than one);
- cumulative attempt count advanced by exactly one for this injected-failure fixture;
- the repair failed;
- bootstrap status remains `WAIT_MIRROR_REPAIR`;
- repair remains pending/armed;
- no other worker was dispatched;
- no Canonical Journal/Snapshot state, sequence, request count, mapping, or geometry was changed by the failed repair;
- Mirror commit proof remains absent/unproven;
- no Trade Request was sent (the test program must remain structurally incapable of sending one).

After the third failure, assert:
- exactly three attempts occurred across three distinct invocations;
- status and gates remain fail-closed;
- no other worker ran;
- no Canonical mutation occurred;
- repair remains pending.

For the recovery invocation after removing the injected failure, assert:
- it is a later invocation of the **same shared production worker**;
- it performs exactly one repair attempt;
- Mirror save and read-back verification succeed;
- only after successful proof does bootstrap advance to the next valid canonical stage (for this anchorless fixture, `WAIT_ANCHOR_BOOTSTRAP`);
- no Anchor/geometry hydration or POST_RESET Intent is created merely by Mirror repair;
- no Trade Request is sent.

### 2.5 Test seam acceptance criteria

CTO will reject the change if:
- production EA uses one dispatcher while the test uses a copied/reimplemented dispatcher;
- test directly invokes `RunMirrorRepair()` as a substitute for the worker;
- the test seam can accidentally invoke live trade operations;
- the seam changes worker order or bypasses the runtime gate;
- the report calls a direct function call an actual timer event.

The report must identify:
- the shared production function/component used;
- the exact call path from `OnTimer()` and `OnTick()`;
- the exact call path from MT-7;
- how the test proves one repair attempt maximum per invocation;
- how the test proves early return/no other worker dispatch;
- any limitation: this is a direct invocation of the shared worker seam, not an operating-system timer event, if applicable.

---

## 3. R2 — Prove complete cleanup of each isolated namespace

### 3.1 Required outcome

Every scenario/subcase from MT-2 through MT-8 must:
1. own a unique isolated instance namespace;
2. register that namespace for suite-level emergency cleanup before creating persistent data;
3. clean its own namespace on the normal path;
4. verify that **no Terminal Global Variable with that exact instance prefix remains**;
5. verify canonical Snapshot/Journal test files/state are absent;
6. leave no test namespace behind after the suite cleanup pass.

A test must never delete or alter another test's namespace, another EA instance's namespace, or real account data.

### 3.2 Verify by exact prefix enumeration, not a partial key list

The current explicit checks for `commit`, `schema`, `config_epoch`, and `lower_bound` are insufficient.

After cleanup, enumerate Terminal Global Variables using the platform's available Global Variable enumeration API (e.g. `GlobalVariablesTotal()` and `GlobalVariableName(index)`). For each key, compare against the **exact full prefix** generated for the one test instance.

The verification must fail if **any** key remains under that prefix, including but not limited to:
- `commit`, `schema`;
- `magic`, `mode`, `state`, `anchor`, `step`, `lot`;
- reset/pending fields;
- `level_count`, `state_time`;
- `lower_bound`, `upper_bound`, `config_epoch`;
- any `lv.N` key, including an index above 63;
- any future/unknown suffix written under the same instance prefix.

Do not rely on a hard-coded list of currently known suffixes as the final proof. Exact-prefix enumeration ensures future fields are covered too.

Be careful with prefix matching: a namespace for instance `ABC` must not match or delete a different instance such as `ABC2`. Use the exact delimiter-terminated prefix produced by the same namespace/key builder as production.

### 3.3 Cleanup implementation

- Prefer using the production persistence namespace/key builder and deletion API where it safely supports complete deletion.
- If the production delete API accepts a fixed level count, do not assume that count covers every key. Either establish and assert the exact maximum created by this fixture, or add a narrowly scoped test cleanup that enumerates and deletes only keys under the exact test prefix.
- If enumerating and deleting keys, account for the collection changing as keys are deleted (for example, repeatedly scan from a stable index or collect exact-prefix names before deletion and then delete those names).
- Call `GlobalVariablesFlush()` after deletion.
- Re-enumerate after deletion and assert zero keys remain for that exact prefix.
- Do not use broad deletion by symbol, account, or common prefix.
- Do not alter the production EA's real-instance cleanup or lifecycle behavior just to simplify tests.

### 3.4 Canonical file/state cleanup

For each test instance:
- remove only that instance's Canonical Snapshot/Journal test files;
- reopen using a fresh storage object;
- verify no committed Snapshot/state remains;
- where the storage API exposes file enumeration or existence checks, verify the instance-specific files are absent, not merely that a cached in-memory object reports no state;
- ensure cleanup remains safe if preparation partially failed after the namespace was registered.

If canonical file cleanup cannot prove physical absence through the existing API, document exactly what is proven (for example, fresh reopen finds no committed state) and what cannot be inspected. Do not claim stronger verification than the test performs.

### 3.5 Cleanup must run on all test paths

Keep both:
- per-scenario cleanup + verification at the end of each MT-2…MT-8 scenario/subcase;
- suite-level registry cleanup + verification after all cases as a safety net.

The registry must be populated **before** any persistent data is written, including when `Prepare()` partially fails.

Review every `Tests.BeginTest()` path and every harness/instance creation:
- MT-2: one instance;
- MT-3: all subcases (including every separate schema/bounds/epoch fixture);
- MT-4: save-failure fixture;
- MT-5: every partial/missing/corrupt/valid-origin fixture;
- MT-6: canonical immutability fixture;
- MT-7: failure/recovery fixture;
- MT-8: every compatibility/isolation fixture.

Confirm every registered fixture is cleaned and verified, not only the main fixture in each test.

If an assertion fails, the test runner may continue; cleanup must still be reached. If a test exits early or setup fails, suite-level cleanup must still clean the registered namespace. Keep the final cleanup pass before the suite summary so cleanup failures affect the reported test result. Keep `OnDeinit()` cleanup only as a last-resort safety net; it must not replace the explicit, asserted cleanup pass.

### 3.6 Cleanup acceptance criteria

CTO will check:
- all created fixture IDs are registered before persistent writes;
- all MT-2…MT-8 fixtures are covered by cleanup;
- no test case calls broad deletion;
- the cleanup verifier enumerates all keys under exact prefix and proves zero remain;
- a deliberately seeded unexpected suffix and a deliberately seeded high-index `lv.N` key are both removed/detected by a focused cleanup test or assertions;
- fresh Canonical storage reopen proves no committed state remains;
- cleanup verification failures make the suite fail;
- registry cleanup still runs after a failed/partial `Prepare()`.

Add a test that seeds at least one unknown suffix under the fixture's exact Mirror prefix and one level key with an index greater than 63, then runs cleanup and proves both are gone. This specifically guards against repeating the fixed-count/partial-key weakness.

---

## 4. MT-2 / R3 — Do not regress the already accepted correction

R3 passed CTO review. Preserve the current correct MT-2 wording and behavior:
- valid committed Mode Reset repair origin + Mirror absent: no geometry hydration and no POST_RESET Intent before repair proof;
- while repair is pending/fails: remain fail-closed at `WAIT_MIRROR_REPAIR`;
- after serialized repair succeeds and read-back verifies: bootstrap may advance to the next valid Canonical stage (for this anchorless fixture, `WAIT_ANCHOR_BOOTSTRAP`);
- no Trade Request in the no-trade test.

Do not change repair eligibility, Canonical authority, Schema 1/2 compatibility, or reset history requirements.

Note: the current MT-2 test still calls `h.bootstrap.RunMirrorRepair()` directly. If R1's shared worker seam is available and safe, route the successful MT-2 repair through that same seam as well. At minimum, do not describe the direct method call as a serialized timer cycle. Do not expand this into a broader redesign.

---

## 5. Safety constraints

- No live/demo trading and no real Trade Requests.
- Do not add a live trade adapter to the no-trade test.
- Do not modify actual account Positions or existing EA instance data.
- Do not weaken fail-closed gates or alter approved Mirror repair eligibility.
- Do not alter Schema 1/2 compatibility or Canonical authority.
- Do not alter TP, Reset retry limits, Mode Reset commit policy, or other WP-06D product decisions.
- Do not expand to MT-1, MT-9, MT-10, Strategy Tester execution, or unrelated test suites.
- No unrelated refactors or formatting-only churn.

## 6. Required verification and report

1. Compile every affected MQL5 program. Report the exact list/count and compiler errors/warnings. If compilation cannot be performed in the current environment, state that explicitly; do not claim it passed.
2. Do **not** run MT5 tests. Product Owner runs them.
3. Run:
   - `git diff --check`
   - `git diff --cached --check`
4. Update `IMPLEMENTATION_REPORT.md` with:
   - exact R1 shared worker seam and call paths;
   - explicit note whether this invokes the shared worker directly or a real timer event;
   - MT-7 cycle boundaries and per-cycle evidence;
   - proof that other workers are not dispatched while repair is pending;
   - full-prefix GV cleanup implementation and zero-leftover verification;
   - fixture registry coverage for MT-2…MT-8;
   - unknown suffix + high-index level cleanup test;
   - canonical cleanup proof and any limitations;
   - compile list/results;
   - confirmation that MT5 tests were not run by Freebuff.
5. Return the changed-file list and a concise summary of each change to CTO for review.
6. Explicitly confirm no files were staged/unstaged and no commit/push was made.
7. Do not mark WP-06D Done or change Trello status.

## 7. Definition of Done for this handoff

This handoff is complete only when:
- MT-7 calls the same production serialized worker dispatcher as `OnTimer()` / `OnTick()`, without a copied dispatcher or direct repair-method shortcut;
- three distinct failed worker invocations each make at most one attempt and remain fail-closed;
- recovery occurs only on a later invocation of that same worker;
- every MT-2…MT-8 fixture is registered, cleaned, and verified;
- exact-prefix enumeration proves zero Mirror Global Variables remain for every fixture;
- unknown suffix and high-index level keys are covered;
- canonical cleanup is verified on a fresh storage reopen;
- MT-2 accepted behavior remains intact;
- compilation and diff checks are reported accurately;
- no commit/push or stage/unstage occurred.

**Return to CTO Review. Do not self-approve or close WP-06D.**
