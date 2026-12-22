# The front door. State: lab-05-edge. Not an environment, and no GitHub
# Environment claims it.
#
# It owns the three things neither environment can own, because each exists
# once in the space and both environments need it:
#
#   the published port   one per space, so whatever binds it cannot belong to
#                        integration or prod: destroying one must not take the
#                        other's door with it
#   the shared network   each environment's proxy joins it under <env>-proxy
#   the routes           /integration/ and /prod/, generated from var.envs
#
# It is applied FIRST, before either environment exists, so its upstreams are
# variables resolved per request (see nginx.conf.tftpl). Until an environment
# is applied, its route answers 502: the route exists, nothing is behind it.

terraform {
  required_version = ">= 1.9.0, < 2.0.0"

  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "4.7.0"
    }
  }
}

provider "docker" {
  host = var.docker_host
}

resource "docker_network" "edge" {
  name = "${var.name}-edge"
}

resource "docker_image" "nginx" {
  name         = "nginx:1.27-alpine@sha256:65645c7bb6a0661892a8b03b89d0743208a18dd2f3f17a54ef4b76fb8e2f2a10"
  keep_locally = true
}

resource "docker_container" "edge" {
  name     = "${var.name}-edge"
  image    = docker_image.nginx.image_id
  hostname = "edge"
  restart  = "unless-stopped"

  networks_advanced {
    name = docker_network.edge.id
  }

  # The only `ports` block in lab-05. Loopback only: Caddy is the one thing
  # allowed to face the internet.
  ports {
    internal = 80
    external = var.port
    ip       = var.bind_ip
  }

  upload {
    file    = "/etc/nginx/conf.d/default.conf"
    content = local.edge_conf
  }

  healthcheck {
    test     = ["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1/health"]
    interval = "5s"
    timeout  = "3s"
    retries  = 6
  }

  wait         = true
  wait_timeout = 60
}

locals {
  edge_conf = templatefile("${path.module}/nginx.conf.tftpl", {
    envs       = var.envs
    proxy_port = 80
  })
}
