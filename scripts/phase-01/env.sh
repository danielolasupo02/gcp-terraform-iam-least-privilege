#!/usr/bin/env bash
# Phase 01: shared project naming, sourced by the other scripts. Not run directly.
# Resolves the three environment project IDs from a four-digit suffix:
#   1. first argument to the calling script, else
#   2. PROJECT_SUFFIX in the environment, else
#   3. .projects.env at the repo root (written by create-projects.sh)

_ENV_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$_ENV_LIB_DIR/../.." && pwd)"

if [[ -z "${PROJECT_SUFFIX:-}" && -f "$REPO_ROOT/.projects.env" ]]; then
  # shellcheck disable=SC1091
  source "$REPO_ROOT/.projects.env"
fi
PROJECT_SUFFIX="${1:-${PROJECT_SUFFIX:-}}"
PROJECT_PREFIX="${PROJECT_PREFIX:-fintech-iam}"
ENVS=(dev staging prod)

if [[ -z "$PROJECT_SUFFIX" ]]; then
  echo "No project suffix. Run create-projects.sh first, or pass the suffix: $0 <suffix>" >&2
  exit 1
fi

project_for() { printf '%s-%s-%s' "$PROJECT_PREFIX" "$1" "$PROJECT_SUFFIX"; }

DEV_PROJECT="$(project_for dev)"
STAGING_PROJECT="$(project_for staging)"
PROD_PROJECT="$(project_for prod)"
export PROJECT_SUFFIX DEV_PROJECT STAGING_PROJECT PROD_PROJECT
