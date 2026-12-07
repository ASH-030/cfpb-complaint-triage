-- OPTIONAL. Run after Databricks has staged one historical CSV attempt.
-- Fill in all five NULLs with the IDs and counts for that attempt.
-- Run this block on its own, outside any open transaction.
USE ROLE SYSADMIN;
USE WAREHOUSE CFPB_WH;
ALTER SESSION SET TIMEZONE = 'UTC', ERROR_ON_NONDETERMINISTIC_MERGE = TRUE;

EXECUTE IMMEDIATE $$
DECLARE
    batch_id VARCHAR DEFAULT NULL;
    attempt_id VARCHAR DEFAULT NULL;
    input_count NUMBER DEFAULT NULL;
    rejected_count NUMBER DEFAULT NULL;
    duplicate_count NUMBER DEFAULT NULL;
    started_at TIMESTAMP_LTZ(3) DEFAULT CURRENT_TIMESTAMP(3);
    staged_count NUMBER;
    distinct_ids NUMBER;
    committed_attempts NUMBER;
    inserted_count NUMBER;
    updated_count NUMBER;
    merge_query_id VARCHAR;
    missing_inputs EXCEPTION (-20001, 'Fill in both IDs and all three Databricks counts.');
    invalid_staging EXCEPTION (-20002, 'Check staging, unique complaint IDs, and Databricks counts.');
    invalid_merge_counts EXCEPTION (-20003, 'MERGE counts do not match the staged row count.');
BEGIN
    IF (COALESCE(TRIM(batch_id), '') = '' OR COALESCE(TRIM(attempt_id), '') = ''
        OR input_count IS NULL OR rejected_count IS NULL OR duplicate_count IS NULL
        OR LEAST(input_count, rejected_count, duplicate_count) < 0) THEN
        RAISE missing_inputs;
    END IF;

    BEGIN TRANSACTION;
    BEGIN
        -- Use table aliases so the filters compare columns against bound values.
        SELECT COUNT(*) INTO :committed_attempts
        FROM CFPB_TRIAGE.STAGING.BATCH_AUDIT AS a
        WHERE a.batch_id = :batch_id AND a.attempt_id = :attempt_id
          AND a.status = 'COMMITTED';

        IF (committed_attempts > 0) THEN
            ROLLBACK;
            RETURN 'This attempt was already committed.';
        END IF;

        SELECT COUNT(*), COUNT(DISTINCT s.complaint_id) INTO :staged_count, :distinct_ids
        FROM CFPB_TRIAGE.STAGING.COMPLAINTS_STAGE AS s
        WHERE s.batch_id = :batch_id AND s.attempt_id = :attempt_id;

        IF (staged_count = 0 OR staged_count <> distinct_ids
            OR staged_count + rejected_count + duplicate_count <> input_count) THEN
            RAISE invalid_staging;
        END IF;

        -- Match by ID. A changed hash replaces business fields. An unchanged
        -- row advances LAST_SEEN_AT. FIRST_SEEN fields stay as originally set.
        MERGE INTO CFPB_TRIAGE.CURATED.COMPLAINTS AS target
        USING (
            SELECT
                -- Keep the complaint fields and hash. The run IDs are only used below to filter.
                staged.* EXCLUDE (BATCH_ID, ATTEMPT_ID),
                -- Use one timestamp for the entire batch.
                :started_at AS FIRST_SEEN_AT,
                :started_at AS LAST_SEEN_AT,
                'csv' AS FIRST_SEEN_SOURCE
            FROM CFPB_TRIAGE.STAGING.COMPLAINTS_STAGE AS staged
            -- Read this attempt only. It should have one staged row per complaint ID.
            WHERE staged.BATCH_ID = :batch_id
              AND staged.ATTEMPT_ID = :attempt_id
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
        merge_query_id := SQLID;

        -- MERGE has INSERT and UPDATE clauses, so its result has two counts.
        SELECT $1, $2 INTO :inserted_count, :updated_count
        FROM TABLE(RESULT_SCAN(:merge_query_id));

        IF (inserted_count + updated_count <> staged_count) THEN
            RAISE invalid_merge_counts;
        END IF;

        INSERT INTO CFPB_TRIAGE.STAGING.BATCH_AUDIT (
            BATCH_ID, ATTEMPT_ID, SOURCE_MODE, STATUS, INPUT_COUNT,
            STAGED_COUNT, REJECTED_COUNT, DUPLICATE_COUNT, INSERTED_COUNT,
            UPDATED_COUNT, STARTED_AT, FINISHED_AT
        )
        VALUES (
            :batch_id, :attempt_id, 'csv', 'COMMITTED', :input_count,
            :staged_count, :rejected_count, :duplicate_count, :inserted_count,
            :updated_count, :started_at, CURRENT_TIMESTAMP(3)
        );

        COMMIT;
        RETURN OBJECT_CONSTRUCT('batch_id', batch_id, 'attempt_id', attempt_id,
                                'inserted', inserted_count, 'updated', updated_count);
    EXCEPTION
        WHEN OTHER THEN
            ROLLBACK;
            RAISE;
    END;
END;
$$;
