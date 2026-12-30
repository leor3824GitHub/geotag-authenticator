"""The DIME export converter, on synthetic exports only."""

import json
import zipfile

import pytest

from tools.import_dime import WRONG_PINS, compare, main, read_wrong_pins

BANNER = "Generated from the Project DIME website at 1/1/2026, 12:00:00 AM - {}\n"
MAIN_HEADER = "Project Code,Project Description,PAP UACS Code,Title,Fund Source,Allotment\n"
COMPONENT_HEADER = (
    "Project Component ID,Contract ID,Project ID,Description,Infra Type,Start Latitude,Start Longitude,"
    "End Latitude,End Longitude,Region,Province,Legislative District,Municipality/City,Barangay,Zip Code,"
    "Street Address\n"
)
CONTRACT_HEADER = (
    "Contract ID,Contract Name,Contractor,Contract Status,As of Date,Target Start Date,Target End Date,"
    "Actual Start Date,Actual End Date,Implementing Office,Contract Cost,Budget Obligation,Budget Disbursement\n"
)


def project(code, title="Synthetic road"):
    return f'{code},,000,"{title}",Synthetic fund,0.00\n'


def component(code, lat, lon, contract="C-1", suffix="CW1", place=",,,", infra="Roads"):
    """`place` is region, province, district and city."""
    return f"{code}-{suffix},{contract},{code},Synthetic,{infra},{lat},{lon},,,{place},,,\n"


def contract(contract_id="C-1", office="Sample District Engineering Office", dates=",,,,", cost="1,000.00"):
    """`dates` is as-of, target start and end, actual start and end."""
    return f'{contract_id},Synthetic,Sample Builder,Completed,{dates},"{office}","{cost}",0.00,0.00\n'


def export(tmp_path, mains, components, contracts=(contract(),), as_zip=True):
    files = {
        "main-projects.csv": BANNER.format("Main Projects") + MAIN_HEADER + "".join(mains),
        "project-components.csv": BANNER.format("Components") + COMPONENT_HEADER + "".join(components),
        "contracts.csv": BANNER.format("Contracts") + CONTRACT_HEADER + "".join(contracts),
    }
    if as_zip:
        path = tmp_path / "export.zip"
        with zipfile.ZipFile(path, "w") as z:
            for name, text in files.items():
                z.writestr(name, "\ufeff" + text)
    else:
        path = tmp_path / "export"
        path.mkdir()
        for name, text in files.items():
            (path / name).write_text(text, encoding="utf-8-sig")
    return path


def run(tmp_path, path, *args):
    output = tmp_path / "out" / "seed.json"
    code = main([str(path), str(output), *args])
    return code, json.loads(output.read_text(encoding="utf-8")) if output.exists() else None


@pytest.mark.parametrize("as_zip", [True, False])
def test_joins_the_three_tables(tmp_path, as_zip):
    path = export(tmp_path, [project("P-1", "Synthetic  road, sample")], [component("P-1", 14.5, 120.8)],
                  as_zip=as_zip)
    code, projects = run(tmp_path, path)
    assert code == 0
    assert projects == [{
        "contract_id": "P-1",
        "source_contract_id": "C-1",
        "name": "Synthetic road, sample",
        "agency": "Sample District Engineering Office",
        "latitude": 14.5,
        "longitude": 120.8,
        "location_note": None,
        "geofence_m": 200.0,
        "region": None,
        "province": None,
        "district": None,
        "cities": [],
        "infra_types": ["Roads"],
        "contract_status": "Completed",
        "status_as_of": None,
        "contract_cost": 1000.0,
        "target_start": None,
        "target_end": None,
        "actual_start": None,
        "actual_end": None,
        "source_url": "https://www.dime.gov.ph/dashboard?search=P-1",
        "source_name": "Project DIME, Department of Budget and Management",
        "source_retrieved": "2026-01-01",
    }]


def test_projects_without_usable_coordinates_get_no_pin(tmp_path, capsys):
    mains = [project(c) for c in ["P-1", "P-2", "P-3", "P-4", "P-5"]] + [project(""), project("P-1")]
    components = [
        component("P-1", 14.5, 120.8),
        component("P-2", "", ""),
        component("P-3", 0, 0),
        component("P-4", 120.8, 14.5),  # swapped
    ]
    code, projects = run(tmp_path, export(tmp_path, mains, components))
    assert code == 0
    assert [(p["contract_id"], p["latitude"], p["longitude"]) for p in projects] == [
        ("P-1", 14.5, 120.8), ("P-2", None, None), ("P-3", None, None), ("P-4", 14.5, 120.8), ("P-5", None, None)
    ]
    assert [p["location_note"] for p in projects] == [None, "no_coordinates", "outside_country", None, "no_coordinates"]
    err = capsys.readouterr().err
    assert "location note on 2: no_coordinates" in err  # P-2 blank, P-5 has no component
    for reason in ["no project code", "repeated project code"]:
        assert f"skipped 1: {reason}" in err


@pytest.mark.parametrize("lat,kept", [("4.0", True), ("3.99", False), ("22.0", True), ("22.01", False)])
def test_latitude_bounds(tmp_path, lat, kept):
    _, projects = run(tmp_path, export(tmp_path, [project("P-1")], [component("P-1", lat, 120.8)]))
    assert (projects[0]["latitude"] is not None) is kept


def test_several_components_use_their_centre_and_widen_the_geofence(tmp_path):
    # 0.006 degrees of latitude is about 668 m, so each point is about 334 m from the centre.
    components = [component("P-1", 14.500, 120.8, suffix="CW1"), component("P-1", 14.506, 120.8, suffix="CW2")]
    _, projects = run(tmp_path, export(tmp_path, [project("P-1")], components))
    assert projects[0]["latitude"] == pytest.approx(14.503)
    assert projects[0]["geofence_m"] == 334.0


@pytest.mark.parametrize("max_geofence,kept", [("334", True), ("333", False)])
def test_components_too_far_apart_get_no_pin(tmp_path, max_geofence, kept):
    components = [component("P-1", 14.500, 120.8, suffix="CW1"), component("P-1", 14.506, 120.8, suffix="CW2")]
    _, projects = run(tmp_path, export(tmp_path, [project("P-1")], components),
                      "--geofence-m", "100", "--max-geofence-m", max_geofence)
    assert (projects[0]["latitude"] is not None) is kept
    assert projects[0]["location_note"] == (None if kept else "spread_out")
    if not kept:
        assert projects[0]["geofence_m"] == 100


def test_a_pin_from_some_components_is_marked(tmp_path):
    components = [component("P-1", 14.5, 120.8), component("P-1", "", "", suffix="CW2")]
    _, projects = run(tmp_path, export(tmp_path, [project("P-1")], components))
    assert (projects[0]["latitude"], projects[0]["location_note"]) == (14.5, "partial")


def test_places_types_and_contract_details(tmp_path):
    components = [
        component("P-1", 14.5, 120.8, place="Region X,SAMPLE,SAMPLE (FIRST DISTRICT),TOWN B"),
        component("P-1", 14.5, 120.8, suffix="CW2", place="Region X,SAMPLE,SAMPLE (FIRST DISTRICT),TOWN A", infra="Bridges"),
    ]
    dates = '"November 30, 2026","July 9, 2026","October 30, 2026",not a date,'
    path = export(tmp_path, [project("P-1")], components, [contract(dates=dates, cost="11,394,259.43")])
    _, (p,) = run(tmp_path, path)
    assert (p["region"], p["province"], p["district"]) == ("Region X", "SAMPLE", "SAMPLE (FIRST DISTRICT)")
    assert (p["cities"], p["infra_types"]) == (["TOWN A", "TOWN B"], ["Bridges", "Roads"])
    assert (p["contract_cost"], p["status_as_of"]) == (11394259.43, "2026-11-30")
    assert (p["target_start"], p["target_end"]) == ("2026-07-09", "2026-10-30")
    assert (p["actual_start"], p["actual_end"]) == (None, None)


@pytest.mark.parametrize("cost", ["", "0.00", "unknown", "-5"])
def test_unusable_cost_is_left_out(tmp_path, cost):
    path = export(tmp_path, [project("P-1")], [component("P-1", 14.5, 120.8)], [contract(cost=cost)])
    assert run(tmp_path, path)[1][0]["contract_cost"] is None


def test_contractor_is_never_imported(tmp_path):
    _, projects = run(tmp_path, export(tmp_path, [project("P-1")], [component("P-1", 14.5, 120.8)]))
    assert "Sample Builder" not in json.dumps(projects)


def test_agency_falls_back_when_contract_is_unknown(tmp_path):
    path = export(tmp_path, [project("P-1")], [component("P-1", 14.5, 120.8, contract="C-9")])
    _, projects = run(tmp_path, path, "--source-url", "https://example.org/p/{contract_id}")
    assert projects[0]["agency"] == "Not stated in export"
    assert projects[0]["source_url"] == "https://example.org/p/P-1"


def test_several_contracts_leave_no_single_contract_id(tmp_path):
    components = [component("P-1", 14.5, 120.8), component("P-1", 14.5, 120.8, contract="C-2", suffix="CW2")]
    _, projects = run(tmp_path, export(tmp_path, [project("P-1")], components))
    assert (projects[0]["source_contract_id"], projects[0]["contract_cost"]) == (None, None)


def test_an_id_that_is_both_kinds_stops(tmp_path):
    path = export(tmp_path, [project("P-1"), project("P-2")], [component("P-1", 14.5, 120.8, contract="p-2")])
    with pytest.raises(SystemExit, match="both a project code and a contract ID: p-2"):
        run(tmp_path, path)


def test_quoted_title_with_line_break(tmp_path):
    path = export(tmp_path, [project("P-1", "Synthetic\nroad")], [component("P-1", 14.5, 120.8)])
    _, projects = run(tmp_path, path)
    assert projects[0]["name"] == "Synthetic road"


def test_missing_table_stops(tmp_path):
    path = tmp_path / "partial.zip"
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("main-projects.csv", MAIN_HEADER)
    with pytest.raises(SystemExit, match="project-components.csv, contracts.csv"):
        run(tmp_path, path)


@pytest.mark.parametrize("name,column", [
    ("main-projects.csv", "Title"),
    ("project-components.csv", "Start Latitude"),
    ("contracts.csv", "Implementing Office"),
])
def test_a_missing_column_stops(tmp_path, name, column):
    path = export(tmp_path, [project("P-1")], [component("P-1", 14.5, 120.8)], as_zip=False)
    file = path / name
    file.write_text(file.read_text(encoding="utf-8").replace(column, "Renamed", 1), encoding="utf-8")
    with pytest.raises(SystemExit, match=f"{name} lacks the column.*{column}"):
        run(tmp_path, path)
    assert not (tmp_path / "out").exists()


def test_an_empty_file_stops(tmp_path):
    path = export(tmp_path, [project("P-1")], [component("P-1", 14.5, 120.8)], as_zip=False)
    (path / "contracts.csv").write_text("", encoding="utf-8")
    with pytest.raises(SystemExit, match="contracts.csv lacks the column"):
        run(tmp_path, path)


@pytest.mark.parametrize("mains", [[], [project("P-1", "")]])
def test_no_usable_projects_keeps_the_previous_seed(tmp_path, mains):
    output = tmp_path / "out" / "seed.json"
    output.parent.mkdir()
    output.write_text('["previous"]', encoding="utf-8")
    code, projects = run(tmp_path, export(tmp_path, mains, [component("P-1", 14.5, 120.8)]))
    assert code == 1 and projects == ["previous"]


def test_retrieved_date_can_be_given_or_be_missing(tmp_path, capsys):
    path = export(tmp_path, [project("P-1")], [component("P-1", 14.5, 120.8)])
    _, projects = run(tmp_path, path, "--retrieved", "2026-02-03")
    assert projects[0]["source_retrieved"] == "2026-02-03"

    no_banner = tmp_path / "no-banner"
    no_banner.mkdir()
    for name in ["main-projects.csv", "project-components.csv", "contracts.csv"]:
        text = zipfile.ZipFile(path).read(name).decode("utf-8-sig")
        (no_banner / name).write_text(text.split("\n", 1)[1], encoding="utf-8")
    _, projects = run(tmp_path, no_banner)
    assert projects[0]["source_retrieved"] is None
    assert "pass --retrieved" in capsys.readouterr().err


# Doubtful pins

def pins(tmp_path, mains, components, *args):
    _, projects = run(tmp_path, export(tmp_path, mains, components), *args)
    return {p["contract_id"]: (p["latitude"], p["longitude"], p["location_note"]) for p in projects}


@pytest.mark.parametrize("lat,kept", [("14.5089", True), ("14.5091", False)])  # 1 km is 0.00898 degrees
def test_pin_far_from_the_title_is_dropped(tmp_path, lat, kept):
    found = pins(tmp_path, [project("P-1", f"Synthetic hall, Sample Town, {lat}, 120.8000")], [component("P-1", 14.5, 120.8)])
    assert found["P-1"] == ((14.5, 120.8, None) if kept else (None, None, "doubtful"))


@pytest.mark.parametrize("count,kept", [(3, True), (4, False)])
def test_pins_of_unrelated_projects_in_one_spot_are_dropped(tmp_path, count, kept):
    codes = [f"P-{i}" for i in range(count)]
    components = [component(c, 14.5 + i * 0.0001, 120.8, contract=f"C-{i}") for i, c in enumerate(codes)]
    components.append(component("P-far", 14.51, 120.8, contract="C-far"))
    found = pins(tmp_path, [project(c) for c in [*codes, "P-far"]], components)
    assert [found[c][2] for c in codes] == [None if kept else "doubtful"] * count
    assert found["P-far"] == (14.51, 120.8, None)


@pytest.mark.parametrize("lat,near", [("14.50044", True), ("14.50046", False)])  # 50 m is 0.000449 degrees
def test_crowding_distance(tmp_path, lat, near):
    components = [component(f"P-{i}", 14.5, 120.8, contract=f"C-{i}") for i in range(3)]
    components.append(component("P-3", lat, 120.8, contract="C-3"))
    found = pins(tmp_path, [project(f"P-{i}") for i in range(4)], components)
    assert (found["P-0"][2] == "doubtful") is near


def test_crowded_pins_stay_on_one_contract_or_when_the_title_agrees(tmp_path):
    same = [component(f"S-{i}", 14.5, 120.8, contract="C-S") for i in range(5)]
    mixed = [component(f"M-{i}", 15.5, 120.8, contract=f"C-{i}") for i in range(4)]
    mains = [project(f"S-{i}") for i in range(5)] + [project(f"M-{i}") for i in range(3)]
    mains.append(project("M-3", "Synthetic hall, 15.5001, 120.8001"))
    found = pins(tmp_path, mains, same + mixed)
    assert {found[f"S-{i}"][2] for i in range(5)} == {None}
    assert {found[f"M-{i}"][2] for i in range(3)} == {"doubtful"}
    assert found["M-3"] == (15.5, 120.8, None)


def test_missing_coordinates_come_from_the_title(tmp_path):
    mains = [project("P-1", "Synthetic hall, 14.5678, 120.8765"), project("P-2", "Synthetic hall, 14.5678, 99.8765"),
             project("P-3", "Synthetic road, Sta. 8+653.160 - Sta. 8+772.125")]
    found = pins(tmp_path, mains, [])
    assert found == {"P-1": (14.5678, 120.8765, "from_title"), "P-2": (None, None, "no_coordinates"),
                     "P-3": (None, None, "no_coordinates")}


def test_reported_pins_are_dropped(tmp_path):
    wrong = tmp_path / "wrong.csv"
    wrong.write_text("project_code,reason\nP-1,Synthetic reason\nP-3,Synthetic reason\n", encoding="utf-8")
    mains = [project("P-1"), project("P-2"), project("P-3", "Synthetic hall, 14.5678, 120.8765")]
    components = [component("P-1", 14.5, 120.8), component("P-2", 15.5, 120.8)]
    found = pins(tmp_path, mains, components, "--wrong-pins", str(wrong))
    assert (found["P-1"][2], found["P-2"][2], found["P-3"][2]) == ("doubtful", None, "no_coordinates")


def test_the_shipped_list_of_wrong_pins_is_readable():
    assert "P01032083MN" in read_wrong_pins(WRONG_PINS)


# Comparing with the previous seed

def record(code, name=None, lat=14.5, lon=120.8, retrieved="2026-01-01", **fields):
    return {"contract_id": code, "name": name or f"Synthetic {code}", "latitude": lat, "longitude": lon,
            "source_retrieved": retrieved, **fields}


def test_compare_matches_by_project_code():
    current = [record("P-1"), record("P-2", lat=15.5, contract_status="Ongoing"), record("P-3", lat=16.5),
               record("P-4", lat=17.5)]
    incoming = [record("P-1", retrieved="2026-02-01"), record("P-2", lat=15.5, contract_status="Completed"),
                record("P-3", lat=16.6), record("P-5", lat=18.5)]
    report = compare(current, incoming)
    assert (report["added"], report["unchanged"], report["not_in_export"]) == (["P-5"], 1, ["P-4"])
    assert [(c["contract_id"], c["pin_moved"]) for c in report["changed"]] == [("P-3", True), ("P-2", False)]
    assert report["changed"][1]["fields"] == {"contract_status": ["Ongoing", "Completed"]}
    assert report["older"] == report["flagged"] == []


@pytest.mark.parametrize("retrieved,older", [("2025-12-31", True), ("2026-01-01", False), ("2026-01-02", False)])
def test_compare_flags_an_older_export(retrieved, older):
    report = compare([record("P-1")], [record("P-1", retrieved=retrieved)])
    assert report["older"] == (["P-1"] if older else [])


def test_compare_flags_but_keeps_a_new_code_with_a_known_name_or_pin():
    current = [record("P-1", name="Synthetic Road")]
    incoming = [record("P-1", name="Synthetic Road"), record("P-2", name="SYNTHETIC ROAD", lat=15.5),
                record("P-3"), record("P-4", lat=None, lon=None), record("P-5", lat=None, lon=None)]
    report = compare(current, incoming)
    assert report["added"] == ["P-2", "P-3", "P-4", "P-5"]
    assert report["flagged"] == [
        {"contract_id": "P-2", "same_name": ["P-1"]},
        {"contract_id": "P-3", "same_pin": ["P-1"]},
    ]


def test_a_second_import_reports_its_changes(tmp_path, capsys):
    changes = tmp_path / "out" / "seed.changes.json"
    first, second = tmp_path / "first", tmp_path / "second"
    first.mkdir(), second.mkdir()
    run(tmp_path, export(first, [project("P-1")], [component("P-1", 14.5, 120.8)]))
    assert "Compared with" not in capsys.readouterr().err and not changes.exists()

    _, projects = run(tmp_path, export(second, [project("P-1")], [component("P-1", 14.6, 120.8)]))
    assert "1 changed (1 with a moved pin)" in capsys.readouterr().err
    assert projects[0]["latitude"] == 14.6
    assert json.loads(changes.read_text(encoding="utf-8"))["changed"][0]["fields"] == {"latitude": [14.5, 14.6]}


def test_an_unreadable_previous_seed_does_not_stop_the_import(tmp_path, capsys):
    output = tmp_path / "out" / "seed.json"
    output.parent.mkdir()
    output.write_text("not json", encoding="utf-8")
    code, projects = run(tmp_path, export(tmp_path, [project("P-1")], [component("P-1", 14.5, 120.8)]))
    assert code == 0 and projects[0]["contract_id"] == "P-1"
    assert "changes are not listed" in capsys.readouterr().err
