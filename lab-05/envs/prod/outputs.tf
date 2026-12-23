output "url" {
  description = "This environment behind the edge, as the deploy job's environment URL."
  value       = "${trimsuffix(var.public_url, "/")}/${module.stack.settings.env}/"
}

output "fingerprint" {
  description = "What /ready will report as config, computed before the apply."
  value       = module.stack.fingerprint
}

output "settings" {
  value = module.stack.settings
}

output "image" {
  value = module.stack.image
}

output "app_containers" {
  value = module.stack.app_containers
}
