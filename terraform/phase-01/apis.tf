# Phase 01: put API enablement under Terraform so it is declared, not just clicked.
# setup_env.sh enables the same APIs with gcloud first (Terraform needs serviceusage to be on).
# Terraform then adopts them, so a disabled API in any environment shows up as drift.

locals {
  project_apis = {
    for pair in setproduct(keys(var.environments), var.required_apis) :
    "${pair[0]}/${pair[1]}" => { env = pair[0], api = pair[1] }
  }
}

data "google_project" "env" {
  for_each   = var.environments
  project_id = each.value
}

resource "google_project_service" "required" {
  for_each = local.project_apis

  project = var.environments[each.value.env]
  service = each.value.api

  # Never switch APIs off on destroy. Disabling IAM or Cloud Resource Manager on prod would be an outage.
  disable_on_destroy         = false
  disable_dependent_services = false
}
