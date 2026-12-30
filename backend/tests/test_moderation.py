"""Hiding spam captures: who may do it, what it changes, and the public log."""

import psycopg
import pytest
from fastapi.testclient import TestClient

from config import Settings
from conftest import ORIGIN, TEST_SEED, make_photo, sign_in
from main import create_app

REASON = {"reason": " Synthetic spam "}


@pytest.fixture
def join(make_browser, sites):
    def _join(number, name="Synthetic person"):
        browser = make_browser()
        sites.profile = {"id": number, "login": f"user-{number}"}
        sign_in(browser)
        browser.headers.update(ORIGIN)
        if name:
            assert browser.put("/v1/me/name", json={"public_name": name}).status_code == 200
        return browser
    return _join


@pytest.fixture
def boss(join):
    return join(101, "Maintainer")


def act(browser, code, action="hide", body=REASON, **kw):
    return browser.post(f"/v1/captures/{code}/{action}", json=body, **kw)


def assert_refused(response, status, code):
    assert (response.status_code, response.json()["detail"]["code"]) == (status, code)


def test_a_hidden_capture_leaves_every_list_but_its_code_works(client, submit, boss):
    code = submit().json()["verification_code"]
    assert act(boss, code.lower()).json() == {"verification_code": code, "hidden": True}

    project = client.get("/v1/projects/SAMPLE-0001").json()
    assert (project["capture_count"], project["checked_count"]) == (0, 0)
    assert client.get("/v1/projects/SAMPLE-0001/captures").json() == {"total": 0, "checked": 0, "captures": []}
    with_photos = client.get("/v1/projects?has_photos=true").json()
    assert "SAMPLE-0001" not in [p["contract_id"] for p in with_photos["projects"]]
    capture = client.get(f"/v1/verify/{code}").json()["capture"]
    assert (capture["hidden"], capture["hidden_reason"]) == (True, "Synthetic spam")

    assert act(boss, code, "show").status_code == 200
    assert client.get("/v1/projects/SAMPLE-0001").json()["capture_count"] == 1
    capture = client.get(f"/v1/verify/{code}").json()["capture"]
    assert (capture["hidden"], capture["hidden_reason"]) == (False, None)


def test_a_hidden_capture_matches_no_photo_and_marks_no_duplicate(client, submit, boss):
    code = submit(photo=make_photo(1)).json()["verification_code"]
    act(boss, code)
    for photo in (make_photo(1), make_photo(1, quality=50)):
        found = client.post("/v1/verify/image", files={"image": ("p.jpg", photo, "image/jpeg")}).json()
        assert found["status"] == "UNLINKED_FORENSIC"
    assert submit(photo=make_photo(1)).json()["status"] is None


def test_a_hidden_capture_does_not_count_and_does_not_stop_others(client, submit, boss, db):
    def status():
        return client.get("/v1/projects/SAMPLE-0001").json()["consensus"]["status"]

    spam = submit(photo=make_photo(1), report="no_project").json()["verification_code"]
    submit(photo=make_photo(1), report="no_project")
    act(boss, spam)
    db.execute("UPDATE captures SET received_at = received_at - interval '1 day'")  # a status needs two days
    assert status() is None
    other = submit(report="no_project").json()["verification_code"]
    assert status() == "DISCREPANCY_FLAGGED"  # the copy counts, now that the first one is hidden
    act(boss, other)
    assert status() is None


def test_only_a_named_maintainer_on_our_own_page_can_hide(client, submit, join, db):
    code = submit().json()["verification_code"]
    assert_refused(act(client, code, headers=ORIGIN), 401, "sign_in_required")
    assert_refused(act(join(7), code), 403, "maintainer_required")
    nameless = join(101, name=None)
    assert_refused(act(nameless, code), 409, "name_required")
    assert_refused(act(nameless, code, headers={"Origin": "https://example.org"}), 403, "origin_invalid")
    for action in ("hide", "show"):
        assert_refused(act(client, code, action, headers=ORIGIN), 401, "sign_in_required")
    assert db.execute("SELECT count(*) FROM capture_reviews").fetchone() == (0,)


@pytest.mark.parametrize("reason", ["", "   ", "x" * 501, "a\0b"])
def test_a_reason_is_required(submit, boss, reason):
    code = submit().json()["verification_code"]
    assert act(boss, code, body={"reason": reason}).status_code == 422


def test_unknown_and_repeated(submit, boss):
    code = submit().json()["verification_code"]
    assert_refused(act(boss, "VT-0000-00"), 404, "capture_not_found")
    assert_refused(act(boss, "a%00b"), 404, "capture_not_found")
    assert_refused(act(boss, code, "show"), 409, "capture_state")
    act(boss, code)
    assert_refused(act(boss, code), 409, "capture_state")


def test_the_log_is_public_and_shows_no_account_id(client, submit, boss):
    code = submit().json()["verification_code"]
    act(boss, code)
    act(boss, code, "show", {"reason": "Hidden by mistake"})
    response = client.get("/v1/capture-log")
    reviews = response.json()["reviews"]
    assert [(r["verification_code"], r["hidden"], r["reason"]) for r in reviews] == [
        (code, False, "Hidden by mistake"), (code, True, "Synthetic spam")]
    assert reviews[0]["reviewed_by"] == {"name": "Maintainer", "provider": "GitHub", "name_is_username": False}
    assert "101" not in response.text
    assert client.get("/v1/capture-log?offset=1").json()["reviews"] == reviews[1:]


def test_a_slow_database_gives_a_clear_refusal(database_url, client, monkeypatch):
    """A lock held by someone else must end in an answer that the phone retries, not in an error."""
    monkeypatch.setattr("main.STATEMENT_TIMEOUT_S", 1)
    app = create_app(Settings(database_url=database_url, seed_file=TEST_SEED, rate_limits={}))
    with TestClient(app) as visitor, psycopg.connect(database_url) as other:
        other.execute("LOCK TABLE captures IN ACCESS EXCLUSIVE MODE")
        assert_refused(visitor.get("/v1/projects"), 503, "server_busy")
