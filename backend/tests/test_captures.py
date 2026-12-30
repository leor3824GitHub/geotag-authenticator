import json
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone

import pytest
from conftest import Device, make_photo, utc
from cryptography.hazmat.primitives import serialization

from attestation import create_attestor
from config import Settings


def assert_error(response, status, code):
    assert (response.status_code, response.json()["detail"]["code"]) == (status, code)


def challenge(client, device, **extra):
    return client.post("/v1/captures/challenge", json={"device_id_hash": device.id_hash, **extra}).json()["nonce"]


def test_accepts_capture_and_looks_it_up(client, submit):
    response = submit()
    assert response.status_code == 201
    body = response.json()
    assert body["verification_url"].endswith("/v/" + body["verification_code"])
    assert body["status"] is None
    assert body["capture"]["capture_mode"] == "ONLINE"
    assert body["capture"]["within_geofence"] is True
    assert client.get(f"/v1/verify/{body['verification_code'].lower()}").json() == body


def test_public_record_hides_device(submit):
    device = Device()
    assert device.id_hash not in submit(device).text


def test_unknown_code_and_project(client, submit):
    assert_error(client.get("/v1/verify/VT-0000-00"), 404, "capture_not_found")
    assert_error(client.get("/v1/projects/NOPE"), 404, "project_not_found")
    assert_error(submit(contract_id="NOPE"), 404, "project_not_found")


# Nonces

def test_nonce_cannot_be_reused(client, submit):
    device = Device()
    nonce = challenge(client, device)
    assert submit(device, nonce=nonce).status_code == 201
    assert_error(submit(device, nonce=nonce), 409, "nonce_invalid")


def test_nonce_used_once_under_concurrency(client, submit):
    device = Device()
    nonce = challenge(client, device)
    with ThreadPoolExecutor(4) as pool:
        codes = list(pool.map(lambda i: submit(device, nonce=nonce, photo=make_photo(i)).status_code, range(4)))
    assert sorted(codes) == [201, 409, 409, 409]


def test_expired_nonce(client, submit, db):
    device = Device()
    nonce = challenge(client, device)
    db.execute("UPDATE challenges SET expires_at = now()")
    assert_error(submit(device, nonce=nonce), 409, "nonce_invalid")


def test_nonce_from_other_device_or_project(client, submit):
    assert_error(submit(nonce=challenge(client, Device())), 409, "nonce_invalid")
    device = Device()
    assert_error(submit(device, nonce=challenge(client, device, contract_id="SAMPLE-0002")), 409, "nonce_invalid")


def test_rejected_submission_keeps_nonce(client, submit):
    device = Device()
    nonce = challenge(client, device)
    old = utc(datetime.now(timezone.utc) - timedelta(hours=1))
    assert_error(submit(device, nonce=nonce, captured_at=old), 422, "capture_time_invalid")
    assert submit(device, nonce=nonce).status_code == 201


# Contract IDs

@pytest.fixture
def shared_contract(client, db):
    db.execute("UPDATE projects SET source_contract_id = '26XX0001' WHERE contract_id = 'SAMPLE-0002'")
    yield
    db.execute("UPDATE projects SET source_contract_id = NULL WHERE contract_id = 'SAMPLE-0002'")


def test_offline_capture_signed_with_a_contract_id_is_linked(submit, db):
    device, fields = Device(), {"offline": True, "photo": make_photo(7), "contract_id": "26xx0001",
                                "captured_at": utc(datetime.now(timezone.utc) - timedelta(days=1))}
    first, retry = submit(device, **fields), submit(device, **fields)
    assert (first.status_code, retry.status_code) == (201, 200)
    assert first.json() == retry.json()
    assert first.json()["capture"]["contract_id"] == "SAMPLE-0001"
    (manifest,) = db.execute("SELECT manifest FROM captures").fetchone()
    assert json.loads(manifest)["contract_id"] == "26xx0001"  # stored exactly as signed


@pytest.mark.parametrize("asked, signed", [("26XX0001", "SAMPLE-0001"), ("SAMPLE-0001", "26XX0001")])
def test_nonce_works_with_either_id_of_its_project(client, submit, asked, signed):
    device = Device()
    assert submit(device, nonce=challenge(client, device, contract_id=asked), contract_id=signed).status_code == 201


def test_nonce_for_another_project_is_refused_with_a_contract_id(client, submit):
    device = Device()
    nonce = challenge(client, device, contract_id="SAMPLE-0002")
    assert_error(submit(device, nonce=nonce, contract_id="26XX0001"), 409, "nonce_invalid")


def test_ambiguous_contract_id_stores_nothing_and_keeps_the_nonce(client, submit, db, shared_contract):
    device = Device()
    asked = client.post("/v1/captures/challenge", json={"device_id_hash": device.id_hash, "contract_id": "26XX0001"})
    assert_error(asked, 409, "project_ambiguous")
    nonce = challenge(client, device)
    assert_error(submit(device, nonce=nonce, contract_id="26XX0001"), 409, "project_ambiguous")
    assert db.execute("SELECT count(*) FROM captures").fetchone() == (0,)
    assert submit(device, nonce=nonce, contract_id="SAMPLE-0001").status_code == 201


# Integrity

def test_bad_signature(submit):
    assert_error(submit(signature=Device().sign("something else")), 403, "signature_invalid")
    assert_error(submit(signature="!!"), 422, "signature_malformed")


def test_device_hash_must_match_key(submit):
    assert_error(submit(offline=True, device_id_hash="a" * 64), 403, "device_mismatch")


def test_reencoded_key_is_not_a_new_device(submit):
    import hashlib
    device = Device()
    # Same key as a compressed point, wrapped in its own DER header.
    point = device.key.public_key().public_bytes(
        serialization.Encoding.X962, serialization.PublicFormat.CompressedPoint)
    der = bytes.fromhex("3039301306072a8648ce3d020106082a8648ce3d030107032200") + point
    response = submit(device, offline=True, public_key=der, device_id_hash=hashlib.sha256(der).hexdigest())
    assert response.status_code in (403, 422)
    assert response.json()["detail"]["code"] in ("device_mismatch", "signature_malformed")


def test_altered_image(submit):
    assert_error(submit(upload=make_photo(1)), 422, "image_mismatch")


def test_unreadable_image(submit):
    assert_error(submit(photo=b"not an image"), 422, "image_invalid")


def test_manifest_must_be_canonical(submit):
    assert_error(submit(raw=lambda d: json.dumps(d)), 422, "manifest_not_canonical")
    assert_error(submit(raw=lambda d: "[" * 4000), 422, "manifest_invalid")
    assert_error(submit(unexpected=1), 422, "manifest_invalid")
    assert_error(submit(captured_at="2026-13-01T00:00:00Z"), 422, "manifest_invalid")


def test_future_capture_time(submit):
    future = utc(datetime.now(timezone.utc) + timedelta(hours=1))
    assert_error(submit(offline=True, captured_at=future), 422, "capture_time_invalid")


def test_accuracy_cap(submit):
    assert submit(accuracy_mm=50_000).status_code == 201
    assert_error(submit(accuracy_mm=50_001), 422, "accuracy_too_low")


# Attestation, mock location, offline

def test_failed_attestation(submit, attestor):
    attestor.status = "FAIL"
    assert_error(submit(), 403, "attestation_failed")


def test_dev_attestation_never_passes():
    dev = create_attestor(Settings(database_url=""))
    assert dev.verify("anything", "x") == "MOCK_DEV"
    assert dev.verify(None, "x") == "UNAVAILABLE"
    with pytest.raises(RuntimeError):
        create_attestor(Settings(database_url="", attestation_mode="production"))


def test_mock_location_is_stored_and_labeled(submit):
    response = submit(is_mock_location=True)
    assert response.status_code == 201
    assert response.json()["capture"]["is_mock_location"] is True


def test_offline_capture_is_labeled_and_retry_is_safe(client, submit):
    device, photo = Device(), make_photo(5)
    fields = {"offline": True, "photo": photo, "captured_at": utc(datetime.now(timezone.utc) - timedelta(days=3))}
    first, retry = submit(device, **fields), submit(device, **fields)
    assert (first.status_code, retry.status_code) == (201, 200)
    assert first.json() == retry.json()
    assert first.json()["capture"]["capture_mode"] == "OFFLINE"
    assert client.get("/v1/projects/SAMPLE-0001").json()["capture_count"] == 1
