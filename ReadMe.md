# CFPB Complaint Triage

**A dashboard for deciding which consumer complaint trends deserve a closer look.** Track two products from the U.S. Consumer Financial Protection Bureau’s public data, compare each week with recent history, and drill down to the complaints behind a flag.

[Open the live dashboard](https://ash-030.github.io/cfpb-complaint-triage/) · [Try it locally](#try-it-locally) · [See how it works](#how-a-complaint-reaches-the-dashboard) · [Rebuild the project](docs/replicate.md)

## One case, from flag to evidence

In the week of **October 5, 2026**, the dashboard flagged **credit-card payment difficulty**.

| Observed | Expected from the prior four covered weeks | Above expected |
| :---: | :---: | :---: |
| **58 complaints** | **32 complaints** | **81.3%** |

Select the flag to see the weekly trend, then open the 58 complaint records that explain the count. The evidence panel shows the company, its response, and when the CFPB received the complaint. These figures matched the Snowflake snapshot for the [included report](dashboards/report.json).

That export contains **6 flagged groups**, **1,137 weekly trend rows**, and **360 complaint evidence rows**.

## Try it locally

Run this from the repository root, then open the local dashboard. The included report lets you explore the full drill-down with just Python and a browser. [Open the local dashboard](http://localhost:8000/)

```powershell
python -m http.server 8000 --directory dashboards
```

Choose a flagged week, switch between **Volume** and **Timely rate**, and scroll down to **Complaint evidence**. The dotted line marks recent weeks that are still provisional.

## How a complaint reaches the dashboard

![Architecture diagram showing CFPB data moving through Azure, Databricks, Snowflake, and the GitHub Pages dashboard](image-1.png)

| Stage | What happens |
| --- | --- |
| **Collect** | A historical CSV seeds the dataset. Each daily API run fetches seven complete UTC dates for **Credit card** and **Checking or savings account**. The overlapping window lets the pipeline pick up records published after an earlier fetch. |
| **Preserve and prepare** | Azure stores the original JSON pages. A manifest lists the files and counts for each run. Databricks reads those files, checks the complaint IDs, and stages the cleaned rows. |
| **Merge and measure** | Snowflake keeps the current row for each complaint ID. The merge and its audit record commit together. Weekly SQL views compare complaint volume and timely response rates against the prior four eligible weeks. |
| **Publish** | Azure Data Factory starts each day's work at **8 a.m. India Standard Time**. After both products finish, Snowflake saves the flags, trends, and complaint records together. GitHub Actions reads that report and updates the public dashboard. |

The public dashboard is live. In the December 8, 2026 test, Azure Data Factory started GitHub Actions, and the report published to the site matched the one exported from Snowflake. The next scheduled run is the final check that the full process starts on its own. [View the test run](https://github.com/ASH-030/cfpb-complaint-triage/actions/runs/47989777532)

## Explore the repository

| If you want to… | Start here |
| --- | --- |
| Build the pipeline from scratch | [Step-by-step replication guide](docs/replicate.md) |
| Follow a record through the notebooks | [API ingestion](ingestion/cfpb_raw_upload.ipynb), [transforms](transforms/), and [sample page and manifest](tests/fixtures/README.md) |
| Understand the SQL and reporting rules | [Snowflake walkthrough](sql/README.md) |
| Recreate the job dependencies and schedule | [Deployment guide](deployment/README.md) |
| See what the browser reads | [Dashboard files](dashboards/) |

<details>
<summary>CFPB source fields and data types</summary>

| What it means | API field | CSV header | Project type |
|---|---|---|---|
| When the CFPB received the complaint | `date_received` | Date received | Date/time |
| Financial product | `product` | Product | Text |
| Specific type of product | `sub_product` | Sub-product | Text |
| Issue reported by the consumer | `issue` | Issue | Text |
| More specific issue reported by the consumer | `sub_issue` | Sub-issue | Text |
| Public response selected by the company | `company_public_response` | Company public response | Text |
| Company named in the complaint | `company` | Company | Text |
| State reported for the complaint | `state` | State | Text |
| ZIP code reported for the complaint | `zip_code` | ZIP code | Text |
| Labels applied by the CFPB | `tags` | Tags | Text |
| Channel used to submit the complaint | `submitted_via` | Submitted via | Text |
| When the CFPB sent the complaint to the company | `date_sent_to_company` | Date sent to company | Date/time |
| How the company responded to the consumer | `company_response` | Company response to consumer | Text |
| Whether the company responded on time | `timely` | Timely response? | Yes / No / Unknown |
| Unique complaint identifier | `complaint_id` | Complaint ID | Text |

Complaint IDs and ZIP codes are stored as text. Dates retain the precision available in the source. Other missing values can remain blank in Snowflake. The transform maps a missing or unrecognized timely-response value to `Unknown`, which is excluded from the rate denominator.

The dashboard evidence shows complaint ID, received date, company, and company response for each selected product, issue, and week. All 15 fields remain available in Snowflake.

[CFPB field definitions](https://cfpb.github.io/api/ccdb/fields.html) · [CFPB CSV header mapping](https://github.com/cfpb/ccdb5-api/blob/main/complaint_search/defaults.py#L57-L74)

</details>
