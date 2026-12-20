#!/usr/bin/env bash
# Sections 1 and 2 transcript: build cache, .dockerignore, EXPOSE, sizes, non-root.
# Run from own-app/ with nothing on ports 8080/25045/25046:
#   bash scripts/section1-2-experiments.sh 2>&1 | tee section1-2.log
# It edits server/main.cpp and moves .dockerignore aside for a moment; both are backed up
# first and restored by a trap, even if the script fails. For the build without .dockerignore
# your .env is swapped for a synthetic one (SYNTHETIC_TEST_SECRET), so no real password can
# end up in the experiment image; it is restored by the same trap.
set -u
export MSYS_NO_PATHCONV=1
export DOCKER_BUILDKIT=1
say() { printf '\n### %s\n' "$*"; }
BK=$(mktemp -d)
cp server/main.cpp "$BK/main.cpp"; cp .dockerignore "$BK/.dockerignore"
[ -f .env ] && cp .env "$BK/.env.real"
restore() {
  cp "$BK/main.cpp" server/main.cpp; cp "$BK/.dockerignore" .dockerignore
  if [ -f "$BK/.env.real" ]; then cp "$BK/.env.real" .env; else rm -f .env; fi
}
trap restore EXIT

# build <dockerfile> <tag> [--no-cache] -> prints seconds, steps run vs cached
build() {
  local f=$1 tag=$2; shift 2
  local s e
  local try
  for try in 1 2; do
    s=$(date +%s.%N)
    docker build --progress=plain "$@" -f "$f" -t "$tag" . > "$BK/build.log" 2>&1 && break
    echo "  $tag: attempt $try FAILED:"; grep -E 'ERROR|Could not resolve|exit code' "$BK/build.log" | head -5 | sed 's/^/    /'
    [ "$try" = 2 ] && return 1
    echo "  retrying once (the timing below is of the retry only)"
  done
  e=$(date +%s.%N)
  printf '  %-28s %6.1fs   cached steps: %s   context: %s\n' "$tag" "$(echo "$e $s" | awk '{print $1-$2}')" \
    "$(grep -c ' CACHED' "$BK/build.log")" \
    "$(grep -A1 'load build context' "$BK/build.log" | grep -o 'transferring context: [0-9.]* *[kMG]*B' | tail -1)"
}
edit_one_line() { printf '\n// cache-bust %s\n' "$(date +%s%N)" >> server/main.cpp; }

say "1 · build cache: clean build, then again after editing ONE line of server/main.cpp"
for v in "experiments/Dockerfile.naive studyroom:naive" \
         "experiments/Dockerfile.single-stage studyroom:single" \
         "Dockerfile studyroom:final"; do
  set -- $v
  echo "$1"
  build "$1" "$2-clean" --no-cache
  edit_one_line
  build "$1" "$2-edited"
  restore
done

say "2 · .dockerignore: the same naive build with and without it"
build experiments/Dockerfile.naive studyroom:naive-ignored
mv .dockerignore "$BK/.dockerignore.off"
printf 'POSTGRES_PASSWORD=SYNTHETIC_TEST_SECRET-not-a-real-password\n' > .env
build experiments/Dockerfile.naive studyroom:naive-noignore
restore
for t in naive-noignore naive-ignored; do
  docker image inspect "studyroom:$t" >/dev/null 2>&1 || { echo "  studyroom:$t missing - skipped"; continue; }
  printf '$ docker run --rm studyroom:%s ls -la /src/.env /src/scripts\n' "$t"
  docker run --rm --entrypoint sh "studyroom:$t" -c 'ls -ld /src/.env /src/scripts 2>&1; grep -o SYNTHETIC_TEST_SECRET /src/.env 2>/dev/null'
done

say "3 · EXPOSE documents; -p publishes"
docker image inspect -f 'ExposedPorts: {{json .Config.ExposedPorts}}' studyroom:final-clean
docker run -d --name exp-nop studyroom:final-clean >/dev/null; sleep 2
echo '$ docker run -d studyroom:final  (no -p);  curl localhost:8080/health'
curl -s -m 3 localhost:8080/health || echo "curl exit=$? (nothing listening on the host)"
docker rm -f exp-nop >/dev/null
docker run -d --name exp-P -P studyroom:final-clean >/dev/null; sleep 2
echo '$ docker run -d -P studyroom:final;  docker port'
docker port exp-P
docker rm -f exp-P >/dev/null
docker run -d --name exp-p -p 8080:8080 studyroom:final-clean >/dev/null; sleep 2
echo '$ docker run -d -p 8080:8080 studyroom:final;  curl localhost:8080/health'
curl -s -m 3 localhost:8080/health
docker rm -f exp-p >/dev/null

say "4 · sizes"
have() { docker image inspect "studyroom:$1" >/dev/null 2>&1 || { echo "  studyroom:$1 missing (its build failed) - skipped"; return 1; }; }
for t in naive-clean single-clean final-clean; do
  have "$t" || continue
  printf '  %-22s %5d MB\n' "studyroom:$t" "$(( $(docker image inspect -f '{{.Size}}' studyroom:$t) / 1000000 ))"
done
echo '$ docker history studyroom:final-clean  (layers added on top of the base)'
docker history --format '  {{.Size}}\t{{.CreatedBy}}' studyroom:final-clean | head -8 | cut -c1-140

say "5 · what the runtime image no longer has"
for t in single-clean final-clean; do
  have "$t" || continue
  echo "studyroom:$t"
  docker run --rm --entrypoint sh "studyroom:$t" -c \
    'for b in g++ cc cmake make; do printf "  %-6s %s\n" $b "$(command -v $b || echo absent)"; done;
     printf "  boost headers: %s\n" "$(ls /usr/include/boost 2>/dev/null | wc -l) entries";
     printf "  uid: %s\n" "$(id -u)"'
done

say "6 · less privilege: the error, and who can write where"
echo '$ docker run --rm -e DATA_DIR=/app/data studyroom:final   (non-root, root-owned path)'
docker run --rm -e DATA_DIR=/app/data studyroom:final-clean; echo "exit=$?"
echo '$ docker run --rm -e DATA_DIR=/app/data studyroom:single  (root: the same thing succeeds)'
docker run -d --name exp-root -e DATA_DIR=/app/data studyroom:single-clean >/dev/null; sleep 2
docker logs exp-root 2>&1 | grep -E 'config|fatal|ready' | cut -c1-120; docker rm -f exp-root >/dev/null
echo '$ docker run --rm -e HTTP_PORT=80 studyroom:final   (non-root, port below 1024)'
docker run -d --name exp-80 -e HTTP_PORT=80 studyroom:final-clean >/dev/null; sleep 2
docker logs exp-80 2>&1 | grep -E 'HTTP|fatal'; docker exec exp-80 cat /proc/sys/net/ipv4/ip_unprivileged_port_start | sed 's/^/  ip_unprivileged_port_start=/'
docker rm -f exp-80 >/dev/null

say "7 · invalid configuration is refused at startup"
docker run --rm -e UDP_PORT=70000 studyroom:final-clean; echo "exit=$?"
docker run --rm -e HTTP_PORT=25045 studyroom:final-clean; echo "exit=$?"

say "8 · docker stop: SIGTERM handled by PID 1"
docker run -d --name exp-stop studyroom:final-clean >/dev/null; sleep 2
s=$(date +%s.%N); docker stop exp-stop >/dev/null; e=$(date +%s.%N)
echo "docker stop took $(echo "$e $s" | awk '{printf "%.2f", $1-$2}')s, $(docker inspect -f 'ExitCode={{.State.ExitCode}}' exp-stop)"
docker logs exp-stop 2>&1 | tail -1; docker rm exp-stop >/dev/null

say "cleanup: the experiment images this script tagged (nothing else)"
docker image rm $(docker image ls --format '{{.Repository}}:{{.Tag}}' | grep -E '^studyroom:(naive|single|final)-') 2>&1 | grep -c Untagged | sed 's/^/untagged images: /'
