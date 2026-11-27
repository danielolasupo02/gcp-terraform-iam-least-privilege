"""Phase 01: prove the Python client library can read IAM policy in each project using ADC.

The JIT access script (stretch goal) uses the same client to change bindings, so this checks the
auth path it will rely on.

Usage: python scripts/phase-01/verify_python_auth.py <project-id> [<project-id> ...]
Exit 0 on success, 1 on any auth or permission problem.
"""
import sys

import google.auth
from google.api_core import exceptions
from google.auth.exceptions import DefaultCredentialsError
from google.cloud import resourcemanager_v3


def main(project_ids: list[str]) -> int:
    try:
        creds, adc_project = google.auth.default()
    except DefaultCredentialsError as err:
        print(f"[FAIL] No Application Default Credentials: {err}")
        return 1

    principal = getattr(creds, "service_account_email", None) or "user credentials"
    print(f"ADC principal     : {principal}")
    print(f"ADC quota project : {getattr(creds, 'quota_project_id', None)}")
    print(f"ADC default proj  : {adc_project}")

    client = resourcemanager_v3.ProjectsClient()
    failed = 0
    for project_id in project_ids:
        try:
            policy = client.get_iam_policy(resource=f"projects/{project_id}")
        except exceptions.PermissionDenied as err:
            print(f"[FAIL] {project_id}: 403 (API disabled or missing IAM?): {err.message}")
            failed += 1
            continue
        except exceptions.NotFound as err:
            print(f"[FAIL] {project_id}: 404, project not found: {err.message}")
            failed += 1
            continue
        except exceptions.GoogleAPICallError as err:
            print(f"[FAIL] {project_id}: {err}")
            failed += 1
            continue
        print(f"[PASS] {project_id}: IAM policy readable, {len(policy.bindings)} binding(s), etag {policy.etag.hex()[:8]}")

    return 1 if failed else 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1:]))
