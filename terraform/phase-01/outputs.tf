output "projects" {
  description = "Project ID and number per environment"
  value = {
    for env, p in data.google_project.env : env => {
      project_id     = p.project_id
      project_number = p.number
    }
  }
}

output "custom_app_role_names" {
  description = "Full role names, used in phase 02 bindings"
  value       = { for env, r in google_project_iam_custom_role.custom_app_role : env => r.name }
}

output "custom_app_role_permissions" {
  value = sort(local.backend_permissions)
}

output "backend_service_accounts" {
  description = "Backend service account email per environment"
  value       = { for env, sa in google_service_account.backend_service_account : env => sa.email }
}

output "enabled_apis" {
  value = sort(var.required_apis)
}
