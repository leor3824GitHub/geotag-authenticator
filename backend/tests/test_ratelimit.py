"""Limits per network address. The shared test server has none, so that tests cannot disturb each other."""

import pytest
from fastapi.testclient import TestClient

import ratelimit
from conftest import TEST_SEED, make_photo
from config import Settings
from main import create_app

LIMITS = {"captures": 2, "files": 2, "sign_in": 2, "other": 2}
CHALLENGE = ("POST", "/v1/captures/challenge", {"json": {"device_id_hash": "a" * 64}})


@pytest.fixture
def visit(database_url, attestor, client, monkeypatch):
    """Sends a request from an address to a server with low limits."""
    monkeypatch.setattr(ratelimit, "WINDOW_S", 10**9)  # so that no new window starts during a test
    app = create_app(Settings(database_url=database_url, seed_file=TEST_SEED, rate_limits=LIMITS), attestor)
    with TestClient(app):
        def _visit(method, path, options=None, host="192.0.2.1"):
            return TestClient(app, client=(host, 50000), follow_redirects=False).request(method, path, **(options or {}))
        yield _visit


def refused(response):
    return response.status_code == 429 and response.json()["detail"]["code"] == "too_many_requests"


@pytest.mark.parametrize("request_", [
    CHALLENGE,
    ("POST", "/v1/captures", {"data": {"manifest": "{}"}}),
    ("POST", "/v1/verify/image", {"files": {"image": ("p.jpg", make_photo(1), "image/jpeg")}}),
    ("POST", "/v1/uploads", {"files": {"export": ("e.zip", b"x", "application/zip")}}),
    ("GET", "/auth/github/login"),
    ("GET", "/v1/projects"),
    ("GET", "/v1/verify/VT-0000-00"),
    ("PUT", "/v1/me/name", {"json": {"public_name": None}}),
], ids=lambda r: f"{r[0]} {r[1]}")
def test_each_route_has_a_limit(visit, request_):
    assert not any(refused(visit(*request_)) for _ in range(2))
    response = visit(*request_)
    assert refused(response)
    assert int(response.headers["retry-after"]) > 0


def test_pages_and_the_health_check_have_no_limit(visit):
    assert all(visit("GET", path).status_code == 200 for path in ["/", "/projects", "/healthz"] * 3)


def test_groups_and_addresses_are_counted_apart(visit):
    for _ in range(3):
        last = visit("GET", "/v1/projects")
    assert refused(last)
    assert visit(*CHALLENGE).status_code == 201  # browsing cannot block a capture
    assert visit("GET", "/v1/projects", host="192.0.2.2").status_code == 200


@pytest.mark.parametrize("host,same", [
    ("2001:db8:0:1::2", True), ("2001:db8:0:1:ffff::1", True), ("2001:db8:0:2::1", False),
])
def test_an_ipv6_network_counts_as_one_address(visit, host, same):
    for _ in range(2):
        visit("GET", "/v1/projects", host="2001:db8:0:1::1")
    assert refused(visit("GET", "/v1/projects", host=host)) == same


def test_a_new_window_starts_again_and_forgets_addresses(monkeypatch):
    monkeypatch.setattr(ratelimit, "WINDOW_S", 10**9)
    limiter = ratelimit.RateLimiter(None, {"other": 1})
    assert limiter.wait_s("other", "192.0.2.1") == 0
    assert limiter.wait_s("other", "192.0.2.1") > 0
    limiter.window -= 1  # as if those requests came in the window before
    assert limiter.wait_s("other", "192.0.2.2") == 0
    assert [host for _, host in limiter.counts] == ["192.0.2.2"]


def test_every_group_has_a_default_limit():
    assert Settings(database_url="").rate_limits.keys() == LIMITS.keys()
