from getpass import getpass
from os import environ
from pathlib import Path

import snowflake.connector

import json
from datetime import date, datetime, timezone
from decimal import Decimal

from snowflake.connector import DictCursor

default_key_path = Path.home() / ".snowflake" / "cfpb-exporter" / "exporter_key.p8"
key_path = Path(environ.get("SNOWFLAKE_PRIVATE_KEY_FILE", str(default_key_path))).expanduser()
key_passphrase = environ.get("SNOWFLAKE_PRIVATE_KEY_PASSPHRASE")
if key_passphrase is None:
    key_passphrase = getpass("Exporter key passphrase: ")

connection = snowflake.connector.connect(
    account=environ["SNOWFLAKE_ACCOUNT"],
    user="CFPB_DASHBOARD_EXPORTER",
    role="CFPB_PUBLISHER",
    authenticator="SNOWFLAKE_JWT",
    private_key_file=str(key_path),
    private_key_password=key_passphrase,
    warehouse="CFPB_WH",
    database="CFPB_TRIAGE",
    schema="REPORTING",
)

print("Connected to Snowflake.")




# These fields are shared by the queue and the trend charts.
weekly_columns = """
    week_start_date, product, issue, is_mature,
    total_complaints, known_responses, timely_responses, timely_response_rate
"""

queries = {
    "queue": f"""
        SELECT {weekly_columns},
            baseline_weeks, baseline_4_complaints,
            baseline_4_timely_response_rate,
            is_volume_spike, is_timely_response_drop
        FROM CFPB_TRIAGE.REPORTING.COMPLAINT_QUEUE_SNAPSHOT
        WHERE report_batch_id = %s
        ORDER BY week_start_date DESC, product, issue
    """,
    "trends": f"""
        SELECT {weekly_columns}
        FROM CFPB_TRIAGE.REPORTING.COMPLAINT_TREND_SNAPSHOT
        WHERE report_batch_id = %s
        ORDER BY week_start_date, product, issue
    """,
    # Optional fields stay empty for reports created before the evidence columns existed.
    "evidence": """
        SELECT week_start_date, product, issue,
            CAST(complaint_id AS VARCHAR) AS complaint_id,
            date_received,
            GET(OBJECT_CONSTRUCT(e.*), 'COMPANY')::VARCHAR AS company,
            GET(OBJECT_CONSTRUCT(e.*), 'COMPANY_RESPONSE')::VARCHAR AS company_response
        FROM CFPB_TRIAGE.REPORTING.COMPLAINT_EVIDENCE_SNAPSHOT AS e
        WHERE report_batch_id = %s
        ORDER BY week_start_date, product, issue, complaint_id
    """,
}


def to_json_value(value):
    """Convert Snowflake dates, timestamps, and decimals for JSON."""
    if isinstance(value, datetime):
        return value.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
    if isinstance(value, date):
        return value.isoformat()
    if isinstance(value, Decimal):
        return float(value)
    raise TypeError(f"Cannot export {type(value).__name__} to JSON")


with connection:
    # DictCursor returns rows with column names, which become JSON keys.
    with connection.cursor(DictCursor) as cursor:
        cursor.execute("""
            SELECT report_batch_id
            FROM CFPB_TRIAGE.REPORTING.CURRENT_COMPLAINT_REPORT
        """)
        current_rows = cursor.fetchall()

        if len(current_rows) != 1 or not current_rows[0]["REPORT_BATCH_ID"]:
            raise RuntimeError("Expected exactly one current report ID.")

        report_batch_id = current_rows[0]["REPORT_BATCH_ID"]
        report = {}

        # Pass the same ID into the %s placeholder for all three queries.
        for section, query in queries.items():
            cursor.execute(query, (report_batch_id,))
            report[section] = [
                {column.lower(): value for column, value in row.items()}
                for row in cursor.fetchall()
            ]

report["meta"] = {
    "report_batch_id": report_batch_id,
    "exported_at_utc": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
}

def week_key(row):
    # This combination links a flag to its trend and complaint rows.
    return row["week_start_date"], row["product"], row["issue"]


# Look up each trend row by week, product, and issue.
trends_by_week = {week_key(row): row for row in report["trends"]}
if len(trends_by_week) != len(report["trends"]):
    raise ValueError("The report contains duplicate weekly trend rows.")

# Collect the complaint IDs behind each flag.
evidence_by_week = {}
for row in report["evidence"]:
    evidence_by_week.setdefault(week_key(row), []).append(row["complaint_id"])

# Check that each flag agrees with its trend and evidence.
for flag in report["queue"]:
    key = week_key(flag)
    expected_count = flag["total_complaints"]
    trend = trends_by_week.get(key)

    if trend is None or trend["total_complaints"] != expected_count:
        raise ValueError(f"Trend count does not match the flag for {key}.")

    complaint_ids = evidence_by_week.get(key, [])
    if len(complaint_ids) != expected_count or len(set(complaint_ids)) != expected_count:
        raise ValueError(f"Expected {expected_count} unique complaint IDs for {key}.")

# Check the file size before replacing the last good report.
max_report_bytes = 5 * 1024 * 1024  # Starting limit: 5 MiB
report_bytes = json.dumps(report, default=to_json_value, indent=2).encode("utf-8")

if len(report_bytes) > max_report_bytes:
    raise ValueError("The report exceeds the configured 5 MiB export limit.")

output_path = Path(__file__).with_name("report.json")
temp_path = output_path.with_suffix(".json.tmp")
temp_path.write_bytes(report_bytes)
temp_path.replace(output_path)

print(f"Exported report {report_batch_id} to {output_path.resolve()}")
for section in queries:
    print(f"{section}: {len(report[section])} rows")

