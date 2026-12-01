# WP-06 — Grid V1 Production EA / Strategy Tester Integration

อัปเดต: 2026-11-30
สถานะ: WP-06A DONE (2026-11-30; Product Owner-reported Compile/Runtime PASS; CTO Formal Code Review APPROVED). WP-06B implementation, Product Owner-reported full Grid test PASS on final CR-06 source, and CTO Formal Code Review APPROVED (2026-12-01); CR-01..CR-06 accepted; 11 affected programs compile with 0 errors/0 warnings. WP-06B DONE within approved scope. WP-06C–E ยังไม่อนุญาต and require separate Product Owner authorization.

WP-06B documents: [IMPLEMENTATION_REPORT.md](WP-06B/IMPLEMENTATION_REPORT.md) · [CODE_REVIEW.md](WP-06B/CODE_REVIEW.md). Result: Product Owner-reported final Grid Regression PASS; CTO Formal Code Review APPROVED (2026-12-01). WP-06B complete; WP-06C requires separate Product Owner authorization.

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
- WP-06C boundary: consumes WP-06A's canonical Fixed Lot projection/API; its Reducer/Storage changes are limited to D-06-03 Initial Intent/Bootstrap. No Entry/TP/close/reset request.
- WP-06B: bounded event intake, exact persisted Order→Deal correlation, versioned/idempotent Deal Association, partial Deals for one Position Identifier, bounded History fallback. No mapping in callback, close-reason classification or multi-Identifier support.
- WP-06C: typed Initial Entry Intent, atomic Initial Bootstrap, actual fill-derived Anchor, normal Candidate→Resolver→Policy→Adapter runtime, one unresolved Request at a time.
- WP-06D: broker-side per-Position TP, protection retry/error, reason-free close/retouch behavior, safe close/reconcile/reset sequencing. CTO defaults are max 3 TP/reset-close attempts (one per serialized cycle), persisted in Lifecycle orchestration metadata; PO must accept/revise these limits before WP-06D implementation.
- WP-06E: focused integrated Strategy Tester scenarios and reproducibility package. No profitability, optimization, Demo/Live or True Restart claim.

## Current Source Findings
- Reusable components exist for Identity, Lifecycle, Runtime Orchestration, Level Engine/Coordinator, Entry Policy/Resolver/Adapter/Pipeline, Mapping Reducer/Snapshot Storage, Runtime Restoration and Open Positions Reconciliation.
- WP-06A added `Experts/TGK/TGK_GridV1.mq5` as the Production EA entry point and bootstrap/recovery shell. WP-06B CR-01..CR-06 are accepted after remediation; Product Owner reports all final Grid tests PASS; all 11 affected programs compile with 0 errors/0 warnings; CTO Formal Code Review APPROVED. See `WP-06B/CODE_REVIEW.md`.
- WP-05C consumes durable Deal Association evidence; it does not discover Entry Deals or create Deal Associations.
- Coordinator UpdatePrice selects candidate; Reconcile consumes Position/Close facts. Entry Pipeline is Candidate → Resolver/Policy/Adapter.
- Initial Anchor requires a pre-configuration Intent and a single atomic canonical Bootstrap commit.
- Existing `CTGKGridOrderExecutionAdapter` is a reset/close adapter, not a general TP manager; TP management needs a separately scoped Position modification port/manager.
- Canonical Mapping Reducer Snapshot/Journal is the trading configuration/geometry authority. The pre-WP-06A schema lacked Fixed Lot; WP-06A has now added it through the approved D-06-04 amendment in the same Reducer + Journal + Snapshot. Lifecycle persists orchestration/reset metadata only.

## Approved Product Contracts
### Inputs and boundaries
- Chart Symbol only; Inputs: Upper/Lower Bounds, Mode, Grid Step, Fixed Lot. Identity/Magic are system-managed.
- Initial Entry only when executable-side quote is inside inclusive Bounds.
- Initial Anchor = actual Deal fill (volume-weighted if partial Deals share one Position Identifier).
- Outside Bounds blocks new entries only; existing Position management continues.
- Current mapping contract: one Entry Request : one Position Identifier. Multiple identifiers or overfill => fail closed.
- No foreign/manual/other-instance adoption or modification.

### TP (D-06-01)
- TP per Position, not Basket TP.
- BUY TP = actual fill + 1 × entry-time GridStep; SELL TP = actual fill − 1 × entry-time GridStep.
- Applies to Anchor and normal Positions.
- Existing TP remains unchanged when GridStep input changes; new Positions use new Step.
- After TP, no re-entry until original Entry Level is retouched/crossed. WP-06D must prove this with reason-free Full Close state; never classify closing reason.

### Persistence / Events
- Canonical Reducer Snapshot/Journal owns trading config incl. Fixed Lot, geometry, Config Epoch, Deal Associations and Position Mappings. WP-06A owns D-06-04 Fixed Lot schema/migration; WP-06C owns D-06-03 Initial Intent/Bootstrap only.
- Lifecycle persistence owns orchestration/reset metadata; legacy duplicate fields are mirrors and mismatch fails closed.
- OnTradeTransaction only enqueues/marks dirty. Serialized processing correlates by exact DEAL_ORDER == persisted Order Ticket.
- Deal Association is durable before WP-05C consumes complete/stable Position snapshot.
- Identical duplicate Deal evidence is no-op; conflicting duplicate, incomplete evidence, multi-Identifier or overfill => Recovery Error.
- Initial Entry is a typed pre-config request; one atomic Initial Bootstrap commits config, actual Anchor, geometry, mapping and ACTIVE.

## Work Package Documents
- [WP-06A SPEC](WP-06A/SPEC.md) · [TEST_PLAN](WP-06A/TEST_PLAN.md)
- [WP-06B SPEC](WP-06B/SPEC.md) · [TEST_PLAN](WP-06B/TEST_PLAN.md) · [CTO DESIGN REVIEW](WP-06B/DESIGN_REVIEW.md) — DESIGN APPROVED (2026-11-30; D-06-07 PO-approved) · [IMPLEMENTATION REPORT](WP-06B/IMPLEMENTATION_REPORT.md) · [CODE REVIEW](WP-06B/CODE_REVIEW.md) — APPROVED (CR-01..CR-06 accepted; 2026-12-01)
- [WP-06C SPEC](WP-06C/SPEC.md) · [TEST_PLAN](WP-06C/TEST_PLAN.md)
- [WP-06D SPEC](WP-06D/SPEC.md) · [TEST_PLAN](WP-06D/TEST_PLAN.md)
- [WP-06E SPEC](WP-06E/SPEC.md) · [TEST_PLAN](WP-06E/TEST_PLAN.md)

## Separate Research / Deferred Work
- D-06-02 Minimal Strategy Tester Probe is CLOSED based on R-03. It observed one BUY request/one Deal, exact Order/Deal History correlation, Position Identifier and same-run recovery. It does not prove SELL, partial fills, true terminal restart or crash durability. [Probe report](D-06-02_PROBE/IMPLEMENTATION_REPORT.md) and [Trello #24](https://trello.com/c/7S8Pw7nE/24-d-06-02-minimal-strategy-tester-probe).
- D-06-06 True EA/Terminal Restart Recovery Proof is separate research, not a WP-06 implementation prerequisite or WP-06E acceptance claim. Genuine restart requires a new terminal process and same data folder; same-run recovery/reinitialization is not proof. [Trello #25](https://trello.com/c/2ga9zY56/25-d-06-06-true-ea-terminal-restart-recovery-proof).
- Multi-Position-per-Request architecture remains deferred until after Strategy Tester validation and before broker Demo: [Trello #16](https://trello.com/c/Q9l3YpRF/16-arch-support-multiple-positions-per-grid-level-entry-request).

## Safety / Workflow
- WP-06A is Done: Freebuff implementation, Product Owner-reported Compile/Runtime PASS (including A-27 and full no-trade Grid Regression), and CTO Formal Code Review APPROVED. WP-06B is now Done: Product Owner reports all Grid tests PASS on the final CR-06 source; CR-01..CR-06 accepted; 11 affected programs compile with 0 errors/0 warnings; CTO Formal Code Review APPROVED (2026-12-01). WP-06C–E remain unauthorized and require separate approval at each WP boundary.
- Before each implementation: fresh no-trade Grid Regression PASS + explicit Product Owner authorization + user-selected Implementer.
- Unit Tests never send Trade Requests. Strategy Tester trading scenarios require separate explicit Product Owner approval.
- No Demo/Live requests, no commit/push without explicit approval.
- User runs MetaEditor/MT5 Compile and Runtime; never claim PASS without user evidence.

## Completion Rule
WP-06E completes functional Strategy Tester readiness and hands off to a separate validation/data-collection milestone. It does not establish profitability, Demo readiness or True Terminal Restart resilience.
