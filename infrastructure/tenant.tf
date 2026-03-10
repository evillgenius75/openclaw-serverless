# ---------------------------------------------------------------------------
# Per-tenant: Service Account
# ---------------------------------------------------------------------------
resource "google_service_account" "tenant" {
  for_each     = local.tenants
  account_id   = "openclaw-sl-${each.key}"
  display_name = "OpenClaw Serverless - ${try(each.value.display_name, each.key)}"
}

# ---------------------------------------------------------------------------
# Per-tenant: GCS Workspace Bucket (strict isolation)
# ---------------------------------------------------------------------------
resource "random_id" "tenant_bucket_suffix" {
  for_each    = local.tenants
  byte_length = 4
}

resource "google_storage_bucket" "tenant_workspace" {
  for_each = local.tenants

  name     = "openclaw-sl-${each.key}-ws-${random_id.tenant_bucket_suffix[each.key].hex}"
  location = var.region

  uniform_bucket_level_access = true
  force_destroy               = false

  versioning {
    enabled = true
  }

  lifecycle_rule {
    action { type = "Delete" }
    condition { num_newer_versions = 5 }
  }

  labels = {
    managed_by = "terraform"
    component  = "openclaw-serverless"
    tenant     = each.key
  }
}

# Tenant SA → objectAdmin on its own bucket ONLY
resource "google_storage_bucket_iam_member" "tenant_bucket_access" {
  for_each = local.tenants
  bucket   = google_storage_bucket.tenant_workspace[each.key].name
  role     = "roles/storage.objectAdmin"
  member   = "serviceAccount:${google_service_account.tenant[each.key].email}"
}

# ---------------------------------------------------------------------------
# Per-tenant: Secret Manager
# ---------------------------------------------------------------------------

# Shared Anthropic key — each tenant SA gets accessor
resource "google_secret_manager_secret_iam_member" "tenant_anthropic_key" {
  for_each  = local.tenants
  secret_id = google_secret_manager_secret.anthropic_api_key.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.tenant[each.key].email}"
}

# Per-tenant Telegram bot token
resource "google_secret_manager_secret" "tenant_telegram_token" {
  for_each  = local.telegram_tenants
  secret_id = "openclaw-sl-${each.key}-telegram-token"
  replication {
    auto {}
  }
  labels = {
    managed_by = "terraform"
    component  = "openclaw-serverless"
    tenant     = each.key
  }
}

resource "google_secret_manager_secret_iam_member" "tenant_telegram_token_access" {
  for_each  = local.telegram_tenants
  secret_id = google_secret_manager_secret.tenant_telegram_token[each.key].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.tenant[each.key].email}"
}

# Per-tenant Telegram webhook secret (for router validation)
resource "google_secret_manager_secret" "tenant_telegram_webhook_secret" {
  for_each  = local.telegram_tenants
  secret_id = "openclaw-sl-${each.key}-telegram-webhook-secret"
  replication {
    auto {}
  }
  labels = {
    managed_by = "terraform"
    component  = "openclaw-serverless"
    tenant     = each.key
  }
}

# Per-tenant Slack signing secret
resource "google_secret_manager_secret" "tenant_slack_signing_secret" {
  for_each  = local.slack_tenants
  secret_id = "openclaw-sl-${each.key}-slack-signing-secret"
  replication {
    auto {}
  }
  labels = {
    managed_by = "terraform"
    component  = "openclaw-serverless"
    tenant     = each.key
  }
}

# Per-tenant Slack bot token
resource "google_secret_manager_secret" "tenant_slack_bot_token" {
  for_each  = local.slack_tenants
  secret_id = "openclaw-sl-${each.key}-slack-bot-token"
  replication {
    auto {}
  }
  labels = {
    managed_by = "terraform"
    component  = "openclaw-serverless"
    tenant     = each.key
  }
}

resource "google_secret_manager_secret_iam_member" "tenant_slack_bot_token_access" {
  for_each  = local.slack_tenants
  secret_id = google_secret_manager_secret.tenant_slack_bot_token[each.key].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.tenant[each.key].email}"
}

# ---------------------------------------------------------------------------
# Per-tenant: Cloud Run Service
# ---------------------------------------------------------------------------
resource "google_cloud_run_v2_service" "tenant" {
  for_each = local.tenants

  name                = "openclaw-${each.key}"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_INTERNAL_ONLY"
  deletion_protection = false

  template {
    service_account                  = google_service_account.tenant[each.key].email
    timeout                          = "3600s"
    execution_environment            = "EXECUTION_ENVIRONMENT_GEN2"
    max_instance_request_concurrency = try(each.value.concurrency, 80)

    scaling {
      min_instance_count = try(each.value.min_instances, 0)
      max_instance_count = try(each.value.max_instances, 1)
    }

    # GCS workspace mounted via Cloud Run native GCSFuse volume
    volumes {
      name = "workspace"
      gcs {
        bucket    = google_storage_bucket.tenant_workspace[each.key].name
        read_only = false
      }
    }

    containers {
      image = var.agent_image

      ports {
        container_port = 8080
      }

      volume_mounts {
        name       = "workspace"
        mount_path = "/data"
      }

      env {
        name  = "OPENCLAW_STATE_DIR"
        value = "/data"
      }

      env {
        name  = "XDG_CONFIG_HOME"
        value = "/data"
      }

      env {
        name  = "NODE_ENV"
        value = "production"
      }

      env {
        name  = "NODE_OPTIONS"
        value = "--max-old-space-size=1536"
      }

      env {
        name  = "SKILLS_REPO_URL"
        value = var.skills_repo_url
      }

      env {
        name  = "SKILLS_REPO_REF"
        value = var.skills_repo_ref
      }

      # Anthropic API key from shared secret
      env {
        name = "ANTHROPIC_API_KEY"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.anthropic_api_key.secret_id
            version = "latest"
          }
        }
      }

      # Telegram bot token (if enabled)
      dynamic "env" {
        for_each = try(each.value.telegram_enabled, false) ? [1] : []
        content {
          name = "TELEGRAM_BOT_TOKEN"
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.tenant_telegram_token[each.key].secret_id
              version = "latest"
            }
          }
        }
      }

      # Slack bot token (if enabled)
      dynamic "env" {
        for_each = try(each.value.slack_enabled, false) ? [1] : []
        content {
          name = "SLACK_BOT_TOKEN"
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.tenant_slack_bot_token[each.key].secret_id
              version = "latest"
            }
          }
        }
      }

      resources {
        limits = {
          cpu    = try(each.value.cpu, "2")
          memory = try(each.value.memory, "2Gi")
        }
        cpu_idle = false
      }

      startup_probe {
        http_get {
          path = "/health"
          port = 8080
        }
        initial_delay_seconds = 10
        period_seconds        = 5
        failure_threshold     = 12
      }

      liveness_probe {
        http_get {
          path = "/health"
          port = 8080
        }
        period_seconds    = 30
        failure_threshold = 3
      }
    }
  }

  labels = {
    managed_by = "terraform"
    component  = "openclaw-serverless"
    tenant     = each.key
  }
}
