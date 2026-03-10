#!/bin/bash
set -e

SKILLS_DIR="/data/workspace/skill-library"
CONFIG_FILE="/data/openclaw.json"

# -------------------------------------------------------------------------
# Ensure workspace directories exist (GCSFuse mount starts empty)
# -------------------------------------------------------------------------
mkdir -p /data/workspace /data/agents/main/agent /data/sessions

# -------------------------------------------------------------------------
# Write gateway config (JSON, always overwrite for latest version)
# -------------------------------------------------------------------------
echo "[entrypoint] writing gateway config to ${CONFIG_FILE}"
cat > "${CONFIG_FILE}" << 'JSON'
{
  "agents": {
    "list": [
      {
        "id": "main",
        "workspace": "/data/workspace",
        "agentDir": "/data/agents/main/agent",
        "identity": {
          "name": "OpenClaw"
        },
        "subagents": {
          "allowAgents": ["*"]
        }
      }
    ]
  },
  "approvals": {
    "exec": {
      "enabled": true
    }
  },
  "session": {
    "dmScope": "per-channel-peer"
  },
  "channels": {
    "telegram": {
      "enabled": true,
      "dmPolicy": "allowlist",
      "allowFrom": [],
      "groupPolicy": "disabled",
      "streamMode": "partial"
    }
  },
  "commands": {
    "native": "auto",
    "nativeSkills": "auto"
  },
  "gateway": {
    "mode": "local",
    "trustedProxies": ["0.0.0.0/0"],
    "controlUi": {
      "dangerouslyDisableDeviceAuth": true,
      "allowedOrigins": ["*"]
    }
  },
  "skills": {
    "entries": {}
  }
}
JSON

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
