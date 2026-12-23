# What this repository builds, labs 1 to 6

One application, catshop, a small Flask shop. It goes from a laptop to two
running environments on the course server, and in lab 6 it reports how it is
doing. Each lab lives on its own branch and pull request (`lab-01` … `lab-06`).
Labs 4 to 6 build on each other; labs 1 to 3 are the parts they reuse.

```
 commit to main
   │
   ▼
 build ─────────► resolve ──────────► edge ──► integration ──► qa ──► [sign-off] ──► prod ──► observe
 one image,       name@sha256:…,      front    Environment     lab 3's   optional       Environment     the course
 pushed to GHCR   the ONLY image      door,    "integration",  _qa.yml   third          "prod":         platform has
 (lab 2/3)        input from here on  state    state           against   Environment    required        all 4 copies,
                                      lab-05-  lab-05-         the URL                  reviewer,       no request_id
                  prod-gate ──────────edge     integration                               main only,      label
                  reads prod's protection rule; no rule, no prod ──────────────────────► state lab-05-prod
```

## What each lab added, and where it still shows

| lab | what it built | where it lives today |
|---|---|---|
| 1 · containers | Dockerfile: base pinned by digest, multi-stage, no pip at runtime, `USER 10001`. Compose with Postgres, healthchecks, separate networks | the same Dockerfile shape is `lab-05/app/Dockerfile` |
| 2 · test, build, publish | 17 unit tests; build and push to GHCR; `verify` pulls the image by digest anonymously and checks the revision label; no `latest` tag | GHCR is still the registry; the image is still addressed by digest |
| 3 · no repetition | reusable `_build-and-test.yml`; `_qa.yml` runs a suite against an image by digest; pip and layer caches; concurrency | `_qa.yml` is reused by lab 5 with a second mode, `base_url`, to test a running environment |
| 4 · infrastructure as code | Terraform with the docker provider; remote, locked state; only the proxy publishes a port; a database with no `ports` | `lab-05/modules/stack` is that stack, parameterised by environment |
| 5 · two environments | one module, two roots (`envs/integration`, `envs/prod`), one edge (`edge/`); one digest to both; per-environment secrets in GitHub Environments; prod behind a human reviewer and `prod-gate` | `lab-05/`, `.github/workflows/lab-05.yml` |
| 6 · observability | `/metrics` (counter by route, method and status; an error counter; a latency histogram); JSON logs with the request id; one scrape route per copy; `/metrics` refused through Caddy | `lab-05/app/app.py`, both `nginx.conf.tftpl`, `lab-06/` |

## The running system (course server, after a green run)

```
 internet ──► Caddy (course) ──► 127.0.0.1:<my port> ──► edge nginx
                 adds X-Forwarded-For                      │  /integration/…  ──► integration-proxy ──► app-0 / app-1 ──► integration-db
                                                           │  /prod/…         ──► prod-proxy        ──► app-0 / app-1 ──► prod-db
 course VictoriaMetrics ─(loopback, no XFF)─► same port ───┘  /<env>/metrics/<n> ──► that env's proxy ──► app-<n> only
```

- **One published port.** Only the edge publishes, on `127.0.0.1`. Proxies,
  apps and databases have no `ports` block and talk over per-environment Docker
  networks.
- **One image, two configurations.** Both environments run the same
  `ghcr.io/<owner>/catshop-lab05@sha256:…`. What differs comes from each
  Environment: `DB_PASSWORD`, `APP_SECRET`, `CAT_GREETING`, the log level and the
  page size. `/ready` reports a hash of that configuration, and the plan prints
  the same hash before anything is deployed.
- **Three states, all remote and locked.** `lab-05-edge`, `lab-05-integration`
  and `lab-05-prod`, in the course's HTTP state backend (`catshop-state`), with a
  lock endpoint. No state file is ever in the repository.
- **No long-lived credential.** Each run gets a short-lived certificate from
  the course signer (`catshop-cert`, through GitHub OIDC) to reach the server's
  Docker engine. The registry pull uses the job's own `GITHUB_TOKEN`.
- **Prod is gated twice.** The `prod` Environment has a required reviewer and
  allows deployments from `main` only. `prod-gate` reads that rule from the API
  and refuses to continue if it is missing or any wider.

## What lab 6 added, in one place

| piece | file | what it does |
|---|---|---|
| metrics | `lab-05/app/app.py` | `app_requests_total{route,method,status}`, `app_errors_total` (5xx only), `app_request_seconds` histogram with chosen buckets; route **templates**, `unmatched` for no match; no request id anywhere in a label |
| logs | `lab-05/app/app.py` | one JSON object per line: `ts`, `level`, `msg`, `request_id`, `env`; `X-Request-ID` taken if sane, made up if absent, always returned; secrets redacted |
| a 500 on purpose | `lab-05/app/app.py`, `envs/*/main.tf` | `/boom` exists only where `allow_boom = true` (integration) |
| one target per copy | `lab-05/modules/stack/nginx.conf.tftpl` | `location = /metrics/<n>` for each `n` in `range(replicas)`, each to `app-<n>` and no other |
| closed to the internet | `lab-05/edge/nginx.conf.tftpl` | `/<env>/metrics…` answers 403 when `X-Forwarded-For` is present, which Caddy always sets and the loopback scrape never does |
| in the pipeline | `lab-05/qa/test_deployed.py`, `lab-05.yml` → `observe` | QA asks for every `/metrics` URL from outside and expects a refusal; `observe` asks the platform for all four copies |
| for the laptop | `lab-06/obs/` | the course's VictoriaMetrics plus Grafana (provisioned dashboard), vmalert with `lab-06/alerts.yml`, a load generator |
| the answers | `lab-06/QUERIES.md` | three queries with what they returned |

## Running lab 6 on a laptop

```bash
# the lab-5 stack must already be up on a Docker network (here: l6t-edge)
cd lab-06/obs
STACK_NETWORK=l6t-edge docker compose -f compose.yaml -f compose.stack.yaml up -d
docker run -d --name load --network l6t-edge -v "$PWD:/l:ro" python:3.12-slim python -u /l/load.py
# Grafana     http://127.0.0.1:3000/d/catshop
# vmui        http://127.0.0.1:8428/vmui/
# vmalert     http://127.0.0.1:8880/api/v1/alerts
```

`scrape.stack.yml` names the edge container `l6t-edge`. Change it to wherever
your edge answers. Everything binds to `127.0.0.1`.

## Where the evidence is

The course server refuses this account (`403 … not on the roster`), so no
server evidence for labs 4 to 6 exists yet, and every such figure says
**PENDING**. The local rehearsal used the same Terraform roots, image and
pipeline logic against Docker Desktop. Those outputs are kept outside the
repository (they contain container names and local paths, never secrets), and
the pull request quotes them.
