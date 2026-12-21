"""/visits is our own state: a counter in a file when DATABASE_URL is not set."""


def test_first_visit_is_one_and_is_written_to_the_file(client, counter_file):
    r = client.get("/visits")
    assert r.status_code == 200
    assert r.get_json() == {"visits": 1, "store": "file"}
    assert counter_file.read_text() == "1"


def test_each_visit_counts_up_by_one(client):
    seen = [client.get("/visits").get_json()["visits"] for _ in range(3)]
    assert seen == [1, 2, 3]


def test_the_count_continues_from_what_is_already_stored(client, counter_file):
    # The file is the state: a restarted process must carry on, not start again.
    counter_file.parent.mkdir(parents=True)
    counter_file.write_text("41")
    assert client.get("/visits").get_json()["visits"] == 42
    assert counter_file.read_text() == "42"


def test_an_empty_counter_file_counts_as_zero(client, counter_file):
    counter_file.parent.mkdir(parents=True)
    counter_file.write_text("")
    assert client.get("/visits").get_json()["visits"] == 1


def test_a_corrupt_counter_is_a_503_not_a_crash(client, counter_file):
    counter_file.parent.mkdir(parents=True)
    counter_file.write_text("not a number")
    r = client.get("/visits")
    assert r.status_code == 503
    body = r.get_json()
    assert body["store"] == "file"
    assert "error" in body
    assert counter_file.read_text() == "not a number"  # nothing was overwritten
