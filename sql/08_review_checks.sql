-- Read-only queries. The roles below assume the original project setup.
USE ROLE SYSADMIN;
USE WAREHOUSE CFPB_WH;

-- 1. Inspect recent load attempts. A manual historical run has source_mode csv.
SELECT batch_id, attempt_id, source_mode, status, product, date_min, date_max,
       input_count, staged_count, rejected_count, duplicate_count,
       inserted_count, updated_count, started_at, finished_at
FROM CFPB_TRIAGE.STAGING.BATCH_AUDIT
ORDER BY finished_at DESC NULLS LAST
LIMIT 20;

-- 2. The UTC comparison from Section 7.05. January 12 is the next Monday,
-- so the exclusive end includes all of January 11.
SELECT COUNT(*) AS total_rows, COUNT(DISTINCT complaint_id) AS unique_ids
FROM CFPB_TRIAGE.CURATED.COMPLAINTS
WHERE product = 'Checking or savings account'
  AND date_received >= '2026-01-05 00:00:00 +0000'::TIMESTAMP_TZ
  AND date_received <  '2026-01-12 00:00:00 +0000'::TIMESTAMP_TZ;

-- 3. Follow the coverage calendar into the latest eligible baseline rows.
SELECT calendar_date
FROM CFPB_TRIAGE.REPORTING.COVERED_COMPLAINT_WEEKS
ORDER BY calendar_date DESC
LIMIT 12;

SELECT week_start_date, product, issue, total_complaints, baseline_weeks,
       baseline_4_complaints, timely_response_rate, baseline_4_timely_response_rate
FROM CFPB_TRIAGE.REPORTING.WEEKLY_COMPLAINT_BASELINES
ORDER BY week_start_date DESC, product, issue
LIMIT 20;

-- 4. Confirm the pointer has exactly one row before reading the snapshots.
SELECT report_batch_id FROM CFPB_TRIAGE.REPORTING.CURRENT_COMPLAINT_REPORT;

-- 5. An empty result means each flagged group has the expected number of
-- evidence rows and distinct complaint IDs for the current report.
SELECT q.week_start_date, q.product, q.issue, q.total_complaints AS expected_count,
       COUNT(e.complaint_id) AS evidence_rows,
       COUNT(DISTINCT e.complaint_id) AS distinct_complaint_ids
FROM CFPB_TRIAGE.REPORTING.COMPLAINT_QUEUE_SNAPSHOT AS q
JOIN CFPB_TRIAGE.REPORTING.CURRENT_COMPLAINT_REPORT AS p
    ON p.report_batch_id = q.report_batch_id
LEFT JOIN CFPB_TRIAGE.REPORTING.COMPLAINT_EVIDENCE_SNAPSHOT AS e
    ON q.report_batch_id = e.report_batch_id
   AND q.week_start_date = e.week_start_date
   AND q.product = e.product
   AND q.issue IS NOT DISTINCT FROM e.issue
GROUP BY q.week_start_date, q.product, q.issue, q.total_complaints
HAVING COUNT(e.complaint_id) <> q.total_complaints
    OR COUNT(DISTINCT e.complaint_id) <> q.total_complaints;

-- 6. Match the snapshot to report.json. For an older export, remove the
-- pointer JOIN and add AND q.report_batch_id = '<ID FROM REPORT.JSON>'.
SELECT q.report_batch_id, q.total_complaints AS observed,
       q.baseline_4_complaints AS expected,
       ROUND(100 * (q.total_complaints - q.baseline_4_complaints)
             / NULLIF(q.baseline_4_complaints, 0), 1) AS pct_above_expected
FROM CFPB_TRIAGE.REPORTING.COMPLAINT_QUEUE_SNAPSHOT AS q
JOIN CFPB_TRIAGE.REPORTING.CURRENT_COMPLAINT_REPORT AS p
    ON p.report_batch_id = q.report_batch_id
WHERE q.week_start_date = '2026-10-05'::DATE
  AND q.product = 'Credit card'
  AND q.issue = 'Struggling to pay your bill';
