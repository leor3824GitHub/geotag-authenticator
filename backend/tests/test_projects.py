import pytest

FLOOD, ROAD = "SAMPLE-0001", "SAMPLE-0002"


def ids(response):
    assert response.status_code == 200
    return [project["contract_id"] for project in response.json()["projects"]]


@pytest.mark.parametrize("q, expected", [
    ("", [ROAD, FLOOD]),  # by name
    ("sample-0001", [FLOOD]),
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
