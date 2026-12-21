# StudyRoom server — Lab 1 bonus "your own application". Sections 1 and 2.
#
#   docker build -t studyroom-server .                 # the runtime image
#   docker build --target test -t studyroom-test .     # also compiles and runs the unit tests

# ── builder: the toolchain. Nothing from this stage ships except one binary. ───────────
FROM debian:bookworm-slim@sha256:8fc23199a66929a35c183c2592c022cd5a99f07fd512fc0e1b9cee4b7329fe2c AS builder

# Dependencies before source: this layer is reused until the package list changes, so an
# edit to a .cpp file never reinstalls the compiler. update+install in ONE layer, or a
# cached, stale package index installs old versions. Acquire::Retries: one measured build
# failed on a transient "Could not resolve 'deb.debian.org'"; apt now retries the fetch.
RUN apt-get -o Acquire::Retries=5 update \
 && apt-get -o Acquire::Retries=5 install -y --no-install-recommends \
      g++ cmake make pkg-config libboost-dev libopus-dev libpq-dev \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY CMakeLists.txt boost_throw_exception_compat.cpp ./
COPY shared/ shared/
COPY server/ server/
# BUILD_CLIENT=OFF: no PortAudio, no FTXUI, nothing downloaded at configure time.
RUN cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DBUILD_CLIENT=OFF \
 && cmake --build build --target server -j"$(nproc)"

# ── test: the team's existing unit tests, against the adapted code. Opt-in target. ─────
FROM builder AS test
RUN apt-get -o Acquire::Retries=5 update \
 && apt-get -o Acquire::Retries=5 install -y --no-install-recommends libgtest-dev \
 && rm -rf /var/lib/apt/lists/*
COPY tests/ tests/
RUN cmake -S . -B build-tests -DBUILD_TESTING=ON -DBUILD_CLIENT=OFF \
 && cmake --build build-tests --target tests -j"$(nproc)" \
 && cd build-tests && ctest --output-on-failure

# ── runtime: only what the binary loads (ldd: libopus, libpq) and the default tracks. ───
FROM debian:bookworm-slim@sha256:8fc23199a66929a35c183c2592c022cd5a99f07fd512fc0e1b9cee4b7329fe2c AS runtime

RUN apt-get -o Acquire::Retries=5 update \
 && apt-get -o Acquire::Retries=5 install -y --no-install-recommends libopus0 libpq5 \
 && rm -rf /var/lib/apt/lists/*

# A fixed, unprivileged uid that owns exactly one writable place: /data. A fresh named
# volume mounted there copies this ownership, so the server can write to it.
RUN groupadd --system --gid 10001 studyroom \
 && useradd --system --uid 10001 --gid 10001 --no-create-home --shell /usr/sbin/nologin studyroom \
 && mkdir -p /data \
 && chown 10001:10001 /data

COPY --from=builder /src/build/server/server /app/studyroom-server
COPY tracks/ /app/tracks/

# Defaults only. Every one of them can be overridden at `docker run -e` / in compose.yaml.
ENV HTTP_PORT=8080 \
    TCP_PORT=25045 \
    UDP_PORT=25046 \
    DATA_DIR=/data \
    DEFAULT_TRACKS_DIR=/app/tracks

# Documentation of the ports, not publication: `-p` / `ports:` is what opens them.
EXPOSE 8080/tcp 25045/tcp 25046/udp

USER 10001:10001
ENTRYPOINT ["/app/studyroom-server"]
