# Cache: cold run vs warm run

Both runs are the same workflow run on the same commit (`b5a2e51`). The warm run is
"Re-run all jobs" of the cold one, so the code, the runner image and the inputs are
identical and only the caches differ.

- Cold: <https://github.com/ddanyliuk18/kitty-labs-ci-cd/actions/runs/50714072051/attempts/1>
- Warm: <https://github.com/ddanyliuk18/kitty-labs-ci-cd/actions/runs/50714072051/attempts/2>

The run was made cold without deleting any cache. `CACHE_VERSION` went from `v1` to `v2`,
and that changes both the pip key and the buildx cache tag (`buildcache-v2`). So nothing
saved before could match.

## Two caches

| what | where it lives | key |
| --- | --- | --- |
| pip downloads (`~/.cache/pip`) | GitHub Actions cache, `actions/cache@v4` | `pip-Linux-py3.12-v2-<hashFiles(requirements.txt, requirements-dev.txt)>` |
| Docker layers | GHCR, `ghcr.io/ddanyliuk18/catshop-lab02:buildcache-v2` | `cache-from` / `cache-to type=registry,mode=max` |

## Measured (GitHub API, `attempts/{1,2}/jobs`)

| | cold (attempt 1) | warm (attempt 2) |
| --- | --- | --- |
| whole run (`run_started_at` → `updated_at`) | 69 s | 55 s |
| `publish` job | 34 s | 14 s |
| `docker/build-push-action` step | 15 s | 3 s |
| Dockerfile steps reported `CACHED` | 0 | 7 |
| buildx cache import | `buildcache-v2: not found` | `importing cache manifest from …:buildcache-v2` |
| `test` job | 10 s | 8 s |
| pip install step in `test` | 3 s | 2 s |
| pip cache | `Cache not found` → saved | `Cache hit occurred on the primary key … not saving cache` |

The image build got faster, from 15 s to 3 s, which takes the publish job from 34 s to 14 s.
That happens because all 7 WORKDIR/COPY/RUN steps came from `buildcache-v2`,
`pip install --target /opt/deps` included, so nothing had to be built again. The warm run pushed the same digest
(`sha256:fc0880495c4c…`), because every layer and the config were reused. The pip cache
hit, but it saved only about 1 s. These wheels are small, so downloading them was never
the slow part.

## The cache entry, as the API shows it

`GET /repos/ddanyliuk18/kitty-labs-ci-cd/actions/caches` returns this as the newest entry:

- id `12465753811`
- key `pip-Linux-py3.12-v2-e1a950152db1eb55e492bdbb8d39c9a5d99bd6dd201f6e8bb6bdd960cbe5c9b2`
- ref `refs/heads/lab-02`
- 8,352,829 bytes
- created 2026-12-21T02:24:53Z by the cold run
- last accessed 02:28:01Z by the warm run

Asking again with `?key=…&ref=refs/heads/lab-02` returns the same id.
