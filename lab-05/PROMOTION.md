# Promotion record

One image, built once, resolved to one digest, deployed to `integration`, tested there, then
deployed to `prod`.

> **Status, 23 December 2026.** Deployed to the course server by the pipeline. Every value in the
> next section was copied from the run's log, the GitHub API or a probe from outside. The local
> rehearsal below it is kept for comparison.

## On the course server

| | value |
|---|---|
| digest | `sha256:2973d9e96a4353f74213125ab55d32ed6330a4a960567e92109fc61d8e7fd739`. It was built once, by the push run [51383388632](https://github.com/ddanyliuk18/kitty-labs-ci-cd/actions/runs/51383388632) for the merge commit `ffbd5c2`, and the same run's `resolve (one digest)` job resolved it |
| decided at | `.github/workflows/lab-05.yml`, job `resolve`, step `pin`: `echo "digest=$digest" >> "$GITHUB_OUTPUT"` |
| the run that put it there | [51386499543](https://github.com/ddanyliuk18/kitty-labs-ci-cd/actions/runs/51386499543): `workflow_dispatch` on `main` with that `digest` (so `build` was skipped) and `clear_space` (lab 4 → lab 5). Started 16:49:57 UTC, finished 17:05:25 UTC, conclusion `success` |
| integration | https://grizik.tech/ddanyliuk18/integration/: GitHub Deployment `8797495478`, ref `main`, sha `ffbd5c2`, status `success` |
| prod | https://grizik.tech/ddanyliuk18/prod/: GitHub Deployment `8797729210`, ref `main`, sha `ffbd5c2`, status `success` |
| `/version` | the same digest in both environments, `"sha":"ffbd5c25be9ecf57f5317b351409c9a460867fe5"` |
| `/ready` integration | `config bf632b521632e7bb`, secret `e66e26a8f3d9`, greeting `meow from integration`, `cats_per_page` 2, `log_level` debug |
| `/ready` prod | `config c8d24540b20a7974`, secret `f915547c7b69`, greeting `Prod says meow`, `cats_per_page` 3, `log_level` info |
| prod gate | `prod: 1 required reviewer(s), deployment branches: custom: branch:main, prevent self-review: false`, and the same for `release-review` |
| prod approval | `ddanyliuk18` approved `release-review` (`sign-off` ran 17:00:49), then `prod` (`prod` ran 17:03:28 → 17:05:24) |
| QA gating prod | **green:** `qa (against integration)` passed with `9 passed in 17.07s` before either approval was asked for. **red:** [51391844457](https://github.com/ddanyliuk18/kitty-labs-ci-cd/actions/runs/51391844457), dispatched with `qa_break` and the same digest. Edge and integration planned `No changes` (exit 0). **Attempt 1:** QA never reached integration (`9 errors`, `[Errno 101] Network is unreachable` from the runner). That is a network failure, not the experiment, so only the failed job was re-run. **Attempt 2:** `1 failed, 8 passed`, with `AssertionError: … integration runs sha256:2973d9e9…, the pipeline resolved sha256:0000…0000` in `test_runs_the_promoted_digest`. Both times `sign-off` and `prod` were **skipped**, nothing asked for approval, and prod still ran `sha256:2973d9e9…` (its last deployment is still `8797729210`) |
| course grader | [51390719797](https://github.com/ddanyliuk18/kitty-labs-ci-cd/actions/runs/51390719797): `files 38 pass 0 fail 0 warn`, `live 14 pass 0 fail 0 warn`, `environments 7 pass 0 fail 0 warn` |
| rollback | measured between two genuinely different images: lab 6's image in `prod`, then back to the digest above with the `digest` input and no build. The result is reported in the lab 5 PR (#5), not in this file. Any change under `lab-05/` re-runs the whole pipeline, and it would deploy again only to record a number |

What `clear_space` removed, from the `edge` job's own log:

```text
## before
catshop-proxy	65645c7bb6a0	Up 2 hours
catshop-db	e7642ac3e515	Up 2 hours (healthy)
catshop-web-0	65645c7bb6a0	Up 2 hours
catshop-web-1	65645c7bb6a0	Up 2 hours
## after
```

Lab 4's four containers, nothing else. The lab 4 state was not touched. Then the edge was applied:
`Apply complete! Resources: 3 added`. `/health` answered `503` for tries 1–5 and `200` on try 6. Both
`/integration/health` and `/prod/health` answered `502`: the route exists, and no environment is behind
it yet.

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
