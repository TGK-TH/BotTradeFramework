# WP-06C — Test Plan

สถานะ: CTO Design — finalized; implementation NOT authorized

## Preconditions
- WP-06A/B interfaces and WP-05A/B/C contracts available.
- D-06-03 Initial Intent/Bootstrap and D-06-04 configuration authority approved.
- Fresh no-trade Grid Regression baseline recorded before implementation.
- Unit tests use Fake Execution/Event/History/Position/Storage ports; no Trade Requests.

## Required Tests
| ID | Scenario | Expected |
|---|---|---|
| C-01 | Initial executable quote outside Bounds | No request; remain WAIT_INITIAL_ENTRY |
| C-02 | Initial BUY/SELL quote inside Bounds | One typed Initial Intent and one request for selected Mode |
| C-03 | Initial Intent append/flush failure | No Trade Request |
| C-04 | Accepted/PLACED initial request without complete Deal/Position evidence | Remain unresolved; no Anchor/ACTIVE; suppress duplicates |
| C-05 | Rejected/terminal no-fill with complete exact-order evidence proving no Entry Deal | Return to WAIT_INITIAL_ENTRY; no Anchor |
| C-06 | Actual fill differs from request quote | Anchor uses actual Deal price |
| C-07 | Multiple partial Deals, same Position Identifier | Weighted fill price and aggregate volume are correct |
| C-08 | Multiple Position Identifiers or aggregate overfill | Recovery Error; no bootstrap |
| C-09 | Position snapshot incomplete/unstable or mismatched Symbol/Magic/Identifier | No bootstrap; gate closed |
| C-10 | Initial Bootstrap append/flush failure | No partial config/Anchor/mapping/ACTIVE |
| C-11 | Durable append succeeds but in-memory publish fails | Gate closed; replay publishes exactly once |
| C-12 | Valid Initial Bootstrap | One canonical projection contains config, Anchor, geometry, mapping and ACTIVE |
| C-13 | Restart/replay after Bootstrap commit | Exact state restored; no second Bootstrap |
| C-14 | Normal candidate has stale/mismatched Config Epoch or Level context | Resolver fails closed; no Adapter call |
| C-15 | Policy rejects candidate | No Intent append and no request |
| C-16 | Accepted normal request without Deal evidence | Unresolved; no ACTIVE; no second request |
| C-17 | Repeated ticks while Request unresolved | No duplicate request |
| C-18 | Better candidate appears while Request unresolved | Existing deferred-candidate policy preserved; no second request |
| C-19 | Multiple levels crossed in one price move | One candidate only; BUY lowest / SELL highest per existing contract |
| C-20 | Evidence arrives during tick | Persist Deal Association and reconcile stable snapshot before price evaluation |
| C-21 | Price moves outside Bounds while Position exists | No new entry; existing management path still runs |
| C-22 | Foreign Symbol/Magic Position is present | Not mapped or managed |

## Regression
- Entry Adapter/Pipeline and accepted-request persistence
- Mapping Reducer/Snapshot Storage and Initial Bootstrap schema
- Runtime Restoration
- Open Positions Snapshot/Reconciliation
- Full latest no-trade Grid Regression suite

All unit tests must be demonstrably no-trade. Strategy Tester execution is separately authorized under WP-06E.
