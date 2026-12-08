# Project verification

## Verified

- [x] GitHub Pages serves the dashboard and its complaint report. [Open the dashboard](https://ash-030.github.io/cfpb-complaint-triage/)
- [x] A manual Azure Data Factory run started GitHub Actions, which exported the Snowflake report and published it. The report ID matched the live site's file. [View the successful run](https://github.com/ASH-030/cfpb-complaint-triage/actions/runs/47989777532)

## Further checks

- [ ] Confirm that the next scheduled **8 a.m. India Standard Time** run starts the full refresh. Compare the report ID in Snowflake with the one on the live site. [Live report](https://ash-030.github.io/cfpb-complaint-triage/report.json)
- [ ] Test the historical CSV notebook in a separate workspace with a small input. Compare its output with the stored historical data and confirm the covered dates for both products.
- [ ] Recreate the Azure resources from the guide in a test environment. Verify storage access, job permissions, and the scheduled trigger before starting it.
- [ ] Review what happens when a week of source data is missing. The baseline currently uses the four preceding weeks with complete coverage, which can span more than four calendar weeks.
