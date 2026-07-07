#!/bin/bash
set -e

SKILLS_DIR="/data/workspace/skill-library"
CONFIG_FILE="/data/openclaw.json"

# -------------------------------------------------------------------------
# Ensure workspace directories exist (GCSFuse mount starts empty)
# -------------------------------------------------------------------------
mkdir -p /data/workspace /data/agents/main/agent /data/sessions

# -------------------------------------------------------------------------
# Model provider defaults (overridable via Cloud Run env from Terraform)
# -------------------------------------------------------------------------
MODEL_PRIMARY="${OPENCLAW_MODEL_PRIMARY:-google-vertex/gemini-2.5-flash}"
MODEL_FALLBACKS="${OPENCLAW_MODEL_FALLBACKS:-[]}"
PROVIDER_VERTEX="${OPENCLAW_PROVIDER_VERTEX:-true}"
PROVIDER_ANTHROPIC="${OPENCLAW_PROVIDER_ANTHROPIC:-false}"
PROVIDER_OPENAI="${OPENCLAW_PROVIDER_OPENAI:-false}"
PROVIDER_GOOGLE="${OPENCLAW_PROVIDER_GOOGLE:-false}"
TELEGRAM_USER_ID="${TENANT_TELEGRAM_USER_ID:-}"

# Build allowFrom array for Telegram DM allowlist
if [ -n "${TELEGRAM_USER_ID}" ]; then
  ALLOW_FROM_JSON="[\"${TELEGRAM_USER_ID}\"]"
else
  ALLOW_FROM_JSON="[]"
fi

# -------------------------------------------------------------------------
# Write gateway config (OpenClaw-aligned JSON, always overwrite on startup)
# -------------------------------------------------------------------------
echo "[entrypoint] writing gateway config to ${CONFIG_FILE}"
echo "[entrypoint] model primary=${MODEL_PRIMARY} vertex=${PROVIDER_VERTEX} anthropic=${PROVIDER_ANTHROPIC}"

export CONFIG_FILE MODEL_PRIMARY MODEL_FALLBACKS PROVIDER_VERTEX PROVIDER_ANTHROPIC PROVIDER_OPENAI PROVIDER_GOOGLE ALLOW_FROM_JSON

node <<'NODE'
const fs = require("fs");

const configFile = process.env.CONFIG_FILE || "/data/openclaw.json";
const modelPrimary = process.env.MODEL_PRIMARY || "google-vertex/gemini-2.5-flash";
const modelFallbacks = JSON.parse(process.env.MODEL_FALLBACKS || "[]");
const providerVertex = (process.env.PROVIDER_VERTEX || "true") === "true";
const providerAnthropic = (process.env.PROVIDER_ANTHROPIC || "false") === "true";
const providerOpenai = (process.env.PROVIDER_OPENAI || "false") === "true";
const providerGoogle = (process.env.PROVIDER_GOOGLE || "false") === "true";
const allowFrom = JSON.parse(process.env.ALLOW_FROM_JSON || "[]");

const config = {
  agents: {
    defaults: {
      model: {
        primary: modelPrimary,
        ...(modelFallbacks.length > 0 ? { fallbacks: modelFallbacks } : {}),
      },
      models: {
        [modelPrimary]: { alias: "Primary" },
      },
    },
    list: [
      {
        id: "main",
        workspace: "/data/workspace",
        agentDir: "/data/agents/main/agent",
        identity: {
          name: "OpenClaw",
        },
        subagents: {
          allowAgents: ["*"],
        },
      },
    ],
  },
  approvals: {
    exec: {
      enabled: true,
    },
  },
  session: {
    dmScope: "per-channel-peer",
  },
  channels: {
    telegram: {
      enabled: true,
      dmPolicy: "allowlist",
      allowFrom,
      groupPolicy: "disabled",
      streamMode: "partial",
    },
  },
  commands: {
    native: "auto",
    nativeSkills: "auto",
  },
  gateway: {
    mode: "local",
    trustedProxies: ["0.0.0.0/0"],
    controlUi: {
      dangerouslyDisableDeviceAuth: true,
      allowedOrigins: ["*"],
    },
  },
  skills: {
    entries: {},
  },
  models: {
    mode: "merge",
    providers: {},
  },
  plugins: {
    entries: {},
  },
};

// Vertex AI: authenticate via Cloud Run service account (metadata-server ADC).
// The gcp-vertex-credentials marker tells OpenClaw to use Bearer token auth
// instead of an API key. GOOGLE_CLOUD_PROJECT and GOOGLE_CLOUD_LOCATION are
// injected by Terraform — do not set GOOGLE_APPLICATION_CREDENTIALS on Cloud Run.
if (providerVertex) {
  config.models.providers["google-vertex"] = {
    apiKey: "gcp-vertex-credentials",
  };
  config.plugins.entries.google = { enabled: true };
}

if (providerAnthropic) {
  // Anthropic auth is resolved from ANTHROPIC_API_KEY env var automatically.
  config.plugins.entries.anthropic = { enabled: true };
}

if (providerOpenai) {
  config.plugins.entries.openai = { enabled: true };
}

if (providerGoogle) {
  // Google AI Studio auth is resolved from GEMINI_API_KEY env var automatically.
  if (!config.plugins.entries.google) {
    config.plugins.entries.google = { enabled: true };
  }
}

fs.writeFileSync(configFile, JSON.stringify(config, null, 2) + "\n");
console.log(`[entrypoint] wrote ${configFile}`);
NODE

# -------------------------------------------------------------------------
# Fetch / update shared skills from GitHub
# -------------------------------------------------------------------------
if [ -n "${SKILLS_REPO_URL:-}" ]; then
  echo "[entrypoint] syncing skills from ${SKILLS_REPO_URL} (ref: ${SKILLS_REPO_REF:-main})"

  if [ -d "${SKILLS_DIR}/.git" ]; then
    cd "${SKILLS_DIR}"
    git fetch --depth 1 origin "${SKILLS_REPO_REF:-main}" 2>/dev/null || true
    git reset --hard "origin/${SKILLS_REPO_REF:-main}" 2>/dev/null || true
    cd /
  else
    mkdir -p "$(dirname "${SKILLS_DIR}")"
    git clone --depth 1 --branch "${SKILLS_REPO_REF:-main}" \
      "${SKILLS_REPO_URL}" "${SKILLS_DIR}" 2>/dev/null || \
      echo "[entrypoint] WARNING: skills clone failed, continuing without shared skills"
  fi
fi

echo "[entrypoint] starting openclaw gateway on port ${PORT:-8080}"

# -------------------------------------------------------------------------
# Start OpenClaw gateway
# -------------------------------------------------------------------------
exec node dist/index.js gateway --bind lan --port "${PORT:-8080}" --allow-unconfigured
