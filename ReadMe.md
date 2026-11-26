**Python version tested: 3.14.5**

>The initial backfill covers published CFPB complaints received from October 1, 2025 through September 30, 2026 for Credit card and Checking or savings account. Later incremental runs use the same product filters and their own date windows.

# Architecture

![CFPB Consumer Complaint Triage Pipeline architecture](image-1.png)

## CFPB field map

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

Complaint IDs and ZIP codes are stored as text. Dates retain the precision available in the source. Missing values remain blank in Snowflake, and reporting treats a missing timely-response value as `Unknown`.

The public dashboard uses complaint ID, received date, product, issue, company, and timely-response status for its complaint drill-down. All 15 fields remain available in Snowflake.

[CFPB field definitions](https://cfpb.github.io/api/ccdb/fields.html) · [CFPB CSV header mapping](https://github.com/cfpb/ccdb5-api/blob/main/complaint_search/defaults.py#L57-L74)