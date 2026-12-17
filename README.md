# CRM lifecycle ETL in MySQL 8.0

A SQL pipeline that turns five CRM extracts into nine team queues. On 16 November 2026, 240 people need one action each. Twelve customers are due for renewal, including four whose open issues put them in Service first.

## Start here

Open a local MySQL 8.0 connection in MySQL Workbench. Use **File → Open SQL Script** and run each file below with the lightning bolt button. Leave the text unselected to run the whole file.

| Step | File | What it does |
|---|---|---|
| 1 | [src/01_setup.sql](src/01_setup.sql) | Creates the database and tables. |
| 2 | [src/02_sample.sql](src/02_sample.sql) | Loads the five original CSVs as SQL inserts. No file paths to edit. |
| 3 | [src/03_pipeline.sql](src/03_pipeline.sql) | Cleans the data, scores leads and assigns a team. Expect 240 leads. |
| 4 | [sql/analytics.sql](sql/analytics.sql) | Answers the five business questions. |
| 5 | [tests/test.sql](tests/test.sql) | Checks the results. Expect 17 passes. |

Use a dedicated local database. These scripts create `crm_lifecycle_assignment` and replace its assignment data on each run. The account needs permission to create tables, views and stored routines. Tested with MySQL Server 8.0.46.

## Read the results

Start with [renewals.csv](output/renewals.csv). Each row tells one team who needs attention and why. **P1** means today, **P2** means within two business days and **P3** means this week. In Excel, import the phone column as text to preserve the plus sign.

- [output/](output/) contains one CSV per team. All nine use the same ten columns.
- [rejects.csv](output/rejects.csv) lists every excluded row and why. Use the source file and record number to find it. The header is row 1. The database also keeps the original record in `rejects.raw_json`.
- [warnings.csv](output/warnings.csv) lists rows kept with a warning. For example, an invalid phone number was cleared because the email was usable.

## Understand the SQL

Read [03_pipeline.sql](src/03_pipeline.sql) in order. The final line calls `refresh_crm`, which runs four steps.

| Step | Example |
|---|---|
| `clean_leads` | Two records share an email, so keep the earlier lead ID. |
| `clean_events` | Move the duplicate's activities to that ID and ignore repeated activity IDs. |
| `summarize_leads` | Add activity points for the last 30 days and total the customer's purchases. |
| `route_leads` | If an urgent ticket and a renewal overlap, Service acts first. The renewal still counts in the report. |

To run the same data again, use this SQL. The procedure checks the totals before saving, so a failed refresh leaves the last successful results in place.

```sql
USE crm_lifecycle_assignment;
CALL refresh_crm('2026-11-16');
SELECT * FROM work_queue WHERE team = 'Renewals';
```

## Other ways to import and export

The steps above are enough to review the assignment. The long `02_sample.sql` file contains the supplied rows. The business rules are in `03_pipeline.sql`.

- **Read the original CSV files** — Use [02_load_csv.sql](src/02_load_csv.sql) instead of step 2. Replace `data/raw/` in the five paths with the full folder path, such as `C:/Projects/crm-lifecycle-mysql/data/raw/`. Use this option with a trusted local server that already allows LOCAL INFILE. Keep the columns in the original order. Check import warnings before continuing.
- **Export from Workbench** — Run [05_workbench_grids.sql](src/05_workbench_grids.sql). Use **Export recordset** on each grid and save as CSV with column names.
- **Export all files at once** — Run [04_export.sql](src/04_export.sql) if the server permits FILE access and `SELECT @@secure_file_priv;` returns a directory. MySQL writes all 11 files there with the same timestamp prefix. The [sample files](output/) omit that prefix.

## Check the totals

| Extract | Input | Kept | Excluded | Flagged |
|---|---:|---:|---:|---:|
| Leads | 259 | 240 | 19 | 66 |
| Activities | 963 | 942 | 21 | 59 |
| Opportunities | 99 | 99 | 0 | 33 |
| Orders | 68 | 66 | 2 | 36 |
| Tickets | 82 | 81 | 1 | 20 |
| **Total** | **1,471** | **1,428** | **43** | **214** |

The 43 exclusions comprise 10 merged contacts, 9 leads without usable contact details, 6 repeated activities, 4 future events and 14 events without a usable parent. The flagged column counts retained rows with a warning.

**Example.** L9008 and L0050 have the same email. After merging, two forms, two visits and an email open give 15 + 15 + 3 + 3 + 1 = 37 points. Marketing Nurture sees one row for L0050.

[Lifecycle design](docs/lifecycle_design.md) explains the decisions and priorities. [Decisions and operations](docs/decisions.md) covers data quality, trade-offs, monitoring and future rule changes.

The synthetic extracts come from the assignment's ETL-Pipeline branch at commit `bf7a88cc61d7d22a08547261487943364be0ad39`. Keep this project and all exports private.
