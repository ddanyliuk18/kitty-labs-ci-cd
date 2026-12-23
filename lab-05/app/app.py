"""
Marsik's spaceship shop, now with more than one of it.

Lab 4 ran this somewhere. Lab 5 runs it TWICE, in two environments, from one
image, and the only difference between the two is what the environment handed
it. So this file's job is to make that difference visible:

    /health    nothing            is the process alive
    /ready     THE CONFIGURATION  a hash of what this copy was started with
    /whoami    WHICH COPY         the hostname answering
    /version   WHICH BYTES        the digest this image was deployed as
    /visits    OUR state          a counter, in this environment's own database
    /cats      the shop           the catalogue, with this environment's greeting

Nothing here reads a file to decide how to behave and nothing here knows the
name of a machine. Everything comes from the environment, which is the whole
reason one image can be two environments.

Lab 6 makes it say how it is doing, without changing what any route above
answers:

    /metrics   HOW IT IS DOING    Prometheus text: requests by route and status,
                                  errors, a latency histogram, the process
    /boom      a 500, ON PURPOSE  only where ALLOW_BOOM=1 (integration); elsewhere
                                  the route does not exist and answers 404

and every line it writes to stdout is one JSON object carrying the request id.
"""
import hashlib
import json
import logging
import os
import re
import socket
import sys
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlsplit

import flask.cli
from flask import Flask, Response, abort, g, has_request_context, jsonify, request
from prometheus_client import (
    CONTENT_TYPE_LATEST,
    Counter,
    Histogram,
    disable_created_metrics,
    generate_latest,
)
from werkzeug.exceptions import HTTPException
from werkzeug.serving import WSGIRequestHandler

app = Flask(__name__)

# ── what the environment decides ─────────────────────────────────────────────
# The name of the environment. Deliberately NOT part of the configuration hash
# below: a name is not a configuration. Two environments that differ only by
# their name are one environment wearing two labels, and the hash is what says
# so.
APP_ENV = os.environ.get("APP_ENV", "local")

# Three ordinary settings. These are the kind of thing an environment VARIABLE
# holds: not secret, and different per environment on purpose.
LOG_LEVEL = os.environ.get("LOG_LEVEL", "info")
CAT_GREETING = os.environ.get("CAT_GREETING", "meow")
CATS_PER_PAGE = int(os.environ.get("CATS_PER_PAGE", "3"))

# Two credentials. These are the kind of thing an environment SECRET holds, and
# neither is ever printed: what is printed is a fingerprint, which is enough to
# prove two environments hold different values and useless to anyone who reads
# it.
APP_SECRET = os.environ.get("APP_SECRET", "")
DATABASE_URL = os.environ.get("DATABASE_URL", "")

# Baked in at build time (--build-arg), not set at run time. A version that can
# be changed without rebuilding is not telling you which code is running.
GIT_SHA = os.environ.get("GIT_SHA", "unknown")
# Set by the deployment, because the image cannot know its own digest: the
# digest is of the image, so it exists only after the build finished.
IMAGE_DIGEST = os.environ.get("IMAGE_DIGEST", "unknown")

DB_RETRIES = int(os.environ.get("DB_RETRIES", "30"))
COUNTER_FILE = Path(os.environ.get("COUNTER_FILE", "/tmp/visits.txt"))

# Lab 6. Whether /boom exists. Off unless the environment says "1": a route that
# fails on purpose is a test fixture, and prod is not where fixtures live. Not
# part of config_hash() below: that hash is lab 5's contract with the plan's
# fingerprint, and it describes what the shop is configured with.
ALLOW_BOOM = os.environ.get("ALLOW_BOOM", "0") == "1"

CATALOGUE = [
    {"sku": "cat-001", "name": "Marsik", "price": 42.0},
    {"sku": "cat-002", "name": "Sirko", "price": 37.5},
    {"sku": "cat-003", "name": "Barsik", "price": 55.0},
    {"sku": "cat-004", "name": "Murchyk", "price": 29.0},
    {"sku": "cat-005", "name": "Lapka", "price": 61.0},
]


def fingerprint(value):
    """A value you can compare and cannot read back.

    sha256 of the value, first twelve hex characters, and an empty value is
    reported as empty rather than as the hash of nothing — otherwise every
    environment that forgot the secret would agree with every other one.
    """
    if not value:
        return "unset"
    return hashlib.sha256(value.encode()).hexdigest()[:12]


def config_hash():
    """What this copy was configured with, as one comparable number.

    The point of this function is the SET it hashes. APP_ENV is not in it, and
    neither is anything the machine decided — the hostname, the port, the
    container id. What is in it is exactly what an environment supplied, with
    secrets entering as fingerprints so this can be served to anybody.

    Two environments with the same hash were configured identically, whatever
    their names say.
    """
    material = {
        "log_level": LOG_LEVEL,
        "cat_greeting": CAT_GREETING,
        "cats_per_page": CATS_PER_PAGE,
        "app_secret": fingerprint(APP_SECRET),
        "database": fingerprint(DATABASE_URL),
    }
    blob = json.dumps(material, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(blob.encode()).hexdigest()[:16]


# ── logging: one JSON object per line, every line ───────────────────────────
# Nothing ships these anywhere; the pipeline reads them from the container's
# stdout. So every line has to be parseable on its own, including the ones the
# server writes at start-up, and every line written while a request is being
# answered carries that request's id.

# Values that must never reach a log line, whatever an exception message says.
# Defence in depth: nothing below logs them on purpose.
_SECRETS = [s for s in (APP_SECRET, urlsplit(DATABASE_URL).password or "") if s]
_ANSI = re.compile(r"\x1b\[[0-9;]*m")


def _clean(text):
    text = _ANSI.sub("", str(text))
    for s in _SECRETS:
        text = text.replace(s, "[redacted]")
    return text


def current_request_id():
    return g.get("request_id") if has_request_context() else None


class JsonFormatter(logging.Formatter):
    """level, message, request id, and whatever the call site passed as fields."""

    def format(self, record):
        line = {
            "ts": datetime.fromtimestamp(record.created, timezone.utc).isoformat(timespec="milliseconds"),
            "level": record.levelname.lower(),
            "msg": _clean(record.getMessage()),
            "request_id": getattr(record, "request_id", None) or current_request_id(),
            "env": APP_ENV,
            "logger": record.name,
        }
        for k, v in (getattr(record, "fields", None) or {}).items():
            line[k] = _clean(v) if isinstance(v, str) else v
        if record.exc_info:
            line["exc_type"] = record.exc_info[0].__name__
            line["exc"] = _clean(self.formatException(record.exc_info))[-2000:]
        return json.dumps(line, ensure_ascii=False, default=str)


_handler = logging.StreamHandler(sys.stdout)
_handler.setFormatter(JsonFormatter())
logging.basicConfig(handlers=[_handler], level=logging.DEBUG if LOG_LEVEL == "debug" else logging.INFO, force=True)
log = logging.getLogger("catshop")

# The development server writes two things that are not log records: a banner
# (click.echo, straight to stdout) and one access line per request through the
# `werkzeug` logger. The banner is switched off; the access line is replaced by
# the JSON one below, which has the request id and the route in it.
flask.cli.show_server_banner = lambda *args, **kwargs: None


class _QuietHandler(WSGIRequestHandler):
    def log_request(self, code="-", size="-"):
        pass


# ── metrics ──────────────────────────────────────────────────────────────────
# Read by the platform from /metrics/<copy>, one target per copy, because each
# copy counts in its own memory. Every label here has a value set that is known
# in advance: the route TEMPLATE (never the path), a normalised method, the
# status code. A request id is not a label: it is in the log line, where one
# more distinct value costs one string and not one time series.
disable_created_metrics()   # no *_created series: they double the count and say nothing here

# Seconds, measured inside the app: from the request reaching Flask to the
# response leaving it. Chosen for this app, not the library defaults (5 ms to
# 10 s): measured locally, the in-memory routes answer in well under 1 ms and
# the two routes that open a database connection in 1-6 ms, so the resolution
# is spent between 1 and 50 ms. Under load /visits (a write and a commit) takes
# ~30 ms and p95 lands in (0.05, 0.1]: lab-06/QUERIES.md reads that bucket and
# says what a 0.075 boundary would buy. 2.5 s and 5 s are
# there for one failure mode: psycopg's connect_timeout=3 when the database
# does not answer, which lands in (2.5, 5] instead of disappearing into +Inf.
BUCKETS = (0.001, 0.0025, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0)

REQUESTS = Counter(
    "app_requests_total",
    "Requests answered, by route template, method and response status.",
    ["route", "method", "status"],
)
ERRORS = Counter(
    "app_errors_total",
    "Requests answered with a 5xx. A 404 is the caller's mistake, not ours.",
)
LATENCY = Histogram(
    "app_request_seconds",
    "Time to answer one request, inside the app. Probes (/health) are not in it.",
    buckets=BUCKETS,
)

_METHODS = {"GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"}
# Routes that are not user traffic. /metrics is not counted at all (a scrape
# counting itself says nothing); /health is counted, so the counter shows the
# probes arriving, but kept out of the latency histogram, which has no route
# label to exclude it by later.
_NOT_TIMED = {"/health", "/metrics"}
_REQUEST_ID = re.compile(r"[A-Za-z0-9._:-]{1,128}")


def _route():
    rule = request.url_rule
    return rule.rule if rule is not None else "unmatched"


@app.before_request
def _start():
    g.start = time.perf_counter()
    # From the caller when it sent a usable one (the edge sends one on every
    # request), invented here when it did not, and returned either way.
    sent = request.headers.get("X-Request-ID", "")
    g.request_id = sent if _REQUEST_ID.fullmatch(sent) else uuid.uuid4().hex
    if _route() not in _NOT_TIMED:
        log.debug("request started", extra={"fields": {"method": request.method, "path": request.path}})


@app.after_request
def _finish(response):
    route = _route()
    seconds = time.perf_counter() - g.get("start", time.perf_counter())
    status = response.status_code
    response.headers["X-Request-ID"] = g.get("request_id") or ""
    if route == "/metrics":
        log.debug("scraped", extra={"fields": {"status": status}})
        return response
    method = request.method if request.method in _METHODS else "other"
    REQUESTS.labels(route=route, method=method, status=str(status)).inc()
    if status >= 500:
        ERRORS.inc()
    if route not in _NOT_TIMED:
        LATENCY.observe(seconds)
    level = logging.ERROR if status >= 500 else logging.DEBUG if route == "/health" else logging.INFO
    log.log(level, "request finished", extra={"fields": {
        "method": request.method, "route": route, "path": request.path,
        "status": status, "duration_ms": round(seconds * 1000, 3),
    }})
    return response


@app.errorhandler(HTTPException)
def _http_error(exc):
    """404, 405, 400 ... stay what they are. They are answers, not failures."""
    return jsonify(error=exc.name, status=exc.code, request_id=current_request_id()), exc.code


@app.errorhandler(Exception)
def _unhandled(exc):
    """Everything else is ours: logged with its traceback, answered as a 500."""
    if isinstance(exc, HTTPException):   # belt and braces: never turn a 404 into a 500
        return _http_error(exc)
    log.error("unhandled exception", exc_info=exc, extra={"fields": {"route": _route()}})
    return jsonify(error="internal server error", status=500, request_id=current_request_id()), 500


# ── storage ──────────────────────────────────────────────────────────────────
def _db():
    import psycopg

    return psycopg.connect(DATABASE_URL, connect_timeout=3)


def init_db():
    """The database is a separate container and starts at its own pace."""
    for attempt in range(1, DB_RETRIES + 1):
        try:
            with _db() as conn:
                conn.execute(
                    "CREATE TABLE IF NOT EXISTS visits ("
                    "  id serial PRIMARY KEY, at timestamptz DEFAULT now())"
                )
            log.info("db ready", extra={"fields": {"attempts": attempt}})
            return True
        except Exception as exc:  # noqa: BLE001 — any driver error means "not yet"
            log.warning("db not ready", extra={"fields": {"attempt": attempt, "of": DB_RETRIES, "error": str(exc)[:300]}})
            time.sleep(1)
    log.error("giving up on the database: /visits will answer 503")
    return False


def bump_db():
    with _db() as conn:
        conn.execute("INSERT INTO visits DEFAULT VALUES")
        return conn.execute("SELECT count(*) FROM visits").fetchone()[0]


def bump_file():
    COUNTER_FILE.parent.mkdir(parents=True, exist_ok=True)
    n = int(COUNTER_FILE.read_text().strip() or 0) if COUNTER_FILE.exists() else 0
    n += 1
    COUNTER_FILE.write_text(str(n))
    return n


# ── routes ───────────────────────────────────────────────────────────────────
@app.get("/health")
def health():
    """Liveness. Says nothing about the database, on purpose."""
    return "ok\n"


@app.get("/ready")
def ready():
    """Readiness, and the evidence that this environment is its own environment.

    `config` is the hash; `secret` and `database` are fingerprints. Nothing here
    is a secret, and all of it is comparable between two running copies.
    """
    body = {
        "env": APP_ENV,
        "config": config_hash(),
        "greeting": CAT_GREETING,
        "log_level": LOG_LEVEL,
        "cats_per_page": CATS_PER_PAGE,
        "secret": fingerprint(APP_SECRET),
        "database": fingerprint(DATABASE_URL),
        "store": "postgres" if DATABASE_URL else "file",
    }
    try:
        if DATABASE_URL:
            with _db() as conn:
                conn.execute("SELECT 1")
        return jsonify(ready=True, **body)
    except Exception as exc:  # noqa: BLE001
        return jsonify(ready=False, error=str(exc)[:200], **body), 503


@app.get("/whoami")
def whoami():
    """Which copy answered. With one replica this is noise; with two it is the lesson."""
    return jsonify(
        host=socket.gethostname(),
        env=APP_ENV,
        instance=os.environ.get("INSTANCE_ID", socket.gethostname()),
        forwarded_for=request.headers.get("X-Forwarded-For"),
        request_id=request.headers.get("X-Request-ID"),
    )


@app.get("/version")
def version():
    """Which bytes are running. The promotion check reads this."""
    return jsonify(sha=GIT_SHA, digest=IMAGE_DIGEST, env=APP_ENV)


@app.get("/visits")
def visits():
    """This environment's own state, in this environment's own database."""
    try:
        n = bump_db() if DATABASE_URL else bump_file()
        return jsonify(visits=n, store="postgres" if DATABASE_URL else "file", env=APP_ENV)
    except Exception as exc:  # noqa: BLE001
        return jsonify(error=str(exc)[:200], store="postgres" if DATABASE_URL else "file"), 503


@app.get("/cats")
def cats():
    """The shop. Paged by a number the environment chose."""
    try:
        page = max(1, int(request.args.get("page", "1")))
    except ValueError:
        # ?page=abc is the caller's mistake: a 400, not an unhandled 500.
        abort(400, description="page must be a whole number")
    start = (page - 1) * CATS_PER_PAGE
    return jsonify(
        greeting=CAT_GREETING,
        env=APP_ENV,
        page=page,
        per_page=CATS_PER_PAGE,
        total=len(CATALOGUE),
        cats=CATALOGUE[start : start + CATS_PER_PAGE],
    )


@app.get("/metrics")
def metrics():
    """Prometheus text format. Served to the platform through /metrics/<copy>;
    the front door refuses anything under /<env>/metrics that came from the internet."""
    return Response(generate_latest(), headers={"Content-Type": CONTENT_TYPE_LATEST})


def boom():
    """A 500 on purpose, through the same handler a real bug would meet."""
    raise RuntimeError("boom: a 500 served on purpose (ALLOW_BOOM=1)")


if ALLOW_BOOM:
    app.add_url_rule("/boom", view_func=boom, methods=["GET"])


if __name__ == "__main__":
    if DATABASE_URL:
        init_db()
    port = int(os.environ.get("PORT", "8080"))
    log.info("catshop up", extra={"fields": {
        "port": port, "config": config_hash(), "digest": IMAGE_DIGEST, "sha": GIT_SHA,
        "store": "postgres" if DATABASE_URL else str(COUNTER_FILE),
        "log_level": LOG_LEVEL, "boom": ALLOW_BOOM, "buckets": list(BUCKETS),
    }})
    # Threaded, single process. One process is why a counter in memory is a
    # counter: with several worker processes each would count its own requests
    # and /metrics would answer from whichever worker took the scrape.
    app.run(host="0.0.0.0", port=port, threaded=True, request_handler=_QuietHandler)
