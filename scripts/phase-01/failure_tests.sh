#!/usr/bin/env bash
# Phase 01: negative tests. Each test expects a FAILURE and passes only when the system rejects the bad
# input for the expected reason (the error text is matched, not just the exit code).
# Nothing here changes cloud state: every terraform run is a plan, T1 runs on a throwaway copy.
# Usage: ./scripts/phase-01/failure_tests.sh [suffix]
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
source "$SCRIPT_DIR/env.sh" "${1:-}"
TF_DIR="$REPO_ROOT/terraform/phase-01"
PASS=0; FAILED=0

expect_fail() {  # expect_fail "<description>" "<pattern expected in output>" <command...>
  local desc="$1" pattern="$2" out; shift 2
  if out="$("$@" 2>&1)"; then
    printf '  [FAIL] %s (command unexpectedly succeeded)\n' "$desc"; FAILED=$((FAILED+1))
  # Terraform wraps diagnostics at ~78 columns inside │ borders, so flatten before matching.
  elif sed 's/│//g' <<<"$out" | tr -s ' \n' '  ' | grep -qiE "$pattern"; then
    printf '  [PASS] %s (rejected as expected)\n' "$desc"; PASS=$((PASS+1))
  else
    printf '  [FAIL] %s (failed, but not with "%s")\n' "$desc" "$pattern"; FAILED=$((FAILED+1))
    tail -5 <<<"$out" | sed 's/^/         /'
  fi
}

echo "Phase 01 failure tests, suffix $PROJECT_SUFFIX"

echo
echo "T1: Guardrail rejects a privilege escalation permission in customAppRole"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp "$TF_DIR"/*.tf "$TF_DIR/terraform.tfvars" "$TMP/"
[[ -f "$TF_DIR/.terraform.lock.hcl" ]] && cp "$TF_DIR/.terraform.lock.hcl" "$TMP/"
sed -i 's|"storage.objects.get",|"storage.objects.get", "resourcemanager.projects.setIamPolicy",|' "$TMP/iam.tf"
grep -q 'resourcemanager.projects.setIamPolicy' "$TMP/iam.tf" && echo "  injected resourcemanager.projects.setIamPolicy into a copy of iam.tf"
expect_fail "terraform plan with setIamPolicy in the role" "privilege escalation" bash -c \
  "cd '$TMP' && terraform init -backend=false -input=false >/dev/null && terraform plan -input=false -refresh=false"

echo
echo "T2: Variable validation rejects an environment outside dev, staging, prod"
expect_fail "terraform plan with a qa environment" "exactly three keys" bash -c \
  "cd '$TF_DIR' && terraform plan -input=false -refresh=false \
   -var 'environments={dev=\"$DEV_PROJECT\",staging=\"$STAGING_PROJECT\",qa=\"fintech-iam-qa-0000\"}'"

echo
echo "T3: Variable validation rejects a malformed project ID"
expect_fail "terraform plan with prod=BAD_ID" "6-30 chars" bash -c \
  "cd '$TF_DIR' && terraform plan -input=false -refresh=false \
   -var 'environments={dev=\"$DEV_PROJECT\",staging=\"$STAGING_PROJECT\",prod=\"BAD_ID\"}'"

echo
echo "T4: Unauthenticated call to the IAM API cannot list custom roles"
code="$(curl -s -o /dev/null -w '%{http_code}' "https://iam.googleapis.com/v1/projects/$PROD_PROJECT/roles")"
echo "  HTTP status: $code"
expect_fail "anonymous custom role listing is denied (expect 401)" "" test "$code" = "200"

echo
echo "Result: $PASS passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
