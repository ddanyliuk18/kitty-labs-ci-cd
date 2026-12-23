# Environment: prod. State: lab-05-prod.
#
# This root is a backend, a provider and ONE call of modules/stack. envs/integration
# is the same file with a different name and two different ordinary settings;
# everything secret arrives from the GitHub Environment the job claims.

terraform {
  required_version = ">= 1.9.0, < 2.0.0"

  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "4.7.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "3.9.1"
    }
  }
}

provider "docker" {
  host = var.docker_host

  dynamic "registry_auth" {
    for_each = var.registry_username == "" ? [] : ["ghcr.io"]
    content {
      address  = registry_auth.value
      username = var.registry_username
      password = var.registry_password
    }
  }
}

# The edge root must have been applied first: this lookup is what fails, with
# the network's name in the message, when it was not.
data "docker_network" "edge" {
  name = "${var.name}-edge"
}

module "stack" {
  source = "../../modules/stack"

  name         = var.name
  env          = "prod"
  edge_network = data.docker_network.edge.name
  image        = var.image
  replicas     = var.replicas

  # Ordinary settings that differ on purpose and are not secret, so they are
  # reviewed in a diff rather than set in a web page.
  log_level     = "info"
  cats_per_page = 3

  # Lab 6: no /boom here. A 500 on purpose is a test fixture, and prod is not
  # where test fixtures live.
  allow_boom = false

  cat_greeting = var.cat_greeting
  db_password  = var.db_password
  app_secret   = var.app_secret
}
