# WP-06D — Position Management, TP & Configuration Reset

สถานะ: Design/Planning complete; D-06-01, D-06-11 และ D-06-12 approved by Product Owner; implementation authorized 2026-12-03 after user-reported fresh no-trade Grid Regression PASS; waiting for Product Owner to select Implementer before starting Card #22

## Objective
Integrate safe broker-side TP management, Position lifecycle handling, and Mode/GridStep reset orchestration. Existing owned Positions must remain managed even when new entries are blocked.

## Scope
1. Set broker-side TP per Position using actual fill and the GridStep active when that Position was opened:
   - BUY: actual Entry Fill Price + 1 × GridStep
   - SELL: actual Entry Fill Price − 1 × GridStep
   - applies to Anchor and normal Grid Positions; no Basket TP.
2. Validate exact ownership before every modification/close: Instance Symbol + Magic + Position Identifier + current Position Ticket. Never use a stale Ticket without reselecting/validating the Identifier.
3. Verify TP placement and manage failure/retry without losing mapping or assuming protection succeeded.
4. Preserve existing TP on already-open Positions when GridStep input changes; new Positions use the new Step.
5. Use reason-free WP-05A.2/WP-05C Full Close semantics; do not inspect Closing Deal reason to classify TP/SL/manual close.
6. Ensure TP closure cannot cause immediate re-entry: Level must wait for price to retouch/cross the original Entry Level using existing Level/quote states.
7. Integrate existing CLOSE_REQUIRED reset path. Close only exact owned Positions, then acquire fresh complete/stable snapshot and reconcile before reset commit/rebuild.
8. Mode change: close all old-mode owned Positions → prove flat → commit new Mode/config → WAIT_INITIAL_ENTRY; first new-mode fill becomes new Anchor.
9. GridStep change: close old Positions → prove flat → commit new Step/config and rebuild geometry around the same persisted Anchor; existing positions are already flat, new positions use new Step.
10. Continue TP/close/recovery management outside Bounds; Bounds blocks new entries only.

## TP Placement / Failure Contract
- TP target is derived from persisted actual Deal fill evidence, Position direction and the canonical GridStep for the Position's Config Epoch. A Step reset cannot commit while any old Position mapping remains, so an open mapping must belong to the current canonical Config Epoch; mismatch is Recovery Error. Never derive from request quote or an uncommitted/current UI Input.
- Persist per-Position TP protection status and retry count in Lifecycle orchestration metadata, keyed by exact Position Identifier. Lifecycle stores operational retry metadata only; it is not a second TP/config authority. Recompute the intended TP from durable Deal evidence + canonical Step. Missing/corrupt retry metadata with an open Position => fail closed and require re-verification/recovery; do not silently reset an exhausted counter.
- After WP-05C confirms a newly opened Position, select it by current Ticket and revalidate Symbol/Magic/Identifier before TP modification.
- Treat a successful CTrade method return as a request result only. Verify the resulting Position SL/TP properties from a fresh selection; the stored TP must equal the intended target within Symbol tick precision.
- If TP is absent/wrong or the modify result is retryable/uncertain, retain Position Mapping and ACTIVE, block additional new Entries for that Instance, and retry only after a fresh Position reselect/revalidation. Do not send repeated modify calls in the same processing cycle.
- Use the Product Owner-approved D-06-11 bounded retry policy: maximum 3 attempts per Position Identifier including the initial attempt, with at most one attempt per serialized management cycle. After exhaustion or a non-retryable rejection, enter visible POSITION_PROTECTION_ERROR and keep new-entry gate closed. Do not silently accept an unprotected Position and do not auto-close it as a fallback.
- A later successful verification clears the protection error. Retry counters/state must be deterministic and restart-safe; if outcome cannot be established, fail closed and require recovery.

## TP Retouch / Re-entry Contract
- TP close reason is never read or persisted.
- Full Close is established only when Position Identifier is absent from a complete/stable WP-05C snapshot.
- The existing Level/quote state contract must prevent immediate re-entry after Full Close. For BUY, while executable Bid remains beyond the original Entry Level on the TP side, the Level is not eligible; it becomes eligible only after Bid retouches/crosses back through the original Entry Level. For SELL, use executable Ask symmetrically.
- If the quote has already returned through the Entry Level before the Full Close is observed, normal existing activation/eligibility rules apply; do not fabricate a TP-specific state from close history.
- WP-06D tests must prove the above for Anchor and normal Levels without reintroducing TP/Non-TP/SL/manual classification. If current reason-free state transitions cannot satisfy this, stop and raise a design finding rather than changing WP-05A.2 semantics silently.

## Reset / Close Contract
- Reset starts only from the Lifecycle's explicit CLOSE_REQUIRED state.
- Each close request is issued only for a currently reselected and revalidated owned Position.
- After a close attempt, do not infer closure from the CTrade return. Acquire a fresh complete/stable snapshot and reconcile.
- If Position Identifier remains with positive volume, keep mapping/ACTIVE and retry only after a fresh complete/stable snapshot and exact Position reselection/ownership/Identifier revalidation in a later serialized cycle; maximum 3 close attempts per Position Identifier including the initial attempt, with at most one attempt for that Identifier per cycle. Persist attempt/status in Lifecycle orchestration metadata keyed by exact Position Identifier. Never issue duplicate close requests while a previous result is unresolved.
- After 3 unsuccessful attempts or a non-retryable close rejection, enter RESET_CLOSE_ERROR, keep reset pending and new-entry gate closed; do not force-clear mapping, assume flat or auto-rebuild. Continue safe TP/Position observation and require explicit recovery.
- Partial Close remains ACTIVE while volume > 0. Full Close is only stable-snapshot absence.
- Any invalid/unstable snapshot, storage failure, or remaining mapping blocks reset commit/rebuild.
- Once all owned Position mappings are durably cleared and stable snapshot proves flat, commit the requested reset exactly once.
- Mode reset: new Mode committed, no Anchor mapping; wait for first new-mode fill to establish new Anchor.
- GridStep reset: same Anchor retained, new geometry/config epoch committed only after flat proof.
- Foreign/manual/other-instance positions are never closed. No automatic close on OnDeinit.

## Out of Scope
- Multi-Position-per-Request support
- TP/SL policy changes beyond D-06-01
- Manual/foreign Position management
- Demo/Live validation
- Closing Deal classification or Basket TP

## Dependencies
- WP-06A/B/C and WP-05A/B/C accepted
- D-06-01 TP contract, D-06-11 TP retry policy and D-06-12 Reset Close retry policy approved
- Existing reset/close Runtime and CTrade close adapter
- WP-05C complete/stable snapshot and reason-free reconciliation contract

## Acceptance Criteria
- Anchor and normal BUY/SELL Positions receive correct broker-side TP based on actual fill and entry-time Step.
- Existing TP is unchanged by Step input changes.
- Failed/uncertain TP modification retains mapping, blocks new entries and follows bounded retry/error contract.
- TP close cannot re-enter before original Entry Level retouch/cross; proven without close-reason inference.
- Only exact owned Positions are modified/closed.
- Partial Close remains ACTIVE; Full Close requires stable snapshot absence.
- Mode/Step reset never commits until all owned Positions are proven flat and mappings are durably cleared.
- Mode reset waits for a new initial fill; Step reset retains same Anchor and rebuilds geometry.
- Existing Position management remains enabled outside Bounds.
- Unit tests use fake ports and send no Trade Requests; Tester execution is separately authorized.
- CTO formal review APPROVED.
