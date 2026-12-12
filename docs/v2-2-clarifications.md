# V2.2 validation clarifications

Approved 2026-12-12:

- §10.4: Sort by accounting date, UTC creation milliseconds, row ID, then movement kind. A job precedes a payment only if all three primary keys tie.
- §5.3: Normalize Arabic / Latin digits; strip ordinary spaces, commas, and hyphens. Allow at most one leading `+` and require at least one digit. No Egypt-specific prefix or maximum length is imposed.
- §20.10(b): Text length limits are deferred to backup/restore review. No extra maximum lengths are imposed in schema v1.
- §9.2: A customer with only cancelled jobs and no payments has no financial movements (لا توجد حركات مالية). A cancelled job can be shown as a reference without affecting the running balance.

Schema v1 is the initial on-device migration. There is no earlier published Flutter schema to convert. Future schema versions must add explicit tested migration steps.
