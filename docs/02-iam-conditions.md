# Phase 2: IAM Conditions

## Objective
Join the Phase 1 identities to their roles, but only through IAM Conditions. The backend
microservice may read objects under one prefix in its own environment's bucket and connect to
Cloud SQL instances with a fixed name prefix. A second identity, a nightly reconciliation job,
gets a second custom role that works only inside a 01:00-04:00 Lagos window. No service account
holds a single unconditional binding, and every allow and deny is proven by acting as the
service account itself.

## What Was Built
- `terraform/phase-02/`: the Phase 1 configuration carried forward, plus `main.tf` for workload resources and bindings
- A docs bucket per environment, `fintech-iam-<env>-2607-docs`, with uniform bucket-level access and public access prevention
- `backend_runtime_access`: `customAppRole` bound to `backend-microservice-sa`, conditioned on resource type and name prefix
- Second custom role `reconciliationJobRole` (`storage.objects.get`, `storage.objects.create`) and service account `reconciliation-job-sa` in each project
- `reconciliation_window_access`: the second role bound with a resource prefix and a time window condition
- Expiring `roles/iam.serviceAccountTokenCreator` grants on each service account, so tests impersonate instead of using keys
- A verification script with 38 checks, 9 negative tests and a window drill that proves the time condition in both directions

## Configuration

### Buckets

| Environment | Bucket | Location |
|---|---|---|
| dev | `fintech-iam-dev-2607-docs` | `US-CENTRAL1` |
| staging | `fintech-iam-staging-2607-docs` | `US-CENTRAL1` |
| prod | `fintech-iam-prod-2607-docs` | `US-CENTRAL1` |

| Setting | Value |
|---|---|
| Uniform bucket-level access | On |
| Public access prevention | `enforced` |
| `force_destroy` | `false` |
| Labels | `env=<env>`, `workload=iam-least-privilege` |

| Test object | Who should read it |
|---|---|
| `documents/statement-001.txt` | Backend service account in the same environment |
| `internal/ledger-001.txt` | No service account |
| `reconciliation/*` | Reconciliation service account, inside the window |

**Why uniform bucket-level access?** IAM Conditions do not apply to Cloud Storage while object
ACLs are possible. With uniform bucket-level access on, IAM is the only way in, so the
condition is the whole story.

### Binding 1: backend runtime scope

| Item | Value |
|---|---|
| Resource | `google_project_iam_member.backend_runtime_access` |
| Role | `projects/fintech-iam-<env>-2607/roles/customAppRole` |
| Member | `serviceAccount:backend-microservice-sa@fintech-iam-<env>-2607.iam.gserviceaccount.com` |
| Condition title | `backend-runtime-scope` |

Condition expression (prod):
```
(resource.type == "storage.googleapis.com/Object" &&
 resource.name.startsWith("projects/_/buckets/fintech-iam-prod-2607-docs/objects/documents/"))
||
(resource.type == "sqladmin.googleapis.com/Instance" &&
 resource.name.startsWith("projects/fintech-iam-prod-2607/instances/backend-db"))
```

**Why two branches in one condition?** A binding has one condition and `customAppRole` holds
both storage and Cloud SQL permissions. If the expression only described objects, every Cloud
SQL check would evaluate false and the service could never connect. Each branch pins a resource
type and a name prefix, so neither branch can match the other service's resources.

**Why check `resource.type` as well as the name?** The name format differs per service. Pinning
the type means a prefix written for objects can never accidentally match something else with a
similar name.

### Binding 2: reconciliation nightly window

| Item | Value |
|---|---|
| Resource | `google_project_iam_member.reconciliation_window_access` |
| Role | `projects/fintech-iam-<env>-2607/roles/reconciliationJobRole` |
| Member | `serviceAccount:reconciliation-job-sa@fintech-iam-<env>-2607.iam.gserviceaccount.com` |
| Condition title | `reconciliation-nightly-window` |
| Window | 01:00 to 04:00 `Africa/Lagos` (start inclusive, end exclusive), every day |

Condition expression (prod):
```
resource.type == "storage.googleapis.com/Object" &&
resource.name.startsWith("projects/_/buckets/fintech-iam-prod-2607-docs/objects/reconciliation/") &&
request.time.getHours("Africa/Lagos") >= 1 &&
request.time.getHours("Africa/Lagos") < 4
```

**Why `Africa/Lagos` and not UTC?** The operations team works in Lagos time. CEL takes an IANA
zone name, so the window reads the same as the runbook, and Lagos has no daylight saving to
shift it twice a year.

### Custom role: `reconciliationJobRole`

| Permission | Why the job needs it |
|---|---|
| `storage.objects.get` | Read the previous run's report under `reconciliation/` |
| `storage.objects.create` | Write this run's report |

Left out on purpose: `storage.objects.delete`, so the job cannot remove a report or overwrite
an existing name (overwriting needs delete), and `storage.objects.list`, because each run knows
its own report names. Both permissions pass the Phase 1 guardrails; this role's allowed services
are `storage` only.

### Test impersonation

| Item | Value |
|---|---|
| Resource | `google_service_account_iam_member.test_impersonation` |
| Role | `roles/iam.serviceAccountTokenCreator` |
| Granted on | Each of the 6 service accounts (not the project) |
| Member | `user:danielolasupo02@gmail.com` (`var.impersonators`) |
| Condition | `request.time < timestamp("<impersonation_expiry>")`, 30 days from `prepare_tf.sh` |

Owner on a project does not include `iam.serviceAccounts.getAccessToken`, so testing as a
service account needs this grant. Granting it per service account, with an expiry, keeps it as
narrow as the access it is used to test.

### Terraform

| Item | Value |
|---|---|
| Root module | `terraform/phase-02/` |
| New file | `main.tf` (buckets and all three binding types) |
| Changed files | `iam.tf` (second role and service account), `variables.tf`, `guardrails.tf`, `outputs.tf` |
| New inputs | `impersonators`, `impersonation_expiry`, `reconciliation_window` (default 1 to 4), `time_zone` (default `Africa/Lagos`) |
| State | Copied from `terraform/phase-01` by `prepare_tf.sh`, still local |
| Expected first plan | `21 to add, 0 to change, 0 to destroy` (3 buckets, 3 roles, 3 SAs, 6 project bindings, 6 impersonation grants) |

| Input validation | Rejects |
|---|---|
| `reconciliation_window` | Fractional hours, `start_hour >= end_hour`, `end_hour > 24` (so no window across midnight) |
| `impersonators` | Anything other than `user:<email>` or `group:<email>`, including `allUsers` and service accounts |
| `impersonation_expiry` | Anything that is not an RFC 3339 UTC timestamp |

After this phase, `terraform/phase-02` is the live configuration. `verify_setup.sh` from Phase 1
now reports `has no project bindings yet` as failed for the backend service account, which is
the change this phase makes, not a regression.

### Cost

Three buckets holding a few hundred bytes each: well under a cent a month. IAM bindings,
conditions and custom roles cost nothing. No Cloud SQL instance is created, so the Cloud SQL
branch of the condition is checked by its expression, not by a live connection.

### Commands
The full command set is in [`scripts/phase-02/`](../scripts/phase-02/):

| Script | What it does |
|---|---|
| [`prepare_tf.sh`](../scripts/phase-02/prepare_tf.sh) | Copies state and values from phase-01, adds your account as impersonator with a 30-day expiry, runs `terraform init` |
| [`lib.sh`](../scripts/phase-02/lib.sh) | Shared helpers: names, single-permission Storage API calls as a service account, propagation waits, window maths |
| [`policy_query.py`](../scripts/phase-02/policy_query.py) | Answers questions about a policy JSON: binding present, any unconditional bindings, condition expression |
| [`seed_objects.sh`](../scripts/phase-02/seed_objects.sh) | Writes the two test objects to each docs bucket as you |
| [`verify_conditions.sh`](../scripts/phase-02/verify_conditions.sh) | Runs every check in the table below, including live reads and writes as each service account |
| [`failure_tests.sh`](../scripts/phase-02/failure_tests.sh) | Three bad inputs and six live denials, each expected to fail for a named reason |
| [`window_drill.sh`](../scripts/phase-02/window_drill.sh) | Denied, then opens the window to now and proves allowed, then restores and proves denied again |

Terraform for this phase is in [`terraform/phase-02/`](../terraform/phase-02/).

Run order, in Cloud Shell after uploading the zip (More > Upload):
```bash
cd ~
unzip -o gcp-iam-least-privilege-phase-02.zip -d phase-02-upload
cp -r phase-02-upload/gcp-iam-least-privilege/{terraform,scripts,docs} gcp-iam-least-privilege/
cd gcp-iam-least-privilege
find scripts/phase-02 terraform/phase-02 -type f | sort   # compare with the Commands table
chmod +x scripts/phase-02/*.sh

source .projects.env
./scripts/phase-02/prepare_tf.sh
cd terraform/phase-02 && terraform plan && terraform apply && cd ../..

./scripts/phase-02/seed_objects.sh
./scripts/phase-02/verify_conditions.sh
./scripts/phase-02/failure_tests.sh
./scripts/phase-02/window_drill.sh
```

## Verification

| Check | Command | Result |
|---|---|---|
| Terraform matches GCP | `terraform -chdir=terraform/phase-02 plan -detailed-exitcode` | Exit 0, `No changes.` |
| Bucket hardening, all three | `gcloud storage buckets describe gs://fintech-iam-prod-2607-docs` | `uniform_bucket_level_access: true`, `public_access_prevention: enforced` |
| Backend binding has its condition | `gcloud projects get-iam-policy fintech-iam-prod-2607 --format=json` | `customAppRole` with `backend-runtime-scope` |
| Reconciliation binding has its condition | same | `reconciliationJobRole` with `reconciliation-nightly-window` |
| No unconditional SA bindings | `policy_query.py unconditional` for both SAs, all three projects | Exit 0 |
| Impersonation grants expire | `gcloud iam service-accounts get-iam-policy <sa> --format=json` | Every binding has `test-impersonation-expiry` |
| Backend reads its prefix | `curl` to the Storage JSON API (`objects.get`, `alt=media`) with a token from `gcloud auth print-access-token --impersonate-service-account=backend-microservice-sa@...` | File contents printed |
| Reconciliation obeys the window | `verify_conditions.sh` writes under `reconciliation/` as the job | Denied outside 01:00-04:00, allowed inside |
| Full check | `./scripts/phase-02/verify_conditions.sh` | `Result: 38 passed, 0 failed` |
| Negative tests | `./scripts/phase-02/failure_tests.sh` | `Result: 9 passed, 0 failed, 0 skipped` (T9 skips if run inside the window) |
| Window drill | `./scripts/phase-02/window_drill.sh` (20 Dec 2026, 22:20 Lagos) | `Drill passed: denied, allowed, denied`; window 22:00-24:00 for the drill, back to 01:00-04:00 after, `terraform plan: No changes` |

The nine negative tests. Each live test makes one Storage API call that needs exactly one
permission, and passes only when the 403 names that permission:

| Test | Expected behaviour |
|---|---|
| T1 | Terraform rejects a reconciliation window of 05:00 to 02:00 |
| T2 | Terraform rejects `allUsers` as an impersonator |
| T3 | Terraform rejects `impersonation_expiry = "next month"` |
| T4 | Prod backend SA cannot read `internal/ledger-001.txt` (`storage.objects.get`) |
| T5 | Prod backend SA cannot list its own bucket (`storage.objects.list`) |
| T6 | Prod backend SA cannot write, even under `documents/` (`storage.objects.create`) |
| T7 | Prod backend SA cannot read the dev bucket's `documents/` (`storage.objects.get`) |
| T8 | Prod reconciliation SA cannot read `documents/`, at any hour (`storage.objects.get`) |
| T9 | Prod reconciliation SA cannot write `reconciliation/` outside the window (`storage.objects.create`) |

Propagation: the scripts poll for up to 7 minutes, the upper bound Google documents for
conditional binding changes, and print how long each change took to land.

Window drill timings (20 Dec 2026):

| Step | Result | Time after the step started |
|---|---|---|
| Write before opening the window | Denied (`storage.objects.create`) | 2s |
| Apply opening the window to 22:00-24:00 | `3 added, 0 changed, 3 destroyed` (the three reconciliation bindings replaced) | about 40s |
| Write after opening | Allowed | 1s after the apply finished |
| Apply restoring 01:00-04:00 | Applied | about 40s |
| Write after restoring | Denied | 1s after the apply finished |

The change was live by the time each apply finished, well inside the documented 7 minutes. The
`[HH:MM:SS]` stamps in the drill output are Cloud Shell's clock, which is UTC: `21:20` there is
22:20 in Lagos, which is why the drill window is 22:00-24:00.

### Screenshots

**Conditional bindings in prod IAM**
![Conditional bindings in prod](../screenshots/05-conditional-bindings-prod.png)

**Condition verification passes**
![Condition verification passes](../screenshots/06-verify-conditions-pass.png)

**Failure tests pass**
![Failure tests pass](../screenshots/07-failure-tests-pass.png)

**Window drill: denied, allowed, denied**
![Window drill passes](../screenshots/08-window-drill-pass.png)

| File | Capture | Link |
|---|---|---|
| `05-conditional-bindings-prod.png` | Prod IAM page, View by principals: both service accounts with their custom role and the condition name shown beside it (`backend-runtime-scope`, `reconciliation-nightly-window`) | https://console.cloud.google.com/iam-admin/iam?project=fintech-iam-prod-2607 |
| `06-verify-conditions-pass.png` | Terminal: `verify_conditions.sh` from the window lines through the prod block down to `38 passed, 0 failed` | Terminal |
| `07-failure-tests-pass.png` | Terminal: `failure_tests.sh` from T4 down to the result, with the `does not have storage.objects.* access` lines visible | Terminal |
| `08-window-drill-pass.png` | Terminal: `window_drill.sh` from `Deployed window` down to `Drill passed`, with the three `denied/allowed after Ns` timings | Terminal |

## Notes & Issues

### Issue: window drill timed out with the window open
**Symptom**
```
[20:49:12] 2/3 Opening the window to cover now
Apply complete! Resources: 3 added, 0 changed, 3 destroyed.
  timed out after 420s: write reconciliation/drill-inside.csv
[ERROR] Write still denied after opening the window
```

**Cause:** The deployed condition was correct (`getHours("Africa/Lagos") >= 22 && < 24` at
22:00 Lagos). The test tool was not. The drill wrote with `gcloud storage cp`, which lists the
bucket before it uploads, so the write failed on `storage.objects.list`, a permission the role
leaves out on purpose. The same upload straight to the JSON API succeeded with `create` alone:
```
ERROR: (gcloud.storage.cp) ... does not have storage.objects.list access to the Google Cloud Storage bucket.
--- direct API
"name": "reconciliation/diag-api-1797801125.csv",
```
The same flaw hid in the negative tests. They accepted a denial on any of `get`, `list` or
`create`, so T6 and T9 (writes) passed on the `list` denial, not the `create` denial they exist to
prove.

**Fix:** The helpers in `lib.sh` now call the Storage JSON API with an impersonated token: one
call, one permission. Every live test and every `wait_denied` names the single permission it
expects, so a denial for any other reason fails the test.

**Lesson:** A negative test that accepts more than one reason for failing can pass for the wrong
one. Check what a tool does under the hood before trusting its error, and assert the exact denial.

## Decisions

### 1. The runtime service is scoped by resource, not by time
The brief's example puts a business-hours window on the service account. A backend that serves
customers stops working at 18:00 under that rule, which in a bank is an outage. The backend gets
a resource condition (one prefix, one bucket, one instance name prefix) that holds at every
hour, and the time window goes where time is the real constraint.

### 2. A nightly reconciliation job carries the time window
Reconciliation runs once a night, in a known slot. Outside 01:00 to 04:00 nobody should be
writing reports as that identity, so a stolen token or a misfiring scheduler at 14:00 gets a 403
instead of a write.

### 3. A second custom role for the second job
`reconciliationJobRole` is the brief's second custom role. Reusing `customAppRole` would have
given the batch job Cloud SQL access it never uses, and added `create` to the backend. Two jobs
with different needs get two roles.

### 4. `google_project_iam_member` with a bucket name in the condition
The brief asks for a project-level `google_project_iam_member`. A project binding on its own would
reach every bucket in the project, so the condition names the bucket in the resource prefix.
The result is as narrow as a bucket-level binding, and the project policy stays the single place
to audit in Phase 4.

### 5. No list permission on either identity
Both jobs fetch objects by names they already have. Without `storage.objects.list` a
compromised identity cannot discover what else sits under its prefix, which T5 proves.

### 6. No Cloud SQL instance
The smallest instance would use most of the $10 budget in a month on its own. The Cloud SQL
branch is still in the condition, pinned to `backend-db*` in the service's own project, and is
checked by its expression. A live connection test belongs in a project with a database to test.

### 7. Impersonation with an expiry, not keys
Testing as a service account needs either a key or token creator. Keys are long-lived files;
`serviceAccountTokenCreator` with a 30-day `request.time` condition issues one-hour tokens and
stops working on its own. The Phase 7 just-in-time workflow replaces even this standing grant.

### 8. Live tests call the Storage API directly, one permission per call
A denied impersonation, or a denial on some other permission, also exits non-zero. If the tests
only checked exit codes, the wrong failure would pass as the right one. Each live test makes a
single JSON API call (`objects.get`, `objects.list` or an upload), and passes only when the 403
names the one permission that call needs. A preflight waits for impersonation to work before any
live test runs. The first version used `gcloud storage` and accepted any of the three
permissions; see the issue below for what that hid.

### 12. No `storage.objects.list` just to make gcloud work
`gcloud storage cp` lists the bucket before uploading. Adding `list` to `reconciliationJobRole`
would make the CLI work, and would also let the job enumerate the whole bucket, past its own
prefix. The real job uploads through a client library or the API, which needs only `create`, so
the role stays as it is and the tests use the API the job uses.

### 9. The window drill restores itself
Proving a time condition means proving both sides of it. The drill moves the window to the
current hour with a `-var` override, then applies the committed values again. A trap restores
the window even if a step fails, and the drill ends by checking `terraform plan` shows no
changes, so prod never stays open.

### 10. No windows across midnight
`getHours() >= 22 && getHours() < 2` can never be true. Supporting it needs an `||` form, and the
real window (01:00 to 04:00) does not need it, so validation rejects it instead (T1) rather than
letting a dead condition deploy silently.

### 11. State copied forward per phase
Each phase folder has its own local state, so `prepare_tf.sh` copies phase-01's state in before
the first plan. That first plan must show only additions. If it ever shows Phase 1 resources being
recreated, the state copy was missed, and applying would fail on names that already exist.