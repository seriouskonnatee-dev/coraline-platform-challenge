# Challenge 1 — Metabase + PostgreSQL on GCP

Infrastructure as Code (Terraform) that provisions Metabase, backed by a
private PostgreSQL database, on Google Cloud.

## Overview

```
                         ┌─────────────────────────────────────┐
                         │              Internet                │
                         └──────────────────┬────────────────────┘
                                             │ HTTPS (managed by Cloud Run)
                                             ▼
                         ┌─────────────────────────────────────┐
                         │   Cloud Run: Metabase (public)        │
                         │   - min 0 / max 3 instances            │
                         │   - reads DB host + password from      │
                         │     Secret Manager at startup           │
                         └──────────────────┬────────────────────┘
                                             │ Serverless VPC Access
                                             │ (PRIVATE_RANGES_ONLY egress)
                                             ▼
                         ┌─────────────────────────────────────┐
                         │   VPC (10.10.0.0/24)                   │
                         │   ┌───────────────────────────────┐   │
                         │   │  Cloud SQL — PostgreSQL 15      │   │
                         │   │  private IP only, no public IP  │   │
                         │   └───────────────────────────────┘   │
                         └─────────────────────────────────────┘
```

**Why this shape:**

- **Metabase runs on Cloud Run.** It's stateless once pointed at Postgres
  (all app state — dashboards, users, questions — lives in the database),
  so a serverless container is a good fit: managed HTTPS, no load balancer
  to hand-configure, scales to zero when idle.
- **PostgreSQL runs on Cloud SQL with `ipv4_enabled = false`.** The instance
  never receives a public IP at all — the only path to it is through the
  VPC, via the Serverless VPC Access connector Cloud Run uses. This
  directly satisfies "the database must not be reachable from the public
  network," rather than relying on a firewall rule that could be loosened
  later by mistake.
- **Secrets never touch `.tf`/`.tfvars` files.** The DB password is
  generated at `apply` time by the `random_password` resource and written
  straight into Secret Manager. Cloud Run pulls it in as a secret-backed
  env var at container start. Only the Cloud Run service account can read
  it (see `secrets.tf`).

## Files

| File | Purpose |
|---|---|
| `versions.tf` | Provider/version pinning |
| `variables.tf` | Inputs (project, region, sizing, image tag) |
| `apis.tf` | Enables the GCP APIs this stack needs |
| `network.tf` | VPC, private subnet, Private Service Access peering, Serverless VPC Access connector, firewall |
| `database.tf` | Cloud SQL (Postgres, private IP only), database, generated password |
| `secrets.tf` | Secret Manager secrets + IAM bindings scoped to the Cloud Run SA only |
| `cloudrun.tf` | Cloud Run service running Metabase, public invoker binding |
| `outputs.tf` | Metabase URL, Cloud SQL private IP, etc. |

## Deploying

Requires a GCP project with billing enabled, and `gcloud auth
application-default login` run locally (or a service account key exported
as `GOOGLE_APPLICATION_CREDENTIALS`).

```bash
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars with your project_id

terraform init
terraform plan
terraform apply
```

First apply takes 10–15 minutes — most of that is Cloud SQL instance
creation and the Private Service Access peering. Once it finishes:

```bash
terraform output metabase_url
```

Open that URL — Metabase's first-run setup wizard should load. Since
`MB_DB_*` env vars are already set, Metabase stores everything you enter
in the setup wizard (admin account, etc.) directly into the Postgres
instance rather than its default embedded H2 database.

## Testing that the database really isn't public

```bash
# This should time out / fail to connect — there is no public IP to hit.
terraform output postgres_private_ip
# (returns a 10.x address; not routable from your machine)

# From Cloud Shell or a VM *inside* the same VPC, this works:
psql "host=<private_ip> dbname=metabase user=metabase sslmode=require"
```

If you want to poke at the database without standing up a bastion VM, the
Cloud SQL Auth Proxy also works against this instance (its IAM-based
tunnel doesn't require a public IP on the instance):

```bash
cloud-sql-proxy $(terraform output -raw postgres_connection_name)
```

## Assumptions

- GCP was chosen as the target cloud (Terraform's `google` provider);
  the same shape (private DB, public stateless app tier, secrets manager)
  maps directly onto AWS (RDS + ECS Fargate + Secrets Manager) or Azure
  (Azure Database for PostgreSQL + Container Apps + Key Vault) if that's
  the preferred stack instead.
- `sql_deletion_protection` defaults to `false` so the stack can be torn
  down cleanly during review (`terraform destroy`). This should flip to
  `true` for a real production database.
- Metabase's built-in health check (`/api/health`) is used for the Cloud
  Run startup probe so the service doesn't accept traffic until the app
  has actually connected to Postgres and finished booting.
- No custom domain/TLS cert is configured — Cloud Run's default
  `*.run.app` URL already serves HTTPS out of the box, which satisfies
  "reachable via web" without extra DNS setup for this exercise.
- Backups are enabled on the Cloud SQL instance with a daily backup
  window; point-in-time recovery is not enabled by default to avoid extra
  cost, but is a one-line change (`point_in_time_recovery_enabled = true`)
  if required.
