# Databricks notebook source
# Historical backfill. Run one calendar month at a time.
# The final cell stages rows only when write_to_snowflake is set to true.

from datetime import date
from uuid import uuid4

from pyspark.sql import functions as F

spark.conf.set("spark.sql.session.timeZone", "UTC")
dbutils.widgets.text("csv_path", "")
dbutils.widgets.text("month", "2026-01")
dbutils.widgets.text("snowflake_account", "")
dbutils.widgets.dropdown("write_to_snowflake", "false", ["false", "true"])

csv_path = dbutils.widgets.get("csv_path").strip()
month = dbutils.widgets.get("month").strip()
if not csv_path.startswith("abfss://") or not csv_path.lower().endswith(".csv"):
    raise ValueError("Enter the Azure storage path to the extracted complaints.csv.")
if len(month) != 7:
    raise ValueError("Enter the month as YYYY-MM.")

start_date = date.fromisoformat(f"{month}-01")
if start_date.month == 12:
    end_date = date(start_date.year + 1, 1, 1)
else:
    end_date = date(start_date.year, start_date.month + 1, 1)

# COMMAND ----------

# Read every field as text first so IDs and ZIP codes retain leading zeros.
# The mapping order matches the API notebook and therefore its hash input.
rename_map = {
    "Date received": "date_received",
    "Product": "product",
    "Sub-product": "sub_product",
    "Issue": "issue",
    "Sub-issue": "sub_issue",
    "Company public response": "company_public_response",
    "Company": "company",
    "State": "state",
    "ZIP code": "zip_code",
    "Tags": "tags",
    "Submitted via": "submitted_via",
    "Date sent to company": "date_sent_to_company",
    "Company response to consumer": "company_response",
    "Timely response?": "timely",
    "Complaint ID": "complaint_id",
}

csv_df = (
    spark.read.option("header", True)
    .option("multiLine", True)
    .option("escape", '"')
    .option("mode", "FAILFAST")
    .csv(csv_path)
)
missing_headers = [name for name in rename_map if name not in csv_df.columns]
if missing_headers:
    raise ValueError(f"CSV is missing expected columns: {missing_headers}")

renamed_df = csv_df.select(*(F.col(name).alias(alias) for name, alias in rename_map.items()))
products = ["Credit card", "Checking or savings account"]
scoped_df = renamed_df.filter(F.col("product").isin(products)).withColumns({
    "date_received": F.expr("try_cast(date_received AS TIMESTAMP)"),
    "date_sent_to_company": F.expr("try_cast(date_sent_to_company AS TIMESTAMP)"),
})

# Undated rows cannot be assigned to this or any other month.
undated_count = scoped_df.filter(F.col("date_received").isNull()).count()
month_df = scoped_df.filter(
    (F.col("date_received") >= F.lit(start_date).cast("timestamp"))
    & (F.col("date_received") < F.lit(end_date).cast("timestamp"))
)
timely = F.lower(F.trim(F.col("timely")))
month_df = month_df.withColumn(
    "timely", F.when(timely == "yes", "Yes").when(timely == "no", "No").otherwise("Unknown")
)

# COMMAND ----------

missing_id = F.col("complaint_id").isNull() | (F.trim(F.col("complaint_id")) == "")
input_count = month_df.count()
rejected_count = month_df.filter(missing_id).count()
valid_df = month_df.filter(~missing_id)
detail_fields = [name for name in rename_map.values() if name != "complaint_id"]

# Match the API notebook's field order, UTC Spark session and SHA-256 hash.
hashed_df = valid_df.withColumn("row_hash", F.sha2(F.to_json(F.struct(*detail_fields)), 256))
dedup_df = hashed_df.dropDuplicates(["complaint_id", "row_hash"])
staged_count = dedup_df.count()
duplicate_count = input_count - rejected_count - staged_count

if dedup_df.select("complaint_id").distinct().count() != staged_count:
    raise RuntimeError("Different rows share a complaint ID. Review those rows before staging.")

print({
    "month": month,
    "input_count": input_count,
    "rejected_count": rejected_count,
    "duplicate_count": duplicate_count,
    "rows_ready_to_stage": staged_count,
    "undated_rows_across_both_products": undated_count,
})

# COMMAND ----------

if dbutils.widgets.get("write_to_snowflake") == "true":
    account = dbutils.widgets.get("snowflake_account").strip()
    if not account:
        raise ValueError("Enter the Snowflake account identifier, such as ORGANIZATION-ACCOUNT.")
    if staged_count == 0:
        raise RuntimeError("There are no rows to stage for this month.")
    if undated_count:
        raise RuntimeError("Review the malformed received dates before staging this CSV.")

    batch_id = f"historical-{month}"
    attempt_id = uuid4().hex
    stage_df = dedup_df.select(*rename_map.values(), "row_hash").withColumns({
        "batch_id": F.lit(batch_id),
        "attempt_id": F.lit(attempt_id),
    })

    snowflake_options = {
        "sfURL": f"{account}.snowflakecomputing.com",
        "sfUser": "CFPB_DATABRICKS",
        "sfRole": "CFPB_LOADER",
        "sfWarehouse": "CFPB_WH",
        "sfDatabase": "CFPB_TRIAGE",
        "sfSchema": "STAGING",
        "pem_private_key": dbutils.secrets.get("cfpb-secrets", "snowflake-private-key"),
    }
    write_options = snowflake_options.copy()
    write_options["host"] = write_options.pop("sfURL")
    write_options["sfauthenticator"] = "snowflake_jwt"

    (
        stage_df.write.format("snowflake")
        .options(**write_options)
        .option("dbtable", "COMPLAINTS_STAGE")
        .option("column_mapping", "name")
        .option("usestagingtable", "false")
        .mode("append")
        .save()
    )

    check_sql = f"""
        SELECT COUNT(*) AS STAGED_ROWS, COUNT(DISTINCT COMPLAINT_ID) AS UNIQUE_IDS
        FROM CFPB_TRIAGE.STAGING.COMPLAINTS_STAGE
        WHERE BATCH_ID = '{batch_id}' AND ATTEMPT_ID = '{attempt_id}'
    """
    counts = spark.read.format("snowflake").options(**snowflake_options).option("query", check_sql).load().first()
    if counts["STAGED_ROWS"] != staged_count or counts["UNIQUE_IDS"] != staged_count:
        raise RuntimeError(f"Snowflake row counts do not match for {batch_id}/{attempt_id}.")

    print({
        "batch_id": batch_id,
        "attempt_id": attempt_id,
        "input_count": input_count,
        "rejected_count": rejected_count,
        "duplicate_count": duplicate_count,
        "staged_count": staged_count,
    })
    print("Run sql/06_manual_historical_merge.sql with these IDs and counts.")
else:
    print("Review the counts above before you enable the staging write.")
