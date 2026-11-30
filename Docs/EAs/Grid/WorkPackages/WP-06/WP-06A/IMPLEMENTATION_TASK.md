# WP-06A Implementation Handoff — Freebuff

สถานะ: **PO AUTHORIZED — IMPLEMENTATION IN PROGRESS**
วันที่อนุมัติ: 2026-11-30
Implementer: **Freebuff** (selected explicitly by Product Owner)

## Required reading
1. Repository root `AGENTS.md`.
2. `Docs/EAs/Grid/WorkPackages/WP-06/WP-06A/SPEC.md`.
3. `Docs/EAs/Grid/WorkPackages/WP-06/WP-06A/TEST_PLAN.md`.
4. Only source/test files directly needed by those contracts.

Do not depend on chat history or Serena memories. Freebuff must not use Serena MCP.

## Authorization and scope
Product Owner explicitly authorized implementation of **WP-06A only** on 2026-11-30 and selected Freebuff.

Implement exactly the approved SPEC and TEST_PLAN. WP-06A creates the Production EA bootstrap/recovery shell and no-trade tests. Do not implement WP-06B deal correlation, WP-06C initial/normal entry execution, WP-06D TP/close/reset execution, WP-06E Tester E2E, or Multi-Position architecture. Where a later WP interface is required, use only the agreed seam/contract and fail closed for unresolved evidence; do not implement the later WP.

## Preconditions
- Product Owner reports fresh no-trade Grid Regression baseline PASS on 2026-11-30 (all current tests).
- Before editing, run `git status --short --untracked-files=all` and preserve every existing staged, unstaged and untracked change.
- Inspect actual source/test inventory and relevant consumers before editing. Do not assume the docs perfectly reflect source.
- Existing core components are read-only unless a concrete defect is separately raised and approved.

## Key safety constraints
- OnInit/bootstrap/OnDeinit and all WP-06A tests must send **no Trade Requests**.
- Never close, adopt, modify or delete foreign/manual/other-instance positions.
- Ownership requires exact Symbol + Magic after a complete/stable full-account snapshot.
- Canonical Mapping Reducer Snapshot + Journal is the sole authority for trading configuration/geometry, including Fixed Lot. Lifecycle persistence owns orchestration/reset metadata; overlapping legacy fields are mirrors and any mismatch fails closed.
- Fixed Lot migration: adopt validated current Input only when there are no owned live Positions and no unresolved Request; persist/flush idempotently before gate release. Otherwise fail closed. Never infer historical Fixed Lot.
- Missing/corrupt state with owned positions, identity/config mismatch, orphan position, incomplete/unstable snapshot, unresolved/conflicting deal evidence, storage/replay/migration failure or WP-05C failure must keep the entry/recovery gate closed.
- A fresh empty instance may reach WAIT_INITIAL_ENTRY. A restored instance may release its gate only after durable recovery and successful WP-05C reconciliation.
- OnDeinit must not close positions or erase durable state.
- Do not claim WP-06B recovery works until that WP is implemented; unresolved accepted requests remain gated.

## Implementation deliverables
- Production EA entry point under `Experts/TGK/` (choose and document a stable filename).
- Minimal bootstrap adapter under `Include/BotTrade/Grid/` only if necessary.
- Dedicated no-trade tests under `Experts/TGK/Tests/Grids/` covering A-01..A-22.
- `Docs/EAs/Grid/WorkPackages/WP-06/WP-06A/IMPLEMENTATION_REPORT.md` with changed files, design-to-code mapping, tests added/run, exact compile evidence, tests not run, limitations and unresolved issues.
- Do not create or modify a CODE_REVIEW.md; CTO writes it after user verification PASS.

## Test and compile gates
- Implement the 22 cases A-01..A-22 from TEST_PLAN.md, including legacy Fixed Lot migration, mirror mismatch, append/flush failure, idempotency and uncommitted Config Epoch.
- Unit tests must not send Trade Requests.
- Compile every changed MQL5 program and every program including changed .mqh files using the verified MetaEditor environment. Resolve all errors and warnings until each affected program reports **0 errors, 0 warnings**. If compile environment is unavailable, report exact limitation/log; do not claim compile PASS.
- Freebuff must not run MT5 test suites. Product Owner runs MetaEditor/MT5 tests and reports results.
- Do not start WP-06B or any other WP after completion; stop for Product Owner verification, then CTO review.

## Git / scope discipline
- No commit or push.
- No destructive Git commands (reset/checkout/clean/stash/restore).
- Do not overwrite or revert unrelated user work.
- If the approved contract cannot be implemented safely without changing scope or a material design decision is needed, stop and report the precise issue instead of making assumptions.

## Completion report
Report exact changed files, behavior implemented, A-01..A-22 coverage, compile commands/log Result lines, any tests not run, remaining issues, and final `git status --short --untracked-files=all`.