# Three of these names are fixed by the course, because one grader reads every
# configuration in the class: docker_host, port and bind_ip (and the output
# url). The pipeline sets all three, plus public_url, as TF_VAR_* from the
# certificate it was issued.

variable "docker_host" {
  type        = string
  description = "The Docker engine to deploy into. In CI: ssh://<your space>@<course server>, from TF_VAR_docker_host."
  # No default, on purpose: one that works on a single machine is a default that
  # breaks in CI, and the error would not mention it.
}

variable "port" {
  type        = number
  description = "The host port the proxy publishes. Given by the course server for your space."
  default     = 8080
}

variable "bind_ip" {
  type        = string
  description = "The host address the proxy's port binds to. 127.0.0.1 on the course server, where Caddy is the only front door."
  default     = "127.0.0.1"
}

variable "public_url" {
  type        = string
  description = "Where the stack answers from outside (https://grizik.tech/<login>/). Empty means the published port itself."
  default     = ""
}

variable "name" {
  type        = string
  description = "Prefix for every resource name, so two copies of the stack can coexist on one engine."
  default     = "catshop"
}

variable "web_count" {
  type        = number
  description = "How many web copies sit behind the proxy."
  default     = 2

  validation {
    # One copy is nothing to balance. More than four does not fit the 512 MB a
    # space has on the course server.
    condition     = var.web_count >= 2 && var.web_count <= 4
    error_message = "web_count must be between 2 and 4."
  }
}
