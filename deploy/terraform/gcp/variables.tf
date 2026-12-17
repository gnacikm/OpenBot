variable "project_id" {
  description = "Google Cloud project to deploy into."
  type        = string
}

variable "region" {
  description = "Region for Cloud Run, Cloud SQL and the image proxy, e.g. europe-west2."
  type        = string
}

variable "name" {
  description = "Name of the Cloud Run service; also the prefix of every other resource."
  type        = string
  default     = "openbot"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,40}[a-z0-9]$", var.name))
    error_message = "Use lowercase letters, digits and hyphens, starting with a letter (max 42 characters)."
  }
}

variable "image" {
  description = "OpenBot image path on ghcr.io, pinned to a release tag or digest, e.g. copilotkit/openbot:v1.2.24."
  type        = string

  validation {
    condition     = can(regex("^copilotkit/openbot(:|@sha256:)", var.image))
    error_message = "Pin the image, e.g. copilotkit/openbot:v1.2.24 or copilotkit/openbot@sha256:<digest>."
  }
}

variable "public_url" {
  description = "Public HTTPS address people use, if it is a custom domain. Defaults to the service's run.app URL."
  type        = string
  default     = null
}

variable "initial_admin_emails" {
  description = "Email addresses made admins on first sign-in."
  type        = list(string)

  validation {
    condition     = length(var.initial_admin_emails) > 0
    error_message = "Name at least one admin."
  }
}

variable "env" {
  description = "Extra non-secret environment variables, e.g. GOOGLE_OAUTH_CLIENT_ID, INTELLIGENCE_API_URL."
  type        = map(string)
  default     = {}
}

variable "secret_env" {
  description = "Environment variable name => ID of an existing Secret Manager secret in this project (latest version is used), e.g. OPENAI_API_KEY, GOOGLE_OAUTH_CLIENT_SECRET, CPK_INTELLIGENCE_API_KEY."
  type        = map(string)
  default     = {}
}

variable "cpu" {
  description = "vCPUs per instance. OpenBot recommends 2."
  type        = string
  default     = "2"
}

variable "memory" {
  description = "Memory per instance. OpenBot needs at least 2Gi; 4Gi is recommended."
  type        = string
  default     = "4Gi"
}

variable "max_instances" {
  description = "Upper bound on instances. Each instance has its own browser, so a Bot's logins live on one instance."
  type        = number
  default     = 1
}

variable "db_tier" {
  description = "Cloud SQL machine tier (Enterprise edition)."
  type        = string
  default     = "db-custom-1-3840"
}

variable "db_availability_type" {
  description = "ZONAL or REGIONAL (high availability)."
  type        = string
  default     = "ZONAL"

  validation {
    condition     = contains(["ZONAL", "REGIONAL"], var.db_availability_type)
    error_message = "Must be ZONAL or REGIONAL."
  }
}

variable "deletion_protection" {
  description = "Protect the database and the service from terraform destroy."
  type        = bool
  default     = true
}
