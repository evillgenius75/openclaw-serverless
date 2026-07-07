#!/bin/bash
set -euo pipefail

# Build and push both container images via Google Cloud Build.
# No local Docker installation required.
#
# Usage: ./scripts/build.sh [--tag TAG]
#
# Prerequisites:
#   gcloud CLI authenticated with Cloud Build + Artifact Registry permissions
#   cloudbuild.googleapis.com API enabled (Terraform enables this on apply)
#   Artifact Registry repository created (Terraform or gcloud)

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"

TAG="latest"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tag)
      TAG="${2:?--tag requires a value}"
      shift 2
      ;;
    -h|--help)
      echo "Usage: ./scripts/build.sh [--tag TAG]"
      echo ""
      echo "Environment variables:"
      echo "  PROJECT_ID  GCP project id (required)"
      echo "  REGION      GCP region for Cloud Build + Artifact Registry (required)"
      exit 0
      ;;
    *)
      echo "ERROR: Unknown argument: $1"
      echo "Usage: ./scripts/build.sh [--tag TAG]"
      exit 1
      ;;
  esac
done

if [[ -z "${PROJECT_ID:-}" || -z "${REGION:-}" ]]; then
  echo "ERROR: Set PROJECT_ID and REGION environment variables first."
  echo "  export PROJECT_ID=your-gcp-project-id"
  echo "  export REGION=us-central1"
  exit 1
fi

REPO="${REGION}-docker.pkg.dev/${PROJECT_ID}/openclaw-serverless"

echo "==> Submitting Cloud Build (tag: ${TAG})"
echo "    Project: ${PROJECT_ID}"
echo "    Region:  ${REGION}"
echo "    Images:  ${REPO}/{router,agent}:${TAG}"

gcloud builds submit "${ROOT_DIR}" \
  --project="${PROJECT_ID}" \
  --region="${REGION}" \
  --config="${ROOT_DIR}/cloudbuild.yaml" \
  --substitutions="_TAG=${TAG},_REGION=${REGION},_REPO=openclaw-serverless"

echo "==> Done"
echo "  Router: ${REPO}/router:${TAG}"
echo "  Agent:  ${REPO}/agent:${TAG}"
