#!/usr/bin/env bash
# Phase 01: authenticate gcloud + ADC, set project config, check billing, enable APIs in all
# three environments, prepare the Python venv.
# Usage: ./scripts/phase-01/setup_env.sh [suffix]
# Headless machine (no browser): HEADLESS=1 ./scripts/phase-01/setup_env.sh [suffix]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
source "$SCRIPT_DIR/env.sh" "${1:-}"
BROWSER_FLAG=()
[[ "${HEADLESS:-0}" == "1" ]] && BROWSER_FLAG=(--no-launch-browser)

log()  { printf '\n[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
fail() { printf '\n[ERROR] %s\n' "$*" >&2; exit 1; }

log "1/7 Checking local tooling"
for bin in gcloud terraform python3 curl; do
  command -v "$bin" >/dev/null || fail "$bin not found on PATH"
done
gcloud --version | head -1
terraform version | head -1
python3 --version

log "2/7 gcloud user login"
ACTIVE="$(gcloud auth list --filter=status:ACTIVE --format='value(account)' 2>/dev/null || true)"
if [[ -z "$ACTIVE" ]]; then
  gcloud auth login "${BROWSER_FLAG[@]}"
  ACTIVE="$(gcloud auth list --filter=status:ACTIVE --format='value(account)')"
fi
echo "Active account: $ACTIVE"

log "3/7 Setting gcloud config (dev project)"
for env in "${ENVS[@]}"; do
  pid="$(project_for "$env")"
  gcloud projects describe "$pid" --format='value(projectId)' >/dev/null \
    || fail "Project $pid not found or $ACTIVE has no access. Run create-projects.sh first."
done
# No compute/region: gcloud validates it against the Compute API and prompts to enable Compute, which this project never uses.
gcloud config set project "$DEV_PROJECT"

log "4/7 Application Default Credentials (used by Terraform and Python)"
# Check the file, not print-access-token: Cloud Shell's metadata server hands out a token even with no ADC file,
# and set-quota-project then fails because there is no file to write the quota project into.
ADC_FILE="${CLOUDSDK_CONFIG:-$HOME/.config/gcloud}/application_default_credentials.json"
if [[ ! -f "$ADC_FILE" ]]; then
  gcloud auth application-default login "${BROWSER_FLAG[@]}"
fi
# Without a quota project, client libraries bill API quota to a Google-owned project and some calls 403.
gcloud auth application-default set-quota-project "$DEV_PROJECT"

log "5/7 Checking billing is linked in every environment"
for env in "${ENVS[@]}"; do
  pid="$(project_for "$env")"
  billing="$(gcloud billing projects describe "$pid" --format='value(billingEnabled)' 2>/dev/null || echo unknown)"
  echo "$pid billingEnabled=$billing"
  [[ "$billing" == "True" ]] || fail "Billing is not enabled on $pid. Rerun create-projects.sh $PROJECT_SUFFIX."
done

log "6/7 Enabling required APIs in every environment"
mapfile -t APIS < <(grep -vE '^\s*(#|$)' "$SCRIPT_DIR/apis.txt")
for env in "${ENVS[@]}"; do
  pid="$(project_for "$env")"
  echo "$pid: ${#APIS[@]} APIs"
  gcloud services enable "${APIS[@]}" --project="$pid"
done

log "7/7 Python virtual environment"
python3 -m venv "$REPO_ROOT/.venv"
"$REPO_ROOT/.venv/bin/pip" install --quiet --upgrade pip
"$REPO_ROOT/.venv/bin/pip" install --quiet -r "$REPO_ROOT/requirements.txt"
"$REPO_ROOT/.venv/bin/python" -c "from google.cloud import resourcemanager_v3; print('google-cloud-resource-manager OK')"

log "Setup complete. Next: ./scripts/phase-01/create-budget.sh, then terraform apply in terraform/phase-01"
