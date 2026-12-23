variable "docker_host" {
  description = "ssh://... in CI (catshop-cert exports TF_VAR_docker_host). No default."
  type        = string
}

variable "port" {
  description = "The ONE port the roster gave this space (catshop-cert exports TF_VAR_port)."
  type        = number
  validation {
    condition     = var.port >= 1024 && var.port <= 65535
    error_message = "port must be an unprivileged port, 1024-65535."
  }
}

variable "bind_ip" {
  description = "Address the port is published on. Loopback: Caddy is the only thing facing the internet."
  type        = string
  default     = "127.0.0.1"
  validation {
    condition     = var.bind_ip == "127.0.0.1"
    error_message = "The front door binds 127.0.0.1 only."
  }
}

variable "public_url" {
  description = "https://grizik.tech/<login> in CI (catshop-cert exports TF_VAR_public_url)."
  type        = string
  default     = ""
}

variable "name" {
  description = "Prefix for the objects in the space. The envs/ roots use the same one."
  type        = string
  default     = "lab05"
}

variable "envs" {
  description = "The environments the door routes to, each at /<env>/ to <env>-proxy."
  type        = list(string)
  default     = ["integration", "prod"]
  validation {
    condition     = length(var.envs) > 0 && alltrue([for e in var.envs : can(regex("^[a-z][a-z0-9]{1,15}$", e))])
    error_message = "envs: lower-case names, letters and digits."
  }
}
