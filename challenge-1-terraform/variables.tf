variable "project_id" {
  description = "GCP project ID to deploy into."
  type        = string
}

variable "region" {
  description = "GCP region for all resources."
  type        = string
  default     = "asia-southeast1"
}

variable "name_prefix" {
  description = "Prefix applied to all resource names, useful for separating dev/staging/prod."
  type        = string
  default     = "metabase-challenge"
}

variable "db_tier" {
  description = "Cloud SQL machine tier for the PostgreSQL instance."
  type        = string
  default     = "db-custom-1-3840"
}

variable "db_name" {
  description = "Name of the Metabase application database."
  type        = string
  default     = "metabase"
}

variable "db_user" {
  description = "Username Metabase uses to connect to PostgreSQL."
  type        = string
  default     = "metabase"
}

variable "metabase_image" {
  description = "Container image for Metabase."
  type        = string
  default     = "metabase/metabase:v0.50.20"
}

variable "sql_deletion_protection" {
  description = "Whether to protect the Cloud SQL instance from accidental deletion. Set true for real prod use."
  type        = bool
  default     = false
}
