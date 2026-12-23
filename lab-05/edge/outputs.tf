output "url" {
  description = "The front door: public in CI, loopback otherwise."
  value       = var.public_url != "" ? trimsuffix(var.public_url, "/") : "http://${var.bind_ip}:${var.port}"
}

output "network" {
  description = "The network each environment's proxy joins (envs/* look it up by this name)."
  value       = docker_network.edge.name
}

output "routes" {
  value = [for e in var.envs : "/${e}/ -> ${e}-proxy:80"]
}
