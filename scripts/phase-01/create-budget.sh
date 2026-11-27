#!/usr/bin/env bash
# Phase 01: one billing budget covering dev, staging and prod, with alerts at 50%, 90% and 100%.
# Usage: ./scripts/phase-01/create-budget.sh [suffix] [amount-usd]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
source "$SCRIPT_DIR/env.sh" "${1:-}"
AMOUNT="${2:-10}"
NAME="iam-least-privilege-${PROJECT_SUFFIX}"

BILLING_ACCOUNT="$(gcloud billing projects describe "$DEV_PROJECT" \
  --format='value(billingAccountName)' | sed 's#billingAccounts/##')"
[[ -z "$BILLING_ACCOUNT" ]] && { echo "No billing account linked to $DEV_PROJECT"; exit 1; }

# The Budgets API is called through the ADC quota project (dev), so it must be on there.
gcloud services enable billingbudgets.googleapis.com --project="$DEV_PROJECT"

if gcloud billing budgets list --billing-account="$BILLING_ACCOUNT" \
     --format='value(displayName)' | grep -qx "$NAME"; then
  echo "Budget $NAME already exists, nothing to do"
  exit 0
fi

gcloud billing budgets create \
  --billing-account="$BILLING_ACCOUNT" \
  --display-name="$NAME" \
  --budget-amount="${AMOUNT}USD" \
  --filter-projects="projects/${DEV_PROJECT},projects/${STAGING_PROJECT},projects/${PROD_PROJECT}" \
  --threshold-rule=percent=0.5 \
  --threshold-rule=percent=0.9 \
  --threshold-rule=percent=1.0

echo "Created budget $NAME (${AMOUNT} USD) over dev, staging and prod on billing account $BILLING_ACCOUNT"
