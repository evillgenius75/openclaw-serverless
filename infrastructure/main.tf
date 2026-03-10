terraform {
  required_version = ">= 1.5"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 7.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.0"
    }
  }

  # Configure your GCS backend bucket before running terraform init.
  # Create the bucket manually or use an existing one.
  #
  # backend "gcs" {
  #   bucket = "your-terraform-state-bucket"
  #   prefix = "openclaw-serverless"
  # }

}

provider "google" {
  project = var.project_id
  region  = var.region
}

locals {
  tenants = yamldecode(file("${path.module}/../tenants.yaml"))["tenants"]

  # Tenants with Telegram enabled
  telegram_tenants = { for k, v in local.tenants : k => v if try(v.telegram_enabled, false) }

  # Tenants with Slack enabled
  slack_tenants = { for k, v in local.tenants : k => v if try(v.slack_enabled, false) }
}

# ---------------------------------------------------------------------------
# Shared: Artifact Registry
# ---------------------------------------------------------------------------
resource "google_artifact_registry_repository" "openclaw_serverless" {
  location      = var.region
  repository_id = "openclaw-serverless"
  format        = "DOCKER"

  labels = {
    managed_by = "terraform"
    component  = "openclaw-serverless"
  }
}

# ---------------------------------------------------------------------------
# Shared: Secret Manager — Anthropic API key
# ---------------------------------------------------------------------------
resource "google_secret_manager_secret" "anthropic_api_key" {
  secret_id = "openclaw-sl-anthropic-api-key"

  replication {
    auto {}
  }

  labels = {
    managed_by = "terraform"
    component  = "openclaw-serverless"
  }
}
