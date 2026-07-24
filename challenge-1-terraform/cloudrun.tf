# --- Metabase on Cloud Run --------------------------------------------------
# Cloud Run gives us "reachable on the web" for free (managed HTTPS, no load
# balancer to hand-wire) while keeping the whole stack serverless. Metabase
# is stateless once it's pointed at Postgres, so it fits the Cloud Run model
# without needing persistent disks.

resource "google_service_account" "metabase_run" {
  account_id   = "${var.name_prefix}-run-sa"
  display_name = "Cloud Run runtime identity for Metabase"
}

resource "google_cloud_run_v2_service" "metabase" {
  name     = "${var.name_prefix}-metabase"
  location = var.region
  ingress  = "INGRESS_TRAFFIC_ALL"

  template {
    service_account = google_service_account.metabase_run.email

    vpc_access {
      connector = google_vpc_access_connector.connector.id
      # Only route RFC1918 traffic through the connector; Metabase's own
      # outbound calls to the public internet (e.g. version check) don't
      # need to go through it.
      egress = "PRIVATE_RANGES_ONLY"
    }

    scaling {
      min_instance_count = 0
      max_instance_count = 3
    }

    containers {
      image = var.metabase_image

      ports {
        container_port = 3000
      }

      env {
        name  = "MB_DB_TYPE"
        value = "postgres"
      }
      env {
        name  = "MB_DB_DBNAME"
        value = google_sql_database.metabase.name
      }
      env {
        name  = "MB_DB_PORT"
        value = "5432"
      }
      env {
        name  = "MB_DB_USER"
        value = var.db_user
      }
      env {
        name = "MB_DB_HOST"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.db_host.secret_id
            version = "latest"
          }
        }
      }
      env {
        name = "MB_DB_PASS"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.db_password.secret_id
            version = "latest"
          }
        }
      }

      resources {
        limits = {
          cpu    = "1"
          memory = "1Gi"
        }
      }

      startup_probe {
        http_get {
          path = "/api/health"
          port = 3000
        }
        initial_delay_seconds = 30
        period_seconds        = 10
        failure_threshold     = 12
      }
    }
  }

  depends_on = [
    google_secret_manager_secret_version.db_password,
    google_secret_manager_secret_version.db_host,
  ]
}

# Challenge requires the app to be reachable "for real" over the web, so
# the service itself is public. Note this is orthogonal to the database,
# which stays fully private regardless of this binding.
resource "google_cloud_run_v2_service_iam_member" "public_invoker" {
  location = google_cloud_run_v2_service.metabase.location
  name     = google_cloud_run_v2_service.metabase.name
  role     = "roles/run.invoker"
  member   = "allUsers"
}
