# Challenge 2 — Architecture & CI/CD Design

Design for deploying and operating an internal web application made up of
three services: a **web frontend**, a **backend API**, and an
**Airflow-style background orchestration service**, across **dev / staging
/ production**, with connectivity out to external cloud and on-premise
systems.

Diagrams: [`architecture-diagram.svg`](./architecture-diagram.svg) and
[`cicd-pipeline.svg`](./cicd-pipeline.svg). Mermaid versions of both are
inlined below so they also render directly on GitHub/GitLab without opening
a separate file.

## 1. Environment separation

**One GCP project per environment** (`proj-dev`, `proj-staging`,
`proj-prod`), not namespaces inside a single shared project.

Namespaces-in-one-cluster is cheaper and is mentioned below as a fallback,
but separate projects buy real isolation that matters for an internal
tool that talks to external systems: a bug in a dev deploy can't reach a
staging IAM role, a staging service account can't read a prod secret, and
prod's quota/billing/incident blast radius is contained on its own. Each
project gets its own GKE cluster, its own Cloud SQL instance, its own
Secret Manager, and its own VPC.

If cost is the overriding constraint (small team, early-stage), the
fallback is one GKE cluster with `dev` / `staging` / `prod` namespaces,
NetworkPolicies to stop cross-namespace traffic, and separate node pools
or resource quotas per namespace so a runaway dev job can't starve prod.
This trades isolation for cost, and it's the first thing to unwind once
the app is doing anything business-critical.

Both the app and the infrastructure are deployed the same way in every
environment — the only thing that changes is which values file/tfvars
gets applied, never the underlying templates. This is the same principle
challenge 1 used per-environment Terraform workspaces or a `tfvars` file
per project; the Kubernetes manifests use Kustomize overlays or Helm
values files per environment for the same reason.

## 2. Deploy approach — app and infrastructure

**Infrastructure:** Terraform, same pattern as challenge 1 — one state
per environment (via separate GCP projects, so state is naturally
separated too), a shared set of modules, environment-specific `tfvars`.
Infra changes go through the same PR + plan review before apply; `plan`
output is posted on the PR so a reviewer sees exactly what will change
before it happens, especially for prod.

**Application:** each of the three services (frontend, API, Airflow) is
built as a container image and deployed to GKE. Frontend and API are
plain `Deployment` + `Service` + `Ingress` workloads behind an HTTP(S)
Load Balancer with Google-managed TLS certs. Airflow runs via the
official Helm chart with the **KubernetesExecutor** — each DAG task gets
its own pod rather than a long-lived Celery worker pool, which keeps
resource usage proportional to what's actually running and avoids
needing a separate Redis broker.

Deploys are done via Helm (`helm upgrade --install`) driven from CI, not
manually from a developer's laptop — the exact same chart + values are
what's stored in the repo and what's applied, so "what's running in
prod" is always traceable to a specific commit.

## 3. Configuration & secret management, external connectivity

- **Per-environment config** (replica counts, resource limits, DAG
  concurrency, feature flags) lives in Helm values files /
  `values-{dev,staging,prod}.yaml`, checked into the repo — plain
  config, safe to read, reviewed like code.
- **Secrets** (DB passwords, API keys for external systems, service
  account keys) never go into those values files. They live in **Secret
  Manager**, one per environment/project, and are synced into the
  cluster with the **External Secrets Operator (ESO)** — ESO watches a
  `SecretStore` pointed at Secret Manager and materializes a normal
  Kubernetes `Secret` from it, refreshing on a schedule if the value
  changes. This means secret *values* never pass through CI logs, Helm
  values files, or git history — only the fact that "this key exists
  and this Deployment mounts it" is version-controlled.
- **External cloud/on-prem connectivity:** for other GCP projects, VPC
  Peering or Private Service Connect; for a different cloud provider or
  a real on-prem system, a site-to-site **Cloud VPN** (or Interconnect
  if the on-prem link needs guaranteed bandwidth/low latency) so
  external calls stay off the public internet. Whichever path is used,
  the connecting service account/credential is scoped to only the
  specific external resource it needs — the same least-privilege
  approach as Secret Manager IAM in challenge 1.

## 4. Production stability — monitoring, logging, health checks, alerting

- **Health checks:** each service exposes `/healthz` (liveness — is the
  process up) and `/readyz` (readiness — can it serve traffic, e.g. is
  its DB connection alive). GKE uses these for pod restarts and to pull
  a pod out of the Service's endpoint list before it ever gets a
  request it can't handle. Airflow's scheduler/webserver use Airflow's
  own built-in health endpoints the same way.
- **Logging:** container stdout/stderr ships automatically to Cloud
  Logging via the GKE logging agent — no per-app logging agent to
  maintain. Logs are structured (JSON) so they're actually filterable
  by request ID / DAG run ID later, not just greppable text.
- **Metrics:** Google Cloud Managed Service for Prometheus scrapes
  standard `/metrics` endpoints from all three services (request
  latency/error rate for frontend+API, DAG success/failure/duration for
  Airflow) into Cloud Monitoring; Grafana on top for dashboards the team
  actually looks at day to day.
- **Alerting:** Cloud Monitoring alerting policies on the metrics above
  (error rate > threshold, DAG failure, pod crash-loop, Cloud SQL disk
  or CPU pressure) route to Slack for anything non-urgent and to
  PagerDuty for anything that should wake someone up. Alerts are set on
  symptoms (error rate, latency, failed DAGs) rather than on causes
  (CPU%) wherever possible, so on-call isn't paged for things that don't
  actually affect users yet.
- **Rollback:** every deploy is a Helm release with history; a bad
  release is `helm rollback` to the previous revision, which is fast
  and doesn't require a new build. Combined with the promotion strategy
  below, "roll back prod" always means "go back to the previous image
  tag that was already verified in staging," never "guess and rebuild."

## 5. Promotion / release strategy between environments

**Build once, promote the same artifact.** The container image is built
and tagged with the git commit SHA exactly once, pushed to Artifact
Registry, and that identical image is what moves dev → staging → prod.
Environments never rebuild from source — this guarantees what passed
testing in staging is byte-for-byte what reaches production, not "the
same code rebuilt," which can quietly differ (dependency resolution,
base image drift, etc.).

Flow:

1. PR merged to `main` → image built + tagged `sha-<commit>` → pushed to
   Artifact Registry → **auto-deployed to dev** → automated smoke tests
   run against dev.
2. **Manual approval gate** → the same image tag is promoted to
   staging → integration tests (including Airflow DAG runs against
   staging data) run there.
3. **Manual approval gate** (typically a second approver for prod) → the
   same image tag is promoted to production via a **canary rollout**
   (small % of traffic first) → error rate and latency are watched
   against the alerting thresholds above for a fixed bake time → full
   rollout if healthy, automatic rollback to the previous revision if
   not.

Database migrations that ride along with a deploy are written to be
backward-compatible for one release (expand/contract pattern) so a
rollback of the app never has to be paired with a rollback of the
schema.

## Architecture diagram

```mermaid
flowchart TB
    Users(["Internal users"])
    LB["HTTP(S) Load Balancer\nGoogle-managed TLS"]
    subgraph GKE["GKE cluster (per environment)"]
        FE["Frontend service"]
        API["API service"]
        AF["Airflow\n(KubernetesExecutor)"]
    end
    SQL[("Cloud SQL - Postgres\nprivate IP only\napp DB + Airflow metadata")]
    SM["Secret Manager"]
    ESO["External Secrets Operator"]
    EXT[("External systems\nother cloud / on-prem\nvia VPN or Private Service Connect")]
    MON["Cloud Monitoring + Logging\nManaged Prometheus + Grafana"]
    ALERT["Alerting\nSlack / PagerDuty"]

    Users --> LB --> FE
    LB --> API
    FE --> API
    API --> SQL
    AF --> SQL
    AF --> EXT
    API --> EXT
    SM --> ESO --> GKE
    GKE --> MON --> ALERT
```

## CI/CD pipeline

```mermaid
flowchart LR
    Dev["Developer pushes\nbranch / PR"]
    CI["CI: lint + unit tests"]
    Build["Build image\ntag = git SHA"]
    Push["Push to\nArtifact Registry"]
    Merge["PR merged to main"]
    DeployDev["Auto-deploy to DEV\n(same image tag)"]
    SmokeDev["Automated smoke tests"]
    GateStaging{{"Manual approval"}}
    DeployStaging["Promote to STAGING"]
    IntTest["Integration tests"]
    GateProd{{"Manual approval"}}
    Canary["Canary rollout to PROD"]
    Bake["Watch error rate / latency"]
    Full["Full rollout"]
    Rollback["Automatic rollback\nto previous revision"]

    Dev --> CI --> Build --> Push --> Merge --> DeployDev --> SmokeDev --> GateStaging --> DeployStaging --> IntTest --> GateProd --> Canary --> Bake
    Bake -->|healthy| Full
    Bake -->|unhealthy| Rollback
```

## Assumptions

- The three services (frontend, API, Airflow) are assumed to already be
  containerized; this design doesn't cover writing their Dockerfiles.
- GKE Autopilot is a reasonable alternative to standard GKE here to cut
  node-management overhead further, at some cost of control over node
  sizing for Airflow's bursty task pods — worth revisiting once real
  workload shape is known.
- CI is described in provider-agnostic terms (the flow applies the same
  way on GitHub Actions, GitLab CI, or Cloud Build); GitHub Actions is
  the concrete assumption if a single choice is needed, matching
  challenge 1's tooling.
- "External systems" is assumed to mean read/write access to a handful of
  known systems (a partner API, an on-prem database) rather than open-
  ended arbitrary internet egress, which is why VPN/Private Service
  Connect is recommended over just allowing outbound internet from the
  cluster.
