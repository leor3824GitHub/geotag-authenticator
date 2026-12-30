import io
import json
from pathlib import Path

import pytest
from conftest import Device, make_photo
from PIL import Image

# The phone's tests read this file too.
GEOFENCE = json.loads(Path(__file__).with_name("geofence_v1.json").read_text(encoding="utf-8"))


@pytest.fixture
def consensus(client):
    return lambda: client.get("/v1/projects/SAMPLE-0001").json()["consensus"]["status"]


def set_received(db, code, moment):
    db.execute("UPDATE captures SET received_at = %s WHERE verification_code = %s", (moment, code))


def submit_on(submit, db, moment, device=None, **fields):
    response = submit(device, **fields)
    assert response.status_code == 201
    set_received(db, response.json()["verification_code"], moment)


DAY1, DAY2 = "2026-01-10T12:00+08", "2026-01-11T12:00+08"


def test_three_devices_two_days(submit, db, consensus):
    submit_on(submit, db, DAY1)
    submit_on(submit, db, DAY1)
    assert consensus() is None
    submit_on(submit, db, DAY2)
    assert consensus() == "CORROBORATED"


def test_two_devices_are_not_enough(submit, db, consensus):
    device = Device()
    submit_on(submit, db, DAY1, device)
    submit_on(submit, db, DAY2, device)
    submit_on(submit, db, DAY2)
    assert consensus() is None


def test_one_day_is_not_enough_in_manila_time(submit, db, consensus):
    # One Manila day that spans two UTC days.
    submit_on(submit, db, "2026-01-10T01:00+08")
    submit_on(submit, db, "2026-01-10T12:00+08")
    submit_on(submit, db, "2026-01-10T23:00+08")
    assert consensus() is None


@pytest.mark.parametrize("fields", [
    {"offline": True},
    {"is_mock_location": True},
    {"lat_e7": 145_100_000},  # about 1.1 km away
    {"report": None},
])
def test_ineligible_capture_does_not_count(submit, db, consensus, fields):
    submit_on(submit, db, DAY1)
    submit_on(submit, db, DAY1)
    submit_on(submit, db, DAY2, **fields)
    assert consensus() is None


def test_recycled_photo_does_not_count(submit, db, consensus):
    submit_on(submit, db, DAY1, photo=make_photo(1))
    submit_on(submit, db, DAY1)
    submit_on(submit, db, DAY2, photo=make_photo(1, quality=50))
    assert consensus() is None
    submit_on(submit, db, DAY2)
    assert consensus() == "CORROBORATED"


def test_near_blank_photos_do_not_count(submit, db, consensus):
    def blank(shade):
        out = io.BytesIO()
        Image.new("RGB", (640, 480), (shade, 0, 0)).save(out, "PNG")
        return out.getvalue()

    submit_on(submit, db, DAY1, photo=blank(0), report="no_project")
    submit_on(submit, db, DAY1, photo=blank(1), report="no_project")
    submit_on(submit, db, DAY2, report="no_project")
    assert consensus() is None
    submit_on(submit, db, DAY1, report="no_project")
    assert consensus() == "DISCREPANCY_FLAGGED"


def test_recycled_photo_does_not_flag_discrepancy(submit, db, consensus):
    submit_on(submit, db, DAY1, photo=make_photo(1), report="no_project")
    submit_on(submit, db, DAY2, photo=make_photo(1), report="no_project")
    assert consensus() is None


@pytest.mark.parametrize("status", ["MOCK_DEV", "UNAVAILABLE"])
def test_a_copy_from_an_unchecked_phone_cannot_stop_an_honest_report(submit, db, consensus, attestor, status):
    attestor.status = status
    submit_on(submit, db, DAY1, photo=make_photo(1, quality=50), report="matches_claim")
    attestor.status = "PASS"
    honest = submit(photo=make_photo(1), report="no_project").json()
    assert honest["status"] == "FLAGGED_DUPLICATE"  # still labeled, because the photos do look alike
    set_received(db, honest["verification_code"], DAY1)
    assert consensus() is None
    submit_on(submit, db, DAY2, report="no_project")
    assert consensus() == "DISCREPANCY_FLAGGED"


def test_an_unchecked_copy_in_between_does_not_make_a_recycled_photo_count(submit, db, consensus, attestor):
    submit_on(submit, db, DAY1, photo=make_photo(1), report="no_project")
    attestor.status = "UNAVAILABLE"
    submit_on(submit, db, DAY1, photo=make_photo(1), report="no_project")
    attestor.status = "PASS"
    submit_on(submit, db, DAY2, photo=make_photo(1), report="no_project")
    assert consensus() is None


@pytest.mark.parametrize("status", ["MOCK_DEV", "UNAVAILABLE"])
def test_unattested_captures_do_not_count(submit, db, consensus, attestor, status):
    attestor.status = status
    for day in (DAY1, DAY1, DAY2):
        submit_on(submit, db, day)
    assert consensus() is None


def test_geofence_boundary_includes_accuracy(submit):
    # Geofence 100 m + accuracy 10 m. One degree of latitude here is about 110,650 m.
    inside = submit(lat_e7=145_000_000 + 9_850).json()["capture"]
    outside = submit(lat_e7=145_000_000 + 10_050).json()["capture"]
    assert inside["distance_m"] == outside["distance_m"] == 110  # 109.0 and 111.2 m, rounded for the public
    assert (inside["within_geofence"], outside["within_geofence"]) == (True, False)


@pytest.mark.parametrize("position", GEOFENCE["positions"], ids=lambda p: p["name"])
def test_positions_shared_with_the_phone(submit, position):
    fields = {name: position[name] for name in ("lat_e7", "lon_e7", "accuracy_mm")}
    assert submit(**fields).json()["capture"]["within_geofence"] is position["within"]


def test_discrepancy_needs_two_devices(submit, db, consensus):
    device = Device()
    submit_on(submit, db, DAY1, device, report="no_project")
    submit_on(submit, db, DAY2, device, report="substandard")
    assert consensus() is None
    submit_on(submit, db, DAY2, report="substandard")
    assert consensus() == "DISCREPANCY_FLAGGED"


def test_discrepancy_needs_two_manila_days(submit, db, consensus):
    # One Manila day that spans two UTC days.
    submit_on(submit, db, "2026-01-10T01:00+08", report="no_project")
    submit_on(submit, db, "2026-01-10T23:59+08", report="no_project")
    assert consensus() is None
    submit_on(submit, db, "2026-01-11T00:00+08")  # another day, but no discrepancy
    assert consensus() is None
    submit_on(submit, db, "2026-01-11T00:00+08", report="substandard")
    assert consensus() == "DISCREPANCY_FLAGGED"


def test_one_phone_with_a_new_key_is_still_one_phone(submit, db, consensus):
    phone = Device().phone_id_hash  # clearing the app's data makes a new key, but not a new phone
    submit_on(submit, db, DAY1, report="no_project", phone_id_hash=phone)
    submit_on(submit, db, DAY2, report="no_project", phone_id_hash=phone)
    assert consensus() is None
    submit_on(submit, db, DAY2, report="no_project")
    assert consensus() == "DISCREPANCY_FLAGGED"


@pytest.mark.parametrize("missing", [None, ...], ids=["null", "older app"])
def test_a_capture_without_a_phone_id_is_stored_but_does_not_count(submit, db, consensus, missing):
    for day in (DAY1, DAY2):
        submit_on(submit, db, day, report="no_project", phone_id_hash=missing)
    assert consensus() is None


def test_offline_reports_do_not_flag_discrepancy(submit, db, consensus):
    submit_on(submit, db, DAY1, offline=True, report="no_project")
    submit_on(submit, db, DAY2, offline=True, report="no_project")
    assert consensus() is None


def test_discrepancy_leads_when_both_hold(client, submit, db, consensus):
    for day in (DAY1, DAY1, DAY2):
        submit_on(submit, db, day)
    submit_on(submit, db, DAY1, report="no_project")
    submit_on(submit, db, DAY2, report="no_project")
    assert consensus() == "DISCREPANCY_FLAGGED"
    assert client.get("/v1/projects/SAMPLE-0001").json()["consensus"]["corroborated"] is True
