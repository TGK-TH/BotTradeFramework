# Freebuff Handoff — WP-06D Mirror Feasibility Tests MT-2…MT-8

**Authorization:** Product Owner approved on 2026-12-06 as a separate follow-up task.
**Implementer:** Freebuff.
**Dependency:** Complete WP-05C foreign-position flatness correction and the WP-06D Gap 3 remediation/review first.
**No commit/push. Preserve all existing staged, unstaged and untracked changes.**

## Goal

Add the remaining approved no-trade tests MT-2 through MT-8 from `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/TEST_PLAN.md`. These are separate from the Gap 3 integrated reset suite and must not be silently treated as already covered.

## Required scenarios and expected results

- **MT-2 — Anchorless Canonical after committed Mode Reset, Mirror absent:** startup enters `WAIT_MIRROR_REPAIR`; no geometry hydration, POST_RESET Intent, or Trade Request occurs before repair.
- **MT-3 — Mirror Schema compatibility:** Schema 2 compares Lower Bound, Upper Bound and Config Epoch exactly; Schema 1 can be read but is repairable only with valid committed Mode Reset history.
- **MT-4 — Mirror Save failure:** remain `WAIT_MIRROR_REPAIR`; all trade workers remain disabled.
- **MT-5 — Missing commit marker / partially written fields:** treat as ABSENT; repair from Canonical only when the approved repair-origin rule is satisfied; never accept partial values.
- **MT-6 — Canonical immutability during repair:** repair does not change Canonical epoch, config, mappings or journal.
- **MT-7 — Repeated serialized repair failures:** after at least three serialized timer cycles, remain `WAIT_MIRROR_REPAIR`; zero Trade Requests; retries occur only through the serialized repair path.
- **MT-8 — Cross-version schema behavior:** new build reads Schema 1; old-build behavior against Schema 2 is documented/tested where the harness permits and must fail closed without downgrade; each test cleans its isolated Terminal Global Variable namespace.

Use existing fake ports/test seams where available. Add a focused test file or extend existing files based on the current architecture; avoid duplicating tests already proving the exact scenario.

## Constraints

- No production source changes unless a concrete defect is found. If a defect is found, stop and report the exact evidence and proposed minimal fix before changing production code.
- Unit tests must never send Trade Requests or mutate real account Positions.
- Do not alter the approved Mirror repair eligibility rules, Schema 1/2 behavior, canonical authority, or worker-gating rules to make a test pass.
- MT-1, MT-9 and MT-10 are not part of this task; retain their existing status/coverage and do not claim MT-2…MT-8 closes them.
- Do not add Strategy Tester trading scenarios. Those require separate Product Owner approval.
- Do not stage, unstage, commit, or push.

## Verification and handoff

- Compile all affected MQL5 programs to 0 errors / 0 warnings when possible; record exact evidence or limitation.
- Do not run MT5 test suites. Product Owner runs them.
- Update `IMPLEMENTATION_REPORT.md` with each MT case, test name, assertions, compile evidence and limitations.
- Preserve all existing staged, unstaged and untracked work.
