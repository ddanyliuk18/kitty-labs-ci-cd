"""/price against WireMock 3.6.0 serving the partner's own stubs (partner/mappings/).

Unlike the mocked tests, this goes over a real socket to a separate process, so it
also checks that the URL the app builds matches what the partner's stub expects,
and that the real HTTP response parses. Skipped unless PARTNER_STUB_URL is set:

    docker run -d --rm -p 9090:8080 \
      -v "$PWD/partner/mappings:/home/wiremock/mappings:ro" wiremock/wiremock:3.6.0
    PARTNER_STUB_URL=http://localhost:9090 python -m pytest tests -m wiremock
"""
import os

import pytest

import app as catshop

STUB = os.environ.get("PARTNER_STUB_URL")

pytestmark = [
    pytest.mark.wiremock,
    pytest.mark.skipif(not STUB, reason="PARTNER_STUB_URL not set: no WireMock running"),
]


@pytest.fixture
def stubbed_partner(monkeypatch):
    monkeypatch.setattr(catshop, "PARTNER_URL", STUB)


def test_mk_ii_through_the_partner_stub(client, stubbed_partner):
    r = client.get("/price/MK-II")
    assert r.status_code == 200, r.get_json()
    assert r.get_json() == {
        "sku": "MK-II",
        "price": "1234.56",
        "currency": "UAH",
        "source": f"{STUB}/v1/catalog/MK-II",
    }


def test_wrong_partner_path_is_a_502(client, monkeypatch):
    # The stub only answers under /v1/catalog/. Point the app one level off and the
    # stub answers 404, which the app must turn into a 502 rather than a price.
    monkeypatch.setattr(catshop, "PARTNER_URL", f"{STUB}/wrong-prefix")
    r = client.get("/price/MK-II")
    assert r.status_code == 502
    assert r.get_json()["error"] == "HTTPError"
