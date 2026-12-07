# Job and schedule setup

This folder contains the settings that tie the notebooks together. The original Azure export and screenshots with account or run details are kept locally under the ignored `data/project-exports/` folder.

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
