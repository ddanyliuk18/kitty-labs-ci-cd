"""Shared fixtures. Every test gets its own counter file, so no test sees another's state
and the order the tests run in cannot change a result."""
import pytest

import app as catshop


@pytest.fixture
def counter_file(tmp_path, monkeypatch):
    """A counter file in this test's own temporary directory.

    app.py reads COUNTER_FILE and DATABASE_URL once, at import. Patching the module
    attributes is what the routes actually look at, so that is what is patched.
    The directory does not exist yet: creating it is part of the behaviour under test.
    """
    path = tmp_path / "data" / "visits.txt"
    monkeypatch.setattr(catshop, "COUNTER_FILE", path)
    monkeypatch.setattr(catshop, "DATABASE_URL", None)  # file mode, whatever the shell says
    return path


@pytest.fixture
def client(counter_file):
    catshop.app.config.update(TESTING=True)
    with catshop.app.test_client() as c:
        yield c
