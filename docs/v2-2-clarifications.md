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

Text length limits, 2026-12-12 (approved by the main agent on the user's behalf):

- §20.10(b) «النصوص ضمن حدود الطول» now has one policy used by both the entry screens and backup validation: customer, material and category names and job titles 200 characters, material unit 60, customer address 500, descriptions and notes 2,000.
- Characters are counted as Unicode characters after trimming leading and trailing whitespace for validation only. Restored values are never trimmed, truncated or rewritten; an over-limit value is rejected with a clear message.
- The approved phone rule stands: normalization only, no maximum length and no country-specific prefix.
- The same limits are enforced in the central write path and in restore validation, so a stored row can always be backed up and restored.

Backup verification framing, 2026-12-12:

- §20.3 keeps portable JSON, not a raw SQLite image, so restore equivalence is proven on canonical portable content: the restored database must produce byte-identical `data.json` content. SQLite page layout, regenerated normalized columns and device-local settings are not part of that comparison.
- The SHA-256 in §20.6 detects accidental corruption. A recomputed checksum is not evidence of authenticity, so any edited backup must still pass every structural, relationship and ledger check before the live database is touched.
- `last_backup_at` stays device-local: it is never exported or imported, and a restore keeps the device's own recorded backup time.

Restore keeps the device backup time, 2026-12-12 (approved):

- `last_backup_at` is never exported and never imported (§20.5). A successful restore therefore keeps this device's own recorded backup time instead of clearing it, so the seven-day reminder keeps describing when this phone was last backed up. It remains a device-local value, not part of the restored content, and it is not compared when restore equivalence is verified.
