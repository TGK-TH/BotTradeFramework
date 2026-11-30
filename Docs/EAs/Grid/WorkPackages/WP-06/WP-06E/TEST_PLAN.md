# WP-06E — Focused Strategy Tester Test Plan

สถานะ: CTO Design — finalized; simulated Trade Requests require separate Product Owner approval

## Preconditions
- WP-06A/B/C/D formally complete and CTO-reviewed.
- Fresh full no-trade Grid Regression PASS.
- Production EA compile PASS.
- Dedicated isolated Strategy Tester profile; no real account and no other EA.
- Product Owner approves exact Hedging mode, Symbol, date range, tick model, execution/filling mode, deposit/leverage and Inputs before each test batch.

## Mandatory Tester Scenarios
| ID | Scenario | Expected |
|---|---|---|
| E-01 | Fresh BUY initial entry inside Bounds | One request; exact Deal/Position correlation; actual fill becomes Anchor |
| E-02 | Fresh SELL initial entry inside Bounds | Same contract for SELL; no direction asymmetry |
| E-03 | One normal Grid candidate per direction | Correct BUY-lowest / SELL-highest candidate; no duplicate request; mapping only after durable Deal + stable Position evidence |
| E-04 | Bounds and existing Position management | Outside Bounds blocks new entries only; existing TP/management remains active |
| E-05 | Per-Position TP and retouch re-entry | BUY/SELL Anchor and normal Position TP uses actual fill ± one Step; no re-entry before original Entry Level retouch/cross |
| E-06 | Mode and GridStep reset | Mode: close → stable flat proof → new Mode → wait new Anchor. Step: close → flat proof → new Step geometry with same Anchor |
| E-07 | Foreign Position isolation | Foreign Symbol/Magic Position remains untouched |
| E-08 | Unsupported/missing/conflicting evidence | Gate remains closed; no guessed mapping or additional request; preserve logs/evidence |

## Test Execution Notes
- Run scenarios in a fresh isolated Tester run where state independence is required. Record each run's inputs and report.
- For E-08 use a deterministic fake-port test if Tester cannot safely inject the condition; do not corrupt real account/tester state to manufacture failure.
- Confirm the selected Tester run's Account Margin Mode and actual Order Filling Type in logs/evidence.
- Observe Request → Order → all exact-order Deals → Position Identifier → durable Association → stable Snapshot → Mapping/ACTIVE.
- If multiple Position Identifiers arise from one Request, stop that scenario immediately and record the run as contract failure; do not continue the Grid.

## Reproducibility Package
- Source revision/hash and EA build/version
- MT5 terminal/tester build
- Hedging account mode and actual order filling type
- Symbol contract: digits, tick size, volume min/max/step
- Timeframe, date range, tick model, spread
- Inputs: Bounds, Mode, GridStep, FixedLot
- Initial deposit/currency/leverage, commission and swap assumptions
- Tester report, Experts log, deal/order/position exports and EA diagnostics
- Deviations, failures, known limitations and Product Owner acceptance

## Safety
- Strategy Tester runs send simulated trade requests; they are not Unit Tests.
- No Demo/Live account, no real broker requests, no unapproved test.
- No optimization or profitability claims in WP-06E.
