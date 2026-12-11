# Define datsets
resource "google_bigquery_dataset" "raw" {
  dataset_id = var.raw_dataset
  location   = var.bq_location

  # Off by default: destroy fails while the dataset has tables. See README, Clean up.
  delete_contents_on_destroy = var.delete_data_on_destroy

  depends_on = [google_project_service.enabled]
}

resource "google_bigquery_dataset" "analytics" {
  dataset_id = var.analytics_dataset
  location   = var.bq_location

  # Off by default: destroy fails while the dataset has tables. See README, Clean up.
  delete_contents_on_destroy = var.delete_data_on_destroy

  depends_on = [google_project_service.enabled]
}

resource "google_bigquery_dataset" "reports" {
  dataset_id = var.reports_dataset
  location   = var.bq_location

  # Off by default: destroy fails while the dataset has tables. See README, Clean up.
  delete_contents_on_destroy = var.delete_data_on_destroy

  depends_on = [google_project_service.enabled]
}

# Define permissions for raw dataset: dbt reads / the orchestrator writes
resource "google_bigquery_dataset_iam_member" "raw_dbt_viewer" {
  dataset_id = google_bigquery_dataset.raw.dataset_id
  role       = "roles/bigquery.dataViewer"
  member     = "serviceAccount:${google_service_account.sa["dbt"].email}"
}

resource "google_bigquery_dataset_iam_member" "raw_orchestrator_editor" {
  dataset_id = google_bigquery_dataset.raw.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.sa["orchestrator"].email}"
}

# Define permissions for DBT dataset: dbt and streamlit read
resource "google_bigquery_dataset_iam_member" "analytics_dbt_editor" {
  dataset_id = google_bigquery_dataset.analytics.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.sa["dbt"].email}"
}

resource "google_bigquery_dataset_iam_member" "analytics_streamlit_viewer" {
  dataset_id = google_bigquery_dataset.analytics.dataset_id
  role       = "roles/bigquery.dataViewer"
  member     = "serviceAccount:${google_service_account.sa["streamlit"].email}"
}

resource "google_bigquery_dataset_iam_member" "analytics_reporting_viewer" {
  dataset_id = google_bigquery_dataset.analytics.dataset_id
  role       = "roles/bigquery.dataViewer"
  member     = "serviceAccount:${google_service_account.sa["reporting"].email}"
}

# Define permissions for reports dataset: Reportings writes / Streamlit reads
resource "google_bigquery_dataset_iam_member" "reports_streamlit_viewer" {
  dataset_id = google_bigquery_dataset.reports.dataset_id
  role       = "roles/bigquery.dataViewer"
  member     = "serviceAccount:${google_service_account.sa["streamlit"].email}"
}

resource "google_bigquery_dataset_iam_member" "reports_reporting_editor" {
  dataset_id = google_bigquery_dataset.reports.dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.sa["reporting"].email}"
}

# The orchestrator runs BigQuery jobs for the raw loads
resource "google_project_iam_member" "orchestrator_bq_jobs" {
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = "serviceAccount:${google_service_account.sa["orchestrator"].email}"
}
