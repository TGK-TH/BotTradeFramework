# FREEBUFF TASK — WP-06D Gap 3 Closure

- Date: 2026-12-06
- Repository: `/Users/tachagon/Documents/13_Trade/1_Bot/BotTradeFramework`
- Branch: `feature/grid-trading`
- Implementer: Freebuff
- Authorization: Product Owner explicitly authorized Freebuff to start Gap 3 on 2026-12-06.
- Scope: WP-06D Gap 3 only. Do not start Gap 7 or WP-06E.

## 1. Read first

Read:
1. `AGENTS.md` and applicable implementer instructions.
2. `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/MODE_RESET_CTO_ARCHITECTURE.md`
3. `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/SPEC.md`
4. `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/TEST_PLAN.md`
5. `Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/IMPLEMENTATION_REPORT.md`, especially §7.1 (Gap 3) and current source/tests.
6. This task file.

Treat the approved Architecture, SPEC and TEST_PLAN as authoritative. If the required integration behavior is unclear or conflicts with them, stop and report the precise question. Do not invent or change product behavior.

## 2. Gap 3a — requirement-to-test traceability

Create/update a compact traceability table for the Gap 3-related MR/MT/D requirements:
- Requirement/test ID and short intent.
- Exact test file and test case/function proving it.
- Test level: unit/fake-port, integrated production-component test, or EA-level gate test.
- Evidence status: existing, added in this task, or not covered.
- Any limitation that prevents the test from proving the full requirement.

Do not claim coverage based only on a similarly named test. Verify the actual assertion and production components exercised. Explicitly identify what remains untested.

## 3. Gap 3b — integrated Position Mapping / Reset Orchestrator / TP Manager test

Add the smallest meaningful no-trade integration test that exercises the real production components together:
- Mode Reset Orchestrator.
- Position Mapping / canonical reducer and its durable close-event path.
- TP Manager / shared orchestration metadata.
- Fresh complete/stable Position snapshot and reconciliation path, as applicable to the scenario.

Use fake Broker/Trade/Storage/Snapshot ports only at external boundaries. Do not replace the production Orchestrator, Mapping reducer, or TP Manager with test doubles. Do not merely test isolated helpers and call it integrated coverage.

At minimum, cover these scenarios (combine cases where sensible):
1. Start a pending Mode Reset with multiple owned mapped Positions and at least one foreign Position; only this instance's owned Positions may be selected for close.
2. A close request result alone must not remove Mapping; a fresh complete/stable snapshot plus the approved WP-05C reconciliation/close-event path must establish Full Close.
3. Partial close must retain Mapping and ACTIVE state; Full Close must remove Mapping exactly once (idempotent duplicate evidence).
4. Retry limit is 3 attempts per Position Identifier including the first, max 1 attempt per Identifier per serialized cycle; retry state survives restore/restart.
5. A restored unresolved close reservation must not send a duplicate close request.
6. Non-retryable failure or exhausted retries enters RESET_CLOSE_ERROR, preserves pending reset and mappings, and does not commit new configuration.
7. TP Manager and Reset Orchestrator share the same metadata owner; Reset-owned Position Identifiers are not concurrently TP-modified/closed by TP Manager in the same serialized cycle.
8. Once every owned Position is proven flat and reconciliation is complete, the Mode Reset commits exactly once; foreign Position remains untouched.

Also include failure cases for incomplete/unstable snapshot and persistence failure wherever the existing interfaces make those cases testable. If an item cannot be tested at this integration level, explain why and point to the lower-level evidence without overstating coverage.

## 4. Safety and implementation limits

- No Unit/Integration Test may send a real Trade Request. All trade/broker behavior must use fakes.
- Do not alter the approved retry, reset, TP, Mapping, Mirror, or runtime-gate policies.
- Do not modify production code unless the integrated test exposes a concrete defect. If it does, stop and report the exact defect and proposed minimal fix before changing production behavior.
- Do not expand scope to Gap 7, WP-06E, Demo/Live trading, or unrelated cleanup.
- Preserve all staged, unstaged and untracked user changes. Inspect status/diffs first.
- Do not reset, clean, stash, stage, unstage, commit or push.
- Keep edits limited to WP-06D Gap 3 evidence/tests and directly necessary supporting files.
- Compile affected programs with the repo's prescribed environment. Report exact commands and results.
- Do not claim MT5 tests passed unless actually run. Product Owner will run the MT5 test files.

## 5. Acceptance criteria

Gap 3 can be proposed for closure only when:
1. The traceability table in §2 accurately maps each requirement to the exact assertion and test level.
2. The integrated test in §3 exercises the real production components listed above together.
3. Every required scenario is covered, or explicitly marked uncovered with a justified limitation and CTO decision requested.
4. New and affected programs compile with 0 errors and 0 warnings.
5. Existing relevant no-trade regression tests are not broken; list the exact suites compiled/run and their results.
6. No approved product behavior or unrelated files were changed.
7. Implementation report identifies all changed files, test cases, exact compile evidence, remaining limitations, and confirms no commit/push.

Do not mark WP-06D Done. Return the work for CTO review and Product Owner MT5 verification.
