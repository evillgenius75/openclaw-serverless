#!/bin/bash
set -euo pipefail

# Deploy or update infrastructure after modifying tenants.yaml.
# Also sets up Telegram webhook for new tenants.
#
# Usage: ./scripts/deploy-tenant.sh [--setup-telegram TENANT_ID]

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
INFRA_DIR="$(dirname "$SCRIPT_DIR")/infrastructure"

cd "$INFRA_DIR"

echo "==> Running terraform plan"
terraform plan -out=tfplan

read -rp "Apply? [y/N] " confirm
if [[ "$confirm" != "y" && "$confirm" != "Y" ]]; then
  echo "Aborted."
  exit 1
fi

terraform apply tfplan
rm -f tfplan

ROUTER_URL=$(terraform output -raw router_url)
echo "==> Router URL: ${ROUTER_URL}"

# Set up Telegram webhook for a specific tenant
if [[ "${1:-}" == "--setup-telegram" && -n "${2:-}" ]]; then
  TENANT_ID="$2"
  PROJECT_ID=$(gcloud config get-value project 2>/dev/null)

  echo "==> Setting up Telegram webhook for tenant: ${TENANT_ID}"

  # Read bot token from Secret Manager
  BOT_TOKEN=$(gcloud secrets versions access latest \
    --secret="openclaw-sl-${TENANT_ID}-telegram-token" \
    --project="${PROJECT_ID}" 2>/dev/null)

  WEBHOOK_SECRET=$(gcloud secrets versions access latest \
    --secret="openclaw-sl-${TENANT_ID}-telegram-webhook-secret" \
    --project="${PROJECT_ID}" 2>/dev/null)

  if [[ -z "$BOT_TOKEN" || -z "$WEBHOOK_SECRET" ]]; then
    echo "ERROR: Populate secret values first:"
    echo "  gcloud secrets versions add openclaw-sl-${TENANT_ID}-telegram-token --data-file=- --project=${PROJECT_ID}"
    echo "  gcloud secrets versions add openclaw-sl-${TENANT_ID}-telegram-webhook-secret --data-file=- --project=${PROJECT_ID}"
    exit 1
  fi

  WEBHOOK_URL="${ROUTER_URL}/webhook/telegram"

  echo "  Setting webhook: ${WEBHOOK_URL}"
  curl -s "https://api.telegram.org/bot${BOT_TOKEN}/setWebhook" \
    -d "url=${WEBHOOK_URL}" \
    -d "secret_token=${WEBHOOK_SECRET}" \
    -d "allowed_updates=[\"message\",\"edited_message\",\"callback_query\"]"
  echo ""

  echo "==> Telegram webhook configured for ${TENANT_ID}"
fi

echo "==> Deployment complete"
