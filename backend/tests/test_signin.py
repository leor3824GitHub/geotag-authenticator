"""Sign-in, with a stand-in for GitHub and Google."""

import base64
import hashlib
from urllib.parse import parse_qs, urlsplit

import pytest
from fastapi.testclient import TestClient

from config import Settings
from conftest import TEST_SEED
from main import create_app

BASE = "http://localhost:8000"
ORIGIN = {"Origin": BASE}


class FakeSites:
    """Answers as the sign-in providers do, and remembers what it was asked."""

    def __init__(self):
        self.calls = []
        self.token = {"access_token": "synthetic-token"}
        self.profile = {"id": 101, "login": "synthetic-user", "email": "person@example.org"}

    def __call__(self, url, *, form=None, token=None):
        self.calls.append((url, form, token))
        answer = self.token if form else self.profile
        if isinstance(answer, Exception):
            raise answer
        return answer


@pytest.fixture
def sites():
    return FakeSites()


@pytest.fixture
def make_browser(database_url, attestor, sites, client, db):
    db.execute("TRUNCATE accounts CASCADE")
    settings = Settings(
        database_url=database_url, seed_file=TEST_SEED, public_base_url=BASE,
        sign_in={"github": ("gh-id", "gh-secret"), "google": ("go-id", "go-secret")},
        maintainers=frozenset({"github:101"}),
    )
    with TestClient(create_app(settings, attestor, sites), base_url=BASE, follow_redirects=False) as first:
        yield lambda: TestClient(first.app, base_url=BASE, follow_redirects=False)


@pytest.fixture
def browser(make_browser):
    return make_browser()


def start(browser, provider="github"):
    response = browser.get(f"/auth/{provider}/login")
    assert response.status_code == 303
    url = urlsplit(response.headers["location"])
    return url, {k: v[0] for k, v in parse_qs(url.query).items()}


def sign_in(browser, provider="github"):
    _, query = start(browser, provider)
    return browser.get(f"/auth/{provider}/callback", params={"code": "synthetic-code", "state": query["state"]})


def account(browser):
    return browser.get("/v1/me").json()["account"]


def test_github_sign_in(browser, sites, db):
    url, query = start(browser)
    assert (url.netloc, url.path) == ("github.com", "/login/oauth/authorize")
    assert query["redirect_uri"] == f"{BASE}/auth/github/callback"
    assert "scope" not in query

    response = browser.get("/auth/github/callback", params={"code": "synthetic-code", "state": query["state"]})
    assert response.headers["location"] == f"{BASE}/account"
    cookie = response.headers["set-cookie"].lower()
    assert "httponly" in cookie and "samesite=lax" in cookie

    (_, form, _), (_, _, token) = sites.calls
    assert (form["code"], form["client_secret"], token) == ("synthetic-code", "gh-secret", "synthetic-token")
    digest = hashlib.sha256(form["code_verifier"].encode()).digest()
    assert query["code_challenge"] == base64.urlsafe_b64encode(digest).rstrip(b"=").decode()
    assert account(browser) == {
        "id": "github:101", "provider": "GitHub", "username": "synthetic-user", "public_name": None,
        "is_maintainer": True,
    }
    stored = str(db.execute("SELECT to_jsonb(a), to_jsonb(s) FROM accounts a JOIN sessions s ON s.account_id = a.id").fetchall())
    for private in ("person@example.org", "synthetic-token", browser.cookies["session"]):
        assert private not in stored


def test_google_sign_in_asks_for_the_account_id_only(browser, sites):
    sites.profile = {"sub": "101", "name": "Synthetic Person"}
    url, query = start(browser, "google")
    assert (url.netloc, query["scope"]) == ("accounts.google.com", "openid")
    sign_in(browser, "google")
    # The same number at another provider is another person, so not the maintainer.
    assert account(browser) == {
        "id": "google:101", "provider": "Google", "username": None, "public_name": None, "is_maintainer": False,
    }


def test_the_same_person_keeps_one_account_after_a_username_change(make_browser, sites, db):
    sign_in(make_browser())
    sites.profile = {"id": 101, "login": "renamed-user"}
    second = make_browser()
    sign_in(second)
    assert account(second)["username"] == "renamed-user"
    assert db.execute("SELECT count(*) FROM accounts").fetchone() == (1,)


@pytest.mark.parametrize("provider,params,problem", [
    ("github", {"code": "x", "state": "wrong"}, "failed"),
    ("github", {"code": "x"}, "failed"),
    ("github", {"state": None}, "failed"),  # no code
    ("github", {"state": None, "error": "access_denied"}, "cancelled"),
    ("google", {"code": "x", "state": None}, "failed"),  # an answer from another provider
])
def test_a_bad_answer_does_not_sign_in(browser, sites, provider, params, problem):
    _, query = start(browser)
    params = {k: query["state"] if v is None else v for k, v in params.items()}
    response = browser.get(f"/auth/{provider}/callback", params=params)
    assert response.headers["location"] == f"{BASE}/account?problem={problem}"
    assert not sites.calls and account(browser) is None


def test_an_answer_for_another_browser_or_a_second_use_is_refused(make_browser, sites):
    mine, other = make_browser(), make_browser()
    _, query = start(mine)
    answer = {"code": "x", "state": query["state"]}
    assert "problem=failed" in other.get("/auth/github/callback", params=answer).headers["location"]
    assert mine.get("/auth/github/callback", params=answer).headers["location"] == f"{BASE}/account"
    assert "problem=failed" in mine.get("/auth/github/callback", params=answer).headers["location"]


@pytest.mark.parametrize("token,profile", [
    ({"error": "bad_verification_code"}, {"id": 101, "login": "x"}),
    (OSError("offline"), {}),
    ({"access_token": "x"}, {}),
    ({"access_token": "x"}, {"id": None, "login": "x"}),
])
def test_a_provider_failure_does_not_sign_in(browser, sites, token, profile):
    sites.token, sites.profile = token, profile
    assert sign_in(browser).headers["location"] == f"{BASE}/account?problem=failed"
    assert account(browser) is None


def test_sign_out_ends_the_session_on_the_server(browser):
    sign_in(browser)
    token = browser.cookies["session"]
    assert browser.post("/auth/logout", headers=ORIGIN).status_code == 200
    browser.cookies.set("session", token)
    assert account(browser) is None


@pytest.mark.parametrize("age,valid", [("6 days 23 hours", True), ("7 days 1 second", False)])
def test_a_session_expires(browser, db, age, valid):
    sign_in(browser)
    db.execute("UPDATE sessions SET expires_at = expires_at - %s::interval", (age,))
    assert (account(browser) is not None) is valid


@pytest.mark.parametrize("headers", [{}, {"Origin": "https://example.org"}, {"Origin": "null"}])
def test_other_sites_cannot_act_for_the_visitor(browser, headers):
    sign_in(browser)
    for response in (browser.post("/auth/logout", headers=headers),
                     browser.put("/v1/me/name", json={"public_name": "Changed"}, headers=headers)):
        assert (response.status_code, response.json()["detail"]["code"]) == (403, "origin_invalid")
    assert account(browser)["public_name"] is None


def rename(browser, name):
    return browser.put("/v1/me/name", json={"public_name": name}, headers=ORIGIN)


@pytest.mark.parametrize("name,saved,is_username", [
    ("synthetic-user", "synthetic-user", True), ("  Other   name ", "Other name", False), ("n" * 40, "n" * 40, False),
])
def test_choosing_and_removing_a_public_name(browser, db, name, saved, is_username):
    sign_in(browser)
    assert rename(browser, name).json()["account"]["public_name"] == saved
    assert db.execute("SELECT name_is_username FROM accounts").fetchone() == (is_username,)
    assert rename(browser, None).json()["account"]["public_name"] is None


@pytest.mark.parametrize("name", ["", "   ", "n" * 41, "a\u202eb", "a\x00b", "..."])
def test_unusable_public_names(browser, name):
    sign_in(browser)
    assert rename(browser, name).json()["detail"]["code"] == "name_invalid"


def test_a_name_needs_a_sign_in(browser):
    assert rename(browser, "Name").json()["detail"]["code"] == "sign_in_required"


def test_sign_in_is_off_without_credentials(client):
    assert client.get("/v1/me").json() == {"sign_in": [], "account": None}
    assert client.get("/auth/github/login").json()["detail"]["code"] == "provider_unknown"


ENV = {"DATABASE_URL": "postgresql://unused"}


def test_settings_from_the_environment(monkeypatch):
    values = {"GITHUB_CLIENT_ID": "id", "GITHUB_CLIENT_SECRET": "hidden", "GOOGLE_CLIENT_ID": "",
              "MAINTAINERS": "github:1, google:2"}
    for name, value in (ENV | values).items():
        monkeypatch.setenv(name, value)
    settings = Settings.from_env()
    assert settings.sign_in == {"github": ("id", "hidden")}
    assert settings.maintainers == {"github:1", "google:2"}
    assert "hidden" not in repr(settings)


@pytest.mark.parametrize("values", [
    {"GITHUB_CLIENT_ID": "id"}, {"GOOGLE_CLIENT_SECRET": "s"}, {"MAINTAINERS": "someone"},
    {"MAINTAINERS": "facebook:1"}, {"MAINTAINERS": "github:"},
])
def test_incomplete_settings_stop_startup(monkeypatch, values):
    for name, value in (ENV | values).items():
        monkeypatch.setenv(name, value)
    with pytest.raises(ValueError):
        Settings.from_env()
