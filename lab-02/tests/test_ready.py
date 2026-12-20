"""/ready is readiness: can this process serve traffic with the store it was given."""
import app as catshop


def test_ready_in_file_mode_names_its_store_and_prepares_it(client, counter_file):
    assert not counter_file.parent.exists()
    r = client.get("/ready")
    assert r.status_code == 200
    assert r.get_json() == {"ready": True, "store": f"file:{counter_file}"}
    # Readiness made sure the counter has somewhere to live.
    assert counter_file.parent.is_dir()


def test_ready_is_503_when_the_store_cannot_be_prepared(client, tmp_path, monkeypatch):
    # The counter's parent "directory" is a regular file, so it can never be created.
    blocker = tmp_path / "not-a-directory"
    blocker.write_text("")
    monkeypatch.setattr(catshop, "COUNTER_FILE", blocker / "visits.txt")
    r = client.get("/ready")
    assert r.status_code == 503
    body = r.get_json()
    assert body["ready"] is False
    assert body["error"]  # the reason is reported, not swallowed
