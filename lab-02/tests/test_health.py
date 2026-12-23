"""/health is liveness: is the process up. It must not depend on any store."""
import app as catshop


def test_health_answers_exactly_ok(client):
    r = client.get("/health")
    assert r.status_code == 200
    # The exact body, not just the status: `return "ok"` or `return "OK\n"` would
    # still be a 200, and a probe that greps for "ok\n" would break.
    assert r.get_data(as_text=True) == "ok\n"


def test_health_does_not_depend_on_the_database(client, monkeypatch):
    # An unreachable database must not make the process look dead, or an
    # orchestrator would restart a healthy container in a loop.
    monkeypatch.setattr(catshop, "DATABASE_URL", "postgresql://nobody@127.0.0.1:1/none")
    r = client.get("/health")
    assert (r.status_code, r.get_data(as_text=True)) == (200, "ok\n")


def test_health_does_not_count_a_visit(client, counter_file):
    client.get("/health")
    assert not counter_file.exists()
