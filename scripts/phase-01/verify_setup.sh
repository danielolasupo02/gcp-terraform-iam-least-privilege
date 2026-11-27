#!/usr/bin/env bash
# Phase 01: verify the environment and the Definition of Done. Read-only; safe to run repeatedly.
# Run after terraform apply.
# Usage: ./scripts/phase-01/verify_setup.sh [suffix]
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
source "$SCRIPT_DIR/env.sh" "${1:-}"
PY="$REPO_ROOT/.venv/bin/python"
TF_DIR="$REPO_ROOT/terraform/phase-01"
SA_ID="backend-microservice-sa"
ROLE_ID="customAppRole"
EXPECTED_PERMS="cloudsql.instances.connect,cloudsql.instances.get,storage.objects.get"
PASS=0; FAILED=0

check() {  # check "<description>" <command...>
  local desc="$1"; shift
  if "$@" >/dev/null 2>&1; then
    printf '  [PASS] %s\n' "$desc"; PASS=$((PASS+1))
  else
    printf '  [FAIL] %s\n' "$desc"; FAILED=$((FAILED+1))
  fi
}

all_apis_enabled() {  # prints any missing API to stderr
  local pid="$1" missing
  missing="$(comm -23 \
    <(grep -vE '^\s*(#|$)' "$SCRIPT_DIR/apis.txt" | sort) \
    <(gcloud services list --enabled --project="$pid" --format='value(config.name)' | sort))"
  [[ -z "$missing" ]] || { echo "missing: $missing" >&2; return 1; }
}

role_permissions() {
  gcloud iam roles describe "$ROLE_ID" --project="$1" --format=json \
    | python3 -c "import json,sys;print(','.join(sorted(json.load(sys.stdin).get('includedPermissions',[]))))"
}

sa_bindings() {  # roles granted to the SA on its own project
  gcloud projects get-iam-policy "$1" --flatten='bindings[].members' \
    --filter="bindings.members:serviceAccount:$2" --format='value(bindings.role)'
}

echo "Phase 01 verification, suffix $PROJECT_SUFFIX"
echo "Run at: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

echo
echo "gcloud configuration"
ACTIVE="$(gcloud auth list --filter=status:ACTIVE --format='value(account)' 2>/dev/null)"
CFG_PROJECT="$(gcloud config get-value project 2>/dev/null)"
echo "  active account : ${ACTIVE:-<none>}"
echo "  config project : ${CFG_PROJECT:-<none>}"
check "Active gcloud account is set"              test -n "$ACTIVE"
check "gcloud core/project is dev ($DEV_PROJECT)" test "$CFG_PROJECT" = "$DEV_PROJECT"

echo
echo "Application Default Credentials"
ADC_FILE="${CLOUDSDK_CONFIG:-$HOME/.config/gcloud}/application_default_credentials.json"
QUOTA="$(python3 -c "import json,sys;print(json.load(open(sys.argv[1])).get('quota_project_id',''))" "$ADC_FILE" 2>/dev/null)"
echo "  quota project  : ${QUOTA:-<none>}"
check "ADC can mint an access token"               gcloud auth application-default print-access-token
check "ADC quota project is dev"                   test "$QUOTA" = "$DEV_PROJECT"

for env in "${ENVS[@]}"; do
  pid="$(project_for "$env")"
  echo
  echo "Project: $pid"
  check "$env project is ACTIVE" \
    test "$(gcloud projects describe "$pid" --format='value(lifecycleState)')" = "ACTIVE"
  check "$env billing is enabled" \
    test "$(gcloud billing projects describe "$pid" --format='value(billingEnabled)')" = "True"
  check "$env label env=$env" \
    test "$(gcloud projects describe "$pid" --format='value(labels.env)')" = "$env"
  check "$env all $(grep -cvE '^\s*(#|$)' "$SCRIPT_DIR/apis.txt") APIs enabled" all_apis_enabled "$pid"
done

echo
echo "Terraform"
check "terraform >= 1.5 installed" bash -c \
  'v=$(terraform version -json | python3 -c "import json,sys;print(json.load(sys.stdin)[\"terraform_version\"])"); \
   python3 -c "import sys;a=tuple(map(int,sys.argv[1].split(\".\")[:2]));sys.exit(0 if a>=(1,5) else 1)" "$v"'
check "terraform/phase-01 validates" bash -c \
  "cd '$TF_DIR' && terraform init -input=false >/dev/null && terraform validate"
# -detailed-exitcode: 0 = no changes, 2 = drift, 1 = error
check "terraform plan shows no changes" bash -c \
  "cd '$TF_DIR' && terraform plan -input=false -detailed-exitcode"

for env in "${ENVS[@]}"; do
  pid="$(project_for "$env")"
  sa="${SA_ID}@${pid}.iam.gserviceaccount.com"
  perms="$(role_permissions "$pid" 2>/dev/null)"
  echo
  echo "Identity: $env"
  echo "  $ROLE_ID   : ${perms:-<not found>}"
  echo "  service acct    : $sa"
  check "$env $ROLE_ID has exactly the 3 expected permissions" test "$perms" = "$EXPECTED_PERMS"
  check "$env $ROLE_ID stage is GA" \
    test "$(gcloud iam roles describe "$ROLE_ID" --project="$pid" --format='value(stage)')" = "GA"
  check "$env service account exists and is enabled" \
    test "$(gcloud iam service-accounts describe "$sa" --project="$pid" --format='value(disabled)')" != "True"
  check "$env service account has 0 user-managed keys" \
    test -z "$(gcloud iam service-accounts keys list --iam-account="$sa" --project="$pid" --managed-by=user --format='value(name)')"
  check "$env service account has no project bindings yet" test -z "$(sa_bindings "$pid" "$sa")"
done

echo
echo "Python client"
check "Python reads IAM policy in all 3 projects via ADC" "$PY" "$SCRIPT_DIR/verify_python_auth.py" \
  "$DEV_PROJECT" "$STAGING_PROJECT" "$PROD_PROJECT"

echo
echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
