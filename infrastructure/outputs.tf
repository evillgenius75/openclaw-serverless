output "router_url" {
  description = "Public URL of the webhook router"
  value       = google_cloud_run_v2_service.router.uri
}

output "tenant_urls" {
  description = "Internal URLs of tenant Cloud Run services"
  value       = { for k, v in google_cloud_run_v2_service.tenant : k => v.uri }
}

output "tenant_buckets" {
  description = "GCS workspace buckets per tenant"
  value       = { for k, v in google_storage_bucket.tenant_workspace : k => v.name }
}

output "artifact_registry" {
  description = "Artifact Registry repository URL"
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.openclaw_serverless.repository_id}"
}

output "webhook_telegram_url" {
  description = "Telegram webhook URL (set via setWebhook API)"
  value       = "${google_cloud_run_v2_service.router.uri}/webhook/telegram"
}

output "webhook_slack_url" {
  description = "Slack webhook URL (set in Slack app Event Subscriptions)"
  value       = "${google_cloud_run_v2_service.router.uri}/webhook/slack"
}
