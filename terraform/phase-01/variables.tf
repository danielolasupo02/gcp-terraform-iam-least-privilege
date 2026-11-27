variable "environments" {
  type        = map(string)
  description = "Environment name to GCP project ID. Exactly dev, staging and prod."

  validation {
    condition = (
      length(var.environments) == 3 &&
      alltrue([for env in keys(var.environments) : contains(["dev", "staging", "prod"], env)])
    )
    error_message = "The environments map must have exactly three keys: dev, staging and prod."
  }

  validation {
    condition     = alltrue([for id in values(var.environments) : can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", id))])
    error_message = "Each project ID must be 6-30 chars, lowercase letters, digits or hyphens, start with a letter."
  }
}

variable "region" {
  type        = string
  description = "Default region for the provider"
  default     = "us-central1"
}

variable "required_apis" {
  type        = set(string)
  description = "APIs every environment project depends on across all phases. Keep in step with scripts/phase-01/apis.txt."
  default = [
    "serviceusage.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "logging.googleapis.com",
    "storage.googleapis.com",
    "sqladmin.googleapis.com",
    "cloudasset.googleapis.com",
    "policyanalyzer.googleapis.com",
    "recommender.googleapis.com",
    "sts.googleapis.com",
  ]
}
