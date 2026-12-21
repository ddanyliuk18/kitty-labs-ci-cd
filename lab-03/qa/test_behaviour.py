"""Scenarios of our own, beside the five in test_smoke.py.

Black-box like the given suite: everything goes over HTTP to QA_BASE_URL, and nothing
here imports the app. QA_PROFILE says which stack this is (unset, or `partner`).
"""
import os
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier

import requests

BASE = os.environ.get("QA_BASE_URL", "http://localhost:8080")
PARTNER = os.environ.get("QA_PROFILE", "") == "partner"
# compose.qa.yaml sets PARTNER_URL=http://partner:8080 for the app, so this is the
# address the app must report, with or without the partner running.
PARTNER_SOURCE = "http://partner:8080/v1/catalog/MK-II"


def test_ready_reports_the_postgres_store():
    # The stack hands the app a DATABASE_URL. An image or a compose file that loses
    # it still answers /health and /visits, from a file inside the container that
    # dies with it. /ready is the one place that says which store is in use.
    r = requests.get(f"{BASE}/ready", timeout=5)
    assert r.status_code == 200
    assert r.json() == {"ready": True, "store": "postgres"}


def test_a_burst_of_visits_loses_none():
    # The regression case. See REGRESSION.md: against the file store, 50 simultaneous
    # visits on a counter holding 20 left it at 2 to 7 instead of 71, so it lost the
    # burst AND the visits it already held. In Postgres every visit is a row, so the
    # total must come out exact.
    n = 30
    before = requests.get(f"{BASE}/visits", timeout=10).json()["visits"]
    start = Barrier(n)

    def visit(_):
        start.wait()  # all n leave at the same instant: that is the burst
        r = requests.get(f"{BASE}/visits", timeout=30)
        assert r.status_code == 200
        return r.json()["visits"]

    with ThreadPoolExecutor(max_workers=n) as pool:
        list(pool.map(visit, range(n)))

    after = requests.get(f"{BASE}/visits", timeout=10).json()["visits"]
    assert after == before + n + 1, (
        f"counter at {after} after a burst of {n} on {before}; expected {before + n + 1}"
    )


def test_price_failure_names_the_cause():
    r = requests.get(f"{BASE}/price/MK-II", timeout=10)
    body = r.json()
    assert body["source"] == PARTNER_SOURCE
    if PARTNER:
        assert r.status_code == 200
        assert (body["sku"], body["price"], body["currency"]) == ("MK-II", "1234.56", "UAH")
    else:
        # The expected failure: no partner in this stack. A 502 alone could be any
        # bug; the body has to say the partner was unreachable, and where it looked.
        assert r.status_code == 502
        assert body["error"] == "ConnectionError"
        assert "partner" in body["detail"]


def test_visits_refuses_a_post_and_counts_nothing():
    # /visits is GET-only. A POST is a 405, and it must not count as a visit.
    before = requests.get(f"{BASE}/visits", timeout=5).json()["visits"]
    r = requests.post(f"{BASE}/visits", timeout=5)
    assert r.status_code == 405
    after = requests.get(f"{BASE}/visits", timeout=5).json()["visits"]
    assert after == before + 1
