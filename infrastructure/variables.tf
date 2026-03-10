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
