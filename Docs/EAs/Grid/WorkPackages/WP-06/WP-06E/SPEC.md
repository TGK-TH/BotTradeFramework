# WP-06E — Strategy Tester End-to-End Readiness

สถานะ: CTO Design — finalized acceptance boundary; implementation NOT authorized

## Objective
Prove the integrated Production Grid V1 EA runs the agreed functional Grid V1 lifecycle in MT5 Strategy Tester under a documented Hedging configuration and emits reproducible trade-level evidence. This is functional readiness, not profitability or Demo readiness.

## Scope
- Compile and run the Production Grid V1 EA in Strategy Tester.
- Fix and record supported account mode, Symbol contract, timeframe, date range, tick model, execution/filling mode, spread/commission/swap/deposit/leverage and all Inputs.
- Capture Request/Order/Deal/Position/Level lifecycle telemetry and compare it with durable Reducer/Coordinator state.
- Verify BUY and SELL initial entry, actual Anchor, one normal Grid entry, Bounds behavior, TP/close/re-entry, Mode/Step reset, foreign-position isolation and fail-closed behavior.
- Verify one Entry Request : one Position Identifier for the exact selected Tester configuration. Multiple Identifiers => stop scenario, preserve evidence, Recovery Error; do not continue or auto-adopt.
- Produce a reproducibility package and explicit limitations versus broker Demo.

## Explicit Test Boundary
- WP-06E verifies integrated happy paths and critical safety boundaries, not every unit-level permutation already covered by WP-06A/B/C/D.
- Partial Deal aggregation, duplicate/conflicting events, queue overflow, corrupt persistence and retry edge cases are primarily fake-port/no-trade tests in child WPs. Only run a Tester scenario for them when naturally reproducible and separately authorized.
- D-06-02 R-03 proves one observed BUY/single-Deal path and same-run recovery only. It does not prove SELL, partial fills, true restart or crash durability.
- True EA/Terminal process restart is not a WP-06E claim. D-06-06 is a separate optional research/validation card; Strategy Tester same-run recovery or EA reinitialization must never be labelled True Restart.
- No parameter optimization or profitability claim.

## Out of Scope
- Multi-Position Architecture implementation
- Broker Demo/Live testing
- True Terminal Restart/power-loss proof
- Unapproved trade scenarios

## Dependencies
- WP-06A/B/C/D implementation, user verification and CTO review accepted
- Fresh full no-trade Grid Regression PASS
- Production EA compile PASS
- Product Owner separately approves exact Tester profile, account mode, Symbol, dates, model, Inputs and simulated trade scenarios
- Dedicated isolated Tester profile; no real account

## Acceptance Criteria
- Production EA compiles with 0 errors / 0 warnings.
- All mandatory scenarios in TEST_PLAN pass, or an explicitly accepted limitation is recorded with evidence.
- Actual Request/Order/Deal/Position/Level records agree with durable Reducer/Coordinator state.
- No duplicate request, premature ACTIVE, foreign-position mutation, silent orphan adoption or unsafe continuation after conflicting evidence.
- One Request : one Position Identifier is observed for the declared supported configuration; otherwise current contract is not accepted and architecture review is required.
- Reproducibility package contains source revision, MT5 build, Tester configuration, Inputs, reports, logs and evidence exports.
- Product Owner accepts functional readiness; CTO formal review APPROVED.

## Completion Meaning
WP-06E completion authorizes handoff to the separate Strategy Tester Validation/data-collection milestone only. It does not authorize Demo/Live trading, claim profitability, or close D-06-06.
