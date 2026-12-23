# The same file in envs/integration and envs/prod, byte for byte: the same
# names, two sets of values. The values come from the GitHub Environment the
# deploy job claims (TF_VAR_* in .github/workflows/lab-05.yml) and from the
# certificate step; none of them has a default that could work by accident.

variable "docker_host" {
  description = "ssh://... in CI (catshop-cert exports TF_VAR_docker_host). No default."
  type        = string
}

variable "public_url" {
  description = "https://grizik.tech/<login> in CI (catshop-cert exports TF_VAR_public_url)."
  type        = string
  default     = "http://127.0.0.1:8080"
}

variable "name" {
  description = "Prefix for the objects in the space. The edge root uses the same one."
  type        = string
  default     = "lab05"
}

variable "image" {
  description = "ghcr.io/<owner>/<name>@sha256:<digest>, handed over by the resolve job."
  type        = string
}

variable "replicas" {
  type    = number
  default = 2
}

# ── from the GitHub Environment ──────────────────────────────────────────────

variable "cat_greeting" {
  description = "vars.CAT_GREETING of the environment the job claims."
  type        = string
}

variable "db_password" {
  description = "secrets.DB_PASSWORD of the environment the job claims."
  type        = string
  sensitive   = true
}

variable "app_secret" {
  description = "secrets.APP_SECRET of the environment the job claims."
  type        = string
  sensitive   = true
}

# ── pulling a private package ────────────────────────────────────────────────
# The job's own GITHUB_TOKEN (packages: read), valid for that job only. Empty
# locally and for a public package, and then no registry_auth block is made.

variable "registry_username" {
  type    = string
  default = ""
}

variable "registry_password" {
  type      = string
  default   = ""
  sensitive = true
}
