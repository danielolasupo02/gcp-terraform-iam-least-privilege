terraform {
  required_version = ">= 1.5"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.0, < 8.0"
    }
  }

  # Local state for phase 01. The CI job in phase 05 needs shared state, so a GCS backend comes in before then.
}

# Every resource sets its own project from var.environments. The provider project is only the
# default for quota and for anything that forgets to set one, so it points at dev, never prod.
provider "google" {
  project = var.environments["dev"]
  region  = var.region
}
