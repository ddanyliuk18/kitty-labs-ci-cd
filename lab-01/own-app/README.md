# StudyRoom server — Lab 1 bonus, "your own application"

StudyRoom lets a group of people listen to the same music at the same time: clients join a
room, the server streams the room's track to every member over UDP (Opus, 20 ms frames), and
members can upload their own MP3s into the room. This folder containerises the **server**
and repeats all three Lab 1 sections against it.

## Where the code comes from, and who wrote it

This folder holds two kinds of code, kept in separate commits:
- the **original team project**, which was not written for this lab;
- the **Lab 1 adaptation**, which was.

### 1. The original team project

- Source: the team course project `course_project_II` (C++17), commit
  `678a2257aa4d96ad4511d30e6e4c03f9d07bbf73` (branch `client-dev`, 24 Jul 2026).
- Written by the project team before Lab 1. The **authoritative record of who wrote what is
  that repository's Git history**. It is not rewritten, squashed or re-attributed here. Its
  commit identities, as recorded: `Daryna`, `dburdak` / `Daryna Burdak`, `mariiaosinnia`.
- **Daryna Danyliuk**, who submits this lab, contributed the **TCP client and the UI** to
  the original project. Both live in `client/`, which is **not part of this folder**. This
  folder containerises the server only.
- What *is* imported here is the team's server, protocol and test code. Commits touching
  each imported folder up to `678a225`:

  | Path | Commits per identity |
  |---|---|
  | `server/` | `mariiaosinnia` 26 · `dburdak` 12 · `Daryna Burdak` 10 · `Daryna` 9 |
  | `shared/` | `mariiaosinnia` 9 · `dburdak` 3 · `Daryna Burdak` 2 · `Daryna` 2 |
  | `tests/` | `mariiaosinnia` 4 · `dburdak` 1 · `Daryna` 1 |
  | `CMakeLists.txt` | `mariiaosinnia` 9 · `Daryna` 5 · `dburdak` 1 |

  Reproduce with `git log --format=%an 678a225 -- server | sort | uniq -c` in the original
  repository. A commit count shows who touched a folder, not who wrote each line.
- The import commit contains those files **byte-for-byte as in `678a225`**, taken with
  `git archive` from the commit rather than from a working tree, so nothing uncommitted came
  along. Only what the server needs was taken:
  - `server/`, without `test_ping.py`, which hard-codes a public server address;
  - `shared/`;
  - the top-level `CMakeLists.txt` and `boost_throw_exception_compat.cpp`;
  - the server unit tests.

  Left out:
  - `client/`;
  - the client UI tests;
  - build output;
  - every MP3 in the original. Those include commercial recordings, which do not belong in a
    public repository.
- `server/dr_mp3.h` is the third-party single-header MP3 decoder by David Reid (dr_libs,
  based on minimp3), vendored unchanged by the original project. Its licence is a choice of
  public domain or MIT No Attribution, as the file states.

### 2. The Lab 1 adaptation (AI-assisted)

Written for this lab with the help of an AI assistant (Claude, by Anthropic), as the course
permits:
- every change listed in *What changed for Lab 1* below;
- the `Dockerfile`, `.dockerignore`, `compose.yaml` and `experiments/`;
- `scripts/`;
- this README and `REPORT.md`.

The two test tones in `tracks/` and `scripts/fixtures/` are synthesised sine waves
(`scripts/make-test-audio.sh`), not recordings.

Because the import is its own commit, `git diff <import> <adaptation> -- lab-01/own-app` shows
exactly what Lab 1 added, and `git log` / `git blame` keep the two apart.

## Architecture

```text
            host                                   compose project "studyroom-lab01"
  ┌───────────────────────┐        ┌──────────────────────────── frontend (bridge) ──┐
  │ desktop client        │ TCP 25045 (binary protocol)                              │
  │ smoke_test.py         │──────▶ │ app: studyroom-server   uid 10001                │
  │ curl                  │ UDP 25046 (Opus audio, both ways)                        │
  │                       │ HTTP 8080 (/health, /ready)   /data ◀── volume "audio"   │
  └───────────────────────┘        └──────────────┬───────────────────────────────────┘
                                   backend (internal: true, no route out)
                                         ┌────────┴─────────┐
                                         │ db: postgres:16  │ ◀── volume "pgdata"
                                         └──────────────────┘   (no published port)
```

One process, four threads: the TCP protocol (`io_context`), the UDP receiver, the UDP
scheduler that sends a frame every 20 ms, and (new) the HTTP probe on its own `io_context`.

| State | Where it lives | Why |
|---|---|---|
| Users, rooms, queues, UDP endpoints, voice | memory | Meaningless once the process that owned the sockets is gone |
| Uploaded MP3 files | `DATA_DIR/uploads/room_N/` on the `audio` volume | Bytes belong on a filesystem |
| Which uploads form the library, under which id | PostgreSQL table `tracks` on `pgdata` | Survives restart and recreate; queried at startup |
| Default tracks | in the image, `/app/tracks` | Part of the release, not user data |

## What changed for Lab 1

Everything else is the team's code, unchanged. In `server/`:

| File | Change |
|---|---|
| `AppConfig.{h,cpp}` *(new)* | All configuration from the environment, validated; absolute paths; password masked in logs |
| `HttpServer.{h,cpp}` *(new)* | `GET /health` (liveness) and `GET /ready` (readiness) on Boost.Beast, on their own thread |
| `TrackStore.{h,cpp}` *(new)* | libpq: schema (upload ids constrained to 1000–65535), parameterised insert, load, delete, ping; one short connection per call |
| `main.cpp` | Unbuffered logs; exit 2 on bad config, 1 on any fatal error (it returned 0 before); `DATA_DIR` write check |
| `Server.{h,cpp}` | Wires the above together: HTTP first, then default tracks, then library restore, then serve; SIGTERM handled |
| `UdpAudioServer.{h,cpp}` | Default tracks loaded in sorted order (stable ids); `loadTrack`/`registerTrack`; a bad upload no longer throws out of the thread |
| `Executor.cpp` | Advertises the configured UDP port; uploads go under `DATA_DIR` |
| `TCPServer.cpp` | Listens on the configured TCP port |
| `CMakeLists.txt`, `server/CMakeLists.txt`, `tests/CMakeLists.txt` | `BUILD_CLIENT` option (OFF); libpq via pkg-config; installed GoogleTest preferred |

Behaviour change, deliberately: with a database configured, uploaded tracks appear in
`ListTracks` (the shared library), because that is what makes them reachable after a restart.
Rooms do not survive a restart, and before this change an upload was visible only in its
room's queue. Without `DATABASE_URL` the original behaviour is kept exactly.

## Build and run

```bash
cd lab-01/own-app
cp .env.example .env                        # then change the password
docker compose up -d --build app            # brings db too, waits for it to be healthy
curl localhost:8080/health                  # ok
curl localhost:8080/ready                   # {"ready":true,"library":"postgres",...}
python scripts/smoke_test.py full           # the real protocol: TCP, UDP audio, upload
docker compose down                         # keeps the data;  down -v deletes it
```

The image alone, without a database (in-memory library, the original behaviour):

```bash
docker build -t studyroom-server .
docker run --rm -p 8080:8080 -p 25045:25045 -p 25046:25046/udp studyroom-server
docker build --target test -t studyroom-test .   # compiles and runs the 77 unit tests
```

A native build needs Boost headers, Opus, libpq and pkg-config:
`cmake -S . -B build -DBUILD_CLIENT=OFF && cmake --build build --target server`.

## Environment variables

| Variable | Default | Validation / meaning |
|---|---|---|
| `HTTP_PORT` | `8080` | 1–65535, must differ from `TCP_PORT` |
| `TCP_PORT` | `25045` | 1–65535; the client protocol |
| `UDP_PORT` | `25046` | 1–65535; sent to clients in `RoomJoined`, so publish it under the same number |
| `DATA_DIR` | `/data` | Made absolute; `uploads/` is created in it; must be writable, or exit 1 |
| `DEFAULT_TRACKS_DIR` | `/app/tracks` | `*.mp3` loaded at startup, ids 1, 2, 3... in name order; missing = warning |
| `DATABASE_URL` | unset | `postgresql://...`; unset = in-memory library |
| `DB_RETRIES` | `30` | 1–600 connection attempts at startup, 1 s apart, before giving up with exit 1 |

Compose reads `POSTGRES_PASSWORD` from `.env`, which is git-ignored and docker-ignored.

## Ports and networks

| Port | Protocol | Published | Purpose |
|---|---|---|---|
| 8080 | TCP | yes | `/health`, `/ready` |
| 25045 | TCP | yes | StudyRoom protocol |
| 25046 | UDP | yes, same number | Opus music and voice |
| 5432 | TCP | **no** | PostgreSQL, reachable only on `backend` |

`backend` is `internal: true`: the app reaches `db` by name, and `db` cannot reach the
internet. Checked three ways:
- `db` has no default route in `/proc/net/route` (`app` has one);
- a TCP connection to `1.1.1.1:443` by IP fails from `db` with `Network is unreachable`, and
  succeeds from `app`;
- `getent hosts example.com` fails in `db`.

Only `app` is on `frontend`, which carries the published ports.

## Persistence

- **Upload:** the file is written to `DATA_DIR/uploads/room_N/`, then decoded (a file that is
  not valid MP3 is refused), then `INSERT ... RETURNING id`, then registered in memory under
  that id. If the insert fails, the upload fails and its file is deleted, so no file outlives
  a failed write.
- **Startup:** wait for the database (`DB_RETRIES`), `CREATE TABLE IF NOT EXISTS`, load every
  row, decode its file, register it under its stored id. Nothing is inserted at startup, so
  restarts cannot create duplicates.
- **Ids:** default tracks are 1, 2, 3... (sorted file names, at most 999). Uploads take
  database identity values from 1000, capped at 65535 (the protocol's `uint16` track id), and
  a `CHECK (id BETWEEN 1000 AND 65535)` refuses any other id, even one inserted by hand. So the
  two ranges never meet and an upload keeps its id forever. See REPORT.md, S3.4.
- **Row without file** (volume replaced, file deleted): logged and skipped; the server starts.
- **File without row** (an upload interrupted before its insert): logged as an orphan and
  ignored.
- **Database down at runtime:** `/health` 200, `/ready` 503 with the reason, the protocol and
  streaming keep working, uploads are refused. It heals by itself, because every database
  call opens a fresh connection.

## Reproducing the experiments

```bash
bash scripts/section1-2-experiments.sh   # build cache, .dockerignore, EXPOSE, sizes, non-root
PY=python bash scripts/section3-experiments.sh   # persistence, failures, down -v  (destructive for this stack)
# section1-2 needs ~6 GB free for Docker: it builds 8 images (the naive ones are ~0.9 GB each)
# and removes only those tags at the end. A failed build is retried once and the log says so.
python scripts/smoke_test.py --help
```

## Test results

Actual runs on Windows 11 with Docker Desktop (Engine 29.10.1). Details and the raw lines are
in [REPORT.md](REPORT.md).

| Check | Result |
|---|---|
| Team's unit tests against the adapted code (`--target test`) | **77/77 passed**, 0 compiler warnings (re-run on the final code) |
| Smoke test, bare image, in-memory library | **10/10 PASS**, incl. 103 UDP Opus packets in 2 s through Docker Desktop NAT |
| Section 3 script (persistence, failures, `down -v`) | **17 PASS / 0 FAIL**, in each of three runs |
| Track id outside 1000–65535 inserted by hand | refused by the `CHECK` constraint (ids 5 and 70000 tried) |
| Upload survives `restart` and `down`/`up` | yes: track 1000 restored from Postgres |
| `down -v` | library back to the default track only, 0 rows |
| Database stopped at runtime | `/health` 200, `/ready` 503, ping answered, upload refused, no file left |
| Database unreachable at startup | `fatal: database unreachable after 3 attempt(s)`, exit code 1 |
| App first, database 6 s later, no `depends_on` | 3× `db not ready`, then `db ready after 4 attempt(s)` (own retry loop) |
| Same with `depends_on: service_healthy` | `db ready after 1 attempt(s)` |
| `docker stop` | 0.87 s / 0.74 s in two runs, exit code 0 (SIGTERM handled) |
| Process user | uid 10001, writes `/data/uploads`; `DATA_DIR=/app/data` → `Permission denied`, exit 1 |
| Invalid configuration (`UDP_PORT=70000`, `HTTP_PORT=TCP_PORT`) | refused at startup, exit code 2 |
| Database from the host | connection refused |
| Database egress | no default route; TCP to `1.1.1.1:443` → `Network is unreachable` (from `app`: connects); `getent` exit 2 |
| Rebuild after a one-line `.cpp` edit | naive 636.8 s (apt again) · ordered single-stage 27.1 s · final 24.7 s |
| Image size | naive 907 MB · single-stage 798 MB · **final 128 MB** |
| Compiler in the runtime image | single-stage: `g++`, `cc`, `cmake`, `make` present · final: all absent |
| `.dockerignore` | with it: no `/src/.env` in the naive image · without it: `/src/.env` (36 bytes, the synthetic `.env.example` value) baked in |
| `EXPOSE` | metadata only: no `-p` → curl exit 7; `-P` → random host ports; `-p 8080:8080` → `ok` |

Build times depend heavily on the network: the same naive clean build took 152.7 s, 286.4 s
and 381.9 s in three runs. The numbers worth comparing are within one run, and the cached-step
counts in REPORT.md.

## Design decisions explained

[REPORT.md](REPORT.md) explains each criterion. These sections cover the choices behind the
files:
- *Why `&&` inside one `RUN`*: `update` and `install` together, cleanup in the same layer,
  and fail-fast instead of `;`.
- *How many `RUN` steps: layers versus cache*: what is grouped and why, and the one cost
  observed.
- *Named volume versus bind mount*: why both pieces of state are named volumes.
- *Docker layer cache vs compiler cache*.
- *Redis*: why it was not added.

## Known limitations

- `/ready` opens a database connection per call; fine for a probe every few seconds, not for
  heavy polling.
- **SIGTERM is a fast exit, not a graceful shutdown.** The process calls `_Exit(0)` at once:
  - nothing is drained;
  - clients are not told, and their connections and audio just stop;
  - an upload in progress leaves a partial file, which the next start reports as an orphan.

  Database writes are single statements, so stored data is not corrupted. Details in
  REPORT.md, S2.3.
- Without a database, uploads share the default tracks' `uint16` id counter, which would wrap
  after 65 535 uploads. This is inherited from the original and unchanged.
- The `test` stage reinstalls `libgtest-dev` after every source edit, because it builds on top
  of the compiled builder stage. It is optional and not shipped.
- Orphan files and rows whose file is missing are reported, not cleaned up automatically.
- `ListTracks` holds at most 255 entries (`uint8` count in the original protocol).
- Track titles are the stored file names (`<user>_<ms>_<name>`), as in the original code.
- Only one server instance: rooms and UDP endpoints are in memory, so two replicas would not
  share them. Redis was considered for that, and rejected: see REPORT.md.
- The desktop client is not part of this folder and still points at the team's public server.
  The protocol was exercised with `scripts/smoke_test.py` instead.
- Native Windows builds of this copy were not tried; the container build is the tested path.
