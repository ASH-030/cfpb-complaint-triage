# Snowflake walkthrough

Start here when you want to revisit the SQL or rebuild the Snowflake side of the CFPB complaint dashboard. The numbered files follow the current pipeline. Files 01–05 set up objects and access. Files 06–08 are separate worksheets for a manual load, an isolated test, and read-only checks.

## Where Snowflake fits

1. **Databricks raw upload** requests each product from the CFPB API. It saves the JSON pages in Azure and writes a manifest with the batch ID, attempt ID, file paths and date range.
2. **Databricks transform** reads that manifest and its pages, flattens the records, cleans complaint fields, rejects invalid rows, and calculates the row hash. It writes the accepted rows to `STAGING.COMPLAINTS_STAGE` and passes the run IDs, counts, and coverage dates to the merge task.
3. **Databricks merge/audit** executes SQL through the Snowflake Python connector. It merges only the staged attempt, then writes a row to `STAGING.BATCH_AUDIT` in the same transaction. If either write fails, it rolls back both. This is the daily API load. File 06 is for a manual historical CSV load.
4. **ADF** starts the Databricks job once for each product, sequentially. After both succeed, ADF starts the report-publishing job. The daily schedule is 8 a.m. IST.
5. **Databricks report publishing** reads the Snowflake reporting views, creates a report ID, and writes the queue, trend, and evidence snapshots. After it validates the three snapshots, it changes the current report pointer in the same transaction. A failed publication leaves the previous pointer available.
6. **The dashboard exporter** signs in separately, reads the current report ID, and fetches all three snapshots for that ID. It writes `dashboards/report.json`, which the browser reads with a relative URL. The snapshot and the exported JSON have independent refresh steps.

## Run the setup in order

**For the existing Snowflake account**, use this folder as the record of what was built. Start with the read-only checks in file 08 if you are revisiting the project. The current views already affect live reporting, so run a definition again only when you intend to deploy it. In the project account, some objects may have been created under a different role. Use `SHOW GRANTS ON VIEW <name>` or `SHOW GRANTS ON TABLE <name>` to find the `OWNERSHIP` grant, then use the owner role for edits to those objects. The files use `SYSADMIN` for newly created objects and `SECURITYADMIN` for role and user administration.

| File | What it does | What to check |
| --- | --- | --- |
| [01_foundation.sql](01_foundation.sql) | Creates the database, three schemas, X-Small warehouse, and two runtime roles. Grants access to the parent objects. | `STAGING`, `CURATED`, and `REPORTING` exist. `CFPB_WH` resumes on demand and suspends after 60 idle seconds. |
| [02_complaint_tables.sql](02_complaint_tables.sql) | Creates staging, curated, and audit tables. Adds the later provenance and coverage columns to older installs. | The curated table has `FIRST_SEEN_SOURCE`. The audit table has `PRODUCT`, `DATE_MIN`, and `DATE_MAX`. |
| [03_reporting_views.sql](03_reporting_views.sql) | Builds weekly metrics, the coverage calendar, the baseline, and the complaint evidence drill-down. | The weekly metrics use UTC Mondays. The calendar reaches beyond the historical backfill as qualifying API batches commit. |
| [04_reporting_snapshots.sql](04_reporting_snapshots.sql) | Creates the three snapshot tables and the one-row pointer. Adds company fields to earlier evidence tables. | The pointer has exactly one row. A fresh build starts at `unpublished` and is ready for export after its first successful publication. |
| [05_runtime_access.sql](05_runtime_access.sql) | Creates the service users and grants their runtime access. Keeps key registration as a separate manual step. | Databricks signs in as `CFPB_DATABRICKS` with `CFPB_LOADER`. The exporter signs in as `CFPB_DASHBOARD_EXPORTER` with `CFPB_PUBLISHER`. |

On a rebuild, restore the historical CSV data through Databricks before publishing. The coverage view uses the verified Jan 1–Nov 30, 2026 historical window for both products as a project-specific starting point. If the backfill differs, adjust both endpoints to match the dates actually loaded. A configured date range by itself cannot prove the data was loaded.

## What the main tables are for

| Object | What one row means |
| --- | --- |
| `STAGING.COMPLAINTS_STAGE` | One staged complaint in a specific batch and attempt. The same complaint can arrive again on a different run. |
| `CURATED.COMPLAINTS` | The current version of one complaint. The merge uses `COMPLAINT_ID` to find it and `ROW_HASH` to tell whether its tracked fields changed. The first-seen fields stay fixed and the last-seen timestamp moves when the complaint arrives again. Earlier rows can have a blank `FIRST_SEEN_SOURCE` because that column was added later. |
| `STAGING.BATCH_AUDIT` | One committed attempt with validation counts, the Snowflake write counts, and API coverage when available. In the audit, API runs use `api` as the source mode. In curated data, an API first seen source is `api_daily`. |
| `REPORTING.COMPLAINT_QUEUE_SNAPSHOT` | One flagged week, product, and issue for a report ID. This is the analyst's list of cases to review. |
| `REPORTING.COMPLAINT_TREND_SNAPSHOT` | One week, product, and issue in the trend for a report ID. This includes available provisional weeks. |
| `REPORTING.COMPLAINT_EVIDENCE_SNAPSHOT` | One underlying complaint for a flagged group, including the company and the company response when available. |
| `REPORTING.CURRENT_COMPLAINT_REPORT` | The single report ID the exporter should read. Older snapshots can still exist under their earlier IDs. |

`BATCH_ID` identifies the logical load and `ATTEMPT_ID` identifies a specific try. Always filter on both when reviewing staging. Snowflake standard tables record the primary keys as metadata. The pipeline and the manual load template check row counts and ID uniqueness explicitly. `TIMESTAMP_LTZ(3)` stores an instant with millisecond precision and renders it using the SQL session timezone. UTC boundaries make comparisons stable across tools.

## How the report calculations work

1. **Weekly metrics** put each received timestamp into its UTC Monday week. Total complaints use all rows. Known responses use `Yes` and `No`. Timely responses use `Yes`. The rate is timely responses divided by known responses, with `NULL` when there are zero known responses.
2. **Coverage calendar** expands date ranges into individual days and removes overlaps. It combines historical coverage with committed API audit dates. A Monday enters the calendar only when all seven days are covered for **both** products. The first full historical week therefore starts on Jan 5.
3. **Four-week baseline** creates one row per covered week and product/issue pair. A covered week with no complaints contributes zero volume. A week becomes eligible 28 days after it ends, which is 35 days after its Monday. The window uses the four previous eligible calendar rows for that pair, so an uncovered week is skipped and a missing week can make those four rows span more than four calendar weeks. The volume baseline is their mean. The response baseline divides the sum of timely responses by the sum of known responses across the four weeks. Fewer than four eligible rows leave both baselines blank.
4. **Review flags** mark a volume spike when there are at least 20 complaints and volume is at least 1.5 times a positive baseline. A timely response drop requires at least 20 known responses and a rate at least 10 percentage points below the baseline. Both rules apply to baseline-eligible weeks. These are thresholds for analyst review.
5. **Evidence and snapshots** use the week, product, and issue as the drill-down key. The join treats two missing issue values as matching. The publisher writes one report ID to all three snapshot tables and updates the pointer when the counts reconcile. A trend chart can show provisional weeks from weekly metrics even while flags use mature weeks only.

For example, **58 observed** and **32 expected** gives `(58 - 32) / 32 = 81.25%`, which the dashboard shows as **81.3% above expected**.

## Optional worksheets

### [06 — Load one historical CSV attempt](06_manual_historical_merge.sql)

1. Run the historical CSV transform in Databricks for the month you want. Confirm its rows are already in `COMPLAINTS_STAGE`. Record the batch ID and attempt ID from that run.
2. Fill in the five values at the top of the SQL block. For `input_count`, use the rows that entered validation for that scoped month and both products. For `rejected_count`, use the rows validation rejected. For `duplicate_count`, use the rows removed during deduplication of accepted records. A clean batch satisfies **input = staged + rejected + duplicates**.
3. Run the worksheet in its own session while other writers are idle. It uses a transaction for the merge and audit insert. A previously committed attempt is skipped. Missing inputs, empty staging, duplicate staged IDs, a count mismatch, or a SQL error stop the write. The transaction rolls back when a check fails after it begins.
4. Read the returned insert and update counts or use the first query in file 08 to find the audit row. An update may be a last-seen-only refresh. The script captures the current merge query ID through `SQLID`, so no historic query ID has to be copied.

The daily API merge lives in `cfpb_merge_audit`. Its audit includes the product and requested date range so the coverage view can advance. The manual worksheet records the source as CSV and leaves those API coverage fields empty.

### [07 — Repeat the overlap exercise in test tables](07_overlap_test.sql)

Create the two mirrors once. For a new replay, use complaint IDs that do not already exist in the curated test table. Stage two small batches from Databricks using the test staging table. Use the first batch to insert two complaints. In batch two, pass one new complaint, one unchanged row, and one changed row with a recalculated hash. Confirm the new row is inserted, the changed hash is stored, and the unchanged row keeps its hash while its last-seen timestamp advances. The test SQL writes only to tables whose names end in `_TEST`.

### [08 — Review the live data](08_review_checks.sql)

- **Batch audit** answers which attempts committed and what Snowflake inserted or updated.
- **UTC spot-check** repeats the January 5–11 checking/savings comparison. The project originally got 1,878 with session-dependent dates and 1,865 when anchoring both boundaries to UTC. The UTC result matched Databricks at the time. Counts may change as source records are revised.
- **Calendar and baseline** show the most recent covered Mondays and the weeks mature enough to compare.
- **Report pointer and evidence** identify the current report and list any flagged groups whose evidence counts fail to reconcile. An empty mismatch result is meaningful once the pointer has one published ID and its snapshots exist.
- **Dashboard numbers** check the Oct 5 credit-card payment-difficulty example. For a specific saved `report.json`, compare its report ID with the Snowflake ID to make sure both sides use the same snapshot.

## Where the original worksheets went

| Original worksheet | Where to find its current logic |
| --- | --- |
| `01_Sec_6.sql`, `02_Sec_6.sql`, `03_Sec_6.sql` | Foundation, table setup, and access in 01, 02, and 05. |
| `04_Sec_6.sql`, `04.01_Sec_6.sql`, `07_Sec_7(last_curated.complaint).sql` | The current daily API logic is in the Databricks merge/audit notebook. The reusable CSV equivalent is in file 06. |
| `05_Sec_7.sql`, `06_Sec_7.sql` | Overlap test and UTC reconciliation in 07 and 08. |
| `08_Section_8_Q1.sql`, `09_Section_9_Dynamic_calendar_after 47.sql` | The final reporting views and snapshot setup in 03 and 04, access in 05, checks in 08. The fixed 47-week calendar and the original `report-001` seed are superseded by the coverage calendar and publisher. |
| `10_Section_10.sql` | Evidence columns in 04, exporter identity and access in 05, dashboard check in 08. |

The public key examples in file 05 are placeholders. Keep the Databricks private key in the existing Key Vault-backed secret scope and the exporter private key in its local or deployment secret store. Register only each matching public key on its Snowflake user.

## Reference

- [Snowflake view definitions and preserving grants](https://docs.snowflake.com/en/sql-reference/sql/create-view)
- [Snowflake timestamps and date types](https://docs.snowflake.com/en/sql-reference/data-types-datetime)
- [Snowflake MERGE](https://docs.snowflake.com/en/sql-reference/sql/merge)
- [Snowflake Scripting query IDs](https://docs.snowflake.com/en/developer-guide/snowflake-scripting/query-id)
- [Snowflake key-pair authentication](https://docs.snowflake.com/en/user-guide/key-pair-auth)
