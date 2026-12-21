# Both caches, and the minutes

## The runs

All three runs are on the same commit, `769ba78`, with the same jobs and `break_qa=false`.
Only the caches differ.

- Cold: <https://github.com/ddanyliuk18/kitty-labs-ci-cd/actions/runs/50887663064>, the push of
  `769ba78`. It is the first run under the new namespace `lab03-v2`, so neither cache had an
  entry.
- Warm: <https://github.com/ddanyliuk18/kitty-labs-ci-cd/actions/runs/50888227087>, a
  `workflow_dispatch` run started right after the cold one finished.
- Warm, again: <https://github.com/ddanyliuk18/kitty-labs-ci-cd/actions/runs/50889165077>.

The run was made cold without deleting anything: `cache_namespace` went from `lab03-v1` to
`lab03-v2`. That prefix is in both the pip key and the buildx `scope`.

## The numbers

Whole run, `run_started_at` to `updated_at`, as the API reports it:

- **cold: 87 s**
- **warm: 82 s**, and 81 s the second time
- **saving: 5–6 s end to end (6–7%)**

Per job and step, from `/actions/runs/{id}/jobs`, cold against warm:

| | cold | warm | saved |
| --- | --- | --- | --- |
| `build / image` job | 36 s | 21 s | 15 s |
| the build-push step in it | 15 s | 2 s | 13 s |
| Dockerfile steps reported `CACHED` | 0 | 7 | |
| `compat / test (py3.13)` job | 14 s | 9 s | 5 s |
| its pip install (setup-python + install) | 6 s | 2 s | 4 s |
| `build / test (py3.12)` job | 9 s | 7 s | 2 s |
| `qa / suite (no-partner)` job | 24 s | 24 s | 0 |
| `qa / suite (partner)` job | 23 s | 36 s | −13 s (noise) |

**The layer cache did the work.** The image build went from 15 s to 2 s: all 7 WORKDIR, COPY and
RUN steps came from `type=gha`, `pip install` in the builder stage included.

The pip cache saved 2 to 5 s per test job.

- Cold: `Cache not found` → `Downloading psycopg_binary-…-cp312…(4.2 MB)` → `Cache saved`.
- Warm: `Cache restored from key: lab03-v2-pip-Linux-py3.12-…` → `Using cached psycopg_binary…`
  → `not saving cache`.

## Why the whole run moved so little

About a third of every run is the QA stage, and nothing in it is cached (see the last
section). It is also noisy. The partner row took 23 s cold and 36 s warm. The steps that made
the difference are not cache steps: checkout 0 → 4 s, setup-python 2 → 7 s. A 13 s swing in a
job the caches never touch is the same size as the whole build saving.

So the 20% bar on the whole run is not met, and these runs say why. The caches are real,
fetched back by the API, and they shorten the two jobs they serve by 15 s and 5 s.

## The key that was wrong first

The first attempt keyed pip on `lab03-v1-pip-<os>-<hashFiles(requirements…)>`, with no Python
version. Both callers, 3.12 and 3.13, share that key:

- In run 50882423801 both missed. 3.13 saved its wheels first. 3.12 got
  `Failed to save: Unable to reserve cache with key …, another job may be creating this cache`.
- In run 50882891069, 3.12 got an exact hit on that key and still
  `Downloading psycopg_binary-3.2.3-cp312…(4.2 MB)`, because the entry held the cp313 wheel.
  `Cache hit occurred on the primary key …, not saving cache` meant it would never be fixed while
  the requirements stayed the same.

The fix puts `py${{ inputs.python_version }}` into the key and into `restore-keys`. Now there is
one entry per interpreter: `lab03-v2-pip-Linux-py3.12-…` and `…-py3.13-…`, about 8 MB each.
`restore-keys` (the same prefix without the hash) is configured but has not been exercised: the
requirements did not change between these runs.

## What the API holds

`GET /repos/ddanyliuk18/kitty-labs-ci-cd/actions/caches` shows four key families:

- `lab03`: the pip entries;
- `buildkit`: the layer blobs;
- `index`: buildkit's index entries;
- `pip`: the lab 2 entries.

The newest entry is `index-lab03-v2-image-1-0d5c18d2#5`, 5,491 bytes. Asked for again by its own
key and ref, it comes back with the same id, `12514515004`.

## What is not cached, on purpose

**The image under test in QA.** `_qa.yml` pulls the app from GHCR, by digest, in every run.
Caching it, with an artifact or a `docker save` into the Actions cache, would test bytes that
came from a runner rather than from the registry. The point of the stage is that it tests
exactly what was published, and that a wrong digest fails.

Also not cached:

- **`postgres:16-alpine` and `wiremock/wiremock:3.6.0`.** They take 6–10 s to pull per row. The
  given compose file names them by tag, and a cached copy would hide a moved tag. A
  save-and-load would also spend about as long as the pull, out of the same 10 GB.
- **The QA suite's two packages** (`pytest`, `requests`): 2 s, not worth a key.
