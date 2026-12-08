# Job and schedule setup

Use this guide to recreate the Databricks jobs, schedule them in Azure Data Factory, and publish the report to GitHub Pages.

## Databricks

Create the two jobs with the settings in [the ingestion job](job_cfpb_raw_upload.yaml) and [the publishing job](job_cfpb_publish_report.yaml). Update the notebook paths if you choose a folder other than `/Workspace/Shared/cfpb`. Give the two Python connector tasks access to the `snowflake-connector-python` dependency. Record both job IDs. In the ingestion job, the task value expressions point to output from the immediately preceding task. Keep the task names and those expressions in sync.

## Azure Data Factory

[adf-template.json](adf-template.json) creates the linked service, pipeline, and trigger **inside an existing factory**. Create the factory in the Azure portal first and enable its system-assigned identity. The template's schedule is 08:00 IST and the trigger starts stopped so you can test the pipeline first.

In the Azure portal, select **Deploy a custom template → Build your own template in the editor → Load file**, and choose `adf-template.json`. Select the existing factory's subscription and resource group. Fill in the parameters below. On an existing project, review any changes in the deployment before applying the template. Use the UI steps instead if you only want to review configuration. [Microsoft's ARM template deployment guide](https://learn.microsoft.com/en-us/azure/data-factory/continuous-integration-delivery-manual-promotion)

| Parameter | Where to find the value |
|---|---|
| `factoryName` | The existing Azure Data Factory resource name. |
| `workspaceUrl` | The Databricks workspace base URL from Azure. Use the hostname with `https://` and no query string. |
| `workspaceResourceId` | **Properties** on the Azure Databricks resource. Copy the full Azure resource ID. |
| `ingestionJobId` | The ID of `job_cfpb_raw_upload` in Databricks. |
| `publishJobId` | The ID of `job_cfpb_publish_report` in Databricks. |
| `triggerStartTime` | A future local time in India Standard Time using `YYYY-MM-DDTHH:mm:ss`, with no zone suffix. |

To rebuild the same pipeline in the UI:

1. Add an **Azure Databricks** linked service using **Managed service identity**, choose your workspace, and select **Serverless** for Databricks Job activities. Test the connection. If it returns **9512 / User not authorized**, check that you assigned the ADF identity on the workspace resource and that it can access the workspace and jobs.
2. Add a pipeline parameter named `products` of type **Array** with default `["Credit card", "Checking or savings account"]`. Set pipeline concurrency to **1**.
3. Add a sequential **ForEach** with Items set to `@pipeline().parameters.products`. Inside it add a **Databricks Job** activity that calls the ingestion job. Pass `product` as `@item()` and `run_date_utc` as `@formatDateTime(pipeline().TriggerTime, 'yyyy-MM-dd')`.
4. On the outer canvas, add the report-publishing job and connect it to the loop's **Succeeded** condition. Use Databricks **Job** for both activities. Publish and run once manually.
5. Create a daily **Schedule** trigger at **08:00 India Standard Time**, link it to the pipeline, publish, then confirm it is started under **Manage → Triggers**.

Back in Snowflake, check the batch audit and current report ID for the run. If one product fails, the success link prevents that pipeline run from publishing a new report.

## Refresh GitHub Pages after publication

The Pages workflow exports the current Snowflake report before it packages the site. The deployment publishes the fresh report directly to the website. A failed export stops the deployment and leaves the previously published site available.

1. Add three GitHub **Actions repository secrets**. Use `SNOWFLAKE_ACCOUNT` for the account identifier, `SNOWFLAKE_PRIVATE_KEY` for the full encrypted PEM contents of the **dashboard exporter** key, and `SNOWFLAKE_PRIVATE_KEY_PASSPHRASE` for that key's passphrase. The runner creates a temporary key file for the connect call.
2. Push the workflow and exporter changes to `main`. In **Actions → Deploy CFPB dashboard**, check the push run or use **Run workflow**. The **Export current Snowflake report** step prints the report ID and counts. Compare that ID with your site's `report.json` before wiring up the ADF trigger.
3. In GitHub, create a **fine-grained personal access token** for this repository only. Set **Repository access** to **Only select repositories**, choose the dashboard repository, and grant **Actions** write access. Save the token in Azure Key Vault as `github-pages-dispatch`. Give the ADF managed identity access to read this secret. This is the credential ADF uses to start GitHub Actions. The Snowflake exporter credentials remain in GitHub Actions. [GitHub workflow dispatch API](https://docs.github.com/en/rest/actions/workflows#create-a-workflow-dispatch-event) · [Using Key Vault secrets from ADF](https://learn.microsoft.com/en-us/azure/data-factory/how-to-use-azure-key-vault-secrets-pipeline-activities)
4. In the ADF outer pipeline, add a Web activity called `Read_GitHub_Dispatch_Token` on the **Succeeded** output of `Publish_Reports_Views`. Use `GET` to `https://<your-vault>.vault.azure.net/secrets/github-pages-dispatch?api-version=7.5`. Select **System Assigned Managed Identity**, resource `https://vault.azure.net`, and turn on **Secure output**.
5. Add another Web activity called `Refresh_GitHub_Pages` on the success output of the token activity. Turn on **Secure input** and use the settings below.

| Setting | Value |
|---|---|
| Method | `POST` |
| URL | `https://api.github.com/repos/<owner>/<repo>/actions/workflows/deploy-dashboard.yml/dispatches` |
| Authentication type | **None**. The Authorization header carries the token. |
| Header `Authorization` | ADF dynamic content `@concat('Bearer ', activity('Read_GitHub_Dispatch_Token').output.value)` |
| Header `Accept` | `application/vnd.github+json` |
| Header `Content-Type` | `application/json` |
| Header `X-GitHub-Api-Version` | `2026-03-10` |
| Body | `{"ref":"main"}` |

Publish the ADF changes and use **Trigger now** for a test. Check that ADF reaches the dispatch activity and that the GitHub Actions deployment succeeds. Finally, after the next scheduled run, compare the live `report.json` report ID with the report ID in Snowflake. A successful dispatch confirms GitHub accepted the request. The GitHub run shows whether the export and Pages deployment finished.

The December 8, 2026 manual test started the workflow from ADF. The report ID exported by GitHub Actions matched the public report. [Successful test run](https://github.com/ASH-030/cfpb-complaint-triage/actions/runs/47989777532)
