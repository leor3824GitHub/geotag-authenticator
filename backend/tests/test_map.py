"""The project map, its filters and paging, on synthetic projects."""

import random

import psycopg
import pytest

import store

COUNTRY = {"west": 116, "south": 4, "east": 128, "north": 22}


@pytest.fixture(scope="module")
def grid_projects(app_client, database_url):
    """200 scattered projects, one on a cell corner, three at one point and two without a location."""
    rng = random.Random(1)
    points = [(rng.uniform(118, 126), rng.uniform(6, 18)) for _ in range(200)]
    points += [(123.75, 11.25)]  # a corner of the grid at every zoom from 5 on: 360 / 2**5 / 4 = 2.8125
    points += [(121.0, 14.0)] * 3 + [(None, None)] * 2
    regions, cities = ["North", "South", None], [["A"], ["A", "B"], []]
    with psycopg.connect(database_url) as conn, conn.cursor() as cur:
        cur.executemany(
            """
            INSERT INTO projects (contract_id, name, agency, location, geofence_m, source_url,
                                  region, province, cities, infra_types, contract_status)
            VALUES (%s, %s, 'GRID', ST_Point(%s::float8, %s::float8, 4326)::geography, 100, 'https://example.org',
                    %s, 'P', %s, %s, 'Ongoing')
            """,
            [(f"GRID-{i:03}", f"Grid {i % 7}", lon, lat, regions[i % 3], cities[i % 3], ["Roads"])
             for i, (lon, lat) in enumerate(points)],
        )
    yield
    with psycopg.connect(database_url) as conn:
        conn.execute("TRUNCATE captures, challenges CASCADE")
        conn.execute("DELETE FROM projects WHERE contract_id LIKE 'GRID-%'")


@pytest.fixture
def grid(client, grid_projects):
    """The projects, with no captures."""


@pytest.fixture
def one_moved(grid, db):
    """One of the three projects at a single point, moved about a metre away."""
    move = "UPDATE projects SET location = ST_Point(%s, %s, 4326)::geography WHERE contract_id = 'GRID-203'"
    db.execute(move, (121.00001, 14.00001))
    yield
    db.execute(move, (121.0, 14.0))


def get_map(client, zoom=5, area=COUNTRY, **filters):
    response = client.get("/v1/project-map", params={**area, "zoom": zoom, "q": "GRID", **filters})
    assert response.status_code == 200, response.text
    return response.json()


def counted(found):
    return sum(c["count"] for c in found["clusters"]) + sum(len(p["projects"]) for p in found["pins"])


@pytest.mark.parametrize("zoom", [0, 3, 5, 6, 8, 12, 15, 16, 19])
def test_counts_add_up_at_every_zoom(client, grid, zoom):
    found = get_map(client, zoom)
    assert counted(found) == found["total"] == 204
    assert found["unlocated"] == 2


def test_clusters_stay_put_while_the_map_moves(client, grid):
    def clusters(west):
        found = get_map(client, 7, {"west": west, "south": 6, "east": west + 5, "north": 16})
        return {(c["latitude"], c["longitude"]): c["count"] for c in found["clusters"]}

    before, after = clusters(119.0), clusters(119.3)
    shared = before.keys() & after.keys()
    assert len(shared) > 5
    assert all(before[k] == after[k] for k in shared)
    # Any cluster well inside both areas appears in both.
    inside = {k for k in before.keys() | after.keys() if 120 < k[1] < 123}
    assert inside <= shared


def test_areas_that_meet_count_a_project_on_the_edge_once(client, grid):
    west, east = {**COUNTRY, "east": 123.75}, {**COUNTRY, "west": 123.75}
    left, right = get_map(client, 7, west), get_map(client, 7, east)
    assert left["total"] + right["total"] == 204
    codes = [p["contract_id"] for side in (left, right) for pin in side["pins"] for p in pin["projects"]]
    assert len(codes) == len(set(codes))


@pytest.mark.parametrize("zoom", [15, 16, 19])
def test_projects_at_one_point_share_a_pin(client, grid, zoom):
    around = {"west": 120.99, "south": 13.99, "east": 121.01, "north": 14.01}
    pins = [pin for pin in get_map(client, zoom, around)["pins"] if len(pin["projects"]) > 1]
    assert [p["contract_id"] for p in pins[0]["projects"]] == ["GRID-203", "GRID-201", "GRID-202"]  # by name
    assert (pins[0]["latitude"], pins[0]["longitude"]) == (14.0, 121.0)


def test_pins_become_separate_from_the_pin_zoom(client, one_moved):
    around = {"west": 120.99, "south": 13.99, "east": 121.01, "north": 14.01}
    below, at = get_map(client, store.PIN_ZOOM - 1, around), get_map(client, store.PIN_ZOOM, around)
    assert any(c["count"] == 3 for c in below["clusters"])
    assert not at["clusters"] and len(at["pins"]) == 2


@pytest.mark.parametrize("cap, clustered", [(3, False), (2, True)])
def test_too_many_pins_fall_back_to_clusters(client, one_moved, monkeypatch, cap, clustered):
    monkeypatch.setattr(store, "MAX_PINS", cap)
    found = get_map(client, store.PIN_ZOOM, {"west": 120.999, "south": 13.999, "east": 121.001, "north": 14.001})
    assert (bool(found["clusters"]), found["total"]) == (clustered, 3)


def test_pins_show_whether_there_are_photos(client, submit, grid):
    assert submit(contract_id="GRID-202").status_code == 201
    around = {"west": 120.99, "south": 13.99, "east": 121.01, "north": 14.01}
    (pin,) = [p for p in get_map(client, 16, around)["pins"] if len(p["projects"]) > 1]
    assert {p["contract_id"]: p["has_photos"] for p in pin["projects"]} == {
        "GRID-201": False, "GRID-202": True, "GRID-203": False}
    assert get_map(client, has_photos=True)["total"] == 1
    assert get_map(client, has_photos=False)["total"] == 203


# Filters

FILTERS = [
    {}, {"region": "North"}, {"region": "none"}, {"region": "Nowhere"}, {"province": "P"}, {"city": "A"},
    {"city": "B"}, {"city": "none"}, {"infra_type": "Roads"}, {"infra_type": "none"},
    {"contract_status": "Ongoing"}, {"located": True}, {"located": False},
    {"region": "South", "city": "B", "located": True}, {"region": "North", "city": "B"},
]


@pytest.mark.parametrize("filters", FILTERS, ids=str)
def test_list_and_map_agree(client, grid, filters):
    listed = client.get("/v1/projects", params={"q": "GRID", **filters}).json()["total"]
    found = get_map(client, **filters)
    assert found["total"] + found["unlocated"] == listed


def test_filters_select_the_right_projects(client, grid):
    def total(**filters):
        return client.get("/v1/projects", params={"q": "GRID", **filters}).json()["total"]

    assert total() == 206
    assert [total(region=r) for r in ("North", "South", "none", "north")] == [69, 69, 68, 0]
    assert [total(city=c) for c in ("A", "B", "none")] == [138, 69, 68]
    assert [total(located=v) for v in (True, False)] == [204, 2]
    assert total(region="North", city="B") == 0


def test_choices_have_counts_and_ignore_their_own_filter(client, grid):
    def choices(**filters):
        found = client.get("/v1/project-filters", params={"q": "GRID", **filters}).json()
        return {name: {c["value"]: c["count"] for c in values} for name, values in found.items()}

    everything = choices()
    assert everything["regions"] == {"North": 69, "South": 69, "none": 68}
    assert everything["cities"] == {}  # until a province is chosen
    north = choices(region="North", province="P")
    assert north["regions"] == everything["regions"]
    assert north["cities"] == {"A": 69}
    # A project in two cities counts under both.
    assert choices(province="P")["cities"] == {"A": 138, "B": 69, "none": 68}
    assert everything["infra_types"] == {"Roads": 206}
    assert everything["contract_statuses"] == {"Ongoing": 206}


@pytest.mark.parametrize("value", ["' OR 1=1 --", "%", "%(cell)s", "{}"])
def test_filter_values_are_only_data(client, grid, value):
    for name in ("region", "province", "city", "infra_type", "contract_status"):
        assert client.get("/v1/projects", params={name: value}).json()["total"] == 0
        assert get_map(client, **{name: value})["total"] == 0


def test_pages_do_not_overlap_or_skip(client, grid):
    seen = []
    for offset in range(0, 250, 50):
        page = client.get("/v1/projects", params={"q": "GRID", "limit": 50, "offset": offset}).json()
        assert page["total"] == 206
        seen += [p["contract_id"] for p in page["projects"]]
    assert len(seen) == len(set(seen)) == 206


# Limits

def test_reversed_or_empty_areas_are_refused(client):
    for change in ({"west": 128}, {"south": 22}, {"west": 129}, {"south": 23}):
        response = client.get("/v1/project-map", params={**COUNTRY, "zoom": 5, **change})
        assert (response.status_code, response.json()["detail"]["code"]) == (422, "area_invalid")


@pytest.mark.parametrize("change, status", [
    ({"zoom": 0}, 200), ({"zoom": -1}, 422), ({"zoom": 19}, 200), ({"zoom": 20}, 422),
    ({"west": -180, "south": -90, "east": 180, "north": 90, "zoom": 19}, 200),
    ({"west": -180.1}, 422), ({"east": 180.1}, 422), ({"south": -90.1}, 422), ({"north": 90.1}, 422),
    ({"west": "nan"}, 422), ({"region": "x" * 200}, 200), ({"region": "x" * 201}, 422), ({"region": "\0"}, 422),
])
def test_map_limits(client, change, status):
    assert client.get("/v1/project-map", params={**COUNTRY, "zoom": 5, **change}).status_code == status


@pytest.mark.parametrize("offset, status", [(-1, 422), (0, 200), (100_000, 200), (100_001, 422)])
def test_offset_limits(client, offset, status):
    assert client.get("/v1/projects", params={"offset": offset}).status_code == status


# Searching an area

def list_area(client, **area):
    return client.get("/v1/projects", params={"q": "GRID", "limit": 100, **area})


def test_list_can_be_limited_to_an_area(client, grid):
    point = {"west": 120.99, "south": 13.99, "east": 121.01, "north": 14.01}
    found = list_area(client, **point).json()
    assert {"GRID-201", "GRID-202", "GRID-203"} <= {p["contract_id"] for p in found["projects"]}
    assert all(120.99 <= p["longitude"] <= 121.01 and 13.99 <= p["latitude"] <= 14.01 for p in found["projects"])
    assert found["total"] == len(found["projects"])
    assert list_area(client, **COUNTRY).json()["total"] == 204  # those without a location are in no area


@pytest.mark.parametrize("area, code", [
    ({"west": 120}, "area_incomplete"),
    ({"west": 120, "south": 14, "east": 121}, "area_incomplete"),
    ({"west": 121, "south": 14, "east": 121, "north": 15}, "area_invalid"),
])
def test_unusable_list_areas_are_refused(client, area, code):
    response = list_area(client, **area)
    assert (response.status_code, response.json()["detail"]["code"]) == (422, code)
