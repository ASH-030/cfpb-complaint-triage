-- OPTIONAL. Replay the Section 7 overlap exercise on test tables only.
-- Step 1: Create the two mirrors. Run as the test table owner on an existing build.
USE ROLE SYSADMIN;
USE WAREHOUSE CFPB_WH;

CREATE TABLE IF NOT EXISTS CFPB_TRIAGE.STAGING.COMPLAINTS_STAGE_TEST
    LIKE CFPB_TRIAGE.STAGING.COMPLAINTS_STAGE;

CREATE TABLE IF NOT EXISTS CFPB_TRIAGE.CURATED.COMPLAINTS_TEST
    LIKE CFPB_TRIAGE.CURATED.COMPLAINTS;

ALTER TABLE CFPB_TRIAGE.CURATED.COMPLAINTS_TEST
    ADD COLUMN IF NOT EXISTS FIRST_SEEN_SOURCE VARCHAR;

GRANT SELECT, INSERT ON TABLE CFPB_TRIAGE.STAGING.COMPLAINTS_STAGE_TEST TO ROLE CFPB_LOADER;

-- Step 2: From Databricks, stage two small batches into COMPLAINTS_STAGE_TEST.
-- Put two IDs in the first batch. In the second, include one new ID, one
-- unchanged ID and one changed ID. Regenerate the hash for that changed row.
--
-- Step 3: Uncomment the block below. Fill in the first batch and attempt IDs,
-- then run through the SELECT. Repeat for the second batch and attempt IDs.
-- The first MERGE should insert 2 rows. The second should insert 1 and update 2.
-- Each attempt should have at most one source row per complaint ID.
/*
SET test_batch_id = '<TEST_BATCH_ID>';
SET test_attempt_id = '<TEST_ATTEMPT_ID>';

SELECT complaint_id, COUNT(*) AS staged_rows
FROM CFPB_TRIAGE.STAGING.COMPLAINTS_STAGE_TEST
WHERE batch_id = $test_batch_id AND attempt_id = $test_attempt_id
GROUP BY complaint_id
ORDER BY complaint_id;

MERGE INTO CFPB_TRIAGE.CURATED.COMPLAINTS_TEST AS target
USING (
    SELECT
        -- Keep the complaint fields and hash. The run IDs are only used below to filter.
        staged.* EXCLUDE (BATCH_ID, ATTEMPT_ID),
        -- Prepare the two timestamps used when a complaint is first inserted.
        CURRENT_TIMESTAMP(3) AS FIRST_SEEN_AT,
        CURRENT_TIMESTAMP(3) AS LAST_SEEN_AT,
        'api_daily' AS FIRST_SEEN_SOURCE
    FROM CFPB_TRIAGE.STAGING.COMPLAINTS_STAGE_TEST AS staged
    -- Read this attempt only. It should have one staged row per complaint ID.
    WHERE staged.BATCH_ID = $test_batch_id
      AND staged.ATTEMPT_ID = $test_attempt_id
) AS source
-- Match the same complaint by its ID.
ON target.COMPLAINT_ID = source.COMPLAINT_ID

-- If the complaint exists and its hash changed, copy the incoming values.
WHEN MATCHED AND target.ROW_HASH IS DISTINCT FROM source.ROW_HASH THEN
    UPDATE SET
        DATE_RECEIVED           = source.DATE_RECEIVED,
        PRODUCT                 = source.PRODUCT,
        SUB_PRODUCT             = source.SUB_PRODUCT,
        ISSUE                   = source.ISSUE,
        SUB_ISSUE               = source.SUB_ISSUE,
        COMPANY_PUBLIC_RESPONSE = source.COMPANY_PUBLIC_RESPONSE,
        COMPANY                 = source.COMPANY,
        STATE                   = source.STATE,
        ZIP_CODE                = source.ZIP_CODE,
        TAGS                    = source.TAGS,
        SUBMITTED_VIA           = source.SUBMITTED_VIA,
        DATE_SENT_TO_COMPANY    = source.DATE_SENT_TO_COMPANY,
        COMPANY_RESPONSE        = source.COMPANY_RESPONSE,
        TIMELY                  = source.TIMELY,
        ROW_HASH                = source.ROW_HASH,
        LAST_SEEN_AT            = source.LAST_SEEN_AT

-- If the details are the same, record when we saw the complaint again.
WHEN MATCHED THEN
    UPDATE SET LAST_SEEN_AT = source.LAST_SEEN_AT

-- If the ID is new, insert the full row using matching column names.
WHEN NOT MATCHED THEN
    INSERT ALL BY NAME;

SELECT c.complaint_id, c.row_hash, c.first_seen_at, c.last_seen_at
FROM CFPB_TRIAGE.CURATED.COMPLAINTS_TEST AS c
WHERE EXISTS (
    SELECT 1
    FROM CFPB_TRIAGE.STAGING.COMPLAINTS_STAGE_TEST AS s
    WHERE s.batch_id = $test_batch_id
      AND s.attempt_id = $test_attempt_id
      AND s.complaint_id = c.complaint_id
)
ORDER BY c.complaint_id;
*/
