# Lab 1 bonus "your own application": criterion-by-criterion report

Source of truth: `lab-01/ASSIGNMENT.md`, *"+ Your own application (+10). All three sections
again, against a service you wrote, in any language. It must expose `/health` and read its
configuration from the environment."* "All three sections again" is read as the same
requirements, and the same checks the course grader (`catshop-grader/lab-01`) applies to
Catshop, applied to this server.

Each criterion lists:
1. **What** was implemented.
2. **Files** it lives in.
3. **How** it works.
4. **Verify** — the command that checks it.
5. **Result** — what that command actually produced.
6. **Why** this solution was chosen.

Results are copied from real runs of the scripts in `scripts/`. Raw logs are kept outside the
repository. See *Measurement conditions* at the end for what the build times can and cannot show.

---

## Bonus-specific requirements

### B1 · exposes `/health`
1. **What:** `GET /health` returns `200 ok` (liveness). `GET /ready` returns 200 or 503 with JSON (readiness: library loaded and database answering).
2. **Files:** `server/HttpServer.{h,cpp}`, `Server::readiness()` in `server/Server.cpp`.
3. **How:** Boost.Beast, asynchronous, on its own `io_context` and thread, with a 5 s per-connection timeout. It starts before the default tracks are decoded, so it answers during startup. `/ready` says `{"ready":false,"reason":"starting"}` until the library is restored.
4. **Verify:** `curl -i localhost:8080/health; curl -i localhost:8080/ready`
5. **Result:** `200 'ok'` and `200 {"ready":true,"library":"postgres","tracks":1,"db":"ok"}`. With `db` stopped: `/health` 200, `/ready` 503 `{"ready":false,...,"db":"could not translate host name \"db\" to address: Name or service not known"}`.
6. **Why:**
   - Beast is header-only and already part of the Boost headers the project uses, so no new dependency.
   - Liveness is separate from readiness so that a database outage makes the app "not ready", not "dead to be restarted".

### B2 · reads its configuration from the environment
1. **What:** `HTTP_PORT`, `TCP_PORT`, `UDP_PORT`, `DATA_DIR`, `DEFAULT_TRACKS_DIR`, `DATABASE_URL`, `DB_RETRIES`, all validated. Before this change there was no `getenv` anywhere.
2. **Files:** `server/AppConfig.{h,cpp}`, `server/main.cpp`, `Dockerfile` (`ENV` defaults), `compose.yaml`.
3. **How:**
   - Parsed once in `main`. Ports must be 1–65535 and `HTTP_PORT` must differ from `TCP_PORT`.
   - Paths are made absolute.
   - `DATABASE_URL` must be `postgres…`.
   - The resolved configuration is logged with the password masked.
   - A bad value exits with code 2 and names the variable.
   - The `__FILE__`-based default-track path (a path on the build machine) and the CWD-relative `uploads/` are gone.
4. **Verify:** `docker run --rm -e UDP_PORT=70000 studyroom-server; echo $?`
5. **Result:**
   - Startup log: `config: HTTP_PORT=8080 TCP_PORT=25045 UDP_PORT=25046 DATA_DIR=/data DEFAULT_TRACKS_DIR=/app/tracks DATABASE_URL=postgresql://studyroom:***@db:5432/studyroom DB_RETRIES=30`.
   - `UDP_PORT=70000`: `fatal: invalid configuration: UDP_PORT=70000 is outside 1..65535`, exit 2.
   - `HTTP_PORT=25045`: `fatal: invalid configuration: HTTP_PORT and TCP_PORT must differ (both 25045)`, exit 2.
6. **Why:** one validated parsing point, so a typo stops the server at startup instead of failing later on the first upload. The configured UDP port is also what `RoomJoined` advertises to clients, which keeps the protocol correct when the port changes.

---

## Section 1 · an image that runs

### S1.1 · `Dockerfile` and `.dockerignore`; the image builds and runs
1. **What:** a multi-stage `Dockerfile` (builder → optional `test` → runtime) and `.dockerignore`.
2. **Files:** `Dockerfile`, `.dockerignore`.
3. **How:** the builder installs g++, CMake, Boost headers, Opus, libpq and pkg-config, then builds only the `server` target with `BUILD_CLIENT=OFF`.
4. **Verify:** `docker build -t studyroom-server . && docker run --rm -p 8080:8080 -p 25045:25045 -p 25046:25046/udp studyroom-server`, then `python scripts/smoke_test.py full`.
5. **Result:** builds. Smoke test against the bare image (in-memory library): **10/10 PASS**, including TCP Connect, Ping/Pong in 0.8 ms, `ListTracks`, `RoomJoined` advertising `udp_port=25046`, UDP registration ack, **103 Opus packets in 2 s** (one every 20 ms) through Docker Desktop's NAT, and an upload of the 44.1 kHz fixture (resampled to 48 kHz).
6. **Why:** a Debian base matches the toolchain the team already used on Linux. Building one target keeps the build to what ships.

### S1.2 · base image pinned
1. **What:** `debian:bookworm-slim@sha256:8fc23199…fe2c` in both stages.
2. **Files:** `Dockerfile`.
3. **How:** the tag says what it is, and the digest fixes the exact bytes.
4. **Verify:** `grep '^FROM' Dockerfile`
5. **Result:** both `FROM` lines carry the digest.
6. **Why:** a reproducible build. The tag alone can move under you.

### S1.3 · dependencies before source (layer cache)
1. **What:** `apt-get install` is its own layer, above every `COPY` of code.
2. **Files:** `Dockerfile`. For comparison, `experiments/Dockerfile.naive` uses `COPY . .` first.
3. **How:** an edit to a `.cpp` invalidates the `COPY` layer and everything after it, but never the package layer above it.
4. **Verify:** `bash scripts/section1-2-experiments.sh` (step 1 times a clean build and a build after a one-line edit, for the naive, ordered and final Dockerfiles).
5. **Result** (one run; "cached" is the number of build steps BuildKit reported as `CACHED`):

   | Dockerfile | clean build | after a one-line edit of `server/main.cpp` | cached steps after the edit |
   |---|---|---|---|
   | `experiments/Dockerfile.naive` (`COPY . .` first) | 381.9 s | **636.8 s** | 2: apt and compile both ran again |
   | `experiments/Dockerfile.single-stage` (ordered) | 244.6 s | **27.1 s** | 4: the package layer was reused |
   | `Dockerfile` (ordered, multi-stage) | 371.2 s | **24.7 s** | 8: the package layer was reused |

   - In the naive image an edit to one `.cpp` reinstalls the whole toolchain. In the ordered ones it costs only the compile and link.
   - The naive edited build's first attempt failed on `Could not resolve 'deb.debian.org'`; the 636.8 s is the retry. That failure was only possible because the edit made apt run again.
6. **Why:** see *Docker layer cache vs compiler cache* below.

### S1.4 · build without PortAudio and FTXUI
1. **What:** CMake option `BUILD_CLIENT` (default OFF). It guards the PortAudio and FTXUI fetches, `add_subdirectory(client)` and the client UI tests, and fails clearly if turned ON without `client/`.
2. **Files:** `CMakeLists.txt`, `tests/CMakeLists.txt`.
3. **How:** nothing client-side is configured, so nothing is downloaded at configure time.
4. **Verify:** `docker build --progress=plain --target builder . 2>&1 | grep -i -E 'portaudio|ftxui|FetchContent'`
5. **Result:** before the change, configure printed `Falling back to FetchContent for portaudio` (read-only test build of the original). After it, builds complete with no FetchContent download; the builder log of `build-test-1` has no PortAudio or FTXUI lines.
6. **Why:** the server image must not depend on desktop audio and UI libraries, nor on GitHub being reachable during a build.

### S1.5 · `.dockerignore`: `.git`, `.env` and everything that is not an input
1. **What:** excludes secrets (`.env`, `.env.*`, but not `.env.example`), VCS and IDE folders, local build output, docs, compose, experiments and scripts.
2. **Files:** `.dockerignore`. Also `../.dockerignore`: Catshop now excludes `own-app/`.
3. **How:** the context the daemon receives is the folder minus these paths.
4. **Verify:** the script's step 2: the naive build with and without `.dockerignore`, then `ls /src/.env` in each image.
5. **Result:**
   - With `.dockerignore`: context **47.65 kB**; `ls /src/.env /src/scripts` → `No such file or directory` for both.
   - Without it: context **84.01 kB**; the image contains `-rwxr-xr-x 1 root root 36 … /src/.env` and `/src/scripts`. Whatever is in `.env` ends up in an image layer.
   - The value baked in was **synthetic**. At the time `.env` was byte-identical to `.env.example`, both 36 bytes with one md5, holding `POSTGRES_PASSWORD=change-me-locally`. No real password was used.
   - The script now enforces this. For that one build it swaps `.env` for `POSTGRES_PASSWORD=SYNTHETIC_TEST_SECRET-not-a-real-password` and restores the original through its trap, so it is safe even after you put a real password in `.env`.
   - That change was made after the measured run. The run above used the placeholder file, and the build was not repeated.
   - Without it the build also lost its cache (347.6 s instead of 1.4 s), because the files `COPY . .` sees changed.
   - BuildKit sends the context incrementally, so its "transferring context" figure is only comparable between back-to-back builds like these two.
6. **Why:** a `COPY . .` without it bakes `.env` into a layer, as shown above. Deleting the file in a later step would not help: it stays in the earlier layer.

### S1.6 · `EXPOSE` versus publishing
1. **What:** `EXPOSE 8080/tcp 25045/tcp 25046/udp`.
2. **Files:** `Dockerfile`.
3. **How:**
   - `EXPOSE` is metadata. It documents the ports, and `docker run -P` maps those ports to random host ports.
   - `-p` / `ports:` is what opens them.
4. **Verify:** the script's step 3: no `-p`, then `-P`, then `-p 8080:8080`.
5. **Result:**
   - `docker image inspect`: `ExposedPorts: {"25045/tcp":{},"25046/udp":{},"8080/tcp":{}}`.
   - No `-p`: `curl localhost:8080/health` → exit 7 (nothing listening on the host).
   - `-P`: `8080/tcp -> 0.0.0.0:32770`, `25045/tcp -> 0.0.0.0:32771`, `25046/udp -> 0.0.0.0:32769`.
   - `-p 8080:8080`: `ok`.
6. **Why `-P` is wrong here:** the UDP port is advertised inside the protocol, so it must be published under the same number.

## Section 2 · an image worth shipping

### S2.1 · multi-stage; builder and runtime separate
1. **What:**
   - The runtime stage starts again from `bookworm-slim` and installs only `libopus0` and `libpq5`, which are what `ldd` shows the binary loads.
   - It gets one file (`/app/studyroom-server`) and `tracks/` from the builder.
2. **Files:** `Dockerfile`.
3. **How:** `COPY --from=builder`. The compiler, CMake, Boost headers and `-dev` packages stay in the builder.
4. **Verify:** `docker image ls` for the single-stage and final images; `docker run --rm --entrypoint sh <img> -c 'command -v g++ cmake make'`.
5. **Result** (script step 5):

   | | `studyroom:single` (one stage) | `studyroom:final` |
   |---|---|---|
   | `g++`, `cc`, `cmake`, `make` | all present in `/usr/bin` | all `absent` |
   | entries in `/usr/include/boost` | 273 | 0 |
   | uid | 0 | 10001 |
   | size | 798 MB | **128 MB** |

   `docker history` of the final image: the layers added on top of the base are the runtime libraries (9.94 MB), the user (45.1 kB), the binary (1.18 MB) and the tracks (53.2 kB).
6. **Why:** a toolchain in production is attack surface and megabytes with no use at runtime.
   - Alternative, rejected: static linking onto `distroless/cc` or `scratch`. It is smaller, but there is no shell for the healthcheck or for debugging, and static libpq brings its own complications.

### S2.2 · non-root, with exactly one writable place
1. **What:** user `studyroom`, uid/gid 10001, `nologin`, no home. `/data` is created and `chown`ed to it, then `USER 10001:10001`.
2. **Files:** `Dockerfile`.
3. **How:** a fresh named volume mounted on `/data` copies the image directory's ownership, so the volume is writable by 10001 without any runtime `chown`.
4. **Verify:** `docker compose exec app sh -c 'id; ls -ln /data/uploads/room_*'`
5. **Result:**
   - `uid=10001(studyroom) gid=10001(studyroom)`.
   - Uploaded file: `-rw-r--r-- 1 10001 10001 24704 … 1_…_upload-tone-660hz.mp3`.
   - Pointed at a root-owned path (`DATA_DIR=/app/data`), the final image stops: `fatal: cannot create "/app/data/uploads": Permission denied`, exit 1. The single-stage image, running as root, accepts the same setting and logs `Server running... ready`.
   - `HTTP_PORT=80` also works as uid 10001: `HTTP listening on port: 80`, because Docker sets `net.ipv4.ip_unprivileged_port_start=0` in the container. The privileged-port rule is therefore not the reason for 8080 here. 8080 is the convention, and it keeps the image working on runtimes that do not set that sysctl.
6. **Why:**
   - Containers share the host kernel. Without user-namespace remapping, which Docker does not enable by default, uid 0 inside the container *is* uid 0 to that kernel.
   - That does not make container root equal to host root. Docker drops most capabilities, applies a seccomp profile, and isolates the filesystem and processes with namespaces.
   - What it does mean is that a process that escapes those limits through a kernel or runtime bug, or a careless mount, arrives as uid 0. Running as 10001 removes that head start.
   - On Docker Desktop the "host" kernel is the Linux VM's, not Windows itself.
   - One known writable directory also makes "where does state live" explicit.

### S2.3 · startup and shutdown behave
1. **What:**
   - Logs are unbuffered (`std::unitbuf`).
   - Exit 2 on bad configuration, exit 1 on any fatal error. The original `main` returned 0 even after an exception.
   - SIGTERM is handled (`signal_set` → log → `_Exit(0)`). This is a **fast, clean exit, not a graceful shutdown**; see *Limits of the shutdown* below.
2. **Files:** `server/main.cpp`, `server/Server.cpp`.
3. **How:**
   - Under Docker stdout is a pipe, so it is block-buffered: before the fix, a 6 s run produced **0 bytes** of log.
   - PID 1 ignores SIGTERM unless it installs a handler, so `docker stop` waited 10 s and then sent SIGKILL.
4. **Verify:** `docker stop` timing; `docker inspect -f '{{.State.ExitCode}}'`.
5. **Result:**
   - Logs appear live in `docker logs` / `docker compose logs`.
   - `docker stop` took **0.87 s** (smoke run) and **0.74 s** (section 1–2 script), `ExitCode=0`, last line `received signal 15, exiting`.
   - Database unreachable at startup: `fatal: database unreachable after 3 attempt(s) - giving up`, `ExitCode=1`.
6. **Why:** a non-zero exit is the signal an orchestrator acts on, and logs you cannot see do not exist.
7. **Limits of the shutdown.** `_Exit(0)` ends the process immediately: no destructors, no `atexit`, and nothing is drained. Concretely:
   - Connected clients get no notice; their TCP connections drop and UDP audio stops mid-frame.
   - An upload in progress is cut off. Its partial file stays on the volume, because `UploadState`'s destructor never runs. The next start reports it as an orphan and ignores it; nobody deletes it.
   - An `INSERT` that has already reached Postgres either committed or did not: one statement, autocommit. If it committed but the reply never reached the client, the track exists although the client was told nothing.

   It was chosen because the UDP receive loop blocks in a system call and cannot be joined, and no stored data is corrupted by stopping. A real graceful shutdown would:
   - stop accepting connections;
   - refuse new uploads and finish or abort the running ones;
   - tell the clients;
   - unblock the UDP thread by closing its socket;
   - then join the threads, within `docker stop`'s 10 s.

   That was left out to keep the change small.

### S2.4 · image size, before and after
Script step 4, `docker image inspect -f '{{.Size}}'`:

| Image | Size | Saving | What made the difference |
|---|---|---|---|
| `experiments/Dockerfile.naive` | 907 MB | — | full toolchain with recommended packages, apt lists kept |
| `experiments/Dockerfile.single-stage` | 798 MB | −109 MB | `--no-install-recommends` and `rm -rf /var/lib/apt/lists/*`; it also copies only the source folders instead of the whole context |
| `Dockerfile` (final) | **128 MB** | −670 MB | multi-stage: the toolchain, Boost headers and `-dev` packages stay in the builder |

About 117 MB of the final 128 MB is `debian:bookworm-slim` itself. This is derived: 128 MB minus the layers `docker history` lists above the base, about 11.2 MB. Going below it would mean a different base (see S2.1, *Alternative, rejected*).

## Section 3 · a stack that keeps its data

All results below are from `scripts/section3-experiments.sh`: **17 checks PASS, 0 FAIL**. It was run three times and each run gave 17/0:
- the second run added step 7b;
- the third, after this review, added the id `CHECK` test (S3.4) and the routing and IP-egress checks (S3.6), and ran against the rebuilt server.

### S3.1 · Compose with services `app` and `db`; `up app` brings `db`
1. **What:**
   - `compose.yaml`, project name `studyroom-lab01`, so nothing collides with Catshop's `lab-01` project.
   - `depends_on: db: condition: service_healthy`, with `pg_isready` as the database healthcheck.
   - An app healthcheck on `/ready` that uses bash `/dev/tcp`, so the runtime image needs no curl.
2. **Files:** `compose.yaml`.
3. **How:** `docker compose up -d app` starts `db`, waits until it is healthy, then starts `app`.
4. **Verify:** `docker compose up -d --wait app && docker compose ps`
5. **Result:** `db … Up (healthy) 5432/tcp`, `app … Up (healthy) 0.0.0.0:8080->8080/tcp, …25045/tcp, …25046/udp`. App log: `db ready after 1 attempt(s), schema ok`.
6. **Why:** the dependency is declared, not hoped for. The app also retries on its own (`DB_RETRIES`), because "healthy" at start says nothing about five minutes later.

### S3.2 · nothing coordinating, then waiting properly
1. **What:** step 7 starts the app with the database down and `DB_RETRIES=3`. Step 7b starts the app first and the database 6 s later.
2. **Files:** `scripts/section3-experiments.sh`.
3. **How:** `--no-deps` bypasses `depends_on`.
4. **Verify:** steps 7 and 7b of the script.
5. **Result:**
   - Step 7: three `db not ready (n/3): could not translate host name "db" to address: Name or service not known`, then `fatal: database unreachable after 3 attempt(s) - giving up`, `State=exited ExitCode=1`.
   - Step 7b, without `depends_on` (`--no-deps`, database started 6 s after the app):
     - three `db not ready (n/30): could not translate host name "db" …`;
     - then `db ready after 4 attempt(s), schema ok`;
     - then `library restored: 1 track(s) from postgres`.
     The app survived only because of its own retry loop.
   - The same start with `depends_on: condition: service_healthy` (the `compose.yaml` as written) gives `db ready after 1 attempt(s), schema ok`.
6. **Why:**
   - With `--no-deps`, **Compose coordinates nothing**. It starts `app` at once and does not wait for `db` in any sense. The waiting in step 7b was done entirely by the application: its own loop retried, 1 s apart, while the name `db` did not even resolve yet, and succeeded on attempt 4. With `DB_RETRIES=3` (step 7) the same loop gave up and exited 1.
   - With `depends_on: condition: service_healthy`, Compose itself delays starting `app` until `db`'s healthcheck (`pg_isready`) passes, so the app's first attempt succeeds.
   - Both are kept because they cover different moments. Compose covers ordering at `up`. The retry loop covers everything Compose does not see: `--no-deps`, a database restart later, a slow network.

### S3.3 · the data survives destroying and recreating the containers; `down -v` loses it
1. **What:**
   - Upload metadata goes in PostgreSQL (`tracks`) on volume `pgdata`.
   - The MP3 files go under `/data/uploads` on volume `audio`.
   - At startup the library is restored from the table.
2. **Files:** `server/TrackStore.{h,cpp}`, `Server::restore_library`, `Server::register_upload`, `compose.yaml`.
3. **How:** see README → Persistence.
4. **Verify:** script steps 1–3 and 9.
5. **Result:**
   - Upload → `track_id=1000`, row `1000|uploads/room_1/1_…_upload-tone-660hz.mp3|…|1|24704`.
   - After `restart`: `library restored: 1 track(s) from postgres`, track 1000 listed.
   - After `down` (both volumes still listed), then `up`: restored, track 1000 listed.
   - After `down -v` then `up`: `library restored: 0 track(s)`, `PASS track 1000 absent {"1": "default-tone-440hz"}`, `rows: 0`. The library went backwards from `{1000, 1}` to `{1}`.
6. **Why:**
   - Files belong on a filesystem and facts about them belong in a database: either alone is weaker.
   - Rooms, users, UDP endpoints and voice state are deliberately **not** persisted. They describe live sockets of a process that no longer exists.

### S3.4 · stable ids, no duplicates, parameterised SQL
1. **What:**
   - Ids come from an identity column `START WITH 1000 MAXVALUE 65535` (the protocol's `uint16`).
   - Default tracks are 1, 2, 3… by sorted file name.
   - `stored_path` is `UNIQUE`, and nothing is inserted at startup.
   - All values go through `PQexecParams` with `$1…$4`.
2. **Files:** `server/TrackStore.cpp`, `server/UdpAudioServer.cpp`.
3. **How:** the id is assigned once, by the database, and reused on every restore.
4. **Verify:** step 4.
5. **Result:**
   - Second upload → `1001`; after two more restarts the library is `{"1001": …, "1000": …, "1": …}` with `rows: 2 (distinct paths: 2)`.
   - A hand-written `INSERT` with an explicit `id` of 5 (default-track range) or 70000 (past `uint16`): `ERROR: new row for relation "tracks" violates check constraint "tracks_id_check"`, both refused.
6. **Why no two tracks can share an id**, layer by layer:
   - Default tracks are numbered from 1 and capped at 999 files (`loadDefaultTracks`), so they stay within 1–999.
   - Uploads get their id from the identity sequence, which starts at 1000 and has no `CYCLE`. At 65535 it stops, and further uploads are refused instead of wrapping.
   - `CHECK (id BETWEEN 1000 AND 65535)` was added in this review. `GENERATED BY DEFAULT` accepts an explicit id, and `MAXVALUE` limits only the sequence, not explicit values. Without the check, a manual row with id 5 would land in the default range, and 70000 would wrap to 4464 in `load_all()`'s `uint16_t` cast.
   - At registration, `registerTrack` refuses an id that is already taken and logs it, instead of overwriting.
   - Defaults are registered before the library is restored, so a default track can never be displaced.
   - Limits:
     - The check applies only to a table it creates: `CREATE TABLE IF NOT EXISTS` does not alter an existing table.
     - Without a database (in-memory mode, the original behaviour), uploads take ids from the same counter as defaults. That cannot collide, but after 65 535 uploads the `uint16_t` counter would wrap. This is inherited and not changed here.
   - A client's file name never becomes SQL.

### S3.5 · inconsistent states
1. **What:** row without file, file without row, and database failure during an upload.
2. **Files:** `Server::restore_library`, `Server::register_upload`, `UploadState` (existing: deletes an unfinished file).
3. **How:**
   - The order is write file → decode → `INSERT … RETURNING id` → register.
   - A failed insert fails the upload, and the file is deleted.
   - At startup, missing files are skipped and orphan files are reported. Neither stops the server.
4. **Verify:** steps 5a, 5b, 6.
5. **Result:**
   - 5a: `library: track 1001 skipped - file missing: "/data/uploads/room_1/…"`, then `restored: 1 track(s) …, 1 missing file(s)`; 1001 absent, 1000 listed.
   - 5b: `library: orphan file ignored (no metadata): uploads/room_1/orphan.mp3`.
   - 6 (`db` stopped):
     - `/health` 200, `/ready` 503 with the reason;
     - TCP Ping still answered `0x1b`;
     - the upload was refused (`UploadFailed`), and the files on the volume before/after were `1 / 1`;
     - log: `track insert failed (connect): could not translate host name "db" …`;
     - after `docker compose start db`, `/ready` 200 again, with no app restart.
6. **Why:**
   - Report rather than auto-delete. Deleting user data on a guess is worse than an extra line in the log.
   - A connection per call (as Catshop's `_db()` does) heals by itself after a database restart.

### S3.6 · nobody outside reaches the database; it reaches nothing outside
1. **What:** no `ports:` on `db`. It sits only on `backend` (`internal: true`), and `app` is on `frontend` + `backend`.
2. **Files:** `compose.yaml`.
3. **How:** `internal: true` gives the network no gateway, so a container attached only to it has no default route.
4. **Verify:** step 8.
5. **Result** (third run of the script):
   - `db` ports `5432/tcp` (not published).
   - From the host: `localhost:5432 failed: ConnectionRefusedError [WinError 10061]`.
   - `docker compose exec db getent hosts example.com` → exit 2 (no DNS for outside names).
   - Routing table of `db` (`/proc/net/route`): one route, `eth0 000012AC 00000000 0000FFFF`, which is 172.18.0.0/16 with no gateway. **Default routes: 0 in `db`, 1 in `app`** (control).
   - Outbound TCP by IP, so DNS plays no part (`bash` `/dev/tcp/1.1.1.1/443`, 5 s timeout):
     - from `db`: `connect: Network is unreachable`, exit 1;
     - from `app`: exit 0.

     The control shows that the check can succeed where a route exists.
   - The script's first version of the default-route count printed `1` for `db`. That was a bug in the check: its grep matched the zero *Gateway* field. The corrected count was run on the same stack and appended to the log as an addendum.
6. **Why:** the database is an implementation detail of the app, not a service.

### S3.7 · no secrets in files
1. **What:** `POSTGRES_PASSWORD` only in `.env` (git-ignored and docker-ignored), with a fail-fast `${POSTGRES_PASSWORD:?…}` in compose and `.env.example` committed.
2. **Files:** `.env.example`, `.gitignore`, `.dockerignore`, `compose.yaml`.
3. **How:** compose interpolates it at `up`. The app logs the URL with `***`.
4. **Verify:** `git check-ignore -v lab-01/own-app/.env; git ls-files lab-01/own-app | grep -c '\.env$'`
5. **Result:** `lab-01/own-app/.gitignore:2:.env`; the split dry run showed `.env` tracked: no.
6. **Why:** the course grader's rule (`secret:compose`, `secret:env-*`), applied here too.

---

## Docker layer cache vs compiler cache

These are two different caches:
- The **Docker layer cache** decides whether a whole `RUN` step runs again. Its key is the instruction plus the files `COPY`ed before it.
- A **compiler cache** (incremental `make`, or ccache) decides which translation units recompile inside a step that runs.

With the ordering here, a one-line edit reuses the package layer but re-runs the whole `cmake --build`. The build directory is not kept between image builds, so every `.cpp` recompiles.

Incremental compilation inside Docker would need `RUN --mount=type=cache,target=/src/build` (BuildKit) or ccache in a cache mount. That was not added, because a full server compile on this machine takes about 32 s, from the first object to the link in the builder log of the `test` stage. That is one observation, not a controlled measurement. The machine-independent saving, the package layer, is already taken by the ordering.

## Why `&&` inside one `RUN`

Every `apt-get` step in the `Dockerfile` is a single `RUN` of the form `update && install && rm -rf /var/lib/apt/lists/*`:
- **`update` and `install` together.** If `update` had its own `RUN`, its layer would stay cached. A later edit to the install line would reuse an index that might be weeks old, which means old versions or 404s for packages the mirror no longer has. In one `RUN`, any change to the package list refreshes the index too.
- **The cleanup in the same `RUN`.** A layer stores what changed in that step. `rm` in a *later* `RUN` only hides the lists in the final filesystem: their bytes stay in the earlier layer and the image does not shrink. Deleted in the same step, they are never stored.
- **`&&`, not `;`.** `RUN` runs `/bin/sh -c` without `set -e`. With `;`, a failed `update` would carry on into `install` and the step's exit status would be that of the last command only. With `&&` the first failure ends the step, the build fails, and nothing half-done is cached. The DNS failures recorded above show this working: `exit code: 100`, and the build stopped.

## How many `RUN` steps: layers versus cache

Each `RUN` is one layer and one cache entry.
- **Fewer, larger steps:** fewer layers, and cleanup inside the step actually saves space. But a change to any part reruns all of it.
- **More, smaller steps:** finer caching. But files deleted later still cost space, and steps that always change together gain nothing from being split.

The rule used here is to group by **how often something changes** and by **what must be cleaned up in the same layer**.

| Stage | Steps | Why |
|---|---|---|
| builder | one `RUN` for the toolchain (rarely changes), then `COPY` of the sources and one `RUN` for configure + build (changes on every edit) | The edit-rebuild in S1.3 reruns only the second `RUN`: 24.7 s, 8 steps cached. |
| test | one `RUN` for `libgtest-dev`, `COPY tests/`, one `RUN` to build and run the tests | — |
| runtime | one `RUN` for `libopus0 libpq5` (with cleanup), one `RUN` for the user and `/data` | The two could be merged. Kept apart for readability: the user layer is 45.1 kB. |

A cost this layout does have, observed in this review:
- The `test` stage starts `FROM builder`, so its `libgtest-dev` install sits *after* the server compile.
- Any source edit therefore reinstalls `libgtest-dev`. The test-stage rebuild after the `TrackStore.cpp` change downloaded it again, and the first attempt failed on DNS.
- Installing it in a stage before the sources are copied would keep it cached. It was left as is because the `test` stage is optional and never shipped.
- `Acquire::Retries` did not prevent that failure: a failed DNS lookup during `apt-get update` is only a warning there, so the retry happened by rerunning the build.

## Named volume versus bind mount

Both pieces of state use **named volumes**: `audio` → `/data` and `pgdata` → `/var/lib/postgresql/data`.

Observed here:
- A fresh named volume starts as a copy of the image directory it is mounted over, including ownership. `/data` is `chown`ed to 10001 in the image, so the volume is writable by the non-root process with no runtime `chown` (S2.2).
- It survives `down`, and only `down -v` removes it (S3.3).

Not tested here, and why bind mounts were not used for state:
- A bind mount (`./data:/data`) shows the host directory as it is. On Linux its owner is whoever created it on the host, often root or uid 1000, so the uid 10001 process would hit the same `Permission denied` as in S2.2.
- PostgreSQL insists on its own ownership and permissions for its data directory, and the same problem applies there.
- On Docker Desktop for Windows a bind mount goes through the file-sharing layer between Windows and the Linux VM. Permissions are emulated there, and it is slower than a volume, which lives on the VM's own disk.
- A bind mount ties `compose.yaml` to a path on one machine. `down -v` does not delete it, so its lifecycle is entirely manual.

What bind mounts are good for: seeing and editing the files directly, for example source code mounted during development or a directory used for backups. That is a development convenience, not where an application's state belongs.

## Redis

Not added.
- The assignment's Redis bonus is a **fourth service in the Catshop stack** with no stated points, and it cannot be used for anything real there without changing `app.py`, which the brief forbids.
- For StudyRoom, the shared state is live per-process state, and caching encoded Opus frames would be served equally well by a file cache on the existing volume.

## Measurement conditions

- Windows 11, Docker Desktop, Engine 29.10.1, BuildKit. One machine, no repetitions, so the build times are single observations.
- The network was slow and unreliable during the runs. The same naive clean build took **152.7 s, 286.4 s and 381.9 s** in three runs.
- One run lost several builds to `Could not resolve 'deb.debian.org'` inside BuildKit, while DNS on the host worked. After that:
  - every `apt-get` got `-o Acquire::Retries=5`, which retries failed downloads. It does not cover a failed DNS lookup during `apt-get update` (see *How many `RUN` steps*);
  - the script retries a failed build once and prints the failure, so a retried build is visible in the log.
- Unit tests on the final code: `100% tests passed, 0 tests failed out of 77` (test-stage build after this review, second attempt; the first failed on DNS).
- What these numbers can show is the comparison **within one run**: which steps were `CACHED` and which ran again. The absolute seconds are mostly download time.
- An earlier attempt was lost when Docker Desktop crashed: drive C: had 1.2 GB free. All the results above come from later, complete runs.

## Catshop still passes

`own-app/` was added to `../.dockerignore`, so the Catshop build context does not carry the StudyRoom sources. The course grader (`catshop-grader/lab-01@v1`, commit `b6b1126`) was re-run afterwards from `lab-01/`:

| Section | Result |
|---|---|
| dockerfile | 18 pass, 0 fail, 0 warn |
| hardening | 16 pass, 0 fail, 0 warn |
| compose | 18 pass, 0 fail, 0 warn |
| wiremock | 12 pass, 0 fail, 0 warn |
| networks | 14 pass, 0 fail, 0 warn |
