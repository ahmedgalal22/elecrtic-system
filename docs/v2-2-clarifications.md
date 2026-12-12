# V2.2 validation clarifications

Approved 2026-12-12:

- §10.4: Sort by accounting date, UTC creation milliseconds, row ID, then movement kind. A job precedes a payment only if all three primary keys tie.
- §5.3: Normalize Arabic / Latin digits; strip ordinary spaces, commas, and hyphens. Allow at most one leading `+` and require at least one digit. No Egypt-specific prefix or maximum length is imposed.
- §20.10(b): Text length limits are deferred to backup/restore review. No extra maximum lengths are imposed in schema v1.
- §9.2: A customer with only cancelled jobs and no payments has no financial movements (لا توجد حركات مالية). A cancelled job can be shown as a reference without affecting the running balance.

Schema v1 is the initial on-device migration. There is no earlier published Flutter schema to convert. Future schema versions must add explicit tested migration steps.

Materials report display defaults, 2026-12-12:

- §7.10 and §16.3: For a group sharing a normalized name and unit, show the original spelling of the lowest-ID material eligible for the selected period. Always show the unit.
- §16.5: Start at all dates. Start and end are both optional and inclusive when present. Filter by the job's accounting date, and include active jobs only (§6.7 / §16.2).


Vault report display defaults, 2026-12-12:

- §16.4–16.5: Start at all dates, all types and all categories; filters are optional and inclusive. Label the reported difference as the net of matching movements, separate from the all-time vault balance. No opening or carry-forward amount is invented.
- Normalized category groups display the original of the lowest eligible ID. `NULL` is displayed as «بدون تصنيف».
- §17 PDF export/open/share remains a separate phase. The vault phase makes no backup/restore claim.

Reporting scope, 2026-12-12:

- Dues and advances show the current full customer-account balances under §9, separately. They are not limited by a work/collection report's start/end dates. There is no historical as-of balance report in this release.
- Every movement report displays its own applied period. The PDF receives the same dataset and display number format as the report screen.
