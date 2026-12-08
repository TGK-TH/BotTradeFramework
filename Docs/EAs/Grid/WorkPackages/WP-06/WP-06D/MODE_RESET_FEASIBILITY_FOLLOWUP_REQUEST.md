# WP-06D — Mode Reset Feasibility Follow-up

**Purpose:** Verify the CTO-approved Mode Reset contract after the previous feasibility review. This is a design/feasibility task only.

## Scope

Review only the changes introduced after `MODE_RESET_FEASIBILITY_REVIEW.md`, especially:

1. Lifecycle Mirror must be updated **after** durable `MODE_RESET_COMMITTED`, using the Canonical projection:
   - new Mode / GridStep / Lower / Upper
   - unchanged Canonical FixedLot
   - no Anchor (anchorless)
2. Startup must repair a stale, missing, or incomplete Mirror from Canonical after a valid committed reset.
3. Keep all Trade workers / New Entry Gate closed until Mirror write and read-back verification succeed (`WAIT_MIRROR_REPAIR`).
4. Identity / Symbol / Magic and FixedLot mismatches must fail closed and must never be overwritten by automatic repair.
5. Mirror update must be crash-safe and idempotent. Inspect the actual persistence APIs and establish whether safe temp-write + flush/close + atomic replace is supported. Do not assume atomic replacement exists. If not supported, propose a concrete safe alternative.
6. Review new architecture tests MR-37..MR-40 and TEST_PLAN D-19..D-24.
7. Check the impact on existing mirror format/version compatibility, Bootstrap ordering, canonical replay, and the previously reviewed reset/anchorless flow.

## Required report

Provide:
- Feasible / Feasible with blockers / Not feasible.
- Exact existing files, classes, methods and APIs that can support the design.
- Exact files and changes needed (design-level only).
- Crash windows and how each is recovered safely.
- Legacy mirror compatibility / migration impact.
- Tests needed or gaps in MR-37..MR-40 and D-19..D-24.
- Any conflict with the already approved contract, with a proposed alternative and its trade-offs.

## Strict limits

- **Do not implement.**
- Do not modify Source Code, Schema, or Tests.
- Do not stage, unstage, commit, or push.
- Preserve all existing staged, unstaged, and untracked changes.
- Do not change approved product behavior or make assumptions where API behavior has not been verified.
- Report findings to CTO for review. CTO will explicitly clear Gate C before implementation may begin.
