# Decisions and operations

## Data quality and identity

- Match trimmed, lowercased emails. Accept a usable phone alone but keep such IDs separate because business lines can be shared. Strip phone punctuation, preserve an explicit international prefix and leave unqualified ten-digit numbers local. Country is an unreliable dialing hint. Map known countries to two-letter codes.
- Choose the earliest capture, then smallest ID, to retain the original source. Keep its status because there is no update timestamp. Fill missing phone, company, size, country, industry and owner from other captures. Reconsider shared inboxes or conflicting statuses with a CRM steward. For repeated record IDs the first valid row wins.
- Preserve both IDs on all four child tables. All four use the same lead_map join. Composite foreign keys enforce the pairing of the source ID and the canonical ID. Rejects include merged rows for traceability. Missing parents cannot be assigned safely. An invalid optional phone is cleared when email suffices (66 cases).
- Parse ISO, day-first slash dates and English abbreviated months. Allow future expected close dates on open deals and future contract ends. Quarantine future events, invalid categories, unusable contacts and impossible order intervals. Keep 148 events before the canonical CRM capture date with warnings, since data imports can occur after the events.
- Treat all amounts as positive USD and store integer cents. Lifetime value here means realized gross purchases, with no refund, margin or forecast data. An order establishes customer status. A Converted label or Closed Won deal alone does not prove payment.

## Business assumptions and reporting

Assume one subscription per person, a 60-day renewal window, Service ownership of unresolved issues, and specialist sales coverage at 500 employees or $50,000. [The design](lifecycle_design.md) gives the exact precedence and business questions. The first order starts onboarding and the latest contract end controls expiry. A repeat purchase never restarts onboarding.

The source comparison uses all clean people per first-touch source. The numerator includes current SQLs, current opportunities and anyone with a purchase, even lapsed customers. It measures current qualification or proven conversion. Historical qualification cannot be reconstructed from the extract. Paid Search leads at 19/34 (55.88%). Trade Show is close at 16/30 (53.33%), so these counts alone are weak grounds for moving budget.

For ticket analysis, open means unresolved, including Pending and Escalated. Aggregate tickets per customer before joining to lifetime purchases. Four customers in Service are due for renewal. Filtering only on the Renewals queue would miss $137,000 of the $423,000 exposure.

## Nightly operation and rule changes

1. Schedule a single run after all five dated extracts arrive. Archive inputs with checksums, the business date, code revision and rules version. Use a restricted service account. Log counts only and limit access to raw data, queues and reject payloads.
2. Load the complete CSVs in the supplied column order, with one writer. Verify the headers and check import warnings before refreshing. The refresh procedure checks counts, parent links and queue coverage in one InnoDB transaction. If a CSV export fails after commit, rerun the export and use only the successful file group. This project keeps a single snapshot. Changing the date alone cannot reconstruct historic ticket status.
3. In production, block publication for stale or missing feeds, unexpected empty files, broken keys, duplicate assignments or failed reconciliation. Alert on rejects above 5% overall or a team volume change above 30% versus its recent same-weekday baseline. Tune these initial limits. Inspect reasons, hold suspect runs, fix inputs, replay and notify the affected team owners.
4. Publish a validated run directory through one atomic pointer switch so readers never mix files. Preserve the last good run for rollback. Store immutable snapshots keyed by date, lead ID, rule version and input revision. Retry the same run key idempotently.
5. For a SQL threshold change, update the staging database with `UPDATE settings SET sql_threshold=70, rule_version='v2' WHERE singleton=1`. Run both versions on frozen inputs in separate staging databases. Check 59/60/69/70 and the Qualified override. Get sales sign-off and activate on a future business date. Retain v1 and label any historical simulation separately.

With more time, validate scores against subsequent purchases, cap repeated automated opens and add a consent feed. For larger feeds, process changed IDs plus everyone crossing time boundaries, including quiet leads.
