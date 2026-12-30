"""Contributed exports: preview, review, undo and the public log. All exports are synthetic."""

import io
import json
import time
import zipfile
from concurrent.futures import ThreadPoolExecutor

import psycopg
import pytest

import store
import uploads
from conftest import ORIGIN, Device, sign_in
from test_import_dime import COMPONENT_HEADER, CONTRACT_HEADER, MAIN_HEADER, component, contract, project

NAMES = {"main-projects.csv": "Main Projects", "project-components.csv": "Components", "contracts.csv": "Contracts"}


def export(mains, components=(), contracts=(contract(),), date="1/1/2026", **replace):
    """An export ZIP. `main_text` and the like replace a whole file."""
    banner = f"Generated from the Project DIME website at {date}, 12:00:00 AM - Synthetic\n" if date else ""
    parts = zip(("main", "components", "contracts"), (MAIN_HEADER, COMPONENT_HEADER, CONTRACT_HEADER),
                (mains, components, contracts))
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for name, (key, header, rows) in zip(NAMES, parts):
            z.writestr(name, replace.get(f"{key}_text", banner + header + "".join(rows)))
    return out.getvalue()


def one(code="UP-1", title="Synthetic uploaded road", lat=15.5, **kw):
    return export([project(code, title)], [component(code, lat, 121.0, contract=f"C-{code}")],
                  [contract(f"C-{code}")], **kw)


@pytest.fixture
def join(make_browser, sites, db):
    """Signs in a person and gives them a public name. Account 101 is the maintainer."""
    def clean():
        db.execute("TRUNCATE uploads, captures, challenges CASCADE")
        db.execute("DELETE FROM projects WHERE contract_id LIKE 'UP-%'")

    def _join(number, name="Synthetic person"):
        browser = make_browser()
        sites.profile = {"id": number, "login": f"user-{number}"}
        sign_in(browser)
        browser.headers.update(ORIGIN)
        if name:
            assert browser.put("/v1/me/name", json={"public_name": name}).status_code == 200
        return browser

    clean()
    yield _join
    clean()


@pytest.fixture
def boss(join):
    return join(101, "Maintainer")


@pytest.fixture
def helper(join):
    return join(987654, "Helper")


def send(browser, data):
    return browser.post("/v1/uploads", files={"export": ("export.zip", data, "application/zip")})


def sent(browser, data) -> int:
    response = send(browser, data)
    assert response.status_code == 201, response.text
    return response.json()["id"]


def act(browser, number, action, revision=1, reason="Synthetic reason"):
    body = {"approve": {"revision": revision}, "reject": {"reason": reason}, "undo": None}[action]
    return browser.post(f"/v1/uploads/{number}/{action}", json=body)


def add(helper, boss, data) -> int:
    number = sent(helper, data)
    assert act(boss, number, "approve").status_code == 200
    return number


def code_of(response):
    return response.status_code, response.json()["detail"]["code"]


def stored(browser, code="UP-1"):
    response = browser.get(f"/v1/projects/{code}")
    return response.json() if response.status_code == 200 else None


def test_nothing_changes_before_approval(helper, boss, db):
    response = send(helper, one())
    body = response.json()
    assert response.status_code == 201
    assert (body["state"], body["added"], body["changed"], body["not_in_export"]) == ("PENDING", 1, 0, 2)
    assert body["uploaded_by"] == {"name": "Helper", "provider": "GitHub", "name_is_username": False}
    assert stored(helper) is None

    approved = act(boss, body["id"], "approve").json()
    assert (approved["state"], approved["self_reviewed"]) == ("APPROVED", False)
    assert approved["reviewed_by"]["name"] == "Maintainer"
    found = stored(helper)
    assert (found["name"], found["latitude"], found["source_retrieved"]) == ("Synthetic uploaded road", 15.5, "2026-01-01")
    assert stored(helper, "SAMPLE-0001"), "a project missing from the export stays"
    text = str(db.execute("SELECT to_jsonb(c) FROM upload_changes c").fetchall())
    assert "UP-1" in text and "Sample Builder" not in text


def test_a_change_shows_old_and_new_values(helper, boss):
    add(helper, boss, one())
    number = sent(helper, one(title="Synthetic renamed road", lat=15.6, date="1/2/2026"))
    (change,) = helper.get(f"/v1/uploads/{number}").json()["changes"]
    assert (change["added"], change["flags"]) == (False, ["pin_moved"])
    assert change["fields"] == {"latitude": [15.5, 15.6], "name": ["Synthetic uploaded road", "Synthetic renamed road"]}
    assert stored(helper)["latitude"] == 15.5


def test_identical_projects_are_skipped(helper, boss):
    add(helper, boss, one())
    assert code_of(send(helper, one(date="1/2/2026"))) == (409, "nothing_new")


@pytest.mark.parametrize("date,older", [("12/31/2025", True), ("1/1/2026", False)])
def test_an_older_export_is_flagged(helper, boss, date, older):
    add(helper, boss, one())
    number = sent(helper, one(title="Synthetic other title", date=date))
    (change,) = helper.get(f"/v1/uploads/{number}").json()["changes"]
    assert change["flags"] == (["older"] if older else [])


def test_a_shared_name_or_pin_is_flagged_not_refused(helper, boss):
    add(helper, boss, one())
    mains = [project("UP-2", "SYNTHETIC uploaded road"), project("UP-3", "Synthetic other")]
    components = [component("UP-2", 16.5, 121.0, contract="C-2"), component("UP-3", 15.5, 121.0, contract="C-3")]
    changes = helper.get(f"/v1/uploads/{sent(helper, export(mains, components))}").json()["changes"]
    assert {c["contract_id"]: (c["flags"], c["related"]) for c in changes} == {
        "UP-2": (["same_name"], ["UP-1"]), "UP-3": (["same_pin"], ["UP-1"]),
    }


def crowd(first, count):
    codes = [f"UP-{i}" for i in range(first, first + count)]
    return export([project(c, f"Synthetic {c}") for c in codes],
                  [component(c, 15.5 + int(c[3:]) * 0.0001, 121.0, contract=f"C-{c}") for c in codes])


@pytest.mark.parametrize("already,note", [(2, None), (3, "doubtful")])
def test_crowded_pins_count_projects_that_are_already_here(helper, boss, already, note):
    add(helper, boss, crowd(0, already))
    number = sent(helper, crowd(already, 1))
    assert helper.get(f"/v1/uploads/{number}").json()["changes"][0]["new"]["location_note"] == note


def test_a_doubtful_pin_that_returns_in_a_partial_export_is_flagged(helper, boss):
    add(helper, boss, crowd(0, 4))
    assert stored(helper, "UP-0")["location_note"] == "doubtful"
    number = sent(helper, crowd(0, 1))
    assert helper.get(f"/v1/uploads/{number}").json()["changes"][0]["flags"] == ["pin_moved", "was_doubtful"]


# Who may do what

def test_a_visitor_can_do_nothing(make_browser, join):
    visitor = make_browser()
    visitor.headers.update(ORIGIN)
    responses = [send(visitor, one()), visitor.get("/v1/uploads"), visitor.get("/v1/uploads/1"),
                 *(act(visitor, 1, a) for a in ("approve", "reject", "undo"))]
    assert {code_of(r) for r in responses} == {(401, "sign_in_required")}


def test_a_contributor_cannot_review(helper, boss):
    number = sent(helper, one())
    for action in ("approve", "reject", "undo"):
        assert code_of(act(helper, number, action)) == (403, "maintainer_required")
    assert stored(helper) is None


def test_an_upload_is_private_until_approved(helper, boss, join):
    other, number = join(303, "Other"), sent(helper, one())
    assert code_of(other.get(f"/v1/uploads/{number}")) == (404, "upload_not_found")
    assert other.get("/v1/uploads").json() == {"uploads": []}
    assert [u["id"] for u in boss.get("/v1/uploads").json()["uploads"]] == [number]
    assert other.get("/v1/upload-log").json() == {"uploads": []}
    assert code_of(other.get(f"/v1/upload-log/{number}")) == (404, "upload_not_found")


def test_other_sites_cannot_upload_or_review(helper, boss):
    number = sent(helper, one())
    boss.headers["Origin"] = "https://example.org"
    for response in (send(boss, one("UP-2")), *(act(boss, number, a) for a in ("approve", "reject", "undo"))):
        assert code_of(response) == (403, "origin_invalid")


def test_a_public_name_is_needed(join):
    assert code_of(send(join(404, None), one())) == (409, "name_required")


def test_limits_per_person(helper, boss, db, monkeypatch):
    monkeypatch.setattr(uploads, "MAX_PENDING", 2)
    monkeypatch.setattr(uploads, "MAX_PER_DAY", 3)
    first, _ = sent(helper, one("UP-1")), sent(helper, one("UP-2"))
    assert code_of(send(helper, one("UP-3"))) == (429, "too_many_pending")
    sent(boss, one("UP-3"))  # another person's limit
    act(boss, first, "reject")
    second = sent(helper, one("UP-4"))
    act(boss, second, "reject")
    assert code_of(send(helper, one("UP-5"))) == (429, "too_many_uploads")
    db.execute("UPDATE uploads SET uploaded_at = now() - interval '1 day 1 second'")
    sent(helper, one("UP-5"))


def test_refused_files_count_toward_the_hourly_limit(helper, boss, monkeypatch):
    monkeypatch.setattr(uploads, "MAX_TRIES_PER_HOUR", 2)
    for _ in range(2):
        assert code_of(send(helper, b"not a ZIP")) == (422, "export_invalid")
    assert code_of(send(helper, one())) == (429, "too_many_tries")
    sent(boss, one("UP-2"))  # another person's limit
    monkeypatch.setattr(uploads, "HOUR_S", 0)  # as if the hour had passed
    sent(helper, one())


# Review

def test_reject_keeps_projects_and_gives_the_reason(helper, boss):
    number = sent(helper, one())
    for reason in (" ", "a\0b"):
        assert act(boss, number, "reject", reason=reason).status_code == 422
    assert act(boss, number, "reject", reason="Not a DIME export").status_code == 200
    mine = helper.get(f"/v1/uploads/{number}").json()
    assert (mine["state"], mine["review_reason"]) == ("REJECTED", "Not a DIME export")
    assert stored(helper) is None
    assert code_of(act(boss, number, "approve")) == (409, "upload_state")
    assert boss.get("/v1/upload-log").json() == {"uploads": []}


@pytest.mark.parametrize("age,kept", [("29 days 23 hours", True), ("30 days 1 minute", False)])
def test_rejected_uploads_are_deleted_after_30_days(helper, boss, db, age, kept):
    number = sent(helper, one())
    act(boss, number, "reject")
    db.execute("UPDATE uploads SET reviewed_at = now() - %s::interval", (age,))
    sent(helper, one("UP-2"))
    assert (helper.get(f"/v1/uploads/{number}").status_code == 200) is kept


def test_an_outdated_preview_is_made_again_and_needs_a_new_review(helper, boss):
    late = sent(helper, one(title="Synthetic late title"))
    add(helper, boss, one(title="Synthetic first title", date="1/2/2026"))
    assert code_of(act(boss, late, "approve")) == (409, "preview_outdated")
    assert stored(helper)["name"] == "Synthetic first title"

    preview = boss.get(f"/v1/uploads/{late}").json()
    assert (preview["revision"], preview["added"], preview["changed"]) == (2, 0, 1)
    assert preview["changes"][0]["fields"]["name"] == ["Synthetic first title", "Synthetic late title"]
    assert preview["changes"][0]["flags"] == ["older"]
    assert code_of(act(boss, late, "approve", revision=1)) == (409, "preview_outdated")
    assert act(boss, late, "approve", revision=2).status_code == 200
    assert stored(helper)["name"] == "Synthetic late title"


def with_contract(code, contract_id):
    return export([project(code, f"Synthetic {code}")], [component(code, 15.5, 121.0, contract=contract_id)],
                  [contract(contract_id)])


@pytest.mark.parametrize("second", [
    with_contract("UP-2", "UP-1"),  # its contract ID is the first one's project code
    with_contract("C-FIRST", "C-2"),  # its project code is the first one's contract ID
    with_contract("up-1", "C-2"),  # the same project code in another case
])
def test_ids_that_conflict_since_the_upload_are_refused(helper, boss, second):
    first, late = sent(helper, with_contract("UP-1", "C-FIRST")), sent(helper, second)
    assert act(boss, first, "approve").status_code == 200
    assert code_of(act(boss, late, "approve")) == (409, "id_conflict")
    preview = boss.get(f"/v1/uploads/{late}").json()
    assert (preview["state"], preview["revision"]) == ("PENDING", 1)
    assert stored(helper, preview["changes"][0]["contract_id"]) is None
    assert act(boss, late, "reject").status_code == 200


def test_two_approvals_at_once_apply_once(helper, boss):
    number = sent(helper, one())
    with ThreadPoolExecutor(2) as threads:
        results = list(threads.map(lambda _: act(boss, number, "approve").status_code, range(2)))
    assert sorted(results) == [200, 409]


def test_an_approval_that_fails_partway_changes_nothing(helper, boss, db):
    number = sent(helper, export([project("UP-1"), project("UP-2", "Synthetic two")]))
    db.execute("""UPDATE upload_changes SET new_values = jsonb_set(new_values, '{geofence_m}', '-1')
                  WHERE contract_id = 'UP-2'""")
    with pytest.raises(psycopg.errors.CheckViolation):
        act(boss, number, "approve")
    assert stored(helper) is None
    assert boss.get(f"/v1/uploads/{number}").json()["state"] == "PENDING"


def test_a_maintainer_may_approve_their_own_upload_and_the_log_says_so(boss):
    number = sent(boss, one())
    assert act(boss, number, "approve").json()["self_reviewed"] is True
    assert boss.get("/v1/upload-log").json()["uploads"][0]["self_reviewed"] is True


# Undo

def test_undo_restores_and_removes(helper, boss):
    add(helper, boss, one())
    before = stored(helper)
    mains = [project("UP-1", "Synthetic changed"), project("UP-2", "Synthetic two")]
    number = add(helper, boss, export(mains, [component("UP-1", 15.7, 121.0, contract="C-UP-1")], date="1/2/2026"))
    assert stored(helper)["latitude"] == 15.7 and stored(helper, "UP-2")

    undone = act(boss, number, "undo").json()
    assert (undone["state"], undone["kept"], undone["undone_by"]["name"]) == ("UNDONE", [], "Maintainer")
    assert stored(helper) == before and stored(helper, "UP-2") is None
    assert code_of(act(boss, number, "undo")) == (409, "upload_state")


def test_undo_keeps_an_added_project_with_captures(helper, boss, client, submit):
    number = add(helper, boss, export([project("UP-1"), project("UP-2", "Synthetic two")]))
    assert submit(contract_id="UP-1").status_code == 201
    client.post("/v1/captures/challenge", json={"device_id_hash": Device().id_hash, "contract_id": "UP-2"})
    assert act(boss, number, "undo").json()["kept"] == ["UP-1"]
    assert stored(helper) and stored(helper, "UP-2") is None


def test_undo_is_refused_when_an_old_id_is_taken(helper, boss):
    add(helper, boss, with_contract("UP-1", "UP-OLD"))
    number = add(helper, boss, with_contract("UP-1", "C-NEW"))
    later = add(helper, boss, with_contract("UP-OLD", "C-2"))
    assert code_of(act(boss, number, "undo")) == (409, "id_conflict")
    assert stored(helper)["source_contract_id"] == "C-NEW"
    assert boss.get(f"/v1/uploads/{number}").json()["state"] == "APPROVED"
    assert act(boss, later, "undo").status_code == 200
    assert act(boss, number, "undo").status_code == 200
    assert stored(helper)["source_contract_id"] == "UP-OLD"


def test_undo_is_refused_after_a_later_change(helper, boss):
    first = add(helper, boss, one())
    second = add(helper, boss, one(title="Synthetic later title", date="1/2/2026"))
    assert code_of(act(boss, first, "undo")) == (409, "changed_since")
    assert act(boss, second, "undo").status_code == 200
    assert act(boss, first, "undo").status_code == 200


# The public log

def test_the_log_names_people_projects_and_fields_only(helper, boss, make_browser):
    add(helper, boss, one())
    number = add(helper, boss, one(title="Synthetic later title", date="1/2/2026"))
    visitor = make_browser()
    listed = visitor.get("/v1/upload-log").json()["uploads"]
    assert [u["id"] for u in listed] == [number, listed[1]["id"]]
    assert (listed[0]["uploaded_by"]["name"], listed[0]["reviewed_by"]["name"]) == ("Helper", "Maintainer")
    entry = visitor.get(f"/v1/upload-log/{number}").json()
    assert entry["changes"] == [{"contract_id": "UP-1", "added": False, "withdrawn": False, "fields": ["name"]}]
    for private in ("987654", "Sample Builder"):
        assert private not in json.dumps({k: v for k, v in entry.items() if k != "file_sha256"})

    helper.put("/v1/me/name", json={"public_name": None})
    assert visitor.get("/v1/upload-log").json()["uploads"][0]["uploaded_by"]["name"] is None


# Files that are refused

def test_a_repeated_file(helper, boss, join):
    data = one()  # built once, because a ZIP holds the time it was made
    number = sent(helper, data)
    assert code_of(send(join(303, "Other"), data)) == (409, "export_repeated")
    act(boss, number, "reject")
    sent(helper, data)


BIG_TITLE = MAIN_HEADER + project("UP-1", "x" * 100_000) * 500  # 50 MB, and small once packed


@pytest.mark.parametrize("data,message", [
    (b"not a zip", "could not be read"),
    (one()[:200], "could not be read"),
    (one(date=None), "no date"),
    (one(date="1/1/2099"), "future"),
    (one(date="13/45/2026"), "could not be read"),
    (one(contracts_text="Contract ID\nC-1\n"), "contracts.csv lacks the column"),
    (one(main_text=b"\xff\xfe\x00"), "could not be read"),
    (one(main_text=BIG_TITLE), "too large once unpacked"),
    (one("UP 1"), "characters"),
    (export([project("UP-1")], [component("UP-1", 15.5, 121.0, contract="C" * 65)]), "too long"),
    (export([project("UP-1", "x" * 2001)]), "more than 2,000 characters"),
    (one(main_text=",".join(f"c{i}" for i in range(101)) + "\n"), "more than 100 columns"),
    (export([project("UP-1")], [component("UP-1", 15.5, 121.0)], [contract(cost="1000000000000.01")]), "cost is larger"),
    (one("sample-0001"), "upper and lower case"),
    (one("26XX0001"), "both a project code and a contract ID"),
    (export([project("UP-1", "a\x00b")]), "NUL"),
    (export([project("UP-1", "")]), "no usable projects"),
])
def test_unusable_exports(helper, data, message):
    response = send(helper, data)
    assert code_of(response) == (422, "export_invalid")
    assert message in response.json()["detail"]["message"]


def test_missing_files_in_the_zip(helper):
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as z:
        z.writestr("main-projects.csv", MAIN_HEADER)
    assert "project-components.csv, contracts.csv" in send(helper, out.getvalue()).json()["detail"]["message"]


@pytest.mark.parametrize("limit,status", [(2, 201), (1, 422)])
def test_row_limit(helper, monkeypatch, limit, status):
    monkeypatch.setattr(uploads, "MAX_ROWS", limit)
    assert send(helper, export([project("UP-1"), project("UP-2", "Synthetic two")])).status_code == status


@pytest.mark.parametrize("extra,status", [(0, 201), (-1, 413)])
def test_file_size_limit(helper, monkeypatch, extra, status):
    data = one()
    monkeypatch.setattr(uploads, "MAX_FILE_BYTES", len(data) + extra)
    assert send(helper, data).status_code == status


def test_records_read_back_as_they_were_saved(client, db):
    """Approval and undo compare whole records, so a value that reads back differently would block them."""
    record = {**store.SEED_DEFAULTS, "contract_id": "UP-9", "name": "Synthetic", "agency": "SAMPLE",
              "latitude": 14.1234567, "longitude": 120.7654321, "geofence_m": 334.0, "source_url": "https://example.org",
              "contract_cost": 11394259.43, "target_start": "2026-01-02", "cities": ["B", "A"]}
    with db.transaction(force_rollback=True), db.cursor(row_factory=psycopg.rows.dict_row):
        store.save_projects(db, [record])
        db.row_factory = psycopg.rows.dict_row
        try:
            assert store.get_project_records(db, ["UP-9"]) == [record]
        finally:
            db.row_factory = psycopg.rows.tuple_row


# Exports made to overload the server or mislead a maintainer

def test_a_full_size_export_of_equal_names_and_crowded_pins_is_quick(helper):
    """Each of these took minutes or gigabytes before it was bounded."""
    count = 4000
    codes = [f"UP-{i}" for i in range(count)]
    # 199 pins in each spot of about 110 m, all of one contract
    pins = [component(c, 14 + (i // 199) * 0.001 + 0.0005, 121.0005, contract="C-1") for i, c in enumerate(codes)]
    started = time.monotonic()
    body = send(helper, export([project(c) for c in codes], pins)).json()
    assert body["added"] == count
    assert time.monotonic() - started < 15
    changes = helper.get(f"/v1/uploads/{body['id']}").json()["changes"]
    assert max(len(c["related"]) for c in changes) == 20


@pytest.mark.parametrize("extra,status", [(0, 201), (-1, 422)])
def test_total_text_limit(helper, monkeypatch, extra, status):
    projects, _ = uploads.read_upload(io.BytesIO(one()), [])
    size = sum(len(json.dumps(p, ensure_ascii=False)) for p in projects)
    monkeypatch.setattr(uploads, "MAX_PREVIEW_CHARS", size + extra)
    assert send(helper, one()).status_code == status


def test_a_wider_area_is_flagged_even_when_the_pin_stays(helper, boss, submit):
    add(helper, boss, one())
    parts = [component("UP-1", lat, 121.0, contract="C-UP-1", suffix=s) for lat, s in ((15.495, "A"), (15.505, "B"))]
    wider = export([project("UP-1", "Synthetic uploaded road")], parts, [contract("C-UP-1")], date="1/2/2026")
    flags = lambda number: boss.get(f"/v1/uploads/{number}").json()["changes"][0]["flags"]
    number = sent(helper, wider)
    assert flags(number) == ["area_changed"]
    act(boss, number, "reject")
    submit(contract_id="UP-1")
    assert flags(sent(helper, wider)) == ["has_photos", "area_changed"]


def test_a_contract_id_that_moves_or_is_shared_is_flagged(helper, boss):
    def owned(date, **owners):
        return export([project(c.replace("_", "-"), f"Synthetic {c}") for c in owners],
                      [component(c.replace("_", "-"), 15.5 + i / 10, 121.0, contract=k) for i, (c, k) in enumerate(owners.items())],
                      date=date)
    add(helper, boss, owned("1/1/2026", UP_1="C-1", UP_2="C-2"))
    number = sent(helper, owned("1/2/2026", UP_1="C-3", UP_2="C-1", UP_3="C-4"))
    found = {c["contract_id"]: c["flags"] for c in helper.get(f"/v1/uploads/{number}").json()["changes"]}
    assert found == {"UP-1": ["contract_changed"], "UP-2": ["contract_changed", "contract_shared"], "UP-3": []}


@pytest.mark.parametrize("cost,kept", [("1234567890.1234567", 1234567890.12), ("999999999999.99", 999999999999.99)])
def test_any_accepted_cost_can_be_undone(helper, boss, cost, kept):
    number = add(helper, boss, export([project("UP-1")], [component("UP-1", 15.5, 121.0)], [contract(cost=cost)]))
    assert float(stored(helper)["contract_cost"]) == kept
    assert act(boss, number, "undo").status_code == 200


def test_values_that_do_not_read_back_the_same_are_not_applied(helper, boss, db):
    number = sent(helper, one())
    db.execute("UPDATE upload_changes SET new_values = jsonb_set(new_values, '{contract_cost}', '1234567890.1234567')")
    assert code_of(act(boss, number, "approve")) == (409, "not_storable")
    assert stored(helper) is None


def test_invisible_characters_are_removed(helper):
    number = sent(helper, one(title="Synthetic\u202e daor\u200b"))
    assert helper.get(f"/v1/uploads/{number}").json()["changes"][0]["name"] == "Synthetic daor"


# Withdrawn projects

@pytest.fixture
def withdrawn(helper, boss, submit):
    """UP-1, added by an upload that was undone after someone sent a photo. Returns the photo's code."""
    number = add(helper, boss, one())
    taken = submit(contract_id="UP-1").json()["verification_code"]
    assert act(boss, number, "undo").json()["kept"] == ["UP-1"]
    return number, taken


def test_a_withdrawn_project_is_in_no_list(withdrawn, client):
    area = {"west": 120, "south": 15, "east": 122, "north": 16}
    assert client.get("/v1/projects", params={"q": "uploaded"}).json()["total"] == 0
    assert client.get("/v1/projects", params={"id": "UP-1"}).json()["total"] == 0
    assert client.get("/v1/projects", params=area).json()["total"] == 0
    assert client.get("/v1/projects").json()["total"] == 2
    shown = client.get("/v1/project-map", params={**area, "zoom": 16}).json()
    assert (shown["total"], shown["pins"]) == (0, [])
    assert sum(r["count"] for r in client.get("/v1/project-filters").json()["regions"]) == 2


def test_a_withdrawn_project_can_still_be_reached_from_its_photo(withdrawn, client):
    capture = client.get(f"/v1/verify/{withdrawn[1]}").json()["capture"]
    assert (capture["contract_id"], capture["project_withdrawn"], capture["claimed_latitude"]) == ("UP-1", True, None)
    found = stored(client)
    assert (found["withdrawn"], found["latitude"], found["consensus"]["status"]) == (True, None, None)
    assert stored(client, "SAMPLE-0001")["withdrawn"] is False


@pytest.mark.parametrize("either_id", ["UP-1", "C-UP-1"])
def test_a_withdrawn_project_takes_no_new_photos(withdrawn, client, submit, either_id):
    asked = client.post("/v1/captures/challenge", json={"device_id_hash": Device().id_hash, "contract_id": either_id})
    assert code_of(asked) == (404, "project_not_found")
    assert code_of(submit(contract_id=either_id, offline=True)) == (404, "project_not_found")


def test_the_log_says_which_projects_were_withdrawn(withdrawn, client):
    (change,) = client.get(f"/v1/upload-log/{withdrawn[0]}").json()["changes"]
    assert change == {"contract_id": "UP-1", "added": True, "withdrawn": True, "fields": []}


def test_a_later_upload_can_bring_a_project_back_after_review(withdrawn, helper, boss, client):
    number = sent(helper, one(date="1/2/2026"))
    (change,) = boss.get(f"/v1/uploads/{number}").json()["changes"]
    assert (change["added"], change["flags"]) == (True, ["has_photos"])
    assert act(boss, number, "approve").status_code == 200
    assert (stored(client)["withdrawn"], stored(client)["latitude"]) == (False, 15.5)
    assert client.get("/v1/projects", params={"q": "uploaded"}).json()["total"] == 1
    assert act(boss, number, "undo").json()["kept"] == ["UP-1"]
    assert stored(client)["withdrawn"] is True


def test_a_withdrawn_project_frees_its_contract_id(withdrawn, helper):
    changes = helper.get(f"/v1/uploads/{sent(helper, export([project('UP-2', 'Synthetic two')], [component('UP-2', 16.5, 121.0, contract='C-UP-1')]))}").json()["changes"]
    assert changes[0]["flags"] == []
