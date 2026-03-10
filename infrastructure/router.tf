# ---------------------------------------------------------------------------
# Router: Service Account
# ---------------------------------------------------------------------------
resource "google_service_account" "router" {
  account_id   = "openclaw-sl-router"
  display_name = "OpenClaw Serverless Router"
}

# Router SA can invoke every tenant Cloud Run service
resource "google_cloud_run_v2_service_iam_member" "router_invokes_tenant" {
  for_each = local.tenants

  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_service.tenant[each.key].name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.router.email}"
}

# Router SA can read Telegram webhook secrets (for signature validation)
resource "google_secret_manager_secret_iam_member" "router_telegram_webhook_secret" {
  for_each  = local.telegram_tenants
  secret_id = google_secret_manager_secret.tenant_telegram_webhook_secret[each.key].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.router.email}"
}

# Router SA can read Slack signing secrets (for signature validation)
resource "google_secret_manager_secret_iam_member" "router_slack_signing_secret" {
  for_each  = local.slack_tenants
  secret_id = google_secret_manager_secret.tenant_slack_signing_secret[each.key].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.router.email}"
}

# ---------------------------------------------------------------------------
# Router: Cloud Run Service
# ---------------------------------------------------------------------------
resource "google_cloud_run_v2_service" "router" {
  name                = "openclaw-router"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_protection = false

  template {
    service_account = google_service_account.router.email

    containers {
      image = var.router_image

      ports {
        container_port = 8080
      }

      # Tenant routing config as a single JSON env var
      env {
        name = "TENANTS_JSON"
        value = jsonencode({
          for k, v in local.tenants : k => {
            cloud_run_url                = google_cloud_run_v2_service.tenant[k].uri
            telegram_enabled             = try(v.telegram_enabled, false)
            telegram_user_id             = try(v.telegram_user_id, "")
            telegram_webhook_secret_name = try(v.telegram_enabled, false) ? "projects/${var.project_id}/secrets/${google_secret_manager_secret.tenant_telegram_webhook_secret[k].secret_id}/versions/latest" : ""
            slack_enabled                = try(v.slack_enabled, false)
            slack_channel_id             = try(v.slack_channel_id, "")
            slack_signing_secret_name    = try(v.slack_enabled, false) ? "projects/${var.project_id}/secrets/${google_secret_manager_secret.tenant_slack_signing_secret[k].secret_id}/versions/latest" : ""
          }
        })
      }

      env {
        name  = "GCP_PROJECT_ID"
        value = var.project_id
      }

      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
      }

      startup_probe {
        http_get {
          path = "/health"
          port = 8080
        }
        initial_delay_seconds = 5
        period_seconds        = 3
        failure_threshold     = 5
      }
    }

    scaling {
      min_instance_count = 0
      max_instance_count = 3
    }
  }

  labels = {
    managed_by = "terraform"
    component  = "openclaw-serverless"
    role       = "router"
  }
}

# Public access for webhooks (Telegram/Slack send to this endpoint)
resource "google_cloud_run_v2_service_iam_member" "router_public" {
  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_service.router.name
  role     = "roles/run.invoker"
  member   = "allUsers"
}
