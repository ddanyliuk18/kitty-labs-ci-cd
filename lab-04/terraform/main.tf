# Lab 4: the place, declared.
#
# A network, a volume, a database, a pool of web copies from ONE resource, and a
# proxy in front of the pool. Public images only. Nothing is built and nothing
# is started by hand.
#
# The order of creation is not written anywhere in this file. Terraform derives
# it from the references, and `terraform graph` prints exactly these edges:
#
#   docker_container.db     -> random_password.db, docker_volume.db,
#                              docker_image.postgres, docker_network.net
#   docker_container.web[*] -> docker_image.nginx, docker_network.net
#   docker_container.proxy  -> docker_container.web[*]
#                              (and through it the nginx image and the network)
#
# The password, the volume, the network and both images have no dependencies,
# so they are created first and in parallel. The database and the web copies
# come next, also in parallel. The proxy comes last, because its configuration
# is rendered from docker_container.web[*].name: reading those names is what
# puts it after the pool. There is no depends_on anywhere.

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
  # An ssh:// URL in CI (TF_VAR_docker_host, set by the certificate step).
  # No default: a default that works on one laptop breaks everywhere else.
  host = var.docker_host
}

# ── the secret ───────────────────────────────────────────────────────────────
# Generated, never typed. Marked sensitive by the provider, which hides it in
# plan output. It is still stored in plain text in the state, which is why the
# state is a secret too.
resource "random_password" "db" {
  length  = 32
  special = false
}

# ── the place ────────────────────────────────────────────────────────────────
# A user-defined network: Docker's embedded DNS (127.0.0.11) answers container
# names only on a network like this, not on the default bridge.
resource "docker_network" "net" {
  name = "${var.name}-net"
}

resource "docker_volume" "db" {
  name = "${var.name}-db-data"
}

resource "docker_image" "postgres" {
  name         = "postgres:16-alpine"
  keep_locally = true
}

# One image for the web copies and the proxy: both are plain nginx, and they
# differ only in the configuration uploaded into them.
resource "docker_image" "nginx" {
  name         = "nginx:1.27-alpine"
  keep_locally = true
}

# ── the database ─────────────────────────────────────────────────────────────
# No `ports` block: nothing outside the network can reach it. Whatever needs it
# (next lab: the application) finds it as `<name>-db` on the network.
resource "docker_container" "db" {
  name    = "${var.name}-db"
  image   = docker_image.postgres.image_id
  restart = "unless-stopped"

  # Sized for the course server: 512 MB for the whole space. The defaults
  # (128 MB of shared buffers, 100 connections) are sized for a real machine.
  command = ["postgres", "-c", "shared_buffers=32MB", "-c", "max_connections=20"]

  env = [
    "POSTGRES_DB=catshop",
    "POSTGRES_USER=catshop",
    "POSTGRES_PASSWORD=${random_password.db.result}",
  ]

  networks_advanced {
    name = docker_network.net.name
  }

  volumes {
    volume_name    = docker_volume.db.name
    container_path = "/var/lib/postgresql/data"
  }

  healthcheck {
    test     = ["CMD-SHELL", "pg_isready -U catshop -d catshop"]
    interval = "5s"
    timeout  = "3s"
    retries  = 10
  }
}

# ── the pool ─────────────────────────────────────────────────────────────────
# ONE resource, var.web_count copies. Two blocks that look alike would be two
# resources, and the proxy's list would not follow a change in their number.
resource "docker_container" "web" {
  count = var.web_count

  name     = "${var.name}-web-${count.index}"
  hostname = "${var.name}-web-${count.index}" # what /whoami answers
  image    = docker_image.nginx.image_id
  restart  = "unless-stopped"

  networks_advanced {
    name = docker_network.net.name
  }

  upload {
    file    = "/etc/nginx/conf.d/default.conf"
    content = file("${path.module}/web.conf")
  }
}

# ── the proxy ────────────────────────────────────────────────────────────────
# The only container with a published port, and it binds where the pipeline
# says: loopback on the course server, where Caddy is the only thing in front.
resource "docker_container" "proxy" {
  name    = "${var.name}-proxy"
  image   = docker_image.nginx.image_id
  restart = "unless-stopped"

  networks_advanced {
    name = docker_network.net.name
  }

  ports {
    internal = 80
    external = var.port
    ip       = var.bind_ip
  }

  upload {
    file    = "/etc/nginx/conf.d/default.conf"
    content = local.proxy_conf
  }
}

locals {
  # The upstream list is generated from the resource, so raising web_count adds
  # a server line here and nobody edits the template.
  proxy_conf = templatefile("${path.module}/nginx.conf.tftpl", {
    backends     = docker_container.web[*].name
    backend_port = 80
  })
}
