# Phase 3: Multi-Environment IAM Module

## Objective
Move the environment policy into a reusable `modules/iam` module that each environment calls,
so dev, staging and prod get their bindings from one definition instead of three copies.
Staging and prod always get the restricted profile. Dev may add two narrow debugging allowances
and nothing broader. The existing bindings move into the module without being destroyed, and the
split between environments is proven live, by acting as each service account.

## What Was Built
- `terraform/phase-03/modules/iam/` with `main.tf`, `variables.tf`, `outputs.tf` and `versions.tf`
- One `module "iam"` call per environment, with `for_each` over `var.environments`
- Two profiles: restricted (staging, prod) and flexible (dev only)
- Third custom role `devDebugRole` (`storage.objects.list`), created and bound in dev only
- Dev's reconciliation binding without the time window, so the job can run on demand while testing
- `moved.tf`: six `moved` blocks that carry the Phase 2 bindings into the module without recreating them
- Two layers that keep debug access out of staging and prod: a root input rule and a module precondition, plus a `check` block
- A verification script with 29 checks and a policy matrix, and 9 negative tests

## Configuration

### Profiles

| | dev (flexible) | staging and prod (restricted) |
|---|---|---|
| Backend: `customAppRole` | `documents/` prefix and `backend-db*` instances | Same |
| Backend: `devDebugRole` (list) | Own bucket only | Not created |
| Reconciliation: `reconciliationJobRole` | `reconciliation/` prefix, any hour | `reconciliation/` prefix, 01:00-04:00 `Africa/Lagos` |
| Condition titles | `backend-runtime-scope`, `dev-debug-list-own-bucket`, `reconciliation-dev-any-hour` | `backend-runtime-scope`, `reconciliation-nightly-window` |

**Why is staging restricted too?** Staging is where a change gets tested before prod. If staging
ran the dev profile, a service that only works because it can list its bucket would pass staging
and break in prod. Staging has to fail the same way prod would.

**Why do the backend's runtime permissions not differ?** The service runs the same code in every
environment and needs the same access to work. The flexibility in dev is for people debugging it,
not extra power for the service in normal operation.

### Module: `modules/iam`

| Input | Type | Notes |
|---|---|---|
| `environment` | string | `dev`, `staging` or `prod` (validated) |
| `project_id` | string | Project the bindings go in |
| `backend_member` | string | Must start `serviceAccount:` (validated) |
| `reconciliation_member` | string | Must start `serviceAccount:` (validated) |
| `custom_app_role` | string | Full role name, from root `iam.tf` |
| `reconciliation_role` | string | Full role name, from root `iam.tf` |
| `docs_bucket` | string | This environment's bucket |
| `reconciliation_window` | object | Applied in restricted environments only |
| `time_zone` | string | `Africa/Lagos` |
| `debug_access` | bool | Default `false`; the module refuses `true` outside dev |

| Resource | Created in |
|---|---|
| `google_project_iam_member.backend_runtime_access` | All |
| `google_project_iam_member.reconciliation_access` | All (condition differs by profile) |
| `google_project_iam_custom_role.dev_debug_role` | dev (`count`) |
| `google_project_iam_member.dev_debug_list` | dev (`count`) |

| Output | Value |
|---|---|
| `profile` | `restricted` or `flexible` |
| `backend_condition`, `reconciliation_condition` | The rendered CEL expressions |
| `debug_role` | Full name of `devDebugRole`, or `null` outside dev |

### Custom role: `devDebugRole` (dev only)

| Permission | Why |
|---|---|
| `storage.objects.list` | An engineer impersonating the backend in dev can see what is in the bucket |

Condition: `resource.type == "storage.googleapis.com/Bucket" && resource.name ==
"projects/_/buckets/fintech-iam-dev-2607-docs"`. Listing is checked against the bucket, not an
object, so the condition names the bucket exactly. It adds no read: `get` stays limited to
`documents/` by the runtime binding (T7).

### Keeping debug access out of staging and prod

| Layer | Where | Stops |
|---|---|---|
| Input rule | `var.debug_access_environments` validation in the root | Listing `staging`, `prod` or anything other than `dev` (T1, T2) |
| Module precondition | `dev_debug_role` in `modules/iam` | Any caller passing `debug_access = true` with `environment` other than `dev` (T3) |
| `check` block | `staging_and_prod_restricted` in root `main.tf` | Warns on every plan if staging or prod ever reports the flexible profile |

### State moves

| From (Phase 2 address) | To (Phase 3 address) |
|---|---|
| `google_project_iam_member.backend_runtime_access["<env>"]` | `module.iam["<env>"].google_project_iam_member.backend_runtime_access` |
| `google_project_iam_member.reconciliation_window_access["<env>"]` | `module.iam["<env>"].google_project_iam_member.reconciliation_access` |

Six `moved` blocks in all, one per binding per environment (`moved` cannot use `for_each`). The
module renders the staging and prod conditions to exactly the same strings as Phase 2, so those
four bindings change address only.

### Terraform

| Item | Value |
|---|---|
| Root module | `terraform/phase-03/` |
| New | `modules/iam/`, `moved.tf`, `debug_access_environments` input (default `["dev"]`) |
| Unchanged | `iam.tf` (roles and service accounts stay in the root), buckets, APIs, impersonation |
| State | Copied from `terraform/phase-02` by `prepare_tf.sh` |
| Expected plan | 6 `has moved to` lines, then `3 to add, 0 to change, 1 to destroy` |

The plan adds `devDebugRole`, its binding, and dev's new reconciliation binding. It destroys dev's
old one, because a change to a binding's condition replaces it. Dev's reconciliation job has no
access for the second or two between the destroy and the create, which is acceptable in dev and
is why staging and prod were kept byte-identical.

### Cost

No new billable resources. One custom role and two bindings in dev.

### Commands
The full command set is in [`scripts/phase-03/`](../scripts/phase-03/):

| Script | What it does |
|---|---|
| [`prepare_tf.sh`](../scripts/phase-03/prepare_tf.sh) | Copies state and values from phase-02 and runs `terraform init`, which installs the module |
| [`lib.sh`](../scripts/phase-03/lib.sh) | Reuses the Phase 2 helpers, pointed at `terraform/phase-03` |
| [`policy_matrix.py`](../scripts/phase-03/policy_matrix.py) | Prints every project binding held by the two service accounts, by environment, with condition titles |
| [`verify_environments.sh`](../scripts/phase-03/verify_environments.sh) | Runs every check in the table below, then prints the policy matrix |
| [`failure_tests.sh`](../scripts/phase-03/failure_tests.sh) | Three attempts to give staging or prod debug access, and six live denials |

Terraform for this phase is in [`terraform/phase-03/`](../terraform/phase-03/).

Run order, in Cloud Shell after uploading the zip (More > Upload):
```bash
cd ~
unzip -o gcp-iam-least-privilege-phase-03.zip -d phase-03-upload
cp -r phase-03-upload/gcp-iam-least-privilege/{terraform,scripts,docs,README.md} gcp-iam-least-privilege/
cd gcp-iam-least-privilege
rm -f scripts/phase-03/.gitkeep terraform/phase-03/.gitkeep
chmod +x scripts/phase-03/*.sh
source .projects.env

./scripts/phase-03/prepare_tf.sh
cd terraform/phase-03 && terraform plan && terraform apply && cd ../..

./scripts/phase-03/verify_environments.sh
./scripts/phase-03/failure_tests.sh
```

## Verification

| Check | Command | Result |
|---|---|---|
| Module layout | `ls terraform/phase-03/modules/iam` | `main.tf`, `outputs.tf`, `variables.tf`, `versions.tf` |
| Bindings moved, not recreated | `terraform plan` before apply | 6 x `has moved to`, `3 to add, 0 to change, 1 to destroy` |
| No root-level bindings left | `terraform -chdir=terraform/phase-03 state list \| grep '^google_project_iam_member'` | Empty |
| Profiles | `terraform -chdir=terraform/phase-03 output iam_profiles` | dev `flexible`, staging and prod `restricted` |
| Terraform matches GCP | `terraform plan -detailed-exitcode` | Exit 0, `No changes.` |
| Dev debug list | Storage API `objects.list` as dev backend | Allowed |
| Staging and prod list | Same call as their backends | Denied (`storage.objects.list`) |
| Dev reconciliation | Upload under `reconciliation/` as dev job, any hour | Allowed |
| Full check | `./scripts/phase-03/verify_environments.sh` | `Result: 29 passed, 0 failed` |
| Negative tests | `./scripts/phase-03/failure_tests.sh` | `Result: 9 passed, 0 failed, 0 skipped` (T9 skips inside the window) |

Expected policy matrix:
```
ENV      IDENTITY        ROLE                   CONDITION
dev      backend         customAppRole          backend-runtime-scope
dev      backend         devDebugRole           dev-debug-list-own-bucket
dev      reconciliation  reconciliationJobRole  reconciliation-dev-any-hour
staging  backend         customAppRole          backend-runtime-scope
staging  reconciliation  reconciliationJobRole  reconciliation-nightly-window
prod     backend         customAppRole          backend-runtime-scope
prod     reconciliation  reconciliationJobRole  reconciliation-nightly-window
```

The nine negative tests:

| Test | Expected behaviour |
|---|---|
| T1 | Terraform rejects `debug_access_environments = ["dev", "prod"]` |
| T2 | Terraform rejects `debug_access_environments = ["staging"]` |
| T3 | A throwaway root calling `modules/iam` with `environment = "prod"`, `debug_access = true` fails the module precondition |
| T4 | Prod backend cannot list its own bucket (`storage.objects.list`) |
| T5 | Staging backend cannot list its own bucket (`storage.objects.list`) |
| T6 | Dev backend cannot list the prod bucket (`storage.objects.list`) |
| T7 | Dev backend still cannot read `internal/ledger-001.txt` in dev (`storage.objects.get`) |
| T8 | Dev reconciliation job cannot write under `documents/`, even with no time window (`storage.objects.create`) |
| T9 | Prod reconciliation job still cannot write outside 01:00-04:00 (`storage.objects.create`) |

### Screenshots

**Plan: six bindings moved, nothing recreated in staging or prod**
![Plan with moved blocks](../screenshots/09-plan-moved-bindings.png)

**Dev IAM: the backend's extra debug role**
![Dev backend bindings](../screenshots/10-dev-backend-bindings.png)

**Verification and policy matrix**
![Verification and policy matrix](../screenshots/11-verify-environments-pass.png)

**Failure tests pass**
![Failure tests pass](../screenshots/12-failure-tests-pass.png)

| File | Capture | Link |
|---|---|---|
| `09-plan-moved-bindings.png` | Terminal: `terraform plan` in `terraform/phase-03`, the `has moved to` lines and the final `Plan: 3 to add, 0 to change, 1 to destroy` | Terminal |
| `10-dev-backend-bindings.png` | Dev IAM page, View by principals: `backend-microservice-sa` with `Custom Application Role` (`backend-runtime-scope`) and `Dev Debug Role` (`dev-debug-list-own-bucket`) | https://console.cloud.google.com/iam-admin/iam?project=fintech-iam-dev-2607 |
| `11-verify-environments-pass.png` | Terminal: `verify_environments.sh` from the policy matrix down to `29 passed, 0 failed` | Terminal |
| `12-failure-tests-pass.png` | Terminal: `failure_tests.sh` from T3 down to the result, with the throwaway-root line and the `does not have storage.objects.*` lines | Terminal |

## Notes & Issues

None yet. Issues hit during the run go here as Symptom, Cause, Fix and Lesson.

## Decisions

### 1. Restricted is the default; dev opts in
GCP allow policies only ever add access down the resource hierarchy, so prod cannot "inherit"
restriction from a parent. The restriction has to live in what each environment is granted. The
module starts every environment from the restricted profile and adds the dev allowances only when
`environment == "dev"` and `debug_access` is on, so forgetting a setting fails closed.

### 2. Staging runs the prod profile
Staging exists to catch what prod would reject. It gets the same bindings as prod so that a
service relying on a dev-only allowance fails there first.

### 3. Dev flexibility is list-only on one bucket, and an unwindowed batch job
The brief's starter gives dev `roles/storage.objectAdmin`, which can delete every object and
change nothing about debugging that list does not already cover. Dev instead gets `list` on its
own bucket, and a reconciliation job that runs at any hour but still only under
`reconciliation/`. T6, T7 and T8 prove neither allowance spreads.

### 4. A third custom role instead of a predefined one
`roles/storage.objectViewer` bundles `list` with `get` on every object in scope. `devDebugRole`
holds `list` alone, so the debug binding cannot widen reads past `documents/`.

### 5. Roles and service accounts stay in the root; bindings move into the module
Identities and role definitions are the same in every environment and were already declared
once with `for_each`. What differs per environment is who gets what, under which condition, so
that is what the module owns. It also keeps the state move to bindings only.

### 6. `moved` blocks, not destroy and recreate
Without them, Terraform plans to destroy six bindings and create six at new addresses. For a
moment every service account in every environment would hold no access, which in prod is an
outage. The `moved` blocks turn that into an address change, and the module renders staging and
prod conditions byte-for-byte as before, so those bindings are not touched.

### 7. Two guards against debug access in prod, plus a check
The root input rule is the guard most people hit. The module precondition covers anyone who
calls the module directly with different inputs (T3). The `check` block reports on every plan if
the profiles ever drift. Each catches a mistake the others would miss.

### 8. The policy matrix as evidence
Per-environment checks prove each rule, but the difference between environments is easier to
review in one table. `policy_matrix.py` prints every binding the two service accounts hold in all
three projects, including anything unconditional, so an unexpected grant shows up at a glance.