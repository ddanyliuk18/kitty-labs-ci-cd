"""The suite in front of production: it tests a DEPLOYMENT, over HTTP.

Lab 3's suite stood an image up on the runner and drove it. This one is handed
the integration URL and the digest the pipeline resolved, and checks that what
answers there is that digest, configured as an environment of its own:

    QA_BASE_URL       https://grizik.tech/<login>/integration   (no trailing slash)
    QA_EXPECT_DIGEST  sha256:<64 hex>, from the resolve job
    QA_EXPECT_ENV     integration

Nothing here knows a secret. Everything compared is what app.py serves anyway.
"""
import os
import re
import time

import pytest
import requests

BASE = os.environ["QA_BASE_URL"].rstrip("/")
DIGEST = os.environ["QA_EXPECT_DIGEST"]
ENV = os.environ.get("QA_EXPECT_ENV", "integration")
TIMEOUT = 10


def get(path, **kw):
    return requests.get(f"{BASE}{path}", timeout=TIMEOUT, **kw)


@pytest.fixture(scope="session", autouse=True)
def reachable():
    """Caddy answers 503 for a few seconds after a deploy, until its health check passes."""
    deadline = time.time() + 90
    last = None
    while time.time() < deadline:
        try:
            last = get("/health")
            if last.status_code == 200:
                return
        except requests.RequestException as exc:  # noqa: PERF203
            last = exc
        time.sleep(3)
    pytest.fail(f"{BASE}/health never answered 200 in 90 s; last: {last!r}")


def test_digest_input_is_a_digest():
    assert re.fullmatch(r"sha256:[0-9a-f]{64}", DIGEST), f"QA_EXPECT_DIGEST is {DIGEST!r}"


def test_health():
    r = get("/health")
    assert r.status_code == 200
    assert r.text.strip() == "ok"


def test_runs_the_promoted_digest():
    """The bytes under test are the bytes prod will get."""
    body = get("/version").json()
    assert body["digest"] == DIGEST, f"{BASE} runs {body['digest']}, the pipeline resolved {DIGEST}"
    assert body["env"] == ENV
    assert body["sha"] not in ("", "unknown"), "GIT_SHA was not baked into the image"


def test_ready_and_configured():
    r = get("/ready")
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["ready"] is True
    assert body["env"] == ENV
    assert re.fullmatch(r"[0-9a-f]{16}", body["config"])
    assert body["secret"] != "unset", "APP_SECRET is empty in this environment"
    assert body["database"] != "unset", "DATABASE_URL is empty in this environment"
    assert body["store"] == "postgres"


def test_two_copies_answer():
    seen = {get("/whoami").json()["instance"] for _ in range(20)}
    assert len(seen) >= 2, f"only {seen} answered 20 requests"


def test_whoami_reports_this_environment():
    assert get("/whoami").json()["env"] == ENV


def test_visits_are_counted_in_a_database():
    a = get("/visits").json()
    b = get("/visits").json()
    assert a["store"] == "postgres"
    assert b["visits"] > a["visits"]


def test_catalogue_pages_by_the_environment_setting():
    ready = get("/ready").json()
    per = ready["cats_per_page"]
    one = get("/cats").json()
    two = get("/cats", params={"page": 2}).json()
    assert one["per_page"] == per and len(one["cats"]) == min(per, one["total"])
    assert one["greeting"] == ready["greeting"]
    skus = [c["sku"] for c in one["cats"] + two["cats"]]
    assert len(skus) == len(set(skus)), "page 2 repeats page 1: the prefix rewrite lost the query string?"


def test_unknown_path_is_404_not_a_catch_all():
    assert get("/definitely-not-a-route").status_code == 404
