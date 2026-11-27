#!/usr/bin/env bash
# Phase 01: create the dev, staging and prod projects with one shared random suffix,
# label them, link each to an open billing account and set dev as the gcloud default.
# Usage: ./scripts/phase-01/create-projects.sh [suffix]
# Pick the billing account explicitly: BILLING_ACCOUNT=XXXXXX-XXXXXX-XXXXXX ./scripts/phase-01/create-projects.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PREFIX="${PROJECT_PREFIX:-fintech-iam}"
SUFFIX="${1:-$(printf '%04d' $((RANDOM % 10000)))}"

log()  { printf '\n[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
fail() { printf '\n[ERROR] %s\n' "$*" >&2; exit 1; }

BILLING_ACCOUNT="${BILLING_ACCOUNT:-$(gcloud billing accounts list --filter=open=true \
  --format='value(name)' --limit=1 | sed 's#billingAccounts/##')}"
[[ -z "$BILLING_ACCOUNT" ]] && fail "No open billing account found. Set BILLING_ACCOUNT."
echo "Billing account: $BILLING_ACCOUNT"
echo "Project suffix : $SUFFIX"

for env in dev staging prod; do
  pid="${PREFIX}-${env}-${SUFFIX}"
  log "$env: $pid"

  if gcloud projects describe "$pid" >/dev/null 2>&1; then
    echo "Project exists, skipping create"
  else
    gcloud projects create "$pid" \
      --name="Fintech IAM ${env^}" \
      --labels="env=${env},workload=iam-least-privilege"
  fi

  if [[ "$(gcloud billing projects describe "$pid" --format='value(billingEnabled)')" == "True" ]]; then
    echo "Billing already linked"
  else
    gcloud billing projects link "$pid" --billing-account="$BILLING_ACCOUNT" \
      || fail "Billing link failed for $pid. If the error mentions a quota, the billing account has hit its project limit: unlink an old project or request a quota increase, then rerun with: $0 $SUFFIX"
  fi
done

log "Setting dev as the gcloud default project"
gcloud config set project "${PREFIX}-dev-${SUFFIX}"

cat > "$REPO_ROOT/.projects.env" <<EOF
export PROJECT_SUFFIX=${SUFFIX}
export DEV_PROJECT=${PREFIX}-dev-${SUFFIX}
export STAGING_PROJECT=${PREFIX}-staging-${SUFFIX}
export PROD_PROJECT=${PREFIX}-prod-${SUFFIX}
EOF
echo "Wrote .projects.env"

TFVARS="$REPO_ROOT/terraform/phase-01/terraform.tfvars"
if [[ -f "$TFVARS" ]]; then
  echo "terraform/phase-01/terraform.tfvars exists, left unchanged"
else
  cat > "$TFVARS" <<EOF
environments = {
  dev     = "${PREFIX}-dev-${SUFFIX}"
  staging = "${PREFIX}-staging-${SUFFIX}"
  prod    = "${PREFIX}-prod-${SUFFIX}"
}
region = "us-central1"
EOF
  echo "Wrote terraform/phase-01/terraform.tfvars"
fi

log "Done. Next: source .projects.env && ./scripts/phase-01/setup_env.sh"
