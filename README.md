# GCP IAM Least-Privilege Framework

Terraform-managed IAM for a fictional fintech backend across dev, staging and prod. Each
environment gets its own project, a custom role with only the permissions the backend
microservice needs, and a dedicated service account with no keys. Plan-time guardrails reject
privilege escalation permissions before they reach GCP.

## Phases

Each phase has its own write-up with configuration, verification results, issues hit and
decisions.

| # | Phase | Doc |
|---|---|---|
| 1 | Environment setup, custom role and service account | [01](docs/01-environment-and-identity-setup.md) |
| 2 | IAM Conditions | |
| 3 | Multi-environment module | |
| 4 | Policy analysis and audit script | |
| 5 | CI/CD IAM audit gate | |
| 6 | Security documentation | |
| 7 | Just-in-time access workflow (stretch) | |

## Repository layout

```
terraform/phase-01 ... phase-07   Terraform per phase; the highest phase is the current configuration
scripts/phase-01 ... phase-07     Setup, verification and failure tests per phase
docs/                             One write-up per phase, numbered 01 to 07
screenshots/                      Evidence, numbered continuously across phases
```

Brief paths map to phase folders: `terraform/iam.tf` is `terraform/phase-01/iam.tf`, and
`modules/iam` arrives in `terraform/phase-03/modules/iam`.

## Quick start

```bash
./scripts/phase-01/create-projects.sh
source .projects.env
HEADLESS=1 ./scripts/phase-01/setup_env.sh
./scripts/phase-01/create-budget.sh

cd terraform/phase-01 && terraform init && terraform apply && cd ../..

./scripts/phase-01/verify_setup.sh
./scripts/phase-01/failure_tests.sh
```
