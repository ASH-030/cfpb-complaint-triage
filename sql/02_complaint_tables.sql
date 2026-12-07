-- Create the tables the Databricks transform and merge/audit notebooks expect.
USE ROLE SYSADMIN;

-- Staging stores one row per complaint per batch attempt. A complaint can
-- appear in several batches. IDs and ZIP codes are text to preserve zeros.
CREATE TABLE IF NOT EXISTS CFPB_TRIAGE.STAGING.COMPLAINTS_STAGE (
    DATE_RECEIVED           TIMESTAMP_LTZ(3) NOT NULL,
    PRODUCT                 VARCHAR NOT NULL,
    SUB_PRODUCT             VARCHAR,
    ISSUE                   VARCHAR,
    SUB_ISSUE               VARCHAR,
    COMPANY_PUBLIC_RESPONSE VARCHAR,
    COMPANY                 VARCHAR,
    STATE                   VARCHAR,
    ZIP_CODE                VARCHAR,
    TAGS                    VARCHAR,
    SUBMITTED_VIA           VARCHAR,
    DATE_SENT_TO_COMPANY    TIMESTAMP_LTZ(3),
    COMPANY_RESPONSE        VARCHAR,
    TIMELY                  VARCHAR(7) NOT NULL,
    COMPLAINT_ID            VARCHAR NOT NULL,
    ROW_HASH                VARCHAR(64) NOT NULL,
    BATCH_ID                VARCHAR NOT NULL,
    ATTEMPT_ID              VARCHAR NOT NULL,
    PRIMARY KEY (BATCH_ID, ATTEMPT_ID, COMPLAINT_ID)
);

-- the objective of curated schema was to have objects with one row per complaint id, that's what the complaints table will contain, the columns used to engineer this, like batch_id, attemp_id, would be gone, and timestamps columns remain

CREATE TABLE IF NOT EXISTS CFPB_TRIAGE.CURATED.COMPLAINTS (
    DATE_RECEIVED           TIMESTAMP_LTZ(3) NOT NULL,
    PRODUCT                 VARCHAR NOT NULL,
    SUB_PRODUCT             VARCHAR,
    ISSUE                   VARCHAR,
    SUB_ISSUE               VARCHAR,
    COMPANY_PUBLIC_RESPONSE VARCHAR,
    COMPANY                 VARCHAR,
    STATE                   VARCHAR,
    ZIP_CODE                VARCHAR,
    TAGS                    VARCHAR,
    SUBMITTED_VIA           VARCHAR,
    DATE_SENT_TO_COMPANY    TIMESTAMP_LTZ(3),
    COMPANY_RESPONSE        VARCHAR,
    TIMELY                  VARCHAR(7) NOT NULL,
    COMPLAINT_ID            VARCHAR NOT NULL,
    ROW_HASH                VARCHAR(64) NOT NULL,
    FIRST_SEEN_SOURCE       VARCHAR,
    FIRST_SEEN_AT           TIMESTAMP_LTZ(3) NOT NULL,
    LAST_SEEN_AT            TIMESTAMP_LTZ(3) NOT NULL,
    PRIMARY KEY (COMPLAINT_ID)
);

CREATE TABLE IF NOT EXISTS CFPB_TRIAGE.STAGING.BATCH_AUDIT (
    BATCH_ID        VARCHAR NOT NULL,
    ATTEMPT_ID      VARCHAR NOT NULL,
    SOURCE_MODE     VARCHAR NOT NULL,
    STATUS          VARCHAR NOT NULL,
    INPUT_COUNT     NUMBER,
    STAGED_COUNT    NUMBER,
    REJECTED_COUNT  NUMBER,
    DUPLICATE_COUNT NUMBER,
    INSERTED_COUNT  NUMBER,
    UPDATED_COUNT   NUMBER,
    STARTED_AT      TIMESTAMP_LTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    FINISHED_AT     TIMESTAMP_LTZ(3),
    PRODUCT         VARCHAR,
    DATE_MIN        DATE,
    DATE_MAX        DATE,
    PRIMARY KEY (BATCH_ID, ATTEMPT_ID)
);

-- Upgrade tables that were created earlier in the project. Existing source
-- values and audit rows remain intact. Older rows can have NULL in these fields.
ALTER TABLE CFPB_TRIAGE.CURATED.COMPLAINTS
    ADD COLUMN IF NOT EXISTS FIRST_SEEN_SOURCE VARCHAR;
ALTER TABLE CFPB_TRIAGE.STAGING.BATCH_AUDIT
    ADD COLUMN IF NOT EXISTS PRODUCT VARCHAR;
ALTER TABLE CFPB_TRIAGE.STAGING.BATCH_AUDIT
    ADD COLUMN IF NOT EXISTS DATE_MIN DATE;
ALTER TABLE CFPB_TRIAGE.STAGING.BATCH_AUDIT
    ADD COLUMN IF NOT EXISTS DATE_MAX DATE;
