output "fingerprint" {
  # The hash /ready will report, known at plan time. It is derived from two
  # sensitive values, so Terraform marks it sensitive and refuses to print it
  # until told otherwise. Saying nonsensitive() is honest here because what
  # leaves is a truncated sha256 of 12-character fingerprints of long random
  # values — the same string app.py serves to anybody on /ready.
  description = "config_hash() of app.py, computed by Terraform before anything is deployed."
  value       = nonsensitive(local.config_hash)
}

output "settings" {
  description = "The non-secret part of the configuration, as the app will report it."
  value = {
    env           = var.env
    log_level     = var.log_level
    cat_greeting  = var.cat_greeting
    cats_per_page = var.cats_per_page
  }
}

output "image" {
  description = "What is deployed: name@sha256:..."
  value       = var.image
}

output "digest" {
  value = local.digest
}

output "app_containers" {
  value = docker_container.app[*].name
}

output "proxy" {
  value = docker_container.proxy.name
}

output "network" {
  value = docker_network.env.name
}

output "db_container" {
  value = docker_container.db.name
}
