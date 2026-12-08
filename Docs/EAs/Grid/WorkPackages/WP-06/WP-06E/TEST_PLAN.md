# WP-06E — Strategy Tester: BUY Entry & TP — Test Plan

สถานะ: DESIGN FINALIZED — ห้ามส่ง simulated Trade Requests จนกว่า Product Owner จะอนุมัติแยกต่างหาก

## Preconditions
- WP-06A/B/C/D complete and CTO-reviewed
- Fresh full no-trade Grid Regression PASS
- Production EA compile PASS
- Product Owner approves implementation, isolated Hedging Tester profile, exact Symbol/date/model/Inputs and simulated requests
- No real account; no Demo/Live

## Mandatory Scenarios

| ID | Scenario | Expected |
|---|---|---|
| E-01 | BUY Initial Entry while executable quote is inside Bounds | One request only; exact Order/Deal evidence correlated |
| E-02 | BUY fill and Initial Bootstrap | Actual fill becomes Anchor; Mapping/ACTIVE only after durable evidence and stable Position confirmation |
| E-03 | BUY broker-side TP | TP = actual fill + 1 × entry-time GridStep; fresh Position selection verifies actual TP |
| E-04 | Normal TP close | Closing Deal is processed as a close event, never mistaken for an Entry Deal |
| E-05 | Post-TP management cycle | No false POSITION_PROTECTION_ERROR or Deal correlation RECOVERY ERROR; no stale Position protection attempt |
| E-06 | Post-TP entry gate | Entry Gate follows the existing Level/quote rules; no duplicate request or immediate unsafe re-entry |
| E-07 | Bounds / ownership guard | Out-of-Bounds blocks new entries; only exact owned Symbol/Magic/Identifier Position may be managed |

## Known Failure Reproduction
Use the Product Owner's recorded configuration as the initial reproduction baseline:
- Symbol/timeframe: XAUUSD M5
- Date range: 2026-12-07 00:00 to 2026-12-08 00:00
- Tick model: real ticks
- Execution delay: 100 ms
- Mode: BUY
- Upper / Lower Bounds: 3830 / 3730
- GridStep: 5
- FixedLot: 0.01
- Instance: C12345; Magic: 710001 (confirm these remain valid for the isolated run; do not reuse conflicting persisted state)

Observed: entry at 3786.54; TP 3791.54; TP close at 3791.77; then POSITION_PROTECTION_ERROR and Deal correlation RECOVERY ERROR (attempts=0).

## Investigation Requirements
- Trace the closing Deal through OnTradeTransaction enqueue, correlator queue, serialized correlator worker and History Order/Deal validation.
- Prove whether closing Deals are filtered/routed separately from opening Entry Deals.
- Trace Position protection manager behavior when a mapped Position is absent from the complete/stable snapshot after TP close.
- Do not assume one suspected cause explains both reported errors; isolate each path with evidence.
- Add/adjust no-trade tests for any corrected classification or absent-Position handling before the next Tester run.
- Preserve fail-closed behavior for genuinely ambiguous Entry evidence.

## Evidence Package
- Source revision/hash and EA version
- MT5 terminal/tester build
- Account Margin Mode = Hedging and actual filling mode
- Symbol constraints, timeframe, date range, tick model, spread and execution delay
- All EA Inputs, deposit/currency/leverage/commission/swap assumptions
- Tester report, Experts log, Request/Order/Deal/Position export and relevant diagnostics
- Exact reproduction result, root cause(s), code changes, no-trade regression result, known limitations and PO acceptance

## Safety
- Every Strategy Tester run sends simulated Trade Requests and needs explicit PO approval.
- If mapping/correlation becomes ambiguous, stop the scenario and preserve evidence; do not guess or continue.
- No Demo/Live, no optimization/profitability claim, no commit/push without explicit authorization.
