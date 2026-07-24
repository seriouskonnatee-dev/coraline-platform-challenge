# Coraline Platform Engineer Take-Home Challenge

Submission for the two-part infrastructure challenge (Metabase + Postgres
IaC, and a broader architecture/CI-CD design).

## Contents

- [Structure](#structure)
- [Challenge 1 — quick summary](#challenge-1--quick-summary)
- [Challenge 2 — quick summary](#challenge-2--quick-summary)
- [Validation performed](#validation-performed)
- [Global assumptions / limitations](#global-assumptions--limitations)
- [Submitting](#submitting)

## Structure

```
.
├── challenge-1-terraform/     Challenge 1 — Terraform for Metabase + private PostgreSQL on GCP
└── challenge-2-architecture/  Challenge 2 — architecture + CI/CD design write-up and diagrams
```

Each folder has its own `README.md` with full details; this file only
covers what's shared across both.

## Challenge 1 — quick summary

Terraform stack that runs Metabase on Cloud Run in front of a Cloud SQL
PostgreSQL instance that has **no public IP at all** — reachable only
through a Serverless VPC Access connector. Secrets (DB password, DB host)
are generated at `apply` time and delivered via Secret Manager, never
written to any `.tf`/`.tfvars` file. See
[`challenge-1-terraform/README.md`](./challenge-1-terraform/README.md)
for the architecture diagram, file-by-file breakdown, and deploy steps.

## Challenge 2 — quick summary

Design for running a three-service internal app (frontend, API, Airflow)
across dev/staging/prod: per-environment GCP projects, GKE for the
workloads, Secret Manager + External Secrets Operator for secrets,
Cloud Monitoring/Logging + Managed Prometheus/Grafana for observability,
and a CI/CD pipeline that builds a container image exactly once per
commit and promotes that same image through dev → staging → prod behind
manual approval gates, with canary rollout and automatic rollback in
production. See
[`challenge-2-architecture/README.md`](./challenge-2-architecture/README.md)
for the full write-up and diagrams.

## Validation performed

No `terraform` CLI, cloud credentials, or outbound network access to
HashiCorp's provider registry were available while preparing this
submission, so `terraform init/plan/apply` could not be run directly.
In place of that, the Terraform in `challenge-1-terraform/` went through
static checks instead of being left unverified:

| Check | Result |
|---|---|
| HCL syntax parses cleanly (`python-hcl2`) on all 8 `.tf` files | Pass — no syntax errors |
| Every `google_*`/`random_*` resource reference (`resource.attribute`) resolves to a declared resource | Pass — 19/19 declared resources, 0 dangling references |
| Every `var.*` reference resolves to a declared variable, and no variable is declared-but-unused | Pass — 8/8 variables match exactly |
| No duplicate resource addresses across files | Pass |
| Manual line-by-line review against the `google` provider's documented resource schemas (argument names, nesting, block structure) | Done by hand |

This catches typos, broken references, and structural mistakes, but it
is **not** a substitute for `terraform plan` against a real project —
that step still needs to happen before this is truly apply-ready (see
below).

## Global assumptions / limitations

- Both challenges target **GCP** specifically (concrete resource names,
  IAM bindings, etc.), since a single concrete cloud makes the answer
  checkable rather than hand-wavy. The underlying patterns (private
  database, public stateless app tier, secrets manager, per-environment
  isolation, build-once-promote-everywhere CI/CD) carry over directly to
  AWS or Azure if that's the actual target stack.
- **The Challenge 1 Terraform has not been run against a real GCP
  project.** Static validation (above) passed, but that only catches
  structural mistakes, not provider-side issues (quota, IAM permissions,
  API enablement ordering, etc.) that only `terraform plan`/`apply`
  against a live project would surface. Run `terraform init && terraform
  plan` against a scratch project before treating this as final —
  worth doing early, given the review window.
- Challenge 2 is a design document, not running code — no services,
  Helm charts, or CI config were built for it, since the challenge asks
  for the design rather than an implementation.

## Submitting

Coraline's instructions ask for a link to a Git repository. This folder
is already a local git repo with commit history (see below) — the only
remaining steps are creating the remote and pushing:

1. Create a new **empty** repo on GitHub/GitLab (don't initialize it
   with a README — this folder already has one).
2. From inside this folder:
   ```bash
   git remote add origin <your-new-repo-url>
   git branch -M main
   git push -u origin main
   ```
3. Double-check the README renders correctly on GitHub (the Mermaid
   diagrams in `challenge-2-architecture/README.md` should render
   inline automatically — GitHub supports Mermaid natively, but it's
   worth a quick look before sending the link).
4. Reply to the challenge email with the repo link, CC'ing
   `career@coraline.co.th`.

One thing worth checking on your end before any of this: the challenge
PDF's filename starts with `20260331`. If that's meant to be a
deadline, it's worth confirming the actual due date directly — nothing
in the challenge text itself pinned one down.
