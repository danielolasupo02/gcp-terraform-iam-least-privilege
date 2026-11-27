# Phase 1: Environment Setup and Service Account Architecture

## Objective
Setup three Google Cloud projects (dev, staging, prod) for a fintech backend,
link them to billing under one budget, enable every API the six phases depend on, and
authenticate gcloud, Terraform and Python. Then declare the first identity resources in
Terraform: a least-privilege custom role and a dedicated service account for the backend
microservice in each environment, with guardrails that fail the plan if the role ever picks up
a privilege escalation permission.

## What Was Built
- Three projects, `fintech-iam-dev-8073`, `fintech-iam-staging-8073` and `fintech-iam-prod-8073`, labelled by environment and linked to an open billing account
- 11 APIs enabled in every project: IAM, IAM Credentials, Resource Manager, Service Usage, Logging, Cloud Storage, Cloud SQL Admin, Cloud Asset, Policy Analyzer, Recommender and STS
- gcloud CLI and Application Default Credentials (ADC) authenticated, with dev as the default and quota project
- `terraform/phase-01/`: one configuration that manages all three environments, with API enablement declared in code
- `iam.tf`: custom role `customAppRole` and service account `backend-microservice-sa` in each project
- `guardrails.tf`: plan-time checks that reject escalation permissions and anything outside `storage.*` and `cloudsql.*`
- A billing budget covering all three projects with alerts at 50%, 90% and 100%
- A verification script with 35 checks and a failure test script with 4 negative tests

## Configuration

### Projects

| Environment | Project ID | Project number | Display name | Labels |
|---|---|---|---|---|
| dev | `fintech-iam-dev-8073` | `416146310160` | `Fintech IAM Dev` | `env=dev`, `workload=iam-least-privilege` |
| staging | `fintech-iam-staging-8073` | `765098649355` | `Fintech IAM Staging` | `env=staging`, `workload=iam-least-privilege` |
| prod | `fintech-iam-prod-8073` | `427164863249` | `Fintech IAM Prod` | `env=prod`, `workload=iam-least-privilege` |

| Item | Value |
|---|---|
| Project suffix | `8073` |
| Created | 23 Nov 2026, all three linked to the same open billing account |
| Default region | `us-central1` |
| gcloud default project | `fintech-iam-dev-8073` |
| Working environment | Google Cloud Shell |

**Why projects and not folders?** Folders need a Google Cloud Organization, and a personal
Gmail account has none. A project is the strongest IAM boundary available without one: a
binding in dev cannot reach prod, and each project has its own policy, custom roles and audit
log. The Phase 3 module takes a project ID, so moving the projects under folders later changes
their parent, not the module.

### Enabled APIs

| API | Purpose |
|---|---|
| `serviceusage.googleapis.com` | Lets Terraform manage API enablement |
| `cloudresourcemanager.googleapis.com` | Project IAM policy reads and writes, `data "google_project"` |
| `iam.googleapis.com` | Custom roles and service accounts |
| `iamcredentials.googleapis.com` | Short-lived tokens when impersonating a service account to test its access |
| `logging.googleapis.com` | Admin Activity audit logs for every IAM change |
| `storage.googleapis.com` | Buckets the Phase 2 resource-prefix condition protects |
| `sqladmin.googleapis.com` | Cloud SQL, the target of `cloudsql.instances.connect` |
| `cloudasset.googleapis.com` | `gcloud asset analyze-iam-policy` for the Phase 4 audit |
| `policyanalyzer.googleapis.com` | Policy Analyzer queries for the Phase 4 audit and Phase 5 CI job |
| `recommender.googleapis.com` | IAM role recommendations that flag unused permissions (stretch) |
| `sts.googleapis.com` | Workload Identity Federation, so GitHub Actions authenticates without a key (Phase 5) |

`billingbudgets.googleapis.com` is also enabled in dev only, by `create-budget.sh`.

### Authentication

| Item | Value |
|---|---|
| gcloud account | `Personal Google account (owner of all three projects)` |
| Terraform and Python credentials | Application Default Credentials (`gcloud auth application-default login`) |
| ADC file | `~/.config/gcloud/application_default_credentials.json` (never in the repo) |
| ADC quota project | `fintech-iam-dev-8073` |

**Why does dev hold the quota project?** API quota and the Budgets API calls are charged to
one project. Pointing it at dev keeps tooling traffic out of prod's quota and logs.

### Terraform

| Item | Value |
|---|---|
| Root module | `terraform/phase-01/` (one configuration for all three environments) |
| Required version | `>= 1.5` |
| Google provider | `hashicorp/google` `>= 6.0, < 8.0` |
| Inputs | `environments` (map of `dev`, `staging`, `prod` to project ID), `region` |
| Local values file | `terraform/phase-01/terraform.tfvars` (gitignored; written by `create-projects.sh`, `.example` committed) |
| State | Local for Phase 1; moves to a GCS backend before the Phase 5 CI job needs it |

| File | Contents |
|---|---|
| `versions.tf` | Terraform and provider constraints; provider defaults to the dev project |
| `variables.tf` | `environments` with validation on keys and project ID format, `region`, `required_apis` |
| `apis.tf` | `google_project_service` for every API in every project (33 resources) |
| `guardrails.tf` | Escalation permission list and allowed services for application roles |
| `iam.tf` | `customAppRole` and `backend-microservice-sa`, one of each per project |
| `outputs.tf` | Project numbers, full role names, service account emails |

**Why is the provider default dev?** Every resource sets `project` from `var.environments`. The
provider project only applies to a resource that forgets to, and a forgotten `project` should
land in dev, not prod.

**Why `disable_on_destroy = false`?** A `terraform destroy` on this config must never be able to
switch off IAM or Resource Manager in prod.

**Why validate `environments`?** A fourth environment or a typo in a project ID otherwise
surfaces as a vague 403 or 404 several calls later. Validation rejects both at plan time (T2,
T3).

### Custom role: `customAppRole`

| Permission | Why the backend needs it |
|---|---|
| `storage.objects.get` | Read a document by its known object name |
| `cloudsql.instances.connect` | Open a connection through the Cloud SQL connector or Auth Proxy |
| `cloudsql.instances.get` | The connector reads instance metadata (IP addresses, server CA) before it connects |

| Item | Value |
|---|---|
| Role ID | `customAppRole` |
| Full name | `projects/fintech-iam-<env>-8073/roles/customAppRole` |
| Title | `Custom Application Role` |
| Stage | `GA` |
| Created in | dev, staging and prod |

Left out on purpose: `storage.objects.list` (would let the service enumerate every document in
a bucket), `storage.objects.create` and `delete` (the service reads, it never writes), and
anything under `iam.*` or ending in `setIamPolicy`.

### Service account: `backend-microservice-sa`

| Item | Value |
|---|---|
| Account ID | `backend-microservice-sa` |
| Email | `backend-microservice-sa@fintech-iam-<env>-8073.iam.gserviceaccount.com` |
| Display name | `Backend Microservice Service Account` |
| User-managed keys | None |
| Project bindings | None in Phase 1; bound to `customAppRole` with IAM Conditions in Phase 2 |

### Guardrails
Both run as `precondition` blocks on `google_project_iam_custom_role`, so a bad role fails
`terraform plan` before anything reaches GCP.

| Rule | Rejects |
|---|---|
| No escalation permissions | `resourcemanager.projects.setIamPolicy`, `iam.roles.create`/`update`, `iam.serviceAccounts.actAs`, `getAccessToken`, `getOpenIdToken`, `implicitDelegation`, `signBlob`, `signJwt`, `iam.serviceAccountKeys.create`, and any permission ending in `.setIamPolicy` |
| Allowed services only | Any permission whose service is not `storage` or `cloudsql` |

### Cost guardrails

| Item | Value |
|---|---|
| Budget name | `iam-least-privilege-8073` |
| Budget amount | $10 USD |
| Scope | dev, staging and prod projects |
| Alert thresholds | 50%, 90%, 100% |

Projects, APIs, custom roles, service accounts and IAM bindings cost nothing. The first
billable resource is the Phase 2 bucket, at a few cents a month. Custom role IDs stay
reserved for a while after deletion, so `customAppRole` is named once and not churned.

### Commands
The full command set is in [`scripts/phase-01/`](../scripts/phase-01/):

| Script | What it does |
|---|---|
| [`create-projects.sh`](../scripts/phase-01/create-projects.sh) | Creates the three projects with one shared random suffix, labels them, links billing, sets dev as default, writes `.projects.env` and `terraform/phase-01/terraform.tfvars` |
| [`env.sh`](../scripts/phase-01/env.sh) | Shared naming, sourced by every script: resolves the three project IDs from the suffix |
| [`setup_env.sh`](../scripts/phase-01/setup_env.sh) | Checks tooling, logs in gcloud and ADC, sets project and quota project, checks billing, enables APIs in all three projects, builds the Python venv |
| [`apis.txt`](../scripts/phase-01/apis.txt) | Single list of APIs used across all phases |
| [`create-budget.sh`](../scripts/phase-01/create-budget.sh) | Creates a $10 budget over all three projects with 50/90/100% alerts; skips if it already exists |
| [`verify_setup.sh`](../scripts/phase-01/verify_setup.sh) | Runs every check in the table below, including `terraform plan` for drift |
| [`verify_python_auth.py`](../scripts/phase-01/verify_python_auth.py) | Proves the Resource Manager client reads IAM policy in each project through ADC |
| [`failure_tests.sh`](../scripts/phase-01/failure_tests.sh) | Escalation permission, unknown environment, bad project ID and anonymous access, each expected to fail |

Terraform for this phase is in [`terraform/phase-01/`](../terraform/phase-01/).

Run order, in Cloud Shell after uploading the zip (More > Upload):
```bash
cd ~
unzip -o gcp-iam-least-privilege-phase-01.zip
cd gcp-iam-least-privilege
find scripts/phase-01 terraform/phase-01 -type f | sort   # compare with the Commands table before running anything
chmod +x scripts/phase-01/*.sh

./scripts/phase-01/create-projects.sh
source .projects.env
HEADLESS=1 ./scripts/phase-01/setup_env.sh
./scripts/phase-01/create-budget.sh

cd terraform/phase-01 && terraform init && terraform apply && cd ../..

./scripts/phase-01/verify_setup.sh
./scripts/phase-01/failure_tests.sh
```

## Verification

| Check | Command | Result |
|---|---|---|
| Active project | `gcloud config get-value project` | `fintech-iam-dev-8073` |
| Billing enabled, all three | `gcloud billing projects describe fintech-iam-prod-8073` | `billingEnabled: true` |
| All 11 APIs, all three | `verify_setup.sh` (compares `apis.txt` with `gcloud services list --enabled`) | 3 API checks pass |
| ADC quota project | `verify_setup.sh` (reads the ADC file) | `fintech-iam-dev-8073` |
| Custom role permissions | `gcloud iam roles describe customAppRole --project=fintech-iam-prod-8073` | `cloudsql.instances.connect`, `cloudsql.instances.get`, `storage.objects.get` |
| Service account exists | `gcloud iam service-accounts list --project=fintech-iam-prod-8073` | `backend-microservice-sa@...` |
| No user-managed keys | `gcloud iam service-accounts keys list --iam-account=... --managed-by=user` | Empty |
| No bindings yet | `gcloud projects get-iam-policy ... --filter="bindings.members:serviceAccount:backend-microservice-sa@..."` | Empty |
| Terraform matches GCP | `terraform -chdir=terraform/phase-01 plan -detailed-exitcode` | Exit 0, `No changes.` |
| Python via ADC | `.venv/bin/python scripts/phase-01/verify_python_auth.py <dev> <staging> <prod>` | 3 x `[PASS] ... IAM policy readable` |
| Full check | `./scripts/phase-01/verify_setup.sh` | `Result: 35 passed, 0 failed` |
| Negative tests | `./scripts/phase-01/failure_tests.sh` | `Result: 4 passed, 0 failed` |

The four negative tests. Each passes only if the error text matches the expected reason, not
just a non-zero exit:

| Test | Expected behaviour |
|---|---|
| T1 | A copy of `iam.tf` with `resourcemanager.projects.setIamPolicy` added fails `terraform plan` on the escalation precondition |
| T2 | Terraform rejects an `environments` map containing `qa` |
| T3 | Terraform rejects `prod = "BAD_ID"` on the project ID format |
| T4 | An anonymous call to the IAM API to list prod's custom roles returns HTTP 401 |

### Screenshots

**Custom role with three permissions**
![customAppRole permissions](../screenshots/01-custom-app-role-permissions.png)

**Backend service account with no keys**
![Backend service account](../screenshots/02-backend-service-account.png)

**Setup verification passes**
![Setup verification passes](../screenshots/03-verify-setup-pass.png)

**Failure tests pass**
![Failure tests pass](../screenshots/04-failure-tests-pass.png)

| File | Capture | Link |
|---|---|---|
| `01-custom-app-role-permissions.png` | Prod Roles page, `Custom Application Role` opened: ID `customAppRole`, stage General Availability, the three permissions listed | https://console.cloud.google.com/iam-admin/roles?project=fintech-iam-prod-8073 |
| `02-backend-service-account.png` | Prod Service accounts page: `backend-microservice-sa` enabled, Key ID column showing "No keys" | https://console.cloud.google.com/iam-admin/serviceaccounts?project=fintech-iam-prod-8073 |
| `03-verify-setup-pass.png` | Terminal: `verify_setup.sh` from an Identity block (role permissions and service account lines) down to `35 passed, 0 failed` | Terminal |
| `04-failure-tests-pass.png` | Terminal: `failure_tests.sh` with T1's injected permission line and T4's `HTTP status: 401` visible | Terminal |


## Decisions

### 1. Three projects, one per environment
Folders need an Organization this account does not have, and a single project with
environment labels would put dev and prod bindings in the same policy. Separate projects mean a
dev binding cannot reach prod by construction, and the audit in Phase 4 can report per
environment.

### 2. One random suffix shared by all three projects
Project IDs are global and permanent. One four-digit suffix keeps the IDs free on the first
try and makes the three obviously a set, so `env.sh` can derive every ID from the suffix alone.

### 3. Every API enabled in every environment up front
The audit, CI and stretch phases need Cloud Asset, Policy Analyzer, Recommender and STS.
Enabling them now means no phase stalls on `SERVICE_DISABLED`, and enabling them everywhere
means a check that passes in dev is not failing in prod for an unrelated reason.

### 4. A Terraform folder per phase
Same layout as the GCS DR project: each phase gets `terraform/phase-0N`, starting as a copy of
the previous phase plus that phase's changes, so every phase can be read and planned on its
own. The brief's checker names paths like `terraform/iam.tf` and `modules/iam`; here they sit
one level down (`terraform/phase-01/iam.tf`, and `terraform/phase-03/modules/iam` later), which
the README states so a reviewer finds them.

### 5. Identity and workload resources in separate files
`iam.tf` holds who exists and what a role allows. Buckets and bindings go in `main.tf` from
Phase 2. A change to `iam.tf` is a change to who has access, and is easy to spot in review.

### 6. `cloudsql.instances.get` added to the role
The brief's example lists `storage.objects.get` and `cloudsql.instances.connect`. The Cloud SQL
connectors and Auth Proxy also call the instance metadata endpoint before connecting, which
needs `cloudsql.instances.get`; it is the same pair the predefined `roles/cloudsql.client` holds.
Without it the service gets a 403 on its first connection.

### 7. No `storage.objects.list`
The backend fetches documents by a name it already has. Listing would let a compromised
service enumerate every document in the bucket, which is the data exfiltration path the role
exists to close.

### 8. Service account created with no bindings
The role and the identity exist in Phase 1 but are not joined. The service account has zero
access until Phase 2 binds it with an IAM Condition, and `verify_setup.sh` checks that no
binding exists yet, so nothing is granted unconditionally even briefly.

### 9. Guardrails as plan-time preconditions
A reviewer can miss one extra line in a permissions list. A `precondition` cannot: a role with
an escalation permission or a permission outside `storage` and `cloudsql` fails `terraform
plan`. T1 proves it by injecting `resourcemanager.projects.setIamPolicy` into a throwaway copy.

### 10. Same role ID in every project
Custom roles are project-scoped, so `customAppRole` exists three times. The same ID means Phase
2 and 3 bindings differ only by project. Deleted custom roles keep their ID reserved for weeks,
so the ID is chosen once.

### 11. ADC user credentials, no service account keys
No JSON key is created anywhere, and `verify_setup.sh` checks each service account has zero
user-managed keys. Locally this is ADC; in Phase 5 GitHub Actions authenticates through
Workload Identity Federation, which is why `sts.googleapis.com` is already on.

### 12. One budget across all three projects
The three projects are one system. A single $10 budget over all of them alerts on the total,
and its name carries the suffix, so the alert points straight at this repo.