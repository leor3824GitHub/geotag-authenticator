"""The DIME export converter, on synthetic exports only."""

import json
import zipfile

import pytest

from tools.import_dime import main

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


def component(code, lat, lon, contract="C-1", suffix="CW1"):
    return f"{code}-{suffix},{contract},{code},Synthetic,Roads,{lat},{lon},,,,,,,,,\n"


def contract(contract_id="C-1", office="Sample District Engineering Office"):
    return f'{contract_id},Synthetic,Sample Builder,Completed,,,,,,"{office}","1,000.00",0.00,0.00\n'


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
        "name": "Synthetic road, sample",
        "agency": "Sample District Engineering Office",
        "latitude": 14.5,
        "longitude": 120.8,
        "geofence_m": 200.0,
        "source_url": "https://www.dime.gov.ph/dashboard?search=P-1",
        "source_name": "Project DIME, Department of Budget and Management",
        "source_retrieved": "2026-01-01",
    }]


def test_skips_projects_without_usable_coordinates(tmp_path, capsys):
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
        ("P-1", 14.5, 120.8), ("P-4", 14.5, 120.8)
    ]
    err = capsys.readouterr().err
    assert "skipped 2: no coordinates" in err  # P-2 blank, P-5 has no component
    for reason in ["coordinates outside the Philippines", "no project code", "repeated project code"]:
        assert f"skipped 1: {reason}" in err


@pytest.mark.parametrize("lat,kept", [("4.0", True), ("3.99", False), ("22.0", True), ("22.01", False)])
def test_latitude_bounds(tmp_path, lat, kept):
    _, projects = run(tmp_path, export(tmp_path, [project("P-1")], [component("P-1", lat, 120.8)]))
    assert bool(projects) is kept


def test_several_components_use_their_centre_and_widen_the_geofence(tmp_path):
    # 0.006 degrees of latitude is about 668 m, so each point is about 334 m from the centre.
    components = [component("P-1", 14.500, 120.8, suffix="CW1"), component("P-1", 14.506, 120.8, suffix="CW2")]
    _, projects = run(tmp_path, export(tmp_path, [project("P-1")], components))
    assert projects[0]["latitude"] == pytest.approx(14.503)
    assert projects[0]["geofence_m"] == 334.0


@pytest.mark.parametrize("max_geofence,kept", [("334", True), ("333", False)])
def test_components_too_far_apart_are_skipped(tmp_path, capsys, max_geofence, kept):
    components = [component("P-1", 14.500, 120.8, suffix="CW1"), component("P-1", 14.506, 120.8, suffix="CW2")]
    _, projects = run(tmp_path, export(tmp_path, [project("P-1")], components),
                      "--geofence-m", "100", "--max-geofence-m", max_geofence)
    assert bool(projects) is kept
    if not kept:
        assert "components more than 333 m from their centre" in capsys.readouterr().err


def test_agency_falls_back_when_contract_is_unknown(tmp_path):
    path = export(tmp_path, [project("P-1")], [component("P-1", 14.5, 120.8, contract="C-9")])
    _, projects = run(tmp_path, path, "--source-url", "https://example.org/p/{contract_id}")
    assert projects[0]["agency"] == "Not stated in export"
    assert projects[0]["source_url"] == "https://example.org/p/P-1"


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


def test_no_usable_projects_exits_nonzero(tmp_path):
    code, projects = run(tmp_path, export(tmp_path, [project("P-1")], [component("P-1", 0, 0)]))
    assert code == 1 and projects == []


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
