# WP-06B — CTO Formal Code Review

**Date:** 2026-12-01
**Review status:** **APPROVED — WP-06B CTO Formal Code Review (2026-12-01)**
**Scope:** WP-06B implementation, current staged source/test changes, CR-01..CR-06 remediation and the final Product Owner-reported runtime verification.

## 1. Verification evidence

- Product Owner reports all current Grid test files PASS on the latest source, including CR-06 B-28 Snapshot tampering regression and the full no-trade Grid Regression.
- After the final source/comment consistency update, ChatGPT compiled all 11 affected MQL5 programs; each MetaEditor log reports `0 errors, 0 warnings`. Logs: `$HOME/wp06b_final_compile/`.
- git diff --check and git diff --cached --check PASS.
- ChatGPT did not execute MT5 runtime tests, attach the production EA, run a Strategy Tester trading probe, or perform Demo/Live activity.
- User-reported tests prove the implemented test cases; they do not prove untested event combinations or True Terminal Restart / power-loss behavior.

## 2. Review findings

### CR-01 — MAJOR: Late Deal callbacks after positive finalization and Position Mapping

**Disposition: REMEDIATED; reviewed and accepted.**

STATE v4 retains finalized Deal evidence after Mapping. Late callback processing resolves the exact Deal Ticket to its actual History DEAL_ORDER, validates the terminal Order and full retained Deal evidence, and treats exact duplicates as no-op while unseen or conflicting evidence fails closed. Snapshot restore retains the evidence. B-28 covers mapped positive-fill duplicate/unseen behavior, including an intentionally incorrect callback Order hint.

### CR-02 — MAJOR: Terminal positive-fill Order Position Identifier

**Disposition: REMEDIATED; reviewed and accepted.**

Terminal positive-fill Orders require a positive ORDER_POSITION_ID that exactly matches the single Position Identifier across all matching Deals. No-fill retains its zero-position rule. B-29 covers zero, mismatch and valid matching evidence.

### CR-03 — MAJOR: Durable Request timestamp correlation

**Disposition: REMEDIATED; reviewed and accepted.**

Entry Intent v3 persists positive request_time_ms captured immediately before Intent append / market request; STATE v4 persists it. Order setup time may precede Request time by at most two seconds. Legacy Entry Intent v1/v2 and STATE v1/v2/v3 remain readable; unresolved legacy Requests without the required timestamp fail closed. B-30 covers persistence, tolerance and legacy behavior.

### CR-04 — MAJOR: Queue overflow with no unresolved Request

**Disposition: Initial remediation accepted; behavior subsequently superseded by CR-05.**

The initial CR-04 fix conservatively entered Recovery Error on any overflow with no unresolved Request. CR-05 replaces that blanket branch with bounded retained-event accounting: events from both fixed buffers are resolved by exact Deal Ticket / actual DEAL_ORDER and validated against finalized Order evidence even when no Request is unresolved. Recovery Error remains required for unseen/conflicting owned Deal evidence, incomplete History, or overflow-buffer saturation. B-04's mapped late-Deal scenario still expects Recovery Error because the late Deal is not present in finalized durable evidence; it no longer expects Recovery Error solely because no Request exists. The original Position Identifier / Position Ticket test-fixture correction remains test-only.

### CR-05 — MAJOR (historical finding; remediation accepted below): Queue overflow is cleared after scanning only the current unresolved Order

**Location:** Include/BotTrade/Grid/GridEntryDealCorrelation.mqh, CTGKGridEntryDealCorrelator::EnqueueDeal() and ProcessCycle() (overflow handling, queued late-event loop, and the unresolved-Request History poll).

**Problem**

The queue-full branch records only m_overflow_detected / m_recovery_needed; it does not retain the dropped Deal Ticket or its trans.order hint. When an unresolved Request exists, ProcessCycle() performs a bounded History scan for that Request's exact Order Ticket and then may call ClearQueue(true), clearing the overflow signal.

That scan proves completeness only for the current unresolved Request's Order. It cannot prove that the dropped callback belonged to that Order. A valid counterexample is:
1. An older positive-fill Order has already been finalized and mapped.
2. A different newer accepted Request is currently unresolved.
3. The callback queue fills with 128 events.
4. Event 129 is a late DEAL_ADD for the older mapped Order and is dropped.
5. The worker scans only the newer unresolved Order, does not see the older Deal, and can clear the overflow state after processing the newer Order.

The dropped callback's exact Deal Ticket and Order hint are both lost. The current B-04 accepted-Request overflow scenario places all 129 Deals on the same unresolved Order, so it proves recovery for that specific arrangement but not for mixed-order queue overflow. A related gap exists when an unresolved Request has no accepted execution result: the early no-accepted-result branch can clear the queue/overflow without an exact-Order fallback.

This violates the no-silent-loss guarantee for late mapped callbacks and the approved overflow recovery contract. Passing B-01..B-30 does not cover this mixed-order overflow case.

**Required correction**
- Do not clear an overflow signal merely because the current unresolved Order's History scan completed. The worker must prove that every dropped callback is accounted for, or fail closed.
- Since the dropped Deal Ticket and Order hint are currently not retained, choose a bounded design that preserves enough overflow evidence to recover each dropped event, or conservatively enter Recovery Error whenever completeness cannot be proven. Do not introduce an unbounded/full-account History scan on every timer cycle.
- Cover at least: (a) active accepted Request plus dropped late Deal for a different finalized/mapped Order; (b) unresolved Request without accepted execution result plus queue overflow; (c) existing same-order 129-Deal recovery behavior if that behavior remains supported.
- Verify the overflow/recovery flags cannot be cleared until the selected strategy has accounted for every dropped event.

**Acceptance condition**
- A dropped late Deal for a previously finalized/mapped Order cannot be silently lost while another Request is unresolved.
- Any overflow state that cannot be exhaustively recovered within the bounded evidence contract remains fail-closed.
- Existing exact-order pagination, idempotency, no-fill and finalization tests remain PASS.
- Affected MQL5 programs compile with 0 errors / 0 warnings; Product Owner reruns the focused B-04 cases and full no-trade Grid Regression; CTO repeats review.

## 3. Other reviewed areas

- OnTradeTransaction is enqueue-only; History access, Reducer mutation, Journal append and Position scan occur in the serialized worker.
- The fixed queue is preallocated; callback handling does not resize it.
- Correlation authority is the durable Order Ticket and exact History DEAL_ORDER; callback trans.order and execution ResultDeal are hints only.
- The serialized worker polls the exact unresolved Order; History selection is bounded by setup time minus 60 seconds through server time, 24-hour age limit and 256 selected records.
- Required History property failures and incomplete acquisitions do not prove no-fill. Three failed/incomplete acquisitions enter Recovery Error.
- New Deal evidence is durably appended before the dedicated finalization record. Mapping remains gated on durable finalization and stable Position evidence; WP-06B does not own Mapping or Initial Bootstrap.
- Deal evidence is retained after Mapping with a 1,000-row per-instance cap; per-request Deal and History window caps remain 256.
- WP-06B Unit Tests use fake ports; no Trade Requests are issued by the test suite.
- No claim is made for true EA/Terminal restart, power-loss durability, broker partial-fill behavior beyond the covered fake-port contracts, Demo or Live execution.

## 4. Git / scope safety

- Pre-existing source/test changes remain staged exactly as found at the start of this review. Review/status documentation updates are unstaged; no stage/unstage operation was performed.
- CR-06 remediation changed only `Include/BotTrade/Grid/GridEntryMappingReducer.mqh` and added a regression case in `Experts/TGK/Tests/Grids/test_grid_entry_deal_correlation.mq5`; other pre-existing staged/unstaged changes were preserved.
- No commit or push was performed.
- WP-06C–E remain unauthorized. WP-06B CTO Formal Code Review is APPROVED; this does not authorize WP-06C implementation, which requires separate Product Owner approval.

## CR-05 Remediation Follow-up — 2026-12-01

**Historical implementation status:** Implemented; subsequent repeat review accepted CR-05 as recorded below.

The source now has a second preallocated overflow evidence buffer (capacity 128) beside the primary queue (capacity 128). Each overflow callback retains its exact Deal Ticket and Order hint. The serialized worker processes events from both buffers even when there is no unresolved Request or the current Request has no accepted Execution Result. For every retained callback it resolves exact History DEAL_ORDER by Deal Ticket and replaces the hint with that authoritative Order. Events for a different Order must validate against the finalized Request and retained Deal evidence; events for the current Request are verified by the bounded exact-order History acquisition.

Overflow flags and both queue counts are cleared only after all retained events are accounted for. If both buffers are full and callback 257 cannot be retained, the correlator marks the overflow unrecoverable and enters Recovery Error before queue clearing.

Tests added/extended: B-31 mixed-order accepted Request + old mapped Order late Deal; B-32 unresolved Intent without accepted Execution Result + old mapped Order event; B-33 buffer saturation at 257 events; B-34 same-order 129-Deal recovery with 32-record pagination. The tests remain fake-port/no-trade.

Compile evidence: test_grid_entry_deal_correlation.mq5 and TGK_GridV1.mq5 each report MetaEditor 0 errors, 0 warnings. Runtime verification has not been performed by ChatGPT and remains with the Product Owner. Repeat CTO review and WP-06B closure are pending.

## CR-05 Repeat Review — accepted; CR-06 finding (2026-12-01)

**CR-05 disposition: REMEDIATED; accepted.** Source inspection confirms the two fixed callback buffers retain up to 256 exact Deal Tickets plus non-authoritative Order hints. The serialized worker resolves each exact Deal Ticket to actual `DEAL_ORDER`, validates other-Order callbacks against finalized evidence, processes events even without an accepted current execution result, and fails closed on unrecoverable saturation. B-04, B-31, B-32, B-33 and B-34 cover the identified branches. Product Owner has now reported all current Grid test files PASS on the pre-CR-06 source. CR-05 is accepted subject to that user-reported evidence; it does not claim True Terminal Restart or power-loss proof.

### CR-06 — MAJOR: STATE v4 accepts a mapped Snapshot with all retained Deal evidence missing

**Location:** `Include/BotTrade/Grid/GridEntryMappingReducer.mqh`, `RestoreSnapshotInternal()` finalization/evidence validation around the `has_mapping` / `retained_deal_count` condition.

**Problem:** The STATE v4 path used `if(has_mapping && (!has_request_time_payload || retained_deal_count == 0)) continue;`. This intentionally preserves compatibility for legacy STATE v1-v3 snapshots whose Deal rows were pruned after Mapping, but the `retained_deal_count == 0` clause also allowed a STATE v4 snapshot with a live Position Mapping and zero retained Deal rows to skip finalization/evidence validation. Such a Snapshot could restore successfully without the exact Deal evidence required by CR-01 for late callback verification.

**Required correction:** Preserve the legacy exception only for mapped STATE v1-v3 snapshots. For STATE v4, a mapped positive-fill Request must retain its complete finalized Deal set; missing or incomplete evidence must reject Snapshot restoration (fail closed).

**Acceptance:** Add a no-trade regression that exports a valid mapped STATE v4 Snapshot, removes its Deal row(s), adjusts the header Deal count consistently, and asserts `RestoreSnapshot()` rejects it. The unmodified mapped Snapshot must continue to restore, retain all Deal rows, and pass B-28 duplicate/unseen callback checks.

**Historical CTO disposition at the time of finding:** CHANGES_REQUESTED. This was superseded by the CR-06 remediation and final approval recorded below.

## CR-06 Remediation — implemented; Product Owner verification PASS (2026-12-01)

- Changed the legacy compatibility condition so only mapped STATE v1-v3 snapshots may skip post-Mapping Deal evidence re-derivation. STATE v4 mapped snapshots now proceed through strict finalization validation; if positive-fill Deal evidence is missing, the final Deal count/Position Identifier/volume checks reject restoration.
- Extended B-28 with a tampered-Snapshot case: remove the encoded `D` record, decrement header Deal count from 1 to 0, and assert STATE v4 mapped Snapshot restoration fails. The valid Snapshot restore and exact-duplicate/unseen callback cases remain in place.
- MetaEditor compile after this change: all 11 affected MQL5 programs report `0 errors, 0 warnings`. Logs are in `$HOME/wp06b_cr06_compile/`.
- Product Owner has now reported all current Grid test files PASS on this exact CR-06 source, including `test_grid_entry_deal_correlation.mq5` and the full no-trade Grid Regression. ChatGPT did not run MT5 runtime tests. Final compile after the comment consistency update: all 11 affected programs, 0 errors / 0 warnings. No commit/push; staged source changes preserved.

## Final CTO Re-review — APPROVED (2026-12-01)

**CR-06 disposition: REMEDIATED; accepted. WP-06B Formal Code Review: APPROVED.**

The corrected STATE v4 restore path no longer skips finalized Deal validation for mapped positive-fill Requests. It continues through exact retained-Deal validation and compares finalized Deal count, Position Identifier, aggregate volume and recomputed VWAP with the durable finalization fields. A tampered mapped STATE v4 Snapshot with its Deal record removed and Header Deal count reduced from 1 to 0 is rejected by B-28. Legacy mapped STATE v1-v3 compatibility remains explicitly preserved.

The Product Owner reports all current Grid test files PASS, including the new CR-06 case and the full no-trade Grid Regression. The final compile sweep covers all 11 affected MQL5 programs; each reports 0 errors and 0 warnings. `git diff --check` and `git diff --cached --check` PASS. The correlation test suite contains no Trade API calls.

CR-01 through CR-06 are accepted after remediation and verification. No further blocking code-review findings remain within the WP-06B scope. This approval covers the reviewed implementation and fake-port/no-trade regression contracts only; it is not evidence of True Terminal Restart/power-loss behavior, Strategy Tester trading execution, Demo or Live authorization.

WP-06B has been moved to Done and marked complete in Trello. WP-06C–E remain unauthorized and require separate Product Owner approval. No commit or push was performed; staged/unstaged changes were preserved.
