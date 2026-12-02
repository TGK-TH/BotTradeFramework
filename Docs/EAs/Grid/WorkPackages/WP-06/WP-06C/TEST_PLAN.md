# WP-06C — Test Plan

สถานะ: WP-06C.1 implementation authorized by Product Owner on 2026-12-01; WP-06C.2 remains unauthorized

## Preconditions
- WP-06A/B interfaces and WP-05A/B/C contracts available.
- D-06-03 Initial Intent/Bootstrap, D-06-04 configuration authority, D-06-08 request-time snapshot, D-06-09 slippage fail-closed and D-06-10 Manual Mapping recovery architecture approved.
- Fresh no-trade Grid Regression baseline recorded before implementation.
- Unit tests use Fake Execution/Event/History/Position/Storage ports; no Trade Requests.

## Required Tests

| ID | Scenario | Expected |
|---|---|---|
| C-01 | Initial executable quote outside Bounds | No request; remain WAIT_INITIAL_ENTRY |
| C-02 | Initial BUY/SELL quote inside Bounds | One typed Initial Intent with full request-time config snapshot and one request for selected Mode |
| C-03 | Initial Intent append/flush failure | No Trade Request |
| C-04 | Accepted/PLACED initial request without complete Deal/Position evidence | Remain unresolved; no Anchor/ACTIVE; suppress duplicates |
| C-05 | Rejected/terminal no-fill with complete exact-order evidence proving no Entry Deal | Durably resolve attempt; return to WAIT_INITIAL_ENTRY; no Anchor |
| C-06 | Actual fill differs from request quote | Anchor uses actual Deal price |
| C-07 | Multiple partial Deals, same Position Identifier | Weighted fill price and aggregate volume are correct |
| C-08 | Multiple Position Identifiers or aggregate overfill | Recovery Error; no bootstrap |
| C-09 | Position snapshot incomplete/unstable or mismatched Symbol/Magic/Identifier | No bootstrap; gate closed |
| C-10 | Initial Bootstrap append/flush failure | No partial config/Anchor/mapping/ACTIVE |
| C-11 | Durable append succeeds but in-memory publish fails | Gate closed; replay publishes exactly once |
| C-12 | Valid Initial Bootstrap | One canonical projection contains captured config, Anchor, geometry, mapping and ACTIVE |
| C-13 | Restart/replay after Bootstrap commit | Exact state restored; no second Bootstrap |
| C-14 | Normal candidate has stale/mismatched Config Epoch or Level context | Resolver fails closed; no Adapter call |
| C-15 | Policy rejects candidate | No Intent append and no request |
| C-16 | Accepted normal request without Deal evidence | Unresolved; no ACTIVE; no second request |
| C-17 | Repeated ticks while Request unresolved | No duplicate request |
| C-18 | Better candidate appears while Request unresolved | Existing deferred-candidate policy preserved; no second request |
| C-19 | Multiple levels crossed in one price move | One candidate only; BUY lowest / SELL highest per existing contract |
| C-20 | Evidence arrives during tick | Persist Deal Association; validate Stable Position; commit Mapping through Reducer; complete fresh WP-05C reconciliation before price evaluation |
| C-21 | Price moves outside Bounds while Position exists | No new entry; existing management path still runs |
| C-22 | Foreign Symbol/Magic Position is present | Not mapped or managed |
| C-23 | EA reinitializes while Initial Intent unresolved, with accepted result + positive exact Order Ticket | Restore same Request ID and exact captured config; no duplicate request |
| C-24 | Inputs change while Initial Intent unresolved | In-flight Request retains captured Mode/Bounds/Step/Fixed Lot; changed Inputs remain pending and cannot mutate Intent |
| C-25 | Initial no-fill is durably resolved after Inputs changed | Discard old attempt snapshot; next Initial Intent captures the new validated Inputs |
| C-26 | Initial fill completes after Inputs changed | Bootstrap uses captured request-time config; new Inputs are evaluated only as pending changes after Bootstrap |
| C-27 | Terminal restart/replay with unresolved Initial Intent and durable accepted Order Ticket | Restore captured config and unresolved Request without fabricating canonical Anchor/geometry; no new request |
| C-28 | Stable Position snapshot captures average open price in same stability window | Deal VWAP vs Position average open price compared within one Symbol tick; mismatch fails closed |
| C-29 | Initial Intent record is malformed, duplicated with conflicting config, or unsupported version | Recovery Error; no Trade Request/bootstrap |
| C-30 | Bootstrap record contains config differing from its originating Initial Intent | Reducer rejects atomic transition; no partial publication |
| C-31 | Fresh instance commits empty pre-configuration Snapshot before first Initial Intent | No Trade Request until empty manifest is durable; append failure blocks |
| C-32 | Crash/restart after empty manifest but before Initial Intent | Restore valid EMPTY_PRECONFIG; not Recovery Error |
| C-33 | Restart with unresolved Initial Intent and changed current Inputs | Restore exact captured config/Request; no duplicate request |
| C-34 | Accepted Initial terminal NO_FILL | WP-06B projection remains; WP-06C appends Type 8 before another attempt |
| C-35 | Crash after Type 8 append but before Reducer publication | Replay clears the same Initial attempt exactly once |
| C-36 | Finalized Initial positive fill + matching Stable Position | One Type 9 commits captured config, Anchor, geometry, Mapping and ACTIVE |
| C-37 | Type 9 append succeeds but publication fails | Gate closed; replay restores exactly once; no second Bootstrap |
| C-38 | Normal Mapping with exact completed-fill + Stable Position evidence | Existing POSITION_MAPPING record creates Mapping + ACTIVE atomically |
| C-39 | Position average open price differs from Deal VWAP by more than one tick | Recovery Error; no Mapping/ACTIVE |
| C-40 | POSITION_PRICE_OPEN differs between the two full scans | Snapshot unstable; no Mapping/Bootstrap |
| C-41 | Durable normal Mapping followed by Coordinator hydration/WP-05C recheck | Gate stays closed until fresh stable reconciliation releases it |
| C-42 | Same market tick observed by OnTick and OnTimer | At most one candidate evaluation for that tick identity |
| C-43 | WP-06B queue/history work remains pending | No candidate evaluation or new Trade Request |
| C-44 | More than one Position Identifier for one Request | Recovery Error; no Mapping/Bootstrap |
| C-45 | Legacy Production Snapshot Storage envelope v1 manifest/snapshot/journal is opened by new code | Backward-compatible replay; no false Recovery Error |
| C-46 | New record types 8/9 appear under envelope v1 vs v2 | Reject types 8/9 under v1; accept valid types 8/9 only under v2 |
| C-47 | Legacy standalone GridEntryMappingStorage schema v1-v3 files are read after its proposed v4 upgrade | Backward-compatible replay with per-schema record-type bounds |
| C-48 | Restart with Initial Intent but no durable Execution Result | Recovery Error because send outcome is ambiguous; never resubmit automatically |

| C-49 | Initial Deal VWAP is outside captured Bounds due to slippage | Recovery Error; preserve Deal/Position evidence; no Anchor/geometry promotion, Bounds shift, or automatic close; Entry Gate remains closed pending explicit recovery |

| C-50 | Automatic Mapping encounters an owned orphan or ambiguous/conflicting association | Recovery Mode / Recovery Error; preserve evidence; Entry Gate remains closed; no guessed Mapping |
| C-51 | Future Manual resolver proposes a Position without provable exact Instance ownership or durable Deal association | Shared validator rejects it; no Mapping or state mutation |
| C-52 | Future Manual proposal targets Foreign Symbol/Magic, another Instance or manually opened/unowned Position | Reject even after explicit user selection; no adoption |
| C-53 | Future Manual proposal is valid at selection time but stable Position evidence changes before commit | Commit-time revalidation rejects stale proposal; gate remains closed |
| C-54 | Future Manual proposal conflicts with an existing Mapping, duplicates a Position Identifier or targets an invalid Level/Anchor | Reject; canonical state unchanged |
| C-55 | Future Manual proposal passes shared validation and user explicitly confirms | Same canonical POSITION_MAPPING append/flush + Reducer transition is used; no parallel store or bypass |
| C-56 | Durable Manual Mapping succeeds but WP-05C fresh-snapshot reconciliation fails | Keep Entry Gate closed; preserve durable mapping/evidence for recovery |
| C-57 | Durable Manual Mapping and WP-05C fresh-snapshot reconciliation both pass | Entry Gate may reopen; replay is idempotent and mapping is auditable |

These C-51..C-57 cases define future resolver compatibility/acceptance; they do not require a Manual Mapping UI or resolver implementation in WP-06C. Current WP-06C implementation tests must still prove C-50 fail-closed preservation and the shared validator/persistence seam is not coupled to an automatic-only source. WP-06C.2 supplemental cases C-58..C-81 are defined in [WP-06C.2/TEST_PLAN.md](WP-06C.2/TEST_PLAN.md); its design remains conditional pending OQ-C2-01.

## Regression
- Entry Adapter/Pipeline and accepted-request persistence
- Mapping Reducer/Snapshot Storage and Initial Intent/Bootstrap schema
- Runtime Restoration
- Open Positions Snapshot/Reconciliation, including stable average open price
- Full latest no-trade Grid Regression suite

All unit tests must be demonstrably no-trade. Strategy Tester execution is separately authorized under WP-06E.
