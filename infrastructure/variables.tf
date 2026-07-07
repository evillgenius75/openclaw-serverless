variable "project_id" {
  type        = string
  description = "GCP project ID for deployment"
}

variable "region" {
  type    = string
  default = "us-central1"
}

variable "agent_image" {
  type        = string
  description = "Full URI of the OpenClaw agent container image"
}

variable "router_image" {
  type        = string
  description = "Full URI of the webhook router container image"
}

variable "skills_repo_url" {
  type        = string
  description = "GitHub repo URL for shared OpenClaw skills"
}

variable "skills_repo_ref" {
  type    = string
  default = "main"
}

# ---------------------------------------------------------------------------
# Model provider defaults (overridable per tenant in tenants.yaml)
# ---------------------------------------------------------------------------

variable "vertex_location" {
  type        = string
  default     = "global"
  description = "Default Vertex AI region (global, us-central1, europe-west1, etc.)"
}

variable "default_model_primary" {
  type        = string
  default     = "google-vertex/gemini-2.5-flash"
  description = "Default primary model ref (provider/model format)"
}

variable "default_model_fallbacks" {
  type        = list(string)
  default     = []
  description = "Default fallback model refs when primary is unavailable"
}

variable "enable_vertex_provider" {
  type        = bool
  default     = true
  description = "Enable Google Vertex AI (Gemini via service account ADC)"
}

variable "enable_anthropic_provider" {
  type        = bool
  default     = false
  description = "Enable Anthropic provider (requires openclaw-sl-anthropic-api-key secret)"
}

variable "enable_openai_provider" {
  type        = bool
  default     = false
  description = "Enable OpenAI provider (requires openclaw-sl-openai-api-key secret)"
}

variable "enable_google_ai_studio_provider" {
  type        = bool
  default     = false
  description = "Enable Google AI Studio provider (requires openclaw-sl-gemini-api-key secret)"
}
