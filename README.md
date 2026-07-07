# OpenClaw Serverless — Multi-Tenant GCP Deployment

Serverless, per-tenant isolated [OpenClaw](https://openclaw.rocks) deployment on GCP Cloud Run with GCSFuse workspace persistence.

Uses **Google Vertex AI (Gemini)** via the Cloud Run attached service account — no API keys required. Supports multiple model providers per tenant (Vertex, Anthropic, OpenAI, Google AI Studio).

## Architecture

```mermaid
flowchart LR
    subgraph Channels["Messaging Channels"]
        TG(("Telegram"))
        SL(("Slack"))
    end

    subgraph CloudRun["GCP Cloud Run"]
        Router["**Router**\nPublic ingress\nSignature validation\nTenant routing"]

        subgraph TenantA["Tenant A"]
            direction TB
            CRA["Cloud Run\nInternal ingress"]
            SAA["SA: openclaw-sl-a\nroles/aiplatform.user"]
            GCSA[("GCS Bucket\n/data mount")]
            CRA --- SAA
            CRA -- "GCSFuse" --> GCSA
        end

        subgraph TenantB["Tenant B"]
            direction TB
            CRB["Cloud Run\nInternal ingress"]
            SAB["SA: openclaw-sl-b\nroles/aiplatform.user"]
            GCSB[("GCS Bucket\n/data mount")]
            CRB --- SAB
            CRB -- "GCSFuse" --> GCSB
        end
    end

    subgraph VertexAI["Vertex AI"]
        Gemini["Gemini Models\naiplatform.googleapis.com"]
    end

    subgraph Secrets["Secret Manager"]
        ProviderKeys["Optional API Keys\n(Anthropic, OpenAI, Gemini)"]
        TenantSecrets["Bot Tokens &\nWebhook Secrets\n(per-tenant)"]
    end

    TG -- "webhook POST" --> Router
    SL -- "webhook POST" --> Router
    Router -- "ID token\nauth" --> CRA
    Router -- "ID token\nauth" --> CRB
    SAA -- "metadata ADC" --> Gemini
    SAB -- "metadata ADC" --> Gemini
    SAA -. "secretAccessor" .-> ProviderKeys
    SAA -. "secretAccessor" .-> TenantSecrets
    Router -. "secretAccessor" .-> TenantSecrets
```

### Request Flow

```mermaid
sequenceDiagram
    actor User
    participant Bot as Telegram / Slack
    participant Router as Router<br/>Cloud Run
    participant SM as Secret Manager
    participant Tenant as Tenant Service<br/>Cloud Run
    participant Vertex as Vertex AI
    participant GCS as GCS Bucket

    User ->> Bot: Send message
    Bot ->> Router: POST /webhook/{channel}
    Router ->> SM: Get webhook secret (5min cache)
    Router ->> Router: Validate signature
    Router ->> Router: Match tenant by user/channel ID
    Router ->> SM: Get ID token for tenant URL
    Router ->> Tenant: Forward with Authorization header

    activate Tenant
    Tenant ->> GCS: Read context (GCSFuse /data)
    Tenant ->> Vertex: Generate response (SA ADC auth)
    Vertex -->> Tenant: Model output
    Tenant ->> Bot: Stream response via Bot API
    Tenant ->> GCS: Persist state (GCSFuse /data)
    deactivate Tenant

    Bot ->> User: Deliver response
```

## Model Providers

This deployment follows [OpenClaw's provider configuration](https://docs.openclaw.ai/gateway/configuration) patterns. Each tenant Cloud Run service gets its own service account; Vertex AI calls authenticate via **Application Default Credentials** from the metadata server — no `GOOGLE_APPLICATION_CREDENTIALS` key file needed.

| Provider | Auth | Default | Config |
|----------|------|---------|--------|
| **Google Vertex AI** | Cloud Run SA (`roles/aiplatform.user`) | Enabled | `google-vertex/gemini-2.5-flash` |
| Anthropic | Secret Manager API key | Disabled | Set `providers.anthropic: true` |
| OpenAI | Secret Manager API key | Disabled | Set `providers.openai: true` |
| Google AI Studio | Secret Manager API key | Disabled | Set `providers.google: true` |

Vertex AI env vars are injected automatically:

- `GOOGLE_CLOUD_PROJECT` — your GCP project ID
- `GOOGLE_CLOUD_LOCATION` — region (`global`, `us-central1`, etc.)

The agent entrypoint writes an OpenClaw-aligned `openclaw.json` with:

```json
{
  "agents": {
    "defaults": {
      "model": { "primary": "google-vertex/gemini-2.5-flash" }
    }
  },
  "models": {
    "mode": "merge",
    "providers": {
      "google-vertex": { "apiKey": "gcp-vertex-credentials" }
    }
  },
  "plugins": {
    "entries": { "google": { "enabled": true } }
  }
}
```

The `gcp-vertex-credentials` marker tells OpenClaw to use Bearer token auth via `google-auth-library`, which resolves credentials from the Cloud Run metadata server.

## Isolation Model

Each tenant gets strict resource isolation — zero cross-tenant data access:

| Resource | Scope | Isolation |
|----------|-------|-----------|
| Cloud Run Service | Per-tenant | Separate container, SA, env vars |
| GCS Bucket | Per-tenant | SA has `objectAdmin` on own bucket only |
| Service Account | Per-tenant | `roles/aiplatform.user` for Vertex; no cross-tenant IAM |
| Secrets | Per-tenant | Tenant SA can only access own secrets + enabled provider keys |
| Network | Per-tenant | Internal ingress — only router can reach tenant services |
| Vertex AI billing | Per-tenant SA | IAM audit trail per tenant service account |

## Directory Structure

```
openclaw-serverless/
├── cloudbuild.yaml           # Cloud Build config for agent + router images
├── tenants.yaml              # Tenant definitions + model/provider defaults
├── agent/
│   ├── Dockerfile            # Extends openclaw-gateway base image
│   └── entrypoint.sh         # OpenClaw config generation + gateway start
├── router/
│   ├── Dockerfile            # Node.js webhook router
│   ├── index.js              # Telegram/Slack signature validation + tenant routing
│   └── package.json
├── infrastructure/
│   ├── main.tf               # Provider, APIs, Artifact Registry, optional provider secrets
│   ├── tenant.tf             # Per-tenant: SA, GCS, Vertex IAM, Cloud Run service
│   ├── router.tf             # Router: SA, Cloud Run service, public IAM
│   ├── outputs.tf            # Webhook URLs, tenant URLs, bucket names
│   ├── variables.tf          # Input variables
│   └── terraform.tfvars      # Your project-specific values
└── scripts/
    ├── build.sh              # Build + push both container images
    └── deploy-tenant.sh      # Terraform apply + optional webhook setup
```

## Quick Start

### Prerequisites

- GCP project with billing enabled
- `gcloud` CLI authenticated
- `terraform` or `opentofu` installed
- Vertex AI API enabled (Terraform enables this automatically when Vertex provider is on)

No local Docker installation is required — images are built remotely via [Cloud Build](https://cloud.google.com/build).

### 1. Clone and configure

```bash
git clone https://github.com/YOUR_ORG/openclaw-serverless.git
cd openclaw-serverless

export PROJECT_ID=your-gcp-project-id
export REGION=us-central1
export REGISTRY="${REGION}-docker.pkg.dev/${PROJECT_ID}/openclaw-serverless"

gcloud config set project $PROJECT_ID
```

### 2. Enable APIs and create Artifact Registry

Terraform enables required APIs on apply, but you can pre-enable them:

```bash
gcloud services enable run.googleapis.com \
  secretmanager.googleapis.com \
  artifactregistry.googleapis.com \
  cloudbuild.googleapis.com \
  aiplatform.googleapis.com

gcloud artifacts repositories create openclaw-serverless \
  --repository-format=docker \
  --location=$REGION
```

### 3. Build and push container images (Cloud Build)

```bash
./scripts/build.sh
# Optional: ./scripts/build.sh --tag v1.0.0
```

This submits a Cloud Build job that builds both images in parallel and pushes them to Artifact Registry. View build logs in the [Cloud Build console](https://console.cloud.google.com/cloud-build/builds).

### 4. Define your tenant

Edit `tenants.yaml`:

```yaml
defaults:
  model:
    primary: google-vertex/gemini-2.5-flash
    vertex_location: global
  providers:
    vertex: true

tenants:
  alice:
    display_name: "Alice Smith"
    telegram_user_id: "YOUR_TELEGRAM_USER_ID"
    telegram_enabled: true
    slack_enabled: false
    min_instances: 0
    max_instances: 1
    cpu: "2"
    memory: "2Gi"
```

Find your Telegram user ID by messaging [@userinfobot](https://t.me/userinfobot).

### 5. Deploy infrastructure

```bash
cd infrastructure
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars with your project ID, region, and image URIs
terraform init
terraform plan -out=tfplan
terraform apply tfplan
```

No API keys are required for Vertex AI — the tenant service account gets `roles/aiplatform.user` automatically.

### 6. Create a Telegram bot and store secrets

Message [@BotFather](https://t.me/botfather) → `/newbot` → copy the token.

```bash
# Bot token
echo -n "YOUR_BOT_TOKEN" | gcloud secrets versions add \
  openclaw-sl-alice-telegram-token --data-file=-

# Webhook secret (random)
openssl rand -hex 32 | gcloud secrets versions add \
  openclaw-sl-alice-telegram-webhook-secret --data-file=-
```

### 7. Register the Telegram webhook

```bash
ROUTER_URL=$(cd infrastructure && terraform output -raw router_url)
WEBHOOK_SECRET=$(gcloud secrets versions access latest \
  --secret=openclaw-sl-alice-telegram-webhook-secret)

curl "https://api.telegram.org/bot${YOUR_BOT_TOKEN}/setWebhook" \
  -d "url=${ROUTER_URL}/webhook/telegram" \
  -d "secret_token=${WEBHOOK_SECRET}"
```

### 8. Redeploy the agent image

After setting `telegram_user_id` in `tenants.yaml`, rebuild and redeploy so the allowlist is applied:

```bash
./scripts/build.sh
terraform apply   # picks up new image + injects TENANT_TELEGRAM_USER_ID
```

Send a message to your bot. First response takes ~15-20 seconds (cold start); subsequent messages are fast.

## Configuring Model Providers

### Vertex AI (default)

Vertex is enabled by default. Configure in `tenants.yaml`:

```yaml
defaults:
  model:
    primary: google-vertex/gemini-2.5-flash
    fallbacks:
      - google-vertex/gemini-2.5-pro
    vertex_location: global   # or us-central1, europe-west1, etc.
  providers:
    vertex: true
```

Per-tenant override:

```yaml
tenants:
  bob:
    model:
      primary: google-vertex/gemini-3-flash-preview
      vertex_location: us-central1
```

Available model refs use the `google-vertex/` prefix. See [OpenClaw model providers](https://docs.openclaw.ai/providers/models) for the current catalog.

### Optional: Anthropic

```yaml
defaults:
  providers:
    vertex: true
    anthropic: true
  model:
    primary: google-vertex/gemini-2.5-flash
    fallbacks:
      - anthropic/claude-sonnet-4-6
```

Store the API key:

```bash
echo -n "sk-ant-..." | gcloud secrets create openclaw-sl-anthropic-api-key \
  --data-file=- --replication-policy=automatic
```

### Optional: OpenAI

```yaml
defaults:
  providers:
    openai: true
```

```bash
echo -n "sk-..." | gcloud secrets create openclaw-sl-openai-api-key \
  --data-file=- --replication-policy=automatic
```

### Optional: Google AI Studio (API key, not Vertex)

```yaml
defaults:
  providers:
    google: true
  model:
    primary: google/gemini-2.5-flash
```

```bash
echo -n "AIza..." | gcloud secrets create openclaw-sl-gemini-api-key \
  --data-file=- --replication-policy=automatic
```

## Adding More Tenants

1. Add an entry to `tenants.yaml` with `telegram_user_id`
2. Create the tenant's secrets (bot token + webhook secret)
3. Run `terraform apply`
4. Set the Telegram webhook
5. Rebuild and redeploy the agent image if needed

Each tenant is a fully independent island with its own service account, GCS bucket, and Vertex AI IAM identity.

## Key Design Decisions

| Decision | Rationale |
|----------|-----------|
| **Vertex AI via service account ADC** | No API keys to manage; Cloud Run metadata server provides credentials automatically |
| **Cloud Build for images** | No local Docker required; builds run in GCP and push directly to Artifact Registry |
| **`gcp-vertex-credentials` marker** | Required for OpenClaw to use Bearer auth instead of API key on Cloud Run (no credentials file) |
| **OpenClaw-aligned `openclaw.json`** | Matches main repo config: `agents.defaults.model`, `models.providers`, `plugins.entries` |
| **Provider config in `tenants.yaml`** | Single source of truth for tenant + model settings, read by Terraform |
| **GCSFuse over sync scripts** | Cloud Run v2 native volume mounts — no sidecar or sync daemon needed |
| **Shared router, isolated tenants** | Single public endpoint validates signatures; tenant services use internal ingress only |
| **Config as JSON at `$OPENCLAW_STATE_DIR/openclaw.json`** | OpenClaw reads config from this path, not `XDG_CONFIG_HOME` |
| **Always-overwrite config on startup** | GCSFuse persists writes across container restarts; ensures latest config on every deploy |
| **`dmPolicy: allowlist` with `allowFrom`** | Cloud Run has no shell access for `openclaw pairing approve`; allowlist bypasses device pairing |
| **Gen2 execution environment** | Required for GCSFuse support in Cloud Run |
| **`cpu_idle: false`** | Keeps CPU allocated during idle — required for WebSocket/long-running agent sessions |

## Cost Notes

- **`min_instances: 0`** — free at idle, ~15s cold start
- **`min_instances: 1`** — always warm, costs ~$50-70/month per tenant (2 vCPU / 2 GiB)
- **Vertex AI** — billed per token via your GCP project; no separate API key billing
- **No NAT gateway** — Cloud Run has direct internet egress
- **GCS storage** — negligible for agent workspace data (pennies/month)

## License

MIT
