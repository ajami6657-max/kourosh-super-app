import pytest
from fastapi import HTTPException, Request

from app import rate_limit


def make_request(host="127.0.0.1"):
    return Request({
        "type": "http",
        "http_version": "1.1",
        "method": "POST",
        "scheme": "http",
        "path": "/test",
        "raw_path": b"/test",
        "query_string": b"",
        "headers": [],
        "client": (host, 12345),
        "server": ("testserver", 80),
    })


def test_rate_limit_rejects_excess_and_recovers(monkeypatch):
    rate_limit._BUCKETS.clear()
    clock = [100.0]
    monkeypatch.setattr(rate_limit.time, "monotonic", lambda: clock[0])
    request = make_request()

    rate_limit.enforce_rate_limit(request, "test", 2, 60)
    rate_limit.enforce_rate_limit(request, "test", 2, 60)

    with pytest.raises(HTTPException) as error:
        rate_limit.enforce_rate_limit(request, "test", 2, 60)
    assert error.value.status_code == 429
    assert int(error.value.headers["Retry-After"]) > 0

    clock[0] = 161.0
    rate_limit.enforce_rate_limit(request, "test", 2, 60)


def test_rate_limit_separates_clients():
    rate_limit._BUCKETS.clear()
    rate_limit.enforce_rate_limit(make_request("192.0.2.1"), "test", 1, 60)
    rate_limit.enforce_rate_limit(make_request("192.0.2.2"), "test", 1, 60)


def test_rate_limit_separates_authenticated_identities():
    rate_limit._BUCKETS.clear()
    request = make_request()
    rate_limit.enforce_rate_limit(request, "chat", 1, 60, identity="user:1")
    rate_limit.enforce_rate_limit(request, "chat", 1, 60, identity="user:2")
