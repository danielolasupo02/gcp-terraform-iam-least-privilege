# Rules every custom role in this repo is checked against at plan time.
# A role that breaks one fails `terraform plan` before anything reaches GCP.

locals {
  # Permissions that let an identity grant itself or others more access, or act as another identity.
  # None of these belong in an application role.
  escalation_permissions = [
    "resourcemanager.projects.setIamPolicy",
    "iam.roles.create",
    "iam.roles.update",
    "iam.serviceAccounts.actAs",
    "iam.serviceAccounts.getAccessToken",
    "iam.serviceAccounts.getOpenIdToken",
    "iam.serviceAccounts.implicitDelegation",
    "iam.serviceAccounts.signBlob",
    "iam.serviceAccounts.signJwt",
    "iam.serviceAccountKeys.create",
    "storage.buckets.setIamPolicy",
  ]

  # The backend microservice reads objects and connects to Cloud SQL. Nothing else.
  backend_allowed_services = ["storage", "cloudsql"]
}
