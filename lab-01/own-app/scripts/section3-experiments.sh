#!/usr/bin/env bash
# Section 3 transcript: persistence, inconsistent states, database outages, data loss.
# Run from own-app/ with .env present and nothing else on ports 8080/25045/25046:
#   PY=python bash scripts/section3-experiments.sh 2>&1 | tee section3.log
# DESTRUCTIVE for this stack only: it ends with `docker compose down -v` on the
# studyroom-lab01 project. No other project's containers or volumes are touched.
set -u
export MSYS_NO_PATHCONV=1          # Git Bash: do not rewrite /data paths
PY="${PY:-python}"
smoke() { "$PY" scripts/smoke_test.py "$@"; }
say() { printf '\n### %s\n' "$*"; }
run() { printf '$ %s\n' "$*"; "$@"; }
sql() { docker compose exec -T db psql -U studyroom -d studyroom -tAc "$1"; }
http() { curl -s -w '  [HTTP %{http_code}]\n' "localhost:8080$1"; }
wait_ready() { for _ in $(seq 1 60); do curl -sf -o /dev/null localhost:8080/ready && return 0; sleep 1; done; echo "not ready"; }

say "0 · clean start (this project only)"
docker compose down -v >/dev/null 2>&1
run docker compose up -d --build --wait app 2>&1 | tail -2

say "1 · upload through the real protocol"
OUT=$(smoke full); echo "$OUT"
T1=$(echo "$OUT" | sed -n 's/^UPLOADED_TRACK_ID=//p')
echo "rows: $(sql 'select id, stored_path, title, room_id, size_bytes from tracks order by id')"
run docker compose exec -T app sh -c 'id; ls -ln /data/uploads/room_*'

say "2 · restart the app container"
run docker compose restart app 2>&1 | tail -1; wait_ready
docker compose logs app 2>&1 | grep -E 'library restored' | tail -1
smoke expect-track "$T1"

say "3 · destroy the containers (down), keep the volumes, come back"
run docker compose down 2>&1 | tail -1
run docker volume ls --filter name=studyroom-lab01 --format '{{.Name}}'
run docker compose up -d --wait app 2>&1 | tail -1
docker compose logs app 2>&1 | grep -E 'library restored' | tail -1
smoke expect-track "$T1"

say "4 · stable ids, no duplicates: a second upload, two more restarts"
OUT=$(smoke upload); echo "$OUT"; T2=$(echo "$OUT" | sed -n 's/^UPLOADED_TRACK_ID=//p')
docker compose restart app >/dev/null 2>&1; wait_ready
docker compose restart app >/dev/null 2>&1; wait_ready
smoke library
echo "rows: $(sql 'select count(*) from tracks') (distinct paths: $(sql 'select count(distinct stored_path) from tracks'))"
echo '$ insert a row with an explicit id in the default-track range (id 5), and one past uint16'
for bad in 5 70000; do
  docker compose exec -T db psql -U studyroom -d studyroom -tAc \
    "insert into tracks (id, stored_path, title, room_id, size_bytes) values ($bad, 'manual/$bad.mp3', 'manual', 1, 1)" 2>&1 | head -1
done

say "5a · metadata exists, audio file missing"
F2=$(sql "select stored_path from tracks where id=$T2")
run docker compose exec -T app rm "/data/$F2"
docker compose restart app >/dev/null 2>&1; wait_ready
docker compose logs app 2>&1 | grep -E 'skipped - file missing|library restored' | tail -2
smoke expect-track "$T2" --absent
smoke expect-track "$T1"

say "5b · audio file exists, no metadata (an upload interrupted before its row)"
run docker compose exec -T app cp "/data/$(sql "select stored_path from tracks where id=$T1")" /data/uploads/room_1/orphan.mp3
docker compose restart app >/dev/null 2>&1; wait_ready
docker compose logs app 2>&1 | grep -E 'orphan file ignored|library restored' | tail -2
docker compose exec -T app rm /data/uploads/room_1/orphan.mp3

say "6 · the database goes away while the app is running"
run docker compose stop db 2>&1 | tail -1
printf '$ curl /health\n'; http /health
printf '$ curl /ready\n'; http /ready
"$PY" - <<'EOF'
import socket, struct
s = socket.create_connection(("127.0.0.1", 25045), timeout=5)
s.sendall(struct.pack(">BH", 0x0A, 0)); print("tcp ping while db down -> type 0x%02x" % s.recv(3)[0])
EOF
BEFORE=$(docker compose exec -T app sh -c 'find /data/uploads -type f | wc -l')
smoke upload --expect-error
AFTER=$(docker compose exec -T app sh -c 'find /data/uploads -type f | wc -l')
echo "files on the volume before/after the failed upload: $BEFORE / $AFTER"
docker compose logs app 2>&1 | grep -E 'track insert failed' | tail -1
run docker compose start db 2>&1 | tail -1
sleep 3; printf '$ curl /ready\n'; http /ready

say "7 · the database is unreachable at startup"
run docker compose stop db 2>&1 | tail -1
DB_RETRIES=3 docker compose up -d --no-deps --force-recreate app >/dev/null 2>&1
for _ in $(seq 1 60); do
  [ "$(docker inspect -f '{{.State.Status}}' studyroom-lab01-app-1)" = exited ] && break; sleep 1
done
docker compose logs app 2>&1 | tail -4
run docker inspect -f 'State={{.State.Status}} ExitCode={{.State.ExitCode}}' studyroom-lab01-app-1
docker compose up -d --wait app 2>&1 | tail -1

say "7b · nothing coordinating: the app first, the database 6 s later"
run docker compose stop db 2>&1 | tail -1
docker compose up -d --no-deps --force-recreate app >/dev/null 2>&1
sleep 6
run docker compose start db 2>&1 | tail -1
wait_ready
docker compose logs --no-log-prefix app 2>&1 | grep -E 'db not ready|db ready|library restored' | tail -5
echo "--- and with depends_on: condition: service_healthy (the compose.yaml as written):"
docker compose up -d --force-recreate --wait app >/dev/null 2>&1
docker compose logs --no-log-prefix app 2>&1 | grep -E 'db not ready|db ready' | tail -2

say "8 · nothing outside the stack reaches the database, and it reaches nothing outside"
printf '$ docker compose ps db --format {{.Ports}}\n'; docker compose ps db --format '{{.Ports}}'
"$PY" -c "
import socket
try:
    socket.create_connection(('127.0.0.1', 5432), timeout=3); print('host -> localhost:5432 CONNECTED')
except OSError as e:
    print('host -> localhost:5432 failed:', type(e).__name__, e)"
run docker compose exec -T db getent hosts example.com; echo "getent exit=$?"
echo '$ routing table of db (/proc/net/route; destination 00000000 would be a default route)'
docker compose exec -T db sh -c 'cat /proc/net/route' | awk 'NR==1{print "  " $1, $2, $3, $8; next}
  {printf "  %s %s %s %s%s\n", $1, $2, $3, $8, ($2=="00000000" ? "   <- default route" : "")}'
docker compose exec -T db cat /proc/net/route | awk 'NR>1 && $2=="00000000"{n++} END{print "  default routes in db: " n+0}'
docker compose exec -T app cat /proc/net/route | awk 'NR>1 && $2=="00000000"{n++} END{print "  default routes in app (control): " n+0}'
echo '$ outbound TCP by IP, no DNS involved: 1.1.1.1:443, from db and (control) from app'
for svc in db app; do
  docker compose exec -T "$svc" bash -c 'timeout 5 bash -c "exec 3<>/dev/tcp/1.1.1.1/443" 2>&1; echo "  exit=$?"' \
    | sed "s/^/  $svc: /"
done

say "9 · down -v: the volumes go, and the library with them"
run docker compose down -v 2>&1 | tail -2
run docker compose up -d --wait app 2>&1 | tail -1
docker compose logs app 2>&1 | grep -E 'library restored' | tail -1
smoke expect-track "$T1" --absent
echo "rows: $(sql 'select count(*) from tracks')"
