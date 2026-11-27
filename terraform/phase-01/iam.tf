# Phase 01: identity resources only. Workload resources (buckets, bindings) live in main.tf from phase 02,
# so who exists and what they can do is reviewed separately from what gets deployed.

locals {
  backend_permissions = [
    "storage.objects.get",        # read a known object; no list, so the service cannot enumerate the bucket
    "cloudsql.instances.connect", # open a connection through the Cloud SQL connector or Auth Proxy
    "cloudsql.instances.get",     # the connector reads instance metadata (IP, CA cert) before it connects
  ]
}

resource "google_project_iam_custom_role" "custom_app_role" {
  for_each = var.environments

  project     = each.value
  role_id     = "customAppRole"
  title       = "Custom Application Role"
  description = "Least-privilege role for backend microservice (${each.key})"
  stage       = "GA"
  permissions = local.backend_permissions

  lifecycle {
    precondition {
      condition = alltrue([
        for p in local.backend_permissions :
        !contains(local.escalation_permissions, p) && !endswith(p, ".setIamPolicy")
      ])
      error_message = "The customAppRole contains a privilege escalation permission. Remove it; see guardrails.tf."
    }

    precondition {
      condition = alltrue([
        for p in local.backend_permissions :
        contains(local.backend_allowed_services, split(".", p)[0])
      ])
      error_message = "The customAppRole may only hold storage.* and cloudsql.* permissions."
    }
  }
}

resource "google_service_account" "backend_service_account" {
  for_each = var.environments

  project      = each.value
  account_id   = "backend-microservice-sa"
  display_name = "Backend Microservice Service Account"
  description  = "Runtime identity for the backend microservice in ${each.key}. No keys; bound in phase 02."

  depends_on = [google_project_service.required]
}
