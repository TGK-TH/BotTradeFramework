# WP-06 — Design Decisions / Open Questions

Updated: 2026-11-27 — D-06-03 and D-06-04 approved by Product Owner

## Confirmed Constraints
- Immediate objective is operational Grid V1 in MT5 Strategy Tester, not Demo readiness.
- MT5 Hedging is the intended Grid V1 account model.
- Chart Symbol only; system-managed Instance ID/Magic.
- User Inputs: Upper Bound, Lower Bound, Grid Mode BUY/SELL, Grid Step, Fixed Lot.
- Initial Entry only within Bounds; actual first fill establishes Anchor.
- Bounds outside market block new entries only; existing Position management continues.
- One Entry Request per Instance at a time; accepted result is not Fill confirmation.
- Current supported mapping contract is one Entry Request to one Position Identifier. Any conflicting evidence fails closed.
- Multi-Position Architecture follows Strategy Tester validation and precedes Demo.
- No Unit Test may send Trade Requests; no Demo/Live trade is authorized in WP-06.

## Resolved Decision D-06-01 — TP Contract (existing Product Owner decision)
The user's previously approved Grid V1 TP contract is:
- TP is per Position, not Basket TP.
- BUY Position TP = that Position's actual Entry Fill Price + 1 × GridStep.
- SELL Position TP = that Position's actual Entry Fill Price − 1 × GridStep.
- TP is broker-side / Position-level; the EA must not replace this with an EA-managed Basket TP.
- The same per-Position rule applies to Anchor and normal Grid Positions.
- After TP closes a Position, the level is eligible for re-entry only when price retouches/crosses the original Entry Level; it must not reopen immediately just because TP closed.
- An already-open Position retains its original broker-side TP if the GridStep input changes; new Positions use the new GridStep. The approved GridStep reset lifecycle still closes old Grid Positions before rebuilding with the new Step.

The canonical WP-05A.2 Full Close transition remains reason-free. TP-specific recycle behavior must be achieved through the existing Level/quote state contract, not by reintroducing Closing Deal History, TP/NON-TP classification, or close-reason persistence. CTO must verify this equivalence in WP-06D tests.

## D-06-02 — Deal Evidence Intake (CTO design selected; Tester probe closed)

Design contract selected for WP-06B:
1. OnTradeTransaction is a short notification path: enqueue the 64-bit Deal Ticket only; no Reducer mutation, Journal write, Mapping or History scan inside callback.
2. Serialized processing correlates History Deals only when exact DEAL_ORDER equals the persisted Order Ticket of the single accepted unresolved Request. CTrade.ResultDeal is a hint, not the complete Deal set.
3. Validate Deal Entry/direction, Symbol, Magic, Order/Deal Ticket, Position Identifier, Volume and actual Deal Price.
4. Support multiple partial Deals only when they share one Position Identifier and aggregate volume does not exceed Requested Volume. Anchor fill price is volume-weighted from actual Deal prices.
5. Persist a versioned Deal Association before WP-05C reconciliation. Identical duplicate evidence is a no-op; conflicting evidence for the same Deal Ticket is Recovery Error. Preserve 64-bit identifiers exactly.
6. Use bounded exact-order History recovery for missed callbacks, queue overflow and unresolved persisted Orders on startup/reinitialization. Incomplete History/property reads are not proof of no fill; keep the gate closed and enter Recovery Error after bounded retries.
7. No comment, approximate price, time-proximity or Magic-only correlation. Multiple Position Identifiers per Request remain unsupported and fail closed.
8. WP-06B accepts the typed INITIAL_ENTRY Request without a normal Config Epoch, but only through that explicit request type; WP-06C performs the atomic bootstrap after Deal evidence is durable.

The scope is intentionally reduced to the minimum required Grid V1 correctness paths. Focused tests cover exact correlation, partial Deals, duplicate/conflicting evidence, missed callback/queue overflow fallback, incomplete History, invalid evidence, unsupported multiple Position IDs, persistence replay and the Deal Association → stable Position Snapshot → WP-05C ordering.

D-06-02 Minimal Strategy Tester Probe is CLOSED based on R-03. It proved one observed BUY request/deal path, callback capture, exact History lookup, Position Identifier correlation and same-run recovery. It did NOT prove SELL symmetry, partial-fill behavior, True Terminal Restart or power-loss durability. True restart remains separately tracked by D-06-06.

Status: design direction selected for WP-06B planning; this is not implementation authorization. WP-06B still requires final SPEC/TEST_PLAN approval and explicit Product Owner implementation authorization.

## D-06-03 — Initial Anchor Durable Bootstrap (Product Owner approved)

A fresh Grid needs a distinct pre-configuration initial-entry lifecycle:
1. Persist a distinguishable Initial Entry Intent before sending the first market request; it must not require a fabricated Anchor or pre-existing Grid geometry.
2. Persist execution outcome and exact Order Ticket.
3. Correlate and persist all Entry Deals through D-06-02, including actual Deal prices. Confirm one supported Position Identifier and consistent aggregate volume.
4. Acquire a complete/stable Open Positions snapshot matching exact Symbol/Magic/Identifier.
5. Append one atomic canonical Initial Bootstrap journal record. It establishes Mode, Bounds, Grid Step, Fixed Lot, volume-weighted actual Anchor fill price, Config Epoch, level geometry, Anchor Position Mapping and Anchor ACTIVE together.
6. Reducer validates and applies the compound transition transactionally. Append/flush one journal record before in-memory commit. Any failure keeps the gate closed; no independent Lifecycle save and Reducer save may simulate atomicity.
7. Normal candidate processing starts only after the atomic commit and projection validation.

This requires a narrowly scoped Reducer/Journal schema amendment. Do not emulate it with RESET_COMMITTED or a normal Entry Intent that assumes Config Epoch already exists. If multiple Deals contribute to one Position Identifier, proposed Anchor is the volume-weighted average of actual DEAL_PRICE values, normalized to Symbol tick precision and checked against the Position average open price. Any mismatch fails closed.

Status: APPROVED by Product Owner on 2026-11-27. Implement only through the scoped, versioned Reducer/Journal amendment specified in WP-06C. This approval is design approval, not implementation authorization.

## D-06-04 — Configuration Authority (Product Owner approved)

- Canonical Mapping Reducer Snapshot + Journal owns trading configuration and geometry: Instance/Symbol/Magic, Mode, Bounds, Grid Step, Anchor, level geometry/count, Config Epoch, Level state, Deal Associations and Position Mappings.
- Extend canonical persisted configuration to include Fixed Lot. It affects future order sizing and must not remain an independently mutable Lifecycle-only value.
- Lifecycle Persistence owns orchestration metadata only: lifecycle state, reset reason, pending requested Mode/Step/Magic and transition bookkeeping.
- Legacy duplicated Lifecycle Mode/Step/Anchor/Level Count are mirrors/checksums, not a second source of truth. Restore compares them with canonical projection; any disagreement is Recovery Error.
- Config Epoch advances only through a committed canonical configuration transition. Runtime/Coordinator hydrate from that projection.
- Changed Inputs request Lifecycle/reset orchestration; they do not mutate canonical configuration until old positions are closed and canonical reset commit succeeds.
- Define explicit schema migration. Missing canonical Fixed Lot must not be silently defaulted when owned positions exist.

Status: APPROVED by Product Owner on 2026-11-27. Implement the authority split and migration policy specified in WP-06A. This approval is design approval, not implementation authorization.

## D-06-05 — Strategy Tester execution contract
Verify supported Tester account mode, execution mode, symbol volume constraints, tick model, partial fill behavior and exact Order/Deal/Position evidence. If one Entry Request can produce multiple Position Identifiers under the supported Tester setup, stop and request architecture revision before continuing.

## Open Decision D-06-06 — Restart Coverage
Define realistic Tester restart/recovery coverage separately from normal single-pass backtest. Do not claim restart resilience from a test that only reinitializes in-memory objects.

## D-06-02 Probe Authorization / Closure (2026-11-28)
Product Owner authorized the diagnostic Probe preparation and separately approved its Strategy Tester execution. The Probe was implemented, compiled, run and reviewed; Trello card #24 is CLOSED.

Evidence and report:
- [Probe SPEC](D-06-02_PROBE/SPEC.md)
- [Probe TEST_PLAN](D-06-02_PROBE/TEST_PLAN.md)
- [IMPLEMENTATION_REPORT](D-06-02_PROBE/IMPLEMENTATION_REPORT.md)
- [Trello card #24](https://trello.com/c/7S8Pw7nE/24-d-06-02-minimal-strategy-tester-probe)

R-03 proved one observed BUY request/deal path, callback capture, exact Order/Deal History lookup, Position Identifier correlation and same-run recovery. It did not prove SELL symmetry, partial-fill behavior, True EA/Terminal Restart or power-loss durability. Same-run cold-state recovery is not a genuine terminal restart. D-06-06 remains separate and is not a WP-06B implementation prerequisite unless its scope is explicitly revised.

