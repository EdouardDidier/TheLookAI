variable "project_id"   { type = string }
variable "region"       { type = string }
variable "bq_location"  { type = string }

variable "image_tag" {
  type    = string
  default = "latest"
}

variable "composer_image_version" {
  description = "Composer environment for airflow"
  type        = string
}

variable "reporting_env" {
  description = "Non-secret environment variables for the reporting job"
  type        = map(string)
  default     = {}
}

variable "raw_dataset" {
  description = "BigQuery dataset for the raw loads from Airflow"
  type        = string
  default     = "raw_thelook"
}

variable "analytics_dataset" {
  description = "BigQuery dataset for the dbt prod models"
  type        = string
  default     = "analytics"
}

variable "reports_dataset" {
  description = "BigQuery dataset for the weekly reviews"
  type        = string
  default     = "reports"
}

variable "delete_data_on_destroy" {
  description = "Let terraform destroy delete the BigQuery datasets with their tables. Keep false except to tear down"
  type        = bool
  default     = false
}
