#!/bin/bash
set -euo pipefail

# End-to-end deploy for OpenClaw Serverless on GCP.
#
# Usage:
#   export PROJECT_ID=ejv-agent-harness
#   export REGION=us-central1
#   export TELEGRAM_BOT_TOKEN="..."        # required for --setup-telegram
#   export TELEGRAM_USER_ID="..."          # required (your numeric Telegram user id)
#   ./scripts/deploy.sh [--setup-telegram] [--skip-build]
#
# Prerequisites:
#   gcloud auth login (or GOOGLE_APPLICATION_CREDENTIALS set)
#   terraform installed

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
INFRA_DIR="${ROOT_DIR}/infrastructure"

SETUP_TELEGRAM=false
SKIP_BUILD=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --setup-telegram) SETUP_TELEGRAM=true; shift ;;
    --skip-build) SKIP_BUILD=true; shift ;;
    -h|--help)
      echo "Usage: ./scripts/deploy.sh [--setup-telegram] [--skip-build]"
      exit 0
      ;;
    *) echo "Unknown argument: $1"; exit 1 ;;
  esac
done

PROJECT_ID="${PROJECT_ID:-ejv-agent-harness}"
REGION="${REGION:-us-central1}"
TENANT_ID="${TENANT_ID:-ejv}"

export PROJECT_ID REGION

if ! gcloud auth list --filter=status:ACTIVE --format='value(account)' | grep -q .; then
  echo "ERROR: No active gcloud credentials. Run: gcloud auth login"
  exit 1
fi

gcloud config set project "${PROJECT_ID}" >/dev/null

if [[ -n "${TELEGRAM_USER_ID:-}" ]]; then
  echo "==> Updating tenants.yaml with TELEGRAM_USER_ID=${TELEGRAM_USER_ID}"
  sed -i "s/REPLACE_WITH_TELEGRAM_USER_ID/${TELEGRAM_USER_ID}/g" "${ROOT_DIR}/tenants.yaml"
fi

if grep -q "REPLACE_WITH_TELEGRAM_USER_ID" "${ROOT_DIR}/tenants.yaml"; then
  echo "ERROR: Set TELEGRAM_USER_ID (message @userinfobot on Telegram to get your numeric id)."
  exit 1
fi

if [[ "${SKIP_BUILD}" != "true" ]]; then
  echo "==> Building images via Cloud Build"
  "${SCRIPT_DIR}/build.sh"
fi

echo "==> Running terraform"
cd "${INFRA_DIR}"
terraform init -input=false
terraform plan -out=tfplan -input=false
terraform apply -input=false tfplan
rm -f tfplan

ROUTER_URL="$(terraform output -raw router_url)"
echo "==> Router URL: ${ROUTER_URL}"

if [[ "${SETUP_TELEGRAM}" == "true" ]]; then
  if [[ -z "${TELEGRAM_BOT_TOKEN:-}" ]]; then
    echo "ERROR: Set TELEGRAM_BOT_TOKEN for --setup-telegram"
    exit 1
  fi

  echo "==> Storing Telegram bot token"
  echo -n "${TELEGRAM_BOT_TOKEN}" | gcloud secrets versions add \
    "openclaw-sl-${TENANT_ID}-telegram-token" --data-file=- 2>/dev/null || \
  echo -n "${TELEGRAM_BOT_TOKEN}" | gcloud secrets create \
    "openclaw-sl-${TENANT_ID}-telegram-token" --data-file=- --replication-policy=automatic

  WEBHOOK_SECRET="$(openssl rand -hex 32)"
  echo "==> Storing Telegram webhook secret"
  echo -n "${WEBHOOK_SECRET}" | gcloud secrets versions add \
    "openclaw-sl-${TENANT_ID}-telegram-webhook-secret" --data-file=- 2>/dev/null || \
  echo -n "${WEBHOOK_SECRET}" | gcloud secrets create \
    "openclaw-sl-${TENANT_ID}-telegram-webhook-secret" --data-file=- --replication-policy=automatic

  WEBHOOK_URL="${ROUTER_URL}/webhook/telegram"
  echo "==> Registering Telegram webhook: ${WEBHOOK_URL}"
  curl -fsS "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/setWebhook" \
    -d "url=${WEBHOOK_URL}" \
    -d "secret_token=${WEBHOOK_SECRET}" \
    -d 'allowed_updates=["message","edited_message","callback_query"]'
  echo ""
fi

echo "==> Deployment complete"
echo "    Router:  ${ROUTER_URL}"
echo "    Tenant:  openclaw-${TENANT_ID}"
echo ""
echo "Send a message to your Telegram bot to test."
