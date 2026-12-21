"""/price calls a partner we do not own. Here the partner is faked at the HTTP layer
with `responses`: requests builds and "sends" a real request, raise_for_status() and
.json() really run, but nothing leaves the machine. An unexpected URL is an error,
so a test can never reach the real partner by accident."""
import pytest
import requests
import responses

import app as catshop

PARTNER = "http://partner.test"
MK_II = {"sku": "MK-II", "price": "1234.56", "currency": "UAH"}  # as in partner/mappings/


@pytest.fixture
def partner(monkeypatch):
    monkeypatch.setattr(catshop, "PARTNER_URL", PARTNER)
    monkeypatch.setattr(catshop, "PARTNER_TIMEOUT", 2.0)
    with responses.RequestsMock(assert_all_requests_are_fired=True) as rsps:
        yield rsps


def test_mk_ii_price_comes_from_the_partner(client, partner):
    partner.get(f"{PARTNER}/v1/catalog/MK-II", json=MK_II)
    r = client.get("/price/MK-II")
    assert r.status_code == 200
    assert r.get_json() == {
        "sku": "MK-II",
        "price": "1234.56",
        "currency": "UAH",
        "source": f"{PARTNER}/v1/catalog/MK-II",
    }


def test_the_partner_call_has_a_timeout(client, partner):
    # Without one, a hung partner hangs this request forever.
    partner.get(f"{PARTNER}/v1/catalog/MK-II", json=MK_II)
    client.get("/price/MK-II")
    assert partner.calls[0].request.req_kwargs["timeout"] == 2.0


@pytest.mark.parametrize(
    "fake, error",
    [
        ({"status": 404, "json": {"error": "no such sku"}}, "HTTPError"),
        ({"status": 500, "body": "boom"}, "HTTPError"),
        ({"body": requests.exceptions.ConnectTimeout("partner too slow")}, "ConnectTimeout"),
        ({"body": requests.exceptions.ConnectionError("no route")}, "ConnectionError"),
        ({"status": 200, "body": "<html>not json</html>"}, "JSONDecodeError"),
    ],
    ids=["404", "500", "timeout", "unreachable", "not-json"],
)
def test_a_failing_partner_is_a_502_that_says_why(client, partner, fake, error):
    partner.get(f"{PARTNER}/v1/catalog/MK-II", **fake)
    r = client.get("/price/MK-II")
    assert r.status_code == 502
    body = r.get_json()
    assert body["sku"] == "MK-II"
    assert body["error"] == error
    assert body["source"] == f"{PARTNER}/v1/catalog/MK-II"
