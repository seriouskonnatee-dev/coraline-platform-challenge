# --- PostgreSQL (Cloud SQL) ------------------------------------------------
# ipv4_enabled = false means this instance never receives a public IP at
# all -- it is only reachable from inside the VPC (and from anything
# peered/connected into it, e.g. the VPC connector used by Cloud Run).

resource "google_sql_database_instance" "postgres" {
  name                = "${var.name_prefix}-pg"
  database_version    = "POSTGRES_15"
  region              = var.region
  deletion_protection = var.sql_deletion_protection

  settings {
    tier              = var.db_tier
    availability_type  = "ZONAL"

    ip_configuration {
      ipv4_enabled                                 = false
      private_network                              = google_compute_network.vpc.id
      enable_private_path_for_google_cloud_services = true
    }

    backup_configuration {
      enabled    = true
      start_time = "03:00"
    }
  }

  depends_on = [google_service_networking_connection.private_vpc_connection]
}

resource "google_sql_database" "metabase" {
  name     = var.db_name
  instance = google_sql_database_instance.postgres.name
}

# Generated at apply time -- never typed in by hand, never committed to
# source control. Stored only in Secret Manager (see secrets.tf).
resource "random_password" "db_password" {
  length  = 24
  special = true
  # Cloud SQL's password policy rejects a couple of shell-unfriendly
  # characters; keep the special set conservative.
  override_special = "!#$%^&*()-_=+"
}

resource "google_sql_user" "metabase" {
  name     = var.db_user
  instance = google_sql_database_instance.postgres.name
  password = random_password.db_password.result
}
