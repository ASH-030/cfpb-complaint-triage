# Rebuild the CFPB complaint dashboard

The project helps a reviewer answer three questions. **What changed this week? How unusual was it? Which published complaints make up that change?** It tracks Credit card and Checking or savings account. Start with the local dashboard to see the finished result, then build the cloud pieces in order.

## 1. Open the dashboard using the included export

You need Python and a browser for this step. From the repository root, run:

```powershell
python -m http.server 8000 --directory dashboards
```

Open [the local dashboard](http://localhost:8000/). Select a case on the left. The cards show observed complaints and the average from prior weeks. Switch between volume and timely response in the chart, then scroll to the complaint evidence. The included `report.json` is a saved report, so this step works before you set up Azure or Snowflake. The interactive chart loads Plotly from a CDN and can fall back to a table.

## 2. Create Azure storage and connect Databricks

1. In Azure, create a resource group, a storage account with **hierarchical namespace** enabled, and a Unity Catalog-enabled Azure Databricks workspace. The hierarchical namespace gives the storage account the directory structure used by the notebooks. Create private containers named `raw` and `manifests`.
2. Create an **Access Connector for Azure Databricks** with a managed identity. A managed identity is an Azure account for a service. In the storage account's **Access control (IAM)**, assign **Storage Blob Data Contributor** to the connector's identity. The connector represents Databricks when it reads or writes files.
3. In Databricks **Catalog**, create a **storage credential** that points to the Access Connector. Create two **external locations** with that credential. An external location connects a cloud storage path with the identity that can access it. Use these URLs, replacing the account name.

   ```text
   abfss://raw@YOUR_STORAGE_ACCOUNT.dfs.core.windows.net/
   abfss://manifests@YOUR_STORAGE_ACCOUNT.dfs.core.windows.net/
   ```

4. Verify the locations can read and write. Give the identity that runs the jobs file access to these locations. The notebooks name the files they need directly, so file-event notifications are optional for this setup. During the original setup, file-event provisioning failed while the read/write checks passed.
5. In the workspace, make a folder such as `/Workspace/Shared/cfpb`. Import the [raw upload](../ingestion/cfpb_raw_upload.ipynb), [transform](../transforms/cfpb_transform.ipynb), [merge and audit](../transforms/cfpb_merge_audit.ipynb), and [report publishing](../transforms/cfpb_publish_report.ipynb) notebooks there. Replace `YOUR_STORAGE_ACCOUNT` in raw upload and `YOUR_SNOWFLAKE_ACCOUNT` in the three transform/publish notebooks. Use the Snowflake account identifier in organization–account form and leave the domain suffix in the Spark read configuration.

[Azure storage and Databricks setup](https://learn.microsoft.com/en-us/azure/databricks/getting-started/connect-to-azure-storage) · [External locations and file events](https://learn.microsoft.com/en-us/azure/databricks/connect/unity-catalog/cloud-storage/manage-external-locations#file-events)

## 3. Set up Snowflake and sign-in

1. In a Snowflake SQL worksheet, run files **01–05** in the order listed in the [Snowflake walkthrough](../sql/README.md). They create the warehouse, complaint tables, weekly views, report storage, and service users. The SQL guide explains each object and the role needed to manage it.
2. Generate separate RSA key pairs for `CFPB_DATABRICKS` and `CFPB_DASHBOARD_EXPORTER`. Set the matching public key on each Snowflake user using the commented examples in [05_runtime_access.sql](../sql/05_runtime_access.sql). The public key is the part Snowflake stores. The Databricks Python notebooks expect a readable, unencrypted PKCS#8 PEM private key from the secret store. You can use a passphrase-protected PKCS#8 key for the local exporter.
3. Create an Azure Key Vault using **Vault access policy** mode. Add the Databricks private key as a secret named `snowflake-private-key`. In your Databricks workspace, open `https://<workspace-host>#secrets/createScope` and create a Key Vault-backed scope called `cfpb-secrets`. Supply the vault's DNS name and Azure resource ID from its Overview or Properties. Give the job's run identity read access to the scope. Follow Microsoft's firewall guidance if using selected networks. Keep the exporter key on the machine that runs the exporter, outside the repository.
4. Use a Databricks serverless environment that can reach the CFPB, Azure storage, and Snowflake endpoints. Add `snowflake-connector-python` as an environment dependency for the merge/audit and publish notebooks. The transform and backfill use the Databricks Spark reader and writer.

[Snowflake key-pair setup](https://docs.snowflake.com/en/user-guide/key-pair-auth) · [Azure Key Vault-backed Databricks scopes](https://learn.microsoft.com/en-us/azure/databricks/security/secrets/workspace-secret-scopes)

## 4. Load historical data once

1. From the [CFPB download page](https://www.consumerfinance.gov/data-research/consumer-complaints/#get-data), download the CSV ZIP or a filtered CSV containing both products and all dates you intend to load. If using the ZIP, unzip it on your computer and upload the CSV under `raw/historical/`. You can reuse this uploaded file for each month. The raw API pages live under a separate `raw/api/` path.
2. Import [the historical backfill source](../transforms/cfpb_historical_backfill.py) into Databricks as a notebook. Set `csv_path` to `abfss://raw@YOUR_STORAGE_ACCOUNT.dfs.core.windows.net/historical/complaints.csv` and choose the month. Leave `write_to_snowflake` at `false` for the first run and review the counts. The notebook keeps the same 15 complaint fields as the API transform, turns the dates into UTC timestamps, and removes identical copies.
3. Enter your Snowflake account identifier, set `write_to_snowflake` to `true`, and run the notebook. It writes rows to staging and prints the two run IDs and counts for that attempt. **Staging** is the temporary landing table before complaints are added to the main table.
4. Open [06_manual_historical_merge.sql](../sql/06_manual_historical_merge.sql) in Snowflake. Fill in the reported batch ID, attempt ID, input count, rejected count, and duplicate count. Run the script by itself to merge and audit the month. Repeat for the months you intend to load.
5. The documented project backfill is **Jan 1–Nov 30, 2026**, inclusive, for both products. If you choose another window, set the actual historical dates in [the coverage view](../sql/03_reporting_views.sql) before you publish. A quick test with less history can verify the data flow. A flagged trend needs enough complete, mature weeks for a four-week baseline, plus a week to compare against it.

The backfill notebook was reconstructed from the project work. Run a small month or filtered CSV first and confirm the counts before using the full download.

## 5. Create and run the Databricks jobs

Create two jobs in **Jobs & Pipelines**. The [ingestion job YAML](../deployment/job_cfpb_raw_upload.yaml) and [publishing job YAML](../deployment/job_cfpb_publish_report.yaml) show the task settings. Use them as a reference to reproduce the jobs in the UI, or adapt them to a Databricks bundle. Set the actual notebook paths.

| Job | Task | What happens |
|---|---|---|
| `job_cfpb_raw_upload` | `raw_upload` | Takes one product and a date window, saves the API pages, and writes a manifest listing the files and counts. |
| Same job | `transform` | Reads the output `manifest_path` from the previous task, cleans rows, and stages them in Snowflake. |
| Same job | `snowflake_merge_audit` | Receives IDs, counts, and dates from `transform`. Updates the current complaint records and writes an audit row together. |
| `job_cfpb_publish_report` | `publish_views_reports` | Writes the flag list, trend rows, and complaint evidence under one report ID, then switches the current report pointer. |

Run the ingestion job once for each product. For a manual catch-up, supply both `date_min` and `date_max` as `YYYY-MM-DD`. The API includes both endpoints. If you leave them empty, the notebook uses seven complete UTC dates ending the day before `run_date_utc`. Without that value it uses the current UTC day. Run the publishing job when both products have data. In Snowflake, use [the review queries](../sql/08_review_checks.sql) to confirm the batches committed and check the active report.

For a quick look at what the transform reads, see the [sample manifest and API page](../tests/fixtures/README.md). The synthetic page can be used to rehearse the read step in a test workspace.

## 6. Schedule the work in Azure Data Factory

1. Create an Azure Data Factory with a **system-assigned managed identity**. This is ADF's identity for starting Databricks jobs. The storage Access Connector from step 2 has a separate purpose. In Azure, grant the ADF identity **Contributor** at the Databricks workspace resource scope for the managed-identity connection. Give it permission in Databricks to start the two jobs when workspace access controls require it.
2. Recreate the pipeline in ADF Studio or deploy the [parameterized Azure template](../deployment/adf-template.json) into an existing factory. Use the [template instructions](../deployment/README.md) for the exact settings, including the two job IDs.
3. **Trigger now** for a manual test. In **Monitor**, check that there are two successful product job runs followed by a successful publish activity. Then create or start the daily trigger for **08:00 India Standard Time**. Leave the product parameter blank on the trigger if you want it to use the pipeline's two-product default.
4. Check the next scheduled run. On Dec 7, 2026, the original Monitor export showed the product jobs starting at 8:00 and 8:02 a.m., with report publication starting at 8:03 a.m. The pipeline and all three job activities succeeded.

![ADF pipeline with the per-product loop followed by the publishing job](images/adf-pipeline.png)

[ADF Databricks job activity](https://learn.microsoft.com/en-us/azure/data-factory/transform-data-databricks-job) · [ADF schedule triggers](https://learn.microsoft.com/en-us/azure/data-factory/how-to-create-schedule-trigger)

## 7. Put the dashboard online

1. Place the exporter's private key at `~/.snowflake/cfpb-exporter/exporter_key.p8`. To use a different location, set `SNOWFLAKE_PRIVATE_KEY_FILE` to the file's path.
2. In a Python environment where the Snowflake connector is supported, install it and set your Snowflake account. From the repo root, run:

   ```powershell
   python -m pip install snowflake-connector-python
   $env:SNOWFLAKE_ACCOUNT = "YOUR_ORGANIZATION-YOUR_ACCOUNT"
   python dashboards/exporter.py
   ```

3. Enter the exporter key passphrase when asked. The exporter also accepts it through `SNOWFLAKE_PRIVATE_KEY_PASSPHRASE`. The exporter reads the current report ID and writes the queue, trend, and evidence together to `dashboards/report.json`. Compare the ID and one visible metric with [08_review_checks.sql](../sql/08_review_checks.sql).
4. In your GitHub repository, set **Settings → Pages → Source** to **GitHub Actions**. Follow the deployment guide to add the Snowflake settings as GitHub secrets. The [workflow](../.github/workflows/deploy-dashboard.yml) exports the current Snowflake report and publishes the dashboard files. [Publish the dashboard](../deployment/README.md#refresh-github-pages-after-publication)
5. Add the two ADF Web activities after Snowflake publication succeeds. The first reads the GitHub token from Key Vault. The second uses it to start the GitHub workflow. [Configure the two activities](../deployment/README.md#refresh-github-pages-after-publication)

Run the pipeline manually once. Compare the report ID printed in GitHub Actions with the one in the site's `report.json`. Repeat that check after the next scheduled run. [Open this project's live dashboard](https://ash-030.github.io/cfpb-complaint-triage/)

[GitHub Pages publishing sources](https://docs.github.com/en/pages/getting-started-with-github-pages/configuring-a-publishing-source-for-your-github-pages-site)
