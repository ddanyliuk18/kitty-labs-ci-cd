# Promotion record

One image, built once, resolved to one digest, deployed to `integration`, tested there, then
deployed to `prod`.

> **Status, 22 December 2026: nothing has been deployed to the course server yet.** The signer
> answers `403: account … is not on the roster` (lab 4, run 50903892465), so no lab-5 run can
> get a certificate. Everything below the line *Local rehearsal* was measured on a laptop. Every
> server field is marked **PENDING** and will be filled from the Environments page and the run,
> not from memory.

## On the course server

| | value |
|---|---|
| digest | **PENDING**: from the `resolve (one digest)` job's summary |
| decided at | `.github/workflows/lab-05.yml`, job `resolve`, step `pin`: `echo "digest=$digest" >> "$GITHUB_OUTPUT"` |
| GitHub Environments | **PENDING**: `integration`, `prod` (required reviewer, `main` only) and `release-review` are **not created yet**, and neither are their secrets and variables. The grader's `environments` section, 22 Dec: no environments |
| integration | https://grizik.tech/ddanyliuk18/integration/ (**PENDING**: the address I expect, never opened; not deployed, no Environments entry yet) |
| prod | https://grizik.tech/ddanyliuk18/prod/ (**PENDING**: the address I expect, never opened; not deployed, no Environments entry yet) |
| the run | **PENDING**: `https://github.com/ddanyliuk18/kitty-labs-ci-cd/actions/runs/<id>` |
| `/ready` integration | **PENDING** |
| `/ready` prod | **PENDING** |
| prod gate | **PENDING**: the `prod-gate` job's line from a real run (reviewers, deployment branches). Today the real API answers `404` for `prod`, so the gate would stop prod |
| prod approval | **PENDING**: who approved, when, the text GitHub showed |
| QA gating prod | **PENDING**: a green `qa` run (lab 3's `_qa.yml` with `base_url`), and a `qa_break` run that leaves `prod` skipped |
| rollback | **PENDING**: the `workflow_dispatch` run with `digest`, both Environments-page entries, duration end to end, what a user saw |

---

## Local rehearsal (laptop, Docker Desktop, 22 December 2026)

**Not the course server.** The three roots ran unchanged, with `backend "http"` and its lock endpoint,
against a local stand-in for the state server. Images came from a local registry (127.0.0.1:15005)
instead of GHCR. The front door was on 127.0.0.1:18580 and the objects were prefixed `l5t`. Raw logs
are kept outside the repository.

### One artifact

| | |
|---|---|
| v1, built once, pushed, resolved | `sha256:5a1015f2303fcd0129b48ed58786adef30318b1acddb6404fb0c9eeefe77245a` |
| v2 (same code, different `GIT_SHA`) | `sha256:170602525e1c80f51f69a5d607822c94ac84035ceb25cf114dc03bac8f0c734c` |

`/version`, both environments, after the final apply:
```
integration {"digest":"sha256:5a1015f2303fcd0129b48ed58786adef30318b1acddb6404fb0c9eeefe77245a","env":"integration",...}
prod        {"digest":"sha256:5a1015f2303fcd0129b48ed58786adef30318b1acddb6404fb0c9eeefe77245a","env":"prod",...}
```

### Two environments that differ

| | integration | prod |
|---|---|---|
| `/ready` config | `e52b254eff9c6d1c` | `9f45712f463fa1d0` |
| Terraform `fingerprint` output (before the apply) | `e52b254eff9c6d1c` | `9f45712f463fa1d0` |
| secret fingerprint | `8a89f3389761` | `7657d76ec0ce` |
| greeting (variable) | `meow from integration` | `Prod says meow` |
| `/whoami`, 20 requests | app-0 ×10, app-1 ×10 | app-0 ×10, app-1 ×10 |

The course grader's `live` section, pointed at the local edge (`--base http://127.0.0.1:18580`):
`section live  14 pass  0 fail  0 warn`.

### Before `prod` existed

```
/health                200  edge ok
/integration/health    200  ok
/prod/health           502  <html> ... 502 Bad Gateway ... nginx/1.27.5
edge error.log: prod-proxy could not be resolved (3: Host not found)
```

### Rollback, prod v2 → v1, no build: the Terraform half only

This is **not** the pipeline's rollback. The prod root was applied directly with the previous digest. The
`workflow_dispatch` path has not run anywhere yet: `build` skipped, `resolve` checking the digest,
integration redeployed, QA, the prod approval. On the server a rollback also includes the integration
deploy, the QA run and the wait for the click. So the 35.7 s below is the apply alone, not the
rollback's duration.

`terraform apply` with the previous digest: `Plan: 4 to add, 0 to change, 4 to destroy`, apply wall time
**35.7 s**, of which the new copies took 9 s to become healthy. One request every ~0.6 s (mean 580 ms)
for 74 s around the apply:

```
128 requests: 128 x 200, 0 errors
58 answered v2 (170602525e1c), then 70 answered v1 (5a1015f2303f)
for ~1 s both versions answered, interleaved; largest gap between two responses: 1218 ms
```

At this sampling rate, an outage shorter than ~0.6 s could fall between two requests.

The first forward deploy (v1 → v2), before the proxy fix, answered `4 x 502` of 124 requests.
nginx logged `no live upstreams`. The new copies held their alias before Python listened, and
`max_fails=1` took them out of the pool just as the old copies were removed. `max_fails=0` is the fix
(`modules/stack/nginx.conf.tftpl`).
