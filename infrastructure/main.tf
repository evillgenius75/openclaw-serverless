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
  tenants_yaml = yamldecode(file("${path.module}/../tenants.yaml"))

  tenants = local.tenants_yaml["tenants"]

  defaults_yaml = try(local.tenants_yaml["defaults"], {})

  # Global model defaults from tenants.yaml with Terraform variable fallbacks
  model_defaults = {
    primary = try(
      local.defaults_yaml.model.primary,
      var.default_model_primary
    )
    fallbacks = try(
      local.defaults_yaml.model.fallbacks,
      var.default_model_fallbacks
    )
    vertex_location = try(
      local.defaults_yaml.model.vertex_location,
      var.vertex_location
    )
    vertex_enabled = try(
      local.defaults_yaml.providers.vertex,
      var.enable_vertex_provider
    )
    anthropic_enabled = try(
      local.defaults_yaml.providers.anthropic,
      var.enable_anthropic_provider
    )
    openai_enabled = try(
      local.defaults_yaml.providers.openai,
      var.enable_openai_provider
    )
    google_enabled = try(
      local.defaults_yaml.providers.google,
      var.enable_google_ai_studio_provider
    )
  }

  # Tenants with Telegram enabled
  telegram_tenants = { for k, v in local.tenants : k => v if try(v.telegram_enabled, false) }

  # Tenants with Slack enabled
  slack_tenants = { for k, v in local.tenants : k => v if try(v.slack_enabled, false) }

  # Resolve per-tenant model settings
  tenant_model_config = {
    for k, v in local.tenants : k => {
      primary = try(v.model.primary, local.model_defaults.primary)
      fallbacks = try(v.model.fallbacks, local.model_defaults.fallbacks)
      vertex_location = try(v.model.vertex_location, local.model_defaults.vertex_location)
      vertex_enabled = try(v.providers.vertex, local.model_defaults.vertex_enabled)
      anthropic_enabled = try(v.providers.anthropic, local.model_defaults.anthropic_enabled)
      openai_enabled = try(v.providers.openai, local.model_defaults.openai_enabled)
      google_enabled = try(v.providers.google, local.model_defaults.google_enabled)
    }
  }

  any_vertex_enabled    = anytrue([for k, v in local.tenant_model_config : v.vertex_enabled])
  any_anthropic_enabled = anytrue([for k, v in local.tenant_model_config : v.anthropic_enabled])
  any_openai_enabled    = anytrue([for k, v in local.tenant_model_config : v.openai_enabled])
  any_google_enabled    = anytrue([for k, v in local.tenant_model_config : v.google_enabled])
}

# ---------------------------------------------------------------------------
# Required GCP APIs
# ---------------------------------------------------------------------------
resource "google_project_service" "required" {
  for_each = toset(concat(
    [
      "run.googleapis.com",
      "secretmanager.googleapis.com",
      "artifactregistry.googleapis.com",
      "storage.googleapis.com",
      "cloudbuild.googleapis.com",
    ],
    local.any_vertex_enabled ? ["aiplatform.googleapis.com"] : []
  ))

  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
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

  depends_on = [google_project_service.required]
}

# ---------------------------------------------------------------------------
# Shared: Secret Manager — optional provider API keys
# ---------------------------------------------------------------------------
resource "google_secret_manager_secret" "anthropic_api_key" {
  count = local.any_anthropic_enabled ? 1 : 0

  secret_id = "openclaw-sl-anthropic-api-key"

  replication {
    auto {}
  }

  labels = {
    managed_by = "terraform"
    component  = "openclaw-serverless"
    provider   = "anthropic"
  }

  depends_on = [google_project_service.required]
}

resource "google_secret_manager_secret" "openai_api_key" {
  count = local.any_openai_enabled ? 1 : 0

  secret_id = "openclaw-sl-openai-api-key"

  replication {
    auto {}
  }

  labels = {
    managed_by = "terraform"
    component  = "openclaw-serverless"
    provider   = "openai"
  }

  depends_on = [google_project_service.required]
}

resource "google_secret_manager_secret" "gemini_api_key" {
  count = local.any_google_enabled ? 1 : 0

  secret_id = "openclaw-sl-gemini-api-key"

  replication {
    auto {}
  }

  labels = {
    managed_by = "terraform"
    component  = "openclaw-serverless"
    provider   = "google"
  }

  depends_on = [google_project_service.required]
}
