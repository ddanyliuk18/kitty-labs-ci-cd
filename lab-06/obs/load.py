"""LOCAL rehearsal only: visitors for the lab-5 stack, as they would arrive through Caddy.

    docker run --rm --network l6t-edge -v "$PWD:/l:ro" python:3.12-slim python /l/load.py

A session is what one visitor does: count a visit, then page through the whole
catalogue (until a page comes back short), sometimes look at /whoami or /ready,
sometimes mistype a URL. Every request carries X-Forwarded-For, as Caddy's do,
and its own X-Request-ID.

Env: BASE (http://l6t-edge), ENVS (integration,prod), SESSIONS_PER_S (per env),
BOOM_EVERY (integration: one /boom per N sessions, 0 = never), DURATION (s, 0 = forever).
"""
import json
import os
import random
import threading
import time
import urllib.error
import urllib.request
import uuid

BASE = os.environ.get("BASE", "http://l6t-edge").rstrip("/")
ENVS = os.environ.get("ENVS", "integration,prod").split(",")
RATE = float(os.environ.get("SESSIONS_PER_S", "1"))
BOOM_EVERY = int(os.environ.get("BOOM_EVERY", "0"))
DURATION = float(os.environ.get("DURATION", "0"))


def get(env, path):
    req = urllib.request.Request(f"{BASE}/{env}{path}", headers={
        "X-Forwarded-For": f"198.51.100.{random.randint(1, 254)}",
        "X-Request-ID": f"load-{uuid.uuid4().hex[:16]}",
        "User-Agent": "catshop-load/1",
    })
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as e:
        return e.code, b""
    except Exception:  # noqa: BLE001
        return 0, b""


def session(env, n):
    get(env, "/visits")
    page = 1
    while page < 20:
        status, body = get(env, f"/cats?page={page}")
        if status != 200 or b'"cats":[]' in body.replace(b" ", b""):
            break
        doc = json.loads(body)
        if len(doc["cats"]) < doc["per_page"]:
            break
        page += 1
    r = random.random()
    if r < 0.3:
        get(env, "/whoami")
    elif r < 0.4:
        get(env, "/ready")
    elif r < 0.5:
        get(env, f"/cat/{random.randint(1, 99)}")      # a mistyped URL: 404, not an error
    if env == "integration" and BOOM_EVERY and n % BOOM_EVERY == 0:
        get(env, "/boom")


def run(env):
    n, start = 0, time.time()
    while not DURATION or time.time() - start < DURATION:
        n += 1
        threading.Thread(target=session, args=(env, n), daemon=True).start()
        time.sleep(random.expovariate(RATE))


if __name__ == "__main__":
    print(f"load: {RATE}/s sessions per env on {ENVS} via {BASE}, boom every {BOOM_EVERY}", flush=True)
    threads = [threading.Thread(target=run, args=(e,)) for e in ENVS]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
