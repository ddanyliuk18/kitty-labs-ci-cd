# One environment: its own network, its own database, two copies of the app
# from ONE resource, and a proxy in front of them that is the only thing the
# edge can reach.
#
#   edge network  ── <env>-proxy (alias) ──┐   joined by the proxy, and by nothing else
#                                          │
#   <name>-<env> (internal network) ───────┴── app-0, app-1 ── db
#
# The two environments are two calls of this module from two roots with two
# states, so nothing here can name the other environment, and nothing in one
# state can destroy the other's objects.
#
# The environment's database is on the environment's network ONLY. The other
# environment's app is not on that network, so the name does not resolve there:
# not "refused", not "wrong password" — no such host.

terraform {
  required_providers {
    docker = {
      source = "kreuzwerker/docker"
    }
    random = {
      source = "hashicorp/random"
    }
  }
}

locals {
  prefix = "${var.name}-${var.env}"

  # The only place DATABASE_URL is written. The container gets exactly this
  # string, and the fingerprint below hashes exactly this string.
  database_url = "postgresql://catshop:${var.db_password}@db:5432/catshop"

  digest = split("@", var.image)[1]

  # Everything the environment hands the application, except the copy's own
  # number. One map, so the container and the revision below cannot disagree.
  app_env = {
    APP_ENV       = var.env
    LOG_LEVEL     = var.log_level
    CAT_GREETING  = var.cat_greeting
    CATS_PER_PAGE = tostring(var.cats_per_page)
    APP_SECRET    = var.app_secret
    DATABASE_URL  = local.database_url
    IMAGE_DIGEST  = local.digest
    DB_RETRIES    = "30"
    PORT          = "8080"
    # lab 6: whether /boom (a 500 on purpose) exists in this environment
    ALLOW_BOOM = var.allow_boom ? "1" : "0"
  }

  # ── bonus: the plan knows the hash before the deploy does ──────────────────
  # The same material, the same order and the same encoding as config_hash()
  # in app.py: secrets enter as sha256[:12] fingerprints, an empty value as
  # "unset", keys sorted (jsonencode sorts object keys), no spaces.
  fp = {
    app_secret = var.app_secret == "" ? "unset" : substr(sha256(var.app_secret), 0, 12)
    database   = local.database_url == "" ? "unset" : substr(sha256(local.database_url), 0, 12)
  }
  config_material = {
    log_level     = var.log_level
    cat_greeting  = var.cat_greeting
    cats_per_page = var.cats_per_page
    app_secret    = local.fp.app_secret
    database      = local.fp.database
  }
  config_hash = substr(sha256(jsonencode(local.config_material)), 0, 16)
}

# ── the environment's own network ─────────────────────────────────────────────
# internal: no route out of the space. The app and the database need nothing
# from the internet, and the proxy reaches the edge over the edge's network.
resource "docker_network" "env" {
  name     = local.prefix
  internal = true
}

resource "docker_volume" "db" {
  name = "${local.prefix}-db"
}

# ── images, by digest ─────────────────────────────────────────────────────────
# keep_locally: the same bytes are used by the other environment's state and by
# the edge's; a destroy here must not try to delete an image another state's
# containers are running.
resource "docker_image" "app" {
  name         = var.image
  keep_locally = true
}

resource "docker_image" "postgres" {
  name         = "postgres:16-alpine@sha256:e7642ac3e515e24afb33f63eb6a21f3326e4c0ae6110129f5ef206ee48502c93"
  keep_locally = true
}

resource "docker_image" "nginx" {
  name         = "nginx:1.27-alpine@sha256:65645c7bb6a0661892a8b03b89d0743208a18dd2f3f17a54ef4b76fb8e2f2a10"
  keep_locally = true
}

# ── the database ──────────────────────────────────────────────────────────────
resource "docker_container" "db" {
  name     = "${local.prefix}-db"
  image    = docker_image.postgres.image_id
  hostname = "db"
  restart  = "unless-stopped"

  # Small on purpose: two of these share a 512 MB space with four app copies.
  command = ["postgres", "-c", "shared_buffers=16MB", "-c", "max_connections=20"]

  env = [
    "POSTGRES_USER=catshop",
    "POSTGRES_DB=catshop",
    # Read ONCE, when the volume is initialised. Changing DB_PASSWORD later
    # changes this line but not the role's password in the volume (see
    # PROMOTION.md, the prod database bonus).
    "POSTGRES_PASSWORD=${var.db_password}",
  ]

  networks_advanced {
    name    = docker_network.env.id
    aliases = ["db"]
  }

  volumes {
    volume_name    = docker_volume.db.name
    container_path = "/var/lib/postgresql/data"
  }

  healthcheck {
    test         = ["CMD-SHELL", "pg_isready -U catshop -d catshop"]
    interval     = "3s"
    timeout      = "3s"
    retries      = 20
    start_period = "5s"
  }

  # Apply returns when Postgres answers, not when the process started.
  wait         = true
  wait_timeout = 120
}

# ── the application, two copies from ONE resource ────────────────────────────
# A new name for every new configuration, so a new copy can start before the
# old one is removed (create_before_destroy needs two names). The keepers hold
# the image and a hash of the environment, never the secrets themselves.
resource "random_id" "revision" {
  byte_length = 3
  keepers = {
    image = var.image
    env   = sha256(jsonencode(local.app_env))
  }
  lifecycle {
    create_before_destroy = true
  }
}

resource "docker_container" "app" {
  count = var.replicas

  # The revision in DECIMAL, not hex: the course's log reader finds the app
  # containers by removing every name that looks like a database, a proxy or
  # a front door, and a hex suffix such as "3fdb1c" contains "db". Digits only
  # cannot spell anything.
  name     = "${local.prefix}-app-${count.index}-${random_id.revision.dec}"
  image    = docker_image.app.image_id
  hostname = "${var.env}-app-${count.index}"
  restart  = "unless-stopped"

  env = concat(
    [for k in sort(keys(local.app_env)) : "${k}=${local.app_env[k]}"],
    ["INSTANCE_ID=app-${count.index}"],
  )

  # Two names per copy on the environment's network: app-<n> is THIS copy
  # (the proxy's upstream, and lab 6's per-copy /metrics route), app is any.
  # The old and the new copy share the alias while both run.
  networks_advanced {
    name    = docker_network.env.id
    aliases = ["app-${count.index}", "app"]
  }

  # Ready to receive traffic before Terraform moves on, so the old copy is
  # destroyed only after its replacement answers /health.
  wait         = true
  wait_timeout = 120

  # No depends_on the database, on purpose: app.py retries it (DB_RETRIES),
  # and a dependency would make Terraform force create_before_destroy onto
  # the database too, whose name cannot be in use twice.

  lifecycle {
    create_before_destroy = true
  }
}

# ── the proxy: the environment's one door ────────────────────────────────────
resource "docker_container" "proxy" {
  name     = "${local.prefix}-proxy"
  image    = docker_image.nginx.image_id
  hostname = "${var.env}-proxy"
  restart  = "unless-stopped"

  networks_advanced {
    name = docker_network.env.id
  }

  # The only object of this environment on the edge's network, under the name
  # the edge routes /<env>/ to. No `ports` block anywhere in this module.
  networks_advanced {
    name    = var.edge_network
    aliases = ["${var.env}-proxy"]
  }

  upload {
    file    = "/etc/nginx/conf.d/default.conf"
    content = local.proxy_conf
  }

  healthcheck {
    test     = ["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1/proxy-health"]
    interval = "5s"
    timeout  = "3s"
    retries  = 6
  }

  depends_on = [docker_container.app]
}

locals {
  proxy_conf = templatefile("${path.module}/nginx.conf.tftpl", {
    replicas = var.replicas
    app_port = 8080
    env      = var.env
  })
}
