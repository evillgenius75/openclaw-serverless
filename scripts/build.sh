#!/bin/bash
set -euo pipefail

# Build and push both container images to Artifact Registry.
# Usage: ./scripts/build.sh [--tag TAG]
#
# Prerequisites:
#   gcloud auth configure-docker ${REGION}-docker.pkg.dev

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"

TAG="${1:-latest}"

if [[ -z "${PROJECT_ID:-}" || -z "${REGION:-}" ]]; then
  echo "ERROR: Set PROJECT_ID and REGION environment variables first."
  echo "  export PROJECT_ID=your-gcp-project-id"
  echo "  export REGION=us-central1"
  exit 1
fi

REPO="${REGION}-docker.pkg.dev/${PROJECT_ID}/openclaw-serverless"

echo "==> Building router image"
docker build \
  --platform linux/amd64 \
  -t "${REPO}/router:${TAG}" \
  "${ROOT_DIR}/router"

echo "==> Building agent image"
docker build \
  --platform linux/amd64 \
  -t "${REPO}/agent:${TAG}" \
  "${ROOT_DIR}/agent"

echo "==> Pushing images"
docker push "${REPO}/router:${TAG}"
docker push "${REPO}/agent:${TAG}"

echo "==> Done"
echo "  Router: ${REPO}/router:${TAG}"
echo "  Agent:  ${REPO}/agent:${TAG}"
