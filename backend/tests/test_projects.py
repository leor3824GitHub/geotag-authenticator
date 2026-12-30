import pytest
from conftest import Device, make_photo

FLOOD, ROAD = "SAMPLE-0001", "SAMPLE-0002"
FLOOD_CONTRACT = "26XX0001"


def ids(response):
    assert response.status_code == 200
    return [project["contract_id"] for project in response.json()["projects"]]


@pytest.mark.parametrize("q, expected", [
    ("", [ROAD, FLOOD]),  # by name
    ("sample-0001", [FLOOD]),
    ("26xx00", [FLOOD]),
    ("ROAD market", [ROAD]),  # any case and order
    ("road flood", []),  # every word must match
    ("%", []),
    ("_", []),
    ("\\", []),
    ("\0", [ROAD, FLOOD]),
])
def test_search_matches_words_literally(client, q, expected):
    response = client.get("/v1/projects", params={"q": q})
    assert ids(response) == expected
    assert response.json()["total"] == len(expected)


def test_total_counts_matches_beyond_the_limit(client):
    response = client.get("/v1/projects", params={"limit": 1})
    assert len(ids(response)) == 1
    assert response.json()["total"] == 2


@pytest.mark.parametrize("lat, lon, expected", [
    (14.5, 120.8, [FLOOD, ROAD]),
    (14.52, 120.82, [ROAD, FLOOD]),
])
def test_location_sorts_nearest_first(client, lat, lon, expected):
    assert ids(client.get("/v1/projects", params={"lat": lat, "lon": lon})) == expected


def test_capture_count(client, submit):
    assert submit(contract_id=FLOOD).status_code == 201
    counts = {p["contract_id"]: p["capture_count"] for p in client.get("/v1/projects").json()["projects"]}
    assert counts == {FLOOD: 1, ROAD: 0}


@pytest.mark.parametrize("params", [{"lat": 14.5}, {"lon": 120.8}])
def test_half_a_location_is_refused(client, params):
    response = client.get("/v1/projects", params=params)
    assert response.status_code == 422
    assert response.json()["detail"]["code"] == "location_incomplete"


@pytest.mark.parametrize("params, status", [
    ({"limit": 0}, 422), ({"limit": 1}, 200), ({"limit": 100}, 200), ({"limit": 101}, 422),
    ({"q": "x" * 100}, 200), ({"q": "x" * 101}, 422),
    ({"lat": 90, "lon": 180}, 200), ({"lat": 90.1, "lon": 0}, 422), ({"lat": 0, "lon": 180.1}, 422),
])
def test_limits(client, params, status):
    assert client.get("/v1/projects", params=params).status_code == status


def test_source_attribution_is_returned_and_optional(client, submit):
    flood, road = client.get(f"/v1/projects/{FLOOD}").json(), client.get(f"/v1/projects/{ROAD}").json()
    assert (flood["source_name"], flood["source_retrieved"]) == ("Synthetic test source", "2026-01-15")
    assert (road["source_name"], road["source_retrieved"]) == (None, None)
    listed = {p["contract_id"]: p["source_name"] for p in client.get("/v1/projects").json()["projects"]}
    assert listed == {FLOOD: "Synthetic test source", ROAD: None}

    capture = submit(contract_id=FLOOD).json()["capture"]
    assert (capture["source_name"], capture["source_retrieved"]) == ("Synthetic test source", "2026-01-15")


# Project codes and contract IDs

@pytest.fixture
def shared_contract(client, db):
    db.execute("UPDATE projects SET source_contract_id = %s WHERE contract_id = %s", (FLOOD_CONTRACT, ROAD))
    yield
    db.execute("UPDATE projects SET source_contract_id = NULL WHERE contract_id = %s", (ROAD,))


@pytest.mark.parametrize("either_id, expected", [
    (FLOOD, [FLOOD]), ("sample-0001", [FLOOD]), (FLOOD_CONTRACT, [FLOOD]), ("26xx0001", [FLOOD]),
    ("26XX000", []), ("NOPE", []),
])
def test_lookup_by_either_id(client, either_id, expected):
    assert ids(client.get("/v1/projects", params={"id": either_id})) == expected


def test_lookup_lists_every_project_of_a_shared_contract(client, shared_contract):
    assert ids(client.get("/v1/projects", params={"id": FLOOD_CONTRACT})) == [ROAD, FLOOD]
    assert ids(client.get("/v1/projects", params={"id": FLOOD})) == [FLOOD]


def test_malformed_id_is_refused(client):
    assert client.get("/v1/projects", params={"id": "a b"}).status_code == 422


def test_responses_name_the_contract(client, submit):
    assert client.get(f"/v1/projects/{FLOOD}").json()["source_contract_id"] == FLOOD_CONTRACT
    assert client.get(f"/v1/projects/{ROAD}").json()["source_contract_id"] is None
    assert submit(contract_id=FLOOD).json()["capture"]["source_contract_id"] == FLOOD_CONTRACT


# Source details, and projects without a pin

def test_contract_details_are_on_the_project_page_only(client):
    project = client.get(f"/v1/projects/{FLOOD}").json()
    assert (project["contract_cost"], project["contract_status"], project["status_as_of"]) == (
        1234567.89, "Ongoing", "2026-01-10")
    assert (project["cities"], project["target_end"]) == (["SAMPLE TOWN"], "2026-06-30")
    assert client.get(f"/v1/projects/{ROAD}").json()["contract_cost"] is None  # optional in seed files
    for listed in client.get("/v1/projects").json()["projects"]:
        assert not {"contract_cost", "contract_status"} & set(listed)
    assert "contractor" not in project


def test_project_page_lists_the_others_on_its_contract(client, shared_contract):
    others = client.get(f"/v1/projects/{FLOOD}").json()["shares_contract_with"]
    assert [p["contract_id"] for p in others] == [ROAD]


def test_projects_without_a_contract_id_share_nothing(client):
    assert client.get(f"/v1/projects/{ROAD}").json()["shares_contract_with"] == []


@pytest.fixture
def no_pin(client, db):
    row = db.execute("SELECT location::text FROM projects WHERE contract_id = %s", (FLOOD,)).fetchone()
    db.execute("UPDATE projects SET location = NULL, location_note = 'no_coordinates' WHERE contract_id = %s", (FLOOD,))
    yield
    db.execute("UPDATE projects SET location = %s::geography, location_note = NULL WHERE contract_id = %s", (*row, FLOOD))


def test_project_without_a_pin_is_listed_last_by_distance(client, no_pin):
    found = client.get("/v1/projects", params={"lat": 14.5, "lon": 120.8})
    assert ids(found) == [ROAD, FLOOD]
    assert (found.json()["projects"][1]["latitude"], found.json()["projects"][1]["location_note"]) == (
        None, "no_coordinates")


@pytest.mark.parametrize("report, status", [("matches_claim", "CORROBORATED"), ("no_project", "DISCREPANCY_FLAGGED")])
def test_captures_without_a_pin_are_stored_but_never_count(client, submit, db, request, report, status):
    for _ in range(3):
        assert submit(Device(), contract_id=FLOOD, report=report).status_code == 201
    db.execute("UPDATE captures SET received_at = received_at - interval '2 days' WHERE id = (SELECT min(id) FROM captures)")
    assert client.get(f"/v1/projects/{FLOOD}").json()["consensus"]["status"] == status  # with a pin, they count
    request.getfixturevalue("no_pin")
    project = client.get(f"/v1/projects/{FLOOD}").json()
    assert (project["capture_count"], project["consensus"]["status"]) == (3, None)
    capture = submit(contract_id=FLOOD).json()["capture"]
    assert (capture["within_geofence"], capture["distance_m"], capture["claimed_latitude"]) == (None, None, None)


# A project's captures

def captures_of(client, contract_id="SAMPLE-0001", **params):
    response = client.get(f"/v1/projects/{contract_id}/captures", params=params)
    assert response.status_code == 200, response.text
    return response.json()


def test_captures_show_the_day_and_cautions_only(client, submit, db):
    code = submit(report="no_project").json()["verification_code"]
    db.execute("UPDATE captures SET captured_at = '2026-01-05 16:30+00'")  # already the 6th in Manila
    assert captures_of(client) == {"total": 1, "checked": 1, "captures": [{
        "verification_code": code, "captured_on": "2026-01-06", "capture_mode": "ONLINE",
        "attestation_status": "PASS", "is_mock_location": False, "is_duplicate": False, "within_geofence": True,
    }]}


def test_captures_carry_each_caution(client, submit, attestor):
    photo = make_photo(7)
    submit(photo=photo)
    attestor.status = "UNAVAILABLE"
    code = submit(photo=photo, offline=True, is_mock_location=True, lat_e7=146_000_000).json()["verification_code"]
    capture = next(c for c in captures_of(client)["captures"] if c["verification_code"] == code)
    assert (capture["capture_mode"], capture["attestation_status"]) == ("OFFLINE", "UNAVAILABLE")
    assert (capture["is_mock_location"], capture["is_duplicate"], capture["within_geofence"]) == (True, True, False)


def test_capture_pages_are_newest_first_and_do_not_overlap(client, submit, db):
    codes = [submit().json()["verification_code"] for _ in range(5)]
    for i, code in enumerate(codes):  # days 1, 1, 2, 2, 3
        db.execute("UPDATE captures SET captured_at = %s WHERE verification_code = %s", (f"2026-01-0{i // 2 + 1} 04:00+00", code))
    listed = [c for offset in (0, 2, 4) for c in captures_of(client, limit=2, offset=offset)["captures"]]
    assert sorted(c["verification_code"] for c in listed) == sorted(codes)
    assert [c["captured_on"][-1] for c in listed] == list("32211")


def test_captures_from_checked_phones_come_first_and_are_counted_apart(client, submit, db, attestor):
    old = submit().json()["verification_code"]
    db.execute("UPDATE captures SET captured_at = '2026-01-05 04:00+00'")
    attestor.status = "UNAVAILABLE"
    new = submit().json()["verification_code"]
    listed = captures_of(client)
    assert [c["verification_code"] for c in listed["captures"]] == [old, new]
    project = client.get("/v1/projects/SAMPLE-0001").json()
    assert (listed["total"], listed["checked"]) == (project["capture_count"], project["checked_count"]) == (2, 1)


def test_captures_of_other_projects_and_unknown_projects(client, submit):
    submit()
    assert captures_of(client, "SAMPLE-0002") == {"total": 0, "checked": 0, "captures": []}
    response = client.get("/v1/projects/NOPE/captures")
    assert (response.status_code, response.json()["detail"]["code"]) == (404, "project_not_found")
