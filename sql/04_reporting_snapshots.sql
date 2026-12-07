-- Create empty report storage with the same column shapes used by the views.
-- WHERE FALSE takes the schema from each SELECT without copying data.
USE ROLE SYSADMIN;
USE WAREHOUSE CFPB_WH;

CREATE TABLE IF NOT EXISTS CFPB_TRIAGE.REPORTING.COMPLAINT_QUEUE_SNAPSHOT AS
SELECT
    NULL::VARCHAR AS report_batch_id,
    b.*,
    FALSE AS is_volume_spike,
    FALSE AS is_timely_response_drop
FROM CFPB_TRIAGE.REPORTING.WEEKLY_COMPLAINT_BASELINES AS b
WHERE FALSE;

CREATE TABLE IF NOT EXISTS CFPB_TRIAGE.REPORTING.COMPLAINT_TREND_SNAPSHOT AS
SELECT NULL::VARCHAR AS report_batch_id, w.*
FROM CFPB_TRIAGE.REPORTING.WEEKLY_COMPLAINT_METRICS AS w
WHERE FALSE;

CREATE TABLE IF NOT EXISTS CFPB_TRIAGE.REPORTING.COMPLAINT_EVIDENCE_SNAPSHOT AS
SELECT
    NULL::VARCHAR AS report_batch_id,
    week_start_date,
    product,
    issue,
    complaint_id,
    date_received,
    NULL::VARCHAR AS company,
    NULL::VARCHAR AS company_response
FROM CFPB_TRIAGE.REPORTING.WEEKLY_COMPLAINT_EVIDENCE
WHERE FALSE;

-- Upgrade pre-existing evidence tables from the first dashboard worksheet.
ALTER TABLE CFPB_TRIAGE.REPORTING.COMPLAINT_EVIDENCE_SNAPSHOT
    ADD COLUMN IF NOT EXISTS COMPANY VARCHAR;
ALTER TABLE CFPB_TRIAGE.REPORTING.COMPLAINT_EVIDENCE_SNAPSHOT
    ADD COLUMN IF NOT EXISTS COMPANY_RESPONSE VARCHAR;

-- Seed one pointer row for a fresh build. The publishing notebook replaces
-- this value after it writes and validates all three snapshots. Keep an
-- existing pointer untouched when rerunning setup.
CREATE TABLE IF NOT EXISTS CFPB_TRIAGE.REPORTING.CURRENT_COMPLAINT_REPORT AS
SELECT 'unpublished'::VARCHAR AS report_batch_id;
