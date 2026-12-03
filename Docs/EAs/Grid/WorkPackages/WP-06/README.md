# WP-06 — Grid V1 Production EA / Strategy Tester Integration

อัปเดต: 2026-12-03
สถานะ: WP-06A DONE (2026-11-30; Product Owner-reported Compile/Runtime PASS; CTO Formal Code Review APPROVED). WP-06B DONE (2026-12-01; Product Owner-reported full Grid test PASS; CTO Formal Code Review APPROVED). WP-06C Design/Planning completed; D-06-08, D-06-09 and D-06-10 approved. WP-06C.1 Initial Entry & Atomic Bootstrap DONE (2026-12-02; Product Owner-reported post-remediation full no-trade Grid Regression PASS; 28 affected programs compile 0 errors/0 warnings; CTO Formal Code Review APPROVED). WP-06C.2 Normal Entry Runtime & Position Mapping DONE (2026-12-03; Product Owner-reported affected Grid tests and full no-trade Regression PASS; CTO Formal Code Review APPROVED). WP-06D implementation authorized by Product Owner on 2026-12-03 after reported fresh no-trade Grid Regression PASS; await selection of Implementer (Codex, Freebuff, Claude Code, Antigravity). WP-06E requires separate Product Owner authorization.

WP-06B documents: [IMPLEMENTATION_REPORT.md](WP-06B/IMPLEMENTATION_REPORT.md) · [CODE_REVIEW.md](WP-06B/CODE_REVIEW.md). Result: Product Owner-reported final Grid Regression PASS; CTO Formal Code Review APPROVED (2026-12-01). WP-06B complete. WP-06C.1 documents: [SPEC.md](WP-06C/WP-06C.1/SPEC.md) · [TEST_PLAN.md](WP-06C/WP-06C.1/TEST_PLAN.md) · [IMPLEMENTATION_REPORT.md](WP-06C/WP-06C.1/IMPLEMENTATION_REPORT.md) · [CODE_REVIEW.md](WP-06C/WP-06C.1/CODE_REVIEW.md). Result: Product Owner-reported post-remediation full no-trade Grid Regression PASS; 28 affected programs compile 0 errors/0 warnings; CTO Formal Code Review APPROVED (2026-12-02). WP-06C.1 complete. WP-06C.2 documents: [SPEC](WP-06C/WP-06C.2/SPEC.md) · [TEST_PLAN](WP-06C/WP-06C.2/TEST_PLAN.md) · [IMPLEMENTATION_REPORT](WP-06C/WP-06C.2/IMPLEMENTATION_REPORT.md) · [CODE_REVIEW](WP-06C/WP-06C.2/CODE_REVIEW.md). Result: Product Owner-reported affected tests PASS; CTO Formal Code Review APPROVED (2026-12-03). WP-06C.2 complete. See [C.2 SPEC](WP-06C/WP-06C.2/SPEC.md), [TEST_PLAN](WP-06C/WP-06C.2/TEST_PLAN.md) and [CTO DESIGN REVIEW](WP-06C/WP-06C.2/DESIGN_REVIEW.md).

## เป้าหมาย
เชื่อม Grid components ที่ผ่าน Unit/Component Tests ให้เป็น Production Grid V1 EA และพิสูจน์ functional lifecycle ใน MT5 Strategy Tester ภายใต้ Hedging configuration ที่ระบุชัดเจน

## Dependency / Implementation Order
1. WP-06A — Production EA Bootstrap & Recovery Gate
2. WP-06B — Trade Event Intake & Entry Deal Correlation
3. WP-06C — Initial Anchor & Grid Entry Runtime
4. WP-06D — Position Management, TP & Configuration Reset
5. WP-06E — Strategy Tester End-to-End Readiness

Design/Planning ทำคู่ขนานได้ แต่ Implementation, User Verification และ CTO Review ทำทีละ WP ตามลำดับ dependency เท่านั้น

## Work Package Boundaries
- WP-06A: Production EA shell, canonical-first recovery, D-06-04 Fixed Lot schema amendment/migration in the existing Reducer + Journal + Snapshot, Lifecycle mirror validation, stable Position reconciliation and gate release.
- WP-06C boundary: consumes WP-06A's D-06-04 validation/canonical Fixed Lot APIs; persists a complete immutable request-time configuration snapshot in typed Initial Intent (including Fixed Lot) and promotes it to canonical state only through atomic D-06-03 Bootstrap. Its Reducer/Storage changes are limited to D-06-03 Initial Intent/Bootstrap; no reimplementation of legacy Fixed Lot migration and no TP/close/reset request.
- WP-06B: bounded event intake, exact persisted Order→Deal correlation, versioned/idempotent Deal Association, partial Deals for one Position Identifier, bounded History fallback. No mapping in callback, close-reason classification or multi-Identifier support.
- WP-06C: typed Initial Entry Intent, atomic Initial Bootstrap, actual fill-derived Anchor, normal Candidate→Resolver→Policy→Adapter runtime, one unresolved Request at a time.
- WP-06D: broker-side per-Position TP, protection retry/error, reason-free close/retouch behavior, safe close/reconcile/reset sequencing. CTO defaults are max 3 TP/reset-close attempts (one per serialized cycle), persisted in Lifecycle orchestration metadata; PO must accept/revise these limits before WP-06D implementation.
- WP-06E: focused integrated Strategy Tester scenarios and reproducibility package. No profitability, optimization, Demo/Live or True Restart claim.

## Current Source Findings
- Reusable components exist for Identity, Lifecycle, Runtime Orchestration, Level Engine/Coordinator, Entry Policy/Resolver/Adapter/Pipeline, Mapping Reducer/Snapshot Storage, Runtime Restoration and Open Positions Reconciliation.
- WP-06A added `Experts/TGK/TGK_GridV1.mq5` as the Production EA entry point and bootstrap/recovery shell. WP-06B CR-01..CR-06 are accepted after remediation; Product Owner reports all final Grid tests PASS; all 11 affected programs compile with 0 errors/0 warnings; CTO Formal Code Review APPROVED. See `WP-06B/CODE_REVIEW.md`.
- WP-05C consumes durable Deal Association evidence; it does not discover Entry Deals or create Deal Associations.
- WP-05C Stable Snapshot currently records Identifier/Ticket/Symbol/Magic/Volume but not POSITION_PRICE_OPEN; WP-06C must extend the stable scan pair. WP-05C reconciliation validates unresolved Deal-linked Positions but does not create Position Mapping; WP-06C must call the existing Reducer ApplyPositionMapping path after evidence validation.
- Production EA OnTradeTransaction remains enqueue-only; OnTimer runs WP-06B worker and OnTick currently has no candidate evaluation. WP-06C must add a shared serialized runtime cycle and Config Epoch 0 pre-configuration recovery branch.
- Coordinator UpdatePrice selects candidate; Reconcile consumes Position/Close facts. Entry Pipeline is Candidate → Resolver/Policy/Adapter.
- Initial Anchor requires a pre-configuration Intent that durably captures immutable request-time Symbol/Instance/Magic/Mode/Bounds/Step/Fixed Lot; a filled request bootstraps only from that captured configuration. Durable no-fill discards the attempt snapshot so a later retry captures then-current Inputs. Bootstrap is a single atomic canonical commit. Stable Position snapshot must include POSITION_PRICE_OPEN in the same stability window.
- Existing `CTGKGridOrderExecutionAdapter` is a reset/close adapter, not a general TP manager; TP management needs a separately scoped Position modification port/manager.
- Canonical Mapping Reducer Snapshot/Journal is the trading configuration/geometry authority. The pre-WP-06A schema lacked Fixed Lot; WP-06A has now added it through the approved D-06-04 amendment in the same Reducer + Journal + Snapshot. Lifecycle persists orchestration/reset metadata only.

## Approved Product Contracts
### Inputs and boundaries
- Chart Symbol only; Inputs: Upper/Lower Bounds, Mode, Grid Step, Fixed Lot. Identity/Magic are system-managed.
- Initial Entry only when executable-side quote is inside inclusive Bounds.
- Initial Anchor = actual Deal fill (volume-weighted if partial Deals share one Position Identifier).
- Outside Bounds blocks new entries only; existing Position management continues.
- Current mapping contract: one Entry Request : one Position Identifier. Multiple identifiers or overfill => fail closed.
- No foreign/other-instance/manual-unowned Position adoption or modification. D-06-10 requires a future Manual Mapping recovery seam for a system-owned Position that Automatic Mapping cannot resolve; the UI is deferred and must use the same ownership/evidence validation and canonical durable Mapping path.

### TP (D-06-01)
- TP per Position, not Basket TP.
- BUY TP = actual fill + 1 × entry-time GridStep; SELL TP = actual fill − 1 × entry-time GridStep.
- Applies to Anchor and normal Positions.
- Existing TP remains unchanged when GridStep input changes; new Positions use new Step.
- After TP, no re-entry until original Entry Level is retouched/crossed. WP-06D must prove this with reason-free Full Close state; never classify closing reason.

### Persistence / Events
- Canonical Reducer Snapshot/Journal owns trading config incl. Fixed Lot, geometry, Config Epoch, Deal Associations and Position Mappings. WP-06A owns D-06-04 Fixed Lot schema/migration; WP-06C persists the validated request-time Fixed Lot only as part of the pre-config Initial Intent, then promotes it through the atomic D-06-03 Bootstrap; WP-06C must not reimplement legacy migration.
- Lifecycle persistence owns orchestration/reset metadata; legacy duplicate fields are mirrors and mismatch fails closed.
- OnTradeTransaction only enqueues/marks dirty. Serialized processing correlates by exact DEAL_ORDER == persisted Order Ticket.
- Deal Association is durable before WP-05C consumes complete/stable Position snapshot.
- Identical duplicate Deal evidence is no-op; conflicting duplicate, incomplete evidence, multi-Identifier or overfill => Recovery Error.
- Initial Entry is a typed pre-config request; one atomic Initial Bootstrap commits config, actual Anchor, geometry, mapping and ACTIVE.

## Work Package Documents
- [WP-06A SPEC](WP-06A/SPEC.md) · [TEST_PLAN](WP-06A/TEST_PLAN.md)
- [WP-06B SPEC](WP-06B/SPEC.md) · [TEST_PLAN](WP-06B/TEST_PLAN.md) · [CTO DESIGN REVIEW](WP-06B/DESIGN_REVIEW.md) — DESIGN APPROVED (2026-11-30; D-06-07 PO-approved) · [IMPLEMENTATION REPORT](WP-06B/IMPLEMENTATION_REPORT.md) · [CODE REVIEW](WP-06B/CODE_REVIEW.md) — APPROVED (CR-01..CR-06 accepted; 2026-12-01)
- [WP-06C SPEC](WP-06C/SPEC.md) · [TEST_PLAN](WP-06C/TEST_PLAN.md) · [CTO DESIGN REVIEW](WP-06C/DESIGN_REVIEW.md) — Design/Planning complete; D-06-08..D-06-10 PO-approved. [WP-06C.1 SPEC](WP-06C/WP-06C.1/SPEC.md) · [TEST_PLAN](WP-06C/WP-06C.1/TEST_PLAN.md) · [IMPLEMENTATION_REPORT](WP-06C/WP-06C.1/IMPLEMENTATION_REPORT.md) — implementation authorized 2026-12-01; WP-06C.2 not yet authorized. Trello: [#21 parent](https://trello.com/c/MmnD8CYg/21-wp-06c-initial-anchor-grid-entry-runtime) · [#26 C.1](https://trello.com/c/ecgeyTJ3/26-wp-06c1-initial-entry-atomic-bootstrap) · [#27 C.2](https://trello.com/c/P71HAXeY/27-wp-06c2-normal-entry-runtime-position-mapping).
- [WP-06D SPEC](WP-06D/SPEC.md) · [TEST_PLAN](WP-06D/TEST_PLAN.md)
- [WP-06E SPEC](WP-06E/SPEC.md) · [TEST_PLAN](WP-06E/TEST_PLAN.md)

## Separate Research / Deferred Work
- D-06-02 Minimal Strategy Tester Probe is CLOSED based on R-03. It observed one BUY request/one Deal, exact Order/Deal History correlation, Position Identifier and same-run recovery. It does not prove SELL, partial fills, true terminal restart or crash durability. [Probe report](D-06-02_PROBE/IMPLEMENTATION_REPORT.md) and [Trello #24](https://trello.com/c/7S8Pw7nE/24-d-06-02-minimal-strategy-tester-probe).
- D-06-06 True EA/Terminal Restart Recovery Proof is separate research, not a WP-06 implementation prerequisite or WP-06E acceptance claim. Genuine restart requires a new terminal process and same data folder; same-run recovery/reinitialization is not proof. [Trello #25](https://trello.com/c/2ga9zY56/25-d-06-06-true-ea-terminal-restart-recovery-proof).
- Multi-Position-per-Request architecture remains deferred until after Strategy Tester validation and before broker Demo: [Trello #16](https://trello.com/c/Q9l3YpRF/16-arch-support-multiple-positions-per-grid-level-entry-request).

## Safety / Workflow
- WP-06A is Done: Freebuff implementation, Product Owner-reported Compile/Runtime PASS (including A-27 and full no-trade Grid Regression), and CTO Formal Code Review APPROVED. WP-06B is now Done: Product Owner reports all Grid tests PASS on the final CR-06 source; CR-01..CR-06 accepted; 11 affected programs compile with 0 errors/0 warnings; CTO Formal Code Review APPROVED (2026-12-01). WP-06C.1 is DONE. WP-06C.2 is the active Design/Planning review card only; its implementation and WP-06D/E remain unauthorized and require separate approval at each WP boundary.
- Before each implementation: fresh no-trade Grid Regression PASS + explicit Product Owner authorization + user-selected Implementer.
- Unit Tests never send Trade Requests. Strategy Tester trading scenarios require separate explicit Product Owner approval.
- No Demo/Live requests, no commit/push without explicit approval.
- User runs MetaEditor/MT5 Compile and Runtime; never claim PASS without user evidence.

## Completion Rule
WP-06E completes functional Strategy Tester readiness and hands off to a separate validation/data-collection milestone. It does not establish profitability, Demo readiness or True Terminal Restart resilience.
