-- Run as the reporting object owner (SYSADMIN for a fresh project setup).
USE ROLE SYSADMIN;

-- One row per UTC Monday, product and issue. Timely rate uses only Yes/No.
CREATE OR REPLACE VIEW CFPB_TRIAGE.REPORTING.WEEKLY_COMPLAINT_METRICS COPY GRANTS AS

WITH received_weeks AS (
    SELECT *,
        CONVERT_TIMEZONE('UTC', date_received)::DATE AS received_date_utc,
        DATEADD(DAY, 1 - DAYOFWEEKISO(received_date_utc), received_date_utc) AS week_start_date
    FROM CFPB_TRIAGE.CURATED.COMPLAINTS
),
weekly_maturity AS (
    SELECT *,
        CASE
            WHEN CONVERT_TIMEZONE('UTC', CURRENT_TIMESTAMP())::DATE
                 >= DATEADD(DAY, 7 + 28, week_start_date)
            THEN TRUE
            ELSE FALSE
        END AS is_mature
    FROM received_weeks
)

SELECT
    week_start_date,
    product,
    issue,
    is_mature,
    COUNT(*) AS total_complaints,
    SUM(CASE WHEN timely IN ('Yes', 'No') THEN 1 ELSE 0 END) AS known_responses,
    SUM(CASE WHEN timely = 'Yes' THEN 1 ELSE 0 END) AS timely_responses,
    SUM(CASE WHEN timely = 'Yes' THEN 1 ELSE 0 END)
        / NULLIF(SUM(CASE WHEN timely IN ('Yes', 'No') THEN 1 ELSE 0 END), 0)
        AS timely_response_rate
FROM weekly_maturity
GROUP BY week_start_date, product, issue, is_mature;

-- A date counts as covered once per product, even if API windows overlap.
CREATE OR REPLACE VIEW CFPB_TRIAGE.REPORTING.COVERED_COMPLAINT_WEEKS COPY GRANTS AS
WITH coverage_windows AS (
    -- Verified coverage from this project's historical CSV backfill.
    -- On a rebuild, restore that history before publishing or adjust this window.
    SELECT
        column1 AS product,
        '2026-01-01'::DATE AS date_min,
        '2026-11-30'::DATE AS date_max
    FROM VALUES ('Credit card'), ('Checking or savings account')

    UNION ALL

    -- Each committed API batch adds its actual date range.
    SELECT product, date_min, date_max
    FROM CFPB_TRIAGE.STAGING.BATCH_AUDIT
    WHERE status = 'COMMITTED'
      AND source_mode = 'api'
      AND product IN ('Credit card', 'Checking or savings account')
      AND date_min <= date_max
),
covered_days AS (
    -- Expand each date range into days. Overlapping fetches count each day once.
    SELECT DISTINCT
        w.product,
        DATEADD(DAY, d.value::INTEGER, w.date_min) AS covered_date
    FROM coverage_windows AS w,
    LATERAL FLATTEN(
        INPUT => ARRAY_GENERATE_RANGE(0, DATEDIFF(DAY, w.date_min, w.date_max) + 1)
    ) AS d
),
covered_week_days AS (
    SELECT
        product,
        DATEADD(DAY, 1 - DAYOFWEEKISO(covered_date), covered_date) AS calendar_date
    FROM covered_days
)
SELECT calendar_date
FROM covered_week_days
GROUP BY calendar_date
HAVING COUNT_IF(product = 'Credit card') = 7
   AND COUNT_IF(product = 'Checking or savings account') = 7;


-- Compare each covered, mature week with the four preceding eligible weeks.

CREATE OR REPLACE VIEW CFPB_TRIAGE.REPORTING.WEEKLY_COMPLAINT_BASELINES
COPY GRANTS AS
WITH calendar_table AS (
    SELECT calendar_date
    FROM CFPB_TRIAGE.REPORTING.COVERED_COMPLAINT_WEEKS
),
product_issues AS (
    SELECT DISTINCT product, issue
    FROM CFPB_TRIAGE.REPORTING.WEEKLY_COMPLAINT_METRICS
),
base_t AS (
    SELECT calendar_date, product, issue
    FROM calendar_table
    CROSS JOIN product_issues
),
baseline_calc AS (
    SELECT
        t.calendar_date AS week_start_date,
        t.product,
        t.issue,
        c.is_mature,
        COALESCE(c.total_complaints, 0) AS total_complaints,
        COALESCE(c.known_responses, 0) AS known_responses,
        COALESCE(c.timely_responses, 0) AS timely_responses,
        c.timely_response_rate,

        COUNT(*) OVER (
            PARTITION BY t.product, t.issue
            ORDER BY t.calendar_date
            ROWS BETWEEN 4 PRECEDING AND 1 PRECEDING
        ) AS baseline_weeks,

        AVG(COALESCE(c.total_complaints, 0)) OVER (
            PARTITION BY t.product, t.issue
            ORDER BY t.calendar_date
            ROWS BETWEEN 4 PRECEDING AND 1 PRECEDING
        ) AS prior_average,

        SUM(COALESCE(c.timely_responses, 0)) OVER (
            PARTITION BY t.product, t.issue
            ORDER BY t.calendar_date
            ROWS BETWEEN 4 PRECEDING AND 1 PRECEDING
        ) AS prior_timely_responses,

        SUM(COALESCE(c.known_responses, 0)) OVER (
            PARTITION BY t.product, t.issue
            ORDER BY t.calendar_date
            ROWS BETWEEN 4 PRECEDING AND 1 PRECEDING
        ) AS prior_known_responses

    FROM base_t AS t
    LEFT JOIN CFPB_TRIAGE.REPORTING.WEEKLY_COMPLAINT_METRICS AS c
        ON t.calendar_date = c.week_start_date
        AND t.product = c.product
        AND t.issue IS NOT DISTINCT FROM c.issue

    -- A covered week becomes eligible 28 days after it ends.
    WHERE CONVERT_TIMEZONE('UTC', CURRENT_TIMESTAMP())::DATE
        >= DATEADD(DAY, 7 + 28, t.calendar_date)
)
SELECT
    * EXCLUDE (prior_average, prior_timely_responses, prior_known_responses),
    CASE
        WHEN baseline_weeks = 4 THEN prior_average
    END AS baseline_4_complaints,
    CASE
        WHEN baseline_weeks = 4
        THEN prior_timely_responses / NULLIF(prior_known_responses, 0)
    END AS baseline_4_timely_response_rate
FROM baseline_calc;

-- Drill-down rows for the flags. The notebook adds company and response
-- from CURATED.COMPLAINTS when writing the evidence snapshot.
CREATE OR REPLACE VIEW CFPB_TRIAGE.REPORTING.WEEKLY_COMPLAINT_EVIDENCE COPY GRANTS AS
WITH flagged_weeks AS (
SELECT
    b.*,
    CASE
        WHEN total_complaints >= 20
         AND baseline_4_complaints > 0
         AND total_complaints >= baseline_4_complaints * 1.5
        THEN TRUE
        ELSE FALSE
    END AS is_volume_spike,
    CASE
        WHEN known_responses >= 20
         AND timely_response_rate <= baseline_4_timely_response_rate - 0.10
        THEN TRUE
        ELSE FALSE
    END AS is_timely_response_drop
FROM CFPB_TRIAGE.REPORTING.WEEKLY_COMPLAINT_BASELINES AS b
)

SELECT
    flagged_weeks.*,
    c.complaint_id,
    c.date_received
FROM flagged_weeks
JOIN CFPB_TRIAGE.CURATED.COMPLAINTS AS c
    ON flagged_weeks.product = c.product
    AND flagged_weeks.issue IS NOT DISTINCT FROM c.issue
    AND CONVERT_TIMEZONE('UTC', c.date_received)::DATE >= flagged_weeks.week_start_date
    AND CONVERT_TIMEZONE('UTC', c.date_received)::DATE < DATEADD(DAY, 7, flagged_weeks.week_start_date)
WHERE flagged_weeks.is_volume_spike OR flagged_weeks.is_timely_response_drop;
