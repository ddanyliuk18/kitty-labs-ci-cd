# One environment's inputs. Both envs/ roots pass the SAME names; only the
# values differ. That is the mechanism the lab is about.

variable "name" {
  description = "Prefix for every object this environment creates on the engine."
  type        = string
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.name))
    error_message = "name: lower-case letters, digits and '-', 2-21 characters."
  }
}

variable "env" {
  description = "The environment's name: what APP_ENV says and the edge route it sits behind."
  type        = string
  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,15}$", var.env))
    error_message = "env: lower-case letters and digits, e.g. integration or prod."
  }
}

variable "edge_network" {
  description = "The network the edge root created. This environment's proxy joins it; nothing else does."
  type        = string
}

variable "image" {
  description = "The application image BY DIGEST, registry/owner/name@sha256:<64 hex>. A tag is refused."
  type        = string
  validation {
    # sha256 is checked here and nowhere later: a plan with a tag never starts.
    condition     = can(regex("^[a-z0-9][a-z0-9._/-]*(:[0-9]+/[a-z0-9._/-]+)?@sha256:[0-9a-f]{64}$", var.image))
    error_message = "image must be name@sha256:<64 hex>, with no tag. The deploy jobs are handed a digest, never a tag."
  }
}

variable "replicas" {
  description = "Application copies behind this environment's proxy. ONE resource, count = this."
  type        = number
  default     = 2
  validation {
    condition     = var.replicas >= 1 && var.replicas <= 4 && floor(var.replicas) == var.replicas
    error_message = "replicas: a whole number from 1 to 4 (512 MB space)."
  }
}

# ── what the environment decides: ordinary settings ─────────────────────────

variable "log_level" {
  description = "LOG_LEVEL for the app."
  type        = string
  default     = "info"
  validation {
    condition     = contains(["debug", "info", "warning", "error"], var.log_level)
    error_message = "log_level: debug, info, warning or error."
  }
}

variable "cat_greeting" {
  description = "CAT_GREETING, from the GitHub Environment VARIABLE of the same name."
  type        = string
  validation {
    # Printable ASCII without < > &: Terraform's jsonencode escapes those three
    # and Python's json.dumps escapes non-ASCII, so outside this set the
    # fingerprint output and the app's /ready hash would disagree.
    condition     = length(var.cat_greeting) > 0 && length(var.cat_greeting) <= 64 && can(regex("^[ -;=?-~]+$", var.cat_greeting)) && !strcontains(var.cat_greeting, "&")
    error_message = "cat_greeting: 1-64 printable ASCII characters, no < > & (and not empty: check the environment variable CAT_GREETING)."
  }
}

variable "cats_per_page" {
  description = "CATS_PER_PAGE for the app."
  type        = number
  default     = 3
  validation {
    condition     = var.cats_per_page >= 1 && var.cats_per_page <= 5 && floor(var.cats_per_page) == var.cats_per_page
    error_message = "cats_per_page: a whole number from 1 to 5."
  }
}

# ── what the environment decides: credentials ───────────────────────────────

variable "db_password" {
  description = "DB_PASSWORD, from the GitHub Environment SECRET of that name."
  type        = string
  sensitive   = true
  validation {
    # It goes into a URL unescaped, so it is restricted to URL-safe characters.
    condition     = can(regex("^[A-Za-z0-9_-]{20,128}$", var.db_password))
    error_message = "db_password: 20-128 characters from A-Z a-z 0-9 _ - (it is placed in DATABASE_URL unescaped). Empty means the environment secret DB_PASSWORD is missing."
  }
}

variable "app_secret" {
  description = "APP_SECRET, from the GitHub Environment SECRET of that name."
  type        = string
  sensitive   = true
  validation {
    condition     = length(var.app_secret) >= 20
    error_message = "app_secret: at least 20 characters. Empty means the environment secret APP_SECRET is missing."
  }
}

variable "allow_boom" {
  description = "Lab 6: serve /boom, a 500 on purpose, so the error counter can be seen to move. Integration only."
  type        = bool
  default     = false
}
