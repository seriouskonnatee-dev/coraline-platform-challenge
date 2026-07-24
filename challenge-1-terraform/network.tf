# --- Private network -----------------------------------------------------
# A dedicated VPC keeps this stack isolated from anything else in the
# project and gives us a private address space to peer Cloud SQL into.

resource "google_compute_network" "vpc" {
  name                    = "${var.name_prefix}-vpc"
  auto_create_subnetworks = false

  depends_on = [google_project_service.this]
}

resource "google_compute_subnetwork" "private" {
  name          = "${var.name_prefix}-subnet"
  ip_cidr_range = "10.10.0.0/24"
  region        = var.region
  network       = google_compute_network.vpc.id

  # Google-managed health checks / internal LB traffic; not required for
  # this challenge but harmless and commonly needed later.
  private_ip_google_access = true
}

# --- Private Service Access for Cloud SQL --------------------------------
# Cloud SQL's "private IP" feature works by peering the instance into our
# VPC through Google's service producer network. That requires a reserved
# internal IP range and a service networking connection.

resource "google_compute_global_address" "private_service_range" {
  name          = "${var.name_prefix}-psa-range"
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  prefix_length = 20
  network       = google_compute_network.vpc.id
}

resource "google_service_networking_connection" "private_vpc_connection" {
  network                 = google_compute_network.vpc.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.private_service_range.name]

  depends_on = [google_project_service.this]
}

# --- Serverless VPC Access -------------------------------------------------
# Lets Cloud Run reach the private IP of Cloud SQL. Egress is restricted to
# RFC1918 ranges only, so public internet calls from Metabase still go out
# directly instead of being routed through the connector.

resource "google_vpc_access_connector" "connector" {
  name          = "${var.name_prefix}-connector"
  region        = var.region
  network       = google_compute_network.vpc.name
  ip_cidr_range = "10.10.8.0/28"

  depends_on = [google_project_service.this]
}

# --- Firewall --------------------------------------------------------------
# Default-deny is implicit in a custom-mode VPC. We only open what the
# connector and internal health checks need; nothing exposes Cloud SQL's
# port to 0.0.0.0/0 anywhere in this configuration.

resource "google_compute_firewall" "allow_internal" {
  name    = "${var.name_prefix}-allow-internal"
  network = google_compute_network.vpc.name

  allow {
    protocol = "tcp"
    ports    = ["5432"]
  }

  source_ranges = [
    google_compute_subnetwork.private.ip_cidr_range,
    "10.10.8.0/28", # VPC connector range
  ]
}
