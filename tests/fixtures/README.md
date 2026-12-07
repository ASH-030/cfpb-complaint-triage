# Sample API response and manifest

[page-001.json](page-001.json) is a fabricated one-complaint response. It shows the `hits.hits` wrapper and the complaint fields inside `_source`. [manifest.json](manifest.json) describes that file using the same fields the live ingestion notebook writes. Its SHA-256 checksum matches the checked-in page bytes.

To inspect it in Databricks, upload the page to `raw/examples/page-001.json`. In a copy of the manifest, replace `YOUR_STORAGE_ACCOUNT` with your actual account and upload the manifest to `manifests/examples/manifest.json`. Pass the uploaded manifest path to the transform notebook and run through its JSON-read cells. Stop before the Snowflake staging cell if you are using your main workspace. The complaint and company are sample values.

The sample demonstrates the handoff between two notebooks. The live API provides pagination metadata when more pages are available.
