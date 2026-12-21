output "url" {
  description = "Where the stack answers. Every probe reads it from here, never from a typed port."
  value       = var.public_url != "" ? trimsuffix(var.public_url, "/") : "http://${var.bind_ip}:${var.port}"
}

output "backends" {
  description = "The names in the proxy's pool. Raise web_count and this list grows."
  value       = docker_container.web[*].name
}

output "upstream_block" {
  description = "The upstream block exactly as templatefile() rendered it into the proxy."
  value       = regex("(?s)upstream web \\{.*?\\n\\}", local.proxy_conf)
}

# No output for the database password, not even a sensitive one. `sensitive`
# only hides a value in the CLI output: it would still sit in the state, where it
# already is anyway (random_password.db, and docker_container.db's env).
