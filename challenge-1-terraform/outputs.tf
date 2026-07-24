output "metabase_url" {
  description = "Public URL Metabase is reachable at once the container has finished bootstrapping."
  value       = google_cloud_run_v2_service.metabase.uri
}

output "postgres_private_ip" {
  description = "Private IP of the Cloud SQL instance (not reachable from the public internet)."
  value       = google_sql_database_instance.postgres.private_ip_address
}

output "postgres_connection_name" {
  description = "Cloud SQL instance connection name, useful if you later switch to the Cloud SQL Auth Proxy."
  value       = google_sql_database_instance.postgres.connection_name
}

output "db_password_secret_id" {
  description = "Secret Manager secret holding the generated DB password (value itself is never printed)."
  value       = google_secret_manager_secret.db_password.secret_id
}
